"""Offline tests of the trial relay and its throwaway CA, against fake upstreams on 127.0.0.1 only."""

import http.client
import http.server
import json
import os
import shutil
import signal
import socket
import socketserver
import ssl
import subprocess
import sys
import tempfile
import threading
import time
import unittest

import ca
import relay

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

FAKE_TOKEN = "fake-trial-token-abc"
PROMPT = "PROMPT-SECRET-TEXT-xyz"
REPLY = "REPLY-TEXT-qrs"
SECRETS = (FAKE_TOKEN, PROMPT, REPLY, "HEADERVAL-123", "UPHEADERVAL-456", "UPHEADERVAL-789", "QUERYVAL",
           "fake-refresh-zz", "SECRETQ")


def anthropic_events():
    return [
        {"type": "message_start", "message": {"id": "msg_1", "usage": {
            "input_tokens": 120, "output_tokens": 1, "cache_read_input_tokens": 50,
            "cache_creation_input_tokens": 7}}},
        {"type": "content_block_delta", "index": 0, "delta": {"type": "text_delta", "text": REPLY}},
        {"type": "message_delta", "delta": {"stop_reason": "end_turn"}, "usage": {"output_tokens": 42}},
        {"type": "message_stop"},
    ]


def openai_events():
    return [
        {"type": "response.created", "response": {"id": "resp_1"}},
        {"type": "response.output_text.delta", "delta": REPLY},
        {"type": "response.completed", "response": {"id": "resp_1", "output": [{"text": REPLY}], "usage": {
            "input_tokens": 900, "input_tokens_details": {"cached_tokens": 800}, "output_tokens": 30,
            "output_tokens_details": {"reasoning_tokens": 12}, "total_tokens": 930}}},
    ]


