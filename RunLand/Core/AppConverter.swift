import Foundation

struct ConvertOptions: Sendable {
    var signingIdentity: SigningIdentity
    var allowDebugging: Bool
    var outputDirectory: URL

    init(
        signingIdentity: SigningIdentity = .adHoc,
        allowDebugging: Bool = false,
        outputDirectory: URL
    ) {
        self.signingIdentity = signingIdentity
        self.allowDebugging = allowDebugging
        self.outputDirectory = outputDirectory
    }
}

struct ConvertedApp: Sendable {
    let bundleID: String
    let displayName: String
    let version: String
    let installedURL: URL
    let signingIdentity: SigningIdentity
    let machOCount: Int
}

enum ConvertStep: String, Sendable {
    case unpack = "解压 IPA"
    case scan = "扫描 Mach-O"
    case rewrite = "平台改写"
    case sign = "签名"
    case finalize = "收尾与安装"
    case done = "完成"
}

struct ConvertProgress: Sendable {
    let step: ConvertStep
    let fraction: Double
    let message: String
}

enum AppConverter {

    @MainActor
    static func convert(
        ipaURL: URL,
        options: ConvertOptions,
        progress: (ConvertProgress) -> Void
    ) async throws -> ConvertedApp {
        let (stream, continuation) = AsyncStream.makeStream(of: ConvertProgress.self)
        let pipeline = Task.detached(priority: .userInitiated) {
            defer { continuation.finish() }
            return try await runPipeline(ipaURL: ipaURL, options: options) { update in
                continuation.yield(update)
            }
        }
        for await update in stream {
            progress(update)
        }
        return try await withTaskCancellationHandler {
            try await pipeline.value
        } onCancel: {
            pipeline.cancel()
        }
    }

    @discardableResult
    private static func runPipeline(
        ipaURL: URL,
        options: ConvertOptions,
        progress: @Sendable (ConvertProgress) -> Void
    ) async throws -> ConvertedApp {
        let fm = FileManager.default

        progress(ConvertProgress(step: .unpack, fraction: 0.05, message: "正在解压 IPA…"))
        let pkg = try await IPAPackage.unpack(ipa: ipaURL)
        defer { pkg.cleanUp() }

        let bundle = pkg.appBundleURL
        let identity = try BundleTweaks.appIdentity(bundle: bundle)

        progress(ConvertProgress(step: .scan, fraction: 0.15, message: "正在扫描二进制…"))
        let machOs = try MachOWalker.machOFiles(in: bundle)
        guard !machOs.isEmpty else {
            throw ConvertError.invalidIPA(detail: "未找到可执行 Mach-O")
        }

        let total = machOs.count
        for (index, url) in machOs.enumerated() {
            try Task.checkCancellation()
            let name = url.lastPathComponent
            let frac = 0.15 + 0.45 * (Double(index) / Double(total))
            progress(ConvertProgress(step: .rewrite, fraction: frac,
                                     message: "改写 \(index + 1)/\(total)：\(name)"))

            let raw = try readData(url, step: "读取 \(name)")
            let thin = try MachOImage.thinArm64(from: raw, name: name)
            if try MachOImage.isEncrypted(thin, name: name) {
                throw ConvertError.appEncrypted(binaryName: name)
            }
            let converted = try MachOImage.convertToCatalyst(thin, name: name)
            try writeData(converted, to: url, step: "写回 \(name)")
            try setExecutablePermissions(url)
        }

        progress(ConvertProgress(step: .finalize, fraction: 0.62, message: "调整 Info.plist…"))
        BundleTweaks.removeMobileProvision(bundle: bundle)
        try BundleTweaks.normalizeInfoPlist(bundle: bundle)

        let entitlements = try Entitlements.writeTemporary(allowDebugging: options.allowDebugging)
        defer { try? fm.removeItem(at: entitlements) }

        let mainExec = try? MachOWalker.mainExecutableURL(in: bundle)
        for (index, url) in machOs.enumerated() where url != mainExec {
            try Task.checkCancellation()
            let frac = 0.65 + 0.15 * (Double(index) / Double(total))
            progress(ConvertProgress(step: .sign, fraction: frac,
                                     message: "签名 \(url.lastPathComponent)…"))
            try await CodeSigner.sign(machO: url, identity: options.signingIdentity)
        }
        progress(ConvertProgress(step: .sign, fraction: 0.82, message: "整包签名…"))
        try await CodeSigner.signBundle(bundle, identity: options.signingIdentity,
                                        entitlements: entitlements)

        progress(ConvertProgress(step: .finalize, fraction: 0.9, message: "安装到目标位置…"))
        let destination = try install(bundle: bundle, name: identity.name,
                                      into: options.outputDirectory)
        await BundleTweaks.clearQuarantine(destination)

        progress(ConvertProgress(step: .done, fraction: 1.0,
                                 message: "已安装：\(identity.name)"))
        return ConvertedApp(
            bundleID: identity.bundleID,
            displayName: identity.name,
            version: identity.version,
            installedURL: destination,
            signingIdentity: options.signingIdentity,
            machOCount: total
        )
    }

    private static func install(bundle: URL, name: String, into directory: URL) throws -> URL {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            throw ConvertError.fileSystem(step: "创建输出目录", detail: error.localizedDescription)
        }

        let destination = directory.appendingPathComponent("\(name).app", isDirectory: true)

        do {
            if fm.fileExists(atPath: destination.path) {
                _ = try fm.replaceItemAt(destination, withItemAt: bundle)
            } else {
                try fm.moveItem(at: bundle, to: destination)
            }
        } catch {
            do {
                if fm.fileExists(atPath: destination.path) {
                    try fm.removeItem(at: destination)
                }
                try fm.copyItem(at: bundle, to: destination)
            } catch {
                throw ConvertError.fileSystem(step: "安装 App", detail: error.localizedDescription)
            }
        }
        return destination
    }

    private static func readData(_ url: URL, step: String) throws -> Data {
        do { return try Data(contentsOf: url) }
        catch { throw ConvertError.fileSystem(step: step, detail: error.localizedDescription) }
    }

    private static func writeData(_ data: Data, to url: URL, step: String) throws {
        do { try data.write(to: url) }
        catch { throw ConvertError.fileSystem(step: step, detail: error.localizedDescription) }
    }

    private static func setExecutablePermissions(_ url: URL) throws {
        try? FileManager.default.setAttributes(
            [.posixPermissions: 0o755], ofItemAtPath: url.path)
    }
}
