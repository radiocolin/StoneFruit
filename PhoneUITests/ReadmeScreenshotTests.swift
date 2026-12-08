import XCTest

/// The iPhone screenshots in the README. Run with the status bar overridden
/// (`xcrun simctl status_bar <device> override --time 9:41 ...`) and export the attachments.
final class ReadmeScreenshotTests: XCTestCase {
    private func shot(_ name: String, settle: UInt32 = 3) {
        sleep(settle)
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    func testReadmeScreenshots() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-homeDemo", "YES", "-homeEnabled", "YES", "-calendarSync", "YES"]
        app.launch()

        // Every included app in the library.
        app.buttons["My Apps"].firstMatch.tap()
        let add = app.collectionViews.firstMatch.buttons["Add"].firstMatch
        while add.waitForExistence(timeout: 2) { add.tap(); sleep(1) }

        app.buttons["Store"].firstMatch.tap()
        XCTAssertTrue(app.buttons.matching(identifier: "See all").firstMatch.waitForExistence(timeout: 15))
        shot("phone-store", settle: 5)

        let search = app.searchFields.firstMatch
        search.tap()
        search.typeText("mario time\n")
        let card = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Mario Time'")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 15))
        card.tap()
        shot("phone-store-app", settle: 5)

        app.buttons["My Apps"].firstMatch.tap()
        shot("phone-my-apps")

        app.buttons["Watch"].firstMatch.tap()
        shot("phone-watch")

        let link = app.buttons["Apple Watch"].firstMatch
        XCTAssertTrue(link.waitForExistence(timeout: 10))
        link.tap()
        shot("phone-apple-watch")
    }
}
