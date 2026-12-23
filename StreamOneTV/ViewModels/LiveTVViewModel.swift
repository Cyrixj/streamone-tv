import Foundation
import Combine

@MainActor
final class LiveTVViewModel: ObservableObject {
    @Published private(set) var categories: [LiveCategory] = []
    @Published private(set) var visibleChannels: [LiveChannel] = []
    @Published private(set) var page = LibraryPage()
    @Published private(set) var selectedChannel: LiveChannel?
    @Published private(set) var selectedChannelProgrammes: [EPGProgram] = []
    @Published private(set) var recentlyWatchedChannelIDs: [String] = []
    @Published private(set) var isLoadingProgrammes = false
    @Published private(set) var favoriteIDs: Set<String>
    @Published private(set) var selectedCategoryID: String?
    @Published private(set) var showingFavorites = false
    @Published private(set) var showingRecentlyWatched = false
    @Published private(set) var showingRecentlyAdded = false
    @Published private(set) var recentlyAddedChannelIDs: [String] = []
    @Published var searchText = "" {
        didSet { scheduleSearchUpdate() }
    }
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?

    private let service: any XtreamServicing
    let accountScope: String
    private let favoritesStore: FavoritesStore
    private let lastCategoryKey: String
    private var channelIndex = LiveChannelIndex(channels: []) { didSet { indexVersion += 1 } }
    private var indexVersion = 0
    private var searchTask: Task<Void, Never>?
    private var programmeTask: Task<Void, Never>?
    private var programmeCache: [String: (Date, [EPGProgram])] = [:]
    private var programmeCacheOrder: [String] = []
    private let programmePermits = RequestPermits(3)
    private var hasLoaded = false
    private(set) var playbackActive = false
    /// The Apple TV player steps through this list by position. The iPhone player does not depend on it.
    var reloadsDuringPlayback = false
    /// The guide of the iPhone app shows more of the evening than a channel row.
    var programmesPerChannel = 4
    private var keepsList: Bool { playbackActive && !reloadsDuringPlayback }
    private var playlistReloadPending = false
    private var preferredChannelID: String?
    private var requestedCategoryID: String?

    init(service: any XtreamServicing) {
        self.service = service
        accountScope = service.accountScope
        lastCategoryKey = "StreamOneTV.live.lastCategory.v1.\(service.accountScope)"
        favoritesStore = FavoritesStore(accountScope: service.accountScope)
        favoriteIDs = favoritesStore.load()
        selectedCategoryID = UserDefaults.standard.string(forKey: lastCategoryKey)
        refreshRecentlyWatched()
    }

    func load() async {
        guard !isLoading, !hasLoaded else { return }
        isLoading = true
        errorMessage = nil
        defer {
            isLoading = false
            if playlistReloadPending, !keepsList {
                playlistReloadPending = false
                Task { await reloadPlaylist() }
            }
        }
        do {
            categories = try await service.fetchLiveCategories()
            if let selectedCategoryID, !categories.contains(where: { $0.id == selectedCategoryID }) {
                self.selectedCategoryID = nil
                UserDefaults.standard.removeObject(forKey: lastCategoryKey)
            }
            let channels = try await service.fetchLiveStreams(categoryID: nil)
            let indexStarted = Date()
            let work = Task.detached(priority: .userInitiated) {
                let recent = channels.compactMap { channel -> (Date, String)? in
                    guard let date = channel.addedAt else { return nil }
                    return (date, channel.id)
                }.sorted { $0.0 > $1.0 }.prefix(1_000).map { $0.1 }
                return (LiveChannelIndex(channels: channels), recent)
            }
            let result = await withTaskCancellationHandler(operation: { await work.value }, onCancel: { work.cancel() })
            channelIndex = result.0
            recentlyAddedChannelIDs = result.1
            if let playlist = service as? PlaylistAwareService {
                playlist.manager.recordIndex(.live, seconds: Date().timeIntervalSince(indexStarted))
            }
            guard !Task.isCancelled else { return }
            hasLoaded = true
            if let id = requestedCategoryID {
                requestedCategoryID = nil
                if categories.contains(where: { $0.id == id }) {
                    selectedCategoryID = id
                    showingFavorites = false
                    showingRecentlyWatched = false
                    showingRecentlyAdded = false
                }
            }
            updateVisibleChannels(selectFirst: preferredChannelID == nil)
            if let id = preferredChannelID {
                preferredChannelID = nil
                if let position = channelIndex.position(forID: id), page.positions.contains(position) {
                    page.reveal(position: position)
                    visibleChannels = page.currentPositions.compactMap { channelIndex.channel(at: $0) }
                    selectChannel(channelIndex.channel(at: position))
                } else { selectChannel(visibleChannels.first) }
            }
        } catch is CancellationError {
            return
        } catch let error as XtreamAPIError {
            errorMessage = error.localizedDescription
        } catch {
            errorMessage = XtreamAPIError.connectionFailed.localizedDescription
        }
    }

