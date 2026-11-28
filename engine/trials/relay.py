"""The trials' counting relay: the only road from the Claude Code and Codex programs to a model provider.

Run: `python3 -I engine/trials/relay.py <config.json>` (stops on SIGTERM or SIGINT), or `serve(config)` from Python
(returns a started `Relay`; `relay.ports` holds the bound ports, `relay.stop()` closes it). Standard library only.
Every listener binds 127.0.0.1 only.

Config (JSON object; a listener whose section is absent is not started; port 0 picks a free port):

    {
      "state": "/abs/state-folder",                  # created 0700; holds relay.jsonl, run.json, STOP, ports.json
      "claude": {"port": 0, "upstream": "https://api.anthropic.com"},          # plain-HTTP listener
      "codex":  {"port": 0, "upstream": "https://chatgpt.com",                 # HTTPS listener
                 "cert": "/abs/server.pem", "key": "/abs/server.key"},         # from ca.make()
      "proxy":  {"port": 0},                                                   # the refuse-all proxy
      "ceilings": {"global_file": "/abs/counter.json", "global_max": 100,
                   "stage": "pilot", "stage_max": 20},
      "codex_stop_percent": 60,                      # optional, default 60
      "claude_stop_utilization": null,               # optional, default off; same unit as Anthropic's header
      "upstream_cafile": null,                       # tests only: trust this CA for an https upstream
      "upstream_timeout": 600                        # optional, seconds of upstream silence before giving up
    }

The runner writes `<state>/run.json` = `{"run": "<id>", "max": N}` before each run and rewrites it between runs.
The CLI writes `<state>/ports.json` = `{"claude": p, "codex": p, "proxy": p, "pid": n}` once it listens.

What is counted. A Claude model step is `POST` whose path (before `?`) ends in `/v1/messages`; `count_tokens` and
every other request are forwarded uncounted. A Codex model step is any `POST` under `/backend-api/codex/`; Codex's
read-only GETs (`/backend-api/wham/...`, model lists) are forwarded uncounted. Each counted request takes one slot in
all three ceilings at once (`Ceilings.take`): the global file shared by every stage (`total`), this stage
(`stages[stage]`) and this run (`runs["stage/run"]`, against run.json's `max`). The global file is changed only under
an exclusive `fcntl.flock` on `<global_file>.lock` and written to a temporary file then renamed, so two relay
processes cannot both take the last slot. A missing or unreadable run.json, or an unreadable global file, refuses the
request. Past any ceiling the request is answered HTTP 400 with an error in the provider's shape whose message says
"trial ceiling reached" (400, so neither program retries), never reaching the upstream.

One request at a time. `Relay.forward_lock` is held from the ceiling check through the last byte of the upstream's
answer, across both listeners, so at most one request is at the upstream. Answers are passed through chunk by chunk
as `read1` returns them and flushed at once (upstream's own Content-Length when it gave one, else re-chunked).

Sign-in refresh refused (`refresh_attempt`). A request whose path has a segment containing `oauth`, or a segment
`token`, `tokens` or `refresh` (Claude's `count_tokens` is neither), or whose body is JSON or a form carrying
`refresh_token` or `grant_type=refresh_token`, is answered 400 `{"error": "invalid_grant", ...}`, never forwarded,
and writes `<state>/STOP`. While STOP exists every request on every listener is refused (checked before and again
after taking the forward lock). A WebSocket upgrade is refused too (its model calls could not be counted).

Usage stop. After an answer has been passed through, if Codex's `x-codex-primary-used-percent` or
`x-codex-secondary-used-percent` is at or above `codex_stop_percent`, or (when set) Anthropic's 5h or 7d unified
utilization is at or above `claude_stop_utilization`, STOP is written naming the window and the number.

Rate-limit headers read (values logged only when they parse as plain numbers): the Codex names
`x-codex-{primary,secondary}-{used-percent,window-minutes,reset-at}` are inferred from the pinned Codex binary's
strings (`x-codex` beside `-primary-used-percent`, `-secondary-reset-at`, ...), not from documentation; the Anthropic
names are `anthropic-ratelimit-unified-{5h,7d}-{utilization,reset}`.

Usage numbers. `accept-encoding` is replaced by `identity` upstream so answers come back plain. From an SSE answer:
Anthropic `message_start.message.usage` then `message_delta.usage` (input, output, cache_read, cache_creation);
OpenAI Responses `response.completed` (or `.incomplete`/`.failed`) `response.usage` (input, cached, output,
reasoning). Only integers are kept; the parsed event is dropped at once. A compressed or non-SSE answer logs
`usage_note` instead.

The log (`<state>/relay.jsonl`, 0600, one JSON object per line) holds times, provider, method, the path without its
query (a segment that is long or has unusual characters is replaced by `<segment>`), counted numbers, run and stage,
refusal reason, status, first-byte and end times, usage numbers, allowlisted rate-limit numbers and byte counts. It
never holds a header value (other than those numbers), a body, a token, a prompt, a reply or a query string; the
handler's own access log is silenced. `summary(state)` totals the log per run and stage.

Hop headers: Host is rewritten to the upstream's, Content-Length recomputed from the body read, Connection,
Keep-Alive, Proxy-*, TE, Trailer, Transfer-Encoding and Upgrade dropped, `Connection: close` both ways.

The refuse-all proxy answers every request and every CONNECT with 403, connects nowhere, and logs only the host:port
asked for.
"""

