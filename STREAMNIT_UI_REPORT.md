# StreamNit UI redesign

## Source and preservation

The redesign branch is `feature/streamnit-ui-redesign`. It was created from `main` at `8ce66e5`, whose app source matches the physically tested `8f1b48b` release. Both previous stable tags and their IPA archives remain available. Playlist Manager refinement is paused with its launcher and IPA preserved. [Playback stable tag](https://github.com/Cyrixj/streamone-tv/tree/v0.4.0-playback-stable) · [Playlist Manager checkpoint](https://github.com/Cyrixj/streamone-tv/blob/feature/playlist-manager-refinement/PLAYLIST_MANAGER_CHECKPOINT.md)

StreamNit uses `com.streamone.tv` and retains the account, theme, playlist and viewing-history keys. The Settings screen still offers Cinematic Glass and Adaptive Glass. Saved theme selections carry forward. The new default applies when there is no saved selection.

## Native implementation

- Home uses the supplied background, Quicksand, centered navigation, a recent-channel tray and 260 × 390 movie posters. Continue Watching, favorites, series and custom groups are below the reference layout.
- Live TV uses the 540-, 684- and 528-point columns, with lazy category and channel rows, account artwork and the selected channel's real EPG. Selecting the preview starts one stream. Selecting it again moves that coordinator into fullscreen. Leaving the selected stream or the screen stops an inline preview.
- The fullscreen channel sidebar keeps the video visible and uses the existing channel queue. Left opens the sidebar, Back closes it and Up/Down switch immediately in fullscreen.
- Movies, Series, detail screens, episodes, Guide, Search, Settings, Login and playback diagnostics reuse the palette and shared styles. The system supplies the Siri Remote keyboard, the HTTP confirmation and other native dialogs.
- The reference's CSS backdrop filters use SwiftUI glass on tvOS 26 and material on older tvOS. Native icon shapes, font rasterization and blur differ from the browser. The Live TV panel retains channel search. Provider artwork, EPG and playback replace the reference placeholders.

## Physical Apple TV checklist

1. Import the unsigned IPA into the existing signing workflow and install it on Apple TV using the same bundle identifier. Confirm that the home screen displays StreamNit and check whether the prior login and saved viewing data carry forward with your signing setup.
2. Compare Home, Live TV and the left playback sidebar against the handoff. Open and close the sidebar with the Siri Remote, move focus across all three Live TV panels, and test Back from playback controls and Diagnostics.
3. Open an inline live preview, expand it, and switch channels up and down in fullscreen. Recheck the same HD, Full HD, MPEG-TS and 4K streams used for the stable release. Also try a VOD item and an episode.
4. Verify Search input, theme changes and restoration across relaunch. Browse your large live library and report slow or clipped screens with the theme and navigation path.

The physical results of the existing playback-stable release apply to that release. StreamNit awaits physical Apple TV testing and approval before merging.

## Device and Windows builds

- `8f33b1b` built an unsigned ARM64 device IPA using tvOS SDK 26.5. Validation confirmed `StreamNit`, `com.streamone.tv`, the `Payload/StreamOneTV.app` structure, compiled assets and the device TVVLCKit framework. The IPA ZIP passed CRC validation and contained zero simulator binaries. [Device workflow](https://github.com/Cyrixj/streamone-tv/actions/runs/50241450691) · [IPA artifact](https://github.com/Cyrixj/streamone-tv/actions/runs/50241450691/artifacts/17202108129) · [Build report artifact](https://github.com/Cyrixj/streamone-tv/actions/runs/50241450691/artifacts/17202401461)
- The 20,429,688-byte IPA is in the original workspace at `ci-artifacts/streamnit-8f33b1b/device/StreamNit-tvOS-unsigned.ipa`. SHA-256 is `ed2c24774346b452cb0a1f4252dad2c4befa9b2259252dfe98d2fe93f15372ab`. Earlier IPAs remain in their own archives. The following commit updated an XCTest selector only.
- The Windows companion workflow passed for `3a4ff17`. The subsequent tvOS pass retained that Windows code and workflow. [Windows workflow](https://github.com/Cyrixj/streamone-tv/actions/runs/50154672907)

## Visual comparison and simulator findings

- I inspected the 1920 × 1080 Home capture and compared the 3840 × 2160 Home, Live TV and channel sidebar against the supplied references. The header and panel geometry closely match. The first pass was less saturated and the focused Home tile ring wrapped the artwork and label. The next pass tinted the glass, constrained the tile ring to the artwork, kept the additional Home shelves below the first viewport, and gave the live sidebar a more consistent purple tint over bright video.
- The 4K simulator exercised on-demand preview playback, expansion into fullscreen, and focus movement inside the channel sidebar. The initial capture code could not find the preview button's accessibility identifier. After that correction, the run captured 45 screenshots at 3840 × 2160 and found focus failures when returning from the sidebar to playback controls and selecting themes. [Initial 4K screenshot artifact](https://github.com/Cyrixj/streamone-tv/actions/runs/50157918583/artifacts/17165184056)
- The first full simulator pass compiled, installed, launched and passed 64 unit tests. Nine of 13 UI tests passed. The UI run found the preview identifier problem, an outdated static Live TV heading assertion, directional focus from a late category in the 57,000-channel fixture, and the Settings theme focus issue. The revised suite checks the new navigation labels and follows the actual horizontal theme row. [Initial full simulator run](https://github.com/Cyrixj/streamone-tv/actions/runs/50155778814)
- The subsequent 4K review passed and captured 45 images. I inspected the new comparison set, then clipped channel scrolling to the panel and moved the secondary Home shelves below the initial viewport. Its 1080p counterpart passed all 64 unit tests and 10 of 13 UI tests. It exposed an intermittent Back event that closed fullscreen playback after the sidebar, plus two focus timing or routing assertions. The final candidate gives the open overlay its own Back handler and waits for the playback surface before invoking controls in the Series test. [4K review of the first refinement](https://github.com/Cyrixj/streamone-tv/actions/runs/50163050949) · [1080p refinement run](https://github.com/Cyrixj/streamone-tv/actions/runs/50163046218)
- The Intel run of the device build's source, `cd15d99`, installed and launched StreamNit. It passed 64 unit tests and 12 of 13 UI tests, including the 57,000-channel navigation test, Series playback controls, and returning from the sidebar to fullscreen. The one failure came from the debug Favorites fixture, which wrote its favorites after session creation. The corrected fixture loads the seeded favorites first. The HLS fixture was also extended after the 4K screenshot captured a finite test stream reaching its end mid-test. [Exact-source Intel simulator run](https://github.com/Cyrixj/streamone-tv/actions/runs/50169736303) · [4K capture with the finite fixture](https://github.com/Cyrixj/streamone-tv/actions/runs/50169317128)

- Overnight verification at `50ef1ed` passed all 77 tests at 1080p and confirmed the corrected Favorites fixture. Its 4K run captured 49 images and exercised Live TV and playback, but Home opened partway down the page. The Home fix keeps the upper shelves mounted during loading and anchors the Recently Watched tray. [Overnight regression run](https://github.com/Cyrixj/streamone-tv/actions/runs/50177506517) · [Overnight 4K run](https://github.com/Cyrixj/streamone-tv/actions/runs/50177511048)
- The 4K run of the final application source passed both UI tests and produced 49 verified 3840 × 2160 PNGs. I inspected the Home, Live TV and fullscreen sidebar comparisons. Home includes the Recently Watched tray and movie row in its initial viewport. The last visible Live TV row stays inside the panel. The sidebar keeps the test video visible, distinguishes the playing and focused channels, and returns focus to fullscreen playback on Back. Glass saturation, artwork and the program data differ from the mockups. [4K workflow](https://github.com/Cyrixj/streamone-tv/actions/runs/50242542860) · [4K screenshot artifact](https://github.com/Cyrixj/streamone-tv/actions/runs/50242542860/artifacts/17202749305)
- Final 1080p verification at `36fbaf1` passed 64 unit and 13 UI tests, including the 57,000-channel fixture and fullscreen Back behavior. I verified all 49 PNGs at 1920 × 1080 and inspected the three reference comparisons at this resolution as well. Both simulator jobs share the production source used for the IPA at `8f33b1b`. [1080p full regression](https://github.com/Cyrixj/streamone-tv/actions/runs/50244684568) · [1080p screenshot artifact](https://github.com/Cyrixj/streamone-tv/actions/runs/50244684568/artifacts/17205147091)
- Native screenshots are archived under `ci-artifacts/streamnit-8f33b1b/1080` and `ci-artifacts/streamnit-8f33b1b/4k` in the original workspace. The adjacent `comparisons-1080` and `comparisons-4k` directories contain the three side-by-side reviews.

## Generated-library performance

The baseline and first redesign run used the same generated fixtures on separate hosted tvOS simulator runners. Figures are sorted by catalog size. Time is in seconds and memory is process RSS in KiB.

| Channels | Stable decode / index / filter | First redesign | Intel refinement | Stable / first / refinement RSS |
| ---: | --- | --- | --- | --- |
| 30,000 | 0.537 / 0.143 / 0.009 | 1.107 / 0.252 / 0.011 | 0.322 / 0.078 / 0.005 | 233,528 / 277,732 / 245,844 |
| 60,000 | 0.836 / 0.191 / 0.016 | 2.392 / 0.819 / 0.020 | 0.552 / 0.160 / 0.009 | 241,992 / 287,420 / 255,156 |
| 100,000 | 0.982 / 0.277 / 0.016 | 4.266 / 1.313 / 0.072 | 0.916 / 0.264 / 0.015 | 255,812 / 301,256 / 270,392 |

At 60,000 channels the measured decode time went from 0.836 s on stable to 0.552 s on the final Intel run, with RSS rising from 241,992 KiB to 255,156 KiB. The runtime uses the supplied artwork at 2× and a 1920 × 1080 variant at 1×. The login screen uses the root backdrop. The indexing and playback services are shared with the stable revision. These figures measure the whole test process and include runner variability. Physical Apple TV performance remains to be measured. [Stable benchmark run](https://github.com/Cyrixj/streamone-tv/actions/runs/50134154143) · [First redesign benchmark run](https://github.com/Cyrixj/streamone-tv/actions/runs/50155778814) · [Device source benchmark run](https://github.com/Cyrixj/streamone-tv/actions/runs/50169736303)

On the final Apple Silicon simulator run, the 60,000-channel fixture took 0.299 s to decode, 0.092 s to index and 0.005 s to filter, with 312,480 KiB of process RSS. The 57,000-channel navigation test passed in 10.986 s, including app launch and remote automation. [Final simulator benchmark](https://github.com/Cyrixj/streamone-tv/actions/runs/50244684568)
