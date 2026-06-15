import SwiftUI
import UniformTypeIdentifiers

enum ImportStarter {
    @MainActor
    static func start(url: URL, conversion: ConversionModel, settings: SettingsModel, library: LibraryModel) {
        conversion.start(
            ipaURL: url,
            identity: settings.resolvedIdentity(),
            allowDebugging: settings.allowDebugging,
            outputDirectory: settings.outputDirectory
        ) { library.add($0) }
    }
}

struct ImportInspectorView: View {
    let conversion: ConversionModel
    @Environment(LibraryModel.self) private var library
    @Environment(EnvironmentModel.self) private var environment
    @Environment(SettingsModel.self) private var settings

    @State private var isTargeted = false
    @State private var showImporter = false

    var body: some View {
        Form {
            Section {
                switch conversion.phase {
                case .idle:
                    dropZone
                case .running(let snapshot):
                    running(snapshot)
                case .finished(let name):
                    finished(name)
                case .failed(let error):
                    failure(error)
                }
            }

            Section("签名与安装") {
                LabeledContent("签名", value: settings.resolvedIdentity().displayName)
                LabeledContent("安装到", value: settings.outputDirectoryPath)
                if settings.resolvedIdentity().requiresSIPDisabled,
                   environment.report?.isSIPDisabled == false {
                    Label("SIP 未关闭，ad-hoc App 可能无法启动", systemImage: "exclamationmark.triangle.fill")
                        .font(.callout).foregroundStyle(.orange)
                }
                Text("可在“设置”中修改签名方式与安装位置。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("导入本地 IPA")
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [UTType(filenameExtension: "ipa") ?? .data],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first { begin(url) }
        }
    }

    private var dropZone: some View {
        VStack(spacing: 12) {
            Image(systemName: "arrow.down.app.dashed")
                .font(.system(size: 38, weight: .light))
                .foregroundStyle(isTargeted ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            Text(isTargeted ? "松手以导入" : "拖入已解密的 .ipa")
                .font(.callout)
            Button("选择文件…") { showImporter = true }
                .rlProminentButton()
                .controlSize(.small)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
        .overlay {
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(isTargeted ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary.opacity(0.25)),
                              style: StrokeStyle(lineWidth: 1.5, dash: [7, 5]))
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first(where: { $0.pathExtension.lowercased() == "ipa" }) else { return false }
            begin(url)
            return true
        } isTargeted: { isTargeted = $0 }
    }

    private func running(_ s: ConversionModel.ConvertProgressSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ProgressView(value: s.fraction) { Text(s.step) }
            Text(s.message).font(.caption).foregroundStyle(.secondary)
            Button("取消", role: .cancel) { conversion.cancel() }.controlSize(.small)
        }
    }

    private func finished(_ name: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "checkmark.seal.fill").font(.largeTitle).foregroundStyle(.green)
            Text("已安装 \(name)").font(.callout)
            Text("首次打开若被拦截，请在系统设置 → 隐私与安全性中点“仍要打开”。")
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button("继续导入") { conversion.reset() }.controlSize(.small)
        }
        .frame(maxWidth: .infinity)
    }

    private func failure(_ e: ConversionModel.ConvertErrorSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(e.title, systemImage: "xmark.octagon.fill").font(.headline).foregroundStyle(.red)
            Text(e.explanation).font(.callout)
            Label(e.suggestion, systemImage: "lightbulb").font(.callout).foregroundStyle(.secondary)
            Button("重试") { conversion.reset() }.controlSize(.small)
        }
    }

    private func begin(_ url: URL) {
        ImportStarter.start(url: url, conversion: conversion, settings: settings, library: library)
    }
}
