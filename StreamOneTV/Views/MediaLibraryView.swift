import SwiftUI

struct MediaLibraryView: View {
    @StateObject private var viewModel: MediaLibraryViewModel
    @State private var path: [MediaLibraryItem] = []
    @State private var lastOpenedID: String?
    @State private var playbackRequest: MediaPlaybackRequest?
    @State private var pendingPlaylistReload = false
    @State private var showingPlaybackError = false
    @State private var playbackErrorMessage = ""
    @State private var showingClearFavorites = false
    @FocusState private var focusedItemID: String?
    @FocusState private var focusedCategoryID: String?

    init(kind: MediaLibraryKind, service: any XtreamServicing) {
        _viewModel = StateObject(wrappedValue: MediaLibraryViewModel(kind: kind, service: service))
    }

    private let columns = [GridItem(.adaptive(minimum: 220), spacing: 18)]

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 16) {
                header
                if viewModel.searchText.isEmpty && (!viewModel.continueWatching.isEmpty || !viewModel.recentlyWatched.isEmpty) {
                    watchHistory
                }
                HStack(alignment: .top, spacing: 24) {
                    categoryNavigation.frame(width: 310).focusSection()
                        .defaultFocus($focusedCategoryID, "__all__")
                    mediaContent
                        .focusSection()
                }
            }
            .padding(.horizontal, 58)
            .padding(.vertical, 26)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black.gradient)
            .navigationDestination(for: MediaLibraryItem.self) { item in
                MediaDetailView(viewModel: viewModel, item: item,
                    playMovie: { startMovie(item) },
                    playEpisode: { startEpisode(item, $0) })
            }
        }
        .onChange(of: path.count) { count in
            if count == 0 { focusedItemID = lastOpenedID }
        }
        .onChange(of: viewModel.categories.count) { count in
            if count > 0, path.isEmpty, lastOpenedID == nil { focusedCategoryID = "__all__" }
        }
        .onReceive(NotificationCenter.default.publisher(for: .streamOneAccountDataCleared)) { notification in
            guard notification.object as? String == viewModel.accountScope else { return }
            viewModel.reloadSavedLocalData()
        }
        .onReceive(NotificationCenter.default.publisher(for: .streamOnePlaybackHistoryUpdated)) { notification in
            guard notification.object as? String == viewModel.accountScope else { return }
            viewModel.refreshPlaybackHistory()
        }
        .onReceive(NotificationCenter.default.publisher(for: .streamOnePlaylistChanged)) { notification in
            guard notification.object as? String == viewModel.accountScope else { return }
            if playbackRequest != nil { pendingPlaylistReload = true }
            else { Task { await reloadPlaylist() } }
        }
        .onReceive(NotificationCenter.default.publisher(for: .streamOnePlaylistFavoritesChanged)) { notification in
            guard notification.object as? String == viewModel.accountScope else { return }
            viewModel.refreshFavorites()
        }
        .task { await viewModel.load() }
        .alert("Playback unavailable", isPresented: $showingPlaybackError) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(playbackErrorMessage)
        }
        .alert("Clear saved favourites?", isPresented: $showingClearFavorites) {
            Button("Clear Favourites for This Account", role: .destructive) { viewModel.clearSavedFavorites() }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("Only favourites saved for this provider account and library will be removed.")
        }
        .fullScreenCover(item: $playbackRequest, onDismiss: {
            viewModel.refreshPlaybackHistory()
            if pendingPlaylistReload { pendingPlaylistReload = false; Task { await reloadPlaylist() } }
        }) { request in
            PlaybackScreen(
                title: request.title, source: request.source,
                progressStore: PlaybackProgressStore(accountScope: request.accountScope),
                progressID: request.progressID, progressParentID: request.parentID,
                progressKind: request.progressKind, resumeEnabled: request.resumeEnabled,
                queueCount: request.queueCount, queueItemLabel: "Episode", initialQueueIndex: request.queueIndex,
                queueItemAtIndex: { index in
                    guard let parentID = request.parentID else { return nil }
                    return viewModel.playbackQueueItem(at: index, seriesID: parentID)
                }
            ) { playbackRequest = nil }
        }
    }

    private func reloadPlaylist() async {
        await viewModel.reloadPlaylist()
        if let item = path.last, !viewModel.containsItem(item.id) { path = [] }
    }

    private var header: some View {
        HStack {
            Text(viewModel.kind.title).font(.title.weight(.bold))
            Spacer()
            TextField("Search \(viewModel.kind.title.lowercased())", text: $viewModel.searchText)
                .textFieldStyle(.plain)
                .padding(.horizontal, 16)
                .frame(width: 350, height: 50)
                .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
                .accessibilityIdentifier("\(viewModel.kind.rawValue)SearchField")
            Button("Clear Favourites") { showingClearFavorites = true }
                .accessibilityIdentifier("clear\(viewModel.kind.title)FavoritesButton")
        }
    }

    private var watchHistory: some View {
        HStack(alignment: .top, spacing: 20) {
            if !viewModel.continueWatching.isEmpty {
                historyShelf("Continue Watching", records: viewModel.continueWatching)
            }
            if !viewModel.recentlyWatched.isEmpty {
                historyShelf("Recently Watched", records: viewModel.recentlyWatched)
            }
        }
    }

    private func historyShelf(_ title: String, records: [PlaybackProgressRecord]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            ScrollView(.horizontal) {
                LazyHStack(spacing: 10) {
                    ForEach(Array(records.prefix(10))) { record in
                        Button(record.title) { Task { await resume(record) } }
                            .lineLimit(1)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var categoryNavigation: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Browse").font(.headline).foregroundStyle(.secondary).padding(.leading, 14)
            ScrollView {
                LazyVStack(spacing: 7) {
                    categoryButton("All \(viewModel.kind.title)", id: "__all__", selected: !viewModel.showingFavorites && viewModel.selectedCategoryID == nil) {
                        viewModel.selectAll()
                    }
                    categoryButton("Favourites", id: "__favorites__", selected: viewModel.showingFavorites) {
                        viewModel.selectFavorites()
                    }
                    ForEach(viewModel.categories) { category in
                        categoryButton(category.name, id: category.id, selected: !viewModel.showingFavorites && viewModel.selectedCategoryID == category.id) {
                            viewModel.selectCategory(category)
                        }
                    }
                }
            }
        }
    }

    private func categoryButton(_ title: String, id: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).lineLimit(2)
                Spacer(minLength: 8)
                if selected { Image(systemName: "chevron.right") }
            }
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .padding(.horizontal, 14)
            .background(focusedCategoryID == id ? Color.white.opacity(0.22) :
                (selected ? Color.blue.opacity(0.28) : Color.white.opacity(0.06)), in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .focused($focusedCategoryID, equals: id)
        .accessibilityIdentifier("\(viewModel.kind.rawValue)-category-\(id)")
    }

    @ViewBuilder
    private var mediaContent: some View {
        if viewModel.isLoading && viewModel.page.totalCount == 0 {
            ProgressView("Loading \(viewModel.kind.title.lowercased())…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let error = viewModel.errorMessage, viewModel.page.totalCount == 0 {
            VStack { Text(error); Button("Retry") { Task { await viewModel.load() } } }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if viewModel.visibleItems.isEmpty {
            Text(viewModel.searchText.isEmpty ? "No titles in this category." : "No titles match your search.")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 8) {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 18) {
                        ForEach(viewModel.visibleItems) { item in
                            MediaCardView(item: item, isFavorite: viewModel.isFavorite(item), focus: $focusedItemID) {
                                lastOpenedID = item.id
                                viewModel.select(item)
                                path.append(item)
                            }
                            .accessibilityIdentifier("\(viewModel.kind.rawValue)-item-\(item.id)")
                        }
                    }
                    .padding(8)
                }
                .id(viewModel.page.number)
                LibraryPageControls(page: viewModel.page, move: viewModel.movePage)
            }
            .accessibilityIdentifier("\(viewModel.kind.rawValue)Grid")
        }
    }

    private func startMovie(_ item: MediaLibraryItem) {
        do {
            guard let source = try viewModel.playbackSource(for: item) else {
                playbackErrorMessage = "This provider did not include a playable movie stream."
                showingPlaybackError = true
                return
            }
            playbackRequest = MediaPlaybackRequest(title: item.title, source: source, accountScope: viewModel.accountScope, progressID: "movies:\(item.id)", parentID: nil, progressKind: "movies", resumeEnabled: true, queueIndex: 0, queueCount: 0)
        } catch {
            playbackErrorMessage = "This provider did not include a playable movie stream."
            showingPlaybackError = true
        }
    }

    private func startEpisode(_ item: MediaLibraryItem, _ episode: SeriesEpisode) {
        do {
            guard let source = try viewModel.playbackSource(for: item, episode: episode) else {
                playbackErrorMessage = "This provider did not include a playable episode stream."
                showingPlaybackError = true
                return
            }
            playbackRequest = MediaPlaybackRequest(title: "\(item.title) · \(episode.title)", source: source, accountScope: viewModel.accountScope, progressID: "series:\(episode.id)", parentID: item.id, progressKind: "series", resumeEnabled: true, queueIndex: viewModel.playbackQueueIndex(for: episode), queueCount: viewModel.selectedSeriesEpisodes.count)
        } catch {
            playbackErrorMessage = "This provider did not include a playable episode stream."
            showingPlaybackError = true
        }
    }

    private func resume(_ record: PlaybackProgressRecord) async {
        do {
            guard let source = try await viewModel.playbackSource(for: record) else {
                playbackErrorMessage = "This provider did not include a playable stream for this saved item."
                showingPlaybackError = true
                return
            }
            playbackRequest = MediaPlaybackRequest(
                title: record.title,
                source: source,
                accountScope: viewModel.accountScope,
                progressID: record.mediaID,
                parentID: record.parentID,
                progressKind: record.kind,
                resumeEnabled: true,
                queueIndex: viewModel.selectedSeriesEpisodes.firstIndex(where: { "series:\($0.id)" == record.mediaID }) ?? 0,
                queueCount: record.kind == "series" ? viewModel.selectedSeriesEpisodes.count : 0
            )
        } catch {
            playbackErrorMessage = "This provider did not include a playable stream for this saved item."
            showingPlaybackError = true
        }
    }
}

