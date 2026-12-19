#!/bin/bash
# Generates StreamNitPhone/StreamNitPhone.xcodeproj from project.yml with a pinned XcodeGen.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
sha256="a4847ed77d3341a4d24049bc4424a3babca4c94ff1dcaaee923eaca2b32c678f"
temporary="$(mktemp -d "${TMPDIR:-/tmp}/streamnit-xcodegen.XXXXXX")"
trap 'rm -rf "$temporary"' EXIT
curl --fail --location --retry 3 --retry-all-errors --silent --show-error \
  https://github.com/yonaskolb/XcodeGen/releases/download/2.43.0/xcodegen.zip -o "$temporary/xcodegen.zip"
printf '%s  %s\n' "$sha256" "$temporary/xcodegen.zip" | shasum -a 256 -c -
unzip -q "$temporary/xcodegen.zip" -d "$temporary"
"$temporary/xcodegen/bin/xcodegen" generate --spec "$root/StreamNitPhone/project.yml" --project "$root/StreamNitPhone"
