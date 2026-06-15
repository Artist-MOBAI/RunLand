import Foundation

nonisolated struct ShellResult: Sendable {
    let exitCode: Int32
    let standardOutput: String
    let standardError: String

    var combinedOutput: String {
        [standardOutput, standardError]
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    var succeeded: Bool { exitCode == 0 }
}

nonisolated enum ShellRunner {

    static func run(
        _ launchPath: String,
        _ arguments: [String]
    ) async throws -> ShellResult {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory
        let outURL = tmp.appendingPathComponent("sh-out-\(UUID().uuidString)")
        let errURL = tmp.appendingPathComponent("sh-err-\(UUID().uuidString)")
        fm.createFile(atPath: outURL.path, contents: nil)
        fm.createFile(atPath: errURL.path, contents: nil)

        guard let outHandle = try? FileHandle(forWritingTo: outURL),
            let errHandle = try? FileHandle(forWritingTo: errURL)
        else {
            throw ConvertError.fileSystem(step: "运行命令", detail: "无法创建临时输出文件")
        }

        defer {
            try? outHandle.close()
            try? errHandle.close()
            try? fm.removeItem(at: outURL)
            try? fm.removeItem(at: errURL)
        }

        let exitCode: Int32 = try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: launchPath)
            process.arguments = arguments
            process.standardOutput = outHandle
            process.standardError = errHandle
            process.terminationHandler = { proc in
                continuation.resume(returning: proc.terminationStatus)
            }
            do {
                try process.run()
            } catch {
                continuation.resume(throwing: error)
            }
        }

        let outData = (try? Data(contentsOf: outURL)) ?? Data()
        let errData = (try? Data(contentsOf: errURL)) ?? Data()
        return ShellResult(
            exitCode: exitCode,
            standardOutput: String(decoding: outData, as: UTF8.self),
            standardError: String(decoding: errData, as: UTF8.self)
        )
    }
}
