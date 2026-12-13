import Foundation
import SwiftUI

/// Everything the UI shows: settings, bookmarks, tabs, sync.
@MainActor
final class AppModel: ObservableObject {
    let store: Store
    let sync: SyncService
    let blocker = ContentBlocker()
    private(set) var browser: BrowserModel!

    @Published var look = "bunt"
    @Published var theme = "system"
    @Published var searchEngine = "google"
    @Published var adblockEnabled = true
    @Published var historyEnabled = true
    @Published private(set) var bookmarks: [Bookmark] = []
    @Published private(set) var historyRevision = 0

    init(store: Store = .openDefault(), net: SyncTransport? = nil) {
        self.store = store
        sync = net.map { SyncService(store: store, net: $0) } ?? SyncService(store: store)
        browser = BrowserModel(app: self, blocker: blocker)
        loadSettings()
        reloadBookmarks()
        sync.onChange = { [weak self] ch in self?.syncChanged(ch) }
        browser.restore()
        Task {
            await blocker.load()
            browser.refreshBlocker()
        }
        // First start compiles the lists (can take a while): don't hold pages back longer.
        Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if !blocker.ready { browser.forceContinue() }
        }
    }

    // MARK: settings

    func loadSettings() {
        look = store.setting("look") as? String ?? "bunt"
        theme = store.setting("theme") as? String ?? "system"
        searchEngine = store.setting("searchEngine") as? String ?? "google"
        adblockEnabled = store.setting("adblockEnabled") as? Bool ?? true
        historyEnabled = store.setting("historyEnabled") as? Bool ?? true
    }

    func set(_ key: String, _ value: Any) {
        store.setSetting(key, value)
        loadSettings()
        if key == "adblockEnabled" { browser.refreshBlocker() }
        sync.poke(after: 3)
    }

    var colorScheme: ColorScheme? {
        switch theme {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }

    // MARK: bookmarks

    func reloadBookmarks() { bookmarks = store.bookmarks().reversed() }

    func isBookmarked(_ url: URL?) -> Bool {
        guard let u = url?.absoluteString else { return false }
        return bookmarks.contains { $0.url == u }
    }

    func toggleBookmark(url: URL?, title: String) {
        guard let u = url?.absoluteString, u.hasPrefix("http") else { return }
        if store.isBookmarked(u) { store.removeBookmark(u) } else { store.addBookmark(url: u, title: title) }
        reloadBookmarks()
        sync.poke(after: 3)
    }

    func removeBookmark(_ url: String) {
        store.removeBookmark(url)
        reloadBookmarks()
        sync.poke(after: 3)
    }

    // MARK: history

    func recordVisit(url: String, title: String) {
        guard historyEnabled else { return }
        store.addHistory(url: url, title: title)
        historyRevision += 1
    }

    func clearHistory() {
        store.clearHistory()
        historyRevision += 1
        sync.poke(after: 1)
    }

    // MARK: blocker per site

    func setSiteBlocker(_ host: String, on: Bool) {
        if on == adblockEnabled { store.removeSiteAdblock(host) } else { store.setSiteAdblock(host, on) }
        browser.refreshBlocker()
        browser.active?.reload()
        sync.poke(after: 3)
    }

    // MARK: sync

    private func syncChanged(_ ch: SyncModel.Changes) {
        if ch.contains(.settings) { loadSettings() }
        if ch.contains(.settings) || ch.contains(.sites) { browser.refreshBlocker() }
        if ch.contains(.bookmarks) { reloadBookmarks() }
        if ch.contains(.history) { historyRevision += 1 }
    }

    /// `simplebrowser://sync?k=…` (the QR code on the PC) or a normal web link.
    func handle(_ url: URL) async -> String? {
        if url.scheme?.lowercased() == "simplebrowser" {
            do {
                try await sync.join(url.absoluteString)
                return nil
            } catch {
                return (error as? NetError)?.description ?? error.localizedDescription
            }
        }
        if url.scheme == "http" || url.scheme == "https" { browser.newTab(url) }
        return nil
    }
}
