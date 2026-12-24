import XCTest
@testable import SimpleBrowser

/// In-memory server with the same rules as the SQL functions (mirror of the PC's FakeServer).
final class FakeServer: SyncTransport, @unchecked Sendable {
    private let lock = NSLock()
    var spaces: [String: String] = [:]
    var items: [String: WireItem] = [:] // "space/id"
    var rev: Int64 = 0

    private func auth(_ space: String, _ token: String) throws {
        guard let t = spaces[space] else { throw NetError.unknown }
        if t != token { throw NetError.forbidden }
    }

    func open(space: String, token: String) async throws -> Int64 {
        lock.lock(); defer { lock.unlock() }
        if spaces[space] == nil { spaces[space] = token }
        try auth(space, token)
        return rev
    }

    func pull(space: String, token: String, since: Int64, limit: Int) async throws -> PullPage {
        lock.lock(); defer { lock.unlock() }
        try auth(space, token)
        var v = items.filter { $0.key.hasPrefix(space + "/") && $0.value.rev > since }.map(\.value).sorted { $0.rev < $1.rev }
        let more = v.count > limit
        v = Array(v.prefix(limit))
        return PullPage(items: v, more: more, rev: v.last?.rev ?? since)
    }

    func push(space: String, token: String, items list: [WireItem]) async throws -> [String] {
        lock.lock(); defer { lock.unlock() }
        try auth(space, token)
        var refused: [String] = []
        for it in list {
            let k = space + "/" + it.id
            if let old = items[k], old.clock >= it.clock {
                refused.append(it.id)
            } else {
                rev += 1
                var w = it
                w.rev = rev
                items[k] = w
            }
        }
        return refused
    }

    func forget(space: String, token: String) async throws {
        lock.lock(); defer { lock.unlock() }
        try auth(space, token)
        spaces[space] = nil
        items = items.filter { !$0.key.hasPrefix(space + "/") }
    }
}

final class EngineTests: XCTestCase {
    static let nowS: Int64 = 1_765_000_000 // Dec 2025
    static let day: Int64 = 86_400
    let keys = SyncKeys(seed: Data(repeating: 3, count: 32))

    @discardableResult
    func run(_ s: Store, _ net: FakeServer, _ dev: String, _ t: Int64, keys k: SyncKeys? = nil) async throws -> SyncReport {
        let ctx = SyncModel.Ctx(device: dev, deviceName: "Gerät \(dev)", nowS: Self.nowS + t)
        return try await SyncEngine(store: s, keys: k ?? keys, net: net, ctx: ctx, nowMs: (Self.nowS + t) * 1000).round()
    }

    func mem() -> Store { Store(db: .memory()) }
    func urls(_ s: Store) -> [String] { s.bookmarks().map(\.url) }

    func testBookmarksAndSettingsTravelBothWays() async throws {
        let net = FakeServer(), pc = mem(), phone = mem()
        pc.addBookmark(url: "https://a.example/", title: "A")
        pc.setSetting("look", "sw")
        pc.setSetting("theme", "dark")
        pc.setSetting("historyEnabled", false) // local only

        try await run(pc, net, "pc", 0)
        let r = try await run(phone, net, "phone", 1)
        XCTAssertTrue(r.changes.contains(.bookmarks) && r.changes.contains(.settings))
        XCTAssertEqual(urls(phone), ["https://a.example/"])
        XCTAssertEqual(phone.setting("look") as? String, "sw")
        XCTAssertEqual(phone.setting("theme") as? String, "dark")
        XCTAssertNil(phone.setting("historyEnabled"), "device-specific setting must not travel")

        phone.addBookmark(url: "https://b.example/", title: "B")
        phone.removeBookmark("https://a.example/")
        try await run(phone, net, "phone", 10)
        try await run(pc, net, "pc", 20)
        XCTAssertEqual(urls(pc), ["https://b.example/"])

        let again = try await run(pc, net, "pc", 30)
        XCTAssertEqual(again.pushed, 0, "nothing changed, nothing sent")
    }

