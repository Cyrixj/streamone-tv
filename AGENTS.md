# StreamNit development guide

Shared instructions for every agent and developer. `CLAUDE.md` points here, so edit this file only. Current state and pending tests are in [DEVELOPMENT_STATUS.md](DEVELOPMENT_STATUS.md).

## Project

StreamNit (formerly StreamOne TV) is a native SwiftUI IPTV app for Apple TV, with a Windows companion for customizing the library. `StreamNitPhone/` is the iPhone app, which uses the same models, services and view models.

- Xcode project, scheme and target: `StreamOneTV`. Bundle ID: `com.streamone.tv`. Do not rename these, because signing and saved data depend on them.
- Minimum tvOS 16.0, Swift 5 mode. Test device: Apple TV 4K (3rd generation) on tvOS 26.
- Playback: AVPlayer, TVVLCKit 3.7.2 and the Metal player (KSPlayer, GPL v3). Both libraries are pinned in `scripts/setup-*.sh`.
- The owner works on Windows without a Mac. GitHub Actions builds the app, and the owner signs the unsigned IPA with FlareStore.

## Where things are

| Area | Files |
| --- | --- |
| Engine choice, fallback and VLC engine | `StreamOneTV/Services/PlaybackCoordinator.swift` |
| AVPlayer engine, policies and diagnostics data | `StreamOneTV/Services/PlaybackEngine.swift` |
| Metal player engine and KSPlayer adapter | `StreamOneTV/Services/MetalPlayback.swift` |
| Evidence that a picture is shown | `StreamOneTV/Services/PlaybackVideoMonitor.swift` |
| Fullscreen player, video surfaces, Diagnostics | `StreamOneTV/Views/PlaybackScreen.swift` |
| Player bar (banner and controls) | `StreamOneTV/Views/PlayerBar.swift` |
| Live TV categories and channel rows | `StreamOneTV/Views/LiveTVView.swift` |
| Logos, channel tiles and their colors | `StreamOneTV/Views/ChannelLogoImage.swift` |
| Provider API and stream addresses | `StreamOneTV/Services/XtreamAPIService.swift` |
| Playlist rules and sync on Apple TV | `PlaylistManager.swift`, `PlaylistSyncClient.swift`, `PlaylistAwareService.swift` in `StreamOneTV/Services/` |
| Windows companion | `PlaylistManager/`, tests in `PlaylistManagerTests/` |
| Theme and styling | `StreamOneTV/Views/StreamDesign.swift` |
| Video surfaces used by both apps | `StreamOneTV/Views/VideoSurfaces.swift` |
| iPhone app and its project description | `StreamNitPhone/`, `StreamNitPhone/project.yml` |

New Swift files of the Apple TV app must be added to `StreamOneTV.xcodeproj/project.pbxproj` by hand. XcodeGen creates the iPhone project during the build, so new files in `StreamNitPhone/` need no entry. A new shared view must be listed in `project.yml`.

## Storage rules

- An Apple TV lets the app write only to Caches, which tvOS may empty, and to UserDefaults (about 500 KB for the whole app). Application Support and Documents work only in the simulator. Keep anything that must survive in UserDefaults or the Keychain.

## Design rules

- The themes are Midnight (default), Warm Dusk and Deep Ocean. They share one layout and differ only in `StreamPalette`. Take colors from the palette, not from fixed values.
- The approved designs are wide channel rows without a preview column, one player bar, and a cream color for the focused row and button. Show no remaining time.
- Keep drawing cheap, because tvOS redraws the app for every frame of its zoom to the Home Screen. Do not use live glass, blur or masks on large areas, or wide shadows on translucent views. Only the logo tile uses `glassEffect`. This rule is for the Apple TV.
- Do not read `scenePhase` in large views. It rebuilds them when the app starts to leave the screen. Use the `UIApplication` notifications.
- tvOS moves focus back to the last used button when a fullscreen view closes, and a row in a lazy list cannot take focus before it exists. Use `FocusRestore` in both cases.

