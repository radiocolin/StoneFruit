import XCTest

/// The watch app's own settings, from the iPhone.
final class WatchAppSettingsTests: XCTestCase {
    /// Watch → Apple Watch lists the watch's settings, and a change goes to the watch.
    func testToggleSunlight() throws {
        let app = XCUIApplication()
        app.launch()
        app.buttons["Watch"].firstMatch.tap()
        let link = app.buttons["Apple Watch"].firstMatch
        XCTAssertTrue(link.waitForExistence(timeout: 10))
        link.tap()
        let toggle = app.switches["Sunlight colors"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertTrue(app.switches["Weather on timeline"].exists)
        toggle.switches.firstMatch.tap()
        sleep(3)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "watch-app-settings"; shot.lifetime = .keepAlways; add(shot)
    }
}
