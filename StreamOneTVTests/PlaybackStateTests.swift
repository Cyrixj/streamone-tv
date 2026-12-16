import XCTest
import AVFoundation
import CoreVideo
import UIKit
@testable import StreamOneTV

final class PlaybackStateTests: XCTestCase {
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
        for name in ["fixture.ts", "fixture.mkv", "fixture-4k.mp4"] {
            let engine = AVPlayerPlaybackEngine(source: PlaybackSource(urls: [fixtureURL(name), fixtureURL("fixture.m3u8")]))
            let advanced = await waitForPlayback(engine, requireVideo: true, timeout: 70)
            XCTAssertTrue(advanced, "\(name) and its HLS fallback both failed.")
            let usedOriginal = engine.candidateIndex == 0
            let outcome = advanced ? (usedOriginal ? "original advanced" : "HLS fallback advanced") : "no playback advanced"
            print("PLAYBACK_PROBE \(name) \(outcome)")
            if name == "fixture-4k.mp4", usedOriginal, let item = engine.player.currentItem {
                let tracks = try? await item.asset.loadTracks(withMediaType: .video)
                let size = try? await tracks?.first?.load(.naturalSize)
                XCTAssertGreaterThanOrEqual(size?.width ?? 0, 3840)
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
        XCTAssertTrue(vlc.hasVideoOutput, "VLC did not create a video output.")
        print("PLAYBACK_PROBE VLC MKV timeAdvanced=\(vlc.playbackSeconds > 0.6) videoOutput=\(vlc.hasVideoOutput)")
        coordinator.selectMode(.avPlayer, persist: false)
        XCTAssertNil(coordinator.vlc)
        XCTAssertNotNil(coordinator.av)
    }

    @MainActor
    func testAutomaticEngineSwitchesAfterAVPlayerFailure() async {
        let coordinator = PlaybackCoordinator(
            source: PlaybackSource(url: fixtureURL("missing")), progressStore: nil,
            progressID: nil, parentID: nil, title: "Missing fixture", kind: "live", resumeEnabled: false,
            initialMode: .automatic
        )
        defer { coordinator.stop() }
        let deadline = Date().addingTimeInterval(40)
        while coordinator.vlc == nil && Date() < deadline {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTAssertNotNil(coordinator.vlc, "Automatic playback did not switch to VLC.")
    }

    private func fixtureURL(_ name: String) -> URL {
        URL(string: "http://127.0.0.1:18769/\(name)")!
    }

    @MainActor
    private func waitForPlayback(_ engine: AVPlayerPlaybackEngine, requireVideo: Bool, timeout: TimeInterval = 40) async -> Bool {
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
                if time.seconds.isFinite, time.seconds > 0.6, sawFrame || !requireVideo { return true }
            }
            if case .failed = engine.state { return false }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return false
    }
    #endif
}
