import SwiftUI

struct MyAppsView: View {
    @Binding var inspectorOpen: Bool
    @Environment(LibraryModel.self) private var library
    @State private var path: [ConvertedAppRecord] = []

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if library.apps.isEmpty {
                    emptyState
                } else {
                    List {
                        ForEach(library.apps) { record in
                            NavigationLink(value: record) {
                                row(record)
                            }
                        }
                    }
                }
            }
            .navigationTitle("我的 App")
            .navigationDestination(for: ConvertedAppRecord.self) { record in
                InstalledAppDetailView(record: record)
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        inspectorOpen.toggle()
                    } label: {
                        Label("导入本地 IPA", systemImage: "square.and.arrow.down")
                    }
                }
            }
        }
    }

    private func row(_ record: ConvertedAppRecord) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "app.dashed").font(.title2).foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(record.displayName)
                Text("版本 \(record.version) · \(record.bundleID)")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("还没有转换任何 App", systemImage: "tray")
        } description: {
            Text("把已解密的 .ipa 拖入窗口，或点右上角“导入本地 IPA”。")
        } actions: {
            Button("导入本地 IPA") { inspectorOpen = true }
                .rlProminentButton()
        }
    }
}

struct InstalledAppDetailView: View {
    @Environment(LibraryModel.self) private var library
    @Environment(\.dismiss) private var dismiss
    let record: ConvertedAppRecord

    @State private var verifyOutput: String?
    @State private var verifyValid: Bool?
    @State private var diagnosis: CrashDiagnosis?
    @State private var showUninstall = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header

                GroupBox("位置与数据") {
                    VStack(alignment: .leading, spacing: 8) {
                        LabeledContent("App 路径", value: record.installedPath)
                        LabeledContent("数据容器", value: record.dataContainerURL.path)
                        LabeledContent("数据大小", value: library.dataSize(record))
                        LabeledContent("Bundle ID", value: record.bundleID)
                        LabeledContent("二进制数量", value: "\(record.machOCount)")
                        LabeledContent("签名", value: record.signingDescription)
                    }
                    .textSelection(.enabled)
                    .padding(6)
                }

                signatureSection
                diagnosticsSection
            }
            .padding(28)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle(record.displayName)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    AppLauncher.launch(record.installedURL)
                } label: { Label("打开", systemImage: "play.fill") }
                    .rlProminentButton()

                Button {
                    AppLauncher.revealInFinder(record.installedURL)
                } label: { Label("在访达中显示", systemImage: "folder") }

                Button(role: .destructive) {
                    showUninstall = true
                } label: { Label("卸载", systemImage: "trash") }
            }
        }
        .confirmationDialog("卸载 \(record.displayName)？", isPresented: $showUninstall, titleVisibility: .visible) {
            Button("仅删除 App（保留数据）") {
                library.uninstall(record, removeData: false)
                dismiss()
            }
            Button("删除 App 和全部数据", role: .destructive) {
                library.uninstall(record, removeData: true)
                dismiss()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("数据容器：\(record.dataContainerURL.path)（\(library.dataSize(record))）")
        }
    }

    private var header: some View {
        HStack(spacing: 16) {
            Image(systemName: "app.dashed")
                .font(.system(size: 44))
                .foregroundStyle(.tint)
            VStack(alignment: .leading) {
                Text(record.displayName).font(.title2.weight(.semibold))
                Text("转换于 \(record.convertedAt.formatted(date: .abbreviated, time: .shortened))")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    private var signatureSection: some View {
        GroupBox("签名校验") {
            VStack(alignment: .leading, spacing: 10) {
                Button("重新校验签名") {
                    Task {
                        let result = try? await CodeSigner.verify(record.installedURL)
                        verifyValid = result?.valid
                        verifyOutput = result?.output
                    }
                }
                if let verifyValid {
                    Label(verifyValid ? "签名有效" : "签名无效",
                          systemImage: verifyValid ? "checkmark.seal" : "xmark.seal")
                        .foregroundStyle(verifyValid ? .green : .red)
                }
                if let verifyOutput, !verifyOutput.isEmpty {
                    Text(verifyOutput)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(6)
        }
    }

    private var diagnosticsSection: some View {
        GroupBox("崩溃诊断") {
            VStack(alignment: .leading, spacing: 10) {
                Text("闪退时，可分析最近的崩溃日志。")
                    .font(.callout).foregroundStyle(.secondary)
                Button("分析最近崩溃") {
                    Task {
                        let exec = (try? MachOWalker.mainExecutableURL(in: record.installedURL))?
                            .lastPathComponent ?? record.displayName
                        diagnosis = Diagnostics.latestCrash(executable: exec)
                    }
                }
                if let diagnosis {
                    Divider()
                    Label(diagnosis.title, systemImage: "stethoscope")
                        .font(.headline)
                    Text(diagnosis.explanation)
                    Label(diagnosis.suggestion, systemImage: "lightbulb")
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(6)
        }
    }
}