import fcntl
import http.client
import http.server
import json
import os
import re
import signal
import socketserver
import ssl
import sys
import tempfile
import threading
import time
import urllib.parse

LOG_NAME = "relay.jsonl"
STOP_NAME = "STOP"
RUN_NAME = "run.json"
PORTS_NAME = "ports.json"
MAX_BODY = 64 * 1024 * 1024
MAX_SSE_LINE = 32 * 1024 * 1024

CODEX_RATE_HEADERS = tuple(
    f"x-codex-{w}-{k}" for w in ("primary", "secondary") for k in ("used-percent", "window-minutes", "reset-at")
)
ANTHROPIC_RATE_HEADERS = tuple(
    f"anthropic-ratelimit-unified-{w}-{k}" for w in ("5h", "7d") for k in ("utilization", "reset")
)
RATE_HEADERS = CODEX_RATE_HEADERS + ANTHROPIC_RATE_HEADERS

# Never forwarded upstream; Host, Content-Length, Accept-Encoding and Connection are set by the relay.
DROP_UP = {
    "host", "content-length", "accept-encoding", "connection", "keep-alive", "proxy-connection",
    "proxy-authorization", "proxy-authenticate", "te", "trailer", "transfer-encoding", "upgrade",
}
# Never passed back to the client; framing is the relay's own.
DROP_DOWN = {
    "content-length", "connection", "keep-alive", "proxy-connection", "proxy-authenticate", "te", "trailer",
    "transfer-encoding", "upgrade",
}

_NUMBER = re.compile(r"^-?[0-9]{1,20}(\.[0-9]{1,20})?$")
_SEGMENT = re.compile(r"^[A-Za-z0-9._~:@-]{0,32}$")
_TARGET = re.compile(r"^[A-Za-z0-9.\-\[\]:]{1,262}$")


def _now():
    return time.time()


def _write_atomic(path, data, mode=0o600):
    folder = os.path.dirname(path) or "."
    fd, tmp = tempfile.mkstemp(dir=folder, prefix=".tmp-")
    try:
        os.fchmod(fd, mode)
        with os.fdopen(fd, "wb") as f:
            f.write(data)
            f.flush()
            os.fsync(f.fileno())
        os.replace(tmp, path)
    except BaseException:
        try:
            os.remove(tmp)
        except FileNotFoundError:
            pass
        raise


def safe_path(path):
    """The path without its query, each segment kept only when it is short and plain."""
    path = path.split("?", 1)[0].split("#", 1)[0]
    if path.startswith(("http://", "https://")):
        path = urllib.parse.urlsplit(path).path
    return "/".join(s if _SEGMENT.match(s) else "<segment>" for s in path.split("/"))