private struct MediaDetailView: View {
    @ObservedObject var viewModel: MediaLibraryViewModel
    let item: MediaLibraryItem
    let playMovie: () -> Void
    let playEpisode: (SeriesEpisode) -> Void
    @FocusState private var focusedControl: String?
    @State private var initialFocusSet = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(alignment: .top, spacing: 28) {
                    ChannelLogoImage(url: item.posterURL)
                        .frame(width: 220, height: 300)
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16))
                    VStack(alignment: .leading, spacing: 14) {
                        Text(item.title).font(.title.weight(.bold))
                            .accessibilityIdentifier("mediaDetailTitle")
                        Text(viewModel.selectedMovieDetails?.plot ?? viewModel.seriesDetails?.plot ?? item.synopsis ?? "No description available.")
                            .font(.callout).foregroundStyle(.secondary)
                        HStack {
                            if viewModel.kind == .movies {
                                Button("Play Movie", action: playMovie)
                                    .accessibilityIdentifier("playMovieButton")
                                    .focused($focusedControl, equals: "play")
                            }
                            Button(viewModel.isFavorite(item) ? "Remove Favourite" : "Add Favourite") {
                                viewModel.toggleFavorite(item)
                            }
                        }
                    }
                }
                if viewModel.isLoadingDetails {
                    ProgressView("Loading details…")
                } else if let error = viewModel.detailsError {
                    Text(error).foregroundStyle(.secondary)
                    Button("Retry Details") { viewModel.select(item) }
                }
                if viewModel.kind == .series, let details = viewModel.seriesDetails {
                    Text("Seasons").font(.headline)
                    ScrollView(.horizontal) {
                        LazyHStack {
                            ForEach(details.seasons) { season in
                                Button(season.name) { viewModel.selectSeason(season) }
                                    .tint(viewModel.selectedSeasonNumber == season.number ? .blue : .gray)
                                    .accessibilityIdentifier("season-\(season.number)")
                                    .focused($focusedControl, equals: "season-\(season.number)")
                            }
                        }
                    }
                    if let season = viewModel.selectedSeason {
                        Text("Episodes").font(.headline)
                        LazyVStack(alignment: .leading, spacing: 10) {
                            ForEach(season.episodes) { episode in
                                Button { playEpisode(episode) } label: {
                                    HStack {
                                        Image(systemName: viewModel.watchedEpisodeIDs.contains(episode.id) ? "checkmark.circle" : "play.fill")
                                        Text("E\(episode.episodeNumber ?? episode.id)  \(episode.title)")
                                        Spacer()
                                    }
                                }
                                .accessibilityIdentifier("episode-\(episode.id)")
                                .focused($focusedControl, equals: "episode-\(episode.id)")
                            }
                        }
                    }
                }
            }
            .padding(58)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color.black.gradient)
        .onAppear { setInitialFocus() }
        .onChange(of: viewModel.selectedSeasonNumber) { _ in setInitialFocus() }
    }

    private func setInitialFocus() {
        guard !initialFocusSet else { return }
        if viewModel.kind == .movies {
            focusedControl = "play"
            initialFocusSet = true
        } else if let season = viewModel.selectedSeasonNumber {
            focusedControl = "season-\(season)"
            initialFocusSet = true
        }
    }
}

private struct MediaPlaybackRequest: Identifiable {
    let id = UUID()
    let title: String
    let source: PlaybackSource
    let accountScope: String
    let progressID: String
    let parentID: String?
    let progressKind: String
    let resumeEnabled: Bool
    let queueIndex: Int
    let queueCount: Int
}

private struct MediaCardView: View {
    let item: MediaLibraryItem
    let isFavorite: Bool
    let focus: FocusState<String?>.Binding
    let select: () -> Void

    var body: some View {
        let isFocused = focus.wrappedValue == item.id
        Button(action: select) {
            VStack(alignment: .leading, spacing: 10) {
                ChannelLogoImage(url: item.posterURL)
                    .frame(maxWidth: .infinity)
                    .frame(height: 180)
                    .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 14))
                HStack(alignment: .top, spacing: 8) {
                    Text(item.title).font(.headline).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if isFavorite { Image(systemName: "star.fill").foregroundStyle(.yellow) }
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 16).fill(Color.white.opacity(isFocused ? 0.12 : 0.055)))
            .overlay {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(Color.white.opacity(isFocused ? 0.42 : 0.08), lineWidth: isFocused ? 2 : 1)
            }
        }
        .buttonStyle(.plain)
        .focused(focus, equals: item.id)
    }
}