## iPhone rules

- Bundle ID `com.streamone.phone`, iOS 16 or later, for iPhone and iPad, sideways only. The owner has an iPhone 18 Pro Max and an iPad Air 5.
- Take every size from `PhoneLayout`, which scales with the screen and keeps content clear of the camera. iOS reports equal margins on both sides, so the camera's side comes from the orientation.
- The menu is at the left edge, with Settings at the bottom. It moves in when the camera is on the left. Its highlight follows a dragged finger, and Search opens the keyboard only when the finger stays there. Only the open page shows its name.
- The "Cinema" design (`PhoneCinema.swift`): Home, Movies and Series show one film in large letters. A first tap on a card changes it and a second one opens its page. A channel card starts the channel.
- The backgrounds are the drawn scenes of the previews (`PhoneScene.swift`), one per page, or one for the whole app if the viewer chooses it in Settings. `PhoneSceneLayer` in `PhoneMainView` draws them below all pages, so pages have no background of their own. `scripts/draw-phone-scenes.py` makes the pictures.
- A film's page shows the film's own wide picture, and so do Home, Movies and Series when the viewer turns it on in Settings (`phoneFullBleed`, `PhoneBackdrop`). `PhoneDetails` loads it, because lists contain only posters.
- In Live TV the channel plays behind the list (`PhonePlaybackLayer.Place`). A second tap, or the Full screen button, opens the player. On other pages the video is in the small box.
- The TV guide (`PhoneGuideView.swift`) is the second view of Live TV. `PhoneGuidePan` moves it sideways, because a SwiftUI gesture either blocks the vertical list or presses a channel. Turn it off below the player and pages.
- Channel management is in Settings on the phone (`PhoneManagementView.swift`), with separate parts for Live TV, movies and series. The iPhone app does not connect to the Windows companion. It uses the same `PlaylistRules`, changed through `PlaylistManager.change` and `applyLocalChanges`.
- In the fullscreen player, a vertical swipe changes the brightness in the left third and the volume in the right third (`PhoneLevels.swift`). Swiping down in the middle leaves the player.
- The cards at both sides of a live channel lead to its neighbours (`PhonePlayer.switchChannel`). They keep the list playback started from, skip headings, and open a stream only after the last of several quick taps.
- What floats uses Liquid Glass through `phoneGlass`. What scrolls uses `PhoneGloss`, which only looks like glass and is cheap to draw.
- Picture sizes are in `VideoPicture`. `PlaybackCoordinator.show(_:on:)` passes them to both players. Original and Zoom to fill are remembered, and the others end with the channel or film. VLC ignores a shape as wide as the screen, so Stretch scales its 16:9 picture.
- The app icon is `StreamNitPhone/AppIcon.icon`, with one SVG per layer and text as paths. XcodeGen 2.43 does not know this type, so `generate-phone-project.sh` sets it. Each layer needs its colors for dark mode too, because iOS otherwise darkens them. A fill in `icon.json` replaces the transparency of the SVG. `phone-icon.yml` draws all modes after a change.
- "Play on" (`PhoneCast.swift`) lists Chromecasts. Casting is only in the iPhone app: the owner does not want it in the Apple TV app.
- `PhoneChromecast.swift` speaks Google's Cast protocol and gives the stream address to the Chromecast's own player (`RemotePlayer` in `PlaybackCoordinator`), so nothing plays on the phone. HLS is chosen first, because Chromecasts do not play a plain transport stream. The address goes only to the Chromecast.
- If the Chromecast refuses the stream, VLC on the phone takes it and sends the picture (`VLCRendererItem`, found by VLC's Bonjour search, which keeps running while casting). VLC adds the model to the name, so match `title`. The app stays awake with silent sound while casting.
- `scripts/fake_chromecast.py` is the Chromecast of the UI tests. A second one with `--refuse-direct` tests the fallback.
- Each stream has its own Picture in Picture window, so `PhonePictureInPicture` closes it and opens a new one for the next stream. While it is open, the video stays full size behind the menu, because the window takes its picture from it. The simulator shows this window black, also when it works on a device.
- A picture that is small or behind the list stays so when another channel is opened. Only the viewer makes it fullscreen.
- Films skip 10 seconds. Holding and then sliding jumps to a time.
- One `PhonePlayer` plays everything. Fullscreen and the small box show the same video view, so playback does not restart.
- Guard Apple TV code in shared files with `#if os(tvOS)`. After a change to a shared file, build and test both apps.
- Players are Metal, then VLC, also for films. The owner asked to remove AVPlayer from the iPhone app. `PhoneMetalPlayer.swift` is the KSPlayer adapter with subtitles and Picture in Picture.
- KSPlayer publishes no iPhone build. `scripts/setup-phone-metal-player.sh` compiles its GPL source at a pinned commit, also for the simulator. Keep it a dynamic library: MobileVLCKit exports the functions of another FFmpeg version, and KSPlayer must not call those. `check-phone-ipa.py` checks this.

## Playback rules

- Only one engine and one provider connection at a time. Stop the current engine before the next one starts.
- An advancing clock does not prove that a picture is visible. Use the layer state for AVPlayer and displayed pictures for VLC.
- Pauses by tvOS, background time and interruptions are not stream failures.
- KSPlayer stays in its seeking state until `play()` or `pause()` is called. Both Metal adapters do this when a seek ends.
- Live TV tries Metal, AVPlayer, then VLC unless the viewer changes the order. Films and series start with AVPlayer, because Metal shows no subtitles yet.
- KSPlayer has no tvOS simulator build. Metal is compiled only into device builds, so its playback is tested on the Apple TV. Tests use a fake `MetalPlayerBackend`.
- Release VLC players only through `VLCRelease`. The library waits for its workers on release, which can freeze the app if it happens on the main thread.
- Each VLC or Metal engine owns its view. Show it through `VLCContainerView`.
- Do not switch the TV's display mode to match the video. It blacks out the screen. `MetalPlayerOptions` turns this off in KSPlayer, and `TVDisplayMode` keeps the mode the app started in while Match Content is on.
- Do not add MPV, a custom renderer or transcoding without the owner's approval.

## Build and test

| Workflow | Purpose | Duration |
| --- | --- | --- |
| `tvos-device-ipa.yml` | Unsigned ARM64 IPA with package checks | about 4 min |
| `tvos-build.yml` | Simulator build, unit and UI tests | about 30 min |
| `iphone-build.yml` | Unsigned IPA for iPhone and iPad, UI tests on a simulated Pro Max and iPad Air, screenshots in the log | about 20 min |
| `playlist-manager-windows.yml` | Windows companion. Run only when its source changes. | about 2 min |

- Start one with `gh workflow run <file> --ref <branch>`. Some branches also start the tvOS workflows on push.
- Add `[skip ci]` to commits that change only documentation.
- Use the device build first as a quick compile check.
- `-f log_previews=true` prints small interface screenshots into the log of `tvos-build.yml`, and `-f visual_4k=true` runs only the screenshots.
- Test media is generated by `scripts/playback_fixtures.py`. No provider account is needed.
- The simulator does not use Apple TV's hardware decoder. It cannot confirm 4K, HDR or provider streams.

## Safety

- Never commit, log or display provider addresses, user names, passwords, tokens or signing files. Stream URLs contain credentials.
- Never reset the owner's account, preferences, pairing or Windows companion data.
- Do not merge into `main` without the owner's explicit approval. Do not force-push, or delete branches, tags or build artifacts.
- Work on a separate branch and keep changes to the task.

## Delivery

Report the IPA location, source commit, SHA-256, workflow links, test counts and physical test steps. Keep automated results separate from tests on the Apple TV. A playback or sync problem is resolved only after the owner confirms it on the device. Update `DEVELOPMENT_STATUS.md` with each checkpoint.
