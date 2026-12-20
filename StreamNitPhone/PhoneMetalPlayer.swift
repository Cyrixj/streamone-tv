import AVFoundation
import AVKit
import KSPlayer
import UIKit

/// The Metal player on the iPhone. `MetalPlaybackEngine` holds the rules, as on the Apple TV.
@MainActor
final class PhoneMetalBackend: MetalPlayerBackend {
    var onEvent: ((MetalPlayerEvent) -> Void)?
    let view: UIView = PhoneMetalView()
    private let player: KSMEPlayer
    private let relay = PhoneMetalRelay()
    private let isLive: Bool
    private let subtitles = SubtitleModel()
    private var subtitleTimer: Timer?
    private var wantsToPlay = false
    private var seeking = 0

    init(url: URL, isLive: Bool, startPosition: Double) {
        self.isLive = isLive
        // Stream addresses contain credentials, so keep the library's log quiet.
        KSOptions.logLevel = .panic
        #if STREAMONE_UI_TESTING
        if Self.logsToFile { KSOptions.logLevel = .verbose }
        #endif
        let options = KSOptions()
        options.isSecondOpen = true
        options.registerRemoteControll = false
        options.autoSelectEmbedSubtitle = false
        options.startPlayTime = startPosition
        player = KSMEPlayer(url: url, options: options)
        player.delegate = relay
        player.contentMode = .scaleAspectFit
        relay.onEvent = { [weak self] in self?.onEvent?($0) }
        relay.onChange = { [weak self] in
            // The skip buttons of the small Picture in Picture window reach KSPlayer directly.
            guard let self, self.seeking == 0, self.player.playbackState == .seeking else { return }
            self.resumeAfterSeek()
        }
        if let video = player.view {
            (view as? PhoneMetalView)?.host(video)
        }
    }

    #if STREAMONE_UI_TESTING
    /// Tests play generated files from this computer only. The log is set up once, because the last stream can still
    /// write to it while the next one opens.
    private static let logsToFile: Bool = {
        guard let path = ProcessInfo.processInfo.environment["STREAMONE_UI_TESTING_PLAYER_LOG"],
              let file = FileHandle(forWritingAtPath: path) else { return false }
        file.seekToEndOfFile()
        KSOptions.logger = FileLog(fileHandle: file)
        return true
    }()
    #endif

    var pictureInPicture: AVPictureInPictureController? { player.pipController }

    func prepare() { player.prepareToPlay() }
    func play() { wantsToPlay = true; player.play() }
    func pause() { wantsToPlay = false; player.pause() }

    func stop() {
        subtitleTimer?.invalidate()
        subtitleTimer = nil
        relay.onEvent = nil
        relay.onChange = nil
        player.delegate = nil
        player.shutdown()
        player.view?.removeFromSuperview()
    }

    func seek(to seconds: Double, completion: @escaping @MainActor (Bool) -> Void) {
        seeking += 1
        let count = seeking
        player.seek(time: seconds) { [weak self] arrived in
            DispatchQueue.main.async {
                // KSPlayer reports only the last of several skips.
                if let self, self.seeking == count {
                    self.seeking = 0
                    self.resumeAfterSeek()
                }
                completion(arrived)
            }
        }
    }

    /// KSPlayer stays in its seeking state, without sound or picture, until it is told to go on.
    private func resumeAfterSeek() { wantsToPlay ? player.play() : player.pause() }

    func show(_ picture: VideoPicture) { (view as? PhoneMetalView)?.show(picture) }

    func selectAudioTrack(at index: Int) {
        let tracks = player.tracks(mediaType: .audio)
        guard tracks.indices.contains(index) else { return }
        player.select(track: tracks[index])
    }

    func selectSubtitleTrack(at index: Int?) {
        let infos = player.infos
        subtitles.selectedSubtitleInfo = index.flatMap { infos.indices.contains($0) ? infos[$0] : nil }
        subtitleTimer?.invalidate()
        subtitleTimer = nil
        (view as? PhoneMetalView)?.show([], videoSize: .zero)
        guard subtitles.selectedSubtitleInfo != nil else { return }
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.subtitles.subtitle(currentTime: self.player.currentPlaybackTime) else { return }
                (self.view as? PhoneMetalView)?.show(self.subtitles.parts, videoSize: self.player.naturalSize)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        subtitleTimer = timer
    }

