"""A pretend Chromecast for the tests. It speaks the parts of Google's protocol that StreamNit and VLC use, takes the
stream like a TV does, and writes what happened to a log. It shows nothing and accepts only test media.
With --refuse-direct it acts like a TV that cannot fetch the provider's stream itself."""

import argparse
import json
import os
import socket
import ssl
import struct
import subprocess
import tempfile
import threading
import time
import urllib.parse
import urllib.request

APP = "CC1AD845"
BASE = "urn:x-cast:com.google.cast."


def varint(value):
    out = b""
    while value > 127:
        out += bytes([value & 127 | 128])
        value >>= 7
    return out + bytes([value])


def field(number, value):
    if isinstance(value, int):
        return varint(number << 3) + varint(value)
    value = value.encode() if isinstance(value, str) else value
    return varint(number << 3 | 2) + varint(len(value)) + value


def parse(data):
    fields, i = {}, 0

    def number():
        nonlocal i
        result = shift = 0
        while True:
            byte = data[i]
            i += 1
            result |= (byte & 127) << shift
            shift += 7
            if byte < 128:
                return result
    while i < len(data):
        key = number()
        if key & 7 == 0:
            fields[key >> 3] = number()
        else:
            size = number()
            fields[key >> 3] = data[i:i + size]
            i += size
    return fields


