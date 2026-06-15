import Foundation

nonisolated struct SourceID: Codable, Hashable, Sendable, Identifiable {
    let rawValue: String
    var id: String { rawValue }

    init(_ rawValue: String) {
        self.rawValue = rawValue
    }
}

nonisolated struct SourceCapabilities: OptionSet, Sendable, Codable, Hashable {
    let rawValue: Int

    static let pagination = SourceCapabilities(rawValue: 1 << 0)
    static let searchIndex = SourceCapabilities(rawValue: 1 << 1)
    static let richMetadata = SourceCapabilities(rawValue: 1 << 2)
    static let multipleFiles = SourceCapabilities(rawValue: 1 << 3)
}

nonisolated struct ProviderApp: Identifiable, Hashable, Sendable {
    var id: String { "\(providerID.rawValue):\(nativeID)" }
    let providerID: SourceID
    let nativeID: String
    let appStoreID: String?
    let bundleID: String
    let name: String
    let version: String
    let iconURL: String?
}

nonisolated struct ProviderAppPage: Sendable {
    let apps: [ProviderApp]
    let nextPage: Int?
}

nonisolated struct CatalogApp: Identifiable, Hashable, Sendable {
    var id: String { identity }
    let identity: String
    let bundleID: String
    let appStoreID: String?
    let name: String
    let version: String
    let iconURL: String?
    let preferredProviderID: SourceID
    let sourceCount: Int
    let offerCount: Int
    let summaryFlags: SummaryFlags

    struct SummaryFlags: OptionSet, Sendable, Hashable {
        let rawValue: Int

        static let hasDirect = SummaryFlags(rawValue: 1 << 0)
        static let hasTurnstile = SummaryFlags(rawValue: 1 << 1)
        static let hasLoginRequired = SummaryFlags(rawValue: 1 << 2)
        static let hasPremium = SummaryFlags(rawValue: 1 << 3)
    }
}

nonisolated struct AppVersion: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let releaseNotes: String?
    let createdAt: Date?
}

nonisolated struct SimilarApp: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let iconURL: String?
    let version: String?
}

nonisolated struct AppMetadata: Hashable, Sendable {
    let bundleID: String
    let name: String
    let description: String?
    let iconURL: String?
    let publisher: String?
    let score: Double?
    let reviewsCount: Int?
    let tags: [String]
    let regions: [String]
    let screenshots: [String]
    let ipadScreenshots: [String]
    let fileSizeBytes: Int64?
    let releaseDate: Date?
    let latestVersion: String?
    let minimumOSVersion: String?
    let supportedDevices: [String]
    let supportedLanguages: [String]
    let versionHistory: [AppVersion]
    let similarApps: [SimilarApp]

    var allScreenshots: [String] {
        screenshots.isEmpty ? ipadScreenshots : screenshots
    }
}

nonisolated struct ProviderOffer: Identifiable, Hashable, Sendable {
    var id: String {
        [providerID.rawValue, app.bundleID, version, fileID ?? directURL?.absoluteString ?? app.nativeID]
            .compactMap { $0 }
            .joined(separator: "|")
    }

    let providerID: SourceID
    let providerName: String
    let app: ProviderApp
    let version: String
    let fileID: String?
    let fileSizeBytes: Int64?
    let checksum: String?
    let storageProvider: String?
    let directURL: URL?
    let requirement: Requirement
    let trustLevel: TrustLevel
    let lastValidatedAt: Date?

    enum Requirement: String, Codable, Sendable, Hashable {
        case direct
        case turnstile
        case login
        case premium
        case unavailable
    }

    enum TrustLevel: String, Codable, Sendable, Hashable {
        case officialPreset
        case community
        case userAdded
    }
}

nonisolated struct DownloadRequest: Hashable, Sendable {
    let url: URL
    var headers: [String: String] = [:]
    var checksum: String?

    init(url: URL, headers: [String: String] = [:], checksum: String? = nil) {
        self.url = url
        self.headers = headers
        self.checksum = checksum
    }
}

