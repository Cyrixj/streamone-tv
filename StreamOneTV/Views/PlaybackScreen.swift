import AVKit
import MediaPlayer
import SwiftUI
import UIKit

enum RemoteChannelNavigation {
    static func nextIndex(from index: Int, step: Int, count: Int,
                          available: (Int) -> Bool) -> Int? {
        guard step == 1 || step == -1 else { return nil }
        var candidate = index + step
        while (0..<count).contains(candidate) {
            if available(candidate) { return candidate }
            candidate += step
        }
        return nil
    }

    static let controlsLifetime: UInt64 = 4_000_000_000
    static let switchDebounce: UInt64 = 180_000_000
}

struct PlaybackScreen: View {
    private enum Overlay: Equatable { case channels, programme }

    let title: String
    let close: () -> Void
    let queueCount: Int
    let queueItemLabel: String
    let queueItemAtIndex: (Int) -> PlaybackQueueItem?
    let onQueueItemChanged: (PlaybackQueueItem) -> Void
    let currentProgramme: () -> String?

    @StateObject private var engine: PlaybackCoordinator
    @State private var currentTitle: String
    @State private var currentQueueIndex: Int
    @State private var currentArtwork: URL?
    @State private var controlsVisible = true
    @State private var overlay: Overlay?
    @State private var activeTrackPicker: TrackPicker?
    @State private var showingDiagnostics = false
    @State private var hideTask: Task<Void, Never>?
    @State private var switchTask: Task<Void, Never>?
    @State private var pendingIndex: Int?
    @State private var channelBanner = false
    @State private var bannerTask: Task<Void, Never>?
    @State private var commandTargets: [(MPRemoteCommand, Any)] = []
    @State private var lastToggle = TimeInterval.zero
    @FocusState private var remoteFocused: Bool
    @FocusState private var controlFocused: Bool

    init(title: String, source: PlaybackSource,
         progressStore: PlaybackProgressStore? = nil, progressID: String? = nil,
         progressParentID: String? = nil, progressKind: String = "live",
         resumeEnabled: Bool = false, queueCount: Int = 0, queueItemLabel: String = "Channel",
         initialQueueIndex: Int = 0,
         queueItemAtIndex: @escaping (Int) -> PlaybackQueueItem? = { _ in nil },
         onQueueItemChanged: @escaping (PlaybackQueueItem) -> Void = { _ in },
         artwork: URL? = nil, currentProgramme: @escaping () -> String? = { nil },
         close: @escaping () -> Void) {
        self.title = title
        self.close = close
        self.queueCount = queueCount
        self.queueItemLabel = queueItemLabel
        self.queueItemAtIndex = queueItemAtIndex
        self.onQueueItemChanged = onQueueItemChanged
        self.currentProgramme = currentProgramme
        _currentTitle = State(initialValue: title)
        _currentQueueIndex = State(initialValue: initialQueueIndex)
        _currentArtwork = State(initialValue: artwork)
        _engine = StateObject(wrappedValue: PlaybackCoordinator(
            source: source, progressStore: progressStore, progressID: progressID,
            parentID: progressParentID, title: title, kind: progressKind, resumeEnabled: resumeEnabled))
        isLive = progressKind == "live" && queueItemLabel == "Channel"
    }

    private let isLive: Bool

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let vlc = engine.vlc {
                VLCVideoSurface(engine: vlc)
                    .ignoresSafeArea()
                    .accessibilityIdentifier("streamVideoPlayer")
            } else if let av = engine.av {
                StreamPlayerSurface(player: av.player)
                    .ignoresSafeArea()
                    .accessibilityIdentifier("streamVideoPlayer")
            }

            // A focusable surface receives Select and move commands without native player controls.
            Button {
                if overlay != nil { dismissOverlay() } else { setControls(!controlsVisible) }
            } label: {
                Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
            }
            .buttonStyle(PlaybackSurfaceButtonStyle())
            .disabled(controlsVisible || overlay != nil)
            .focused($remoteFocused)
            .accessibilityLabel("Playback surface")
            .accessibilityIdentifier("playbackSurface")
            .accessibilityValue(engine.engineName + " " + accessibilityState)

