#!/usr/bin/env bash
set -euo pipefail

directory="${1:?Specify a directory for the playback fixture tools}"
case "$(uname -m)" in
    arm64)
        architecture=arm64
        ffmpeg_sha=8923876afa8db5585022d7860ec7e589af192f441c56793971276d450ed3bbfa
        ffprobe_sha=d986a8ec7b030899fe66a8a288ed809a3543338705a3ce178cfb85869c5d80be
        ;;
    x86_64)
        architecture=x64
        ffmpeg_sha=929b375c1182d956c51f7ac25e0b2b0411fb01f6f407aa15c9758efeb4242106
        ffprobe_sha=d4da574d6e2e197bd259b47d69cf262df9e312af24ad960444f6d806d3d4c186
        ;;
    *)
        echo 'Unsupported macOS fixture tool architecture.' >&2
        exit 1
        ;;
esac

mkdir -p "$directory"
base=https://github.com/eugeneware/ffmpeg-static/releases/download/b6.1.1
curl -fsSL --retry 3 --retry-all-errors "$base/ffmpeg-darwin-$architecture.gz" -o "$directory/ffmpeg.gz"
curl -fsSL --retry 3 --retry-all-errors "$base/ffprobe-darwin-$architecture.gz" -o "$directory/ffprobe.gz"
printf '%s  %s\n' "$ffmpeg_sha" "$directory/ffmpeg.gz" "$ffprobe_sha" "$directory/ffprobe.gz" | shasum -a 256 -c -
gzip -dc "$directory/ffmpeg.gz" > "$directory/ffmpeg"
gzip -dc "$directory/ffprobe.gz" > "$directory/ffprobe"
chmod +x "$directory/ffmpeg" "$directory/ffprobe"