nonisolated struct TurnstileChallenge: Hashable, Sendable {
    let url: URL
    let expectedFilename: String
    let checksum: String?
    var referer: URL?
}

nonisolated enum DownloadIntent: Hashable, Sendable {
    case direct(DownloadRequest)
    case needsClearance(TurnstileChallenge)
    case needsLogin(String)
    case rateLimited(String)
    case premiumOnly(String)
    case unsupported(String)

    var actionTitle: String {
        switch self {
        case .direct:
            "获取"
        case .needsClearance:
            "验证后获取"
        case .needsLogin:
            "需要登录"
        case .rateLimited:
            "今日额度已用尽"
        case .premiumOnly:
            "Premier 链接"
        case .unsupported:
            "暂不可用"
        }
    }
}

nonisolated protocol SourceProvider: Sendable {
    var id: SourceID { get }
    var displayName: String { get }
    var capabilities: SourceCapabilities { get }

    func search(_ query: String?, page: Int) async throws -> ProviderAppPage
    func detail(for offer: ProviderOffer) async throws -> AppMetadata
    func offers(for app: ProviderApp) async throws -> [ProviderOffer]
    func resolveDownload(_ offer: ProviderOffer) async throws -> DownloadIntent
}

nonisolated struct SourceApp: Decodable, Sendable, Hashable, Identifiable {
    let bundleID: String
    let name: String
    let version: String
    let itunesLookup: String?
    let link: String
    let checksum: String?

    var id: String { bundleID }

    private enum CodingKeys: String, CodingKey {
        case bundleID, id, name, version, itunesLookup, link, checksum
    }

    init(bundleID: String, name: String, version: String, itunesLookup: String?, link: String, checksum: String?) {
        self.bundleID = bundleID
        self.name = name
        self.version = version
        self.itunesLookup = itunesLookup
        self.link = link
        self.checksum = checksum
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        bundleID = try c.decodeIfPresent(String.self, forKey: .bundleID)
            ?? c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        version = (try? c.decode(String.self, forKey: .version)) ?? "0"
        itunesLookup = try c.decodeIfPresent(String.self, forKey: .itunesLookup)
        link = try c.decode(String.self, forKey: .link)
        checksum = try c.decodeIfPresent(String.self, forKey: .checksum)
    }

    var isLookupEndpoint: Bool {
        guard let lookup = itunesLookup?.lowercased(), !lookup.isEmpty else { return false }
        return lookup.contains("/lookup") || lookup.contains("itunes.apple.com")
    }

    var directArtworkURL: String? {
        guard let lookup = itunesLookup, !lookup.isEmpty, !isLookupEndpoint else { return nil }
        let lower = lookup.lowercased()
        let isImage = lower.contains("mzstatic") || [".png", ".jpg", ".jpeg", ".webp"]
            .contains(where: lower.hasSuffix)
        return isImage ? lookup : nil
    }
}

nonisolated struct Source: Codable, Sendable, Hashable, Identifiable {
    var id = UUID()
    var url: String
    var name: String
    var isEnabled = true
}

nonisolated enum SourceStatus: Sendable, Equatable {
    case unresolved, resolving, valid(appCount: Int), badURL, badJSON, unreachable
}

nonisolated struct ResolvedSource: Sendable {
    let source: Source
    let status: SourceStatus
    let apps: [SourceApp]
}

