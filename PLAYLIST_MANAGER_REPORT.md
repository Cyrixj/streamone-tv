# Playlist Manager Development Report

## Baseline

- Starting source commit `bd9c4072f7f82220b3b77d670afb790ea3d22af5`
- Development branch `feature/playlist-manager`
- Recovery tag `checkpoint/playlist-manager-bd9c407`
- Bundle identifier `com.streamone.tv`, tvOS 16 minimum
- Release app source and validated IPA commit `f663224e7183a5462f21c827945b30e0f036d2e0`
- Follow-up test diagnostics and comparative benchmarks were added in `0b79c34`. The release source is restored to the validated version. The follow-up test changes have not run because GitHub Actions could not start jobs.

## Architecture

The Windows companion serves the browser only on loopback and exposes a separate HTTPS endpoint to private local addresses. Apple TV initiates pairing and synchronization. The browser edits a versioned draft on the PC. The app stores validated rules per provider account and pairing tokens in Keychain. The existing playback engines and build workflows remain in place.

Apple documents `NWListener` for tvOS in [Connecting a tvOS app to other devices](https://developer.apple.com/documentation/devicediscoveryui/connecting-a-tvos-app-to-other-devices-over-the-local-network). A listener inside the app would share its foreground lifecycle. Apple documents suspension in [background execution](https://developer.apple.com/documentation/uikit/about-the-background-execution-sequence) and notes tvOS networking limitations in [Choosing the right networking API](https://developer.apple.com/documentation/technotes/tn3151-choosing-the-right-networking-api). The companion avoids a continuously listening TV and uses foreground polling. [Local network privacy](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy) documents platform-specific behavior.

## Security

The browser listener checks the loopback host and origin, requires a per-process sign-in URL and an HttpOnly session cookie, requires a CSRF token for writes, and disallows framing. LAN requests require private source and destination addresses. TLS uses a generated certificate protected at rest by Windows DPAPI through [ASP.NET Core Data Protection](https://learn.microsoft.com/en-us/aspnet/core/security/data-protection/implementation/key-encryption-at-rest). The TV probes without secrets, then pins the fingerprint the user compares on both screens. Pairing requires local approval of a short-lived code. Sessions use random tokens stored as hashes on the PC and in Keychain on TV. Pairing is rate limited, sessions expire, and devices can be revoked. No provider URLs or login fields are sent to the companion. Do not forward ports. Software with access to the Windows user's process or console can access the local browser service.

## Library behavior

Rules filter categories before active indices are built. For a small enabled subset, the app requests `category_id` sequentially. If responses indicate the provider ignored the parameter, the app fetches the full response and filters it off the main actor. Large enabled subsets use one full request to limit request overhead. Optional on-demand PC metadata requests can fetch hidden categories. Search, artwork and EPG operate on the active library. Full-library mode bypasses visibility rules. Provider counts may be unavailable until metadata is requested.

## Completed functionality

- Account-scoped visibility rules, category and item names and ordering, live custom groups, favourite overrides, local PNG logos, duplicate suggestions and reversible changes.
- A Windows browser interface with paginated searches, bulk editing, synchronization status and versioned backup import and export.
- Sequential category-specific requests for small enabled subsets, with full-response filtering when a provider ignores the category parameter. Active indices are built after filtering. Full-library mode remains available.
- Foreground polling, persisted rules, version checks, atomic saves, pairing revocation and optional diagnostics. Playback is allowed to finish before a pending library refresh is displayed.

## Validation

- [Windows workflow](https://github.com/Cyrixj/streamone-tv/actions/runs/49813944699) succeeded. Companion unit checks, TLS pairing and authorization, restart persistence, conflict handling, revocation and the Edge interface passed using generated data. The hosted 100,000-item upload and persistence test took 652 ms. A local recheck passed in 149 ms.
- [Device IPA workflow](https://github.com/Cyrixj/streamone-tv/actions/runs/49813944447) succeeded. The report verified `com.streamone.tv`, ARM64, Mach-O tvOS device platform 3, the Payload layout and embedded TVVLCKit. No simulator images, signing material or provisioning profiles were found. The source asset catalog has no file-backed artwork, so no `Assets.car` was emitted. FlareStore import and signing remain untested.
- [Simulator workflow](https://github.com/Cyrixj/streamone-tv/actions/runs/49813944378) built, booted, installed and launched the app. All 44 unit tests passed, including playback and playlist rules. Five of six UI tests passed. The playlist synchronization UI test timed out without showing the renamed news category and still showed the sports category. The cause remains unconfirmed. This workflow failed.
- Follow-up [simulator](https://github.com/Cyrixj/streamone-tv/actions/runs/49818230720), [device](https://github.com/Cyrixj/streamone-tv/actions/runs/49818230750) and [Windows](https://github.com/Cyrixj/streamone-tv/actions/runs/49818230862) jobs did not start. GitHub reported failed recent payments or a spending limit. No billing settings were changed. The new diagnostic output and direct comparison tests await a working Actions run.

## Generated benchmarks

The following seconds come from the failed simulator run’s passing unit tests. Each filtered measurement includes filtering and index construction. The unrestricted index timings come from a separate test with 300 categories, so these are indicative measurements, not a controlled before-and-after comparison.

| Channels | Unrestricted index | 500 active | 1,000 active | 5,000 active | 10,000 active |
| --- | ---: | ---: | ---: | ---: | ---: |
| 30,000 | 0.167 | 0.053 | 0.058 | 0.099 | 0.208 |
| 60,000 | 0.623 | 0.135 | 0.253 | 0.125 | 0.241 |
| 100,000 | 0.478 | 0.233 | 0.189 | 0.207 | 0.263 |

Unrestricted decoding took 0.822, 1.521 and 2.257 seconds for 30,000, 60,000 and 100,000 channels respectively. Reported test-process resident memory was approximately 170, 180 and 194 MiB. The maximum main-actor heartbeat gap was 26 ms. Generated 60,000-movie and 60,000-series decoding took 1.616 and 0.612 seconds. A separate 30,000-each movie and series decode and filter test took 1.186 seconds. These measurements do not establish physical Apple TV performance. Network savings, peak memory, artwork and EPG request counts have not been measured end to end.

## Artifacts

The validated IPA is saved locally at `C:\Users\Admin\Documents\Codex\2026-12-15\i-want-to-test-whether-you\outputs\StreamOneTV\ci-artifacts\playlist-manager-f663224\device\StreamOneTV-tvOS-unsigned.ipa`. Its SHA-256 is `bf47384b79e6e9d458db511d69d717522a9b5b1da57aeea4f5b6b1915c036c13`. The build report is in the adjacent `report` directory. The Windows launcher is in the adjacent `windows` directory as `StreamOneTV-PlaylistManager.exe`.

## Remaining limitations

- The simulator synchronization UI test needs diagnosis and a passing rerun. The latest follow-up tests have not executed on macOS. No physical Apple TV or authorized provider was tested.
- Synchronization pauses when tvOS suspends the app and resumes when it becomes active. The PC can be switched off after rules are applied.
- Provider counts and searches cover cached metadata until more categories are requested. Requesting all metadata can generate substantial provider traffic. Providers without category filtering require a full response.
- Local PNG overrides are limited to 100 live channels and 256 × 256 pixels. Physical playback, focus restoration and provider-specific behavior remain to be verified.

## Physical Apple TV checklist

1. Keep the stabilization IPA. Sign and install the new device IPA using the established workflow.
2. Start the Windows companion, allow private-network access, and compare the full certificate fingerprints before approving the pairing code.
3. Disable full-library mode, hide a category and an item, rename a group, and choose Save & Sync. Check Live TV, movies, series, search, favourites and EPG.
4. Restart the app and disconnect the PC. Confirm rules persist. Reconnect and verify subsequent changes, including while a channel is playing.
5. Test backup import, restoration, device revocation and remote-management disable. Compare diagnostics in full-library and filtered modes on the same device.
