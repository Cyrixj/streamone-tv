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
        showPlaybackOptions(app)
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
        showPlaybackOptions(app)
    }

    func testGuideShowsDecodedProgramme() {
        let app = launch(section: "guide")
        XCTAssertTrue(app.staticTexts["Now Show"].waitForExistence(timeout: 15))
    }

    func testLiveRemoteSwitchingAndOverlay() {
        let app = launch(section: "live")
        let channel = app.buttons["channel-test-1"]
        XCTAssertTrue(channel.waitForExistence(timeout: 15))
        openFirstLiveChannel(app)
        let surface = app.buttons["playbackSurface"]
        XCTAssertTrue(surface.waitForExistence(timeout: 15))
        let playing = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS %@", "playing"), object: surface)
        XCTAssertEqual(XCTWaiter.wait(for: [playing], timeout: 20), .completed, app.debugDescription)
        let hidden = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"),
                                                object: app.buttons["hidePlaybackControlsButton"])
        XCTAssertEqual(XCTWaiter.wait(for: [hidden], timeout: 10), .completed)
        XCUIRemote.shared.press(.up)
        XCTAssertTrue(app.staticTexts["Test Channel Two"].waitForExistence(timeout: 6))
        XCUIRemote.shared.press(.down)
        XCTAssertTrue(app.staticTexts["Test Channel One"].waitForExistence(timeout: 6))
        XCUIRemote.shared.press(.up)
        XCUIRemote.shared.press(.down)
        XCUIRemote.shared.press(.left)
        XCTAssertTrue(app.staticTexts["Channels"].waitForExistence(timeout: 6))
        XCUIRemote.shared.press(.menu)
        XCUIRemote.shared.press(.right)
        XCTAssertTrue(app.staticTexts["Programme information unavailable."].waitForExistence(timeout: 6)
            || app.staticTexts["Now Show"].waitForExistence(timeout: 2))
        XCUIRemote.shared.press(.menu)
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(channel.waitForExistence(timeout: 10))
    }

    func testVLCPlaybackOptions() {
        let app = XCUIApplication()
        app.launchArguments += ["-StreamOneTV.playbackMode", "VLC"]
        app.launchEnvironment["STREAMONE_UI_TESTING_AUTHENTICATED"] = "1"
        app.launchEnvironment["STREAMONE_UI_TESTING_TAB"] = "live"
        app.launchEnvironment["STREAMONE_UI_TESTING_SCOPE"] = UUID().uuidString
        app.launch()
        let channel = app.buttons["channel-test-1"]
        XCTAssertTrue(channel.waitForExistence(timeout: 15))
        openFirstLiveChannel(app)
        let surface = app.buttons["playbackSurface"]
        let playing = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS %@", "VLC playing"), object: surface)
        XCTAssertEqual(XCTWaiter.wait(for: [playing], timeout: 25), .completed, app.debugDescription)
    }

    func testPremiumScreenshots() {
        let home = showcase(section: "home")
        XCTAssertTrue(home.staticTexts["STREAMONE TV"].waitForExistence(timeout: 15))
        capture(home, name: "Home")
        home.terminate()

        let live = showcase(section: "live")
        let channel = live.buttons["channel-test-1"]
        XCTAssertTrue(channel.waitForExistence(timeout: 15))
        capture(live, name: "LiveTV")
        openFirstLiveChannel(live)
        let surface = live.buttons["playbackSurface"]
        let playing = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS %@", "playing"), object: surface)
        XCTAssertEqual(XCTWaiter.wait(for: [playing], timeout: 20), .completed)
        let hidden = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"),
                                               object: live.buttons["hidePlaybackControlsButton"])
        XCTAssertEqual(XCTWaiter.wait(for: [hidden], timeout: 10), .completed)
        capture(live, name: "FullscreenPlayback")
        live.terminate()

        for (section, title, itemID, detailName) in [
            ("movies", "Movies", "movies-item-movie-1", "MovieDetails"),
            ("series", "Series", "series-item-series-1", "SeriesDetails")
        ] {
            let app = showcase(section: section)
            let recentID = section == "movies" ? "movies-recent-movie-1" : "series-recent-series-1"
            let item = app.buttons[recentID]
            XCTAssertTrue(item.waitForExistence(timeout: 15))
            capture(app, name: title)
            let category = app.buttons[section == "movies" ? "movies-category-test-films" : "series-category-test-shows"]
            focus(category, with: .down)
            XCUIRemote.shared.press(.select)
            let gridItem = app.buttons[itemID]
            XCTAssertTrue(gridItem.waitForExistence(timeout: 10))
            focus(gridItem, with: .right)
            XCUIRemote.shared.press(.select)
            XCTAssertTrue(app.staticTexts["mediaDetailTitle"].waitForExistence(timeout: 10))
            capture(app, name: detailName)
            app.terminate()
        }
        for (section, title, marker) in [
            ("guide", "TVGuide", "guideSelectedChannel"),
            ("search", "Search", "globalSearchField"),
            ("settings", "Settings", "Settings")
        ] {
            let app = showcase(section: section)
            XCTAssertTrue(app.descendants(matching: .any)[marker].firstMatch.waitForExistence(timeout: 15))
            capture(app, name: title)
            app.terminate()
        }
    }

    private func showcase(section: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["STREAMONE_UI_TESTING_AUTHENTICATED"] = "1"
        app.launchEnvironment["STREAMONE_UI_TESTING_SHOWCASE"] = "1"
        app.launchEnvironment["STREAMONE_UI_TESTING_TAB"] = section
        app.launchEnvironment["STREAMONE_UI_TESTING_SCOPE"] = UUID().uuidString
        app.launch()
        return app
    }

    private func capture(_ app: XCUIApplication, name: String) {
        Thread.sleep(forTimeInterval: 1)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "StreamOneTV-" + name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func showPlaybackOptions(_ app: XCUIApplication) {
        let options = app.buttons["playbackOptionsButton"]
        if !options.exists { XCUIRemote.shared.press(.select) }
        XCTAssertTrue(options.waitForExistence(timeout: 10))
    }

    private func launch(section: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["STREAMONE_UI_TESTING_AUTHENTICATED"] = "1"
        app.launchEnvironment["STREAMONE_UI_TESTING_TAB"] = section
        app.launchEnvironment["STREAMONE_UI_TESTING_SCOPE"] = UUID().uuidString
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

    private func openFirstLiveChannel(_ app: XCUIApplication) {
        let all = app.buttons["category-__all__"]
        XCTAssertTrue(all.waitForExistence(timeout: 10))
        focus(all, with: .down)
        XCUIRemote.shared.press(.select)
        XCUIRemote.shared.press(.right)
        XCUIRemote.shared.press(.select)
    }
}
