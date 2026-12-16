import AVFoundation
import Combine
import Foundation

enum PlaybackState: Equatable {
    case idle
    case preparing
    case playing
    case buffering
    case paused
    case finished
    case failed(String)
}

enum PlaybackEvent {
    case prepare
    case playing
    case buffering
    case pause
    case finish
    case failure(String)
    case retry
    case stop
}

struct PlaybackQueueItem {
    let id: String
    let title: String
    let url: URL
    let progressID: String
    let parentID: String?
    let kind: String
    let resumeEnabled: Bool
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

    let player = AVPlayer()
    private var streamURL: URL
    private let progressStore: PlaybackProgressStore?
    private let preferencesStore: PlaybackPreferencesStore?
    private var progressID: String?
    private var progressParentID: String?
    private var progressTitle: String
    private var progressKind: String
    private var resumeEnabled: Bool
    private let maximumAutomaticRetries = 3
    private var automaticRetryCount = 0
    private var retryTask: Task<Void, Never>?
    private var itemStatusObservation: NSKeyValueObservation?
    private var playerStatusObservation: NSKeyValueObservation?
    private var stalledObserver: NSObjectProtocol?
    private var finishedObserver: NSObjectProtocol?
    private var progressTimeObserver: Any?
    private var hasStartedCurrentItem = false

    init(
        streamURL: URL,
        progressStore: PlaybackProgressStore? = nil,
        progressID: String? = nil,
        progressParentID: String? = nil,
        progressTitle: String = "",
        progressKind: String = "live",
        resumeEnabled: Bool = false
    ) {
        self.streamURL = streamURL
        self.progressStore = progressStore
        preferencesStore = progressStore.map { PlaybackPreferencesStore(accountScope: $0.accountScope) }
        self.progressID = progressID
        self.progressParentID = progressParentID
        self.progressTitle = progressTitle
        self.progressKind = progressKind
        self.resumeEnabled = resumeEnabled
        player.automaticallyWaitsToMinimizeStalling = true
        observePlayerStatus()
        observeProgress()
        installItem()
    }

    func play() {
        player.play()
    }

    func pause() {
        player.pause()
        transition(.pause)
    }

    func retry() {
        retryTask?.cancel()
        retryTask = nil
        automaticRetryCount = 0
        installItem()
    }

    func load(_ item: PlaybackQueueItem) {
        recordCurrentProgress()
        retryTask?.cancel()
        retryTask = nil
        automaticRetryCount = 0
        streamURL = item.url
        progressID = item.progressID
        progressParentID = item.parentID
        progressTitle = item.title
        progressKind = item.kind
        resumeEnabled = item.resumeEnabled
        installItem()
    }

    func stop() {
        retryTask?.cancel()
        retryTask = nil
        removeItemObservers()
        recordCurrentProgress()
        if let accountScope = progressStore?.accountScope {
            NotificationCenter.default.post(name: .streamOnePlaybackHistoryUpdated, object: accountScope)
        }
        player.pause()
        player.replaceCurrentItem(with: nil)
        if let progressTimeObserver {
            player.removeTimeObserver(progressTimeObserver)
            self.progressTimeObserver = nil
        }
        transition(.stop)
    }

