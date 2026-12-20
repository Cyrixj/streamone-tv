import AVKit
import MediaPlayer
import MobileVLCKit
import SwiftUI
import UIKit

/// The one player of the app. It keeps running while the viewer browses, and only one stream is open at a time.
@MainActor
final class PhonePlayer: ObservableObject {
    @Published private(set) var engine: PlaybackCoordinator?
    @Published private(set) var item: PlaybackQueueItem?
    @Published private(set) var channel: LiveChannel?
    @Published private(set) var programmes = PlaybackProgrammes()
    /// The channels that the cards at both sides of the video lead to.
    @Published private(set) var previousChannel: LiveChannel?
    @Published private(set) var nextChannel: LiveChannel?
    @Published var fullscreen = false
    /// The window of iOS shows the picture while the viewer browses.
    @Published private(set) var inWindow = false
    @Published var errorMessage: String?
    @Published private(set) var picture = PhonePlayer.savedPicture
    let pictureInPicture = PhonePictureInPicture()
    let cast = PhoneCast()
    /// A short message over the app, such as after a film went to the Apple TV.
    @Published private(set) var notice: String?

    private let live: LiveTVViewModel
    private var programmeTask: Task<Void, Never>?
    private var switchTask: Task<Void, Never>?
    private var noticeTask: Task<Void, Never>?
    private let handoffKey: () async -> Data?
    private var queue: LiveTVViewModel.ChannelQueue?
    private var nextItem: ((PlaybackQueueItem) -> PlaybackQueueItem?)?
    private var commandTargets: [(MPRemoteCommand, Any)] = []
    private var observers: [NSObjectProtocol] = []

