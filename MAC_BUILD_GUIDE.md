# StreamOne TV — First Mac Build Guide

This guide prepares the existing project for macOS/Xcode build verification. No build has been run.

This guide prepares the existing project for macOS/Xcode build verification. No build has been run. The steps match the checked-in files and distinguish simulator signing from physical-device signing.

## Project facts verified from the files

- Project: `StreamOneTV.xcodeproj`; shared scheme: `StreamOneTV`; app target: `StreamOneTV`.
- Product type: `com.apple.product-type.application`; product: `StreamOneTV.app`.
- `SDKROOT = appletvos`; `SUPPORTED_PLATFORMS = appletvos appletvsimulator`.
- `TVOS_DEPLOYMENT_TARGET = 16.0`; Apple TV device family is `3`.
- Bundle identifier: `com.streamone.tv`.
- App icon source: `Assets.xcassets/AppIcon.brandassets`, selected by `ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon`.
- Signing style is Automatic, but the project specifies no development team, signing identity, or provisioning profile.
- App icon image wells are empty. See [APPICON_REQUIREMENTS.md](APPICON_REQUIREMENTS.md).

The SwiftUI app design and focus behavior are unchanged. No IPTV functionality is present.

## 1. Export the complete project from Windows

From the workspace folder that contains `outputs`, run in PowerShell:

```powershell
Compress-Archive -Path .\outputs\StreamOneTV -DestinationPath .\StreamOneTV-mac-build.zip -Force
tar -tf .\StreamOneTV-mac-build.zip | Select-String 'project.pbxproj|StreamOneTV.xcscheme|Assets.xcassets|HomeView.swift|StreamOneTVApp.swift'
```

The ZIP listing should include the complete `.xcodeproj` bundle, including `project.pbxproj` and `xcshareddata/xcschemes/StreamOneTV.xcscheme`; both Swift files; and the nested `Assets.xcassets` files. Keep the directory tree and filenames (including spaces) intact. Do not export only `project.pbxproj` or only the Swift files. The current asset catalog has 16 `Contents.json` files and no image artwork.

If `tar` is unavailable, open the ZIP in File Explorer and inspect the same paths. Transfer the ZIP to the Mac using a USB drive or your usual file-transfer method.

## 2. Extract it on the Mac

This example assumes the ZIP is in Downloads:

```sh
mkdir -p "$HOME/Desktop/StreamOneTV-transfer"
unzip "$HOME/Downloads/StreamOneTV-mac-build.zip" -d "$HOME/Desktop/StreamOneTV-transfer"
PROJECT_PATH="$(find "$HOME/Desktop/StreamOneTV-transfer" -type d -name 'StreamOneTV.xcodeproj' -print -quit)"
if [ -z "$PROJECT_PATH" ]; then
  echo "StreamOneTV.xcodeproj was not found; check the ZIP and extraction path."
  exit 1
fi
PROJECT_DIR="$(dirname "$PROJECT_PATH")"
cd "$PROJECT_DIR"
pwd
```

`pwd` should show the folder that directly contains `StreamOneTV.xcodeproj`. From that folder, open the project in Xcode with:

```sh
open StreamOneTV.xcodeproj
```

## 3. Confirm Xcode and tvOS support

Run:

```sh
xcode-select -p
xcodebuild -version
xcodebuild -showsdks | grep -i tvos
```

