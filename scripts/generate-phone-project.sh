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
# This XcodeGen does not know the type of a layered icon yet.
python3 - "$root/StreamNitPhone/StreamNitPhone.xcodeproj/project.pbxproj" <<'PY'
import pathlib, re, sys
path = pathlib.Path(sys.argv[1])
lines, changed = path.read_text().splitlines(keepends=True), 0
for number, line in enumerate(lines):
    if "isa = PBXFileReference" in line and "AppIcon.icon" in line:
        line = re.sub(r"(lastKnownFileType|explicitFileType) = [^;]+; ", "", line)
        lines[number] = line.replace("isa = PBXFileReference; ", "isa = PBXFileReference; lastKnownFileType = folder.iconcomposer.icon; ")
        changed += 1
assert changed == 1, changed
path.write_text("".join(lines))
PY
