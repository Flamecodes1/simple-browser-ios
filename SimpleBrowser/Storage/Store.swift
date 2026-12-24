import Foundation

/// JSON helpers: canonical text (sorted keys) for any JSON value, fragments allowed.
enum JSON {
    static func text(_ v: Any) -> String {
        guard let d = try? JSONSerialization.data(withJSONObject: [v], options: [.sortedKeys, .withoutEscapingSlashes]),
              let s = String(data: d, encoding: .utf8), s.count >= 2 else { return "null" }
        return String(s.dropFirst().dropLast())
    }

    static func parse(_ s: String) -> Any? {
        guard let d = "[\(s)]".data(using: .utf8),
              let a = try? JSONSerialization.jsonObject(with: d) as? [Any], let v = a.first else { return nil }
        return v
    }

    static func object(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}

struct Bookmark: Identifiable, Hashable {
    var id: String { url }
    let url: String
    let title: String
    let created: Int64
}

struct Visit: Identifiable, Hashable {
    let id: Int64
    let url: String
    let title: String
    let at: Int64
}

struct SessionTab: Codable, Hashable {
    var url: String
    var title: String
}

/// A bookmark or visited page that matches what is being typed.
struct LocalMatch: Hashable {
    let url: String
    let title: String
    let bookmark: Bool
}

func unixNow() -> Int64 { Int64(Date().timeIntervalSince1970) }
func unixMs() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

/// Local data of Simple on the iPhone. Same tables as the PC (storage.rs) where it matters
/// for Simple Sync. Thread-safe (Database locks).
final class Store {
    let db: Database

    init(db: Database) {
        self.db = db
        try? db.exec("""
        CREATE TABLE IF NOT EXISTS settings (key TEXT PRIMARY KEY, value TEXT NOT NULL);
        CREATE TABLE IF NOT EXISTS bookmarks (url TEXT PRIMARY KEY, title TEXT NOT NULL, created_at INTEGER NOT NULL);
        CREATE TABLE IF NOT EXISTS history (id INTEGER PRIMARY KEY AUTOINCREMENT, url TEXT NOT NULL, title TEXT NOT NULL, visited_at INTEGER NOT NULL);
        CREATE INDEX IF NOT EXISTS history_visited ON history(visited_at DESC);
        CREATE TABLE IF NOT EXISTS site_adblock (host TEXT PRIMARY KEY, enabled INTEGER NOT NULL);
        CREATE TABLE IF NOT EXISTS site_icons (host TEXT PRIMARY KEY, png BLOB NOT NULL, fetched_at INTEGER NOT NULL);
        CREATE TABLE IF NOT EXISTS sync_meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
        CREATE TABLE IF NOT EXISTS sync_state (kind TEXT NOT NULL, key TEXT NOT NULL, clock INTEGER NOT NULL,
            hash TEXT NOT NULL, dirty INTEGER NOT NULL DEFAULT 0, data TEXT, PRIMARY KEY (kind, key));
        """)
    }

    static func openDefault() -> Store {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let path = dir.appendingPathComponent("simple.db").path
        if let db = try? Database(path: path) { return Store(db: db) }
        return Store(db: .memory())
    }

    // MARK: settings (key -> JSON text)

    func setting(_ key: String) -> Any? {
        guard let t = (try? db.query("SELECT value FROM settings WHERE key = ?", [.text(key)]))?.first?.first?.text else { return nil }
        return JSON.parse(t)
    }

    func setSetting(_ key: String, _ value: Any) {
        _ = try? db.run("INSERT INTO settings(key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
                        [.text(key), .text(JSON.text(value))])
    }

    // MARK: bookmarks

    func bookmarks() -> [Bookmark] {
        let rows = (try? db.query("SELECT url, title, created_at FROM bookmarks ORDER BY created_at ASC, url ASC")) ?? []
        return rows.map { Bookmark(url: $0[0].text ?? "", title: $0[1].text ?? "", created: $0[2].int ?? 0) }
    }

    func bookmark(_ url: String) -> Bookmark? {
        (try? db.query("SELECT url, title, created_at FROM bookmarks WHERE url = ?", [.text(url)]))?.first
            .map { Bookmark(url: $0[0].text ?? "", title: $0[1].text ?? "", created: $0[2].int ?? 0) }
    }

