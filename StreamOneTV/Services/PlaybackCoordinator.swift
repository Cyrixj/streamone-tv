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
    private var source: PlaybackSource
    private let progressStore: PlaybackProgressStore?
    private var progressID: String?
    private var parentID: String?
    private var title: String
    private var kind: String
    private var resumeEnabled: Bool

    init(source: PlaybackSource, progressStore: PlaybackProgressStore?, progressID: String?,
         parentID: String?, title: String, kind: String, resumeEnabled: Bool,
         initialMode: PlaybackEngineMode? = nil) {
        self.source = source
        self.progressStore = progressStore
        self.progressID = progressID
        self.parentID = parentID
        self.title = title
        self.kind = kind
        self.resumeEnabled = resumeEnabled
        mode = initialMode ?? PlaybackEngineMode(rawValue: UserDefaults.standard.string(forKey: ConnectionPreferences.playbackModeKey) ?? "") ?? .automatic
        if mode == .vlc { startVLC() } else { startAV() }
    }

    var state: PlaybackState { vlc?.state ?? av?.state ?? .idle }
    var diagnostics: PlaybackDiagnostics { vlc?.diagnostics ?? av?.diagnostics ?? PlaybackDiagnostics() }
    var audioTracks: [String] { vlc?.audioTracks ?? av?.audioTracks ?? [] }
    var subtitleTracks: [String] { vlc?.subtitleTracks ?? av?.subtitleTracks ?? [] }
    var engineName: String { vlc == nil ? "AVPlayer" : "VLC" }
    var formats: [PlaybackFormat] { source.formats }
    var canSeek: Bool {
        if let vlc { return vlc.isSeekable }
        return !(av?.player.currentItem?.seekableTimeRanges.isEmpty ?? true)
    }

    func togglePlayback() {
        if let vlc { vlc.togglePause() }
        else if let av {
            if av.state == .paused { av.play() } else { av.pause() }
        }
    }

    func setPlaying(_ playing: Bool) {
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
        if newMode == .vlc {
            if vlc == nil { startVLC() }
        } else if av == nil || vlc != nil || oldMode != newMode {
            startAV()
        }
    }

    func selectCandidate(_ index: Int) {
        if let vlc { vlc.selectCandidate(index) } else { av?.selectCandidate(index) }
    }

    func retry() {
        if let vlc { vlc.selectCandidate(0) } else { av?.retry() }
    }

    func selectAudioTrack(at index: Int?) {
        if let vlc { vlc.selectAudioTrack(at: index) } else { av?.selectAudioTrack(at: index) }
    }

    func selectSubtitleTrack(at index: Int?) {
        if let vlc { vlc.selectSubtitleTrack(at: index) } else { av?.selectSubtitleTrack(at: index) }
    }

    func load(_ item: PlaybackQueueItem) {
        clearEngines()
        source = item.source
        progressID = item.progressID
        parentID = item.parentID
        title = item.title
        kind = item.kind
        resumeEnabled = item.resumeEnabled
        if mode == .vlc { startVLC() } else { startAV() }
    }

    func stop() { clearEngines() }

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
            progressKind: kind, resumeEnabled: resumeEnabled, automaticallyRetry: false)
        av = engine
        engine.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &subscriptions)
        engine.$state.sink { [weak self, weak engine] state in
            guard case .failed = state else { return }
            Task { @MainActor [weak self, weak engine] in
                guard let self, let engine, self.av === engine, self.mode == .automatic else { return }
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
    }
}

