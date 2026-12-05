"""Serve files from a directory with simulated network latency.

GET /<delay_ms>/<name>  ->  sleeps delay_ms, then returns <dir>/<name>.
GET /list               ->  JSON list of file names.
Usage: python3 -I imgserver.py <dir> [port] [cert.pem key.pem]
With a cert/key it serves HTTPS (release builds forbid plain HTTP; the test trusts this cert for 127.0.0.1 only).
"""
import json
import os
import ssl
import sys
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

ROOT = os.path.realpath(sys.argv[1])
PORT = int(sys.argv[2]) if len(sys.argv) > 2 else 8765


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        parts = self.path.split("?", 1)[0].lstrip("/").split("/", 1)  # query only busts client caches
        if parts == ["list"]:
            body = json.dumps(sorted(os.listdir(ROOT))).encode()
            return self._send(200, body, "application/json")
        if len(parts) != 2 or not parts[0].isdigit():
            return self._send(404, b"bad path", "text/plain")
        path = os.path.realpath(os.path.join(ROOT, parts[1]))
        if not path.startswith(ROOT + os.sep) or not os.path.isfile(path):
            return self._send(404, b"not found", "text/plain")
        time.sleep(int(parts[0]) / 1000)
        with open(path, "rb") as f:
            self._send(200, f.read(), "image/jpeg")

    def _send(self, code, body, ctype):
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *args):
        pass


server = ThreadingHTTPServer(("127.0.0.1", PORT), Handler)
if len(sys.argv) > 4:
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.load_cert_chain(sys.argv[3], sys.argv[4])
    server.socket = ctx.wrap_socket(server.socket, server_side=True)
server.serve_forever()
