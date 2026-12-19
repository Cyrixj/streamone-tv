import AVFoundation
import Combine
import Foundation
import UIKit

enum PlaybackFormat: String, Equatable, Sendable {
    case hls = "HLS"
    case transportStream = "MPEG-TS"
    case mp4 = "MP4"
    case matroska = "MKV"
    case other = "Other"

    init(url: URL) {
        switch url.pathExtension.lowercased() {
        case "m3u8", "m3u": self = .hls
        case "ts", "mpegts": self = .transportStream
        case "mp4", "m4v", "mov": self = .mp4
        case "mkv", "webm": self = .matroska
        default: self = .other
        }
    }
}

// URLs can contain provider credentials. Keep this value in memory and never print it.
struct PlaybackSource: Sendable {
    let urls: [URL]

    init(url: URL) {
        urls = [url]
    }

    init(urls: [URL]) {
        var seen = Set<URL>()
        self.urls = urls.filter { seen.insert($0).inserted }
    }

    var formats: [PlaybackFormat] { urls.map(PlaybackFormat.init(url:)) }

    // This is a URL hint. AVFoundation still resolves the resource and any redirects.
    var nativeCandidateIndices: [Int] {
        urls.indices.filter { index in
            let format = PlaybackFormat(url: urls[index])
            return format != .transportStream && format != .matroska
        }
    }
}

enum PlaybackState: Equatable {
    case idle
    case preparing
    case playing
    case buffering
    case paused
    case finished
    case failed(String)

    var isTerminal: Bool {
        switch self {
        case .finished, .failed: return true
        case .idle, .preparing, .playing, .buffering, .paused: return false
        }
    }
}

enum PlaybackEvent {
    case prepare, playing, buffering, pause, finish, retry, stop
    case failure(String)
}

struct PlaybackQueueItem {
    let id: String
    let title: String
    let source: PlaybackSource
    let progressID: String
    let parentID: String?
    let kind: String
    let resumeEnabled: Bool
    var artwork: URL? = nil
}

enum PlaybackStateMachine {
    static func transition(from state: PlaybackState, on event: PlaybackEvent) -> PlaybackState {
        switch event {
        case .prepare, .retry: return .preparing
        case .playing: return .playing
        case .buffering: return .buffering
        case .pause: return .paused
        case .finish: return .finished
        case .failure(let message): return .failed(message)
        case .stop: return .idle
        }
    }
}

enum PlaybackRetryPolicy {
    private static let delays: [UInt64] = [1_000_000_000, 2_000_000_000, 4_000_000_000]

    static func delayNanoseconds(forAttempt attempt: Int) -> UInt64? {
        delays.indices.contains(attempt) ? delays[attempt] : nil
    }
}

enum PlaybackBufferingPolicy {
    // A single waiting/stalled event can arrive while the playhead is still advancing.
    static func shouldReport(hasAdvanced: Bool, secondsSinceAdvance: TimeInterval) -> Bool {
        !hasAdvanced || secondsSinceAdvance >= 1.5
    }
}

enum AVPlaybackTimeout {
    static func reason(started: Bool, secondsWithoutProgress: TimeInterval) -> String? {
        let limit: TimeInterval = started ? 20 : 32
        guard secondsWithoutProgress >= limit else { return nil }
        return started ? "Playback stopped advancing" : "Stream startup timed out"
    }
}

// One reload in the same engine after a picture was shown. A channel that drops again
// soon afterwards uses the normal fallback instead.
enum PlaybackReconnectPolicy {
    static let delayNanoseconds: UInt64 = 1_000_000_000
    private static let cooldown: TimeInterval = 60

    static func allows(hasPlayed: Bool, secondsSinceLastReconnect: TimeInterval?) -> Bool {
        hasPlayed && (secondsSinceLastReconnect ?? .infinity) >= cooldown
    }
}

// Measures media seconds that were really played. The first sample only sets a baseline,
// because a live item starts at a large time. Seeks and live-edge jumps count as zero.
struct PlaybackClock {
    private var position: Double?
    private var sampledAt: TimeInterval = 0

    mutating func advance(to newPosition: Double, at now: TimeInterval) -> TimeInterval {
        let elapsed = now - sampledAt
        let previous = position
        position = newPosition
        sampledAt = now
        guard let previous else { return 0 }
        let advance = newPosition - previous
        return advance > 0 && advance <= elapsed + 1.5 ? advance : 0
    }
}

enum PlaybackAudioSession {
    static func activate() {
        let session = AVAudioSession.sharedInstance()
        // Playback still works with the default session if either call is refused.
        try? session.setCategory(.playback, mode: .moviePlayback)
        try? session.setActive(true)
    }
}

