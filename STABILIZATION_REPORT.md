# StreamOne TV stabilization report

## Scope and recovery

The recovery checkpoint is the published tag `checkpoint/stabilization-a540648`, pointing to `a540648`. The bundle identifier remains `com.streamone.tv`. Keychain storage and the unsigned device build remain in place.

The reported provider was not accessed. No provider credentials or copyrighted streams were used. The findings below distinguish defects visible in the previous source from behavior measured on a simulator.

## Playback findings and repairs

- The previous live URL builder always generated a raw `.ts` URL when no direct URL was present. The player was only started after the item became ready. A stalled notification immediately scheduled a retry, even if the item could recover.
- The previous status handling could present a pause during startup, and failure callbacks could act on a replaced item. There was no bounded startup watchdog or useful on-device error information.
- Live playback now uses the provider's advertised output formats when available, prefers HLS, and tries direct and transport-stream URLs sequentially. Movie and episode paths use the media identifiers and container extensions. Episode IDs take precedence over alternate stream IDs. Catalogue URLs remain available when detail responses omit their original container or direct URL.
- AVPlayer is started on installation, observes item failure and time-control status, and ignores stale callbacks. A watchdog handles startup and prolonged stalls. Format and engine changes stop the previous player before opening another connection.
- Diagnostics on the playback screen show engine, format, state, buffering, attempts, startup time, sanitized error domain and code, and HTTP status when exposed by AVFoundation. Reasons are fixed messages and do not contain URLs or credentials.

These source defects explain plausible failure modes. The exact cause of the user's provider failure remains unconfirmed until the new build is tested on the physical Apple TV.

## Engines and formats

Automatic mode starts with AVPlayer and switches to VLC after AVPlayer exhausts the available candidates. Diagnostics also offers manual engine and format selection. VLC provides track selection, pause and seeking where supported. Both engines save account-scoped progress.

