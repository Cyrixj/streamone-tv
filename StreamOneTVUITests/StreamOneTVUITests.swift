import XCTest

final class StreamOneTVUITests: XCTestCase {
    func testLoginFormAndValidation() {
        let app = XCUIApplication()
        app.launch()

        XCTAssertTrue(app.textFields["serverURLField"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.textFields["usernameField"].exists)
        XCTAssertTrue(app.secureTextFields["passwordField"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["rememberLoginToggle"].exists)
        app.buttons["connectButton"].tap()
        XCTAssertTrue(app.staticTexts["Enter your provider server address."].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Enter your username."].exists)
        XCTAssertTrue(app.staticTexts["Enter your password."].exists)
    }

    func testLiveTVCategoryAndFavouritesNavigation() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing-authenticated"]
        app.launch()

        XCTAssertTrue(app.staticTexts["Live TV"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["channel-test-1"].waitForExistence(timeout: 10))
        app.buttons["category-test-sports"].tap()
        XCTAssertTrue(app.buttons["channel-test-2"].waitForExistence(timeout: 5))
        app.buttons["favoriteChannelButton"].tap()
        app.buttons["category-__favorites__"].tap()
        XCTAssertTrue(app.buttons["channel-test-2"].waitForExistence(timeout: 5))
    }
}
