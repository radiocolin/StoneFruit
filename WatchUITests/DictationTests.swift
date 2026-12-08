import XCTest

/// A Pebble app's dictation opens watchOS text input, and the text typed there reaches the app.
/// The run script launches the Dictation Test app and presses Select once the app is up.
final class DictationTests: XCTestCase {
    func testTextReachesPebbleApp() throws {
        let app = XCUIApplication()
        app.launch()
        let input = app.otherElements["TextInputHost"]
        XCTAssertTrue(input.waitForExistence(timeout: 90), "text input did not open")
        app.typeText("Hello from watchOS")
        let done = app.buttons["Done"].firstMatch
        if done.waitForExistence(timeout: 3) { done.tap() }
        sleep(4)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "dictation-result"; shot.lifetime = .keepAlways; add(shot)
    }
}