struct PlaybackErrorCode: Equatable {
    let domain: String
    let code: Int
    var label: String { "\(domain) \(code)" }

    init(domain: String, code: Int) {
        self.domain = PlaybackDiagnostics.safeDomain(domain)
        self.code = code
    }

    static func underlyingChain(_ error: NSError?) -> [Self] {
        var current = error
        var codes: [Self] = []
        while let value = current, codes.count < 5 {
            codes.append(Self(domain: value.domain, code: value.code))
            current = value.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return codes
    }
}

struct AVPlaybackDiagnostics: Equatable {
    var itemStatus = "Opening"
    var waitingReason: String?
    var itemReadySeconds: Double?
    var firstAdvanceSeconds: Double?
    var layerReadySeconds: Double?
    var videoTracks: Int?
    var enabledVideoTracks: Int?
    var layerAttached: Bool?
    var layerOnScreen: Bool?
    var framesPerSecond: Int?
    var frameProbe = "Not started"

    // The layer could show a picture, but the decoder delivered none.
    var decoderIsSilent: Bool {
        layerReadySeconds == nil && layerAttached == true && layerOnScreen == true
            && framesPerSecond == 0 && frameProbe == "No picture decoded"
    }
    var errors: [PlaybackErrorCode] = []
    var errorLog: [PlaybackErrorCode] = []
    var accessStartup: Double?
    var observedBitrate: Double?
    var indicatedBitrate: Double?
    var transferSeconds: Double?
    var mediaRequests: Int?
    var stalls: Int?
}

struct PlaybackDiagnostics: Equatable {
    var format: PlaybackFormat = .other
    var httpStatus: Int?
    var state: PlaybackState = .idle
    var buffering = false
    var attempts = 0
    var startupSeconds: Double?
    var reason: String = "Waiting for playback"
    var video = PlaybackVideoDiagnostics()
    var failures: [String] = []
    var native: AVPlaybackDiagnostics?

    mutating func recordFailure(engine: String, reason: String) {
        var details = native?.errors.map(\.label) ?? []
        if let httpStatus { details.append("HTTP \(httpStatus)") }
        if let log = native?.errorLog.last?.label, !details.contains(log) { details.append(log) }
        let detail = details.isEmpty ? "" : " (\(details.joined(separator: " → ")))"
        failures = Array((failures + ["\(engine) · \(format.rawValue) · \(reason)\(detail)"]).suffix(12))
    }

    static func safeDomain(_ domain: String) -> String {
        let known = [AVFoundationErrorDomain, NSURLErrorDomain, NSOSStatusErrorDomain,
                     NSCocoaErrorDomain, "CoreMediaErrorDomain", "MediaPlayerErrorDomain"]
        return known.contains(domain) ? domain : "Other"
    }
}

@MainActor
protocol PlaybackEngine: AnyObject, ObservableObject {
    var player: AVPlayer { get }
    var state: PlaybackState { get }
    func play()
    func pause()
    func retry()
    func stop()
}

@MainActor
final class AVPlayerPlaybackEngine: PlaybackEngine {
    @Published private(set) var state: PlaybackState = .idle
    @Published private(set) var diagnostics = PlaybackDiagnostics()
    @Published private(set) var audioTracks: [String] = []
    @Published private(set) var subtitleTracks: [String] = []

    let player = AVPlayer()
    private(set) var source: PlaybackSource
    private(set) var candidateIndex = 0
    private let progressStore: PlaybackProgressStore?
    private let preferencesStore: PlaybackPreferencesStore?
    private var progressID: String?
    private var progressParentID: String?
    private var progressTitle: String
    private var progressKind: String
    private var resumeEnabled: Bool
    private let automaticallyRetry: Bool
    private let allowRawOnly: Bool
    private var candidateOrder: [Int] = []
    private var candidatePosition = 0
    private var retryCount = 0
    private var attemptCount = 0
    private var startedAt = 0.0
    private var waitingSince = 0.0
    private var clock = PlaybackClock()
    private var lastSavedAt = Date.distantPast
    private var hasAdvanced = false
    private var hasPlayed = false
    private(set) var failedWithSilentDecoder = false
    private var lastReconnectAt: TimeInterval?
    private var videoMonitor = PlaybackVideoMonitor()
    private weak var videoLayer: AVPlayerLayer?
    private var decoderProbe: AVPlayerItemVideoOutput?
    private var probeDeadline: TimeInterval?
    private var probeIsAutomatic = false
    private var trackDetailsTask: Task<Void, Never>?
    private var sampledVideoTrack: AVAssetTrack?
    private var sampledAudioTrack: AVAssetTrack?
    private var requestedPause = false
    private var systemPaused = false
    private var suspended = false
    private var stopped = false
    private var retryTask: Task<Void, Never>?
    private var watchdog: Task<Void, Never>?
    private var selectionTask: Task<Void, Never>?
    private var itemObservation: NSKeyValueObservation?
    private var playerObservation: NSKeyValueObservation?
    private var observers: [NSObjectProtocol] = []
    private var timeObserver: Any?
    private var audioGroup: AVMediaSelectionGroup?
    private var subtitleGroup: AVMediaSelectionGroup?
    private var audioOptions: [AVMediaSelectionOption] = []
    private var subtitleOptions: [AVMediaSelectionOption] = []

