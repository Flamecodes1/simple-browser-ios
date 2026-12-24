import Foundation
import UIKit
import WebKit

/// The open tabs. Saves them as the session (which Simple Sync shows on the PC).
@MainActor
final class BrowserModel: ObservableObject {
    @Published private(set) var tabs: [BrowserTab] = []
    @Published var activeID: UUID?
    /// Bumped when anything of the active tab changes (title, url) for views that list tabs.
    @Published private(set) var revision = 0

    let blocker: ContentBlocker
    unowned let app: AppModel
    private var saveTask: Task<Void, Never>?
    static let maxTabs = 100
    /// This many pages stay in memory; tabs unused for longer go to sleep.
    static let maxLive = 6

    init(app: AppModel, blocker: ContentBlocker) {
        self.app = app
        self.blocker = blocker
        _ = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.trim(to: 1) }
        }
    }

    /// Puts the longest unused pages to sleep until `limit` are left. The one in front, pages
    /// that play something and both sides of an open login window stay awake. So do pages that
    /// exist only in memory (`blob:`): they could not be loaded again.
    private func trim(to limit: Int) {
        let front = active
        let openers = Set(tabs.filter(\.isWindow).compactMap { $0.opener?.id })
        let live = tabs
            .filter { $0.webView != nil && $0 !== front && !$0.isWindow && !openers.contains($0.id) }
            .filter { ["http", "https"].contains($0.url?.scheme ?? "") }
            .sorted { $0.lastUsed > $1.lastUsed }
        live.dropFirst(max(0, limit - 1)).forEach { $0.sleepIfQuiet() }
    }

    /// The app is in front again: bring back a page that iOS ended meanwhile.
    func becameActive() { active?.ensureLoaded() }

    var active: BrowserTab? { tabs.first { $0.id == activeID } ?? tabs.last }

    func restore() {
        let session = app.store.loadSession()
        tabs = session.tabs.prefix(Self.maxTabs).map { t in
            BrowserTab(owner: self, url: URL(string: t.url).flatMap { $0.scheme?.hasPrefix("http") == true ? $0 : nil }, title: t.title)
        }
        if tabs.isEmpty { tabs = [BrowserTab(owner: self)] }
        let i = min(max(session.active, 0), tabs.count - 1)
        activeID = tabs[i].id
        tabs[i].ensureLoaded()
    }

    // MARK: tabs

    @discardableResult
    func newTab(_ url: URL? = nil, select: Bool = true) -> BrowserTab {
        let tab = BrowserTab(owner: self)
        if tabs.count >= Self.maxTabs, let first = tabs.first { close(first) }
        tabs.append(tab)
        if select { leave(); activeID = tab.id }
        if let url { tab.load(url) }
        trim(to: Self.maxLive)
        changed()
        return tab
    }

    /// A window opened by a page: a tab right next to it, made from the page's configuration.
    func openWindow(from opener: BrowserTab, configuration: WKWebViewConfiguration, target: URL?,
                    scripted: Bool) -> WKWebView {
        let tab = BrowserTab(owner: self)
        tab.opener = opener
        tab.isWindow = scripted
        let wv = tab.adopt(configuration, for: target?.absoluteString.isEmpty == false ? target : nil)
        let i = tabs.firstIndex { $0 === opener } ?? tabs.count - 1
        tabs.insert(tab, at: i + 1)
        leave()
        activeID = tab.id
        trim(to: Self.maxLive)
        changed()
        return wv
    }

    func select(_ tab: BrowserTab) {
        leave()
        activeID = tab.id
        tab.ensureLoaded()
        trim(to: Self.maxLive)
        changed()
    }

    /// The tab in front goes to the back: it counts as used until now.
    private func leave() { active?.lastUsed = Date() }

    func close(_ tab: BrowserTab) {
        guard let i = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        tab.close()
        tabs.remove(at: i)
        if tabs.isEmpty { tabs = [BrowserTab(owner: self)] }
        if activeID == tab.id {
            let back = tab.opener.flatMap { o in tabs.first { $0 === o } }
            activeID = (back ?? tabs[min(i, tabs.count - 1)]).id
        }
        active?.ensureLoaded()
        changed()
    }

    func closeAll() {
        tabs.forEach { $0.close() }
        tabs = [BrowserTab(owner: self)]
        activeID = tabs[0].id
        changed()
    }

    /// Opens what was typed in the address bar in the active tab.
    func go(_ input: String) {
        switch Omnibox.resolve(input, engine: app.searchEngine) {
        case .url(let u): open(u, fallback: Omnibox.guessedSearch(input, engine: app.searchEngine))
        case .search(let u): open(u)
        case .newTab: active?.showStart()
        }
    }

    func open(_ url: URL, fallback: URL? = nil) {
        if let tab = active { tab.load(url, fallback: fallback) } else { newTab(url) }
        changed()
    }

    // MARK: callbacks from tabs

    func tabChanged(_ tab: BrowserTab) { changed() }

    func webViewCreated(_ tab: BrowserTab) { objectWillChange.send() }

    func visited(_ url: URL, title: String, in webView: WKWebView) {
        guard let s = url.scheme, s == "http" || s == "https" else { return }
        app.recordVisit(url: url.absoluteString, title: title)
        // Icons tell which sites were visited: without a history only for bookmarks.
        let host = Omnibox.siteKey(url)
        if app.historyEnabled || app.bookmarks.contains(where: { Omnibox.siteKey(URL(string: $0.url)) == host }) {
            app.icons.pageLoaded(webView)
        }
    }

    func blockerWanted(for url: URL?) -> Bool {
        guard app.adblockEnabled else { return false }
        guard let host = Omnibox.siteKey(url) else { return true }
        return app.store.siteAdblock(host) ?? true
    }

    /// Settings or site exceptions changed (here or through sync): re-apply on all tabs.
    /// Also lets pages through that waited for the blocker after app start.
    func refreshBlocker() {
        for t in tabs {
            t.applyBlocker(for: t.url)
            t.continueWaiting()
        }
    }

    /// After a few seconds pages stop waiting for the blocker (it may still be compiling).
    private(set) var waitExpired = false

    /// The blocker is still compiling after a few seconds: load waiting pages anyway.
    func forceContinue() {
        waitExpired = true
        for t in tabs { t.continueWaiting() }
    }

    // MARK: session

    private func changed() {
        revision &+= 1
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            self?.saveSession()
        }
    }

    func saveSession() {
        let list = tabs.map { SessionTab(url: $0.url?.absoluteString ?? "simple://newtab", title: $0.title) }
        let active = tabs.firstIndex { $0.id == activeID } ?? 0
        let before = app.store.loadSession()
        if before.tabs == list && before.active == active { return }
        app.store.saveSession(list, active: active)
        app.sync.poke(after: 10)
    }
}
