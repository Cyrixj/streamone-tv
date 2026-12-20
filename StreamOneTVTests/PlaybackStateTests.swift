import XCTest
import AVFoundation
import CoreVideo
import UIKit
@testable import StreamOneTV

@MainActor
private final class FakeMetalBackend: MetalPlayerBackend {
    let view = UIView()
    var onEvent: ((MetalPlayerEvent) -> Void)?
    private var startedAt: Date?
    func prepare() { Task { @MainActor [weak self] in self?.onEvent?(.ready) } }
    func play() { startedAt = startedAt ?? Date() }
    func pause() {}
    func stop() {}
    func seek(to seconds: Double, completion: @escaping @MainActor (Bool) -> Void) {}
    func selectAudioTrack(at index: Int) {}
    func snapshot() -> MetalPlayerSnapshot {
        let position = startedAt.map { 50_000 + Date().timeIntervalSince($0) } ?? 0
        var details = PlaybackVideoDiagnostics()
        details.resolution = "1920 × 1080"
        details.audioChannels = 2
        return MetalPlayerSnapshot(position: position, hasPicture: startedAt != nil, hasVideoTrack: true,
                                   hasAudioTrack: true, details: details)
    }
}

/// A film that answers a skip only when the test says so.
@MainActor
private final class FakeFilmBackend: MetalPlayerBackend {
    static var starts: [Double] = []
    static weak var latest: FakeFilmBackend?
    let view = UIView()
    var onEvent: ((MetalPlayerEvent) -> Void)?
    private(set) var seeks: [Double] = []
    private var completion: (@MainActor (Bool) -> Void)?
    private var base: Double
    private var playingSince: Date?

    init(start: Double) {
        base = start
        Self.starts.append(start)
        Self.latest = self
    }
    func prepare() { Task { @MainActor [weak self] in self?.onEvent?(.ready) } }
    func play() { playingSince = playingSince ?? Date() }
    func pause() { base = position; playingSince = nil }
    func stop() {}
    func seek(to seconds: Double, completion: @escaping @MainActor (Bool) -> Void) {
        pause()
        seeks.append(seconds)
        self.completion = completion
    }
    func finishSeek(_ arrived: Bool) {
        if arrived, let target = seeks.last { base = target }
        play()
        completion?(arrived)
    }
    func selectAudioTrack(at index: Int) {}
    private var position: Double { base + (playingSince.map { Date().timeIntervalSince($0) } ?? 0) }
    func snapshot() -> MetalPlayerSnapshot {
        MetalPlayerSnapshot(position: position, duration: 5_900, isSeekable: true, hasPicture: true, hasVideoTrack: true, hasAudioTrack: true)
    }
}

final class PlaybackStateTests: XCTestCase {
    @MainActor
    func testSkippingInAFilmKeepsItsPositionAlsoAfterAReconnect() async throws {
        FakeFilmBackend.starts = []
        let source = PlaybackSource(url: try XCTUnwrap(URL(string: "https://example.invalid/film.mkv")))
        let engine = MetalPlaybackEngine(source: source, progressStore: nil, progressID: nil, parentID: nil, title: "Film", kind: "movies",
                                         resumeEnabled: true) { _, _, start in FakeFilmBackend(start: start) }
        defer { engine.stop() }
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        window.addSubview(engine.videoView)
        func wait(_ condition: () -> Bool) async throws {
            for _ in 0..<60 where !condition() { try await Task.sleep(nanoseconds: 100_000_000) }
            XCTAssertTrue(condition(), engine.diagnostics.reason)
        }
        try await wait { engine.state == .playing }

        // Skips made while the first one loads add up, and the new time shows at once.
        engine.jump(seconds: 600)
        engine.jump(seconds: 15)
        XCTAssertEqual(engine.progress.seconds, 615, accuracy: 3)
        let backend = try XCTUnwrap(FakeFilmBackend.latest)
        XCTAssertEqual(backend.seeks.count, 2)
        backend.finishSeek(true)
        try await wait { engine.state == .playing && engine.progress.seconds > 616 }

        // A refused skip stays where it was.
        engine.jump(seconds: 1_000)
        backend.finishSeek(false)
        XCTAssertLessThan(engine.progress.seconds, 640)
        XCTAssertFalse(engine.diagnostics.failures.isEmpty)

        // A connection lost during a skip continues at its target, not at the start of the film.
        engine.jump(seconds: 1_200)
        backend.onEvent?(.failed("Metal player error 1"))
        XCTAssertEqual(FakeFilmBackend.starts.count, 2)
        XCTAssertEqual(FakeFilmBackend.starts.last ?? 0, 1_818, accuracy: 15)
    }

