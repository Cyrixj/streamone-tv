import SwiftUI

enum HomeSection: String, CaseIterable, Identifiable {
    case home, live, movies, series, guide, search, settings
    var id: String { rawValue }
    static let streamNitNavigationOrder: [Self] = [.search, .home, .live, .movies, .series, .guide, .settings]
    var title: String {
        switch self {
        case .home: return "Home"
        case .live: return "Live TV"
        case .movies: return "Movies"
        case .series: return "Series"
        case .guide: return "Guide"
        case .search: return "Search"
        case .settings: return "Settings"
        }
    }

    static func startup(defaults: UserDefaults = .standard) -> HomeSection {
        let choice = StartupSection(rawValue: defaults.string(forKey: ConnectionPreferences.startupKey) ?? "") ?? .home
        switch choice {
        case .home: return .home
        case .live: return .live
        case .last:
            return HomeSection(rawValue: defaults.string(forKey: ConnectionPreferences.lastSectionKey) ?? "") ?? .home
        }
    }
}

struct HomeView: View {
    @AppStorage(StreamAppearance.storageKey) private var appearance = StreamAppearance.defaultValue
    @FocusState private var focusedNavigation: HomeSection?
    @StateObject private var themeArtwork = StreamThemeArtwork()
    private var palette: StreamPalette { .make(.resolve(appearance), tint: themeArtwork.tint) }
    private var loginNotice: String? {
        #if STREAMONE_UI_TESTING
        if ProcessInfo.processInfo.environment["STREAMONE_UI_TESTING_LOGIN"] == "1" { return nil }
        #endif
        return session.loginNotice
    }
    @StateObject private var session = AppSessionViewModel()
    @Environment(\.scenePhase) private var scenePhase
    @State private var selectedSection: HomeSection = .home
    @State private var initialMediaID: String?
    @State private var initialResumeID: String?
    @State private var startupSelected = false

