"""A tiny npm-shaped registry for the package tests: packuments at /<name>, version records at
/<name>/<version>, tarballs at /<name>/-/<name>-<version>.tgz, and a request log. It knows
nothing about resolvers or locks; it only serves what tests/publish.py writes.
"""
import http.server
import json
import os
import sys
import urllib.parse

root = sys.argv[1]
port_file = sys.argv[2]
log_file = sys.argv[3]


class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, fmt, *args):
        with open(log_file, "a") as f:
            f.write((fmt % args) + "\n")

    def send_body(self, status, body, ctype="application/json"):
        self.send_response(status)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def not_found(self):
        self.send_body(404, b'{"error":"not found"}')

    def do_GET(self):
        raw = self.path.split("?", 1)[0]
        segs = [s for s in raw.split("/") if s]
        if not segs:
            return self.not_found()
        name = urllib.parse.unquote(segs[0])
        pack_path = os.path.join(root, "packs", name + ".json")
        if not os.path.exists(pack_path):
            return self.not_found()
        with open(pack_path, "rb") as f:
            pack_bytes = f.read()
        if len(segs) == 1:
            return self.send_body(200, pack_bytes)
        if len(segs) == 2:
            doc = json.loads(pack_bytes)
            version = urllib.parse.unquote(segs[1])
            meta = doc.get("versions", {}).get(version)
            if meta is None:
                return self.not_found()
            return self.send_body(200, json.dumps(meta).encode())
        if len(segs) == 3 and segs[1] == "-":
            tarball = os.path.join(root, "tarballs", urllib.parse.unquote(segs[2]))
            if not os.path.exists(tarball):
                return self.not_found()
            with open(tarball, "rb") as f:
                data = f.read()
            return self.send_body(200, data, "application/octet-stream")
        return self.not_found()


srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
with open(port_file, "w") as f:
    f.write(str(srv.server_address[1]))
srv.serve_forever()