    func testNewDeviceTakesOverExistingSettings() async throws {
        let net = FakeServer(), pc = mem()
        pc.setSetting("look", "sw")
        try await run(pc, net, "pc", 0)

        let phone = mem()
        phone.addBookmark(url: "https://mine.example/", title: "Mine")
        try await run(phone, net, "phone", 100)
        XCTAssertEqual(phone.setting("look") as? String, "sw")
        try await run(pc, net, "pc", 200)
        XCTAssertEqual(urls(pc), ["https://mine.example/"])
        XCTAssertEqual(pc.setting("look") as? String, "sw")
    }

    func testLastWriterWins() async throws {
        let net = FakeServer(), pc = mem(), phone = mem()
        pc.addBookmark(url: "https://x.example/", title: "Alt")
        try await run(pc, net, "pc", 0)
        try await run(phone, net, "phone", 1)
        pc.addBookmark(url: "https://x.example/", title: "PC")
        phone.addBookmark(url: "https://x.example/", title: "Phone")
        try await run(pc, net, "pc", 10)
        try await run(phone, net, "phone", 20)
        try await run(pc, net, "pc", 30)
        XCTAssertEqual(pc.bookmarks()[0].title, "Phone")
        XCTAssertEqual(phone.bookmarks()[0].title, "Phone")
    }

    func testHistoryMergesAndClearTravels() async throws {
        let net = FakeServer(), pc = mem(), phone = mem()
        let day = Self.nowS - Self.nowS % Self.day
        pc.addHistory(url: "https://pc.example/", title: "PC", at: day + 100)
        phone.addHistory(url: "https://phone.example/", title: "Phone", at: day + 200)
        pc.addHistory(url: "https://old.example/", title: "Old", at: day - 100 * Self.day)
        try await run(pc, net, "pc", 0)
        try await run(phone, net, "phone", 1)
        try await run(pc, net, "pc", 2)
        func set(_ s: Store) -> [String] { s.history(limit: 100).map(\.url).sorted() }
        XCTAssertEqual(set(pc), ["https://old.example/", "https://pc.example/", "https://phone.example/"])
        XCTAssertEqual(set(phone), ["https://pc.example/", "https://phone.example/"])
        let a = try await run(pc, net, "pc", 3)
        let b = try await run(phone, net, "phone", 4)
        XCTAssertEqual(a.pushed + b.pushed, 0, "no ping-pong")

        // Cleared "now" (real time is later than the test clock): everything goes.
        pc.clearHistory()
        try await run(pc, net, "pc", 10)
        try await run(phone, net, "phone", 11)
        XCTAssertTrue(set(phone).isEmpty)
        XCTAssertTrue(set(pc).isEmpty)
    }

    func testTabsOfOtherDevicesAreListed() async throws {
        let net = FakeServer(), pc = mem(), phone = mem()
        pc.saveSession([SessionTab(url: "simple://newtab", title: "Neu"), SessionTab(url: "https://read.example/", title: "Lesen")], active: 1)
        try await run(pc, net, "pc", 0)
        let r = try await run(phone, net, "phone", 5)
        XCTAssertTrue(r.changes.contains(.tabs))
        let list = SyncModel.remoteTabs(phone, own: "phone", nowMs: (Self.nowS + 5) * 1000)
        XCTAssertEqual(list.count, 1)
        XCTAssertEqual(list[0].name, "Gerät pc")
        XCTAssertEqual(list[0].tabs.first?.url, "https://read.example/")
        XCTAssertEqual(list[0].activeTab?.title, "Lesen")
        XCTAssertTrue(SyncModel.remoteTabs(pc, own: "pc", nowMs: (Self.nowS + 5) * 1000).allSatisfy { $0.name != "Gerät pc" })
    }

    func testServerOnlySeesCiphertext() async throws {
        let net = FakeServer(), pc = mem()
        pc.addBookmark(url: "https://secret.example/", title: "Geheim")
        try await run(pc, net, "pc", 0)
        XCTAssertFalse(net.items.isEmpty)
        for w in net.items.values {
            let text = String(decoding: w.blob, as: UTF8.self)
            XCTAssertFalse(text.contains("secret") || text.contains("Geheim"))
            XCTAssertEqual((w.blob.count - 28) % 256, 0)
        }
    }

    func testWrongKeyIsRefused() async throws {
        let net = FakeServer(), pc = mem()
        try await run(pc, net, "pc", 0)
        var other = keys
        other.token = String(repeating: "00", count: 32)
        do {
            try await run(pc, net, "pc", 1, keys: other)
            XCTFail("must fail")
        } catch {
            XCTAssertEqual(error as? NetError, .forbidden)
        }
    }

