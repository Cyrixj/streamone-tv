import Foundation
import Combine

@MainActor
final class LiveTVViewModel: ObservableObject {
    @Published private(set) var categories: [LiveCategory] = []
    @Published private(set) var channels: [LiveChannel] = []
    @Published private(set) var visibleChannels: [LiveChannel] = []
    @Published private(set) var selectedChannel: LiveChannel?
    @Published private(set) var selectedChannelProgrammes: [EPGProgram] = []
    @Published private(set) var recentlyWatchedChannelIDs: [String] = []
    @Published private(set) var isLoadingProgrammes = false
    @Published private(set) var favoriteIDs: Set<String>
    @Published var selectedCategoryID: String?
    @Published var showingFavorites = false
    @Published var showingRecentlyWatched = false
    @Published var searchText = "" {
        didSet { scheduleSearchUpdate() }
    }
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?

    private let service: any XtreamServicing
    let accountScope: String
    private let favoritesStore: FavoritesStore
    private let lastCategoryKey: String
    private var channelIndex = LiveChannelIndex(channels: [])
    private var searchTask: Task<Void, Never>?
    private var programmeTask: Task<Void, Never>?
    private var programmeCache: [String: [EPGProgram]] = [:]
    private var programmeCacheOrder: [String] = []
    private var hasLoaded = false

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
        defer { isLoading = false }

