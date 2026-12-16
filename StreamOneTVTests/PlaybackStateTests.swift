import XCTest
import AVFoundation
import CoreVideo
import UIKit
@testable import StreamOneTV

final class PlaybackStateTests: XCTestCase {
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
        XCTAssertNotNil(coordinator.av)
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
    func testDamagedVideoDoesNotCountAsAudioOnlySuccess() async {
        let av = AVPlayerPlaybackEngine(source: PlaybackSource(url: fixtureURL("fixture-damaged.mp4")),
                                        automaticallyRetry: false)
        defer { av.stop() }
        let layer = AVPlayerLayer()
        av.attachVideoLayer(layer)
        var reportedPlaying = false
        let failed = await waitUntil(timeout: 32) {
            if av.state == .playing { reportedPlaying = true }
            if case .failed = av.state { return true }
            return false
        }
        XCTAssertFalse(reportedPlaying)
        XCTAssertTrue(failed, av.diagnostics.reason)
        XCTAssertFalse(av.diagnostics.failures.isEmpty)
        print("PLAYBACK_PROBE damaged video \(av.diagnostics.reason)")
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
        let switched = await waitUntil(timeout: 24) { coordinator.vlc != nil }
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
    }

    private func fixtureURL(_ name: String) -> URL {
        URL(string: "http://127.0.0.1:18769/\(name)")!
    }

    @MainActor
    private func waitForPlayback(_ engine: AVPlayerPlaybackEngine, requireVideo: Bool, timeout: TimeInterval = 40) async -> Bool {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 640, height: 360))
        let layer = AVPlayerLayer()
        layer.frame = window.bounds
        window.layer.addSublayer(layer)
        window.isHidden = false
        engine.attachVideoLayer(layer)
        defer { layer.player = nil; window.isHidden = true }
        let deadline = Date().addingTimeInterval(timeout)
        var attached: AVPlayerItem?
        var output: AVPlayerItemVideoOutput?
        var sawFrame = false
        while Date() < deadline {
            if let item = engine.player.currentItem, item !== attached {
                let newOutput = AVPlayerItemVideoOutput(pixelBufferAttributes: [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
                ])
                item.add(newOutput)
                attached = item
                output = newOutput
                sawFrame = false
            }
            if let item = attached, let output, engine.player.currentItem === item {
                let time = item.currentTime()
                if output.hasNewPixelBuffer(forItemTime: time),
                   output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil) != nil {
                    sawFrame = true
                }
                if requireVideo, sawFrame, layer.isReadyForDisplay, engine.state == .playing { return true }
                if !requireVideo, engine.state == .playing { return true }
            }
            if case .failed = engine.state { return false }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return false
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
