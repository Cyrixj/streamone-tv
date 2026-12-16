import SwiftUI

struct LiveTVView: View {
    @StateObject private var viewModel: LiveTVViewModel
    let account: XtreamAccount
    let onDisconnect: () -> Void

    @State private var showingDisconnectConfirmation = false
    @State private var showingClearFavoritesConfirmation = false
    @State private var showingClearLocalDataConfirmation = false
    @State private var showingPlaybackError = false
    @State private var playbackErrorMessage = ""
    @State private var playbackRequest: LivePlaybackRequest?
    @FocusState private var focusedCategory: String?

    init(service: any XtreamServicing, account: XtreamAccount, onDisconnect: @escaping () -> Void) {
        _viewModel = StateObject(wrappedValue: LiveTVViewModel(service: service))
        self.account = account
        self.onDisconnect = onDisconnect
    }

    private let columns = [GridItem(.adaptive(minimum: 300), spacing: 18)]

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
        .onReceive(NotificationCenter.default.publisher(for: .streamOneAccountDataCleared)) { notification in
            guard notification.object as? String == viewModel.accountScope else { return }
            viewModel.reloadSavedLocalData()
        }
        .onReceive(NotificationCenter.default.publisher(for: .streamOnePlaybackHistoryUpdated)) { notification in
            guard notification.object as? String == viewModel.accountScope else { return }
            viewModel.refreshRecentlyWatched()
        }
        .task { await viewModel.load() }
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
        .fullScreenCover(item: $playbackRequest, onDismiss: { viewModel.refreshRecentlyWatched() }) { request in
            PlaybackScreen(
                title: request.channel.name,
                streamURL: request.streamURL,
                progressStore: PlaybackProgressStore(accountScope: request.accountScope),
                progressID: "live:\(request.channel.id)",
                progressKind: "live",
                queueCount: request.queueCount,
                initialQueueIndex: request.queueIndex,
                queueItemAtIndex: { viewModel.playbackQueueItem(at: $0) },
                onQueueItemChanged: { item in
                    if let channel = viewModel.visibleChannels.first(where: { $0.id == item.id }) {
                        viewModel.selectChannel(channel)
                    }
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
                VStack(spacing: 7) {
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
        if viewModel.isLoading && viewModel.channels.isEmpty {
            VStack(spacing: 14) { ProgressView(); Text("Loading live channels…").foregroundStyle(.secondary) }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let error = viewModel.errorMessage, viewModel.channels.isEmpty {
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
            ScrollView {
                LazyVGrid(columns: columns, spacing: 22) {
                    ForEach(viewModel.visibleChannels) { channel in
                        channelCard(channel)
                    }
                }
                .padding(8)
            }
            .accessibilityIdentifier("liveChannelGrid")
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
            select: { viewModel.selectChannel(channel) }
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
                Text("\(viewModel.visibleChannels.count) channels")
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
            if let error = viewModel.errorMessage, !viewModel.channels.isEmpty {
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
            guard let streamURL = try viewModel.playbackURL(for: channel) else {
                playbackErrorMessage = "This provider did not include a playable stream for this channel."
                showingPlaybackError = true
                return
            }
            let queue = viewModel.visibleChannels
            let queueIndex = queue.firstIndex(where: { $0.id == channel.id }) ?? 0
            playbackRequest = LivePlaybackRequest(channel: channel, streamURL: streamURL, accountScope: viewModel.accountScope, queueIndex: queueIndex, queueCount: queue.count)
        } catch {
            playbackErrorMessage = "This provider did not include a playable stream for this channel."
            showingPlaybackError = true
        }
    }
}

private struct LivePlaybackRequest: Identifiable {
    let channel: LiveChannel
    let streamURL: URL
    let accountScope: String
    let queueIndex: Int
    let queueCount: Int

    var id: String { channel.id }
}

private struct ChannelCardView: View {
    let channel: LiveChannel
    let isFavorite: Bool
    let select: () -> Void

    @FocusState private var isFocused: Bool

    var body: some View {
        Button(action: select) {
            HStack(spacing: 14) {
                ChannelLogoImage(url: channel.logoURL)
                    .frame(width: 84, height: 84)
                    .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))

                VStack(alignment: .leading, spacing: 5) {
                    Text(channel.name)
                        .font(.headline)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                    if let number = channel.channelNumber {
                        Text("Channel \(number)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                if isFavorite { Image(systemName: "star.fill").foregroundStyle(.yellow) }
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 112, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 16)
                    .fill(Color.white.opacity(isFocused ? 0.12 : 0.055))
            )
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
