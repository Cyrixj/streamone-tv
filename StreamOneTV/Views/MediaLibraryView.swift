import SwiftUI

struct MediaLibraryView: View {
    @StateObject private var viewModel: MediaLibraryViewModel

    @State private var playbackRequest: MediaPlaybackRequest?
    @State private var showingPlaybackError = false
    @State private var playbackErrorMessage = ""
    @State private var showingClearFavorites = false
    @State private var showingSeasonPicker = false
    @FocusState private var focusedCategory: String?

    init(kind: MediaLibraryKind, service: any XtreamServicing) {
        _viewModel = StateObject(wrappedValue: MediaLibraryViewModel(kind: kind, service: service))
    }

    private let columns = [GridItem(.adaptive(minimum: 220), spacing: 18)]

    var body: some View {
        VStack(spacing: 16) {
            header
            if viewModel.searchText.isEmpty && (!viewModel.continueWatching.isEmpty || !viewModel.recentlyWatched.isEmpty) {
                watchHistory
            }
            HStack(alignment: .top, spacing: 24) {
                categoryNavigation.frame(width: 310)
                mediaContent
            }
            detailPanel.frame(height: 170)
        }
        .padding(.horizontal, 58)
        .padding(.vertical, 26)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.gradient)
        .onAppear { focusedCategory = viewModel.selectedCategoryID ?? "__all__" }
        .onReceive(NotificationCenter.default.publisher(for: .streamOneAccountDataCleared)) { notification in
            guard notification.object as? String == viewModel.accountScope else { return }
            viewModel.reloadSavedLocalData()
        }
        .onReceive(NotificationCenter.default.publisher(for: .streamOnePlaybackHistoryUpdated)) { notification in
            guard notification.object as? String == viewModel.accountScope else { return }
            viewModel.refreshPlaybackHistory()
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
        .confirmationDialog("Choose a Season", isPresented: $showingSeasonPicker, titleVisibility: .visible) {
            ForEach(viewModel.seriesDetails?.seasons ?? []) { season in
                Button(season.name) { viewModel.selectSeason(season) }
            }
        }
        .fullScreenCover(item: $playbackRequest, onDismiss: { viewModel.refreshPlaybackHistory() }) { request in
            PlaybackScreen(
                title: request.title,
                streamURL: request.url,
                progressStore: PlaybackProgressStore(accountScope: request.accountScope),
                progressID: request.progressID,
                progressParentID: request.parentID,
                progressKind: request.progressKind,
                resumeEnabled: request.resumeEnabled,
                queueCount: request.queueCount,
                queueItemLabel: "Episode",
                initialQueueIndex: request.queueIndex,
                queueItemAtIndex: { index in
                    guard let parentID = request.parentID else { return nil }
                    return viewModel.playbackQueueItem(at: index, seriesID: parentID)
                }
            ) {
                playbackRequest = nil
            }
        }
    }

