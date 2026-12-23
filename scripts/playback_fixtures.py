"""Generate original test patterns and serve them to the tvOS simulator."""

import argparse
import http.server
import json
import mimetypes
import math
import pathlib
import re
import shutil
import struct
import subprocess
import urllib.parse
import zlib


def artwork(directory):
    """Draw original, deterministic artwork for simulator screenshots only."""
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xffffffff)

    palettes = [(24, 85, 110), (92, 57, 113), (130, 76, 45)]
    wide = [(20, 150, 150), (190, 70, 130), (225, 110, 50)]
    pictures = [(f"artwork-{number}", number, color, 300, 440) for number, color in enumerate(palettes, 1)]
    pictures += [(f"backdrop-{number}", number, color, 640, 360) for number, color in enumerate(wide, 1)]
    for name, variant, color, width, height in pictures:
        rows = bytearray()
        for y in range(height):
            rows.append(0)
            for x in range(width):
                nx, ny = x / width, y / height
                glow = max(0, 1 - math.hypot((nx - .68) * 1.5, (ny - .29) * 2.1))
                ridge = .57 + .09 * math.sin(nx * 10 + variant) + .035 * math.sin(nx * 23)
                mountain = ny > ridge
                sun = math.hypot(nx - .68, (ny - .29) * height / width) < .14
                rgb = [int(max(0, min(255, color[i] * (.45 + .55 * (1 - ny)) + glow * (55, 49, 36)[i])))
                       for i in range(3)]
                if sun:
                    rgb = [min(255, c + 72) for c in rgb]
                if mountain:
                    rgb = [int(c * (.40 + .25 * (1 - ny))) for c in rgb]
                rows.extend(rgb)
        png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
        png += chunk(b"IDAT", zlib.compress(bytes(rows), 6)) + chunk(b"IEND", b"")
        (directory / f"{name}.png").write_bytes(png)


