#!/bin/bash
# Prints small copies of named interface screenshots into the workflow log, for reviews without artifact access.
# The screenshots come from test fixtures and contain no account data.
set -euo pipefail
folder="$1"
for name in Midnight-Home Midnight-LiveTV Midnight-LiveTVCategoryFocus Midnight-ChannelBanner Midnight-PlaybackControls \
  Midnight-ChannelSidebar Midnight-MovieDetails Midnight-Settings WarmDusk-LiveTV WarmDusk-PlaybackControls \
  DeepOcean-LiveTV DeepOcean-PlaybackControls; do
  [[ -f "$folder/$name.png" ]] || continue
  small="$(mktemp).jpg"
  sips --resampleWidth 1280 -s format jpeg -s formatOptions 60 "$folder/$name.png" --out "$small" > /dev/null
  echo "PREVIEW-BEGIN $name"
  base64 -b 4000 -i "$small"
  echo "PREVIEW-END $name"
done