    private var header: some View {
        HStack {
            Text(viewModel.kind.title)
                .font(.title.weight(.bold))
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
                historyShelf("Continue Watching", records: viewModel.continueWatching, completed: false)
            }
            if !viewModel.recentlyWatched.isEmpty {
                historyShelf("Recently Watched", records: viewModel.recentlyWatched, completed: true)
            }
        }
    }

    private func historyShelf(_ title: String, records: [PlaybackProgressRecord], completed: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            ScrollView(.horizontal) {
                HStack(spacing: 10) {
                    ForEach(records) { record in
                        Button {
                            Task { await resume(record) }
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(record.title).lineLimit(1)
                                Text(completed ? "Watched · Play again" : "\(Int(record.position / 60)) min watched · \(Int(record.remainingTime / 60)) min left")
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                            .frame(width: 250, alignment: .leading)
                            .padding(10)
                            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("\(completed ? "recentlyWatched" : "continueWatching")-\(record.mediaID)")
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
                VStack(spacing: 7) {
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
                Text(title).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                if selected { Image(systemName: "chevron.right") }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(minHeight: 46)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(selected ? Color.blue.opacity(0.28) : Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
        .focused($focusedCategory, equals: id)
        .accessibilityIdentifier("\(viewModel.kind.rawValue)-category-\(id)")
    }

    @ViewBuilder
    private var mediaContent: some View {
        if viewModel.isLoading && viewModel.items.isEmpty {
            VStack(spacing: 14) { ProgressView(); Text("Loading \(viewModel.kind.title.lowercased())…").foregroundStyle(.secondary) }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let error = viewModel.errorMessage, viewModel.items.isEmpty {
            VStack(spacing: 16) {
                Image(systemName: "wifi.exclamationmark").font(.largeTitle).foregroundStyle(.orange)
                Text(error).font(.title3).multilineTextAlignment(.center)
                Button("Retry") { Task { await viewModel.load() } }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if viewModel.visibleItems.isEmpty {
            VStack(spacing: 14) {
                Image(systemName: "rectangle.stack").font(.largeTitle).foregroundStyle(.secondary)
                Text("No \(viewModel.kind.title)").font(.title2.weight(.semibold))
                Text(emptyResultsMessage).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 20) {
                    ForEach(viewModel.visibleItems) { item in mediaCard(item) }
                }
                .padding(8)
            }
            .accessibilityIdentifier("\(viewModel.kind.rawValue)Grid")
        }
    }

    private var emptyResultsMessage: String {
        if !viewModel.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "No results match your search." }
        if viewModel.showingFavorites { return "Mark a title as a favourite to find it here." }
        return "This category does not contain any titles."
    }

    private func mediaCard(_ item: MediaLibraryItem) -> some View {
        MediaCardView(item: item, isFavorite: viewModel.isFavorite(item)) {
            viewModel.select(item)
        }
        .accessibilityIdentifier("\(viewModel.kind.rawValue)-item-\(item.id)")
    }

    private var detailPanel: some View {
        HStack(spacing: 20) {
            VStack(alignment: .leading, spacing: 5) {
                Text(viewModel.kind == .movies ? "MOVIE DETAILS" : "SERIES DETAILS")
                    .font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                Text(viewModel.selectedItem?.title ?? "Choose a title")
                    .font(.headline.weight(.semibold)).lineLimit(1)
                    .accessibilityIdentifier("selectedMediaTitle")
                Text(detailSummary)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                if let metadata = selectedMetadata {
                    Text(metadata).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if let item = viewModel.selectedItem {
                Button {
                    viewModel.toggleFavorite(item)
                } label: {
                    Label(viewModel.isFavorite(item) ? "Remove Favourite" : "Add Favourite", systemImage: viewModel.isFavorite(item) ? "star.slash" : "star")
                }
                .accessibilityIdentifier("mediaFavoriteButton")

                if viewModel.kind == .movies {
                    Button { startMovie(item) } label: { Label("Play Movie", systemImage: "play.fill") }
                        .accessibilityIdentifier("playMovieButton")
                } else if viewModel.isLoadingDetails {
                    ProgressView().accessibilityLabel("Loading seasons and episodes")
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 18))
        .overlay(alignment: .bottom) {
            if viewModel.kind == .series, let season = viewModel.selectedSeason, !season.episodes.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 10) {
                        if (viewModel.seriesDetails?.seasons.count ?? 0) > 1 {
                            Button(season.name) {
                                showingSeasonPicker = true
                            }
                            .accessibilityIdentifier("seasonPickerButton")
                        }
                        ForEach(season.episodes) { episode in
                            Button {
                                if let item = viewModel.selectedItem { startEpisode(item, episode) }
                            } label: {
                                HStack(spacing: 5) {
                                    if viewModel.watchedEpisodeIDs.contains(episode.id) {
                                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                                    }
                                    Text("E\(episode.episodeNumber ?? episode.id) · \(episode.title)").lineLimit(1)
                                }
                            }
                            .accessibilityIdentifier("episode-\(episode.id)")
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 8)
                }
                .frame(height: 54)
            }
        }
    }

    private var detailSummary: String {
        guard let item = viewModel.selectedItem else { return "Select a title to view its details." }
        return viewModel.selectedMovieDetails?.plot ?? viewModel.seriesDetails?.plot ?? item.synopsis ?? "Provider details are unavailable."
    }

    private var selectedMetadata: String? {
        guard let item = viewModel.selectedItem else { return nil }
        let selected = viewModel.selectedMovieDetails
        return [selected?.runtimeDisplay ?? item.runtime, selected?.releaseDate ?? item.releaseDate, selected?.genre ?? item.genre, selected?.rating ?? item.rating.map { "★ \($0)" }, selected?.director, selected?.cast]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: "  ·  ")
    }

    private func startMovie(_ item: MediaLibraryItem) {
        do {
            guard let url = try viewModel.playbackURL(for: item) else {
                playbackErrorMessage = "This provider did not include a playable movie stream."
                showingPlaybackError = true
                return
            }
            playbackRequest = MediaPlaybackRequest(title: item.title, url: url, accountScope: viewModel.accountScope, progressID: "movies:\(item.id)", parentID: nil, progressKind: "movies", resumeEnabled: true, queueIndex: 0, queueCount: 0)
        } catch {
            playbackErrorMessage = "This provider did not include a playable movie stream."
            showingPlaybackError = true
        }
    }

    private func startEpisode(_ item: MediaLibraryItem, _ episode: SeriesEpisode) {
        do {
            guard let url = try viewModel.playbackURL(for: item, episode: episode) else {
                playbackErrorMessage = "This provider did not include a playable episode stream."
                showingPlaybackError = true
                return
            }
            playbackRequest = MediaPlaybackRequest(title: "\(item.title) · \(episode.title)", url: url, accountScope: viewModel.accountScope, progressID: "series:\(episode.id)", parentID: item.id, progressKind: "series", resumeEnabled: true, queueIndex: viewModel.playbackQueueIndex(for: episode), queueCount: viewModel.selectedSeriesEpisodes.count)
        } catch {
            playbackErrorMessage = "This provider did not include a playable episode stream."
            showingPlaybackError = true
        }
    }

    private func resume(_ record: PlaybackProgressRecord) async {
        do {
            guard let url = try await viewModel.playbackURL(for: record) else {
                playbackErrorMessage = "This provider did not include a playable stream for this saved item."
                showingPlaybackError = true
                return
            }
            playbackRequest = MediaPlaybackRequest(
                title: record.title,
                url: url,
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

private struct MediaPlaybackRequest: Identifiable {
    let id = UUID()
    let title: String
    let url: URL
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
    let select: () -> Void
    @FocusState private var isFocused: Bool

    var body: some View {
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
            .scaleEffect(isFocused ? 1.018 : 1)
            .animation(.easeOut(duration: 0.12), value: isFocused)
        }
        .buttonStyle(.plain)
        .focused($isFocused)
    }
}
