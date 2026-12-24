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
    /// "Desktop-Seite" in the menu.
    @Published private(set) var desktop = false
    private(set) var webView: WKWebView?
    private var observers: [NSKeyValueObservation] = []
    weak var owner: BrowserModel?
    /// The tab whose page opened this one (login windows): it gets the focus back on close.
    weak var opener: BrowserTab?
    /// Opened by a script, not by a link: the two pages may still talk to each other (logins).
    var isWindow = false
    /// When the tab was last in front (the longest unused ones go to sleep first).
    var lastUsed = Date()

    /// Not loaded: restored from the last session, or asleep.
    private var pending: URL?
    /// Back/forward list and scroll position of a sleeping tab.
    private var saved: Any?
    /// The page's process ended while nobody was looking.
    private var crashed = false
    private var lastCrash = Date.distantPast
    /// Where to go when the typed address turns out not to exist (see `Omnibox.guessedSearch`).
    private var fallback: URL?
    /// The address `fallback` belongs to: a redirect to a dead server is no reason to search.
    private var typed: URL?
    /// Waiting for the ad blocker to be ready (first seconds after start).
    @Published private(set) var waiting: URL?
    /// The address that failed to load ("Nochmal versuchen" loads it again).
    private var failedURL: URL?

    init(owner: BrowserModel, url: URL? = nil, title: String = "") {
        self.owner = owner
        super.init()
        self.title = title
        if let url { pending = url; self.url = url }
    }

    var isStart: Bool { url == nil }

    /// Called when the tab comes to the front.
    func ensureLoaded() {
        lastUsed = Date()
        if crashed { crashed = false; webView?.reload() }
        guard let p = pending else { return }
        pending = nil
        guard let state = saved, let owner, owner.waitExpired || owner.blocker.ready else { saved = nil; load(p); return }
        saved = nil
        let wv = makeWebView()
        applyBlocker(for: p)
        wv.interactionState = state // loads the page it was on, with its back list
        if wv.backForwardList.currentItem == nil { wv.load(URLRequest(url: p)) }
    }

    /// Gives the page's memory back. The tab stays in the list and wakes up where it was.
    func sleep() {
        guard let wv = webView, let u = url, let owner, owner.active !== self else { return }
        let state = loadError == nil ? wv.interactionState : nil
        let name = title
        close()
        crashed = false
        loadError = nil
        saved = state
        pending = u
        title = name
        isLoading = false
        progress = 0
    }

    /// Like `sleep`, but not while the page plays something.
    func sleepIfQuiet() {
        guard let wv = webView else { return }
        Task { [weak self] in
            let state = await wv.requestMediaPlaybackState()
            if state != .playing { self?.sleep() }
        }
    }

    func load(_ target: URL, fallback: URL? = nil) {
        pending = nil
        saved = nil
        crashed = false
        self.fallback = fallback
        typed = target
        url = target
        loadError = nil
        failedURL = nil
        // The ad blocker needs a moment after app start; don't let the first page of a tab
        // slip through unblocked (BrowserModel continues it, at the latest after 4 s).
        if webView == nil, let owner, !owner.waitExpired, !owner.blocker.ready, owner.blockerWanted(for: target) {
            waiting = target
            return
        }
        waiting = nil
        let wv = webView ?? makeWebView()
        applyBlocker(for: target)
        wv.load(URLRequest(url: target))
    }

    /// Loads what waited for the blocker.
    func continueWaiting() {
        if let w = waiting { load(w, fallback: fallback) }
    }

    func goBack() {
        if webView?.canGoBack == true { webView?.goBack() } else if webView != nil { showStart() }
    }

    func goForward() { webView?.goForward() }

    func reload() {
        if let f = failedURL { load(f); return } // retry what failed, not the page before
        loadError = nil
        if let u = url { applyBlocker(for: u) }
        if let wv = webView, wv.url != nil { wv.reload() } else if let u = url { load(u) }
    }

    func toggleDesktop() {
        desktop.toggle()
        webView?.customUserAgent = desktop ? Self.desktopAgent : nil
        reload()
    }

    /// The search field of iOS over the page ("Auf der Seite suchen").
    func find() { webView?.findInteraction?.presentFindNavigator(showingReplace: false) }

    func stop() {
        if waiting != nil { waiting = nil; if webView == nil { url = nil } }
        webView?.stopLoading()
    }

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
        pending = nil
        saved = nil
        failedURL = nil
        fallback = nil
        crashed = false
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
    }

    // MARK: blocker

    /// Rule lists follow the per-site switch; changes count for the next load.
    func applyBlocker(for target: URL?) {
        guard let owner else { return }
        let on = owner.blockerWanted(for: target)
        blockerOn = on
        guard let wv = webView else { return }
        owner.blocker.apply(to: wv.configuration.userContentController, on: on)
    }

    // MARK: web view

    private static let safariVersion: String = {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion)"
    }()

    private static let desktopAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(safariVersion) Safari/605.1.15"

    private static func configuration() -> WKWebViewConfiguration {
        let cfg = WKWebViewConfiguration()
        cfg.allowsInlineMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = .audio
        cfg.websiteDataStore = .default()
        cfg.applicationNameForUserAgent = "Version/\(safariVersion) Mobile/15E148 Safari/604.1"
        cfg.userContentController = controller()
        return cfg
    }

    private static func controller() -> WKUserContentController {
        let ucc = WKUserContentController()
        for s in Scripts.all { ucc.addUserScript(s) }
        return ucc
    }

    /// The web view of a window that a page opens. WebKit loads its address itself.
    func adopt(_ cfg: WKWebViewConfiguration, for target: URL?) -> WKWebView {
        // WebKit hands over the opener's controller. With one of its own, switching the blocker
        // for this page does not switch it for the opener too.
        cfg.userContentController = Self.controller()
        url = target ?? URL(string: "about:blank")
        return makeWebView(cfg)
    }

    private func makeWebView(_ given: WKWebViewConfiguration? = nil) -> WKWebView {
        let wv = WKWebView(frame: .zero, configuration: given ?? Self.configuration())
        wv.allowsBackForwardNavigationGestures = true
        wv.isFindInteractionEnabled = true
        if desktop { wv.customUserAgent = Self.desktopAgent }
        let refresh = UIRefreshControl()
        refresh.addTarget(self, action: #selector(pulled(_:)), for: .valueChanged)
        wv.scrollView.refreshControl = refresh
        wv.navigationDelegate = self
        wv.uiDelegate = self
        if #available(iOS 16.4, *) { wv.isInspectable = false }
        observers = [
            wv.observe(\.url, options: [.new]) { [weak self] wv, _ in Task { @MainActor in self?.sync(wv) } },
            wv.observe(\.title, options: [.new]) { [weak self] wv, _ in Task { @MainActor in self?.sync(wv) } },
            wv.observe(\.estimatedProgress, options: [.new]) { [weak self] wv, _ in Task { @MainActor in self?.track(wv) } },
            wv.observe(\.isLoading, options: [.new]) { [weak self] wv, _ in Task { @MainActor in self?.track(wv) } },
            wv.observe(\.canGoBack, options: [.new]) { [weak self] wv, _ in Task { @MainActor in self?.sync(wv) } },
            wv.observe(\.canGoForward, options: [.new]) { [weak self] wv, _ in Task { @MainActor in self?.sync(wv) } },
        ]
        webView = wv
        applyBlocker(for: url)
        owner?.webViewCreated(self)
        return wv
    }

    @objc private func pulled(_ sender: UIRefreshControl) {
        sender.endRefreshing() // the bar at the bottom shows the progress
        reload()
    }

    /// Loading progress. Only real changes are published: each one redraws the bar.
    private func track(_ wv: WKWebView) {
        guard wv === webView else { return } // a late report of a page that is closed or asleep
        if progress != wv.estimatedProgress { progress = wv.estimatedProgress }
        if isLoading != wv.isLoading { isLoading = wv.isLoading }
    }

    private func sync(_ wv: WKWebView) {
        guard wv === webView else { return }
        guard url != nil || wv.isLoading else { return } // on the start page
        var changed = false
        if loadError == nil, let u = wv.url, u != url { url = u; changed = true } // keep showing the address that failed
        // While a tab wakes up the page has no title yet: keep the one it had.
        let name = wv.title ?? ""
        if name != title, !name.isEmpty || !wv.isLoading { title = name; changed = true }
        if !canGoBack { canGoBack = true } // back from the first page leads to the start page
        if canGoForward != wv.canGoForward { canGoForward = wv.canGoForward }
        if changed { owner?.tabChanged(self) }
    }
}

