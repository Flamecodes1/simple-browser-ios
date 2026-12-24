import CryptoKit
import Foundation

/// What is synced (same table as the PC, `sync/model.rs`):
///
/// | kind     | key            | data                                          |
/// |----------|----------------|-----------------------------------------------|
/// | `bm`     | URL            | `{url, title, created}`                       |
/// | `set`    | setting name   | the value                                     |
/// | `site`   | host           | `{on}`                                        |
/// | `hist`   | UTC day number | `{v: [[url, title, t], …]}`                   |
/// | `hclear` | ""             | `{until}`                                     |
/// | `tabs`   | device id      | `{name, os, tabs: [{u, t}], a, at}`           |
enum SyncModel {
    static let bm = "bm", set = "set", site = "site", hist = "hist", hclear = "hclear", tabs = "tabs"

    /// Shared settings and their defaults (same names and defaults as the PC).
    static let syncedSettings: [(String, Any)] = [
        ("searchEngine", "google"),
        ("theme", "system"),
        ("adblockEnabled", true),
        ("look", "bunt"),
        ("suggest", true),
        ("bookmarksPlace", "home"),
        ("autoGroup", true),
        ("lyrics", false),
        ("quotes", false),
        ("homePreset", ""),
        ("homeWide", "schnell"),
        ("homeSide", "none"),
        ("stocks", ["AAPL", "NVDA", "SAP.DE", "^GDAXI"]),
        ("streams", ["netflix", "youtube", "disney", "prime", "twitch"]),
    ]

    /// Identifies what this build syncs. A device that last synced with another one has stored
    /// (without applying) or never seen the settings added since, see `SyncEngine.round`.
    static var modelId: String { syncedSettings.map(\.0).joined(separator: ",") }

    static let historyWindow: Int64 = 90
    static let day: Int64 = 86_400
    static let maxDayEntries = 400
    /// A day's payload stays below this, leaving room for the item envelope under `maxPlain`.
    static let maxDayBytes = 59_000
    /// Largest plaintext pushed; the server takes blobs up to 64 KiB.
    static let maxPlain = 60_000
    static let maxTabs = 100
    static let maxTitle = 200

    struct Ctx {
        var device: String
        var deviceName: String
        var nowS: Int64
    }

    struct Key: Hashable, Comparable {
        let kind: String
        let key: String
        static func < (a: Key, b: Key) -> Bool { (a.kind, a.key) < (b.kind, b.key) }
    }

    struct Changes: OptionSet {
        let rawValue: Int
        static let bookmarks = Changes(rawValue: 1)
        static let settings = Changes(rawValue: 2)
        static let sites = Changes(rawValue: 4)
        static let history = Changes(rawValue: 8)
        static let tabs = Changes(rawValue: 16)
        /// Only a history clear invalidates the stored site icons.
        static let icons = Changes(rawValue: 32)
    }

    static func hash(_ v: Any) -> String {
        Data(SHA256.hash(data: Data(JSON.text(v).utf8))).hex
    }

    static func webURL(_ u: String) -> Bool {
        u.utf8.count <= 2048 && (u.hasPrefix("https://") || u.hasPrefix("http://"))
    }

    /// Cuts after `maxTitle` Unicode scalars, exactly like the PC (`chars().take`), so both
    /// sides produce the same history payload.
    static func short(_ t: String) -> String {
        var v = String.UnicodeScalarView()
        v.append(contentsOf: t.unicodeScalars.prefix(maxTitle))
        return String(v)
    }

    static func firstDay(_ nowS: Int64) -> Int64 { floorDiv(nowS, day) - (historyWindow - 1) }

    static func floorDiv(_ a: Int64, _ b: Int64) -> Int64 { a >= 0 ? a / b : -((-a + b - 1) / b) }

    static func historyCleared(_ s: Store) -> Int64 { s.metaInt("history_cleared_at") ?? 0 }

    static func historyEnabled(_ s: Store) -> Bool { s.setting("historyEnabled") as? Bool ?? true }

    static func settingValue(_ s: Store, _ name: String) -> Any? {
        s.setting(name) ?? syncedSettings.first { $0.0 == name }?.1
    }

    /// Every item this device has locally (not the tabs of other devices).
    static func localItems(_ s: Store, _ ctx: Ctx) -> [Key: Any] {
        var out: [Key: Any] = [:]
        for b in s.bookmarks() where webURL(b.url) {
            out[Key(kind: bm, key: b.url)] = bookmarkItem(b)
        }
        for (name, def) in syncedSettings {
            out[Key(kind: set, key: name)] = s.setting(name) ?? def
        }
        for e in s.siteExceptions() {
            out[Key(kind: site, key: e.host)] = ["on": e.on]
        }
        if historyEnabled(s) {
            let cleared = historyCleared(s)
            if cleared > 0 { out[Key(kind: hclear, key: "")] = ["until": cleared] }
            for (d, v) in historyDays(s, from: firstDay(ctx.nowS) * day, to: .max, cleared: cleared) {
                out[Key(kind: hist, key: String(d))] = v
            }
        }
        out[Key(kind: tabs, key: ctx.device)] = tabsItem(s, ctx)
        return out
    }

