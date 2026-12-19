#!/bin/bash
# Fetches the iPhone build of VLCKit. It has the same version as TVVLCKit.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
destination="$root/Vendor/Phone"
version="3.7.2"
url="https://download.videolan.org/pub/cocoapods/prod/MobileVLCKit-3.7.2-3e42ae47-79128878.tar.xz"
sha256="77b867667e5e62aa4062e71b7a4f76a0e2f505425916091c0eb0f94d9ad4af80"

if [[ -d "$destination" ]]; then
  if [[ -f "$destination/version.txt" && "$(cat "$destination/version.txt")" == "$version $sha256" ]]; then
    echo "MobileVLCKit $version is already prepared."
    exit 0
  fi
  echo "Vendor/Phone already exists and is not the expected installation. Inspect it before continuing." >&2
  exit 1
fi

temporary="$(mktemp -d "${TMPDIR:-/tmp}/streamnit-phone-vlc.XXXXXX")"
trap 'rm -rf "$temporary"' EXIT
curl --fail --location --retry 3 --retry-all-errors --silent --show-error "$url" -o "$temporary/archive.tar.xz"
printf '%s  %s\n' "$sha256" "$temporary/archive.tar.xz" | shasum -a 256 -c -
mkdir "$temporary/archive"
tar -xJf "$temporary/archive.tar.xz" -C "$temporary/archive"
framework="$(find "$temporary/archive" -maxdepth 3 -type d -name MobileVLCKit.xcframework -print -quit)"
license="$(find "$temporary/archive" -maxdepth 3 -type f -name COPYING.txt -print -quit)"
mkdir "$temporary/Phone"
mv "$framework" "$temporary/Phone/"
mv "$license" "$temporary/Phone/MobileVLCKit-COPYING.txt"
printf '%s %s\n' "$version" "$sha256" > "$temporary/Phone/version.txt"
mkdir -p "$root/Vendor"
mv "$temporary/Phone" "$destination"
echo "Prepared official MobileVLCKit $version."