def generate(directory):
    ffmpeg = shutil.which("ffmpeg")
    if not ffmpeg:
        raise SystemExit("ffmpeg is required to generate playback fixtures")
    ffprobe = shutil.which("ffprobe")
    if not ffprobe:
        raise SystemExit("ffprobe is required to validate playback fixtures")
    directory.mkdir(parents=True, exist_ok=True)
    artwork(directory)

    def run(*arguments, cwd=None):
        subprocess.run(
            [ffmpeg, "-hide_banner", "-loglevel", "error", "-y", *arguments],
            check=True,
            cwd=cwd,
        )

    movie = directory / "fixture.mp4"
    run(
        "-f", "lavfi", "-i", "testsrc2=size=640x360:rate=24",
        "-f", "lavfi", "-i", "sine=frequency=440:sample_rate=48000",
        "-t", "30", "-c:v", "libx264", "-threads", "2", "-preset", "ultrafast",
        "-pix_fmt", "yuv420p", "-profile:v", "baseline", "-level:v", "3.0",
        "-g", "48", "-sc_threshold", "0",
        "-c:a", "aac", "-b:a", "96k", "-movflags", "+faststart", str(movie),
    )
    # Give remote-navigation captures five minutes to inspect the live
    # session, while the separate on-demand fixture still ends after 30 s.
    run(
        "-stream_loop", "9", "-i", str(movie), "-map", "0:v:0", "-c", "copy", "-an",
        "-hls_time", "2", "-hls_list_size", "0",
        "-hls_flags", "independent_segments", "-hls_segment_filename",
        str(directory / "video_%03d.ts"), str(directory / "fixture-video.m3u8"),
    )
    run(
        "-stream_loop", "9", "-i", str(movie), "-map", "0:a:0", "-c", "copy", "-vn",
        "-hls_time", "2", "-hls_list_size", "0",
        "-hls_segment_filename", str(directory / "audio_%03d.ts"), str(directory / "fixture-audio.m3u8"),
    )
    (directory / "fixture.m3u8").write_text(
        '#EXTM3U\n#EXT-X-VERSION:3\n'
        '#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="audio",NAME="Tone",DEFAULT=YES,AUTOSELECT=YES,URI="fixture-audio.m3u8"\n'
        '#EXT-X-STREAM-INF:BANDWIDTH=1000000,CODECS="avc1.42c01e,mp4a.40.2",AUDIO="audio"\n'
        'fixture-video.m3u8\n', encoding="utf-8",
    )
    # Segments that open with an I-frame but never contain an IDR keyframe.
    run(
        "-i", str(movie), "-t", "30", "-c:v", "libx264", "-threads", "2", "-preset", "veryfast",
        "-pix_fmt", "yuv420p", "-x264-params",
        "open-gop=1:bframes=2:b-adapt=0:keyint=48:min-keyint=24:scenecut=0:repeat-headers=1",
        "-c:a", "copy", "-hls_time", "4", "-hls_list_size", "0",
        "-hls_segment_filename", str(directory / "noidr_%03d.ts"), str(directory / "fixture-noidr-all.m3u8"),
    )
    # The encoder always starts with one IDR, so leave out the first segment.
    lines = (directory / "fixture-noidr-all.m3u8").read_text(encoding="utf-8").splitlines()
    first = next(i for i, line in enumerate(lines) if line.startswith("#EXTINF"))
    (directory / "fixture-noidr.m3u8").write_text("\n".join(lines[:first] + lines[first + 2:]) + "\n", encoding="utf-8")
    run("-i", str(movie), "-c", "copy", "-f", "mpegts", str(directory / "fixture.ts"))
    run("-i", str(movie), "-c", "copy", str(directory / "fixture.mkv"))
    # Too long to load at once, so a skip has to ask the server for another part of the file.
    run("-stream_loop", "39", "-i", str(movie), "-c", "copy", str(directory / "fixture-long.mkv"))
    run("-i", str(movie), "-map", "0:a:0", "-c", "copy", str(directory / "fixture-audio.m4a"))
    # Preserve the MP4 track and audio while replacing the H.264 sample data.
    damaged = directory / "fixture-damaged.mp4"
    run("-i", str(movie), "-t", "20", "-c", "copy", "-bsf:v", "noise=amount=1",
        "-movflags", "+faststart", str(damaged))
    media = subprocess.check_output([
        ffprobe, "-v", "quiet", "-count_frames", "-show_entries", "stream=codec_type,nb_read_frames",
        "-of", "json", str(damaged),
    ])
    frames = {track["codec_type"]: int(track.get("nb_read_frames", 0))
              for track in json.loads(media)["streams"]}
    if frames.get("video") != 0 or frames.get("audio", 0) <= 0:
        raise SystemExit("Damaged fixture must declare video with zero decoded frames and decodable audio")

    def generate_video(name, dimensions, codec, ten_bit=False, transfer=None):
        parameters = ["-threads", "2", "-g", "24"]
        if codec == "libx265":
            x265 = "pools=1:frame-threads=1:log-level=error:keyint=24:min-keyint=24:scenecut=0"
            if transfer == "smpte2084":
                x265 += (":hdr10=1:master-display=G(13250,34500)B(7500,3000)R(34000,16000)"
                         "WP(15635,16450)L(10000000,50):max-cll=1000,400")
            parameters += ["-x265-params", x265, "-tag:v", "hvc1",
                           "-profile:v", "main10" if ten_bit else "main"]
        if transfer:
            parameters += ["-color_primaries", "bt2020", "-colorspace", "bt2020nc", "-color_trc", transfer]
        path = directory / name
        run("-f", "lavfi", "-i", f"smptebars=size={dimensions}:rate=12",
            "-f", "lavfi", "-i", "sine=frequency=660:sample_rate=48000",
            "-t", "8", "-c:v", codec, "-preset", "ultrafast", *parameters,
            "-pix_fmt", "yuv420p10le" if ten_bit else "yuv420p", "-c:a", "aac",
            "-movflags", "+faststart", str(path))
        return path

    generated = [(movie, "h264", 640, "yuv420p", None)]
    for name, width, height in [("720p", 1280, 720), ("1080p", 1920, 1080)]:
        path = generate_video(f"fixture-{name}.mp4", f"{width}x{height}", "libx264")
        generated.append((path, "h264", width, "yuv420p", None))

    hevc = [
        ("fixture-1080p-hevc.mp4", 1920, 1080, False, None),
        ("fixture-4k.mp4", 3840, 2160, False, None),
        ("fixture-4k-main10.mp4", 3840, 2160, True, None),
        ("fixture-4k-hdr10.mp4", 3840, 2160, True, "smpte2084"),
        ("fixture-4k-hlg.mp4", 3840, 2160, True, "arib-std-b67"),
    ]
    for name, width, height, ten_bit, transfer in hevc:
        path = generate_video(name, f"{width}x{height}", "libx265", ten_bit, transfer)
        generated.append((path, "hevc", width, "yuv420p10le" if ten_bit else "yuv420p", transfer))
    run("-i", str(directory / "fixture-4k-main10.mp4"), "-c", "copy",
        "-f", "mpegts", str(directory / "fixture-4k-main10.ts"))
    generated.append((directory / "fixture-4k-main10.ts", "hevc", 3840, "yuv420p10le", None))
    run("-i", "fixture-4k-hdr10.mp4", "-c", "copy",
        "-hls_segment_type", "fmp4", "-hls_fmp4_init_filename", "hdr10-init.mp4",
        "-hls_time", "2", "-hls_list_size", "0", "-hls_playlist_type", "vod",
        "-hls_flags", "independent_segments", "-hls_segment_filename", "hdr10_%03d.m4s",
        "fixture-4k-hdr10.m3u8", cwd=directory)
    generated.append((directory / "fixture-4k-hdr10.m3u8", "hevc", 3840, "yuv420p10le", "smpte2084"))

    for path, codec, width, pixel_format, transfer in generated:
        result = subprocess.check_output([
            ffprobe, "-v", "error", "-show_entries", "stream=codec_type,codec_name,width,pix_fmt,color_transfer,profile",
            "-of", "json", str(path),
        ])
        streams = json.loads(result)["streams"]
        video = next((s for s in streams if s.get("codec_type") == "video"), {})
        expected = {"codec_name": codec, "width": width, "pix_fmt": pixel_format}
        if codec == "hevc":
            expected["profile"] = "Main 10" if pixel_format.endswith("10le") else "Main"
        if transfer:
            expected["color_transfer"] = transfer
        if any(video.get(key) != value for key, value in expected.items()) or not any(
            s.get("codec_type") == "audio" and s.get("codec_name") == "aac" for s in streams
        ):
            raise SystemExit(f"Generated fixture has unexpected media properties: {path.name}: {video}")
        print(f"FIXTURE {path.name} {codec} {width} {pixel_format} {transfer or 'SDR'}", flush=True)


