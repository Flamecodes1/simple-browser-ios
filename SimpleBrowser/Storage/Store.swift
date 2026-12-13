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

    /// Deletes the whole history; Simple Sync deletes the same span on the other devices.
    func clearHistory() {
        _ = try? db.run("DELETE FROM history")
        metaSet("history_cleared_at", String(unixNow()))
    }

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

    /// Forgets everything about sync (turned off, or joining another space). Also forgets
    /// when history was last cleared: a clear from before joining must not travel to the
    /// new space and wipe the other devices' history.
    func syncReset() {
        try? db.exec("DELETE FROM sync_state; DELETE FROM sync_meta WHERE key <> 'device';")
    }
}