            if controlsVisible {
                controls
            } else if channelBanner {
                VStack {
                    Spacer()
                    channelBannerView
                }
                .padding(54)
                .allowsHitTesting(false)
            }

            if let overlay {
                HStack {
                    if overlay == .programme { Spacer() }
                    overlay == .channels ? AnyView(channelList) : AnyView(programmePanel)
                    if overlay == .channels { Spacer() }
                }
                .padding(54)
            }

            status
        }
        .onAppear {
            PlaylistPlaybackGate.active = true
            installRemoteCommands()
            updateNowPlaying()
            controlFocused = true
            scheduleHide()
        }
        .onDisappear {
            removeRemoteCommands()
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            hideTask?.cancel()
            switchTask?.cancel()
            bannerTask?.cancel()
            if !showingDiagnostics {
                engine.stop()
                PlaylistPlaybackGate.active = false
                NotificationCenter.default.post(name: .streamOnePlaylistPlaybackEnded, object: nil)
            }
        }
        .onMoveCommand { direction in
            guard overlay == nil, !controlsVisible else { scheduleHide(); return }
            switch direction {
            case .up: if isLive { switchChannel(step: 1) }
            case .down: if isLive { switchChannel(step: -1) }
            case .left: if isLive { openOverlay(.channels) }
            case .right: if isLive { openOverlay(.programme) }
            @unknown default: break
            }
        }
        .onPlayPauseCommand {
            handleRemotePlayback()
        }
        .onExitCommand {
            if overlay != nil { dismissOverlay() }
            else if controlsVisible { setControls(false) }
            else { finish() }
        }
        .sheet(isPresented: $showingDiagnostics, onDismiss: {
            if controlsVisible { controlFocused = true } else { remoteFocused = true }
            scheduleHide()
        }) {
            PlaybackDiagnosticsView(engine: engine) { showingDiagnostics = false }
        }
        .onChange(of: activeTrackPicker) { value in
            if value == nil { scheduleHide() }
        }
        .confirmationDialog(
            activeTrackPicker == .audio ? "Select Audio Track" : "Select Subtitle Track",
            isPresented: Binding(get: { activeTrackPicker != nil },
                                 set: { if !$0 { activeTrackPicker = nil } }),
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
        .onChange(of: engine.state) { state in
            updateNowPlaying()
            guard case .finished = state, !isLive,
                  let index = RemoteChannelNavigation.nextIndex(from: currentQueueIndex, step: 1,
                    count: queueCount, available: { queueItemAtIndex($0) != nil }) else { return }
            selectQueueItem(at: index)
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 18) {
            Spacer()
            Text(currentTitle).font(.title2.weight(.bold)).lineLimit(2)
            HStack(spacing: 12) {
                Button(engine.state == .paused ? "Play" : "Pause") { engine.togglePlayback(); scheduleHide() }
                    .focused($controlFocused)
                if !isLive && engine.canSeek {
                    Button("Back 15s") { engine.seek(seconds: -15); scheduleHide() }
                    Button("Forward 15s") { engine.seek(seconds: 15); scheduleHide() }
                }
                if !isLive && currentQueueIndex + 1 < queueCount {
                    Button("Next \(queueItemLabel)") {
                        if let index = RemoteChannelNavigation.nextIndex(from: currentQueueIndex, step: 1,
                            count: queueCount, available: { queueItemAtIndex($0) != nil }) { selectQueueItem(at: index) }
                        scheduleHide()
                    }
                }
                if !engine.audioTracks.isEmpty {
                    Button("Audio") { hideTask?.cancel(); activeTrackPicker = .audio }
                }
                if !engine.subtitleTracks.isEmpty {
                    Button("Subtitles") { hideTask?.cancel(); activeTrackPicker = .subtitles }
                }
                Button("Options") { hideTask?.cancel(); showingDiagnostics = true }
                    .accessibilityIdentifier("playbackOptionsButton")
                Button("Hide Controls") { setControls(false) }
                    .accessibilityIdentifier("hidePlaybackControlsButton")
                Button("Done", action: finish)
            }
            .buttonStyle(StreamFocusStyle(compact: true))
        }
        .padding(54)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.82)], startPoint: .center, endPoint: .bottom))
    }

    private var channelBannerView: some View {
        HStack(spacing: 18) {
            if let currentArtwork {
                ChannelLogoImage(url: currentArtwork).frame(width: 72, height: 54)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(currentTitle).font(.headline.weight(.bold))
                if let programme = currentProgramme() {
                    Text(programme).font(.callout).foregroundStyle(StreamDesign.muted).lineLimit(1)
                }
            }
        }
        .padding(20)
        .background(.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 18))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var channelList: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Channels").font(.title2.weight(.bold))
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    let start = max(0, currentQueueIndex - 12)
                    let end = min(queueCount, currentQueueIndex + 13)
                    if start < end {
                        ForEach(start..<end, id: \.self) { index in
                            if let item = queueItemAtIndex(index) {
                                Button {
                                    selectQueueItem(at: index)
                                    dismissOverlay()
                                } label: {
                                    HStack {
                                        Text(item.title).lineLimit(1)
                                        Spacer()
                                        if index == currentQueueIndex { Image(systemName: "play.fill") }
                                    }
                                }
                                .buttonStyle(StreamFocusStyle(compact: true))
                            }
                        }
                    }
                }
            }
            Button("Close", action: dismissOverlay).buttonStyle(StreamFocusStyle(compact: true))
        }
        .padding(24)
        .frame(width: 430, height: 560, alignment: .topLeading)
        .background(.black.opacity(0.88), in: RoundedRectangle(cornerRadius: 20))
    }

    private var programmePanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(currentTitle).font(.title2.weight(.bold))
            Text(currentProgramme() ?? "Programme information unavailable.")
                .font(.callout).foregroundStyle(StreamDesign.muted)
            Button("Close", action: dismissOverlay).buttonStyle(StreamFocusStyle(compact: true))
        }
        .padding(24)
        .frame(width: 430, alignment: .leading)
        .background(.black.opacity(0.88), in: RoundedRectangle(cornerRadius: 20))
    }

    @ViewBuilder private var status: some View {
        switch engine.state {
        case .preparing, .buffering:
            VStack {
                Spacer()
                HStack(spacing: 12) {
                    ProgressView()
                    Text(engine.state == .preparing ? "Connecting…" : "Buffering…")
                }
                .padding(16)
                .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 14))
                .padding(.bottom, 52)
            }
            .allowsHitTesting(false)
        case .failed(let message):
            VStack(spacing: 14) {
                Text(message).font(.callout).multilineTextAlignment(.center)
                HStack {
                    Button("Retry") { engine.retry(); setControls(true) }
                    Button("Done", action: finish)
                }.buttonStyle(StreamFocusStyle())
            }
            .padding(24)
            .background(.black.opacity(0.85), in: RoundedRectangle(cornerRadius: 18))
        case .finished:
            if isLive || currentQueueIndex + 1 >= queueCount {
                Button("Play Again") { engine.retry(); setControls(true) }.buttonStyle(StreamFocusStyle())
            }
        case .idle, .playing, .paused:
            EmptyView()
        }
    }

    private func setControls(_ visible: Bool) {
        controlsVisible = visible
        hideTask?.cancel()
        if visible { controlFocused = true; scheduleHide() }
        else { controlFocused = false; remoteFocused = true }
    }

    private func handleRemotePlayback(_ playing: Bool? = nil) {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastToggle > 0.25 else { return }
        lastToggle = now
        if let playing { engine.setPlaying(playing) } else { engine.togglePlayback() }
        if overlay == nil { setControls(true) }
    }

    private func updateNowPlaying() {
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: currentTitle,
            MPNowPlayingInfoPropertyIsLiveStream: NSNumber(value: isLive),
            MPNowPlayingInfoPropertyPlaybackRate: engine.state == .playing ? 1.0 : 0.0
        ]
    }

    private func installRemoteCommands() {
        guard commandTargets.isEmpty else { return }
        let center = MPRemoteCommandCenter.shared()
        let commands: [(MPRemoteCommand, Bool?)] = [
            (center.playCommand, true), (center.pauseCommand, false), (center.togglePlayPauseCommand, nil)
        ]
        for (command, playing) in commands {
            command.isEnabled = true
            let target = command.addTarget { _ in
                Task { @MainActor in
                    handleRemotePlayback(playing)
                }
                return .success
            }
            commandTargets.append((command, target))
        }
    }

    private func removeRemoteCommands() {
        for (command, target) in commandTargets {
            command.removeTarget(target)
            command.isEnabled = false
        }
        commandTargets.removeAll()
    }

    private func scheduleHide() {
        hideTask?.cancel()
        guard controlsVisible, overlay == nil, !showingDiagnostics, activeTrackPicker == nil else { return }
        hideTask = Task { @MainActor in
            do { try await Task.sleep(nanoseconds: RemoteChannelNavigation.controlsLifetime) } catch { return }
            guard !Task.isCancelled, overlay == nil, !showingDiagnostics, activeTrackPicker == nil else { return }
            controlsVisible = false
            remoteFocused = true
        }
    }

    private func openOverlay(_ value: Overlay) {
        hideTask?.cancel()
        switchTask?.cancel()
        pendingIndex = nil
        controlsVisible = false
        overlay = value
        remoteFocused = false
    }

    private func dismissOverlay() {
        overlay = nil
        remoteFocused = true
    }

    private func switchChannel(step: Int) {
        let origin = pendingIndex ?? currentQueueIndex
        guard let next = RemoteChannelNavigation.nextIndex(from: origin, step: step, count: queueCount,
            available: { queueItemAtIndex($0) != nil }) else { return }
        if next == currentQueueIndex {
            switchTask?.cancel()
            pendingIndex = nil
            return
        }
        pendingIndex = next
        switchTask?.cancel()
        switchTask = Task { @MainActor in
            do { try await Task.sleep(nanoseconds: RemoteChannelNavigation.switchDebounce) } catch { return }
            guard !Task.isCancelled, let index = pendingIndex else { return }
            pendingIndex = nil
            selectQueueItem(at: index)
        }
    }

    private var accessibilityState: String {
        switch engine.state {
        case .idle: return "idle"
        case .preparing: return "preparing"
        case .playing: return "playing"
        case .buffering: return "buffering"
        case .paused: return "paused"
        case .finished: return "finished"
        case .failed: return "failed"
        }
    }

    private func selectQueueItem(at index: Int) {
        guard (0..<queueCount).contains(index), let item = queueItemAtIndex(index) else { return }
        currentQueueIndex = index
        currentTitle = item.title
        currentArtwork = item.artwork
        engine.load(item)
        updateNowPlaying()
        onQueueItemChanged(item)
        if isLive {
            channelBanner = true
            bannerTask?.cancel()
            bannerTask = Task { @MainActor in
                do { try await Task.sleep(nanoseconds: 3_500_000_000) } catch { return }
                channelBanner = false
            }
        }
    }

    private func finish() {
        hideTask?.cancel()
        switchTask?.cancel()
        engine.stop()
        close()
    }
}

private struct PlaybackSurfaceButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
    }
}

private final class StreamPlayerLayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

private struct StreamPlayerSurface: UIViewRepresentable {
    let player: AVPlayer
    func makeUIView(context: Context) -> StreamPlayerLayerView {
        let view = StreamPlayerLayerView()
        view.backgroundColor = .black
        view.playerLayer.videoGravity = .resizeAspect
        view.playerLayer.player = player
        return view
    }
    func updateUIView(_ view: StreamPlayerLayerView, context: Context) { view.playerLayer.player = player }
    static func dismantleUIView(_ view: StreamPlayerLayerView, coordinator: ()) { view.playerLayer.player = nil }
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
