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

    /// In Live TV a channel starts behind the list. This opens the player as well.
    private func watch(_ channel: XCUIElement, in app: XCUIApplication, line: UInt = #line) {
        channel.tap()
        let full = app.buttons["openFullscreen"]
        XCTAssertTrue(full.waitForExistence(timeout: 10), line: line)
        full.tap()
    }

    /// Films have their own pictures only when the viewer wants them.
    private func showFilmPictures(_ app: XCUIApplication, line: UInt = #line) {
        XCTAssertTrue(app.buttons["menu-settings"].waitForExistence(timeout: 20), line: line)
        app.buttons["menu-settings"].tap()
        let toggle = app.switches["filmPictures"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), line: line)
        XCTAssertEqual(toggle.value as? String, "0", line: line)
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        XCTAssertEqual(toggle.value as? String, "1", line: line)
        app.buttons["menu-home"].tap()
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
        watch(first, in: app)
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
        XCTAssertTrue(app.buttons["openFullscreen"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["smallPlayer"].exists)
        XCTAssertTrue(app.buttons["channel-showcase-4"].isSelected)
        sleep(1)
        keep(app, "LiveTV")
    }

    func testCardsSwitchToTheNextAndPreviousChannel() {
        let app = launch(section: "live")
        XCTAssertTrue(app.buttons["category-test-news"].waitForExistence(timeout: 20))
        app.buttons["category-test-news"].tap()
        let first = app.buttons["channel-test-1"]
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        watch(first, in: app)
        waitForPlaying(app)
        let next = app.buttons["nextChannel"], previous = app.buttons["previousChannel"]
        XCTAssertEqual(next.label, "Next channel, North Shore")
        XCTAssertFalse(previous.exists)
        next.tap()
        XCTAssertEqual(previous.label, "Previous channel, Test Channel One")
        XCTAssertEqual(next.label, "Next channel, Harbor Weather")
        // Two quick taps go two channels further.
        next.tap()
        next.tap()
        XCTAssertEqual(previous.label, "Previous channel, Harbor Weather")
        XCTAssertTrue(app.staticTexts["Public Arts"].firstMatch.exists)
        sleep(1)
        waitForPlaying(app)
        sleep(1)
        keep(app, "ChannelCards")
        previous.tap()
        XCTAssertEqual(next.label, "Next channel, Public Arts")
        sleep(1)
        waitForPlaying(app)
        app.buttons["leavePlayer"].tap()
        XCTAssertTrue(app.buttons["channel-showcase-4"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["channel-showcase-4"].isSelected)
    }

    func testVLCPlaysInFullscreenAndInTheSmallPlayer() {
        let app = launch(section: "live", arguments: ["-StreamOneTV.playbackMode", "VLC"])
        let channel = app.buttons["channel-test-1"]
        XCTAssertTrue(channel.waitForExistence(timeout: 20))
        watch(channel, in: app)
        waitForPlaying(app, with: "VLC")
        sleep(1)
        keep(app, "PlayerVLC")
        app.buttons["leavePlayer"].tap()
        XCTAssertTrue(app.buttons["openFullscreen"].waitForExistence(timeout: 5))
        sleep(2)
        keep(app, "LiveTVBehindVLC")
        app.buttons["menu-home"].tap()
        XCTAssertTrue(app.buttons["smallPlayer"].waitForExistence(timeout: 5))
        app.buttons["menu-live"].tap()
        XCTAssertTrue(app.buttons["stopPlayback"].waitForExistence(timeout: 5))
        app.buttons["stopPlayback"].tap()
        XCTAssertTrue(app.buttons["openFullscreen"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["watchOffered"].waitForExistence(timeout: 5))
    }

    func testSwipesChangeBrightnessAndVolumeAndLeaveThePlayer() {
        let app = launch(section: "live")
        let channel = app.buttons["channel-test-1"]
        XCTAssertTrue(channel.waitForExistence(timeout: 20))
        watch(channel, in: app)
        waitForPlaying(app)
        func swipe(_ x: CGFloat, from: CGFloat, to: CGFloat) {
            app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: from))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: to)),
                       withVelocity: .slow, thenHoldForDuration: 0.1)
        }
        let level = app.descendants(matching: .any)["levelIndicator"]
        func percent() -> Int { Int((level.value as? String ?? "").replacingOccurrences(of: " percent", with: "")) ?? -1 }

        swipe(0.2, from: 0.3, to: 0.6)
        XCTAssertTrue(level.waitForExistence(timeout: 3))
        XCTAssertEqual(level.label, "Brightness")
        let dark = percent()
        swipe(0.2, from: 0.6, to: 0.25)
        XCTAssertEqual(level.label, "Brightness")
        XCTAssertGreaterThan(percent(), dark)
        keep(app, "Brightness")

        swipe(0.8, from: 0.6, to: 0.25)
        XCTAssertEqual(level.label, "Volume")
        XCTAssertGreaterThan(percent(), 20)
        keep(app, "Volume")
        XCTAssertFalse(app.buttons["smallPlayer"].exists)

        swipe(0.4, from: 0.25, to: 0.7)
        XCTAssertTrue(app.buttons["openFullscreen"].waitForExistence(timeout: 5))
    }

    func testPlaybackFailureCanBeClosed() {
        let app = launch(section: "live", extra: ["STREAMONE_UI_TESTING_BAD_PLAYBACK": "1"])
        let channel = app.buttons["channel-test-1"]
        XCTAssertTrue(channel.waitForExistence(timeout: 20))
        channel.tap()
        XCTAssertTrue(app.staticTexts["liveFailure"].waitForExistence(timeout: 60))
        sleep(1)
        keep(app, "LiveFailure")
        channel.tap()
        XCTAssertTrue(app.staticTexts["playbackFailure"].waitForExistence(timeout: 60))
        sleep(1)
        keep(app, "Failure")
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(app.buttons["channel-test-1"].waitForExistence(timeout: 5))
    }

    func testPictureSizesInBothPlayers() {
        for engine in ["Metal", "VLC"] {
            let app = launch(section: "live", arguments: ["-StreamOneTV.playbackMode", engine, "-StreamOneTV.phonePicture", "original"])
            let channel = app.buttons["channel-test-1"]
            XCTAssertTrue(channel.waitForExistence(timeout: 20))
            watch(channel, in: app)
            waitForPlaying(app, with: engine)
            let zoom = app.buttons["zoomVideo"]
            XCTAssertEqual(zoom.value as? String, "Original")
            let surface = app.descendants(matching: .any)["playbackSurface"]
            surface.pinch(withScale: 2, velocity: 2)
            XCTAssertEqual(zoom.value as? String, "Zoom to fill")
            XCTAssertEqual(surface.value as? String, engine + " playing", "The pinch must not press the pause button below it")
            sleep(2)
            keep(app, "Fill" + engine)
            zoom.tap()
            XCTAssertEqual(zoom.value as? String, "Original")
            for (title, name) in [("Stretch", "Stretch"), ("4:3", "Classic"), ("Stretch", "StretchAgain"), ("16:9", "Wide")] {
                app.buttons["openPicture"].tap()
                XCTAssertTrue(app.buttons[title].waitForExistence(timeout: 5))
                if name == "Wide" { sleep(1); keep(app, "PictureSizes" + engine) }
                app.buttons[title].tap()
                XCTAssertEqual(zoom.value as? String, title)
                sleep(2)
                keep(app, name + engine)
            }
            XCTAssertEqual(surface.value as? String, engine + " playing")
        }
    }

    func testIconOnTheHomeScreen() {
        _ = launch()
        XCUIDevice.shared.press(.home)
        XCUIDevice.shared.orientation = .portrait
        let icon = XCUIApplication(bundleIdentifier: "com.apple.springboard").icons["StreamNit"].firstMatch
        XCTAssertTrue(icon.waitForExistence(timeout: 10))
        sleep(2)
        let attachment = XCTAttachment(screenshot: icon.screenshot())
        attachment.name = "Phone-Icon"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testSkippingInAFilmContinuesAtTheNewTime() {
        let app = launch(section: "movies", extra: ["STREAMONE_UI_TESTING_LONG_FILM": "1"])
        let film = app.buttons["movies-item-movie-1"].firstMatch
        XCTAssertTrue(film.waitForExistence(timeout: 20))
        film.tap()
        app.buttons["playMovie"].tap()
        waitForPlaying(app)
        let surface = app.descendants(matching: .any)["playbackSurface"]
        let position = app.descendants(matching: .any)["position"]
        func seconds() -> Int {
            (position.value as? String ?? "").split(separator: ":").reduce(0) { $0 * 60 + (Int($1) ?? 0) }
        }
        /// Plays from the expected time, and time goes on from there.
        func expect(_ range: ClosedRange<Int>, line: UInt = #line) {
            sleep(4)
            let first = seconds()
            XCTAssertEqual(surface.value as? String, "Metal playing", line: line)
            XCTAssertTrue(range.contains(first), "\(first)", line: line)
            sleep(3)
            XCTAssertGreaterThan(seconds(), first, line: line)
        }
        // In a slow simulator the controls can be hidden again by now.
        if !position.waitForExistence(timeout: 3) { surface.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.2)).tap() }
        XCTAssertTrue(position.waitForExistence(timeout: 5))
        // The saved position of the fixture film is 1:30.
        XCTAssertTrue((88...130).contains(seconds()), "\(seconds())")
        position.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: position.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)))
        expect(580...625)
        keep(app, "FilmSkipped")
        app.buttons["Forward 10 seconds"].tap()
        app.buttons["Forward 10 seconds"].tap()
        app.buttons["Forward 10 seconds"].tap()
        expect(618...690)
        position.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: position.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)))
        expect(100...145)
        // A skip while paused stays paused.
        app.buttons["pauseButton"].tap()
        app.buttons["Forward 10 seconds"].tap()
        sleep(2)
        XCTAssertEqual(surface.value as? String, "Metal paused")
        app.buttons["pauseButton"].tap()
        expect(110...175)
    }

    func testHoldingAndSlidingJumpsToAnotherTime() {
        let app = launch(section: "movies", extra: ["STREAMONE_UI_TESTING_LONG_FILM": "1"])
        let film = app.buttons["movies-item-movie-1"].firstMatch
        XCTAssertTrue(film.waitForExistence(timeout: 20))
        film.tap()
        app.buttons["playMovie"].tap()
        waitForPlaying(app)
        let surface = app.descendants(matching: .any)["playbackSurface"]
        let position = app.descendants(matching: .any)["position"]
        if !position.waitForExistence(timeout: 3) { surface.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.2)).tap() }
        func seconds() -> Int {
            (position.value as? String ?? "").split(separator: ":").reduce(0) { $0 * 60 + (Int($1) ?? 0) }
        }
        func point(_ x: CGFloat) -> XCUICoordinate { app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.25)) }
        let start = seconds()
        // The finger rests at the end, and a picture is taken meanwhile.
        let picture = expectation(description: "picture")
        var shot: XCUIScreenshot?
        DispatchQueue.global().asyncAfter(deadline: .now() + 4) { shot = XCUIScreen.main.screenshot(); picture.fulfill() }
        point(0.3).press(forDuration: 0.8, thenDragTo: point(0.6), withVelocity: .slow, thenHoldForDuration: 3)
        wait(for: [picture], timeout: 10)
        if let shot {
            let attachment = XCTAttachment(screenshot: shot)
            attachment.name = "Phone-Slide"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        sleep(4)
        // 30 percent of the width is a bit more than 3 of the 20 minutes.
        XCTAssertTrue((start + 180...start + 290).contains(seconds()), "\(start) \(seconds())")
        XCTAssertEqual(surface.value as? String, "Metal playing")
        // It also works from a button in the middle, and does not press it.
        let before = seconds()
        app.buttons["Forward 10 seconds"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.8, thenDragTo: point(0.35), withVelocity: .slow, thenHoldForDuration: 0.5)
        sleep(4)
        XCTAssertLessThan(seconds(), before - 60)
        XCTAssertEqual(surface.value as? String, "Metal playing")
    }

    func testASmallPictureStaysSmall() {
        let app = launch(section: "live")
        let first = app.buttons["channel-test-1"]
        XCTAssertTrue(first.waitForExistence(timeout: 20))
        first.tap()
        let title = app.staticTexts["liveTitle"], surface = app.descendants(matching: .any)["playbackSurface"]
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        XCTAssertFalse(surface.exists, "The channel starts behind the list")
        sleep(5)
        keep(app, "LiveBehind")
        app.buttons["channel-showcase-4"].tap()
        sleep(4)
        XCTAssertFalse(surface.exists)
        XCTAssertTrue(app.buttons["channel-showcase-4"].isSelected)
        // On other pages it goes on in the small box, also after another channel was chosen there.
        app.buttons["menu-home"].tap()
        let small = app.buttons["smallPlayer"]
        XCTAssertTrue(small.waitForExistence(timeout: 5))
        XCTAssertEqual(small.label, "Return to Harbor Weather")
        app.buttons["home-live:test-1"].firstMatch.swipeLeft()
        app.buttons["home-live:showcase-5"].firstMatch.tap()
        sleep(5)
        XCTAssertFalse(surface.exists)
        XCTAssertEqual(small.label, "Return to Public Arts")
        keep(app, "SmallSwitched")
        app.buttons["menu-live"].tap()
        // The channel that plays already opens large.
        XCTAssertTrue(app.buttons["channel-showcase-5"].waitForExistence(timeout: 5))
        app.buttons["channel-showcase-5"].tap()
        waitForPlaying(app)

        // The window of iOS. Simulated iPhones do not have it.
        let window = app.buttons["Picture in Picture"]
        guard window.waitForExistence(timeout: 3) else { return }
        window.tap()
        XCTAssertTrue(surface.waitForNonExistence(timeout: 8), "The app must show its menu again")
        XCTAssertTrue(app.buttons["menu-live"].isHittable)
        XCTAssertFalse(small.exists)
        sleep(3)
        keep(app, "WindowOpen")
        app.buttons["channel-showcase-4"].tap()
        sleep(10)
        XCTAssertFalse(surface.exists)
        XCTAssertFalse(small.exists, "The window must open again for the new channel")
        keep(app, "WindowSwitched")
        app.buttons["channel-showcase-4"].tap()
        waitForPlaying(app)
        sleep(2)
        keep(app, "WindowClosed")
    }

    func testGuideShowsTheEveningAndPlaysAChannel() {
        let app = launch(section: "live")
        XCTAssertTrue(app.buttons["watchOffered"].waitForExistence(timeout: 20))
        sleep(2)
        keep(app, "LiveOffer")
        app.buttons["openGroups"].tap()
        let sports = app.buttons["group-test-sports"]
        XCTAssertTrue(sports.waitForExistence(timeout: 5))
        sleep(1)
        keep(app, "Groups")
        sports.tap()
        XCTAssertTrue(sports.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["category-test-sports"].isSelected)
        app.buttons["category-test-news"].tap()
        app.buttons["showGuide"].tap()
        let channel = app.buttons["guide-showcase-4"]
        XCTAssertTrue(channel.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["guideNow"].exists)
        sleep(3)
        keep(app, "Guide")
        // Moving the evening must not start the channel below the finger.
        let back = app.buttons["guideShowNow"]
        XCTAssertFalse(back.exists)
        channel.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: channel.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.5)), withVelocity: .fast, thenHoldForDuration: 0)
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        sleep(2)
        XCTAssertFalse(app.buttons["openFullscreen"].exists)
        keep(app, "GuideLater")
        back.tap()
        XCTAssertTrue(back.waitForNonExistence(timeout: 5))
        channel.tap()
        let full = app.buttons["openFullscreen"]
        XCTAssertTrue(full.waitForExistence(timeout: 10))
        XCTAssertTrue(channel.isSelected)
        sleep(4)
        keep(app, "GuidePlaying")
        channel.tap()
        waitForPlaying(app)
        app.buttons["leavePlayer"].tap()
        XCTAssertTrue(app.buttons["stopPlayback"].waitForExistence(timeout: 5))
        app.buttons["stopPlayback"].tap()
        XCTAssertTrue(full.waitForNonExistence(timeout: 5))
        app.buttons["showList"].tap()
        XCTAssertTrue(app.buttons["channel-showcase-4"].waitForExistence(timeout: 5))
    }

    func testFilmsChangeTheBigPicture() {
        let app = launch()
        showFilmPictures(app)
        let title = app.staticTexts["heroTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 20))
        XCTAssertEqual(title.label, "Fixture Film")
        app.buttons["home-movies:showcase-film-0"].tap()
        // The year at the end of a title is not part of the name.
        XCTAssertEqual(title.label, "Firefly Coast")
        sleep(2)
        keep(app, "HomeOther")
        app.buttons["home-movies:showcase-film-1"].tap()
        XCTAssertEqual(title.label, "Early Morning Ride")
        sleep(2)
        keep(app, "HomePoster")
        app.swipeUp()
        sleep(1)
        keep(app, "HomeShelves")
        app.buttons["menu-movies"].tap()
        let film = app.buttons["movies-item-showcase-film-0"].firstMatch
        XCTAssertTrue(film.waitForExistence(timeout: 10))
        film.tap()
        XCTAssertEqual(title.label, "Firefly Coast")
        sleep(2)
        keep(app, "MoviesOther")
        // A second tap opens its page.
        film.tap()
        XCTAssertTrue(app.staticTexts["mediaTitle"].waitForExistence(timeout: 5))
        app.buttons["closePage"].tap()
        app.buttons["movies-category-test-films"].tap()
        sleep(2)
        keep(app, "MoviesGroup")
    }

    func testChromecast() throws {
        let log = "/tmp/streamnit-cast.log"
        func text() -> String { (try? String(contentsOfFile: log, encoding: .utf8)) ?? "" }
        guard text().contains("READY") else { throw XCTSkip("The test Chromecast is not running.") }
        let app = launch(section: "live")
        let channel = app.buttons["channel-test-1"]
        XCTAssertTrue(channel.waitForExistence(timeout: 20))
        watch(channel, in: app)
        waitForPlaying(app)
        app.buttons["openCast"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'This i'")).firstMatch.waitForExistence(timeout: 5))
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow"]
        if allow.waitForExistence(timeout: 2) { allow.tap() }
        let device = app.buttons["device-StreamNit Test TV"]
        XCTAssertTrue(device.waitForExistence(timeout: 20), text())
        sleep(1)
        keep(app, "PlayOn")
        device.tap()
        XCTAssertTrue(app.descendants(matching: .any)["castSign"].waitForExistence(timeout: 10))
        let surface = app.descendants(matching: .any)["playbackSurface"]
        let playing = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 'Chromecast playing'"), object: surface)
        XCTAssertEqual(XCTWaiter.wait(for: [playing], timeout: 60), .completed, "\(surface.value ?? "")\n" + text())
        // The Chromecast fetches the stream itself, so nothing plays on this device.
        XCTAssertTrue(text().contains("\nLOAD application/x-mpegURL"), text())
        XCTAssertTrue(text().contains("\nPLAYING"), text())
        XCTAssertFalse(text().contains("Relay"), text())
        keep(app, "Chromecast")
        // The next channel goes to the TV as well.
        app.buttons["nextChannel"].tap()
        sleep(10)
        XCTAssertEqual(text().components(separatedBy: "\nLOAD application/x-mpegURL").count, 3, text())
        // A TV that cannot fetch the stream gets the picture from this device.
        if !app.buttons["openCast"].exists { surface.tap() }
        app.buttons["openCast"].tap()
        let old = app.buttons["device-StreamNit Old TV"]
        XCTAssertTrue(old.waitForExistence(timeout: 20), text())
        old.tap()
        for _ in 0..<60 where !text().contains("OLD PLAYING") { sleep(1) }
        XCTAssertTrue(text().contains("OLD REFUSED"), text())
        XCTAssertTrue(text().contains("APP Relay to StreamNit Old TV"), text())
        XCTAssertTrue(text().contains("OLD PLAYING"), text())
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 'Chromecast playing'"), object: surface)],
                                      timeout: 30), .completed, "\(surface.value ?? "")")
        keep(app, "ChromecastRelay")
        // And back to this device.
        if !app.buttons["openCast"].exists { surface.tap() }
        app.buttons["openCast"].tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'This i'")).firstMatch.tap()
        waitForPlaying(app)
        XCTAssertFalse(app.descendants(matching: .any)["castSign"].exists)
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
        XCTAssertTrue(app.buttons["menu-settings"].waitForExistence(timeout: 20))
        app.buttons["menu-settings"].tap()
        XCTAssertTrue(app.buttons["theme-deepocean"].waitForExistence(timeout: 5))
        sleep(1)
        keep(app, "Settings")
        XCTAssertTrue(app.buttons["menu-settings"].isSelected)
        app.buttons["menu-home"].tap()
        XCTAssertTrue(app.buttons["menu-home"].isSelected)
        XCUIDevice.shared.orientation = .landscapeRight
        sleep(3)
        keep(app, "HomeTurned")
        XCTAssertGreaterThan(app.frame.width, app.frame.height)
    }

    func testChoosingABackground() {
        let app = launch()
        XCTAssertTrue(app.buttons["menu-settings"].waitForExistence(timeout: 20))
        for page in ["series", "search"] {
            app.buttons["menu-" + page].tap()
            sleep(2)
            keep(app, "Scene-" + page)
        }
        // The keyboard of Search covers the lower half of the menu.
        app.buttons["menu-home"].tap()
        app.buttons["menu-settings"].tap()
        let each = app.buttons["scene-each"], forest = app.buttons["scene-fog"]
        XCTAssertTrue(each.waitForExistence(timeout: 5))
        XCTAssertTrue(each.isSelected)
        app.buttons["scene-neon"].tap()
        XCTAssertTrue(app.buttons["scene-neon"].isSelected)
        XCTAssertFalse(each.isSelected)
        // XCTest finds no place to tap on a card that began outside the screen, so this goes by where the card is.
        let height = each.frame.midY / app.frame.height
        for _ in 0..<6 where !(forest.exists && forest.frame.maxX < app.frame.maxX - 20) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: height))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: height)))
            sleep(1)
        }
        app.coordinate(withNormalizedOffset: CGVector(dx: forest.frame.midX / app.frame.width, dy: forest.frame.midY / app.frame.height)).tap()
        XCTAssertTrue(forest.isSelected)
        sleep(2)
        keep(app, "SettingsScenes")
        for page in ["home", "live", "movies"] {
            app.buttons["menu-" + page].tap()
            sleep(2)
            keep(app, "Forest-" + page)
        }
    }

    func testChannelManagementChangesTheListsOnThePhone() {
        let scope = ["STREAMONE_UI_TESTING_SCOPE": "management-" + UUID().uuidString]
        var app = launch(extra: scope)
        func openManagement(_ kind: String) {
            XCTAssertTrue(app.buttons["menu-settings"].waitForExistence(timeout: 20))
            app.buttons["menu-settings"].tap()
            let button = app.buttons["manage-" + kind]
            XCTAssertTrue(button.waitForExistence(timeout: 20))
            if kind == "live" { sleep(1); keep(app, "Settings") }
            button.tap()
        }
        func expect(_ element: XCUIElement, _ value: String, line: UInt = #line) {
            let matches = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: element)
            XCTAssertEqual(XCTWaiter.wait(for: [matches], timeout: 5), .completed, "\(element.value ?? "")", line: line)
        }

        openManagement("live")
        let news = app.buttons["group-test-news"], sports = app.buttons["group-test-sports"]
        XCTAssertTrue(news.waitForExistence(timeout: 10))
        expect(news, "Shown")
        app.buttons["deselectAll"].tap()
        expect(news, "Hidden")
        expect(sports, "Hidden")
        sports.tap()
        expect(sports, "Shown")
        sleep(1)
        keep(app, "ManageLive")
        app.buttons["menu-live"].tap()
        XCTAssertTrue(app.buttons["category-test-sports"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["category-test-news"].waitForNonExistence(timeout: 10))

        // Hide one channel and rename another.
        openManagement("live")
        XCTAssertTrue(app.buttons["selectAll"].waitForExistence(timeout: 10))
        app.buttons["selectAll"].tap()
        expect(news, "Shown")
        app.buttons["openGroup-test-news"].tap()
        let first = app.buttons["item-test-1"]
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        first.tap()
        expect(first, "Hidden")
        app.buttons["rename-showcase-4"].tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText(" Two")
        app.alerts.buttons["Save"].tap()
        XCTAssertTrue(app.buttons["item-showcase-4"].label.hasPrefix("Harbor Weather Two"), app.buttons["item-showcase-4"].label)
        sleep(1)
        keep(app, "ManageChannels")
        app.buttons["closeGroup"].tap()
        app.buttons["menu-live"].tap()
        XCTAssertTrue(app.buttons["category-test-news"].waitForExistence(timeout: 10))
        app.buttons["category-test-news"].tap()
        let renamed = app.buttons["channel-showcase-4"]
        XCTAssertTrue(renamed.waitForExistence(timeout: 10))
        XCTAssertTrue(renamed.label.contains("Harbor Weather Two"), renamed.label)
        XCTAssertFalse(app.buttons["channel-test-1"].exists)

        openManagement("movies")
        XCTAssertTrue(app.buttons["group-test-films"].waitForExistence(timeout: 10))
        app.buttons["deselectAll"].tap()
        expect(app.buttons["group-test-films"], "Hidden")
        app.buttons["manageKind-series"].tap()
        XCTAssertTrue(app.buttons["group-test-shows"].waitForExistence(timeout: 10))
        expect(app.buttons["group-test-shows"], "Shown")
        app.buttons["menu-movies"].tap()
        XCTAssertTrue(app.buttons["movies-item-movie-1"].waitForNonExistence(timeout: 10))

        // Everything is still there after a restart.
        app.terminate()
        app = launch(section: "live", extra: scope)
        XCTAssertTrue(app.buttons["category-test-news"].waitForExistence(timeout: 20))
        app.buttons["category-test-news"].tap()
        XCTAssertTrue(app.buttons["channel-showcase-4"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["channel-test-1"].exists)
        openManagement("live")
        let moved = app.buttons["group-test-sports"]
        XCTAssertTrue(moved.waitForExistence(timeout: 10))
        app.buttons["groupMenu-test-sports"].tap()
        app.buttons["Move to top"].tap()
        sleep(1)
        XCTAssertLessThan(moved.frame.minY, app.buttons["group-test-news"].frame.minY)
        app.buttons["managementMenu"].tap()
        app.buttons["Restore original"].tap()
        app.buttons["Restore"].firstMatch.tap()
        sleep(1)
        XCTAssertGreaterThan(moved.frame.minY, app.buttons["group-test-news"].frame.minY)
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

    func testAnM3ULinkFillsInTheLogin() {
        let app = XCUIApplication()
        app.launch()
        let server = app.textFields["serverURLField"], username = app.textFields["usernameField"]
        XCTAssertTrue(server.waitForExistence(timeout: 20))
        func expectLogin(_ name: String, _ length: Int, line: UInt = #line) {
            let filled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", name), object: username)
            XCTAssertEqual(XCTWaiter.wait(for: [filled], timeout: 5), .completed, "\(username.value ?? "")", line: line)
            XCTAssertEqual(server.value as? String, "http://tv.example.invalid:8080", line: line)
            XCTAssertEqual(app.staticTexts["passwordLength"].label, "\(length) characters", line: line)
        }
        UIPasteboard.general.string = "http://tv.example.invalid:8080/get.php?username=first&password=abc&type=m3u_plus&output=ts"
        app.buttons["pasteLink"].tap()
        // iOS asks whether the app may read what was copied.
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow Paste"]
        if allow.waitForExistence(timeout: 5) { allow.tap() }
        expectLogin("first", 3)
        sleep(1)
        keep(app, "LoginLink")
        // The same link put into the server field.
        server.tap()
        server.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 40))
        server.typeText("http://tv.example.invalid:8080/get.php?username=second&password=abcd&type=m3u")
        username.tap()
        expectLogin("second", 4)
    }

    func testDraggingOverTheMenuSwitchesPages() {
        let app = launch()
        let home = app.buttons["menu-home"], movies = app.buttons["menu-movies"], settings = app.buttons["menu-settings"]
        XCTAssertTrue(home.waitForExistence(timeout: 20))
        func drag(_ from: XCUIElement, to: XCUIElement) {
            from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        drag(home, to: movies)
        XCTAssertTrue(movies.isSelected)
        XCTAssertTrue(app.buttons["movies-item-movie-1"].firstMatch.waitForExistence(timeout: 10))
        drag(movies, to: settings)
        XCTAssertTrue(settings.isSelected)
        XCTAssertTrue(app.buttons["manage-live"].waitForExistence(timeout: 5))
        // Passing Search must not leave its keyboard open.
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        drag(settings, to: app.buttons["menu-search"])
        XCTAssertTrue(app.buttons["menu-search"].isSelected)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        app.buttons["menu-live"].tap()
        XCTAssertTrue(app.buttons["menu-live"].isSelected)
        XCTAssertTrue(app.buttons["channel-test-1"].waitForExistence(timeout: 10))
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
