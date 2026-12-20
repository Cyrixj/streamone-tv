import SwiftUI

struct LiveTVView: View {
    @Environment(\.streamPalette) private var palette
    @ObservedObject var viewModel: LiveTVViewModel
    @AppStorage(ConnectionPreferences.compactLiveKey) private var compact = false
    @AppStorage(ConnectionPreferences.liveGridKey) private var grid = false
    @State private var showingPlaybackError = false
    @State private var playbackErrorMessage = ""
    @State private var playbackRequest: LivePlaybackRequest?
    /// The channel that was playing when fullscreen closed, until the list has focused it.
    @State private var returningChannel: String?
    @State private var selectionTask: Task<Void, Never>?
    @State private var categoryNames: [String: String] = [:]
    @FocusState private var focusedCategory: String?
    @FocusState private var focusedChannel: String?

    var body: some View {
        library
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            focusedCategory = viewModel.selectedCategoryID ?? "__all__"
            categoryNames = Dictionary(viewModel.categories.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        }
        .onChange(of: viewModel.categories) { values in
            categoryNames = Dictionary(values.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        }
        .onDisappear { selectionTask?.cancel() }
        .onChange(of: focusedChannel) { id in
            selectionTask?.cancel()
            // While fullscreen closes, tvOS focuses the channel it was opened from. That is not a choice.
            guard !viewModel.playbackActive, returningChannel == nil else { return }
            guard let id, let channel = viewModel.visibleChannels.first(where: { $0.id == id }) else { return }
            selectionTask = Task { @MainActor in
                do { try await Task.sleep(nanoseconds: 400_000_000) } catch { return }
                viewModel.selectChannel(channel)
            }
        }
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
        .task(id: viewModel.handoffChannelID) {
            guard let id = viewModel.handoffChannelID else { return }
            await viewModel.load()
            while viewModel.isLoading, !Task.isCancelled { try? await Task.sleep(nanoseconds: 100_000_000) }
            guard !Task.isCancelled else { return }
            viewModel.revealChannel(id: id)
            if let channel = viewModel.channel(id: id) {
                viewModel.selectChannel(channel)
                beginPlayback(channel)
            } else {
                playbackErrorMessage = "This channel is hidden or not available on this Apple TV."
                showingPlaybackError = true
            }
            viewModel.handoffChannelID = nil
        }
        .alert("Playback unavailable", isPresented: $showingPlaybackError) {
            Button("OK", role: .cancel) {}
        } message: { Text(playbackErrorMessage) }
        .fullScreenCover(item: $playbackRequest, onDismiss: {
            returningChannel = viewModel.selectedChannel?.id
            viewModel.endPlayback()
        }) { request in
            PlaybackScreen(title: request.channel.name, source: request.source,
                progressStore: PlaybackProgressStore(accountScope: viewModel.accountScope),
                progressID: "live:\(request.channel.id)", progressKind: "live",
                queueCount: request.queueCount, initialQueueIndex: request.queueIndex,
                queueItemAtIndex: { index in
                    guard let item = viewModel.playbackQueueItem(at: index),
                          !StreamNitStyle.isSeparator(item.title) else { return nil }
                    return item
                },
                onQueueItemChanged: { viewModel.selectPlayingChannel(id: $0.id) },
                artwork: request.channel.logoURL,
                channelGroupTitle: request.groupTitle,
                programmes: {
                    PlaybackProgrammes(current: viewModel.currentProgramme, next: viewModel.nextProgramme,
                                       loading: viewModel.isLoadingProgrammes)
                }
            ) { playbackRequest = nil }
        }
    }

    private var library: some View {
        HStack(alignment: .top, spacing: 0) {
            categories
                .frame(width: 490)
                .padding(.leading, 60)
                .focusSection()
                .onMoveCommand { direction in
                    guard direction == .right, focusedCategory != nil else { return }
                    let channel = viewModel.selectedChannel.flatMap { StreamNitStyle.isSeparator($0.name) ? nil : $0 }
                        ?? viewModel.visibleChannels.first { !StreamNitStyle.isSeparator($0.name) }
                    focusedChannel = channel?.id
                }
            LinearGradient(colors: [.white.opacity(0), .white.opacity(0.26), .white.opacity(0)], startPoint: .top, endPoint: .bottom)
                .frame(width: 2, height: 830)
                .padding(.top, 14)
                .padding(.leading, 32)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 16) {
                    let title = StreamNitStyle.nameAndTag(selectionTitle, isCategory: true)
                    Text(title.name).font(StreamNitStyle.font(36, bold: true)).lineLimit(1)
                    StreamTag(text: title.tag, size: 16)
                    Spacer(minLength: 12)
                    channelSearch(width: 260, height: 46)
                        .font(StreamNitStyle.font(22))
                        .offset(y: -12)
                }
                .frame(height: 64)
                .padding(.leading, 40).padding(.trailing, 60)
                channels
            }
            .padding(.leading, 16)
            .focusSection()
            .onMoveCommand { direction in
                guard !grid, focusedChannel != nil, direction == .left else { return }
                focusedCategory = selectionFocusID
            }
        }
        .padding(.top, 34)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .overlay(alignment: .top) {
            // Rows fade out at the bottom of the screen. This costs much less than a mask on the moving list.
            // The navigation above is 142 points high, and a TV screen always has 1080.
            LinearGradient(colors: [palette.background.opacity(0), palette.background.opacity(0.94)], startPoint: .top, endPoint: .bottom)
                .frame(height: 98)
                .offset(y: 1_080 - 142 - 96)
                .allowsHitTesting(false)
        }
        .ignoresSafeArea(edges: .bottom)
    }

    private var selectionTitle: String {
        if viewModel.showingRecentlyWatched { return "Recently Watched" }
        if viewModel.showingFavorites { return "Favorites" }
        if viewModel.showingRecentlyAdded { return "Recently Added" }
        return viewModel.selectedCategoryID.flatMap { categoryNames[$0] }.map(StreamNitStyle.displayName)
            ?? "All Live Streams"
    }

    private var selectionFocusID: String {
        if viewModel.showingRecentlyWatched { return "__recent__" }
        if viewModel.showingFavorites { return "__favorites__" }
        if viewModel.showingRecentlyAdded { return "__added__" }
        return viewModel.selectedCategoryID ?? "__all__"
    }

    private func channelSearch(width: CGFloat, height: CGFloat) -> some View {
        TextField("Search", text: $viewModel.searchText)
            .textFieldStyle(.plain)
            .frame(width: width, height: height)
            .accessibilityLabel("Search channels")
            .accessibilityIdentifier("channelSearchField")
    }

    private var categories: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 6) {
                if !viewModel.recentlyWatchedChannelIDs.isEmpty {
                    category("Recently Watched", icon: "clock.arrow.circlepath", id: "__recent__", selected: viewModel.showingRecentlyWatched) {
                        viewModel.selectRecentlyWatched()
                    }
                }
                category("Favorites", icon: "heart", id: "__favorites__",
                         selected: viewModel.showingFavorites) { viewModel.selectFavorites() }
                category("All Live Streams", icon: "square.on.square", id: "__all__", selected: viewModel.selectedCategoryID == nil &&
                         !viewModel.showingFavorites && !viewModel.showingRecentlyWatched && !viewModel.showingRecentlyAdded) { viewModel.selectAll() }
                Text("My Playlist").font(StreamNitStyle.font(30, bold: true))
                    .padding(.leading, 24).padding(.top, 26).padding(.bottom, 12)
                if !viewModel.recentlyAddedChannelIDs.isEmpty {
                    category("Recently Added", icon: "clock", id: "__added__", selected: viewModel.showingRecentlyAdded) {
                        viewModel.selectRecentlyAdded()
                    }
                }
                ForEach(viewModel.categories) { item in
                    category(item.name, icon: item.id.hasPrefix("custom-") ? "folder" : "line.3.horizontal", id: item.id, selected: viewModel.selectedCategoryID == item.id) {
                        viewModel.selectCategory(item)
                    }
                }
            }
            .padding(.bottom, 80)
        }
    }

    private func category(_ title: String, icon: String, id: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { categoryLabel(title, icon: icon) }
        .buttonStyle(StreamNitButtonStyle(radius: 32, selected: selected))
        .focused($focusedCategory, equals: id)
        .accessibilityIdentifier("category-\(id)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func categoryLabel(_ title: String, icon: String) -> some View {
        let parts = StreamNitStyle.nameAndTag(title, isCategory: true)
        let hasCode = StreamNitStyle.displayName(title) != title.trimmingCharacters(in: .whitespacesAndNewlines)
        return HStack(spacing: 20) {
            Group {
                if hasCode {
                    let code = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(2))
                    Text(code).font(StreamNitStyle.font(16, bold: true)).frame(width: 44, height: 30)
                        .background(Self.codeColor(code), in: RoundedRectangle(cornerRadius: 7))
                } else {
                    Image(systemName: icon).font(.system(size: 27, weight: .medium))
                }
            }
            .frame(width: 46)
            Text(parts.name).font(StreamNitStyle.font(28)).lineLimit(1)
            StreamTag(text: parts.tag)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 24)
        .frame(height: 64)
    }

    private static func codeColor(_ code: String) -> Color {
        switch code {
        case "AL", "CH", "TR", "AT": return Color(red: 0.784, green: 0.063, blue: 0.180)
        case "UK", "GB", "FR", "US": return Color(red: 0.122, green: 0.235, blue: 0.533)
        default: return .white.opacity(0.18)
        }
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
                    Group {
                        if grid {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 18)], spacing: 18) {
                                ForEach(viewModel.visibleChannels) { channel in card(channel).id(channel.id) }
                                more
                            }
                        } else {
                            LazyVStack(spacing: 10) {
                                ForEach(viewModel.visibleChannels) { channel in
                                    // The focused row is larger than its place, so it goes on top of the others.
                                    card(channel).id(channel.id).zIndex(focusedChannel == channel.id ? 1 : 0)
                                }
                                more
                            }
                        }
                    }
                    .padding(.top, 12).padding(.bottom, 90)
                    .padding(.leading, 40).padding(.trailing, 60)
                }
                .onChange(of: focusedChannel) { id in
                    if let id { proxy.scrollTo(id) }
                }
                .task(id: returningChannel) {
                    guard let id = returningChannel else { return }
                    proxy.scrollTo(id, anchor: .center)
                    await FocusRestore.run(isFocused: { focusedChannel == id }) { focusedChannel = id }
                    if !Task.isCancelled { returningChannel = nil }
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

    @ViewBuilder private func card(_ channel: LiveChannel) -> some View {
        if !StreamNitStyle.isSeparator(channel.name) {
            channelButton(channel)
        }
    }

    @ViewBuilder private func channelButton(_ channel: LiveChannel) -> some View {
        let selected = viewModel.selectedChannel?.id == channel.id
        let button = Button {
            selectionTask?.cancel()
            viewModel.selectChannel(channel)
            beginPlayback(channel)
        } label: {
            if grid {
                let name = StreamNitStyle.nameAndTag(channel.name).name
                VStack(spacing: 12) {
                    ChannelTile(name: name, url: channel.logoURL, localData: channel.customLogoData, width: 196, height: 104)
                    Text(StreamNitStyle.displayName(channel.name)).font(StreamNitStyle.font(23, bold: true)).lineLimit(1)
                }
                .padding(12)
                .frame(maxWidth: .infinity)
            } else {
                LiveChannelRow(channel: channel, favorite: viewModel.isFavorite(channel), selected: selected, compact: compact,
                               programmes: { await viewModel.programmes(for: $0) })
            }
        }
        Group {
            if grid { button.buttonStyle(StreamNitButtonStyle(radius: 34, selected: selected)) }
            else { button.buttonStyle(LiveChannelRowStyle()) }
        }
        .focused($focusedChannel, equals: channel.id)
        .contextMenu {
            Button(viewModel.isFavorite(channel) ? "Remove Favourite" : "Add Favourite") {
                viewModel.toggleFavorite(channel)
            }
        }
        .accessibilityIdentifier("channel-\(channel.id)")
    }

    private func beginPlayback(_ channel: LiveChannel) {
        guard playbackRequest == nil else { return }
        do {
            guard let source = try viewModel.playbackSource(for: channel) else {
                playbackErrorMessage = "This provider did not include a playable stream for this channel."
                showingPlaybackError = true
                return
            }
            viewModel.beginPlayback()
            playbackRequest = LivePlaybackRequest(channel: channel, source: source,
                queueIndex: viewModel.playbackQueueIndex(for: channel), queueCount: viewModel.playbackQueueCount,
                groupTitle: selectionTitle)
        } catch {
            playbackErrorMessage = "This provider did not include a playable stream for this channel."
            showingPlaybackError = true
        }
    }
}