    func testVideoReadinessSeparatesAudioOnlySlowStartupAndMissingOutput() {
        var undecoded = PlaybackVideoMonitor()
        for _ in 0..<23 {
            XCTAssertEqual(undecoded.observe(advance: 0.5, layout: .video, presenting: false), .waiting)
            XCTAssertFalse(undecoded.timedOut)
        }
        XCTAssertEqual(undecoded.observe(advance: 0.5, layout: .audioOnly, presenting: false), .waiting)
        XCTAssertTrue(undecoded.timedOut)
        XCTAssertEqual(undecoded.failure(decoded: false), .notDecoded)
        XCTAssertEqual(undecoded.failure(decoded: true), .notPresented)
        XCTAssertEqual(undecoded.failure(decoded: nil), .missing)
        XCTAssertEqual(undecoded.observe(advance: 0.5, layout: .video, presenting: true), .ready)
        XCTAssertFalse(undecoded.timedOut)

        var audio = PlaybackVideoMonitor()
        for _ in 0..<5 {
            XCTAssertEqual(audio.observe(advance: 0.5, layout: .audioOnly, presenting: false), .waiting)
        }
        XCTAssertEqual(audio.observe(advance: 0.5, layout: .audioOnly, presenting: false), .audioOnly)
        XCTAssertFalse(audio.timedOut)
        var unknown = PlaybackVideoMonitor()
        _ = unknown.observe(advance: 120, layout: .unknown, presenting: false)
        XCTAssertFalse(unknown.timedOut, "A seek must not exhaust the startup allowance")
        XCTAssertEqual(unknown.failure(decoded: nil), .unconfirmed)
    }

    func testPlaybackStateTransitionsAndRetryReset() {
        var state = PlaybackState.idle
        state = PlaybackStateMachine.transition(from: state, on: .prepare)
        XCTAssertEqual(state, .preparing)
        state = PlaybackStateMachine.transition(from: state, on: .buffering)
        XCTAssertEqual(state, .buffering)
        state = PlaybackStateMachine.transition(from: state, on: .playing)
        XCTAssertEqual(state, .playing)
        state = PlaybackStateMachine.transition(from: state, on: .pause)
        XCTAssertEqual(state, .paused)
        state = PlaybackStateMachine.transition(from: state, on: .finish)
        XCTAssertEqual(state, .finished)
        state = PlaybackStateMachine.transition(from: state, on: .failure("stream unavailable"))
        XCTAssertEqual(state, .failed("stream unavailable"))
        state = PlaybackStateMachine.transition(from: state, on: .retry)
        XCTAssertEqual(state, .preparing)
        state = PlaybackStateMachine.transition(from: state, on: .stop)
        XCTAssertEqual(state, .idle)
    }

    func testStreamURLUsesDeviceProviderPathAndEncodesCredentials() throws {
        let server = try XtreamServerURL("https://provider.example/portal/")
        let url = try server.streamURL(username: "user name", password: "p/ss", endpoint: "live", identifier: "42", fileExtension: "ts")
        XCTAssertEqual(url.absoluteString, "https://provider.example/portal/live/user%20name/p%2Fss/42.ts")
    }

    func testAutomaticRetryBackoffIsBounded() {
        XCTAssertEqual(PlaybackRetryPolicy.delayNanoseconds(forAttempt: 0), 1_000_000_000)
        XCTAssertEqual(PlaybackRetryPolicy.delayNanoseconds(forAttempt: 1), 2_000_000_000)
        XCTAssertEqual(PlaybackRetryPolicy.delayNanoseconds(forAttempt: 2), 4_000_000_000)
        XCTAssertNil(PlaybackRetryPolicy.delayNanoseconds(forAttempt: 3))
    }

    func testStoppingPlaybackReleasesTheCurrentItem() async {
        let result = await MainActor.run { () -> (PlaybackState, Bool) in
            let engine = AVPlayerPlaybackEngine(streamURL: URL(fileURLWithPath: "/tmp/streamone-fixture.m3u8"))
            engine.stop()
            return (engine.state, engine.player.currentItem == nil)
        }
        XCTAssertEqual(result.0, .idle)
        XCTAssertTrue(result.1)
    }

    func testDiagnosticsOnlyShowKnownErrorDomains() {
        XCTAssertEqual(PlaybackDiagnostics.safeDomain(AVFoundationErrorDomain), AVFoundationErrorDomain)
        XCTAssertEqual(PlaybackDiagnostics.safeDomain("https://fixture.invalid/private"), "Other")
    }

    func testAVDiagnosticsRetainCodesWithoutLeakingUnderlyingErrorDetails() {
        let nested = NSError(domain: "https://fixture.invalid/private", code: 123,
                             userInfo: [NSLocalizedDescriptionKey: "fixture-token"])
        let wrapper = NSError(domain: AVFoundationErrorDomain, code: -11800,
                              userInfo: [NSUnderlyingErrorKey: nested])
        let codes = PlaybackErrorCode.underlyingChain(wrapper)
        XCTAssertEqual(codes.map(\.label), ["AVFoundationErrorDomain -11800", "Other 123"])
        var info = PlaybackDiagnostics(native: AVPlaybackDiagnostics(errors: codes))
        info.recordFailure(engine: "AVPlayer", reason: "Stream failed")
        XCTAssertFalse(info.failures.joined().contains("fixture"))
    }

    func testNativeRouteAvoidsRawContainersAndRetainsOpaqueRedirects() {
        let source = PlaybackSource(urls: ["channel.ts", "redirect", "show.mkv", "variant.m3u8", "film.mp4"]
            .map { URL(string: "https://fixture.invalid/\($0)")! })
        XCTAssertEqual(source.nativeCandidateIndices, [1, 3, 4])
    }

