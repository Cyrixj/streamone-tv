#!/bin/bash
# Prepares the Metal player for the iPhone as two local Swift packages. KSPlayer publishes no iPhone binary,
# so it is compiled from its GPL source. FFmpeg comes from the author's FFmpegKit, for iPhone and simulator only.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
destination="$root/Vendor/PhoneMetal"
ksplayer="08d31506c58b6e566d5648f52e9d0c7e32f6f883"
ffmpegkit="b80cde8f476bbc374310e9a34e2cf17104705030"
version="KSPlayer $ksplayer FFmpegKit $ffmpegkit 2"

if [[ -d "$destination" ]]; then
  if [[ -f "$destination/version.txt" && "$(cat "$destination/version.txt")" == "$version" ]]; then
    echo "The iPhone Metal player is already prepared."
    exit 0
  fi
  echo "Vendor/PhoneMetal already exists and is not the expected installation. Inspect it before continuing." >&2
  exit 1
fi

temporary="$(mktemp -d "${TMPDIR:-/tmp}/streamnit-phone-metal.XXXXXX")"
trap 'rm -rf "${temporary:?}"' EXIT

# Git verifies every file against the pinned commit.
fetch() {
  local name="$1" commit="$2"
  shift 2
  git init -q "$temporary/$name"
  git -C "$temporary/$name" remote add origin "https://github.com/kingslay/$name.git"
  git -C "$temporary/$name" config gc.auto 0
  git -C "$temporary/$name" config remote.origin.promisor true
  git -C "$temporary/$name" config remote.origin.partialclonefilter blob:none
  git -C "$temporary/$name" fetch -q --depth 1 --filter=blob:none origin "$commit"
  git -C "$temporary/$name" checkout -q "$commit" -- "$@"
}

fetch KSPlayer "$ksplayer" LICENSE Sources
# The packages that FFmpeg needs. MPV, Blu-ray and the command line tools are left out.
libraries=(Libavcodec Libavdevice Libavfilter Libavformat Libavutil Libswresample Libswscale MoltenVK gmp gnutls hogweed
  lcms2 libass libdav1d libfontconfig libfreetype libfribidi libharfbuzz libplacebo libshaderc_combined libsmbclient
  libsrt libzvbi nettle)
paths=(LICENSE Sources/FFmpegKit)
for library in "${libraries[@]}"; do
  paths+=("Sources/$library.xcframework/Info.plist" "Sources/$library.xcframework/ios-arm64"
          "Sources/$library.xcframework/ios-arm64_x86_64-simulator")
done
fetch FFmpegKit "$ffmpegkit" "${paths[@]}"

python3 - "$temporary" "${libraries[@]}" <<'PY'
import pathlib, plistlib, sys
root, libraries = pathlib.Path(sys.argv[1]), sys.argv[2:]
for library in libraries:
    path = root / f"FFmpegKit/Sources/{library}.xcframework/Info.plist"
    info = plistlib.loads(path.read_bytes())
    info["AvailableLibraries"] = [entry for entry in info["AvailableLibraries"]
                                  if entry["LibraryIdentifier"] in ("ios-arm64", "ios-arm64_x86_64-simulator")]
    assert len(info["AvailableLibraries"]) == 2, library
    path.write_bytes(plistlib.dumps(info))

frameworks = ["AudioToolbox", "AVFAudio", "AVFoundation", "CoreAudio", "CoreVideo", "CoreFoundation", "CoreGraphics",
              "CoreMedia", "Foundation", "Metal", "IOKit", "IOSurface", "QuartzCore", "Security", "UIKit", "VideoToolbox"]
system = ["bz2", "c++", "iconv", "resolv", "xml2", "z"]
settings = [f'.linkedFramework("{name}")' for name in frameworks] + [f'.linkedLibrary("{name}")' for name in system]
(root / "FFmpegKit/Package.swift").write_text(f"""// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "FFmpegKit", platforms: [.iOS(.v13)],
    products: [.library(name: "FFmpegKit", targets: ["FFmpegKit"])],
    targets: [
        .target(name: "FFmpegKit", dependencies: [{", ".join(f'"{name}"' for name in libraries)}],
                linkerSettings: [{", ".join(settings)}]),
        {", ".join(f'.binaryTarget(name: "{name}", path: "Sources/{name}.xcframework")' for name in libraries)}
    ]
)
""")
# A library of its own, because MobileVLCKit exports the functions of another FFmpeg version. In one binary with
# the app, KSPlayer would call those.
(root / "KSPlayer/Package.swift").write_text("""// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "KSPlayer", defaultLocalization: "en", platforms: [.iOS(.v13)],
    products: [.library(name: "KSPlayer", type: .dynamic, targets: ["KSPlayer"])],
    dependencies: [.package(path: "../FFmpegKit")],
    targets: [
        .target(name: "KSPlayer", dependencies: [.product(name: "FFmpegKit", package: "FFmpegKit"), "DisplayCriteria"],
                resources: [.process("Metal/Shaders.metal")]),
        .target(name: "DisplayCriteria")
    ]
)
""")
PY

stage="$temporary/stage"
for name in KSPlayer FFmpegKit; do
  mkdir -p "$stage/$name"
  cp "$temporary/$name/LICENSE" "$stage/$name-LICENSE.txt"
  mv "$temporary/$name/Package.swift" "$temporary/$name/Sources" "$stage/$name/"
done
printf '%s\n' "$version" > "$stage/version.txt"
mkdir -p "$root/Vendor"
mv "$stage" "$destination"
echo "Prepared $version."
