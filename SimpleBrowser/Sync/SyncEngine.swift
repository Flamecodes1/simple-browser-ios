import Foundation

/// An item as the server stores it.
struct WireItem: Equatable {
    var id: String
    var clock: Int64
    var rev: Int64
    var blob: Data
}

struct PullPage {
    var items: [WireItem]
    var more: Bool
    var rev: Int64
}

enum NetError: Error, Equatable, CustomStringConvertible {
    case offline(String)
    case forbidden
    case unknown
    case quota
    case limit
    case other(String)

    var description: String {
        switch self {
        case .offline: return "Keine Verbindung"
        case .forbidden: return "Schlüssel passt nicht"
        case .unknown: return "Sync-Raum nicht gefunden"
        case .quota: return "Speicher voll"
        case .limit: return "Heute zu viele neue Sync-Räume"
        case .other(let e): return e
        }
    }
}

/// The four server functions (Supabase RPC in the app, in memory in tests).
protocol SyncTransport {
    func open(space: String, token: String) async throws -> Int64
    func pull(space: String, token: String, since: Int64, limit: Int) async throws -> PullPage
    /// Returns the ids the server refused (it has a newer or equal clock).
    func push(space: String, token: String, items: [WireItem]) async throws -> [String]
    func forget(space: String, token: String) async throws
}

struct SyncReport {
    var pulled = 0
    var pushed = 0
    var changes: SyncModel.Changes = []
}

/// One sync round: detect local changes, pull, apply, push. Same rules as the PC
/// (`sync/engine.rs`): per item the higher clock wins, history days are merged.
final class SyncEngine {
    static let pushBatch = 200
    static let clockShift: Int64 = 4096

    let store: Store
    let keys: SyncKeys
    let net: SyncTransport
    let ctx: SyncModel.Ctx
    let nowMs: Int64
    private var clock: Int64 = 0
    /// Everything remote items changed locally so far in this round. A round that fails later
    /// (push timeout, "Speicher voll") has written these changes all the same, and its caller
    /// still has to show them: the next round does not report them again.
    private(set) var applied: SyncModel.Changes = []
    /// Set in the round that joins the space: history row id before the pull.
    private var joinMark: Int64?

    init(store: Store, keys: SyncKeys, net: SyncTransport, ctx: SyncModel.Ctx, nowMs: Int64) {
        self.store = store
        self.keys = keys
        self.net = net
        self.ctx = ctx
        self.nowMs = nowMs
    }

    private func tick() -> Int64 {
        clock = max(nowMs * Self.clockShift, clock + 1)
        return clock
    }

    /// One full round. The first round on a device pulls before it looks at local data,
    /// so a new device takes over what is already in the space.
    func round() async throws -> SyncReport {
        clock = store.metaInt("clock") ?? 0
        // Joining = no round has ever finished here. Not "no pull position": that is saved after
        // every page (a join that failed halfway has one) and deleted by `syncRestartPull`.
        let joining = store.metaGet("last_ok") == nil
        var first = joining
        // The mark of the first attempt stays until the join is through, so rows pulled by a
        // failed attempt still count as pulled in this join.
        if joining {
            let mark = store.metaInt("join_mark") ?? SyncModel.historyMark(store)
            store.metaSet("join_mark", String(mark))
            joinMark = mark
        }
        // A build that syncs more settings than the one before must take over what the space
        // holds for them before it detects local changes: otherwise its defaults count as fresh
        // edits and overwrite the other devices' choice.
        if !first, store.metaGet("model") != SyncModel.modelId {
            forgetUnchangedSettings()
            store.syncRestartPull()
            first = true
        }
        var report = SyncReport()
        if first {
            _ = try await net.open(space: keys.space, token: keys.token)
        } else {
            detect()
        }
        try await pullAll(&report)
        if first { detect() }
        for _ in 0..<3 {
            let refused = try await pushDirty(&report)
            if !refused { break }
            try await pullAll(&report)
            detect()
        }
        store.metaSet("clock", String(clock))
        store.metaSet("model", SyncModel.modelId)
        store.metaSet("last_ok", String(nowMs))
        store.metaDel("join_mark")
        return report
    }

    /// Settings whose local value is still the one stored at the last sync are pulled again. A
    /// setting edited since then has no matching hash and keeps its row, so it is not overwritten.
    private func forgetUnchangedSettings() {
        for st in SyncState.all(store, kind: SyncModel.set) where !st.dirty && !st.hash.isEmpty {
            let local = SyncModel.localItem(store, ctx, SyncModel.Key(kind: st.kind, key: st.key))
            if local.map(SyncModel.hash) == st.hash { SyncState.delete(store, st.kind, st.key) }
        }
    }