    func testAVTimeoutHasDistinctStartupAndStallBudgets() {
        XCTAssertNil(AVPlaybackTimeout.reason(started: false, secondsWithoutProgress: 20))
        XCTAssertEqual(AVPlaybackTimeout.reason(started: false, secondsWithoutProgress: 32), "Stream startup timed out")
        XCTAssertNil(AVPlaybackTimeout.reason(started: true, secondsWithoutProgress: 19.9))
        XCTAssertEqual(AVPlaybackTimeout.reason(started: true, secondsWithoutProgress: 20), "Playback stopped advancing")
        XCTAssertTrue(PlaybackVideoReadiness.nativeLayerReady.canPlay)
    }

    func testPlaybackClockIgnoresLiveStartSeeksAndJumps() {
        var clock = PlaybackClock()
        XCTAssertEqual(clock.advance(to: 50_000, at: 10), 0, "A live start time is a baseline")
        XCTAssertEqual(clock.advance(to: 50_000.5, at: 10.5), 0.5)
        XCTAssertEqual(clock.advance(to: 60_000, at: 11), 0, "A jump is not playback")
        XCTAssertEqual(clock.advance(to: 10, at: 11.5), 0, "A backward seek is not playback")
        XCTAssertEqual(clock.advance(to: 10.5, at: 12), 0.5)
    }

    func testChannelMemoryExpiresAndIgnoresOtherVersions() throws {
        let suite = "PlaybackCompatibilityTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let day: TimeInterval = 86_400
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let store = PlaybackCompatibilityStore(accountScope: "fixture", defaults: defaults, environment: "one")
        XCTAssertNil(store.preferredEngine(channelID: "live:1", now: start))
        store.record(channelID: "live:1", engine: .vlc, now: start)
        XCTAssertEqual(store.preferredEngine(channelID: "live:1", now: start + 6 * day), .vlc)
        XCTAssertNil(store.preferredEngine(channelID: "live:1", now: start + 8 * day))
        store.record(channelID: "live:1", engine: .vlc, now: start + 8 * day)
        XCTAssertEqual(store.preferredEngine(channelID: "live:1", now: start + 36 * day), .vlc, "A repeated failure lasts longer")
        XCTAssertNil(store.preferredEngine(channelID: "live:1", now: start + 39 * day))
        let updated = PlaybackCompatibilityStore(accountScope: "fixture", defaults: defaults, environment: "two")
        XCTAssertNil(updated.preferredEngine(channelID: "live:1", now: start + 9 * day))
        let other = PlaybackCompatibilityStore(accountScope: "other", defaults: defaults, environment: "one")
        XCTAssertNil(other.preferredEngine(channelID: "live:1", now: start + 9 * day))
        store.remove(channelID: "live:1")
        XCTAssertNil(store.preferredEngine(channelID: "live:1", now: start + 9 * day))
    }

    func testRefreshRateMeasurementFindsTheTVMode() {
        XCTAssertEqual(TVDisplayMode.nearestRate(59.9412), 60_000 / 1_001)
        XCTAssertEqual(TVDisplayMode.nearestRate(59.998), 60)
        XCTAssertEqual(TVDisplayMode.nearestRate(50.004), 50)
        XCTAssertEqual(TVDisplayMode.nearestRate(23.975), 24_000 / 1_001)
    }

    func testStreamSummaryNamesResolutionAndSound() {
        var video = PlaybackVideoDiagnostics()
        XCTAssertEqual(video.summary, [])
        video.resolution = "1920 × 1080"
        video.audioChannels = 2
        XCTAssertEqual(video.summary, ["1080p", "Stereo"])
        video.resolution = "3840 × 2160"
        video.hdr = "HLG"
        video.audioChannels = 6
        XCTAssertEqual(video.summary, ["4K", "HLG", "5.1"])
        video = PlaybackVideoDiagnostics(resolution: "1920 × 800")
        XCTAssertEqual(video.summary, ["1080p"])
        video.resolution = "720 × 576"
        XCTAssertEqual(video.summary, ["576p"])
        video.resolution = "640 × 360"
        XCTAssertEqual(video.summary, ["360p"])
    }

    @MainActor
    func testPlayerOrderKeepsEveryPlayerOnce() {
        XCTAssertEqual(PlaybackEngineOrder.parse(""), [.metal, .avPlayer, .vlc])
        XCTAssertEqual(PlaybackEngineOrder.parse("VLC,Unknown,VLC,Automatic"), [.vlc, .metal, .avPlayer])
        XCTAssertEqual(PlaybackEngineOrder.movingFirst(.avPlayer, in: ""), "AVPlayer,Metal,VLC")
        let original = MetalPlayer.makeBackend
        defer { MetalPlayer.makeBackend = original }
        MetalPlayer.makeBackend = { _, _, _ in FakeMetalBackend() }
        XCTAssertEqual(PlaybackEngineOrder.plan(isLive: true, hasNativeCandidate: true, remembered: nil, saved: ""),
                       [.metal, .avPlayer, .vlc])
        XCTAssertEqual(PlaybackEngineOrder.plan(isLive: true, hasNativeCandidate: false, remembered: .vlc, saved: ""),
                       [.vlc, .metal])
        XCTAssertEqual(PlaybackEngineOrder.plan(isLive: false, hasNativeCandidate: true, remembered: nil, saved: ""),
                       [.avPlayer, .vlc, .metal])
        MetalPlayer.makeBackend = nil
        XCTAssertEqual(PlaybackEngineOrder.plan(isLive: true, hasNativeCandidate: true, remembered: nil, saved: ""),
                       [.avPlayer, .vlc])
    }