def number(text):
    """An int or float when `text` is a plain decimal number, else None."""
    if not isinstance(text, str) or not _NUMBER.match(text.strip()):
        return None
    text = text.strip()
    return float(text) if "." in text else int(text)


def _int(value):
    return value if isinstance(value, int) and not isinstance(value, bool) else None


def refresh_attempt(path, body, content_type=""):
    """'path' or 'body' when the request looks like a sign-in token request, else None."""
    for seg in path.split("?", 1)[0].lower().split("/"):
        if "oauth" in seg or seg in ("token", "tokens", "refresh"):
            return "path"
    if not body:
        return None
    try:
        obj = json.loads(body)
    except (ValueError, UnicodeDecodeError):
        obj = None
    if isinstance(obj, dict):
        grant = obj.get("grant_type")
        if "refresh_token" in obj or (isinstance(grant, str) and grant.lower() == "refresh_token"):
            return "body"
        return None
    if obj is not None:
        return None
    try:
        form = urllib.parse.parse_qs(body.decode("ascii"), keep_blank_values=True, strict_parsing=True)
    except (ValueError, UnicodeDecodeError):
        return None
    if "refresh_token" in form or any(v.lower() == "refresh_token" for v in form.get("grant_type", [])):
        return "body"
    return None


def counted_request(provider, method, path):
    path = path.split("?", 1)[0]
    if method != "POST":
        return False
    if provider == "claude":
        return path.rstrip("/").endswith("/v1/messages")
    if provider == "codex":
        return path.startswith("/backend-api/codex/")
    return False


class SSEUsage:
    """Reads the usage numbers out of a streamed answer, numbers only."""

    def __init__(self, provider):
        self.provider = provider
        self.buf = b""
        self.data = []
        self.usage = {}
        self.overflow = False

    def feed(self, chunk):
        if self.overflow:
            return
        self.buf += chunk
        while True:
            i = self.buf.find(b"\n")
            if i < 0:
                break
            line, self.buf = self.buf[:i].rstrip(b"\r"), self.buf[i + 1:]
            self._line(line)
        if len(self.buf) > MAX_SSE_LINE:
            self.overflow = True
            self.buf = b""
            self.data = []

    def _line(self, line):
        if not line:
            if self.data:
                payload, self.data = b"\n".join(self.data), []
                self._event(payload)
            return
        if line.startswith(b"data:"):
            self.data.append(line[5:].lstrip(b" "))

    def close(self):
        if self.buf:
            self._line(self.buf.rstrip(b"\r"))
            self.buf = b""
        self._line(b"")

    def _event(self, payload):
        try:
            d = json.loads(payload)
        except (ValueError, UnicodeDecodeError):
            return
        if not isinstance(d, dict):
            return
        t = d.get("type")
        if self.provider == "claude":
            if t == "message_start":
                msg = d.get("message")
                self._anthropic(msg.get("usage") if isinstance(msg, dict) else None)
            elif t == "message_delta":
                self._anthropic(d.get("usage"))
        elif self.provider == "codex":
            if t in ("response.completed", "response.incomplete", "response.failed"):
                resp = d.get("response")
                u = resp.get("usage") if isinstance(resp, dict) else None
                if isinstance(u, dict):
                    inp = u.get("input_tokens_details")
                    out = u.get("output_tokens_details")
                    got = {
                        "input": _int(u.get("input_tokens")),
                        "cached": _int(inp.get("cached_tokens")) if isinstance(inp, dict) else None,
                        "output": _int(u.get("output_tokens")),
                        "reasoning": _int(out.get("reasoning_tokens")) if isinstance(out, dict) else None,
                    }
                    self.usage.update({k: v for k, v in got.items() if v is not None})

    def _anthropic(self, u):
        if not isinstance(u, dict):
            return
        got = {
            "input": _int(u.get("input_tokens")),
            "output": _int(u.get("output_tokens")),
            "cache_read": _int(u.get("cache_read_input_tokens")),
            "cache_creation": _int(u.get("cache_creation_input_tokens")),
        }
        # message_delta's numbers are cumulative: a later value replaces an earlier one.
        self.usage.update({k: v for k, v in got.items() if v is not None})


