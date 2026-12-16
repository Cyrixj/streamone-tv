# StreamOne TV 4K playback investigation

## Findings

The reported Apple TV 4K (3rd generation) symptom is advancing audio with a completely black picture on some 4K channels. The stable source declared success as soon as AVPlayer reported a playing rate or its clock advanced. VLC declared success when its clock advanced. Neither decision required a decoded video frame or a working renderer. That defect also kept Automatic mode from trying VLC after a video-only failure in AVPlayer.

The generated damaged MP4 reproduced the false success in the first implementation of the detector. In the simulator, AVPlayerLayer reported display readiness while VideoToolbox repeatedly rejected video samples. Requiring a decoded pixel buffer as well as layer readiness made the damaged-stream regression pass. The malformed fixture demonstrates the failure mode without identifying the cause of the provider's 4K stream. [Reproduction](https://github.com/Cyrixj/streamone-tv/actions/runs/49917173945/attempts/2) · [Decoded-frame regression result](https://github.com/Cyrixj/streamone-tv/actions/runs/49923483099)

The split audio/video HLS fixture exposed a separate VLC reporting inconsistency. The renderer counted 399 displayed pictures while the player's separate video output query still returned false. The detector uses newly displayed pictures and an attached drawable as evidence of presentation. [VLC HLS reproduction](https://github.com/Cyrixj/streamone-tv/actions/runs/49922034265)

