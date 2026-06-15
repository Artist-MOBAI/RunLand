import Foundation

nonisolated enum Entitlements {

    static func writeTemporary(allowDebugging: Bool) throws -> URL {
        var dict: [String: Any] = [
            "com.apple.security.network.client": true,
            "com.apple.security.network.server": true
        ]
        if allowDebugging {
            dict["com.apple.security.get-task-allow"] = true
        }

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("entitlements-\(UUID().uuidString).plist")
        do {
            let data = try PropertyListSerialization.data(
                fromPropertyList: dict, format: .xml, options: 0)
            try data.write(to: url, options: .atomic)
        } catch {
            throw ConvertError.signingFailed(step: "生成 entitlements", detail: error.localizedDescription)
        }
        return url
    }
}