class _QuietServer(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True
    allow_reuse_address = True

    def server_bind(self):
        socketserver.TCPServer.server_bind(self)
        self.server_name, self.server_port = self.server_address[:2]

    def handle_error(self, request, client_address):
        pass


class FakeUpstream:
    """A provider stand-in: records each request and streams SSE with a pause between events."""

    def __init__(self, kind, tls_folder=None, delay=0.0, rate_headers=None):
        self.kind = kind
        self.delay = delay
        self.rate_headers = rate_headers or {}
        self.records = []
        fake = self

        class H(http.server.BaseHTTPRequestHandler):
            protocol_version = "HTTP/1.1"

            def log_message(self, *a):
                pass

            def handle_one(self):
                rec = {"t_start": time.time(), "method": self.command, "path": self.path,
                       "headers": {k.lower(): v for k, v in self.headers.items()}}
                n = int(self.headers.get("content-length") or 0)
                rec["body"] = self.rfile.read(n) if n else b""
                fake.records.append(rec)
                if self.path.startswith("/backend-api/wham/") or "count_tokens" in self.path:
                    body = b'{"ok": true}'
                    self.send_response(200)
                    self.send_header("Content-Type", "application/json")
                    self.send_header("Content-Length", str(len(body)))
                    for k, v in fake.rate_headers.items():
                        self.send_header(k, v)
                    self.end_headers()
                    self.wfile.write(body)
                    rec["t_end"] = time.time()
                    return
                self.send_response(200)
                self.send_header("Content-Type", "text/event-stream")
                self.send_header("Transfer-Encoding", "chunked")
                self.send_header("X-Upstream-Thing", "UPHEADERVAL-456")
                for k, v in fake.rate_headers.items():
                    self.send_header(k, v)
                self.end_headers()
                events = anthropic_events() if fake.kind == "anthropic" else openai_events()
                for i, e in enumerate(events):
                    if i:
                        time.sleep(fake.delay)
                    data = f"event: {e['type']}\ndata: {json.dumps(e)}\n\n".encode()
                    self.wfile.write(b"%x\r\n%s\r\n" % (len(data), data))
                    self.wfile.flush()
                self.wfile.write(b"0\r\n\r\n")
                self.wfile.flush()
                rec["t_end"] = time.time()

            do_GET = do_POST = handle_one

        self.server = _QuietServer(("127.0.0.1", 0), H)
        self.scheme = "http"
        if tls_folder:
            made = ca.make(tls_folder)
            self.cafile = made["ca_cert"]
            ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
            ctx.load_cert_chain(made["server_cert"], made["server_key"])
            self.server.socket = ctx.wrap_socket(self.server.socket, server_side=True)
            self.scheme = "https"
        self.port = self.server.server_address[1]
        self.url = f"{self.scheme}://127.0.0.1:{self.port}"
        self.thread = threading.Thread(target=self.server.serve_forever, kwargs={"poll_interval": 0.1},
                                       daemon=True)
        self.thread.start()

    def close(self):
        self.server.shutdown()
        self.server.server_close()


class CATest(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp(prefix="trial-ca-")

    def tearDown(self):
        shutil.rmtree(self.dir, ignore_errors=True)

    def test_files_are_owner_only_and_the_ca_key_is_gone(self):
        made = ca.make(os.path.join(self.dir, "ca"))
        folder = os.path.dirname(made["ca_cert"])
        self.assertEqual(os.stat(folder).st_mode & 0o777, 0o700)
        self.assertEqual(os.stat(made["server_key"]).st_mode & 0o777, 0o600)
        self.assertEqual(sorted(os.listdir(folder)), ["ca.pem", "server.key", "server.pem"])

    def test_certificates_have_what_webpki_needs(self):
        made = ca.make(os.path.join(self.dir, "ca"))

        def text(path):
            return subprocess.run(["/usr/bin/openssl", "x509", "-in", path, "-noout", "-text"],
                                  capture_output=True, text=True, check=True).stdout

        server, root = text(made["server_cert"]), text(made["ca_cert"])
        self.assertIn("Version: 3", server)
        self.assertIn("Version: 3", root)
        self.assertIn("CA:FALSE", server)
        self.assertIn("CA:TRUE", root)
        self.assertIn("Certificate Sign", root)
        self.assertIn("IP Address:127.0.0.1", server)
        self.assertIn("DNS:localhost", server)
        self.assertIn("TLS Web Server Authentication", server)

    def test_handshake_succeeds_with_the_ca_and_fails_without(self):
        made = ca.make(os.path.join(self.dir, "ca"))
        sctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        sctx.load_cert_chain(made["server_cert"], made["server_key"])
        listener = socket.socket()
        listener.bind(("127.0.0.1", 0))
        listener.listen(4)
        port = listener.getsockname()[1]

        def accept_loop():
            for _ in range(2):
                conn, _ = listener.accept()
                try:
                    with sctx.wrap_socket(conn, server_side=True) as s:
                        s.recv(1)
                except (ssl.SSLError, OSError):
                    pass

        t = threading.Thread(target=accept_loop, daemon=True)
        t.start()
        good = ssl.create_default_context(cafile=made["ca_cert"])
        with socket.create_connection(("127.0.0.1", port)) as raw:
            with good.wrap_socket(raw, server_hostname="127.0.0.1") as s:
                self.assertTrue(s.version())
                s.sendall(b"x")
        bad = ssl.create_default_context()
        with socket.create_connection(("127.0.0.1", port)) as raw:
            with self.assertRaises(ssl.SSLCertVerificationError):
                bad.wrap_socket(raw, server_hostname="127.0.0.1")
        t.join(5)
        listener.close()


def read_stop(state):
    """STOP's text; the relay writes it just after the answer's last byte, so allow it a moment."""
    path = os.path.join(state, "STOP")
    for _ in range(100):
        if os.path.exists(path):
            with open(path) as f:
                return f.read()
        time.sleep(0.02)
    raise AssertionError("no STOP written")


class RelayCase(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.root = tempfile.mkdtemp(prefix="trial-relay-")
        cls.relay_tls = ca.make(os.path.join(cls.root, "relay-ca"))

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.root, ignore_errors=True)

    def setUp(self):
        self.dir = tempfile.mkdtemp(prefix="case-", dir=self.root)
        self.state = os.path.join(self.dir, "state")
        self.global_file = os.path.join(self.dir, "counter.json")
        self.relays = []
        self.fakes = []

    def tearDown(self):
        for r in self.relays:
            r.stop()
        for f in self.fakes:
            f.close()

    def fake(self, kind, **kw):
        folder = os.path.join(self.dir, f"up-ca-{len(self.fakes)}") if kind == "openai" else None
        f = FakeUpstream(kind, tls_folder=folder, **kw)
        self.fakes.append(f)
        return f

    def start(self, claude=None, codex=None, proxy=False, stage="pilot", stage_max=10, global_max=10,
              state=None, **extra):
        cfg = {"state": state or self.state,
               "ceilings": {"global_file": self.global_file, "global_max": global_max, "stage": stage,
                            "stage_max": stage_max}}
        if claude:
            cfg["claude"] = {"port": 0, "upstream": claude.url}
        if codex:
            cfg["codex"] = {"port": 0, "upstream": codex.url, "cert": self.relay_tls["server_cert"],
                            "key": self.relay_tls["server_key"]}
            cfg["upstream_cafile"] = codex.cafile
        if proxy:
            cfg["proxy"] = {"port": 0}
        cfg.update(extra)
        r = relay.serve(cfg)
        self.relays.append(r)
        return r

    def open_run(self, run, maximum, state=None):
        path = os.path.join(state or self.state, "run.json")
        with open(path, "w") as f:
            json.dump({"run": run, "max": maximum}, f)

    def claude(self, r, path="/v1/messages?beta=QUERYVAL", body=None, headers=None, stream=False):
        conn = http.client.HTTPConnection("127.0.0.1", r.ports["claude"], timeout=30)
        payload = json.dumps(body if body is not None else {
            "model": "m", "stream": True, "messages": [{"role": "user", "content": PROMPT}]}).encode()
        h = {"authorization": "Bearer " + FAKE_TOKEN, "content-type": "application/json",
             "x-custom": "HEADERVAL-123", "accept-encoding": "gzip, br"}
        h.update(headers or {})
        conn.request("POST", path, body=payload, headers=h)
        resp = conn.getresponse()
        if stream:
            return conn, resp
        data = resp.read()
        conn.close()
        return resp.status, data

    def codex(self, r, path="/backend-api/codex/responses", method="POST", body=None, headers=None):
        ctx = ssl.create_default_context(cafile=self.relay_tls["ca_cert"])
        conn = http.client.HTTPSConnection("127.0.0.1", r.ports["codex"], timeout=30, context=ctx)
        payload = body if isinstance(body, bytes) else json.dumps(
            body if body is not None else {"model": "m", "input": PROMPT}).encode()
        h = {"authorization": "Bearer " + FAKE_TOKEN, "content-type": "application/json"}
        h.update(headers or {})
        conn.request(method, path, body=payload if method == "POST" else None, headers=h)
        resp = conn.getresponse()
        data = resp.read()
        conn.close()
        return resp.status, data

    def log_events(self, state=None):
        with open(os.path.join(state or self.state, relay.LOG_NAME)) as f:
            return [json.loads(line) for line in f]

    def requests(self, state=None):
        return [e for e in self.log_events(state) if e["ev"] == "request"]


class CountingTest(RelayCase):
    def test_run_stage_and_global_ceilings(self):
        up = self.fake("anthropic")
        r = self.start(claude=up, stage="a", stage_max=3, global_max=5)
        self.open_run("r1", 2)
        self.assertEqual(self.claude(r)[0], 200)
        self.assertEqual(self.claude(r)[0], 200)
        status, body = self.claude(r)
        self.assertEqual(status, 400)
        self.assertIn("trial ceiling reached", json.loads(body)["error"]["message"])
        self.assertEqual(json.loads(body)["type"], "error")
        self.assertEqual(len(up.records), 2)
        self.open_run("r2", 5)
        self.assertEqual(self.claude(r)[0], 200)
        status, body = self.claude(r)
        self.assertEqual(status, 400)
        self.assertIn("stage ceiling", body.decode())
        self.assertEqual(len(up.records), 3)
        r.stop()
        self.relays.remove(r)
        # A second stage shares the global file: 3 of 5 are used.
        state_b = os.path.join(self.dir, "state-b")
        rb = self.start(claude=up, stage="b", stage_max=10, global_max=5, state=state_b)
        self.open_run("r1", 10, state=state_b)
        self.assertEqual(self.claude(rb)[0], 200)
        self.assertEqual(self.claude(rb)[0], 200)
        status, body = self.claude(rb)
        self.assertEqual(status, 400)
        self.assertIn("global ceiling", body.decode())
        self.assertEqual(len(up.records), 5)
        with open(self.global_file) as f:
            counts = json.load(f)
        self.assertEqual(counts, {"total": 5, "stages": {"a": 3, "b": 2},
                                  "runs": {"a/r1": 2, "a/r2": 1, "b/r1": 2}})
        s = relay.summary(self.state)
        self.assertEqual(s["runs"]["r1"]["counted"], 2)
        self.assertEqual(s["runs"]["r1"]["refused"], 1)
        self.assertEqual(s["stages"]["a"], {"counted": 3, "refused": 2})
        self.assertEqual(s["usage"]["input"], 3 * 120)
        self.assertEqual(s["usage"]["output"], 3 * 42)

    def test_no_run_json_refuses_and_count_tokens_is_uncounted(self):
        up = self.fake("anthropic")
        r = self.start(claude=up)
        status, body = self.claude(r)
        self.assertEqual(status, 400)
        self.assertIn("no run open", body.decode())
        status, _ = self.claude(r, path="/v1/messages/count_tokens?beta=true")
        self.assertEqual(status, 200)
        self.assertEqual(len(up.records), 1)
        last = self.requests()[-1]
        self.assertFalse(last["counted"])
        self.assertEqual(last["path"], "/v1/messages/count_tokens")

    def test_codex_posts_are_counted_and_reads_are_not(self):
        up = self.fake("openai", rate_headers={"x-codex-primary-used-percent": "30"})
        r = self.start(codex=up)
        self.open_run("c1", 1)
        self.assertEqual(self.codex(r, "/backend-api/wham/accounts/check", "GET")[0], 200)
        self.assertEqual(self.codex(r)[0], 200)
        status, body = self.codex(r, "/backend-api/codex/responses/compact")
        self.assertEqual(status, 400)
        err = json.loads(body)["error"]
        self.assertIn("trial ceiling reached", err["message"])
        self.assertEqual([x["path"] for x in up.records],
                         ["/backend-api/wham/accounts/check", "/backend-api/codex/responses"])


class OneAtATimeTest(RelayCase):
    def test_second_request_reaches_upstream_after_first_ends(self):
        up = self.fake("anthropic", delay=0.15)
        r = self.start(claude=up)
        self.open_run("r", 5)
        results = []
        threads = [threading.Thread(target=lambda: results.append(self.claude(r)[0])) for _ in range(2)]
        for t in threads:
            t.start()
            time.sleep(0.02)
        for t in threads:
            t.join(30)
        self.assertEqual(results, [200, 200])
        a, b = sorted(up.records, key=lambda x: x["t_start"])
        self.assertGreaterEqual(b["t_start"], a["t_end"])

    def test_chunks_arrive_before_the_upstream_finishes(self):
        up = self.fake("anthropic", delay=0.3)
        r = self.start(claude=up)
        self.open_run("r", 5)
        conn, resp = self.claude(r, stream=True)
        first = None
        while True:
            line = resp.readline()
            if not line:
                break
            if first is None and line.startswith(b"data:"):
                first = time.time()
        conn.close()
        self.assertIsNotNone(first)
        self.assertLess(first, up.records[0]["t_end"] - 0.5)


class StopTest(RelayCase):
    def test_refresh_is_refused_writes_stop_and_everything_after_is_refused(self):
        up = self.fake("anthropic")
        r = self.start(claude=up)
        self.open_run("r", 5)
        status, body = self.claude(r, path="/v1/oauth/token",
                                   body={"grant_type": "refresh_token", "refresh_token": "fake-refresh-zz"})
        self.assertEqual(status, 400)
        self.assertEqual(json.loads(body), {"error": "invalid_grant", "error_description": "trial: refresh refused"})
        self.assertIn("refresh", read_stop(self.state))
        status, body = self.claude(r)
        self.assertEqual(status, 400)
        self.assertIn("trial stopped", body.decode())
        self.assertEqual(up.records, [])

    def test_refresh_by_body_and_codex_token_url_are_refused(self):
        up = self.fake("openai")
        r = self.start(codex=up)
        self.open_run("r", 5)
        status, body = self.codex(r, "/oauth/token", body=b"grant_type=refresh_token&refresh_token=fake-refresh-zz",
                                  headers={"content-type": "application/x-www-form-urlencoded"})
        self.assertEqual(status, 400)
        self.assertEqual(json.loads(body)["error"], "invalid_grant")
        self.assertEqual(up.records, [])
        self.assertTrue(relay.refresh_attempt("/backend-api/other", b'{"refresh_token": "x"}'))
        self.assertTrue(relay.refresh_attempt("/x", b"grant_type=refresh_token"))
        self.assertIsNone(relay.refresh_attempt("/v1/messages/count_tokens", b'{"messages": []}'))
        self.assertIsNone(relay.refresh_attempt("/v1/messages", b'{"messages": [{"content": "refresh_token"}]}'))

    def test_codex_usage_at_stop_percent_passes_the_answer_then_stops(self):
        up = self.fake("openai", rate_headers={"x-codex-primary-used-percent": "61",
                                               "x-codex-secondary-used-percent": "12"})
        r = self.start(codex=up)
        self.open_run("r", 5)
        status, body = self.codex(r)
        self.assertEqual(status, 200)
        self.assertIn(b"response.completed", body)
        reason = read_stop(self.state)
        self.assertIn("primary", reason)
        self.assertIn("61", reason)
        self.assertEqual(self.codex(r)[0], 400)
        self.assertEqual(len(up.records), 1)

    def test_claude_utilization_stop_is_off_by_default_and_works_when_set(self):
        up = self.fake("anthropic", rate_headers={"anthropic-ratelimit-unified-5h-utilization": "0.25"})
        r = self.start(claude=up)
        self.open_run("r", 5)
        self.assertEqual(self.claude(r)[0], 200)
        self.assertFalse(os.path.exists(os.path.join(self.state, "STOP")))
        r.stop()
        self.relays.remove(r)
        state = os.path.join(self.dir, "state-u")
        r = self.start(claude=up, state=state, claude_stop_utilization=0.2)
        self.open_run("r", 5, state=state)
        self.assertEqual(self.claude(r)[0], 200)
        self.assertIn("5h", read_stop(state))

    def test_websocket_upgrade_is_refused(self):
        up = self.fake("openai")
        r = self.start(codex=up)
        self.open_run("r", 5)
        status, _ = self.codex(r, method="GET", headers={"upgrade": "websocket", "connection": "Upgrade"})
        self.assertEqual(status, 400)
        self.assertEqual(up.records, [])


class UsageAndLogTest(RelayCase):
    def test_usage_rate_numbers_and_forwarded_headers(self):
        up_a = self.fake("anthropic", rate_headers={"anthropic-ratelimit-unified-7d-utilization": "0.5"})
        up_o = self.fake("openai", rate_headers={
            "x-codex-primary-used-percent": "59", "x-codex-primary-window-minutes": "300",
            "x-codex-primary-reset-at": "1790000000", "x-codex-secondary-reset-at": "soon-UPHEADERVAL-789"})
        r = self.start(claude=up_a, codex=up_o)
        self.open_run("u", 5)
        self.assertEqual(self.claude(r)[0], 200)
        self.assertEqual(self.codex(r)[0], 200)
        self.assertFalse(os.path.exists(os.path.join(self.state, "STOP")))
        seen = up_a.records[0]["headers"]
        self.assertEqual(seen["authorization"], "Bearer " + FAKE_TOKEN)
        self.assertEqual(seen["host"], f"127.0.0.1:{up_a.port}")
        self.assertEqual(seen["accept-encoding"], "identity")
        self.assertEqual(up_a.records[0]["path"], "/v1/messages?beta=QUERYVAL")
        self.assertEqual(int(seen["content-length"]), len(up_a.records[0]["body"]))
        claude_ev, codex_ev = [e for e in self.requests() if e["counted"]]
        self.assertEqual(claude_ev["usage"], {"input": 120, "output": 42, "cache_read": 50, "cache_creation": 7})
        self.assertEqual(claude_ev["ratelimit"], {"anthropic-ratelimit-unified-7d-utilization": 0.5})
        self.assertEqual(codex_ev["usage"], {"input": 900, "cached": 800, "output": 30, "reasoning": 12})
        self.assertEqual(codex_ev["ratelimit"], {"x-codex-primary-used-percent": 59,
                                                 "x-codex-primary-window-minutes": 300,
                                                 "x-codex-primary-reset-at": 1790000000})
        self.assertEqual(claude_ev["n"], {"global": 1, "stage": 1, "run": 1})
        self.assertEqual(codex_ev["n"], {"global": 2, "stage": 2, "run": 2})
        for e in (claude_ev, codex_ev):
            self.assertLessEqual(e["t"], e["t_upstream"])
            self.assertLessEqual(e["t_first_byte"], e["t_end"])
            self.assertGreater(e["bytes_up"], 0)
            self.assertGreater(e["bytes_down"], 0)
        s = relay.summary(self.state)
        self.assertEqual(s["runs"]["u"]["usage"], {"input": 1020, "output": 72, "cache_read": 50,
                                                   "cache_creation": 7, "cached": 800, "reasoning": 12})

    def test_the_log_holds_no_header_value_token_body_or_query(self):
        up_a = self.fake("anthropic")
        up_o = self.fake("openai", rate_headers={"x-codex-secondary-reset-at": "soon-UPHEADERVAL-789"})
        r = self.start(claude=up_a, codex=up_o, proxy=True)
        self.open_run("r", 2)
        self.claude(r)
        self.codex(r)
        self.claude(r)  # refused: run ceiling
        self.codex(r, "/backend-api/wham/settings/user?x=QUERYVAL", "GET")
        self.claude(r, path="/v1/oauth/token", body={"refresh_token": "fake-refresh-zz"})
        conn = http.client.HTTPConnection("127.0.0.1", r.ports["proxy"], timeout=10)
        conn.request("GET", "http://example.invalid/some/path?q=SECRETQ", headers={"x-custom": "HEADERVAL-123"})
        self.assertEqual(conn.getresponse().status, 403)
        conn.close()
        with open(os.path.join(self.state, relay.LOG_NAME)) as f:
            text = f.read()
        for secret in SECRETS:
            self.assertNotIn(secret, text)
        self.assertNotIn("Bearer", text)
        self.assertNotIn("some/path", text)
        self.assertEqual(os.stat(os.path.join(self.state, relay.LOG_NAME)).st_mode & 0o777, 0o600)
        self.assertEqual(os.stat(self.state).st_mode & 0o777, 0o700)


class ProxyTest(RelayCase):
    def test_refuses_connect_and_logs_only_the_host(self):
        r = self.start(proxy=True)
        conn = http.client.HTTPConnection("127.0.0.1", r.ports["proxy"], timeout=10)
        conn.set_tunnel("example.invalid", 443)
        with self.assertRaises(OSError) as caught:
            conn.request("GET", "/")
        self.assertIn("403", str(caught.exception))
        conn.close()
        events = [e for e in self.log_events() if e["ev"] == "proxy"]
        self.assertEqual(events[0]["target"], "example.invalid:443")
        self.assertEqual(events[0]["method"], "CONNECT")
        self.assertEqual(relay.summary(self.state)["proxy"], ["example.invalid:443"])


class CommandLineTest(RelayCase):
    def test_runs_isolated_writes_ports_and_stops_on_sigterm(self):
        up = self.fake("anthropic")
        cfg = {"state": self.state, "claude": {"port": 0, "upstream": up.url}, "proxy": {"port": 0},
               "ceilings": {"global_file": self.global_file, "global_max": 3, "stage": "cli", "stage_max": 3}}
        path = os.path.join(self.dir, "config.json")
        with open(path, "w") as f:
            json.dump(cfg, f)
        proc = subprocess.Popen([sys.executable, "-I", os.path.join(HERE, "relay.py"), path],
                                stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        try:
            line = proc.stdout.readline()
            ports = json.loads(line)
            with open(os.path.join(self.state, "ports.json")) as f:
                self.assertEqual(json.load(f), ports)
            self.open_run("r", 1)

            class Ported:
                pass

            handle = Ported()
            handle.ports = ports
            self.assertEqual(self.claude(handle)[0], 200)
            self.assertEqual(self.claude(handle)[0], 400)
        finally:
            proc.send_signal(signal.SIGTERM)
            out, err = proc.communicate(timeout=15)
        self.assertEqual(proc.returncode, 0)
        self.assertEqual(err, b"")
        self.assertEqual(len(up.records), 1)


if __name__ == "__main__":
    unittest.main()
