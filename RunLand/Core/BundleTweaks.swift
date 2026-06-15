import Foundation

nonisolated enum BundleTweaks {

    static func appIdentity(bundle: URL) throws -> (bundleID: String, name: String, version: String) {
        let infoURL = bundle.appendingPathComponent("Info.plist")
        guard let data = try? Data(contentsOf: infoURL),
              let plist = try? PropertyListSerialization.propertyList(
                  from: data, options: [], format: nil) as? [String: Any] else {
            throw ConvertError.infoPlist(detail: "无法读取 Info.plist")
        }
        let bundleID = plist["CFBundleIdentifier"] as? String ?? "unknown.bundle.id"
        let name = (plist["CFBundleDisplayName"] as? String)
            ?? (plist["CFBundleName"] as? String)
            ?? bundle.deletingPathExtension().lastPathComponent
        let version = (plist["CFBundleShortVersionString"] as? String)
            ?? (plist["CFBundleVersion"] as? String)
            ?? "0"
        return (bundleID, name, version)
    }

    static func normalizeInfoPlist(bundle: URL) throws {
        let infoURL = bundle.appendingPathComponent("Info.plist")
        guard let data = try? Data(contentsOf: infoURL),
              var plist = try? PropertyListSerialization.propertyList(
                  from: data, options: [], format: nil) as? [String: Any] else {
            throw ConvertError.infoPlist(detail: "无法读取 Info.plist")
        }

        if let minOS = plist["MinimumOSVersion"] as? String,
           let value = Double(minOS), value > 11.0 {
            plist["MinimumOSVersion"] = "11.0"
        } else if plist["MinimumOSVersion"] == nil {
            plist["MinimumOSVersion"] = "11.0"
        }

        do {
            let out = try PropertyListSerialization.data(
                fromPropertyList: plist, format: .xml, options: 0)
            try out.write(to: infoURL, options: .atomic)
        } catch {
            throw ConvertError.infoPlist(detail: error.localizedDescription)
        }
    }

    static func removeMobileProvision(bundle: URL) {
        let provision = bundle.appendingPathComponent("embedded.mobileprovision")
        try? FileManager.default.removeItem(at: provision)
    }

    static func clearQuarantine(_ url: URL) async {
        _ = try? await ShellRunner.run(
            "/usr/bin/xattr",
            ["-dr", "com.apple.quarantine", url.path]
        )
    }
}