The official [TVVLCKit release](https://download.videolan.org/cocoapods/prod/TVVLCKit-3.7.2-3e42ae47-79128878.tar.xz) is pinned by SHA-256. Its XCFramework declares an ARM64 tvOS device slice and an ARM64/x86_64 tvOS simulator slice. The device binary uses the legacy tvOS load command, so the IPA validator checks its ARM64 architecture, XCFramework device metadata and UUID against the pinned slice. The app and other binaries must have the tvOS device platform load command.

The release filename identifies [VLCKit revision 3e42ae47](https://github.com/videolan/vlckit/commit/3e42ae4786d74be5a7387e01824733cbd4b294c3) and [VLC revision 79128878](https://github.com/videolan/vlc/commit/79128878ddb2c280bbb6c89c76a46b31a80ade1c). The official archive contains the license text.

TVVLCKit/libVLC is a dynamic framework. Its LGPL license and [third-party notices](ThirdPartyNotices.md) are included in the app. See the notices for source links and distribution considerations. The adapter requests automatic hardware decoding. Hardware use, codec-specific audio output, subtitle rendering and external signing have not been verified on a physical Apple TV.

Apple documents AVPlayer support for HLS and file-based media. Its [HLS authoring specification](https://developer.apple.com/streaming/hls-authoring-specification-for-apple-devices.html) describes supported codecs and containers. Raw TS and MKV are not assumed to work in AVPlayer. VLC is intended to cover more containers and codecs, including common H.264, HEVC, AAC, AC-3 and subtitle formats. Actual support depends on the stream, codec profile, device and framework build.

[MPVKit](https://github.com/mpvkit/MPVKit) also lists tvOS, but its maintainers describe limited maintenance and its player integration requires additional rendering work. TVVLCKit was chosen because the official archive provides explicit tvOS slices and a native video surface.

## Library and navigation repairs

- The previous live index built a posting list for every distinct three-character fragment of every channel name. The new index retains category positions, IDs and normalized names. Search is debounced and runs off the main actor.
- Live, movie, series and search results are paged into groups of at most 150. Lazy lists and grids render the current page. Category changes reuse the index. Artwork requests are deduplicated, limited to four concurrent downloads, downsampled to 420 pixels and stored in bounded memory and disk caches.
- Movie and series selection opens a dedicated detail destination. Season and episode controls use explicit focus bindings. Returning to the library restores the selected item where possible.
- Live-channel preview is debounced. EPG requests are cancelled when selection changes and suspended during playback. Now and next use actual time intervals, server time zones when provided, and base64 text decoding. Missing data shows an unavailable state.

## Simulator measurements

Measurements below are synthetic debug-build measurements on a GitHub-hosted Apple TV simulator. RSS is process-wide and includes other allocations. It is not an isolated index allocation or a device measurement.

The [successful simulator run](https://github.com/Cyrixj/streamone-tv/actions/runs/49795082549) tested commit bd9c407 on the GitHub-hosted Intel macOS runner with Xcode 26.6. The suite passed 40 unit tests and 5 UI tests.

| Live channels | Decode | Index | Filter | Process RSS |
| ---: | ---: | ---: | ---: | ---: |
| 30,000 | 1.614 s | 0.395 s | 0.011 s | 171,860 KiB |
| 60,000 | 2.586 s | 0.544 s | 0.038 s | 182,080 KiB |
| 100,000 | 6.195 s | 1.269 s | 0.029 s | 197,240 KiB |

The maximum main-actor heartbeat gap during the background benchmarks was 0.091 s. Decoding 60,000 movies took 3.623 s and 60,000 series took 1.617 s.

A same-run comparison on 30,000 channels measured the reconstructed previous index at 4.848 s and the new index at 0.230 s. Filtering took 0.022 s and 0.014 s respectively. The shared decode took 1.102 s. Process RSS at the two measurement points was 163,720 KiB and 163,772 KiB. Allocator retention makes those values unsuitable for comparing isolated index memory. No before-and-after decode comparison was measured.

## Actual playback tests

The workflow generated original H.264/AAC and 4K HEVC/AAC media and served it locally to the simulator. The AVPlayer tests required advancing playback and a decoded video frame. The HLS test selected an audio rendition, and the MP4 tests checked audio tracks. The suite also tested a redirect, a failed URL followed by fallback, switching items, stopping and automatic engine selection.

| Fixture | Observed result |
| --- | --- |
| HLS and MP4 | AVPlayer advanced with video frames. Audio rendition or track was present and selected where applicable. |
| Raw MPEG-TS | The tested AVPlayer path fell back to HLS, which advanced. |
| MKV | The tested AVPlayer path fell back to HLS. VLC separately advanced the MKV fixture and reported video output. |
| 4K HEVC MP4 | AVPlayer advanced the original fixture and reported 3840-pixel video width. |

These tests do not establish audible speaker output, hardware decoding or universal support for any codec. AC-3, E-AC-3, DTS, subtitle rendering, encrypted media and provider-specific redirects were not verified. The app does not implement DRM licensing.

## Validation and IPA

The [device IPA workflow](https://github.com/Cyrixj/streamone-tv/actions/runs/49795082374) passed for commit bd9c407. The tvOS 26.5 build produced an ARM64 app and embedded ARM64 TVVLCKit framework. The validator found no simulator binaries or signing material. The IPA passed its CRC check.

The downloaded file is [StreamOneTV-tvOS-unsigned.ipa](ci-artifacts/bd9c407/device/StreamOneTV-tvOS-unsigned.ipa), under the local workspace at

    C:\Users\Admin\Documents\Codex\2026-12-15\i-want-to-test-whether-you\outputs\StreamOneTV\ci-artifacts\bd9c407\device\StreamOneTV-tvOS-unsigned.ipa

Its size is 16,120,122 bytes. SHA-256 is `B809203B0765A882C49DE3E62F3D528D8E92814BA3411F5F28A022656ADE5720`. A local ZIP check confirmed the CRC and found no embedded code signatures in either Mach-O image. The [device build report](ci-artifacts/bd9c407/device-report/StreamOneTV-tvOS-device-build-report.txt) is also available locally. These downloaded artifacts are ignored by Git.

The IPA is unsigned. The package validator checks the bundle identifier, executable, device architecture and platform, embedded framework, license, archive CRC and absence of signing material. The existing source asset catalog has no file-backed artwork, so Xcode may emit no `Assets.car`. FlareStore import and signing have not been tested.

## Physical Apple TV verification

1. Import the unsigned IPA into the existing FlareStore setup and install it using the existing device certificate.
2. Connect to your authorized provider. Try one live channel, one movie and one series episode. Check a 4K item separately.
3. Open **Diagnostics** if playback fails. Record the engine, format, state, HTTP status if present, error domain and code, attempt count and fixed failure reason. Do not share credentials or URLs.
4. Try **Automatic**, **AVPlayer** and **VLC** individually, then try another format if offered. Check audio, subtitles and channel switching.
5. Browse categories, scroll channels, open movie and series details, change seasons and return from playback. Check now/next and record any missing programme data or delays.

Physical playback, audible output, provider-specific behavior, hardware decoding, FlareStore compatibility and real-device responsiveness remain unverified.
