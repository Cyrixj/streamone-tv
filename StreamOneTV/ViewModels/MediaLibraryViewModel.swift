import Foundation
import Combine

enum MediaLibraryKind: String, Equatable, Sendable {
    case movies
    case series

    var title: String { self == .movies ? "Movies" : "Series" }
}

struct MediaLibraryItem: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let posterURL: URL?
    let categoryID: String?
    let synopsis: String?
    let releaseDate: String?
    let rating: String?
    let genre: String?
    let runtime: String?
    let director: String?
    let cast: String?
}

@MainActor
final class MediaLibraryViewModel: ObservableObject {
    @Published private(set) var categories: [LiveCategory] = []
    @Published private(set) var visibleItems: [MediaLibraryItem] = []
    @Published private(set) var page = LibraryPage()
    @Published private(set) var selectedItem: MediaLibraryItem?
    @Published private(set) var selectedMovieDetails: VODMovie?
    @Published private(set) var seriesDetails: SeriesDetails?
    @Published private(set) var selectedSeriesEpisodes: [SeriesEpisode] = []
    @Published private(set) var selectedSeasonNumber: String?
    @Published private(set) var favoriteIDs: Set<String>
    @Published private(set) var recentPlayback: [PlaybackProgressRecord] = []
    @Published private(set) var watchedEpisodeIDs: Set<String> = []
    @Published private(set) var recentlyAddedIDs: [String] = []
    @Published private(set) var isLoading = false
    @Published private(set) var isLoadingDetails = false
    @Published private(set) var detailsError: String?
    @Published private(set) var errorMessage: String?
    @Published var selectedCategoryID: String?
    @Published var showingFavorites = false
    @Published var searchText = "" {
        didSet { scheduleSearchUpdate() }
    }

    let kind: MediaLibraryKind
    let accountScope: String
    private let service: any XtreamServicing
    private let favoritesStore: FavoritesStore
    private let lastCategoryKey: String
    private var index = LiveChannelIndex(channels: [])
    private var itemByID: [String: MediaLibraryItem] = [:]
    private var movieByID: [String: VODMovie] = [:]
    private var seriesByID: [String: TVSeries] = [:]
    private var searchTask: Task<Void, Never>?
    private var detailsTask: Task<Void, Never>?
    private var hasLoaded = false
    private var playlistReloadPending = false

    init(kind: MediaLibraryKind, service: any XtreamServicing) {
        self.kind = kind
        self.service = service
        accountScope = service.accountScope
        lastCategoryKey = "StreamOneTV.\(kind.rawValue).lastCategory.v1.\(service.accountScope)"
        favoritesStore = FavoritesStore(accountScope: service.accountScope, namespace: kind.rawValue)
        favoriteIDs = favoritesStore.load()
        selectedCategoryID = UserDefaults.standard.string(forKey: lastCategoryKey)
        refreshPlaybackHistory()
    }

    var continueWatching: [PlaybackProgressRecord] {
        recentPlayback.filter { $0.duration > 0 && $0.remainingTime > 20 && isActiveHistory($0) }
    }

    var recentlyWatched: [PlaybackProgressRecord] {
        recentPlayback.filter { $0.duration > 0 && $0.remainingTime <= 20 && isActiveHistory($0) }
    }

    private func isActiveHistory(_ record: PlaybackProgressRecord) -> Bool {
        guard hasLoaded else { return false }
        if kind == .series { return record.parentID.map { itemByID[$0] != nil } ?? false }
        guard record.mediaID.hasPrefix("movies:") else { return false }
        return itemByID[String(record.mediaID.dropFirst("movies:".count))] != nil
    }

