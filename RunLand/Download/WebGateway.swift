import Foundation
import AppKit
import WebKit
import Observation

nonisolated enum DecryptDayWeb {
    static let userAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.5 Safari/605.1.15"
    static let home = URL(string: "https://decrypt.day")!
}

@MainActor
@Observable
final class WebClearanceGateway {

    private(set) var showsChallenge = false

    @ObservationIgnored let webView: WKWebView
    @ObservationIgnored private let delegate = GatewayDelegate()
    @ObservationIgnored private lazy var panel = Self.makePanel()
    @ObservationIgnored private var warmed = false

    @ObservationIgnored private var continuation: CheckedContinuation<URL, Error>?
    @ObservationIgnored private var onProgress: (@MainActor (Double) -> Void)?
    @ObservationIgnored private var destination: URL?
    @ObservationIgnored private var expectedFilename = "download.ipa"
    @ObservationIgnored private var downloadStarted = false
    @ObservationIgnored private var progressTask: Task<Void, Never>?
    @ObservationIgnored private var revealTask: Task<Void, Never>?

    private static let revealDelay: Duration = .seconds(8)

    @ObservationIgnored private var busy = false
    @ObservationIgnored private var waiters: [CheckedContinuation<Void, Never>] = []

    private static let clickScript = """
    (function(){
      if (window.top !== window || !/\\/dl\\//.test(location.pathname)) return;
      var done = "";
      function click(){
        var b = document.querySelector('button.btn-download');
        if (!b || b.disabled) return;
        var t = (b.textContent || "").trim().toLowerCase();
        if (t.indexOf('getting') !== -1 || t.indexOf('download') === -1) return;
        if (t !== done) { done = t; b.click(); }
      }
      function start(){
        new MutationObserver(click).observe(document.documentElement,
          {subtree:true, childList:true, attributes:true, characterData:true});
        click();
      }
      if (document.documentElement) start();
      else addEventListener('DOMContentLoaded', start);
    })();
    """

    init() {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(source: Self.clickScript,
                                              injectionTime: .atDocumentStart,
                                              forMainFrameOnly: true))
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        config.preferences.inactiveSchedulingPolicy = .none
        config.userContentController = controller

        webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 480, height: 620), configuration: config)
        webView.customUserAgent = DecryptDayWeb.userAgent
        webView.navigationDelegate = delegate
        webView.uiDelegate = delegate
        delegate.gateway = self
        reparent(into: panel.contentView)
    }

    func warmUp() {
        guard !warmed else { return }
        warmed = true
        webView.load(URLRequest(url: DecryptDayWeb.home))
    }

    func acquire(_ challenge: TurnstileChallenge,
                 progress: @escaping @MainActor (Double) -> Void) async throws -> URL {
        await waitTurn()
        defer { finishTurn() }

        onProgress = progress
        expectedFilename = challenge.expectedFilename
        destination = nil
        downloadStarted = false

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<URL, Error>) in
                self.continuation = c
                self.reparent(into: self.panel.contentView)
                self.webView.load(Self.request(for: challenge))
                self.scheduleReveal()
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.fail(CancellationError()) }
        }
    }

    private func scheduleReveal() {
        revealTask?.cancel()
        revealTask = Task { [weak self] in
            try? await Task.sleep(for: Self.revealDelay)
            guard let self, !Task.isCancelled else { return }
            if !self.downloadStarted, self.continuation != nil {
                self.showsChallenge = true
            }
        }
    }

    func cancelChallenge() {
        if downloadStarted { showsChallenge = false } else { fail(CancellationError()) }
    }

    func downloadDestination(suggested: String) -> URL {
        let name = suggested.lowercased().hasSuffix(".ipa") ? suggested : expectedFilename
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("gateway-\(UUID().uuidString)-\(name)")
        destination = url
        return url
    }

    func downloadBegan(_ progress: Progress) {
        guard continuation != nil else { return }
        downloadStarted = true
        revealTask?.cancel(); revealTask = nil
        showsChallenge = false
        progressTask?.cancel()
        progressTask = Task { [weak self] in
            while let self, self.continuation != nil, !Task.isCancelled {
                self.onProgress?(progress.fractionCompleted)
                if progress.isFinished { break }
                try? await Task.sleep(for: .milliseconds(150))
            }
        }
    }

    func downloadFinished() {
        guard let destination else { return }
        finish { $0.resume(returning: destination) }
    }

    func fail(_ error: Error) {
        guard continuation != nil else { return }
        webView.stopLoading()
        finish { $0.resume(throwing: error) }
    }

    private func finish(_ resume: (CheckedContinuation<URL, Error>) -> Void) {
        guard let c = continuation else { return }
        continuation = nil
        revealTask?.cancel(); revealTask = nil
        progressTask?.cancel(); progressTask = nil
        showsChallenge = false
        resume(c)
    }

    func hostInSheet(_ container: NSView) { reparent(into: container) }
    func returnToBackground() { reparent(into: panel.contentView) }

    private func reparent(into parent: NSView?) {
        guard let parent, webView.superview !== parent else { return }
        webView.removeFromSuperview()
        webView.frame = parent.bounds
        webView.autoresizingMask = [.width, .height]
        parent.addSubview(webView)
        (parent.window as? NSPanel)?.orderFrontRegardless()
    }

    private static func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(x: -20_000, y: -20_000, width: 480, height: 620),
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        return panel
    }

    private func waitTurn() async {
        if busy {
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in waiters.append(c) }
        }
        busy = true
    }

    private func finishTurn() {
        busy = false
        if !waiters.isEmpty { waiters.removeFirst().resume() }
    }

    private static func request(for challenge: TurnstileChallenge) -> URLRequest {
        var request = URLRequest(url: challenge.url)
        if let referer = challenge.referer {
            request.setValue(referer.absoluteString, forHTTPHeaderField: "Referer")
            if let host = referer.host, let scheme = referer.scheme {
                request.setValue("\(scheme)://\(host)", forHTTPHeaderField: "Origin")
            }
        }
        return request
    }
}

