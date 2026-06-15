import Foundation
import Observation

@MainActor
@Observable
final class CatalogModel {

    private(set) var catalog: [CatalogApp] = []
    private(set) var searchResults: [CatalogApp] = []

    private(set) var isLoadingPage = false
    private(set) var isSearching = false
    private(set) var decryptStatus: SourceStatus = .unresolved

    private(set) var sources: [Source] = []
    private(set) var sourceStatuses: [UUID: SourceStatus] = [:]

    private let decryptDay = DecryptDayProvider()
    @ObservationIgnored private var providers: [SourceID: any SourceProvider] = [:]

    @ObservationIgnored private var providerAppsByIdentity: [String: [ProviderApp]] = [:]
    @ObservationIgnored private var identitiesByProvider: [SourceID: Set<String>] = [:]
    @ObservationIgnored private var catalogIndex: [String: Int] = [:]
    @ObservationIgnored private var offersByIdentity: [String: [ProviderOffer]] = [:]
    @ObservationIgnored private var selectedOfferIDs: [String: ProviderOffer.ID] = [:]
    @ObservationIgnored private var metadataCache: [String: AppMetadata] = [:]
    @ObservationIgnored private var nextDecryptPage: Int? = 1

    nonisolated static func identity(of app: ProviderApp) -> String {
        app.appStoreID ?? app.bundleID
    }

    var decryptDayID: SourceID { decryptDay.id }
    var decryptDayName: String { decryptDay.displayName }

    struct ProviderRow: Identifiable {
        let id: SourceID
        let name: String
        let status: SourceStatus
        let isUserEditable: Bool
        let source: Source?
    }

    var providerRows: [ProviderRow] {
        let dd = ProviderRow(id: decryptDay.id, name: decryptDay.displayName,
                             status: decryptStatus, isUserEditable: false, source: nil)
        let jsonRows = sources.map { source in
            ProviderRow(id: SourceID(source.id.uuidString), name: source.name,
                        status: sourceStatuses[source.id] ?? .unresolved,
                        isUserEditable: true, source: source)
        }
        return [dd] + jsonRows
    }

    func providerName(_ id: SourceID) -> String? {
        if id == decryptDay.id { return decryptDay.displayName }
        return sources.first { SourceID($0.id.uuidString) == id }?.name
    }

    func load() {
        sources = SourceStore.load().filter { !$0.url.lowercased().contains("decrypt.day") }
        for source in sources where sourceStatuses[source.id] == nil {
            sourceStatuses[source.id] = .unresolved
        }
        providers[decryptDay.id] = decryptDay
    }

    func initialLoadIfNeeded() async {
        guard catalog.isEmpty, !isLoadingPage else { return }
        await loadNextDecryptPage()
        await resolveJSONSources()
    }

    func refresh() async {
        catalog.removeAll(keepingCapacity: true)
        searchResults.removeAll(keepingCapacity: true)
        providerAppsByIdentity.removeAll(keepingCapacity: true)
        identitiesByProvider.removeAll(keepingCapacity: true)
        catalogIndex.removeAll(keepingCapacity: true)
        offersByIdentity.removeAll(keepingCapacity: true)
        metadataCache.removeAll(keepingCapacity: true)
        nextDecryptPage = 1
        await loadNextDecryptPage()
        await resolveJSONSources()
    }

    func loadNextDecryptPage() async {
        guard let page = nextDecryptPage, !isLoadingPage else { return }
        isLoadingPage = true
        defer { isLoadingPage = false }
        decryptStatus = .resolving
        do {
            let result = try await decryptDay.search(nil, page: page)
            providers[decryptDay.id] = decryptDay
            ingest(result.apps)
            nextDecryptPage = result.nextPage
            decryptStatus = .valid(appCount: identitiesByProvider[decryptDay.id]?.count ?? 0)
        } catch {
            decryptStatus = .unreachable
        }
    }

    func loadMoreIfNeeded(current app: CatalogApp) async {
        guard nextDecryptPage != nil, !isLoadingPage else { return }
        guard catalog.suffix(8).contains(where: { $0.id == app.id }) else { return }
        await loadNextDecryptPage()
    }

