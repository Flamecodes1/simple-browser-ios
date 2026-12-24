import WebKit
import XCTest
@testable import SimpleBrowser

final class OmniboxTests: XCTestCase {
    func url(_ s: String) -> String? {
        if case .url(let u) = Omnibox.resolve(s, engine: "duckduckgo") { return u.absoluteString }
        return nil
    }

    func isSearch(_ s: String) -> Bool {
        if case .search = Omnibox.resolve(s, engine: "duckduckgo") { return true }
        return false
    }

    func testAddresses() {
        XCTAssertEqual(url("example.com"), "https://example.com")
        XCTAssertEqual(url("example.com/a?b=c"), "https://example.com/a?b=c")
        XCTAssertEqual(url("https://example.org/x"), "https://example.org/x")
        XCTAssertEqual(url("localhost:3000"), "http://localhost:3000")
        XCTAssertEqual(url("192.168.0.1"), "http://192.168.0.1")
        XCTAssertEqual(url("sub.domain.co.uk"), "https://sub.domain.co.uk")
    }

    func testSearches() {
        XCTAssertTrue(isSearch("wetter morgen"))
        XCTAssertTrue(isSearch("hallo"))
        XCTAssertTrue(isSearch("?example.com"))
        XCTAssertTrue(isSearch("user@example.com"))
        XCTAssertTrue(isSearch("v1.2"))
        XCTAssertEqual(Omnibox.searchURL("a b&c", engine: "google").absoluteString, "https://www.google.com/search?q=a+b%26c")
        XCTAssertEqual(Omnibox.resolve("  ", engine: "google"), .newTab)
    }

    func testLocalNamesGetHttp() {
        XCTAssertEqual(url("nas.local:5000"), "http://nas.local:5000")
        XCTAssertEqual(url("fritz.box"), "http://fritz.box")
        XCTAssertEqual(url("nas:5000"), "http://nas:5000")
        XCTAssertEqual(url("router/"), "http://router/")
        XCTAssertEqual(url("[::1]:8080"), "http://[::1]:8080")
        XCTAssertEqual(url("::1"), "http://[::1]/")
        XCTAssertEqual(url("notlocal.com"), "https://notlocal.com")
        for s in ["nas", "nas:", "24/7", "user@host/x"] { XCTAssertTrue(isSearch(s), s) }
    }

    func testFileNamesAreSearches() {
        for s in ["next.js", "config.json", "index.html", "Setup.EXE"] { XCTAssertTrue(isSearch(s), s) }
        XCTAssertEqual(url("example.py"), "https://example.py")
        XCTAssertEqual(url("example.io"), "https://example.io")
    }

    func testAddressesWithSpaces() {
        XCTAssertEqual(url("https://example.com/a b"), "https://example.com/a%20b")
        for s in ["about: the movie", "data: structures", "http: the protocol", "https://foo bar"] { XCTAssertTrue(isSearch(s), s) }
        XCTAssertEqual(Omnibox.resolve("simple://newtab/", engine: "google"), .newTab)
        XCTAssertTrue(isSearch("simple://einstellungen"))
    }

    func testGuessedAddressFallsBackToASearch() {
        XCTAssertEqual(Omnibox.guessedSearch("Dr.Oetker", engine: "duckduckgo")?.absoluteString, "https://duckduckgo.com/?q=Dr.Oetker")
        for s in ["https://example.com", "rust lang", "hello", "", "nas:5000/geheim", "router/", "nas.local"] { XCTAssertNil(Omnibox.guessedSearch(s, engine: "google"), s) }
    }

    func testLocalInputStaysOnTheDevice() {
        for s in ["C:\\Users\\x\\a.pdf", "c:/temp/a.txt", "\\\\nas\\a.pdf", "about:blank", "https://example.com/a",
                  "nas:5000", "router/", "localhost:3000/x", "[::1]:8080", "::1", "fritz.box"] {
            XCTAssertTrue(Omnibox.isLocalInput(s), s)
        }
        for s in ["wetter berlin", "example.com", "nas", "what is c: drive", "a:b"] { XCTAssertFalse(Omnibox.isLocalInput(s), s) }
    }

