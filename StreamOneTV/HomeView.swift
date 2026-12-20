import SwiftUI
import UIKit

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
    private var palette: StreamPalette { .make(.resolve(appearance)) }
    private var loginNotice: String? {
        #if STREAMONE_UI_TESTING
        if ProcessInfo.processInfo.environment["STREAMONE_UI_TESTING_LOGIN"] == "1" { return nil }
        #endif
        return session.loginNotice
    }
    @StateObject private var session = AppSessionViewModel()
    @State private var selectedSection: HomeSection = .home
    @State private var initialMediaID: String?
    @State private var initialResumeID: String?
    @State private var startupSelected = false
    @StateObject private var handoff = TVHandoffReceiver()
    @State private var handoffTask: Task<Void, Never>?
    @State private var handoffsPlayed = 0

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
        .ignoresSafeArea()
        .font(StreamNitStyle.font(28))
        .environment(\.streamPalette, palette)
        .preferredColorScheme(.dark)
        .tint(palette.accent)
        .onAppear(perform: configureUITestSession)
        .onAppear { TVDisplayMode.start() }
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
            if connected { listenForHandoff() } else { handoff.stop() }
            if !connected {
                startupSelected = false
                initialMediaID = nil
                initialResumeID = nil
            }
        }
        .onChange(of: selectedSection) { section in
            UserDefaults.standard.set(section.rawValue, forKey: ConnectionPreferences.lastSectionKey)
        }
        // Reading scenePhase here would rebuild the whole screen just as tvOS starts its zoom to the Home Screen.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            session.playlistManager?.setAppVisible(true)
            listenForHandoff()
        }
        .onChange(of: handoff.count) { _ in if let request = handoff.request { play(request) } }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            session.playlistManager?.setAppVisible(false)
            handoff.stop()
        }
        .onReceive(session.$playlistManager) { manager in
            manager?.setAppVisible(UIApplication.shared.applicationState != .background)
        }
        .onReceive(NotificationCenter.default.publisher(for: .streamOnePlaylistPlaybackEnded)) { _ in
            session.playlistManager?.playbackEnded()
        }
    }

    private var navigation: some View {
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
            if selectedSection == .live {
                StreamClock(size: 34).frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, 60)
            }
        }
        .padding(.top, 42)
        .padding(.bottom, 24)
        .focusSection()
    }

    private func listenForHandoff() {
        guard let service = session.service else { return }
        Task {
            guard let key = await service.handoffKey(), session.service != nil,
                  UIApplication.shared.applicationState != .background else { return }
            handoff.start(key: key, name: nil)
        }
    }

    /// Plays what an iPhone sent, at the same place.
    private func play(_ request: HandoffRequest) {
        guard let live = session.liveViewModel else { return }
        NotificationCenter.default.post(name: .streamOneHandoff, object: nil)
        handoffTask?.cancel()
        handoffTask = Task {
            // The player here closes first, and so does the one on the iPhone. A provider may allow only one connection.
            do { try await Task.sleep(nanoseconds: 1_200_000_000) } catch { return }
            if request.kind == "live" {
                initialMediaID = nil
                initialResumeID = nil
                selectedSection = .live
                live.handoffChannelID = request.itemID
                return
            }
            PlaybackProgressStore(accountScope: live.accountScope)
                .save(mediaID: request.mediaID, parentID: request.parentID, title: request.title, kind: request.kind,
                      position: request.position, duration: request.duration)
            initialMediaID = request.itemID
            initialResumeID = request.mediaID
            handoffsPlayed += 1
            selectedSection = request.kind == "movies" ? .movies : .series
        }
    }

    private func openSection(_ section: HomeSection) {
        initialMediaID = nil
        initialResumeID = nil
        selectedSection = section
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
            LiveTVView(viewModel: live)
        case .movies, .series:
            MediaLibraryView(kind: selectedSection == .movies ? .movies : .series, service: service,
                             initialItemID: initialMediaID, initialResumeID: initialResumeID)
                .id("\(selectedSection.rawValue)-\(handoffsPlayed)")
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
        let fixture = UITestXtreamService()
        if ProcessInfo.processInfo.environment["STREAMONE_UI_TESTING_SHOWCASE"] == "1" {
            let scope = fixture.accountScope
            FavoritesStore(accountScope: scope, namespace: "live").save(["test-1"])
            FavoritesStore(accountScope: scope, namespace: "movies").save(["movie-1"])
            FavoritesStore(accountScope: scope, namespace: "series").save(["series-1"])
            let history = PlaybackProgressStore(accountScope: scope)
            if UITestXtreamService.isShowcase {
                for channel in UITestXtreamService.showcaseChannels.reversed() {
                    history.save(mediaID: "live:\(channel.id)", title: channel.name, kind: "live", position: 0, duration: 0)
                }
            }
            history.save(mediaID: "live:test-1", title: "Test Channel One", kind: "live", position: 0, duration: 0)
            history.save(mediaID: "movies:movie-1", title: "Fixture Film", kind: "movies", position: 90, duration: 480)
        }
        session.beginSession(service: fixture,
                             account: XtreamAccount(status: "active", expirationDate: nil, serverInfo: nil))
        if let kind = ProcessInfo.processInfo.environment["STREAMONE_UI_TESTING_HANDOFF"] {
            let request = kind == "live"
                ? HandoffRequest(kind: "live", mediaID: "live:test-2", parentID: nil, title: "Test Channel Two", position: 0, duration: 0)
                : HandoffRequest(kind: "movies", mediaID: "movies:movie-1", parentID: nil, title: "Fixture Film", position: 12, duration: 30)
            Task {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                play(request)
            }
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
