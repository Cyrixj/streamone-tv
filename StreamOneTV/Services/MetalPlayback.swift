import AVFoundation
import AVKit
import Combine
import Foundation
import UIKit
#if canImport(KSPlayer) && !targetEnvironment(simulator)
import KSPlayer
#endif

enum MetalPlayerEvent {
    case ready
    case finished
    case failed(String)
}

struct MetalPlayerSnapshot {
    var position: Double = 0
    var duration: Double = 0
    var isSeekable = false
    var hasPicture = false
    var hasVideoTrack = false
    var hasAudioTrack = false
    var details = PlaybackVideoDiagnostics()
    var audioTracks: [String] = []
}

// Separates the engine's rules from KSPlayer, so they can be tested without it.
@MainActor
protocol MetalPlayerBackend: AnyObject {
    var view: UIView { get }
    var onEvent: ((MetalPlayerEvent) -> Void)? { get set }
    func prepare()
    func play()
    func pause()
    func stop()
    func seek(to seconds: Double)
    func selectAudioTrack(at index: Int)
    func snapshot() -> MetalPlayerSnapshot
}

@MainActor
enum MetalPlayer {
    typealias Factory = (_ url: URL, _ isLive: Bool, _ startPosition: Double) -> MetalPlayerBackend

    static var makeBackend: Factory? = {
        #if canImport(KSPlayer) && !targetEnvironment(simulator)
        return { KSPlayerBackend(url: $0, isLive: $1, startPosition: $2) }
        #else
        return nil
        #endif
    }()

    static var isAvailable: Bool { makeBackend != nil }
}

// Matching the TV's mode to each video turns the screen black for a second or two whenever
// playback starts or ends, so the app stays in the mode set in the Apple TV's settings.
@MainActor
enum TVDisplayMode {
    // Counted since launch for Diagnostics. Any switch comes from a player library or tvOS.
    private(set) static var switches = 0
    private static var observer: NSObjectProtocol?

    static func startCounting() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: .AVDisplayManagerModeSwitchStart,
                                                          object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { switches += 1 }
        }
    }

    // Withdraws a mode that a player library requested.
    static func reset() {
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows where window.avDisplayManager.preferredDisplayCriteria != nil {
                window.avDisplayManager.preferredDisplayCriteria = nil
            }
        }
    }
}

@MainActor
final class MetalPlaybackEngine: ObservableObject {
    @Published private(set) var state: PlaybackState = .idle
    @Published private(set) var diagnostics = PlaybackDiagnostics()
    @Published private(set) var audioTracks: [String] = []
    let videoView = UIView(frame: .zero)
    private let makeBackend: MetalPlayer.Factory
    private var backend: MetalPlayerBackend?
    private let source: PlaybackSource
    private let progressStore: PlaybackProgressStore?
    private let progressID: String?
    private let parentID: String?
    private let title: String
    private let kind: String
    private let resumeEnabled: Bool
    private var order: [Int] = []
    private var orderPosition = 0
    private var attempts = 0
    private var generation = 0
    private var startedAt: TimeInterval = 0
    private var lastAdvance: TimeInterval = 0
    private var lastSavedAt: TimeInterval = 0
    private var position: Double = 0
    private var clock = PlaybackClock()
    private var videoMonitor = PlaybackVideoMonitor()
    private var advanced = false
    private var hasPlayed = false
    private var paused = false
    private var suspended = false
    private var stopped = false
    private var lastReconnectAt: TimeInterval?
    private(set) var failedWithoutPicture = false
    private var pollTask: Task<Void, Never>?

    init(source: PlaybackSource, progressStore: PlaybackProgressStore?, progressID: String?, parentID: String?,
         title: String, kind: String, resumeEnabled: Bool, makeBackend: @escaping MetalPlayer.Factory) {
        self.source = source
        self.progressStore = progressStore
        self.progressID = progressID
        self.parentID = parentID
        self.title = title
        self.kind = kind
        self.resumeEnabled = resumeEnabled
        self.makeBackend = makeBackend
        videoView.backgroundColor = .black
        selectCandidate(0)
    }

