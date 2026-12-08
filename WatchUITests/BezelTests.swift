import XCTest

/// Taps the on-screen Pebble buttons as a finger would. The app (debug build) records the
/// button events it sends to PebbleOS in Documents/events.txt, which the run script checks.
final class BezelTests: XCTestCase {
    /// Full screen: holding the bottom-left corner opens the settings.
    func testFullscreenGear() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-controlLayout", "fullscreen"]
        app.launch()
        sleep(6)
        let w = app.windows.firstMatch
        let before = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        before.name = "fullscreen"; before.lifetime = .keepAlways; add(before)
        w.coordinate(withNormalizedOffset: CGVector(dx: 0.07, dy: 0.95)).press(forDuration: 1.2)
        sleep(2)
        let after = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        after.name = "fullscreen-gear-tapped"; after.lifetime = .keepAlways; add(after)
        XCTAssertTrue(app.staticTexts["Sunlight colors"].waitForExistence(timeout: 3), "settings did not open")
    }

    /// Bezel: the gear sits clear of the rounded corner and opens the settings.
    func testBezelGear() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-controlLayout", "bezel"]
        app.launch()
        sleep(6)
        let gear = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        gear.name = "bezel"; gear.lifetime = .keepAlways; add(gear)
        app.buttons["Settings"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Sunlight colors"].waitForExistence(timeout: 3), "settings did not open")
    }

    /// Filled, the Pebble's screen runs under the bezel strips; the gear still opens settings.
    func testBezelGearFilled() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-controlLayout", "bezel", "-fillScreen", "YES", "-screenLook", "lcd"]
        app.launch()
        sleep(6)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "bezel-filled"; shot.lifetime = .keepAlways; add(shot)
        // In the corner below the gear, as a finger lands there.
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.95)).tap()
        XCTAssertTrue(app.staticTexts["Sunlight colors"].waitForExistence(timeout: 3), "settings did not open")
    }

    /// Filled, full screen: holding the bottom-left corner still opens the settings.
    func testFullscreenGearFilled() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-controlLayout", "fullscreen", "-fillScreen", "YES", "-screenLook", "lcd"]
        app.launch()
        sleep(6)
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.07, dy: 0.95)).press(forDuration: 1.2)
        XCTAssertTrue(app.staticTexts["Sunlight colors"].waitForExistence(timeout: 3), "settings did not open")
    }

    /// The Digital Crown scrolls, across the wrap of its range too.
    func testCrown() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-controlLayout", "bezel"]
        app.launch()
        sleep(6)
        for _ in 0 ..< 6 {
            XCUIDevice.shared.rotateDigitalCrown(delta: 0.5)
            sleep(1)
        }
        XCUIDevice.shared.rotateDigitalCrown(delta: -1)
        sleep(1)
        let after = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        after.name = "crown"; after.lifetime = .keepAlways; add(after)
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