@MainActor
final class VLCPlaybackEngine: ObservableObject {
    @Published private(set) var state: PlaybackState = .idle
    @Published private(set) var diagnostics = PlaybackDiagnostics()
    @Published private(set) var audioTracks: [String] = []
    @Published private(set) var subtitleTracks: [String] = []
    let videoView = UIView(frame: .zero)
    private let player: VLCMediaPlayer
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
    private var resumed = false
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
        player = VLCMediaPlayer(options: ["--quiet", "--no-video-title-show", "--avcodec-hw=any"])
        player.libraryInstance.loggers = nil
        videoView.backgroundColor = .black
        player.drawable = videoView
        selectCandidate(0)
    }

    var hasVideoOutput: Bool { player.hasVideoOut && player.videoSize.width > 0 }
    var playbackSeconds: Double {
        let time: VLCTime? = player.time
        return (time?.value?.doubleValue ?? 0) / 1_000
    }
    var isSeekable: Bool { player.isSeekable }

    func selectCandidate(_ index: Int) {
        guard source.urls.indices.contains(index) else { return }
        pollTask?.cancel()
        player.stop()
        stopped = false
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
        if state == .paused { player.play(); setState(.buffering, reason: "Resuming playback") }
        else { player.pause(); setState(.paused, reason: "Playback paused") }
    }

    func jump(seconds: Int32) {
        guard player.isSeekable else { return }
        if seconds > 0 { player.jumpForward(seconds) } else { player.jumpBackward(-seconds) }
    }

    func selectAudioTrack(at index: Int?) {
        let id = index.flatMap { audioIDs.indices.contains($0) ? audioIDs[$0] : nil } ?? -1
        player.currentAudioTrackIndex = id
        if let scope = progressStore?.accountScope {
            let name = index.flatMap { audioTracks.indices.contains($0) ? audioTracks[$0] : nil }
            PlaybackPreferencesStore(accountScope: scope).save(audioTrackIdentifier: name.map { "vlc|\($0)" })
        }
    }

    func selectSubtitleTrack(at index: Int?) {
        let id = index.flatMap { subtitleIDs.indices.contains($0) ? subtitleIDs[$0] : nil } ?? -1
        player.currentVideoSubTitleIndex = id
        if let scope = progressStore?.accountScope {
            let name = index.flatMap { subtitleTracks.indices.contains($0) ? subtitleTracks[$0] : nil }
            PlaybackPreferencesStore(accountScope: scope).saveSubtitle(trackIdentifier: name.map { "vlc|\($0)" })
        }
    }

    func stop() {
        stopped = true
        pollTask?.cancel()
        pollTask = nil
        saveProgress()
        player.stop()
        player.drawable = nil
        setState(.idle, reason: "Playback stopped")
        if let scope = progressStore?.accountScope {
            NotificationCenter.default.post(name: .streamOnePlaybackHistoryUpdated, object: scope)
        }
    }

    private func install() {
        let index = order[orderPosition]
        attempts += 1
        advanced = false
        resumed = false
        lastTime = 0
        lastAdvance = Date()
        audioTracks = []
        subtitleTracks = []
        diagnostics = PlaybackDiagnostics(format: source.formats[index], attempts: attempts,
                                          reason: "Connecting to stream")
        setState(.preparing, reason: "Connecting to stream")
        player.drawable = videoView
        player.media = VLCMedia(url: source.urls[index])
        player.play()
    }

    private func poll() {
        // VLCMediaPlayerState follows the libVLC state enumeration in TVVLCKit 3.7.2.
        let rawState = player.state.rawValue
        if rawState == 4 { fail(reason: "VLC could not open the stream"); return }
        if rawState == 3, advanced {
            saveProgress()
            setState(.finished, reason: "Playback finished")
            pollTask?.cancel()
            return
        }
        if state == .paused { return }
        let time = playbackSeconds
        if time > lastTime + 0.05 {
            lastAdvance = Date()
            if !advanced {
                advanced = true
                diagnostics.startupSeconds = Date().timeIntervalSince(startedAt)
                refreshTracks()
            }
            setState(.playing, reason: "Playback is advancing")
            if Date().timeIntervalSince(lastSavedAt) >= 15 {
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
        lastTime = time
        if advanced, !resumed {
            resumed = true
            if resumeEnabled, let progressID, let record = progressStore?.record(for: progressID),
               record.position > 5, player.isSeekable {
                player.time = VLCTime(number: NSNumber(value: Int32(min(record.position * 1_000, Double(Int32.max)))))
            }
        }
    }

    private func fail(reason: String) {
        player.stop()
        diagnostics.reason = reason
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
        guard advanced, let progressStore, let progressID else { return }
        let remainingTime: VLCTime? = player.remainingTime
        let remaining = abs(remainingTime?.value?.doubleValue ?? 0) / 1_000
        let position = resumeEnabled ? playbackSeconds : 0
        let duration = resumeEnabled && remaining > 0 ? position + remaining : 0
        progressStore.save(mediaID: progressID, parentID: parentID, title: title, kind: kind,
                           position: position, duration: duration)
    }
}
