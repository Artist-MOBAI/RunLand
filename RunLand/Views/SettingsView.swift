import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @Environment(SettingsModel.self) private var settings
    @Environment(EnvironmentModel.self) private var environment
    @Environment(CatalogModel.self) private var catalog
    @Environment(AccountModel.self) private var account

    @State private var newSourceURL = ""
    @State private var showOutputPicker = false

    var body: some View {
        TabView {
            conversionTab(settings: settings)
                .tabItem { Label("转换", systemImage: "gearshape") }

            sourcesTab
                .tabItem { Label("来源", systemImage: "square.and.arrow.down") }

            accountTab
                .tabItem { Label("账号", systemImage: "person.crop.circle") }
        }
        .frame(width: 580, height: 460)
    }

    private func conversionTab(settings: SettingsModel) -> some View {
        @Bindable var settings = settings
        return Form {
            Section("签名方式") {
                Picker("签名", selection: $settings.signingMode) {
                    ForEach(SettingsModel.SigningMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                if settings.signingMode == .developer {
                    Picker("证书", selection: $settings.developerIdentityName) {
                        Text("（未选择）").tag("")
                        ForEach(environment.developerIdentities, id: \.self) { name in
                            Text(name).tag(name)
                        }
                    }
                    Text("启动失败时，可切回 ad-hoc 并关闭 SIP。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Toggle("允许调试（注入 get-task-allow）", isOn: $settings.allowDebugging)
                Text("仅调试时开启。部分 App 可能会拒绝启动。")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("安装位置") {
                HStack {
                    Text(settings.outputDirectoryPath).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("选择…") { showOutputPicker = true }
                }
            }
        }
        .formStyle(.grouped)
        .fileImporter(
            isPresented: $showOutputPicker,
            allowedContentTypes: [.folder],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                settings.outputDirectoryPath = url.path
            }
        }
    }

    private var sourcesTab: some View {
        Form {
            Section {
                LabeledContent("decrypt.day（内置）") {
                    StatusDot(status: catalog.decryptStatus)
                }
            } footer: {
                Text("decrypt.day 已启用。")
            }

            Section {
                if catalog.sources.isEmpty {
                    Text("尚未添加自定义源。").font(.caption).foregroundStyle(.secondary)
                }
                ForEach(catalog.sources) { source in
                    HStack(spacing: 10) {
                        StatusDot(status: catalog.sourceStatuses[source.id] ?? .unresolved)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(source.name)
                            Text(source.url).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { source.isEnabled },
                            set: { _ in catalog.toggle(source) }
                        )).labelsHidden()
                        Button(role: .destructive) {
                            catalog.remove(source)
                        } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless)
                    }
                }
            } header: {
                Text("自定义 JSON 源")
            }

            Section("添加源") {
                HStack {
                    TextField("源地址（AltStore JSON 链接）", text: $newSourceURL)
                    Button("添加") {
                        catalog.addSource(url: newSourceURL)
                        newSourceURL = ""
                    }
                    .disabled(newSourceURL.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var accountTab: some View {
        Form {
            Section {
                if account.isSignedIn {
                    Label("已登录 decrypt.day", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Button("退出登录", role: .destructive) { account.signOut() }
                } else {
                    Label("未登录", systemImage: "person.crop.circle")
                        .foregroundStyle(.secondary)
                    Button("登录 decrypt.day") { account.requestLogin() }
                }
            } footer: {
                Text("用于获取需要登录的下载链接。")
            }
        }
        .formStyle(.grouped)
    }
}
