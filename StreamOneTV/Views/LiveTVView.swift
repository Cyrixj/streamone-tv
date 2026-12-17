import SwiftUI

struct LiveTVView: View {
    @Environment(\.streamPalette) private var palette
    @EnvironmentObject private var themeArtwork: StreamThemeArtwork
    @AppStorage(StreamAppearance.storageKey) private var appearance = StreamAppearance.defaultValue
    @ObservedObject var viewModel: LiveTVViewModel
    let account: XtreamAccount
    @ObservedObject var playlistManager: PlaylistManager
    let onDisconnect: () -> Void
    @AppStorage(ConnectionPreferences.compactLiveKey) private var compact = false
    @AppStorage(ConnectionPreferences.liveGridKey) private var grid = false
    @State private var showingPlaybackError = false
    @State private var playbackErrorMessage = ""
    @State private var playbackRequest: LivePlaybackRequest?
    @State private var previewSession: LivePreviewSession?
    @State private var previewState: PlaybackState = .idle
    @State private var previewTask: Task<Void, Never>?
    @Environment(\.scenePhase) private var scenePhase
    @State private var categoryNames: [String: String] = [:]
    @FocusState private var focusedCategory: String?
    @FocusState private var focusedChannel: String?
    @FocusState private var previewFocused: Bool

