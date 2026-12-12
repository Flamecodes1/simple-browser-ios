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

    func testSiteKey() {
        XCTAssertEqual(Omnibox.siteKey(URL(string: "https://www.YouTube.com/watch?v=1")), "youtube.com")
        XCTAssertEqual(Omnibox.display(URL(string: "https://www.spiegel.de/x")), "spiegel.de")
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
    }

    func testYoutubeScriptIsBundled() {
        XCTAssertTrue(Scripts.youtube.contains("adPlacements"))
    }
}