class Ceilings:
    """The three ceilings: global (a file shared by every stage), stage and run (from run.json)."""

    def __init__(self, state, global_file, global_max, stage, stage_max):
        self.state = state
        self.global_file = global_file
        self.global_max = global_max
        self.stage = stage
        self.stage_max = stage_max

    def read_run(self):
        try:
            with open(os.path.join(self.state, RUN_NAME), "rb") as f:
                run = json.loads(f.read())
        except (OSError, ValueError):
            return None
        if not isinstance(run, dict) or not isinstance(run.get("run"), str) or not run["run"]:
            return None
        if _int(run.get("max")) is None or run["max"] < 0:
            return None
        return run

    def take(self):
        """(ok, why, numbers, run id): take one slot in all three ceilings, or none."""
        with open(self.global_file + ".lock", "a") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            try:
                run = self.read_run()
                rid = run["run"] if run else None
                try:
                    with open(self.global_file, "rb") as f:
                        counts = json.loads(f.read())
                except FileNotFoundError:
                    counts = {"total": 0, "stages": {}, "runs": {}}
                except (OSError, ValueError):
                    return False, "counter unreadable", None, rid
                if not (isinstance(counts, dict) and _int(counts.get("total")) is not None
                        and isinstance(counts.get("stages"), dict) and isinstance(counts.get("runs"), dict)):
                    return False, "counter unreadable", None, rid
                key = f"{self.stage}/{rid}"
                n = {"global": counts["total"], "stage": counts["stages"].get(self.stage, 0),
                     "run": counts["runs"].get(key, 0)}
                if run is None:
                    return False, "no run open", n, rid
                if n["global"] >= self.global_max:
                    return False, "global ceiling", n, rid
                if n["stage"] >= self.stage_max:
                    return False, "stage ceiling", n, rid
                if n["run"] >= run["max"]:
                    return False, "run ceiling", n, rid
                n = {k: v + 1 for k, v in n.items()}
                counts["total"] = n["global"]
                counts["stages"][self.stage] = n["stage"]
                counts["runs"][key] = n["run"]
                _write_atomic(self.global_file, json.dumps(counts, sort_keys=True).encode())
                return True, None, n, rid
            finally:
                fcntl.flock(lock, fcntl.LOCK_UN)


def _error_body(provider, message):
    if provider == "claude":
        e = {"type": "error", "error": {"type": "invalid_request_error", "message": message}}
    else:
        e = {"error": {"type": "invalid_request_error", "code": "trial_refused", "message": message, "param": None}}
    return json.dumps(e).encode()


REFRESH_BODY = json.dumps({"error": "invalid_grant", "error_description": "trial: refresh refused"}).encode()


