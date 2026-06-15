import Foundation

nonisolated struct DecryptDayProvider: SourceProvider {
    let id = SourceID("decrypt.day")
    let displayName = "decrypt.day"
    let capabilities: SourceCapabilities = [.pagination, .searchIndex, .richMetadata, .multipleFiles]

    private static let baseURL = URL(string: "https://decrypt.day")!
    private static let cdnURL = URL(string: "https://cdn.decrypt.day")!
    private static var browserUA: String { DecryptDayWeb.userAgent }
    private static let playCoverUA = "PlayCover/3.0 CFNetwork/1494.0.7 Darwin/23.4.0"
    private static let cache = Cache()

    func search(_ query: String?, page: Int) async throws -> ProviderAppPage {
        let trimmed = query?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let listings: [Listing]
        let nextPage: Int?
        if trimmed.isEmpty {
            let result = try await listingsPage(page)
            listings = result.items
            nextPage = result.isMax ? nil : page + 1
        } else {
            let index = try await searchIndex()
            let matches = index.filter { item in
                item.searchable.localizedCaseInsensitiveContains(trimmed)
            }
            let perPage = 24
            let start = max(0, (page - 1) * perPage)
            listings = Array(matches.dropFirst(start).prefix(perPage)).map(\.listing)
            nextPage = start + perPage < matches.count ? page + 1 : nil
        }

        let apps = listings.map { listing in
            ProviderApp(
                providerID: id,
                nativeID: listing.appStoreID,
                appStoreID: listing.appStoreID,
                bundleID: listing.appStoreID,
                name: listing.name,
                version: listing.version,
                iconURL: listing.iconURL
            )
        }
        return ProviderAppPage(apps: apps, nextPage: nextPage)
    }

    func detail(for offer: ProviderOffer) async throws -> AppMetadata {
        let detail = try await detail(appStoreID: offer.app.appStoreID ?? offer.app.nativeID)
        return detail.metadata(offer: offer)
    }

    func offers(for app: ProviderApp) async throws -> [ProviderOffer] {
        let detail = try await detail(appStoreID: app.appStoreID ?? app.nativeID)
        let version = detail.latestVersion?.name ?? app.version
        let files = try await files(appStoreID: detail.appStoreID, cuid: detail.cuid, version: version)
        let token = try? await gameToken(appStoreID: detail.appStoreID, bundleID: detail.bundleID, version: version)
        return files.map { file in
            let requirement: ProviderOffer.Requirement
            let directURL: URL?
            if let token {
                requirement = .direct
                directURL = token
            } else if file.loginRequired {
                requirement = .login
                directURL = nil
            } else if file.premium {
                requirement = .premium
                directURL = nil
            } else {
                requirement = .turnstile
                directURL = nil
            }
            return ProviderOffer(
                providerID: id,
                providerName: displayName,
                app: detail.providerApp(providerID: id),
                version: version,
                fileID: file.id,
                fileSizeBytes: file.fileSizeBytes,
                checksum: file.checksum?.isEmpty == true ? nil : file.checksum,
                storageProvider: file.storageProvider,
                directURL: directURL,
                requirement: requirement,
                trustLevel: .officialPreset,
                lastValidatedAt: nil
            )
        }.sorted(by: offerSort)
    }

    func resolveDownload(_ offer: ProviderOffer) async throws -> DownloadIntent {
        switch offer.requirement {
        case .direct:
            guard let url = offer.directURL else {
                return .unsupported("该来源没有可用下载链接。")
            }
            return .direct(DownloadRequest(
                url: url,
                headers: ["User-Agent": Self.playCoverUA],
                checksum: offer.checksum
            ))
        case .turnstile:
            guard let appID = offer.app.appStoreID, let fileID = offer.fileID else {
                return .unsupported("该来源缺少验证参数。")
            }
            let appPage = Self.baseURL
                .appendingPathComponent("app")
                .appendingPathComponent(appID)
            let url = appPage
                .appendingPathComponent("dl")
                .appendingPathComponent(fileID)
            let filename = "\(offer.app.bundleID)_\(offer.version)_und3fined.ipa"
            return .needsClearance(TurnstileChallenge(
                url: url,
                expectedFilename: filename,
                checksum: offer.checksum,
                referer: appPage
            ))
        case .login:
            return .needsLogin("该文件需要登录 decrypt.day 后才能获取。")
        case .premium:
            return .premiumOnly("该文件是 Premier 链接。")
        case .unavailable:
            return .unsupported("该文件暂不可用。")
        }
    }
}

