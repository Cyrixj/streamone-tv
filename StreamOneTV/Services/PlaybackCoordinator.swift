import Combine
import AVFoundation
import Foundation
import UIKit
#if os(tvOS)
import TVVLCKit
#else
import MobileVLCKit
#endif

#if os(tvOS)
/// The VLC library of the Apple TV does not know Chromecasts. The TV is what others send to.
final class VLCRendererItem {}
#endif

/// A device that fetches the stream and plays it itself, such as a Chromecast.
@MainActor
protocol RemotePlayer: AnyObject {
    var name: String { get }
    var state: PlaybackState { get }
    var position: (seconds: Double, duration: Double)? { get }
    var onChange: (() -> Void)? { get set }
    func load(_ url: URL, title: String, isLive: Bool, startAt seconds: Double)
    func setPaused(_ paused: Bool)
    func seek(to seconds: Double)
}

enum PlaybackEngineMode: String, CaseIterable, Identifiable {
    case automatic = "Automatic"
    case metal = "Metal"
    case avPlayer = "AVPlayer"
    case vlc = "VLC"
    var id: String { rawValue }

    @MainActor static var available: [Self] {
        #if os(iOS)
        // The owner's channels showed no picture with AVPlayer, so the iPhone app does not use it.
        return allCases.filter { $0 != .avPlayer && ($0 != .metal || MetalPlayer.isAvailable) }
        #else
        return allCases.filter { $0 != .metal || MetalPlayer.isAvailable }
        #endif
    }
}

// The order Automatic uses for live TV. Films and series start with AVPlayer, which supports
// embedded subtitles, and use Metal only when the others fail.
enum PlaybackEngineOrder {
    static let standard: [PlaybackEngineMode] = [.metal, .avPlayer, .vlc]

    static func parse(_ value: String) -> [PlaybackEngineMode] {
        var order = value.split(separator: ",").compactMap { PlaybackEngineMode(rawValue: String($0)) }
            .filter { $0 != .automatic }
        var seen = Set<PlaybackEngineMode>()
        order = order.filter { seen.insert($0).inserted }
        return order + standard.filter { !seen.contains($0) }
    }

    static func movingFirst(_ engine: PlaybackEngineMode, in value: String) -> String {
        ([engine] + parse(value).filter { $0 != engine }).map(\.rawValue).joined(separator: ",")
    }

    @MainActor static func plan(isLive: Bool, hasNativeCandidate: Bool, remembered: PlaybackEngineMode?,
                                saved: String = UserDefaults.standard.string(forKey: ConnectionPreferences.engineOrderKey) ?? "")
        -> [PlaybackEngineMode] {
        #if os(iOS)
        // Metal shows subtitles on the iPhone, so films also start with it.
        let films: [PlaybackEngineMode] = [.metal, .vlc]
        #else
        let films: [PlaybackEngineMode] = [.avPlayer, .vlc, .metal]
        #endif
        var plan = (isLive ? parse(saved) : films).filter(PlaybackEngineMode.available.contains)
        if !hasNativeCandidate { plan.removeAll { $0 == .avPlayer } }
        if let remembered, plan.contains(remembered) { plan = [remembered] + plan.filter { $0 != remembered } }
        return plan
    }
}

@MainActor
final class PlaybackCoordinator: ObservableObject {
    @Published private(set) var mode: PlaybackEngineMode = .automatic
    @Published private(set) var av: AVPlayerPlaybackEngine?
    @Published private(set) var vlc: VLCPlaybackEngine? { didSet { showPicture() } }
    @Published private(set) var metal: MetalPlaybackEngine? { didSet { showPicture() } }
    /// The picture mode and the size of the screen it is for.
    private var picture = (mode: VideoPicture.original, screen: CGSize.zero)
    private var subscriptions = Set<AnyCancellable>()
    private var interruptionObserver: AnyCancellable?
    private var priorFailures: [String] = []
    private(set) var previousAVDiagnostics: PlaybackDiagnostics?
    private var source: PlaybackSource
    private let progressStore: PlaybackProgressStore?
    private var progressID: String?
    private var parentID: String?
    private var title: String
    private var kind: String
    private var resumeEnabled: Bool
    private let compatibility: PlaybackCompatibilityStore?
    private var remainingEngines: [PlaybackEngineMode] = []
    private var usingRememberedEngine = false
    private var noPictureCandidate: Int?
    @Published private var waitingForVLC = false
    private var delayedEngine: PlaybackEngineMode?
    private var startID = 0
    private var inBackground = false
    /// A Chromecast that shows the picture instead of this device. Only VLC can send to it.
    @Published private(set) var castTarget: VLCRendererItem?
    /// A device that plays the stream itself. Nothing plays here then, so the provider sees one connection.
    private(set) var remote: RemotePlayer?
    private var remoteSaved = Date.distantPast

