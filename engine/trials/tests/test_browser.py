"""Tests for browser.py: offline (path guards, the manifest and the wrapper, CDP's pipe framing against a fake pipe,
the sink proxy, the pairing seed against the store's own schema) and one real run, skipped unless
FERB_TRIALS_CHROME=1, that starts a real headless Chrome on a temporary profile with FERB's extension, a stub daemon
socket in a temporary FERB home and a local page server, and checks the extension, the native host's hello, the
seeded pairing's signed hello, a navigation, the network sink, and that the owner's Chrome processes are untouched.
FERB_TRIALS_NATIVE_HOST names the native host binary (default: the trials-nh build folder)."""

import base64
import hashlib
import hmac
import http.server
import json
import os
import socket
import sqlite3
import subprocess
import tempfile
import threading
import time
import unittest

import browser

HERE = os.path.dirname(os.path.abspath(__file__))
ENGINE = os.path.dirname(os.path.dirname(HERE))
REPO = os.path.dirname(ENGINE)
MIGRATION = os.path.join(ENGINE, "runtime", "store", "migrations", "0003_browsers.sql")
DEFAULT_HOST = os.path.join(ENGINE, "target", "agents", "trials-nh", "debug", "ferb-native-host")


class PathGuards(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()

    def tearDown(self):
        import shutil
        shutil.rmtree(self.tmp, ignore_errors=True)

    def test_a_fresh_folder_in_the_temporary_folder_is_taken(self):
        got = browser.check_root(os.path.join(self.tmp, "chrome"))
        self.assertEqual(got, os.path.realpath(os.path.join(self.tmp, "chrome")))
        os.makedirs(os.path.join(self.tmp, "empty"))
        browser.check_root(os.path.join(self.tmp, "empty"))

    def test_refusals(self):
        library = os.path.join(os.path.expanduser("~"), "Library", "Application Support", "Google", "Chrome")
        busy = os.path.join(self.tmp, "busy")
        os.makedirs(busy)
        open(os.path.join(busy, "x"), "w").close()
        link = os.path.join(self.tmp, "link")
        os.symlink(os.path.join(os.path.expanduser("~"), "Library"), link)
        for root in ["", "relative/chrome", library, os.path.join(os.path.expanduser("~"), "trial"),
                     tempfile.gettempdir(), "/private/tmp", busy, os.path.join(link, "x"), "/etc/x"]:
            with self.subTest(root=root):
                with self.assertRaises(browser.UnsafePath):
                    browser.check_root(root)

    def test_start_refuses_before_making_anything(self):
        with self.assertRaises(ValueError):
            browser.start(os.path.join(self.tmp, "c"), self.tmp, "/bin/sh", REPO + "/extension", headless=False)
        with self.assertRaises(browser.UnsafePath):
            browser.start(os.path.join(os.path.expanduser("~"), "Library", "x"), self.tmp, "/bin/sh",
                          REPO + "/extension")
        self.assertFalse(os.path.exists(os.path.join(self.tmp, "c")))

    def test_layout_is_where_ferb_browser_looks(self):
        p = browser.layout("/r")
        self.assertEqual(p["browser_support"], "/r/support")
        self.assertEqual(p["user_data"], "/r/support/Google/Chrome")   # profiles.rs BROWSERS chrome.data
        self.assertEqual(p["manifest"], "/r/support/Google/Chrome/NativeMessagingHosts/com.ferb.native_host.json")
        for k, v in p.items():
            self.assertTrue(v == "/r" or v.startswith("/r/"), k)


class ManifestAndWrapper(unittest.TestCase):
    def test_manifest(self):
        doc = json.loads(browser.manifest_json("/t/bin/ferb-native-host"))
        self.assertEqual(doc, {"name": "com.ferb.native_host", "description": "FERB native messaging host",
                               "path": "/t/bin/ferb-native-host", "type": "stdio",
                               "allowed_origins": ["chrome-extension://jaclnphefmmgmpofnabffahdkbjjompm/"]})

    def test_the_wrapper_execs_the_host_in_place_with_the_trial_home(self):
        tmp = tempfile.mkdtemp()
        try:
            home = os.path.join(tmp, "a home with 'quotes' and $x")
            host = os.path.join(tmp, "fake host")
            with open(host, "w") as f:
                f.write('#!/bin/sh\necho "$$|$FERB_HOME|$1|$2"\n')
            os.chmod(host, 0o700)
            log = os.path.join(tmp, "host log")
            wrapper = os.path.join(tmp, "wrapper")
            with open(wrapper, "w") as f:
                f.write(browser.wrapper_script(home, host, log))
            os.chmod(wrapper, 0o700)
            out = subprocess.run([wrapper, "chrome-extension://abc/", "--parent-window=0"], capture_output=True,
                                 text=True, env={"PATH": "/usr/bin:/bin"}).stdout.strip()
            pid, got_home, a1, a2 = out.split("|")
            self.assertEqual((got_home, a1, a2), (home, "chrome-extension://abc/", "--parent-window=0"))
            with open(log) as f:
                started = f.read().split()
            self.assertEqual(started[:2], ["started", pid])   # exec: the host has the wrapper's pid
        finally:
            import shutil
            shutil.rmtree(tmp, ignore_errors=True)

    def test_chrome_args(self):
        args = browser.chrome_args("/r/support/Google/Chrome", 4321)
        for a in ["--user-data-dir=/r/support/Google/Chrome", "--headless=new", "--remote-debugging-pipe",
                  "--enable-unsafe-extension-debugging", "--no-first-run", "--no-default-browser-check",
                  "--disable-sync", "--use-mock-keychain", "--proxy-server=http://127.0.0.1:4321",
                  "--host-resolver-rules=MAP * ~NOTFOUND , EXCLUDE 127.0.0.1"]:
            self.assertIn(a, args)
        self.assertFalse(any(a.startswith("--load-extension") for a in args))
        with self.assertRaises(ValueError):
            browser.chrome_args("/r", 1, headless=False)


class FakeChrome(threading.Thread):
    """The other end of the pipe: reads NUL-terminated requests, answers in split writes, with events between."""

    def __init__(self, read_fd, write_fd):
        super().__init__(daemon=True)
        self.r, self.w = read_fd, write_fd
        self.seen = []

    def run(self):
        buf = b""
        while True:
            chunk = os.read(self.r, 7)        # tiny reads: frames arrive in pieces
            if not chunk:
                break
            buf += chunk
            while b"\0" in buf:
                frame, buf = buf.split(b"\0", 1)
                msg = json.loads(frame)
                self.seen.append(msg)
                if msg["method"] == "Fail.me":
                    out = {"id": msg["id"], "error": {"code": -32000, "message": "nope"}}
                else:
                    out = {"id": msg["id"], "result": {"echo": msg["params"], "session": msg.get("sessionId")}}
                event = json.dumps({"method": "Target.targetCreated", "params": {"n": msg["id"]}}).encode()
                data = event + b"\0" + json.dumps(out).encode() + b"\0"
                for i in range(0, len(data), 5):
                    os.write(self.w, data[i:i + 5])
                if msg["method"] == "Close.now":
                    os.close(self.w)
                    return


class PipeFraming(unittest.TestCase):
    def setUp(self):
        to_r, to_w = os.pipe()
        from_r, from_w = os.pipe()
        self.fake = FakeChrome(to_r, from_w)
        self.fake.start()
        self.cdp = browser.CDP(to_w, from_r)

    def tearDown(self):
        self.cdp.close()

    def test_replies_events_and_errors(self):
        self.assertEqual(self.cdp.send("A.b", {"x": "é\0"})["echo"], {"x": "é\0"})
        self.assertEqual(self.cdp.send("A.c", session="s1")["session"], "s1")
        with self.assertRaises(browser.CDPError) as e:
            self.cdp.send("Fail.me", {"secret-ish": "never shown"})
        self.assertEqual(str(e.exception), "Fail.me: nope")
        self.assertNotIn("never shown", str(e.exception))
        ev = self.cdp.wait_event(lambda m: m["params"].get("n") == 2, timeout=2)
        self.assertEqual(ev["method"], "Target.targetCreated")
        self.assertIsNone(self.cdp.wait_event(lambda m: False, timeout=0.2))
        self.assertEqual([m["id"] for m in self.fake.seen], [1, 2, 3])

    def test_many_callers(self):
        out = {}

        def call(i):
            out[i] = self.cdp.send("N.%d" % i, {"i": i})["echo"]["i"]
        threads = [threading.Thread(target=call, args=(i,)) for i in range(20)]
        for t in threads:
            t.start()
        for t in threads:
            t.join(5)
        self.assertEqual(out, {i: i for i in range(20)})

    def test_a_closed_pipe_ends_waits(self):
        self.cdp.send("Close.now")
        with self.assertRaises(browser.CDPError):
            self.cdp.send("After.close", timeout=2)


class Sink(unittest.TestCase):
    def test_targets(self):
        self.assertEqual(browser.SinkProxy.target("CONNECT www.example.com:443 HTTP/1.1"), "www.example.com:443")
        self.assertEqual(browser.SinkProxy.target("GET http://a.example/x?y HTTP/1.1"), "a.example")
        self.assertEqual(browser.SinkProxy.target("GET /x HTTP/1.1"), "")
        self.assertEqual(browser.SinkProxy.target(""), "")

    def test_the_sink_records_and_refuses(self):
        sink = browser.SinkProxy()
        try:
            c = socket.create_connection(("127.0.0.1", sink.port), timeout=2)
            c.sendall(b"CONNECT far.example:443 HTTP/1.1\r\nHost: far.example:443\r\n\r\n")
            self.assertTrue(c.recv(100).startswith(b"HTTP/1.1 403"))
            c.close()
            end = time.monotonic() + 2
            while not sink.attempts and time.monotonic() < end:
                time.sleep(0.05)
            self.assertEqual(sink.attempts, ["far.example:443"])
        finally:
            sink.close()


class PairingSeed(unittest.TestCase):
    def test_the_row_is_what_the_store_holds(self):
        seed = browser.pairing_seed(random=lambda n: bytes(range(n)))
        self.assertNotIn(bytes(range(32)).hex(), repr(seed))
        self.assertNotIn(seed.key_b64(), repr(seed))
        db = sqlite3.connect(":memory:")
        with open(MIGRATION) as f:
            db.executescript(f.read())
        db.execute("INSERT INTO ext_installs (install_id, browser, folder, identity, key, paired_at) "
                   "VALUES ('old', 'chrome', 'Default', 'owner', x'00', 't')")
        for q, args in seed.control_request()["statements"]:
            self.assertNotIn(bytes(range(32)).hex(), q)          # the key is never in the statement's text
            db.execute(q, args)
        rows = db.execute("SELECT install_id, browser, folder, identity, key, last_seq FROM ext_installs").fetchall()
        self.assertEqual(rows, [(seed.install_id, "chrome", "Default", "owner", bytes(range(32)), 0)])
        self.assertEqual(base64.b64decode(seed.key_b64()), bytes(range(32)))
        with self.assertRaises(ValueError):
            browser.pairing_seed(identity="guest")

    def test_trial_config(self):
        self.assertEqual(browser.trial_config(), '[browsing]\nowner_profile = "chrome/Default"\n')


# ---------- the real run ----------


class StubDaemon(threading.Thread):
    """A stand-in for ferbd's socket: answers the native host's hello as ferb-rpc does (`{"result": {"role":
    "native_host"}}`), then answers the extension's hello `pairing_required`. Records only shapes: methods, keys,
    roles, origins, types, whether a message is signed and whether its MAC checks with `key`; never a value."""

    def __init__(self, path):
        super().__init__(daemon=True)
        self.path = path
        self.key = None
        self.log = []
        self.cv = threading.Condition()
        self.sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.sock.bind(path)
        self.sock.listen(8)

    def note(self, entry):
        with self.cv:
            self.log.append(entry)
            self.cv.notify_all()

    def wait(self, test, timeout):
        end = time.monotonic() + timeout
        with self.cv:
            while True:
                for e in self.log:
                    if test(e):
                        return e
                left = end - time.monotonic()
                if left <= 0:
                    return None
                self.cv.wait(left)

    def run(self):
        while True:
            try:
                conn, _ = self.sock.accept()
            except OSError:
                return
            threading.Thread(target=self.serve, args=(conn,), daemon=True).start()

    def serve(self, conn):
        try:
            self._serve(conn)
        finally:
            conn.close()

    def _serve(self, conn):
        f = conn.makefile("rwb")
        first = True
        for line in f:
            try:
                msg = json.loads(line)
            except ValueError:
                self.note({"kind": "not_json"})
                continue
            if first:
                first = False
                params = msg.get("params", {})
                self.note({"kind": "host_hello", "method": msg.get("method"), "keys": sorted(params),
                           "role": params.get("role"), "origin": params.get("origin")})
                f.write(json.dumps({"jsonrpc": "2.0", "id": msg.get("id"),
                                    "result": {"role": "native_host"}}).encode() + b"\n")
                f.flush()
                continue
            body = {}
            try:
                body = json.loads(msg.get("body_json", "{}"))
            except ValueError:
                pass
            entry = {"kind": "extension", "type": msg.get("type"), "keys": sorted(msg),
                     "body_keys": sorted(body), "signed": "mac" in msg, "install_id": msg.get("install_id")}
            if "mac" in msg and self.key is not None:
                text = "%s|%s|%s|%s" % (msg["install_id"], msg["seq"], msg["type"], msg["body_json"])
                want = base64.b64encode(hmac.new(self.key, text.encode(), hashlib.sha256).digest()).decode()
                entry["mac_ok"] = hmac.compare_digest(want, msg["mac"])
            self.note(entry)
            if msg.get("type") == "hello":
                f.write(b'{"type": "pairing_required"}\n')
                f.flush()

    def close(self):
        self.sock.close()


def chrome_pids():
    out = subprocess.run(["pgrep", "-f", "Google Chrome"], capture_output=True, text=True).stdout.split()
    return set(int(p) for p in out)


@unittest.skipUnless(os.environ.get("FERB_TRIALS_CHROME") == "1", "set FERB_TRIALS_CHROME=1 for the real Chrome run")
class RealChrome(unittest.TestCase):
    def test_a_separate_chrome_loads_ferb_and_reaches_the_socket(self):
        host = os.environ.get("FERB_TRIALS_NATIVE_HOST", DEFAULT_HOST)
        self.assertTrue(os.access(host, os.X_OK), "build ferb-native-host first")
        before = chrome_pids()
        base = tempfile.mkdtemp(prefix="trial-")
        home = os.path.join(base, "home")
        os.makedirs(os.path.join(home, "run"))
        stub = StubDaemon(os.path.join(home, "run", "ferb.sock"))
        stub.start()
        site = os.path.join(base, "site")
        os.makedirs(site)
        with open(os.path.join(site, "index.html"), "w") as f:
            f.write("<!doctype html><title>Trial page</title><p>hello</p>")

        class Quiet(http.server.SimpleHTTPRequestHandler):
            def __init__(self, *a, **k):
                super().__init__(*a, directory=site, **k)

            def log_message(self, *a):
                pass
        server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Quiet)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        b = browser.start(os.path.join(base, "chrome"), home, host, os.path.join(REPO, "extension"))
        try:
            self.assertNotIn(b.pid, before)
            print("\nchrome:", b.chrome_version, "extension:", b.extension_id, "pid:", b.pid)
            self.assertEqual(b.extension_id, browser.FERB_EXTENSION_ID)
            self.assertIsNotNone(b.service_worker(timeout=15))
            hello = stub.wait(lambda e: e["kind"] == "host_hello", 20)
            self.assertIsNotNone(hello, "the native host never reached the stub socket")
            print("host hello:", hello)
            self.assertEqual((hello["method"], hello["role"], hello["origin"]),
                             ("auth.hello", "native_host", "chrome-extension://%s/" % b.extension_id))
            starts = b.host_starts()
            self.assertTrue(starts and all(parent == b.pid for _, parent in starts), starts)
            ext = stub.wait(lambda e: e["kind"] == "extension" and e["type"] == "hello", 20)
            self.assertIsNotNone(ext, "the extension's hello never came")
            print("extension hello:", {k: v for k, v in ext.items() if k != "install_id"})
            self.assertFalse(ext["signed"])

            seed = browser.pairing_seed()
            stub.key = base64.b64decode(seed.key_b64())
            b.pair(seed)
            signed = stub.wait(lambda e: e["kind"] == "extension" and e["type"] == "hello" and e["signed"]
                               and e["install_id"] == seed.install_id, 30)
            self.assertIsNotNone(signed, "no signed hello after the seeded pairing")
            self.assertTrue(signed.get("mac_ok"), "the signed hello's MAC doesn't check with the seed's key")

            page = b.navigate("http://127.0.0.1:%d/index.html" % server.server_address[1])
            self.assertEqual(page["title"], "Trial page")
            types = sorted(set(t["type"] for t in b.targets()))
            print("target types:", types)
            print("non-local requests refused by the sink:", sorted(set(b.sink.attempts)))
            self.assertFalse(any(a.startswith("127.0.0.1") for a in b.sink.attempts))
        finally:
            b.stop()
            server.shutdown()
            server.server_close()
            stub.close()
            import shutil
            shutil.rmtree(base, ignore_errors=True)
        self.assertFalse(os.path.exists(b.root))
        with self.assertRaises(ProcessLookupError):
            os.killpg(b.pid, 0)
        self.assertTrue(before <= chrome_pids(), "an owner Chrome process went away")


if __name__ == "__main__":
    unittest.main()