        do {
            categories = try await service.fetchLiveCategories()
            if let selectedCategoryID, !categories.contains(where: { $0.id == selectedCategoryID }) {
                self.selectedCategoryID = nil
                UserDefaults.standard.removeObject(forKey: lastCategoryKey)
            }
            let loadedChannels = try await service.fetchLiveStreams(categoryID: nil)
            channelIndex = await Task.detached(priority: .userInitiated) {
                LiveChannelIndex(channels: loadedChannels)
            }.value
            channels = loadedChannels
            updateVisibleChannels()
            hasLoaded = true
            if selectedChannel == nil { selectChannel(visibleChannels.first ?? channels.first) }
        } catch let error as XtreamAPIError {
            errorMessage = error.localizedDescription
        } catch is CancellationError {
            return
        } catch {
            errorMessage = XtreamAPIError.connectionFailed.localizedDescription
        }
    }

    func selectAll() {
        selectedCategoryID = nil
        showingFavorites = false
        showingRecentlyWatched = false
        updateVisibleChannels()
        selectChannel(visibleChannels.first)
    }

    func selectFavorites() {
        selectedCategoryID = nil
        showingFavorites = true
        showingRecentlyWatched = false
        updateVisibleChannels()
        selectChannel(visibleChannels.first)
    }

    func selectCategory(_ category: LiveCategory) {
        selectedCategoryID = category.id
        showingFavorites = false
        showingRecentlyWatched = false
        UserDefaults.standard.set(category.id, forKey: lastCategoryKey)
        updateVisibleChannels()
        selectChannel(visibleChannels.first)
    }

    func selectRecentlyWatched() {
        selectedCategoryID = nil
        showingFavorites = false
        showingRecentlyWatched = true
        updateVisibleChannels()
        selectChannel(visibleChannels.first)
    }

    func selectChannel(_ channel: LiveChannel?) {
        guard let channel else {
            selectedChannel = nil
            selectedChannelProgrammes = []
            programmeTask?.cancel()
            return
        }
        guard selectedChannel?.id != channel.id else { return }
        selectedChannel = channel
        programmeTask?.cancel()
        programmeTask = nil
        if let cached = programmeCache[channel.id] {
            selectedChannelProgrammes = cached
            return
        }
        selectedChannelProgrammes = []
        programmeTask = Task { [weak self] in
            guard let self else { return }
            self.isLoadingProgrammes = true
            defer { self.isLoadingProgrammes = false }
            do {
                let programmes = try await self.service.fetchShortEPG(streamID: channel.id, limit: 2)
                guard !Task.isCancelled, self.selectedChannel?.id == channel.id else { return }
                self.selectedChannelProgrammes = programmes
                self.programmeCache[channel.id] = programmes
                self.programmeCacheOrder.removeAll(where: { $0 == channel.id })
                self.programmeCacheOrder.append(channel.id)
                if self.programmeCacheOrder.count > 20 {
                    let expired = self.programmeCacheOrder.removeFirst()
                    self.programmeCache[expired] = nil
                }
            } catch is CancellationError {
                return
            } catch {
                self.selectedChannelProgrammes = []
            }
        }
    }

    func playbackURL(for channel: LiveChannel) throws -> URL? {
        try service.liveStreamURL(for: channel)
    }

    func playbackQueueItem(at index: Int) -> PlaybackQueueItem? {
        guard visibleChannels.indices.contains(index) else { return nil }
        let channel = visibleChannels[index]
        guard let url = try? service.liveStreamURL(for: channel) else { return nil }
        return PlaybackQueueItem(
            id: channel.id,
            title: channel.name,
            url: url,
            progressID: "live:\(channel.id)",
            parentID: nil,
            kind: "live",
            resumeEnabled: false
        )
    }

    func toggleFavorite(_ channel: LiveChannel) {
        if favoriteIDs.contains(channel.id) {
            favoriteIDs.remove(channel.id)
        } else {
            favoriteIDs.insert(channel.id)
        }
        favoritesStore.save(favoriteIDs)
        updateVisibleChannels()
        if showingFavorites, selectedChannel?.id == channel.id, !favoriteIDs.contains(channel.id) {
            selectedChannel = visibleChannels.first
        }
    }

    func isFavorite(_ channel: LiveChannel) -> Bool {
        favoriteIDs.contains(channel.id)
    }

    var currentProgramme: EPGProgram? {
        let now = Date()
        let ordered = selectedChannelProgrammes.sorted { ($0.startDate ?? .distantFuture) < ($1.startDate ?? .distantFuture) }
        return ordered.first(where: { programme in
            guard let start = programme.startDate, let end = programme.endDate else { return false }
            return start <= now && now < end
        }) ?? ordered.first
    }

    var nextProgramme: EPGProgram? {
        let now = Date()
        let ordered = selectedChannelProgrammes.sorted { ($0.startDate ?? .distantFuture) < ($1.startDate ?? .distantFuture) }
        if let current = ordered.first(where: { programme in
            guard let start = programme.startDate, let end = programme.endDate else { return false }
            return start <= now && now < end
        }) {
            return ordered.first(where: { $0.id != current.id && ($0.startDate ?? .distantPast) >= (current.endDate ?? now) })
        }
        return ordered.dropFirst().first
    }

    func clearSavedFavorites() {
        favoritesStore.delete()
        favoriteIDs.removeAll()
        updateVisibleChannels()
        if showingFavorites { selectChannel(visibleChannels.first) }
    }

    func clearSavedLocalData() {
        favoritesStore.delete()
        FavoritesStore(accountScope: accountScope, namespace: "movies").delete()
        FavoritesStore(accountScope: accountScope, namespace: "series").delete()
        PlaybackProgressStore(accountScope: accountScope).clear()
        PlaybackPreferencesStore(accountScope: accountScope).clear()
        UserDefaults.standard.removeObject(forKey: lastCategoryKey)
        UserDefaults.standard.removeObject(forKey: "StreamOneTV.movies.lastCategory.v1.\(accountScope)")
        UserDefaults.standard.removeObject(forKey: "StreamOneTV.series.lastCategory.v1.\(accountScope)")
        UserDefaults.standard.removeObject(forKey: "StreamOneTV.recentSearches.v1.\(accountScope)")
        favoriteIDs.removeAll()
        recentlyWatchedChannelIDs.removeAll()
        selectedCategoryID = nil
        showingFavorites = false
        showingRecentlyWatched = false
        updateVisibleChannels()
        selectChannel(visibleChannels.first)
        NotificationCenter.default.post(name: .streamOneAccountDataCleared, object: accountScope)
    }

    func reloadSavedLocalData() {
        favoriteIDs = favoritesStore.load()
        refreshRecentlyWatched()
        selectedCategoryID = UserDefaults.standard.string(forKey: lastCategoryKey)
        showingFavorites = false
        showingRecentlyWatched = false
        updateVisibleChannels()
    }

    func refreshRecentlyWatched() {
        recentlyWatchedChannelIDs = PlaybackProgressStore(accountScope: accountScope).records()
            .filter { $0.kind == "live" }
            .compactMap { record in
                guard record.mediaID.hasPrefix("live:") else { return nil }
                return String(record.mediaID.dropFirst("live:".count))
            }
        if showingRecentlyWatched {
            let selectedID = selectedChannel?.id
            updateVisibleChannels()
            if let selectedID, visibleChannels.contains(where: { $0.id == selectedID }) {
                return
            }
            selectChannel(visibleChannels.first)
        }
    }

    private func scheduleSearchUpdate() {
        searchTask?.cancel()
        searchTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            self?.updateVisibleChannels()
            if let self, let selected = self.selectedChannel,
               !self.visibleChannels.contains(where: { $0.id == selected.id }) {
                self.selectChannel(self.visibleChannels.first)
            }
        }
    }

    private func updateVisibleChannels() {
        if showingRecentlyWatched {
            let order = Dictionary(uniqueKeysWithValues: recentlyWatchedChannelIDs.enumerated().map { ($0.element, $0.offset) })
            visibleChannels = channelIndex.matching(categoryID: nil, favoriteIDs: Set(recentlyWatchedChannelIDs), query: searchText)
                .sorted { (order[$0.id] ?? .max) < (order[$1.id] ?? .max) }
            return
        }
        visibleChannels = channelIndex.matching(
            categoryID: showingFavorites ? nil : selectedCategoryID,
            favoriteIDs: showingFavorites ? favoriteIDs : nil,
            query: searchText
        )
    }
}