    @MainActor
    func testMetalPlaysLiveTVFirstAndSummarizesTheStream() async {
        let original = MetalPlayer.makeBackend
        defer { MetalPlayer.makeBackend = original }
        MetalPlayer.makeBackend = { _, _, _ in FakeMetalBackend() }
        let coordinator = PlaybackCoordinator(
            source: PlaybackSource(url: URL(string: "http://127.0.0.1:1/live.m3u8")!), progressStore: nil, progressID: nil,
            parentID: nil, title: "Metal fixture", kind: "live", resumeEnabled: false, initialMode: .automatic)
        defer { coordinator.stop() }
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 640, height: 360))
        let container = VLCContainerView(frame: window.bounds)
        window.addSubview(container)
        guard let metal = coordinator.metal else { return XCTFail("Expected Metal first") }
        container.host(metal.videoView)
        XCTAssertNil(coordinator.streamSummary, "Nothing is announced before a picture")
        let deadline = Date().addingTimeInterval(8)
        while coordinator.state != .playing, Date() < deadline { try? await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertEqual(coordinator.state, .playing)
        XCTAssertEqual(coordinator.streamSummary, "Metal • 1080p • Stereo")
    }

    func testSilentDecoderNeedsAWorkingLayerAndNoFrames() {
        var native = AVPlaybackDiagnostics(layerAttached: true, layerOnScreen: true, framesPerSecond: 0,
                                           frameProbe: "No picture decoded")
        XCTAssertTrue(native.decoderIsSilent)
        native.layerOnScreen = false
        XCTAssertFalse(native.decoderIsSilent)
        native.layerOnScreen = true
        native.frameProbe = "Picture decoded"
        XCTAssertFalse(native.decoderIsSilent)
        var monitor = PlaybackVideoMonitor()
        for _ in 0..<9 { _ = monitor.observe(advance: 0.5, layout: .video, presenting: false) }
        XCTAssertFalse(monitor.nativeDecoderTimedOut)
        _ = monitor.observe(advance: 0.5, layout: .video, presenting: false)
        XCTAssertTrue(monitor.nativeDecoderTimedOut)
        XCTAssertFalse(monitor.nativeOutputTimedOut)
    }

    func testReconnectNeedsAnEarlierPictureAndACooldown() {
        XCTAssertFalse(PlaybackReconnectPolicy.allows(hasPlayed: false, secondsSinceLastReconnect: nil))
        XCTAssertTrue(PlaybackReconnectPolicy.allows(hasPlayed: true, secondsSinceLastReconnect: nil))
        XCTAssertFalse(PlaybackReconnectPolicy.allows(hasPlayed: true, secondsSinceLastReconnect: 30))
        XCTAssertTrue(PlaybackReconnectPolicy.allows(hasPlayed: true, secondsSinceLastReconnect: 60))
    }

    @MainActor
    func testVLCContainerShowsTheCurrentEngineView() {
        let container = VLCContainerView(frame: CGRect(x: 0, y: 0, width: 640, height: 360))
        let first = UIView(), second = UIView()
        container.host(first)
        container.host(second)
        XCTAssertNil(first.superview)
        XCTAssertTrue(second.superview === container)
        XCTAssertEqual(second.frame, container.bounds)

        let fullscreen = VLCContainerView(frame: container.frame)
        fullscreen.host(second)
        container.host(second)
        XCTAssertTrue(second.superview === fullscreen, "An old preview must not take the picture back")
    }

    func testXtreamPlaybackUsesAdvertisedFormatsAndMediaIdentifiers() throws {
        let account = try XtreamAuthenticationParser.parse(Data(#"{"user_info":{"auth":1,"status":"Active","allowed_output_formats":["ts","m3u8"]}}"#.utf8))
        let credentials = ProviderCredentials(serverURL: "https://provider.example/portal", username: "fixture user", password: "fixture/pass")
        let service = try XtreamAPIService(serverURL: credentials.serverURL, credentials: credentials).configured(for: account)
        let channel = LiveChannel(id: "42", name: "Fixture")
        let source = try XCTUnwrap(service.livePlaybackSource(for: channel))
        XCTAssertEqual(source.formats, [.hls, .transportStream])
        XCTAssertEqual(source.urls.first?.absoluteString, "https://provider.example/portal/live/fixture%20user/fixture%2Fpass/42.m3u8")

        let movie = try JSONDecoder().decode(VODMovie.self, from: Data(#"{"stream_id":17,"name":"Fixture","container_extension":"mkv"}"#.utf8))
        let episode = try JSONDecoder().decode(SeriesEpisode.self, from: Data(#"{"id":91,"title":"Pilot","container_extension":"mp4"}"#.utf8))
        XCTAssertTrue(try XCTUnwrap(service.vodPlaybackSource(for: movie)?.urls.first).absoluteString.hasSuffix("/movie/fixture%20user/fixture%2Fpass/17.mkv"))
        XCTAssertTrue(try XCTUnwrap(service.episodePlaybackSource(for: episode)?.urls.first).absoluteString.hasSuffix("/series/fixture%20user/fixture%2Fpass/91.mp4"))
    }

    func testAdvertisedTransportStreamAndDirectSourceAreRespected() throws {
        let account = try XtreamAuthenticationParser.parse(Data(#"{"auth":true,"allowed_output_formats":"ts"}"#.utf8))
        let credentials = ProviderCredentials(serverURL: "https://provider.example", username: "fixture", password: "fixture")
        let service = try XtreamAPIService(serverURL: credentials.serverURL, credentials: credentials).configured(for: account)
        let direct = URL(string: "https://cdn.example/channel.m3u8")!
        let source = try XCTUnwrap(service.livePlaybackSource(for: LiveChannel(id: "7", name: "Fixture", streamURL: direct)))
        XCTAssertEqual(source.urls.first, direct)
        XCTAssertEqual(source.formats, [.hls, .transportStream])
    }

    #if STREAMONE_PLAYBACK_FIXTURES
    override func setUp() async throws {
        // A new player waits until the previous test's VLC player is released.
        for _ in 0..<100 {
            guard await VLCRelease.isBusy else { return }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    @MainActor
    func testActualHLSAndMP4PlaybackAdvancesWithVideoAndAudio() async throws {
        for name in ["fixture.m3u8", "fixture.mp4", "redirect"] {
            let engine = AVPlayerPlaybackEngine(streamURL: fixtureURL(name))
            defer { engine.stop() }
            let advanced = await waitForPlayback(engine, requireVideo: true)
            XCTAssertTrue(advanced, "\(name) did not advance with a video frame. \(engine.diagnostics.reason)")
            if let item = engine.player.currentItem {
                if name == "fixture.m3u8" {
                    let group = try await item.asset.loadMediaSelectionGroup(for: .audible)
                    XCTAssertNotNil(group, "HLS has no selectable audio rendition")
                    if let group {
                        XCTAssertFalse(group.options.isEmpty)
                        if let option = group.defaultOption ?? group.options.first {
                            item.select(option, in: group)
                            XCTAssertNotNil(item.currentMediaSelection.selectedMediaOption(in: group))
                        }
                    }
                } else {
                    let audio = try await item.asset.loadTracks(withMediaType: .audio)
                    XCTAssertFalse(audio.isEmpty, "\(name) has no audio track")
                }
            } else {
                XCTFail("The player released the item before playback advanced.")
            }
            engine.stop()
        }
    }

    @MainActor
    func testActualFormatFallbackAndChannelSwitching() async {
        let engine = AVPlayerPlaybackEngine(source: PlaybackSource(urls: [fixtureURL("missing"), fixtureURL("fixture.m3u8")]))
        defer { engine.stop() }
        let fallbackPlayed = await waitForPlayback(engine, requireVideo: true)
        XCTAssertTrue(fallbackPlayed, "HLS fallback did not advance. \(engine.diagnostics.reason)")
        XCTAssertEqual(engine.candidateIndex, 1)
        engine.load(PlaybackQueueItem(id: "fixture", title: "Fixture", source: PlaybackSource(url: fixtureURL("fixture.mp4")),
                                      progressID: "fixture", parentID: nil, kind: "movies", resumeEnabled: false))
        let switched = await waitForPlayback(engine, requireVideo: true)
        XCTAssertTrue(switched, "The switched item did not advance.")
        engine.stop()
        try? await Task.sleep(nanoseconds: 700_000_000)
        XCTAssertNil(engine.player.currentItem)
        XCTAssertEqual(engine.state, .idle)
    }

    @MainActor
    func testActualRawContainersAnd4KWithHLSFallback() async {
        for name in ["fixture.ts", "fixture.mkv", "fixture-720p.mp4", "fixture-1080p.mp4",
                     "fixture-1080p-hevc.mp4", "fixture-4k.mp4", "fixture-4k-main10.mp4",
                     "fixture-4k-main10.ts", "fixture-4k-hdr10.mp4", "fixture-4k-hdr10.m3u8", "fixture-4k-hlg.mp4"] {
            let engine = AVPlayerPlaybackEngine(source: PlaybackSource(urls: [fixtureURL(name), fixtureURL("fixture.m3u8")]))
            let advanced = await waitForPlayback(engine, requireVideo: true, timeout: 70)
            XCTAssertTrue(advanced, "\(name) and its HLS fallback both failed.")
            let usedOriginal = engine.candidateIndex == 0
            let outcome = advanced ? (usedOriginal ? "original advanced" : "HLS fallback advanced") : "no playback advanced"
            print("PLAYBACK_PROBE \(name) \(outcome)")
            if ["fixture-720p.mp4", "fixture-1080p.mp4"].contains(name) {
                XCTAssertTrue(usedOriginal, "\(name) unexpectedly needed an alternate format")
            }
            if ["fixture.ts", "fixture.mkv", "fixture-4k-main10.ts"].contains(name) {
                XCTAssertFalse(usedOriginal)
                XCTAssertEqual(engine.diagnostics.attempts, 1, "Raw container should be bypassed")
            }
            if name.hasPrefix("fixture-4k"), usedOriginal {
                XCTAssertEqual(engine.diagnostics.video.resolution, "3840 × 2160")
            }
            engine.stop()
        }
    }

    @MainActor
    func testActualVLCPlaybackAndManualEngineSelection() async {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 640, height: 360))
        window.isHidden = false
        defer { window.isHidden = true }
        let coordinator = PlaybackCoordinator(
            source: PlaybackSource(url: fixtureURL("fixture.mkv")), progressStore: nil,
            progressID: nil, parentID: nil, title: "Generated fixture", kind: "movies", resumeEnabled: false
        )
        defer { coordinator.stop() }
        coordinator.selectMode(.vlc, persist: false)
        guard let vlc = coordinator.vlc else { return XCTFail("VLC was not selected.") }
        vlc.videoView.frame = window.bounds
        window.addSubview(vlc.videoView)
        let deadline = Date().addingTimeInterval(40)
        while Date() < deadline && !(vlc.playbackSeconds > 0.6 && vlc.hasVideoOutput) {
            if case .failed = vlc.state { break }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTAssertGreaterThan(vlc.playbackSeconds, 0.6, "VLC playback did not advance.")
        XCTAssertTrue(vlc.hasVideoOutput, "VLC did not display a picture.")
        XCTAssertGreaterThan(vlc.diagnostics.video.displayed ?? 0, 0)
        print("PLAYBACK_PROBE VLC MKV timeAdvanced=\(vlc.playbackSeconds > 0.6) videoOutput=\(vlc.hasVideoOutput)")
        coordinator.selectMode(.avPlayer, persist: false)
        XCTAssertNil(coordinator.vlc)
        // AVPlayer waits until VLC has closed its connection. The viewer sees one preparing player meanwhile.
        XCTAssertNil(coordinator.av)
        XCTAssertEqual(coordinator.state, .preparing)
        let switched = await waitUntil(timeout: 3) { coordinator.av != nil }
        XCTAssertTrue(switched, "AVPlayer did not start after VLC.")
        XCTAssertEqual(vlc.state, .idle)
        XCTAssertEqual(vlc.playbackSeconds, 0)
    }

    @MainActor
    func testBothEnginesAcceptDeclaredAudioOnlyFixture() async {
        let av = AVPlayerPlaybackEngine(streamURL: fixtureURL("fixture-audio.m4a"))
        let played = await waitForPlayback(av, requireVideo: false)
        XCTAssertTrue(played)
        XCTAssertEqual(av.diagnostics.video.readiness, .audioOnly)
        av.stop()

        let vlc = VLCPlaybackEngine(source: PlaybackSource(url: fixtureURL("fixture-audio.m4a")),
                                    progressStore: nil, progressID: nil, parentID: nil,
                                    title: "Generated audio fixture", kind: "live", resumeEnabled: false)
        defer { vlc.stop() }
        let playedInVLC = await waitUntil(timeout: 20) { vlc.state == .playing }
        XCTAssertTrue(playedInVLC, vlc.diagnostics.reason)
        XCTAssertEqual(vlc.diagnostics.video.readiness, .audioOnly)
    }

    @MainActor
    func testStuckVLCReleaseDoesNotBlockTheMainThread() async {
        final class StuckPlayer {
            let result: Result
            init(_ result: Result) { self.result = result }
            deinit {
                result.onMain = Thread.isMainThread
                Thread.sleep(forTimeInterval: 3)
            }
        }
        final class Result: @unchecked Sendable { var onMain: Bool? }
        let result = Result()
        let started = Date()
        do {
            let player = StuckPlayer(result)
            // An event on its way to the main thread holds the player too.
            DispatchQueue.main.async { _ = player }
            VLCRelease.release(player)
        }
        XCTAssertTrue(VLCRelease.isBusy)
        var ranAfter: TimeInterval?
        VLCRelease.whenFree(limit: 0.5) { ranAfter = Date().timeIntervalSince(started) }
        let ran = await waitUntil(timeout: 2.5) { ranAfter != nil }
        XCTAssertTrue(ran, "The next player waited for a stuck one.")
        XCTAssertEqual(result.onMain, false)
        let free = await waitUntil(timeout: 10) { !VLCRelease.isBusy }
        XCTAssertTrue(free)
    }

    @MainActor
    func testVLCDisplaysHLSHEVCMainAndMain10TransportStream() async {
        for name in ["fixture.m3u8", "fixture-1080p-hevc.mp4", "fixture-4k.mp4", "fixture-4k-main10.ts"] {
            let vlc = VLCPlaybackEngine(source: PlaybackSource(url: fixtureURL(name)), progressStore: nil,
                                        progressID: nil, parentID: nil, title: "Generated fixture", kind: "live",
                                        resumeEnabled: false)
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 640, height: 360))
            window.isHidden = false
            vlc.videoView.frame = window.bounds
            window.addSubview(vlc.videoView)
            let shown = await waitUntil(timeout: 22) { vlc.hasVideoOutput }
            XCTAssertTrue(shown, "\(name) · \(vlc.diagnostics.reason)")
            XCTAssertGreaterThan(vlc.diagnostics.video.displayed ?? 0, 0)
            let video = vlc.diagnostics.video
            print("PLAYBACK_PROBE VLC \(name) layout=\(video.layout.rawValue) "
                  + "output=\(video.outputAvailable.map { $0 ? "yes" : "no" } ?? "unknown") "
                  + "decoded=\(video.decoded ?? -1) displayed=\(video.displayed ?? -1) "
                  + "reason=\(vlc.diagnostics.reason)")
            vlc.stop()
            window.isHidden = true
        }
    }

    @MainActor
    func testDamagedVideoDoesNotFabricateDecodedFrameEvidence() async {
        let av = AVPlayerPlaybackEngine(source: PlaybackSource(url: fixtureURL("fixture-damaged.mp4")),
                                        automaticallyRetry: false)
        defer { av.stop() }
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 640, height: 360))
        let layer = AVPlayerLayer()
        layer.frame = window.bounds
        window.layer.addSublayer(layer)
        window.isHidden = false
        av.attachVideoLayer(layer)
        defer { layer.player = nil; window.isHidden = true }
        let advanced = await waitUntil(timeout: 10) { av.player.currentTime().seconds > 1 }
        XCTAssertTrue(advanced)
        av.requestVideoSample()
        _ = await waitUntil(timeout: 6) { av.diagnostics.video.pixelFormat != nil }
        XCTAssertNil(av.diagnostics.video.pixelFormat)
        XCTAssertNotEqual(av.diagnostics.video.readiness, .audioOnly)
        XCTAssertNotEqual(av.diagnostics.video.readiness, .ready)
        print("PLAYBACK_PROBE damaged video \(av.diagnostics.reason)")
    }

    @MainActor
    func testNativeFullHDStartsWithoutRequiringDiagnosticFrameSample() async {
        let av = AVPlayerPlaybackEngine(streamURL: fixtureURL("fixture-1080p.mp4"), automaticallyRetry: false)
        defer { av.stop() }
        let started = await waitForPlayback(av, requireVideo: true, requireSample: false)
        XCTAssertTrue(started)
        XCTAssertEqual(av.diagnostics.video.readiness, .nativeLayerReady)
        XCTAssertNil(av.diagnostics.video.pixelFormat)
        XCTAssertNotNil(av.diagnostics.native?.layerReadySeconds)
    }

    @MainActor
    func testAutomaticRoutesRawTransportStreamDirectlyToVLC() {
        let coordinator = PlaybackCoordinator(source: PlaybackSource(url: fixtureURL("fixture.ts")), progressStore: nil,
                                              progressID: nil, parentID: nil, title: "Raw fixture", kind: "live",
                                              resumeEnabled: false, initialMode: .automatic)
        defer { coordinator.stop() }
        XCTAssertNil(coordinator.av)
        XCTAssertNotNil(coordinator.vlc)
        XCTAssertTrue(coordinator.diagnostics.failures.first?.contains("Trying VLC first") == true)
    }

    @MainActor
    func testAutomaticEngineSwitchesWhenPlaybackClockAdvancesWithoutAVVideo() async {
        let coordinator = PlaybackCoordinator(
            source: PlaybackSource(url: fixtureURL("fixture.mp4")), progressStore: nil,
            progressID: nil, parentID: nil, title: "Undisplayed fixture", kind: "live", resumeEnabled: false,
            initialMode: .automatic
        )
        defer { coordinator.stop() }
        guard let av = coordinator.av else { return XCTFail("Expected AVPlayer first") }
        // Deliberately omit the AVPlayerLayer, then mount VLC's drawable after the switch.
        let advanced = await waitUntil(timeout: 10) { av.player.currentTime().seconds > 1 }
        XCTAssertTrue(advanced)
        XCTAssertNotEqual(av.state, .playing)
        let switched = await waitUntil(timeout: 32) { coordinator.vlc != nil }
        XCTAssertTrue(switched)
        XCTAssertNil(av.player.currentItem, "AVPlayer must release its item before VLC starts")
        guard let vlc = coordinator.vlc else { return }
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 640, height: 360))
        window.isHidden = false
        defer { window.isHidden = true }
        vlc.videoView.frame = window.bounds
        window.addSubview(vlc.videoView)
        let rendered = await waitUntil(timeout: 18) { vlc.hasVideoOutput }
        XCTAssertTrue(rendered, vlc.diagnostics.reason)
        XCTAssertTrue(coordinator.diagnostics.failures.contains { $0.contains("AVPlayer") && $0.contains("Video output") })
        XCTAssertNotNil(coordinator.previousAVDiagnostics?.native?.firstAdvanceSeconds)
        XCTAssertEqual(coordinator.previousAVDiagnostics?.native?.layerAttached, false)
        XCTAssertEqual(coordinator.previousAVDiagnostics?.native?.frameProbe, "Not started")
    }

    @MainActor
    func testSystemPauseAndBackgroundAreNotStreamFailures() async {
        let coordinator = liveCoordinator("fixture.m3u8", mode: .automatic)
        defer { coordinator.stop() }
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 640, height: 360))
        let layer = AVPlayerLayer()
        layer.frame = window.bounds
        window.layer.addSublayer(layer)
        window.isHidden = false
        defer { layer.player = nil; window.isHidden = true }
        guard let av = coordinator.av else { return XCTFail("Expected AVPlayer first") }
        av.attachVideoLayer(layer)
        let started = await waitUntil(timeout: 30) { coordinator.state == .playing }
        XCTAssertTrue(started, coordinator.diagnostics.reason)

        // Pause the player directly, as the system does.
        av.player.pause()
        try? await Task.sleep(nanoseconds: 22_000_000_000)
        XCTAssertNil(coordinator.vlc, "A system pause must not switch engines")
        XCTAssertEqual(coordinator.state, .paused)
        coordinator.togglePlayback()
        let resumed = await waitUntil(timeout: 10) { coordinator.state == .playing }
        XCTAssertTrue(resumed)

        coordinator.enterBackground()
        XCTAssertNil(av.player.currentItem, "A live connection is released in the background")
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        coordinator.returnToForeground()
        let returned = await waitUntil(timeout: 30) { coordinator.state == .playing }
        XCTAssertTrue(returned, coordinator.diagnostics.reason)
        XCTAssertTrue(coordinator.av === av)
        XCTAssertTrue(coordinator.diagnostics.failures.isEmpty)
    }

    @MainActor
    func testStreamWithoutKeyframesShowsAPictureInAutomatic() async {
        final class LayerView: UIView { override class var layerClass: AnyClass { AVPlayerLayer.self } }
        let coordinator = liveCoordinator("fixture-noidr.m3u8", mode: .automatic)
        defer { coordinator.stop() }
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 640, height: 360))
        let nativeView = LayerView(frame: window.bounds)
        let container = VLCContainerView(frame: window.bounds)
        window.addSubview(nativeView)
        window.addSubview(container)
        window.isHidden = false
        defer { window.isHidden = true }
        coordinator.av?.attachVideoLayer(nativeView.layer as! AVPlayerLayer)
        let shown = await waitUntil(timeout: 45) {
            if let vlc = coordinator.vlc { container.host(vlc.videoView) }
            return coordinator.state == .playing
        }
        XCTAssertTrue(shown, coordinator.diagnostics.reason)
        // The simulator decoder differs from Apple TV hardware, so report which engine was needed.
        print("PLAYBACK_PROBE no-IDR HLS engine=\(coordinator.engineName) failures=\(coordinator.diagnostics.failures)")
    }

    @MainActor
    func testPauseKeepsTheFailureScreenAndPlayRetries() async {
        for mode in [PlaybackEngineMode.avPlayer, .vlc] {
            let coordinator = liveCoordinator("missing", mode: mode)
            let failed = await waitUntil(timeout: 45) { coordinator.state.isTerminal }
            XCTAssertTrue(failed, mode.rawValue)
            coordinator.setPlaying(false)
            XCTAssertTrue(coordinator.state.isTerminal, "\(mode.rawValue) lost its failure screen")
            coordinator.togglePlayback()
            XCTAssertEqual(coordinator.state, .preparing, mode.rawValue)
            coordinator.stop()
        }
    }

    @MainActor
    private func liveCoordinator(_ name: String, mode: PlaybackEngineMode) -> PlaybackCoordinator {
        PlaybackCoordinator(source: PlaybackSource(url: fixtureURL(name)), progressStore: nil, progressID: nil,
                            parentID: nil, title: "Live fixture", kind: "live", resumeEnabled: false, initialMode: mode)
    }

    private func fixtureURL(_ name: String) -> URL {
        URL(string: "http://127.0.0.1:18769/\(name)")!
    }

    @MainActor
    private func waitForPlayback(_ engine: AVPlayerPlaybackEngine, requireVideo: Bool,
                                 timeout: TimeInterval = 40, requireSample: Bool = true) async -> Bool {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 640, height: 360))
        let layer = AVPlayerLayer()
        layer.frame = window.bounds
        window.layer.addSublayer(layer)
        window.isHidden = false
        engine.attachVideoLayer(layer)
        defer { layer.player = nil; window.isHidden = true }
        var requestedItem: AVPlayerItem?
        return await waitUntil(timeout: timeout) {
            guard engine.state == .playing else { return false }
            if !requireVideo { return true }
            if !requireSample { return layer.isReadyForDisplay }
            if let item = engine.player.currentItem, requestedItem !== item {
                requestedItem = item
                engine.requestVideoSample()
            }
            return layer.isReadyForDisplay && engine.diagnostics.video.pixelFormat != nil
        }
    }

    @MainActor
    private func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return condition()
    }
    #endif
}