nonisolated enum SourceStore {

    static let presets: [Source] = [
        Source(url: "https://decrypt.day/library", name: "decrypt.day"),
        Source(url: "https://ipa.decrypt.day", name: "ipa.decrypt.day")
    ]

    private static var dir: URL {
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/com.mobai.RunLand")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    private static var storeURL: URL { dir.appendingPathComponent("sources.json") }
    private static var seededFlagURL: URL { dir.appendingPathComponent(".sources-seeded") }

    static func load() -> [Source] {
        if let data = try? Data(contentsOf: storeURL),
           let sources = try? JSONDecoder().decode([Source].self, from: data) {
            return sources
        }
        let fm = FileManager.default
        if !fm.fileExists(atPath: seededFlagURL.path) {
            fm.createFile(atPath: seededFlagURL.path, contents: nil)
            save(presets)
            return presets
        }
        return []
    }

    static func save(_ sources: [Source]) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(sources) else { return }
        try? data.write(to: storeURL, options: .atomic)
    }

    static func resolve(_ source: Source) async -> ResolvedSource {
        guard let url = URL(string: source.url) else {
            return ResolvedSource(source: source, status: .badURL, apps: [])
        }
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.timeoutInterval = 20

        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            return ResolvedSource(source: source, status: .unreachable, apps: [])
        }
        guard let apps = parse(data) else {
            return ResolvedSource(source: source, status: .badJSON, apps: [])
        }
        var named = source
        if let remoteName = parseName(data), !remoteName.isEmpty { named.name = remoteName }
        return ResolvedSource(source: named, status: .valid(appCount: apps.count), apps: apps)
    }

    private struct Wrapped: Decodable { let name: String?; let data: [SourceApp] }

    private struct AltStoreWrapped: Decodable {
        let name: String?
        let apps: [AltStoreApp]
    }

    private struct AltStoreApp: Decodable {
        let name: String
        let bundleIdentifier: String
        let version: String?
        let downloadURL: String?
        let iconURL: String?
        let localizedDescription: String?
        let versions: [AltStoreVersion]?
    }

    private struct AltStoreVersion: Decodable {
        let version: String
        let downloadURL: String
        let size: Int64?
        let localizedDescription: String?
    }

    private static func parse(_ data: Data) -> [SourceApp]? {
        let decoder = JSONDecoder()
        if let wrapped = try? decoder.decode(Wrapped.self, from: data) { return wrapped.data }
        if let alt = try? decoder.decode(AltStoreWrapped.self, from: data) {
            return alt.apps.compactMap { app in
                let latest = app.versions?.first
                let link = latest?.downloadURL ?? app.downloadURL
                guard let link, !link.isEmpty else { return nil }
                return SourceApp(
                    bundleID: app.bundleIdentifier,
                    name: app.name,
                    version: latest?.version ?? app.version ?? "0",
                    itunesLookup: app.iconURL,
                    link: link,
                    checksum: nil
                )
            }
        }
        return try? decoder.decode([SourceApp].self, from: data)
    }

    private static func parseName(_ data: Data) -> String? {
        (try? JSONDecoder().decode(Wrapped.self, from: data))?.name
    }
}

nonisolated struct ITunesMetadata: Sendable, Hashable {
    let artworkURL: String?
    let fileSizeBytes: String?
    let description: String?
    let screenshotURLs: [String]
    let sellerName: String?
    let averageUserRating: Double?
}

nonisolated enum ITunesLookup {
    private actor Cache {
        var storage: [String: ITunesMetadata] = [:]
        func get(_ key: String) -> ITunesMetadata? { storage[key] }
        func set(_ key: String, _ value: ITunesMetadata) { storage[key] = value }
    }
    private static let cache = Cache()

    private struct Response: Decodable {
        let results: [Entry]
        struct Entry: Decodable {
            let artworkUrl512: String?
            let artworkUrl100: String?
            let fileSizeBytes: String?
            let description: String?
            let screenshotUrls: [String]?
            let sellerName: String?
            let averageUserRating: Double?
        }
    }

    static func metadata(for lookupURL: String) async -> ITunesMetadata? {
        if let cached = await cache.get(lookupURL) { return cached }
        guard let url = URL(string: lookupURL),
              let (data, _) = try? await URLSession.shared.data(from: url),
              let entry = (try? JSONDecoder().decode(Response.self, from: data))?.results.first else {
            return nil
        }
        let meta = ITunesMetadata(
            artworkURL: entry.artworkUrl512 ?? entry.artworkUrl100,
            fileSizeBytes: entry.fileSizeBytes,
            description: entry.description,
            screenshotURLs: entry.screenshotUrls ?? [],
            sellerName: entry.sellerName,
            averageUserRating: entry.averageUserRating
        )
        await cache.set(lookupURL, meta)
        return meta
    }
}