    /// Marks changed local items dirty and writes tombstones for deleted bookmarks and sites.
    private func detect() {
        let local = SyncModel.localItems(store, ctx)
        var known: [SyncModel.Key: SyncState] = [:]
        for st in SyncState.all(store) { known[SyncModel.Key(kind: st.kind, key: st.key)] = st }
        for (k, v) in local.sorted(by: { $0.key < $1.key }) {
            let h = SyncModel.hash(v)
            if known[k]?.hash == h { continue }
            SyncState(kind: k.kind, key: k.key, clock: tick(), hash: h, dirty: true, data: nil).put(store)
        }
        for (k, st) in known.sorted(by: { $0.key < $1.key }) {
            let deletable = k.kind == SyncModel.bm || k.kind == SyncModel.site
            if deletable && !st.hash.isEmpty && local[k] == nil {
                var t = st
                t.clock = tick(); t.hash = ""; t.dirty = true; t.data = nil
                t.put(store)
            }
        }
    }

    private func pullAll(_ report: inout SyncReport) async throws {
        var since = store.metaInt("last_rev") ?? 0
        while true {
            let page = try await net.pull(space: keys.space, token: keys.token, since: since, limit: 500)
            for item in page.items {
                report.pulled += 1
                let changes = accept(item)
                report.changes.formUnion(changes)
                applied.formUnion(changes)
            }
            since = max(since, page.rev)
            store.metaSet("last_rev", String(since))
            if !page.more { return }
        }
    }

    /// Decrypts and applies one remote item if it is newer than what we have.
    private func accept(_ item: WireItem) -> SyncModel.Changes {
        guard let plain = keys.open(itemId: item.id, blob: item.blob),
              let p = JSON.object(plain),
              (p["v"] as? NSNumber)?.intValue == 1,
              let kind = p["k"] as? String, let key = p["key"] as? String,
              let c = (p["c"] as? NSNumber)?.int64Value, c == item.clock,
              keys.itemId(kind: kind, key: key) == item.id
        else { return [] } // not ours / damaged: ignore
        let del = p["del"] as? Bool ?? false
        let data = p["data"] ?? NSNull()
        clock = max(clock, c)
        if let known = SyncState.get(store, kind, key), known.clock >= c {
            // Our own push landed although its answer got lost: the server has exactly
            // what we wanted to send, so stop pushing (it would be refused forever).
            if known.dirty, known.clock == c, p["d"] as? String == ctx.device {
                SyncState.setClean(store, kind, key, clock: c)
            }
            return []
        }
        if kind == SyncModel.tabs && key == ctx.device { return [] }

        let ch = joinMark.map { SyncModel.applyJoining(store, ctx, kind: kind, key: key, del: del, data: data, mark: $0) }
            ?? SyncModel.apply(store, ctx, kind: kind, key: key, del: del, data: data)
        let remoteHash = del ? "" : SyncModel.hash(data)
        let local = kind == SyncModel.tabs ? nil : SyncModel.localItem(store, ctx, SyncModel.Key(kind: kind, key: key))
        let localHash = local.map(SyncModel.hash) ?? (kind == SyncModel.tabs ? remoteHash : "")
        let stored = (kind == SyncModel.tabs && !del) ? JSON.text(data) : nil
        // A merged history day that now holds more than the remote version goes back up.
        let merged = kind == SyncModel.hist && !del && local != nil && localHash != remoteHash
        SyncState(kind: kind, key: key, clock: merged ? tick() : c, hash: localHash, dirty: merged, data: stored).put(store)
        return ch
    }

    /// Sends all dirty items. Returns `true` if the server refused some (newer there).
    private func pushDirty(_ report: inout SyncReport) async throws -> Bool {
        let dirty = SyncState.all(store).filter(\.dirty)
        if dirty.isEmpty { return false }
        let local = SyncModel.localItems(store, ctx)
        var wire: [(SyncState, WireItem)] = []
        for st in dirty {
            let del = st.hash.isEmpty
            var data: Any = NSNull()
            if !del {
                guard let v = local[SyncModel.Key(kind: st.kind, key: st.key)] else { continue }
                data = v
            }
            if st.kind == SyncModel.tabs, var m = data as? [String: Any] {
                m["at"] = nowMs
                data = m
            }
            let plain: [String: Any] = ["v": 1, "k": st.kind, "key": st.key, "c": st.clock, "d": ctx.device, "del": del, "data": data]
            let bytes = Data(JSON.text(plain).utf8)
            if bytes.count > SyncModel.maxPlain { continue }
            let id = keys.itemId(kind: st.kind, key: st.key)
            guard let blob = try? keys.seal(itemId: id, plaintext: bytes) else { continue }
            wire.append((st, WireItem(id: id, clock: st.clock, rev: 0, blob: blob)))
        }
        var refusedAny = false
        var i = 0
        while i < wire.count {
            let chunk = wire[i..<min(i + Self.pushBatch, wire.count)]
            i += Self.pushBatch
            let refused = Set(try await net.push(space: keys.space, token: keys.token, items: chunk.map { $0.1 }))
            for (st, w) in chunk {
                if refused.contains(w.id) {
                    refusedAny = true
                } else {
                    SyncState.setClean(store, st.kind, st.key, clock: st.clock)
                    report.pushed += 1
                }
            }
        }
        return refusedAny
    }
}
