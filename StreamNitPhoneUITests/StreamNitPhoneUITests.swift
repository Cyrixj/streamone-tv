import XCTest

final class StreamNitPhoneUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
    }

    private func launch(theme: String = "midnight", section: String = "home", extra: [String: String] = [:],
                        arguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment = ["STREAMONE_UI_TESTING_AUTHENTICATED": "1", "STREAMONE_UI_TESTING_SHOWCASE": "1",
                                 "STREAMONE_UI_TESTING_PLAYER_LOG": "/tmp/streamnit-player.log",
                                 "STREAMONE_UI_TESTING_SCOPE": UUID().uuidString].merging(extra) { $1 }
        app.launchArguments = ["-StreamOneTV.appearance", theme, "-StreamOneTV.startupSection", "last", "-StreamOneTV.lastSection", section] + arguments
        app.launch()
        return app
    }

    private func keep(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "Phone-" + name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func waitForPlaying(_ app: XCUIApplication, with engine: String = "Metal", file: StaticString = #filePath, line: UInt = #line) {
        let surface = app.descendants(matching: .any)["playbackSurface"]
        XCTAssertTrue(surface.waitForExistence(timeout: 10), file: file, line: line)
        let playing = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value ENDSWITH 'playing'"), object: surface)
        XCTAssertEqual(XCTWaiter.wait(for: [playing], timeout: 60), .completed, "\(surface.value ?? "")", file: file, line: line)
        XCTAssertEqual(surface.value as? String, engine + " playing", file: file, line: line)
    }

    func testHomeOpensAChannelAndReturnsToTheSmallPlayer() {
        let app = launch()
        XCTAssertTrue(app.buttons["menu-home"].waitForExistence(timeout: 20))
        XCTAssertGreaterThan(app.frame.width, app.frame.height)
        let recent = app.buttons["home-live:test-1"].firstMatch
        XCTAssertTrue(recent.waitForExistence(timeout: 20), app.debugDescription)
        sleep(2)
        keep(app, "Home")
        recent.tap()
        waitForPlaying(app)
        keep(app, "Player")
        app.buttons["leavePlayer"].tap()
        XCTAssertTrue(app.buttons["smallPlayer"].waitForExistence(timeout: 5))
        sleep(1)
        keep(app, "HomeSmallPlayer")
        app.buttons["smallPlayer"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["playbackSurface"].waitForExistence(timeout: 5))
        app.buttons["leavePlayer"].tap()
        app.buttons["stopPlayback"].tap()
        XCTAssertTrue(app.buttons["smallPlayer"].waitForNonExistence(timeout: 5))
    }

    func testLiveTVSwitchesChannelsFromThePlayer() {
        let app = launch(section: "live")
        XCTAssertTrue(app.buttons["category-test-sports"].waitForExistence(timeout: 20))
        app.buttons["category-test-sports"].tap()
        XCTAssertTrue(app.buttons["channel-test-2"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["channel-test-1"].waitForNonExistence(timeout: 5))
        app.buttons["category-test-news"].tap()
        let first = app.buttons["channel-test-1"]
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        first.tap()
        waitForPlaying(app)
        app.buttons["openChannels"].tap()
        let other = app.buttons["channel-showcase-4"].firstMatch
        XCTAssertTrue(other.waitForExistence(timeout: 5))
        sleep(1)
        keep(app, "Channels")
        other.tap()
        XCTAssertTrue(app.buttons["closePanel"].exists)
        app.buttons["closePanel"].tap()
        waitForPlaying(app)
        app.buttons["openMore"].tap()
        sleep(1)
        keep(app, "More")
        app.buttons["closePanel"].tap()
        app.buttons["leavePlayer"].tap()
        XCTAssertTrue(app.buttons["smallPlayer"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["channel-showcase-4"].isSelected)
        sleep(1)
        keep(app, "LiveTV")
    }

    func testVLCPlaysInFullscreenAndInTheSmallPlayer() {
        let app = launch(section: "live", arguments: ["-StreamOneTV.playbackMode", "VLC"])
        let channel = app.buttons["channel-test-1"]
        XCTAssertTrue(channel.waitForExistence(timeout: 20))
        channel.tap()
        waitForPlaying(app, with: "VLC")
        sleep(1)
        keep(app, "PlayerVLC")
        app.buttons["leavePlayer"].tap()
        XCTAssertTrue(app.buttons["smallPlayer"].waitForExistence(timeout: 5))
        sleep(2)
        keep(app, "LiveTVSmallVLC")
        app.buttons["stopPlayback"].tap()
        XCTAssertTrue(app.buttons["smallPlayer"].waitForNonExistence(timeout: 5))
    }

    func testPlaybackFailureCanBeClosed() {
        let app = launch(section: "live", extra: ["STREAMONE_UI_TESTING_BAD_PLAYBACK": "1"])
        let channel = app.buttons["channel-test-1"]
        XCTAssertTrue(channel.waitForExistence(timeout: 20))
        channel.tap()
        XCTAssertTrue(app.staticTexts["playbackFailure"].waitForExistence(timeout: 60))
        sleep(1)
        keep(app, "Failure")
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(app.buttons["channel-test-1"].waitForExistence(timeout: 5))
    }

    func testFilmsSeriesAndSearch() {
        let app = launch(section: "movies")
        let film = app.buttons["movies-item-movie-1"].firstMatch
        XCTAssertTrue(film.waitForExistence(timeout: 20))
        sleep(2)
        keep(app, "Movies")
        film.tap()
        XCTAssertTrue(app.staticTexts["mediaTitle"].waitForExistence(timeout: 5))
        sleep(2)
        keep(app, "Film")
        app.buttons["playMovie"].tap()
        waitForPlaying(app)
        sleep(2)
        keep(app, "FilmPlayer")
        // The fixture lasts 30 seconds.
        XCTAssertTrue(app.buttons["playAgain"].waitForExistence(timeout: 45))
        keep(app, "FilmFinished")
        app.buttons["playAgain"].tap()
        waitForPlaying(app)
        app.buttons["leavePlayer"].tap()
        app.buttons["stopPlayback"].tap()
        app.buttons["closePage"].tap()
        app.buttons["menu-series"].tap()
        let series = app.buttons["series-item-series-1"].firstMatch
        XCTAssertTrue(series.waitForExistence(timeout: 10))
        series.tap()
        XCTAssertTrue(app.buttons["season-2"].waitForExistence(timeout: 10))
        app.buttons["season-2"].tap()
        XCTAssertTrue(app.buttons["episode-ep-2"].waitForExistence(timeout: 5))
        sleep(1)
        keep(app, "Series")
        app.buttons["menu-search"].tap()
        let field = app.textFields["searchField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        keep(app, "SearchKeyboard")
        field.tap()
        field.typeText("st\n")
        keep(app, "SearchTyped")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'result-'")).firstMatch.waitForExistence(timeout: 20),
                      app.debugDescription)
        sleep(1)
        keep(app, "Search")
    }

    func testThemesSettingsAndTheOtherCameraSide() {
        for theme in ["warmdusk", "deepocean"] {
            let app = launch(theme: theme, section: "live")
            XCTAssertTrue(app.buttons["channel-showcase-3"].waitForExistence(timeout: 20))
            sleep(2)
            keep(app, "LiveTV-" + theme)
        }
        let app = launch()
        XCTAssertTrue(app.buttons["openSettings"].waitForExistence(timeout: 20))
        app.buttons["openSettings"].tap()
        XCTAssertTrue(app.buttons["theme-deepocean"].waitForExistence(timeout: 5))
        sleep(1)
        keep(app, "Settings")
        app.buttons["closePage"].tap()
        XCUIDevice.shared.orientation = .landscapeRight
        sleep(3)
        keep(app, "HomeTurned")
        XCTAssertGreaterThan(app.frame.width, app.frame.height)
    }

    func testEveryLoginFieldStaysAboveTheKeyboard() {
        let app = XCUIApplication()
        app.launch()
        let server = app.textFields["serverURLField"]
        let username = app.textFields["usernameField"]
        let password = app.secureTextFields["passwordField"]
        XCTAssertTrue(server.waitForExistence(timeout: 20))
        server.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        sleep(1)
        keep(app, "LoginKeyboard")
        for field in [server, username, password] {
            field.tap()
            sleep(1)
            XCTAssertLessThanOrEqual(field.frame.maxY, app.keyboards.firstMatch.frame.minY)
            XCTAssertGreaterThanOrEqual(field.frame.minY, 0)
            XCTAssertTrue(field.isHittable)
        }
        password.typeText("example")
        keep(app, "LoginPassword")
        XCTAssertEqual(app.staticTexts["passwordLength"].label, "7 characters", app.debugDescription)
        username.tap()
        username.typeText("viewer")
        XCTAssertEqual(username.value as? String, "viewer")
    }

    func testLoginShowsItsFields() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.textFields["serverURLField"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.textFields["usernameField"].exists)
        XCTAssertTrue(app.secureTextFields["passwordField"].exists)
        sleep(1)
        keep(app, "Login")
        app.buttons["connectButton"].tap()
        XCTAssertTrue(app.staticTexts["Enter your username."].waitForExistence(timeout: 5))
    }
}
