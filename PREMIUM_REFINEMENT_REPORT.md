# Premium refinement report

## Source and scope

The physically tested baseline was `49fd9f4`. The branch began at `8635c3d`, which documented that build. The final application changes are at `905374c` on `feature/premium-refinement`. The final tested revision is `8220903`, which changes only the native-keyboard UI test after `905374c`.

The earlier IPA remains in the original workspace at `ci-artifacts/premium-ui-49fd9f4/device/StreamOneTV-tvOS-unsigned.ipa`. The playlist-manager branch and files were preserved. Nothing was merged into `main`, and no billing settings were changed.

## Appearance

Cinematic Glass is the default. Adaptive Glass is available in Settings → Appearance. The selection is stored in `AppStorage` and applied through a shared palette across the app and playback overlays. Adaptive Glass samples a downscaled image, caches up to 128 colors, delays sampling after selection changes and uses a neutral slate fallback when artwork is unavailable.

The centered navigation capsule follows Home, Live TV, Movies, Series, Guide, Search, Settings. It uses native SwiftUI glass on tvOS 26 and a material fallback on older supported versions. Focus transitions and the capsule respect Reduce Motion and Reduce Transparency.

Live TV opens in a two-column layout with a category sidebar and lazy channel rows. Rows retain logos, subtitles and favourites. Recently Added uses provider dates when available. Home blends available backdrop artwork into a larger feature while preserving history and Continue Watching. Missing artwork uses title-based placeholders. The design uses original components and generated test artwork.

## Search and remote control

Search uses a focused SwiftUI text field with the native tvOS keyboard, automatic debounced results, recent searches and content filters. Details open on a separate screen. The persistent bottom panel was removed. The existing search index remains in use.

The previous playback screen opened with interactive controls and focused the first control, so Up and Down moved through the overlay until it timed out. Playback now opens in fullscreen. The temporary information banner is non-interactive and permits channel switching. Select opens controls, Left opens channels, Right opens programme information, and Back closes the active menu immediately. Each channel switch releases the previous playback engine before starting the next. The explicit interaction state prevents menu navigation from also switching channels.

Routine preparing and buffering messages are hidden in fullscreen playback. Recovery and diagnostics remain available. AVPlayer and VLC waiting states are reported as buffering after a short period without playhead advancement. Genuine failures and end-of-playback actions remain visible.

## Builds and tests

