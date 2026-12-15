import XCTest

final class StreamOneTVUITests: XCTestCase {
    func testHomeScreenShowsAllSections() {
        let app = XCUIApplication()
        app.launch()

        XCTAssertTrue(app.buttons["Live TV"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Movies"].exists)
        XCTAssertTrue(app.buttons["Series"].exists)
    }
}