    private func resolveJSONSources() async {
        for source in sources where source.isEnabled { sourceStatuses[source.id] = .resolving }
        await withTaskGroup(of: ResolvedSource.self) { group in
            for source in sources where source.isEnabled {
                group.addTask { await SourceStore.resolve(source) }
            }
            for await resolved in group {
                sourceStatuses[resolved.source.id] = resolved.status
                if let i = sources.firstIndex(where: { $0.id == resolved.source.id }),
                   !resolved.apps.isEmpty {
                    sources[i].name = resolved.source.name
                }
                let provider = JSONFeedProvider(source: resolved.source, apps: resolved.apps)
                providers[provider.id] = provider
                let page = (try? await provider.search(nil, page: 1))
                    ?? ProviderAppPage(apps: [], nextPage: nil)
                ingest(page.apps)
                for app in page.apps {
                    let offers = (try? await provider.offers(for: app)) ?? []
                    let key = Self.identity(of: app)
                    if !offers.isEmpty {
                        offersByIdentity[key, default: []].append(contentsOf: offers)
                        refreshCard(identity: key)
                    }
                }
            }
        }
    }

    private func ingest(_ apps: [ProviderApp]) {
        for providerApp in apps {
            let key = register(providerApp)
            if let index = catalogIndex[key] {
                catalog[index] = makeCard(identity: key)
            } else {
                catalogIndex[key] = catalog.count
                catalog.append(makeCard(identity: key))
            }
        }
    }

    @discardableResult
    private func register(_ providerApp: ProviderApp) -> String {
        let key = Self.identity(of: providerApp)
        var list = providerAppsByIdentity[key] ?? []
        if !list.contains(providerApp) {
            list.append(providerApp)
            providerAppsByIdentity[key] = list
        }
        identitiesByProvider[providerApp.providerID, default: []].insert(key)
        return key
    }

    private func refreshCard(identity key: String) {
        guard let index = catalogIndex[key] else { return }
        catalog[index] = makeCard(identity: key)
    }

    private func makeCard(identity key: String) -> CatalogApp {
        let apps = providerAppsByIdentity[key] ?? []
        let preferred = preferredApp(from: apps)
        let offers = offersByIdentity[key] ?? []
        let realBundleID = offers.first?.app.bundleID ?? preferred?.bundleID ?? key
        var flags: CatalogApp.SummaryFlags = []
        for offer in offers {
            switch offer.requirement {
            case .direct: flags.insert(.hasDirect)
            case .turnstile: flags.insert(.hasTurnstile)
            case .login: flags.insert(.hasLoginRequired)
            case .premium: flags.insert(.hasPremium)
            case .unavailable: break
            }
        }
        let distinctProviders = Set(apps.map(\.providerID)).count
        return CatalogApp(
            identity: key,
            bundleID: realBundleID,
            appStoreID: preferred?.appStoreID,
            name: preferred?.name ?? key,
            version: preferred?.version ?? "0",
            iconURL: preferred?.iconURL,
            preferredProviderID: preferred?.providerID ?? decryptDay.id,
            sourceCount: distinctProviders,
            offerCount: offers.count,
            summaryFlags: flags
        )
    }

    private func preferredApp(from apps: [ProviderApp]) -> ProviderApp? {
        apps.sorted {
            if $0.providerID == decryptDay.id && $1.providerID != decryptDay.id { return true }
            if $1.providerID == decryptDay.id && $0.providerID != decryptDay.id { return false }
            return $0.version.compare($1.version, options: .numeric) == .orderedDescending
        }.first
    }

    func displayedApps(providerID: SourceID?) -> [CatalogApp] {
        guard let providerID else { return catalog }
        let ids = identitiesByProvider[providerID] ?? []
        return catalog.filter { ids.contains($0.id) }
    }

    func search(_ rawQuery: String) async {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            searchResults = []
            return
        }
        isSearching = true
        defer { isSearching = false }

        var collected: [ProviderApp] = []
        if let page = try? await decryptDay.search(query, page: 1) {
            collected.append(contentsOf: page.apps)
        }
        for (sourceID, provider) in providers where sourceID != decryptDay.id {
            if let page = try? await provider.search(query, page: 1) {
                collected.append(contentsOf: page.apps)
            }
        }
        guard !Task.isCancelled else { return }

