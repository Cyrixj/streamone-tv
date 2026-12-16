#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
destination="$root/Vendor"
version="3.7.2"
url="https://download.videolan.org/cocoapods/prod/TVVLCKit-3.7.2-3e42ae47-79128878.tar.xz"
sha256="fa264c2eb17d648669d9d12b51e76e5b6769828354517d09b340387b30825f58"

if [[ -d "$destination" ]]; then
  if [[ -f "$destination/TVVLCKit.xcframework/Info.plist" && -f "$destination/TVVLCKit-COPYING.txt" && -f "$destination/version.txt" ]] &&
     [[ "$(cat "$destination/version.txt")" == "$version $sha256" ]]; then
    echo "TVVLCKit $version is already prepared."
    exit 0
  fi
  echo "Vendor already exists and is not the expected installation. Inspect it before continuing." >&2
  exit 1
fi

temporary="$(mktemp -d "${TMPDIR:-/tmp}/streamone-vlc.XXXXXX")"
trap 'rm -rf "$temporary"' EXIT
curl --fail --location --retry 3 --silent --show-error "$url" -o "$temporary/archive.tar.xz"
printf '%s  %s\n' "$sha256" "$temporary/archive.tar.xz" | shasum -a 256 -c -
tar -xJf "$temporary/archive.tar.xz" -C "$temporary" \
  TVVLCKit-binary/TVVLCKit.xcframework TVVLCKit-binary/COPYING.txt
mkdir "$temporary/Vendor"
mv "$temporary/TVVLCKit-binary/TVVLCKit.xcframework" "$temporary/Vendor/"
mv "$temporary/TVVLCKit-binary/COPYING.txt" "$temporary/Vendor/TVVLCKit-COPYING.txt"
printf '%s %s\n' "$version" "$sha256" > "$temporary/Vendor/version.txt"
mv "$temporary/Vendor" "$destination"
echo "Prepared official TVVLCKit $version."