class FixtureHandler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def do_HEAD(self):
        self.respond(head_only=True)

    def do_GET(self):
        self.respond(head_only=False)

    def respond(self, head_only):
        name = urllib.parse.unquote(urllib.parse.urlsplit(self.path).path).lstrip("/")
        if name == "health":
            self.send_response(200)
            self.send_header("Content-Length", "2")
            self.end_headers()
            if not head_only:
                self.wfile.write(b"ok")
            return
        if name == "redirect":
            self.send_response(302)
            self.send_header("Location", "/fixture.mp4")
            self.end_headers()
            return
        if not name or pathlib.PurePosixPath(name).name != name:
            self.send_error(404)
            return
        file = self.server.directory / name
        if not file.is_file():
            self.send_error(404)
            return
        size = file.stat().st_size
        start, end = 0, size - 1
        range_header = self.headers.get("Range")
        if range_header:
            match = re.fullmatch(r"bytes=(\d+)-(\d*)", range_header)
            if not match:
                self.send_error(416)
                return
            start = int(match.group(1))
            end = min(int(match.group(2)) if match.group(2) else end, end)
            if start > end:
                self.send_error(416)
                return
        content_type = {
            ".m3u8": "application/vnd.apple.mpegurl",
            ".ts": "video/mp2t",
            ".mp4": "video/mp4",
            ".m4s": "video/mp4",
            ".m4a": "audio/mp4",
            ".mkv": "video/x-matroska",
        }.get(file.suffix, mimetypes.guess_type(name)[0] or "application/octet-stream")
        self.send_response(206 if range_header else 200)
        self.send_header("Content-Type", content_type)
        self.send_header("Accept-Ranges", "bytes")
        self.send_header("Content-Length", str(end - start + 1))
        if range_header:
            self.send_header("Content-Range", f"bytes {start}-{end}/{size}")
        self.end_headers()
        if head_only:
            return
        try:
            with file.open("rb") as source:
                source.seek(start)
                remaining = end - start + 1
                while remaining:
                    chunk = source.read(min(64 * 1024, remaining))
                    if not chunk:
                        break
                    self.wfile.write(chunk)
                    remaining -= len(chunk)
        except (BrokenPipeError, ConnectionResetError):
            pass


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("command", choices=["generate", "serve"])
    parser.add_argument("directory", type=pathlib.Path)
    parser.add_argument("--port", type=int, default=18769)
    args = parser.parse_args()
    if args.command == "generate":
        generate(args.directory)
    else:
        server = http.server.ThreadingHTTPServer(("127.0.0.1", args.port), FixtureHandler)
        server.directory = args.directory
        server.serve_forever()


if __name__ == "__main__":
    main()