    func reloadPlaylist() async {
        guard !isLoading, !keepsList else { playlistReloadPending = true; return }
        preferredChannelID = selectedChannel?.id
        selectedChannel = nil
        programmeTask?.cancel()
        programmeCache.removeAll()
        programmeCacheOrder.removeAll()
        favoriteIDs = favoritesStore.load()
        hasLoaded = false
        await load()
    }

    func selectAll() {
        selectedCategoryID = nil
        showingFavorites = false
        showingRecentlyWatched = false
        showingRecentlyAdded = false
        UserDefaults.standard.removeObject(forKey: lastCategoryKey)
        updateVisibleChannels(selectFirst: true)
    }

    func selectFavorites() {
        selectedCategoryID = nil
        showingFavorites = true
        showingRecentlyWatched = false
        showingRecentlyAdded = false
        updateVisibleChannels(selectFirst: true)
    }

    func selectCategory(_ category: LiveCategory) {
        selectedCategoryID = category.id
        showingFavorites = false
        showingRecentlyWatched = false
        showingRecentlyAdded = false
        UserDefaults.standard.set(category.id, forKey: lastCategoryKey)
        updateVisibleChannels(selectFirst: true)
    }

    func selectRecentlyWatched() {
        selectedCategoryID = nil
        showingFavorites = false
        showingRecentlyWatched = true
        showingRecentlyAdded = false
        updateVisibleChannels(selectFirst: true)
    }

    func selectRecentlyAdded() {
        selectedCategoryID = nil
        showingFavorites = false
        showingRecentlyWatched = false
        showingRecentlyAdded = true
        updateVisibleChannels(selectFirst: true)
    }

    func movePage(to number: Int) {
        guard page.move(to: number) else { return }
        visibleChannels = page.currentPositions.compactMap { channelIndex.channel(at: $0) }
        selectChannel(visibleChannels.first)
    }

    func loadMore() {
        guard page.move(to: page.number + 1) else { return }
        visibleChannels.append(contentsOf: page.currentPositions.compactMap { channelIndex.channel(at: $0) })
    }

    func revealChannel(id: String) {
        guard hasLoaded else {
            preferredChannelID = id
            selectedCategoryID = nil
            showingFavorites = false
            showingRecentlyWatched = false
            showingRecentlyAdded = false
            return
        }
        guard let position = channelIndex.position(forID: id) else { return }
        let hadSearch = !searchText.isEmpty
        if hadSearch { searchText = "" }
        if hadSearch || !page.positions.contains(position) {
            selectAll()
        }
        selectPlayingChannel(id: id)
    }

    func revealCategory(id: String) {
        guard hasLoaded else { requestedCategoryID = id; return }
        if !searchText.isEmpty { searchText = "" }
        if let category = categories.first(where: { $0.id == id }) { selectCategory(category) }
    }