    /// Talks to the real Supabase server: create a space, push, pull back, delete it.
    /// Only with TEST_RUNNER_SIMPLE_LIVE=1 (CI sets it).
    func testLiveServerRoundTrip() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SIMPLE_LIVE"] == "1", "live test off")
        let net = SupabaseTransport()
        let k = SyncKeys(seed: SyncCrypto.seed(passphrase: SyncCrypto.generatePassphrase()))
        let a = mem(), b = mem()
        a.addBookmark(url: "https://live.example/", title: "Live")
        let ctxA = SyncModel.Ctx(device: "ios-ci-a", deviceName: "CI", nowS: unixNow())
        _ = try await SyncEngine(store: a, keys: k, net: net, ctx: ctxA, nowMs: unixMs()).round()
        let ctxB = SyncModel.Ctx(device: "ios-ci-b", deviceName: "CI", nowS: unixNow())
        _ = try await SyncEngine(store: b, keys: k, net: net, ctx: ctxB, nowMs: unixMs()).round()
        XCTAssertEqual(urls(b), ["https://live.example/"])
        let page = try await net.pull(space: k.space, token: k.token, since: 0, limit: 500)
        for it in page.items {
            XCTAssertFalse(String(decoding: it.blob, as: UTF8.self).contains("live.example"))
        }
        try await net.forget(space: k.space, token: k.token)
        do {
            _ = try await net.pull(space: k.space, token: k.token, since: 0, limit: 1)
            XCTFail("space must be gone")
        } catch {
            XCTAssertEqual(error as? NetError, .unknown)
        }
    }

    func testLaterTitleOfSameVisitSettles() async throws {
        let net = FakeServer(), pc = mem(), phone = mem()
        let day = Self.nowS - Self.nowS % Self.day
        pc.addHistory(url: "https://mail.example/", title: "", at: day + 100)
        try await run(pc, net, "pc", 0)
        try await run(phone, net, "phone", 1)
        // The page sets its title after the visit was recorded (same visited_at).
        pc.updateHistoryTitle(url: "https://mail.example/", title: "(2) Mail")
        try await run(pc, net, "pc", 2)
        try await run(phone, net, "phone", 3)
        XCTAssertEqual(phone.history().first?.title, "(2) Mail")
        let a = try await run(pc, net, "pc", 4)
        let b = try await run(phone, net, "phone", 5)
        let c = try await run(pc, net, "pc", 6)
        XCTAssertEqual([a.pushed, b.pushed, c.pushed], [0, 0, 0], "no ping-pong")
    }

    func testPushWhoseAnswerGotLostIsNotRetriedForever() async throws {
        let net = LossyServer(), pc = mem()
        try await run(pc, net.inner, "pc", 0)
        pc.addBookmark(url: "https://lost.example/", title: "Lost")
        net.loseNext = true
        do {
            let ctx = SyncModel.Ctx(device: "pc", deviceName: "Gerät pc", nowS: Self.nowS + 1)
            _ = try await SyncEngine(store: pc, keys: keys, net: net, ctx: ctx, nowMs: (Self.nowS + 1) * 1000).round()
            XCTFail("answer was lost")
        } catch {}
        let ctx2 = SyncModel.Ctx(device: "pc", deviceName: "Gerät pc", nowS: Self.nowS + 2)
        _ = try await SyncEngine(store: pc, keys: keys, net: net, ctx: ctx2, nowMs: (Self.nowS + 2) * 1000).round()
        XCTAssertTrue(SyncState.all(pc).allSatisfy { !$0.dirty })
        let r = try await run(pc, net.inner, "pc", 3)
        XCTAssertEqual(r.pushed, 0)
    }

    func testOldHistoryClearDoesNotTravelWhenJoining() async throws {
        let net = FakeServer(), pc = mem()
        let day = Self.nowS - Self.nowS % Self.day
        pc.addHistory(url: "https://kept.example/", title: "Kept", at: day + 100)
        try await run(pc, net, "pc", 0)
        let phone = mem()
        phone.clearHistory() // long before joining
        phone.syncReset() // what joining does
        try await run(phone, net, "phone", 10)
        try await run(pc, net, "pc", 20)
        XCTAssertEqual(pc.history().count, 1, "PC history must survive")
        XCTAssertEqual(phone.history().count, 1, "phone gets the PC history")
    }

    /// The app learned to sync more settings: its defaults must not overwrite the PC's choice.
    func testSettingsAddedByAnUpdateKeepThePcsChoice() async throws {
        let net = FakeServer(), pc = mem(), phone = mem()
        pc.setSetting("quotes", true)
        pc.setSetting("autoGroup", false)
        try await run(pc, net, "pc", 0)
        try await run(phone, net, "phone", 1)
        XCTAssertEqual(phone.setting("quotes") as? Bool, true)

        // The phone as an older build left it: remote items stored without being applied (empty
        // hash), own defaults, another model id.
        phone.setSetting("quotes", false)
        phone.setSetting("autoGroup", true)
        for key in ["quotes", "autoGroup"] {
            var st = try XCTUnwrap(SyncState.get(phone, SyncModel.set, key))
            st.hash = ""
            st.dirty = false
            st.put(phone)
        }
        phone.metaSet("model", "searchEngine,theme")
        pc.setSetting("theme", "dark")
        try await run(pc, net, "pc", 5)

        let r = try await run(phone, net, "phone", 100)
        XCTAssertEqual(phone.setting("quotes") as? Bool, true)
        XCTAssertEqual(phone.setting("autoGroup") as? Bool, false)
        XCTAssertEqual(phone.setting("theme") as? String, "dark")
        XCTAssertEqual(r.pushed, 0)

        // Same model again: own changes travel as before.
        phone.setSetting("quotes", false)
        let r2 = try await run(phone, net, "phone", 300)
        XCTAssertEqual(r2.pushed, 1)
        try await run(pc, net, "pc", 400)
        XCTAssertEqual(pc.setting("quotes") as? Bool, false)
    }

    func testClearFromBeforeJoiningKeepsOwnHistory() async throws {
        let net = FakeServer(), pc = mem(), phone = mem()
        let day = Self.nowS - Self.nowS % Self.day
        pc.addHistory(url: "https://pc.example/", title: "PC", at: day + 100)
        try await run(pc, net, "pc", 0)
        pc.clearHistory() // before the phone joined
        try await run(pc, net, "pc", 1)

        phone.addHistory(url: "https://mine.example/", title: "Mine", at: day + 50)
        phone.putSiteIcon("mine.example", Data([1]))
        try await run(phone, net, "phone", 10)
        XCTAssertEqual(phone.history().map(\.url), ["https://mine.example/"])
        XCTAssertNotNil(phone.siteIcon("mine.example"), "own icons stay")
        let again = try await run(phone, net, "phone", 11)
        XCTAssertEqual(again.pushed, 0)
    }

    func testAJoinThatFailsHalfwayIsStillAJoin() async throws {
        let net = FlakyServer(), pc = mem(), phone = mem()
        for i in 0..<4 { pc.addBookmark(url: "https://pc\(i).example/", title: "PC") }
        pc.setSetting("look", "sw")
        try await run(pc, net.inner, "pc", 0)

        net.failAtPull = 2
        let ctx = SyncModel.Ctx(device: "phone", deviceName: "iPhone", nowS: Self.nowS + 10)
        let failing = SyncEngine(store: phone, keys: keys, net: net, ctx: ctx, nowMs: (Self.nowS + 10) * 1000)
        do {
            _ = try await failing.round()
            XCTFail("the second page fails")
        } catch {}
        XCTAssertNotNil(phone.metaInt("last_rev"), "the first page was taken")

        net.failAtPull = 0
        let ctx2 = SyncModel.Ctx(device: "phone", deviceName: "iPhone", nowS: Self.nowS + 20)
        _ = try await SyncEngine(store: phone, keys: keys, net: net, ctx: ctx2, nowMs: (Self.nowS + 20) * 1000).round()
        XCTAssertEqual(phone.setting("look") as? String, "sw")
        XCTAssertEqual(urls(phone).count, 4)
        XCTAssertNil(phone.metaGet("join_mark"))
        try await run(pc, net.inner, "pc", 30)
        XCTAssertEqual(pc.setting("look") as? String, "sw", "the phone's defaults did not win")
    }

    /// Building one item must give the same payload as building all of them.
    func testSingleItemMatchesTheFullSet() {
        let s = mem()
        let day = Self.nowS - Self.nowS % Self.day
        s.addBookmark(url: "https://a.example/", title: "A")
        s.setSiteAdblock("a.example", false)
        s.setSetting("quotes", true)
        s.addHistory(url: "https://a.example/1", title: "1", at: day + 5)
        s.addHistory(url: "https://a.example/2", title: "2", at: day - Self.day + 5)
        s.metaSet("history_cleared_at", String(day - 5 * Self.day))
        s.saveSession([SessionTab(url: "https://a.example/", title: "A")], active: 0)
        let ctx = SyncModel.Ctx(device: "d", deviceName: "iPhone", nowS: Self.nowS)
        let all = SyncModel.localItems(s, ctx)
        XCTAssertEqual(all.count, SyncModel.syncedSettings.count + 6)
        for (k, v) in all {
            XCTAssertEqual(SyncModel.localItem(s, ctx, k).map(SyncModel.hash), SyncModel.hash(v), "\(k)")
        }
        XCTAssertNil(SyncModel.localItem(s, ctx, SyncModel.Key(kind: SyncModel.set, key: "historyEnabled")))
    }

    /// Values the PC's start page can have (`WIDE_SLOTS`, `SIDE_SLOTS` in storage.rs).
    func testKnowsAllStartPageValuesOfThePc() {
        for v in ["schnell", "stream", "stocks", "weltzeit", "aufgaben", "none"] { XCTAssertTrue(SyncModel.validSetting("homeWide", v), v) }
        for v in ["musik", "downloads", "fokus", "none"] { XCTAssertTrue(SyncModel.validSetting("homeSide", v), v) }
        XCTAssertFalse(SyncModel.validSetting("homeWide", "quatsch"))
    }

    func testTooManyLongTabsAreCutButNeverTheActiveOne() {
        let long = "https://x.example/" + String(repeating: "a", count: 1900)
        let tabs = (0..<60).map { SessionTab(url: long + String($0), title: "T") }
        let v = SyncModel.tabsPayload("iPhone", tabs, active: 59)
        XCTAssertLessThanOrEqual(JSON.text(v).utf8.count, SyncModel.maxDayBytes)
        let list = v["tabs"] as? [[String: String]] ?? []
        let a = v["a"] as? Int ?? -1
        XCTAssertTrue(list.indices.contains(a) && list[a]["u"] == long + "59")
    }

    func testTitlesAreCutLikeOnThePc() {
        // 199 letters + a flag (2 scalars): the PC keeps 200 scalars = half the flag.
        let t = String(repeating: "a", count: 199) + "🇩🇪"
        XCTAssertEqual(SyncModel.short(t).unicodeScalars.count, 200)
    }
}

