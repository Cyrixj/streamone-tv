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
