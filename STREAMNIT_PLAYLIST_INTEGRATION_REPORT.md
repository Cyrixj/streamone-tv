# StreamNit Playlist Manager integration

The integration worktree starts at StreamNit `22168de` and includes the completed refinement from `eb5f365`. The user confirmed Home, Live TV, remote navigation, Back, preview, fullscreen expansion, HD, Full HD, MPEG-TS and 4K on an Apple TV running the earlier `8f33b1b` IPA. Movies and Series playback still await physical validation. The stable releases and paused refinement branch are preserved.

## Synchronization findings

- Home shelves loaded on entry and never listened for updated playlist rules. A save could reach the TV and update other tabs while Home still showed its old rows. The Home shelf tasks now reload when this account receives a playlist or Favorites change notification.
- Windows displays the saved configuration version, the version offered in a sync response and the version the TV confirms it has saved. A successful poll or offer alone cannot establish that the TV refreshed its visible library. The TV shows pending refresh during playback, the last attempt, the last successful sync and original, active and hidden counts when the provider count is available.
- Full Library Mode overrides visibility rules. The Windows synchronization screen exposes the mode, and the existing visibility controls switch the draft into filtered mode. The browser still requires Save & Sync. Neither the browser state nor the physical Apple TV's logs were available during this investigation, so the user's original failure cannot be assigned to a single cause.
- The existing HTTPS transport, scoped configuration, validation, atomic file replacement, active-library filtering, artwork/EPG behavior and playback-safe refresh remain in use.

## Discovery and pairing

