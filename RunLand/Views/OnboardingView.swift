import SwiftUI

struct OnboardingView: View {
    @Environment(EnvironmentModel.self) private var environment
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(spacing: 14) {
                    archCheck
                    sipCheck
                    fdaCheck
                    explainer
                }
                .padding(24)
            }
            Divider()
            footer
        }
        .frame(width: 540, height: 600)
    }

    private var header: some View {
        VStack(spacing: 6) {
            Image(systemName: "stethoscope.circle.fill")
                .font(.system(size: 40))
                .foregroundStyle(.tint)
            Text("环境体检").font(.title2.weight(.semibold))
            Text("启动前先检查这几项")
                .font(.callout).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(24)
    }

    @ViewBuilder
    private var archCheck: some View {
        checkRow(
            state: environment.report?.architectureState ?? .warning,
            title: "Apple Silicon",
            detail: "仅支持 Apple Silicon（arm64）Mac。",
            action: nil
        )
    }

    @ViewBuilder
    private var sipCheck: some View {
        checkRow(
            state: environment.report?.sipState ?? .warning,
            title: environment.report?.isSIPDisabled == true ? "SIP 已关闭" : "SIP 未关闭",
            detail: "ad-hoc 签名需要关闭 SIP。恢复模式中执行：csrutil disable。使用开发者证书时，可先保持 SIP 开启。",
            action: nil
        )
    }

    @ViewBuilder
    private var fdaCheck: some View {
        checkRow(
            state: environment.report?.fullDiskAccessState ?? .warning,
            title: environment.report?.hasFullDiskAccess == true ? "已授予完全磁盘访问" : "未授予完全磁盘访问",
            detail: "用于减少读取 IPA 和安装时的权限问题。",
            action: ("打开隐私设置", { AppLauncher.openSecuritySettings() })
        )
    }

    private var explainer: some View {
        GroupBox {
            Text("会把 iOS 二进制标记改为 Mac Catalyst，并重新签名。")
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(6)
        }
    }

    private var footer: some View {
        HStack {
            Button {
                Task { await environment.refresh() }
            } label: {
                Label("重新检测", systemImage: "arrow.clockwise")
            }
            .disabled(environment.isRefreshing)
            Spacer()
            Button("完成") { dismiss() }
                .rlProminentButton()
        }
        .padding(20)
    }

    private func checkRow(
        state: CheckState,
        title: String,
        detail: String,
        action: (String, () -> Void)?
    ) -> some View {
        GroupBox {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: state.symbolName)
                    .font(.title3)
                    .foregroundStyle(state.tint)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.headline)
                    Text(detail).font(.callout).foregroundStyle(.secondary)
                    if let action {
                        Button(action.0, action: action.1)
                            .controlSize(.small)
                            .padding(.top, 2)
                    }
                }
                Spacer()
            }
            .padding(6)
        }
    }
}

extension CheckState {
    var symbolName: String {
        switch self {
        case .ok: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .blocking: "xmark.octagon.fill"
        }
    }

    var tint: Color {
        switch self {
        case .ok: .green
        case .warning: .orange
        case .blocking: .red
        }
    }
}
