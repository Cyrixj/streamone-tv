import Foundation

private actor PlaylistResultCache<Value: Sendable> {
    private var revision = -1
    private var task: Task<Value, Error>?

    func value(revision requested: Int, load: @escaping @Sendable () async throws -> Value) async throws -> Value {
        if revision == requested, let task { return try await task.value }
        if requested < revision { throw CancellationError() }
        task?.cancel()
        revision = requested
        let next = Task.detached(priority: .userInitiated, operation: load)
        task = next
        do { return try await next.value }
        catch {
            if revision == requested { task = nil }
            throw error
        }
    }
}

// Category requests are sequential. A provider that ignores category_id is detected
// from returned category IDs and the response is filtered once.
struct PlaylistAwareService: XtreamServicing, @unchecked Sendable {
    let base: any XtreamServicing
    let manager: PlaylistManager
    private let liveCache = PlaylistResultCache<[LiveChannel]>()
    private let movieCache = PlaylistResultCache<[VODMovie]>()
    private let seriesCache = PlaylistResultCache<[TVSeries]>()
    var accountScope: String { base.accountScope }
    func handoffKey() async -> Data? { await base.handoffKey() }
    func isSensitivePlaylistLabel(_ value: String) -> Bool { base.isSensitivePlaylistLabel(value) }

    init(base: any XtreamServicing, manager: PlaylistManager) {
        self.base = base
        self.manager = manager
    }

    func authenticate() async throws -> XtreamAccount { try await base.authenticate() }

    private func categories(_ kind: PlaylistKind) async throws -> [LiveCategory] {
        switch kind {
        case .live: return try await base.fetchLiveCategories()
        case .movies: return try await base.fetchVODCategories()
        case .series: return try await base.fetchSeriesCategories()
        }
    }
    private func displayCategories(_ kind: PlaylistKind) async throws -> [LiveCategory] {
        let original = try await categories(kind)
        let rules = await MainActor.run { manager.rules }
        var result = rules.orderedCategories(original, kind: kind)
        if kind == .live {
            result += rules.groups.sorted { $0.order < $1.order }.map {
                LiveCategory(id: "custom-" + $0.id, name: $0.name)
            }
        }
        return result
    }
    func fetchLiveCategories() async throws -> [LiveCategory] { try await displayCategories(.live) }
    func fetchVODCategories() async throws -> [LiveCategory] { try await displayCategories(.movies) }
    func fetchSeriesCategories() async throws -> [LiveCategory] { try await displayCategories(.series) }