    func load() async {
        guard !isLoading, !hasLoaded else { return }
        isLoading = true
        errorMessage = nil
        defer {
            isLoading = false
            if playlistReloadPending {
                playlistReloadPending = false
                Task { await reloadPlaylist() }
            }
        }
        do {
            let loadedItems: [MediaLibraryItem]
            switch kind {
            case .movies:
                categories = try await service.fetchVODCategories()
                let movies = try await service.fetchVODMovies(categoryID: nil)
                let (movieIndex, mediaItems, recentIDs) = await Task.detached(priority: .userInitiated) {
                    let index = Dictionary(movies.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                    let items = movies.map {
                        MediaLibraryItem(id: $0.id, title: $0.name, posterURL: $0.posterURL, categoryID: $0.categoryID, synopsis: $0.plot, releaseDate: $0.releaseDate, rating: $0.rating, genre: $0.genre, runtime: $0.runtimeDisplay, director: $0.director, cast: $0.cast)
                    }
                    return (index, items, recentMediaIDs(movies, id: { $0.id }, date: { $0.addedAt }))
                }.value
                movieByID = movieIndex
                loadedItems = mediaItems
                recentlyAddedIDs = recentIDs
            case .series:
                categories = try await service.fetchSeriesCategories()
                let series = try await service.fetchSeries(categoryID: nil)
                let (seriesIndex, mediaItems, recentIDs) = await Task.detached(priority: .userInitiated) {
                    let index = Dictionary(series.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                    let items = series.map {
                        MediaLibraryItem(id: $0.id, title: $0.name, posterURL: $0.posterURL, categoryID: $0.categoryID, synopsis: $0.plot, releaseDate: nil, rating: nil, genre: nil, runtime: nil, director: nil, cast: nil)
                    }
                    return (index, items, recentMediaIDs(series, id: { $0.id }, date: { $0.addedAt }))
                }.value
                seriesByID = seriesIndex
                loadedItems = mediaItems
                recentlyAddedIDs = recentIDs
            }
            if let selectedCategoryID, !categories.contains(where: { $0.id == selectedCategoryID }) {
                self.selectedCategoryID = nil
                UserDefaults.standard.removeObject(forKey: lastCategoryKey)
            }
            let (itemIndex, itemSearchIndex) = await Task.detached(priority: .userInitiated) {
                let byID = Dictionary(loadedItems.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                let channels = loadedItems.map { LiveChannel(id: $0.id, name: $0.title, logoURL: $0.posterURL, categoryID: $0.categoryID) }
                return (byID, LiveChannelIndex(channels: channels))
            }.value
            itemByID = itemIndex
            index = itemSearchIndex
            updateVisibleItems()
            hasLoaded = true
        } catch is CancellationError {
            return
        } catch let error as XtreamAPIError {
            errorMessage = error.localizedDescription
        } catch {
            errorMessage = XtreamAPIError.connectionFailed.localizedDescription
        }
    }

    func reloadPlaylist() async {
        guard !isLoading else { playlistReloadPending = true; return }
        hasLoaded = false
        favoriteIDs = favoritesStore.load()
        await load()
    }

    func containsItem(_ id: String) -> Bool { itemByID[id] != nil }

    func selectAll() {
        selectedCategoryID = nil
        showingFavorites = false
        updateVisibleItems()
    }

    func selectFavorites() {
        selectedCategoryID = nil
        showingFavorites = true
        updateVisibleItems()
    }

    func selectCategory(_ category: LiveCategory) {
        selectedCategoryID = category.id
        showingFavorites = false
        UserDefaults.standard.set(category.id, forKey: lastCategoryKey)
        updateVisibleItems()
    }

    func select(_ item: MediaLibraryItem?) {
        selectedItem = item
        selectedMovieDetails = nil
        seriesDetails = nil
        selectedSeriesEpisodes = []
        selectedSeasonNumber = nil
        detailsError = nil
        detailsTask?.cancel()
        isLoadingDetails = false
        guard let item else { return }
        isLoadingDetails = true
        detailsTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.selectedItem?.id == item.id { self.isLoadingDetails = false }
            }
            do {
                switch self.kind {
                case .movies:
                    let details = try await self.service.fetchVODDetails(movieID: item.id)
                    guard !Task.isCancelled, self.selectedItem?.id == item.id else { return }
                    self.selectedMovieDetails = details
                case .series:
                    let details = try await self.service.fetchSeriesDetails(seriesID: item.id)
                    guard !Task.isCancelled, self.selectedItem?.id == item.id else { return }
                    self.seriesDetails = details
                    self.selectedSeriesEpisodes = details.seasons.flatMap { $0.episodes }
                    self.selectedSeasonNumber = details.seasons.first?.number
                }
            } catch is CancellationError {
                return
            } catch {
                if !Task.isCancelled, self.selectedItem?.id == item.id {
                    self.detailsError = "Details could not be loaded. Try again."
                }
            }
        }
    }

    var selectedSeason: SeriesSeason? {
        seriesDetails?.seasons.first(where: { $0.number == selectedSeasonNumber })
    }

    func selectSeason(_ season: SeriesSeason) {
        selectedSeasonNumber = season.number
    }

    func movePage(to number: Int) {
        guard page.move(to: number) else { return }
        publishPage()
    }

    func loadMore() {
        guard page.move(to: page.number + 1) else { return }
        visibleItems.append(contentsOf: page.currentPositions.compactMap { index.channel(at: $0).flatMap { itemByID[$0.id] } })
    }

    func item(forID id: String) -> MediaLibraryItem? { itemByID[id] }

    func toggleFavorite(_ item: MediaLibraryItem) {
        if favoriteIDs.contains(item.id) { favoriteIDs.remove(item.id) }
        else { favoriteIDs.insert(item.id) }
        favoritesStore.save(favoriteIDs)
        updateVisibleItems()
        if showingFavorites, selectedItem?.id == item.id, !favoriteIDs.contains(item.id) {
            select(visibleItems.first)
        }
    }

    func isFavorite(_ item: MediaLibraryItem) -> Bool { favoriteIDs.contains(item.id) }

    func clearSavedFavorites() {
        favoritesStore.delete()
        favoriteIDs.removeAll()
        updateVisibleItems()
        if showingFavorites { select(visibleItems.first) }
    }

    func refreshFavorites() {
        favoriteIDs = favoritesStore.load()
        if showingFavorites { updateVisibleItems() }
    }

    func reloadSavedLocalData() {
        favoriteIDs = favoritesStore.load()
        refreshPlaybackHistory()
        selectedCategoryID = UserDefaults.standard.string(forKey: lastCategoryKey)
        showingFavorites = false
        updateVisibleItems()
    }

    func refreshPlaybackHistory() {
        recentPlayback = PlaybackProgressStore(accountScope: accountScope).records()
            .filter { $0.kind == kind.rawValue }
        watchedEpisodeIDs = Set(recentPlayback.compactMap { record in
            guard record.kind == "series", record.remainingTime <= 20, record.mediaID.hasPrefix("series:") else { return nil }
            return String(record.mediaID.dropFirst("series:".count))
        })
    }

    func playbackSource(for item: MediaLibraryItem, episode: SeriesEpisode? = nil) throws -> PlaybackSource? {
        switch kind {
        case .movies:
            guard let movie = movieByID[item.id] else { return nil }
            let original = try service.vodPlaybackSource(for: movie)?.urls ?? []
            var urls: [URL] = []
            if selectedItem?.id == item.id, let details = selectedMovieDetails, details.id == movie.id {
                // Detail responses sometimes omit the container or direct URL.
                // Keep the catalogue stream available as a sequential fallback.
                urls += try service.vodPlaybackSource(for: details)?.urls ?? []
            }
            urls += original
            return urls.isEmpty ? nil : PlaybackSource(urls: urls)
        case .series:
            guard let episode else { return nil }
            return try service.episodePlaybackSource(for: episode)
        }
    }

    func playbackSource(for record: PlaybackProgressRecord) async throws -> PlaybackSource? {
        switch kind {
        case .movies:
            guard record.mediaID.hasPrefix("movies:") else { return nil }
            let movieID = String(record.mediaID.dropFirst("movies:".count))
            guard let movie = movieByID[movieID] else { return nil }
            return try service.vodPlaybackSource(for: movie)
        case .series:
            guard record.mediaID.hasPrefix("series:"), let seriesID = record.parentID else { return nil }
            let episodeID = String(record.mediaID.dropFirst("series:".count))
            let details: SeriesDetails
            if selectedItem?.id == seriesID, let seriesDetails {
                details = seriesDetails
            } else {
                details = try await service.fetchSeriesDetails(seriesID: seriesID)
                selectedItem = itemByID[seriesID]
                seriesDetails = details
                selectedSeriesEpisodes = details.seasons.flatMap { $0.episodes }
                selectedSeasonNumber = details.seasons.first?.number
            }
            guard let episode = details.seasons.flatMap({ $0.episodes }).first(where: { $0.id == episodeID }) else { return nil }
            return try service.episodePlaybackSource(for: episode)
        }
    }

    func playbackQueueItem(at index: Int, seriesID: String) -> PlaybackQueueItem? {
        guard selectedItem?.id == seriesID, selectedSeriesEpisodes.indices.contains(index) else { return nil }
        let episode = selectedSeriesEpisodes[index]
        guard let source = try? service.episodePlaybackSource(for: episode) else { return nil }
        return PlaybackQueueItem(
            id: episode.id,
            title: "\(selectedItem?.title ?? "Series") · \(episode.title)",
            source: source,
            progressID: "series:\(episode.id)",
            parentID: seriesID,
            kind: "series",
            resumeEnabled: true
        )
    }

    func playbackQueueIndex(for episode: SeriesEpisode) -> Int {
        selectedSeriesEpisodes.firstIndex(where: { $0.id == episode.id }) ?? 0
    }

    private func scheduleSearchUpdate() {
        searchTask?.cancel()
        searchTask = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 250_000_000) } catch { return }
            guard !Task.isCancelled, let self else { return }
            self.searchTask = nil
            self.updateVisibleItems()
        }
    }

    private func updateVisibleItems() {
        searchTask?.cancel()
        let index = self.index
        let category = showingFavorites ? nil : selectedCategoryID
        let favorites = showingFavorites ? favoriteIDs : nil
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if query.isEmpty {
            page.reset(index.matchingPositions(categoryID: category, favoriteIDs: favorites))
            publishPage()
        } else {
            searchTask = Task { [weak self] in
                let work = Task.detached(priority: .userInitiated) {
                    index.matchingPositions(categoryID: category, favoriteIDs: favorites, query: query)
                }
                let positions = await withTaskCancellationHandler(operation: { await work.value }, onCancel: { work.cancel() })
                guard let self, !Task.isCancelled else { return }
                self.page.reset(positions)
                self.publishPage()
            }
        }
    }

    private func publishPage() {
        visibleItems = page.currentPositions.compactMap { index.channel(at: $0).flatMap { itemByID[$0.id] } }
    }
}

private func recentMediaIDs<T>(_ items: [T], id: (T) -> String, date: (T) -> Date?) -> [String] {
    var recent: [(String, Date)] = []
    for item in items {
        guard let added = date(item) else { continue }
        recent.append((id(item), added))
        if recent.count >= 48 {
            recent.sort { $0.1 > $1.1 }
            recent.removeLast(recent.count - 24)
        }
    }
    return recent.sorted { $0.1 > $1.1 }.prefix(24).map { $0.0 }
}
