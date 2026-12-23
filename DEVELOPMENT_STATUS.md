# StreamNit Development Status

## iPhone checkpoint

Branch `feature/iphone`, based on `feature/wide-rows-player-bar`. Not merged. It adds a separate iPhone app with the owner's approved sideways designs in all three themes: login, Home, Live TV, Movies, Series, Search, Settings and the player with a small box while browsing. It plays with Metal, then VLC.

**Trial on `feature/iphone-cinema`:** the "Cinema" redesign with a TV guide, which the owner wants to try before he decides. After the first build (`3e6ccef`) he missed the backgrounds of the previews. The drawn scenes are now behind every page, one per page, and Settings offers one scene for the whole app and a switch for the films' own pictures.

- Source `26a75e7`, unsigned IPA with SHA-256 `cebb6c6f4eaa80833794df0b6078b62b042faf1dd840ee81c04e88e84bb56529`. 21 of 22 UI tests passed on both simulated devices. The new test for the choice of a background failed, because XCTest found no place to tap on a card that had been outside the screen. It passed on both devices after it touched the card by its place (`224d88b`, only the test changed). [Build and tests](https://github.com/Cyrixj/streamone-tv/actions/runs/51452367857) · [the corrected test](https://github.com/Cyrixj/streamone-tv/actions/runs/51457906843)
- The wide picture of a film is now also found when the provider's list begins with an empty entry. These files are shared, so the Apple TV [device build](https://github.com/Cyrixj/streamone-tv/actions/runs/51439895101) and [simulator tests](https://github.com/Cyrixj/streamone-tv/actions/runs/51439888894) (89 unit tests) ran and passed at `59321f5`. Whether his provider sends such lists is not known.
- To go back, continue from `feature/iphone`. It has everything except this redesign.
- Pending on his devices: whether these are the backgrounds he meant, how smoothly the channel plays behind the list, and whether the guide loads fast enough with his groups.

The version before the redesign, on `feature/iphone`:

Production source `5b6e62b`. One unsigned IPA for iPhone and iPad, uploaded without a ZIP, with SHA-256 `550a9564f515c225a81936d7e9101531498266b01c0b251b7ee46db0d5b47502`. All 19 UI tests passed on a simulated iPhone 17 Pro Max and on a simulated 11-inch iPad Air. [Build and tests](https://github.com/Cyrixj/streamone-tv/actions/runs/51391705243)

The Apple TV app has no casting, as the owner asked. Its handover receiver was removed again, so no new Apple TV build is needed.

- The first build (`b398df7`) hid the password field behind the keyboard on the owner's iPhone. The login fields now stay above it.
- The owner's channels failed with AVPlayer on the iPhone as well, so he asked for Metal instead of AVPlayer. KSPlayer is compiled from source. At first it called the FFmpeg functions of MobileVLCKit and found no tracks. It is now a separate library, and the package check confirms the separation.

- The owner confirmed on 2026-12-20 that the app with Metal (`fa47c66`) works on his iPhone.
- Channel management on the phone replaces the Windows companion there: show, hide, rename and order groups, and show, hide and rename what is in them, separately for Live TV, movies and series. The owner's check is pending.
- Swiping up or down in the player changes the brightness at the left and the volume at the right. Settings moved from Home to the bottom of the menu. The simulator cannot show the real brightness or loudness, so the owner's check is pending.
- Skipping in a film with Metal stopped playback, and the film started again from the beginning after 15 seconds. KSPlayer waits for `play()` after every seek, and the app never called it. A lost connection now also continues at the last position. The Apple TV's Metal engine had the same error and contains the same fix: its [device build](https://github.com/Cyrixj/streamone-tv/actions/runs/50612763882) and [86 unit tests](https://github.com/Cyrixj/streamone-tv/actions/runs/50612766286) passed at `be3b091`. The owner's check with a provider film is pending.
- The menu, the player and its panels use Liquid Glass. Rows, pills and fields use painted glass (`PhoneGloss`). The logo is clearer glass, and its name stays on one line.
- The player has picture sizes: Original, Zoom to fill, Stretch, 16:9 and 4:3. A button and a pinch switch between Original and Zoom to fill. Screenshots confirmed each size in both players. Shared player files changed, so the Apple TV [device build](https://github.com/Cyrixj/streamone-tv/actions/runs/50627094662) and [unit tests](https://github.com/Cyrixj/streamone-tv/actions/runs/50627097127) ran again and passed. The Apple TV app has no picture sizes yet.
- The app icon is layered (`AppIcon.icon`). iOS 26 draws it as Liquid Glass. It shows the name on a glass screen (design E6, chosen by the owner because the slider under the name looked outdated). His check on his Home Screen is pending.
- The owner's dark Home Screen showed the first layered icon with a dark name. It had no dark version, and only light mode had been checked. The icon now has its own dark and tinted versions, and a workflow draws every mode. His check is pending.
- The login accepts an M3U link of an Xtream provider (`ProviderLink`), pasted with a button or put into the server field. The owner chose this instead of complete M3U support, which can follow later. The Apple TV login understands such a link in its server field too. Its [device build](https://github.com/Cyrixj/streamone-tv/actions/runs/50631524130) and [87 unit tests](https://github.com/Cyrixj/streamone-tv/actions/runs/50631527706) passed at `bcaf923`.
- The menu has one highlight that glides and follows a dragged finger. Pages open while dragging.
- The app supports iPad, sideways. The owner has an iPad Air 5. Not tested on a real iPad yet.
- Two cards in the live player show the logo of the previous and the next channel and switch to them (the owner chose design C). They follow the list that playback started from. Shared file `LiveTVViewModel.swift` changed, so the Apple TV [device build](https://github.com/Cyrixj/streamone-tv/actions/runs/50641146524) and [88 unit tests](https://github.com/Cyrixj/streamone-tv/actions/runs/50641149060) ran and passed.
- Films skip 10 seconds, and holding and then sliding jumps to a time (designs approved by the owner). His check is pending.
- Casting failed with the owner's Chromecast: the TV showed the stream's name and went back to its cast screen. The phone then sent the picture itself through VLC. Now the Chromecast gets the stream address and plays it with its own player. VLC's way is only the fallback. Tested with two pretend Chromecasts, one of which refuses the address. His check on the real Chromecast is pending.
- The owner saw on his iPad that the app stayed blank while the iOS window was open, and that the window stayed black after a channel change. The app now returns to its menu and opens a new window for each stream. A small picture stays small when another channel is opened. The simulator shows the window black in every case, also with the old code, so the picture in it can only be checked on the iPad. His check is pending.
- An iPad test run crashed while switching channels. The crash report showed the log writer of the test build, which was replaced while the last stream still wrote to it. Release builds do not contain it. It is now set up once. [Crash report](https://github.com/Cyrixj/streamone-tv/actions/runs/50665214948)

Not confirmed separately on the iPhone: HDR, subtitles in Metal, and Picture in Picture. Video over AirPlay is gone together with AVPlayer.

The Apple TV app changed only in how files are divided, and Metal now starts a film again if its saved position is past the end. Its [device build](https://github.com/Cyrixj/streamone-tv/actions/runs/50565701187) passed. Its [simulator tests](https://github.com/Cyrixj/streamone-tv/actions/runs/50565703468) were running at this checkpoint.

## Wide rows and player bar checkpoint

Branch `feature/wide-rows-player-bar`, based on `perf/smoother-app`. Not merged. It implements the owner's approved designs in all three themes:

- Live TV has wide channel rows and no preview column. Select opens a channel in fullscreen. Each visible row loads what is on now, with at most three guide requests at a time.
- One player bar replaces the channel banner and the playback controls. It shows no remaining time. Films and episodes now show their position. "More" opens the former Options screen.
- Channels without a logo get a colored tile. Logos get a background from their own color. Home and the quick channel list use the same tiles.
- The logo has no outline and a small liquid glass effect. The app icon is design A6 in three layers.

- VLC players are now released in the background through `VLCRelease`. Three long simulator runs froze because the main thread waited for a VLC worker that was stuck in the audio output. The app could freeze in the same way. The next player waits at most one second for VLC to close its connection.

Production source `000a923`. The unsigned IPA has SHA-256 `386ee72da3b353add45e339fa45d1ef110538f5f2bdcfe429adbca6a8e0956c9`. Two complete runs passed all 83 unit tests and 14 UI tests. Two other runs failed for outside reasons: a lost network connection, and a 20-second wait for playback in a slow simulator. The screens were compared with the designs on 4K simulator screenshots. The physical test is pending. [Simulator tests](https://github.com/Cyrixj/streamone-tv/actions/runs/50447380642) · [second run](https://github.com/Cyrixj/streamone-tv/actions/runs/50447373504) · [4K screenshots](https://github.com/Cyrixj/streamone-tv/actions/runs/50421964474) · [Device IPA](https://github.com/Cyrixj/streamone-tv/actions/runs/50444152213)

## Smoother app checkpoint

Branch `perf/smoother-app` (`262e402`), based on `fix/channel-focus`. Not merged. The owner saw stutter while tvOS zoomed out to the Home Screen. No measurement on the Apple TV exists, so the causes come from reading the code. Panels no longer use live glass and wide shadows. Leaving the app no longer rebuilds the screen or stops the PC search at the start of the zoom. Fonts are kept, and saved artwork is decoded before it is drawn. It is included in the build above. Physical confirmation is pending.

## Channel focus checkpoint

Branch `fix/channel-focus` (`0c48884`), based on `fix/display-hold`. Not merged. After switching channels with Up or Down, the quick list and the Live TV list now focus the channel being watched. Recently Watched is no longer reordered during playback. 79 unit tests and 14 UI tests passed, including a new one for this case. It is included in the build above. Physical confirmation is pending. [Simulator tests](https://github.com/Cyrixj/streamone-tv/actions/runs/50417527256)

## Display hold checkpoint

Branch `fix/display-hold` (`222fc2e`), based on `fix/playlist-sync-storage`. Not merged. The blackouts returned when leaving the app, and only with Match Content on. The app now asks tvOS to keep the mode that it measured at launch. All 78 unit tests and 12 of 13 UI tests passed. The failure was a playback wait in a slow simulator, and the same test passed in later runs. It is included in the build above. Physical confirmation is pending. [Simulator tests](https://github.com/Cyrixj/streamone-tv/actions/runs/50411974814)

## Playlist storage checkpoint

Branch `fix/playlist-sync-storage` (`773c467`), based on `fix/display-switching`. Not merged. The Apple TV could not save the playlist state, so it lost its library ID at each launch and the PC answered with error 400. The state is now kept in UserDefaults, and an existing pairing recovers. On 2026-12-18 the owner confirmed that synchronization works. The owner wants to improve it later. [Device IPA](https://github.com/Cyrixj/streamone-tv/actions/runs/50399546886) · [Windows companion](https://github.com/Cyrixj/streamone-tv/actions/runs/50399543099)

## Display switching checkpoint

Branch `fix/display-switching`, based on `feature/dark-themes`. Not merged. The owner's video showed the TV going black when leaving a 4K channel and again when going to the Home Screen. KSPlayer asked tvOS to match the TV mode to the video. `MetalPlayerOptions` now turns that off. The package check confirms that TVVLCKit contains no such request. Diagnostics counts TV mode switches since launch.

Production source `e41301e` passed 76 unit tests, 13 UI tests and the device package checks. The unsigned IPA has SHA-256 `28dad91016b1342e0053acd47d3bffa99cf179dd6de4c2a9191cc12ae62c3b5f`. On 2026-12-18 the owner reported that the blackouts seem fixed on the Apple TV. Motion on 50 fps channels is not confirmed yet. The TV now stays at its normal refresh rate. [Simulator tests](https://github.com/Cyrixj/streamone-tv/actions/runs/50386551878) · [Device IPA](https://github.com/Cyrixj/streamone-tv/actions/runs/50386547188)

## Dark themes checkpoint

Branch `feature/dark-themes`, based on `feature/metal-player`. Not merged. Midnight, Warm Dusk and Deep Ocean replace the StreamNit, Cinematic Glass and Adaptive Glass themes, following the owner's approved designs. All screens keep the StreamNit layout. The old glass layouts and artwork sampling are removed. A saved choice of a removed theme opens as Midnight. The appearance setting is the only stored value affected.

Production source `cac1b70` passed all 76 unit tests, 13 UI tests and the device package checks. It includes the Metal player. The unsigned IPA has SHA-256 `88ba10b99bf11ed7368632b6a4a5fb8978e07ed580e155a90faabaa8fb742bc4`. The owner's check of the colors on the Apple TV is pending. [Simulator tests](https://github.com/Cyrixj/streamone-tv/actions/runs/50365065541) · [Device IPA](https://github.com/Cyrixj/streamone-tv/actions/runs/50365065522)

## Metal player checkpoint

Branch `feature/metal-player`, based on `fix/playback-routing`. Not merged. It adds KSPlayer (GPL v3) as the Metal player for Apple TV devices. Live TV tries Metal, AVPlayer, then VLC, and Settings can change that order. A channel remembers the player that showed a picture. The channel banner and the playback controls show the player, resolution and sound, for example "Metal • 1080p • Stereo".

Production source `434ef59` passed the simulator suite and the device package checks, which include all Metal player libraries. The unsigned IPA has SHA-256 `04988882472cbf24fcc6c62afa646f9abbb9d906280deea39fb1d7b6b4df19a6`. [Simulator tests](https://github.com/Cyrixj/streamone-tv/actions/runs/50354145817) · [Device IPA](https://github.com/Cyrixj/streamone-tv/actions/runs/50354145819)

KSPlayer has no tvOS simulator build. Real Metal playback is therefore untested until the owner installs this build. Known limits: no subtitles in Metal, and the TV may change its display mode when playback starts. KSPlayer's license must be settled before any public release. See [third-party notices](ThirdPartyNotices.md).

## Playback recovery checkpoint

Branch `fix/playback-routing`, based on `a7de997`. Not merged. It contains the synchronization repair unchanged, and fixes background handling, reconnection, VLC channel switching and Play/Pause on error screens. Diagnostics now separate a decoder problem from a video layer problem. See [playback recovery report](PLAYBACK_RECOVERY_REPORT.md).

The first real simulator run passed all 13 UI tests and 69 of 70 unit tests. The failing test exposed a late AVPlayer progress update that undid a system pause. That is fixed on this branch. [First run](https://github.com/Cyrixj/streamone-tv/actions/runs/50324778457)

Production source `ae6deea` passed all 70 unit tests and 13 UI tests, including playlist synchronization. The unsigned ARM64 IPA passed its package checks. The SHA-256 of its artifact ZIP is `cd467eaa76e785d228a9935bd912c0ff63108d80cbd525e5a88d8c65302fc964`. [Simulator tests](https://github.com/Cyrixj/streamone-tv/actions/runs/50330728522) · [Device IPA](https://github.com/Cyrixj/streamone-tv/actions/runs/50330728580)

Latest production source `63a9c90` adds the 5-second switch and channel memory. All unit and UI tests passed. The unsigned IPA has SHA-256 `55b2954c48a1c1623525a02fa205050c25eccf5ae51541a87958e526335c9804`. [Simulator tests](https://github.com/Cyrixj/streamone-tv/actions/runs/50341092241) · [Device IPA](https://github.com/Cyrixj/streamone-tv/actions/runs/50341092242)

Open items:

- Physical playback test of this branch, listed in the report.
- Physical synchronization test of `70eef14`: Windows version 4 with 14 enabled categories should reach the Apple TV.
- Some HLS channels play sound without a picture in AVPlayer. Photos from the Apple TV on `ae6deea` show the layer attached and on screen, 1080p H.264 recognised, 0 frames per second and no decoded picture. The video layer is ruled out for that channel. A generated HLS stream without IDR keyframes produces the same silent decoder in AVPlayer on the simulator, and VLC plays it. That is the leading explanation. The provider stream itself has not been examined.
- Physical test of the 5-second switch to VLC and the per-channel memory.

## Physical sync repair checkpoint

The user's physical test confirmed StreamNit launch, account preservation, discovery, pairing, correct Up/Down switching and HTTP warning removal. It found HTTP 400 during playlist sync, with version 4 saved on Windows and version 0 on Apple TV. The precise rejection cause was unavailable in the previous generic response. The repair sends the rule request before optional metadata and adds coded, sanitized rejection details. The user's existing Windows configuration was not touched. See [physical sync report](STREAMNIT_SYNC_400_REPORT.md). Physical retesting is pending.

The repaired tvOS source at `70eef14` passed its unsigned device IPA workflow and the complete simulator suite of 65 unit and 13 UI tests. The final Windows diagnostic launcher passed its HTTPS endpoint, Edge browser, version 4 uncached library regression and unit checks. The exact physical 400 remains unconfirmed until the user tests these artifacts. [Device IPA](https://github.com/Cyrixj/streamone-tv/actions/runs/50296597270) · [Simulator tests](https://github.com/Cyrixj/streamone-tv/actions/runs/50296600289) · [Windows launcher](https://github.com/Cyrixj/streamone-tv/actions/runs/50301409982)

## Playlist integration checkpoint

Integration is isolated on `feature/streamnit-playlist-integration`. The earlier StreamNit IPA passed the user's physical Home, Live TV and playback checks. The integration adds DNS-SD discovery with pinned reconnection, refreshes Home shelves when playlist rules change, and distinguishes saved, offered and TV-confirmed versions. Down now advances in the live queue and Up goes back. Provider HTTP login proceeds without confirmation. The integrated build awaits physical Apple TV and Windows testing before any merge. [Integration report](STREAMNIT_PLAYLIST_INTEGRATION_REPORT.md)

The production source at `6a108f5` passed 65 tvOS unit tests and 13 UI tests. Its unsigned ARM64 IPA and the Windows launcher built from `f69febd` are archived locally. First pairing still uses a fingerprint and approval code. Native LAN discovery and reconnection require physical verification. [tvOS tests](https://github.com/Cyrixj/streamone-tv/actions/runs/50287028287) · [Device IPA](https://github.com/Cyrixj/streamone-tv/actions/runs/50287032323) · [Windows launcher](https://github.com/Cyrixj/streamone-tv/actions/runs/50287247060)

The stricter UI check confirmed that pressing Down in the interactive playback controls leaves the current channel unchanged. The follow-up run was canceled after stalling in a later playback unit test. [Follow-up run log](https://github.com/Cyrixj/streamone-tv/actions/runs/50287504604/job/155109049219)

## StreamNit redesign checkpoint

The tvOS redesign is on `feature/streamnit-ui-redesign`, based on physically verified playback-stable source. The branch retains the existing account and playback services and adds the StreamNit theme, layered icon, refreshed navigation, and Live TV preview using the existing playback coordinator. Physical testing and merge approval are outstanding. [StreamNit UI report](STREAMNIT_UI_REPORT.md)

The unsigned release IPA built from `8f33b1b` passed ARM64 tvOS device package validation. Simulator verification at `36fbaf1` passed 64 unit and 13 UI tests at 1080p and both UI tests at 4K. Each resolution produced 49 verified captures. [Device build](https://github.com/Cyrixj/streamone-tv/actions/runs/50241450691) · [1080p regression](https://github.com/Cyrixj/streamone-tv/actions/runs/50244684568) · [4K verification](https://github.com/Cyrixj/streamone-tv/actions/runs/50242542860)

Playlist Manager refinement is paused at the documentation checkpoint after its second simulator attempt. Windows and device packaging passed. The retry passed 63 unit tests and 11 of 12 UI tests, with the remaining failure in Diagnostics scrolling. The paused branch preserves the launcher and IPA and records how to resume. [Playlist Manager checkpoint](https://github.com/Cyrixj/streamone-tv/blob/feature/playlist-manager-refinement/PLAYLIST_MANAGER_CHECKPOINT.md)

## Current project checkpoint

The stable playback release is `v0.4.0-playback-stable`, which points to physically tested commit `8f1b48b77f40d356ff20b2e75751677fc9bb56e2`. The user confirmed these results on their Apple TV 4K (3rd generation).

| Channel tested | Physical result |
| --- | --- |
| Previously working HD channel | Played successfully |
| Previously working Full HD channel | Played successfully |
| Previously problematic 1080p MPEG-TS channel | Played successfully |
| Previously failing 4K channel | Played successfully |

`main` includes the tested playback source and the subsequent documentation updates. The suite passed 63 unit tests and 12 UI tests on the tagged revision, and the unsigned ARM64 device IPA passed package validation. [AVPlayer investigation](AVPLAYER_INVESTIGATION_REPORT.md) · [Simulator run](https://github.com/Cyrixj/streamone-tv/actions/runs/50134154143) · [Device run](https://github.com/Cyrixj/streamone-tv/actions/runs/50134155659)

The release archive in the original workspace is `ci-artifacts/releases/v0.4.0-playback-stable/StreamOneTV-tvOS-unsigned.ipa`. Its SHA-256 is `5627174a9e3fec6b51f078a5a1f64d8d94b295b5a3a954490a93cca5b91ecee9`. The adjacent `SHA256SUMS` records the checksum. The original download and earlier IPA backups are retained.

## Remaining roadmap

- Verify physical Siri Remote focus inside interactive playback menus and the Diagnostics panel.
- Validate Windows Playlist Manager pairing, synchronization, and persistence with a physical Apple TV.
- Extend physical playback coverage to long sessions, more channel variants, and HDR output. Collect sanitized Diagnostics when a new playback issue occurs. The four confirmed channel results do not identify the active engine or establish HDR output.

## Previous stable release v0.3.0-glass-stable

The user tested the device IPA built from commit `822090378f88edfec9a7cc7fb92f71056a4b5ab2` on an Apple TV 4K (3rd generation). The release tag points to that exact commit.

Physical testing confirmed:

- Cinematic Glass and Adaptive Glass
- Live TV layout
- Fullscreen playback without routine buffering notifications
- Immediate Up/Down channel switching
- Search interface
- Browsing and playback performance
- FlareStore signing and installation

Directional navigation inside interactive playback menus still awaits physical testing. The simulator covered live switching, overlay navigation and return to fullscreen. [Simulator build and tests](https://github.com/Cyrixj/streamone-tv/actions/runs/49897576870)

The exact unsigned IPA is preserved in the original workspace at `ci-artifacts/premium-refinement-8220903/device/StreamOneTV-tvOS-unsigned.ipa`. Its SHA-256 is `cbb89fb1c1a531c813cda878921205c505d19e84be0a6db34256b512fde9436f`. [Device build and package validation](https://github.com/Cyrixj/streamone-tv/actions/runs/49897576855)

The glass release promotion added the report and screenshots from `0aadb38` while retaining the tested application source for that release. [Premium refinement report](PREMIUM_REFINEMENT_REPORT.md)

## Playlist Manager development

- Baseline `bd9c407` is preserved by `checkpoint/playlist-manager-bd9c407`.
- `feature/playlist-manager` remains at `ac995ed`. Its history and the Windows companion are included in `main` through the tested release ancestry. The stabilization IPA remains available.
- Implemented a Windows loopback browser companion, pinned TLS pairing, versioned synchronization, account-scoped rules and active-library filtering.
- The Windows build and generated-data browser tests passed. The original playlist synchronization UI test failed at `f663224`. The loopback synchronization UI test passed in the full simulator suite at `8220903`.
- Pairing and synchronization between the Windows companion and a physical Apple TV still await testing. [Playlist Manager report](PLAYLIST_MANAGER_REPORT.md)

## Historical stabilization baseline and recovery

- Starting branch: `main`
- Last known clean and remotely synchronized commit: `beb0d06785a9dfa34e80747726866731953e00f5`
- A local archive of that tracked commit was created before implementation.
- Bundle identifier remains `com.streamone.tv`; deployment target remains tvOS 16.0.
- Existing simulator, UI-test, and unsigned physical-device IPA workflows are retained.

## Historical implementation phases

### Phase A: live-library responsiveness

- Replacing per-row JSON serialization with one-pass `JSONDecoder` decoding that skips malformed rows.
- Adding an indexed channel library for category, favourite, and debounced accent-insensitive search queries.
- Moving index construction off the main actor.
- Adding bounded, downsampled logo loading and a cost-limited in-memory image cache.
- Reducing card density, allowing longer channel/category names, and softening focus styling.
- Persisting favourites under a hashed provider-account scope with an explicit clear action.
- Adding generated 1,000, 10,000, and 30,000 channel fixtures, 300 categories, and XCTest clock/memory measurements.
- Status: code and generated tests passed on GitHub Actions at `68137b240ef17a3cc0f70073b434975f61422154`; the follow-up missing-key decoding optimization also passed.

### Phase B: playback

- Added an AVPlayer-backed engine interface, full-screen player view, fixed non-sensitive playback errors, stall detection, bounded retry backoff, resource cleanup, and retry/state/cleanup tests.
- Added previous/next channel navigation within the selected live list and automatic next-episode playback across a selected series' seasons.
- Added audio and subtitle selection when tracks are advertised, with account-scoped saved track preferences.
- Xtream live stream URLs use direct source URLs where supplied and otherwise a device stream path. Credentials stay in memory and are not included in app error text.
- Evaluated VideoLAN's [VLCKit tvOS support](https://github.com/videolan/vlckit): its documentation lists `TVVLCKit` for tvOS and an LGPLv2.1-or-later license. The current repository also exposes an unstable 4.0 binary Swift package. It was not integrated because this Windows host cannot verify device/simulator slices, package signing, binary size, or the unsigned IPA workflow. Revisit on macOS before adding a playback dependency.
- Status: source and unit tests added; no authorized provider stream was available for playback testing.

### Phases C–E: VOD, series, and EPG

- Added Xtream VOD category/stream/info requests, movie cards/details, runtime, release, rating, genre, director/cast metadata, and movie playback paths.
- Added series category/stream requests, on-demand series detail and episode parsing for dictionary and flat-array responses, season selection, episode playback with next-episode continuation, watched indicators, and series favourites.
- Added a short-EPG fetch on selected channels, a bounded 20-channel programme cache, and a native now/next guide tab. EPG loads only for the selected channel.
- Added fixture tests for alternate response fields, inconsistent series season formats, and EPG timestamps.
- Status: the app launched successfully in the tvOS simulator. Provider playback remains unverified; no real IPTV credentials or stream was used.

### Phases F–G: persistent data and global search

- Live, movie, and series favourites, playback progress, recent live channels, movie/episode history, audio/subtitle preferences, last category choices, and recent searches are scoped to the hashed provider account.
- Added Continue Watching and Recently Watched shelves, resume behavior, recently watched live channels, episode watched markers, and a clear-account-data action that leaves Keychain credentials intact.
- Added debounced accent-insensitive global search across Live TV, VOD, and series with type/category filters and account-scoped recent searches. Large-library result/index construction now runs off the main actor.
- Status: simulator build, launch smoke check, unit tests, and UI tests passed on GitHub Actions. The brief explicitly allows a stable now/next EPG if the full time-grid guide is not reliable overnight; XMLTV and the full time-grid remain future work.
- No provider credentials or copyrighted streams are used by the added tests.

## Historical stabilization verification and limitations

- Commit `68137b240ef17a3cc0f70073b434975f61422154` passed the [tvOS simulator workflow](https://github.com/Cyrixj/streamone-tv/actions/runs/49706892246) and [unsigned device IPA workflow](https://github.com/Cyrixj/streamone-tv/actions/runs/49706892329). Xcode 26.6 with tvOS SDK 26.5 built the app; the simulator booted, installed, and launched it. XCTest passed 27 unit tests and 2 UI tests, and the workflow uploaded the screenshot and simulator app.
- The generated 30,000-channel decode benchmark averaged 0.940 seconds after the missing-key optimization, versus 24.849 seconds before it on the earlier simulator run. The 30,000-channel index/search benchmark averaged 2.985 seconds. These are hosted simulator test-process measurements, not physical Apple TV measurements; memory deltas varied between iterations.
- The device workflow produced and validated an unsigned 693,873-byte IPA with bundle identifier `com.streamone.tv`, arm64 architecture, and Mach-O tvOS device platform 3. It found zero simulator binaries, embedded frameworks, or dylibs and no certificates or provisioning profiles. The IPA's source asset catalog compiled and linked without errors, but has zero file-backed assets, so no `Assets.car` was emitted. FlareStore import/signing was not tested.
- The current Windows host does not have `xcodebuild`, `xcrun`, or Swift; builds and tests run in GitHub Actions. Locally downloaded workflow artifacts are kept under the ignored `ci-artifacts/` directory.
- Physical Apple TV performance and playback against an authorized provider stream have not been tested. No real IPTV credentials or copyrighted streams were used.
- The optional VLCKit integration remains unevaluated for arm64 device and simulator slices, app-size impact, signing, and FlareStore compatibility.
- The attached overnight brief ends mid-sentence in Phase G; requirements after “Ensure large libraries” were not present in the supplied file.
- Physical-device performance has not been measured in this session.
- Playback, resume, track selection, and switching have not been tested against an authorized provider stream or on the user's Apple TV in this session.
- The optional VLCKit integration remains unevaluated for arm64 device and simulator slices, app-size impact, signing, and FlareStore compatibility.
- The attached overnight brief ends mid-sentence in Phase G; requirements after “Ensure large libraries” were not present in the supplied file.
