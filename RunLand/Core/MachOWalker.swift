import Foundation

nonisolated enum MachOWalker {

    static func machOFiles(in bundle: URL) throws -> [URL] {
        let fm = FileManager.default
        guard
            let enumerator = fm.enumerator(
                at: bundle,
                includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey]
            )
        else {
            throw ConvertError.fileSystem(
                step: "遍历 App", detail: "无法枚举 \(bundle.lastPathComponent)")
        }

        var found: [URL] = []
        for case let url as URL in enumerator {
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard values?.isRegularFile == true, (values?.fileSize ?? 0) > 4 else { continue }

            let ext = url.pathExtension.lowercased()
            if !ext.isEmpty, ext != "dylib" { continue }

            guard let handle = try? FileHandle(forReadingFrom: url) else { continue }
            defer { try? handle.close() }
            guard let magic = try? handle.read(upToCount: 4), magic.count == 4 else { continue }
            if MachOImage.isMachO(magic: magic) {
                found.append(url)
            }
        }

        let mainExecutable = try? Self.mainExecutableURL(in: bundle)
        return found.sorted { lhs, rhs in
            if lhs == mainExecutable { return false }
            if rhs == mainExecutable { return true }
            return lhs.pathComponents.count > rhs.pathComponents.count
        }
    }

    static func mainExecutableURL(in bundle: URL) throws -> URL {
        let infoURL = bundle.appendingPathComponent("Info.plist")
        guard let data = try? Data(contentsOf: infoURL),
            let plist = try? PropertyListSerialization.propertyList(
                from: data, options: [], format: nil) as? [String: Any],
            let name = plist["CFBundleExecutable"] as? String
        else {
            throw ConvertError.infoPlist(detail: "缺少 CFBundleExecutable")
        }
        return bundle.appendingPathComponent(name)
    }
}
