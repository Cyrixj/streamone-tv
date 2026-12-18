#!/bin/bash
# Fetches the Apple TV device frameworks for the Metal player at pinned commits.
# KSPlayer publishes no tvOS simulator build, so simulator builds do not need this.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
destination="$root/Vendor/Metal"
ksplayer="bc29aaf331ee3cb2b0113ab6b00eb4f6aba2fb24"
ffmpegkit="20e3ba2a4c36978fed7b12a56839fadd92e901ea"
libraries=(Libavcodec Libavdevice Libavfilter Libavformat Libavutil Libswresample Libswscale libfribidi libplacebo libzvbi)
# KSPlayer contains this library. Only its module is needed, to compile against KSPlayer.
compile_only=(libdovi)
version="KSPlayer $ksplayer FFmpegKit $ffmpegkit with ${compile_only[*]}"

if [[ -d "$destination" ]]; then
  if [[ -f "$destination/version.txt" && "$(cat "$destination/version.txt")" == "$version" ]]; then
    echo "The Metal player is already prepared."
    exit 0
  fi
  echo "Vendor/Metal already exists and is not the expected installation. Inspect it before continuing." >&2
  exit 1
fi

temporary="$(mktemp -d "${TMPDIR:-/tmp}/streamnit-metal.XXXXXX")"
trap 'rm -rf "$temporary"' EXIT

# Git verifies every file against the pinned commit.
fetch() {
  local name="$1" commit="$2"
  shift 2
  git init -q "$temporary/$name"
  git -C "$temporary/$name" remote add origin "https://github.com/kingslay/$name.git"
  git -C "$temporary/$name" config remote.origin.promisor true
  git -C "$temporary/$name" config remote.origin.partialclonefilter blob:none
  git -C "$temporary/$name" fetch -q --depth 1 --filter=blob:none origin "$commit"
  git -C "$temporary/$name" checkout -q "$commit" -- LICENSE "$@"
}

fetch KSPlayer "$ksplayer" Sources/KSPlayer.xcframework/tvos-arm64/KSPlayer.framework
paths=()
for library in "${libraries[@]}" "${compile_only[@]}"; do
  paths+=("Sources/$library.xcframework/tvos-arm64/$library.framework")
done
fetch FFmpegKit "$ffmpegkit" "${paths[@]}"

stage="$temporary/Metal"
mkdir -p "$stage/CompileOnly"
mv "$temporary/KSPlayer/Sources/KSPlayer.xcframework/tvos-arm64/KSPlayer.framework" "$stage/"
for library in "${libraries[@]}"; do
  mv "$temporary/FFmpegKit/Sources/$library.xcframework/tvos-arm64/$library.framework" "$stage/"
done
for library in "${compile_only[@]}"; do
  mv "$temporary/FFmpegKit/Sources/$library.xcframework/tvos-arm64/$library.framework" "$stage/CompileOnly/"
done
mv "$temporary/KSPlayer/LICENSE" "$stage/KSPlayer-LICENSE.txt"
mv "$temporary/FFmpegKit/LICENSE" "$stage/FFmpegKit-LICENSE.txt"
printf '%s\n' "$version" > "$stage/version.txt"
mkdir -p "$root/Vendor"
mv "$stage" "$destination"
echo "Prepared $version."