    private var isLive: Bool { kind == "live" }
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    var candidateIndex: Int? { order.indices.contains(orderPosition) ? order[orderPosition] : nil }
    var hasVideoOutput: Bool { diagnostics.video.readiness == .ready }
    var isSeekable: Bool { backend?.snapshot().isSeekable ?? false }

    func selectCandidate(_ index: Int) {
        guard source.urls.indices.contains(index) else { return }
        stopped = false
        suspended = false
        hasPlayed = false
        lastReconnectAt = nil
        order = [index] + source.urls.indices.filter { $0 != index }
        orderPosition = 0
        attempts = 0
        install()
        pollTask?.cancel()
        pollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 250_000_000) } catch { return }
                guard let self, !self.stopped else { return }
                self.poll()
            }
        }
    }

    func togglePause() {
        guard !stopped, !suspended, !state.isTerminal else { return }
        paused.toggle()
        if paused {
            backend?.pause()
            setState(.paused, reason: "Playback paused")
        } else {
            // Time spent paused is not a stall.
            lastAdvance = now
            backend?.play()
            setState(.buffering, reason: "Resuming playback")
        }
    }

    func jump(seconds: Int32) {
        guard let backend else { return }
        let snapshot = backend.snapshot()
        guard snapshot.isSeekable else { return }
        let target = max(0, snapshot.position + Double(seconds))
        lastAdvance = now
        backend.seek(to: snapshot.duration > 0 ? min(target, snapshot.duration) : target)
    }

    func selectAudioTrack(at index: Int?) {
        guard audioTracks.indices.contains(index ?? 0) else { return }
        backend?.selectAudioTrack(at: index ?? 0)
    }

    func suspend() {
        guard !stopped, !suspended, !paused, !state.isTerminal else { return }
        suspended = true
        saveProgress()
        releaseBackend()
    }

    func resumeFromSuspension() {
        guard suspended, !stopped else { return }
        suspended = false
        install()
    }

    func stop() {
        guard !stopped else { return }
        stopped = true
        pollTask?.cancel()
        pollTask = nil
        saveProgress()
        releaseBackend()
        setState(.idle, reason: "Playback stopped")
        if let scope = progressStore?.accountScope {
            NotificationCenter.default.post(name: .streamOnePlaybackHistoryUpdated, object: scope)
        }
    }

    private func releaseBackend() {
        generation += 1
        backend?.onEvent = nil
        backend?.stop()
        backend?.view.removeFromSuperview()
        backend = nil
    }

    private func install() {
        releaseBackend()
        guard let index = candidateIndex else { return }
        attempts += 1
        startedAt = now
        lastAdvance = startedAt
        clock = PlaybackClock()
        videoMonitor = PlaybackVideoMonitor()
        advanced = false
        paused = false
        failedWithoutPicture = false
        position = 0
        audioTracks = []
        diagnostics = PlaybackDiagnostics(format: source.formats[index], attempts: attempts,
                                          reason: "Connecting to stream", failures: attempts > 1 ? diagnostics.failures : [])
        setState(.preparing, reason: "Connecting to stream")
        var start = 0.0
        if resumeEnabled, let progressID, let record = progressStore?.record(for: progressID),
           record.position > 5, record.duration > record.position + 20 {
            start = record.position
        }
        let player = makeBackend(source.urls[index], isLive, start)
        let current = generation
        player.onEvent = { [weak self] event in
            guard let self, self.generation == current, !self.stopped else { return }
            self.handle(event)
        }
        backend = player
        player.view.frame = videoView.bounds
        player.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        videoView.addSubview(player.view)
        player.prepare()
    }

    private func handle(_ event: MetalPlayerEvent) {
        switch event {
        case .ready:
            lastAdvance = now
            if !paused { backend?.play() }
        case .finished:
            if isLive { fail(reason: "Live stream ended"); return }
            saveProgress()
            pollTask?.cancel()
            setState(.finished, reason: "Playback finished")
        case .failed(let reason):
            fail(reason: reason)
        }
    }

    private func poll() {
        guard !suspended, !paused, !state.isTerminal, let backend else { return }
        let snapshot = backend.snapshot()
        let time = now
        let advance = clock.advance(to: snapshot.position, at: time)
        if advance > 0.01 {
            position = snapshot.position
            lastAdvance = time
            advanced = true
        }
        inspect(snapshot, advance: advance)
        if diagnostics.video.readiness.canPlay, advanced {
            hasPlayed = true
            if diagnostics.startupSeconds == nil { diagnostics.startupSeconds = time - startedAt }
            if advance > 0.01 {
                setState(.playing, reason: diagnostics.video.readiness.rawValue)
                if time - lastSavedAt >= 15 {
                    saveProgress()
                    lastSavedAt = time
                }
            }
        } else if isLive ? videoMonitor.metalOutputTimedOut : videoMonitor.timedOut {
            failedWithoutPicture = true
            let failure = videoMonitor.failure(decoded: nil)
            diagnostics.video.readiness = failure
            fail(reason: failure.rawValue, reconnect: false)
            return
        }
        let limit: TimeInterval = advanced || hasPlayed ? 15 : (isLive ? 12 : 25)
        if time - lastAdvance > limit {
            fail(reason: advanced ? "Playback stopped advancing" : "Stream startup timed out")
        } else if advanced, time - lastAdvance > 1.5 {
            setState(.buffering, reason: "Waiting for stream data")
        }
    }

    private func inspect(_ snapshot: MetalPlayerSnapshot, advance: TimeInterval) {
        let layout: PlaybackTrackLayout = snapshot.hasVideoTrack ? .video : (snapshot.hasAudioTrack ? .audioOnly : .unknown)
        var info = snapshot.details
        let presenting = snapshot.hasPicture && videoView.window != nil
        info.readiness = videoMonitor.observe(advance: advance, layout: layout, presenting: presenting)
        info.layout = videoMonitor.layout
        info.outputAvailable = presenting
        if diagnostics.video != info { diagnostics.video = info }
        if audioTracks != snapshot.audioTracks { audioTracks = snapshot.audioTracks }
    }

    private func fail(reason: String, reconnect: Bool = true) {
        releaseBackend()
        diagnostics.recordFailure(engine: "Metal", reason: reason)
        if reconnect, isLive || resumeEnabled,
           PlaybackReconnectPolicy.allows(hasPlayed: hasPlayed, secondsSinceLastReconnect: lastReconnectAt.map { now - $0 }) {
            lastReconnectAt = now
            install()
            return
        }
        hasPlayed = false
        // A picture that never came will not come from the same channel in another wrapper.
        if !failedWithoutPicture, orderPosition + 1 < order.count {
            orderPosition += 1
            install()
        } else {
            pollTask?.cancel()
            setState(.failed("Playback could not start. Open Diagnostics for details."), reason: reason)
        }
    }

    private func setState(_ newState: PlaybackState, reason: String) {
        if diagnostics.state != newState { diagnostics.state = newState }
        let buffering = newState == .buffering || newState == .preparing
        if diagnostics.buffering != buffering { diagnostics.buffering = buffering }
        if diagnostics.reason != reason { diagnostics.reason = reason }
        if state != newState { state = newState }
    }

    private func saveProgress() {
        guard diagnostics.startupSeconds != nil, let progressStore, let progressID else { return }
        let duration = resumeEnabled ? (backend?.snapshot().duration ?? 0) : 0
        if resumeEnabled, duration <= 0 { return }
        let saved = resumeEnabled ? (duration - position <= 20 ? duration : position) : 0
        progressStore.save(mediaID: progressID, parentID: parentID, title: title, kind: kind,
                           position: saved, duration: duration)
    }
}

