import SwiftUI

struct LiveTVView: View {
    @Environment(\.streamPalette) private var palette
    @EnvironmentObject private var themeArtwork: StreamThemeArtwork
    @AppStorage(StreamAppearance.storageKey) private var appearance = StreamAppearance.cinematic.rawValue
    @ObservedObject var viewModel: LiveTVViewModel
    let account: XtreamAccount
    @ObservedObject var playlistManager: PlaylistManager
    let onDisconnect: () -> Void
    @AppStorage(ConnectionPreferences.compactLiveKey) private var compact = false
    @AppStorage(ConnectionPreferences.liveGridKey) private var grid = false
    @State private var showingPlaybackError = false
    @State private var playbackErrorMessage = ""
    @State private var playbackRequest: LivePlaybackRequest?
    @State private var previewTask: Task<Void, Never>?
    @State private var categoryNames: [String: String] = [:]
    @FocusState private var focusedCategory: String?
    @FocusState private var focusedChannel: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            header
            HStack(alignment: .top, spacing: 32) {
                categories.frame(width: 310).focusSection()
                Rectangle().fill(Color.white.opacity(0.10)).frame(width: 1)
                channels.frame(maxWidth: .infinity).focusSection()
            }
        }
        .padding(.horizontal, 58).padding(.vertical, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            focusedCategory = viewModel.selectedCategoryID ?? "__all__"
            categoryNames = Dictionary(viewModel.categories.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        }
        .onChange(of: viewModel.categories) { values in
            categoryNames = Dictionary(values.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        }
        .task(id: StreamArtworkSelection(url: viewModel.selectedChannel?.logoURL, appearance: appearance)) {
            await themeArtwork.update(url: viewModel.selectedChannel?.logoURL,
                                      enabled: StreamAppearance.resolve(appearance) == .adaptive)
        }
        .onDisappear { previewTask?.cancel() }
        .onReceive(NotificationCenter.default.publisher(for: .streamOneAccountDataCleared)) { notification in
            guard notification.object as? String == viewModel.accountScope else { return }
            viewModel.reloadSavedLocalData()
        }
        .onReceive(NotificationCenter.default.publisher(for: .streamOnePlaybackHistoryUpdated)) { notification in
            guard notification.object as? String == viewModel.accountScope else { return }
            viewModel.refreshRecentlyWatched()
        }
        .onReceive(NotificationCenter.default.publisher(for: .streamOnePlaylistChanged)) { notification in
            guard notification.object as? String == viewModel.accountScope else { return }
            Task { await viewModel.reloadPlaylist() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .streamOnePlaylistFavoritesChanged)) { notification in
            guard notification.object as? String == viewModel.accountScope else { return }
            viewModel.refreshFavorites()
        }
        .task { await viewModel.load() }
        .alert("Playback unavailable", isPresented: $showingPlaybackError) {
            Button("OK", role: .cancel) {}
        } message: { Text(playbackErrorMessage) }
        .fullScreenCover(item: $playbackRequest, onDismiss: {
            viewModel.endPlayback()
            focusedChannel = viewModel.selectedChannel?.id
        }) { request in
            PlaybackScreen(title: request.channel.name, source: request.source,
                progressStore: PlaybackProgressStore(accountScope: viewModel.accountScope),
                progressID: "live:\(request.channel.id)", progressKind: "live",
                queueCount: request.queueCount, initialQueueIndex: request.queueIndex,
                queueItemAtIndex: { viewModel.playbackQueueItem(at: $0) },
                onQueueItemChanged: { viewModel.selectPlayingChannel(id: $0.id) },
                artwork: request.channel.logoURL,
                currentProgramme: { viewModel.currentProgramme?.title }
            ) { playbackRequest = nil }
        }
    }

    private var header: some View {
        HStack {
            StreamSectionHeading(title: "Live TV")
            Spacer()
            TextField("Search channels", text: $viewModel.searchText)
                .textFieldStyle(.plain)
                .padding(.horizontal, 16).frame(width: 330, height: 50)
                .background(palette.surface.opacity(0.8), in: RoundedRectangle(cornerRadius: 15))
                .accessibilityIdentifier("channelSearchField")
        }
    }

    private var categories: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Browse").font(.headline.weight(.medium)).foregroundStyle(StreamDesign.muted).padding(.leading, 14)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 7) {
                    if !viewModel.recentlyWatchedChannelIDs.isEmpty {
                        category("Recently Watched", icon: "clock.arrow.circlepath", id: "__recent__", selected: viewModel.showingRecentlyWatched) {
                            viewModel.selectRecentlyWatched()
                        }
                    }
                    category("Favourites", icon: "heart", id: "__favorites__", selected: viewModel.showingFavorites) { viewModel.selectFavorites() }
                    category("All Live Streams", icon: "tv", id: "__all__", selected: viewModel.selectedCategoryID == nil &&
                             !viewModel.showingFavorites && !viewModel.showingRecentlyWatched && !viewModel.showingRecentlyAdded) { viewModel.selectAll() }
                    if !viewModel.recentlyAddedChannelIDs.isEmpty {
                        category("Recently Added", icon: "clock.badge.plus", id: "__added__", selected: viewModel.showingRecentlyAdded) {
                            viewModel.selectRecentlyAdded()
                        }
                    }
                    ForEach(viewModel.categories) { item in
                        category(item.name, icon: item.id.hasPrefix("custom-") ? "folder" : "line.3.horizontal", id: item.id, selected: viewModel.selectedCategoryID == item.id) {
                            viewModel.selectCategory(item)
                        }
                    }
                }.padding(6)
            }
        }
    }

    private func category(_ title: String, icon: String, id: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.callout).frame(width: 22)
                    .foregroundStyle(selected ? palette.accent : StreamDesign.muted)
                Text(title).lineLimit(2).multilineTextAlignment(.leading)
                Spacer(minLength: 4)
            }.font(.callout.weight(selected ? .semibold : .medium)).frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
        }
        .buttonStyle(StreamSidebarStyle(selected: selected))
        .focused($focusedCategory, equals: id)
        .accessibilityIdentifier("category-\(id)")
    }

    @ViewBuilder private var channels: some View {
        if viewModel.isLoading && viewModel.page.totalCount == 0 {
            ProgressView("Loading channels…").frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let error = viewModel.errorMessage, viewModel.page.totalCount == 0 {
            VStack { Text(error); Button("Retry") { Task { await viewModel.load() } } }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if viewModel.visibleChannels.isEmpty {
            Text(viewModel.searchText.isEmpty ? "No channels in this category." : "No channels match your search.")
                .foregroundStyle(StreamDesign.muted).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    if grid {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 12)], spacing: 12) {
                            ForEach(viewModel.visibleChannels) { channel in card(channel).id(channel.id) }
                            more
                        }.padding(8)
                    } else {
                        LazyVStack(spacing: compact ? 5 : 9) {
                            ForEach(viewModel.visibleChannels) { channel in card(channel).id(channel.id) }
                            more
                        }.padding(8)
                    }
                }
                .onChange(of: focusedChannel) { id in
                    if let id { proxy.scrollTo(id) }
                }
            }
            .accessibilityIdentifier("liveChannelList")
        }
    }

    @ViewBuilder private var more: some View {
        if viewModel.page.number + 1 < viewModel.page.pageCount {
            ProgressView().padding(8).onAppear { viewModel.loadMore() }
        }
    }

    private func card(_ channel: LiveChannel) -> some View {
        Button {
            previewTask?.cancel()
            viewModel.selectChannel(channel)
            beginPlayback(channel)
        } label: {
            Group {
                if grid {
                    VStack(spacing: 8) {
                        StreamArtwork(title: channel.name, url: channel.logoURL, localData: channel.customLogoData, fill: false)
                            .frame(width: 100, height: 58)
                        Text(channel.name).lineLimit(2).multilineTextAlignment(.center)
                    }.frame(maxWidth: .infinity, minHeight: 116)
                } else {
                    HStack(spacing: 18) {
                        StreamArtwork(title: channel.name, url: channel.logoURL, localData: channel.customLogoData, fill: false)
                            .frame(width: compact ? 66 : 88, height: compact ? 38 : 50)
                            .background(palette.raised.opacity(0.85))
                            .clipShape(RoundedRectangle(cornerRadius: 11))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(channel.name).font(.headline.weight(.medium)).lineLimit(2).multilineTextAlignment(.leading)
                            Text(viewModel.selectedChannel?.id == channel.id ?
                                 (viewModel.currentProgramme?.title ?? channel.categoryID.flatMap { categoryNames[$0] } ?? "Live TV") :
                                 (channel.categoryID.flatMap { categoryNames[$0] } ?? "Live TV"))
                                .font(.caption).foregroundStyle(StreamDesign.muted).lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        if viewModel.isFavorite(channel) { Image(systemName: "heart.fill").foregroundStyle(palette.accent) }
                    }.frame(maxWidth: .infinity, minHeight: compact ? 40 : 54, alignment: .leading)
                }
            }
        }
        .buttonStyle(StreamFocusStyle(compact: true))
        .focused($focusedChannel, equals: channel.id)
        .onChange(of: focusedChannel) { id in
            guard id == channel.id else { return }
            previewTask?.cancel()
            previewTask = Task { @MainActor in
                do { try await Task.sleep(nanoseconds: 400_000_000) } catch { return }
                viewModel.selectChannel(channel)
            }
        }
        .contextMenu {
            Button(viewModel.isFavorite(channel) ? "Remove Favourite" : "Add Favourite") {
                viewModel.toggleFavorite(channel)
            }
        }
        .accessibilityIdentifier("channel-\(channel.id)")
    }

    private func beginPlayback(_ channel: LiveChannel) {
        do {
            guard let source = try viewModel.playbackSource(for: channel) else {
                playbackErrorMessage = "This provider did not include a playable stream for this channel."
                showingPlaybackError = true
                return
            }
            viewModel.beginPlayback()
            playbackRequest = LivePlaybackRequest(channel: channel, source: source,
                queueIndex: viewModel.playbackQueueIndex(for: channel), queueCount: viewModel.playbackQueueCount)
        } catch {
            playbackErrorMessage = "This provider did not include a playable stream for this channel."
            showingPlaybackError = true
        }
    }
}

private struct LivePlaybackRequest: Identifiable {
    let channel: LiveChannel
    let source: PlaybackSource
    let queueIndex: Int
    let queueCount: Int
    var id: String { channel.id }
}

struct LibraryPageControls: View {
    let page: LibraryPage
    let move: (Int) -> Void
    var body: some View {
        if page.pageCount > 1 {
            HStack {
                Button("Previous Page") { move(page.number - 1) }.disabled(page.number == 0)
                Button("Next Page") { move(page.number + 1) }.disabled(page.number + 1 >= page.pageCount)
            }
        }
    }
}