nonisolated enum SvelteDevalue {
    static func unflatten(_ data: Data) -> Any? {
        guard let root = try? JSONSerialization.jsonObject(with: data) else { return nil }
        return unflatten(root)
    }

    static func unflatten(_ string: String) -> Any? {
        guard let data = string.data(using: .utf8) else { return nil }
        return unflatten(data)
    }

    static func unflatten(_ root: Any) -> Any? {
        guard let pool = root as? [Any], !pool.isEmpty else { return root }

        final class Resolver {
            let pool: [Any]
            var resolving = Set<Int>()

            init(pool: [Any]) {
                self.pool = pool
            }

            func resolveReference(_ index: Int) -> Any? {
                guard index >= 0, index < pool.count, !resolving.contains(index) else { return nil }
                resolving.insert(index)
                defer { resolving.remove(index) }
                return resolvePoolValue(pool[index])
            }

            private func resolvePoolValue(_ value: Any) -> Any {
                if let dict = value as? [String: Any] {
                    var resolved: [String: Any] = [:]
                    for (key, raw) in dict {
                        if let ref = raw as? Int, let value = resolveReference(ref) {
                            resolved[key] = value
                        } else {
                            resolved[key] = resolvePoolValue(raw)
                        }
                    }
                    return resolved
                }
                if let array = value as? [Any] {
                    return array.compactMap { raw -> Any? in
                        if let ref = raw as? Int { return resolveReference(ref) }
                        return resolvePoolValue(raw)
                    }
                }
                return value
            }
        }

        return Resolver(pool: pool).resolveReference(0)
    }
}

extension Dictionary where Key == String, Value == Any {
    nonisolated func string(_ key: String) -> String? {
        self[key] as? String
    }

    nonisolated func int(_ key: String) -> Int? {
        if let int = self[key] as? Int { return int }
        if let number = self[key] as? NSNumber { return number.intValue }
        if let string = self[key] as? String { return Int(string) }
        return nil
    }

    nonisolated func int64(_ key: String) -> Int64? {
        if let int = self[key] as? Int { return Int64(int) }
        if let int64 = self[key] as? Int64 { return int64 }
        if let number = self[key] as? NSNumber { return number.int64Value }
        if let string = self[key] as? String { return Int64(string) }
        return nil
    }

    nonisolated func double(_ key: String) -> Double? {
        if let double = self[key] as? Double { return double }
        if let number = self[key] as? NSNumber { return number.doubleValue }
        if let string = self[key] as? String { return Double(string) }
        return nil
    }

    nonisolated func bool(_ key: String) -> Bool? {
        if let bool = self[key] as? Bool { return bool }
        if let number = self[key] as? NSNumber { return number.boolValue }
        return nil
    }

    nonisolated func stringArray(_ key: String) -> [String] {
        (self[key] as? [Any])?.compactMap { $0 as? String } ?? []
    }

    nonisolated func dict(_ key: String) -> [String: Any]? {
        self[key] as? [String: Any]
    }

    nonisolated func dictArray(_ key: String) -> [[String: Any]] {
        self[key] as? [[String: Any]] ?? []
    }
}

