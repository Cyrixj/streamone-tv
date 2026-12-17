import SwiftUI

struct EPGGuideView: View {
    @Environment(\.streamPalette) private var palette
    @ObservedObject var viewModel: LiveTVViewModel
    @State private var playbackRequest: GuidePlaybackRequest?
    @State private var showingPlaybackError = false
    @FocusState private var focusedChannelID: String?

    init(viewModel: LiveTVViewModel) {
        self.viewModel = viewModel
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            StreamSectionHeading(title: "TV Guide", subtitle: "Now and next")
            categoryStrip
            HStack(alignment: .top, spacing: 28) {
                channelList.streamNitPanel(palette.isStreamNit).frame(width: 520)
                programmeDetails
            }
        }
        .padding(.horizontal, 58)
        .padding(.vertical, 30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onReceive(NotificationCenter.default.publisher(for: .streamOneAccountDataCleared)) { notification in
            guard notification.object as? String == viewModel.accountScope else { return }
            viewModel.reloadSavedLocalData()
        }
        .onReceive(NotificationCenter.default.publisher(for: .streamOnePlaybackHistoryUpdated)) { notification in
            guard notification.object as? String == viewModel.accountScope else { return }
            viewModel.refreshRecentlyWatched()
        }
        .task { await viewModel.load() }
        .alert("Playback unavailable", isPresented: $showingPlaybackError) {
            Button("OK", role: .cancel) { }
        } message: {
            Text("This provider did not include a playable stream for the selected channel.")
        }
        .fullScreenCover(item: $playbackRequest, onDismiss: { viewModel.endPlayback() }) { request in
            PlaybackScreen(
                title: request.channel.name,
                source: request.source,
                progressStore: PlaybackProgressStore(accountScope: viewModel.accountScope),
                progressID: "live:\(request.channel.id)",
                progressKind: "live",
                queueCount: request.queueCount,
                initialQueueIndex: request.queueIndex,
                queueItemAtIndex: { viewModel.playbackQueueItem(at: $0) },
                onQueueItemChanged: { item in
                    viewModel.selectPlayingChannel(id: item.id)
                }, artwork: request.channel.logoURL,
                currentProgramme: { viewModel.currentProgramme?.title }
            ) { playbackRequest = nil }
        }
    }

    private var categoryStrip: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 10) {
                Button("All Channels") { viewModel.selectAll() }
                    .accessibilityIdentifier("guide-category-all")
                ForEach(viewModel.categories) { category in
                    Button(category.name) { viewModel.selectCategory(category) }
                        .accessibilityIdentifier("guide-category-\(category.id)")
                }
            }
            .buttonStyle(StreamFocusStyle(compact: true))
        }
    }

    private var channelList: some View {
        VStack {
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(viewModel.visibleChannels) { channel in
                        Button {
                            viewModel.selectChannel(channel)
                            focusedChannelID = channel.id
                        } label: {
                            HStack(spacing: 12) {
                                ChannelLogoImage(url: channel.logoURL, localData: channel.customLogoData)
                                    .frame(width: 55, height: 38)
                                Text(channel.name).lineLimit(2).multilineTextAlignment(.leading)
                                Spacer(minLength: 8)
                                if viewModel.selectedChannel?.id == channel.id {
                        Image(systemName: "chevron.right").foregroundStyle(palette.accent)
                                }
                            }
                            .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
                            .padding(.horizontal, 14)
                            .background(Color.white.opacity(viewModel.selectedChannel?.id == channel.id ? 0.12 : 0.05), in: RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(StreamFocusStyle(compact: true))
                        .focused($focusedChannelID, equals: channel.id)
                        .accessibilityIdentifier("guide-channel-\(channel.id)")
                    }
                    if viewModel.page.number + 1 < viewModel.page.pageCount {
                        ProgressView().onAppear { viewModel.loadMore() }
                    }
                }
            }
        }
        .accessibilityIdentifier("guideChannelList")
    }

    private var programmeDetails: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 16) {
                if let channel = viewModel.selectedChannel {
                    ChannelLogoImage(url: channel.logoURL, localData: channel.customLogoData)
                        .frame(width: 76, height: 50)
                }
                Text(viewModel.selectedChannel?.name ?? "Choose a channel")
                    .font(palette.isStreamNit ? StreamNitStyle.font(38, bold: true) : .title2.weight(.semibold))
                    .accessibilityIdentifier("guideSelectedChannel")
            }
            if viewModel.isLoadingProgrammes {
                ProgressView("Loading programme information…")
            } else if viewModel.currentProgramme == nil && viewModel.nextProgramme == nil {
                Text("No programme information is available for this channel.")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                if let current = viewModel.currentProgramme { programmeCard(label: "NOW", programme: current) }
                if let next = viewModel.nextProgramme { programmeCard(label: "NEXT", programme: next) }
            }
            Spacer()
            if let channel = viewModel.selectedChannel {
                Button {
                    do {
                        guard let source = try viewModel.playbackSource(for: channel) else {
                            showingPlaybackError = true
                            return
                        }
                        viewModel.beginPlayback()
                        playbackRequest = GuidePlaybackRequest(channel: channel, source: source,
                            queueIndex: viewModel.playbackQueueIndex(for: channel), queueCount: viewModel.playbackQueueCount)
                    } catch {
                        showingPlaybackError = true
                    }
                } label: {
                    Label("Play Channel", systemImage: "play.fill")
                }
                .buttonStyle(StreamFocusStyle())
                .accessibilityIdentifier("guidePlayChannelButton")
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, minHeight: 470, alignment: .topLeading)
        .background {
            if palette.isStreamNit { StreamNitPanel() }
            else { RoundedRectangle(cornerRadius: 18).fill(palette.surface) }
        }
    }

    private func programmeCard(label: String, programme: EPGProgram) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label).font(.caption.weight(.bold)).foregroundStyle(palette.accent)
            Text(programme.title).font(.title3.weight(.semibold)).lineLimit(2)
            if let start = programme.startDate, let end = programme.endDate {
                Text("\(start.formatted(date: .omitted, time: .shortened)) – \(end.formatted(date: .omitted, time: .shortened))")
                    .font(.caption).foregroundStyle(.secondary)
                if label == "NOW", end > start {
                    ProgressView(value: min(1, max(0, Date().timeIntervalSince(start) / end.timeIntervalSince(start))))
                        .tint(palette.accent)
                }
            }
            if let summary = programme.summary, !summary.isEmpty {
                Text(summary).font(.callout).foregroundStyle(.secondary).lineLimit(3)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 14))
    }
}

private struct GuidePlaybackRequest: Identifiable {
    let channel: LiveChannel
    let source: PlaybackSource
    let queueIndex: Int
    let queueCount: Int
    var id: String { channel.id }
}
