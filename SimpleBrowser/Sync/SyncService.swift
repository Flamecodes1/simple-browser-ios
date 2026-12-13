import Foundation
import SwiftUI

/// Runs Simple Sync in the background: a round 3 s after start, after local changes,
/// when the app comes to the front and every 2 minutes while it is open.
@MainActor
final class SyncService: ObservableObject {
    @Published private(set) var enabled = false
    @Published private(set) var busy = false
    @Published private(set) var lastOk: Date?
    @Published private(set) var offline = false
    @Published private(set) var error: String?
    @Published private(set) var devices: [RemoteDevice] = []
    @Published private(set) var passphrase: String?

    /// Called on the main actor after a round changed local data.
    var onChange: (@MainActor (SyncModel.Changes) -> Void)?

    let store: Store
    let net: SyncTransport
    private var keys: SyncKeys?
    private var due: Date?
    private var lastRound: Date?
    private var loop: Task<Void, Never>?
    private var wake: CheckedContinuation<Void, Never>?
    /// "Delete on the server" is running.
    private var forgetting = false

    static let idle: TimeInterval = 120
    static let focusGap: TimeInterval = 30
    /// UI tests run with their own (empty) key, never the real one.
    private static let account = ProcessInfo.processInfo.arguments.contains("-uitest") ? "secret-uitest" : "secret"

    init(store: Store, net: SyncTransport = SupabaseTransport()) {
        self.store = store
        self.net = net
        if let d = Keychain.load(account: Self.account), let f = JSON.object(d),
           let k = f["k"] as? String, let s = (f["s"] as? String).flatMap({ Data(hex: $0) }), s.count == 32 {
            passphrase = k
            keys = SyncKeys(seed: s)
            enabled = true
            lastOk = store.metaInt("last_ok").map { Date(timeIntervalSince1970: Double($0) / 1000) }
            due = Date().addingTimeInterval(3)
            refreshDevices()
        }
        loop = Task { [weak self] in await self?.run() }
    }

    var deviceId: String {
        if let id = store.metaGet("device") { return id }
        let id = String(SyncCrypto.generatePassphrase().lowercased().prefix(16))
        store.metaSet("device", id)
        return id
    }

    var formattedKey: String? { passphrase.map(SyncCrypto.format) }

    // MARK: triggers

    func poke(after: TimeInterval = 0) {
        guard keys != nil else { return }
        let at = Date().addingTimeInterval(after)
        due = min(due ?? at, at)
        wake?.resume(); wake = nil
    }

    func pokeFocus() {
        if let t = lastRound, Date().timeIntervalSince(t) < Self.focusGap { return }
        poke(after: 0.5)
    }

    // MARK: worker

    private func run() async {
        while !Task.isCancelled {
            guard let keys else { await sleep(until: nil); continue }
            if forgetting { await sleep(until: Date().addingTimeInterval(1)); continue }
            let at = due ?? (lastRound ?? Date()).addingTimeInterval(Self.idle)
            if at > Date() { await sleep(until: at); continue }
            due = nil
            busy = true
            let result = await round(keys)
            busy = false
            lastRound = Date()
            guard self.keys?.space == keys.space else {
                store.syncReset() // switched off or to another key meanwhile: drop what this round wrote
                continue
            }
            if forgetting { continue } // disable() finishes the job
            switch result {
            case .success(let report):
                lastOk = Date(); offline = false; error = nil
                if !report.changes.isEmpty { onChange?(report.changes) }
                refreshDevices()
            case .failure(.offline):
                offline = true
            case .failure(let e):
                offline = false; error = e.description
            }
        }
    }

    private func sleep(until: Date?) async {
        let timer: Task<Void, Never>? = until.map { at in
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(max(0, at.timeIntervalSinceNow) * 1e9))
                await self?.wakeUp()
            }
        }
        await withCheckedContinuation { c in wake = c }
        timer?.cancel()
    }

    private func wakeUp() { wake?.resume(); wake = nil }

    private func ctx() -> SyncModel.Ctx {
        SyncModel.Ctx(device: deviceId, deviceName: "iPhone", nowS: unixNow())
    }

    private func round(_ keys: SyncKeys) async -> Result<SyncReport, NetError> {
        let store = store, net = net, ctx = ctx()
        do {
            return .success(try await SyncEngine(store: store, keys: keys, net: net, ctx: ctx, nowMs: unixMs()).round())
        } catch NetError.unknown {
            // Switched off ("delete on the server") while this round ran: don't re-create it.
            guard !forgetting, self.keys?.space == keys.space else { return .failure(.unknown) }
            // The space was deleted on another device: start fresh with the same key.
            store.syncReset()
            do {
                return .success(try await SyncEngine(store: store, keys: keys, net: net, ctx: ctx, nowMs: unixMs()).round())
            } catch let e as NetError { return .failure(e) } catch { return .failure(.other("\(error)")) }
        } catch let e as NetError {
            return .failure(e)
        } catch {
            return .failure(.other("\(error)"))
        }
    }

    func refreshDevices() {
        devices = enabled ? SyncModel.remoteTabs(store, own: deviceId, nowMs: unixMs()) : []
    }

    // MARK: commands

    /// Creates a new sync space and returns the key to show.
    func create() async throws -> String {
        let p = SyncCrypto.generatePassphrase()
        let seed = await Self.derive(p)
        let k = SyncKeys(seed: seed)
        _ = try await net.open(space: k.space, token: k.token)
        try enable(p, seed: seed, keys: k)
        return SyncCrypto.format(p)
    }

    /// Joins an existing space with a key typed in or from a `simplebrowser://sync?k=` link.
    func join(_ input: String) async throws {
        guard let p = SyncCrypto.normalize(input) else { throw NetError.other("Schlüssel ungültig") }
        if p == passphrase { poke(); return }
        let seed = await Self.derive(p)
        let k = SyncKeys(seed: seed)
        do {
            _ = try await net.pull(space: k.space, token: k.token, since: 0, limit: 1)
        } catch NetError.unknown {
            throw NetError.other("Diesen Schlüssel gibt es nicht")
        } catch NetError.forbidden {
            throw NetError.other("Diesen Schlüssel gibt es nicht")
        }
        try enable(p, seed: seed, keys: k)
    }

    private func enable(_ p: String, seed: Data, keys k: SyncKeys) throws {
        store.syncReset()
        let secret = Data(JSON.text(["k": p, "s": seed.hex]).utf8)
        guard Keychain.save(secret, account: Self.account) else {
            throw NetError.other("Schlüssel konnte nicht gespeichert werden")
        }
        passphrase = p
        keys = k
        enabled = true
        error = nil
        lastOk = nil
        poke()
    }

    /// Switches sync off on this device; `forget` also deletes the data on the server.
    func disable(forget: Bool) async throws {
        if forget, let k = keys {
            // No new rounds meanwhile, and a running one must not re-create the space.
            forgetting = true
            defer { forgetting = false }
            do {
                try await net.forget(space: k.space, token: k.token)
            } catch NetError.unknown {}
        }
        _ = Keychain.delete(account: Self.account)
        store.syncReset()
        keys = nil; passphrase = nil; due = nil
        enabled = false; error = nil; offline = false; lastOk = nil; devices = []
    }

    /// PBKDF2 with 600 000 rounds takes a moment: keep it off the main thread.
    private static func derive(_ p: String) async -> Data {
        await Task.detached(priority: .userInitiated) { SyncCrypto.seed(passphrase: p) }.value
    }
}
