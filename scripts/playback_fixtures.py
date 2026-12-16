"""Generate original test patterns and serve them to the tvOS simulator."""

import argparse
import http.server
import mimetypes
import pathlib
import re
import shutil
import subprocess
import urllib.parse


def generate(directory):
    ffmpeg = shutil.which("ffmpeg")
    if not ffmpeg:
        raise SystemExit("ffmpeg is required to generate playback fixtures")
    directory.mkdir(parents=True, exist_ok=True)

    def run(*arguments):
        subprocess.run(
            [ffmpeg, "-hide_banner", "-loglevel", "error", "-y", *arguments],
            check=True,
        )

    movie = directory / "fixture.mp4"
    run(
        "-f", "lavfi", "-i", "testsrc2=size=640x360:rate=24",
        "-f", "lavfi", "-i", "sine=frequency=440:sample_rate=48000",
        "-t", "8", "-c:v", "libx264", "-threads", "2", "-preset", "ultrafast",
        "-pix_fmt", "yuv420p", "-g", "48", "-sc_threshold", "0",
        "-c:a", "aac", "-b:a", "96k", "-movflags", "+faststart", str(movie),
    )
    run(
        "-i", str(movie), "-c", "copy", "-hls_time", "2", "-hls_list_size", "0",
        "-hls_flags", "independent_segments", "-hls_segment_filename",
        str(directory / "segment_%03d.ts"), str(directory / "fixture.m3u8"),
    )
    run("-i", str(movie), "-c", "copy", "-f", "mpegts", str(directory / "fixture.ts"))
    run("-i", str(movie), "-c", "copy", str(directory / "fixture.mkv"))
    run(
        "-f", "lavfi", "-i", "color=c=navy:size=3840x2160:rate=12",
        "-f", "lavfi", "-i", "sine=frequency=660:sample_rate=48000",
        "-t", "4", "-c:v", "libx265", "-preset", "ultrafast",
        "-x265-params", "pools=1:frame-threads=1:log-level=error",
        "-pix_fmt", "yuv420p", "-tag:v", "hvc1", "-c:a", "aac",
        "-movflags", "+faststart", str(directory / "fixture-4k.mp4"),
    )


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
