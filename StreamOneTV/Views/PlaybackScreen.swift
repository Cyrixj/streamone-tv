import AVKit
import SwiftUI

struct PlaybackScreen: View {
    let title: String
    let close: () -> Void
    let queueCount: Int
    let queueItemLabel: String
    let queueItemAtIndex: (Int) -> PlaybackQueueItem?
    let onQueueItemChanged: (PlaybackQueueItem) -> Void

    @StateObject private var engine: AVPlayerPlaybackEngine
    @State private var currentTitle: String
    @State private var currentQueueIndex: Int
    @State private var activeTrackPicker: TrackPicker?

    init(
        title: String,
        streamURL: URL,
        progressStore: PlaybackProgressStore? = nil,
        progressID: String? = nil,
        progressParentID: String? = nil,
        progressKind: String = "live",
        resumeEnabled: Bool = false,
        queueCount: Int = 0,
        queueItemLabel: String = "Channel",
        initialQueueIndex: Int = 0,
        queueItemAtIndex: @escaping (Int) -> PlaybackQueueItem? = { _ in nil },
        onQueueItemChanged: @escaping (PlaybackQueueItem) -> Void = { _ in },
        close: @escaping () -> Void
    ) {
        self.title = title
        self.close = close
        self.queueCount = queueCount
        self.queueItemLabel = queueItemLabel
        self.queueItemAtIndex = queueItemAtIndex
        self.onQueueItemChanged = onQueueItemChanged
        _currentTitle = State(initialValue: title)
        _currentQueueIndex = State(initialValue: initialQueueIndex)
        _engine = StateObject(wrappedValue: AVPlayerPlaybackEngine(
            streamURL: streamURL,
            progressStore: progressStore,
            progressID: progressID,
            progressParentID: progressParentID,
            progressTitle: title,
            progressKind: progressKind,
            resumeEnabled: resumeEnabled
        ))
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            VideoPlayer(player: engine.player)
                .ignoresSafeArea()
                .accessibilityIdentifier("streamVideoPlayer")

            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Button("Done", action: close).buttonStyle(.bordered)
                    if !engine.audioTracks.isEmpty {
                        Button("Audio") {
                            activeTrackPicker = .audio
                        }
                    }
                    if !engine.subtitleTracks.isEmpty {
                        Button("Subtitles") {
                            activeTrackPicker = .subtitles
                        }
                    }
                }
                Text(currentTitle)
                    .font(.headline)
                    .lineLimit(2)
                if queueCount > 1 {
                    HStack(spacing: 12) {
                        Button("Previous \(queueItemLabel)") { selectQueueItem(at: currentQueueIndex - 1) }
                            .disabled(currentQueueIndex <= 0)
                        Button("Next \(queueItemLabel)") { selectQueueItem(at: currentQueueIndex + 1) }
                            .disabled(currentQueueIndex >= queueCount - 1)
                    }
                }
                switch engine.state {
                case .preparing, .buffering:
                    Label("Connecting to stream…", systemImage: "hourglass")
                        .font(.callout)
                        .padding(12)
                        .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 10))
                case .failed(let message):
                    VStack(alignment: .leading, spacing: 8) {
                        Text(message).font(.callout)
                        Button("Retry") { engine.retry() }
                    }
                    .padding(12)
                    .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 10))
                case .finished:
                    Text(queueCount > currentQueueIndex + 1 ? "Starting next \(queueItemLabel.lowercased())…" : "Playback finished")
                        .font(.callout)
                        .padding(12)
                        .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 10))
                    if currentQueueIndex + 1 >= queueCount {
                        Button("Play Again") { engine.retry() }
                    }
                case .idle, .playing, .paused:
                    EmptyView()
                }
            }
            .padding(36)
        }
        .background(.black)
        .onDisappear { engine.stop() }
        .onChange(of: engine.state) { state in
            guard case .finished = state, currentQueueIndex + 1 < queueCount else { return }
            selectQueueItem(at: currentQueueIndex + 1)
        }
        .confirmationDialog(
            activeTrackPicker == .audio ? "Select Audio Track" : "Select Subtitle Track",
            isPresented: Binding(
                get: { activeTrackPicker != nil },
                set: { if !$0 { activeTrackPicker = nil } }
            ),
            titleVisibility: .visible
        ) {
            if activeTrackPicker == .audio {
                Button("Auto") { engine.selectAudioTrack(at: nil) }
                ForEach(Array(engine.audioTracks.enumerated()), id: \.offset) { index, name in
                    Button(name) { engine.selectAudioTrack(at: index) }
                }
            } else if activeTrackPicker == .subtitles {
                Button("Off") { engine.selectSubtitleTrack(at: nil) }
                ForEach(Array(engine.subtitleTracks.enumerated()), id: \.offset) { index, name in
                    Button(name) { engine.selectSubtitleTrack(at: index) }
                }
            }
        }
    }

    private func selectQueueItem(at index: Int) {
        guard (0..<queueCount).contains(index), let item = queueItemAtIndex(index) else { return }
        currentQueueIndex = index
        currentTitle = item.title
        engine.load(item)
        onQueueItemChanged(item)
    }
}

private enum TrackPicker: Equatable {
    case audio
    case subtitles
}
