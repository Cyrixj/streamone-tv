# Playback recovery fixes

Branch `fix/playback-routing`, based on `a7de997`. Playlist sync code is unchanged.

## Changes

| Problem | Fix |
| --- | --- |
| One VLC channel following another kept the first channel's view | `VLCContainerView` swaps the hosted view, and an old preview cannot take it back |
| A pause made by tvOS became a playback failure after 20 seconds | System pauses stop the watchdog and show as paused |
| Returning from the Home Screen moved a healthy channel to VLC | Live streams are released in the background and reloaded in the same engine. Films continue from their position. |
| Play/Pause hid Retry and Play Again | On those screens Play retries and Pause does nothing |
| AVPlayer never reconnected | One reload in the same engine after a dropout, then the normal fallback. Another reload is allowed after 60 seconds. |
| An ended live playlist showed Play Again | It follows the reconnect rule |
| Resuming VLC after a pause of more than 15 seconds could count as a stall | The stall timer restarts on resume |
| No audio session | Category `playback`, mode `moviePlayback` |
| The jump to the live position counted as playback | `PlaybackClock` ignores starts, seeks and jumps |
| The decoder check stopped after 4 seconds | It runs until the attempt ends |

Diagnostics now show the build commit, whether the video layer was attached and on screen, the frame rate, the decoder check, and the codec and resolution of the last AVPlayer attempt.

## Channels without a picture in AVPlayer

Photos from the Apple TV on `ae6deea` showed a working video layer and a decoder that delivered no frames. The layer is not the cause on that channel.

- Live TV switches to VLC after 5 seconds of playback when the layer is attached and on screen, the frame rate is 0 and the decoder check found nothing. Without all of that evidence the limit stays at 18 seconds. Films and series keep 18 seconds.
- If VLC then shows a picture from the same address, the channel starts in VLC next time. The entry lasts 7 days, or 30 after a repeated failure. A new app build or tvOS version starts fresh.
- Network errors, missing layers and manual engine choices are never remembered. If the remembered choice fails, it is forgotten and AVPlayer is tried.
- Settings can forget all remembered players. Addresses are never stored.
- A healthy channel that needs more than 5 seconds for its first picture would also move to VLC until the entry expires.

## Not changed

The leading explanation is segments without IDR keyframes. The test stream `fixture-noidr.m3u8` gave the same silent decoder in AVPlayer on the simulator, and VLC displayed it. The provider stream has not been examined. Display mode matching for HDR is not included.

## Verification

Production source `ae6deea` was built with Xcode, AVFoundation and TVVLCKit on GitHub Actions. All 70 unit tests and 13 UI tests passed, including VLC channel switching, the failure screen, a 22-second system pause and a return from the background. [Simulator tests](https://github.com/Cyrixj/streamone-tv/actions/runs/50330728522) · [Device IPA](https://github.com/Cyrixj/streamone-tv/actions/runs/50330728580)

Reconnection, ended live playlists and films in the background were tested only in a Linux harness with simplified stand-ins for AVFoundation and TVVLCKit (20 scenarios, 54 checks). Audio interruptions and everything below still need the Apple TV.

## Physical checks

1. In Automatic, play a working channel, press Home, wait a minute and return. It should resume, and Diagnostics should still say AVPlayer.
2. In VLC mode, press Down several times. Every channel should show a picture.
3. Press Play/Pause on an error screen. It should try again.
4. Disconnect the network for about 10 seconds during a live channel.
5. Open a black channel in AVPlayer mode and photograph the AVFoundation section in Diagnostics.