    init(source: PlaybackSource, progressStore: PlaybackProgressStore?, progressID: String?,
         parentID: String?, title: String, kind: String, resumeEnabled: Bool,
         compatibility: PlaybackCompatibilityStore? = nil, initialMode: PlaybackEngineMode? = nil) {
        self.source = source
        self.progressStore = progressStore
        self.progressID = progressID
        self.parentID = parentID
        self.title = title
        self.kind = kind
        self.resumeEnabled = resumeEnabled
        self.compatibility = compatibility ?? progressStore.map { PlaybackCompatibilityStore(accountScope: $0.accountScope) }
        mode = initialMode ?? PlaybackEngineMode(rawValue: UserDefaults.standard.string(forKey: ConnectionPreferences.playbackModeKey) ?? "") ?? .automatic
        #if os(iOS)
        // AVPlayer may have been chosen in an earlier version.
        if mode == .avPlayer { mode = .automatic }
        #endif
        interruptionObserver = NotificationCenter.default
            .publisher(for: AVAudioSession.interruptionNotification)
            .sink { [weak self] note in
                let info = note.userInfo
                guard let type = info?[AVAudioSessionInterruptionTypeKey] as? UInt,
                      AVAudioSession.InterruptionType(rawValue: type) == .ended,
                      let options = info?[AVAudioSessionInterruptionOptionKey] as? UInt,
                      AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume) else { return }
                // VLC restores its own audio output after an interruption.
                Task { @MainActor [weak self] in self?.av?.resumeAfterInterruption() }
            }
        startPreferredEngine()
    }

    var state: PlaybackState {
        if let remote { return remote.state }
        if waitingForVLC { return .preparing }
        let current = metal?.state ?? vlc?.state ?? av?.state ?? .idle
        // The next player takes over, so this is not the viewer's final result yet.
        if case .failed = current, !remainingEngines.isEmpty { return .preparing }
        return current
    }
    var diagnostics: PlaybackDiagnostics {
        var info = metal?.diagnostics ?? vlc?.diagnostics ?? av?.diagnostics ?? PlaybackDiagnostics()
        info.failures = Array((priorFailures + info.failures).suffix(12))
        return info
    }
    var audioTracks: [String] { metal?.audioTracks ?? vlc?.audioTracks ?? av?.audioTracks ?? [] }
    var subtitleTracks: [String] { metal?.subtitleTracks ?? vlc?.subtitleTracks ?? av?.subtitleTracks ?? [] }
    var engineName: String { castTarget != nil || remote != nil ? "Chromecast" : metal != nil ? "Metal" : (vlc == nil ? "AVPlayer" : "VLC") }

    // Player, resolution and sound, once a picture is playing.
    var streamSummary: String? {
        switch state {
        case .playing, .paused, .buffering: break
        case .idle, .preparing, .finished, .failed: return nil
        }
        let video = diagnostics.video
        guard video.readiness.canPlay else { return nil }
        return ([engineName] + video.summary).joined(separator: " • ")
    }
    var formats: [PlaybackFormat] { source.formats }
    var canSeek: Bool {
        if let remote { return kind != "live" && remote.position != nil }
        if let metal { return metal.isSeekable }
        if let vlc { return vlc.isSeekable }
        return !(av?.player.currentItem?.seekableTimeRanges.isEmpty ?? true)
    }

    /// Where a film or an episode is, once its length is known.
    var position: (seconds: Double, duration: Double)? {
        let value: (seconds: Double, duration: Double)
        if let remote { return remote.position }
        if let metal { value = metal.progress }
        else if let vlc { value = (vlc.playbackSeconds, vlc.duration) }
        else if let player = av?.player { value = (player.currentTime().seconds, player.currentItem?.duration.seconds ?? 0) }
        else { return nil }
        return value.seconds.isFinite && value.duration.isFinite && value.duration > 0 ? value : nil
    }

    func togglePlayback() {
        // Pausing a failed or finished stream would hide its Retry and Play Again actions.
        if state.isTerminal { retry(); return }
        if let remote { remote.setPaused(remote.state != .paused); return }
        if let metal { metal.togglePause() }
        else if let vlc { vlc.togglePause() }
        else if let av {
            if av.state == .paused { av.play() } else { av.pause() }
        }
    }

    func enterBackground() {
        // The TV keeps playing what this device sends.
        guard castTarget == nil, remote == nil else { return }
        inBackground = true
        av?.suspend()
        vlc?.suspend()
        metal?.suspend()
    }

    func returnToForeground() {
        inBackground = false
        if let engine = delayedEngine {
            waitingForVLC = false
            launch(engine)
            return
        }
        av?.resumeFromSuspension()
        vlc?.resumeFromSuspension()
        metal?.resumeFromSuspension()
    }

    func setPlaying(_ playing: Bool) {
        if state.isTerminal {
            if playing { retry() }
            return
        }
        if playing, state == .paused { togglePlayback() }
        else if !playing, state != .paused { togglePlayback() }
    }

    func show(_ mode: VideoPicture, on screen: CGSize) {
        picture = (mode, screen)
        showPicture()
    }

    private func showPicture() {
        metal?.picture = picture.mode
        vlc?.show(picture.mode, on: picture.screen)
    }

    func seek(seconds: Int32) {
        guard canSeek else { return }
        if let remote, let position = remote.position {
            remote.seek(to: min(max(0, position.seconds + Double(seconds)), max(0, position.duration - 1)))
            return
        }
        if let metal { metal.jump(seconds: seconds); return }
        if let vlc { vlc.jump(seconds: seconds); return }
        guard let player = av?.player else { return }
        let current = player.currentTime().seconds
        guard current.isFinite else { return }
        let duration = player.currentItem?.duration.seconds ?? 0
        let target = max(0, current + Double(seconds))
        player.seek(to: CMTime(seconds: duration.isFinite && duration > 0 ? min(target, duration) : target,
                               preferredTimescale: 600))
    }

    func selectMode(_ newMode: PlaybackEngineMode, persist: Bool = true) {
        let oldMode = mode
        mode = newMode
        if persist { UserDefaults.standard.set(newMode.rawValue, forKey: ConnectionPreferences.playbackModeKey) }
        if oldMode != newMode { resetAttemptHistory() }
        let alreadyRunning = (newMode == .vlc && vlc != nil) || (newMode == .metal && metal != nil)
            || (oldMode == newMode && (av != nil || newMode == .automatic))
        if alreadyRunning, newMode != .automatic { remainingEngines = [] }
        if !alreadyRunning { startPreferredEngine() }
    }

    func selectCandidate(_ index: Int) {
        if let metal { metal.selectCandidate(index) }
        else if let vlc { vlc.selectCandidate(index) } else { av?.selectCandidate(index) }
    }

    func retry() {
        resetAttemptHistory()
        if mode == .automatic { startPreferredEngine() }
        else if let metal { metal.selectCandidate(0) }
        else if let vlc { vlc.selectCandidate(0) }
        else { av?.retry() }
    }

    func selectAudioTrack(at index: Int?) {
        if let metal { metal.selectAudioTrack(at: index) }
        else if let vlc { vlc.selectAudioTrack(at: index) } else { av?.selectAudioTrack(at: index) }
    }

    func selectSubtitleTrack(at index: Int?) {
        if let metal { metal.selectSubtitleTrack(at: index) }
        else if let vlc { vlc.selectSubtitleTrack(at: index) } else { av?.selectSubtitleTrack(at: index) }
    }

    func load(_ item: PlaybackQueueItem) {
        resetAttemptHistory()
        source = item.source
        progressID = item.progressID
        parentID = item.parentID
        title = item.title
        kind = item.kind
        resumeEnabled = item.resumeEnabled
        startPreferredEngine()
    }

    func stop() { clearEngines() }

    private func resetAttemptHistory() {
        priorFailures = []
        previousAVDiagnostics = nil
        noPictureCandidate = nil
    }

    /// Continues on a Chromecast, or here again with nil.
    func cast(to target: VLCRendererItem?) {
        guard castTarget !== target || remote != nil else { return }
        remote = nil
        castTarget = target
        resetAttemptHistory()
        startPreferredEngine()
    }

    /// Continues on a device that plays the stream itself, or here again with nil.
    func play(on player: RemotePlayer?) {
        guard remote !== player else { return }
        remote = player
        castTarget = nil
        resetAttemptHistory()
        startPreferredEngine()
    }

    private func loadRemote() {
        guard let remote else { return }
        remainingEngines = []
        clearEngines()
        objectWillChange.send()
        remote.onChange = { [weak self, weak remote] in
            guard let self, let remote, self.remote === remote else { return }
            self.objectWillChange.send()
            self.saveRemoteProgress()
        }
        // Chromecasts play HLS, MP4 and Matroska, but not a plain transport stream.
        let urls = source.urls
        guard let url = urls.first(where: { PlaybackFormat(url: $0) == .hls }) ?? urls.first(where: { PlaybackFormat(url: $0) != .transportStream }) ?? urls.first else { return }
        var start = 0.0
        if kind != "live", resumeEnabled, let progressID, let record = progressStore?.record(for: progressID),
           record.position > 5, record.duration > record.position + 20 {
            start = record.position
        }
        remote.load(url, title: kind == "live" ? StreamNitStyle.displayName(title) : title, isLive: kind == "live", startAt: start)
    }

    private func saveRemoteProgress() {
        guard kind != "live", resumeEnabled, let progressID, let remote, remote.state == .playing || remote.state == .paused,
              let position = remote.position, Date().timeIntervalSince(remoteSaved) > 10 else { return }
        remoteSaved = Date()
        progressStore?.save(mediaID: progressID, parentID: parentID, title: title, kind: kind,
                            position: position.seconds, duration: position.duration)
    }

    private func startPreferredEngine() {
        if remote != nil { loadRemote(); return }
        PlaybackAudioSession.activate()
        usingRememberedEngine = false
        if castTarget != nil {
            remainingEngines = []
            start(.vlc)
            return
        }
        guard mode == .automatic, !source.urls.isEmpty else {
            remainingEngines = []
            start(mode == .automatic ? .avPlayer : mode)
            return
        }
        let remembered = rememberedChannelID.flatMap { compatibility?.preferredEngine(channelID: $0) }
        let hasNativeCandidate = !source.nativeCandidateIndices.isEmpty
        var plan = PlaybackEngineOrder.plan(isLive: kind == "live", hasNativeCandidate: hasNativeCandidate,
                                            remembered: remembered)
        if let remembered, plan.first == remembered {
            usingRememberedEngine = true
            priorFailures = ["Automatic · Another player showed no picture on this channel before. Starting with \(remembered.rawValue)."]
        } else if !hasNativeCandidate, plan.first == .vlc {
            priorFailures = ["Automatic · Source URL suggests raw MPEG-TS or Matroska/WebM. Trying VLC first."]
        }
        let first = plan.isEmpty ? .vlc : plan.removeFirst()
        remainingEngines = plan
        start(first)
    }

    private var rememberedChannelID: String? { kind == "live" ? progressID : nil }

    private func start(_ engine: PlaybackEngineMode) {
        clearEngines()
        guard VLCRelease.isBusy else { launch(engine); return }
        // The provider may allow only one connection, so let VLC close the previous one first.
        waitingForVLC = true
        let id = startID
        VLCRelease.whenFree { [weak self] in
            guard let self, self.startID == id else { return }
            // Nothing may start while the app is in the background.
            if self.inBackground { self.delayedEngine = engine; return }
            self.waitingForVLC = false
            self.launch(engine)
        }
    }

    private func launch(_ engine: PlaybackEngineMode) {
        switch engine {
        case .metal:
            if let makeBackend = MetalPlayer.makeBackend { startMetal(makeBackend) } else { startVLC() }
        case .vlc: startVLC()
        case .avPlayer, .automatic: startAV()
        }
    }

    // Called when the current player failed. A nil candidate means it was not a missing picture.
    private func startNextEngine(failures: [String], noPictureCandidate candidate: Int?) {
        guard mode == .automatic else { return }
        if usingRememberedEngine, let channel = rememberedChannelID {
            // The remembered choice no longer works.
            usingRememberedEngine = false
            compatibility?.remove(channelID: channel)
        }
        guard !remainingEngines.isEmpty else { return }
        priorFailures += failures
        noPictureCandidate = candidate
        start(remainingEngines.removeFirst())
    }

    private func rememberIfNeeded(_ engine: PlaybackEngineMode, candidate: Int?, showsPicture: Bool) {
        guard mode == .automatic, showsPicture, let channel = rememberedChannelID,
              let failed = noPictureCandidate, failed == candidate else { return }
        noPictureCandidate = nil
        compatibility?.record(channelID: channel, engine: engine)
    }

    private func clearEngines() {
        startID += 1
        delayedEngine = nil
        if waitingForVLC { waitingForVLC = false }
        subscriptions.removeAll()
        av?.stop()
        vlc?.stop()
        metal?.stop()
        av = nil
        vlc = nil
        metal = nil
    }

    private func startAV() {
        clearEngines()
        let engine = AVPlayerPlaybackEngine(source: source, progressStore: progressStore,
            progressID: progressID, progressParentID: parentID, progressTitle: title,
            progressKind: kind, resumeEnabled: resumeEnabled, automaticallyRetry: false, allowRawOnly: mode == .avPlayer)
        av = engine
        engine.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &subscriptions)
        engine.$state.sink { [weak self, weak engine] state in
            guard state == .playing || state.isTerminal else { return }
            Task { @MainActor [weak self, weak engine] in
                guard let self, let engine, self.av === engine else { return }
                if case .failed = state {
                    self.previousAVDiagnostics = engine.diagnostics
                    self.startNextEngine(failures: engine.diagnostics.failures,
                                         noPictureCandidate: engine.failedWithSilentDecoder ? engine.candidateIndex : nil)
                } else if state == .playing {
                    self.rememberIfNeeded(.avPlayer, candidate: engine.candidateIndex,
                                          showsPicture: engine.diagnostics.video.readiness != .audioOnly)
                }
            }
        }.store(in: &subscriptions)
    }

    private func startMetal(_ makeBackend: @escaping MetalPlayer.Factory) {
        clearEngines()
        let engine = MetalPlaybackEngine(source: source, progressStore: progressStore, progressID: progressID,
            parentID: parentID, title: title, kind: kind, resumeEnabled: resumeEnabled, makeBackend: makeBackend)
        metal = engine
        engine.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &subscriptions)
        engine.$state.sink { [weak self, weak engine] state in
            guard state == .playing || state.isTerminal else { return }
            Task { @MainActor [weak self, weak engine] in
                guard let self, let engine, self.metal === engine else { return }
                if case .failed = state {
                    self.startNextEngine(failures: engine.diagnostics.failures,
                                         noPictureCandidate: engine.failedWithoutPicture ? engine.candidateIndex : nil)
                } else if state == .playing {
                    self.rememberIfNeeded(.metal, candidate: engine.candidateIndex, showsPicture: engine.hasVideoOutput)
                }
            }
        }.store(in: &subscriptions)
    }

    private func startVLC() {
        clearEngines()
        let engine = VLCPlaybackEngine(source: source, progressStore: progressStore,
            progressID: progressID, parentID: parentID, title: title, kind: kind, resumeEnabled: resumeEnabled,
            renderer: castTarget)
        vlc = engine
        engine.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &subscriptions)
        engine.$state.sink { [weak self, weak engine] state in
            guard state == .playing || state.isTerminal else { return }
            Task { @MainActor [weak self, weak engine] in
                guard let self, let engine, self.vlc === engine else { return }
                if case .failed = state {
                    self.startNextEngine(failures: engine.diagnostics.failures, noPictureCandidate: nil)
                } else if state == .playing {
                    self.rememberIfNeeded(.vlc, candidate: engine.candidateIndex, showsPicture: engine.hasVideoOutput)
                }
            }
        }.store(in: &subscriptions)
    }
}

