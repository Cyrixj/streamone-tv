import XCTest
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
}