    func snapshot() -> MetalPlayerSnapshot {
        var result = MetalPlayerSnapshot()
        result.position = player.currentPlaybackTime
        result.duration = player.duration.isFinite ? player.duration : 0
        result.isSeekable = !isLive && player.seekable
        result.hasPicture = player.videoOutput?.pixelBuffer != nil
        let video = player.tracks(mediaType: .video)
        let audio = player.tracks(mediaType: .audio)
        result.hasVideoTrack = !video.isEmpty
        result.hasAudioTrack = !audio.isEmpty
        result.audioTracks = names(audio)
        result.subtitleTracks = names(player.tracks(mediaType: .subtitle))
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
            result.details.audioChannels = track.formatDescription.flatMap(CMAudioFormatDescriptionGetStreamBasicDescription)
                .map { Int($0.pointee.mChannelsPerFrame) }
        }
        if let info = player.dynamicInfo { result.details.dropped = Int(info.droppedVideoFrameCount) }
        return result
    }

    private func names(_ tracks: [MediaPlayerTrack]) -> [String] {
        tracks.enumerated().map { index, track in
            if let code = track.languageCode, let language = Locale.current.localizedString(forLanguageCode: code) { return language }
            return track.name.isEmpty ? "Track \(index + 1)" : track.name
        }
    }
}

/// The video with its subtitles on top.
private final class PhoneMetalView: UIView {
    private let label = UILabel()
    private let picture = UIImageView()
    private var part: SubtitlePart?
    private var videoSize = CGSize.zero
    private weak var video: UIView?
    private var mode = VideoPicture.original

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        label.numberOfLines = 0
        label.textAlignment = .center
        label.textColor = .white
        label.shadowColor = .black
        label.shadowOffset = CGSize(width: 1, height: 1)
        picture.contentMode = .scaleAspectFit
        addSubview(label)
        addSubview(picture)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func host(_ video: UIView) {
        self.video = video
        insertSubview(video, at: 0)
        show(mode)
    }

    func show(_ picture: VideoPicture) {
        mode = picture
        switch picture {
        case .original: video?.contentMode = .scaleAspectFit
        case .fill: video?.contentMode = .scaleAspectFill
        // The view has the wanted shape, and the picture is stretched into it.
        case .stretch, .wide, .classic: video?.contentMode = .scaleToFill
        }
        setNeedsLayout()
        layoutIfNeeded()
    }

    /// Where the whole picture is, also the parts outside the screen.
    private var pictureFrame: CGRect {
        if let ratio = mode.ratio { return AVMakeRect(aspectRatio: ratio, insideRect: bounds) }
        guard mode != .stretch, videoSize.width > 0, videoSize.height > 0 else { return bounds }
        let scales = [bounds.width / videoSize.width, bounds.height / videoSize.height]
        let scale = (mode == .fill ? scales.max() : scales.min()) ?? 1
        let size = CGSize(width: videoSize.width * scale, height: videoSize.height * scale)
        return CGRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2, width: size.width, height: size.height)
    }

    func show(_ parts: [SubtitlePart], videoSize: CGSize) {
        let texts = parts.compactMap { $0.text?.string.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        label.text = texts.isEmpty ? nil : texts.joined(separator: "\n")
        part = parts.first { $0.image != nil }
        picture.image = part?.image
        self.videoSize = videoSize
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        video?.frame = mode.ratio.map { AVMakeRect(aspectRatio: $0, insideRect: bounds) } ?? bounds
        label.font = .systemFont(ofSize: max(8, bounds.height * 0.052), weight: .semibold)
        let width = bounds.width * 0.8
        let size = label.sizeThatFits(CGSize(width: width, height: bounds.height / 2))
        label.frame = CGRect(x: (bounds.width - width) / 2, y: bounds.height * 0.93 - size.height, width: width, height: size.height)
        guard let part, let image = part.image, videoSize.width > 0, videoSize.height > 0 else { return }
        // Picture subtitles are placed in the coordinates of the video.
        let video = pictureFrame
        let scale = video.width / videoSize.width
        let imageSize = CGSize(width: min(video.width, image.size.width * scale), height: image.size.height * scale)
        var origin = part.origin == .zero
            ? CGPoint(x: video.midX - imageSize.width / 2, y: video.maxY - imageSize.height - video.height * 0.05)
            : CGPoint(x: video.minX + part.origin.x * scale, y: video.minY + part.origin.y * scale)
        // Zooming in must not push them off the screen.
        origin.y = max(0, min(origin.y, bounds.height * 0.95 - imageSize.height))
        picture.frame = CGRect(origin: origin, size: imageSize)
    }
}

@MainActor
private final class PhoneMetalRelay: MediaPlayerDelegate {
    var onEvent: ((MetalPlayerEvent) -> Void)?
    var onChange: (() -> Void)?

    func readyToPlay(player: some MediaPlayerProtocol) { onEvent?(.ready) }
    func changeLoadState(player: some MediaPlayerProtocol) { onChange?() }
    func changeBuffering(player: some MediaPlayerProtocol, progress: Int) {}
    func playBack(player: some MediaPlayerProtocol, loopCount: Int) {}

    func finish(player: some MediaPlayerProtocol, error: Error?) {
        #if STREAMONE_UI_TESTING
        KSOptions.logger.log(level: .error, message: "Finished: \(String(describing: error))", file: "", function: "", line: 0)
        #endif
        guard let error = error as NSError? else { onEvent?(.finished); return }
        // The description can contain the address. Report only the code.
        onEvent?(.failed("Metal player error \(error.code)"))
    }
}
