# /// script
# requires-python = ">=3.14,<3.15"
# dependencies = ["lupa==2.8"]
# ///
"""Local Azeroth viewer. Start with uv run preview/app.py."""
import errno
import hashlib
import json
import math
import threading
import time
import urllib.request
from http.client import HTTPConnection
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

from lupa.lua54 import LuaRuntime, LuaError

HERE = Path(__file__).resolve().parent
MAPS = HERE.parent / "TestMapAddon/UI/Maps"
LUA = [HERE / "renderer.lua", MAPS / "Geometry.lua", MAPS / "OceanIndex.lua", MAPS / "Globe.lua"]
HTML = HERE / "index.html"
CLIENT = HERE / "viewer.js"
PAINTING = HERE / "WorldMap-World.jpg"
IMAGE_URL = "https://warcraft.wiki.gg/images/WorldMap-World.jpg?1a3d98&format=original"
IMAGE_HASH = "4938723c6ddde8bb8cffed3045e7df6fd144615aef7f43782c231cecb60b7d7d"
FILES = {
    "/": (HTML, "text/html; charset=utf-8"),
    "/index.html": (HTML, "text/html; charset=utf-8"),
    "/viewer.js": (CLIENT, "text/javascript; charset=utf-8"),
    "/atlas.jpg": (PAINTING, "image/jpeg"),
    "/paper.blp": (MAPS / "Media/DetailBackdrop/118.blp", "application/octet-stream"),
}


def version(paths):
    return tuple(p.stat().st_mtime_ns if p.exists() else None for p in paths)


class Scene:
    def __init__(self):
        self.lock = threading.Lock()
        self.loaded = None

    def render(self, args):
        with self.lock:
            current = version(LUA)
            if self.loaded != current:
                lua = LuaRuntime(encoding=None, register_eval=False, register_builtins=False)
                bridge, *modules = (p.read_bytes() for p in LUA)
                self.frame = lua.execute(bridge, *modules, name="@renderer.lua")
                self.loaded = current
            return self.frame(*args)


scene = Scene()


class PreviewServer(ThreadingHTTPServer):
    # Windows otherwise allows a second server to bind to the same port.
    allow_reuse_address = False


class Viewer(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    disable_nagle_algorithm = True

    def log_message(self, *args):
        pass

    def reply(self, body, mime, status=200, view=None):
        self.send_response(status)
        self.send_header("Content-Type", mime)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        if view:
            self.send_header("X-View", json.dumps(view))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        path = self.path.partition("?")[0]
        if path in FILES:
            file, mime = FILES[path]
            self.reply(file.read_bytes(), mime)
        elif path == "/updates":
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream")
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            last = version([HTML, CLIENT, *LUA])
            try:
                while True:
                    time.sleep(0.5)
                    current = version([HTML, CLIENT, *LUA])
                    if last != current:
                        event = b"html" if last[:2] != current[:2] else b"lua"
                        self.wfile.write(b"data: " + event + b"\n\n")
                        last = current
                    else:
                        self.wfile.write(b": live\n\n")
            except ConnectionError:
                pass
        else:
            self.send_error(404)

    def do_POST(self):
        if self.path != "/frame" or self.headers.get("Content-Type") != "application/json":
            self.send_error(400)
            return
        try:
            length = int(self.headers.get("Content-Length", "0"))
            if not 0 < length <= 2048:
                raise ValueError("Invalid request size")
            args = json.loads(self.rfile.read(length))
            if len(args) != 11 or not all(type(a) in (float, int) and math.isfinite(a) for a in args):
                raise ValueError("Invalid camera")
            if not all(1 <= n <= 16384 for n in args[:2]):
                raise ValueError("Invalid viewport")
            data, x, y, zoom, limited = scene.render(args)
            self.reply(data, "application/octet-stream", view=[x, y, zoom, limited])
        except (ValueError, TypeError, LuaError, OSError) as exc:
            self.reply(str(exc).encode(), "text/plain; charset=utf-8", 422)


if __name__ == "__main__":
    if not PAINTING.exists():
        print("Caching the Azeroth world painting…", flush=True)
        with urllib.request.urlopen(IMAGE_URL, timeout=30) as response:
            data = response.read()
        if hashlib.sha256(data).hexdigest() != IMAGE_HASH:
            raise SystemExit("Unexpected world painting. Check the source revision before replacing it.")
        PAINTING.write_bytes(data)
    try:
        server = PreviewServer(("127.0.0.1", 8765), Viewer)
    except OSError as exc:
        # F5 can reopen a viewer that was started in a terminal.
        if exc.errno != errno.EADDRINUSE and getattr(exc, "winerror", None) != 10048:
            raise
        existing = HTTPConnection("127.0.0.1", 8765, timeout=2)
        existing.request("GET", "/")
        expected = HTML.read_bytes()
        with existing.getresponse() as response:
            if response.read(len(expected) + 1) != expected:
                raise SystemExit("Port 8765 is already in use by another application.")
        print("Azeroth preview ready at http://localhost:8765/", flush=True)
        raise SystemExit(0)
    with server:
        print("Azeroth preview ready at http://localhost:8765/", flush=True)
        server.serve_forever()
