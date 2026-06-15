import Foundation

nonisolated struct IPAPackage: Sendable {
    let ipaURL: URL
    let workDirectory: URL
    let appBundleURL: URL

    static func unpack(ipa ipaURL: URL) async throws -> IPAPackage {
        let fm = FileManager.default
        let work = fm.temporaryDirectory
            .appendingPathComponent("runland-\(UUID().uuidString)", isDirectory: true)
        do {
            try fm.createDirectory(at: work, withIntermediateDirectories: true)
        } catch {
            throw ConvertError.fileSystem(step: "创建临时目录", detail: error.localizedDescription)
        }

        let result = try await ShellRunner.run(
            "/usr/bin/ditto",
            ["-x", "-k", ipaURL.path, work.path]
        )
        guard result.succeeded else {
            try? fm.removeItem(at: work)
            throw ConvertError.invalidIPA(detail: "解压失败（ditto 退出码 \(result.exitCode)）")
        }

        let payload = work.appendingPathComponent("Payload", isDirectory: true)
        guard let app = Self.firstAppBundle(in: payload, fileManager: fm) else {
            try? fm.removeItem(at: work)
            throw ConvertError.invalidIPA(detail: "在 Payload/ 中找不到 .app")
        }

        return IPAPackage(ipaURL: ipaURL, workDirectory: work, appBundleURL: app)
    }

    func cleanUp() {
        try? FileManager.default.removeItem(at: workDirectory)
    }

    private static func firstAppBundle(in payload: URL, fileManager fm: FileManager) -> URL? {
        guard let entries = try? fm.contentsOfDirectory(
            at: payload,
            includingPropertiesForKeys: [.isDirectoryKey]
        ) else { return nil }
        return entries.first { $0.pathExtension == "app" }
    }
}
