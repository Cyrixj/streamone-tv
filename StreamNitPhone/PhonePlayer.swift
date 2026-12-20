import AVKit
import MediaPlayer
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
    @Published var errorMessage: String?
    @Published private(set) var picture = PhonePlayer.savedPicture
    let pictureInPicture = PhonePictureInPicture()

    private let live: LiveTVViewModel
    private var programmeTask: Task<Void, Never>?
    private var switchTask: Task<Void, Never>?
    private var queue: LiveTVViewModel.ChannelQueue?
    private var nextItem: ((PlaybackQueueItem) -> PlaybackQueueItem?)?
    private var commandTargets: [(MPRemoteCommand, Any)] = []
    private var observers: [NSObjectProtocol] = []

    init(live: LiveTVViewModel) {
        self.live = live
        live.reloadsDuringPlayback = true
        pictureInPicture.restore = { [weak self] in self?.fullscreen = true }
        pictureInPicture.closed = { [weak self] in
            // The small window was closed while the app is not on screen.
            if UIApplication.shared.applicationState == .background { self?.engine?.enterBackground() }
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
                MainActor.assumeIsolated { self?.engine?.returnToForeground() }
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
            fullscreen = true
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
        start(Self.item(for: channel, source: source))
        followProgrammes(of: channel)
    }

    private static func item(for channel: LiveChannel, source: PlaybackSource) -> PlaybackQueueItem {
        PlaybackQueueItem(id: channel.id, title: channel.name, source: source, progressID: "live:\(channel.id)",
                          parentID: nil, kind: "live", resumeEnabled: false, artwork: channel.logoURL)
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
        start(next)
    }

    func stop() {
        guard let engine else { return }
        programmeTask?.cancel()
        switchTask?.cancel()
        pictureInPicture.detach()
        engine.stop()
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

    private func start(_ item: PlaybackQueueItem) {
        switchTask?.cancel()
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
        fullscreen = true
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
    var restore: (() -> Void)?
    var closed: (() -> Void)?
    private var controller: AVPictureInPictureController?

    func attach(_ new: AVPictureInPictureController?) {
        guard AVPictureInPictureController.isPictureInPictureSupported(), controller !== new else { return }
        controller = new
        controller?.delegate = self
        controller?.canStartPictureInPictureAutomaticallyFromInline = true
        isAvailable = controller != nil
    }

    func detach() {
        if isActive { controller?.stopPictureInPicture() }
        controller = nil
        isActive = false
        isAvailable = false
    }

    func start() { controller?.startPictureInPicture() }

    nonisolated func pictureInPictureControllerWillStartPictureInPicture(_ controller: AVPictureInPictureController) {
        MainActor.assumeIsolated { isActive = true }
    }

    nonisolated func pictureInPictureController(_ controller: AVPictureInPictureController,
                                                failedToStartPictureInPictureWithError error: Error) {
        MainActor.assumeIsolated { isActive = false }
    }

    nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        MainActor.assumeIsolated {
            isActive = false
            closed?()
        }
    }

    nonisolated func pictureInPictureController(_ controller: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        MainActor.assumeIsolated { restore?() }
        completionHandler(true)
    }
}
