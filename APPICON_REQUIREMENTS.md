# StreamOne TV App Icon asset requirements

The target uses the tvOS brand-asset format: `StreamOneTV/Assets.xcassets/AppIcon.brandassets`. Its build setting is `ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon`. The asset catalog includes two image stacks, each split into Back, Middle, and Front layers. Each layer has an empty `Content.imageset` slot. No image artwork has been generated or included.

## Artwork to provide

Use original artwork or artwork that you have permission to use. Keep the three layers visually aligned on the same landscape canvas so tvOS can create its focus parallax effect.

| Asset | Canvas / catalog size | Required layer treatment |
|---|---:|---|
| Home screen app icon | 800 × 480 px for 2× artwork (400 × 240 px at 1×); asset manifest entry is `400x240` | Back: opaque, full-bleed background. Middle and Front: transparent PNG layers containing the separated foreground elements. |
| App Store icon | 1280 × 768 px at 1×; asset manifest entry is `1280x768` | Back: opaque background. Middle and Front: transparent PNG layers. |

The image-set metadata currently provides 1× and 2× wells for the Home screen stack and a 1× well for the App Store stack. Place PNGs in the matching `Content.imageset` folders and add their filenames to the corresponding `Contents.json` entries. The background layer should not have transparency; the foreground layers may use alpha. Keep important content inside the tvOS icon safe area and review the parallax crop in Xcode.

No Top Shelf image set is included because this minimal app does not implement Top Shelf content. App Store submission and simulator validation require the icon wells to be filled and checked in Xcode. Apple describes tvOS icons as layered assets; see [Configuring your app icon](https://developer.apple.com/documentation/xcode/configuring-your-app-icon), the [tvOS app icon guidance](https://developer.apple.com/design/human-interface-guidelines/app-icons/), and the [Brand Assets asset-catalog format](https://developer.apple.com/library/archive/documentation/Xcode/Reference/xcode_ref-Asset_Catalog_Format/BrandAssetsType.html).
