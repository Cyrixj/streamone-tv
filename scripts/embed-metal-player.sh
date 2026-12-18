#!/bin/bash
# Xcode build phase. Copies the Metal player into device builds only.
set -euo pipefail

source="$SRCROOT/Vendor/Metal"
if [[ "${PLATFORM_NAME:-}" != "appletvos" || ! -d "$source" ]]; then
  exit 0
fi
frameworks="$TARGET_BUILD_DIR/$FRAMEWORKS_FOLDER_PATH"
resources="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH"
mkdir -p "$frameworks"
for framework in "$source"/*.framework; do
  rsync -a --delete --exclude Headers --exclude Modules --exclude _CodeSignature "$framework" "$frameworks/"
  if [[ "${CODE_SIGNING_ALLOWED:-NO}" == "YES" && -n "${EXPANDED_CODE_SIGN_IDENTITY:-}" ]]; then
    codesign --force --sign "$EXPANDED_CODE_SIGN_IDENTITY" --preserve-metadata=identifier,entitlements \
      "$frameworks/$(basename "$framework")"
  fi
done
cp "$source/KSPlayer-LICENSE.txt" "$source/FFmpegKit-LICENSE.txt" "$resources/"
