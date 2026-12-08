import XCTest

final class AtmorelUITests: XCTestCase {
    func testLaunchShowsPlaceChoiceAndSettings() {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest"]
        app.launch()
        XCTAssertTrue(app.buttons["place-empty"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["14.6°"].exists)
        app.buttons["settings-button"].tap()
        XCTAssertTrue(app.navigationBars["設定"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["位置情報"].exists || app.staticTexts["Location"].exists)
    }
}
