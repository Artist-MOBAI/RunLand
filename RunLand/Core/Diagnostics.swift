import Foundation

nonisolated struct CrashDiagnosis: Sendable {
    let title: String
    let explanation: String
    let suggestion: String
    let rawExcerpt: String
}

nonisolated enum Diagnostics {

    private static var reportsDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/DiagnosticReports")
    }

    static func latestCrash(executable: String, within seconds: TimeInterval = 300) -> CrashDiagnosis? {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: reportsDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey]
        ) else { return nil }

        let cutoff = Date().addingTimeInterval(-seconds)
        let candidates = entries
            .filter { $0.pathExtension == "ips" }
            .filter { $0.lastPathComponent.hasPrefix(executable + "-") }
            .compactMap { url -> (URL, Date)? in
                let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
                    .contentModificationDate
                guard let date, date >= cutoff else { return nil }
                return (url, date)
            }
            .sorted { $0.1 > $1.1 }

        guard let newest = candidates.first?.0,
              let contents = try? String(contentsOf: newest, encoding: .utf8) else {
            return nil
        }
        return attribute(report: contents)
    }

    static func attribute(report: String) -> CrashDiagnosis {
        let lower = report.lowercased()
        let excerpt = String(report.prefix(800))

        if report.contains("-10671") || lower.contains("fairplay") || lower.contains("set_code_unprotect") {
            return CrashDiagnosis(
                title: "App 仍处于加密状态",
                explanation: "崩溃日志包含 FairPlay/DRM 特征，通常表示 IPA 未解密。",
                suggestion: "换用已解密的 IPA 后重新导入。",
                rawExcerpt: excerpt
            )
        }
        if lower.contains("code signature") || lower.contains("amfi")
            || lower.contains("invalid signature") || lower.contains("codesigning") {
            return CrashDiagnosis(
                title: "签名未被系统放行",
                explanation: "崩溃日志包含代码签名/AMFI 特征。",
                suggestion: "关闭 SIP，或改用有效的开发者证书签名后重试。",
                rawExcerpt: excerpt
            )
        }
        if lower.contains("exc_breakpoint") || lower.contains("sigtrap") {
            return CrashDiagnosis(
                title: "疑似运行环境检测",
                explanation: "启动时触发断点或陷阱，可能是 App 检测到运行环境变化。",
                suggestion: "可尝试其他版本；这类 App 不一定能运行。",
                rawExcerpt: excerpt
            )
        }
        return CrashDiagnosis(
            title: "App 异常退出",
            explanation: "未匹配到已知的崩溃特征。",
            suggestion: "可查看下方崩溃摘要，或更换 IPA 来源/版本重试。",
            rawExcerpt: excerpt
        )
    }
}
