# Playlist Manager Development Report

## Baseline

- Starting source commit `bd9c4072f7f82220b3b77d670afb790ea3d22af5`
- Development branch `feature/playlist-manager`
- Recovery tag `checkpoint/playlist-manager-bd9c407`
- Bundle identifier `com.streamone.tv`, tvOS 16 minimum

## Architecture

The Windows companion serves the browser only on loopback and exposes a separate HTTPS endpoint to private local addresses. Apple TV initiates pairing and synchronization. The browser edits a versioned draft on the PC. The app stores validated rules per provider account and pairing tokens in Keychain. The existing playback engines and build workflows remain in place.

Apple documents `NWListener` for tvOS in [Connecting a tvOS app to other devices](https://developer.apple.com/documentation/devicediscoveryui/connecting-a-tvos-app-to-other-devices-over-the-local-network). A listener inside the app would share its foreground lifecycle. Apple documents suspension in [background execution](https://developer.apple.com/documentation/uikit/about-the-background-execution-sequence) and notes tvOS networking limitations in [Choosing the right networking API](https://developer.apple.com/documentation/technotes/tn3151-choosing-the-right-networking-api). The companion avoids a continuously listening TV and uses foreground polling. [Local network privacy](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy) documents platform-specific behavior.

## Security

The browser listener checks the loopback host and origin, requires a per-process sign-in URL and an HttpOnly session cookie, requires a CSRF token for writes, and disallows framing. LAN requests require private source and destination addresses. TLS uses a generated certificate protected at rest by Windows DPAPI through [ASP.NET Core Data Protection](https://learn.microsoft.com/en-us/aspnet/core/security/data-protection/implementation/key-encryption-at-rest). The TV probes without secrets, then pins the fingerprint the user compares on both screens. Pairing requires local approval of a short-lived code. Sessions use random tokens stored as hashes on the PC and in Keychain on TV. Pairing is rate limited, sessions expire, and devices can be revoked. No provider URLs or login fields are sent to the companion. Do not forward ports. Software with access to the Windows user's process or console can access the local browser service.

## Library behavior

Rules filter categories before active indices are built. For a small enabled subset, the app requests `category_id` sequentially. If responses indicate the provider ignored the parameter, the app fetches the full response and filters it off the main actor. Large enabled subsets use one full request to limit request overhead. Optional on-demand PC metadata requests can fetch hidden categories. Search, artwork and EPG operate on the active library. Full-library mode bypasses visibility rules. Provider counts may be unavailable until metadata is requested.

## Validation and limitations

Validation is in progress. The Windows unit checks, loopback TLS integration and Edge interface tests passed with generated data. One local 100,000-item upload and persistence test took 601 ms. This is a Windows companion measurement and does not measure Apple TV performance. The simulator workflow now includes a loopback HTTPS fixture and a Siri Remote UI test. See the final report update for workflow results and artifact locations. Physical Apple TV behavior requires user testing. Synchronization stops while the app is suspended. Local PNG logo overrides are limited to 100 live channels and 256 × 256 pixels. Counts and searches cover cached metadata until additional categories are requested.
