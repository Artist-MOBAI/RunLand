import Foundation

nonisolated struct ConvertedAppRecord: Codable, Identifiable, Sendable, Hashable {
    var id: String { bundleID }
    let bundleID: String
    let displayName: String
    let version: String
    let installedPath: String
    let signingDescription: String
    let machOCount: Int
    let convertedAt: Date

    init(bundleID: String, displayName: String, version: String, installedPath: String,
         signingDescription: String, machOCount: Int, convertedAt: Date) {
        self.bundleID = bundleID
        self.displayName = displayName
        self.version = version
        self.installedPath = installedPath
        self.signingDescription = signingDescription
        self.machOCount = machOCount
        self.convertedAt = convertedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        bundleID = try c.decode(String.self, forKey: .bundleID)
        displayName = try c.decode(String.self, forKey: .displayName)
        version = try c.decodeIfPresent(String.self, forKey: .version) ?? "0"
        installedPath = try c.decode(String.self, forKey: .installedPath)
        signingDescription = try c.decode(String.self, forKey: .signingDescription)
        machOCount = try c.decode(Int.self, forKey: .machOCount)
        convertedAt = try c.decode(Date.self, forKey: .convertedAt)
    }

    var installedURL: URL { URL(fileURLWithPath: installedPath) }

    var dataContainerURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Containers/\(bundleID)")
    }
}

nonisolated enum LibraryStore {

    private static var storeURL: URL {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/com.mobai.RunLand")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("library.json")
    }

    static func load() -> [ConvertedAppRecord] {
        guard let data = try? Data(contentsOf: storeURL),
              let records = try? JSONDecoder().decode([ConvertedAppRecord].self, from: data) else {
            return []
        }
        return records.filter { FileManager.default.fileExists(atPath: $0.installedPath) }
    }

    static func save(_ records: [ConvertedAppRecord]) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(records) else { return }
        try? data.write(to: storeURL, options: .atomic)
    }

    static func upsert(_ record: ConvertedAppRecord, into records: [ConvertedAppRecord]) -> [ConvertedAppRecord] {
        var copy = records.filter { $0.bundleID != record.bundleID }
        copy.append(record)
        copy.sort { $0.convertedAt > $1.convertedAt }
        save(copy)
        return copy
    }

    static func uninstall(_ record: ConvertedAppRecord, removeData: Bool) {
        try? FileManager.default.removeItem(at: record.installedURL)
        if removeData {
            try? FileManager.default.removeItem(at: record.dataContainerURL)
        }
    }

    static func dataContainerSize(_ record: ConvertedAppRecord) -> Int64 {
        let url = record.dataContainerURL
        guard let enumerator = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .fileSizeKey]
        ) else { return 0 }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            let values = try? fileURL.resourceValues(
                forKeys: [.totalFileAllocatedSizeKey, .fileSizeKey])
            total += Int64(values?.totalFileAllocatedSize ?? values?.fileSize ?? 0)
        }
        return total
    }
}