    func isBookmarked(_ url: String) -> Bool {
        !((try? db.query("SELECT 1 FROM bookmarks WHERE url = ?", [.text(url)])) ?? []).isEmpty
    }

    func addBookmark(url: String, title: String) {
        _ = try? db.run("INSERT INTO bookmarks(url, title, created_at) VALUES (?, ?, ?) ON CONFLICT(url) DO UPDATE SET title = excluded.title",
                        [.text(url), .text(title.isEmpty ? url : title), .int(unixNow())])
    }

    func upsertBookmark(url: String, title: String, created: Int64) {
        _ = try? db.run("INSERT INTO bookmarks(url, title, created_at) VALUES (?, ?, ?) ON CONFLICT(url) DO UPDATE SET title = excluded.title, created_at = excluded.created_at",
                        [.text(url), .text(title), .int(created)])
    }

    @discardableResult
    func removeBookmark(_ url: String) -> Bool {
        ((try? db.run("DELETE FROM bookmarks WHERE url = ?", [.text(url)])) ?? 0) > 0
    }

    // MARK: history

    func addHistory(url: String, title: String, at: Int64 = unixNow()) {
        let last = (try? db.query("SELECT id, url FROM history ORDER BY id DESC LIMIT 1"))?.first
        if let last, last[1].text == url, let id = last[0].int {
            _ = try? db.run("UPDATE history SET visited_at = ?, title = CASE WHEN ? = '' THEN title ELSE ? END WHERE id = ?",
                            [.int(at), .text(title), .text(title), .int(id)])
        } else {
            _ = try? db.run("INSERT INTO history(url, title, visited_at) VALUES (?, ?, ?)", [.text(url), .text(title), .int(at)])
        }
    }

    func updateHistoryTitle(url: String, title: String) {
        _ = try? db.run("UPDATE history SET title = ? WHERE id = (SELECT MAX(id) FROM history WHERE url = ?)", [.text(title), .text(url)])
    }

    func history(limit: Int = 300) -> [Visit] {
        let rows = (try? db.query("SELECT id, url, title, visited_at FROM history ORDER BY visited_at DESC, id DESC LIMIT ?", [.int(Int64(limit))])) ?? []
        return rows.map { Visit(id: $0[0].int ?? 0, url: $0[1].text ?? "", title: $0[2].text ?? "", at: $0[3].int ?? 0) }
    }

    /// Visits whose address or title contains the text, newest first.
    func history(matching text: String, limit: Int = 300) -> [Visit] {
        let q = text.trimmingCharacters(in: .whitespaces).lowercased()
        if q.isEmpty { return history(limit: limit) }
        // SQLite's lower() only folds ASCII ("Öffnungszeiten" would never match "öff").
        return Array(history(limit: 20_000).lazy
            .filter { $0.url.lowercased().contains(q) || $0.title.lowercased().contains(q) }
            .prefix(limit))
    }

    /// Deletes the whole history; Simple Sync deletes the same span on the other devices.
    /// The site icons go along: they also tell which sites were visited.
    func clearHistory() {
        _ = try? db.run("DELETE FROM history")
        clearSiteIcons()
        metaSet("history_cleared_at", String(unixNow()))
    }

    /// Deleted pages leave the database file too (can take a moment: not on the main thread).
    func compact() {
        try? db.exec("VACUUM; PRAGMA wal_checkpoint(TRUNCATE);")
    }

    // MARK: suggestions while typing

