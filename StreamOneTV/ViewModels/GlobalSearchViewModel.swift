import Foundation
import Combine

enum GlobalSearchKind: String, CaseIterable, Hashable, Sendable {
    case liveTV = "Live TV"
    case movies = "Movies"
    case series = "Series"
}

enum GlobalSearchFilter: String, CaseIterable, Hashable, Sendable {
    case all = "All"
    case liveTV = "Live TV"
    case movies = "Movies"
    case series = "Series"

    func includes(_ kind: GlobalSearchKind) -> Bool {
        self == .all || rawValue == kind.rawValue
    }
}

struct GlobalSearchResult: Identifiable, Hashable, Sendable {
    let id: String
    let providerID: String
    let kind: GlobalSearchKind
    let title: String
    let posterURL: URL?
    let categoryKey: String?
    let synopsis: String?
    let metadata: String?
}

struct GlobalSearchCategory: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let kind: GlobalSearchKind

    var key: String { id }
}

private struct GlobalSearchSnapshot: Sendable {
    let liveByID: [String: LiveChannel]
    let movieByID: [String: VODMovie]
    let resultByID: [String: GlobalSearchResult]
    let categories: [GlobalSearchCategory]
    let index: LiveChannelIndex
}

@MainActor
final class GlobalSearchViewModel: ObservableObject {
    @Published var searchText = "" {
        didSet { scheduleSearchUpdate() }
    }
    @Published var selectedFilter: GlobalSearchFilter = .all {
        didSet {
            if let selectedCategoryKey,
               let category = categories.first(where: { $0.key == selectedCategoryKey }),
               selectedFilter != .all,
               selectedFilter.rawValue != category.kind.rawValue {
                self.selectedCategoryKey = nil
            }
            updateResults()
        }
    }
    @Published var selectedCategoryKey: String? {
        didSet { updateResults() }
    }
    @Published private(set) var categories: [GlobalSearchCategory] = []
    @Published private(set) var visibleResults: [GlobalSearchResult] = []
    @Published private(set) var selectedResult: GlobalSearchResult?
    @Published private(set) var selectedMovieDetails: VODMovie?
    @Published private(set) var selectedSeriesDetails: SeriesDetails?
    @Published private(set) var selectedSeriesEpisodes: [SeriesEpisode] = []
    @Published private(set) var isLoading = false
    @Published private(set) var isLoadingDetails = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var recentSearches: [String]
    @Published private(set) var watchedEpisodeIDs: Set<String> = []

    private let service: any XtreamServicing
    let accountScope: String
    private let recentSearchKey: String
    private var resultByID: [String: GlobalSearchResult] = [:]
    private var liveByID: [String: LiveChannel] = [:]
    private var movieByID: [String: VODMovie] = [:]
    private var index = LiveChannelIndex(channels: [])
    private var searchTask: Task<Void, Never>?
    private var detailsTask: Task<Void, Never>?
    private var hasLoaded = false

    init(service: any XtreamServicing) {
        self.service = service
        accountScope = service.accountScope
        recentSearchKey = "StreamOneTV.recentSearches.v1.\(service.accountScope)"
        recentSearches = UserDefaults.standard.stringArray(forKey: recentSearchKey) ?? []
        refreshPlaybackHistory()
    }

    var availableCategories: [GlobalSearchCategory] {
        categories.filter { selectedFilter == .all || selectedFilter.rawValue == $0.kind.rawValue }
    }

