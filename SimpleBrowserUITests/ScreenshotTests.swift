import XCTest

/// Drives the app in the simulator and saves screenshots (CI uploads them).
/// Folder from TEST_RUNNER_SCREENSHOT_DIR; without it they only go into the test result.
final class ScreenshotTests: XCTestCase {
    var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-uitest"]
    }

    private func shot(_ name: String) {
        let s = XCUIScreen.main.screenshot()
        let a = XCTAttachment(screenshot: s)
        a.name = name
        a.lifetime = .keepAlways
        add(a)
        if let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"], !dir.isEmpty {
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try? s.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
        }
    }

    /// First letter alone, the rest in one burst: the simulator loses what comes while its keyboard
    /// is still moving in. Once it is there, every letter has to arrive, with snow and suggestions.
    private func type(_ text: String, into field: XCUIElement) {
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10), "keyboard")
        let first = String(text.prefix(1))
        field.typeText(first)
        expectation(for: NSPredicate(format: "value == %@", first), evaluatedWith: field)
        waitForExpectations(timeout: 10)
        sleep(1)
        field.typeText(String(text.dropFirst()))
        XCTAssertEqual(field.value as? String, text, "letters got lost")
    }

    func testStartPageSettingsAndBrowsing() throws {
        app.launch()
        XCTAssertTrue(app.textFields["start-search"].waitForExistence(timeout: 10))
        shot("01-start")

        app.buttons["menu"].tap()
        app.buttons["Einstellungen"].tap()
        let syncShown = app.descendants(matching: .any)["sync-card"].waitForExistence(timeout: 8)
            || app.textFields["sync-key-input"].exists || app.buttons["Verbinden"].exists
        XCTAssertTrue(syncShown, "Sync-Bereich in den Einstellungen")
        shot("02-settings")
        app.buttons["done"].tap()

        app.buttons["menu"].tap()
        app.buttons["Downloads"].tap()
        XCTAssertTrue(app.buttons["done"].waitForExistence(timeout: 5))
        shot("07-downloads")
        app.buttons["done"].tap()

        let search = app.textFields["start-search"]
        type("example.com", into: search)
        sleep(2)
        shot("08-typing")
        search.typeText("\n")
        // example.com changes its wording now and then; any of its texts is enough.
        let text = NSPredicate(format: "label CONTAINS[c] 'domain' OR label CONTAINS[c] 'example'")
        let loaded = app.webViews.staticTexts.matching(text).firstMatch.waitForExistence(timeout: 30)
        sleep(4) // the text is known before the page is drawn
        shot("03-page")
        XCTAssertTrue(loaded, "page loads")

        app.buttons["tabs"].tap()
        XCTAssertTrue(app.buttons["new-tab"].waitForExistence(timeout: 5))
        shot("04-tabs")
        app.buttons["new-tab"].tap()
        XCTAssertTrue(app.textFields["start-search"].waitForExistence(timeout: 5))
    }

    func testDarkSchwarzWeiss() throws {
        app.launchArguments += ["-AppleInterfaceStyle", "Dark"]
        app.launch()
        app.buttons["menu"].tap()
        app.buttons["Einstellungen"].tap()
        app.buttons["Schwarz-Weiß"].tap()
        app.buttons["Dunkel"].tap()
        shot("05-settings-sw-dark")
        app.buttons["done"].tap()
        XCTAssertTrue(app.textFields["start-search"].waitForExistence(timeout: 5))
        shot("06-start-sw-dark")
    }
}
