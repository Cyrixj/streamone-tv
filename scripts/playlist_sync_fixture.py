#!/usr/bin/env python3
"""Loopback-only HTTPS fixture for the tvOS simulator sync test."""
import argparse
import hashlib
import json
import ssl
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

parser = argparse.ArgumentParser()
parser.add_argument("--cert", required=True)
parser.add_argument("--key", required=True)
args = parser.parse_args()
der = ssl.PEM_cert_to_DER_cert(Path(args.cert).read_text())
fingerprint = hashlib.sha256(der).hexdigest().upper()
token = "a" * 64
# The pairing belongs to this library. The TV starts with another identity and must recover.
account = "11111111-2222-4333-8444-555555555555"
rules = {
    "format": 1, "version": 1, "fullLibrary": False, "newCategoryPolicy": "review",
    "categories": {
        "live:test-news": {"visible": True, "name": "Synced News"},
        "live:test-sports": {"visible": False},
    },
    "items": {}, "groups": [],
}


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def reply(self, status, value):
        data = json.dumps(value).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        print("Playlist fixture GET", self.path.split("?", 1)[0], flush=True)
        if self.path == "/v1/hello":
            self.reply(200, {"protocol": 1, "fingerprint": fingerprint})
        else:
            self.reply(404, {})

    def do_POST(self):
        print("Playlist fixture POST", self.path.split("?", 1)[0], flush=True)
        size = int(self.headers.get("Content-Length", "0"))
        if size > 1024 * 1024:
            self.reply(413, {})
            return
        try:
            body = json.loads(self.rfile.read(size) or b"{}")
        except ValueError:
            self.reply(400, {})
            return
        if self.path == "/v1/pair/start":
            self.reply(200, {"pairingID": "fixture-pair", "code": "123456"})
        elif self.path == "/v1/pair/status" and body.get("pairingID") == "fixture-pair":
            self.reply(200, {"status": "paired", "token": token})
        elif self.path == "/v1/sync" and self.headers.get("Authorization") == "Bearer " + token:
            if body.get("accountID") != account:
                self.reply(400, {"code": "account_mismatch", "reason": "Fixture mismatch.",
                                 "requestID": "0" * 32, "accountID": account})
                return
            self.reply(200, {"rules": rules if body.get("appliedVersion") != 1 else None,
                             "requested": [], "devices": [{"id": "fixture", "name": "Apple TV"}]})
        elif self.path == "/v1/unpair":
            self.reply(200, {})
        else:
            self.reply(401, {})


server = ThreadingHTTPServer(("127.0.0.1", 18766), Handler)
context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
context.load_cert_chain(args.cert, args.key)
server.socket = context.wrap_socket(server.socket, server_side=True)
server.serve_forever()
