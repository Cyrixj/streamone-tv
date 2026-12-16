import XCTest

final class StreamOneTVUITests: XCTestCase {
    func testLoginFormShowsCredentialFields() {
        let app = XCUIApplication()
        app.launch()

        XCTAssertTrue(app.textFields["serverURLField"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.textFields["usernameField"].exists)
        XCTAssertTrue(app.secureTextFields["passwordField"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["rememberLoginToggle"].exists)
    }

    func testLiveTVCategoryNavigationWithSiriRemote() {
        let app = XCUIApplication()
        app.launchEnvironment["STREAMONE_UI_TESTING_AUTHENTICATED"] = "1"
        app.launch()

        XCTAssertTrue(app.staticTexts["Live TV"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["channel-test-1"].waitForExistence(timeout: 10))
        let sportsCategory = app.buttons["category-test-sports"]
        XCTAssertTrue(sportsCategory.waitForExistence(timeout: 5))
        focus(sportsCategory, with: .down)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["channel-test-2"].waitForExistence(timeout: 5))
        let allChannels = app.buttons["category-__all__"]
        focus(allChannels, with: .up)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["channel-test-1"].waitForExistence(timeout: 5))
    }

    private func focus(_ element: XCUIElement, with direction: XCUIRemote.Button) {
        for _ in 0..<8 {
            if element.hasFocus { return }
            XCUIRemote.shared.press(direction)
        }
        XCTAssertTrue(element.hasFocus, "Siri Remote focus did not reach \(element.identifier).")
    }
}