Windows publishes `_streamnit._tcp.local` using the native Windows DNS-SD API. tvOS browses using Network.framework. Discovery publishes the machine name and a certificate fingerprint prefix as a routing hint. The full stored pin must match before an automatically rediscovered address receives an authorization token. A new connection still requires comparing the full fingerprint and approving the one-time code on Windows. Removing the fingerprint comparison securely requires an independently reviewed authentication mechanism and stays open. [Microsoft DNS-SD registration API](https://learn.microsoft.com/en-us/windows/win32/api/windns/nf-windns-dnsserviceregister) · [Apple resolved network endpoint](https://developer.apple.com/documentation/network/nwpath/remoteendpoint)

The Windows browser can close while the companion process remains open. Startup and tray controls were not implemented. Discovery, changed-address reconnection and firewall behavior still require testing between a Windows PC and the physical Apple TV. Manual connection remains available under Advanced.

## Remote and provider login

Down advances and Up goes back in the active channel queue during fullscreen video and the noninteractive channel banner. The queue uses the complete filtered ordering when the selected row comes from a later page. Interactive overlays retain directional focus handling. Manual and saved HTTP provider logins proceed directly, with the existing credential storage and provider authentication error handling. HTTPS trust and Playlist Manager certificate pinning are separate and remain in force.

## Physical checks

1. Launch the Windows companion, open Playlist Manager on Apple TV and select the advertised PC. Compare the fingerprint and approve the pairing code. If discovery is blocked, use the Windows address under Advanced.
2. Turn off Full Library Mode, hide a test category and choose Save & Sync. Compare the Windows saved version with the version saved on Apple TV, then check that the category and channels disappear from Live TV, Home and Search. Test during playback and after leaving playback.
3. Close the Windows browser, change a rule after reopening it, then restart the companion or change the PC's local address. Confirm the TV reconnects with its existing pin and retains its customized library when the PC is off.
4. Test Down and Up through a reordered or filtered category, Favorites and a custom group. Open an interactive overlay and confirm directional focus and Back. Recheck direct HTTP login and saved login with an authorized provider.

The existing refinement benchmark and earlier physically validated StreamNit results are documented in the [Playlist Manager checkpoint](https://github.com/Cyrixj/streamone-tv/blob/064653b/PLAYLIST_MANAGER_CHECKPOINT.md) and [StreamNit UI report](STREAMNIT_UI_REPORT.md).

## Builds

- Windows companion, browser integration and unit checks passed for `f69febd`. The self-contained launcher is in the original workspace at `ci-artifacts/streamnit-playlist-integration/windows/StreamNit-PlaylistManager.exe`. [Windows run](https://github.com/Cyrixj/streamone-tv/actions/runs/50287247060) · [Windows artifact](https://github.com/Cyrixj/streamone-tv/actions/runs/50287247060/artifacts/17221632256)
- The device workflow passed for `6a108f5`. The local file is `ci-artifacts/streamnit-playlist-integration/device/StreamNit-tvOS-unsigned.ipa`. The ZIP, ARM64 executable, `com.streamone.tv` bundle identifier and Bonjour declaration were independently verified. SHA-256 is `4462800dd84217c2845e5cf3ba492b6a3cf8b35a5c227973b2ae89964e9307fa`. Subsequent commits change Windows, docs or tests only. [Device run](https://github.com/Cyrixj/streamone-tv/actions/runs/50287032323) · [IPA artifact](https://github.com/Cyrixj/streamone-tv/actions/runs/50287032323/artifacts/17222593036)

## Automated verification

The IPA's production source passed 65 unit tests and 13 UI tests on the hosted tvOS simulator. The loopback playlist test confirmed that an updated rule renamed the visible category and removed the hidden Sports category and channel from Live TV. The remote test exercised both directions, playback controls and channel overlays. Both direct and saved HTTP login tests passed. The Windows integration separately verified saving, version conflict handling, restart persistence, pairing revocation and the browser interface with the real Windows service. A physical Windows-to-Apple TV test is still needed to cover discovery, a changed LAN address and the live save-to-screen path on the user's network. [Simulator run](https://github.com/Cyrixj/streamone-tv/actions/runs/50287028287) · [Windows integration run](https://github.com/Cyrixj/streamone-tv/actions/runs/50287247060)

The follow-up run passed the stricter `testLiveRemoteSwitchingAndOverlay` in 37 seconds. The test pressed Down while the playback controls were open and confirmed the channel stayed unchanged. The run later stalled during playback unit testing and was canceled. The completed production-source run above supplies the full-suite result. [Follow-up run log](https://github.com/Cyrixj/streamone-tv/actions/runs/50287504604/job/155109049219)

## Generated-library benchmark

Times are seconds on the hosted Apple Silicon simulator. Filter + index includes the pass over the complete generated catalog.

| Total | Active | Full index | Full search | Filter + index | Active search |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 30,000 | 500 | 0.037 | 0.024 | 0.036 | 0.009 |
| 30,000 | 1,000 | 0.028 | 0.046 | 0.020 | 0.001 |
| 30,000 | 5,000 | 0.030 | 0.034 | 0.037 | 0.006 |
| 30,000 | 10,000 | 0.029 | 0.035 | 0.045 | 0.012 |
| 60,000 | 500 | 0.077 | 0.057 | 0.039 | 0.000 |
| 60,000 | 1,000 | 0.076 | 0.052 | 0.033 | 0.001 |
| 60,000 | 5,000 | 0.089 | 0.075 | 0.045 | 0.006 |
| 60,000 | 10,000 | 0.097 | 0.071 | 0.067 | 0.009 |
| 100,000 | 500 | 0.120 | 0.098 | 0.062 | 0.000 |
| 100,000 | 1,000 | 0.122 | 0.111 | 0.071 | 0.001 |
| 100,000 | 5,000 | 0.125 | 0.107 | 0.062 | 0.004 |
| 100,000 | 10,000 | 0.103 | 0.100 | 0.088 | 0.010 |

The Windows runner measured 244 ms to upload and persist 100,000 generated items. Acquiring and decoding a complete provider catalog remains a cost when category-specific requests are unavailable. Physical startup, memory, artwork and EPG performance, discovery latency and reconnect latency remain unmeasured. [Simulator benchmark](https://github.com/Cyrixj/streamone-tv/actions/runs/50287028287) · [Windows benchmark](https://github.com/Cyrixj/streamone-tv/actions/runs/50287247060)
