import XCTest
@testable import StreamOneTV

private final class MemoryCredentials: CredentialStoring {
    var credentials: ProviderCredentials?
    init(_ server: String) {
        credentials = ProviderCredentials(serverURL: server, username: "fixture-user", password: "fixture-password")
    }
    func load() throws -> ProviderCredentials? { credentials }
    func save(_ credentials: ProviderCredentials) throws { self.credentials = credentials }
    func delete() throws { credentials = nil }
}

private struct SessionFixture: XtreamServicing {
    let accountScope = "premium-session-test"
    func authenticate() async throws -> XtreamAccount {
        XtreamAccount(status: "active", expirationDate: nil, serverInfo: nil)
    }
    func fetchLiveCategories() async throws -> [LiveCategory] { [] }
    func fetchLiveStreams(categoryID: String?) async throws -> [LiveChannel] { [] }
}

final class PremiumUITests: XCTestCase {
    func testThemesDefaultsAndPersistence() throws {
        let suite = "StreamOneTV.test." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(StreamAppearance.allCases.map(\.title), ["Midnight", "Warm Dusk", "Deep Ocean"])
        XCTAssertEqual(StreamAppearance.storageKey, "StreamOneTV.appearance")
        XCTAssertEqual(StreamAppearance.resolve(defaults.string(forKey: StreamAppearance.storageKey)), .midnight)
        defaults.set(StreamAppearance.deepOcean.rawValue, forKey: StreamAppearance.storageKey)
        let reopened = try XCTUnwrap(UserDefaults(suiteName: suite))
        XCTAssertEqual(StreamAppearance.resolve(reopened.string(forKey: StreamAppearance.storageKey)), .deepOcean)
        for removed in ["streamnit", "cinematic", "adaptive", "unknown"] {
            XCTAssertEqual(StreamAppearance.resolve(removed), .midnight, removed)
        }
        let palettes = StreamAppearance.allCases.map { StreamPalette.make($0) }
        XCTAssertNotEqual(palettes[0], palettes[1])
        XCTAssertNotEqual(palettes[1], palettes[2])
        XCTAssertNotEqual(palettes[0], palettes[2])
    }

    func testNavigationOrderAndPlaybackPresentation() {
        XCTAssertEqual(HomeSection.allCases.map(\.title), ["Home", "Live TV", "Movies", "Series", "Guide", "Search", "Settings"])
        XCTAssertEqual(HomeSection.streamNitNavigationOrder, [.search, .home, .live, .movies, .series, .guide, .settings])
        XCTAssertTrue(PlaybackInteraction.fullscreen.allowsChannelSwitch)
        XCTAssertTrue(PlaybackInteraction.banner.allowsChannelSwitch)
        for mode in [PlaybackInteraction.controls, .channels, .programme, .audio, .subtitles, .diagnostics] {
            XCTAssertFalse(mode.allowsChannelSwitch)
        }
        for state in [PlaybackState.idle, .preparing, .buffering, .playing, .paused] {
            XCTAssertFalse(PlaybackPresentation.showsMessage(for: state))
        }
        XCTAssertTrue(PlaybackPresentation.showsMessage(for: .failed("Fixture failure")))
        XCTAssertTrue(PlaybackPresentation.showsMessage(for: .finished))
        XCTAssertTrue(PlaybackBufferingPolicy.shouldReport(hasAdvanced: false, secondsSinceAdvance: 0))
        XCTAssertFalse(PlaybackBufferingPolicy.shouldReport(hasAdvanced: true, secondsSinceAdvance: 0.5))
        XCTAssertTrue(PlaybackBufferingPolicy.shouldReport(hasAdvanced: true, secondsSinceAdvance: 2))
    }

    func testStreamNitChannelLabelsPreserveProviderNamesAndIDs() {
        for name in ["AL: News", "AL|News", " GB| News "] {
            let channel = LiveChannel(id: "original", name: name, logoURL: nil, categoryID: "news", streamURL: nil)
            XCTAssertEqual(StreamNitStyle.displayName(channel.name), "News")
            XCTAssertEqual(channel.name, name)
            XCTAssertEqual(channel.id, "original")
        }
        XCTAssertTrue(StreamNitStyle.isSeparator("  ###### GROUP ######  "))
        XCTAssertFalse(StreamNitStyle.isSeparator("Studio ######"))
        XCTAssertEqual(StreamNitStyle.displayName("TV Guide: Live"), "TV Guide: Live")
    }