    convenience init(
        streamURL: URL,
        progressStore: PlaybackProgressStore? = nil,
        progressID: String? = nil,
        progressParentID: String? = nil,
        progressTitle: String = "",
        progressKind: String = "live",
        resumeEnabled: Bool = false,
        automaticallyRetry: Bool = true,
        allowRawOnly: Bool = false
    ) {
        self.init(source: PlaybackSource(url: streamURL), progressStore: progressStore,
                  progressID: progressID, progressParentID: progressParentID,
                  progressTitle: progressTitle, progressKind: progressKind, resumeEnabled: resumeEnabled,
                  automaticallyRetry: automaticallyRetry, allowRawOnly: allowRawOnly)
    }

    init(
        source: PlaybackSource,
        progressStore: PlaybackProgressStore? = nil,
        progressID: String? = nil,
        progressParentID: String? = nil,
        progressTitle: String = "",
        progressKind: String = "live",
        resumeEnabled: Bool = false,
        automaticallyRetry: Bool = true,
        allowRawOnly: Bool = false
    ) {
        self.source = source
        self.progressStore = progressStore
        preferencesStore = progressStore.map { PlaybackPreferencesStore(accountScope: $0.accountScope) }
        self.progressID = progressID
        self.progressParentID = progressParentID
        self.progressTitle = progressTitle
        self.progressKind = progressKind
        self.resumeEnabled = resumeEnabled
        self.automaticallyRetry = automaticallyRetry
        self.allowRawOnly = allowRawOnly
        player.automaticallyWaitsToMinimizeStalling = true
        beginCandidates()
    }

    private var isLive: Bool { progressKind == "live" }

    func play() {
        guard !stopped, !state.isTerminal else { return }
        requestedPause = false
        systemPaused = false
        guard !suspended else { return }
        // Pausing while a reconnect was due leaves no item to resume.
        guard let item = player.currentItem else { installCandidate(); return }
        waitingSince = ProcessInfo.processInfo.systemUptime
        player.play()
        startWatchdog(for: item)
    }

    func attachVideoLayer(_ layer: AVPlayerLayer) {
        guard !stopped else { return }
        videoLayer = layer
        if layer.player !== player { layer.player = player }
    }

    func requestVideoSample() {
        guard let item = player.currentItem else { return }
        refreshNativeLogs(for: item)
        if !requestedPause, diagnostics.video.layout == .video, diagnostics.video.pixelFormat == nil {
            beginVideoProbe(for: item)
        }
    }

    func pause() {
        guard !stopped, !state.isTerminal else { return }
        requestedPause = true
        retryTask?.cancel()
        retryTask = nil
        watchdog?.cancel()
        removeDecoderProbe(from: player.currentItem)
        player.pause()
        transition(.pause)
    }

    func retry() {
        beginCandidates()
    }

    // tvOS stops the player while the app is in the background. That is not a stream failure.
    func suspend() {
        guard !stopped, !suspended, !state.isTerminal else { return }
        suspended = true
        guard !requestedPause else { return }
        retryTask?.cancel()
        retryTask = nil
        watchdog?.cancel()
        recordCurrentProgress()
        removeDecoderProbe(from: player.currentItem)
        player.pause()
        guard isLive else { return }
        // A live item is out of date on return, and it would keep the provider connection open.
        removeItemObservers()
        player.replaceCurrentItem(with: nil)
    }

    func resumeFromSuspension() {
        guard suspended else { return }
        suspended = false
        if !requestedPause { play() }
    }

    // The system reported that an audio interruption ended and that playback should resume.
    func resumeAfterInterruption() {
        if systemPaused, !suspended, !requestedPause { play() }
    }

    // Only one player item is installed at a time, including during fallback.
    func selectCandidate(_ index: Int) {
        guard source.urls.indices.contains(index) else { return }
        beginCandidates(preferred: index)
    }

    private func beginCandidates(preferred: Int? = nil) {
        cancelPendingWork()
        let native = source.nativeCandidateIndices
        let defaults = native.isEmpty && allowRawOnly ? Array(source.urls.indices) : native
        candidateOrder = preferred.map { selected in [selected] + defaults.filter { $0 != selected } } ?? defaults
        candidatePosition = 0
        retryCount = 0
        attemptCount = 0
        requestedPause = false
        suspended = false
        stopped = false
        hasPlayed = false
        failedWithSilentDecoder = false
        lastReconnectAt = nil
        observePlayer()
        installCandidate()
    }