    func testSuggestionsAreParsed() {
        let body = Data(#"["Wetter", ["wetter", "wetter morgen", "Wetter Morgen", " wetter berlin ", 5], {}]"#.utf8)
        XCTAssertEqual(SuggestModel.parse(body, query: "Wetter"), ["wetter morgen", "wetter berlin"])
        XCTAssertEqual(SuggestModel.parse(Data("<html>".utf8), query: "x"), [])
        XCTAssertTrue(Omnibox.suggestURL("a b&c", engine: "google").absoluteString.hasSuffix("q=a+b%26c"))
    }

    func testSiteKey() {
        XCTAssertEqual(Omnibox.siteKey(URL(string: "https://www.YouTube.com/watch?v=1")), "youtube.com")
        XCTAssertEqual(Omnibox.display(URL(string: "https://www.spiegel.de/x")), "spiegel.de")
    }
}

final class StoreTests: XCTestCase {
    func testLocalSuggestionsAndHistorySearch() {
        let s = Store(db: .memory())
        s.addBookmark(url: "https://a.example/", title: "Öffnungszeiten")
        for i in 0..<3 {
            s.addHistory(url: "https://oft.example/", title: "Öffentlich", at: Int64(100 + i * 10))
            s.addHistory(url: "https://selten\(i).example/", title: "Anderes", at: Int64(105 + i * 10))
        }
        let hits = s.suggestLocal("öff", limit: 3)
        XCTAssertEqual(hits.map(\.url), ["https://a.example/", "https://oft.example/"])
        XCTAssertEqual(hits.map(\.bookmark), [true, false])
        XCTAssertEqual(s.history(matching: "SELTEN1").map(\.url), ["https://selten1.example/"])
        XCTAssertEqual(s.history(matching: " ").count, 6)
    }

    func testIconsAreStoredAndGoWithTheHistory() throws {
        let s = Store(db: .memory())
        let png = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 300)).pngData { c in
            UIColor.red.setFill()
            c.fill(CGRect(x: 0, y: 0, width: 300, height: 300))
        }
        let small = try XCTUnwrap(SiteIcons.shrink(png))
        XCTAssertEqual(UIImage(data: small)?.cgImage?.width, SiteIcons.side)
        XCTAssertNil(SiteIcons.shrink(Data("<html>".utf8)))
        s.putSiteIcon("a.example", small, at: 7)
        XCTAssertEqual(s.siteIcon("a.example")?.png, small)
        XCTAssertEqual(s.siteIcon("a.example")?.at, 7)
        s.clearHistory()
        XCTAssertNil(s.siteIcon("a.example"))
    }

    func testDownloadNames() {
        let taken: Set<String> = ["plan.pdf", "plan (2).pdf"]
        func name(_ s: String) -> String { DownloadCenter.freeName(s, taken: taken.contains) }
        XCTAssertEqual(name("neu.pdf"), "neu.pdf")
        XCTAssertEqual(name("plan.pdf"), "plan (3).pdf")
        XCTAssertEqual(name("../../x.sh"), "_.._x.sh")
        XCTAssertEqual(name(""), "Datei")
        XCTAssertFalse(name(String(repeating: "ä", count: 400) + ".zip").utf8.count > 255)
        XCTAssertTrue(name(String(repeating: "ä", count: 400) + ".zip").hasSuffix(".zip"))
    }
}

