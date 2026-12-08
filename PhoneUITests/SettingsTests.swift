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
}