/// Releases VLC players away from the main thread. The pinned library waits for its workers when a player is released,
/// and a worker that is stuck in the audio output would otherwise freeze the whole app.
@MainActor
enum VLCRelease {
    private final class Holder: @unchecked Sendable {
        var player: AnyObject?
        init(_ player: AnyObject) { self.player = player }
    }

    private static let queue = DispatchQueue(label: "com.streamone.tv.vlc-release", qos: .userInitiated, attributes: .concurrent)
    private static var active = 0
    private static var waiting: [UUID: () -> Void] = [:]
    static var isBusy: Bool { active > 0 }

    static func release(_ player: AnyObject) {
        let holder = Holder(player)
        active += 1
        queue.async {
            // Events on their way to the main thread also hold the player. Let them finish, or the main thread
            // would be the last to let go and would do the waiting after all.
            for _ in 0..<2 {
                let delivered = DispatchSemaphore(value: 0)
                DispatchQueue.main.async { delivered.signal() }
                delivered.wait()
                Thread.sleep(forTimeInterval: 0.02)
            }
            holder.player = nil
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    active -= 1
                    guard active == 0 else { return }
                    let actions = waiting.values
                    waiting = [:]
                    actions.forEach { $0() }
                }
            }
        }
    }

    /// Runs the action when every player is released, or after the limit if one is stuck.
    static func whenFree(limit: TimeInterval = 1, _ action: @escaping () -> Void) {
        guard isBusy else { action(); return }
        let id = UUID()
        waiting[id] = action
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(limit * 1_000_000_000))
            waiting.removeValue(forKey: id)?()
        }
    }
}

