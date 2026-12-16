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
    func testHTTPAcknowledgementIsExplicitAndScopedToServer() async throws {
        let suite = "StreamOneTV.test." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = MemoryCredentials("http://provider.example/portal/")
        var calls = 0
        let authenticate: ProviderAuthenticator = { _ in
            calls += 1
            return (SessionFixture(), XtreamAccount(status: "active", expirationDate: nil, serverInfo: nil))
        }
        let first = AppSessionViewModel(credentialStore: store, defaults: defaults, authenticate: authenticate)
        await first.restoreSession()
        XCTAssertEqual(first.restoration, .httpConsent)
        XCTAssertEqual(calls, 0)
        await first.confirmSavedHTTP()
        XCTAssertEqual(calls, 1)
        let next = AppSessionViewModel(credentialStore: store, defaults: defaults, authenticate: authenticate)
        await next.restoreSession()
        XCTAssertEqual(calls, 2)
        XCTAssertNotNil(next.service)
        XCTAssertTrue(ConnectionPreferences.acknowledged(try XtreamServerURL("http://provider.example/portal/player_api.php"), defaults: defaults))
        XCTAssertFalse(ConnectionPreferences.acknowledged(try XtreamServerURL("http://other.example/portal"), defaults: defaults))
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
