"""A tiny HTTP registry for tests/packages.sh: a port chosen by the OS, a request log, and no
knowledge of packages at all -- it serves the directory it is handed, exactly like any file server.
"""
import http.server
import sys

root = sys.argv[1]
port_file = sys.argv[2]
log_file = sys.argv[3]


class Handler(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *args, **kwargs):
        super().__init__(*args, directory=root, **kwargs)

    def log_message(self, fmt, *args):
        with open(log_file, "a") as f:
            f.write((fmt % args) + "\n")


srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
with open(port_file, "w") as f:
    f.write(str(srv.server_address[1]))
srv.serve_forever()
