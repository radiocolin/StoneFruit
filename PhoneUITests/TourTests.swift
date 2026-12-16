import XCTest

/// Walks through the iPhone app's screens, keeping a screenshot of each.
final class TourTests: XCTestCase {
    func testTour() throws {
        let app = XCUIApplication()
        app.launch()
        func shot(_ name: String) {
            sleep(2)
            let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            a.name = name
            a.lifetime = .keepAlways
            add(a)
        }
        shot("1-store")
        app.buttons["My Apps"].firstMatch.tap()
        shot("2-my-apps")
        app.collectionViews.firstMatch.staticTexts["Almanac"].firstMatch.tap()
        shot("3-app-page")
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["Watch"].firstMatch.tap()
        shot("4-watch")
        app.swipeUp()
        app.staticTexts["Diagnostics"].firstMatch.tap()
        shot("5-diagnostics")
        app.buttons["Store"].firstMatch.tap()
        let search = app.searchFields.firstMatch
        search.tap()
        search.typeText("weather")
        shot("6-search")
        app.collectionViews.firstMatch.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'weather'")).firstMatch.tap()
        shot("7-store-app")
        app.navigationBars.buttons.firstMatch.tap()
        shot("8-back-to-search")
    }
}
