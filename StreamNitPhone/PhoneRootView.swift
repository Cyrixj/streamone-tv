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
    @AppStorage(PhoneScene.storageKey) private var scene = ""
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
            if let service = session.service, let account = session.account, let live = session.liveViewModel,
               let playlist = session.playlistManager {
                PhoneMainView(service: service, account: account, live: live, playlist: playlist, signOut: session.disconnect)
                    .id(ObjectIdentifier(live))
            } else {
                PhoneSceneLayer(scene: PhoneScene(rawValue: scene) ?? .aurora, shade: .page)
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
        for key in [PhoneLiveView.guideKey, PhoneScene.storageKey, PhoneScene.filmPicturesKey] { UserDefaults.standard.removeObject(forKey: key) }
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
    @StateObject private var details: PhoneDetails
    @State private var section: PhoneSection
    @State private var page: Page?
    @State private var opening: Task<Void, Never>?
    @State private var draggingMenu = false
    @AppStorage(PhoneScene.storageKey) private var chosenScene = ""
    @AppStorage(PhoneLiveView.guideKey) private var showsGuide = false
    /// Pages come in from the side of the menu they are on.
    @State private var movesDown = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
        _details = StateObject(wrappedValue: PhoneDetails(service: service))
        _section = State(initialValue: PhoneSection.startup())
    }

    var body: some View {
        let place = self.place
        // The lists come and go on top of a picture that stays where it is.
        let clears = player.fullscreen && place == .behind
        ZStack(alignment: .topLeading) {
            // Hides the picture while it is only there for the window of iOS, or on a TV.
            PhoneSceneLayer(scene: PhoneScene(rawValue: chosenScene) ?? scenery.scene, shade: scenery.shade)
                .zIndex(player.engine != nil && !player.fullscreen && (player.inWindow || place == .covered) ? -1 : -3)
            content
                .padding(.leading, layout.contentLeading)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .accessibilityHidden(player.fullscreen)
                .opacity(clears ? 0 : 1)
                .animation(.easeInOut(duration: 0.25), value: clears)
            PhoneRail(section: showsSettings ? nil : section, dragging: $draggingMenu, select: { go(to: $0, page: nil) },
                      openSettings: { go(to: section, page: .settings) })
            .padding(.leading, layout.railLeading)
            .frame(maxHeight: .infinity)
            .accessibilityHidden(player.fullscreen)
            .opacity(clears ? 0 : 1)
            .animation(.easeInOut(duration: 0.25), value: clears)
            if let engine = player.engine {
                PhonePlaybackLayer(player: player, engine: engine, live: live, pictureInPicture: player.pictureInPicture, place: place)
                    // The window takes its picture from this view, so it stays as it is, behind the menu.
                    .zIndex(!player.fullscreen && (player.inWindow || place == .behind || place == .covered) ? -2 : 0)
            }
        }
        .overlay(alignment: .top) {
            if let notice = player.notice {
                Text(notice).phoneFont(16).padding(.horizontal, layout(22)).frame(height: layout(46))
                    .phoneGlass(Capsule(), tint: .black, strength: 0.34)
                    .padding(.top, layout(18))
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .accessibilityIdentifier("notice")
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: player.notice)
        .animation(.easeInOut(duration: 0.25), value: layout)
        .task { await live.load() }
        .onChange(of: section) { UserDefaults.standard.set($0.rawValue, forKey: ConnectionPreferences.lastSectionKey) }
        .onReceive(NotificationCenter.default.publisher(for: .streamOnePlaylistChanged)) { note in
            guard note.object as? String == live.accountScope else { return }
            let kinds = note.userInfo?["kinds"] as? Set<PlaylistKind> ?? Set(PlaylistKind.allCases)
            if kinds.contains(.live) { Task { await live.reloadPlaylist(); player.findNeighbours() } }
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

    /// The background of the open page. A film's page keeps the one of the list it was opened from.
    private var scenery: (scene: PhoneScene, shade: PhoneShade.Kind) {
        let onFilm = page != nil
        if showsSettings { return (.cabin, .page) }
        switch section {
        case .home: return (.aurora, .title)
        case .live: return showsGuide ? (.colors, .guide) : (.pitch, .channels)
        case .movies: return (.neon, onFilm || movies.isOverview ? .title : .page)
        case .series: return (.ring, onFilm || series.isOverview ? .title : .page)
        case .search: return (.ferry, onFilm ? .title : .page)
        }
    }

    private var place: PhonePlaybackLayer.Place {
        if page == nil {
            switch section {
            case .live: if player.isLive { return player.inWindow || player.casting ? .covered : .behind }
            case .home: return .top
            case .movies: if movies.isOverview { return .belowGroups }
            case .series: if series.isOverview { return .belowGroups }
            case .search: break
            }
        }
        return .bottom
    }

    /// Opens a part of the menu. Its page glides in the way the highlight moves.
    private func go(to selected: PhoneSection, page next: Page?) {
        let order = PhoneSection.allCases
        let from = showsSettings ? order.count : order.firstIndex(of: section) ?? 0
        let to = next == .settings ? order.count : order.firstIndex(of: selected) ?? 0
        movesDown = to >= from
        withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.36, dampingFraction: 0.9)) {
            section = selected
            page = next
        }
    }

    private var pageTransition: AnyTransition {
        let arrives = AnyTransition.opacity.combined(with: .offset(y: reduceMotion ? 0 : layout(movesDown ? 26 : -26)))
        // The old page leaves at once, so two pages never show through each other.
        return .asymmetric(insertion: arrives, removal: .opacity.animation(.easeOut(duration: 0.08)))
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
                    PhoneHomeView(model: shelves, details: details, open: open, show: { open($0, id: $1, resumeID: nil, list: nil) }, playFilm: playFilm,
                                  openLive: { go(to: .live, page: nil) })
                case .live:
                    PhoneLiveView(viewModel: live, player: player, videoBehind: place == .behind, active: page == nil && !player.fullscreen)
                case .movies:
                    PhoneLibraryView(viewModel: movies, details: details) { page = .media(.movies, $0) } play: { play($0) } resume: { resume($0, in: movies) }
                case .series:
                    PhoneLibraryView(viewModel: series, details: details) { page = .media(.series, $0) } play: { page = .media(.series, $0) } resume: { resume($0, in: series) }
                case .search:
                    PhoneSearchView(viewModel: search, takesFocus: !draggingMenu && page == nil, open: open)
                }
            }
            .id(section)
            .transition(pageTransition)
            // Stays in place below a page, so the list keeps its position.
            .opacity(page == nil ? 1 : 0)
            .animation(page == nil ? .spring(response: 0.36, dampingFraction: 0.9) : .easeOut(duration: 0.08), value: page == nil)
            .accessibilityHidden(page != nil)
            .allowsHitTesting(page == nil)
            switch page {
            case .media(let kind, let item):
                PhoneMediaPage(viewModel: kind == .movies ? movies : series, item: item, player: player) { page = nil }
            case .settings:
                PhoneSettingsView(account: account, live: live, manage: { page = .manage($0) }, signOut: signOut)
                    .transition(pageTransition)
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

    /// From Home, where the films may not have been loaded yet.
    private func playFilm(_ id: String) {
        opening?.cancel()
        opening = Task {
            await movies.load()
            while movies.isLoading, !Task.isCancelled { try? await Task.sleep(nanoseconds: 100_000_000) }
            guard !Task.isCancelled, let film = movies.item(forID: id) else { return }
            play(film)
        }
    }

    /// Starts a film from the overview, without its page.
    private func play(_ film: MediaLibraryItem) {
        guard let source = try? movies.playbackSource(for: film) else {
            player.errorMessage = "This provider did not include a playable movie stream."
            return
        }
        let id = "movies:\(film.id)"
        if player.item?.id == id { player.showFullscreen(); return }
        player.play(PlaybackQueueItem(id: id, title: film.title, source: source, progressID: id, parentID: nil, kind: "movies", resumeEnabled: true))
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

/// The menu at the left edge. It moves in when the camera is on this side. One highlight glides to the open
/// item, and follows a finger that is dragged over the menu. Only the open item shows its name.
private struct PhoneRail: View {
    private struct Item: Identifiable {
        let id: String
        let title: String
        let icon: String
        /// Nil for Settings.
        let section: PhoneSection?
    }

    @Environment(\.phoneLayout) private var layout
    @Environment(\.streamPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Nil while Settings is open.
    let section: PhoneSection?
    @Binding var dragging: Bool
    let select: (PhoneSection) -> Void
    let openSettings: () -> Void
    /// Resets by itself, also when iOS takes the touch away.
    @GestureState private var finger: CGFloat?
    @State private var hovered: Int?
    @State private var opening: Task<Void, Never>?
    @State private var haptics = UISelectionFeedbackGenerator()

    private static let items = PhoneSection.allCases.map { Item(id: $0.rawValue, title: $0.title, icon: $0.icon, section: $0) }
        + [Item(id: "settings", title: "Settings", icon: "gearshape.fill", section: nil)]

    private var selected: Int { Self.items.firstIndex { $0.section == section } ?? 0 }
    private var itemSize: CGSize { CGSize(width: layout(54), height: layout(54)) }
    private var trackHeight: CGFloat { layout.railHeight - 2 * layout(6) }
    private var step: CGFloat { (trackHeight - itemSize.height) / CGFloat(Self.items.count - 1) }
    private var highlightOffset: CGFloat {
        if let finger { return min(max(0, finger - itemSize.height / 2), trackHeight - itemSize.height) }
        return CGFloat(hovered ?? selected) * step
    }

    var body: some View {
        ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: layout(20), style: .continuous).fill(palette.cream)
                .frame(width: itemSize.width, height: itemSize.height)
                .scaleEffect(finger == nil || reduceMotion ? 1 : 1.07)
                .offset(y: highlightOffset)
                .animation(reduceMotion ? nil : finger == nil ? .spring(response: 0.42, dampingFraction: 0.76)
                                                              : .interactiveSpring(response: 0.18, dampingFraction: 0.84), value: highlightOffset)
                .animation(.easeOut(duration: 0.18), value: finger == nil)
            ForEach(Array(Self.items.enumerated()), id: \.element.id) { index, item in
                button(item, on: index == (hovered ?? selected)).offset(y: CGFloat(index) * step)
            }
        }
        .frame(width: itemSize.width, height: trackHeight, alignment: .top)
        .contentShape(Rectangle())
        .highPriorityGesture(DragGesture(minimumDistance: 8).updating($finger) { value, state, _ in state = value.location.y })
        .onChange(of: finger) { position in
            if let position { follow(position) } else { finish() }
        }
        .padding(layout(6))
        .frame(width: layout.railWidth)
        .phoneBar(radius: layout(26))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("menu")
    }

    private func button(_ item: Item, on: Bool) -> some View {
        Button { open(item) } label: {
            VStack(spacing: layout(1)) {
                Image(systemName: item.icon).font(.system(size: layout(19), weight: .semibold)).frame(height: layout(23))
                if on { Text(item.title).phoneFont(11).lineLimit(1).minimumScaleFactor(0.8).transition(.opacity) }
            }
            .foregroundStyle(on ? StreamDesign.ink : .white.opacity(0.88))
            .animation(.easeOut(duration: 0.18), value: on)
            .frame(width: itemSize.width, height: itemSize.height)
            .contentShape(Rectangle())
        }
        .buttonStyle(PhonePressStyle())
        .accessibilityLabel(item.title)
        .accessibilityIdentifier("menu-" + item.id)
        .accessibilityAddTraits(item.section == section ? .isSelected : [])
    }

    private func open(_ item: Item) {
        if let section = item.section { select(section) } else { openSettings() }
    }

    private func follow(_ position: CGFloat) {
        let index = min(Self.items.count - 1, max(0, Int(((position - itemSize.height / 2) / step).rounded())))
        if !dragging { dragging = true; haptics.prepare() }
        guard index != hovered else { return }
        // The first one is where the finger already was.
        if hovered != nil || index != selected { haptics.selectionChanged(); haptics.prepare() }
        hovered = index
        opening?.cancel()
        guard index != selected else { return }
        // A page opens once the finger is on its item for a moment, so a fast drag does not load every page it passes.
        opening = Task {
            do { try await Task.sleep(nanoseconds: 70_000_000) } catch { return }
            open(Self.items[index])
        }
    }

    private func finish() {
        opening?.cancel()
        opening = nil
        if let hovered, hovered != selected { open(Self.items[hovered]) }
        hovered = nil
        dragging = false
    }
}