Apple specifies 2160p60 HEVC Main 10 for HDR10, HDR10+ and HLG on this model, plus Dolby Vision Profile 5. Those capabilities depend on the actual codec, profile, level, container and signal. Apple's HLS authoring rules specify fragmented MP4 for HEVC. A provider's raw HEVC transport stream and its HLS rendition may behave differently. The provider stream has not been reproduced here, so evidence does not yet distinguish a stream-format issue from a decoder, renderer or display-chain issue. [Apple TV specifications](https://support.apple.com/en-gb/111839) · [Apple HLS authoring specification](https://developer.apple.com/streaming/hls-authoring-specification-for-apple-devices.html)

The app uses pinned TVVLCKit 3.7.2, VLCKit revision `3e42ae47` and libVLC revision `79128878`. The device framework contains VideoToolbox and avcodec components. Its public API exposes tracks, video output and separate decode, display and loss counters. It does not report which decoder backend was actually used per stream. The pinned stop patch serializes replacement inputs on a single player and joins the input worker when the native player is released. [Pinned VLCMedia API](https://raw.githubusercontent.com/videolan/vlckit/3e42ae4786d74be5a7387e01824733cbd4b294c3/Headers/Public/VLCMedia.h) · [Pinned stop patch](https://github.com/videolan/vlckit/blob/3e42ae4786d74be5a7387e01824733cbd4b294c3/libvlc/patches/0024-lib-media_player-add-stop-set_media-async-support.patch)

## Playback behavior

- AVPlayer uses the fullscreen `AVPlayerLayer` readiness signal and one decoded frame sampled by an item-scoped video output. The probe does not request a specific pixel format and leaves normal rendering enabled. A decoded frame without a ready display is recorded separately from an unconfirmed decoder result. [AVPlayerLayer readiness](https://developer.apple.com/documentation/avfoundation/avplayerlayer) · [AVPlayerItemVideoOutput](https://developer.apple.com/documentation/avfoundation/avplayeritemvideooutput)
- VLC requires an attached drawable and an increasing displayed-picture counter. The output query and video size remain diagnostic signals. Decoded and lost pictures are recorded separately where VLC returns statistics. The detector accepts frame counters even when an adaptive demuxer leaves the parent's byte counters empty.
- A stream with an audio track and no identified video track can play as audio-only after a short period of consistent track evidence. Evidence of a video track persists for the attempt. Unknown track layout is recorded separately.
- Playback with no confirmed picture gets a 12-second allowance measured in advancing media time. Pauses, stalls and single large seeks do not consume that allowance all at once. The existing no-progress timeout is separate.
- Automatic mode tries AVPlayer and its supplied source candidates first. It releases the AVPlayer item before trying VLC and its candidates. The sequence is bounded. Each channel change or explicit retry starts a new sequence. Manual AVPlayer and VLC choices remain available in the existing playback options. Decoder selection remains automatic within each engine.
- Diagnostics lists track availability, video readiness, available format metadata, counters and a short history of failed attempts. Codec, profile, bit depth and HDR fields depend on the metadata the engine exposes. Unavailable fields are labeled. Error text uses app-defined reasons and allowlisted error domains and codes. The UI never includes the playback URL or provider credentials.
- The normal fullscreen playback overlay still hides routine connecting and buffering messages. The terminal failure screen provides a Diagnostics button.

## Validation

The original local fixtures cover H.264 at 720p and 1080p, HEVC at 1080p, 2160p HEVC Main and Main 10, HDR10 and HLG, HLS/fragmented MP4 and MPEG-TS. FFprobe validated codec, pixel format, profile and HDR transfer signals. The local FFmpeg software decoder produced 96 video frames for each of the nine HD and 4K fixtures. The damaged MP4 declares H.264 and supplies zero decodable video frames and 938 decodable AAC frames. The audio-only fixture declares AAC without a video track. The generated media contains no provider data.

The complete simulator workflow at `95ee651` built, installed and launched the app. All 58 unit tests and 12 UI tests passed. The UI tests checked the VLC HLS picture in a simulator screenshot, immediate Live TV switching, interactive menu navigation, hidden routine buffering text, and access to Diagnostics after failure. The suite also covered movie and series navigation, restored login, HTTP acknowledgement, search, playlist synchronization and generated libraries of up to 100,000 channels. [Simulator workflow](https://github.com/Cyrixj/streamone-tv/actions/runs/49926656894)

| Playback check | Observed simulator result |
| --- | --- |
| AVPlayer direct rendering | 720p and 1080p H.264 MP4, 1080p HEVC MP4, 2160p HEVC Main and Main 10 MP4, 2160p HDR10 MP4 and 2160p HLG MP4. Each provided a decoded sample and a ready display layer. |
| AVPlayer alternate format | Raw H.264 TS, MKV, 2160p Main 10 TS and 2160p HDR10 HLS used the 360p H.264 HLS fallback. Direct rendering of those inputs was unavailable in this run. |
| VLC direct rendering | Split HLS, 1080p HEVC MP4, 2160p HEVC Main MP4 and 2160p Main 10 TS reported displayed pictures. The UI test also detected the HLS test pattern onscreen. |
| Damaged video and audio-only | AVPlayer flagged the malformed fixture as a video track with no decoded video observed. Both engines accepted the declared audio-only fixture. |
| Automatic recovery | The playback clock advanced without an AVPlayer display surface. The coordinator released the AVPlayer item, then VLC displayed video from the generated source. |

The source branch is `fix/4k-playback`, based on `d9ed560`. The device workflow built commit `95ee651` with tvOS SDK 26.5 for the generic tvOS device destination. The 16,701,844-byte IPA passed Payload layout, ZIP CRC, bundle ID `com.streamone.tv`, ARM64 tvOS Mach-O, VLC framework and signing-file checks. [Device workflow](https://github.com/Cyrixj/streamone-tv/actions/runs/49926655711)

The IPA is saved at `C:\Users\Admin\Documents\Codex\2026-12-15\i-want-to-test-whether-you\outputs\StreamOneTV\ci-artifacts\4k-playback-95ee651\device\StreamOneTV-tvOS-unsigned.ipa`. SHA-256 is `7647E441DAC563DD08898CE349006B52A7A9C5C7B5A304374639805F2BBE70C4`. The adjacent `report` directory contains the Actions package report.

The previous physical build stays at tag `v0.3.0-glass-stable` and in its original artifact directory. Its local SHA-256 still matches the stable release record. Playlist Manager history is carried through the branch base.

## Physical Apple TV checklist

1. Import and sign the new unsigned device IPA with your existing FlareStore setup. Keep the stable IPA available for rollback.
2. Begin in Automatic mode. Test a normal HD channel, a Full HD channel and one 4K channel that previously had audio with a black picture. Allow the bounded fallback to finish and note whether a picture appears and which engine produced it.
3. Open playback controls with Select and choose Options. If playback has stopped with an error, choose Diagnostics there. Record the engine, format, video and audio codecs, resolution, profile, bit depth, HDR signal, track availability, video readiness, available counters and attempt history. Also record whether audio played, the tvOS version and your display's Match Dynamic Range and Match Frame Rate settings. Crop screenshots to the diagnostics panel and keep provider details private.
4. Try the failing channel once with manual AVPlayer and once with manual VLC. Record whether each mode produces a picture, then return to Automatic.
5. Check Up and Down immediately after opening Live TV and after closing an interactive menu. Verify movie and series playback and confirm that routine buffering text stays hidden.

The simulator verifies decoded frames and renderer signals. The 4K fixtures are short 12 fps clips, and the suite includes no Dolby Vision fixture. Physical hardware decoding, HDR or Dolby Vision output, the reported provider channel and FlareStore import of this IPA still require device testing.
