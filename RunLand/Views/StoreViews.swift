import SwiftUI

extension SourceStatus {
    var indicatorColor: Color {
        switch self {
        case .valid: .green
        case .resolving, .unresolved: .secondary
        case .badURL, .badJSON, .unreachable: .red
        }
    }
}

struct StatusDot: View {
    let status: SourceStatus

    var body: some View {
        Image(systemName: "circle.fill")
            .foregroundStyle(status.indicatorColor)
            .font(.system(size: 8))
    }
}

struct SidebarView: View {
    @Environment(CatalogModel.self) private var catalog
    @Binding var selection: ContentView.Section

    var body: some View {
        List(selection: $selection) {
            Section("应用市场") {
                Label("全部", systemImage: "square.grid.2x2")
                    .tag(ContentView.Section.store)
                ForEach(catalog.providerRows) { row in
                    Label {
                        Text(row.name)
                    } icon: {
                        StatusDot(status: row.status)
                    }
                    .tag(ContentView.Section.provider(row.id))
                }
            }

            Section("我的 App") {
                Label("已安装", systemImage: "checkmark.seal")
                    .tag(ContentView.Section.myApps)
            }
        }
        .listStyle(.sidebar)
        .navigationTitle("RunLand")
    }
}

struct StoreView: View {
    let providerID: SourceID?
    @Environment(CatalogModel.self) private var catalog
    @State private var query = ""
    @State private var path: [CatalogApp] = []

    private let columns = [GridItem(.adaptive(minimum: 140, maximum: 184), spacing: 16)]

    private var isSearching: Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var apps: [CatalogApp] {
        isSearching ? catalog.searchResults : catalog.displayedApps(providerID: providerID)
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                if !apps.isEmpty {
                    LazyVGrid(columns: columns, spacing: 16) {
                        ForEach(apps) { app in
                            NavigationLink(value: app) {
                                StoreAppCell(app: app)
                            }
                            .buttonStyle(.plain)
                            .onAppear {
                                guard !isSearching else { return }
                                Task { await catalog.loadMoreIfNeeded(current: app) }
                            }
                        }
                    }
                    .padding(20)
                    if catalog.isLoadingPage && !isSearching {
                        ProgressView().padding(.bottom, 24)
                    }
                }
            }
            .overlay { emptyState }
            .navigationTitle(title)
            .navigationDestination(for: CatalogApp.self) { StoreAppDetailView(app: $0) }
            .searchable(text: $query, prompt: "搜索 App")
            .task(id: query) {
                let snapshot = query
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled, snapshot == query else { return }
                await catalog.search(snapshot)
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("刷新", systemImage: "arrow.clockwise") {
                        Task { await catalog.refresh() }
                    }
                    .disabled(catalog.isLoadingPage)
                }
            }
        }
    }

    private var title: String {
        providerID.flatMap(catalog.providerName) ?? "应用市场"
    }

    @ViewBuilder
    private var emptyState: some View {
        if !apps.isEmpty {
            EmptyView()
        } else if catalog.isLoadingPage || catalog.isSearching {
            ProgressView("正在加载…")
        } else if isSearching {
            ContentUnavailableView.search(text: query)
        } else {
            ContentUnavailableView {
                Label("暂无 App", systemImage: "tray")
            } description: {
                Text("没有可显示的 App。检查来源设置，或刷新后再试。")
            }
        }
    }
}

struct StoreAppCell: View {
    let app: CatalogApp

    var body: some View {
        VStack(spacing: 8) {
            CachedImage(url: app.iconURL.flatMap(URL.init)) { placeholderIcon }
                .frame(width: 88, height: 88)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))

            Text(app.name)
                .font(.callout.weight(.medium))
                .lineLimit(1)
                .foregroundStyle(.primary)