extension BrowserTab: WKNavigationDelegate, WKUIDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 preferences: WKWebpagePreferences) async -> (WKNavigationActionPolicy, WKWebpagePreferences) {
        preferences.preferredContentMode = desktop ? .desktop : .recommended
        guard let target = action.request.url else { return (.cancel, preferences) }
        let scheme = target.scheme?.lowercased() ?? ""
        if ["http", "https", "about", "data", "blob"].contains(scheme) {
            if action.shouldPerformDownload { return (.download, preferences) }
            if action.targetFrame?.isMainFrame == true { applyBlocker(for: target) }
            return (.allow, preferences)
        }
        // tel:, mailto:, App Store links … go to iOS.
        if action.navigationType == .linkActivated || action.targetFrame == nil {
            _ = await UIApplication.shared.open(target)
        }
        return (.cancel, preferences)
    }

    /// Files the page cannot show, and those the server marks as a download, are saved.
    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        if !response.canShowMIMEType { return .download }
        let how = (response.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition") ?? ""
        return how.lowercased().hasPrefix("attachment") ? .download : .allow
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        startDownload(download)
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        startDownload(download)
    }

    private func startDownload(_ download: WKDownload) {
        owner?.app.downloads.start(download)
        Task { [weak self] in // not while WebKit is still handing it over
            guard let self, let wv = self.webView else { return }
            if wv.backForwardList.currentItem != nil {
                self.url = wv.url // the address bar shows the page again, not the file
            } else if self.opener != nil {
                self.owner?.close(self) // a window opened only for this file
            } else {
                self.showStart()
            }
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let u = webView.url else { return }
        owner?.visited(u, title: webView.title ?? "", in: webView)
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        loadError = nil
        failedURL = nil
        fallback = nil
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
        // "Dr.Oetker" looks like an address but there is no such server: it was meant as a search.
        let failing = (e.userInfo[NSURLErrorFailingURLErrorKey] as? URL) ?? url
        if let search = fallback, e.domain == NSURLErrorDomain, e.code == NSURLErrorCannotFindHost,
           Omnibox.siteKey(failing) == Omnibox.siteKey(typed) {
            load(search)
            return
        }
        failedURL = failing
        if let failing { url = failing }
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
        if top.isBeingDismissed || top.isBeingPresented { return (false, nil) }
        let host = webView.url?.host ?? ""
        let alert = UIAlertController(title: host.isEmpty ? nil : host, message: message, preferredStyle: .alert)
        if let field { alert.addTextField { $0.text = field } }
        return await withCheckedContinuation { (c: CheckedContinuation<(ok: Bool, text: String?), Never>) in
            let answer = DialogAnswer(c)
            for (label, ok) in buttons {
                alert.addAction(UIAlertAction(title: label, style: ok ? .default : .cancel) { [weak alert] _ in
                    answer.give((ok, alert?.textFields?.first?.text))
                })
            }
            top.present(alert, animated: true)
            // Could not be shown, or went away without a button (e.g. a sheet closed under it):
            // answer "cancel" so the page does not hang forever.
            Task { @MainActor [weak alert] in
                while true {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    guard let alert, alert.presentingViewController != nil else { break }
                }
                answer.give((false, nil))
            }
        }
    }

    /// target=_blank links and `window.open` get a tab of their own that still knows the page it
    /// came from. Logins ("Mit Google anmelden") need that to report back.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        owner?.openWindow(from: self, configuration: configuration, target: action.request.url,
                          scripted: action.navigationType != .linkActivated)
    }

    /// The page closed its own window (end of a login).
    func webViewDidClose(_ webView: WKWebView) { owner?.close(self) }

    /// iOS ended the page's process, mostly for memory. Only the page in front comes back at
    /// once, the others when they are needed: reloading all would run out of memory again.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if owner?.active !== self {
            sleep()
        } else if UIApplication.shared.applicationState == .active {
            // A page that crashes again right away would be reloaded forever.
            let again = Date().timeIntervalSince(lastCrash) < 10
            lastCrash = Date()
            if again {
                failedURL = url
                loadError = "Die Seite ist mehrmals abgestürzt."
            } else {
                webView.reload()
            }
        } else {
            crashed = true
        }
    }
}

/// Hands WebKit exactly one answer per JavaScript dialog (only touched on the main thread).
private final class DialogAnswer: @unchecked Sendable {
    private var c: CheckedContinuation<(ok: Bool, text: String?), Never>?
    init(_ c: CheckedContinuation<(ok: Bool, text: String?), Never>) { self.c = c }
    func give(_ v: (ok: Bool, text: String?)) {
        c?.resume(returning: v)
        c = nil
    }
}
