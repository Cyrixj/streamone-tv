# StreamOne TV AVPlayer investigation

## Physical Apple TV results

The user tested the IPA from `8f1b48b` on their Apple TV 4K (3rd generation). The previously working HD and Full HD channels, the previously problematic 1080p MPEG-TS channel, and the previously failing 4K channel all played successfully. The stable release tag `v0.4.0-playback-stable` points to that tested commit.

The report did not identify the engine that rendered each channel or confirm HDR output. The original cause of the provider-specific failure remains undetermined.

## Confirmed findings

- Stable `8220903` treated a playing rate or advancing clock as success. The 4K diagnostic build `95ee651` required both native layer readiness and an `AVPlayerItemVideoOutput` sample, then fell back after 12 seconds of advancing media without both. A sample describes output available from that tap at the requested time. Its absence cannot establish that the fullscreen layer has no picture. The damaged simulator fixture also showed the opposite limitation, with layer readiness alongside decoder errors. [AVPlayerLayer](https://developer.apple.com/documentation/avfoundation/avplayerlayer/isreadyfordisplay) · [AVPlayerItemVideoOutput](https://developer.apple.com/documentation/avfoundation/avplayeritemvideooutput)
- The old stall notification could replace the 25-second startup timer with a 15-second timeout. Waiting and stall notifications could also restart that timer. The code now uses one clock per item, with deadlines based on sustained lack of progress.
- The earlier simulator run could decode H.264 and HEVC from compatible MP4 files. Raw TS, MKV and the generated 4K HDR10 HLS fixture needed an alternate AVPlayer source. HLS using H.264 TS **segments** worked. A raw TS endpoint is a different input. Apple specifies fragmented MP4 for HEVC within HLS. [4K baseline simulator](https://github.com/Cyrixj/streamone-tv/actions/runs/49926656894) · [Apple HLS authoring specification](https://developer.apple.com/streaming/hls-authoring-specification-for-apple-devices.html)
- The Audio menu previously implemented Auto by passing a nil selection, which deselects that group. It now restores AVFoundation's automatic selection. [Media selection API](https://developer.apple.com/documentation/avfoundation/avplayeritem/selectmediaoptionautomatically(in:))

## Changes and limitations

AVPlayer uses the attached layer plus an advancing clock for native playback. An optional, non-suppressing frame probe runs briefly if the layer stays unready or when Diagnostics opens. A missing sample is reported as unverified. Explicit AVFoundation failures and sustained lack of progress still fail an attempt. Advancing playback with no ready layer has a separate 18-second allowance. Startup and rebuffering have 32- and 20-second no-progress allowances.

Automatic routing prefers HLS, MP4 and opaque URLs, including extensionless redirects. URLs labeled raw TS or Matroska/WebM go to VLC when they are the only candidates. Their suffix is a hint. Manual AVPlayer mode and the format buttons allow a deliberate test. Each native attempt creates one AVURLAsset and one AVPlayerItem. AVFoundation handles redirects, media identification and adaptive buffering without application preflight requests, forced MIME types, custom headers or shorter buffering settings. Available/enabled track counts are recorded without overriding native video selection. [Buffering API](https://developer.apple.com/documentation/avfoundation/avplayeritem/preferredforwardbufferduration)

Diagnostics now has an opaque fullscreen panel, a fixed Done button and focusable scrolling rows. It shows item and layer timing, formats and tracks, allowlisted error domains and numeric codes, the underlying error chain, and numeric access-log measurements. It omits stream URLs, response headers, addresses, session identifiers and unrestricted error descriptions. The last native attempt remains accessible after VLC takes over.

The earlier device report described decoded VLC video without picture presentation, including 1080p H.264 raw TS. The successful Chillio MPV/Metal comparison showed that the stream could display through another pipeline. The comparison and the successful tests on `8f1b48b` leave the original container, HTTP, decoder or output cause unresolved. VLC in Chillio remains untested. When a ready layer supplies no sample, this build keeps native playback active and labels the picture evidence accordingly.

## Build and IPA

The complete simulator workflow at `8f1b48b` built, installed and launched StreamOneTV. All 63 unit tests and 12 UI tests passed. Tests verified Full HD playback without a frame sample, safe diagnostic fields, skipped raw containers, fallback, channel switching, and remote scrolling to the end of the failure diagnostics. AVPlayer rendered 720p and 1080p H.264, 1080p HEVC, and 2160p HEVC Main, Main 10, HDR10 and HLG MP4 directly. The generated 4K HDR10 HLS used the 360p H.264 HLS fallback in AVPlayer. VLC displayed the Main 10 transport-stream fixture and the split HLS fixture. The damaged MP4 was labeled “Native layer ready · frame sample unverified.” [Full simulator run](https://github.com/Cyrixj/streamone-tv/actions/runs/50134154143)

Commit `8f1b48b` built for ARM64 tvOS using the tvOS 26.5 SDK. The unsigned package passed the workflow and independent local checks for the bundle ID `com.streamone.tv`, ZIP integrity, ARM64 binaries, and absence of signing files. [Device workflow](https://github.com/Cyrixj/streamone-tv/actions/runs/50134155659)

`C:\Users\Admin\Documents\Codex\2026-12-15\i-want-to-test-whether-you\outputs\StreamOneTV\ci-artifacts\avplayer-compatibility-8f1b48b\device\StreamOneTV-tvOS-unsigned.ipa`

SHA-256 `5627174A9E3FEC6B51F078A5A1F64D8D94B295B5A3A954490A93CCA5B91ECEE9`. The local hashes for both the stable and 4K diagnostic IPAs also match their original records.

The byte-for-byte release copy and its `SHA256SUMS` are in `ci-artifacts/releases/v0.4.0-playback-stable/` in the original workspace.

## Physical regression checklist

1. Install the unsigned device IPA with the existing FlareStore setup. Keep the stable and 4K diagnostic IPAs for comparison.
2. In Automatic, test a previously working HD channel, a Full HD channel, the 1080p MPEG-TS channel and an affected 4K channel. Record whether a picture appears and whether audio starts first. Check immediate channel switching.
3. For any failure or black picture, open Diagnostics through Options or the failure screen. Capture the engine, format, layer and sample status, item and underlying error codes, access-log figures and attempt history. Check manual AVPlayer and VLC once on the same channel if both are available. Include the tvOS version and actual picture result without sending any provider URL or credentials.