    func testLiveAddedDateAcceptsNumbersAndIgnoresMalformedValues() throws {
        let decoder = JSONDecoder()
        let channel = try decoder.decode(LiveChannel.self, from: Data(#"{"stream_id":1,"name":"Fixture","added":1700000000}"#.utf8))
        XCTAssertEqual(channel.addedAt, Date(timeIntervalSince1970: 1_700_000_000))
        let malformed = try decoder.decode(LiveChannel.self, from: Data(#"{"stream_id":2,"added":"invalid"}"#.utf8))
        XCTAssertNil(malformed.addedAt)
    }

    @MainActor
    func testSavedLoginRestoresWithoutInteraction() async {
        let store = MemoryCredentials("https://provider.example")
        let session = AppSessionViewModel(credentialStore: store) { _ in
            (SessionFixture(), XtreamAccount(status: "active", expirationDate: nil, serverInfo: nil))
        }
        await session.restoreSession()
        XCTAssertEqual(session.restoration, .ready)
        XCTAssertNotNil(session.service)
        XCTAssertNotNil(session.liveViewModel)
        XCTAssertNotNil(store.credentials)
    }

    @MainActor
    func testTemporaryFailureRetainsLoginAndCanRetry() async {
        let store = MemoryCredentials("https://provider.example")
        var available = false
        let session = AppSessionViewModel(credentialStore: store) { _ in
            guard available else { throw XtreamAPIError.connectionFailed }
            return (SessionFixture(), XtreamAccount(status: "active", expirationDate: nil, serverInfo: nil))
        }
        await session.restoreSession()
        XCTAssertEqual(session.restoration, .offline)
        XCTAssertNotNil(store.credentials)
        available = true
        await session.restoreSession()
        XCTAssertNotNil(session.service)
        XCTAssertNotNil(store.credentials)
    }

    @MainActor
    func testRejectedLoginRequiresUserAction() async {
        let store = MemoryCredentials("https://provider.example")
        let session = AppSessionViewModel(credentialStore: store) { _ in throw XtreamAPIError.authenticationRejected }
        await session.restoreSession()
        XCTAssertEqual(session.restoration, .ready)
        XCTAssertNil(session.service)
        XCTAssertNotNil(session.loginNotice)
    }

    @MainActor
    func testSavedHTTPLoginRestoresAutomatically() async {
        let store = MemoryCredentials("http://provider.example/portal/")
        var calls = 0
        let authenticate: ProviderAuthenticator = { _ in
            calls += 1
            return (SessionFixture(), XtreamAccount(status: "active", expirationDate: nil, serverInfo: nil))
        }
        let first = AppSessionViewModel(credentialStore: store, authenticate: authenticate)
        await first.restoreSession()
        XCTAssertEqual(first.restoration, .ready)
        XCTAssertNotNil(first.service)
        XCTAssertEqual(calls, 1)
        let next = AppSessionViewModel(credentialStore: store, authenticate: authenticate)
        await next.restoreSession()
        XCTAssertEqual(calls, 2)
        XCTAssertNotNil(next.service)
    }

    @MainActor
    func testManualHTTPLoginAuthenticatesAndCanBeRemembered() async {
        let store = MemoryCredentials("http://provider.example/portal")
        var received: ProviderCredentials?
        var connected = false
        let model = LoginViewModel(credentialStore: store, authenticate: { credentials in
            received = credentials
            return (SessionFixture(), XtreamAccount(status: "active", expirationDate: nil, serverInfo: nil))
        }) { _, _ in connected = true }
        await model.connect()
        XCTAssertTrue(connected)
        XCTAssertEqual(received?.serverURL, "http://provider.example/portal")
        XCTAssertEqual(store.credentials?.serverURL, received?.serverURL)
        XCTAssertNil(model.errorMessage)
    }

    func testStartupChoicesAndFallback() throws {
        let suite = "StreamOneTV.test." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(HomeSection.startup(defaults: defaults), .home)
        defaults.set(StartupSection.live.rawValue, forKey: ConnectionPreferences.startupKey)
        XCTAssertEqual(HomeSection.startup(defaults: defaults), .live)
        defaults.set(StartupSection.last.rawValue, forKey: ConnectionPreferences.startupKey)
        defaults.set(HomeSection.series.rawValue, forKey: ConnectionPreferences.lastSectionKey)
        XCTAssertEqual(HomeSection.startup(defaults: defaults), .series)
        defaults.set("unknown", forKey: ConnectionPreferences.lastSectionKey)
        XCTAssertEqual(HomeSection.startup(defaults: defaults), .home)
    }

    func testRemoteNavigationSkipsUnavailableAndRespectsBounds() {
        let available: (Int) -> Bool = { [0, 3, 4].contains($0) }
        XCTAssertEqual(RemoteChannelNavigation.nextIndex(from: 0, step: 1, count: 5, available: available), 3)
        XCTAssertEqual(RemoteChannelNavigation.nextIndex(from: 4, step: -1, count: 5, available: available), 3)
        XCTAssertEqual(RemoteChannelNavigation.nextIndex(from: 3, step: -1, count: 5, available: available), 0)
        XCTAssertNil(RemoteChannelNavigation.nextIndex(from: 0, step: -1, count: 5, available: available))
        XCTAssertNil(RemoteChannelNavigation.nextIndex(from: 4, step: 1, count: 5, available: available))
        XCTAssertNil(RemoteChannelNavigation.nextIndex(from: 0, step: 0, count: 5, available: available))
    }

    @MainActor
    func testViewingDataRemainsAccountScoped() throws {
        let suite = "StreamOneTV.test." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let favorites = FavoritesStore(accountScope: "one", namespace: "live", defaults: defaults)
        favorites.save(["channel"])
        let history = PlaybackProgressStore(accountScope: "one", defaults: defaults)
        history.save(mediaID: "live:channel", title: "Fixture", kind: "live", position: 0, duration: 0)
        XCTAssertEqual(favorites.load(), ["channel"])
        XCTAssertEqual(history.records().first?.mediaID, "live:channel")
        XCTAssertTrue(FavoritesStore(accountScope: "two", defaults: defaults).load().isEmpty)
        XCTAssertTrue(PlaybackProgressStore(accountScope: "two", defaults: defaults).records().isEmpty)
    }
}