@MainActor
final class VLCPlaybackEngine: ObservableObject {
    @Published private(set) var state: PlaybackState = .idle
    @Published private(set) var diagnostics = PlaybackDiagnostics()
    @Published private(set) var audioTracks: [String] = []
    @Published private(set) var subtitleTracks: [String] = []
    let videoView = UIView(frame: .zero)
    private var player: VLCMediaPlayer!
    private let source: PlaybackSource
    private let progressStore: PlaybackProgressStore?
    private let progressID: String?
    private let parentID: String?
    private let title: String
    private let kind: String
    private let resumeEnabled: Bool
    private let renderer: VLCRendererItem?
    private var pollTask: Task<Void, Never>?
    private var order: [Int] = []
    private var orderPosition = 0
    private var attempts = 0
    private var startedAt = Date()
    private var lastAdvance = Date()
    private var lastTime: Double = 0
    private var lastSavedAt = Date.distantPast
    private var advanced = false
    private var videoMonitor = PlaybackVideoMonitor()
    private var lastDisplayed = 0
    private var lastVideoSampleAt = Date.distantPast
    private var resumed = false
    private var hasPlayed = false
    private var lastReconnectAt: TimeInterval?
    private var suspended = false
    private var stopped = false
    private var audioIDs: [Int32] = []
    private var subtitleIDs: [Int32] = []

