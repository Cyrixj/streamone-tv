import SwiftUI

struct GlobalSearchView: View {
    @StateObject private var viewModel: GlobalSearchViewModel
    @State private var playbackRequest: SearchPlaybackRequest?
    @State private var pendingPlaylistReload = false
    @State private var showingPlaybackError = false
    @State private var playbackErrorMessage = ""
    @State private var showingCategoryPicker = false

    init(service: any XtreamServicing) {
        _viewModel = StateObject(wrappedValue: GlobalSearchViewModel(service: service))
    }

    private let columns = [GridItem(.adaptive(minimum: 180), spacing: 18)]

    var body: some View {
        VStack(spacing: 14) {
            header
            filters
            if viewModel.searchText.isEmpty && !viewModel.recentSearches.isEmpty {
                recentSearches
            }
            resultsArea
            detailPanel
        }
        .padding(.horizontal, 58)
        .padding(.vertical, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onReceive(NotificationCenter.default.publisher(for: .streamOneAccountDataCleared)) { notification in
            guard notification.object as? String == viewModel.accountScope else { return }
            viewModel.reloadRecentSearches()
            viewModel.refreshPlaybackHistory()
        }
        .onReceive(NotificationCenter.default.publisher(for: .streamOnePlaybackHistoryUpdated)) { notification in
            guard notification.object as? String == viewModel.accountScope else { return }
            viewModel.refreshPlaybackHistory()
        }
        .onReceive(NotificationCenter.default.publisher(for: .streamOnePlaylistChanged)) { notification in
            guard notification.object as? String == viewModel.accountScope else { return }
            if playbackRequest != nil { pendingPlaylistReload = true }
            else { Task { await viewModel.reloadPlaylist() } }
        }
        .onChange(of: viewModel.searchText) { query in
            if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Task { await viewModel.load() }
            }
        }
        #if STREAMONE_UI_TESTING
        .onAppear {
            if ProcessInfo.processInfo.environment["STREAMONE_UI_TESTING_SHOWCASE"] == "1",
               viewModel.searchText.isEmpty { viewModel.searchText = "Fixture" }
        }
        #endif
        .alert("Playback unavailable", isPresented: $showingPlaybackError) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(playbackErrorMessage)
        }
        .confirmationDialog("Choose a Category", isPresented: $showingCategoryPicker, titleVisibility: .visible) {
            Button("All Categories") { viewModel.selectCategory(nil) }
            ForEach(viewModel.availableCategories) { category in
                Button("\(category.kind.rawValue) · \(category.name)") { viewModel.selectCategory(category) }
            }
        }
        .fullScreenCover(item: $playbackRequest, onDismiss: {
            if pendingPlaylistReload { pendingPlaylistReload = false; Task { await viewModel.reloadPlaylist() } }
        }) { request in
            PlaybackScreen(
                title: request.title,
                source: request.source,
                progressStore: PlaybackProgressStore(accountScope: request.accountScope),
                progressID: request.progressID,
                progressParentID: request.parentID,
                progressKind: request.progressKind,
                resumeEnabled: request.resumeEnabled,
                queueCount: request.queueCount,
                queueItemLabel: request.progressKind == "live" ? "Channel" : "Episode",
                initialQueueIndex: request.queueIndex,
                queueItemAtIndex: { index in
                    if request.progressKind == "live", request.liveQueue.indices.contains(index) {
                        return viewModel.liveQueueItem(id: request.liveQueue[index])
                    }
                    return viewModel.playbackQueueItem(at: index, for: request.result)
                },
                onQueueItemChanged: { item in
                    if request.progressKind == "live" { viewModel.selectLiveResult(id: item.id) }
                },
                artwork: request.result.posterURL
            ) { playbackRequest = nil }
        }
    }

    private var header: some View {
        HStack {
            Text("Search").font(.title.weight(.bold))
            Spacer()
            TextField("Search Live TV, movies and series", text: $viewModel.searchText)
                .textFieldStyle(.plain)
                .padding(.horizontal, 16)
                .frame(width: 540, height: 50)
                .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
                .accessibilityIdentifier("globalSearchField")
                .onSubmit { viewModel.recordSearch() }
            Button("Search") { viewModel.recordSearch() }
                .accessibilityIdentifier("globalSearchSubmitButton")
        }
    }

    private var filters: some View {
        HStack(spacing: 12) {
            ForEach(GlobalSearchFilter.allCases, id: \.self) { filter in
                Button { viewModel.selectedFilter = filter } label: {
                    Text(filter.rawValue)
                        .foregroundStyle(viewModel.selectedFilter == filter ? StreamDesign.accent : Color.white)
                }
                    .buttonStyle(StreamFocusStyle(compact: true))
                    .accessibilityIdentifier("globalSearchFilter-\(filter.rawValue)")
            }
            Spacer()
            Button {
                showingCategoryPicker = true
            } label: {
                Label(selectedCategoryTitle, systemImage: "line.3.horizontal.decrease.circle")
            }
            .buttonStyle(StreamFocusStyle(compact: true))
            .accessibilityIdentifier("globalSearchCategoryFilter")
        }
    }

    private var selectedCategoryTitle: String {
        guard let key = viewModel.selectedCategoryKey,
              let category = viewModel.categories.first(where: { $0.key == key }) else { return "All Categories" }
        return category.name
    }

    private var recentSearches: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                Text("Recent").font(.caption).foregroundStyle(.secondary)
                ForEach(Array(viewModel.recentSearches.enumerated()), id: \.offset) { _, query in
                    Button(query) { viewModel.useRecentSearch(query) }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("recentSearch-\(query)")
                }
            }
        }
    }

    @ViewBuilder
    private var resultsArea: some View {
        if viewModel.isLoading && viewModel.visibleResults.isEmpty {
            VStack(spacing: 14) { ProgressView(); Text("Loading provider catalogue…").foregroundStyle(.secondary) }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if viewModel.visibleResults.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "magnifyingglass").font(.largeTitle).foregroundStyle(.secondary)
                Text(viewModel.searchText.isEmpty ? "Search your provider catalogue" : "No results found")
                    .font(.title2.weight(.semibold))
                if let error = viewModel.errorMessage { Text(error).font(.callout).foregroundStyle(.secondary) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 18) {
                        ForEach(GlobalSearchKind.allCases, id: \.self) { kind in
                            let results = viewModel.visibleResults.filter { $0.kind == kind }
                            if !results.isEmpty {
                                Section {
                                    ForEach(results) { result in
                                        SearchResultCard(result: result, isSelected: viewModel.selectedResult?.id == result.id) {
                                            viewModel.select(result)
                                        }
                                        .accessibilityIdentifier("searchResult-\(result.id)")
                                    }
                                } header: {
                                    Text(kind.rawValue).font(.headline.weight(.semibold))
                                        .foregroundStyle(StreamDesign.accent)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        }
                        if viewModel.page.number + 1 < viewModel.page.pageCount {
                            ProgressView().onAppear { viewModel.loadMore() }
                        }
                    }
                    .padding(8)
                }
            }
            .accessibilityIdentifier("globalSearchResults")
        }
    }

    private var detailPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 18) {
                VStack(alignment: .leading, spacing: 5) {
                    if let result = viewModel.selectedResult {
                        Text(result.kind.rawValue).font(.caption.weight(.bold)).foregroundStyle(StreamDesign.accent)
                        Text(result.title).font(.headline.weight(.semibold)).lineLimit(1)
                        Text(viewModel.selectedMovieDetails?.plot ?? viewModel.selectedSeriesDetails?.plot ?? result.synopsis ?? "Provider details are unavailable.")
                            .font(.caption).foregroundStyle(StreamDesign.muted).lineLimit(2)
                    } else {
                        Text("Select a result to see details.").font(.callout).foregroundStyle(StreamDesign.muted)
                    }
                }
                Spacer()
                if let result = viewModel.selectedResult {
                    if result.kind != .series {
                        Button(result.kind == .movies ? "Play Movie" : "Play Channel") { play(result) }
                            .buttonStyle(StreamFocusStyle())
                            .accessibilityIdentifier("globalSearchPlayButton")
                    } else if viewModel.isLoadingDetails {
                        ProgressView().accessibilityLabel("Loading series episodes")
                    }
                }
            }
            if let details = viewModel.selectedSeriesDetails {
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 10) {
                        ForEach(details.seasons) { season in
                            ForEach(season.episodes) { episode in
                                Button {
                                    if let result = viewModel.selectedResult { play(result, episode: episode) }
                                } label: {
                                    HStack(spacing: 5) {
                                        if viewModel.watchedEpisodeIDs.contains(episode.id) { Image(systemName: "checkmark.circle.fill") }
                                        Text("S\(season.number) E\(episode.episodeNumber ?? episode.id) · \(episode.title)").lineLimit(1)
                                    }
                                }
                                .buttonStyle(StreamFocusStyle(compact: true))
                                .accessibilityIdentifier("globalSearchEpisode-\(episode.id)")
                            }
                        }
                    }.padding(6)
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(StreamDesign.surface, in: RoundedRectangle(cornerRadius: 18))
    }

    private func play(_ result: GlobalSearchResult, episode: SeriesEpisode? = nil) {
        do {
            guard let source = try viewModel.playbackSource(for: result, episode: episode) else {
                playbackErrorMessage = "This provider did not include a playable stream for this selection."
                showingPlaybackError = true
                return
            }
            let progressID: String
            let parentID: String?
            let progressKind: String
            let queueIndex: Int
            let queueCount: Int
            var liveQueue: [String] = []
            switch result.kind {
            case .liveTV:
                progressID = "live:\(result.providerID)"
                parentID = nil
                progressKind = "live"
                liveQueue = viewModel.liveQueueIDs()
                queueIndex = liveQueue.firstIndex(of: result.id) ?? 0
                queueCount = liveQueue.count
            case .movies:
                progressID = "movies:\(result.providerID)"
                parentID = nil
                progressKind = "movies"
                queueIndex = 0
                queueCount = 0
            case .series:
                guard let episode else { return }
                progressID = "series:\(episode.id)"
                parentID = result.providerID
                progressKind = "series"
                queueIndex = viewModel.playbackQueueIndex(for: episode)
                queueCount = viewModel.selectedSeriesEpisodes.count
            }
            playbackRequest = SearchPlaybackRequest(
                title: episode.map { "\(result.title) · \($0.title)" } ?? result.title,
                source: source,
                accountScope: viewModel.accountScope,
                progressID: progressID,
                parentID: parentID,
                progressKind: progressKind,
                resumeEnabled: result.kind != .liveTV,
                queueIndex: queueIndex,
                queueCount: queueCount,
                result: result,
                liveQueue: liveQueue
            )
        } catch {
            playbackErrorMessage = "This provider did not include a playable stream for this selection."
            showingPlaybackError = true
        }
    }
}

private struct SearchPlaybackRequest: Identifiable {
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
    let result: GlobalSearchResult
    let liveQueue: [String]
}

private struct SearchResultCard: View {
    let result: GlobalSearchResult
    let isSelected: Bool
    let select: () -> Void
    @FocusState private var isFocused: Bool

    var body: some View {
        Button(action: select) {
            VStack(alignment: .leading, spacing: 8) {
                ChannelLogoImage(url: result.posterURL, fill: result.kind != .liveTV)
                    .frame(maxWidth: .infinity)
                    .frame(height: result.kind == .liveTV ? 95 : 230)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
                Text(result.kind.rawValue.uppercased()).font(.caption2.weight(.bold)).foregroundStyle(.cyan)
                Text(result.title).font(.headline).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 16).fill(Color.white.opacity(isFocused || isSelected ? 0.12 : 0.055)))
            .overlay {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(Color.white.opacity(isFocused || isSelected ? 0.4 : 0.08), lineWidth: isFocused || isSelected ? 2 : 1)
            }
            .scaleEffect(isFocused ? 1.018 : 1)
            .animation(.easeOut(duration: 0.12), value: isFocused)
        }
        .buttonStyle(.plain)
        .focused($isFocused)
    }
}
