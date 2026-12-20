import Network
import XCTest
@testable import StreamOneTV

final class XtreamParsingTests: XCTestCase {
    func testAuthenticationResponseReadsUserAndServerInfo() throws {
        let data = try fixture("auth-active")
        let account = try XtreamAuthenticationParser.parse(data)

        XCTAssertEqual(account.status, "Active")
        XCTAssertNil(account.expirationDate)
        XCTAssertEqual(account.serverInfo?.host, "provider.example")
        XCTAssertEqual(account.serverInfo?.port, "8080")
    }

    func testAuthenticationSupportsTopLevelFormatAndRejectsExpiredAccounts() throws {
        let alternate = Data(#"{"auth":true,"status":"active","exp_date":"0"}"#.utf8)
        XCTAssertNoThrow(try XtreamAuthenticationParser.parse(alternate))

        let expired = Data(#"{"user_info":{"auth":"1","status":"Expired","exp_date":"1"}}"#.utf8)
        XCTAssertThrowsError(try XtreamAuthenticationParser.parse(expired)) { error in
            guard case XtreamAPIError.accountExpired = error else {
                return XCTFail("Expected an expired account error, received \(error)")
            }
        }
    }

    func testLiveCategoriesDecodeStringAndNumericIdentifiersAndOptionalFields() throws {
        let categories = try JSONDecoder().decode([LiveCategory].self, from: fixture("live-categories"))
        XCTAssertEqual(categories.count, 2)
        XCTAssertEqual(categories[0].id, "12")
        XCTAssertEqual(categories[0].name, "News")
        XCTAssertEqual(categories[0].parentID, "0")
        XCTAssertEqual(categories[1].name, "Category 13")
        XCTAssertNil(categories[1].parentID)
    }

    func testLiveChannelsDecodeOptionalFieldsSafely() throws {
        let channels = try JSONDecoder().decode([LiveChannel].self, from: fixture("live-channels"))
        XCTAssertEqual(channels.count, 2)
        XCTAssertEqual(channels[0].id, "42")
        XCTAssertEqual(channels[0].name, "Example News")
        XCTAssertEqual(channels[0].logoURL?.absoluteString, "https://provider.example/logo.png")
        XCTAssertEqual(channels[0].categoryID, "12")
        XCTAssertNil(channels[1].logoURL)
        XCTAssertEqual(channels[1].name, "Channel 43")
    }

    func testXtreamListDecoderHandlesWrappedListsAndSkipsMalformedRows() throws {
        let wrapped = Data(#"{"data":{"streams":[{"stream_id":1,"name":"One"},"invalid row",{"stream_id":2,"name":"Two"}]}}"#.utf8)
        let channels = try XtreamListDecoder.decode(LiveChannel.self, from: wrapped, wrapperKeys: ["streams", "data"])
        XCTAssertEqual(channels.map(\.id), ["1", "2"])
    }

    func testMovieAndSeriesModelsDecodeAlternateFieldsAndMissingOptionals() throws {
        let moviesJSON = Data(#"[{"stream_id":12,"title":"A generated film","cover":"https://provider.example/poster.jpg","category_id":4,"container_extension":"mkv","plot":"A fixture plot","duration_secs":5400,"director":"Fixture director","cast":"Fixture cast"}]"#.utf8)
        let movies = try XtreamListDecoder.decode(VODMovie.self, from: moviesJSON, wrapperKeys: ["streams"])
        XCTAssertEqual(movies.first?.id, "12")
        XCTAssertEqual(movies.first?.name, "A generated film")
        XCTAssertEqual(movies.first?.containerExtension, "mkv")
        XCTAssertNil(movies.first?.streamURL)
        XCTAssertEqual(movies.first?.runtimeDisplay, "1h 30m")
        XCTAssertEqual(movies.first?.director, "Fixture director")
        XCTAssertEqual(movies.first?.cast, "Fixture cast")

        let seriesJSON = Data(#"{"series":[{"series_id":"9","name":"Generated series","cover":"https://provider.example/series.jpg","category_id":"2"}]}"#.utf8)
        let series = try XtreamListDecoder.decode(TVSeries.self, from: seriesJSON, wrapperKeys: ["series"])
        XCTAssertEqual(series.first?.id, "9")
        XCTAssertEqual(series.first?.name, "Generated series")
        XCTAssertEqual(series.first?.categoryID, "2")
    }

    func testSeriesInfoParsesSeasonDictionariesAndFlatEpisodeArrays() throws {
        let dictionaryFormat = Data(#"{"info":{"name":"Generated show","plot":"Fixture"},"seasons":[{"season_number":1,"name":"Season One"}],"episodes":{"1":[{"id":101,"title":"Pilot","season":1,"episode_num":1,"container_extension":"mp4"}]}}"#.utf8)
        let dictionaryInfo = try XtreamSeriesInfoParser.parse(dictionaryFormat)
        XCTAssertEqual(dictionaryInfo.name, "Generated show")
        XCTAssertEqual(dictionaryInfo.seasons.first?.name, "Season One")
        XCTAssertEqual(dictionaryInfo.seasons.first?.episodes.first?.id, "101")

        let flatFormat = Data(#"{"episodes":[{"id":"202","name":"Next","season_number":"2","episode_num":"3"}]}"#.utf8)
        let flatInfo = try XtreamSeriesInfoParser.parse(flatFormat)
        XCTAssertEqual(flatInfo.seasons.first?.number, "2")
        XCTAssertEqual(flatInfo.seasons.first?.episodes.first?.title, "Next")
    }

    func testEPGProgramDecodesEpochAndOptionalTextFields() throws {
        let data = Data(#"[{"id":"fixture-1","title":"Generated programme","start_timestamp":"1760000000","stop_timestamp":"1760003600","description":"Fixture description"}]"#.utf8)
        let programmes = try XtreamListDecoder.decode(EPGProgram.self, from: data, wrapperKeys: ["epg_listings"])
        XCTAssertEqual(programmes.first?.title, "Generated programme")
        XCTAssertEqual(programmes.first?.startDate, Date(timeIntervalSince1970: 1_760_000_000))
        XCTAssertEqual(programmes.first?.summary, "Fixture description")
    }

    func testEPGDecodesBase64AndUsesServerTimeZoneForLocalDates() throws {
        let data = Data(#"{"epg_listings":[{"stream_id":"42","title":"Tm93IFNob3c=","description":"Rml4dHVyZSBkZXNjcmlwdGlvbg==","start":"2026-01-02 12:00:00","end":"2026-01-02 13:00:00"}]}"#.utf8)
        let zone = try XCTUnwrap(TimeZone(secondsFromGMT: 7_200))
        let programmes = try XtreamListDecoder.decode(EPGProgram.self, from: data, wrapperKeys: ["epg_listings"], timeZone: zone)
        let programme = try XCTUnwrap(programmes.first)
        XCTAssertEqual(programme.streamID, "42")
        XCTAssertEqual(programme.title, "Now Show")
        XCTAssertEqual(programme.summary, "Fixture description")
        XCTAssertEqual(programme.startDate, ISO8601DateFormatter().date(from: "2026-01-02T10:00:00Z"))
        XCTAssertEqual(EPGProgram.parseDate("1760000000000", timeZone: nil), Date(timeIntervalSince1970: 1_760_000_000))
        XCTAssertEqual(EPGProgram.decodeText("Plain programme"), "Plain programme")
    }

    @MainActor func testTheAppleTVAcceptsOnlyDevicesWithTheSameLogin() async throws {
        let key = await TVHandoff.key(username: "viewer", password: "secret")
        let same = await TVHandoff.key(username: "viewer", password: "secret")
        let other = await TVHandoff.key(username: "viewer", password: "Secret")
        XCTAssertEqual(key.count, 32)
        XCTAssertEqual(key, same)
        XCTAssertNotEqual(key, other)

        let receiver = TVHandoffReceiver()
        receiver.start(key: key, name: "StreamNit unit test")
        defer { receiver.stop() }
        for _ in 0..<50 where receiver.port == nil { try await Task.sleep(nanoseconds: 100_000_000) }
        let endpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: try XCTUnwrap(receiver.port))
        let film = HandoffRequest(kind: "movies", mediaID: "movies:42", parentID: nil, title: "Film", position: 1_200, duration: 6_000)
        XCTAssertEqual(film.itemID, "42")
        let episode = HandoffRequest(kind: "series", mediaID: "series:9", parentID: "7", title: "Pilot", position: 0, duration: 0)
        XCTAssertEqual(episode.itemID, "7")

        try await TVHandoff.send(film, to: endpoint, key: key)
        for _ in 0..<30 where receiver.request == nil { try await Task.sleep(nanoseconds: 100_000_000) }
        XCTAssertEqual(receiver.request, film)
        XCTAssertEqual(receiver.count, 1)
        do {
            try await TVHandoff.send(episode, to: endpoint, key: other)
            XCTFail("Another login must not be accepted")
        } catch {}
        do {
            try await TVHandoff.send(HandoffRequest(kind: "other", mediaID: "x", parentID: nil, title: "", position: 0, duration: 0), to: endpoint, key: key)
            XCTFail("An unknown kind must not be accepted")
        } catch {}
        XCTAssertEqual(receiver.count, 1)
    }

    func testAnM3ULinkGivesTheLogin() throws {
        let plain = try XCTUnwrap(ProviderLink("http://tv.example.invalid:8080/get.php?username=viewer&password=s3cret&type=m3u_plus&output=ts"))
        XCTAssertEqual(plain.server, "http://tv.example.invalid:8080")
        XCTAssertEqual(plain.username, "viewer")
        XCTAssertEqual(plain.password, "s3cret")
        let message = try XCTUnwrap(ProviderLink("Your list:\n HTTPS://tv.example.invalid/iptv/get.php?password=a%26b+c&username=me%40mail \nEnjoy"))
        XCTAssertEqual(message.server, "https://tv.example.invalid/iptv")
        XCTAssertEqual(message.username, "me@mail")
        XCTAssertEqual(message.password, "a&b+c")
        for text in ["", "viewer", "http://tv.example.invalid:8080", "http://tv.example.invalid/list.m3u",
                     "http://tv.example.invalid/get.php?username=viewer&password=", "ftp://tv.example.invalid/get.php?username=a&password=b"] {
            XCTAssertNil(ProviderLink(text), text)
        }
    }

    func testPageKeepsLargeResultsBoundedAndPreservesPositions() {
        var page = LibraryPage()
        page.reset(Array(0..<100_000))
        XCTAssertEqual(page.currentPositions.count, LibraryPage.size)
        XCTAssertEqual(page.totalCount, 100_000)
        XCTAssertTrue(page.move(to: 100))
        XCTAssertEqual(page.currentPositions.first, 15_000)
        page.reveal(position: 99_999)
        XCTAssertEqual(page.currentPositions.last, 99_999)
        XCTAssertFalse(page.move(to: page.pageCount))
    }

    func testGlobalSearchCombinesContentFiltersAndAccentInsensitiveNames() async throws {
        let service = SearchFixtureService(accountScope: UUID().uuidString)
        let viewModel = await MainActor.run { GlobalSearchViewModel(service: service) }
        await viewModel.load()
        await MainActor.run {
            viewModel.searchText = "cafe"
            viewModel.selectedFilter = .liveTV
        }
        try await Task.sleep(nanoseconds: 400_000_000)

        let results = await MainActor.run { viewModel.visibleResults }
        XCTAssertEqual(results.map(\.title), ["Café Sports"])
        XCTAssertEqual(results.first?.kind, .liveTV)
    }

    func testFavoritesAreStoredInSeparateAccountScopes() {
        let suiteName = "StreamOneTV.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let first = FavoritesStore(accountScope: "first", defaults: defaults)
        let second = FavoritesStore(accountScope: "second", defaults: defaults)
        first.save(["channel-1", "channel-2"])

        XCTAssertEqual(first.load(), ["channel-1", "channel-2"])
        XCTAssertTrue(second.load().isEmpty)
        first.delete()
        XCTAssertTrue(first.load().isEmpty)
    }

    func testPlaybackProgressIsAccountScopedAndCanBeCleared() async {
        let suiteName = "StreamOneTV.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let result = await MainActor.run { () -> (PlaybackProgressRecord?, PlaybackProgressRecord?, PlaybackProgressRecord?) in
            let first = PlaybackProgressStore(accountScope: "first", defaults: defaults)
            let second = PlaybackProgressStore(accountScope: "second", defaults: defaults)
            first.save(mediaID: "movies:42", title: "Fixture film", kind: "movies", position: 48, duration: 120)
            let saved = first.record(for: "movies:42")
            let isolated = second.record(for: "movies:42")
            first.remove(mediaID: "movies:42")
            first.save(mediaID: "series:episode-9", parentID: "series-2", title: "Fixture episode", kind: "series", position: 100, duration: 100)
            first.clear()
            return (saved, isolated, first.record(for: "series:episode-9"))
        }

        XCTAssertEqual(result.0?.position, 48)
        XCTAssertEqual(result.0?.parentID, nil)
        XCTAssertNil(result.1)
        XCTAssertNil(result.2)
    }

    func testPlaybackPreferencesAreAccountScoped() async {
        let suiteName = "StreamOneTV.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let result = await MainActor.run { () -> (PlaybackPreferences, PlaybackPreferences) in
            let first = PlaybackPreferencesStore(accountScope: "first", defaults: defaults)
            let second = PlaybackPreferencesStore(accountScope: "second", defaults: defaults)
            first.save(audioTrackIdentifier: "en|English")
            first.saveSubtitle(trackIdentifier: nil)
            return (first.load(), second.load())
        }

        XCTAssertEqual(result.0.audioTrackIdentifier, "en|English")
        XCTAssertTrue(result.0.subtitlesDisabled)
        XCTAssertNil(result.1.audioTrackIdentifier)
        XCTAssertFalse(result.1.subtitlesDisabled)
    }

    func testAccountDataClearRemovesFavoritesHistorySearchesAndCategoryChoices() async {
        let scope = UUID().uuidString
        let defaults = UserDefaults.standard
        let keys = [
            "StreamOneTV.live.lastCategory.v1.\(scope)",
            "StreamOneTV.movies.lastCategory.v1.\(scope)",
            "StreamOneTV.series.lastCategory.v1.\(scope)",
            "StreamOneTV.recentSearches.v1.\(scope)",
            "StreamOneTV.playbackProgress.v1.\(scope)",
            "StreamOneTV.playbackPreferences.v1.\(scope)",
            "StreamOneTV.favorites.v1.\(scope)",
            "StreamOneTV.movies.favorites.v1.\(scope)",
            "StreamOneTV.series.favorites.v1.\(scope)"
        ]
        defer { keys.forEach { defaults.removeObject(forKey: $0) } }

        await MainActor.run {
            defaults.set("12", forKey: keys[0])
            defaults.set("20", forKey: keys[1])
            defaults.set("30", forKey: keys[2])
            defaults.set(["fixture search"], forKey: keys[3])
            FavoritesStore(accountScope: scope).save(["live-1"])
            FavoritesStore(accountScope: scope, namespace: "movies").save(["movie-1"])
            FavoritesStore(accountScope: scope, namespace: "series").save(["series-1"])
            PlaybackProgressStore(accountScope: scope).save(mediaID: "live:live-1", title: "Fixture channel", kind: "live", position: 0, duration: 0)
            PlaybackPreferencesStore(accountScope: scope).save(audioTrackIdentifier: "en|English")

            let viewModel = LiveTVViewModel(service: SearchFixtureService(accountScope: scope))
            XCTAssertEqual(viewModel.selectedCategoryID, "12")
            XCTAssertEqual(viewModel.recentlyWatchedChannelIDs, ["live-1"])
            viewModel.clearSavedLocalData()
            XCTAssertTrue(keys.allSatisfy { defaults.object(forKey: $0) == nil })
            XCTAssertTrue(viewModel.favoriteIDs.isEmpty)
            XCTAssertTrue(viewModel.recentlyWatchedChannelIDs.isEmpty)
        }
    }

    @MainActor func testNextAndPreviousChannelFollowTheListPlaybackStartedFrom() async throws {
        let scope = "neighbours-\(UUID().uuidString)"
        defer {
            PlaybackProgressStore(accountScope: scope).clear()
            UserDefaults.standard.removeObject(forKey: "StreamOneTV.live.lastCategory.v1.\(scope)")
            UserDefaults.standard.removeObject(forKey: "StreamOneTV.favorites.v1.\(scope)")
        }
        let viewModel = LiveTVViewModel(service: SearchFixtureService(accountScope: scope, channelCount: 400))
        await viewModel.load()
        viewModel.selectAll()
        func channel(_ number: Int) throws -> LiveChannel { try XCTUnwrap(viewModel.channel(id: "fixture-\(number)")) }
        let queue = try XCTUnwrap(viewModel.channelQueue(with: channel(150)))
        // Both ends have nothing beyond them, and the end of a loaded part is not the end of the list.
        XCTAssertEqual(viewModel.neighbour(of: try channel(150), by: 1, in: queue)?.id, "fixture-151")
        XCTAssertEqual(viewModel.neighbour(of: try channel(150), by: -1, in: queue)?.id, "fixture-149")
        XCTAssertNil(viewModel.neighbour(of: try channel(1), by: -1, in: queue))
        XCTAssertNil(viewModel.neighbour(of: try channel(400), by: 1, in: queue))
        XCTAssertEqual(viewModel.visibleChannels.count, 150)
        viewModel.showIfNext(try channel(151))
        XCTAssertEqual(viewModel.visibleChannels.count, 300)

        // Looking at another list while a channel plays keeps the order it was opened from.
        viewModel.toggleFavorite(try channel(10))
        viewModel.toggleFavorite(try channel(20))
        viewModel.selectFavorites()
        XCTAssertNil(viewModel.channelQueue(with: try channel(150)))
        XCTAssertEqual(viewModel.neighbour(of: try channel(150), by: 1, in: queue)?.id, "fixture-151")
        let favorites = try XCTUnwrap(viewModel.channelQueue(with: channel(10)))
        XCTAssertEqual(viewModel.neighbour(of: try channel(10), by: 1, in: favorites)?.id, "fixture-20")
        XCTAssertNil(viewModel.neighbour(of: try channel(20), by: 1, in: favorites))
    }

    @MainActor func testSwitchedChannelStaysSelectedAfterPlayback() async {
        let scope = "switched-channel-\(UUID().uuidString)"
        let store = PlaybackProgressStore(accountScope: scope)
        defer {
            store.clear()
            UserDefaults.standard.removeObject(forKey: "StreamOneTV.live.lastCategory.v1.\(scope)")
        }
        let viewModel = LiveTVViewModel(service: SearchFixtureService(accountScope: scope, channelCount: 400))
        await viewModel.load()
        viewModel.beginPlayback()
        // The second page is not loaded yet when the viewer switches to it.
        viewModel.selectPlayingChannel(id: "fixture-152")
        viewModel.endPlayback()
        XCTAssertEqual(viewModel.selectedChannel?.id, "fixture-152")
        XCTAssertEqual(viewModel.visibleChannels.count, 300)
        XCTAssertEqual(viewModel.visibleChannels.first?.id, "fixture-1")

        for id in ["fixture-1", "fixture-2", "fixture-3"] {
            store.save(mediaID: "live:" + id, title: id, kind: "live", position: 0, duration: 0)
        }
        viewModel.refreshRecentlyWatched()
        viewModel.selectRecentlyWatched()
        let order = viewModel.visibleChannels.map(\.id)
        XCTAssertEqual(Set(order), ["fixture-1", "fixture-2", "fixture-3"])
        viewModel.beginPlayback()
        viewModel.selectPlayingChannel(id: order[2])
        store.save(mediaID: "live:" + order[2], title: order[2], kind: "live", position: 0, duration: 0)
        viewModel.refreshRecentlyWatched()
        XCTAssertEqual(viewModel.visibleChannels.map(\.id), order)
        viewModel.endPlayback()
        viewModel.refreshRecentlyWatched()
        XCTAssertEqual(viewModel.selectedChannel?.id, order[2])
    }

    func testChannelIndexFiltersCategoriesFavoritesAndAccentInsensitiveSearch() {
        let channels = [
            LiveChannel(id: "one", name: "Café Sports", categoryID: "sports"),
            LiveChannel(id: "two", name: "World News", categoryID: "news"),
            LiveChannel(id: "three", name: "Sports Extra", categoryID: "sports")
        ]
        let index = LiveChannelIndex(channels: channels)

        XCTAssertEqual(index.matching(categoryID: "sports", favoriteIDs: nil).map(\.id), ["one", "three"])
        XCTAssertEqual(index.matching(categoryID: nil, favoriteIDs: ["two"], query: "WORLD").map(\.id), ["two"])
        XCTAssertEqual(index.matching(categoryID: nil, favoriteIDs: nil, query: "cafe").map(\.id), ["one"])
        XCTAssertTrue(index.matching(categoryID: "missing", favoriteIDs: nil).isEmpty)
    }

    func testServerURLNormalizationAvoidsDuplicatedPlayerPath() throws {
        let server = try XtreamServerURL("HTTP://provider.example//portal/player_api.php/")
        XCTAssertEqual(server.baseURL.absoluteString, "http://provider.example/portal")
        XCTAssertEqual(server.playerAPIURL.absoluteString, "http://provider.example/portal/player_api.php")
        XCTAssertTrue(server.usesInsecureHTTP)

        let requestURL = try server.requestURL(username: "user name", password: "p&ss", action: "get_live_streams")
        let query = URLComponents(url: requestURL, resolvingAgainstBaseURL: false)?.queryItems
        XCTAssertEqual(query?.first(where: { $0.name == "username" })?.value, "user name")
        XCTAssertEqual(query?.first(where: { $0.name == "password" })?.value, "p&ss")
    }

    func testServerURLRejectsEmbeddedCredentialsAndQuery() {
        var embeddedCredentials = URLComponents()
        embeddedCredentials.scheme = "https"
        embeddedCredentials.user = "fixture-user"
        embeddedCredentials.password = "fixture-password"
        embeddedCredentials.host = "provider.example"
        XCTAssertThrowsError(try XtreamServerURL(embeddedCredentials.string ?? ""))
        XCTAssertThrowsError(try XtreamServerURL("https://provider.example?token=secret"))
    }

    func testProviderRequestErrorsDoNotExposeCredentialBearingURLs() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FailingRequestURLProtocol.self]
        let session = URLSession(configuration: configuration)
        let service = try XtreamAPIService(
            serverURL: "https://provider.example/portal",
            credentials: ProviderCredentials(serverURL: "https://provider.example/portal", username: "fixture-user", password: "fixture-password"),
            session: session
        )

        do {
            _ = try await service.fetchLiveStreams(categoryID: nil)
            XCTFail("The mock provider request should fail.")
        } catch {
            XCTAssertEqual(error.localizedDescription, XtreamAPIError.connectionFailed.localizedDescription)
            XCTAssertFalse(error.localizedDescription.contains("fixture-user"))
            XCTAssertFalse(error.localizedDescription.contains("fixture-password"))
        }
    }

    func testLoginValidationReportsMissingFieldsWithoutNetworkAccess() async {
        let viewModel = await MainActor.run {
            LoginViewModel(credentialStore: EmptyCredentialStore()) { _, _ in
                XCTFail("Authentication must not run when required fields are empty.")
            }
        }

        await viewModel.connect()
        let errors = await viewModel.fieldErrors
        XCTAssertEqual(errors["server"], "Enter your provider server address.")
        XCTAssertEqual(errors["username"], "Enter your username.")
        XCTAssertEqual(errors["password"], "Enter your password.")
    }

    private func fixture(_ name: String) throws -> Data {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: name, withExtension: "json"))
        return try Data(contentsOf: url)
    }
}

private struct EmptyCredentialStore: CredentialStoring {
    func load() throws -> ProviderCredentials? { nil }
    func save(_ credentials: ProviderCredentials) throws { }
    func delete() throws { }
}

private struct SearchFixtureService: XtreamServicing {
    let accountScope: String
    var channelCount = 1

    func authenticate() async throws -> XtreamAccount {
        XtreamAccount(status: "active", expirationDate: nil, serverInfo: nil)
    }

    func fetchLiveCategories() async throws -> [LiveCategory] {
        [LiveCategory(id: "12", name: "Sports")]
    }

    func fetchLiveStreams(categoryID: String?) async throws -> [LiveChannel] {
        (1...channelCount).map { LiveChannel(id: "fixture-\($0)", name: "Café Sports", categoryID: "12") }
    }
}

private final class FailingRequestURLProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let requestAddress = request.url?.absoluteString ?? "provider request"
        let error = NSError(
            domain: "StreamOneTV.fixture",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: "Fixture network failure for \(requestAddress)"]
        )
        client?.urlProtocol(self, didFailWithError: error)
    }

    override func stopLoading() { }
}
