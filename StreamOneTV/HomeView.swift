import SwiftUI

struct HomeView: View {
    @StateObject private var session = AppSessionViewModel()
    @Environment(\.scenePhase) private var scenePhase
    @State private var selectedSection = HomeSection.live

    var body: some View {
        Group {
            if let service = session.service, let account = session.account, let liveViewModel = session.liveViewModel,
               let playlistManager = session.playlistManager {
                TabView(selection: $selectedSection) {
                    LiveTVView(viewModel: liveViewModel, account: account, playlistManager: playlistManager, onDisconnect: session.disconnect)
                        .tabItem { Label("Live TV", systemImage: "tv") }
                        .tag(HomeSection.live)
                    MediaLibraryView(kind: .movies, service: service)
                        .tabItem { Label("Movies", systemImage: "film") }
                        .tag(HomeSection.movies)
                    MediaLibraryView(kind: .series, service: service)
                        .tabItem { Label("Series", systemImage: "rectangle.stack") }
                        .tag(HomeSection.series)
                    EPGGuideView(viewModel: liveViewModel)
                        .tabItem { Label("Guide", systemImage: "list.bullet.rectangle") }
                        .tag(HomeSection.guide)
                    GlobalSearchView(service: service)
                        .tabItem { Label("Search", systemImage: "magnifyingglass") }
                        .tag(HomeSection.search)
                }
            } else {
                LoginView(
                    viewModel: LoginViewModel(credentialStore: session.credentialStore) { service, account in
                        session.beginSession(service: service, account: account)
                    },
                    notice: session.loginNotice
                )
            }
        }
        .onAppear(perform: configureUITestSession)
        .onChange(of: scenePhase) { phase in
            session.playlistManager?.setActive(phase == .active)
        }
        .onReceive(session.$playlistManager) { manager in
            manager?.setActive(scenePhase == .active)
        }
        .onReceive(NotificationCenter.default.publisher(for: .streamOnePlaylistPlaybackEnded)) { _ in
            session.playlistManager?.playbackEnded()
        }
    }

    private func configureUITestSession() {
        #if STREAMONE_UI_TESTING
        guard ProcessInfo.processInfo.environment["STREAMONE_UI_TESTING_AUTHENTICATED"] == "1", session.service == nil else { return }
        if let raw = ProcessInfo.processInfo.environment["STREAMONE_UI_TESTING_TAB"],
           let section = HomeSection(rawValue: raw) {
            selectedSection = section
        }
        session.beginSession(
            service: UITestXtreamService(),
            account: XtreamAccount(status: "active", expirationDate: nil, serverInfo: nil)
        )
        if ProcessInfo.processInfo.environment["STREAMONE_UI_TESTING_PLAYLIST_SYNC"] == "1",
           let manager = session.playlistManager {
            Task {
                let address = "https://127.0.0.1:18766"
                await manager.probe(address)
                await manager.requestPairing(address)
                // Report only fixed, sanitized status messages from the fixture.
                var previous = ""
                for _ in 0..<100 {
                    if manager.status != previous {
                        previous = manager.status
                        print("Playlist fixture status: \(previous)")
                    }
                    try? await Task.sleep(nanoseconds: 500_000_000)
                }
            }
        }
        #endif
    }
}

private enum HomeSection: String, Hashable {
    case live, movies, series, guide, search
}

#if STREAMONE_UI_TESTING
private struct UITestXtreamService: XtreamServicing {
    var accountScope: String {
        ProcessInfo.processInfo.environment["STREAMONE_UI_TESTING_PLAYLIST_SYNC"] == "1"
            ? "ui-playlist-sync-fixture" : "ui-playback-fixture"
    }
    func authenticate() async throws -> XtreamAccount {
        XtreamAccount(status: "active", expirationDate: nil, serverInfo: nil)
    }

    func fetchLiveCategories() async throws -> [LiveCategory] {
        [LiveCategory(id: "test-news", name: "News"), LiveCategory(id: "test-sports", name: "Sports")]
    }

    func fetchLiveStreams(categoryID: String?) async throws -> [LiveChannel] {
        [
            LiveChannel(id: "test-1", name: "Test Channel One", categoryID: "test-news", streamURL: fixtureURL),
            LiveChannel(id: "test-2", name: "Test Channel Two", categoryID: "test-sports", streamURL: fixtureURL)
        ]
    }

    private var fixtureURL: URL { URL(string: "http://127.0.0.1:18769/fixture.m3u8")! }

    func fetchVODCategories() async throws -> [LiveCategory] {
        [LiveCategory(id: "test-films", name: "Films")]
    }

    func fetchVODMovies(categoryID: String?) async throws -> [VODMovie] {
        [try JSONDecoder().decode(VODMovie.self, from: Data(#"{"stream_id":"movie-1","name":"Fixture Film","category_id":"test-films","stream_url":"http://127.0.0.1:18769/fixture.mp4"}"#.utf8))]
    }

    func fetchVODDetails(movieID: String) async throws -> VODMovie {
        let movies = try await fetchVODMovies(categoryID: nil)
        return movies[0]
    }

    func fetchSeriesCategories() async throws -> [LiveCategory] {
        [LiveCategory(id: "test-shows", name: "Shows")]
    }

    func fetchSeries(categoryID: String?) async throws -> [TVSeries] {
        [try JSONDecoder().decode(TVSeries.self, from: Data(#"{"series_id":"series-1","name":"Fixture Series","category_id":"test-shows"}"#.utf8))]
    }

    func fetchSeriesDetails(seriesID: String) async throws -> SeriesDetails {
        try XtreamSeriesInfoParser.parse(Data(#"{"info":{"name":"Fixture Series"},"episodes":{"1":[{"id":"ep-1","title":"Pilot","episode_num":1,"stream_url":"http://127.0.0.1:18769/fixture.mp4"}],"2":[{"id":"ep-2","title":"Return","episode_num":1,"stream_url":"http://127.0.0.1:18769/fixture.mp4"}]}}"#.utf8))
    }

    func fetchShortEPG(streamID: String, limit: Int) async throws -> [EPGProgram] {
        let now = Int(Date().timeIntervalSince1970)
        let json = "[{\"stream_id\":\"\(streamID)\",\"title\":\"Tm93IFNob3c=\",\"start_timestamp\":\"\(now - 60)\",\"stop_timestamp\":\"\(now + 3600)\"}]"
        return try XtreamListDecoder.decode(EPGProgram.self, from: Data(json.utf8), wrapperKeys: ["epg_listings"])
    }
}
#endif