    var body: some View {
        ZStack {
            StreamBackdrop()
            if let service = session.service, let account = session.account, let live = session.liveViewModel,
               let playlist = session.playlistManager {
                VStack(spacing: 0) {
                    navigation
                    sectionContent(service: service, account: account, live: live, playlist: playlist)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                switch session.restoration {
                case .pending, .restoring:
                    VStack(spacing: 16) {
                        StreamNitLogo().padding(.bottom, 24)
                        ProgressView()
                        Text("Restoring your session…").foregroundStyle(StreamDesign.muted)
                    }
                case .httpConsent:
                    VStack(spacing: 22) {
                        Image(systemName: "exclamationmark.shield").font(.largeTitle).foregroundStyle(.orange)
                        Text("Unencrypted provider connection").font(.title2.weight(.bold))
                        Text("This saved provider uses HTTP. Your login and stream traffic can be seen on the network. Confirm once to reconnect automatically.")
                            .font(.callout).foregroundStyle(StreamDesign.muted).multilineTextAlignment(.center)
                        Button("Allow HTTP and reconnect") { Task { await session.confirmSavedHTTP() } }
                            .buttonStyle(StreamFocusStyle())
                        Button("Change account") { session.useManualLogin() }.buttonStyle(StreamFocusStyle())
                    }.frame(maxWidth: 760)
                case .offline:
                    VStack(spacing: 22) {
                        Image(systemName: "wifi.exclamationmark").font(.largeTitle)
                        Text("Provider unavailable").font(.title2.weight(.bold))
                        Text(session.loginNotice ?? "Check your network and try again.")
                            .foregroundStyle(StreamDesign.muted).multilineTextAlignment(.center)
                        Button("Retry connection") { Task { await session.restoreSession() } }.buttonStyle(StreamFocusStyle())
                        Button("Change account") { session.useManualLogin() }.buttonStyle(StreamFocusStyle())
                    }.frame(maxWidth: 760)
                case .ready:
                    LoginView(viewModel: LoginViewModel(credentialStore: session.credentialStore) { service, account in
                        session.beginSession(service: service, account: account)
                    }, notice: loginNotice)
                }
            }
        }
        .ignoresSafeArea(edges: palette.isStreamNit ? .all : [])
        .font(palette.isStreamNit ? StreamNitStyle.font(28) : .body)
        .environment(\.streamPalette, palette)
        .environmentObject(themeArtwork)
        .preferredColorScheme(.dark)
        .tint(palette.accent)
        .onAppear(perform: configureUITestSession)
        .task {
            #if STREAMONE_UI_TESTING
            if ProcessInfo.processInfo.environment["STREAMONE_UI_TESTING_LOGIN"] == "1" {
                session.useManualLogin()
                return
            }
            if ProcessInfo.processInfo.environment["STREAMONE_UI_TESTING_AUTHENTICATED"] == "1" { return }
            #endif
            await session.restoreSession()
        }
        .onChange(of: session.service != nil) { connected in
            if connected && !startupSelected { selectStartup() }
            if !connected {
                startupSelected = false
                initialMediaID = nil
                initialResumeID = nil
            }
        }
        .onChange(of: selectedSection) { section in
            themeArtwork.clear()
            UserDefaults.standard.set(section.rawValue, forKey: ConnectionPreferences.lastSectionKey)
        }
        .onChange(of: appearance) { value in
            if StreamAppearance.resolve(value) != .adaptive { themeArtwork.clear() }
        }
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

    @ViewBuilder private var navigation: some View {
        if palette.isStreamNit {
            streamNitNavigation
        } else {
            glassNavigation
        }
    }

    private var streamNitNavigation: some View {
        ZStack(alignment: .leading) {
            StreamNitLogo().padding(.leading, selectedSection == .home ? 90 : 60)
            HStack(spacing: 4) {
                ForEach(HomeSection.streamNitNavigationOrder) { section in
                    Button { openSection(section) } label: {
                        Group {
                            switch section {
                            case .search: Image(systemName: "magnifyingglass").font(.system(size: 32, weight: .medium))
                            case .settings: Image(systemName: "slider.horizontal.3").font(.system(size: 32, weight: .medium))
                            default: Text(section.title).font(StreamNitStyle.font(27, bold: true))
                            }
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 30)
                        .frame(height: 60)
                    }
                    .buttonStyle(StreamNitButtonStyle(radius: 40, selected: selectedSection == section))
                    .focused($focusedNavigation, equals: section)
                    .accessibilityLabel(section.title)
                    .accessibilityIdentifier("navigation-" + section.rawValue)
                    .accessibilityAddTraits(selectedSection == section ? .isSelected : [])
                }
            }
            .padding(8)
            .background { StreamNitPanel(radius: 50) }
            .frame(maxWidth: .infinity)
        }
        .padding(.top, 42)
        .padding(.bottom, 24)
        .focusSection()
    }

    private func openSection(_ section: HomeSection) {
        initialMediaID = nil
        initialResumeID = nil
        selectedSection = section
    }

    private var glassNavigation: some View {
        ZStack(alignment: .leading) {
            HStack(spacing: 9) {
                Image(systemName: "play.rectangle.fill").font(.title3).foregroundStyle(palette.accent)
                Text("StreamNit").font(.headline.weight(.semibold))
            }
            HStack(spacing: 3) {
                ForEach(HomeSection.allCases) { section in
                    Button { openSection(section) } label: {
                        Text(section.title)
                    }
                    .buttonStyle(StreamNavigationStyle(selected: selectedSection == section))
                    .accessibilityIdentifier("navigation-" + section.rawValue)
                    .accessibilityAddTraits(selectedSection == section ? .isSelected : [])
                }
            }
            .padding(5)
            .background { StreamGlassCapsule() }
            .overlay { Capsule().strokeBorder(Color.white.opacity(0.13), lineWidth: 1) }
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 58)
        .padding(.top, 10).padding(.bottom, 8)
        .focusSection()
    }

    @ViewBuilder
    private func sectionContent(service: any XtreamServicing, account: XtreamAccount,
                                live: LiveTVViewModel, playlist: PlaylistManager) -> some View {
        switch selectedSection {
        case .home:
            PremiumHomeView(service: service, playlist: playlist, open: { kind, id, resumeID in
                if kind == .live {
                    selectedSection = .live
                    if let id {
                        if id.hasPrefix("custom-") { live.revealCategory(id: id) }
                        else { live.revealChannel(id: id) }
                    }
                } else {
                    initialMediaID = id
                    initialResumeID = resumeID
                    selectedSection = kind == .movies ? .movies : .series
                }
            }, openLive: { initialMediaID = nil; selectedSection = .live })
        case .live:
            LiveTVView(viewModel: live, account: account, playlistManager: playlist, onDisconnect: session.disconnect)
        case .movies, .series:
            MediaLibraryView(kind: selectedSection == .movies ? .movies : .series, service: service,
                             initialItemID: initialMediaID, initialResumeID: initialResumeID)
                .id(selectedSection)
        case .guide:
            EPGGuideView(viewModel: live)
        case .search:
            GlobalSearchView(service: service)
        case .settings:
            StreamSettingsView(account: account, live: live, playlist: playlist, onDisconnect: session.disconnect)
        }
    }

    private func selectStartup() {
        startupSelected = true
        #if STREAMONE_UI_TESTING
        if ProcessInfo.processInfo.environment["STREAMONE_UI_TESTING_AUTHENTICATED"] == "1" { return }
        #endif
        selectedSection = HomeSection.startup()
    }

    private func configureUITestSession() {
        #if STREAMONE_UI_TESTING
        guard ProcessInfo.processInfo.environment["STREAMONE_UI_TESTING_AUTHENTICATED"] == "1", session.service == nil else { return }
        selectedSection = HomeSection(rawValue: ProcessInfo.processInfo.environment["STREAMONE_UI_TESTING_TAB"] ?? "") ?? .live
        session.beginSession(service: UITestXtreamService(),
                             account: XtreamAccount(status: "active", expirationDate: nil, serverInfo: nil))
        if ProcessInfo.processInfo.environment["STREAMONE_UI_TESTING_SHOWCASE"] == "1" {
            let scope = UITestXtreamService().accountScope
            FavoritesStore(accountScope: scope, namespace: "live").save(["test-1"])
            FavoritesStore(accountScope: scope, namespace: "movies").save(["movie-1"])
            FavoritesStore(accountScope: scope, namespace: "series").save(["series-1"])
            let history = PlaybackProgressStore(accountScope: scope)
            if UITestXtreamService.streamNitShowcase {
                for channel in UITestXtreamService.showcaseChannels.reversed() {
                    history.save(mediaID: "live:\(channel.id)", title: channel.name, kind: "live", position: 0, duration: 0)
                }
            }
            history.save(mediaID: "live:test-1", title: "Test Channel One", kind: "live", position: 0, duration: 0)
            history.save(mediaID: "movies:movie-1", title: "Fixture Film", kind: "movies", position: 90, duration: 480)
            session.liveViewModel?.refreshRecentlyWatched()
        }
        if ProcessInfo.processInfo.environment["STREAMONE_UI_TESTING_PLAYLIST_SYNC"] == "1",
           let manager = session.playlistManager {
            Task {
                let address = "https://127.0.0.1:18766"
                await manager.probe(address)
                await manager.requestPairing(address)
            }
        }
        #endif
    }
}

#if STREAMONE_UI_TESTING
private struct UITestXtreamService: XtreamServicing {
    static var streamNitShowcase: Bool {
        ProcessInfo.processInfo.environment["STREAMONE_UI_TESTING_SHOWCASE"] == "1" &&
            UserDefaults.standard.string(forKey: StreamAppearance.storageKey) == StreamAppearance.streamNit.rawValue
    }

    static let showcaseChannels = [
        LiveChannel(id: "showcase-3", name: "GL| North Shore", categoryID: "test-news"),
        LiveChannel(id: "showcase-4", name: "Harbor Weather", categoryID: "test-news"),
        LiveChannel(id: "showcase-5", name: "Public Arts", categoryID: "test-news"),
        LiveChannel(id: "showcase-6", name: "Night Radio", categoryID: "test-news"),
        LiveChannel(id: "showcase-7", name: "City Desk", categoryID: "test-news")
    ]

    var accountScope: String {
        if ProcessInfo.processInfo.environment["STREAMONE_UI_TESTING_SHOWCASE"] == "1" {
            return "ui-showcase-fixture-" + (ProcessInfo.processInfo.environment["STREAMONE_UI_TESTING_SCOPE"] ?? "default")
        }
        if ProcessInfo.processInfo.environment["STREAMONE_UI_TESTING_PLAYLIST_SYNC"] == "1" {
            return "ui-playlist-sync-fixture"
        }
        return "ui-playback-fixture-" + (ProcessInfo.processInfo.environment["STREAMONE_UI_TESTING_SCOPE"] ?? "default")
    }
    func authenticate() async throws -> XtreamAccount {
        XtreamAccount(status: "active", expirationDate: nil, serverInfo: nil)
    }

    func fetchLiveCategories() async throws -> [LiveCategory] {
        [LiveCategory(id: "test-news", name: "News"), LiveCategory(id: "test-sports", name: "Sports")]
    }

    func fetchLiveStreams(categoryID: String?) async throws -> [LiveChannel] {
        var channels = [
            LiveChannel(id: "test-1", name: "Test Channel One", logoURL: artwork(1), categoryID: "test-news", streamURL: fixtureURL,
                        addedAt: Date(timeIntervalSince1970: 1_700_000_000)),
            LiveChannel(id: "test-2", name: "Test Channel Two", logoURL: artwork(2), categoryID: "test-sports", streamURL: fixtureURL,
                        addedAt: Date(timeIntervalSince1970: 1_700_000_100))
        ]
        if Self.streamNitShowcase {
            channels += Self.showcaseChannels.map { channel in
                LiveChannel(id: channel.id, name: channel.name, logoURL: channel.logoURL, categoryID: channel.categoryID,
                            streamURL: fixtureURL)
            }
        }
        if ProcessInfo.processInfo.environment["STREAMONE_UI_TESTING_LARGE_LIBRARY"] == "1" {
            channels += (2..<57_000).map { index in
                LiveChannel(id: "generated-\(index)", name: "Test Live \(index)",
                    categoryID: index.isMultiple(of: 2) ? "test-news" : "test-sports")
            }
        }
        return channels
    }

    private var fixtureURL: URL {
        let failing = ProcessInfo.processInfo.environment["STREAMONE_UI_TESTING_BAD_PLAYBACK"] == "1"
        return URL(string: "http://127.0.0.1:18769/" + (failing ? "missing" : "fixture.m3u8"))!
    }
    private func artwork(_ number: Int) -> URL { URL(string: "http://127.0.0.1:18769/artwork-\(number).png")! }

    func fetchVODCategories() async throws -> [LiveCategory] {
        [LiveCategory(id: "test-films", name: "Films")]
    }

    func fetchVODMovies(categoryID: String?) async throws -> [VODMovie] {
        var fixtures: [[String: String]] = [
            ["stream_id": "movie-1", "name": "Fixture Film", "category_id": "test-films",
             "stream_url": "http://127.0.0.1:18769/fixture.mp4", "stream_icon": artwork(1).absoluteString,
             "added": "1700000000", "plot": "An original test fixture.", "genre": "Fixture"]
        ]
        if Self.streamNitShowcase {
            for (index, title) in ["Firefly Coast", "Early Morning Ride", "Across the Sound", "Field Notes", "Cloud Atlas Station"].enumerated() {
                fixtures.append(["stream_id": "showcase-film-\(index)", "name": title, "category_id": "test-films",
                                 "stream_icon": artwork(2 + index % 2).absoluteString, "added": String(1_699_999_999 - index)])
            }
        }
        return try JSONDecoder().decode([VODMovie].self, from: JSONSerialization.data(withJSONObject: fixtures))
    }

    func fetchVODDetails(movieID: String) async throws -> VODMovie {
        let movies = try await fetchVODMovies(categoryID: nil)
        return movies[0]
    }

    func fetchSeriesCategories() async throws -> [LiveCategory] {
        [LiveCategory(id: "test-shows", name: "Shows")]
    }

    func fetchSeries(categoryID: String?) async throws -> [TVSeries] {
        [try JSONDecoder().decode(TVSeries.self, from: Data("""
        {"series_id":"series-1","name":"Fixture Series","category_id":"test-shows","cover":"\(artwork(2).absoluteString)","last_modified":"1700000000","plot":"An original series fixture."}
        """.utf8))]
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