    var body: some View {
        Group {
            if palette.isStreamNit { streamNitLibrary }
            else { glassLibrary }
        }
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
        .onDisappear {
            previewTask?.cancel()
            stopPreview()
        }
        .onChange(of: viewModel.selectedChannel?.id) { id in
            if previewSession?.id != id { stopPreview() }
        }
        .onChange(of: focusedChannel) { id in
            previewTask?.cancel()
            guard let id, let channel = viewModel.visibleChannels.first(where: { $0.id == id }) else { return }
            previewTask = Task { @MainActor in
                do { try await Task.sleep(nanoseconds: 400_000_000) } catch { return }
                viewModel.selectChannel(channel)
            }
        }
        .onChange(of: scenePhase) { phase in
            if phase != .active { stopPreview() }
        }
        .onChange(of: appearance) { value in
            if StreamAppearance.resolve(value) != .streamNit { stopPreview() }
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
                queueItemAtIndex: { index in
                    guard let item = viewModel.playbackQueueItem(at: index),
                          !palette.isStreamNit || !StreamNitStyle.isSeparator(item.title) else { return nil }
                    return item
                },
                onQueueItemChanged: { viewModel.selectPlayingChannel(id: $0.id) },
                artwork: request.channel.logoURL,
                channelGroupTitle: request.groupTitle,
                currentProgramme: { viewModel.currentProgramme?.title },
                existingCoordinator: request.previewCoordinator
            ) { playbackRequest = nil }
        }
    }

    private var glassLibrary: some View {
        VStack(alignment: .leading, spacing: 22) {
            header
            HStack(alignment: .top, spacing: 32) {
                categories.frame(width: 370).focusSection()
                Rectangle().fill(Color.white.opacity(0.10)).frame(width: 1)
                channels.frame(maxWidth: .infinity).focusSection()
            }
        }
        .padding(.horizontal, 58).padding(.vertical, 24)
    }

    private var streamNitLibrary: some View {
        HStack(alignment: .top, spacing: 24) {
            categories
                .padding(.horizontal, 16).padding(.vertical, 26)
                .frame(width: 540, height: 890)
                .background { StreamNitPanel() }
                .focusSection()
                .onMoveCommand { direction in
                    guard direction == .right, focusedCategory != nil else { return }
                    let channel = viewModel.selectedChannel.flatMap { StreamNitStyle.isSeparator($0.name) ? nil : $0 }
                        ?? viewModel.visibleChannels.first { !StreamNitStyle.isSeparator($0.name) }
                    focusedChannel = channel?.id
                }
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text(selectionTitle).font(StreamNitStyle.font(32, bold: true)).lineLimit(1)
                    Spacer(minLength: 12)
                    channelSearch(width: 220, height: 42)
                        .font(StreamNitStyle.font(21))
                }.padding(.horizontal, 16)
                channels
                    .clipped()
            }
            .padding(.horizontal, 24).padding(.top, 24).padding(.bottom, 16)
            .frame(width: 684, height: 890)
            .background { StreamNitPanel() }
            .focusSection()
            .onMoveCommand { direction in
                guard !grid, focusedChannel != nil else { return }
                switch direction {
                case .left: focusedCategory = selectionFocusID
                case .right:
                    if let channel = viewModel.selectedChannel, !StreamNitStyle.isSeparator(channel.name) {
                        previewFocused = true
                    }
                default: break
                }
            }
            preview
                .padding(24)
                .frame(width: 528, height: 890, alignment: .topLeading)
                .background { StreamNitPanel() }
                .focusSection()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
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

    @ViewBuilder private var preview: some View {
        if let channel = viewModel.selectedChannel, !StreamNitStyle.isSeparator(channel.name) {
            let title = StreamNitStyle.displayName(channel.name)
            let activePreview = previewSession.flatMap { $0.id == channel.id ? $0 : nil }
            VStack(alignment: .leading, spacing: 20) {
                Button {
                    previewTask?.cancel()
                    if activePreview == nil { startPreview(channel) }
                    else { beginPlayback(channel) }
                } label: {
                    ZStack(alignment: .bottomTrailing) {
                        if let activePreview {
                            StreamNitPreviewVideo(coordinator: activePreview.coordinator, state: $previewState)
                        } else {
                            ChannelLogoImage(url: channel.logoURL, localData: channel.customLogoData, fill: false,
                                             placeholderTitle: title, maximumPixelSize: 720)
                        }
                        Image(systemName: activePreview == nil ? "play.fill" : "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 25, weight: .semibold)).padding(18)
                            .background(.black.opacity(0.45), in: Circle())
                            .padding(18)
                    }
                    .frame(width: 480, height: 290)
                    .background(palette.raised, in: RoundedRectangle(cornerRadius: 34))
                    .clipShape(RoundedRectangle(cornerRadius: 34))
                }
                .buttonStyle(StreamNitButtonStyle(radius: 34, outline: true))
                .focused($previewFocused)
                .accessibilityLabel(activePreview == nil ? "Preview \(title)" : "Watch \(title) in fullscreen")
                .accessibilityValue(previewState == .playing ? "Playing" : "")
                .accessibilityIdentifier("streamNitPreviewPlay")
                Text(title).font(StreamNitStyle.font(52, bold: true)).lineLimit(2)
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    programmePreview(at: context.date)
                }
                if activePreview != nil {
                    Button("Stop Preview", action: stopPreview).buttonStyle(StreamFocusStyle(compact: true))
                }
            }
        } else {
            Text("Select a channel").font(StreamNitStyle.font(32, bold: true))
                .foregroundStyle(StreamNitStyle.secondary)
        }
    }

    private func programmePreview(at date: Date) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            let current = viewModel.currentProgramme
            Text(current?.title ?? "Programme information unavailable")
                .font(StreamNitStyle.font(27)).lineLimit(3)
            if let start = current?.startDate, let end = current?.endDate, end > start {
                let progress = min(1, max(0, date.timeIntervalSince(start) / end.timeIntervalSince(start)))
                GeometryReader { geometry in
                    Capsule().fill(.white.opacity(0.25))
                    Capsule().fill(.white).frame(width: geometry.size.width * progress)
                }
                .frame(height: 8)
                .accessibilityLabel("Programme progress")
                .accessibilityValue(progress.formatted(.percent.precision(.fractionLength(0))))
            }
            if let next = viewModel.nextProgramme {
                Text("Next: \(next.title)").font(StreamNitStyle.font(23))
                    .foregroundStyle(StreamNitStyle.secondary).lineLimit(3)
            }
        }
    }

    private var header: some View {
        HStack {
            StreamSectionHeading(title: "Live TV")
            Spacer()
            channelSearch(width: 330, height: 50)
        }
    }

    private func channelSearch(width: CGFloat, height: CGFloat) -> some View {
        TextField(palette.isStreamNit ? "Search" : "Search channels", text: $viewModel.searchText)
            .textFieldStyle(.plain)
            .frame(width: width, height: height)
            .accessibilityLabel("Search channels")
            .accessibilityIdentifier("channelSearchField")
    }

    private var categories: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !palette.isStreamNit {
                Text("Browse").font(.headline.weight(.medium)).foregroundStyle(StreamDesign.muted).padding(.leading, 14)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: palette.isStreamNit ? 4 : 7) {
                    if !viewModel.recentlyWatchedChannelIDs.isEmpty {
                        category("Recently Watched", icon: "clock.arrow.circlepath", id: "__recent__", selected: viewModel.showingRecentlyWatched) {
                            viewModel.selectRecentlyWatched()
                        }
                    }
                    category(palette.isStreamNit ? "Favorites" : "Favourites", icon: "heart", id: "__favorites__",
                             selected: viewModel.showingFavorites) { viewModel.selectFavorites() }
                    category("All Live Streams", icon: "tv", id: "__all__", selected: viewModel.selectedCategoryID == nil &&
                             !viewModel.showingFavorites && !viewModel.showingRecentlyWatched && !viewModel.showingRecentlyAdded) { viewModel.selectAll() }
                    if palette.isStreamNit {
                        Text("My Playlist").font(StreamNitStyle.font(30, bold: true))
                            .padding(.leading, 30).padding(.top, 25).padding(.bottom, 10)
                    }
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
                }.padding(palette.isStreamNit ? 0 : 6)
            }
        }
    }

    private func category(_ title: String, icon: String, id: String, selected: Bool, action: @escaping () -> Void) -> some View {
        let button = Button(action: action) {
            if palette.isStreamNit { streamNitCategory(title, icon: icon) }
            else {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.callout).frame(width: 22)
                    .foregroundStyle(selected ? palette.accent : StreamDesign.muted)
                Text(title).lineLimit(id.hasPrefix("__") ? 1 : 2)
                    .minimumScaleFactor(0.85).multilineTextAlignment(.leading)
                Spacer(minLength: 4)
            }.font(.callout.weight(selected ? .semibold : .medium)).frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
            }
        }
        return styledCategory(button, selected: selected)
        .focused($focusedCategory, equals: id)
        .accessibilityIdentifier("category-\(id)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private func styledCategory<Label: View>(_ button: Button<Label>, selected: Bool) -> some View {
        if palette.isStreamNit { button.buttonStyle(StreamNitButtonStyle(radius: 36, selected: selected)) }
        else { button.buttonStyle(StreamSidebarStyle(selected: selected)) }
    }

    private func streamNitCategory(_ title: String, icon: String) -> some View {
        let display = StreamNitStyle.displayName(title)
        let suffixes = ["PREMIUM RAW", "GOLD RAW", "VIP RAW", "PREMIUM", "GOLD", "VIP", "KIDS", "HD"]
        let badge = suffixes.first { display.uppercased().hasSuffix(" " + $0) }
        let name = badge.map { String(display.dropLast($0.count + 1)) } ?? display
        return HStack(spacing: 22) {
            if display != title {
                Text(String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(2)))
                    .font(StreamNitStyle.font(17, bold: true)).frame(width: 46, height: 32)
                    .background(palette.raised, in: RoundedRectangle(cornerRadius: 6))
            } else {
                Image(systemName: icon).font(.system(size: 28)).frame(width: 46)
            }
            Text(name).font(StreamNitStyle.font(28)).lineLimit(1)
            Spacer(minLength: 0)
            if let badge {
                Text(badge).font(StreamNitStyle.font(15, bold: true)).tracking(2)
                    .foregroundStyle(StreamNitStyle.secondary).lineLimit(1)
            }
        }
        .padding(.horizontal, 30)
        .frame(height: 62)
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
                        }.padding(palette.isStreamNit ? 0 : 8)
                    } else {
                        LazyVStack(spacing: palette.isStreamNit ? 14 : (compact ? 5 : 9)) {
                            ForEach(viewModel.visibleChannels) { channel in card(channel).id(channel.id) }
                            more
                        }.padding(palette.isStreamNit ? 0 : 8)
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

    @ViewBuilder private func card(_ channel: LiveChannel) -> some View {
        if !palette.isStreamNit || !StreamNitStyle.isSeparator(channel.name) {
            channelButton(channel)
        }
    }

    private func channelButton(_ channel: LiveChannel) -> some View {
        let displayName = palette.isStreamNit ? StreamNitStyle.displayName(channel.name) : channel.name
        let button = Button {
            previewTask?.cancel()
            viewModel.selectChannel(channel)
            beginPlayback(channel)
        } label: {
            Group {
                if palette.isStreamNit && !grid {
                    streamNitChannel(channel, title: displayName)
                } else if grid {
                    VStack(spacing: 8) {
                        StreamArtwork(title: channel.name, url: channel.logoURL, localData: channel.customLogoData, fill: false)
                            .frame(width: 100, height: 58)
                        Text(displayName).lineLimit(2).multilineTextAlignment(.center)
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
        return styledChannel(button, selected: viewModel.selectedChannel?.id == channel.id)
        .focused($focusedChannel, equals: channel.id)
        .contextMenu {
            Button(viewModel.isFavorite(channel) ? "Remove Favourite" : "Add Favourite") {
                viewModel.toggleFavorite(channel)
            }
        }
        .accessibilityIdentifier("channel-\(channel.id)")
    }

    @ViewBuilder private func styledChannel<Label: View>(_ button: Button<Label>, selected: Bool) -> some View {
        if palette.isStreamNit { button.buttonStyle(StreamNitButtonStyle(selected: selected)) }
        else { button.buttonStyle(StreamFocusStyle(compact: true)) }
    }

    private func streamNitChannel(_ channel: LiveChannel, title: String) -> some View {
        HStack(spacing: 28) {
            StreamArtwork(title: title, url: channel.logoURL, localData: channel.customLogoData, fill: false)
                .frame(width: 150, height: compact ? 70 : 92)
                .background(palette.raised, in: RoundedRectangle(cornerRadius: 24))
                .clipShape(RoundedRectangle(cornerRadius: 24))
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(StreamNitStyle.font(31, bold: true)).lineLimit(2)
                let category = channel.categoryID.flatMap { categoryNames[$0] }.map(StreamNitStyle.displayName)
                if let subtitle = (viewModel.selectedChannel?.id == channel.id ? viewModel.currentProgramme?.title : nil) ?? category {
                    Text(subtitle).font(StreamNitStyle.font(22)).foregroundStyle(StreamNitStyle.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if viewModel.isFavorite(channel) {
                Image(systemName: "heart.fill").foregroundStyle(palette.accent)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: compact ? 92 : 116)
    }

    private func beginPlayback(_ channel: LiveChannel) {
        guard playbackRequest == nil else { return }
        do {
            guard let source = try viewModel.playbackSource(for: channel) else {
                playbackErrorMessage = "This provider did not include a playable stream for this channel."
                showingPlaybackError = true
                return
            }
            let promoted = previewSession.flatMap { $0.id == channel.id ? $0.coordinator : nil }
            if promoted != nil { previewSession = nil }
            else { stopPreview() }
            viewModel.beginPlayback()
            playbackRequest = LivePlaybackRequest(channel: channel, source: source,
                queueIndex: viewModel.playbackQueueIndex(for: channel), queueCount: viewModel.playbackQueueCount,
                groupTitle: selectionTitle, previewCoordinator: promoted)
        } catch {
            playbackErrorMessage = "This provider did not include a playable stream for this channel."
            showingPlaybackError = true
        }
    }

    private func startPreview(_ channel: LiveChannel) {
        guard playbackRequest == nil, previewSession?.id != channel.id else { return }
        stopPreview()
        guard let source = try? viewModel.playbackSource(for: channel) else {
            playbackErrorMessage = "This provider did not include a playable stream for this channel."
            showingPlaybackError = true
            return
        }
        let coordinator = PlaybackCoordinator(source: source,
            progressStore: PlaybackProgressStore(accountScope: viewModel.accountScope),
            progressID: "live:\(channel.id)", parentID: nil, title: channel.name, kind: "live", resumeEnabled: false)
        previewSession = LivePreviewSession(id: channel.id, coordinator: coordinator)
    }

    private func stopPreview() {
        previewSession?.coordinator.stop()
        previewSession = nil
        previewState = .idle
    }
}

private struct LivePreviewSession {
    let id: String
    let coordinator: PlaybackCoordinator
}

private struct LivePlaybackRequest: Identifiable {
    let channel: LiveChannel
    let source: PlaybackSource
    let queueIndex: Int
    let queueCount: Int
    let groupTitle: String
    let previewCoordinator: PlaybackCoordinator?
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