#if canImport(KSPlayer) && !targetEnvironment(simulator)
private final class MetalPlayerOptions: KSOptions {
    // KSPlayer switches the TV's display mode here and nowhere else. See TVDisplayMode.
    override func updateVideo(refreshRate: Float, isDovi: Bool, formatDescription: CMFormatDescription) {}
}

@MainActor
private final class KSPlayerBackend: MetalPlayerBackend {
    var onEvent: ((MetalPlayerEvent) -> Void)?
    private let player: KSMEPlayer
    private let relay = KSPlayerRelay()
    private let isLive: Bool
    var view: UIView { player.view }

    init(url: URL, isLive: Bool, startPosition: Double) {
        self.isLive = isLive
        // Stream addresses contain credentials, so keep the library's log quiet.
        KSOptions.logLevel = .panic
        let options = MetalPlayerOptions()
        options.isLive = isLive
        options.isSecondOpen = true
        options.registerRemoteControll = false
        options.startPlayTime = startPosition
        player = KSMEPlayer(url: url, options: options, formatContext: nil)
        player.delegate = relay
        player.contentMode = .scaleAspectFit
        relay.onEvent = { [weak self] in self?.onEvent?($0) }
    }

    func prepare() { player.prepareToPlay() }
    func play() { player.play() }
    func pause() { player.pause() }