/// Serves two items per page and fails one pull.
final class FlakyServer: SyncTransport, @unchecked Sendable {
    let inner = FakeServer()
    var pulls = 0
    var failAtPull = 0

    func open(space: String, token: String) async throws -> Int64 { try await inner.open(space: space, token: token) }
    func pull(space: String, token: String, since: Int64, limit: Int) async throws -> PullPage {
        pulls += 1
        if pulls == failAtPull { throw NetError.offline("timeout") }
        return try await inner.pull(space: space, token: token, since: since, limit: 2)
    }
    func push(space: String, token: String, items: [WireItem]) async throws -> [String] {
        try await inner.push(space: space, token: token, items: items)
    }
    func forget(space: String, token: String) async throws { try await inner.forget(space: space, token: token) }
}

/// Commits pushes but loses the answer once (app suspended, timeout).
final class LossyServer: SyncTransport, @unchecked Sendable {
    let inner = FakeServer()
    var loseNext = false

    func open(space: String, token: String) async throws -> Int64 { try await inner.open(space: space, token: token) }
    func pull(space: String, token: String, since: Int64, limit: Int) async throws -> PullPage {
        try await inner.pull(space: space, token: token, since: since, limit: limit)
    }
    func push(space: String, token: String, items: [WireItem]) async throws -> [String] {
        let r = try await inner.push(space: space, token: token, items: items)
        if loseNext { loseNext = false; throw NetError.offline("lost") }
        return r
    }
    func forget(space: String, token: String) async throws { try await inner.forget(space: space, token: token) }
}
