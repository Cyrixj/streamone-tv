import SwiftUI

struct MediaLibraryView: View {
    @Environment(\.streamPalette) private var palette
    @StateObject private var viewModel: MediaLibraryViewModel
    let initialItemID: String?
    let initialResumeID: String?
    @State private var path: [MediaLibraryItem] = []
    @State private var lastOpenedID: String?
    @State private var handledInitialID: String?
    @State private var playbackRequest: MediaPlaybackRequest?
    @State private var pendingPlaylistReload = false
    @State private var showingPlaybackError = false
    @State private var playbackErrorMessage = ""
    @FocusState private var focusedItemID: String?
    @FocusState private var focusedCategoryID: String?

    init(kind: MediaLibraryKind, service: any XtreamServicing, initialItemID: String? = nil, initialResumeID: String? = nil) {
        _viewModel = StateObject(wrappedValue: MediaLibraryViewModel(kind: kind, service: service))
        self.initialItemID = initialItemID
        self.initialResumeID = initialResumeID
    }

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 18) {
                header
                HStack(alignment: .top, spacing: 24) {
                    categoryNavigation.streamNitPanel(palette.isStreamNit).frame(width: palette.isStreamNit ? 330 : 260)
                        .focusSection()
                    mediaContent.focusSection()
                }
            }
            .padding(.horizontal, 58).padding(.vertical, 24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationDestination(for: MediaLibraryItem.self) { item in
                MediaDetailView(viewModel: viewModel, item: item,
                    playMovie: { startMovie(item) }, playEpisode: { startEpisode(item, $0) })
            }
        }
        .onChange(of: path.count) { count in
            if count == 0 { focusedItemID = lastOpenedID }
        }
        .onAppear { if lastOpenedID == nil { focusedCategoryID = "__all__" } }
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
        .task(id: initialItemID) {
            await viewModel.load()
            if let id = initialItemID, handledInitialID != id, let item = viewModel.item(forID: id) {
                handledInitialID = id
                if let resumeID = initialResumeID, let record = viewModel.recentPlayback.first(where: { $0.mediaID == resumeID }) {
                    await resume(record)
                } else { open(item) }
            }
        }
        .alert("Playback unavailable", isPresented: $showingPlaybackError) {
            Button("OK", role: .cancel) {}
        } message: { Text(playbackErrorMessage) }
        .fullScreenCover(item: $playbackRequest, onDismiss: {
            viewModel.refreshPlaybackHistory()
            if pendingPlaylistReload { pendingPlaylistReload = false; Task { await reloadPlaylist() } }
        }) { request in
            PlaybackScreen(title: request.title, source: request.source,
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

    private func open(_ item: MediaLibraryItem) {
        lastOpenedID = item.id
        viewModel.select(item)
        path.append(item)
    }

    private func reloadPlaylist() async {
        await viewModel.reloadPlaylist()
        if let item = path.last, !viewModel.containsItem(item.id) { path = [] }
    }

    private var header: some View {
        HStack {
            StreamSectionHeading(title: viewModel.kind.title)
            Spacer()
            TextField("Search \(viewModel.kind.title.lowercased())", text: $viewModel.searchText)
                .textFieldStyle(.plain)
                .frame(width: 350, height: 50)
                .accessibilityIdentifier("\(viewModel.kind.rawValue)SearchField")
        }
    }

    @ViewBuilder private var recentShelf: some View {
        let items = viewModel.recentlyAddedIDs.compactMap { viewModel.item(forID: $0) }
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Recently Added").font(.headline)
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 12) {
                        ForEach(items) { item in
                            Button { open(item) } label: {
                                smallPoster(title: item.title, artwork: item.posterURL)
                            }
                            .buttonStyle(StreamFocusStyle(compact: true))
                            .accessibilityIdentifier("\(viewModel.kind.rawValue)-recent-\(item.id)")
                        }
                    }.padding(6)
                }
            }
        }
    }

    @ViewBuilder private var historyShelf: some View {
        if !viewModel.continueWatching.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Continue Watching").font(.headline)
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 12) {
                        ForEach(Array(viewModel.continueWatching.prefix(12))) { record in
                            Button { Task { await resume(record) } } label: {
                                let id = record.parentID ?? String(record.mediaID.dropFirst("movies:".count))
                                smallPoster(title: record.title, artwork: viewModel.item(forID: id)?.posterURL,
                                            progress: record.position / record.duration)
                            }.buttonStyle(StreamFocusStyle(compact: true))
                        }
                    }.padding(6)
                }
            }
        }
    }

    private func smallPoster(title: String, artwork: URL?, progress: Double? = nil) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            StreamArtwork(title: title, url: artwork)
                .frame(width: 120, height: 174).background(palette.raised)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(alignment: .bottomLeading) {
                    if let progress {
                        GeometryReader { geometry in
                            Capsule().fill(palette.accent)
                                .frame(width: geometry.size.width * min(1, max(0, progress)), height: 4)
                        }.frame(width: 120, height: 4)
                    }
                }
            Text(title).font(.caption.weight(.semibold)).lineLimit(2)
                .frame(width: 120, alignment: .leading)
        }
    }

    private var categoryNavigation: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Categories").font(.headline).foregroundStyle(StreamDesign.muted)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 7) {
                    categoryButton("All \(viewModel.kind.title)", id: "__all__",
                        selected: !viewModel.showingFavorites && viewModel.selectedCategoryID == nil) { viewModel.selectAll() }
                    categoryButton("Favourites", id: "__favorites__", selected: viewModel.showingFavorites) { viewModel.selectFavorites() }
                    ForEach(viewModel.categories) { category in
                        categoryButton(category.name, id: category.id, selected: viewModel.selectedCategoryID == category.id) {
                            viewModel.selectCategory(category)
                        }
                    }
                }.padding(6)
            }
        }
    }

    private func categoryButton(_ title: String, id: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).lineLimit(2).multilineTextAlignment(.leading)
                Spacer(minLength: 4)
                if selected { Image(systemName: "chevron.right").foregroundStyle(palette.accent) }
            }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        }
        .buttonStyle(StreamFocusStyle(compact: true))
        .focused($focusedCategoryID, equals: id)
        .accessibilityIdentifier("\(viewModel.kind.rawValue)-category-\(id)")
    }

    @ViewBuilder private var mediaContent: some View {
        if viewModel.isLoading && viewModel.page.totalCount == 0 {
            ProgressView("Loading \(viewModel.kind.title.lowercased())…").frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let error = viewModel.errorMessage, viewModel.page.totalCount == 0 {
            VStack { Text(error); Button("Retry") { Task { await viewModel.load() } } }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if viewModel.visibleItems.isEmpty {
            Text("No matching titles.").foregroundStyle(StreamDesign.muted)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 24) {
                    if viewModel.searchText.isEmpty && viewModel.selectedCategoryID == nil && !viewModel.showingFavorites {
                        recentShelf
                        historyShelf
                        Text("Browse \(viewModel.kind.title)").font(.headline)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 175), spacing: 16)], spacing: 18) {
                        ForEach(viewModel.visibleItems) { item in
                            MediaCardView(item: item, isFavorite: viewModel.isFavorite(item),
                                          focus: $focusedItemID) { open(item) }
                                .accessibilityIdentifier("\(viewModel.kind.rawValue)-item-\(item.id)")
                        }
                        if viewModel.page.number + 1 < viewModel.page.pageCount {
                            ProgressView().onAppear { viewModel.loadMore() }
                        }
                    }
                }.padding(8)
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
    @Environment(\.streamPalette) private var palette
    @EnvironmentObject private var themeArtwork: StreamThemeArtwork
    @AppStorage(StreamAppearance.storageKey) private var appearance = StreamAppearance.defaultValue
    @ObservedObject var viewModel: MediaLibraryViewModel
    let item: MediaLibraryItem
    let playMovie: () -> Void
    let playEpisode: (SeriesEpisode) -> Void
    @FocusState private var focusedControl: String?
    @State private var initialFocusSet = false

    private var backdrop: URL? { viewModel.selectedMovieDetails?.backdropURL ?? viewModel.seriesDetails?.backdropURL }
    private var movieProgress: PlaybackProgressRecord? {
        viewModel.recentPlayback.first { $0.mediaID == "movies:" + item.id && $0.remainingTime > 20 && $0.duration > 0 }
    }
    private var nextEpisode: SeriesEpisode? {
        let episodes = viewModel.selectedSeriesEpisodes
        if let record = viewModel.continueWatching.first(where: { $0.parentID == item.id }),
           let episode = episodes.first(where: { "series:" + $0.id == record.mediaID }) { return episode }
        return episodes.first { !viewModel.watchedEpisodeIDs.contains($0.id) }
    }
    private func episodeProgress(_ episode: SeriesEpisode) -> Double? {
        guard let record = viewModel.recentPlayback.first(where: { $0.mediaID == "series:" + episode.id }),
              record.duration > 0, record.remainingTime > 20 else { return nil }
        return min(1, max(0, record.position / record.duration))
    }
    private var metadata: String {
        let movie = viewModel.selectedMovieDetails
        let series = viewModel.seriesDetails
        return [movie?.genre ?? series?.genre ?? item.genre,
                movie?.releaseDate ?? series?.releaseDate ?? item.releaseDate,
                (movie?.rating ?? series?.rating ?? item.rating).map { "★ " + $0 },
                movie?.runtimeDisplay ?? item.runtime].compactMap { $0 }.joined(separator: "  ·  ")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                HStack(alignment: .top, spacing: 30) {
                    StreamArtwork(title: item.title, url: item.posterURL)
                        .frame(width: 220, height: 320).background(palette.raised)
                        .clipShape(RoundedRectangle(cornerRadius: 18))
                    VStack(alignment: .leading, spacing: 16) {
                        Text(item.title).font(palette.isStreamNit ? StreamNitStyle.font(50, bold: true) : .largeTitle.weight(.bold))
                            .accessibilityIdentifier("mediaDetailTitle")
                        if !metadata.isEmpty { Text(metadata).font(.callout.weight(.medium)).foregroundStyle(palette.accent) }
                        Text(viewModel.selectedMovieDetails?.plot ?? viewModel.seriesDetails?.plot ?? item.synopsis ?? "No description available.")
                            .font(.callout).foregroundStyle(StreamDesign.muted).lineLimit(5)
                        if let movieProgress {
                            ProgressView(value: min(1, movieProgress.position / movieProgress.duration)).tint(palette.accent)
                                .frame(maxWidth: 360)
                        }
                        HStack {
                            if viewModel.kind == .movies {
                                Button(movieProgress == nil ? "Play Movie" : "Resume Movie", action: playMovie)
                                    .accessibilityIdentifier("playMovieButton")
                                    .focused($focusedControl, equals: "play")
                            } else if let nextEpisode {
                                Button(viewModel.continueWatching.contains(where: { $0.parentID == item.id }) ? "Continue Watching" : "Play Next Episode") {
                                    playEpisode(nextEpisode)
                                }.focused($focusedControl, equals: "play")
                            }
                            Button(viewModel.isFavorite(item) ? "Remove Favourite" : "Add Favourite") { viewModel.toggleFavorite(item) }
                        }.buttonStyle(StreamFocusStyle())
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .streamNitPanel(palette.isStreamNit)
                if viewModel.isLoadingDetails { ProgressView("Loading details…") }
                else if let error = viewModel.detailsError {
                    Text(error).foregroundStyle(StreamDesign.muted)
                    Button("Retry Details") { viewModel.select(item) }.buttonStyle(StreamFocusStyle())
                }
                if viewModel.kind == .series, let details = viewModel.seriesDetails {
                    Text("Seasons").font(palette.isStreamNit ? StreamNitStyle.font(32, bold: true) : .headline)
                    ScrollView(.horizontal) {
                        LazyHStack {
                            ForEach(details.seasons) { season in
                                Button(season.name) { viewModel.selectSeason(season) }
                                    .buttonStyle(StreamFocusStyle(compact: true))
                                    .accessibilityIdentifier("season-\(season.number)")
                                    .focused($focusedControl, equals: "season-\(season.number)")
                            }
                        }.padding(6)
                    }
                    if let season = viewModel.selectedSeason {
                        Text("Episodes").font(palette.isStreamNit ? StreamNitStyle.font(32, bold: true) : .headline)
                        LazyVStack(alignment: .leading, spacing: 10) {
                            ForEach(season.episodes) { episode in
                                Button { playEpisode(episode) } label: {
                                    HStack(spacing: 16) {
                                        if let artwork = episode.artworkURL {
                                            ChannelLogoImage(url: artwork, fill: true)
                                                .frame(width: 130, height: 74).clipShape(RoundedRectangle(cornerRadius: 8))
                                        }
                                        VStack(alignment: .leading, spacing: 5) {
                                            Text("E\(episode.episodeNumber ?? episode.id)  \(episode.title)").font(.headline)
                                            if let plot = episode.plot { Text(plot).font(.caption).foregroundStyle(StreamDesign.muted).lineLimit(2) }
                                            if let progress = episodeProgress(episode) {
                                                ProgressView(value: progress).tint(palette.accent).frame(maxWidth: 280)
                                            }
                                        }
                                        Spacer()
                                        if viewModel.watchedEpisodeIDs.contains(episode.id) { Image(systemName: "checkmark.circle.fill") }
                                        else { Image(systemName: "play.fill") }
                                    }.frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .buttonStyle(StreamFocusStyle(compact: true))
                                .accessibilityIdentifier("episode-\(episode.id)")
                                .focused($focusedControl, equals: "episode-\(episode.id)")
                            }
                        }
                    }
                }
            }
            .padding(58).frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(alignment: .topTrailing) {
            if let backdrop {
                ChannelLogoImage(url: backdrop, fill: true, maximumPixelSize: 1200)
                    .frame(width: 820, height: 380).clipped()
                    .overlay {
                        LinearGradient(colors: [palette.background, palette.background.opacity(0.72), palette.background.opacity(0.18)],
                                       startPoint: .leading, endPoint: .trailing)
                    }.allowsHitTesting(false)
            }
        }
        .background(StreamBackdrop())
        .task(id: StreamArtworkSelection(url: backdrop ?? item.posterURL, appearance: appearance)) {
            await themeArtwork.update(url: backdrop ?? item.posterURL,
                                      enabled: StreamAppearance.resolve(appearance) == .adaptive)
        }
        .onAppear { setInitialFocus() }
        .onChange(of: viewModel.selectedSeasonNumber) { _ in setInitialFocus() }
    }

    private func setInitialFocus() {
        guard !initialFocusSet else { return }
        if viewModel.kind == .movies { focusedControl = "play"; initialFocusSet = true }
        else if let season = viewModel.selectedSeasonNumber {
            focusedControl = "season-\(season)"; initialFocusSet = true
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
    @Environment(\.streamPalette) private var palette
    let item: MediaLibraryItem
    let isFavorite: Bool
    let focus: FocusState<String?>.Binding
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            VStack(alignment: .leading, spacing: 9) {
                StreamArtwork(title: item.title, url: item.posterURL)
                    .frame(height: 245).frame(maxWidth: .infinity)
                    .background(palette.raised).clipShape(RoundedRectangle(cornerRadius: 12))
                HStack(alignment: .top) {
                    Text(item.title).font(.callout.weight(.semibold)).lineLimit(2)
                    Spacer(minLength: 0)
                    if isFavorite { Image(systemName: "star.fill").foregroundStyle(palette.accent) }
                }
            }
        }
        .buttonStyle(StreamFocusStyle(compact: true))
        .focused(focus, equals: item.id)
    }
}