class Receiver:
    def __init__(self, connection, log, refuse):
        self.connection, self.log, self.refuse = connection, log, refuse
        self.lock = threading.Lock()
        self.started = False
        self.state, self.base, self.since, self.content, self.duration = "IDLE", 0.0, None, None, None

    def send(self, source, target, namespace, payload):
        binary = isinstance(payload, bytes)
        message = (field(1, 0) + field(2, source) + field(3, target) + field(4, namespace) + field(5, int(binary))
                   + (field(7, payload) if binary else field(6, json.dumps(payload))))
        with self.lock:
            self.connection.sendall(struct.pack(">I", len(message)) + message)

    def status(self, request):
        applications = [{"appId": APP, "displayName": "Default Media Receiver", "sessionId": "s1", "transportId": "web-1",
                         "statusText": "", "namespaces": [{"name": BASE + "media"}]}] if self.started else []
        self.send("receiver-0", "*", BASE + "receiver", {"type": "RECEIVER_STATUS", "requestId": request, "status": {
            "applications": applications, "volume": {"level": 1.0, "muted": False}}})

    def position(self):
        return self.base + (time.time() - self.since if self.since else 0)

    def media(self, request):
        status = {"mediaSessionId": 1, "playbackRate": 1, "playerState": self.state, "currentTime": self.position(),
                  "supportedMediaCommands": 15, "volume": {"level": 1.0, "muted": False}}
        if self.content:
            status["media"] = {"contentId": self.content, "streamType": "LIVE", "contentType": "video/x-matroska"}
        self.send("web-1", "*", BASE + "media", {"type": "MEDIA_STATUS", "requestId": request, "status": [status]})

    def received(self, before, total, first):
        if before < 60_000 <= total:
            self.state, self.since = "PLAYING", time.time()
            self.media(0)
            self.log(f"PLAYING {first.hex()}")
        if total // 4_000_000 > before // 4_000_000:
            self.log(f"RECEIVED {total}")

    def watch_hls(self, url, content):
        """Reads the playlists and their segments, as the player of a Chromecast does."""
        total, queue, seen = 0, [url], set()
        while queue and self.content == content:
            address = queue.pop(0)
            if address in seen:
                continue
            seen.add(address)
            with urllib.request.urlopen(address, timeout=30) as response:
                data = response.read()
            if address.split("?")[0].endswith(".m3u8"):
                for line in data.decode().splitlines():
                    line = line.strip()
                    if 'URI="' in line:
                        queue.append(urllib.parse.urljoin(address, line.split('URI="')[1].split('"')[0]))
                    elif line and not line.startswith("#"):
                        queue.append(urllib.parse.urljoin(address, line))
                continue
            before, total = total, total + len(data)
            if before < 60_000 <= total:
                self.received(before, total, data[:12])
            # A TV takes the stream about as fast as it plays.
            time.sleep(0.3)

    def watch(self, url):
        total, first = 0, b""
        try:
            if url.split("?")[0].endswith(".m3u8"):
                self.watch_hls(url, url)
                return
            with urllib.request.urlopen(url, timeout=30) as stream:
                self.log(f"STREAM {stream.status} {stream.headers.get('Content-Type')}")
                while True:
                    data = stream.read(16_384)
                    if not data:
                        break
                    first = first or data[:12]
                    before, total = total, total + len(data)
                    self.received(before, total, first)
                    # A TV takes the stream about as fast as it plays.
                    time.sleep(0.01)
        except Exception as error:
            self.log(f"STREAM ENDED {type(error).__name__}")
        self.log(f"TOTAL {total}")

    def run(self):
        file = self.connection.makefile("rb")
        while True:
            head = file.read(4)
            if len(head) < 4:
                return
            message = parse(file.read(struct.unpack(">I", head)[0]))
            source, target, namespace = (message[n].decode() for n in (2, 3, 4))
            if namespace.endswith("deviceauth"):
                self.send(target, source, namespace, field(2, field(1, b"test") + field(2, b"test")))
                continue
            payload = json.loads(message.get(6, b"{}"))
            kind, request = payload.get("type"), payload.get("requestId", 0)
            if kind == "PING":
                self.send(target, source, namespace, {"type": "PONG"})
                continue
            self.log(f"{kind} {namespace.rsplit('.', 1)[-1]}" + (f" {payload.get('currentTime')}" if kind == "SEEK" else ""))
            if namespace.endswith("receiver"):
                if kind == "LAUNCH":
                    self.started = True
                elif kind == "STOP":
                    self.started = False
                self.status(request)
            elif namespace.endswith("media"):
                if kind == "LOAD" and self.refuse and ":18769/" in payload["media"]["contentId"]:
                    self.log("REFUSED")
                    self.send("web-1", source, namespace, {"type": "LOAD_FAILED", "requestId": request})
                    continue
                if kind == "LOAD":
                    self.content = payload["media"]["contentId"]
                    self.state, self.base, self.since = "BUFFERING", 0.0, None
                    self.log(f"LOAD {payload['media'].get('contentType')} {self.content.split('/', 3)[-1]}")
                    threading.Thread(target=self.watch, args=(self.content,), daemon=True).start()
                elif kind == "PAUSE":
                    self.base, self.since, self.state = self.position(), None, "PAUSED"
                elif kind == "PLAY":
                    self.since, self.state = time.time(), "PLAYING"
                elif kind == "STOP":
                    self.state, self.since = "IDLE", None
                self.media(request)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--name", default="StreamNit Test TV")
    parser.add_argument("--log", default="/tmp/streamnit-cast.log")
    parser.add_argument("--refuse-direct", action="store_true")
    args = parser.parse_args()
    tag = "OLD " if args.refuse_direct else ""
    if not args.refuse_direct:
        open(args.log, "w").close()

    def log(text):
        with open(args.log, "a") as file:
            file.write(f"{tag}{text} @{time.strftime('%H:%M:%S')}\n")
    folder = tempfile.mkdtemp()
    key, certificate = os.path.join(folder, "key.pem"), os.path.join(folder, "cert.pem")
    subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "2", "-subj", "/CN=test",
                    "-keyout", key, "-out", certificate], check=True, capture_output=True)
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.load_cert_chain(certificate, key)
    server = socket.create_server(("0.0.0.0", 0))
    port = server.getsockname()[1]
    service = "streamnitold" if args.refuse_direct else "streamnittest"
    subprocess.Popen(["dns-sd", "-R", "Chromecast-" + service, "_googlecast._tcp", "local", str(port), "id=" + service, "ve=05", "md=Chromecast", "fn=" + args.name, "ca=4101", "st=0"],
                     stdout=subprocess.DEVNULL)
    log(f"READY {port}")
    while True:
        raw, _ = server.accept()

        def serve(raw=raw):
            try:
                log("CONNECTED")
                Receiver(context.wrap_socket(raw, server_side=True), log, args.refuse_direct).run()
            except Exception as error:
                log(f"CONNECTION ENDED {type(error).__name__} {error}")
        threading.Thread(target=serve, daemon=True).start()


if __name__ == "__main__":
    main()
