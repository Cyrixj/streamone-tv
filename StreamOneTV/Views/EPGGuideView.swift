import SwiftUI

struct EPGGuideView: View {
    @ObservedObject var viewModel: LiveTVViewModel
    @State private var playbackRequest: GuidePlaybackRequest?
    @State private var showingPlaybackError = false
    @FocusState private var focusedChannelID: String?

    init(viewModel: LiveTVViewModel) {
        self.viewModel = viewModel
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("TV Guide").font(.title.weight(.bold))
            categoryStrip
            HStack(alignment: .top, spacing: 28) {
                channelList.frame(width: 520)
                programmeDetails
            }
        }
        .padding(.horizontal, 58)
        .padding(.vertical, 30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.gradient)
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
                }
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
            .buttonStyle(.bordered)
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
                            HStack {
                                Text(channel.name).lineLimit(2).multilineTextAlignment(.leading)
                                Spacer(minLength: 8)
                                if viewModel.selectedChannel?.id == channel.id {
                                    Image(systemName: "chevron.right").foregroundStyle(.cyan)
                                }
                            }
                            .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
                            .padding(.horizontal, 14)
                            .background(Color.white.opacity(viewModel.selectedChannel?.id == channel.id ? 0.12 : 0.05), in: RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                        .focused($focusedChannelID, equals: channel.id)
                        .accessibilityIdentifier("guide-channel-\(channel.id)")
                    }
                }
            }
            .id(viewModel.page.number)
            LibraryPageControls(page: viewModel.page, move: viewModel.movePage)
        }
        .accessibilityIdentifier("guideChannelList")
    }

    private var programmeDetails: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(viewModel.selectedChannel?.name ?? "Choose a channel")
                .font(.title2.weight(.semibold))
                .accessibilityIdentifier("guideSelectedChannel")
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
                .accessibilityIdentifier("guidePlayChannelButton")
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, minHeight: 470, alignment: .topLeading)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 18))
    }

    private func programmeCard(label: String, programme: EPGProgram) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label).font(.caption.weight(.bold)).foregroundStyle(.cyan)
            Text(programme.title).font(.title3.weight(.semibold)).lineLimit(2)
            if let start = programme.startDate, let end = programme.endDate {
                Text("\(start.formatted(date: .omitted, time: .shortened)) – \(end.formatted(date: .omitted, time: .shortened))")
                    .font(.caption).foregroundStyle(.secondary)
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
