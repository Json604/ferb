"""A small local web server for the trials' browser cases: serves one folder's files and records every form POST.

    server = pages.serve(folder)      # started on 127.0.0.1, a free port, in a daemon thread
    server.url                        # "http://127.0.0.1:<port>"
    server.submissions()              # each POST's form fields, in order: [{"field": "value", ...}, ...]
    server.posts()                    # the same with the path each went to: [{"path": "/thanks", "fields": {...}}]
    server.requests()                 # every request seen: [{"method": "GET", "path": "/index.html"}, ...]
    server.stop()

Safety, enforced here:
- It listens on 127.0.0.1 only (`serve` binds the loopback address; nothing else is accepted as `host`).
- It serves only regular files inside `folder`: a path is resolved (symlinks followed) and refused unless it stays
  under the folder's resolved path (`_file`); no directory listing; hidden names (a part starting with ".") are
  refused.
- A POST body over 1 MB is refused (413) and never read whole; bodies are parsed as urlencoded form data only.
- It writes nothing to disk and logs nothing to stderr (`log_message` is silenced); what it records stays in memory.
- A field repeated in one POST keeps every value (a list); a field sent once is a string.
"""

import http.server
import pathlib
import threading
import urllib.parse

MAX_BODY = 1024 * 1024

TYPES = {".html": "text/html; charset=utf-8", ".htm": "text/html; charset=utf-8", ".css": "text/css",
         ".js": "text/javascript", ".txt": "text/plain; charset=utf-8", ".json": "application/json",
         ".png": "image/png", ".svg": "image/svg+xml"}

THANKS = b"<!doctype html><html><head><meta charset='utf-8'><title>Thank you</title></head><body>" \
         b"<h1>Thank you</h1><p>Your form was received.</p></body></html>"


class Server:
    def __init__(self, folder):
        self.folder = pathlib.Path(folder).resolve()
        self._lock = threading.Lock()
        self._posts = []
        self._requests = []
        self._httpd = http.server.ThreadingHTTPServer(("127.0.0.1", 0), self._handler())
        self._httpd.daemon_threads = True
        host, port = self._httpd.server_address[:2]
        self.url = "http://%s:%d" % (host, port)
        self._thread = threading.Thread(target=self._httpd.serve_forever, name="trial-pages", daemon=True)
        self._thread.start()

    def submissions(self):
        with self._lock:
            return [dict(p["fields"]) for p in self._posts]

    def posts(self):
        with self._lock:
            return [{"path": p["path"], "fields": dict(p["fields"])} for p in self._posts]

    def requests(self):
        with self._lock:
            return list(self._requests)

    def stop(self):
        self._httpd.shutdown()
        self._httpd.server_close()
        self._thread.join(timeout=5)

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        self.stop()

    def _file(self, url_path):
        """The file a GET names, or None when it is outside the folder, hidden or not a regular file."""
        rel = urllib.parse.unquote(urllib.parse.urlsplit(url_path).path).lstrip("/")
        if rel == "" or rel.endswith("/"):
            rel += "index.html"
        parts = pathlib.PurePosixPath(rel).parts
        if any(p.startswith(".") for p in parts):
            return None
        p = (self.folder / rel).resolve()
        try:
            p.relative_to(self.folder)
        except ValueError:
            return None
        return p if p.is_file() else None

    def _handler(self):
        server = self

        class Handler(http.server.BaseHTTPRequestHandler):
            protocol_version = "HTTP/1.1"

            def log_message(self, *args):
                pass

            def _send(self, code, body, ctype="text/html; charset=utf-8"):
                self.send_response(code)
                self.send_header("Content-Type", ctype)
                self.send_header("Content-Length", str(len(body)))
                self.send_header("Cache-Control", "no-store")
                self.end_headers()
                if self.command != "HEAD":
                    self.wfile.write(body)

            def _seen(self):
                with server._lock:
                    server._requests.append({"method": self.command, "path": self.path})

            def do_GET(self):
                self._seen()
                f = server._file(self.path)
                if f is None:
                    self._send(404, b"<!doctype html><title>Not found</title><p>Not found</p>")
                    return
                self._send(200, f.read_bytes(), TYPES.get(f.suffix.lower(), "application/octet-stream"))

            do_HEAD = do_GET

            def do_POST(self):
                self._seen()
                try:
                    n = int(self.headers.get("Content-Length") or 0)
                except ValueError:
                    n = -1
                if n < 0 or n > MAX_BODY:
                    self.close_connection = True
                    self._send(413, b"too large")
                    return
                ctype = (self.headers.get("Content-Type") or "").split(";")[0].strip().lower()
                body = self.rfile.read(n) if n else b""
                if ctype not in ("", "application/x-www-form-urlencoded"):
                    self._send(415, b"form data only")
                    return
                parsed = urllib.parse.parse_qs(body.decode("utf-8", "replace"), keep_blank_values=True)
                fields = {k: (v[0] if len(v) == 1 else list(v)) for k, v in parsed.items()}
                path = urllib.parse.urlsplit(self.path).path
                with server._lock:
                    server._posts.append({"path": path, "fields": fields})
                # the folder's page for the form's action (/signup -> signup.html), else a plain thank-you
                page = server._file(path if path.endswith(".html") else path.rstrip("/") + ".html")
                self._send(200, page.read_bytes() if page is not None else THANKS)

        return Handler


def serve(folder):
    """Serve `folder` on 127.0.0.1 at a free port; the caller stops it."""
    return Server(folder)
