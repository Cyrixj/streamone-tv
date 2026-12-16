# StreamOne TV premium interface

## Delivery

- Tested implementation commit `49fd9f43d68008e4a5a36d78a7540c8b70c40f48` on `feature/premium-ui`. This report and the screenshots follow in a documentation-only commit.
- [Device IPA workflow](https://github.com/Cyrixj/streamone-tv/actions/runs/49843296884) succeeded with Xcode 26.6 and tvOS 26.5 SDK.
- [Simulator workflow](https://github.com/Cyrixj/streamone-tv/actions/runs/49843296609) succeeded, including launch, UI tests and unit tests.
- Local unsigned IPA `C:\Users\Admin\Documents\Codex\2026-12-15\i-want-to-test-whether-you\outputs\StreamOneTV\ci-artifacts\premium-ui-49fd9f4\device\StreamOneTV-tvOS-unsigned.ipa`.
- SHA-256 `BE88CB6CDAAD807C079B1E0E9113E3DC14746BF366BB0DDF4E64C93FB1030310`.
- The [device validation report](https://github.com/Cyrixj/streamone-tv/actions/runs/49843296884) confirms `com.streamone.tv`, arm64 tvOS device Mach-O, zero simulator binaries, a valid `Payload/StreamOneTV.app` archive and no signing materials. The source asset catalog has no file-backed payload, so Xcode emitted no `Assets.car`. Signing and FlareStore import remain untested.
- The separate playlist-manager branch and the existing `bd9c407` stabilization IPA were preserved.

## Design and architecture

The design references were [Chillio](https://chillio.app/), its [dynamic layouts guide](https://chillio.app/blog/chillio-dynamic-layouts-guide), [personalization guide](https://chillio.app/blog/chillio-iptv-personalization-guide), [smart EPG guide](https://chillio.app/blog/chillio-smart-epg-guide) and [channel artwork guide](https://chillio.app/blog/chillio-smart-epg-channel-art). Official website imagery informed the dark palette, artwork-led hierarchy, compact browsing and guide presentation. The interface uses original SwiftUI components. No Chillio branding, code or artwork is bundled. The App Store listing could not be retrieved during research.

`StreamDesign` supplies shared colors, cards and focus styling. Home loads shelves independently from provider data and local history. Live TV uses a category sidebar, lazy channel rows or an optional grid, contextual favourites and selected-channel information. Movies and series use poster grids, metadata and episode detail navigation. Guide, grouped search and settings share the visual system. The design avoids invented programme or recommendation data. Existing playlist filtering, bounded artwork loading and AVPlayer/VLC playback remain in place.

## Session and connection security

The previous session model had no startup restoration call. It now reads the saved Keychain credentials, authenticates automatically and restores the selected startup section. Temporary failures retain credentials and offer retry. Definitive authentication failures allow the user to correct the login. Existing local favourites and history remain available through their stores.

HTTP consent is stored in `UserDefaults` per normalized server address, keyed by a SHA-256 digest. A previously unacknowledged HTTP server requires consent once, including when restoring an older saved login. Subsequent launches reconnect without another warning. HTTPS retains normal certificate verification. Connection security remains visible in Settings.

Keychain persistence across normal launches depends on the app identity and Keychain access. External signing, changes to entitlements or reinstalling can affect access. Test the actual signed update on the Apple TV. Catalogue caches are process-local. Startup requires successful authentication before displaying the library, and offline startup does not restore a disk catalogue.

## Playback and remote

The fullscreen view uses the existing AVPlayer and VLC engines. Controls hide after four seconds. Channel banners appear briefly after switching, and programme information and channel selection have separate overlays. Engine-reported state drives buffering indicators. Seek controls appear for seekable on-demand streams. Diagnostics and track selection remain accessible from controls.

SwiftUI move, play/pause and exit commands provide the remote bindings. Up and down switch within the current ordered browsing context, left opens channels, and right opens programme information. Switching skips unavailable entries, cancels pending switches and stops the old engine before starting another. Overlay focus is allowed to navigate normally. Apple documents [tvOS remote interactions](https://developer.apple.com/documentation/avfoundation/supporting-remote-interactions-in-tvos) and [SwiftUI move commands](https://developer.apple.com/documentation/swiftui/view/onmovecommand(perform:)). Physical Siri Remote behavior requires device testing.

## Validation and performance

The final simulator run passed 51 unit tests and 9 UI tests with zero failures. The simulator launched the app and remained running. UI coverage included login fields, category and detail navigation, Siri Remote switching and overlays, VLC playback, playlist synchronization and screenshot capture. Unit coverage included session restoration, HTTP consent, temporary failures, startup selection, local data and navigation bounds.

Generated loopback media played with AVPlayer and VLC. AVPlayer exercised HLS, MP4, fallback and 4K fixtures. VLC advanced with video output for the MKV fixture. The automatic AVPlayer-to-VLC failure switch passed. Physical provider streams and physical Siri Remote input remain unverified.

The first simulator test run exposed test-state leakage and a visible fullscreen focus highlight. The subsequent run passed after isolating test preferences and correcting the playback surface. The screenshot review also prompted changes to media shelves, search and settings.

### Simulator screenshots

The following images were captured on the tvOS simulator with original synthetic artwork and loopback test media. All ten were visually reviewed at 1920 × 1080. A physical 4K display has not been checked.

| Screen | Screenshot |
| --- | --- |
| Home | [Home](docs/screenshots/premium-ui/StreamOneTV-Home.png) |
| Live TV | [Live TV](docs/screenshots/premium-ui/StreamOneTV-LiveTV.png) |
| Fullscreen playback | [Fullscreen playback](docs/screenshots/premium-ui/StreamOneTV-FullscreenPlayback.png) |
| Movies | [Movies](docs/screenshots/premium-ui/StreamOneTV-Movies.png) |
| Movie details | [Movie details](docs/screenshots/premium-ui/StreamOneTV-MovieDetails.png) |
| Series | [Series](docs/screenshots/premium-ui/StreamOneTV-Series.png) |
| Series details | [Series details](docs/screenshots/premium-ui/StreamOneTV-SeriesDetails.png) |
| TV Guide | [TV Guide](docs/screenshots/premium-ui/StreamOneTV-TVGuide.png) |
| Search | [Search](docs/screenshots/premium-ui/StreamOneTV-Search.png) |
| Settings | [Settings](docs/screenshots/premium-ui/StreamOneTV-Settings.png) |

### Synthetic performance

The [successful simulator run](https://github.com/Cyrixj/streamone-tv/actions/runs/49843296609) reported the following debug-test measurements. RSS is process-wide and includes other allocations.

| Live channels | Decode | Index | Filter | Process RSS |
| ---: | ---: | ---: | ---: | ---: |
| 30,000 | 1.224 s | 0.253 s | 0.009 s | 235,336 KiB |
| 60,000 | 2.252 s | 0.856 s | 0.047 s | 245,772 KiB |
| 100,000 | 3.643 s | 0.871 s | 0.033 s | 260,644 KiB |

The maximum main-actor heartbeat gap was 0.019 s. Decoding 60,000 movies and 60,000 series took 6.229 s and 1.262 s respectively. The same-run 30,000-channel comparison measured 2.279 s for the reconstructed previous index and 0.202 s for the current index. Filtering took 0.047 s and 0.016 s respectively.

The Windows companion build and unit and Edge browser integration checks passed on this host. Its 100,000-item upload and persistence check took 149 ms. This is a companion-service measurement, not a tvOS performance measurement.

Historical `bd9c407` simulator measurements in `STABILIZATION_REPORT.md` recorded 30,000 / 60,000 / 100,000 channel decode times of 1.614 / 2.586 / 6.195 s, index times of 0.395 / 0.544 / 1.269 s, and filter times of 0.011 / 0.038 / 0.029 s. Historical RSS was 171,860 / 182,080 / 197,240 KiB. These were separate runs with different process allocations, so differences do not establish a device performance improvement. The actual 57,637-channel provider library has not been measured.

## Physical Apple TV checklist

1. Keep the working `bd9c407` IPA available for recovery. Import the new unsigned IPA into FlareStore and check signing and installation.
2. Connect an authorized provider, acknowledge HTTP once if applicable, then relaunch and restart the Apple TV. Confirm automatic restoration, favourites and history.
3. Test a temporary network outage, recovery and a changed HTTP server address. Confirm HTTPS verification remains enabled.
4. Check Live TV channel order, favourites and custom groups. Test rapid up/down, left/right overlays, Select, Back and Play/Pause with the physical Siri Remote.
5. Check AVPlayer and VLC with authorized streams, track selection, buffering disappearance, connection limits and recovery after a failed stream.
6. Review Home, movie and series details, episode navigation, guide, search and Settings on the television. Test the full 57,637-channel library for focus, scrolling and responsiveness.
7. Verify Keychain access after a signed update and after reinstalling if that is part of the intended deployment. Retain the previous build if the signing identity changes.
