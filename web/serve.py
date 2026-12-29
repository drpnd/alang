#!/usr/bin/env python3
"""serve.py: serve a web app of alang (a folder of web/alang-web.sh) to try it.

    python3 web/serve.py OUT [PORT] [--host HOST] [--no-isolation]

Every answer carries the policy of a strict site and the two headers of
cross-origin isolation, which a program in a worker of the page needs to
wait (shared memory: lib/web_worker.al):

    Content-Security-Policy: default-src 'self'; script-src 'self' 'wasm-unsafe-eval';
        require-trusted-types-for 'script'; trusted-types alang
    Cross-Origin-Opener-Policy: same-origin
    Cross-Origin-Embedder-Policy: require-corp

--no-isolation leaves out the last two, to see what a page does without
them.  PORT is 8000, HOST 127.0.0.1: a browser gives a page passkeys,
workers that wait and files only on https or on the machine itself
(localhost, 127.0.0.1).  This is a server to try an app, not one for the
internet.
"""

import http.server
import os
import sys

POLICY = ("default-src 'self'; script-src 'self' 'wasm-unsafe-eval'"
          "; require-trusted-types-for 'script'; trusted-types alang")
TYPES = {
    ".html": "text/html; charset=utf-8",
    ".js": "text/javascript; charset=utf-8",
    ".mjs": "text/javascript; charset=utf-8",
    ".wasm": "application/wasm",
    ".json": "application/json",
    ".webmanifest": "application/manifest+json",
    ".css": "text/css; charset=utf-8",
    ".svg": "image/svg+xml",
    ".png": "image/png",
    ".jpg": "image/jpeg",
    ".ico": "image/x-icon",
    ".txt": "text/plain; charset=utf-8",
}


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    host = "127.0.0.1"
    if "--host" in sys.argv:
        i = sys.argv.index("--host")
        if i + 1 >= len(sys.argv):
            sys.exit("serve.py: --host HOST")
        host = sys.argv[i + 1]
        args.remove(host)
    isolation = "--no-isolation" not in sys.argv
    if not args or not os.path.isdir(args[0]):
        sys.exit("usage: python3 web/serve.py OUT [PORT] [--host HOST] [--no-isolation]")
    folder = os.path.abspath(args[0])
    port = int(args[1]) if len(args) > 1 else 8000

    class Handler(http.server.SimpleHTTPRequestHandler):
        extensions_map = {**http.server.SimpleHTTPRequestHandler.extensions_map, **TYPES}

        def __init__(self, *a, **k):
            super().__init__(*a, directory=folder, **k)

        def end_headers(self):
            self.send_header("Content-Security-Policy", POLICY)
            if isolation:
                self.send_header("Cross-Origin-Opener-Policy", "same-origin")
                self.send_header("Cross-Origin-Embedder-Policy", "require-corp")
            self.send_header("X-Content-Type-Options", "nosniff")
            self.send_header("Cache-Control", "no-cache")
            super().end_headers()

        def list_directory(self, path):
            self.send_error(404, "no such file")
            return None

    server = http.server.ThreadingHTTPServer((host, port), Handler)
    print(f"serving {folder} at http://{host}:{server.server_address[1]}/", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
