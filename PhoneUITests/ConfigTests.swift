import XCTest

/// An app's settings page: Cancel closes it, whatever the page did.
final class ConfigTests: XCTestCase {
    func testCancelClosesSettings() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-StoneFruitShowConfig", "6A9E0D01-AEA0-444F-AA20-3F03D7F65A1B"]
        app.launch()
        let cancel = app.buttons["Cancel"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 15), "the settings page did not open")
        sleep(4)
        let page = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        page.name = "1-settings"; page.lifetime = .keepAlways; add(page)
        cancel.tap()
        sleep(2)
        let after = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        after.name = "2-after-cancel"; after.lifetime = .keepAlways; add(after)
        XCTAssertFalse(app.buttons["Cancel"].exists, "Cancel did not close the settings page")
    }
}