        var seen = Set<String>()
        var result: [CatalogApp] = []
        for providerApp in collected {
            let key = register(providerApp)
            guard seen.insert(key).inserted else { continue }
            result.append(makeCard(identity: key))
        }
        searchResults = result
    }

    func offers(for app: CatalogApp) -> [ProviderOffer] {
        (offersByIdentity[app.id] ?? []).sorted(by: Self.offerIsBetter)
    }

    nonisolated static func offerIsBetter(_ lhs: ProviderOffer, _ rhs: ProviderOffer) -> Bool {
        func requirementRank(_ requirement: ProviderOffer.Requirement) -> Int {
            switch requirement {
            case .direct: 0
            case .turnstile: 1
            case .login: 2
            case .premium: 3
            case .unavailable: 4
            }
        }
        func trustRank(_ trust: ProviderOffer.TrustLevel) -> Int {
            switch trust {
            case .officialPreset: 0
            case .community: 1
            case .userAdded: 2
            }
        }
        if requirementRank(lhs.requirement) != requirementRank(rhs.requirement) {
            return requirementRank(lhs.requirement) < requirementRank(rhs.requirement)
        }
        if trustRank(lhs.trustLevel) != trustRank(rhs.trustLevel) {
            return trustRank(lhs.trustLevel) < trustRank(rhs.trustLevel)
        }
        return (lhs.fileSizeBytes ?? .max) < (rhs.fileSizeBytes ?? .max)
    }

    func selectedOffer(for app: CatalogApp) -> ProviderOffer? {
        let offers = offers(for: app)
        if let id = selectedOfferIDs[app.id],
           let offer = offers.first(where: { $0.id == id }) {
            return offer
        }
        return offers.first
    }

    func selectOffer(_ offer: ProviderOffer, for app: CatalogApp) {
        selectedOfferIDs[app.id] = offer.id
    }

    func ensureOffers(for app: CatalogApp) async {
        let key = app.id
        if let existing = offersByIdentity[key], !existing.isEmpty { return }
        var collected: [ProviderOffer] = []
        for (sourceID, providerApp) in providerApps(matching: key) {
            guard let provider = providers[sourceID] else { continue }
            let offers = (try? await provider.offers(for: providerApp)) ?? []
            collected.append(contentsOf: offers)
        }
        offersByIdentity[key] = collected
        refreshCard(identity: key)
    }

    private func providerApps(matching identity: String) -> [(SourceID, ProviderApp)] {
        (providerAppsByIdentity[identity] ?? []).map { ($0.providerID, $0) }
    }

    func metadata(for app: CatalogApp) async -> AppMetadata? {
        if let cached = metadataCache[app.id] { return cached }
        guard let offer = selectedOffer(for: app),
              let provider = providers[offer.providerID] else {
            return nil
        }
        let meta = try? await provider.detail(for: offer)
        if let meta { metadataCache[app.id] = meta }
        return meta
    }

    func resolveDownload(for offer: ProviderOffer) async -> DownloadIntent {
        guard let provider = providers[offer.providerID] else {
            return .unsupported("来源不可用。")
        }
        do {
            return try await provider.resolveDownload(offer)
        } catch let error as ConvertError {
            return .unsupported(error.explanation)
        } catch {
            return .unsupported(error.localizedDescription)
        }
    }

    func addSource(url: String) {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !sources.contains(where: { $0.url == trimmed }) else { return }
        let source = Source(url: trimmed, name: URL(string: trimmed)?.host ?? trimmed)
        sources.append(source)
        sourceStatuses[source.id] = .unresolved
        SourceStore.save(presetlessSources())
        Task { await refresh() }
    }

    func remove(_ source: Source) {
        sources.removeAll { $0.id == source.id }
        sourceStatuses[source.id] = nil
        providers[SourceID(source.id.uuidString)] = nil
        SourceStore.save(presetlessSources())
        Task { await refresh() }
    }

    func toggle(_ source: Source) {
        guard let i = sources.firstIndex(where: { $0.id == source.id }) else { return }
        sources[i].isEnabled.toggle()
        SourceStore.save(presetlessSources())
        Task { await refresh() }
    }

    private func presetlessSources() -> [Source] { sources }
}
