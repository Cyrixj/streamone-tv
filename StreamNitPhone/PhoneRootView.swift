import SwiftUI
import UIKit

enum PhoneSection: String, CaseIterable, Identifiable {
    case home, live, movies, series, search
    var id: String { rawValue }
    var title: String {
        switch self {
        case .home: return "Home"
        case .live: return "Live TV"
        case .movies: return "Movies"
        case .series: return "Series"
        case .search: return "Search"
        }
    }
    var icon: String {
        switch self {
        case .home: return "house.fill"
        case .live: return "tv"
        case .movies: return "film"
        case .series: return "rectangle.stack"
        case .search: return "magnifyingglass"
        }
    }

    static func startup(defaults: UserDefaults = .standard) -> PhoneSection {
        switch StartupSection(rawValue: defaults.string(forKey: ConnectionPreferences.startupKey) ?? "") ?? .home {
        case .home: return .home
        case .live: return .live
        case .last: return PhoneSection(rawValue: defaults.string(forKey: ConnectionPreferences.lastSectionKey) ?? "") ?? .home
        }
    }
}

struct PhoneRootView: View {
    @AppStorage(StreamAppearance.storageKey) private var appearance = StreamAppearance.defaultValue
    @StateObject private var session = AppSessionViewModel()
    @State private var layout = PhoneLayout()
    private var palette: StreamPalette { .make(.resolve(appearance)) }

    var body: some View {
        // A geometry reader keeps its content at the top left. A stack would center it between the margins of iOS.
        GeometryReader { _ in
            screen.frame(width: layout.size.width, height: layout.size.height)
        }
        .background { PhoneScreenReader { layout = $0 }.ignoresSafeArea().accessibilityHidden(true) }
        .background(palette.background.ignoresSafeArea())
        // Also the keyboard: the login screen makes room for it itself, and elsewhere it covers the lists.
        .ignoresSafeArea()
        .environment(\.streamPalette, palette)
        .environment(\.phoneLayout, layout)
        .foregroundStyle(.white)
        .font(StreamNitStyle.font(layout(15)))
        .preferredColorScheme(.dark)
        .tint(palette.accent)
        .statusBarHidden()
        .onAppear(perform: startUITest)
        .task {
            #if STREAMONE_UI_TESTING
            if ProcessInfo.processInfo.environment["STREAMONE_UI_TESTING_AUTHENTICATED"] == "1" { return }
            #endif
            await session.restoreSession()
        }
    }

    private var screen: some View {
        ZStack {
            StreamBackdrop()
            if let service = session.service, let account = session.account, let live = session.liveViewModel,
               let playlist = session.playlistManager {
                PhoneMainView(service: service, account: account, live: live, playlist: playlist, signOut: session.disconnect)
                    .id(ObjectIdentifier(live))
            } else {
                signedOut
            }
        }
    }

    @ViewBuilder private var signedOut: some View {
        switch session.restoration {
        case .pending, .restoring:
            VStack(spacing: 22) {
                StreamNitLogo(size: layout(60))
                ProgressView().tint(.white)
            }
        case .offline:
            VStack(spacing: 16) {
                Image(systemName: "wifi.exclamationmark").font(.system(size: 34, weight: .semibold))
                Text("Provider unavailable").phoneFont(22)
                Text(session.loginNotice ?? "Check your network and try again.").phoneFont(15, bold: false)
                    .foregroundStyle(StreamDesign.muted).multilineTextAlignment(.center)
                HStack(spacing: 10) {
                    PhonePill(title: "Try again", kind: .primary, height: 50) { Task { await session.restoreSession() } }
                    PhonePill(title: "Change account", height: 50) { session.useManualLogin() }
                }
            }
            .frame(maxWidth: layout(480))
        case .ready:
            PhoneLoginView(viewModel: newLogin(), notice: session.loginNotice)
        }
    }

    private func newLogin() -> LoginViewModel {
        let login = LoginViewModel(credentialStore: session.credentialStore) { service, account in
            session.beginSession(service: service, account: account)
        }
        login.rememberLogin = true
        return login
    }

    private func startUITest() {
        #if STREAMONE_UI_TESTING
        guard ProcessInfo.processInfo.environment["STREAMONE_UI_TESTING_AUTHENTICATED"] == "1", session.service == nil else { return }
        let fixture = UITestXtreamService()
        let scope = fixture.accountScope
        FavoritesStore(accountScope: scope, namespace: "live").save(["test-1", "showcase-8"])
        let history = PlaybackProgressStore(accountScope: scope)
        for channel in UITestXtreamService.showcaseChannels.reversed() {
            history.save(mediaID: "live:\(channel.id)", title: channel.name, kind: "live", position: 0, duration: 0)
        }
        history.save(mediaID: "live:test-1", title: "Test Channel One", kind: "live", position: 0, duration: 0)
        history.save(mediaID: "movies:movie-1", title: "Fixture Film", kind: "movies", position: 90, duration: 480)
        session.beginSession(service: fixture, account: XtreamAccount(status: "active", expirationDate: nil, serverInfo: nil))
        #endif
    }
}

