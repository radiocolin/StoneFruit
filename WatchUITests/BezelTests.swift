import XCTest

/// Taps the on-screen Pebble buttons as a finger would. The app (debug build) records the
/// button events it sends to PebbleOS in Documents/events.txt, which the run script checks.
final class BezelTests: XCTestCase {
    /// Full screen: the gear in the bottom-left corner opens the settings.
    func testFullscreenGear() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-controlLayout", "fullscreen"]
        app.launch()
        sleep(6)
        let w = app.windows.firstMatch
        let before = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        before.name = "fullscreen"; before.lifetime = .keepAlways; add(before)
        w.coordinate(withNormalizedOffset: CGVector(dx: 0.07, dy: 0.95)).tap()
        sleep(2)
        let after = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        after.name = "fullscreen-gear-tapped"; after.lifetime = .keepAlways; add(after)
        XCTAssertTrue(app.staticTexts["Sunlight colors"].waitForExistence(timeout: 3), "settings did not open")
    }

    func testBezelButtons() throws {
        let app = XCUIApplication()
        app.launch()
        sleep(6)
        let w = app.windows.firstMatch
        // Down the left edge (Back), then the right edge (Up, Select, Down), then reach taps.
        let points: [(CGFloat, CGFloat)] = [
            (0.03, 0.03), (0.03, 0.08), (0.03, 0.2), (0.03, 0.4), (0.03, 0.6), (0.03, 0.75),
            (0.97, 0.2), (0.97, 0.5), (0.97, 0.8),
            (0.08, 0.3), (0.92, 0.5),
        ]
        for (x, y) in points {
            w.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)).tap()
            sleep(1)
        }
    }
}
