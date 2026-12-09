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
        let location = app.staticTexts["位置情報"]
        if !location.waitForExistence(timeout: 2) {
            app.swipeUp()
        }
        XCTAssertTrue(location.waitForExistence(timeout: 5) || app.staticTexts["Location"].exists)
    }

    func testUseCurrentLocationSelectsAPlace() {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest"]
        app.launch()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = springboard.buttons["アプリの使用中は許可"]
        if allow.waitForExistence(timeout: 3) { allow.tap() }
        XCTAssertTrue(app.buttons["place-empty"].waitForExistence(timeout: 10))
        app.buttons["place-empty"].tap()
        app.buttons["use-current-location"].tap()
        let place = app.buttons["place-button"]
        let chosen = NSPredicate(format: "exists == true AND value != '未選択'")
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: chosen, object: place)], timeout: 30), .completed)
        XCTAssertFalse(app.buttons["place-empty"].exists)
    }

    func testWalkShowsWeatherThenTheDeeperTabs() throws {
        let app = XCUIApplication()
        app.launch()
        try XCTSkipUnless(app.buttons["place-button"].waitForExistence(timeout: 8), "保存された地点がないと、読み込んだ画面は見られません")
        try save(app, "walk-weather")
        let source = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "ECMWF")).firstMatch
        XCTAssertTrue(source.waitForExistence(timeout: 25))
        var swipes = 0
        while !source.isHittable && swipes < 12 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(source.isHittable)
        XCTAssertTrue(app.staticTexts["降水確率"].exists)
        try save(app, "walk-chance")
        app.buttons["観測"].tap()
        XCTAssertTrue(app.staticTexts["近くで測った値です。予報とは別です。"].waitForExistence(timeout: 15))
        try save(app, "walk-observation")
        app.buttons["レーダー"].tap()
        XCTAssertTrue(app.staticTexts["mm/h"].waitForExistence(timeout: 20))
        try save(app, "walk-radar")
        app.buttons["概況"].tap()
        XCTAssertTrue(app.staticTexts["概況"].waitForExistence(timeout: 8))
        try save(app, "walk-overview")
        app.buttons["分析"].tap()
        XCTAssertTrue(app.staticTexts["モデルを重ねる"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["MSM"].waitForExistence(timeout: 30))
        app.swipeUp()
        try save(app, "walk-analysis")
    }

    private func save(_ app: XCUIApplication, _ name: String) throws {
        let url = URL(fileURLWithPath: "/tmp/atmorel-shots/\(name).png")
        try XCUIScreen.main.screenshot().pngRepresentation.write(to: url)
        _ = app
    }

    func testRadarShowsRainLegend() {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest"]
        app.launch()
        app.buttons["レーダー"].tap()
        XCTAssertTrue(app.staticTexts["mm/h"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["実況"].waitForExistence(timeout: 20) || app.staticTexts["予測"].exists)
    }
}