private extension DecryptDayProvider {
    struct Listing: Sendable, Hashable {
        let appStoreID: String
        let name: String
        let iconURL: String?
        let updatedAt: Int?
        let version: String
    }

    struct SearchItem: Sendable {
        let listing: Listing
        let publisher: String
        let tags: [String]

        nonisolated var searchable: String {
            ([listing.appStoreID, listing.name, publisher] + tags).joined(separator: " ")
        }
    }

    struct PageResult: Sendable {
        let items: [Listing]
        let isMax: Bool
    }

    struct FileEntry: Sendable {
        let id: String
        let fileSizeBytes: Int64?
        let storageProvider: String?
        let checksum: String?
        let premium: Bool
        let loginRequired: Bool
    }

    struct Detail: Sendable {
        let cuid: String
        let appStoreID: String
        let bundleID: String
        let name: String
        let description: String?
        let iconURL: String?
        let publisher: String?
        let score: Double?
        let reviews: Int?
        let tags: [String]
        let regions: [String]
        let screenshots: [String]
        let ipadScreenshots: [String]
        let fileSizeBytes: Int64?
        let minimumOSVersion: String?
        let supportedDevices: [String]
        let supportedLanguages: [String]
        let released: Date?
        let latestVersion: AppVersion?
        let versions: [AppVersion]
        let similarApps: [SimilarApp]

        nonisolated func providerApp(providerID: SourceID) -> ProviderApp {
            ProviderApp(
                providerID: providerID,
                nativeID: cuid,
                appStoreID: appStoreID,
                bundleID: bundleID,
                name: name,
                version: latestVersion?.name ?? "0",
                iconURL: iconURL
            )
        }

        nonisolated func metadata(offer: ProviderOffer) -> AppMetadata {
            AppMetadata(
                bundleID: bundleID,
                name: name,
                description: description,
                iconURL: iconURL,
                publisher: publisher,
                score: score,
                reviewsCount: reviews,
                tags: tags,
                regions: regions,
                screenshots: screenshots,
                ipadScreenshots: ipadScreenshots,
                fileSizeBytes: offer.fileSizeBytes ?? fileSizeBytes,
                releaseDate: released,
                latestVersion: latestVersion?.name,
                minimumOSVersion: minimumOSVersion,
                supportedDevices: supportedDevices,
                supportedLanguages: supportedLanguages,
                versionHistory: versions,
                similarApps: similarApps
            )
        }
    }

    actor Cache {
        var details: [String: Detail] = [:]
        var index: [SearchItem]?
        var gameTokens: [String: URL]?

        func detail(_ key: String) -> Detail? { details[key] }
        func setDetail(_ value: Detail, for key: String) { details[key] = value }
        func cachedIndex() -> [SearchItem]? { index }
        func setIndex(_ value: [SearchItem]) { index = value }
        func cachedTokens() -> [String: URL]? { gameTokens }
        func setTokens(_ value: [String: URL]) { gameTokens = value }
    }

    func listingsPage(_ page: Int) async throws -> PageResult {
        let url = Self.baseURL
            .appendingPathComponent("apps")
            .appendingPathComponent("__data.json")
            .appending(queryItems: [URLQueryItem(name: "page", value: String(page))])
        let data = try await Self.data(url: url, userAgent: Self.browserUA)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let nodes = json["nodes"] as? [Any] else {
            throw ConvertError.invalidIPA(detail: "decrypt.day 目录响应格式已变化")
        }
        for case let node as [String: Any] in nodes {
            guard let pool = node["data"] as? [Any],
                  let root = SvelteDevalue.unflatten(pool) as? [String: Any],
                  let apps = root["apps"] as? [[String: Any]] else { continue }
            return PageResult(
                items: apps.compactMap(Self.listing),
                isMax: root.bool("isMax") ?? true
            )
        }
        return PageResult(items: [], isMax: true)
    }