/// The signed-in app: menu, the open section, and the player on top.
struct PhoneMainView: View {
    /// A page that opens inside a section.
    enum Page: Equatable {
        case media(MediaLibraryKind, MediaLibraryItem)
        case settings
        case manage(PlaylistKind)
    }

    @Environment(\.phoneLayout) private var layout
    let account: XtreamAccount
    @ObservedObject var live: LiveTVViewModel
    let playlist: PlaylistManager
    let signOut: () -> Void
    @StateObject private var player: PhonePlayer
    @StateObject private var shelves: HomeShelfModel
    @StateObject private var movies: MediaLibraryViewModel
    @StateObject private var series: MediaLibraryViewModel
    @StateObject private var search: GlobalSearchViewModel
    @State private var section: PhoneSection
    @State private var page: Page?
    @State private var opening: Task<Void, Never>?

    init(service: any XtreamServicing, account: XtreamAccount, live: LiveTVViewModel, playlist: PlaylistManager,
         signOut: @escaping () -> Void) {
        self.account = account
        self.live = live
        self.playlist = playlist
        self.signOut = signOut
        _player = StateObject(wrappedValue: PhonePlayer(live: live))
        _shelves = StateObject(wrappedValue: HomeShelfModel(service: service))
        _movies = StateObject(wrappedValue: MediaLibraryViewModel(kind: .movies, service: service))
        _series = StateObject(wrappedValue: MediaLibraryViewModel(kind: .series, service: service))
        _search = StateObject(wrappedValue: GlobalSearchViewModel(service: service))
        _section = State(initialValue: PhoneSection.startup())
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            content
                .padding(.leading, layout.contentLeading)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .accessibilityHidden(player.fullscreen)
            PhoneRail(section: showsSettings ? nil : section, select: { selected in
                page = nil
                section = selected
            }, openSettings: { page = .settings })
            .padding(.leading, layout.railLeading)
            .padding(.vertical, layout(14))
            .accessibilityHidden(player.fullscreen)
            if let engine = player.engine {
                PhonePlaybackLayer(player: player, engine: engine, live: live, besideCategories: section == .live && page == nil)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: layout)
        .task { await live.load() }
        .onChange(of: section) { UserDefaults.standard.set($0.rawValue, forKey: ConnectionPreferences.lastSectionKey) }
        .onReceive(NotificationCenter.default.publisher(for: .streamOnePlaylistChanged)) { note in
            guard note.object as? String == live.accountScope else { return }
            let kinds = note.userInfo?["kinds"] as? Set<PlaylistKind> ?? Set(PlaylistKind.allCases)
            if kinds.contains(.live) { Task { await live.reloadPlaylist() } }
            if kinds.contains(.movies) { Task { await movies.reloadPlaylist() } }
            if kinds.contains(.series) { Task { await series.reloadPlaylist() } }
            Task { await search.reloadPlaylist() }
            loadShelves()
        }
        .onReceive(NotificationCenter.default.publisher(for: .streamOnePlaylistFavoritesChanged)) { note in
            guard note.object as? String == live.accountScope else { return }
            live.refreshFavorites()
            movies.refreshFavorites()
            series.refreshFavorites()
            loadShelves()
        }
        .onReceive(NotificationCenter.default.publisher(for: .streamOnePlaybackHistoryUpdated)) { note in
            guard note.object as? String == live.accountScope else { return }
            live.refreshRecentlyWatched()
            movies.refreshPlaybackHistory()
            series.refreshPlaybackHistory()
            loadShelves()
        }
        .onReceive(NotificationCenter.default.publisher(for: .streamOneAccountDataCleared)) { note in
            guard note.object as? String == live.accountScope else { return }
            movies.reloadSavedLocalData()
            series.reloadSavedLocalData()
            search.reloadRecentSearches()
            loadShelves()
        }
        .onAppear(perform: loadShelves)
        .onDisappear { player.stop() }
        .alert("Playback unavailable", isPresented: Binding(get: { player.errorMessage != nil },
                                                            set: { if !$0 { player.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(player.errorMessage ?? "") }
    }

    private var showsSettings: Bool {
        switch page {
        case .settings, .manage: return true
        case .media, nil: return false
        }
    }

    @ViewBuilder private var content: some View {
        ZStack(alignment: .topLeading) {
            Group {
                switch section {
                case .home:
                    PhoneHomeView(model: shelves, open: open, openLive: { section = .live })
                case .live:
                    PhoneLiveView(viewModel: live, player: player)
                case .movies:
                    PhoneLibraryView(viewModel: movies) { page = .media(.movies, $0) } resume: { resume($0, in: movies) }
                case .series:
                    PhoneLibraryView(viewModel: series) { page = .media(.series, $0) } resume: { resume($0, in: series) }
                case .search:
                    PhoneSearchView(viewModel: search, open: open)
                }
            }
            // Stays in place below a page, so the list keeps its position.
            .opacity(page == nil ? 1 : 0)
            .accessibilityHidden(page != nil)
            .allowsHitTesting(page == nil)
            switch page {
            case .media(let kind, let item):
                PhoneMediaPage(viewModel: kind == .movies ? movies : series, item: item, player: player) { page = nil }
            case .settings:
                PhoneSettingsView(account: account, live: live, manage: { page = .manage($0) }, signOut: signOut)
            case .manage(let kind):
                PhoneManagementView(playlist: playlist, kind: kind) { page = .settings }
            case nil:
                EmptyView()
            }
        }
    }

    private func loadShelves() {
        for kind in [PlaylistKind.live, .movies, .series] { Task { await shelves.load(kind) } }
    }

    /// Opens something from Home or Search. Channels and half-watched films start at once.
    private func open(_ kind: PlaylistKind, id: String, resumeID: String?, list: PhoneHomeList?) {
        opening?.cancel()
        opening = Task {
            if kind == .live {
                await live.load()
                while live.isLoading, !Task.isCancelled { try? await Task.sleep(nanoseconds: 100_000_000) }
                guard !Task.isCancelled, let channel = live.channel(id: id) else { return }
                // The player's channel list then holds the same channels as the shelf.
                switch list {
                case .recent: live.selectRecentlyWatched()
                case .favorites: live.selectFavorites()
                case nil: live.revealChannel(id: id)
                }
                player.play(channel)
                return
            }
            let library = kind == .movies ? movies : series
            await library.load()
            while library.isLoading, !Task.isCancelled { try? await Task.sleep(nanoseconds: 100_000_000) }
            guard !Task.isCancelled else { return }
            if let resumeID, let record = library.recentPlayback.first(where: { $0.mediaID == resumeID }) {
                resume(record, in: library)
            } else if let item = library.item(forID: id) {
                page = .media(kind == .movies ? .movies : .series, item)
            }
        }
    }

    private func resume(_ record: PlaybackProgressRecord, in library: MediaLibraryViewModel) {
        Task {
            guard let source = try? await library.playbackSource(for: record) else {
                player.errorMessage = "This provider did not include a playable stream for this saved item."
                return
            }
            let id = library.kind == .series ? String(record.mediaID.dropFirst("series:".count)) : record.mediaID
            let item = PlaybackQueueItem(id: id, title: record.title, source: source, progressID: record.mediaID,
                                         parentID: record.parentID, kind: record.kind, resumeEnabled: true)
            player.play(item, next: library.nextEpisode(seriesID: record.parentID))
        }
    }
}

enum PhoneHomeList { case recent, favorites }

extension MediaLibraryViewModel {
    /// Finds the episode after the one that just ended.
    func nextEpisode(seriesID: String?) -> ((PlaybackQueueItem) -> PlaybackQueueItem?)? {
        guard kind == .series, let seriesID else { return nil }
        return { [weak self] item in
            guard let self, let index = self.selectedSeriesEpisodes.firstIndex(where: { $0.id == item.id }) else { return nil }
            return self.playbackQueueItem(at: index + 1, seriesID: seriesID)
        }
    }
}

/// The menu at the left edge. It moves in when the camera is on this side.
private struct PhoneRail: View {
    @Environment(\.phoneLayout) private var layout
    /// Nil while Settings is open.
    let section: PhoneSection?
    let select: (PhoneSection) -> Void
    let openSettings: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ForEach(PhoneSection.allCases) { item in
                button(item.title, icon: item.icon, id: item.rawValue, selected: item == section) { select(item) }
                Spacer(minLength: 0)
            }
            button("Settings", icon: "gearshape.fill", id: "settings", selected: section == nil, action: openSettings)
        }
        .padding(layout(6))
        .frame(width: layout.railWidth)
        .frame(maxHeight: .infinity)
        .phoneBar(radius: layout(37))
    }

    private func button(_ title: String, icon: String, id: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: layout(2)) {
                Image(systemName: icon).font(.system(size: layout(18), weight: .semibold)).frame(height: layout(22))
                Text(title).phoneFont(12).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(.white.opacity(selected ? 1 : 0.74))
            .frame(width: layout(64), height: layout(56))
            .background {
                if selected { RoundedRectangle(cornerRadius: layout(28), style: .continuous).fill(.white.opacity(0.17)) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PhonePressStyle())
        .accessibilityLabel(title)
        .accessibilityIdentifier("menu-" + id)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