final class SeasonTests: XCTestCase {
    private let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return c
    }()

    private func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }

    private func greet(_ d: Date) -> String {
        let g = Season.winterGreeting(d, cal)
        return "\(g.0) \(g.1)"
    }

    func testWinterIsFromDecemberToEpiphany() {
        XCTAssertFalse(Season.inWinter(at(2026, 11, 30, 23), cal))
        XCTAssertTrue(Season.inWinter(at(2026, 12, 1, 0), cal))
        XCTAssertTrue(Season.inWinter(at(2027, 1, 6, 23), cal))
        XCTAssertFalse(Season.inWinter(at(2027, 1, 7, 0), cal))
    }

    func testGreetsLikeThePc() {
        XCTAssertEqual(greet(at(2026, 12, 24, 0)), "Frohe Weihnachten")
        XCTAssertEqual(greet(at(2026, 12, 23, 13)), "Schönen Wintertag")
        XCTAssertEqual(greet(at(2026, 12, 28, 19)), "Gemütlichen Abend")
        XCTAssertEqual(greet(at(2026, 12, 31, 23)), "Guten Rutsch")
        XCTAssertEqual(greet(at(2027, 1, 1, 0)), "Frohes neues Jahr")
        XCTAssertEqual(greet(at(2026, 12, 6)), "Schönen Nikolaustag")
        XCTAssertEqual(greet(at(2026, 12, 13)), "Schönen Advent")
    }

    func testAdventAndDays() {
        XCTAssertEqual([6, 13, 20, 27, 7].map { Season.advent(at(2026, 12, $0), cal) }, [2, 3, 4, 0, 0])
        XCTAssertEqual(Season.advent(at(2023, 12, 24), cal), 4)
        XCTAssertEqual([3, 10, 17, 24].map { Season.advent(at(2028, 12, $0), cal) }, [1, 2, 3, 4])
        XCTAssertEqual(Season.winterDay(at(2026, 12, 1), cal), "Noch 23 Tage bis Heiligabend")
        XCTAssertEqual(Season.winterDay(at(2026, 12, 23), cal), "Morgen ist Heiligabend")
        XCTAssertEqual(Season.winterDay(at(2026, 12, 24), cal), "Heiligabend")
        XCTAssertEqual(Season.winterDay(at(2026, 12, 27), cal), "")
        XCTAssertEqual(Season.winterDay(at(2027, 1, 6), cal), "Heilige Drei Könige")
    }

    func testQuotes() {
        XCTAssertEqual(Quotes.winter.count, 37)
        XCTAssertEqual(Set((0..<Quotes.all.count).map { Quotes.index(day: $0) }).count, Quotes.all.count, "every quote comes up")
        XCTAssertEqual(Quotes.of(at(2026, 12, 1), winterOn: true, cal), Quotes.winter[0])
        XCTAssertEqual(Quotes.of(at(2027, 1, 6), winterOn: true, cal), Quotes.winter[36])
        XCTAssertTrue(Quotes.all.contains(Quotes.of(at(2026, 12, 1), winterOn: false, cal)))
        XCTAssertEqual(Quotes.dayNumber(at(1970, 1, 2, 0), cal), 1)
    }

    func testFontsAreBundled() {
        for name in ["DancingScript-Regular", "Caveat-Regular", "InstrumentSerif-Italic"] {
            XCTAssertNotNil(UIFont(name: name, size: 12), name)
        }
    }

    func testFlakesStayOnTheScreen() {
        let size = CGSize(width: 390, height: 844)
        for f in Flake.field(46) {
            for t in [0.0, 3.3, 500, 90_000] {
                let p = f.position(at: t, in: size)
                XCTAssertTrue(p.x >= -12 && p.x <= 402 && p.y >= -12 && p.y <= 856)
            }
        }
    }
}

/// Tabs without a network: windows opened by a page and sleeping tabs.
@MainActor
final class TabTests: XCTestCase {
    func testAWindowGoesNextToItsPageAndBackToIt() {
        let app = AppModel(store: Store(db: .memory()))
        let first = app.browser.tabs[0]
        app.browser.newTab()
        app.browser.select(first)
        let cfg = WKWebViewConfiguration()
        let shared = cfg.userContentController
        let view = app.browser.openWindow(from: first, configuration: cfg, target: URL(string: "about:blank"), scripted: true)
        XCTAssertFalse(view.configuration.userContentController === shared, "each page has its own blocker switch")
        XCTAssertEqual(app.browser.tabs.count, 3)
        let window = app.browser.tabs[1]
        XCTAssertTrue(app.browser.active === window && window.opener === first)
        window.webViewDidClose(window.webView!)
        XCTAssertTrue(app.browser.active === first)
        XCTAssertEqual(app.browser.tabs.count, 2)
    }

    func testASleepingTabKeepsItsPlace() {
        let app = AppModel(store: Store(db: .memory()))
        app.browser.forceContinue()
        let tab = app.browser.newTab(URL(string: "about:blank"))
        tab.sleep()
        XCTAssertNotNil(tab.webView, "the tab in front never sleeps")
        app.browser.newTab()
        tab.sleep()
        XCTAssertNil(tab.webView)
        XCTAssertFalse(tab.isStart)
        app.browser.select(tab)
        XCTAssertNotNil(tab.webView)
    }
}

/// Every bundled blocklist must compile in WebKit (one bad rule would drop a whole list).
@MainActor
final class BlockerTests: XCTestCase {
    func testAllBlocklistsCompile() async throws {
        XCTAssertGreaterThanOrEqual(ContentBlocker.files.count, 3, "blocklists are bundled")
        let blocker = ContentBlocker()
        await blocker.load()
        XCTAssertEqual(blocker.failed, [])
        XCTAssertEqual(blocker.lists.count, ContentBlocker.files.count)
        XCTAssertEqual(Set(ContentBlocker.fingerprints.keys), Set(ContentBlocker.files.map(\.lastPathComponent)))
    }

    func testYoutubeScriptIsBundled() {
        XCTAssertTrue(Scripts.youtube.contains("adPlacements"))
    }
}