    func searchIndex() async throws -> [SearchItem] {
        if let cached = await Self.cache.cachedIndex() { return cached }
        let url = Self.cdnURL
            .appendingPathComponent("resources")
            .appendingPathComponent("apps")
            .appendingPathComponent("indexed.json")
        let data = try await Self.data(url: url, userAgent: Self.browserUA)
        guard let raw = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw ConvertError.invalidIPA(detail: "decrypt.day 搜索索引格式已变化")
        }
        let items = raw.compactMap { item -> SearchItem? in
            guard let id = item.string("i"),
                  let name = item.string("n") else { return nil }
            let listing = Listing(
                appStoreID: id,
                name: name,
                iconURL: nil,
                updatedAt: item.int("u"),
                version: item.string("v") ?? "0"
            )
            return SearchItem(listing: listing, publisher: item.string("p") ?? "", tags: item.stringArray("t"))
        }
        await Self.cache.setIndex(items)
        return items
    }

    func detail(appStoreID: String) async throws -> Detail {
        if let cached = await Self.cache.detail(appStoreID) { return cached }
        let url = Self.baseURL
            .appendingPathComponent("app")
            .appendingPathComponent(appStoreID)
            .appendingPathComponent("__data.json")
        let data = try await Self.data(url: url, userAgent: Self.browserUA)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let nodes = json["nodes"] as? [Any] else {
            throw ConvertError.invalidIPA(detail: "decrypt.day 详情响应格式已变化")
        }
        for case let node as [String: Any] in nodes {
            guard let pool = node["data"] as? [Any],
                  let root = SvelteDevalue.unflatten(pool) as? [String: Any],
                  let app = root.dict("app"),
                  let detail = Self.detail(from: app, root: root) else { continue }
            await Self.cache.setDetail(detail, for: appStoreID)
            return detail
        }
        throw ConvertError.invalidIPA(detail: "decrypt.day 未返回 App 详情")
    }

    func files(appStoreID: String, cuid: String, version: String) async throws -> [FileEntry] {
        let url = URL(string: "https://decrypt.day/app/\(appStoreID)?/files")!
        let bodyValue = Self.fileListPayload(cuid: cuid, version: version)
        let boundary = "----PlayCover\(UUID().uuidString)"
        var body = Data()
        body.append("--\(boundary)\r\n")
        body.append("Content-Disposition: form-data; name=\"data\"\r\n\r\n")
        body.append(bodyValue)
        body.append("\r\n--\(boundary)--\r\n")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue(Self.browserUA, forHTTPHeaderField: "User-Agent")
        request.setValue("https://decrypt.day", forHTTPHeaderField: "Origin")
        request.setValue("https://decrypt.day/app/\(appStoreID)", forHTTPHeaderField: "Referer")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let envelope = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let serialized = envelope["data"] as? String,
              let root = SvelteDevalue.unflatten(serialized) as? [String: Any],
              let payload = root.dict("data"),
              let files = payload["files"] as? [[String: Any]] else {
            throw ConvertError.invalidIPA(detail: "decrypt.day 文件列表响应格式已变化")
        }
        return files.compactMap(Self.fileEntry)
    }

    func gameToken(appStoreID: String, bundleID: String, version: String) async throws -> URL? {
        let tokens: [String: URL]
        if let cached = await Self.cache.cachedTokens() {
            tokens = cached
        } else {
            let url = Self.baseURL
                .appendingPathComponent("library")
                .appendingPathComponent("play-cover.json")
            let data = try await Self.data(url: url, userAgent: Self.playCoverUA)
            struct Entry: Decodable {
                let bundleID: String
                let version: String
                let link: String
                let itunesLookup: String?
            }
            let entries = (try? JSONDecoder().decode([Entry].self, from: data)) ?? []
            var built: [String: URL] = [:]
            for entry in entries {
                guard let link = URL(string: entry.link) else { continue }
                built["bundle:\(entry.bundleID):\(entry.version)"] = link
                if let lookup = entry.itunesLookup,
                   let appID = Self.appStoreID(from: lookup) {
                    built["app:\(appID):\(entry.version)"] = link
                }
            }
            await Self.cache.setTokens(built)
            tokens = built
        }
        return tokens["app:\(appStoreID):\(version)"] ?? tokens["bundle:\(bundleID):\(version)"]
    }

    static func data(url: URL, userAgent: String) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json,text/plain,*/*", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw ConvertError.invalidIPA(detail: "decrypt.day 来源暂时不可达")
        }
        return data
    }

    nonisolated static func listing(_ dict: [String: Any]) -> Listing? {
        guard let id = dict.string("app_id") ?? dict.string("i"),
              let name = dict.string("name") ?? dict.string("n") else {
            return nil
        }
        return Listing(
            appStoreID: id,
            name: name,
            iconURL: dict.string("icon"),
            updatedAt: dict.int("last_updated") ?? dict.int("u"),
            version: dict.string("latest_version") ?? dict.string("v") ?? "0"
        )
    }

    nonisolated static func detail(from app: [String: Any], root: [String: Any]) -> Detail? {
        guard let cuid = app.string("id"),
              let appStoreID = app.string("app_id"),
              let bundleID = app.string("bundle_id"),
              let name = app.string("name") else {
            return nil
        }
        let versions = root.dictArray("versions").compactMap(version)
        let latest = root.dict("latestVersion").flatMap(version)
            ?? versions.first
            ?? app.string("latest_version").map { AppVersion(id: $0, name: $0, releaseNotes: nil, createdAt: nil) }
        return Detail(
            cuid: cuid,
            appStoreID: appStoreID,
            bundleID: bundleID,
            name: name,
            description: app.string("description"),
            iconURL: app.string("icon"),
            publisher: app.string("publisher"),
            score: app.double("score"),
            reviews: app.int("reviews"),
            tags: app.stringArray("tags"),
            regions: app.stringArray("regions"),
            screenshots: app.stringArray("screenshots"),
            ipadScreenshots: app.stringArray("ipad_screenshots"),
            fileSizeBytes: app.int64("file_size_bytes"),
            minimumOSVersion: app.string("minimum_os_version"),
            supportedDevices: app.stringArray("supported_devices"),
            supportedLanguages: app.stringArray("supported_languages"),
            released: app.int("released").map { Date(timeIntervalSince1970: TimeInterval($0)) },
            latestVersion: latest,
            versions: versions.isEmpty && latest != nil ? [latest!]: versions,
            similarApps: root.dictArray("apps_similar").compactMap(similar)
        )
    }

    nonisolated static func version(_ dict: [String: Any]) -> AppVersion? {
        guard let id = dict.string("id") ?? dict.string("name"),
              let name = dict.string("name") else { return nil }
        return AppVersion(
            id: id,
            name: name,
            releaseNotes: dict.string("release_notes"),
            createdAt: dict.int("created_at").map { Date(timeIntervalSince1970: TimeInterval($0)) }
        )
    }

    nonisolated static func similar(_ dict: [String: Any]) -> SimilarApp? {
        guard let id = dict.string("app_id") ?? dict.string("id"),
              let name = dict.string("name") else { return nil }
        return SimilarApp(id: id, name: name, iconURL: dict.string("icon"), version: dict.string("latest_version"))
    }

    nonisolated static func fileEntry(_ dict: [String: Any]) -> FileEntry? {
        guard let id = dict.string("id") else { return nil }
        return FileEntry(
            id: id,
            fileSizeBytes: dict.int64("file_size_bytes"),
            storageProvider: dict.string("storage_provider"),
            checksum: dict.string("checksum"),
            premium: dict.bool("premium") ?? false,
            loginRequired: dict.bool("login_required") ?? false
        )
    }

    nonisolated static func fileListPayload(cuid: String, version: String) -> String {
        var bytes: [UInt8] = [0xA3]
        appendString("appId", to: &bytes)
        appendString(cuid, to: &bytes)
        appendString("version", to: &bytes)
        appendString(version, to: &bytes)
        appendString("isPremier", to: &bytes)
        bytes.append(0xF7)
        return bytes.map(String.init).joined(separator: ",")
    }

    nonisolated static func appendString(_ string: String, to bytes: inout [UInt8]) {
        let value = Array(string.utf8)
        if value.count <= 15 {
            bytes.append(UInt8(0x60 + value.count))
        } else {
            bytes.append(0x78)
            bytes.append(UInt8(value.count))
        }
        bytes.append(contentsOf: value)
    }

    nonisolated static func appStoreID(from lookup: String) -> String? {
        guard let components = URLComponents(string: lookup),
              let raw = components.queryItems?.first(where: { $0.name == "id" })?.value else {
            return nil
        }
        return raw.hasPrefix("id") ? raw : "id\(raw)"
    }

    nonisolated func offerSort(_ lhs: ProviderOffer, _ rhs: ProviderOffer) -> Bool {
        func rank(_ offer: ProviderOffer) -> Int {
            switch offer.requirement {
            case .direct: 0
            case .turnstile: 1
            case .login: 2
            case .premium: 3
            case .unavailable: 4
            }
        }
        if rank(lhs) != rank(rhs) { return rank(lhs) < rank(rhs) }
        return (lhs.fileSizeBytes ?? .max) < (rhs.fileSizeBytes ?? .max)
    }
}

private extension URL {
    nonisolated func appending(queryItems: [URLQueryItem]) -> URL {
        var components = URLComponents(url: self, resolvingAgainstBaseURL: false)
        components?.queryItems = queryItems
        return components?.url ?? self
    }
}

private extension Data {
    nonisolated mutating func append(_ string: String) {
        append(Data(string.utf8))
    }
}
