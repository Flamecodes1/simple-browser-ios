import Combine
import Foundation
import UIKit
import WebKit

/// One tab. The web view is created on first navigation, so an empty tab shows the start page.
@MainActor
final class BrowserTab: NSObject, ObservableObject, Identifiable {
    let id = UUID()
    @Published private(set) var url: URL?
    @Published private(set) var title: String = ""
    @Published private(set) var progress: Double = 0
    @Published private(set) var isLoading = false
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    @Published private(set) var blockerOn = true
    private(set) var webView: WKWebView?
    private var observers: [NSKeyValueObservation] = []
    weak var owner: BrowserModel?

    /// Restored but not yet loaded (lazy session restore).
    private var pending: URL?

    init(owner: BrowserModel, url: URL? = nil, title: String = "") {
        self.owner = owner
        super.init()
        self.title = title
        if let url { pending = url; self.url = url }
    }

    var isStart: Bool { url == nil }

    func ensureLoaded() {
        if let p = pending { pending = nil; load(p) }
    }

    func load(_ target: URL) {
        let wv = webView ?? makeWebView()
        url = target
        applyBlocker(for: target)
        wv.load(URLRequest(url: target))
    }

    func goBack() {
        if webView?.canGoBack == true { webView?.goBack() } else if webView != nil { showStart() }
    }

    func goForward() { webView?.goForward() }

    func reload() {
        if let u = url { applyBlocker(for: u) }
        if let wv = webView, wv.url != nil { wv.reload() } else if let u = url { load(u) }
    }

    func stop() { webView?.stopLoading() }

    /// Back to the start page in this tab.
    func showStart() {
        webView?.stopLoading()
        url = nil
        title = ""
        canGoBack = false
        progress = 0
        owner?.tabChanged(self)
    }

    func close() {
        observers.forEach { $0.invalidate() }
        observers = []
        webView?.stopLoading()
        webView?.navigationDelegate = nil
        webView?.uiDelegate = nil
        webView = nil
    }

    // MARK: blocker

    private var applied: (on: Bool, lists: Int)?

    /// Rule lists follow the per-site switch; changes count for the next load.
    func applyBlocker(for target: URL?) {
        guard let owner else { return }
        let on = owner.blockerWanted(for: target)
        blockerOn = on
        guard let wv = webView else { return }
        let now = (on, owner.blocker.lists.count)
        if applied?.on != now.0 || applied?.lists != now.1 {
            owner.blocker.apply(to: wv.configuration.userContentController, on: on)
            applied = now
        }
    }

    // MARK: web view

    private func makeWebView() -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.allowsInlineMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = .audio
        cfg.websiteDataStore = .default()
        let osVersion = ProcessInfo.processInfo.operatingSystemVersion
        cfg.applicationNameForUserAgent = "Version/\(osVersion.majorVersion).\(osVersion.minorVersion) Mobile/15E148 Safari/604.1"
        let ucc = WKUserContentController()
        for s in Scripts.all { ucc.addUserScript(s) }
        cfg.userContentController = ucc
        let wv = WKWebView(frame: .zero, configuration: cfg)
        wv.allowsBackForwardNavigationGestures = true
        wv.navigationDelegate = self
        wv.uiDelegate = self
        if #available(iOS 16.4, *) { wv.isInspectable = false }
        observers = [
            wv.observe(\.url, options: [.new]) { [weak self] wv, _ in Task { @MainActor in self?.sync(wv) } },
            wv.observe(\.title, options: [.new]) { [weak self] wv, _ in Task { @MainActor in self?.sync(wv) } },
            wv.observe(\.estimatedProgress, options: [.new]) { [weak self] wv, _ in Task { @MainActor in self?.progress = wv.estimatedProgress } },
            wv.observe(\.isLoading, options: [.new]) { [weak self] wv, _ in Task { @MainActor in self?.isLoading = wv.isLoading } },
            wv.observe(\.canGoBack, options: [.new]) { [weak self] wv, _ in Task { @MainActor in self?.sync(wv) } },
            wv.observe(\.canGoForward, options: [.new]) { [weak self] wv, _ in Task { @MainActor in self?.sync(wv) } },
        ]
        webView = wv
        applyBlocker(for: url)
        owner?.webViewCreated(self)
        return wv
    }

    private func sync(_ wv: WKWebView) {
        guard url != nil || wv.isLoading else { return } // on the start page
        if let u = wv.url { url = u }
        if let t = wv.title, !t.isEmpty { title = t }
        canGoBack = true // back from the first page leads to the start page
        canGoForward = wv.canGoForward
        owner?.tabChanged(self)
    }
}

extension BrowserTab: WKNavigationDelegate, WKUIDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let target = action.request.url else { return .cancel }
        let scheme = target.scheme?.lowercased() ?? ""
        if ["http", "https", "about", "data", "blob"].contains(scheme) {
            if action.targetFrame?.isMainFrame ?? true { applyBlocker(for: target) }
            return .allow
        }
        // tel:, mailto:, App Store links … go to iOS.
        if action.navigationType == .linkActivated || action.targetFrame == nil {
            _ = await UIApplication.shared.open(target)
        }
        return .cancel
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if let u = webView.url { owner?.visited(u, title: webView.title ?? "") }
    }

    /// target=_blank links open in a new tab.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let u = action.request.url { owner?.openInNewTab(u) }
        return nil
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        webView.reload()
    }
}