    /// Bookmarks first, then the most visited pages that contain the text (like the PC).
    func suggestLocal(_ query: String, limit: Int) -> [LocalMatch] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return [] }
        func hit(_ r: [SQLValue]) -> Bool {
            (r[0].text ?? "").lowercased().contains(q) || (r[1].text ?? "").lowercased().contains(q)
        }
        var out: [LocalMatch] = []
        for r in (try? db.query("SELECT url, title FROM bookmarks ORDER BY created_at DESC")) ?? [] where hit(r) {
            out.append(LocalMatch(url: r[0].text ?? "", title: r[1].text ?? "", bookmark: true))
            if out.count >= limit { return out }
        }
        let visited = (try? db.query("SELECT url, MAX(title), COUNT(*) AS n, MAX(visited_at) AS last FROM history GROUP BY url ORDER BY n DESC, last DESC LIMIT 5000")) ?? []
        for r in visited where hit(r) {
            let url = r[0].text ?? ""
            if out.contains(where: { $0.url == url }) { continue }
            out.append(LocalMatch(url: url, title: r[1].text ?? "", bookmark: false))
            if out.count >= limit { break }
        }
        return out
    }

    // MARK: site icons (small PNGs per host)

    func siteIcon(_ host: String) -> (png: Data, at: Int64)? {
        guard let r = (try? db.query("SELECT png, fetched_at FROM site_icons WHERE host = ?", [.text(host)]))?.first,
              let png = r[0].blob else { return nil }
        return (png, r[1].int ?? 0)
    }

    func putSiteIcon(_ host: String, _ png: Data, at: Int64 = unixNow()) {
        _ = try? db.run("INSERT INTO site_icons(host, png, fetched_at) VALUES (?, ?, ?) ON CONFLICT(host) DO UPDATE SET png = excluded.png, fetched_at = excluded.fetched_at",
                        [.text(host), .blob(png), .int(at)])
    }

    func clearSiteIcons() { _ = try? db.run("DELETE FROM site_icons") }

    // MARK: blocker exceptions

    func siteExceptions() -> [(host: String, on: Bool)] {
        ((try? db.query("SELECT host, enabled FROM site_adblock")) ?? []).map { ($0[0].text ?? "", ($0[1].int ?? 1) != 0) }
    }

    func siteAdblock(_ host: String) -> Bool? {
        guard let v = (try? db.query("SELECT enabled FROM site_adblock WHERE host = ?", [.text(host)]))?.first?.first?.int else { return nil }
        return v != 0
    }

    func setSiteAdblock(_ host: String, _ on: Bool) {
        _ = try? db.run("INSERT INTO site_adblock(host, enabled) VALUES (?, ?) ON CONFLICT(host) DO UPDATE SET enabled = excluded.enabled",
                        [.text(host), .int(on ? 1 : 0)])
    }

    func removeSiteAdblock(_ host: String) {
        _ = try? db.run("DELETE FROM site_adblock WHERE host = ?", [.text(host)])
    }

    // MARK: session (open tabs)

    func saveSession(_ tabs: [SessionTab], active: Int) {
        setSetting("session", ["tabs": tabs.map { ["url": $0.url, "title": $0.title] }, "active": active])
    }

    func loadSession() -> (tabs: [SessionTab], active: Int) {
        guard let s = setting("session") as? [String: Any] else { return ([], 0) }
        let tabs = (s["tabs"] as? [[String: Any]] ?? []).map { SessionTab(url: $0["url"] as? String ?? "", title: $0["title"] as? String ?? "") }
        return (tabs, s["active"] as? Int ?? 0)
    }

    // MARK: sync bookkeeping

    func metaGet(_ key: String) -> String? {
        (try? db.query("SELECT value FROM sync_meta WHERE key = ?", [.text(key)]))?.first?.first?.text
    }

    func metaInt(_ key: String) -> Int64? { metaGet(key).flatMap { Int64($0) } }

    func metaSet(_ key: String, _ value: String) {
        _ = try? db.run("INSERT INTO sync_meta(key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
                        [.text(key), .text(value)])
    }

    func metaDel(_ key: String) { _ = try? db.run("DELETE FROM sync_meta WHERE key = ?", [.text(key)]) }

    /// Makes the next round pull the whole space again before it looks at local data: forgets
    /// the pull position and the settings that were stored without being applied (a build that
    /// did not know the key yet keeps them with an empty hash).
    func syncRestartPull() {
        try? db.exec("DELETE FROM sync_state WHERE kind = 'set' AND hash = ''; DELETE FROM sync_meta WHERE key = 'last_rev';")
    }

    /// Forgets everything about sync (turned off, or joining another space). Also forgets
    /// when history was last cleared: a clear from before joining must not travel to the
    /// new space and wipe the other devices' history.
    func syncReset() {
        try? db.exec("DELETE FROM sync_state; DELETE FROM sync_meta WHERE key <> 'device';")
    }
}