    func load(_ item: PlaybackQueueItem) {
        recordCurrentProgress()
        cancelPendingWork()
        source = item.source
        progressID = item.progressID
        progressParentID = item.parentID
        progressTitle = item.title
        progressKind = item.kind
        resumeEnabled = item.resumeEnabled
        beginCandidates()
    }

    func stop() {
        stopped = true
        cancelPendingWork()
        removeItemObservers()
        recordCurrentProgress()
        playerObservation?.invalidate()
        playerObservation = nil
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
            self.timeObserver = nil
        }
        player.pause()
        player.replaceCurrentItem(with: nil)
        if videoLayer?.player === player { videoLayer?.player = nil }
        videoLayer = nil
        if let accountScope = progressStore?.accountScope {
            NotificationCenter.default.post(name: .streamOnePlaybackHistoryUpdated, object: accountScope)
        }
        transition(.stop)
    }

    private func installCandidate() {
        removeItemObservers()
        player.pause()
        player.replaceCurrentItem(with: nil)
        guard !stopped, candidateOrder.indices.contains(candidatePosition) else {
            transition(.failure("No AVPlayer candidate is available."))
            return
        }
        candidateIndex = candidateOrder[candidatePosition]
        startedAt = ProcessInfo.processInfo.systemUptime
        waitingSince = startedAt
        hasAdvanced = false
        failedWithSilentDecoder = false
        systemPaused = false
        videoMonitor = PlaybackVideoMonitor()
        clock = PlaybackClock()
        probeDeadline = nil
        probeIsAutomatic = false
        audioGroup = nil
        subtitleGroup = nil
        audioOptions = []
        subtitleOptions = []
        audioTracks = []
        subtitleTracks = []
        attemptCount += 1
        let previous = diagnostics
        diagnostics = PlaybackDiagnostics(format: source.formats[candidateIndex], attempts: attemptCount,
                                          reason: "Connecting to stream", native: AVPlaybackDiagnostics())
        if attemptCount > 1 {
            diagnostics.failures = previous.failures
        }
        transition(.prepare)
        // One asset per attempt. Let AVFoundation resolve HTTP and load only its default keys.
        let item = AVPlayerItem(asset: AVURLAsset(url: source.urls[candidateIndex]))
        player.replaceCurrentItem(with: item)
        itemObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] observed, _ in
            Task { @MainActor [weak self] in
                guard let self, !self.stopped, self.player.currentItem === observed else { return }
                switch observed.status {
                case .readyToPlay:
                    self.diagnostics.native?.itemStatus = "Ready to play"
                    self.diagnostics.native?.itemReadySeconds = ProcessInfo.processInfo.systemUptime - self.startedAt
                    self.refreshNativeLogs(for: observed)
                    self.prepareTracksAndResume(observed)
                case .failed: self.fail(observed, reason: "The stream could not be opened")
                case .unknown: break
                @unknown default: break
                }
            }
        }
        let center = NotificationCenter.default
        for name in [Notification.Name.AVPlayerItemNewAccessLogEntry, .AVPlayerItemNewErrorLogEntry] {
            observers.append(center.addObserver(forName: name, object: item, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.player.currentItem === item, !self.stopped else { return }
                    self.refreshNativeLogs(for: item)
                }
            })
        }
        observers.append(center.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main) { [weak self] note in
            let error = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? NSError
            Task { @MainActor [weak self] in
                guard let self, self.player.currentItem === item, !self.stopped else { return }
                self.fail(item, reason: "Playback ended unexpectedly", error: error)
            }
        })
        observers.append(center.addObserver(forName: .AVPlayerItemPlaybackStalled, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.player.currentItem === item, !self.stopped, !self.requestedPause else { return }
                if self.shouldReportBuffering {
                    self.transition(.buffering)
                    self.diagnostics.reason = "Waiting for stream data"
                }
            }
        })
        observers.append(center.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.player.currentItem === item, !self.stopped else { return }
                self.watchdog?.cancel()
                self.inspectVideo(item, advance: 0)
                if self.hasAdvanced, self.videoMonitor.layout != .audioOnly,
                   !self.diagnostics.video.readiness.canPlay {
                    self.failVideo(item)
                    return
                }
                // A live channel has no natural end. The provider closed or restarted it.
                if self.isLive {
                    self.fail(item, reason: "Live stream ended")
                    return
                }
                self.recordCurrentProgress()
                self.transition(.finish)
            }
        })
        startWatchdog(for: item)
        player.play()
    }

    private func prepareTracksAndResume(_ item: AVPlayerItem) {
        selectionTask?.cancel()
        selectionTask = Task { [weak self] in
            guard let self else { return }
            await self.refreshMediaSelection(for: item)
        }
        guard resumeEnabled, let progressID, let saved = progressStore?.record(for: progressID),
              saved.position > 5, item.duration.seconds.isFinite,
              item.duration.seconds > saved.position + 20 else { return }
        let position = CMTime(seconds: saved.position, preferredTimescale: 600)
        player.seek(to: position, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.player.currentItem === item, !self.stopped, !self.requestedPause else { return }
                self.player.play()
            }
        }
    }

    private func observePlayer() {
        if playerObservation == nil {
            playerObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] _, _ in
                Task { @MainActor [weak self] in
                    guard let self, !self.stopped, !self.suspended, let item = self.player.currentItem else { return }
                    let status = self.player.timeControlStatus
                    if status != .paused, self.systemPaused {
                        self.systemPaused = false
                        self.waitingSince = ProcessInfo.processInfo.systemUptime
                        self.startWatchdog(for: item)
                    }
                    switch status {
                    case .playing:
                        self.diagnostics.native?.waitingReason = nil
                    case .waitingToPlayAtSpecifiedRate:
                        if !self.requestedPause {
                            switch self.player.reasonForWaitingToPlay {
                            case .toMinimizeStalls: self.diagnostics.native?.waitingReason = "Buffering to minimize stalls"
                            case .evaluatingBufferingRate: self.diagnostics.native?.waitingReason = "Evaluating buffering rate"
                            case .noItemToPlay: self.diagnostics.native?.waitingReason = "No player item"
                            default: self.diagnostics.native?.waitingReason = "Waiting for media"
                            }
                            if self.shouldReportBuffering { self.transition(.buffering) }
                        }
                    case .paused:
                        if self.requestedPause { self.transition(.pause) }
                        else if self.hasAdvanced, item.status == .readyToPlay, !self.state.isTerminal, !self.hasReachedEnd(item) {
                            // An interruption paused the player. Wait for the system or the viewer to resume.
                            self.systemPaused = true
                            self.watchdog?.cancel()
                            self.transition(.pause)
                        }
                    @unknown default: break
                    }
                }
            }
        }
        if timeObserver == nil {
            timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.observeProgress(self.player.currentTime().seconds)
                }
            }
        }
    }

    private func hasReachedEnd(_ item: AVPlayerItem) -> Bool {
        let duration = item.duration.seconds
        return duration.isFinite && item.currentTime().seconds >= duration - 0.5
    }

    private func observeProgress(_ position: Double) {
        // AVPlayer reports one last position as it pauses. That is not a sign of playback.
        guard !stopped, !suspended, !systemPaused, let item = player.currentItem,
              position.isFinite, !requestedPause else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let advance = clock.advance(to: position, at: now)
        if advance > 0.05 {
            waitingSince = now
            if !hasAdvanced { diagnostics.native?.firstAdvanceSeconds = now - startedAt }
            hasAdvanced = true
            inspectVideo(item, advance: advance)
            let decoderIsSilent = isLive && videoMonitor.nativeDecoderTimedOut
                && diagnostics.native?.decoderIsSilent == true
            if decoderIsSilent || videoMonitor.nativeOutputTimedOut {
                failVideo(item)
                return
            }
            guard diagnostics.video.readiness.canPlay else {
                if state == .playing {
                    transition(.buffering)
                    diagnostics.reason = diagnostics.video.readiness.rawValue
                }
                return
            }
            hasPlayed = true
            if state != .playing { transition(.playing) }
            let reason = diagnostics.video.readiness.rawValue
            if diagnostics.reason != reason { diagnostics.reason = reason }
            if diagnostics.startupSeconds == nil {
                diagnostics.startupSeconds = now - startedAt
                recordCurrentProgress()
            }
            if Date().timeIntervalSince(lastSavedAt) >= 15 {
                recordCurrentProgress()
                lastSavedAt = Date()
            }
        }
    }

    private func inspectVideo(_ item: AVPlayerItem, advance: TimeInterval) {
        var info = diagnostics.video
        let itemTracks = item.tracks
        let videoTracks = itemTracks.filter { $0.assetTrack?.mediaType == .video }
        let enabledVideo = videoTracks.filter(\.isEnabled)
        let videoTrack = (enabledVideo.first ?? videoTracks.first)?.assetTrack
        let audioTracks = itemTracks.filter { $0.assetTrack?.mediaType == .audio }
        let audioTrack = (audioTracks.first(where: \.isEnabled) ?? audioTracks.first)?.assetTrack
        if !itemTracks.isEmpty {
            if diagnostics.native?.videoTracks != videoTracks.count {
                diagnostics.native?.videoTracks = videoTracks.count
            }
            if diagnostics.native?.enabledVideoTracks != enabledVideo.count {
                diagnostics.native?.enabledVideoTracks = enabledVideo.count
            }
        }
        let size = item.presentationSize
        let hasDimensions = size.width > 0 && size.height > 0
        var layerReady = videoLayer?.player === player && videoLayer?.isReadyForDisplay == true
        #if os(iOS)
        // With AirPlay the picture is on another screen.
        if player.isExternalPlaybackActive { layerReady = true }
        #endif
        info.outputAvailable = layerReady
        let layout: PlaybackTrackLayout = hasDimensions || videoTrack != nil || layerReady ? .video :
            (audioTrack != nil && itemTracks.allSatisfy { $0.assetTrack != nil } ? .audioOnly : .unknown)
        if hasDimensions { info.resolution = "\(Int(size.width)) × \(Int(size.height))" }
        if !layerReady, var native = diagnostics.native {
            // These separate a decoder that sends no frames from a layer that cannot show them.
            native.layerAttached = videoLayer?.player === player
            native.layerOnScreen = (videoLayer?.delegate as? UIView).map { $0.window != nil && !$0.bounds.isEmpty }
            native.framesPerSecond = enabledVideo.first.map { $0.currentVideoFrameRate.isFinite ? Int($0.currentVideoFrameRate.rounded()) : 0 }
            if diagnostics.native != native { diagnostics.native = native }
        }
        if layerReady, diagnostics.native?.layerReadySeconds == nil {
            diagnostics.native?.layerReadySeconds = ProcessInfo.processInfo.systemUptime - startedAt
        }
        // The optional tap answers a different question than AVPlayerLayer readiness.
        if !layerReady, info.pixelFormat == nil, videoLayer != nil,
           probeDeadline == nil, videoMonitor.shouldProbeDecoder {
            // Keep looking until the attempt ends, so a late first picture is not missed.
            beginVideoProbe(for: item, seconds: 30)
            probeIsAutomatic = true
        } else if layerReady, probeIsAutomatic {
            probeIsAutomatic = false
            removeDecoderProbe(from: item)
        }
        if let probe = decoderProbe {
            let time = item.currentTime()
            if probe.hasNewPixelBuffer(forItemTime: time),
               let frame = probe.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil) {
                info.pixelFormat = PlaybackVideoDiagnostics.fourCC(CVPixelBufferGetPixelFormatType(frame)) ?? "Decoded frame"
                diagnostics.native?.frameProbe = "Picture decoded"
                removeDecoderProbe(from: item)
            } else if let probeDeadline, ProcessInfo.processInfo.systemUptime >= probeDeadline {
                removeDecoderProbe(from: item)
            }
        }
        info.readiness = videoMonitor.observe(advance: advance, layout: layout, presenting: layerReady)
        if info.readiness == .ready, info.pixelFormat == nil { info.readiness = .nativeLayerReady }
        info.layout = videoMonitor.layout
        if diagnostics.video != info { diagnostics.video = info }
        refreshVideoTrackDetails(item, video: videoTrack, audio: audioTrack)
    }

    private func refreshVideoTrackDetails(_ item: AVPlayerItem, video: AVAssetTrack?, audio: AVAssetTrack?) {
        guard video !== sampledVideoTrack || audio !== sampledAudioTrack else { return }
        sampledVideoTrack = video
        sampledAudioTrack = audio
        trackDetailsTask?.cancel()
        trackDetailsTask = Task { [weak self] in
            let videoFormat = try? await video?.load(.formatDescriptions).first
            let audioFormat = try? await audio?.load(.formatDescriptions).first
            let fps = try? await video?.load(.nominalFrameRate)
            guard let self, !Task.isCancelled, self.player.currentItem === item else { return }
            var details = self.diagnostics.video
            if let videoFormat { details.applyVideoDescription(videoFormat) }
            if let audioFormat {
                details.audioCodec = PlaybackVideoDiagnostics.fourCC(CMFormatDescriptionGetMediaSubType(audioFormat))
                details.audioChannels = CMAudioFormatDescriptionGetStreamBasicDescription(audioFormat)
                    .map { Int($0.pointee.mChannelsPerFrame) }
            }
            if let fps, fps.isFinite, fps > 0 { details.frameRate = Double(fps) }
            self.diagnostics.video = details
        }
    }

    private func failVideo(_ item: AVPlayerItem) {
        failedWithSilentDecoder = diagnostics.video.pixelFormat == nil && diagnostics.native?.decoderIsSilent == true
        let decoded: Bool? = diagnostics.video.pixelFormat != nil ? true : (failedWithSilentDecoder ? false : nil)
        let failure = videoMonitor.failure(decoded: decoded)
        diagnostics.video.readiness = failure
        fail(item, reason: failure.rawValue, reconnect: false)
    }

    private func beginVideoProbe(for item: AVPlayerItem, seconds: TimeInterval = 4) {
        guard decoderProbe == nil else { return }
        let probe = AVPlayerItemVideoOutput(pixelBufferAttributes: nil)
        probe.suppressesPlayerRendering = false
        item.add(probe)
        decoderProbe = probe
        diagnostics.native?.frameProbe = "No picture decoded"
        probeDeadline = ProcessInfo.processInfo.systemUptime + seconds
    }

    private func removeDecoderProbe(from item: AVPlayerItem?) {
        if let decoderProbe { item?.remove(decoderProbe) }
        decoderProbe = nil
    }

    private var shouldReportBuffering: Bool {
        PlaybackBufferingPolicy.shouldReport(hasAdvanced: hasAdvanced,
            secondsSinceAdvance: ProcessInfo.processInfo.systemUptime - waitingSince)
    }

    private func startWatchdog(for item: AVPlayerItem) {
        watchdog?.cancel()
        watchdog = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 1_000_000_000) } catch { return }
                guard let self, self.player.currentItem === item, !self.stopped, !self.suspended,
                      !self.requestedPause, !self.systemPaused else { return }
                let now = ProcessInfo.processInfo.systemUptime
                if let deadline = self.probeDeadline, now >= deadline { self.removeDecoderProbe(from: item) }
                if let reason = AVPlaybackTimeout.reason(started: self.hasAdvanced || self.hasPlayed,
                                                         secondsWithoutProgress: now - self.waitingSince) {
                    self.fail(item, reason: reason)
                    return
                }
            }
        }
    }

    private func refreshNativeLogs(for item: AVPlayerItem) {
        var data = diagnostics.native ?? AVPlaybackDiagnostics()
        let events = item.errorLog()?.events.suffix(5) ?? []
        data.errorLog = events.map { PlaybackErrorCode(domain: $0.errorDomain, code: $0.errorStatusCode) }
        if let status = events.last(where: { (100...599).contains($0.errorStatusCode) })?.errorStatusCode,
           diagnostics.httpStatus != status {
            diagnostics.httpStatus = status
        }
        if let access = item.accessLog()?.events.last {
            data.accessStartup = access.startupTime.isFinite && access.startupTime >= 0 ? access.startupTime : nil
            data.observedBitrate = access.observedBitrate.isFinite && access.observedBitrate > 0 ? access.observedBitrate : nil
            data.indicatedBitrate = access.indicatedBitrate.isFinite && access.indicatedBitrate > 0 ? access.indicatedBitrate : nil
            data.transferSeconds = access.transferDuration.isFinite && access.transferDuration >= 0 ? access.transferDuration : nil
            data.mediaRequests = access.numberOfMediaRequests >= 0 ? access.numberOfMediaRequests : nil
            data.stalls = access.numberOfStalls >= 0 ? access.numberOfStalls : nil
            if access.numberOfDroppedVideoFrames >= 0, diagnostics.video.dropped != access.numberOfDroppedVideoFrames {
                diagnostics.video.dropped = access.numberOfDroppedVideoFrames
            }
        }
        if diagnostics.native != data { diagnostics.native = data }
    }

    private func fail(_ item: AVPlayerItem, reason: String, error: NSError? = nil, reconnect: Bool = true) {
        guard player.currentItem === item, retryTask == nil, !stopped, !suspended else { return }
        watchdog?.cancel()
        refreshNativeLogs(for: item)
        diagnostics.native?.errors = PlaybackErrorCode.underlyingChain(error ?? item.error as NSError?)
        if item.status == .failed { diagnostics.native?.itemStatus = "Failed" }
        diagnostics.reason = reason
        diagnostics.recordFailure(engine: "AVPlayer", reason: reason)
        removeItemObservers()
        player.pause()
        player.replaceCurrentItem(with: nil)
        let now = ProcessInfo.processInfo.systemUptime
        // Films need a saved position. Without one a reload would start again from the beginning.
        if reconnect, isLive || resumeEnabled,
           PlaybackReconnectPolicy.allows(hasPlayed: hasPlayed, secondsSinceLastReconnect: lastReconnectAt.map { now - $0 }) {
            lastReconnectAt = now
            transition(.buffering)
            diagnostics.reason = "Reconnecting"
            retryTask = Task { [weak self] in
                do { try await Task.sleep(nanoseconds: PlaybackReconnectPolicy.delayNanoseconds) } catch { return }
                guard let self, !self.stopped, !Task.isCancelled else { return }
                self.retryTask = nil
                self.installCandidate()
            }
            return
        }
        hasPlayed = false
        // Another HLS address of the same live channel has the same encoding. Use VLC at once.
        let skipsCandidates = isLive && failedWithSilentDecoder && !allowRawOnly
        if !skipsCandidates, candidatePosition + 1 < candidateOrder.count {
            candidatePosition += 1
            installCandidate()
            return
        }
        guard automaticallyRetry else {
            transition(.failure("AVPlayer could not open the stream."))
            return
        }
        guard let delay = PlaybackRetryPolicy.delayNanoseconds(forAttempt: retryCount) else {
            transition(.failure("Playback could not start. Open Diagnostics for details."))
            return
        }
        retryCount += 1
        transition(.buffering)
        retryTask = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: delay) } catch { return }
            guard let self, !self.stopped else { return }
            self.retryTask = nil
            self.candidatePosition = 0
            self.installCandidate()
        }
    }

    private func transition(_ event: PlaybackEvent) {
        let next = PlaybackStateMachine.transition(from: state, on: event)
        if state != next { state = next }
        diagnostics.state = next
        if case .buffering = next { diagnostics.buffering = true } else { diagnostics.buffering = false }
    }

    private func cancelPendingWork() {
        retryTask?.cancel()
        retryTask = nil
        watchdog?.cancel()
        watchdog = nil
        selectionTask?.cancel()
        selectionTask = nil
    }

    private func removeItemObservers() {
        removeDecoderProbe(from: player.currentItem)
        selectionTask?.cancel()
        selectionTask = nil
        trackDetailsTask?.cancel()
        trackDetailsTask = nil
        sampledVideoTrack = nil
        sampledAudioTrack = nil
        itemObservation?.invalidate()
        itemObservation = nil
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers.removeAll()
    }

    func selectAudioTrack(at index: Int?) {
        guard let audioGroup, let item = player.currentItem else { return }
        let option = index.flatMap { audioOptions.indices.contains($0) ? audioOptions[$0] : nil }
        if let option { item.select(option, in: audioGroup) }
        else { item.selectMediaOptionAutomatically(in: audioGroup) }
        preferencesStore?.save(audioTrackIdentifier: option.map(Self.trackIdentifier))
    }

    func selectSubtitleTrack(at index: Int?) {
        guard let subtitleGroup else { return }
        let option = index.flatMap { subtitleOptions.indices.contains($0) ? subtitleOptions[$0] : nil }
        player.currentItem?.select(option, in: subtitleGroup)
        preferencesStore?.saveSubtitle(trackIdentifier: option.map(Self.trackIdentifier))
    }

    private func refreshMediaSelection(for item: AVPlayerItem) async {
        let audioGroup = try? await item.asset.loadMediaSelectionGroup(for: .audible)
        let subtitleGroup = try? await item.asset.loadMediaSelectionGroup(for: .legible)
        guard !Task.isCancelled, player.currentItem === item, !stopped else { return }
        self.audioGroup = audioGroup
        self.subtitleGroup = subtitleGroup
        audioOptions = audioGroup?.options ?? []
        subtitleOptions = subtitleGroup?.options ?? []
        audioTracks = audioOptions.map(\.displayName)
        subtitleTracks = subtitleOptions.map(\.displayName)
        let preferences = preferencesStore?.load() ?? .defaults
        if let identifier = preferences.audioTrackIdentifier, let audioGroup,
           let option = audioOptions.first(where: { Self.trackIdentifier($0) == identifier }) {
            item.select(option, in: audioGroup)
        }
        if preferences.subtitlesDisabled, let subtitleGroup {
            item.select(nil, in: subtitleGroup)
        } else if let identifier = preferences.subtitleTrackIdentifier,
                  let option = subtitleOptions.first(where: { Self.trackIdentifier($0) == identifier }),
                  let subtitleGroup {
            item.select(option, in: subtitleGroup)
        }
    }

    private static func trackIdentifier(_ option: AVMediaSelectionOption) -> String {
        "\(option.locale?.identifier ?? "und")|\(option.displayName)"
    }

    private func recordCurrentProgress() {
        guard diagnostics.startupSeconds != nil, let progressStore, let progressID else { return }
        let position = player.currentTime().seconds
        let duration = player.currentItem?.duration.seconds ?? 0
        if resumeEnabled {
            guard duration.isFinite, duration > 0, position.isFinite else { return }
            let savedPosition = duration - position <= 20 ? duration : position
            progressStore.save(mediaID: progressID, parentID: progressParentID, title: progressTitle,
                               kind: progressKind, position: savedPosition, duration: duration)
        } else {
            progressStore.save(mediaID: progressID, parentID: progressParentID, title: progressTitle,
                               kind: progressKind, position: 0, duration: 0)
        }
    }
}
