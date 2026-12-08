import XCTest

/// The watch settings screenshots in the README: the settings page, scrolled a screen at a time.
final class ReadmeScreenshotTests: XCTestCase {
    func testSettingsScreenshots() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-controlLayout", "bezel"]
        app.launch()
        sleep(6)
        app.buttons["Settings"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Sunlight colors"].waitForExistence(timeout: 5), "settings did not open")
        for i in 1...6 {
            sleep(2)
            let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            a.name = "watch-settings-\(i)"; a.lifetime = .keepAlways; add(a)
            let w = app.windows.firstMatch
            w.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
                .press(forDuration: 0.1, thenDragTo: w.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)),
                       withVelocity: .slow, thenHoldForDuration: 0.3)
        }
    }
}