    /// The payload this device would now send for one item (after applying a remote version).
    /// Builds just that one: a first pull asks for every pulled item, and building the whole
    /// local set each time made joining a big space slow. Same payloads as `localItems`.
    static func localItem(_ s: Store, _ ctx: Ctx, _ k: Key) -> Any? {
        switch k.kind {
        case bm:
            guard webURL(k.key), let b = s.bookmark(k.key) else { return nil }
            return bookmarkItem(b)
        case set:
            guard syncedSettings.contains(where: { $0.0 == k.key }) else { return nil }
            return settingValue(s, k.key)
        case site:
            return s.siteAdblock(k.key).map { ["on": $0] }
        case hclear:
            let cleared = historyCleared(s)
            guard k.key.isEmpty, historyEnabled(s), cleared > 0 else { return nil }
            return ["until": cleared]
        case hist:
            guard historyEnabled(s), let d = Int64(k.key), d >= firstDay(ctx.nowS), d < Int64.max / day - 1 else { return nil }
            return historyDays(s, from: d * day, to: (d + 1) * day, cleared: historyCleared(s))[d]
        case tabs:
            return k.key == ctx.device ? tabsItem(s, ctx) : nil
        default:
            return nil
        }
    }

    private static func bookmarkItem(_ b: Bookmark) -> [String: Any] {
        ["url": b.url, "title": short(b.title), "created": b.created]
    }

    private static func tabsItem(_ s: Store, _ ctx: Ctx) -> [String: Any] {
        let session = s.loadSession()
        var list: [SessionTab] = []
        var active: Int?
        for (i, t) in session.tabs.enumerated() where list.count < maxTabs && webURL(t.url) {
            if i == session.active { active = list.count }
            list.append(SessionTab(url: t.url, title: short(t.title)))
        }
        return tabsPayload(ctx.deviceName, list, active: active)
    }

    /// Open tabs below `maxDayBytes` (an item over `maxPlain` would never be pushed): while it
    /// is too big, the last tab goes, but never the active one.
    static func tabsPayload(_ name: String, _ tabs: [SessionTab], active: Int?) -> [String: Any] {
        var list = tabs, active = active
        while true {
            var value: [String: Any] = ["name": name, "os": "ios", "a": NSNull()]
            value["tabs"] = list.map { ["u": $0.url, "t": $0.title] }
            if let active { value["a"] = active }
            if JSON.text(value).utf8.count <= maxDayBytes { return value }
            guard let drop = list.indices.last(where: { $0 != active }) else { return value }
            list.remove(at: drop)
            if let a = active, a > drop { active = a - 1 }
        }
    }

    /// Visits with `from <= t < to` (and after `cleared`), one payload per UTC day, each URL
    /// once (latest visit).
    static func historyDays(_ s: Store, from: Int64, to: Int64, cleared: Int64) -> [Int64: Any] {
        let rows = (try? s.db.query("SELECT url, title, visited_at FROM history WHERE visited_at >= ? AND visited_at < ? AND visited_at > ? ORDER BY visited_at ASC, id ASC",
                                    [.int(from), .int(to), .int(cleared)])) ?? []
        var latest: [String: (String, String, Int64)] = [:] // "day|url" -> entry
        for r in rows {
            guard let url = r[0].text, let t = r[2].int, webURL(url) else { continue }
            let k = "\(floorDiv(t, day))|\(url)"
            if let e = latest[k], e.2 > t { continue }
            latest[k] = (url, short(r[1].text ?? ""), t)
        }
        var days: [Int64: [(String, String, Int64)]] = [:]
        for e in latest.values { days[floorDiv(e.2, day), default: []].append(e) }
        return days.mapValues(dayPayload)
    }

    static func dayPayload(_ entries: [(String, String, Int64)]) -> Any {
        var v = entries.sorted { ($0.2, $0.0) < ($1.2, $1.0) }
        if v.count > maxDayEntries { v.removeFirst(v.count - maxDayEntries) }
        while true {
            let value: [String: Any] = ["v": v.map { [$0.0, $0.1, $0.2] as [Any] }]
            if v.isEmpty || JSON.text(value).utf8.count <= maxDayBytes { return value }
            v.removeFirst()
        }
    }

