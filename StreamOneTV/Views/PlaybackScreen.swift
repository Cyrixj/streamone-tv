import AVKit
import SwiftUI

struct PlaybackScreen: View {
    let title: String
    let close: () -> Void
    let queueCount: Int
    let queueItemLabel: String
    let queueItemAtIndex: (Int) -> PlaybackQueueItem?
    let onQueueItemChanged: (PlaybackQueueItem) -> Void

    @StateObject private var engine: PlaybackCoordinator
    @State private var currentTitle: String
    @State private var currentQueueIndex: Int
    @State private var activeTrackPicker: TrackPicker?
    @State private var showingDiagnostics = false

    init(
        title: String,
        source: PlaybackSource,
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
        _engine = StateObject(wrappedValue: PlaybackCoordinator(
            source: source,
            progressStore: progressStore,
            progressID: progressID,
            parentID: progressParentID,
            title: title,
            kind: progressKind,
            resumeEnabled: resumeEnabled
        ))
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let vlc = engine.vlc {
                VLCVideoSurface(engine: vlc)
                    .ignoresSafeArea()
                    .accessibilityIdentifier("streamVideoPlayer")
            } else if let av = engine.av {
                VideoPlayer(player: av.player)
                    .ignoresSafeArea()
                    .accessibilityIdentifier("streamVideoPlayer")
            }

            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Button("Done") {
                        engine.stop()
                        close()
                    }
                    .buttonStyle(.bordered)
                    Button("Diagnostics") { showingDiagnostics = true }
                    if let vlc = engine.vlc {
                        Button(vlc.state == .paused ? "Play" : "Pause") { vlc.togglePause() }
                        if vlc.isSeekable {
                            Button("Back 15s") { vlc.jump(seconds: -15) }
                            Button("Forward 15s") { vlc.jump(seconds: 15) }
                        }
                    }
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
        .onAppear { PlaylistPlaybackGate.active = true }
        .onDisappear {
            if !showingDiagnostics {
                engine.stop()
                PlaylistPlaybackGate.active = false
                NotificationCenter.default.post(name: .streamOnePlaylistPlaybackEnded, object: nil)
            }
        }
        .sheet(isPresented: $showingDiagnostics) {
            PlaybackDiagnosticsView(engine: engine) { showingDiagnostics = false }
        }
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

private struct PlaybackDiagnosticsView: View {
    @ObservedObject var engine: PlaybackCoordinator
    let close: () -> Void

    var body: some View {
        let info = engine.diagnostics
        ScrollView {
          VStack(alignment: .leading, spacing: 14) {
            Text("Playback Diagnostics").font(.title2.weight(.bold))
            Text("Engine  ·  \(engine.engineName)")
            Text("Format  ·  \(info.format.rawValue)")
            Text("State  ·  \(stateName(info.state))")
            Text("Buffering  ·  \(info.buffering ? "Yes" : "No")")
            Text("Attempts  ·  \(info.attempts)")
            if let status = info.httpStatus { Text("Last HTTP status  ·  \(status)") }
            if let domain = info.errorDomain, let code = info.errorCode {
                Text("Last error  ·  \(domain) \(code)")
            }
            if let seconds = info.startupSeconds {
                Text("Time to playback  ·  \(seconds.formatted(.number.precision(.fractionLength(1)))) s")
            }
            Text(info.reason).foregroundStyle(.secondary)
            HStack {
                ForEach(PlaybackEngineMode.allCases) { mode in
                    Button(mode.rawValue + (engine.mode == mode ? " ✓" : "")) {
                        engine.selectMode(mode)
                        close()
                    }
                }
            }
            HStack {
                ForEach(Array(engine.formats.enumerated()), id: \.offset) { index, format in
                    Button("Try \(format.rawValue) \(index + 1)") {
                        engine.selectCandidate(index)
                        close()
                    }
                }
                Button("Done", action: close)
            }
          }
        }
        .padding(44)
        .frame(maxWidth: 760, alignment: .leading)
    }

    private func stateName(_ state: PlaybackState) -> String {
        switch state {
        case .idle: return "Idle"
        case .preparing: return "Preparing"
        case .playing: return "Playing"
        case .buffering: return "Buffering"
        case .paused: return "Paused"
        case .finished: return "Finished"
        case .failed: return "Failed"
        }
    }
}

private struct VLCVideoSurface: UIViewRepresentable {
    let engine: VLCPlaybackEngine

    func makeUIView(context: Context) -> UIView { engine.videoView }
    func updateUIView(_ uiView: UIView, context: Context) {}
}

private enum TrackPicker: Equatable {
    case audio
    case subtitles
}
