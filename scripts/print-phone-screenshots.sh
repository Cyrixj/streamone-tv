#!/bin/bash
# Names the iPhone screenshots and prints small copies into the workflow log. They show test content only.
set -euo pipefail
mkdir -p "$2"
python3 - "$1" "$2" <<'PY'
import json, pathlib, re, shutil, sys
source, target = map(pathlib.Path, sys.argv[1:])
for test in json.loads((source / "manifest.json").read_text()):
    for item in test.get("attachments", []):
        name = re.match(r"Phone-([A-Za-z-]+)", item.get("suggestedHumanReadableName", ""))
        if name:
            shutil.copyfile(source / item["exportedFileName"], target / (name[1].strip("-") + ".png"))
PY
for file in "$2"/*.png; do
  name="$(basename "$file" .png)"
  small="$(mktemp).jpg"
  sips --resampleWidth 1434 -s format jpeg -s formatOptions 60 "$file" --out "$small" > /dev/null
  echo "PREVIEW-BEGIN $name"
  base64 -b 4000 -i "$small"
  echo "PREVIEW-END $name"
done