    private static let enums: [String: Set<String>] = [
        "searchEngine": ["google", "duckduckgo", "startpage", "brave"],
        "theme": ["system", "light", "dark"],
        "look": ["bunt", "sw"],
        "bookmarksPlace": ["home", "bar", "both"],
        "homePreset": ["minimal", "musik", "kino", "boerse", "arbeit", ""],
        "homeWide": ["schnell", "stream", "stocks", "weltzeit", "aufgaben", "none"],
        "homeSide": ["musik", "downloads", "fokus", "none"],
    ]

    static func isBool(_ v: Any) -> Bool {
        guard let n = v as? NSNumber else { return false }
        return CFGetTypeID(n) == CFBooleanGetTypeID()
    }

    /// Checks a remote setting value against the type of its default.
    static func validSetting(_ name: String, _ v: Any) -> Bool {
        guard let def = syncedSettings.first(where: { $0.0 == name })?.1 else { return false }
        if let allowed = enums[name] { return (v as? String).map(allowed.contains) ?? false }
        switch def {
        case is Bool: return isBool(v)
        case is String: return v is String
        case is [String]: return (v as? [Any]).map { $0.count <= 20 && $0.allSatisfy { $0 is String } } ?? false
        default: return false
        }
    }

    /// Highest history row id; rows above it were added later (see `applyJoining`).
    static func historyMark(_ s: Store) -> Int64 {
        (try? s.db.query("SELECT COALESCE(MAX(id), 0) FROM history"))?.first?.first?.int ?? 0
    }

    /// Like `apply` for the round in which this device joins the space (`mark` is `historyMark`
    /// from before that round's pull). A history clear pulled then happened before this device
    /// was part of the space: the history it already had stays (and so do its icons). Only what
    /// this round pulled in is dropped when it is older than the clear, and the clear is
    /// remembered so older remote days stay filtered.
    static func applyJoining(_ s: Store, _ ctx: Ctx, kind: String, key: String, del: Bool, data: Any, mark: Int64) -> Changes {
        guard kind == hclear, !del else { return apply(s, ctx, kind: kind, key: key, del: del, data: data) }
        let until = ((data as? [String: Any])?["until"] as? NSNumber)?.int64Value ?? 0
        guard until > historyCleared(s) else { return [] }
        let n = (try? s.db.run("DELETE FROM history WHERE id > ? AND visited_at <= ?", [.int(mark), .int(until)])) ?? 0
        s.metaSet("history_cleared_at", String(until))
        return n > 0 ? .history : []
    }

    /// Applies a remote item locally. Returns what changed.
    static func apply(_ s: Store, _ ctx: Ctx, kind: String, key: String, del: Bool, data: Any) -> Changes {
        let d = data as? [String: Any] ?? [:]
        switch kind {
        case bm:
            if del { return s.removeBookmark(key) ? .bookmarks : [] }
            guard webURL(key) else { return [] }
            let title = d["title"] as? String ?? key
            let created = (d["created"] as? NSNumber)?.int64Value ?? ctx.nowS
            s.upsertBookmark(url: key, title: short(title), created: created)
            return .bookmarks
        case set:
            guard !del, validSetting(key, data) else { return [] }
            if let cur = settingValue(s, key), JSON.text(cur) == JSON.text(data) { return [] }
            s.setSetting(key, data)
            return .settings
        case site:
            if del { s.removeSiteAdblock(key) } else if let on = d["on"] as? Bool { s.setSiteAdblock(key, on) }
            return .sites
        case hclear:
            let until = (d["until"] as? NSNumber)?.int64Value ?? 0
            guard !del, until > historyCleared(s) else { return [] }
            _ = try? s.db.run("DELETE FROM history WHERE visited_at <= ?", [.int(until)])
            s.clearSiteIcons()
            s.metaSet("history_cleared_at", String(until))
            s.compact()
            return [.history, .icons]
        case hist:
            guard !del, historyEnabled(s), let dayN = Int64(key), dayN >= firstDay(ctx.nowS) else { return [] }
            let cleared = historyCleared(s)
            var added = 0
            try? s.db.transaction {
                for e in d["v"] as? [[Any]] ?? [] {
                    guard e.count >= 3, let url = e[0] as? String, let title = e[1] as? String,
                          let t = (e[2] as? NSNumber)?.int64Value,
                          webURL(url), t > cleared, floorDiv(t, day) == dayN else { continue }
                    let latest = (try? s.db.query("SELECT MAX(visited_at) FROM history WHERE url = ? AND visited_at >= ? AND visited_at < ?",
                                                  [.text(url), .int(dayN * day), .int((dayN + 1) * day)]))?.first?.first?.int
                    if latest == nil || latest! < t {
                        try s.db.run("INSERT INTO history(url, title, visited_at) VALUES (?, ?, ?)", [.text(url), .text(short(title)), .int(t)])
                        added += 1
                    } else if latest == t {
                        // Same visit, title changed later (e.g. "(2) Inbox"): take the remote
                        // title, otherwise both sides would push their version back and forth.
                        let mine = (try s.db.query("SELECT title FROM history WHERE url = ? AND visited_at = ? LIMIT 1",
                                                   [.text(url), .int(t)])).first?.first?.text ?? ""
                        if short(mine) != short(title) {
                            added += try s.db.run("UPDATE history SET title = ? WHERE url = ? AND visited_at = ?",
                                                  [.text(short(title)), .text(url), .int(t)])
                        }
                    }
                }
            }
            return added > 0 ? .history : []
        case tabs:
            return key == ctx.device ? [] : .tabs
        default:
            return []
        }
    }