    init(live: LiveTVViewModel, handoffKey: @escaping () async -> Data? = { nil }) {
        self.live = live
        self.handoffKey = handoffKey
        live.reloadsDuringPlayback = true
        pictureInPicture.started = { [weak self] in
            // Opened with the button: go on in the app. Opened by iOS on the way to another app: come back to the player.
            if UIApplication.shared.applicationState == .active { self?.fullscreen = false }
        }
        pictureInPicture.$isActive.assign(to: &$inWindow)
        pictureInPicture.restore = { [weak self] in self?.fullscreen = true }
        pictureInPicture.closed = { [weak self] in
            // The cross on the small window ends playback. In the background the stream only rests.
            if UIApplication.shared.applicationState == .background { self?.engine?.enterBackground() } else { self?.stop() }
        }
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, !self.pictureInPicture.isActive else { return }
                    self.engine?.enterBackground()
                }
            },
            center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if self.fullscreen { self.pictureInPicture.stop() }
                    self.engine?.returnToForeground()
                }
            }
        ]
    }

    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    var isLive: Bool { channel != nil }

    private static let pictureKey = "StreamOneTV.phonePicture"
    private static var savedPicture: VideoPicture {
        VideoPicture(rawValue: UserDefaults.standard.string(forKey: pictureKey) ?? "") ?? .original
    }

    /// Zooming stays on for everything. A forced shape corrects one channel or film and ends with it.
    func choose(_ picture: VideoPicture) {
        self.picture = picture
        if picture == .original || picture == .fill { UserDefaults.standard.set(picture.rawValue, forKey: Self.pictureKey) }
    }

    func play(_ channel: LiveChannel) {
        if self.channel?.id == channel.id, let engine {
            if engine.state.isTerminal { engine.retry() }
            showFullscreen()
            return
        }
        guard let source = try? live.playbackSource(for: channel) else {
            errorMessage = "This provider did not include a playable stream for this channel."
            return
        }
        nextItem = nil
        picture = Self.savedPicture
        self.channel = channel
        queue = live.channelQueue(with: channel)
        findNeighbours()
        // A picture that the viewer made small stays small.
        start(Self.item(for: channel, source: source), fullscreen: engine == nil || fullscreen)
        followProgrammes(of: channel)
    }

    func showFullscreen() {
        pictureInPicture.stop()
        fullscreen = true
    }

    private static func item(for channel: LiveChannel, source: PlaybackSource) -> PlaybackQueueItem {
        PlaybackQueueItem(id: channel.id, title: channel.name, source: source, progressID: "live:\(channel.id)",
                          parentID: nil, kind: "live", resumeEnabled: false, artwork: channel.logoURL)
    }

    // MARK: Other devices

    func play(on chromecast: VLCRendererItem?) {
        pictureInPicture.detach()
        cast.play(on: chromecast, engine: engine)
    }

    /// Continues in StreamNit on the Apple TV, at the same place. This device stops, because a provider may allow only one connection.
    func play(on television: PhoneCast.Television) {
        guard let item, let engine else { return }
        let position = isLive ? nil : engine.position
        let request = HandoffRequest(kind: item.kind, mediaID: item.progressID ?? item.id, parentID: item.parentID, title: item.title,
                                     position: position?.seconds ?? 0, duration: position?.duration ?? 0)
        Task {
            guard await cast.send(request, to: television, key: await handoffKey()), self.item?.id == item.id else { return }
            stop()
            show("Playing on " + television.name)
        }
    }

    private func show(_ text: String) {
        notice = text
        noticeTask?.cancel()
        noticeTask = Task {
            do { try await Task.sleep(nanoseconds: 3_500_000_000) } catch { return }
            notice = nil
        }
    }

    /// Goes to the channel on one of the cards. The bar changes at once. The stream follows when the viewer stops
    /// tapping, so going past several channels opens only the last one.
    func switchChannel(forward: Bool) {
        guard let engine, let target = forward ? nextChannel : previousChannel else { return }
        guard let source = try? live.playbackSource(for: target) else {
            errorMessage = "This provider did not include a playable stream for this channel."
            return
        }
        let item = Self.item(for: target, source: source)
        channel = target
        self.item = item
        picture = Self.savedPicture
        live.showIfNext(target)
        findNeighbours()
        updateNowPlaying()
        followProgrammes(of: target, settle: true)
        switchTask?.cancel()
        switchTask = Task {
            do { try await Task.sleep(nanoseconds: 300_000_000) } catch { return }
            pictureInPicture.prepareForNextStream()
            engine.load(item)
        }
    }

    /// Also after the list of channels changed.
    func findNeighbours() {
        previousChannel = channel.flatMap { live.neighbour(of: $0, by: -1, in: queue) }
        nextChannel = channel.flatMap { live.neighbour(of: $0, by: 1, in: queue) }
    }

    func play(_ item: PlaybackQueueItem, next: ((PlaybackQueueItem) -> PlaybackQueueItem?)? = nil) {
        programmeTask?.cancel()
        programmes = PlaybackProgrammes()
        channel = nil
        findNeighbours()
        picture = Self.savedPicture
        nextItem = next
        start(item)
    }

    func playbackFinished() {
        guard let item, let next = nextItem?(item) else { return }
        start(next, fullscreen: fullscreen)
    }

    func stop() {
        guard let engine else { return }
        programmeTask?.cancel()
        switchTask?.cancel()
        pictureInPicture.detach()
        engine.stop()
        cast.play(on: nil, engine: nil)
        self.engine = nil
        item = nil
        channel = nil
        queue = nil
        findNeighbours()
        nextItem = nil
        programmes = PlaybackProgrammes()
        fullscreen = false
        removeRemoteCommands()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        UIApplication.shared.isIdleTimerDisabled = false
        PlaylistPlaybackGate.active = false
        live.endPlayback()
        NotificationCenter.default.post(name: .streamOnePlaylistPlaybackEnded, object: nil)
    }

    private func start(_ item: PlaybackQueueItem, fullscreen: Bool = true) {
        switchTask?.cancel()
        if fullscreen { pictureInPicture.detach() } else { pictureInPicture.prepareForNextStream() }
        self.item = item
        if let engine {
            engine.load(item)
        } else {
            PlaylistPlaybackGate.active = true
            live.beginPlayback()
            UIApplication.shared.isIdleTimerDisabled = true
            engine = PlaybackCoordinator(source: item.source, progressStore: PlaybackProgressStore(accountScope: live.accountScope),
                                         progressID: item.progressID, parentID: item.parentID, title: item.title, kind: item.kind,
                                         resumeEnabled: item.resumeEnabled)
            installRemoteCommands()
        }
        self.fullscreen = fullscreen
        updateNowPlaying()
    }

    private func followProgrammes(of channel: LiveChannel, settle: Bool = false) {
        programmeTask?.cancel()
        programmes = PlaybackProgrammes(loading: true)
        programmeTask = Task { [weak self] in
            while !Task.isCancelled {
                let loaded = await self?.live.programmes(for: channel, settle: settle) ?? []
                guard let self, !Task.isCancelled, self.channel?.id == channel.id else { return }
                self.programmes = PlaybackProgrammes(current: loaded.current(), next: loaded.next())
                let wait = loaded.current()?.endDate?.timeIntervalSinceNow ?? 900
                do { try await Task.sleep(nanoseconds: UInt64(min(max(wait + 1, 30), 1_800) * 1_000_000_000)) } catch { return }
            }
        }
    }

    // MARK: Control Center and headphones

    func updateNowPlaying() {
        guard let item else { return }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: isLive ? StreamNitStyle.displayName(item.title) : item.title,
            MPNowPlayingInfoPropertyIsLiveStream: NSNumber(value: isLive),
            MPNowPlayingInfoPropertyPlaybackRate: engine?.state == .playing ? 1.0 : 0.0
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
            let target = command.addTarget { [weak self] _ in
                Task { @MainActor in
                    if let playing { self?.engine?.setPlaying(playing) } else { self?.engine?.togglePlayback() }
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
}

/// The small window over other apps. The Metal player supports it, VLC does not.
@MainActor
final class PhonePictureInPicture: NSObject, ObservableObject, AVPictureInPictureControllerDelegate {
    @Published private(set) var isActive = false
    @Published private(set) var isAvailable = false
    var started: (() -> Void)?
    var restore: (() -> Void)?
    var closed: (() -> Void)?
    private var controller: AVPictureInPictureController?
    private var restored = false
    private var reopening = false
    private var reopenTask: Task<Void, Never>?

    /// Each stream has a window of its own. A window that was open for the last stream opens again for this one.
    func attach(_ new: AVPictureInPictureController?) {
        guard AVPictureInPictureController.isPictureInPictureSupported(), let new, controller !== new else { return }
        if isActive { leaveWindow(reopen: true) }
        controller = new
        new.delegate = self
        new.canStartPictureInPictureAutomaticallyFromInline = true
        isAvailable = true
        guard reopening else { return }
        reopenTask?.cancel()
        reopenTask = Task {
            // The last window needs a moment to close, and the new stream needs a picture.
            for _ in 0..<40 {
                do { try await Task.sleep(nanoseconds: 100_000_000) } catch { return }
                if new.isPictureInPicturePossible { break }
            }
            reopening = false
            new.startPictureInPicture()
        }
    }

    /// The stream is about to change. Its window would stay black.
    func prepareForNextStream() {
        if isActive { leaveWindow(reopen: true) }
        controller?.delegate = nil
        controller = nil
        isAvailable = false
    }

    func detach() {
        reopenTask?.cancel()
        reopening = false
        if isActive { leaveWindow(reopen: false) }
        controller?.delegate = nil
        controller = nil
        isAvailable = false
    }

    func start() { controller?.startPictureInPicture() }

    /// Back to the picture in the app.
    func stop() {
        reopenTask?.cancel()
        reopening = false
        guard isActive else { return }
        restored = true
        controller?.stopPictureInPicture()
    }

    private func leaveWindow(reopen: Bool) {
        // Without a delegate it closes silently.
        controller?.delegate = nil
        controller?.stopPictureInPicture()
        isActive = false
        reopening = reopen
    }

    nonisolated func pictureInPictureControllerWillStartPictureInPicture(_ controller: AVPictureInPictureController) {
        MainActor.assumeIsolated {
            isActive = true
            restored = false
            started?()
        }
    }

    nonisolated func pictureInPictureController(_ controller: AVPictureInPictureController,
                                                failedToStartPictureInPictureWithError error: Error) {
        MainActor.assumeIsolated { isActive = false }
    }

    nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        MainActor.assumeIsolated {
            isActive = false
            if !restored { closed?() }
        }
    }

    nonisolated func pictureInPictureController(_ controller: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        MainActor.assumeIsolated {
            restored = true
            restore?()
        }
        completionHandler(true)
    }
}