    private func load<T: PlaylistEntry>(
        _ kind: PlaylistKind, rules: PlaylistRules,
        fetch: @escaping @Sendable (String?) async throws -> [T]
    ) async throws -> [T] {
        let started = Date()
        let catalog = try await categories(kind)
        let categoryTime = Date().timeIntervalSince(started)
        let enabled = catalog.filter { rules.categoryVisible($0.id, kind: kind) }
        let source: [T]
        if !rules.fullLibrary && !catalog.isEmpty && enabled.isEmpty {
            source = []
        } else if !rules.fullLibrary && !catalog.isEmpty && enabled.count < catalog.count &&
                    enabled.count <= 16 && (enabled.count <= 1 || enabled.count * 2 < catalog.count) {
            var collected: [T] = []
            var ignoredFilter = false
            for category in enabled {
                try Task.checkCancellation()
                let rows: [T]
                do { rows = try await fetch(category.id) }
                catch let error as XtreamAPIError {
                    switch error {
                    case .invalidResponse, .providerUnavailable:
                        let all = try await fetch(nil)
                        let result = PlaylistFiltering.apply(all, rules: rules, kind: kind)
                        await manager.recordLoad(kind, seconds: Date().timeIntervalSince(started), categorySeconds: categoryTime,
                                                 active: result.count, total: all.count)
                        return result
                    default: throw error
                    }
                }
                if rows.contains(where: { $0.categoryID != nil && $0.categoryID != category.id }) {
                    collected = rows
                    ignoredFilter = true
                    break
                }
                // Some providers omit category_id from a filtered response.
                collected += rows.map { row in
                    var copy = row
                    if copy.categoryID == nil { copy.categoryID = category.id }
                    return copy
                }
            }
            source = collected
            if ignoredFilter {
                // Do not trust a possibly partial response from an unsupported endpoint.
                let all = try await fetch(nil)
                let result = PlaylistFiltering.apply(all, rules: rules, kind: kind)
                await manager.recordLoad(kind, seconds: Date().timeIntervalSince(started), categorySeconds: categoryTime,
                                         active: result.count, total: all.count)
                return result
            }
        } else {
            source = try await fetch(nil)
        }
        try Task.checkCancellation()
        let result = PlaylistFiltering.apply(source, rules: rules, kind: kind)
        let total = rules.fullLibrary || enabled.count == catalog.count ? source.count : nil
        await manager.recordLoad(kind, seconds: Date().timeIntervalSince(started), categorySeconds: categoryTime,
                                 active: result.count, total: total)
        return result
    }
    func fetchLiveStreams(categoryID: String?) async throws -> [LiveChannel] {
        let (r, rev) = await MainActor.run { (manager.rules, manager.revision(for: .live)) }
        let result = try await liveCache.value(revision: rev) {
            try await load(.live, rules: r) { try await base.fetchLiveStreams(categoryID: $0) }
        }
        return categoryID.map { id in result.filter { $0.categoryID == id } } ?? result
    }
    func fetchVODMovies(categoryID: String?) async throws -> [VODMovie] {
        let (r, rev) = await MainActor.run { (manager.rules, manager.revision(for: .movies)) }
        let result = try await movieCache.value(revision: rev) {
            try await load(.movies, rules: r) { try await base.fetchVODMovies(categoryID: $0) }
        }
        return categoryID.map { id in result.filter { $0.categoryID == id } } ?? result
    }
    func fetchSeries(categoryID: String?) async throws -> [TVSeries] {
        let (r, rev) = await MainActor.run { (manager.rules, manager.revision(for: .series)) }
        let result = try await seriesCache.value(revision: rev) {
            try await load(.series, rules: r) { try await base.fetchSeries(categoryID: $0) }
        }
        return categoryID.map { id in result.filter { $0.categoryID == id } } ?? result
    }
    func fetchVODDetails(movieID: String) async throws -> VODMovie { try await base.fetchVODDetails(movieID: movieID) }
    func fetchSeriesDetails(seriesID: String) async throws -> SeriesDetails { try await base.fetchSeriesDetails(seriesID: seriesID) }
    func fetchShortEPG(streamID: String, limit: Int) async throws -> [EPGProgram] {
        let hidden = await MainActor.run { manager.rules.items[PlaylistKind.live.key(streamID)]?.visible == false && !manager.rules.fullLibrary }
        guard !hidden else { return [] }
        return try await base.fetchShortEPG(streamID: streamID, limit: limit)
    }
    func allowsPlaylistEPG(for channel: LiveChannel) async -> Bool {
        await MainActor.run {
            manager.rules.itemVisible(channel.id, category: channel.playlistSourceCategoryID ?? channel.categoryID, kind: .live)
        }
    }
    func liveStreamURL(for channel: LiveChannel) throws -> URL? { try base.liveStreamURL(for: channel) }
    func vodStreamURL(for movie: VODMovie) throws -> URL? { try base.vodStreamURL(for: movie) }
    func episodeStreamURL(for episode: SeriesEpisode) throws -> URL? { try base.episodeStreamURL(for: episode) }
    func livePlaybackSource(for channel: LiveChannel) throws -> PlaybackSource? { try base.livePlaybackSource(for: channel) }
    func vodPlaybackSource(for movie: VODMovie) throws -> PlaybackSource? { try base.vodPlaybackSource(for: movie) }
    func episodePlaybackSource(for episode: SeriesEpisode) throws -> PlaybackSource? { try base.episodePlaybackSource(for: episode) }
}
