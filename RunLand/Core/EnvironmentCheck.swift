import Foundation

nonisolated enum CheckState: Sendable {
    case ok
    case warning
    case blocking
}

nonisolated struct EnvironmentReport: Sendable {
    let isAppleSilicon: Bool
    let isSIPDisabled: Bool
    let hasFullDiskAccess: Bool

    var architectureState: CheckState { isAppleSilicon ? .ok : .blocking }
    var sipState: CheckState { isSIPDisabled ? .ok : .warning }
    var fullDiskAccessState: CheckState { hasFullDiskAccess ? .ok : .warning }
}

nonisolated enum EnvironmentCheck {

    static func run() async -> EnvironmentReport {
        async let arch = isAppleSilicon()
        async let sip = isSIPDisabled()
        let fda = hasFullDiskAccess()
        return EnvironmentReport(
            isAppleSilicon: await arch,
            isSIPDisabled: await sip,
            hasFullDiskAccess: fda
        )
    }

    static func isAppleSilicon() async -> Bool {
        #if arch(arm64)
        return true
        #else
        let result = try? await ShellRunner.run("/usr/sbin/sysctl", ["-n", "hw.optional.arm64"])
        return result?.standardOutput.trimmingCharacters(in: .whitespacesAndNewlines) == "1"
        #endif
    }

    static func isSIPDisabled() async -> Bool {
        guard let result = try? await ShellRunner.run("/usr/bin/csrutil", ["status"]) else {
            return false
        }
        let text = result.combinedOutput.lowercased()
        return text.contains("disabled") || text.contains("unknown")
    }

    static func hasFullDiskAccess() -> Bool {
        let probe = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/com.apple.TCC/TCC.db")
        return FileManager.default.isReadableFile(atPath: probe.path)
    }
}
