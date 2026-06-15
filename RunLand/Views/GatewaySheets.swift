import SwiftUI
import WebKit

struct WebGatewaySheet: View {
    @Environment(WebClearanceGateway.self) private var gateway

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            GatewayWebViewHost(gateway: gateway)
                .frame(minWidth: 480, minHeight: 460)
            Divider()
            footer
        }
        .frame(width: 560, height: 660)
        .onDisappear { gateway.returnToBackground() }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.shield").foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text("需要验证").font(.headline)
                Text("完成验证后会继续下载。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(12)
    }

    private var footer: some View {
        HStack {
            Label("获取链接后开始下载", systemImage: "info.circle")
                .font(.caption).foregroundStyle(.secondary)
            Spacer()
            Button("取消", role: .cancel) { gateway.cancelChallenge() }
                .controlSize(.small)
        }
        .padding(12)
    }
}

private struct GatewayWebViewHost: NSViewRepresentable {
    let gateway: WebClearanceGateway

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        gateway.hostInSheet(container)
        return container
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if gateway.webView.superview !== nsView {
            gateway.hostInSheet(nsView)
        }
    }
}

struct LoginSheet: View {
    @Environment(AccountModel.self) private var account
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            LoginWebView(url: account.loginURL)
                .frame(minWidth: 480, minHeight: 460)
            Divider()
            footer
        }
        .frame(width: 560, height: 680)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "person.crop.circle.badge.checkmark").foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text("登录 decrypt.day").font(.headline)
                Text(account.promptReason ?? "用于获取需要登录的下载链接。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(12)
    }

    private var footer: some View {
        HStack {
            Button("取消", role: .cancel) {
                account.showLogin = false
                dismiss()
            }
            Spacer()
            Button("完成登录") {
                Task { await account.completeLogin(); dismiss() }
            }
            .rlProminentButton()
        }
        .padding(12)
    }
}

private struct LoginWebView: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.customUserAgent = DecryptDayWeb.userAgent
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {}
}
