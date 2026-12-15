# StreamOne TV

A minimal native SwiftUI tvOS application project for Apple TV 4K (3rd generation).

## Project setup

- Xcode project: `StreamOneTV.xcodeproj`
- Shared scheme: `StreamOneTV`
- App target: `StreamOneTV` (`com.apple.product-type.application`)
- SDK: `appletvos`
- Supported platforms: `appletvos appletvsimulator`
- Deployment target: tvOS 16.0
- Targeted device family: Apple TV (`3`)
- Bundle identifier: `com.streamone.tv`

The home screen has three native SwiftUI buttons for Live TV, Movies, and Series. Their tvOS card style and focus state support Siri Remote focus navigation. No streaming or IPTV behavior is included.

## App icon asset

The tvOS target references `StreamOneTV/Assets.xcassets/AppIcon.brandassets` as its `AppIcon` source. The catalog has layered Home screen and App Store icon slots but contains no image artwork. See [APPICON_REQUIREMENTS.md](APPICON_REQUIREMENTS.md) for required layer dimensions and how to populate the slots with original or properly licensed images.

## Open and build on a Mac

See [MAC_BUILD_GUIDE.md](MAC_BUILD_GUIDE.md) for the Windows transfer, project inspection, simulator build, and physical-device signing steps.

Open `StreamOneTV.xcodeproj` in Xcode and choose the shared `StreamOneTV` scheme. The scheme is checked in under `StreamOneTV.xcodeproj/xcshareddata/xcschemes/`. Choose an Apple TV simulator or connect a device. Device installation requires signing settings appropriate to the Mac's Apple developer setup.

The project files were inspected on Windows. This environment does not include Xcode, the Apple tvOS SDK, or an Apple TV simulator; the project has not been compiled, launched, or device-tested here. The icon image wells are intentionally empty and require artwork before icon behavior or distribution can be verified.