private final class GatewayDelegate: NSObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    weak var gateway: WebClearanceGateway?

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url, Self.isFileLike(url) { webView.load(action.request) }
        return nil
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        let blockAd = action.targetFrame?.isMainFrame == true && (action.request.url.map(Self.isAd) ?? false)
        decisionHandler(blockAd ? .cancel : .allow)
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping @MainActor @Sendable (WKNavigationResponsePolicy) -> Void) {
        decisionHandler(Self.isDownload(response.response) ? .download : .allow)
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) { attach(download) }
    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) { attach(download) }

    private func attach(_ download: WKDownload) {
        download.delegate = self
        gateway?.downloadBegan(download.progress)
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String,
                  completionHandler: @escaping @MainActor @Sendable (URL?) -> Void) {
        completionHandler(gateway?.downloadDestination(suggested: suggestedFilename))
    }

    func downloadDidFinish(_ download: WKDownload) { gateway?.downloadFinished() }
    func download(_ download: WKDownload, didFailWithError error: any Error, resumeData: Data?) { gateway?.fail(error) }

    private static func isDownload(_ response: URLResponse) -> Bool {
        if (response.suggestedFilename ?? "").lowercased().hasSuffix(".ipa") { return true }
        let mime = (response.mimeType ?? "").lowercased()
        if ["application/octet-stream", "application/zip",
            "application/x-zip-compressed", "application/x-itunes-ipa"].contains(mime) { return true }
        if let http = response as? HTTPURLResponse,
           let disposition = http.value(forHTTPHeaderField: "Content-Disposition")?.lowercased() {
            return disposition.contains("attachment")
        }
        return false
    }

    private static func isFileLike(_ url: URL) -> Bool {
        url.path.lowercased().hasSuffix(".ipa") || (isStorage(url) && !isAd(url))
    }

    private static func isStorage(_ url: URL) -> Bool {
        matches(url, [
            "jottacloud.com", "drive.google.com", "docs.google.com", "googleusercontent.com",
            "dropbox.com", "dropboxusercontent.com", "mediafire.com", "mega.nz", "pixeldrain.com",
            "gofile.io", "buzzheavier.com", "r2.dev", "r2.cloudflarestorage.com", "backblazeb2.com", "b-cdn.net"
        ])
    }

    private static func isAd(_ url: URL) -> Bool {
        matches(url, [
            "googlesyndication.com", "googleadservices.com", "doubleclick.net", "google-analytics.com",
            "googletagmanager.com", "googletagservices.com", "adservice.google.com", "gstatic.com",
            "google.com", "g.doubleclick.net"
        ])
    }

    private static func matches(_ url: URL, _ hosts: [String]) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return hosts.contains { host == $0 || host.hasSuffix("." + $0) }
    }
}
