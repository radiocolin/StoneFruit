import XCTest

/// The Watch tab's live screen and the launcher arrangement. Needs StoneFruit open on the paired
/// watch simulator.
final class WatchToolsTests: XCTestCase {
    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name; a.lifetime = .keepAlways; add(a)
    }

    func testLiveScreen() throws {
        let app = XCUIApplication()
        app.launch()
        app.tabBars.buttons["Watch"].tap()
        app.buttons["Live Screen"].firstMatch.tap()
        let screen = app.images["Watch screen"].firstMatch
        XCTAssertTrue(app.otherElements["Watch screen"].firstMatch.waitForExistence(timeout: 5)
                      || screen.waitForExistence(timeout: 5))
        sleep(4)
        shot("1-live")
        app.buttons["Select"].firstMatch.tap()
        sleep(3)
        shot("2-after-select")
        app.buttons["Down"].firstMatch.tap()
        sleep(3)
        shot("3-after-down")
        app.buttons["Back"].firstMatch.tap()
        sleep(3)
        shot("4-after-back")
        XCTAssertTrue(app.buttons["Share screenshot"].exists, "no frame arrived from the watch")
    }

    func testArrange() throws {
        let app = XCUIApplication()
        app.launch()
        app.tabBars.buttons["My Apps"].tap()
        app.buttons["Arrange"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Arrange"].waitForExistence(timeout: 5))
        sleep(1)
        shot("1-arrange")
        app.swipeUp()
        sleep(1)
        shot("2-arrange-apps")
    }
}
