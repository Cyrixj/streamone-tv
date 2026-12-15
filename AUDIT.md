# StreamOne TV — Technical Audit

**Updated:** 2026-12-15  
**Environment:** Windows. `xcodebuild` is not available on `PATH`; no Xcode or Apple tvOS SDK build was run.

## Scope and method

Inspected the current Xcode project, Swift sources, workspace, shared scheme, every asset-catalog `Contents.json`, the README, and app-icon requirements document. The asset JSON files were parsed as JSON, workspace and scheme files were parsed as XML, the scheme’s four buildable references were checked against the target object, and the PBX object identifiers and asset references were statically checked. These static checks do not prove that Xcode accepts or compiles the project.

## Confirmed correct items

### Native tvOS target and configuration

The project contains one `PBXNativeTarget` named `StreamOneTV`, with product type `com.apple.product-type.application` and product reference `StreamOneTV.app`. The app target remains configured as:

| Setting | Inspected value |
|---|---|
| `SDKROOT` | `appletvos` |
| `SUPPORTED_PLATFORMS` | `appletvos appletvsimulator` |
| `PRODUCT_BUNDLE_IDENTIFIER` | `com.streamone.tv` |
| `productType` | `com.apple.product-type.application` |
| `TVOS_DEPLOYMENT_TARGET` | `16.0` |
| `TARGETED_DEVICE_FAMILY` | `3` (Apple TV) |
| `SWIFT_VERSION` | `5.0` |

These target settings are present in both Debug and Release. The SwiftUI source files and home-screen behavior were preserved. No IPTV code or other feature was added.

### Shared scheme

A shared scheme now exists at `StreamOneTV.xcodeproj/xcshareddata/xcschemes/StreamOneTV.xcscheme`. Its XML parses with a `Scheme` root. All four `BuildableReference` entries point to target UUID `E10000000000000000000001`, target `StreamOneTV`, product `StreamOneTV.app`, in `container:StreamOneTV.xcodeproj`. The scheme includes build, test, launch, profile, analyze, and archive actions. The test action has no test targets because the project has none.

This verifies the checked-in XML and its textual target references. It does not verify Xcode’s scheme parser.

### tvOS AppIcon asset catalog and references

The target’s `Assets.xcassets` catalog is now an explicit `PBXFileReference` (`folder.assetcatalog`), is a child of the `StreamOneTV` source group, and is included in the target’s Resources build phase. Debug and Release set `ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon`, matching `Assets.xcassets/AppIcon.brandassets`.

The tvOS-specific `.brandassets` metadata declares two `primary-app-icon` stacks for the `tv` idiom: the Home screen stack (`400x240`) and App Store stack (`1280x768`). Both have Front, Middle, and Back layer folders and nested image-set metadata. All 16 asset-catalog JSON files parsed successfully; every stack and layer folder named in the metadata exists. The PBX UUID scan found no unresolved object IDs. No source file reference is missing.

No raster artwork is included. The image-set entries are intentionally empty wells with no filename references; they describe where artwork belongs but do not constitute a finished app icon. Requirements are documented in [APPICON_REQUIREMENTS.md](APPICON_REQUIREMENTS.md). No Top Shelf image sets are included because Top Shelf content is outside this minimal app’s scope.

Apple describes tvOS app icons as layered image stacks and documents the `.brandassets` format and icon roles in [Configuring your app icon](https://developer.apple.com/documentation/xcode/configuring-your-app-icon), the [tvOS app icon guidance](https://developer.apple.com/design/human-interface-guidelines/app-icons/), and the [Brand Assets asset-catalog format](https://developer.apple.com/library/archive/documentation/Xcode/Reference/xcode_ref-Asset_Catalog_Format/BrandAssetsType.html).

### SwiftUI API and Siri Remote focus review

The existing Swift files import only `SwiftUI`. No UIKit, iOS-only framework/API, iOS target, or `IPHONEOS_DEPLOYMENT_TARGET` was found. The target uses tvOS SDK/platform settings and Apple TV device family.

Static availability review found no SwiftUI API newer than tvOS 16: `.buttonStyle(.card)` is a tvOS card style available before tvOS 16; `@FocusState`/`.focused(_:equals:)` and `.foregroundStyle` also predate tvOS 16; `Color.gradient` is available starting with tvOS 16. Apple references: [CardButtonStyle](https://developer.apple.com/documentation/swiftui/cardbuttonstyle), [WWDC20: Build SwiftUI apps for tvOS](https://developer.apple.com/videos/play/wwdc2020/10042/), [FocusState](https://developer.apple.com/documentation/swiftui/focusstate/), [WWDC21: Direct and reflect focus in SwiftUI](https://developer.apple.com/videos/play/wwdc2021/10023/), [Color.gradient](https://developer.apple.com/documentation/swiftui/color/gradient), and [View.foregroundStyle](https://developer.apple.com/documentation/swiftui/view/foregroundstyle%28_%3A%29).

Each card is a native SwiftUI `Button`; `.buttonStyle(.card)` supplies tvOS focus treatment; each button has its own `@FocusState` value; and `.onAppear` requests initial focus on Live TV. This is structurally appropriate for directional focus and remote selection. Actual focus behavior and SF Symbol rendering still need simulator/device verification.

## Problems and remaining limitations

1. **Icon artwork is still absent.** The asset catalog structure and wells are present, but Xcode may report missing icon imagery and the app has no finished icon. Supply original or properly licensed images before claiming icon completeness or distributing the app.
2. **Xcode validity/build remain unverified.** The scheme and metadata passed static XML/JSON/reference checks only. Xcode’s PBX project parser and asset catalog compiler have not run here.
3. **Runtime focus, symbols, and device signing remain unverified.** These require an Apple TV simulator or physical Apple TV and a Mac signing setup for device installation.

The shared-scheme finding from the previous audit is addressed. The missing-asset-catalog finding is addressed at the structural/metadata level; actual icon artwork remains a deliberate input requirement, not a completed icon.

## Changes made

- Added the shared `StreamOneTV` scheme targeting the existing tvOS app target.
- Added `Assets.xcassets` and a tvOS `AppIcon.brandassets` structure with home-screen and App Store image-stack slots.
- Added `ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon` to Debug and Release and referenced the catalog in the project group and Resources phase.
- Added [APPICON_REQUIREMENTS.md](APPICON_REQUIREMENTS.md) and updated `README.md` to document the empty artwork wells.
- Did not change Swift source, tvOS deployment target, or implement IPTV functionality.

## Precise macOS build command

Run from the `outputs/StreamOneTV` project directory on a Mac with Xcode and the tvOS simulator SDK installed. This uses the shared scheme and builds the simulator app without code signing:

```sh
xcodebuild \
  -project StreamOneTV.xcodeproj \
  -scheme StreamOneTV \
  -configuration Debug \
  -sdk appletvsimulator \
  CODE_SIGNING_ALLOWED=NO \
  build
```

This command has not been run. Do not treat the project or empty icon wells as compile-verified until Xcode reports the result.