| Workflow | Result |
| --- | --- |
| [Simulator build and complete tests](https://github.com/Cyrixj/streamone-tv/actions/runs/49897576870) | Passed at `8220903`. The simulator booted, installed and launched the app. 54 unit tests and 11 UI tests passed with zero failures. |
| [Unsigned device IPA](https://github.com/Cyrixj/streamone-tv/actions/runs/49897576855) | Passed at `8220903`. The generic tvOS device build and package validation succeeded with signing disabled. |
| [4K visual review](https://github.com/Cyrixj/streamone-tv/actions/runs/49891827407) | Passed at `905374c`. The workflow verified 28 screenshots at 3840 × 2160. The application code is identical to `8220903`. |

The simulator tests cover theme defaults and persistence, navigation order, the native search keyboard and filters, Live TV switching during the banner, rapid switching, menu navigation and return to fullscreen, movie and series navigation, guide data, login restoration and HTTP acknowledgement. Generated loopback media exercised AVPlayer and VLC playback. The successful simulator run also produced 28 screenshots at 1920 × 1080.

The device report confirms tvOS 26.5, ARM64 device Mach-O, bundle identifier `com.streamone.tv`, one embedded framework, zero simulator images and no provisioning profiles, certificates or private keys. The source asset catalog has no file-backed asset payload, so no `Assets.car` was emitted. ZIP CRC validation passed. The IPA was independently checked locally for its bundle identifier, ARM64 executable, CRC and absence of signing files.

### Performance

The simulator used generated libraries. The following timings are from the successful run, with the prior index and current index compared on the same 30,000-channel fixture.

| Measurement | Previous index | Current index |
| --- | ---: | ---: |
| Index construction | 1.742 s | 0.100 s |
| Filter | 0.011 s | 0.005 s |

| Channels | Decode | Index | Filter | Process RSS |
| ---: | ---: | ---: | ---: | ---: |
| 30,000 | 0.620 s | 0.133 s | 0.007 s | 232,520 KiB |
| 60,000 | 1.157 s | 0.528 s | 0.135 s | 241,212 KiB |
| 100,000 | 1.692 s | 0.618 s | 0.027 s | 255,580 KiB |

The maximum main-actor heartbeat gap was 0.020 s. Decoding 60,000 movies took 4.011 s and 60,000 series took 0.962 s. These are hosted-simulator measurements and vary with runner load. The index comparison is not a physical-device benchmark.

## Visual review

Both themes were reviewed from actual simulator screenshots at 1080p and 4K. The review prompted changes to focus contrast, sidebar spacing, login controls, artwork blending and search alignment. The fixtures use generated artwork and loopback media without provider credentials.

The sheets below are downsampled overviews of the 4K captures. The [4K workflow](https://github.com/Cyrixj/streamone-tv/actions/runs/49891827407) contains the full-resolution artifact.

![Cinematic Glass 4K overview](docs/screenshots/premium-refinement/Cinematic-contact-sheet.png)

![Adaptive Glass 4K overview](docs/screenshots/premium-refinement/Adaptive-contact-sheet.png)

Individual 1080p captures from the final simulator run follow.

| Screen | Cinematic Glass | Adaptive Glass |
| --- | --- | --- |
| Home | [Screenshot](docs/screenshots/premium-refinement/1080p/StreamOneTV-Cinematic-Home.png) | [Screenshot](docs/screenshots/premium-refinement/1080p/StreamOneTV-Adaptive-Home.png) |
| Live TV | [Screenshot](docs/screenshots/premium-refinement/1080p/StreamOneTV-Cinematic-LiveTV.png) | [Screenshot](docs/screenshots/premium-refinement/1080p/StreamOneTV-Adaptive-LiveTV.png) |
| Movies | [Screenshot](docs/screenshots/premium-refinement/1080p/StreamOneTV-Cinematic-Movies.png) | [Screenshot](docs/screenshots/premium-refinement/1080p/StreamOneTV-Adaptive-Movies.png) |
| Movie details | [Screenshot](docs/screenshots/premium-refinement/1080p/StreamOneTV-Cinematic-MovieDetails.png) | [Screenshot](docs/screenshots/premium-refinement/1080p/StreamOneTV-Adaptive-MovieDetails.png) |
| Series | [Screenshot](docs/screenshots/premium-refinement/1080p/StreamOneTV-Cinematic-Series.png) | [Screenshot](docs/screenshots/premium-refinement/1080p/StreamOneTV-Adaptive-Series.png) |
| Series details | [Screenshot](docs/screenshots/premium-refinement/1080p/StreamOneTV-Cinematic-SeriesDetails.png) | [Screenshot](docs/screenshots/premium-refinement/1080p/StreamOneTV-Adaptive-SeriesDetails.png) |
| Search keyboard | [Screenshot](docs/screenshots/premium-refinement/1080p/StreamOneTV-Cinematic-SearchKeyboard.png) | [Screenshot](docs/screenshots/premium-refinement/1080p/StreamOneTV-Adaptive-SearchKeyboard.png) |
| Search results | [Screenshot](docs/screenshots/premium-refinement/1080p/StreamOneTV-Cinematic-SearchResults.png) | [Screenshot](docs/screenshots/premium-refinement/1080p/StreamOneTV-Adaptive-SearchResults.png) |
| Settings | [Screenshot](docs/screenshots/premium-refinement/1080p/StreamOneTV-Cinematic-Settings.png) | [Screenshot](docs/screenshots/premium-refinement/1080p/StreamOneTV-Adaptive-Settings.png) |
| Theme selection | [Screenshot](docs/screenshots/premium-refinement/1080p/StreamOneTV-Cinematic-ThemeSelection.png) | [Screenshot](docs/screenshots/premium-refinement/1080p/StreamOneTV-Adaptive-ThemeSelection.png) |
| Fullscreen playback | [Screenshot](docs/screenshots/premium-refinement/1080p/StreamOneTV-Cinematic-FullscreenPlayback.png) | [Screenshot](docs/screenshots/premium-refinement/1080p/StreamOneTV-Adaptive-FullscreenPlayback.png) |
| Playback controls | [Screenshot](docs/screenshots/premium-refinement/1080p/StreamOneTV-Cinematic-PlaybackControls.png) | [Screenshot](docs/screenshots/premium-refinement/1080p/StreamOneTV-Adaptive-PlaybackControls.png) |
| TV Guide | [Screenshot](docs/screenshots/premium-refinement/1080p/StreamOneTV-Cinematic-TVGuide.png) | [Screenshot](docs/screenshots/premium-refinement/1080p/StreamOneTV-Adaptive-TVGuide.png) |
| Login | [Screenshot](docs/screenshots/premium-refinement/1080p/StreamOneTV-Cinematic-Login.png) | [Screenshot](docs/screenshots/premium-refinement/1080p/StreamOneTV-Adaptive-Login.png) |

## Delivered IPA

The new unsigned IPA is stored in the original workspace at

`C:\Users\Admin\Documents\Codex\2026-12-15\i-want-to-test-whether-you\outputs\StreamOneTV\ci-artifacts\premium-refinement-8220903\device\StreamOneTV-tvOS-unsigned.ipa`

SHA-256 `CBB89FB1C1A531C813CDA878921205C505D19E84BE0A6DB34256B512FDE9436F`. The corresponding device validation report is in the adjacent `report` directory.

## Limitations and physical-device checklist

The new IPA has not been imported or signed in FlareStore and has not been tested on a physical Apple TV. Simulator remote tests cannot establish physical Siri Remote behavior. Real provider compatibility and long-session performance remain unverified.

- Import the unsigned IPA into FlareStore and sign using the existing certificate.
- Verify automatic login and the saved HTTP acknowledgement on the Apple TV.
- Switch themes, relaunch and check that the selection persists.
- Check navigation, Live TV categories, favourites, search keyboard and results.
- Open Live TV and immediately switch Up and Down while the banner is visible.
- Open channel, programme, audio, subtitle and diagnostics menus and verify Back restores switching.
- Check rapid switching, genuine stream failures, movie and series playback, and long-session responsiveness.