    /// Open tabs of other devices (newest first, last 14 days, only with tabs). Held to the
    /// rules of bookmarks: only http(s) addresses, short titles, and the active one must still
    /// be in the list.
    static func remoteTabs(_ s: Store, own: String, nowMs: Int64) -> [RemoteDevice] {
        SyncState.all(s, kind: tabs)
            .filter { $0.key != own && !$0.hash.isEmpty }
            .compactMap { st -> RemoteDevice? in
                guard let text = st.data, let v = JSON.parse(text) as? [String: Any] else { return nil }
                let remoteActive = (v["a"] as? NSNumber)?.intValue
                var list: [RemoteDevice.Tab] = []
                var active: Int?
                for (i, t) in (v["tabs"] as? [[String: Any]] ?? []).enumerated() where list.count < maxTabs {
                    guard let u = t["u"] as? String, webURL(u) else { continue }
                    if i == remoteActive { active = list.count }
                    list.append(RemoteDevice.Tab(url: u, title: short(t["t"] as? String ?? u)))
                }
                let at = (v["at"] as? NSNumber)?.int64Value ?? 0
                guard !list.isEmpty, nowMs - at < 14 * day * 1000 else { return nil }
                return RemoteDevice(id: st.key, name: short(v["name"] as? String ?? "PC"), os: v["os"] as? String ?? "",
                                    tabs: list, active: active, at: at)
            }
            .sorted { $0.at > $1.at }
    }
}

struct RemoteDevice: Identifiable, Hashable {
    struct Tab: Hashable { let url: String; let title: String }
    let id: String
    let name: String
    let os: String
    let tabs: [Tab]
    let active: Int?
    let at: Int64

    var activeTab: Tab? {
        if let a = active, tabs.indices.contains(a) { return tabs[a] }
        return tabs.first
    }
}

/// What this device last knew about one item (`sync_state`).
struct SyncState: Equatable {
    var kind: String
    var key: String
    var clock: Int64
    var hash: String
    var dirty: Bool
    var data: String?

    static func get(_ s: Store, _ kind: String, _ key: String) -> SyncState? {
        (try? s.db.query("SELECT kind, key, clock, hash, dirty, data FROM sync_state WHERE kind = ? AND key = ?", [.text(kind), .text(key)]))?
            .first.map(row)
    }

    static func all(_ s: Store, kind: String? = nil) -> [SyncState] {
        let rows = kind.map { (try? s.db.query("SELECT kind, key, clock, hash, dirty, data FROM sync_state WHERE kind = ?", [.text($0)])) ?? [] }
            ?? ((try? s.db.query("SELECT kind, key, clock, hash, dirty, data FROM sync_state")) ?? [])
        return rows.map(row)
    }

    func put(_ s: Store) {
        _ = try? s.db.run("""
            INSERT INTO sync_state(kind, key, clock, hash, dirty, data) VALUES (?, ?, ?, ?, ?, ?)
            ON CONFLICT(kind, key) DO UPDATE SET clock = excluded.clock, hash = excluded.hash, dirty = excluded.dirty, data = excluded.data
            """, [.text(kind), .text(key), .int(clock), .text(hash), .int(dirty ? 1 : 0), data.map { SQLValue.text($0) } ?? SQLValue.null])
    }

    static func delete(_ s: Store, _ kind: String, _ key: String) {
        _ = try? s.db.run("DELETE FROM sync_state WHERE kind = ? AND key = ?", [.text(kind), .text(key)])
    }

    static func setClean(_ s: Store, _ kind: String, _ key: String, clock: Int64) {
        _ = try? s.db.run("UPDATE sync_state SET dirty = 0 WHERE kind = ? AND key = ? AND clock = ?", [.text(kind), .text(key), .int(clock)])
    }

    private static func row(_ r: [SQLValue]) -> SyncState {
        SyncState(kind: r[0].text ?? "", key: r[1].text ?? "", clock: r[2].int ?? 0, hash: r[3].text ?? "",
                  dirty: (r[4].int ?? 0) != 0, data: r[5].text)
    }
}
