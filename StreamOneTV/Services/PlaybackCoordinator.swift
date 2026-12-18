import Combine
import AVFoundation
import Foundation
import TVVLCKit
import UIKit

enum PlaybackEngineMode: String, CaseIterable, Identifiable {
    case automatic = "Automatic"
    case avPlayer = "AVPlayer"
    case vlc = "VLC"
    var id: String { rawValue }
}

@MainActor
final class PlaybackCoordinator: ObservableObject {
    @Published private(set) var mode: PlaybackEngineMode = .automatic
    @Published private(set) var av: AVPlayerPlaybackEngine?
    @Published private(set) var vlc: VLCPlaybackEngine?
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
    private var usingRememberedVLC = false
    private var skipsMemory = false
    private var silentDecoderCandidate: Int?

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
        if let vlc {
            if usingRememberedVLC, case .failed = vlc.state { return .preparing }
            return vlc.state
        }
        guard let av else { return .idle }
        if mode == .automatic, !source.urls.isEmpty, case .failed = av.state { return .preparing }
        return av.state
    }
    var diagnostics: PlaybackDiagnostics {
        var info = vlc?.diagnostics ?? av?.diagnostics ?? PlaybackDiagnostics()
        info.failures = Array((priorFailures + info.failures).suffix(12))
        return info
    }
    var audioTracks: [String] { vlc?.audioTracks ?? av?.audioTracks ?? [] }
    var subtitleTracks: [String] { vlc?.subtitleTracks ?? av?.subtitleTracks ?? [] }
    var engineName: String { vlc == nil ? "AVPlayer" : "VLC" }
    var formats: [PlaybackFormat] { source.formats }
    var canSeek: Bool {
        if let vlc { return vlc.isSeekable }
        return !(av?.player.currentItem?.seekableTimeRanges.isEmpty ?? true)
    }

    func togglePlayback() {
        // Pausing a failed or finished stream would hide its Retry and Play Again actions.
        if state.isTerminal { retry(); return }
        if let vlc { vlc.togglePause() }
        else if let av {
            if av.state == .paused { av.play() } else { av.pause() }
        }
    }

    func enterBackground() {
        av?.suspend()
        vlc?.suspend()
    }

    func returnToForeground() {
        av?.resumeFromSuspension()
        vlc?.resumeFromSuspension()
    }

    func setPlaying(_ playing: Bool) {
        if state.isTerminal {
            if playing { retry() }
            return
        }
        if playing, state == .paused { togglePlayback() }
        else if !playing, state != .paused { togglePlayback() }
    }

    func seek(seconds: Int32) {
        guard canSeek else { return }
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
        if newMode == .vlc {
            usingRememberedVLC = false
            if vlc == nil { startVLC() }
        } else if av == nil || vlc != nil || oldMode != newMode {
            startPreferredEngine()
        }
    }

    func selectCandidate(_ index: Int) {
        if let vlc { vlc.selectCandidate(index) } else { av?.selectCandidate(index) }
    }

    func retry() {
        resetAttemptHistory()
        if mode == .automatic, vlc != nil { startPreferredEngine() }
        else if let vlc { vlc.selectCandidate(0) }
        else { av?.retry() }
    }

    func selectAudioTrack(at index: Int?) {
        if let vlc { vlc.selectAudioTrack(at: index) } else { av?.selectAudioTrack(at: index) }
    }

    func selectSubtitleTrack(at index: Int?) {
        if let vlc { vlc.selectSubtitleTrack(at: index) } else { av?.selectSubtitleTrack(at: index) }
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
        skipsMemory = false
        silentDecoderCandidate = nil
    }

    private func startPreferredEngine() {
        PlaybackAudioSession.activate()
        usingRememberedVLC = false
        if mode == .vlc {
            startVLC()
        } else if mode == .automatic, !source.urls.isEmpty, source.nativeCandidateIndices.isEmpty {
            priorFailures = ["Automatic · Source URL suggests raw MPEG-TS or Matroska/WebM. Trying VLC first."]
            startVLC()
        } else if mode == .automatic, !skipsMemory, let channel = rememberedChannelID,
                  compatibility?.prefersVLC(channelID: channel) == true {
            priorFailures = ["Automatic · AVPlayer showed no picture on this channel before. Starting with VLC."]
            usingRememberedVLC = true
            startVLC()
        } else {
            startAV()
        }
    }

    private var rememberedChannelID: String? { kind == "live" ? progressID : nil }

    private func followVLC(_ state: PlaybackState, engine: VLCPlaybackEngine) {
        guard vlc === engine, mode == .automatic, let channel = rememberedChannelID else { return }
        if case .failed = state, usingRememberedVLC {
            // The remembered choice no longer works. Forget it and let AVPlayer try once.
            compatibility?.remove(channelID: channel)
            priorFailures += engine.diagnostics.failures
            skipsMemory = true
            startPreferredEngine()
        } else if state == .playing, engine.hasVideoOutput, silentDecoderCandidate == engine.candidateIndex {
            silentDecoderCandidate = nil
            compatibility?.recordVLCNeeded(channelID: channel)
        }
    }

    private func clearEngines() {
        subscriptions.removeAll()
        av?.stop()
        vlc?.stop()
        av = nil
        vlc = nil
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
            guard case .failed = state else { return }
            Task { @MainActor [weak self, weak engine] in
                guard let self, let engine, self.av === engine, self.mode == .automatic,
                      !self.source.urls.isEmpty else { return }
                self.priorFailures = engine.diagnostics.failures
                self.previousAVDiagnostics = engine.diagnostics
                self.silentDecoderCandidate = engine.failedWithSilentDecoder ? engine.candidateIndex : nil
                self.startVLC()
            }
        }.store(in: &subscriptions)
    }

    private func startVLC() {
        clearEngines()
        let engine = VLCPlaybackEngine(source: source, progressStore: progressStore,
            progressID: progressID, parentID: parentID, title: title, kind: kind, resumeEnabled: resumeEnabled)
        vlc = engine
        engine.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &subscriptions)
        engine.$state.sink { [weak self, weak engine] state in
            guard state == .playing || state.isTerminal else { return }
            Task { @MainActor [weak self, weak engine] in
                guard let engine else { return }
                self?.followVLC(state, engine: engine)
            }
        }.store(in: &subscriptions)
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
         parentID: String?, title: String, kind: String, resumeEnabled: Bool) {
        self.source = source
        self.progressStore = progressStore
        self.progressID = progressID
        self.parentID = parentID
        self.title = title
        self.kind = kind
        self.resumeEnabled = resumeEnabled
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

    func selectCandidate(_ index: Int) {
        guard source.urls.indices.contains(index) else { return }
        pollTask?.cancel()
        if player == nil {
            player = VLCMediaPlayer(options: ["--quiet", "--no-video-title-show", "--avcodec-hw=any", "--stats"])
            player.libraryInstance.loggers = nil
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
        // The pinned library joins its input worker when the native player is released.
        // Release it here even if SwiftUI still retains this engine's view.
        player = nil
        setState(.idle, reason: "Playback stopped")
        if let scope = progressStore?.accountScope {
            NotificationCenter.default.post(name: .streamOnePlaybackHistoryUpdated, object: scope)
        }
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
        player.media = VLCMedia(url: source.urls[index])
        player.play()
    }

    private func poll() {
        guard !suspended else { return }
        // VLCMediaPlayerState follows the libVLC state enumeration in TVVLCKit 3.7.2.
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
        } else if Date().timeIntervalSince(lastAdvance) > (advanced ? 15 : 25) {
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
        let readiness = videoMonitor.observe(advance: advance, layout: layout, presenting: presenting)
        info.layout = videoMonitor.layout
        if readiness != .waiting || info.readiness != .ready || videoMonitor.shouldProbeDecoder {
            info.readiness = readiness
        }
        if info.readiness == .ready { info.outputAvailable = true }
        if let codec = video?["codec"] as? NSNumber {
            info.videoCodec = PlaybackVideoDiagnostics.fourCC(codec.uint32Value, littleEndian: true)
        }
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
