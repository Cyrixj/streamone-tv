import XCTest

final class StreamOneTVUITests: XCTestCase {
    func testPlaylistSynchronizationFiltersTheActiveLibrary() throws {
        guard ProcessInfo.processInfo.environment["STREAMONE_PLAYLIST_SYNC"] == "1" else {
            throw XCTSkip("The loopback playlist synchronization fixture is not running.")
        }
        let app = XCUIApplication()
        app.launchEnvironment["STREAMONE_UI_TESTING_AUTHENTICATED"] = "1"
        app.launchEnvironment["STREAMONE_UI_TESTING_PLAYLIST_SYNC"] = "1"
        app.launch()
        let news = app.buttons["category-test-news"]
        let renamed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND label CONTAINS %@", "Synced News"), object: news)
        let result = XCTWaiter.wait(for: [renamed], timeout: 45)
        XCTAssertEqual(result, .completed, app.debugDescription)
        XCTAssertFalse(app.buttons["category-test-sports"].exists)
        XCTAssertTrue(app.buttons["channel-test-1"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["channel-test-2"].exists)
    }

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
        XCTAssertTrue(app.textFields["channelSearchField"].exists)
        XCTAssertTrue(app.buttons["channel-test-1"].waitForExistence(timeout: 10))
        let sportsCategory = app.buttons["category-test-sports"]
        XCTAssertTrue(sportsCategory.waitForExistence(timeout: 5))
        focus(sportsCategory, with: .down)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["channel-test-2"].waitForExistence(timeout: 5))
    }

    func testMovieCategoryDetailsAndBackWithSiriRemote() {
        let app = launch(section: "movies")
        let category = app.buttons["movies-category-test-films"]
        XCTAssertTrue(category.waitForExistence(timeout: 15))
        focus(category, with: .down)
        XCUIRemote.shared.press(.select)
        let movie = app.buttons["movies-item-movie-1"]
        XCTAssertTrue(movie.waitForExistence(timeout: 5))
        focus(movie, with: .right)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.staticTexts["mediaDetailTitle"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["playMovieButton"].exists)
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(movie.waitForExistence(timeout: 10))
        focus(movie, with: .right)
        XCUIRemote.shared.press(.select)
        let play = app.buttons["playMovieButton"]
        XCTAssertTrue(play.waitForExistence(timeout: 10))
        focus(play, with: .down)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["Diagnostics"].waitForExistence(timeout: 10))
    }

    func testSeriesSeasonAndEpisodeNavigationWithSiriRemote() {
        let app = launch(section: "series")
        let category = app.buttons["series-category-test-shows"]
        XCTAssertTrue(category.waitForExistence(timeout: 15))
        focus(category, with: .down)
        XCUIRemote.shared.press(.select)
        let series = app.buttons["series-item-series-1"]
        XCTAssertTrue(series.waitForExistence(timeout: 5))
        focus(series, with: .right)
        XCUIRemote.shared.press(.select)
        let season = app.buttons["season-2"]
        XCTAssertTrue(season.waitForExistence(timeout: 10))
        focus(season, with: .right)
        XCUIRemote.shared.press(.select)
        let episode = app.buttons["episode-ep-2"]
        XCTAssertTrue(episode.waitForExistence(timeout: 5))
        focus(episode, with: .down)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["Diagnostics"].waitForExistence(timeout: 10))
    }

    func testGuideShowsDecodedProgramme() {
        let app = launch(section: "guide")
        XCTAssertTrue(app.staticTexts["Now Show"].waitForExistence(timeout: 15))
    }

    private func launch(section: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["STREAMONE_UI_TESTING_AUTHENTICATED"] = "1"
        app.launchEnvironment["STREAMONE_UI_TESTING_TAB"] = section
        app.launch()
        return app
    }

    private func focus(_ element: XCUIElement, with direction: XCUIRemote.Button) {
        for _ in 0..<8 {
            if element.hasFocus { return }
            XCUIRemote.shared.press(direction)
        }
        XCTAssertTrue(element.hasFocus, "Siri Remote focus did not reach \(element.identifier).")
    }
}
