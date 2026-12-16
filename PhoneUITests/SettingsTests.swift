import XCTest

/// Opens Pebble Settings and changes one, keeping screenshots.
final class SettingsTests: XCTestCase {
    func testPebbleSettings() throws {
        let app = XCUIApplication()
        app.launch()
        func shot(_ name: String) {
            let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            a.name = name
            a.lifetime = .keepAlways
            add(a)
        }
        app.buttons["Watch"].firstMatch.tap()
        app.staticTexts["Pebble Settings"].firstMatch.tap()
        sleep(2)
        shot("1-settings")
        let toggle = app.switches["24-hour time"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        toggle.switches.firstMatch.tap()
        sleep(2)
        shot("2-after-toggle")
        app.swipeUp()
        sleep(1)
        shot("3-scrolled")
        app.swipeUp()
        app.swipeUp()
        sleep(1)
        shot("4-bottom")
    }

    /// Screenshots of the whole settings page, top to bottom.
    func testAllSettings() throws {
        let app = XCUIApplication()
        app.launch()
        app.buttons["Watch"].firstMatch.tap()
        app.staticTexts["Pebble Settings"].firstMatch.tap()
        sleep(2)
        for n in 0..<9 {
            let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            a.name = "page-\(n)"; a.lifetime = .keepAlways; add(a)
            app.swipeUp(velocity: .slow)
            sleep(1)
        }
    }

    /// Watch → Complications: a slot takes another reading, and Reset puts the first ones back.
    func testComplications() throws {
        let app = XCUIApplication()
        app.launch()
        func keep(_ name: String) {
            sleep(1)
            let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            a.name = name; a.lifetime = .keepAlways; add(a)
        }
        app.tabBars.buttons["Watch"].tap()
        app.buttons["Complications"].firstMatch.tap()
        let reset = app.buttons["Reset"].firstMatch
        XCTAssertTrue(reset.waitForExistence(timeout: 5))
        if reset.isEnabled {
            reset.tap()
            app.buttons.matching(identifier: "Reset").allElementsBoundByIndex.last?.tap()
        }
        XCTAssertTrue(app.staticTexts["Battery level"].waitForExistence(timeout: 5))
        keep("complications-1-list")
        app.staticTexts["Empty"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Complication 5"].waitForExistence(timeout: 5))
        app.buttons["Name"].firstMatch.tap()
        keep("complications-2-picked")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Name"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Empty"].exists)
        keep("complications-3-changed")
        reset.tap()
        sleep(1)
        app.buttons.matching(identifier: "Reset").allElementsBoundByIndex.last?.tap()
        XCTAssertTrue(app.staticTexts["Empty"].waitForExistence(timeout: 5))
    }
}