    func selectChannel(_ channel: LiveChannel?) {
        guard let channel else {
            selectedChannel = nil
            selectedChannelProgrammes = []
            programmeTask?.cancel()
            isLoadingProgrammes = false
            return
        }
        guard selectedChannel?.id != channel.id else { return }
        selectedChannel = channel
        programmeTask?.cancel()
        selectedChannelProgrammes = []
        isLoadingProgrammes = false
        if let cached = programmeCache[channel.id], cached.0 > Date() {
            selectedChannelProgrammes = cached.1
            return
        }
        isLoadingProgrammes = true
        programmeTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let programmes = await self?.programmes(for: channel, settle: false) else {
                    // Keep browsing and playback available when the guide fails.
                    if !Task.isCancelled, self?.selectedChannel?.id == channel.id { self?.isLoadingProgrammes = false }
                    return
                }
                guard let self, !Task.isCancelled, self.selectedChannel?.id == channel.id else { return }
                self.selectedChannelProgrammes = programmes
                self.isLoadingProgrammes = false
                // A channel can stay on for hours, so load more when these programmes are over.
                let end = programmes.compactMap(\.endDate).max() ?? Date()
                do { try await Task.sleep(nanoseconds: UInt64(max(900, end.timeIntervalSinceNow + 5) * 1_000_000_000)) }
                catch { return }
            }
        }
    }

    /// The programmes of one channel, for its row and for the player. Nil if they could not be loaded.
    func programmes(for channel: LiveChannel, settle: Bool = true) async -> [EPGProgram]? {
        if let cached = programmeCache[channel.id], cached.0 > Date() { return cached.1 }
        if settle {
            // A row that only passes by while scrolling must not send a request.
            do { try await Task.sleep(nanoseconds: 350_000_000) } catch { return nil }
        }
        await programmePermits.acquire()
        defer { Task { [programmePermits] in await programmePermits.release() } }
        guard !Task.isCancelled else { return nil }
        if let cached = programmeCache[channel.id], cached.0 > Date() { return cached.1 }
        var programmes: [EPGProgram] = []
        if await service.allowsPlaylistEPG(for: channel) {
            guard let loaded = try? await service.fetchShortEPG(streamID: channel.id, limit: programmesPerChannel), !Task.isCancelled else { return nil }
            programmes = loaded.filter { $0.streamID == nil || $0.streamID == channel.id }
        }
        let now = Date()
        let end = programmes.compactMap(\.endDate).max() ?? now
        programmeCache[channel.id] = (min(max(end, now.addingTimeInterval(900)), now.addingTimeInterval(7_200)), programmes)
        programmeCacheOrder.removeAll { $0 == channel.id }
        programmeCacheOrder.append(channel.id)
        if programmeCacheOrder.count > 300 { programmeCache[programmeCacheOrder.removeFirst()] = nil }
        if let playlist = service as? PlaylistAwareService { playlist.manager.recordEPGEntries(programmeCache.count) }
        return programmes
    }

    func channel(id: String) -> LiveChannel? {
        channelIndex.position(forID: id).flatMap { channelIndex.channel(at: $0) }
    }

    func playbackSource(for channel: LiveChannel) throws -> PlaybackSource? {
        try service.livePlaybackSource(for: channel)
    }

    func beginPlayback() {
        playbackActive = true
    }

    func endPlayback() {
        playbackActive = false
        if playlistReloadPending {
            playlistReloadPending = false
            Task { await reloadPlaylist() }
            refreshRecentlyWatched()
            return
        }
        if let channel = selectedChannel {
            if let position = channelIndex.position(forID: channel.id),
               !visibleChannels.contains(where: { $0.id == channel.id }) {
                show(position: position)
            }
            selectedChannel = nil
            selectChannel(channel)
        }
        refreshRecentlyWatched()
    }

    var playbackQueueCount: Int { page.totalCount }

    func playbackQueueIndex(for channel: LiveChannel) -> Int {
        guard let position = channelIndex.position(forID: channel.id) else { return 0 }
        return page.positions.firstIndex(of: position) ?? 0
    }

    func playbackQueueItem(at index: Int) -> PlaybackQueueItem? {
        guard page.positions.indices.contains(index),
              let channel = channelIndex.channel(at: page.positions[index]),
              let source = try? service.livePlaybackSource(for: channel) else { return nil }
        return PlaybackQueueItem(id: channel.id, title: channel.name, source: source,
                                 progressID: "live:\(channel.id)", parentID: nil,
                                 kind: "live", resumeEnabled: false, artwork: channel.logoURL)
    }

    /// The channel list that playback started from. Browsing other groups does not change it.
    struct ChannelQueue {
        fileprivate let positions: [Int]
        fileprivate let version: Int
    }

    /// The open list, if it has this channel.
    func channelQueue(with channel: LiveChannel) -> ChannelQueue? {
        guard let position = channelIndex.position(forID: channel.id), page.positions.contains(position) else { return nil }
        return ChannelQueue(positions: page.positions, version: indexVersion)
    }

    /// The channel before (-1) or after (1) this one. Headings that providers put between channels are left out.
    func neighbour(of channel: LiveChannel, by step: Int, in queue: ChannelQueue?) -> LiveChannel? {
        // A changed playlist has other positions, so the open list takes over.
        let current = queue.flatMap { $0.version == indexVersion ? $0 : nil } ?? channelQueue(with: channel)
        guard step != 0, let positions = current?.positions, let position = channelIndex.position(forID: channel.id),
              var index = positions.firstIndex(of: position) else { return nil }
        index += step
        while positions.indices.contains(index) {
            if let next = channelIndex.channel(at: positions[index]), !Self.isHeading(next.name) { return next }
            index += step
        }
        return nil
    }

    private static func isHeading(_ name: String) -> Bool {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.hasPrefix("##") && title.hasSuffix("##")
    }

    /// Adds the next part of the open list when the viewer switched to its first channel.
    func showIfNext(_ channel: LiveChannel) {
        let next = visibleChannels.count
        if page.positions.indices.contains(next), page.positions[next] == channelIndex.position(forID: channel.id) { loadMore() }
    }

    func selectPlayingChannel(id: String) {
        guard let position = channelIndex.position(forID: id), let channel = channelIndex.channel(at: position) else { return }
        if !playbackActive, !visibleChannels.contains(where: { $0.id == id }) {
            show(position: position)
        }
        selectChannel(channel)
    }

    /// Loads the page with this channel. The next page is added below, so the channels above stay in the list.
    private func show(position: Int) {
        let loaded = page.number
        page.reveal(position: position)
        let channels = page.currentPositions.compactMap { channelIndex.channel(at: $0) }
        if page.number == loaded + 1 { visibleChannels.append(contentsOf: channels) }
        else { visibleChannels = channels }
    }

    func toggleFavorite(_ channel: LiveChannel) {
        if favoriteIDs.contains(channel.id) { favoriteIDs.remove(channel.id) }
        else { favoriteIDs.insert(channel.id) }
        favoritesStore.save(favoriteIDs)
        updateVisibleChannels(selectFirst: showingFavorites)
    }

    func isFavorite(_ channel: LiveChannel) -> Bool { favoriteIDs.contains(channel.id) }

    var currentProgramme: EPGProgram? { selectedChannelProgrammes.current() }
    var nextProgramme: EPGProgram? { selectedChannelProgrammes.next() }

    func clearSavedFavorites() {
        favoritesStore.delete()
        favoriteIDs.removeAll()
        updateVisibleChannels(selectFirst: showingFavorites)
    }

    func refreshFavorites() {
        favoriteIDs = favoritesStore.load()
        if showingFavorites { updateVisibleChannels(selectFirst: true) }
    }

    func clearSavedLocalData() {
        favoritesStore.delete()
        FavoritesStore(accountScope: accountScope, namespace: "movies").delete()
        FavoritesStore(accountScope: accountScope, namespace: "series").delete()
        PlaybackProgressStore(accountScope: accountScope).clear()
        PlaybackPreferencesStore(accountScope: accountScope).clear()
        PlaybackCompatibilityStore(accountScope: accountScope).clear()
        UserDefaults.standard.removeObject(forKey: lastCategoryKey)
        UserDefaults.standard.removeObject(forKey: "StreamOneTV.movies.lastCategory.v1.\(accountScope)")
        UserDefaults.standard.removeObject(forKey: "StreamOneTV.series.lastCategory.v1.\(accountScope)")
        UserDefaults.standard.removeObject(forKey: "StreamOneTV.recentSearches.v1.\(accountScope)")
        favoriteIDs.removeAll()
        recentlyWatchedChannelIDs.removeAll()
        selectAll()
        NotificationCenter.default.post(name: .streamOneAccountDataCleared, object: accountScope)
    }

    func reloadSavedLocalData() {
        favoriteIDs = favoritesStore.load()
        refreshRecentlyWatched()
        selectedCategoryID = UserDefaults.standard.string(forKey: lastCategoryKey)
        showingFavorites = false
        showingRecentlyWatched = false
        showingRecentlyAdded = false
        updateVisibleChannels(selectFirst: true)
    }

    func refreshRecentlyWatched() {
        recentlyWatchedChannelIDs = PlaybackProgressStore(accountScope: accountScope).records()
            .filter { $0.kind == "live" && $0.mediaID.hasPrefix("live:") }
            .map { String($0.mediaID.dropFirst("live:".count)) }
        // The player steps through this list by position, so it must not be reordered during playback.
        guard showingRecentlyWatched, !playbackActive else { return }
        let selected = selectedChannel?.id
        updateVisibleChannels(selectFirst: !recentlyWatchedChannelIDs.contains { $0 == selected })
    }

    private func scheduleSearchUpdate() {
        searchTask?.cancel()
        searchTask = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 250_000_000) } catch { return }
            guard let self, !Task.isCancelled else { return }
            self.searchTask = nil
            self.updateVisibleChannels(selectFirst: true)
        }
    }

    private func updateVisibleChannels(selectFirst: Bool) {
        searchTask?.cancel()
        let index = channelIndex
        let category = selectedCategoryID
        let favorites = showingFavorites ? favoriteIDs : nil
        let recent = showingRecentlyWatched ? recentlyWatchedChannelIDs : (showingRecentlyAdded ? recentlyAddedChannelIDs : nil)
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if query.isEmpty {
            applyPositions(Self.positions(index: index, category: category, favorites: favorites, recent: recent, query: query), selectFirst: selectFirst)
        } else {
            searchTask = Task { [weak self] in
                let work = Task.detached(priority: .userInitiated) {
                    Self.positions(index: index, category: category, favorites: favorites, recent: recent, query: query)
                }
                let result = await withTaskCancellationHandler(operation: { await work.value }, onCancel: { work.cancel() })
                guard let self, !Task.isCancelled else { return }
                self.applyPositions(result, selectFirst: selectFirst)
            }
        }
    }

    nonisolated private static func positions(index: LiveChannelIndex, category: String?, favorites: Set<String>?,
                                               recent: [String]?, query: String) -> [Int] {
        if let recent {
            let ordered = recent.compactMap { index.position(forID: $0) }
            if query.isEmpty { return ordered }
            let matches = Set(index.matchingPositions(categoryID: nil, favoriteIDs: Set(recent), query: query))
            return ordered.filter { matches.contains($0) }
        }
        return index.matchingPositions(categoryID: category, favoriteIDs: favorites, query: query)
    }

    private func applyPositions(_ positions: [Int], selectFirst: Bool) {
        page.reset(positions)
        visibleChannels = page.currentPositions.compactMap { channelIndex.channel(at: $0) }
        if selectFirst { selectChannel(visibleChannels.first) }
    }
}