    init(source: PlaybackSource, progressStore: PlaybackProgressStore?, progressID: String?,
         parentID: String?, title: String, kind: String, resumeEnabled: Bool, renderer: VLCRendererItem? = nil) {
        self.source = source
        self.progressStore = progressStore
        self.progressID = progressID
        self.parentID = parentID
        self.title = title
        self.kind = kind
        self.resumeEnabled = resumeEnabled
        self.renderer = renderer
        videoView.backgroundColor = .black
        selectCandidate(0)
    }

    var candidateIndex: Int? { order.indices.contains(orderPosition) ? order[orderPosition] : nil }
    var hasVideoOutput: Bool { diagnostics.video.readiness == .ready }
    var playbackSeconds: Double {
        let time: VLCTime? = player?.time
        return (time?.value?.doubleValue ?? 0) / 1_000
    }
    var isSeekable: Bool { player?.isSeekable ?? false }
    var duration: Double {
        let time: VLCTime? = player?.media?.length
        return (time?.value?.doubleValue ?? 0) / 1_000
    }

    func selectCandidate(_ index: Int) {
        guard source.urls.indices.contains(index) else { return }
        pollTask?.cancel()
        if player == nil {
            player = VLCMediaPlayer(options: ["--quiet", "--no-video-title-show", "--avcodec-hw=any", "--stats"])
            player.libraryInstance.loggers = nil
            #if os(iOS)
            if let renderer { _ = player.setRendererItem(renderer) }
            #endif
        }
        stopped = false
        suspended = false
        hasPlayed = false
        lastReconnectAt = nil
        order = [index] + source.urls.indices.filter { $0 != index }
        orderPosition = 0
        attempts = 0
        startedAt = Date()
        install()
        pollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 500_000_000) } catch { return }
                guard let self, !self.stopped else { return }
                self.poll()
            }
        }
    }

    func togglePause() {
        guard let player, !suspended, !state.isTerminal else { return }
        if state == .paused {
            // Time spent paused is not a stall.
            lastAdvance = Date()
            player.play()
            setState(.buffering, reason: "Resuming playback")
        } else {
            player.pause()
            setState(.paused, reason: "Playback paused")
        }
    }

    private var isLive: Bool { kind == "live" }

    func suspend() {
        guard let player, !stopped, !suspended, !state.isTerminal, state != .paused else { return }
        suspended = true
        saveProgress()
        // Films without a saved position would restart, so only pause those.
        if isLive || resumeEnabled { player.stop() } else { player.pause() }
    }

    func resumeFromSuspension() {
        guard suspended, let player, !stopped else { return }
        suspended = false
        if isLive || resumeEnabled {
            install()
        } else {
            lastAdvance = Date()
            player.play()
        }
    }

    func jump(seconds: Int32) {
        guard let player, player.isSeekable else { return }
        if seconds > 0 { player.jumpForward(seconds) } else { player.jumpBackward(-seconds) }
    }

    func selectAudioTrack(at index: Int?) {
        guard let player else { return }
        let id = index.flatMap { audioIDs.indices.contains($0) ? audioIDs[$0] : nil } ?? -1
        player.currentAudioTrackIndex = id
        if let scope = progressStore?.accountScope {
            let name = index.flatMap { audioTracks.indices.contains($0) ? audioTracks[$0] : nil }
            PlaybackPreferencesStore(accountScope: scope).save(audioTrackIdentifier: name.map { "vlc|\($0)" })
        }
    }

    func selectSubtitleTrack(at index: Int?) {
        guard let player else { return }
        let id = index.flatMap { subtitleIDs.indices.contains($0) ? subtitleIDs[$0] : nil } ?? -1
        player.currentVideoSubTitleIndex = id
        if let scope = progressStore?.accountScope {
            let name = index.flatMap { subtitleTracks.indices.contains($0) ? subtitleTracks[$0] : nil }
            PlaybackPreferencesStore(accountScope: scope).saveSubtitle(trackIdentifier: name.map { "vlc|\($0)" })
        }
    }

    func stop() {
        guard player != nil else { return }
        stopped = true
        pollTask?.cancel()
        pollTask = nil
        saveProgress()
        player.stop()
        player.drawable = nil
        // Release it here even if SwiftUI still retains this engine's view.
        VLCRelease.release(player)
        player = nil
        setState(.idle, reason: "Playback stopped")
        if let scope = progressStore?.accountScope {
            NotificationCenter.default.post(name: .streamOnePlaybackHistoryUpdated, object: scope)
        }
    }

    private var picture = (mode: VideoPicture.original, screen: CGSize.zero)

    func show(_ mode: VideoPicture, on screen: CGSize) {
        guard picture.mode != mode || picture.screen != screen else { return }
        picture = (mode, screen)
        applyPicture()
    }

    /// VLC cuts or stretches the picture to a shape that it gets as text.
    private func applyPicture() {
        let screen = picture.screen.width > 0 ? "\(Int(picture.screen.width)):\(Int(picture.screen.height))" : nil
        // VLC ignores a shape as wide as an iPhone, so for that it draws 16:9 and the result is stretched.
        let ratio = picture.mode == .stretch ? VideoPicture.wide.ratio : picture.mode.ratio
        let shape = ratio.map { "\(Int($0.width)):\(Int($0.height))" }
        var stretch = CATransform3DIdentity
        if picture.mode == .stretch, let ratio, picture.screen.height > 0 {
            let fit = min(picture.screen.width / ratio.width, picture.screen.height / ratio.height)
            stretch = CATransform3DMakeScale(picture.screen.width / (ratio.width * fit), picture.screen.height / (ratio.height * fit), 1)
        }
        videoView.layer.sublayerTransform = stretch
        func set(_ text: String?, _ path: ReferenceWritableKeyPath<VLCMediaPlayer, UnsafeMutablePointer<CChar>?>) {
            guard let text else { player[keyPath: path] = nil; return }
            // VLC copies the text.
            text.withCString { player[keyPath: path] = UnsafeMutablePointer(mutating: $0) }
        }
        set(shape, \.videoAspectRatio)
        set(picture.mode == .fill ? screen : nil, \.videoCropGeometry)
    }

    private func install() {
        let index = order[orderPosition]
        attempts += 1
        advanced = false
        videoMonitor = PlaybackVideoMonitor()
        lastDisplayed = 0
        lastVideoSampleAt = .distantPast
        resumed = false
        lastTime = 0
        lastAdvance = Date()
        audioTracks = []
        subtitleTracks = []
        let failures = attempts > 1 ? diagnostics.failures : []
        diagnostics = PlaybackDiagnostics(format: source.formats[index], attempts: attempts,
                                          reason: "Connecting to stream", failures: failures)
        setState(.preparing, reason: "Connecting to stream")
        player.drawable = videoView
        applyPicture()
        let media = VLCMedia(url: source.urls[index])
        if renderer != nil, resumeEnabled, let progressID, let record = progressStore?.record(for: progressID),
           record.position > 5, record.duration > record.position + 20 {
            // A jump after the start would make the TV load everything twice.
            media.addOption(":start-time=\(Int(record.position))")
            resumed = true
        }
        player.media = media
        player.play()
    }

    private func poll() {
        guard !suspended else { return }
        // VLCMediaPlayerState follows the libVLC state enumeration in VLCKit 3.7.2.
        let rawState = player.state.rawValue
        if rawState == 4 { fail(reason: "VLC could not open the stream"); return }
        if rawState == 3, advanced {
            if videoMonitor.layout != .audioOnly, !diagnostics.video.readiness.canPlay {
                failVideo()
                return
            }
            if isLive { fail(reason: "Live stream ended"); return }
            saveProgress()
            setState(.finished, reason: "Playback finished")
            pollTask?.cancel()
            return
        }
        if state == .paused { return }
        let time = playbackSeconds
        let advance = time - lastTime
        lastTime = time
        if advance > 0.05 {
            lastAdvance = Date()
            if !advanced {
                advanced = true
                refreshTracks()
            }
            inspectVideo(advance: advance)
            if videoMonitor.timedOut { failVideo(); return }
            if diagnostics.video.readiness.canPlay {
                hasPlayed = true
                if diagnostics.startupSeconds == nil {
                    diagnostics.startupSeconds = Date().timeIntervalSince(startedAt)
                }
                setState(.playing, reason: diagnostics.video.readiness.rawValue)
            } else if state == .playing {
                setState(.buffering, reason: diagnostics.video.readiness.rawValue)
            }
            if diagnostics.video.readiness.canPlay, Date().timeIntervalSince(lastSavedAt) >= 15 {
                saveProgress()
                lastSavedAt = Date()
            }
        } else if Date().timeIntervalSince(lastAdvance) > (renderer != nil ? 45 : advanced ? 15 : 25) {
            fail(reason: advanced ? "Playback stopped advancing" : "Stream startup timed out")
            return
        } else if rawState == 2 && PlaybackBufferingPolicy.shouldReport(
                    hasAdvanced: advanced, secondsSinceAdvance: Date().timeIntervalSince(lastAdvance)) {
            setState(.buffering, reason: "Waiting for stream data")
        }
        if advanced, !resumed {
            resumed = true
            if resumeEnabled, let progressID, let record = progressStore?.record(for: progressID),
               record.position > 5, player.isSeekable {
                player.time = VLCTime(number: NSNumber(value: Int32(min(record.position * 1_000, Double(Int32.max)))))
            }
        }
    }

    private func inspectVideo(advance: TimeInterval) {
        guard let media = player.media else { return }
        let tracks = media.tracksInformation as? [[String: Any]] ?? []
        let video = tracks.first { $0["type"] as? String == "video" }
        let audio = tracks.first { $0["type"] as? String == "audio" }
        let hasVideoTrack = video != nil || player.currentVideoTrackIndex >= 0
        let hasUnknownTracks = tracks.contains { $0["type"] as? String == "unknown" }
        let layout: PlaybackTrackLayout = hasVideoTrack ? .video :
            (audio != nil && !hasUnknownTracks ? .audioOnly : .unknown)
        var info = diagnostics.video
        let size = player.videoSize
        let hasOutput = player.hasVideoOut && size.width > 0 && size.height > 0
        info.outputAvailable = hasOutput
        var presenting = false
        // In this release VLC's statistics getter assumes the input has started.
        // Read only when the active input is playing and its clock has advanced.
        if player.isPlaying || hasOutput {
            let stats = media.statistics
            // Adaptive demuxers need not update the parent media's byte counters.
            // A frame or audio counter can independently confirm active statistics.
            if stats.readBytes > 0 || stats.demuxReadBytes > 0 || stats.playedAudioBuffers > 0
                || stats.decodedVideo > 0 || stats.displayedPictures > 0 {
                info.decoded = stats.decodedVideo >= 0 ? Int(stats.decodedVideo) : nil
                info.displayed = stats.displayedPictures >= 0 ? Int(stats.displayedPictures) : nil
                info.dropped = stats.lostPictures >= 0 ? Int(stats.lostPictures) : nil
                if let displayed = info.displayed {
                    // Some adaptive streams report no size through the player query
                    // while the drawable is receiving displayed pictures.
                    presenting = videoView.window != nil && displayed > lastDisplayed
                    lastDisplayed = displayed
                }
            }
        }
        // The picture is on the TV, and the advancing clock says that it plays.
        if renderer != nil { presenting = true }
        let readiness = videoMonitor.observe(advance: advance, layout: layout, presenting: presenting)
        info.layout = videoMonitor.layout
        if readiness != .waiting || info.readiness != .ready || videoMonitor.shouldProbeDecoder {
            info.readiness = readiness
        }
        if info.readiness == .ready { info.outputAvailable = true }
        if let codec = video?["codec"] as? NSNumber {
            info.videoCodec = PlaybackVideoDiagnostics.fourCC(codec.uint32Value, littleEndian: true)
        }
        info.audioChannels = (audio?["channelsNumber"] as? NSNumber)?.intValue
        if let codec = audio?["codec"] as? NSNumber {
            info.audioCodec = PlaybackVideoDiagnostics.fourCC(codec.uint32Value, littleEndian: true)
        }
        if let numerator = video?["frame_rate_num"] as? NSNumber,
           let denominator = video?["frame_rate_den"] as? NSNumber,
           numerator.doubleValue > 0, denominator.doubleValue > 0 {
            info.frameRate = numerator.doubleValue / denominator.doubleValue
        }
        if let profile = video?["profile"] as? NSNumber, info.videoCodec?.hasPrefix("HEVC") == true {
            if profile.intValue == 1 { info.profile = "HEVC Main" }
            else if profile.intValue == 2 { info.profile = "HEVC Main 10" }
        }
        if hasOutput {
            info.resolution = "\(Int(size.width)) × \(Int(size.height))"
        } else if let width = video?["width"] as? NSNumber, let height = video?["height"] as? NSNumber,
                  width.intValue > 0, height.intValue > 0 {
            info.resolution = "\(width.intValue) × \(height.intValue)"
        }
        let now = Date()
        if now.timeIntervalSince(lastVideoSampleAt) >= 2 || info.readiness != diagnostics.video.readiness
            || videoMonitor.timedOut {
            if diagnostics.video != info { diagnostics.video = info }
            lastVideoSampleAt = now
        }
    }

    private func failVideo() {
        let failure = videoMonitor.failure(decoded: diagnostics.video.decoded.map { $0 > 0 })
        diagnostics.video.readiness = failure
        fail(reason: failure.rawValue, reconnect: false)
    }

    private func fail(reason: String, reconnect: Bool = true) {
        player.stop()
        diagnostics.reason = reason
        diagnostics.recordFailure(engine: "VLC", reason: reason)
        let now = ProcessInfo.processInfo.systemUptime
        if reconnect, isLive || resumeEnabled,
           PlaybackReconnectPolicy.allows(hasPlayed: hasPlayed, secondsSinceLastReconnect: lastReconnectAt.map { now - $0 }) {
            lastReconnectAt = now
            install()
            return
        }
        hasPlayed = false
        if orderPosition + 1 < order.count {
            orderPosition += 1
            install()
        } else {
            setState(.failed("Playback could not start. Open Diagnostics for details."), reason: reason)
            pollTask?.cancel()
        }
    }

    private func setState(_ newState: PlaybackState, reason: String) {
        if state != newState { state = newState }
        if diagnostics.state != newState { diagnostics.state = newState }
        let buffering = newState == .buffering || newState == .preparing
        if diagnostics.buffering != buffering { diagnostics.buffering = buffering }
        if diagnostics.reason != reason { diagnostics.reason = reason }
    }

    private func refreshTracks() {
        let audioNames = (player.audioTrackNames as? [String]) ?? []
        let audioIndexes = (player.audioTrackIndexes as? [NSNumber]) ?? []
        let subtitles = (player.videoSubTitlesNames as? [String]) ?? []
        let subtitleIndexes = (player.videoSubTitlesIndexes as? [NSNumber]) ?? []
        let audio = zip(audioNames, audioIndexes).filter { $0.1.int32Value >= 0 }
        let sub = zip(subtitles, subtitleIndexes).filter { $0.1.int32Value >= 0 }
        audioTracks = audio.map { $0.0 }
        audioIDs = audio.map { $0.1.int32Value }
        subtitleTracks = sub.map { $0.0 }
        subtitleIDs = sub.map { $0.1.int32Value }
        guard let scope = progressStore?.accountScope else { return }
        let preferences = PlaybackPreferencesStore(accountScope: scope).load()
        if let id = preferences.audioTrackIdentifier, let index = audioTracks.firstIndex(where: { "vlc|\($0)" == id }) {
            player.currentAudioTrackIndex = audioIDs[index]
        }
        if preferences.subtitlesDisabled { player.currentVideoSubTitleIndex = -1 }
        else if let id = preferences.subtitleTrackIdentifier,
                let index = subtitleTracks.firstIndex(where: { "vlc|\($0)" == id }) {
            player.currentVideoSubTitleIndex = subtitleIDs[index]
        }
    }

    private func saveProgress() {
        guard diagnostics.startupSeconds != nil, let progressStore, let progressID else { return }
        let remainingTime: VLCTime? = player.remainingTime
        let remaining = abs(remainingTime?.value?.doubleValue ?? 0) / 1_000
        let position = resumeEnabled ? playbackSeconds : 0
        let duration = resumeEnabled && remaining > 0 ? position + remaining : 0
        progressStore.save(mediaID: progressID, parentID: parentID, title: title, kind: kind,
                           position: position, duration: duration)
    }
}
