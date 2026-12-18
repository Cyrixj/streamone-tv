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

}

enum PlaybackInteraction: Equatable {
    case fullscreen, banner, controls, channels, programme, audio, subtitles, diagnostics
    var allowsChannelSwitch: Bool { self == .fullscreen || self == .banner }
    var showsControls: Bool { self == .controls || self == .audio || self == .subtitles || self == .diagnostics }
}

enum PlaybackPresentation {
    static func showsMessage(for state: PlaybackState) -> Bool {
        switch state {
        case .failed, .finished: return true
        case .idle, .preparing, .buffering, .playing, .paused: return false
        }
    }
}

struct PlaybackScreen: View {
    @Environment(\.streamPalette) private var palette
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
    @State private var interaction: PlaybackInteraction = .fullscreen
    private var controlsVisible: Bool { interaction.showsControls }
    private var overlay: Overlay? {
        if interaction == .channels { return .channels }
        if interaction == .programme { return .programme }
        return nil
    }
    @State private var activeTrackPicker: TrackPicker?
    @State private var showingDiagnostics = false
    @State private var announcedStream = false
    @State private var bannerTask: Task<Void, Never>?
    @State private var commandTargets: [(MPRemoteCommand, Any)] = []
    @State private var lastToggle = TimeInterval.zero
    @State private var overlayDismissedAt = -Double.infinity
    @FocusState private var remoteFocused: Bool
    @FocusState private var controlFocused: Bool
    @FocusState private var menuFocused: Bool
    @FocusState private var menuChannelIndex: Int?
    @FocusState private var failureFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var themeArtwork: StreamThemeArtwork
    @AppStorage(StreamAppearance.storageKey) private var appearance = StreamAppearance.defaultValue
    private let channelGroupTitle: String?

    init(title: String, source: PlaybackSource,
         progressStore: PlaybackProgressStore? = nil, progressID: String? = nil,
         progressParentID: String? = nil, progressKind: String = "live",
         resumeEnabled: Bool = false, queueCount: Int = 0, queueItemLabel: String = "Channel",
         initialQueueIndex: Int = 0,
         queueItemAtIndex: @escaping (Int) -> PlaybackQueueItem? = { _ in nil },
         onQueueItemChanged: @escaping (PlaybackQueueItem) -> Void = { _ in },
         artwork: URL? = nil, channelGroupTitle: String? = nil, currentProgramme: @escaping () -> String? = { nil },
         existingCoordinator: PlaybackCoordinator? = nil,
         close: @escaping () -> Void) {
        self.title = title
        self.close = close
        self.queueCount = queueCount
        self.queueItemLabel = queueItemLabel
        self.queueItemAtIndex = queueItemAtIndex
        self.onQueueItemChanged = onQueueItemChanged
        self.currentProgramme = currentProgramme
        self.channelGroupTitle = channelGroupTitle
        _currentTitle = State(initialValue: title)
        _currentQueueIndex = State(initialValue: initialQueueIndex)
        _currentArtwork = State(initialValue: artwork)
        _engine = StateObject(wrappedValue: existingCoordinator ?? PlaybackCoordinator(
            source: source, progressStore: progressStore, progressID: progressID,
            parentID: progressParentID, title: title, kind: progressKind, resumeEnabled: resumeEnabled))
        isLive = progressKind == "live" && queueItemLabel == "Channel"
    }