nonisolated struct JSONFeedProvider: SourceProvider {
    let source: Source
    let apps: [SourceApp]

    nonisolated var id: SourceID { SourceID(source.id.uuidString) }
    nonisolated var displayName: String { source.name }
    nonisolated var capabilities: SourceCapabilities { [] }

    func search(_ query: String?, page: Int) async throws -> ProviderAppPage {
        let normalized = query?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let filtered = normalized.isEmpty ? apps : apps.filter {
            $0.name.localizedCaseInsensitiveContains(normalized)
            || $0.bundleID.localizedCaseInsensitiveContains(normalized)
        }
        return ProviderAppPage(apps: filtered.map(providerApp), nextPage: nil)
    }

    func detail(for offer: ProviderOffer) async throws -> AppMetadata {
        let app = offer.app
        if let sourceApp = apps.first(where: { $0.bundleID == app.bundleID }) {
            if let artwork = sourceApp.directArtworkURL {
                return AppMetadata(
                    bundleID: app.bundleID,
                    name: app.name,
                    description: nil,
                    iconURL: artwork,
                    publisher: displayName,
                    score: nil,
                    reviewsCount: nil,
                    tags: [],
                    regions: [],
                    screenshots: [],
                    ipadScreenshots: [],
                    fileSizeBytes: offer.fileSizeBytes,
                    releaseDate: nil,
                    latestVersion: app.version,
                    minimumOSVersion: nil,
                    supportedDevices: [],
                    supportedLanguages: [],
                    versionHistory: [AppVersion(id: app.version, name: app.version, releaseNotes: nil, createdAt: nil)],
                    similarApps: []
                )
            }
            if sourceApp.isLookupEndpoint, let lookup = sourceApp.itunesLookup,
               let meta = await ITunesLookup.metadata(for: lookup) {
                return AppMetadata(
                    bundleID: app.bundleID,
                    name: app.name,
                    description: meta.description,
                    iconURL: meta.artworkURL,
                    publisher: meta.sellerName,
                    score: meta.averageUserRating,
                    reviewsCount: nil,
                    tags: [],
                    regions: [],
                    screenshots: meta.screenshotURLs,
                    ipadScreenshots: [],
                    fileSizeBytes: meta.fileSizeBytes.flatMap(Int64.init),
                    releaseDate: nil,
                    latestVersion: app.version,
                    minimumOSVersion: nil,
                    supportedDevices: [],
                    supportedLanguages: [],
                    versionHistory: [AppVersion(id: app.version, name: app.version, releaseNotes: nil, createdAt: nil)],
                    similarApps: []
                )
            }
        }
        return AppMetadata.empty(app: app, providerName: displayName, offer: offer)
    }

    func offers(for app: ProviderApp) async throws -> [ProviderOffer] {
        guard let sourceApp = apps.first(where: { $0.bundleID == app.bundleID }),
              let url = URL(string: sourceApp.link) else {
            return []
        }
        return [
            ProviderOffer(
                providerID: id,
                providerName: displayName,
                app: app,
                version: sourceApp.version,
                fileID: nil,
                fileSizeBytes: nil,
                checksum: sourceApp.checksum,
                storageProvider: url.host,
                directURL: url,
                requirement: .direct,
                trustLevel: source.url.contains("decrypt.day") ? .officialPreset : .community,
                lastValidatedAt: nil
            )
        ]
    }

    func resolveDownload(_ offer: ProviderOffer) async throws -> DownloadIntent {
        guard let url = offer.directURL else {
            return .unsupported("此 JSON 源没有可用直链。")
        }
        return .direct(DownloadRequest(url: url, checksum: offer.checksum))
    }

    private func providerApp(_ app: SourceApp) -> ProviderApp {
        ProviderApp(
            providerID: id,
            nativeID: app.link,
            appStoreID: app.itunesLookup.flatMap(Self.appStoreID(from:)),
            bundleID: app.bundleID,
            name: app.name,
            version: app.version,
            iconURL: app.directArtworkURL
        )
    }

    private static func appStoreID(from lookup: String) -> String? {
        guard let components = URLComponents(string: lookup),
              let raw = components.queryItems?.first(where: { $0.name == "id" })?.value else {
            return nil
        }
        return raw.hasPrefix("id") ? raw : "id\(raw)"
    }
}

extension AppMetadata {
    nonisolated static func empty(app: ProviderApp, providerName: String, offer: ProviderOffer?) -> AppMetadata {
        AppMetadata(
            bundleID: app.bundleID,
            name: app.name,
            description: nil,
            iconURL: app.iconURL,
            publisher: providerName,
            score: nil,
            reviewsCount: nil,
            tags: [],
            regions: [],
            screenshots: [],
            ipadScreenshots: [],
            fileSizeBytes: offer?.fileSizeBytes,
            releaseDate: nil,
            latestVersion: app.version,
            minimumOSVersion: nil,
            supportedDevices: [],
            supportedLanguages: [],
            versionHistory: [AppVersion(id: app.version, name: app.version, releaseNotes: nil, createdAt: nil)],
            similarApps: []
        )
    }
}
