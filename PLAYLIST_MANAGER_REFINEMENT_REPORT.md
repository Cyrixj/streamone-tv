# Playlist Manager refinement

## Current implementation

The branch starts from the physically tested playback release on `main` at `8ce66e5`. The Windows companion already implements local pairing, category and item controls, favorites, custom live groups, duplicate suggestions, backups and versioned rule synchronization. The Apple TV stores rules by provider account and applies active filtering before library indexing. Narrow selections can use category requests. Other providers may require a complete catalog fetch followed by filtering.

The Apple TV connection indicator now waits for a successful sync before reporting a connection and resets when foreground synchronization stops. The Playlist Manager settings show the current rule version, connection status and a Sync Now button. A synchronization already in progress is not started a second time.

The companion and Apple TV use local account identifiers and rules. Provider credentials are kept out of the companion payload. Polling stops when the app is inactive. Physical pairing, reconnection and offline behavior still need testing with the user's devices.

## Windows companion

The [Windows workflow](https://github.com/Cyrixj/streamone-tv/actions/runs/50143580697) passed. The single-file launcher is at `C:\Users\Admin\Documents\Codex\2026-12-15\i-want-to-test-whether-you\outputs\StreamOneTV\ci-artifacts\playlist-refinement-eb5f365\windows\StreamOneTV-PlaylistManager.exe`. Launch it, open Synchronization in the browser, then on Apple TV open Playlist Manager settings and enter the PC HTTPS address. Compare the full fingerprints and approve the matching code in the browser. Save edits in the browser to synchronize while the TV app is active. See [the existing guide](PLAYLIST_MANAGER_GUIDE.md).

## Device IPA

The [unsigned device workflow](https://github.com/Cyrixj/streamone-tv/actions/runs/50143583730) passed structural validation for ARM64 tvOS and bundle ID `com.streamone.tv`. The IPA is `C:\Users\Admin\Documents\Codex\2026-12-15\i-want-to-test-whether-you\outputs\StreamOneTV\ci-artifacts\playlist-refinement-eb5f365\device\StreamOneTV-tvOS-unsigned.ipa`. Its SHA-256 is `34B0F9E2466C8D36F0227634CB2B89EFF4ACA9D6C239712284B104F19870D91A`. Installation and physical testing are outstanding.

## Remaining work

The current Windows UI and synchronization implementation require further review against the full refinement brief, including interrupted synchronization and physical reconnection. Large-library benchmarks and improvements need verified measurements. The complete simulator result must be recorded before claiming automated verification is complete.

## Generated library measurements

The simulator unit suite in [this run](https://github.com/Cyrixj/streamone-tv/actions/runs/50143581183/attempts/1) passed and produced the following seconds. The full columns measure indexing and search across all items. The active columns measure filtering plus indexing, followed by search within the retained items. These are simulator measurements, and the filter work is included in the active indexing figure.

| Total | Active | Full index | Full search | Filter and active index | Active search |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 30,000 | 500 | 0.086 | 0.057 | 0.044 | 0.001 |
| 30,000 | 1,000 | 0.090 | 0.072 | 0.047 | 0.002 |
| 30,000 | 5,000 | 0.090 | 0.057 | 0.071 | 0.010 |
| 30,000 | 10,000 | 0.089 | 0.057 | 0.100 | 0.019 |
| 60,000 | 500 | 0.170 | 0.110 | 0.084 | 0.001 |
| 60,000 | 1,000 | 0.174 | 0.120 | 0.096 | 0.002 |
| 60,000 | 5,000 | 0.181 | 0.103 | 0.101 | 0.009 |
| 60,000 | 10,000 | 0.170 | 0.109 | 0.132 | 0.017 |
| 100,000 | 500 | 0.303 | 0.205 | 0.140 | 0.001 |
| 100,000 | 1,000 | 0.293 | 0.174 | 0.131 | 0.002 |
| 100,000 | 5,000 | 0.268 | 0.176 | 0.161 | 0.009 |
| 100,000 | 10,000 | 0.300 | 0.193 | 0.209 | 0.020 |

The first simulator run passed 63 unit tests and failed two of 12 remote-navigation UI tests. A retry was requested. No physical-device performance or provider network savings have been measured.