    private let isLive: Bool

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
                    engine.enterBackground()
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                    engine.returnToForeground()
                }
            if let metal = engine.metal {
                HostedVideoSurface(video: metal.videoView)
                    .ignoresSafeArea()
                    .accessibilityIdentifier("streamVideoPlayer")
            } else if let vlc = engine.vlc {
                HostedVideoSurface(video: vlc.videoView)
                    .ignoresSafeArea()
                    .accessibilityIdentifier("streamVideoPlayer")
            } else if let av = engine.av {
                StreamPlayerSurface(engine: av)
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
            .disabled(!interaction.allowsChannelSwitch || terminalState)
            .focused($remoteFocused)
            .accessibilityLabel("Playback surface")
            .accessibilityIdentifier("playbackSurface")
            .accessibilityValue(engine.engineName + " " + accessibilityState)

            if controlsVisible {
                controls
            } else if interaction == .banner {
                VStack {
                    Spacer()
                    channelBannerView
                }.frame(maxWidth: .infinity, alignment: .leading)
                .padding(54)
                .allowsHitTesting(false)
                .transition(.opacity)
            }

            if let overlay {
                HStack {
                    if overlay == .programme { Spacer() }
                    overlay == .channels ? AnyView(channelList) : AnyView(programmePanel)
                    if overlay == .channels { Spacer() }
                }
                .padding(.horizontal, palette.isStreamNit && overlay == .channels ? 50 : 54)
                .padding(.vertical, palette.isStreamNit && overlay == .channels ? 60 : 54)
                .ignoresSafeArea(edges: palette.isStreamNit && overlay == .channels ? .all : [])
                .onExitCommand(perform: dismissOverlay)
            }

            if !showingDiagnostics { status }
        }
        .interactiveDismissDisabled()
        .disabled(showingDiagnostics)
        .accessibilityHidden(showingDiagnostics)
        .overlay {
            if showingDiagnostics {
                PlaybackDiagnosticsView(engine: engine, palette: palette) { showingDiagnostics = false }
            }
        }
        .defaultFocus($remoteFocused, true)
        .onAppear {
            PlaylistPlaybackGate.active = true
            installRemoteCommands()
            updateNowPlaying()
            remoteFocused = true
            if isLive { showBanner() }
        }
        .onDisappear {
            removeRemoteCommands()
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            bannerTask?.cancel()
            engine.stop()
            MetalPlayer.restoreDisplayMode()
            PlaylistPlaybackGate.active = false
            NotificationCenter.default.post(name: .streamOnePlaylistPlaybackEnded, object: nil)
        }
        .onMoveCommand { direction in
            guard !showingDiagnostics, interaction.allowsChannelSwitch, !terminalState else { return }
            switch direction {
            case .up: if isLive { switchChannel(step: -1) }
            case .down: if isLive { switchChannel(step: 1) }
            case .left: if isLive { openOverlay(.channels) }
            case .right: if isLive { openOverlay(.programme) }
            @unknown default: break
            }
        }
        .onPlayPauseCommand {
            handleRemotePlayback()
        }
        .onExitCommand {
            guard ProcessInfo.processInfo.systemUptime - overlayDismissedAt > 0.25 else { return }
            if showingDiagnostics { showingDiagnostics = false }
            else if overlay != nil { dismissOverlay() }
            else if controlsVisible { setControls(false) }
            else { finish() }
        }
        .onChange(of: showingDiagnostics) { visible in
            if visible {
                engine.av?.requestVideoSample()
                return
            }
            if case .failed = engine.state {
                setControls(false)
                failureFocused = true
            } else {
                setControls(true)
            }
        }
        .onChange(of: activeTrackPicker) { value in
            if value == nil { interaction = .controls; controlFocused = true }
        }
        .task(id: StreamArtworkSelection(url: currentArtwork, appearance: appearance)) {
            await themeArtwork.update(url: currentArtwork, enabled: StreamAppearance.resolve(appearance) == .adaptive)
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
            if state == .playing, !announcedStream {
                // Show the player, resolution and sound once the channel has connected.
                announcedStream = true
                showBanner()
            }
            if case .failed = state { failureFocused = true }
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
            if let summary = engine.streamSummary {
                Text(summary).font(.callout.weight(.semibold)).foregroundStyle(StreamDesign.muted)
            }
            HStack(spacing: 12) {
                Button(engine.state == .paused ? "Play" : "Pause") { engine.togglePlayback() }
                    .focused($controlFocused)
                if !isLive && engine.canSeek {
                    Button("Back 15s") { engine.seek(seconds: -15) }
                    Button("Forward 15s") { engine.seek(seconds: 15) }
                }
                if !isLive && currentQueueIndex + 1 < queueCount {
                    Button("Next \(queueItemLabel)") {
                        if let index = RemoteChannelNavigation.nextIndex(from: currentQueueIndex, step: 1,
                            count: queueCount, available: { queueItemAtIndex($0) != nil }) { selectQueueItem(at: index) }
                    }
                }
                if !engine.audioTracks.isEmpty {
                    Button("Audio") { interaction = .audio; activeTrackPicker = .audio }
                }
                if !engine.subtitleTracks.isEmpty {
                    Button("Subtitles") { interaction = .subtitles; activeTrackPicker = .subtitles }
                }
                Button("Options") { interaction = .diagnostics; showingDiagnostics = true }
                    .accessibilityIdentifier("playbackOptionsButton")
                Button("Hide Controls") { setControls(false) }
                    .accessibilityIdentifier("hidePlaybackControlsButton")
                Button("Done", action: finish)
            }
            .buttonStyle(StreamFocusStyle(compact: true))
        }
        .padding(54)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.65), palette.surface.opacity(0.96)],
                                   startPoint: .center, endPoint: .bottom))
    }

    private var channelBannerView: some View {
        HStack(spacing: 18) {
            StreamArtwork(title: currentTitle, url: currentArtwork, fill: false)
                .frame(width: 76, height: 46).clipShape(RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 5) {
                Text(currentTitle).font(.headline.weight(.bold))
                    .accessibilityIdentifier("channelBannerTitle")
                if let summary = engine.streamSummary {
                    Text(summary).font(.callout.weight(.semibold)).lineLimit(1)
                        .accessibilityIdentifier("streamSummary")
                }
                if let programme = currentProgramme() {
                    Text(programme).font(.callout).foregroundStyle(StreamDesign.muted).lineLimit(1)
                }
            }
        }
        .padding(15)
        .background(palette.surface.opacity(0.95), in: RoundedRectangle(cornerRadius: 18))
        .frame(maxWidth: 460, alignment: .leading)
    }

    private var channelList: some View {
        let streamNit = palette.isStreamNit
        return VStack(alignment: .leading, spacing: streamNit ? 22 : 14) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Channels").font(streamNit ? StreamNitStyle.font(52, bold: true) : .title2.weight(.bold))
                if streamNit, let channelGroupTitle {
                    Text(channelGroupTitle).font(StreamNitStyle.font(24)).foregroundStyle(StreamNitStyle.secondary)
                        .lineLimit(1)
                }
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: streamNit ? 10 : 8) {
                        let start = max(0, currentQueueIndex - 12)
                        let end = min(queueCount, currentQueueIndex + 13)
                        if start < end {
                            ForEach(start..<end, id: \.self) { index in
                                if let item = queueItemAtIndex(index) {
                                    channelListRow(item, index: index).id(index)
                                }
                            }
                        }
                    }
                }
                .onAppear {
                    if streamNit, currentQueueIndex >= 6 { proxy.scrollTo(currentQueueIndex, anchor: .center) }
                }
            }
            if streamNit {
                Text("Press Back to close").font(StreamNitStyle.font(21))
                    .foregroundStyle(StreamNitStyle.secondary)
            } else {
                Button("Close", action: dismissOverlay).buttonStyle(StreamFocusStyle(compact: true))
            }
        }
        .padding(.horizontal, streamNit ? 28 : 24)
        .padding(.vertical, streamNit ? 36 : 24)
        .frame(width: streamNit ? 580 : 430, height: streamNit ? 960 : 560, alignment: .topLeading)
        .background {
            if streamNit { StreamNitPanel(playback: true) }
            else { RoundedRectangle(cornerRadius: 20).fill(palette.surface.opacity(0.96)) }
        }
    }

    private func channelListRow(_ item: PlaybackQueueItem, index: Int) -> some View {
        let streamNit = palette.isStreamNit
        let name = streamNit ? StreamNitStyle.displayName(item.title) : item.title
        let active = index == currentQueueIndex
        let button = Button {
            dismissOverlay()
            selectQueueItem(at: index)
        } label: {
            HStack(spacing: 24) {
                if streamNit {
                    StreamArtwork(title: name, url: item.artwork, fill: false)
                        .frame(width: 124, height: 78)
                        .background(palette.raised, in: RoundedRectangle(cornerRadius: 20))
                        .clipShape(RoundedRectangle(cornerRadius: 20))
                }
                Text(name).font(streamNit ? StreamNitStyle.font(30, bold: true) : .callout).lineLimit(2)
                Spacer(minLength: 0)
                if active {
                    Image(systemName: streamNit ? "chart.bar.fill" : "play.fill")
                        .accessibilityLabel("Now playing")
                }
            }
            .padding(.leading, streamNit ? 14 : 0)
            .padding(.trailing, streamNit ? 22 : 0)
            .frame(height: streamNit ? 104 : nil)
        }
        return styledChannelListRow(button)
            .focused($menuChannelIndex, equals: index)
            .accessibilityIdentifier("playback-channel-" + item.id)
            .accessibilityAddTraits(active ? .isSelected : [])
    }

    @ViewBuilder private func styledChannelListRow<Label: View>(_ button: Button<Label>) -> some View {
        if palette.isStreamNit { button.buttonStyle(StreamNitButtonStyle()) }
        else { button.buttonStyle(StreamFocusStyle(compact: true)) }
    }

    private var programmePanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(currentTitle).font(.title2.weight(.bold))
            Text(currentProgramme() ?? "Programme information unavailable.")
                .font(.callout).foregroundStyle(StreamDesign.muted)
            Button("Close", action: dismissOverlay).buttonStyle(StreamFocusStyle(compact: true))
                .focused($menuFocused)
        }
        .padding(24)
        .frame(width: 430, alignment: .leading)
        .background(palette.surface.opacity(0.96), in: RoundedRectangle(cornerRadius: 20))
    }

    @ViewBuilder private var status: some View {
        switch engine.state {
        case .failed(let message):
            VStack(spacing: 14) {
                Text(message).font(.callout).multilineTextAlignment(.center)
                    .accessibilityIdentifier("playbackFailure")
                HStack {
                    Button("Retry") { engine.retry(); setControls(false) }.focused($failureFocused)
                    Button("Diagnostics") { interaction = .diagnostics; showingDiagnostics = true }
                        .accessibilityIdentifier("playbackFailureDiagnosticsButton")
                    Button("Done", action: finish)
                }.buttonStyle(StreamFocusStyle())
            }
            .padding(24)
            .background(palette.surface.opacity(0.96), in: RoundedRectangle(cornerRadius: 18))
        case .finished:
            if isLive || currentQueueIndex + 1 >= queueCount {
                Button("Play Again") { engine.retry(); setControls(false) }.buttonStyle(StreamFocusStyle())
            }
        case .idle, .preparing, .buffering, .playing, .paused:
            EmptyView()
        }
    }

    private var terminalState: Bool { PlaybackPresentation.showsMessage(for: engine.state) }

    private func setControls(_ visible: Bool) {
        bannerTask?.cancel()
        interaction = visible ? .controls : .fullscreen
        if visible { remoteFocused = false; controlFocused = true }
        else { controlFocused = false; remoteFocused = true }
    }

    private func handleRemotePlayback(_ playing: Bool? = nil) {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastToggle > 0.25 else { return }
        lastToggle = now
        if terminalState {
            guard playing != false else { return }
            engine.retry()
            if !showingDiagnostics { setControls(false) }
            return
        }
        if let playing { engine.setPlaying(playing) } else { engine.togglePlayback() }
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

    private func openOverlay(_ value: Overlay) {
        bannerTask?.cancel()
        interaction = value == .channels ? .channels : .programme
        remoteFocused = false
        if value == .channels { menuChannelIndex = currentQueueIndex }
        else { menuFocused = true }
    }

    private func dismissOverlay() {
        overlayDismissedAt = ProcessInfo.processInfo.systemUptime
        interaction = .fullscreen
        menuChannelIndex = nil
        menuFocused = false
        remoteFocused = true
        Task { @MainActor in
            await Task.yield()
            if interaction == .fullscreen, !showingDiagnostics, !terminalState { remoteFocused = true }
        }
    }

    private func switchChannel(step: Int) {
        guard interaction.allowsChannelSwitch,
              let next = RemoteChannelNavigation.nextIndex(from: currentQueueIndex, step: step, count: queueCount,
            available: { queueItemAtIndex($0) != nil }) else { return }
        selectQueueItem(at: next)
    }

    private func showBanner() {
        guard isLive, interaction.allowsChannelSwitch else { return }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { interaction = .banner }
        bannerTask?.cancel()
        bannerTask = Task { @MainActor in
            var duration: UInt64 = announcedStream ? 4_000_000_000 : 2_000_000_000
            #if STREAMONE_UI_TESTING
            if ProcessInfo.processInfo.environment["STREAMONE_UI_TESTING_BANNER"] == "1" { duration = 30_000_000_000 }
            #endif
            do { try await Task.sleep(nanoseconds: duration) } catch { return }
            if interaction == .banner {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { interaction = .fullscreen }
            }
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
        announcedStream = false
        engine.load(item)
        updateNowPlaying()
        onQueueItemChanged(item)
        if isLive { showBanner() }
    }

    private func finish() {
        bannerTask?.cancel()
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
    let engine: AVPlayerPlaybackEngine
    func makeUIView(context: Context) -> StreamPlayerLayerView {
        let view = StreamPlayerLayerView()
        view.backgroundColor = .black
        view.playerLayer.videoGravity = .resizeAspect
        engine.attachVideoLayer(view.playerLayer)
        return view
    }
    func updateUIView(_ view: StreamPlayerLayerView, context: Context) { engine.attachVideoLayer(view.playerLayer) }
    static func dismantleUIView(_ view: StreamPlayerLayerView, coordinator: ()) { view.playerLayer.player = nil }
}

struct StreamNitPreviewVideo: View {
    @ObservedObject var coordinator: PlaybackCoordinator
    @Binding var state: PlaybackState

    var body: some View {
        ZStack {
            Color.black
            if let metal = coordinator.metal {
                HostedVideoSurface(video: metal.videoView)
            } else if let vlc = coordinator.vlc {
                HostedVideoSurface(video: vlc.videoView)
            } else if let av = coordinator.av {
                StreamPlayerSurface(engine: av)
            }
            switch coordinator.state {
            case .idle, .preparing:
                ProgressView()
            case .failed:
                Text("Preview unavailable").font(StreamNitStyle.font(25))
            default: EmptyView()
            }
        }
        .onAppear { state = coordinator.state }
        .onChange(of: coordinator.state) { state = $0 }
        .accessibilityHidden(true)
    }
}

private struct PlaybackDiagnosticsView: View {
    @ObservedObject var engine: PlaybackCoordinator
    let palette: StreamPalette
    let close: () -> Void
    @FocusState private var doneFocused: Bool
    @FocusState private var focusedMode: PlaybackEngineMode?

    var body: some View {
        let info = engine.diagnostics
        let video = info.video
        ScrollViewReader { scroll in
          VStack(alignment: .leading, spacing: 28) {
            HStack {
                Text("Playback Diagnostics").font(palette.isStreamNit ? StreamNitStyle.font(42, bold: true) : .title2.weight(.bold))
                Spacer()
                if !info.failures.isEmpty {
                    Button("Attempt History") { scroll.scrollTo("diagnosticsHistory", anchor: .top) }
                        .buttonStyle(StreamFocusStyle(compact: true))
                        .accessibilityIdentifier("jumpToPlaybackAttempts")
                }
                Button("Done", action: close)
                    .buttonStyle(StreamFocusStyle(compact: true))
                    .focused($doneFocused)
                    .accessibilityIdentifier("closePlaybackDiagnostics")
                    .onMoveCommand { if $0 == .down { focusedMode = engine.mode } }
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    HStack {
                        ForEach(PlaybackEngineMode.available) { mode in
                            Button(mode.rawValue + (engine.mode == mode ? " ✓" : "")) {
                                engine.selectMode(mode)
                                close()
                            }
                            .focused($focusedMode, equals: mode)
                        }
                    }
                    .buttonStyle(StreamFocusStyle(compact: true))
                    ForEach(Array(engine.formats.enumerated()), id: \.offset) { index, format in
                        Button("Try \(format.rawValue) \(index + 1)") {
                            engine.selectCandidate(index)
                            close()
                        }
                        .buttonStyle(StreamFocusStyle(compact: true))
                    }
                    Text("Playback").font(.headline)
                    diagnostic("App build", Self.build)
                    diagnostic("Engine", engine.engineName)
                    diagnostic("Source URL format hint", info.format.rawValue)
                    diagnostic("State", stateName(info.state))
                    diagnostic("Status", info.reason)
                    diagnostic("Attempts", String(info.attempts))
                    diagnostic("Time to playback", seconds(info.startupSeconds))
                    Text("Video and audio").font(.headline)
                    diagnostic("Track availability", video.layout.rawValue)
                    diagnostic("Video readiness", video.readiness.rawValue)
                    diagnostic("Video output available", video.outputAvailable.map { $0 ? "Yes" : "No" })
                    diagnostic("Video codec", video.videoCodec)
                    diagnostic("Audio codec", video.audioCodec)
                    diagnostic("Audio channels", video.audioChannels.map { String($0) })
                    diagnostic("Video resolution", video.resolution)
                    diagnostic("Frame rate", video.frameRate.map { "\($0.formatted(.number.precision(.fractionLength(0...2)))) fps" })
                    diagnostic("Profile", video.profile)
                    diagnostic("Bit depth", video.bitDepth.map { "\($0)-bit" })
                    diagnostic("HDR signal", video.hdr)
                    diagnostic("Sampled pixel format", video.pixelFormat)
                    diagnostic("Decoded video units", video.decoded.map { String($0) })
                    diagnostic("Displayed pictures", video.displayed.map { String($0) })
                    diagnostic("Dropped or lost frames", video.dropped.map { String($0) })
                    if let attempt = info.native != nil ? info : engine.previousAVDiagnostics,
                       let native = attempt.native {
                        nativeDetails(native, attempt: attempt, previous: info.native == nil)
                    }
                    if !info.failures.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Attempt history").font(.headline)
                            ForEach(Array(info.failures.enumerated()), id: \.offset) { index, attempt in
                                diagnostic("Attempt \(index + 1)", attempt)
                                    .accessibilityIdentifier("diagnosticsAttempt-\(index)")
                            }
                        }
                        .id("diagnosticsHistory")
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 28)
            }
          }
        }
        .frame(maxWidth: 1380)
        .padding(palette.isStreamNit ? 32 : 0)
        .background {
            if palette.isStreamNit { StreamNitPanel(playback: true) }
        }
        .padding(.horizontal, 72)
        .padding(.vertical, 46)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background((palette.isStreamNit ? Color.black.opacity(0.78) : palette.background).ignoresSafeArea())
        .onAppear { doneFocused = true }
    }

    @ViewBuilder
    private func nativeDetails(_ native: AVPlaybackDiagnostics, attempt: PlaybackDiagnostics, previous: Bool) -> some View {
        Text(previous ? "Last AVPlayer attempt" : "AVFoundation").font(.headline)
        diagnostic("Candidate format hint", attempt.format.rawValue)
        if native.layerReadySeconds == nil {
            diagnostic("Video layer attached", native.layerAttached.map { $0 ? "Yes" : "No" })
            diagnostic("Video layer on screen", native.layerOnScreen.map { $0 ? "Yes" : "No" })
            diagnostic("Frames per second played", native.framesPerSecond.map { String($0) })
            diagnostic("Decoder check", native.frameProbe)
        }
        if previous {
            diagnostic("AVPlayer video codec", attempt.video.videoCodec)
            diagnostic("AVPlayer video resolution", attempt.video.resolution)
            diagnostic("AVPlayer HDR signal", attempt.video.hdr)
        }
        diagnostic("Item status", native.itemStatus)
        diagnostic("Waiting reason", native.waitingReason)
        diagnostic("Time to item ready", seconds(native.itemReadySeconds))
        diagnostic("Time to first playhead advance", seconds(native.firstAdvanceSeconds))
        diagnostic("Time to native display layer ready", seconds(native.layerReadySeconds))
        diagnostic("Video tracks", native.videoTracks.map { "\($0) available · \(native.enabledVideoTracks ?? 0) enabled" })
        diagnostic("Last HTTP status", attempt.httpStatus.map { String($0) })
        diagnostic("Item error and underlying errors", native.errors.isEmpty ? nil : native.errors.map(\.label).joined(separator: " → "))
        diagnostic("AVFoundation error log", native.errorLog.isEmpty ? nil : native.errorLog.map(\.label).joined(separator: " · "))
        diagnostic("Access log startup time", seconds(native.accessStartup))
        diagnostic("Access log transfer time", seconds(native.transferSeconds))
        diagnostic("Access log observed bitrate", bitrate(native.observedBitrate))
        diagnostic("Access log indicated bitrate", bitrate(native.indicatedBitrate))
        diagnostic("Access log media requests", native.mediaRequests.map { String($0) })
        diagnostic("Access log stalls", native.stalls.map { String($0) })
    }

    private static var build: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "Unknown version"
        guard let commit = info?["StreamNitCommit"] as? String else { return version }
        return "\(version) · \(commit)"
    }

    private func seconds(_ value: Double?) -> String? {
        value.map { "\($0.formatted(.number.precision(.fractionLength(1)))) s" }
    }

    private func bitrate(_ value: Double?) -> String? {
        value.map { "\(($0 / 1_000_000).formatted(.number.precision(.fractionLength(2)))) Mb/s" }
    }

    private func diagnostic(_ label: String, _ value: String?) -> some View {
        Text("\(label)  ·  \(value ?? "Unavailable")")
            .font(palette.isStreamNit ? StreamNitStyle.font(24) : .callout)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 8)
            .focusable()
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

// Each VLC or Metal engine owns its view. SwiftUI keeps this container when one engine replaces
// another, so the container has to swap the hosted view itself.
final class VLCContainerView: UIView {
    private weak var hosted: UIView?

    func host(_ video: UIView) {
        // A view this container already showed may have moved to a newer one, such as
        // fullscreen after a preview. Leave it there.
        if hosted === video, video.superview != nil { return }
        if hosted !== video, hosted?.superview === self { hosted?.removeFromSuperview() }
        hosted = video
        video.frame = bounds
        video.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(video)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if let hosted, hosted.superview === self, hosted.frame != bounds { hosted.frame = bounds }
    }
}

private struct HostedVideoSurface: UIViewRepresentable {
    let video: UIView

    func makeUIView(context: Context) -> VLCContainerView {
        let container = VLCContainerView()
        container.clipsToBounds = true
        container.backgroundColor = .black
        container.host(video)
        return container
    }

    func updateUIView(_ container: VLCContainerView, context: Context) { container.host(video) }
}

private enum TrackPicker: Equatable {
    case audio
    case subtitles
}