    private func installItem() {
        removeItemObservers()
        hasStartedCurrentItem = false
        transition(.prepare)
        let item = AVPlayerItem(url: streamURL)
        audioGroup = nil
        subtitleGroup = nil
        audioOptions = []
        subtitleOptions = []
        audioTracks = []
        subtitleTracks = []
        player.replaceCurrentItem(with: item)
        itemStatusObservation = item.observe(\.status, options: [.new, .initial]) { [weak self] observedItem, _ in
            switch observedItem.status {
            case .readyToPlay:
                Task { @MainActor [weak self] in self?.beginPlaybackIfReady(observedItem) }
            case .failed:
                Task { @MainActor [weak self] in self?.scheduleRetryOrFail() }
            case .unknown:
                break
            @unknown default:
                break
            }
        }
        stalledObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemPlaybackStalled,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.scheduleRetryOrFail() }
        }
        finishedObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.player.currentItem === item else { return }
                self.recordCurrentProgress()
                self.transition(.finish)
            }
        }
    }

    private func beginPlaybackIfReady(_ item: AVPlayerItem) {
        guard player.currentItem === item, !hasStartedCurrentItem else { return }
        hasStartedCurrentItem = true
        Task { [weak self] in
            await self?.refreshMediaSelection(for: item)
        }
        if resumeEnabled,
           let progressID,
           let saved = progressStore?.record(for: progressID),
           saved.position > 5,
           item.duration.seconds.isFinite,
           item.duration.seconds > saved.position + 20 {
            let position = CMTime(seconds: saved.position, preferredTimescale: 600)
            player.seek(to: position, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
                Task { @MainActor [weak self] in self?.player.play() }
            }
        } else {
            player.play()
        }
    }

    @Published private(set) var audioTracks: [String] = []
    @Published private(set) var subtitleTracks: [String] = []
    private var audioGroup: AVMediaSelectionGroup?
    private var subtitleGroup: AVMediaSelectionGroup?
    private var audioOptions: [AVMediaSelectionOption] = []
    private var subtitleOptions: [AVMediaSelectionOption] = []

    func selectAudioTrack(at index: Int?) {
        guard let audioGroup else { return }
        let option = index.flatMap { audioOptions.indices.contains($0) ? audioOptions[$0] : nil }
        player.currentItem?.select(option, in: audioGroup)
        preferencesStore?.save(audioTrackIdentifier: option.map(Self.trackIdentifier))
    }

    func selectSubtitleTrack(at index: Int?) {
        guard let subtitleGroup else { return }
        let option = index.flatMap { subtitleOptions.indices.contains($0) ? subtitleOptions[$0] : nil }
        player.currentItem?.select(option, in: subtitleGroup)
        preferencesStore?.saveSubtitle(trackIdentifier: option.map(Self.trackIdentifier))
    }

    private func refreshMediaSelection(for item: AVPlayerItem) async {
        do {
            let audioGroup = try await item.asset.loadMediaSelectionGroup(for: .audible)
            let subtitleGroup = try await item.asset.loadMediaSelectionGroup(for: .legible)
            guard player.currentItem === item else { return }
            self.audioGroup = audioGroup
            self.subtitleGroup = subtitleGroup
            audioOptions = audioGroup?.options ?? []
            subtitleOptions = subtitleGroup?.options ?? []
        } catch {
            guard player.currentItem === item else { return }
            audioGroup = nil
            subtitleGroup = nil
            audioOptions = []
            subtitleOptions = []
        }
        audioTracks = audioOptions.map(\.displayName)
        subtitleTracks = subtitleOptions.map(\.displayName)
        let preferences = preferencesStore?.load() ?? .defaults
        if let identifier = preferences.audioTrackIdentifier,
           let audioGroup,
           let option = audioOptions.first(where: { Self.trackIdentifier($0) == identifier }) {
            player.currentItem?.select(option, in: audioGroup)
        }
        if preferences.subtitlesDisabled, let subtitleGroup {
            player.currentItem?.select(nil, in: subtitleGroup)
        } else if let identifier = preferences.subtitleTrackIdentifier,
                  let option = subtitleOptions.first(where: { Self.trackIdentifier($0) == identifier }),
                  let subtitleGroup {
            player.currentItem?.select(option, in: subtitleGroup)
        }
    }

    private static func trackIdentifier(_ option: AVMediaSelectionOption) -> String {
        "\(option.locale?.identifier ?? "und")|\(option.displayName)"
    }

    private func observePlayerStatus() {
        playerStatusObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch player.timeControlStatus {
                case .playing:
                    self.automaticRetryCount = 0
                    self.transition(.playing)
                    self.recordCurrentProgress()
                case .waitingToPlayAtSpecifiedRate:
                    self.transition(.buffering)
                case .paused:
                    if case .failed = self.state { return }
                    if case .finished = self.state { return }
                    if player.currentItem != nil { self.transition(.pause) }
                @unknown default:
                    self.transition(.buffering)
                }
            }
        }
    }

    private func scheduleRetryOrFail() {
        guard retryTask == nil else { return }
        guard automaticRetryCount < maximumAutomaticRetries,
              let delay = PlaybackRetryPolicy.delayNanoseconds(forAttempt: automaticRetryCount) else {
            transition(.failure("This channel could not be played. Check the provider stream and try again."))
            return
        }
        automaticRetryCount += 1
        transition(.buffering)
        retryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delay)
            guard let self, !Task.isCancelled else { return }
            self.retryTask = nil
            self.installItem()
        }
    }

    private func transition(_ event: PlaybackEvent) {
        state = PlaybackStateMachine.transition(from: state, on: event)
    }

    private func observeProgress() {
        progressTimeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 15, preferredTimescale: 600),
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.recordCurrentProgress() }
        }
    }

    private func recordCurrentProgress() {
        guard let progressStore, let progressID else { return }
        let position = player.currentTime().seconds
        let duration = player.currentItem?.duration.seconds ?? 0
        if resumeEnabled {
            guard duration.isFinite, duration > 0, position.isFinite else { return }
            if duration - position <= 20 {
                // Keep completed items in local history; the library separates them
                // from Continue Watching by their remaining time.
                progressStore.save(mediaID: progressID, parentID: progressParentID, title: progressTitle, kind: progressKind, position: duration, duration: duration)
            } else {
                progressStore.save(mediaID: progressID, parentID: progressParentID, title: progressTitle, kind: progressKind, position: position, duration: duration)
            }
        } else {
            // Live channels are stored as recently watched, without a resume offset.
            progressStore.save(mediaID: progressID, parentID: progressParentID, title: progressTitle, kind: progressKind, position: 0, duration: 0)
        }
    }

    private func removeItemObservers() {
        itemStatusObservation?.invalidate()
        itemStatusObservation = nil
        if let stalledObserver { NotificationCenter.default.removeObserver(stalledObserver) }
        stalledObserver = nil
        if let finishedObserver { NotificationCenter.default.removeObserver(finishedObserver) }
        finishedObserver = nil
    }
}
