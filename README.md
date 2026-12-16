# StreamOne TV

Native SwiftUI tvOS app for Apple TV 4K and later. It connects to an authorized Xtream Codes provider for Live TV, movies, series and programme information.

## Project setup

- Xcode project: `StreamOneTV.xcodeproj`
- Shared scheme: `StreamOneTV`
- App target: `StreamOneTV` (`com.streamone.tv`)
- SDK: `appletvos`
- Supported platforms: `appletvos appletvsimulator`
- Deployment target: tvOS 16.0
- Targeted device family: Apple TV (`3`)

The app uses native tvOS views and Siri Remote focus navigation. AVPlayer is the default playback engine, with TVVLCKit available as a fallback or manual selection.

The optional [Playlist Manager](PLAYLIST_MANAGER_GUIDE.md) synchronizes local library customizations from a Windows PC. The app keeps the last synchronized rules when the PC is offline.

## Provider login and network security

Enter your provider server address, username, and password on Apple TV. HTTPS is used if the address has no scheme. Credentials are stored in Apple Keychain only when “Remember login securely on this Apple TV” is enabled. Disconnect removes the saved login.

HTTP addresses are supported when a provider does not offer HTTPS. The app warns that HTTP is unencrypted and asks for confirmation before sending login details. The app's ATS setting permits these provider connections; use HTTPS whenever available.

## Tests

The shared `StreamOneTV` scheme includes parser, library performance, playback and Siri Remote navigation tests. The simulator workflow generates original media for playback tests and uses a debug-only provider mock. No subscription is required.

## App icon asset

The tvOS target references `StreamOneTV/Assets.xcassets/AppIcon.brandassets` as its `AppIcon` source. The catalog has layered Home screen and App Store icon slots but contains no image artwork. See [APPICON_REQUIREMENTS.md](APPICON_REQUIREMENTS.md) for required layer dimensions and how to populate the slots with original or properly licensed images.

## Open and build on a Mac

See [MAC_BUILD_GUIDE.md](MAC_BUILD_GUIDE.md) for Windows transfer, project inspection, simulator build, and physical-device signing steps.

Before opening the project, run `bash scripts/setup-tvvlckit.sh` from the repository root on macOS. This downloads the pinned official TVVLCKit release and verifies its SHA-256. The framework is kept in the ignored `Vendor` directory. See [third-party notices](ThirdPartyNotices.md).

Open `StreamOneTV.xcodeproj` in Xcode and choose the shared `StreamOneTV` scheme. The scheme is checked in under `StreamOneTV.xcodeproj/xcshareddata/xcschemes/`. The device workflow produces an unsigned IPA for external signing.
