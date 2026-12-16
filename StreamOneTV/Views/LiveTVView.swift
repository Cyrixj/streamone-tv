import SwiftUI

struct LiveTVView: View {
    @ObservedObject var viewModel: LiveTVViewModel
    let account: XtreamAccount
    @ObservedObject var playlistManager: PlaylistManager
    let onDisconnect: () -> Void

    @State private var showingDisconnectConfirmation = false
    @State private var showingPlaylistSettings = false
    @State private var showingClearFavoritesConfirmation = false
    @State private var showingClearLocalDataConfirmation = false
    @State private var showingPlaybackError = false
    @State private var playbackErrorMessage = ""
    @State private var playbackRequest: LivePlaybackRequest?
    @State private var previewTask: Task<Void, Never>?
    @FocusState private var focusedCategory: String?

    init(viewModel: LiveTVViewModel, account: XtreamAccount, playlistManager: PlaylistManager, onDisconnect: @escaping () -> Void) {
        self.viewModel = viewModel
        self.account = account
        self.playlistManager = playlistManager
        self.onDisconnect = onDisconnect
    }

    var body: some View {
        VStack(spacing: 16) {
            header
            HStack(alignment: .top, spacing: 26) {
                categoryNavigation
                    .frame(width: 330)
                channelContent
            }
            selectedChannelPanel
                .frame(height: 124)
        }
        .padding(.horizontal, 58)
        .padding(.vertical, 26)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.gradient)
        .onAppear { focusedCategory = viewModel.selectedCategoryID ?? "__all__" }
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
        .sheet(isPresented: $showingPlaylistSettings) {
            PlaylistSettingsView(manager: playlistManager)
        }
        .confirmationDialog("Disconnect provider?", isPresented: $showingDisconnectConfirmation, titleVisibility: .visible) {
            Button("Disconnect and Remove Saved Login", role: .destructive, action: onDisconnect)
            Button("Clear Saved Favourites", role: .destructive) { showingClearFavoritesConfirmation = true }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("Disconnect removes saved credentials from Keychain. Favourites remain on this Apple TV unless you clear them.")
        }
        .alert("Clear saved favourites?", isPresented: $showingClearFavoritesConfirmation) {
            Button("Clear Favourites for This Account", role: .destructive) { viewModel.clearSavedFavorites() }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("Only favourites saved for this provider account will be removed.")
        }
        .alert("Clear saved data for this account?", isPresented: $showingClearLocalDataConfirmation) {
            Button("Clear Account Data", role: .destructive) { viewModel.clearSavedLocalData() }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("This removes this account’s favourites, viewing history, playback progress, recent searches, and saved category choices from this Apple TV. It does not remove your saved login.")
        }
        .alert("Playback unavailable", isPresented: $showingPlaybackError) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(playbackErrorMessage)
        }
        .fullScreenCover(item: $playbackRequest, onDismiss: { viewModel.endPlayback() }) { request in
            PlaybackScreen(
                title: request.channel.name,
                source: request.source,
                progressStore: PlaybackProgressStore(accountScope: request.accountScope),
                progressID: "live:\(request.channel.id)",
                progressKind: "live",
                queueCount: request.queueCount,
                initialQueueIndex: request.queueIndex,
                queueItemAtIndex: { viewModel.playbackQueueItem(at: $0) },
                onQueueItemChanged: { item in
                    viewModel.selectPlayingChannel(id: item.id)
                }
            ) {
                playbackRequest = nil
            }
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text("Live TV").font(.title.weight(.bold))
                if let expirationDate = account.expirationDate {
                    Text("Account expires \(expirationDate.formatted(date: .abbreviated, time: .omitted))")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            Spacer()
            TextField("Search channels", text: $viewModel.searchText)
                .textFieldStyle(.plain)
                .padding(.horizontal, 16)
                .frame(width: 330, height: 50)
                .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
                .accessibilityIdentifier("channelSearchField")
            Button("Playlist Manager") { showingPlaylistSettings = true }
            Button("Clear Saved Data") { showingClearLocalDataConfirmation = true }
                .accessibilityIdentifier("clearAccountDataButton")
            Button("Disconnect") { showingDisconnectConfirmation = true }
                .accessibilityIdentifier("disconnectButton")
        }
    }

    private var categoryNavigation: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Browse").font(.headline).foregroundStyle(.secondary).padding(.leading, 14)
            ScrollView {
                LazyVStack(spacing: 7) {
                    categoryButton("All Channels", id: "__all__", selected: !viewModel.showingFavorites && !viewModel.showingRecentlyWatched && viewModel.selectedCategoryID == nil) {
                        viewModel.selectAll()
                    }
                    categoryButton("Favourites", id: "__favorites__", selected: viewModel.showingFavorites) {
                        viewModel.selectFavorites()
                    }
                    if !viewModel.recentlyWatchedChannelIDs.isEmpty {
                        categoryButton("Recently Watched", id: "__recent__", selected: viewModel.showingRecentlyWatched) {
                            viewModel.selectRecentlyWatched()
                        }
                    }
                    ForEach(viewModel.categories) { category in
                        categoryButton(category.name, id: category.id, selected: viewModel.selectedCategoryID == category.id && !viewModel.showingFavorites && !viewModel.showingRecentlyWatched) {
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
                Text(title)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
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
        .accessibilityIdentifier("category-\(id)")
    }

    @ViewBuilder
    private var channelContent: some View {
        if viewModel.isLoading && viewModel.page.totalCount == 0 {
            VStack(spacing: 14) { ProgressView(); Text("Loading live channels…").foregroundStyle(.secondary) }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let error = viewModel.errorMessage, viewModel.page.totalCount == 0 {
            VStack(spacing: 16) {
                Image(systemName: "wifi.exclamationmark").font(.largeTitle).foregroundStyle(.orange)
                Text(error).font(.title3).multilineTextAlignment(.center)
                Button("Retry") { Task { await viewModel.load() } }
                    .accessibilityIdentifier("retryLiveTVButton")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if viewModel.visibleChannels.isEmpty {
            VStack(spacing: 14) {
                Image(systemName: "antenna.radiowaves.left.and.right").font(.largeTitle).foregroundStyle(.secondary)
                Text("No Channels").font(.title2.weight(.semibold))
                Text(emptyResultsMessage)
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 8) {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(viewModel.visibleChannels) { channel in
                            channelCard(channel)
                        }
                    }
                    .padding(8)
                }
                .id(viewModel.page.number)
                LibraryPageControls(page: viewModel.page, move: viewModel.movePage)
            }
            .accessibilityIdentifier("liveChannelList")
        }
    }

    private var emptyResultsMessage: String {
        if !viewModel.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "No channels match your search. Try another name."
        }
        if viewModel.showingFavorites { return "Mark a channel as a favourite to find it here." }
        return "This category does not contain any channels."
    }

    private func channelCard(_ channel: LiveChannel) -> some View {
        ChannelCardView(
            channel: channel,
            isFavorite: viewModel.isFavorite(channel),
            onFocus: {
                previewTask?.cancel()
                previewTask = Task { @MainActor in
                    do { try await Task.sleep(nanoseconds: 500_000_000) } catch { return }
                    viewModel.selectChannel(channel)
                }
            },
            select: {
                previewTask?.cancel()
                viewModel.selectChannel(channel)
                beginPlayback(channel)
            }
        )
        .accessibilityIdentifier("channel-\(channel.id)")
    }

    private var selectedChannelPanel: some View {
        HStack(spacing: 18) {
            VStack(alignment: .leading, spacing: 7) {
                Text("SELECTED CHANNEL").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                Text(viewModel.selectedChannel?.name ?? "Choose a channel")
                    .font(.headline.weight(.semibold))
                    .lineLimit(1)
                    .accessibilityIdentifier("selectedChannelName")
                Text("\(viewModel.page.totalCount) channels")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 3) {
                if viewModel.isLoadingProgrammes {
                    ProgressView().controlSize(.small).accessibilityLabel("Loading programme information")
                } else if viewModel.selectedChannelProgrammes.isEmpty {
                    Text("Programme information unavailable")
                        .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                } else {
                    if let current = viewModel.currentProgramme {
                        Text("NOW  \(current.title)").font(.caption2.weight(.semibold)).lineLimit(1)
                    }
                    if let next = viewModel.nextProgramme {
                        Text("NEXT  \(next.title)").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            .frame(maxWidth: 380, alignment: .leading)
            Spacer()
            if let channel = viewModel.selectedChannel {
                Button {
                    beginPlayback(channel)
                } label: {
                    Label("Play Live", systemImage: "play.fill")
                }
                .accessibilityIdentifier("playLiveButton")
                Button {
                    viewModel.toggleFavorite(channel)
                } label: {
                    Label(viewModel.isFavorite(channel) ? "Remove Favourite" : "Add Favourite", systemImage: viewModel.isFavorite(channel) ? "star.slash" : "star")
                }
                .accessibilityIdentifier("favoriteChannelButton")
            }
            if let error = viewModel.errorMessage, viewModel.page.totalCount > 0 {
                Button("Retry") { Task { await viewModel.load() } }
                    .accessibilityLabel("Retry loading live TV: \(error)")
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 18))
    }

    private func beginPlayback(_ channel: LiveChannel) {
        do {
            guard let source = try viewModel.playbackSource(for: channel) else {
                playbackErrorMessage = "This provider did not include a playable stream for this channel."
                showingPlaybackError = true
                return
            }
            viewModel.beginPlayback()
            playbackRequest = LivePlaybackRequest(channel: channel, source: source, accountScope: viewModel.accountScope,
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
    let accountScope: String
    let queueIndex: Int
    let queueCount: Int

    var id: String { channel.id }
}

private struct ChannelCardView: View {
    let channel: LiveChannel
    let isFavorite: Bool
    let onFocus: () -> Void
    let select: () -> Void

    @FocusState private var isFocused: Bool

    var body: some View {
        Button(action: select) {
            HStack(spacing: 14) {
                ChannelLogoImage(url: channel.logoURL, localData: channel.customLogoData)
                    .frame(width: 52, height: 48)
                Text(channel.name).font(.headline).lineLimit(2)
                Spacer(minLength: 8)
                if let number = channel.channelNumber {
                    Text(number).font(.caption).foregroundStyle(.secondary)
                }
                if isFavorite { Image(systemName: "star.fill").foregroundStyle(.yellow) }
                Image(systemName: "play.fill").foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
            .background(Color.white.opacity(isFocused ? 0.18 : 0.055), in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .focused($isFocused)
        .onChange(of: isFocused) { focused in
            if focused { onFocus() }
        }
    }
}

struct LibraryPageControls: View {
    let page: LibraryPage
    let move: (Int) -> Void

    var body: some View {
        if page.pageCount > 1 {
            HStack(spacing: 18) {
                Button("Previous Page") { move(page.number - 1) }.disabled(page.number == 0)
                Text("Page \(page.number + 1) of \(page.pageCount)").font(.caption).foregroundStyle(.secondary)
                Button("Next Page") { move(page.number + 1) }.disabled(page.number + 1 >= page.pageCount)
            }
            .accessibilityIdentifier("libraryPageControls")
        }
    }
}