private struct LiveChannelRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(RoundedRectangle(cornerRadius: 32))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// One wide row: logo, name, and what is on. The focused row is cream and slightly larger.
private struct LiveChannelRow: View {
    @Environment(\.isFocused) private var focused
    @Environment(\.streamPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let channel: LiveChannel
    let favorite: Bool
    let selected: Bool
    let compact: Bool
    let programmes: (LiveChannel) async -> [EPGProgram]?
    @State private var schedule: [EPGProgram] = []
    @State private var checked = false
    @State private var now = Date()

    var body: some View {
        let parts = StreamNitStyle.nameAndTag(channel.name)
        let height: CGFloat = compact ? 78 : 96
        let tile: CGFloat = (compact ? 62 : 80) + (focused ? 14 : 0)
        let shape = RoundedRectangle(cornerRadius: focused ? 36 : 32, style: .continuous)
        HStack(spacing: 28) {
            ChannelTile(name: parts.name, url: channel.logoURL, localData: channel.customLogoData,
                        width: tile * 2.02, height: tile, radius: compact ? 20 : 25, textSize: focused ? 34 : 31)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text(parts.name).font(StreamNitStyle.font(focused ? 34 : 30, bold: true)).lineLimit(1)
                    StreamTag(text: parts.tag)
                }
                programme
            }
            Spacer(minLength: 0)
            if favorite {
                Image(systemName: "heart.fill").font(.system(size: 24))
                    .foregroundStyle(focused ? Color(red: 0.184, green: 0.435, blue: 0.816) : .white)
            }
        }
        .foregroundStyle(focused ? StreamDesign.ink : .white)
        .padding(.leading, focused ? 10 : 8)
        .padding(.trailing, focused ? 44 : 34)
        .frame(height: height + (focused ? 18 : 0))
        .background {
            if focused {
                shape.fill(palette.cream).shadow(color: .black.opacity(0.45), radius: 24, y: 18)
            } else {
                shape.fill(LinearGradient(colors: [.white.opacity(selected ? 0.17 : 0.105), .white.opacity(selected ? 0.12 : 0.07)],
                                          startPoint: .top, endPoint: .bottom))
                    .overlay { shape.strokeBorder(.white.opacity(selected ? 0.16 : 0.05), lineWidth: 1) }
            }
        }
        // Grows over the gap and the margins, so the other rows do not move.
        .padding(.vertical, focused ? -9 : 0)
        .padding(.horizontal, focused ? -20 : 0)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: focused)
        .task(id: channel.id) { await follow() }
    }

    @ViewBuilder private var programme: some View {
        let current = schedule.current(at: now)
        HStack(spacing: 22) {
            // Empty until the guide has answered, so the text does not change twice.
            Text(current?.title ?? (checked ? "No programme information" : " ")).lineLimit(1)
                .foregroundStyle(focused ? (current == nil ? StreamDesign.mutedInk : StreamDesign.ink) : .white.opacity(0.74))
            if focused, current != nil, let next = schedule.next(at: now) {
                Text("Next \(next.title)").lineLimit(1).foregroundStyle(StreamDesign.mutedInk)
            }
        }
        .font(StreamNitStyle.font(23))
    }

    private func follow() async {
        while !Task.isCancelled {
            let loaded = await programmes(channel)
            guard !Task.isCancelled else { return }
            if let loaded { schedule = loaded }
            checked = true
            now = Date()
            let wait = schedule.current(at: now)?.endDate?.timeIntervalSince(now) ?? 900
            do { try await Task.sleep(nanoseconds: UInt64(min(max(wait + 1, 30), 1_800) * 1_000_000_000)) } catch { return }
        }
    }
}

private struct LivePlaybackRequest: Identifiable {
    let channel: LiveChannel
    let source: PlaybackSource
    let queueIndex: Int
    let queueCount: Int
    let groupTitle: String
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