            Group {
                if app.sourceCount > 1 {
                    Text("\(app.sourceCount) 个来源")
                } else {
                    Text(" ")
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            .frame(height: 14)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 172)
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var placeholderIcon: some View {
        RoundedRectangle(cornerRadius: 20, style: .continuous)
            .fill(.quaternary)
            .overlay { Image(systemName: "app.dashed").font(.title).foregroundStyle(.secondary) }
    }
}

struct StoreAppDetailView: View {
    let app: CatalogApp
    @Environment(CatalogModel.self) private var catalog
    @State private var meta: AppMetadata?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                header
                if let meta, !meta.allScreenshots.isEmpty { screenshots(meta) }
                if let description = meta?.description, !description.isEmpty {
                    section("简介") { Text(description).foregroundStyle(.secondary) }
                }
                offerSection
                if let meta, meta.versionHistory.count > 1 { versionHistory(meta) }
                infoRow
            }
            .padding(28)
            .frame(maxWidth: 860)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle(app.name)
        .task(id: app.id) {
            await catalog.ensureOffers(for: app)
            meta = await catalog.metadata(for: app)
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 18) {
            CachedImage(url: (meta?.iconURL ?? app.iconURL).flatMap(URL.init)) { iconPlaceholder }
                .frame(width: 116, height: 116)
                .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            VStack(alignment: .leading, spacing: 6) {
                Text(app.name).font(.title.weight(.semibold))
                if let publisher = meta?.publisher, !publisher.isEmpty {
                    Text(publisher).foregroundStyle(.secondary)
                }
                Text("版本 \(meta?.latestVersion ?? app.version)")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer(minLength: 8)
                if let offer = catalog.selectedOffer(for: app) {
                    InstallControl(app: app, offer: offer, detailed: true)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            Spacer()
        }
    }

    private var offerSection: some View {
        let offers = catalog.offers(for: app)
        return Group {
            if offers.count > 1 {
                section("下载来源（已按推荐排序）") {
                    VStack(spacing: 8) {
                        ForEach(offers) { offer in
                            OfferRow(app: app, offer: offer,
                                     isSelected: catalog.selectedOffer(for: app)?.id == offer.id)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func screenshots(_ meta: AppMetadata) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 14) {
                ForEach(meta.allScreenshots, id: \.self) { shot in
                    CachedImage(url: URL(string: shot)) {
                        RoundedRectangle(cornerRadius: 16).fill(.quaternary)
                    }
                    .frame(height: 360)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }
        }
    }

    @ViewBuilder
    private func versionHistory(_ meta: AppMetadata) -> some View {
        section("版本历史") {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(meta.versionHistory.prefix(8)) { version in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(version.name).font(.callout.weight(.medium))
                            Spacer()
                            if let date = version.createdAt {
                                Text(date.formatted(date: .abbreviated, time: .omitted))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        if let notes = version.releaseNotes, !notes.isEmpty {
                            Text(notes).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                        }
                    }
                }
            }
        }
    }

    private var infoRow: some View {
        HStack(spacing: 28) {
            if let bytes = meta?.fileSizeBytes ?? catalog.selectedOffer(for: app)?.fileSizeBytes {
                metaItem("大小", ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
            }
            if let rating = meta?.score {
                metaItem("评分", String(format: "%.1f", rating))
            }
            metaItem("Bundle", app.bundleID)
        }
        .font(.callout)
    }

    private func metaItem(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).foregroundStyle(.secondary).font(.caption)
            Text(value).lineLimit(1).textSelection(.enabled)
        }
    }

    @ViewBuilder
    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var iconPlaceholder: some View {
        RoundedRectangle(cornerRadius: 26, style: .continuous).fill(.quaternary)
            .overlay { Image(systemName: "app.dashed").font(.largeTitle).foregroundStyle(.secondary) }
    }
}

struct OfferRow: View {
    let app: CatalogApp
    let offer: ProviderOffer
    let isSelected: Bool

    @Environment(CatalogModel.self) private var catalog

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                .foregroundStyle(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(offer.providerName).font(.callout.weight(.medium))
                    RequirementTag(requirement: offer.requirement)
                }
                Text("版本 \(offer.version)" + (offer.storageProvider.map { " · \($0)" } ?? ""))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            InstallControl(app: app, offer: offer, detailed: false)
        }
        .padding(12)
        .background(isSelected ? AnyShapeStyle(.tint.opacity(0.08)) : AnyShapeStyle(.quaternary.opacity(0.4)),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onTapGesture { catalog.selectOffer(offer, for: app) }
    }
}

struct RequirementTag: View {
    let requirement: ProviderOffer.Requirement

    var body: some View {
        Text(label)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(color.opacity(0.18), in: Capsule())
            .foregroundStyle(color)
    }

    private var label: String {
        switch requirement {
        case .direct: "直链"
        case .turnstile: "需验证"
        case .login: "需登录"
        case .premium: "Premier"
        case .unavailable: "不可用"
        }
    }

    private var color: Color {
        switch requirement {
        case .direct: .green
        case .turnstile: .blue
        case .login: .orange
        case .premium: .purple
        case .unavailable: .secondary
        }
    }
}

struct InstallControl: View {
    let app: CatalogApp
    let offer: ProviderOffer
    var detailed = false

    @Environment(CatalogModel.self) private var catalog
    @Environment(LibraryModel.self) private var library
    @Environment(SettingsModel.self) private var settings
    @Environment(InstallCoordinator.self) private var installer
    @Environment(WebClearanceGateway.self) private var gateway
    @Environment(AccountModel.self) private var account

    var body: some View {
        if let phase = installer.phase(for: offer.id) {
            phaseView(phase)
        } else {
            switch library.installState(bundleID: app.bundleID, sourceVersion: offer.version) {
            case .notInstalled:
                Button("获取") { install() }.rlProminentButton().controlSize(.small)
            case .installed:
                Button("打开") { open() }.rlGlassButton().controlSize(.small)
            case .updateAvailable:
                Button("更新") { install() }.rlProminentButton().controlSize(.small)
            }
        }
    }

    @ViewBuilder
    private func phaseView(_ phase: InstallCoordinator.Phase) -> some View {
        switch phase {
        case .resolving, .clearing:
            if detailed {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(phase == .clearing ? "正在验证来源…" : "准备中…")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                ProgressView().controlSize(.small)
            }
        case .downloading, .converting:
            progress(phase)
        case .failed(let title):
            Button(title, systemImage: "arrow.clockwise") {
                installer.dismiss(offer.id); install()
            }
            .rlGlassButton().controlSize(.small).tint(.red).lineLimit(1)
        case .needsLogin(let message):
            Button("登录后获取") { account.requestLogin(reason: message) }
                .rlGlassButton().controlSize(.small).tint(.orange)
        case .premiumOnly:
            Label("Premier 链接", systemImage: "crown")
                .font(.caption).foregroundStyle(.purple)
        case .rateLimited:
            Label("今日额度已用尽", systemImage: "hourglass")
                .font(.caption).foregroundStyle(.orange)
        }
    }

    @ViewBuilder
    private func progress(_ phase: InstallCoordinator.Phase) -> some View {
        if detailed {
            ProgressView(value: phase.fraction) {
                Text(phase.fraction < 0.4 ? "下载中…" : "转换中…").font(.caption)
            }
            .frame(width: 180)
        } else {
            ProgressView(value: phase.fraction).progressViewStyle(.circular).controlSize(.small)
        }
    }

    private func install() {
        installer.install(
            app: app,
            offer: offer,
            identity: settings.resolvedIdentity(),
            allowDebugging: settings.allowDebugging,
            outputDirectory: settings.outputDirectory,
            catalog: catalog,
            gateway: gateway
        ) { library.add($0) }
    }

    private func open() {
        if let record = library.record(bundleID: app.bundleID) {
            AppLauncher.launch(record.installedURL)
        }
    }
}