    func stop() {
        relay.onEvent = nil
        player.delegate = nil
        player.stop()
    }

    func seek(to seconds: Double) { player.seek(time: seconds) { _ in } }

    func selectAudioTrack(at index: Int) {
        let tracks = player.tracks(mediaType: .audio)
        guard tracks.indices.contains(index) else { return }
        player.select(track: tracks[index])
    }

    func snapshot() -> MetalPlayerSnapshot {
        var result = MetalPlayerSnapshot()
        result.position = player.currentPlaybackTime
        result.duration = player.duration.isFinite ? player.duration : 0
        result.isSeekable = !isLive && player.seekable
        result.hasPicture = player.videoOutput.pixelBuffer != nil
        let video = player.tracks(mediaType: .video)
        let audio = player.tracks(mediaType: .audio)
        result.hasVideoTrack = !video.isEmpty
        result.hasAudioTrack = !audio.isEmpty
        result.audioTracks = audio.enumerated().map { index, track in
            track.name.isEmpty ? (track.languageCode ?? "Track \(index + 1)") : track.name
        }
        if let track = video.first(where: \.isEnabled) ?? video.first {
            if let description = track.formatDescription { result.details.applyVideoDescription(description) }
            if result.details.videoCodec == nil { result.details.videoCodec = (track as? FFmpegAssetTrack)?.codecName }
            let size = player.naturalSize
            if size.width > 0, size.height > 0 { result.details.resolution = "\(Int(size.width)) × \(Int(size.height))" }
            if track.nominalFrameRate > 0 { result.details.frameRate = Double(track.nominalFrameRate) }
            if track.bitDepth > 0 { result.details.bitDepth = Int(track.bitDepth) }
            switch track.dynamicRange {
            case .hdr10: result.details.hdr = "HDR10"
            case .hlg: result.details.hdr = "HLG"
            case .dolbyVision: result.details.hdr = "Dolby Vision"
            default: break
            }
        }
        if let track = audio.first(where: \.isEnabled) ?? audio.first {
            result.details.audioCodec = (track as? FFmpegAssetTrack)?.codecName
            result.details.audioChannels = track.audioStreamBasicDescription.map { Int($0.mChannelsPerFrame) }
        }
        result.details.dropped = Int(player.dynamicInfo.droppedVideoFrameCount)
        return result
    }
}

@MainActor
private final class KSPlayerRelay: MediaPlayerDelegate {
    var onEvent: ((MetalPlayerEvent) -> Void)?

    func readyToPlay(player: some MediaPlayerProtocol) { onEvent?(.ready) }
    func changeLoadState(player: some MediaPlayerProtocol) {}
    func changeBuffering(player: some MediaPlayerProtocol, progress: UInt8) {}
    func changePlaybackTime(player: some MediaPlayerProtocol, time: TimeInterval) {}
    func playBack(player: some MediaPlayerProtocol, loopCount: Int) {}
    func reachEndOfStream(player: some MediaPlayerProtocol) {}
    func playerDidClear(player: some MediaPlayerProtocol) {}

    func finish(player: some MediaPlayerProtocol, error: Error?) {
        guard let error = error as NSError? else { onEvent?(.finished); return }
        // The description can contain the address. Report only the code.
        onEvent?(.failed("Metal player error \(error.code)"))
    }
}
#endif
