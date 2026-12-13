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
    /// Shown instead of a blank page when a page could not be loaded.
    @Published private(set) var loadError: String?
    private(set) var webView: WKWebView?
    private var observers: [NSKeyValueObservation] = []
    weak var owner: BrowserModel?

    /// Restored but not yet loaded (lazy session restore).
    private var pending: URL?
    /// Waiting for the ad blocker to be ready (first seconds after start).
    private(set) var waiting: URL?
    private var skipWait = false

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
        url = target
        loadError = nil
        // The ad blocker needs a moment after app start; don't let the first page slip
        // through unblocked (BrowserModel.refreshBlocker() continues, at the latest after 4 s).
        if !skipWait, let owner, !owner.blocker.ready, owner.blockerWanted(for: target) {
            waiting = target
            owner.objectWillChange.send()
            return
        }
        waiting = nil
        let wv = webView ?? makeWebView()
        applyBlocker(for: target)
        wv.load(URLRequest(url: target))
    }

    /// Loads what waited for the blocker (`force`: also if it is still not ready).
    func continueWaiting(force: Bool = false) {
        if force { skipWait = true }
        if let w = waiting { load(w) }
    }

    func goBack() {
        if webView?.canGoBack == true { webView?.goBack() } else if webView != nil { showStart() }
    }

    func goForward() { webView?.goForward() }

    func reload() {
        loadError = nil
        if let u = url { applyBlocker(for: u) }
        if let wv = webView, wv.url != nil { wv.reload() } else if let u = url { load(u) }
    }

    func stop() { webView?.stopLoading() }

    /// Back to the start page in this tab. The page is closed (no sound keeps playing,
    /// nothing in the background can pull the tab back); the next address gets a fresh one.
    func showStart() {
        close()
        url = nil
        title = ""
        canGoBack = false
        canGoForward = false
        isLoading = false
        progress = 0
        loadError = nil
        owner?.tabChanged(self)
    }

    func close() {
        observers.forEach { $0.invalidate() }
        observers = []
        waiting = nil
        if let wv = webView {
            wv.stopLoading()
            wv.pauseAllMediaPlayback(completionHandler: nil)
            wv.navigationDelegate = nil
            wv.uiDelegate = nil
            wv.removeFromSuperview()
        }
        webView = nil
        applied = nil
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
        title = wv.title ?? ""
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
            if action.targetFrame?.isMainFrame == true { applyBlocker(for: target) }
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

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        loadError = nil
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        failed(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        failed(error)
    }

    private func failed(_ error: Error) {
        let e = error as NSError
        // Cancelled (new navigation started) or handed to iOS / a download: not a failure.
        if e.domain == NSURLErrorDomain && e.code == NSURLErrorCancelled { return }
        if e.domain == "WebKitErrorDomain" && (e.code == 102 || e.code == 204) { return }
        loadError = e.localizedDescription
    }

    // MARK: JavaScript dialogs (alert / confirm / prompt)

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo) async {
        _ = await dialog(webView, message: message, buttons: [("OK", true)], field: nil)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo) async -> Bool {
        await dialog(webView, message: message, buttons: [("Abbrechen", false), ("OK", true)], field: nil).ok
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String,
                 defaultText: String?, initiatedByFrame frame: WKFrameInfo) async -> String? {
        let r = await dialog(webView, message: prompt, buttons: [("Abbrechen", false), ("OK", true)], field: defaultText ?? "")
        return r.ok ? r.text : nil
    }

    /// Shows a native alert over the page; always answers (also if it cannot be shown).
    private func dialog(_ webView: WKWebView, message: String, buttons: [(String, Bool)],
                        field: String?) async -> (ok: Bool, text: String?) {
        guard var top = webView.window?.rootViewController else { return (false, nil) }
        while let next = top.presentedViewController { top = next }
        let host = webView.url?.host ?? ""
        let alert = UIAlertController(title: host.isEmpty ? nil : host, message: message, preferredStyle: .alert)
        if let field { alert.addTextField { $0.text = field } }
        return await withCheckedContinuation { (c: CheckedContinuation<(ok: Bool, text: String?), Never>) in
            for (label, ok) in buttons {
                alert.addAction(UIAlertAction(title: label, style: ok ? .default : .cancel) { _ in
                    c.resume(returning: (ok, alert.textFields?.first?.text))
                })
            }
            top.present(alert, animated: true)
        }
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
