import XCTest
import CoreGraphics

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

        XCTAssertTrue(app.buttons["navigation-live"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["navigation-live"].isSelected)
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

    func testPlaysWhatAnIPhoneSends() {
        for (kind, title) in [("live", "Test Channel Two"), ("movies", "Fixture Film")] {
            let app = XCUIApplication()
            app.launchEnvironment["STREAMONE_UI_TESTING_AUTHENTICATED"] = "1"
            app.launchEnvironment["STREAMONE_UI_TESTING_TAB"] = "guide"
            app.launchEnvironment["STREAMONE_UI_TESTING_SCOPE"] = UUID().uuidString
            app.launchEnvironment["STREAMONE_UI_TESTING_HANDOFF"] = kind
            app.launch()
            let surface = app.buttons["playbackSurface"]
            XCTAssertTrue(surface.waitForExistence(timeout: 30), app.debugDescription)
            let playing = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS %@", "playing"), object: surface)
            XCTAssertEqual(XCTWaiter.wait(for: [playing], timeout: 30), .completed, app.debugDescription)
            XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 10), app.debugDescription)
            app.terminate()
        }
    }

    func testGuideShowsDecodedProgramme() {
        let app = launch(section: "guide")
        XCTAssertTrue(app.staticTexts["Now Show"].waitForExistence(timeout: 15))
    }

    func testLiveRemoteSwitchingAndOverlay() {
        let app = launch(section: "live", extendedBanner: true)
        let channel = app.buttons["channel-test-1"]
        XCTAssertTrue(channel.waitForExistence(timeout: 15))
        openFirstLiveChannel(app)
        let surface = app.buttons["playbackSurface"]
        XCTAssertTrue(surface.waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["playbackOptionsButton"].exists)
        XCTAssertFalse(app.staticTexts["Buffering"].exists)
        XCTAssertFalse(app.staticTexts["Connecting to stream"].exists)
        XCTAssertTrue(app.staticTexts["channelBannerTitle"].waitForExistence(timeout: 15))
        XCUIRemote.shared.press(.down)
        XCTAssertTrue(app.staticTexts["Test Channel Two"].waitForExistence(timeout: 6))
        XCUIRemote.shared.press(.up)
        XCTAssertTrue(app.staticTexts["Test Channel One"].waitForExistence(timeout: 6))
        let playing = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS %@", "playing"), object: surface)
        XCTAssertEqual(XCTWaiter.wait(for: [playing], timeout: 20), .completed, app.debugDescription)
        let summary = app.staticTexts["streamSummary"]
        XCTAssertTrue(summary.waitForExistence(timeout: 10), "The banner never showed the stream information.")
        XCTAssertTrue(summary.label.contains("360p"), summary.label)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["playbackOptionsButton"].waitForExistence(timeout: 5))
        let channels = app.buttons["playbackChannelsButton"]
        let focused = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: channels)
        XCTAssertEqual(XCTWaiter.wait(for: [focused], timeout: 5), .completed, "The player bar did not focus Channels.")
        XCUIRemote.shared.press(.down)
        XCTAssertTrue(app.staticTexts["Test Channel One"].exists)
        XCUIRemote.shared.press(.menu)
        XCUIRemote.shared.press(.down)
        XCTAssertTrue(app.staticTexts["Test Channel Two"].waitForExistence(timeout: 6))
        XCUIRemote.shared.press(.up)
        XCTAssertTrue(app.staticTexts["Test Channel One"].waitForExistence(timeout: 6))
        for _ in 0..<3 {
            XCUIRemote.shared.press(.down)
            XCUIRemote.shared.press(.up)
        }
        XCTAssertTrue(app.staticTexts["Test Channel One"].waitForExistence(timeout: 6))
        XCUIRemote.shared.press(.left)
        XCTAssertTrue(app.staticTexts["Channels"].waitForExistence(timeout: 6))
        XCUIRemote.shared.press(.menu)
        XCUIRemote.shared.press(.down)
        XCTAssertTrue(app.staticTexts["Test Channel Two"].waitForExistence(timeout: 6))
        XCUIRemote.shared.press(.up)
        XCUIRemote.shared.press(.right)
        XCTAssertTrue(app.staticTexts["Programme information unavailable."].waitForExistence(timeout: 6)
            || app.staticTexts["Now Show"].waitForExistence(timeout: 2))
        XCUIRemote.shared.press(.menu)
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(channel.waitForExistence(timeout: 10))
    }

    func testSwitchedChannelKeepsFocusInQuickListAndAfterBack() {
        let app = showcase(section: "live", theme: "Midnight")
        XCTAssertTrue(app.buttons["channel-test-1"].waitForExistence(timeout: 15))
        openFirstLiveChannel(app)
        let surface = app.buttons["playbackSurface"]
        XCTAssertTrue(surface.waitForExistence(timeout: 15))
        // The seventh channel is below the visible part of both lists.
        for _ in 0..<6 {
            XCUIRemote.shared.press(.down)
            Thread.sleep(forTimeInterval: 0.6)
        }
        let focused = NSPredicate(format: "exists == true AND hasFocus == true")
        XCUIRemote.shared.press(.left)
        let quickRow = app.buttons["playback-channel-showcase-7"]
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: focused, object: quickRow)], timeout: 10),
                       .completed, app.debugDescription)
        XCTAssertTrue(quickRow.isSelected)
        XCUIRemote.shared.press(.menu)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: focused, object: surface)], timeout: 10), .completed)
        XCUIRemote.shared.press(.menu)
        let row = app.buttons["channel-showcase-7"]
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: focused, object: row)], timeout: 10),
                       .completed, app.debugDescription)
        // A focused row becomes the selected channel after a short delay. It must stay on this one.
        Thread.sleep(forTimeInterval: 2)
        XCTAssertTrue(row.hasFocus)
        XCUIRemote.shared.press(.up)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: focused, object: app.buttons["channel-showcase-6"])],
                                      timeout: 10), .completed, app.debugDescription)
    }

    func testTerminalPlaybackFailureCanOpenDiagnostics() {
        let app = XCUIApplication()
        app.launchArguments += ["-StreamOneTV.playbackMode", "AVPlayer"]
        app.launchEnvironment["STREAMONE_UI_TESTING_AUTHENTICATED"] = "1"
        app.launchEnvironment["STREAMONE_UI_TESTING_TAB"] = "live"
        app.launchEnvironment["STREAMONE_UI_TESTING_SCOPE"] = UUID().uuidString
        app.launchEnvironment["STREAMONE_UI_TESTING_BAD_PLAYBACK"] = "1"
        app.launch()

        openFirstLiveChannel(app)
        let diagnostics = app.buttons["playbackFailureDiagnosticsButton"]
        XCTAssertTrue(diagnostics.waitForExistence(timeout: 30))
        capture(app, name: "Midnight-PlaybackError")
        focus(diagnostics, with: .right)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.staticTexts["Playback Diagnostics"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["playbackFailure"].exists)
        let history = app.buttons["jumpToPlaybackAttempts"]
        XCTAssertTrue(history.waitForExistence(timeout: 10))
        focus(history, with: .left)
        XCUIRemote.shared.press(.select)
        let lastAttempt = app.descendants(matching: .any)["diagnosticsAttempt-0"].firstMatch
        let visible = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND hittable == true"), object: lastAttempt)
        XCTAssertEqual(XCTWaiter.wait(for: [visible], timeout: 10), .completed, app.debugDescription)
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(diagnostics.waitForExistence(timeout: 5))
        // Play/Pause retries here. It must never leave a black screen without any action.
        XCUIRemote.shared.press(.playPause)
        Thread.sleep(forTimeInterval: 2)
        XCTAssertTrue(diagnostics.waitForExistence(timeout: 40), "The failure screen did not return.")
    }

    func testStreamNitLiveNavigationWithFiftySevenThousandChannels() {
        let app = XCUIApplication()
        app.launchArguments += ["-StreamOneTV.appearance", "midnight"]
        app.launchEnvironment["STREAMONE_UI_TESTING_AUTHENTICATED"] = "1"
        app.launchEnvironment["STREAMONE_UI_TESTING_TAB"] = "live"
        app.launchEnvironment["STREAMONE_UI_TESTING_LARGE_LIBRARY"] = "1"
        app.launchEnvironment["STREAMONE_UI_TESTING_SCOPE"] = UUID().uuidString
        app.launch()

        let all = app.buttons["category-__all__"]
        let generated = app.buttons["channel-generated-2"]
        XCTAssertTrue(generated.waitForExistence(timeout: 20))
        focus(all, with: .down)
        let sport = app.buttons["category-test-sports"]
        focus(sport, with: .down)
        XCUIRemote.shared.press(.select)
        let firstSport = app.buttons["channel-test-2"]
        XCTAssertTrue(firstSport.waitForExistence(timeout: 10))
        let sportsRows = [firstSport] + (3...19).filter { !$0.isMultiple(of: 2) }.map { app.buttons["channel-generated-\($0)"] }
        XCUIRemote.shared.press(.right)
        let focused = NSPredicate { _, _ in sportsRows.contains { $0.exists && $0.hasFocus } }
        let entered = XCTNSPredicateExpectation(predicate: focused, object: app)
        XCTAssertEqual(XCTWaiter.wait(for: [entered], timeout: 6), .completed, app.debugDescription)
        focus(firstSport, with: .up)
        XCTAssertTrue(firstSport.hasFocus)
    }

    func testThemeSelectionPersistsAndNavigationOrder() {
        let app = launch(section: "settings")
        let themes = ["midnight", "warmdusk", "deepocean"].map { app.buttons["settings-option-" + $0] }
        XCTAssertTrue(themes[0].waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["settings-option-streamnit"].exists)
        XCTAssertFalse(app.buttons["settings-option-cinematic"].exists)
        XCTAssertFalse(app.buttons["settings-option-adaptive"].exists)
        focusTheme(at: 0, in: themes)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(themes[0].isSelected)
        let tabs = ["search", "home", "live", "movies", "series", "guide", "settings"].map { app.buttons["navigation-" + $0] }
        XCTAssertTrue(tabs.allSatisfy { $0.exists })
        let positions = tabs.map { $0.frame.midX }
        XCTAssertEqual(positions, positions.sorted())
        focusTheme(at: 2, in: themes)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(themes[2].isSelected)
        app.terminate()
        app.launch()
        XCTAssertTrue(themes[2].waitForExistence(timeout: 15))
        XCTAssertTrue(themes[2].isSelected)
        focusTheme(at: 1, in: themes)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(themes[1].isSelected)
        focusTheme(at: 0, in: themes)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(themes[0].isSelected)
    }

    private func focusTheme(at target: Int, in themes: [XCUIElement]) {
        for _ in 0..<8 {
            if let index = themes.firstIndex(where: { $0.hasFocus }) {
                if index == target { return }
                XCUIRemote.shared.press(index < target ? .right : .left)
            } else {
                XCUIRemote.shared.press(.down)
            }
        }
        XCTFail("Could not focus \(themes[target].identifier)")
    }

    func testNativeSearchFocusAndFilters() {
        let app = showcase(section: "search", theme: "Midnight")
        let field = nativeSearchField(app)
        XCTAssertTrue(field.waitForExistence(timeout: 15))
        focusSearchField(field, in: app)
        XCTAssertTrue(field.hasFocus)
        XCUIRemote.shared.press(.select)
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 10))
        let done = app.buttons["done"]
        XCTAssertTrue(done.waitForExistence(timeout: 10))
        focus(done, with: .down)
        XCUIRemote.shared.press(.select)
        let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: keyboard)
        XCTAssertEqual(XCTWaiter.wait(for: [dismissed], timeout: 10), .completed)
        XCTAssertTrue(resultButton("Fixture Film", in: app).waitForExistence(timeout: 20))
        let movies = app.buttons["globalSearchFilter-Movies"]
        XCTAssertTrue(movies.exists)
        focusSearchFilter(movies, field: field, in: app)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(resultButton("Fixture Film", in: app).waitForExistence(timeout: 10))
        XCTAssertFalse(resultButton("Fixture Series", in: app).exists)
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
        let visible = NSPredicate { [weak self] _, _ in self?.screenContainsFixtureColor() == true }
        let picture = XCTNSPredicateExpectation(predicate: visible, object: app)
        XCTAssertEqual(XCTWaiter.wait(for: [picture], timeout: 6), .completed, "The VLC test pattern never appeared.")

        // Each channel has its own VLC view, so switching must replace the visible one.
        XCUIRemote.shared.press(.down)
        XCTAssertTrue(app.staticTexts["Test Channel Two"].waitForExistence(timeout: 6))
        expectVLCPicture(surface, in: app, after: "Down")
        XCUIRemote.shared.press(.left)
        let first = app.buttons["playback-channel-test-1"]
        XCTAssertTrue(first.waitForExistence(timeout: 6))
        focus(first, with: .up)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.staticTexts["Test Channel One"].waitForExistence(timeout: 6))
        expectVLCPicture(surface, in: app, after: "the channel list")
    }

    private func expectVLCPicture(_ surface: XCUIElement, in app: XCUIApplication, after action: String) {
        // Let the previous engine stop, so its state cannot satisfy the checks.
        Thread.sleep(forTimeInterval: 1)
        let playing = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS %@", "VLC playing"), object: surface)
        XCTAssertEqual(XCTWaiter.wait(for: [playing], timeout: 25), .completed, "VLC never played after \(action).")
        let visible = NSPredicate { [weak self] _, _ in self?.screenContainsFixtureColor() == true }
        let picture = XCTNSPredicateExpectation(predicate: visible, object: app)
        XCTAssertEqual(XCTWaiter.wait(for: [picture], timeout: 6), .completed, "VLC stayed black after \(action).")
    }

    private func screenContainsFixtureColor() -> Bool {
        guard let screen = XCUIScreen.main.screenshot().image.cgImage,
              let center = screen.cropping(to: CGRect(x: CGFloat(screen.width / 4), y: CGFloat(screen.height / 4),
                                                      width: CGFloat(screen.width / 2), height: CGFloat(screen.height / 2))) else {
            return false
        }
        let side = 8
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        return pixels.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: side, height: side,
                                          bitsPerComponent: 8, bytesPerRow: side * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(center, in: CGRect(x: 0, y: 0, width: CGFloat(side), height: CGFloat(side)))
            return stride(from: 0, to: bytes.count, by: 4).contains { index in
                let rgb = [Int(bytes[index]), Int(bytes[index + 1]), Int(bytes[index + 2])]
                return (rgb.max() ?? 0) - (rgb.min() ?? 0) > 35
            }
        }
    }

    func testPremiumScreenshots() {
      for theme in ["Midnight", "WarmDusk", "DeepOcean"] {
        // Every theme uses the same layout, so the longer walkthroughs run once.
        let detailed = theme == "Midnight"
        let home = showcase(section: "home", theme: theme)
        XCTAssertTrue(home.buttons["home-item-movies:movie-1"].firstMatch.waitForExistence(timeout: 15))
        // The same channel also appears below in Favorite Channels.
        let recent = home.buttons.matching(identifier: "home-item-live:test-1").firstMatch
        focus(recent, with: .up)
        XCTAssertTrue(recent.exists && recent.hasFocus)
        capture(home, name: theme + "-Home")
        home.terminate()

        let live = showcase(section: "live", theme: theme)
        let channel = live.buttons["channel-test-1"]
        XCTAssertTrue(channel.waitForExistence(timeout: 15))
        if detailed {
            capture(live, name: theme + "-LiveTVCategoryFocus")
            XCTAssertLessThan(live.buttons["category-__all__"].frame.maxX, channel.frame.minX)
            // Without a preview column, the rows use the rest of the screen.
            XCTAssertGreaterThan(channel.frame.width, live.frame.width * 0.6)
            focus(channel, with: .right)
            XCTAssertTrue(channel.hasFocus)
        }
        capture(live, name: theme + "-LiveTV")
        if detailed {
            XCUIRemote.shared.press(.select)
            XCTAssertTrue(live.staticTexts["channelBannerTitle"].waitForExistence(timeout: 15))
            capture(live, name: theme + "-ChannelBanner")
        } else {
            openFirstLiveChannel(live)
        }
        let surface = live.buttons["playbackSurface"]
        let playing = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS %@", "playing"), object: surface)
        XCTAssertEqual(XCTWaiter.wait(for: [playing], timeout: 20), .completed)
        let hidden = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"),
                                               object: live.buttons["playbackOptionsButton"])
        XCTAssertEqual(XCTWaiter.wait(for: [hidden], timeout: 10), .completed)
        let banner = live.staticTexts["channelBannerTitle"]
        if banner.exists {
            let hidden = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: banner)
            XCTAssertEqual(XCTWaiter.wait(for: [hidden], timeout: 8), .completed)
        }
        capture(live, name: theme + "-FullscreenPlayback")
        if detailed {
            XCUIRemote.shared.press(.left)
            let activeChannel = live.buttons["playback-channel-test-1"]
            XCTAssertTrue(activeChannel.waitForExistence(timeout: 8))
            XCTAssertTrue(activeChannel.isSelected)
            capture(live, name: theme + "-ChannelSidebar")
            XCUIRemote.shared.press(.down)
            let nextChannel = live.buttons["playback-channel-test-2"]
            XCTAssertTrue(nextChannel.hasFocus)
            XCTAssertTrue(activeChannel.isSelected)
            capture(live, name: theme + "-ChannelSidebarFocus")
            XCUIRemote.shared.press(.menu)
            XCTAssertFalse(activeChannel.exists)
            let restored = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: surface)
            XCTAssertEqual(XCTWaiter.wait(for: [restored], timeout: 8), .completed, live.debugDescription)
        }
        XCUIRemote.shared.press(.select)
        let options = live.buttons["playbackOptionsButton"]
        XCTAssertTrue(options.waitForExistence(timeout: 8))
        capture(live, name: theme + "-PlaybackControls")
        if detailed {
            focus(options, with: .right)
            XCUIRemote.shared.press(.select)
            XCTAssertTrue(live.staticTexts["Playback Diagnostics"].waitForExistence(timeout: 10))
            capture(live, name: theme + "-PlaybackDiagnostics")
        }
        live.terminate()

        if detailed {
            let favorites = showcase(section: "live", theme: theme)
            let all = favorites.buttons["category-__all__"]
            let category = favorites.buttons["category-__favorites__"]
            XCTAssertTrue(category.waitForExistence(timeout: 10))
            focus(all, with: .down)
            focus(category, with: .up)
            XCUIRemote.shared.press(.select)
            XCTAssertTrue(category.isSelected)
            XCTAssertTrue(favorites.buttons["channel-test-1"].waitForExistence(timeout: 10))
            capture(favorites, name: theme + "-FavoriteChannels")
            favorites.terminate()
        }

        for (section, title, itemID, detailName) in [
            ("movies", "Movies", "movies-item-movie-1", "MovieDetails"),
            ("series", "Series", "series-item-series-1", "SeriesDetails")
        ] {
            let app = showcase(section: section, theme: theme)
            let recentID = section == "movies" ? "movies-recent-movie-1" : "series-recent-series-1"
            let item = app.buttons[recentID]
            XCTAssertTrue(item.waitForExistence(timeout: 15))
            capture(app, name: theme + "-" + title)
            let category = app.buttons[section == "movies" ? "movies-category-test-films" : "series-category-test-shows"]
            focus(category, with: .down)
            XCUIRemote.shared.press(.select)
            let gridItem = app.buttons[itemID]
            XCTAssertTrue(gridItem.waitForExistence(timeout: 10))
            focus(gridItem, with: .right)
            XCUIRemote.shared.press(.select)
            XCTAssertTrue(app.staticTexts["mediaDetailTitle"].waitForExistence(timeout: 10))
            capture(app, name: theme + "-" + detailName)
            app.terminate()
        }
        let guide = showcase(section: "guide", theme: theme)
        XCTAssertTrue(guide.descendants(matching: .any)["guideSelectedChannel"].firstMatch.waitForExistence(timeout: 15))
        capture(guide, name: theme + "-TVGuide")
        guide.terminate()

        let search = showcase(section: "search", theme: theme)
        let field = nativeSearchField(search)
        XCTAssertTrue(field.waitForExistence(timeout: 15), search.debugDescription)
        XCTAssertTrue(resultButton("Fixture Film", in: search).waitForExistence(timeout: 20))
        capture(search, name: theme + "-SearchResults")
        focusSearchField(field, in: search)
        XCUIRemote.shared.press(.select)
        capture(search, name: theme + "-SearchKeyboard", wholeScreen: true)
        XCUIRemote.shared.press(.menu)
        search.terminate()

        let settings = showcase(section: "settings", theme: theme)
        let option = settings.buttons["settings-option-" + theme.lowercased()]
        XCTAssertTrue(option.waitForExistence(timeout: 15))
        capture(settings, name: theme + "-Settings")
        let themeOptions = ["midnight", "warmdusk", "deepocean"].map { settings.buttons["settings-option-" + $0] }
        if let index = ["Midnight", "WarmDusk", "DeepOcean"].firstIndex(of: theme) {
            focusTheme(at: index, in: themeOptions)
        }
        capture(settings, name: theme + "-ThemeSelection")
        settings.terminate()

        let login = XCUIApplication()
        login.launchArguments += ["-StreamOneTV.appearance", theme.lowercased()]
        login.launchEnvironment["STREAMONE_UI_TESTING_LOGIN"] = "1"
        login.launch()
        XCTAssertTrue(login.textFields["serverURLField"].waitForExistence(timeout: 15))
        capture(login, name: theme + "-Login")
        login.terminate()
      }
    }

    private func showcase(section: String, theme: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-StreamOneTV.appearance", theme.lowercased()]
        app.launchEnvironment["STREAMONE_UI_TESTING_AUTHENTICATED"] = "1"
        app.launchEnvironment["STREAMONE_UI_TESTING_SHOWCASE"] = "1"
        app.launchEnvironment["STREAMONE_UI_TESTING_TAB"] = section
        app.launchEnvironment["STREAMONE_UI_TESTING_SCOPE"] = UUID().uuidString
        app.launch()
        return app
    }

    private func nativeSearchField(_ app: XCUIApplication) -> XCUIElement {
        app.textFields["globalSearchField"]
    }

    private func resultButton(_ title: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
    }

    private func focusSearchField(_ field: XCUIElement, in app: XCUIApplication) {
        let focused = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: field)
        if XCTWaiter.wait(for: [focused], timeout: 3) == .completed { return }
        if app.buttons["globalSearchCategoryFilter"].hasFocus {
            XCUIRemote.shared.press(.up)
        } else if app.buttons["navigation-search"].hasFocus {
            XCUIRemote.shared.press(.down)
        }
        XCTAssertTrue(field.hasFocus, "Search should focus the native text field. \(app.debugDescription)")
    }

    private func focusSearchFilter(_ target: XCUIElement, field: XCUIElement, in app: XCUIApplication) {
        let filters = ["All", "Live TV", "Movies", "Series"].map { app.buttons["globalSearchFilter-" + $0] }
        for _ in 0..<8 {
            if target.hasFocus { return }
            if let index = filters.firstIndex(where: { $0.hasFocus }) {
                XCUIRemote.shared.press(index < 2 ? .right : .left)
            } else if field.hasFocus {
                XCUIRemote.shared.press(.down)
            } else {
                XCUIRemote.shared.press(.up)
            }
        }
        XCTAssertTrue(target.hasFocus, "Search filters should be reachable with the remote. \(app.debugDescription)")
    }

    private func capture(_ app: XCUIApplication, name: String, wholeScreen: Bool = false) {
        Thread.sleep(forTimeInterval: 1)
        let attachment = XCTAttachment(screenshot: wholeScreen ? XCUIScreen.main.screenshot() : app.screenshot())
        attachment.name = "StreamOneTV-" + name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func showPlaybackOptions(_ app: XCUIApplication) {
        let options = app.buttons["playbackOptionsButton"]
        if !options.exists {
            let surface = app.buttons["playbackSurface"]
            XCTAssertTrue(surface.waitForExistence(timeout: 10))
            let focused = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: surface)
            XCTAssertEqual(XCTWaiter.wait(for: [focused], timeout: 8), .completed, app.debugDescription)
            XCUIRemote.shared.press(.select)
        }
        XCTAssertTrue(options.waitForExistence(timeout: 10))
    }

    private func launch(section: String, extendedBanner: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        if extendedBanner { app.launchEnvironment["STREAMONE_UI_TESTING_BANNER"] = "1" }
        app.launchEnvironment["STREAMONE_UI_TESTING_AUTHENTICATED"] = "1"
        app.launchEnvironment["STREAMONE_UI_TESTING_TAB"] = section
        app.launchEnvironment["STREAMONE_UI_TESTING_SCOPE"] = UUID().uuidString
        app.launch()
        return app
    }

    private func focus(_ element: XCUIElement, with direction: XCUIRemote.Button) {
        for _ in 0..<8 {
            if element.exists && element.hasFocus { return }
            XCUIRemote.shared.press(direction)
        }
        XCTAssertTrue(element.exists && element.hasFocus, "Siri Remote focus did not reach \(element).")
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
