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
        app.launchArguments = ["-StoneFruitComplications", "-homeDemo", "YES", "-homeEnabled", "YES"]
        app.launch()
        func keep(_ name: String) {
            sleep(1)
            let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            a.name = name; a.lifetime = .keepAlways; add(a)
        }
        app.tabBars.buttons["Watch"].tap()
        app.buttons["Watchface Complications"].firstMatch.tap()
        let reset = app.buttons["Reset"].firstMatch
        XCTAssertTrue(reset.waitForExistence(timeout: 5))
        if reset.isEnabled {
            reset.tap()
            app.buttons.matching(identifier: "Reset").allElementsBoundByIndex.last?.tap()
        }
        XCTAssertTrue(app.staticTexts["iPhone battery"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Shown on"].exists)
        sleep(8)
        keep("complications-1-list")
        app.staticTexts["None"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Complication 5"].waitForExistence(timeout: 5))
        sleep(8)
        keep("complications-2-choices")
        let door = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Front Door'")).firstMatch
        for _ in 0 ..< 5 where !(door.exists && door.isHittable) { app.swipeUp(velocity: .slow) }
        keep("complications-2b-home")
        door.tap()
        XCTAssertTrue(app.navigationBars["Watchface Complications"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Front Door"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Locked"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["None"].exists)
        keep("complications-3-changed")
        reset.tap()
        sleep(1)
        app.buttons.matching(identifier: "Reset").allElementsBoundByIndex.last?.tap()
        XCTAssertTrue(app.staticTexts["None"].waitForExistence(timeout: 5))
    }
}
