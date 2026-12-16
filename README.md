# StreamOne TV

Native SwiftUI tvOS app for Apple TV 4K and later. Phase 1 connects to an Xtream Codes compatible provider and displays Live TV categories and channels.

## Project setup

- Xcode project: `StreamOneTV.xcodeproj`
- Shared scheme: `StreamOneTV`
- App target: `StreamOneTV` (`com.streamone.tv`)
- SDK: `appletvos`
- Supported platforms: `appletvos appletvsimulator`
- Deployment target: tvOS 16.0
- Targeted device family: Apple TV (`3`)

The app uses a native tvOS login and Live TV interface with Siri Remote focus navigation. Movies, series, EPG, and video playback are outside Phase 1.

## Provider login and network security

Enter your provider server address, username, and password on Apple TV. HTTPS is used if the address has no scheme. Credentials are stored in Apple Keychain only when “Remember login securely on this Apple TV” is enabled. Disconnect removes the saved login.

HTTP addresses are supported when a provider does not offer HTTPS. The app warns that HTTP is unencrypted and asks for confirmation before sending login details. The app's ATS setting permits these provider connections; use HTTPS whenever available.

## Tests

The shared `StreamOneTV` scheme includes parser and login-validation unit tests with generic JSON fixtures and tvOS UI tests for login fields and Siri Remote Live TV category navigation. The authenticated navigation test uses a debug-only in-app mock and does not contact a provider.

## App icon asset

The tvOS target references `StreamOneTV/Assets.xcassets/AppIcon.brandassets` as its `AppIcon` source. The catalog has layered Home screen and App Store icon slots but contains no image artwork. See [APPICON_REQUIREMENTS.md](APPICON_REQUIREMENTS.md) for required layer dimensions and how to populate the slots with original or properly licensed images.

## Open and build on a Mac

See [MAC_BUILD_GUIDE.md](MAC_BUILD_GUIDE.md) for Windows transfer, project inspection, simulator build, and physical-device signing steps.

Open `StreamOneTV.xcodeproj` in Xcode and choose the shared `StreamOneTV` scheme. The scheme is checked in under `StreamOneTV.xcodeproj/xcshareddata/xcschemes/`. Choose an Apple TV simulator or connect a device. Device installation requires signing settings appropriate to the Mac's Apple developer setup.