The first command should point inside the selected Xcode developer directory. The SDK list should include tvOS. If Xcode or tvOS support is missing, install/select Xcode and install the tvOS platform in Xcode Settings > Components (some versions label this Platforms). Install a tvOS Simulator runtime too if none is available. Apple’s [Xcode components guide](https://developer.apple.com/documentation/xcode/downloading-and-installing-additional-xcode-components) describes platform and runtime installation.

## 4. Parse the project and confirm its scheme

Run both commands from `PROJECT_DIR`:

```sh
plutil -lint StreamOneTV.xcodeproj/project.pbxproj
xcodebuild -list -project StreamOneTV.xcodeproj
```

Expect `project.pbxproj: OK`. The `xcodebuild -list` output should identify project `StreamOneTV`, target `StreamOneTV`, Debug and Release configurations, and shared scheme `StreamOneTV`. `plutil` checks property-list syntax; `xcodebuild -list` asks Xcode to read the project and enumerate its targets/schemes. Apple documents `xcodebuild -list` in [TN2339](https://developer.apple.com/library/archive/technotes/tn2339/_index.html?product=WM).

If either command fails, save its full output and check the extracted paths and ZIP before editing project files.

## 5. Inspect available Apple TV simulator destinations

```sh
xcodebuild -showdestinations \
  -project StreamOneTV.xcodeproj \
  -scheme StreamOneTV
```

This lists destinations available to this scheme and does not build. Choose `Apple TV 4K (3rd generation)` if it appears under `tvOS Simulator`, and copy that row’s `id` UUID. Do not guess a simulator name or ID. If that model is absent, use another listed Apple TV simulator for the first compile or install a compatible runtime and check again. If no tvOS simulator destinations appear, verify the scheme in step 4 and install tvOS Simulator support. See Apple’s [run on simulated or physical devices guide](https://developer.apple.com/documentation/xcode/running-your-app-on-simulated-or-physical-devices).
## 6. Build for the Apple TV simulator

Replace the sample value with the UUID copied in step 5, then run from `PROJECT_DIR`:

```sh
SIMULATOR_ID='PASTE_SIMULATOR_UUID_HERE'
xcodebuild \
  -project StreamOneTV.xcodeproj \
  -scheme StreamOneTV \
  -configuration Debug \
  -destination "platform=tvOS Simulator,id=${SIMULATOR_ID}" \
  -derivedDataPath "$PWD/build/DerivedData" \
  CODE_SIGNING_ALLOWED=NO \
  build
```

The checked-in scheme’s Build action points to the `StreamOneTV` application target. This command builds that target for the chosen simulator. `CODE_SIGNING_ALLOWED=NO` applies only to this simulator build; it does not prepare the app for physical-device installation.

### Successful output and app location

A successful `xcodebuild` exits with status `0` and ends with:

```text
** BUILD SUCCEEDED **
```

The expected `.app` is a directory bundle at:

```text
build/DerivedData/Build/Products/Debug-appletvsimulator/StreamOneTV.app
```

Locate it with:

```sh
find "$PWD/build/DerivedData/Build/Products" -type d -name 'StreamOneTV.app' -print
```

If no path is printed, check the full build output, especially the first `error:` line and final build status. Warnings alone do not necessarily mean a build failed.

**Known asset limitation:** image wells in `AppIcon.brandassets` are empty. Xcode’s asset catalog compiler (`actool`) may warn or fail because the icon imagery is not supplied. If it reports a missing `AppIcon` or image error, add original or properly licensed artwork and the matching filenames as described in [APPICON_REQUIREMENTS.md](APPICON_REQUIREMENTS.md), then retry. No artwork was invented or included, and this guide does not assume those empty wells compile successfully.

## Common errors

| Message or symptom | What to check |
|---|---|
| `project.pbxproj` parse error or `plutil` failure | Recheck the ZIP/extraction and ensure the file was not resaved by a non-Xcode editor. Compare it with the source copy. |
| Scheme `StreamOneTV` not found | Confirm `StreamOneTV.xcodeproj/xcshareddata/xcschemes/StreamOneTV.xcscheme` survived transfer; rerun `xcodebuild -list`. |
| `Unable to find a destination` / no tvOS simulator rows | The selected ID is unavailable to this Xcode or a tvOS runtime is missing. Rerun `-showdestinations` and use a listed ID. |
| `AppIcon`, `actool`, or missing image error | The catalog wells are empty. Supply artwork per `APPICON_REQUIREMENTS.md`. |
| `Signing ... requires a development team` on the simulator | Confirm the destination is a tvOS Simulator and keep `CODE_SIGNING_ALLOWED=NO` in the simulator command. |
| No profile, signing identity, or certificate error on a device build | Physical signing is not configured or available. See the next section; do not guess certificate/profile values. |
| Project or scheme file not found | Run `pwd`; the current folder must directly contain `StreamOneTV.xcodeproj`. |

## 7. Prepare a physical Apple TV build separately

A simulator build does not verify device signing or installation. The project sets `CODE_SIGN_STYLE = Automatic`, but has no `DEVELOPMENT_TEAM`, `CODE_SIGN_IDENTITY`, or `PROVISIONING_PROFILE_SPECIFIER`. No valid certificate, team, or profile is assumed to exist. The configured bundle ID is `com.streamone.tv`; whether it is available under a specific team is unknown.

Before a physical build:

1. In Xcode, sign in with an Apple account that has the development access required by your team.
2. Pair the Apple TV with the Mac through Xcode’s Window > Devices and Simulators / Device Hub flow; follow the pairing prompts.
3. Select the `StreamOneTV` target and open **Signing & Capabilities**. Choose the correct team and confirm whether automatic signing is appropriate. The project default is Automatic.
4. Confirm that `com.streamone.tv` is unique for that team. If it is already registered, choose an identifier you control and update `PRODUCT_BUNDLE_IDENTIFIER` in both Debug and Release target configurations.
5. If automatic signing is enabled and the account has the necessary permissions, let Xcode report whether it can create/select the required app ID, certificate, and development provisioning profile. If not, obtain valid signing assets through your organization’s Apple developer process.
6. After pairing, rerun `xcodebuild -showdestinations -project StreamOneTV.xcodeproj -scheme StreamOneTV` and copy the physical Apple TV’s `id` (not a Simulator ID).

Use the physical-device platform and leave signing enabled. Replace the placeholder with that device ID:

```sh
DEVICE_ID='PASTE_PHYSICAL_APPLE_TV_ID_HERE'
xcodebuild \
  -project StreamOneTV.xcodeproj \
  -scheme StreamOneTV \
  -configuration Debug \
  -destination "platform=tvOS,id=${DEVICE_ID}" \
  -derivedDataPath "$PWD/build/DerivedData" \
  build
```

A device build can fail until the correct signing team/assets are configured. That is a signing setup result, not by itself evidence of a Swift source error. Apple’s [physical-device and code-signing guide](https://developer.apple.com/documentation/xcode/running-your-app-on-simulated-or-physical-devices) describes account, team, bundle ID, and provisioning setup. This guide does not claim those credentials exist or are compatible.

## References

- [Xcode command-line tool reference](https://developer.apple.com/documentation/xcode/xcode-command-line-tool-reference)
- [Running on simulated or physical devices](https://developer.apple.com/documentation/xcode/running-your-app-on-simulated-or-physical-devices)
- [Installing Xcode components](https://developer.apple.com/documentation/xcode/downloading-and-installing-additional-xcode-components)
- [APPICON_REQUIREMENTS.md](APPICON_REQUIREMENTS.md)
- [AUDIT.md](AUDIT.md)