class _Server(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True
    allow_reuse_address = True

    def server_bind(self):
        # HTTPServer.server_bind asks getfqdn(), which can stall; the name is not used.
        socketserver.TCPServer.server_bind(self)
        self.server_name, self.server_port = self.server_address[:2]

    def handle_error(self, request, client_address):
        exc = sys.exc_info()[1]
        self.relay.log({"ev": "server_error", "provider": self.provider, "error": type(exc).__name__})


class _Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    timeout = 600

    def log_message(self, *args):
        pass  # the default access log would print the request line, query and all

    def __getattr__(self, name):
        if name.startswith("do_"):
            return self._dispatch
        raise AttributeError(name)

    def _dispatch(self):
        self.server.relay.handle(self, self.server.provider)


class _TLSHandler(_Handler):
    def setup(self):
        self.request.settimeout(30)
        self.request = self.server.tls.wrap_socket(self.request, server_side=True)
        super().setup()

    def finish(self):
        try:
            super().finish()
        finally:
            try:
                self.request.settimeout(0.5)
                self.request.unwrap()
            except (OSError, ValueError):
                pass
            try:
                self.request.close()
            except OSError:
                pass


class _ProxyHandler(_Handler):
    def _dispatch(self):
        self.server.relay.refuse_proxy(self)


def _send(h, status, body, ctype="application/json"):
    h.send_response(status)
    h.send_header("Content-Type", ctype)
    h.send_header("Content-Length", str(len(body)))
    h.send_header("Connection", "close")
    h.end_headers()
    if h.command != "HEAD":
        h.wfile.write(body)
    h.wfile.flush()
    h.close_connection = True


def _read_body(h):
    """The request body (Content-Length or chunked), or None when it is larger than MAX_BODY."""
    te = (h.headers.get("transfer-encoding") or "").lower()
    if "chunked" in te:
        parts, size = [], 0
        while True:
            line = h.rfile.readline(1024)
            n = int(line.split(b";", 1)[0].strip() or b"0", 16)
            if n == 0:
                while h.rfile.readline(1024) not in (b"\r\n", b"\n", b""):
                    pass
                return b"".join(parts)
            size += n
            if size > MAX_BODY:
                return None
            parts.append(h.rfile.read(n))
            h.rfile.readline(1024)
    length = int(h.headers.get("content-length") or 0)
    if length > MAX_BODY:
        return None
    return h.rfile.read(length) if length > 0 else b""


class _Upstream:
    def __init__(self, base, cafile, timeout):
        u = urllib.parse.urlsplit(base)
        if u.scheme not in ("http", "https") or not u.hostname:
            raise ValueError("upstream must be an http or https URL")
        self.scheme = u.scheme
        self.host = u.hostname
        self.port = u.port or (443 if u.scheme == "https" else 80)
        default = 443 if u.scheme == "https" else 80
        self.host_header = self.host if self.port == default else f"{self.host}:{self.port}"
        self.prefix = u.path.rstrip("/")
        self.timeout = timeout
        self.ctx = None
        if u.scheme == "https":
            self.ctx = ssl.create_default_context(cafile=cafile) if cafile else ssl.create_default_context()

    def connect(self):
        if self.scheme == "https":
            return http.client.HTTPSConnection(self.host, self.port, timeout=self.timeout, context=self.ctx)
        return http.client.HTTPConnection(self.host, self.port, timeout=self.timeout)


def _require(cfg, key, kind, where="config"):
    v = cfg.get(key)
    if kind is int:
        ok = _int(v) is not None and v >= 0
    else:
        ok = isinstance(v, kind) and (not isinstance(v, str) or v)
    if not ok:
        raise ValueError(f"{where}.{key} is missing or not a {kind.__name__}")
    return v


class Relay:
    def __init__(self, config):
        self.config = config
        self.state = os.path.abspath(_require(config, "state", str))
        os.makedirs(self.state, mode=0o700, exist_ok=True)
        os.chmod(self.state, 0o700)
        self.log_path = os.path.join(self.state, LOG_NAME)
        c = config.get("ceilings")
        if not isinstance(c, dict):
            raise ValueError("config.ceilings is missing")
        self.ceilings = Ceilings(
            self.state, os.path.abspath(_require(c, "global_file", str, "ceilings")),
            _require(c, "global_max", int, "ceilings"), _require(c, "stage", str, "ceilings"),
            _require(c, "stage_max", int, "ceilings"))
        self.stage = c["stage"]
        self.codex_stop = config.get("codex_stop_percent", 60)
        self.claude_stop = config.get("claude_stop_utilization")
        for key, v in (("codex_stop_percent", self.codex_stop), ("claude_stop_utilization", self.claude_stop)):
            if v is not None and (isinstance(v, bool) or not isinstance(v, (int, float))):
                raise ValueError(f"config.{key} is not a number")
        cafile = config.get("upstream_cafile")
        timeout = config.get("upstream_timeout", 600)
        self.upstreams = {}
        for name in ("claude", "codex"):
            if name in config:
                self.upstreams[name] = _Upstream(_require(config[name], "upstream", str, name), cafile, timeout)
        self.forward_lock = threading.Lock()
        self._log_lock = threading.Lock()
        self._stop_lock = threading.Lock()
        self.servers = {}
        self.threads = []
        self.ports = {}

    # -- state ------------------------------------------------------------------------------------------------
    def log(self, event):
        event.setdefault("t", _now())
        line = (json.dumps(event, sort_keys=True) + "\n").encode()
        with self._log_lock:
            fd = os.open(self.log_path, os.O_WRONLY | os.O_APPEND | os.O_CREAT, 0o600)
            try:
                os.write(fd, line)
            finally:
                os.close(fd)

    def stopped(self):
        return os.path.exists(os.path.join(self.state, STOP_NAME))

    def write_stop(self, reason):
        with self._stop_lock:
            path = os.path.join(self.state, STOP_NAME)
            if os.path.exists(path):
                return
            _write_atomic(path, (reason.replace("\n", " ") + "\n").encode())
        self.log({"ev": "stop", "reason": reason})

    # -- listeners --------------------------------------------------------------------------------------------
    def start(self):
        specs = []
        if "claude" in self.config:
            specs.append(("claude", self.config["claude"], _Handler, None))
        if "codex" in self.config:
            cx = self.config["codex"]
            tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
            tls.minimum_version = ssl.TLSVersion.TLSv1_2
            tls.load_cert_chain(_require(cx, "cert", str, "codex"), _require(cx, "key", str, "codex"))
            tls.set_alpn_protocols(["http/1.1"])
            specs.append(("codex", cx, _TLSHandler, tls))
        if "proxy" in self.config:
            specs.append(("proxy", self.config["proxy"], _ProxyHandler, None))
        try:
            for name, section, handler, tls in specs:
                server = _Server(("127.0.0.1", _require(section, "port", int, name)), handler)
                server.relay, server.provider, server.tls = self, name, tls
                self.servers[name] = server
                self.ports[name] = server.server_address[1]
        except BaseException:
            for server in self.servers.values():
                server.server_close()
            raise
        for server in self.servers.values():
            t = threading.Thread(target=server.serve_forever, kwargs={"poll_interval": 0.2}, daemon=True)
            t.start()
            self.threads.append(t)
        self.log({"ev": "start", "stage": self.stage, "ports": self.ports})
        return self

    def stop(self):
        for server in self.servers.values():
            server.shutdown()
            server.server_close()
        for t in self.threads:
            t.join(5)
        self.log({"ev": "end"})

    # -- the refuse-all proxy ---------------------------------------------------------------------------------
    def refuse_proxy(self, h):
        if h.command == "CONNECT":
            target = h.path
        elif h.path.startswith(("http://", "https://")):
            u = urllib.parse.urlsplit(h.path)
            try:
                port = u.port
            except ValueError:
                port = None
            target = f"{u.hostname}:{port or (443 if u.scheme == 'https' else 80)}"
        else:
            target = h.headers.get("host") or ""
        if not _TARGET.match(target or ""):
            target = "<unparsed>"
        self.log({"ev": "proxy", "provider": "proxy", "method": h.command, "target": target, "refused": "proxy",
                  "status": 403})
        _send(h, 403, b"refused by the trial proxy\n", "text/plain")

    # -- the relay --------------------------------------------------------------------------------------------
    def handle(self, h, provider):
        ev = {"ev": "request", "provider": provider, "method": h.command, "path": safe_path(h.path),
              "stage": self.stage, "counted": False, "refused": None, "t": _now()}
        try:
            self._handle(h, provider, ev)
        finally:
            ev["t_end"] = _now()
            self.log(ev)

    def _refuse(self, h, ev, status, why, body):
        ev["refused"], ev["status"] = why, status
        _send(h, status, body)

    def _handle(self, h, provider, ev):
        if h.command == "CONNECT":
            return self._refuse(h, ev, 405, "connect", _error_body(provider, "trial relay: CONNECT refused"))
        body = _read_body(h)
        if body is None:
            return self._refuse(h, ev, 413, "body too large", _error_body(provider, "trial relay: body too large"))
        ev["bytes_up"] = len(body)
        if self.stopped():
            return self._refuse(h, ev, 400, "stopped", _error_body(provider, "trial stopped"))
        refresh = refresh_attempt(h.path, body, h.headers.get("content-type") or "")
        if refresh:
            self.write_stop(f"sign-in refresh attempted ({refresh}) on {provider} {ev['path']}")
            return self._refuse(h, ev, 400, "refresh " + refresh, REFRESH_BODY)
        if h.headers.get("upgrade"):
            return self._refuse(h, ev, 400, "upgrade", _error_body(provider, "trial relay: upgrade refused"))
        upstream = self.upstreams.get(provider)
        if upstream is None:
            return self._refuse(h, ev, 502, "no upstream", _error_body(provider, "trial relay: no upstream"))
        counted = counted_request(provider, h.command, h.path)
        with self.forward_lock:
            if self.stopped():
                return self._refuse(h, ev, 400, "stopped", _error_body(provider, "trial stopped"))
            if counted:
                ok, why, n, rid = self.ceilings.take()
                ev["counted"], ev["n"], ev["run"] = True, n, rid
                if not ok:
                    return self._refuse(h, ev, 400, why,
                                        _error_body(provider, f"trial ceiling reached ({why})"))
            rates = self._forward(h, provider, upstream, body, ev)
            # Still under the lock: a request waiting behind this one sees the STOP this answer wrote.
            if rates:
                self._check_stop(provider, rates)

    def _forward(self, h, provider, up, body, ev):
        conn = up.connect()
        ev["t_upstream"] = _now()
        try:
            conn.putrequest(h.command, up.prefix + h.path, skip_host=True, skip_accept_encoding=True)
            for k, v in h.headers.items():
                if k.lower() not in DROP_UP:
                    conn.putheader(k, v)
            conn.putheader("Host", up.host_header)
            conn.putheader("Accept-Encoding", "identity")
            conn.putheader("Connection", "close")
            if body or h.command in ("POST", "PUT", "PATCH"):
                conn.putheader("Content-Length", str(len(body)))
            conn.endheaders(body if body else None)
            resp = conn.getresponse()
        except (OSError, http.client.HTTPException) as e:
            conn.close()
            ev["upstream_error"] = type(e).__name__
            ev["status"] = 502
            _send(h, 502, _error_body(provider, "trial relay: upstream unreachable"))
            return None
        try:
            return self._pass_back(h, provider, resp, ev)
        finally:
            conn.close()

    def _pass_back(self, h, provider, resp, ev):
        ev["status"] = resp.status
        rates = {}
        for name in RATE_HEADERS:
            v = number(resp.getheader(name))
            if v is not None:
                rates[name] = v
        if rates:
            ev["ratelimit"] = rates
        ctype = (resp.getheader("content-type") or "").lower()
        encoding = (resp.getheader("content-encoding") or "identity").lower()
        parser = None
        if encoding not in ("identity", ""):
            ev["usage_note"] = "compressed answer: no usage read"
        elif "text/event-stream" not in ctype:
            ev["usage_note"] = "not an event stream: no usage read"
        else:
            parser = SSEUsage(provider)
        no_body = h.command == "HEAD" or resp.status in (204, 304) or 100 <= resp.status < 200
        length = resp.getheader("content-length")
        h.send_response_only(resp.status)
        for k, v in resp.getheaders():
            if k.lower() not in DROP_DOWN:
                h.send_header(k, v)
        chunked = False
        if no_body:
            pass
        elif length is not None and length.strip().isdigit():
            h.send_header("Content-Length", length.strip())
        else:
            chunked = True
            h.send_header("Transfer-Encoding", "chunked")
        h.send_header("Connection", "close")
        h.end_headers()
        h.wfile.flush()
        h.close_connection = True
        down = 0
        try:
            while not no_body:
                try:
                    chunk = resp.read1(65536)
                except (OSError, http.client.HTTPException) as e:
                    ev["upstream_error"] = type(e).__name__
                    break
                if not chunk:
                    break
                if down == 0:
                    ev["t_first_byte"] = _now()
                down += len(chunk)
                if parser:
                    parser.feed(chunk)
                try:
                    h.wfile.write(b"%x\r\n%s\r\n" % (len(chunk), chunk) if chunked else chunk)
                    h.wfile.flush()
                except (OSError, ValueError):
                    ev["client_gone"] = True
                    return rates
            if chunked:
                try:
                    h.wfile.write(b"0\r\n\r\n")
                    h.wfile.flush()
                except (OSError, ValueError):
                    ev["client_gone"] = True
        finally:
            ev["bytes_down"] = down
            if parser:
                parser.close()
                if parser.overflow:
                    ev["usage_note"] = "event too large: no usage read"
                if parser.usage:
                    ev["usage"] = dict(parser.usage)
                elif "usage_note" not in ev:
                    ev["usage_note"] = "no usage in the stream"
        return rates

    def _check_stop(self, provider, rates):
        for window in ("primary", "secondary"):
            v = rates.get(f"x-codex-{window}-used-percent")
            if v is not None and self.codex_stop is not None and v >= self.codex_stop:
                return self.write_stop(f"codex {window} window used {v}% (stop at {self.codex_stop}%)")
        if self.claude_stop is not None:
            for window in ("5h", "7d"):
                v = rates.get(f"anthropic-ratelimit-unified-{window}-utilization")
                if v is not None and v >= self.claude_stop:
                    return self.write_stop(f"claude {window} utilization {v} (stop at {self.claude_stop})")
        return None


def serve(config):
    """Start a relay for `config` (a dict) and return it; call `.stop()` to close it."""
    return Relay(config).start()


USAGE_KEYS = ("input", "output", "cache_read", "cache_creation", "cached", "reasoning")


def summary(state):
    """Counts per run and stage and usage sums, from `<state>/relay.jsonl`."""
    runs, stages, refused, totals = {}, {}, {}, {}
    uncounted = 0
    proxy = []
    try:
        with open(os.path.join(state, LOG_NAME), "rb") as f:
            lines = f.read().splitlines()
    except FileNotFoundError:
        lines = []
    for raw in lines:
        try:
            e = json.loads(raw)
        except ValueError:
            continue
        if e.get("ev") == "proxy":
            proxy.append(e.get("target"))
            continue
        if e.get("ev") != "request":
            continue
        if e.get("refused"):
            refused[e["refused"]] = refused.get(e["refused"], 0) + 1
        if not e.get("counted"):
            if not e.get("refused"):
                uncounted += 1
            continue
        stage = stages.setdefault(e.get("stage"), {"counted": 0, "refused": 0})
        run = runs.setdefault(e.get("run"), {"stage": e.get("stage"), "counted": 0, "refused": 0, "usage": {}})
        key = "refused" if e.get("refused") else "counted"
        stage[key] += 1
        run[key] += 1
        for k, v in (e.get("usage") or {}).items():
            if k in USAGE_KEYS and _int(v) is not None:
                run["usage"][k] = run["usage"].get(k, 0) + v
                totals[k] = totals.get(k, 0) + v
    stop = None
    try:
        with open(os.path.join(state, STOP_NAME)) as f:
            stop = f.read().strip()
    except FileNotFoundError:
        pass
    return {"runs": runs, "stages": stages, "usage": totals, "refused": refused, "uncounted": uncounted,
            "proxy": proxy, "stop": stop}


def main(argv):
    if len(argv) != 2:
        sys.stderr.write("usage: relay.py <config.json>\n")
        return 2
    with open(argv[1], "rb") as f:
        config = json.loads(f.read())
    relay = serve(config)
    ports = dict(relay.ports, pid=os.getpid())
    _write_atomic(os.path.join(relay.state, PORTS_NAME), json.dumps(ports).encode())
    sys.stdout.write(json.dumps(ports) + "\n")
    sys.stdout.flush()
    done = threading.Event()
    signal.signal(signal.SIGTERM, lambda *a: done.set())
    signal.signal(signal.SIGINT, lambda *a: done.set())
    while not done.wait(1):
        pass
    relay.stop()
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
