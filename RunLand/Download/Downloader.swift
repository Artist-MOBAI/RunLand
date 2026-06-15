import CryptoKit
import Foundation

nonisolated enum Downloader {

    static func download(
        request: DownloadRequest,
        progress: @Sendable @escaping (Double) -> Void
    ) async throws -> URL {
        var urlRequest = URLRequest(url: request.url)
        for (field, value) in request.headers {
            urlRequest.setValue(value, forHTTPHeaderField: field)
        }

        let monitor = ProgressMonitor(onProgress: progress)
        let downloaded: URL
        do {
            (downloaded, _) = try await URLSession.shared.download(
                for: urlRequest, delegate: monitor)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw ConvertError.fileSystem(step: "下载 IPA", detail: error.localizedDescription)
        }

        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("download-\(UUID().uuidString).ipa")
        try? FileManager.default.removeItem(at: destination)
        do {
            try FileManager.default.moveItem(at: downloaded, to: destination)
        } catch {
            throw ConvertError.fileSystem(step: "下载 IPA", detail: error.localizedDescription)
        }

        if let checksum = request.checksum, !checksum.isEmpty {
            guard let digest = sha256(of: destination),
                digest.caseInsensitiveCompare(checksum) == .orderedSame
            else {
                try? FileManager.default.removeItem(at: destination)
                throw ConvertError.invalidIPA(detail: "校验和不匹配（文件可能损坏或被篡改）")
            }
        }
        return destination
    }

    private static func sha256(of fileURL: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try? handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

private final class ProgressMonitor: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let onProgress: @Sendable (Double) -> Void
    private var observation: NSKeyValueObservation?

    init(onProgress: @escaping @Sendable (Double) -> Void) {
        self.onProgress = onProgress
    }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        observation = task.progress.observe(\.fractionCompleted, options: [.new]) {
            [onProgress] progress, _ in
            onProgress(min(1.0, progress.fractionCompleted))
        }
    }
}