    func load() async {
        guard !isLoading, !hasLoaded else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        async let liveTask = (try? await service.fetchLiveStreams(categoryID: nil)) ?? []
        async let movieTask = (try? await service.fetchVODMovies(categoryID: nil)) ?? []
        async let seriesTask = (try? await service.fetchSeries(categoryID: nil)) ?? []
        async let liveCategoryTask = (try? await service.fetchLiveCategories()) ?? []
        async let movieCategoryTask = (try? await service.fetchVODCategories()) ?? []
        async let seriesCategoryTask = (try? await service.fetchSeriesCategories()) ?? []

        let (live, movies, series, liveCategories, movieCategories, seriesCategories) = await (
            liveTask, movieTask, seriesTask, liveCategoryTask, movieCategoryTask, seriesCategoryTask
        )

        let snapshot = await Task.detached(priority: .userInitiated) {
            let liveByID = Dictionary(live.map { ("live:\($0.id)", $0) }, uniquingKeysWith: { first, _ in first })
            let movieByID = Dictionary(movies.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let liveResults = live.map {
                GlobalSearchResult(id: "live:\($0.id)", providerID: $0.id, kind: .liveTV, title: $0.name, posterURL: $0.logoURL, categoryKey: $0.categoryID.map { "Live TV:\($0)" }, synopsis: nil, metadata: $0.channelNumber.map { "Channel \($0)" })
            }
            let movieResults = movies.map {
                GlobalSearchResult(id: "movie:\($0.id)", providerID: $0.id, kind: .movies, title: $0.name, posterURL: $0.posterURL, categoryKey: $0.categoryID.map { "Movies:\($0)" }, synopsis: $0.plot, metadata: [$0.runtimeDisplay, $0.releaseDate, $0.genre, $0.rating.map { "★ \($0)" }, $0.director, $0.cast].compactMap { $0 }.joined(separator: " · "))
            }
            let seriesResults = series.map {
                GlobalSearchResult(id: "series:\($0.id)", providerID: $0.id, kind: .series, title: $0.name, posterURL: $0.posterURL, categoryKey: $0.categoryID.map { "Series:\($0)" }, synopsis: $0.plot, metadata: nil)
            }
            let allResults = liveResults + movieResults + seriesResults
            let resultByID = Dictionary(allResults.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let categories = (liveCategories.map { GlobalSearchCategory(id: "Live TV:\($0.id)", name: $0.name, kind: .liveTV) }
                + movieCategories.map { GlobalSearchCategory(id: "Movies:\($0.id)", name: $0.name, kind: .movies) }
                + seriesCategories.map { GlobalSearchCategory(id: "Series:\($0.id)", name: $0.name, kind: .series) })
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            let searchChannels = allResults.map {
                LiveChannel(id: $0.id, name: $0.title, logoURL: $0.posterURL, categoryID: $0.categoryKey)
            }
            return GlobalSearchSnapshot(
                liveByID: liveByID,
                movieByID: movieByID,
                resultByID: resultByID,
                categories: categories,
                index: LiveChannelIndex(channels: searchChannels)
            )
        }.value
        liveByID = snapshot.liveByID
        movieByID = snapshot.movieByID
        resultByID = snapshot.resultByID
        categories = snapshot.categories
        index = snapshot.index
        updateResults()
        hasLoaded = true
        if resultByID.isEmpty { errorMessage = "No searchable titles were returned by the provider." }
    }

    func selectCategory(_ category: GlobalSearchCategory?) {
        selectedCategoryKey = category?.key
    }

    func useRecentSearch(_ query: String) {
        searchText = query
    }

    func recordSearch() {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        recentSearches.removeAll { $0.compare(query, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
        recentSearches.insert(query, at: 0)
        if recentSearches.count > 10 { recentSearches = Array(recentSearches.prefix(10)) }
        UserDefaults.standard.set(recentSearches, forKey: recentSearchKey)
    }

    func reloadRecentSearches() {
        recentSearches = UserDefaults.standard.stringArray(forKey: recentSearchKey) ?? []
    }

    func refreshPlaybackHistory() {
        watchedEpisodeIDs = Set(PlaybackProgressStore(accountScope: accountScope).records().compactMap { record in
            guard record.kind == "series", record.remainingTime <= 20, record.mediaID.hasPrefix("series:") else { return nil }
            return String(record.mediaID.dropFirst("series:".count))
        })
    }

    func select(_ result: GlobalSearchResult?) {
        selectedResult = result
        selectedMovieDetails = nil
        selectedSeriesDetails = nil
        selectedSeriesEpisodes = []
        detailsTask?.cancel()
        guard let result else { return }
        detailsTask = Task { [weak self] in
            guard let self else { return }
            self.isLoadingDetails = true
            defer { self.isLoadingDetails = false }
            do {
                switch result.kind {
                case .liveTV: break
                case .movies:
                    let movie = try await self.service.fetchVODDetails(movieID: result.providerID)
                    guard self.selectedResult?.id == result.id else { return }
                    self.selectedMovieDetails = movie
                case .series:
                    let details = try await self.service.fetchSeriesDetails(seriesID: result.providerID)
                    guard self.selectedResult?.id == result.id else { return }
                    self.selectedSeriesDetails = details
                    self.selectedSeriesEpisodes = details.seasons.flatMap { $0.episodes }
                }
            } catch is CancellationError {
                return
            } catch {
                // Search summaries remain available if an on-demand detail request fails.
            }
        }
    }

    func playbackURL(for result: GlobalSearchResult, episode: SeriesEpisode? = nil) throws -> URL? {
        switch result.kind {
        case .liveTV:
            guard let channel = liveByID[result.id] else { return nil }
            return try service.liveStreamURL(for: channel)
        case .movies:
            guard let movie = movieByID[result.providerID] else { return nil }
            return try service.vodStreamURL(for: selectedMovieDetails ?? movie)
        case .series:
            guard let episode else { return nil }
            return try service.episodeStreamURL(for: episode)
        }
    }

    func playbackQueueIndex(for episode: SeriesEpisode) -> Int {
        selectedSeriesEpisodes.firstIndex(where: { $0.id == episode.id }) ?? 0
    }

    func playbackQueueItem(at index: Int, for result: GlobalSearchResult) -> PlaybackQueueItem? {
        guard result.kind == .series, selectedResult?.id == result.id, selectedSeriesEpisodes.indices.contains(index) else { return nil }
        let episode = selectedSeriesEpisodes[index]
        guard let url = try? service.episodeStreamURL(for: episode) else { return nil }
        return PlaybackQueueItem(
            id: episode.id,
            title: "\(result.title) · \(episode.title)",
            url: url,
            progressID: "series:\(episode.id)",
            parentID: result.providerID,
            kind: "series",
            resumeEnabled: true
        )
    }

    private func scheduleSearchUpdate() {
        searchTask?.cancel()
        searchTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            self?.updateResults()
        }
    }

    private func updateResults() {
        let matches = index.matching(categoryID: selectedCategoryKey, favoriteIDs: nil, query: searchText)
        visibleResults = matches.compactMap { resultByID[$0.id] }.filter { selectedFilter.includes($0.kind) }
        if let selectedResult, !visibleResults.contains(where: { $0.id == selectedResult.id }) {
            select(visibleResults.first)
        }
    }
}
