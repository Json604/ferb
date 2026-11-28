"""A separate, throwaway Google Chrome with FERB's real unpacked extension, for the trials.

What it does. `start(root, ferb_home, native_host, extension_dir)` makes a fresh Chrome user-data-dir inside `root`,
at the place ferb-browser looks for Chrome under a daemon's `browser_support` folder (`<support>/Google/Chrome`,
ferb-browser profiles.rs BROWSERS and `data_dir`), writes FERB's native-messaging manifest into that user-data-dir
(Chromium on macOS reads user-level hosts from `<user-data-dir>/NativeMessagingHosts` when `--user-data-dir` is given;
verified by the live test), pointing at a 0700 wrapper that sets `FERB_HOME` to the trial home and `exec`s the
native host (so the host's parent stays Chrome, as the daemon requires, HAND-223), starts Chrome by its binary with
`--remote-debugging-pipe`, and loads the extension through CDP `Extensions.loadUnpacked` (branded Chrome ignores
`--load-extension`). The returned `Browser` gives `targets()`, `navigate(url)`, `evaluate(...)`, `pair(...)` (puts a
seeded pairing into the extension's own storage and restarts its link) and `stop()`. `pairing_seed()` makes the matching
`ext_installs` row for the trial daemon (stand-ins control `sql`) so the browser tools reach this profile with no
owner question. Python standard library only.

How each safety rule is enforced:
- Never the owner's profiles or browser folders: `check_root` refuses a root that is not strictly inside the
  system temporary folder or /private/tmp (where the session scratchpad lives), that is under ~/Library, or that
  already holds anything; every path the module writes is under that root. Chrome always gets its own
  `--user-data-dir`, so it never opens the owner's profile, and Chrome derives its cache folder from it.
- A separate Chrome instance: the binary is started directly (never `open`, never AppleScript) with its own
  user-data-dir; Chrome's process singleton is per user-data-dir, so the owner's running Chrome is not reused,
  messaged or touched.
- Never the owner's focus (rule 10): only headless (`--headless=new`) is supported; `headless=False` is refused.
  A headful run would need a background launch (`open -g -n`, which loses the debugging pipe) and an off-screen
  window; it is not built.
- No Keychain: `--use-mock-keychain` and `--password-store=basic` keep Chrome off the login Keychain.
- Only local network: every proxied request goes to a local sink (`SinkProxy`) that records the host it asked for
  and answers 403; DNS is mapped to nothing except 127.0.0.1 (`--host-resolver-rules`); loopback bypasses the
  proxy (Chromium's implicit rule), so local pages load. Background networking, sync, component updates and
  similar services are switched off by flags.
- Close only what it started: `stop()` asks Chrome to close over CDP, then signals only the process group it
  created (`setpgroup=0` at spawn, so the group id is the Chrome pid it holds) and the native-host pids its own
  wrapper logged (checked against the host path first); then it removes the root it created. Nothing is looked up
  or killed by name.
- No secrets in output: the pairing key is invented by `pairing_seed` (os.urandom), travels only to the extension
  (as a CDP call argument, never inside an expression) and to the daemon's control socket (as a SQL parameter, never
  inside the statement text), and no repr, log line or error message contains it.
"""

import base64
import errno
import json
import os
import select
import shlex
import shutil
import signal
import socket
import tempfile
import threading
import time
import uuid

CHROME_BINARY = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
# extension/protocol.js:42 (FERB_HOST); ferb-device install.rs:35-36
NATIVE_HOST_NAME = "com.ferb.native_host"
NATIVE_HOST_MANIFEST = NATIVE_HOST_NAME + ".json"
# ferb-browser protocol.rs:20: the id the `key` in extension/manifest.json gives; always accepted
# (autoinstall.rs:93, `accepted_extension_ids`)
FERB_EXTENSION_ID = "jaclnphefmmgmpofnabffahdkbjjompm"
# ferb-browser profiles.rs BROWSERS: chrome's user-data folder under the support folder
CHROME_DATA = os.path.join("Google", "Chrome")
PROFILE_FOLDER = "Default"


class UnsafePath(ValueError):
    """A path this module refuses to use."""


class CDPError(RuntimeError):
    """A DevTools call that failed (the method and Chrome's message; never the call's arguments)."""


# ---------- paths ----------


def allowed_roots():
    """The folders a trial root may sit in: the system temporary folder and /private/tmp (the scratchpad)."""
    roots = [os.path.realpath(tempfile.gettempdir()), os.path.realpath("/private/tmp")]
    out = []
    for r in roots:
        if r not in out:
            out.append(r)
    return out


def _inside(path, folder):
    return path != folder and path.startswith(folder.rstrip(os.sep) + os.sep)


def check_root(root):
    """The real path of `root`, or UnsafePath: strictly inside an allowed folder, never under ~/Library, and
    absent or empty (a fresh folder this module may later remove whole)."""
    if not root or not os.path.isabs(root):
        raise UnsafePath("the trial root must be an absolute path")
    real = os.path.realpath(root)
    library = os.path.realpath(os.path.join(os.path.expanduser("~"), "Library"))
    if real == library or _inside(real, library):
        raise UnsafePath("the trial root is under ~/Library")
    if not any(_inside(real, r) for r in allowed_roots()):
        raise UnsafePath("the trial root is not inside a temporary folder")
    if os.path.lexists(real) and (not os.path.isdir(real) or os.listdir(real)):
        raise UnsafePath("the trial root already holds something")
    return real


def layout(root):
    """Every path a trial browser uses, all under `root`."""
    support = os.path.join(root, "support")
    user_data = os.path.join(support, CHROME_DATA)
    hosts = os.path.join(user_data, "NativeMessagingHosts")
    return {
        "root": root,
        "browser_support": support,
        "user_data": user_data,
        "hosts_dir": hosts,
        "manifest": os.path.join(hosts, NATIVE_HOST_MANIFEST),
        "wrapper": os.path.join(root, "bin", "ferb-native-host"),
        "host_log": os.path.join(root, "native-host.log"),
        "chrome_log": os.path.join(root, "chrome.log"),
        "extension": os.path.join(root, "extension"),
    }


def wrapper_script(ferb_home, native_host, host_log):
    """The launcher Chrome starts: one line in `host_log` (its pid and parent pid), then the native host `exec`ed
    in its place with FERB_HOME set to the trial home (ferb-device install.rs:595-598 writes the same shape)."""
    return (
        "#!/bin/sh\n"
        'echo "started $$ parent $PPID" >> %s\n'
        "FERB_HOME=%s exec %s \"$@\"\n"
    ) % (shlex.quote(host_log), shlex.quote(ferb_home), shlex.quote(native_host))


def manifest_json(wrapper, extension_ids=(FERB_EXTENSION_ID,)):
    """FERB's native-messaging manifest (ferb-device install.rs:601-614): name, path, stdio, allowed origins."""
    doc = {
        "name": NATIVE_HOST_NAME,
        "description": "FERB native messaging host",
        "path": wrapper,
        "type": "stdio",
        "allowed_origins": ["chrome-extension://%s/" % i for i in extension_ids],
    }
    return json.dumps(doc, indent=2) + "\n"


def chrome_args(user_data, proxy_port, headless=True):
    """Chrome's command line: its own profile folder, the debugging pipe, quiet services, local network only."""
    if not headless:
        raise ValueError("only a headless trial browser is supported: a window would take the owner's focus")
    return [
        "--user-data-dir=" + user_data,
        "--headless=new",
        "--remote-debugging-pipe",
        "--enable-unsafe-extension-debugging",
        "--no-first-run",
        "--no-default-browser-check",
        "--disable-sync",
        "--disable-background-networking",
        "--disable-component-update",
        "--disable-client-side-phishing-detection",
        "--disable-default-apps",
        "--disable-component-extensions-with-background-pages",
        "--disable-domain-reliability",
        "--disable-breakpad",
        "--metrics-recording-only",
        "--no-service-autorun",
        "--use-mock-keychain",
        "--password-store=basic",
        "--disable-features=OptimizationHints,MediaRouter,Translate,AutofillServerCommunication,"
        "CertificateTransparencyComponentUpdater",
        "--proxy-server=http://127.0.0.1:%d" % proxy_port,
        "--host-resolver-rules=MAP * ~NOTFOUND , EXCLUDE 127.0.0.1",
        "about:blank",
    ]


# ---------- CDP over the debugging pipe ----------


class CDP:
    """Chrome DevTools Protocol over `--remote-debugging-pipe`: Chrome reads fd 3 and writes fd 4, one JSON
    message per NUL-terminated frame. `send` waits for the reply with the same id; events are kept in order."""

    def __init__(self, write_fd, read_fd):
        self._w = write_fd
        self._r = read_fd
        self._next = 0
        self._lock = threading.Lock()
        self._cv = threading.Condition()
        self._replies = {}
        self.events = []
        self.closed = False
        self._reader = threading.Thread(target=self._read_loop, name="cdp-reader", daemon=True)
        self._reader.start()

    def _read_loop(self):
        buf = b""
        while True:
            try:
                chunk = os.read(self._r, 65536)
            except OSError:
                chunk = b""
            if not chunk:
                break
            buf += chunk
            while b"\0" in buf:
                frame, buf = buf.split(b"\0", 1)
                self._deliver(frame)
        with self._cv:
            self.closed = True
            self._cv.notify_all()

    def _deliver(self, frame):
        try:
            msg = json.loads(frame.decode("utf-8"))
        except ValueError:
            return
        if not isinstance(msg, dict):
            return
        with self._cv:
            if "id" in msg:
                self._replies[msg["id"]] = msg
            else:
                self.events.append(msg)
            self._cv.notify_all()

    def send(self, method, params=None, session=None, timeout=30.0):
        with self._lock:
            self._next += 1
            mid = self._next
        msg = {"id": mid, "method": method, "params": params or {}}
        if session:
            msg["sessionId"] = session
        data = json.dumps(msg).encode("utf-8") + b"\0"
        with self._lock:
            while data:
                try:
                    n = os.write(self._w, data)
                except OSError as e:
                    raise CDPError("%s: the debugging pipe closed (%s)" % (method, e.strerror))
                data = data[n:]
        end = time.monotonic() + timeout
        with self._cv:
            while mid not in self._replies:
                left = end - time.monotonic()
                if self.closed:
                    raise CDPError("%s: Chrome closed the debugging pipe" % method)
                if left <= 0:
                    raise CDPError("%s: no answer in %.0f s" % (method, timeout))
                self._cv.wait(left)
            reply = self._replies.pop(mid)
        if "error" in reply:
            err = reply["error"] if isinstance(reply["error"], dict) else {}
            raise CDPError("%s: %s" % (method, err.get("message", "failed")))
        return reply.get("result", {})

    def wait_event(self, test, timeout=10.0):
        """The first kept event `test` accepts, waiting up to `timeout`; None if none came."""
        end = time.monotonic() + timeout
        seen = 0
        with self._cv:
            while True:
                for ev in self.events[seen:]:
                    if test(ev):
                        return ev
                seen = len(self.events)
                left = end - time.monotonic()
                if left <= 0 or self.closed:
                    return None
                self._cv.wait(left)

    def close(self):
        for fd in (self._w, self._r):
            try:
                os.close(fd)
            except OSError:
                pass
        self._reader.join(2)


# ---------- the network sink ----------


class SinkProxy:
    """A local HTTP proxy that forwards nothing: each request's target host is recorded (`attempts`) and answered
    403. Chrome sends every non-loopback request here, so `attempts` lists what Chrome tried to reach."""

    def __init__(self):
        self._sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        self._sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        self._sock.bind(("127.0.0.1", 0))
        self._sock.listen(16)
        self.port = self._sock.getsockname()[1]
        self.attempts = []
        self._stop = False
        self._thread = threading.Thread(target=self._serve, name="sink-proxy", daemon=True)
        self._thread.start()

    @staticmethod
    def target(line):
        """The host:port (CONNECT) or host (absolute URL) a request line names, else ''."""
        parts = line.split()
        if len(parts) < 2:
            return ""
        if parts[0].upper() == "CONNECT":
            return parts[1]
        url = parts[1]
        if "://" in url:
            return url.split("://", 1)[1].split("/", 1)[0]
        return ""

    def _serve(self):
        while not self._stop:
            r, _, _ = select.select([self._sock], [], [], 0.2)
            if not r:
                continue
            try:
                conn, _ = self._sock.accept()
            except OSError:
                break
            try:
                conn.settimeout(2)
                head = conn.recv(4096).decode("latin-1")
                self.attempts.append(self.target(head.split("\r\n", 1)[0]))
                conn.sendall(b"HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
            except OSError:
                pass
            finally:
                conn.close()

    def close(self):
        self._stop = True
        self._thread.join(2)
        self._sock.close()


# ---------- the pairing seed ----------


class Seed:
    """A pairing for the trial daemon and the extension: the install id and an invented 32-byte key. The key is
    never in repr, and only `sql()` (as a parameter) and `Browser.pair` (as a call argument) carry it."""

    def __init__(self, install_id, key, browser="chrome", folder=PROFILE_FOLDER, identity="owner",
                 paired_at="2026-01-01T09:00:00+00:00"):
        self.install_id = install_id
        self._key = key
        self.browser = browser
        self.folder = folder
        self.identity = identity
        self.paired_at = paired_at

    def __repr__(self):
        return "Seed(install_id=%r, browser=%r, folder=%r, identity=%r)" % (
            self.install_id, self.browser, self.folder, self.identity)

    def key_b64(self):
        return base64.b64encode(self._key).decode("ascii")

    def sql(self):
        """The stand-ins control `sql` statements (ferbd standins.rs:843-858) for the store's `ext_installs`
        (engine/runtime/store/migrations/0003_browsers.sql), as `pairing.rs`'s `pair` writes it: this profile's
        or this install's rows replaced, `last_seq` 0. The key is a hex parameter, never in the statement."""
        return [
            ["DELETE FROM ext_installs WHERE (browser = ? AND folder = ?) OR install_id = ?",
             [self.browser, self.folder, self.install_id]],
            ["INSERT INTO ext_installs (install_id, browser, folder, identity, key, last_seq, paired_at) "
             "VALUES (?, ?, ?, ?, unhex(?), 0, ?)",
             [self.install_id, self.browser, self.folder, self.identity, self._key.hex(), self.paired_at]],
        ]

    def control_request(self):
        """The whole control-socket request (`{"do": "sql", "statements": ...}`)."""
        return {"do": "sql", "statements": self.sql()}


def pairing_seed(browser="chrome", folder=PROFILE_FOLDER, identity="owner", random=os.urandom):
    if identity not in ("owner", "ferb"):
        raise ValueError("identity is owner or ferb")
    return Seed(str(uuid.uuid4()), random(32), browser, folder, identity)


def trial_config(browser="chrome", folder=PROFILE_FOLDER):
    """config.toml lines that make the seeded profile the owner's pick for browsing (`browsing.owner_profile`,
    APP-1): the resolver then chooses it with no name and no question (ferbd compose/tools/browser.rs:402-414,
    ferb-browser profiles.rs `Resolver::choose`; ferb-daemon areas_b/browsers/mod.rs `browsing`)."""
    return '[browsing]\nowner_profile = "%s/%s"\n' % (browser, folder)


# ---------- the browser ----------


def _spawn(argv, read_fd, write_fd, log_path):
    """Chrome in a new process group, its fd 3 our write pipe's read end and fd 4 our read pipe's write end."""
    lo = min(read_fd, write_fd)
    if lo <= 4:
        raise ValueError("pipe ends must be above fd 4")
    log = os.open(log_path, os.O_WRONLY | os.O_CREAT | os.O_APPEND, 0o600)
    try:
        actions = [
            (os.POSIX_SPAWN_OPEN, 0, "/dev/null", os.O_RDONLY, 0),
            (os.POSIX_SPAWN_DUP2, log, 1),
            (os.POSIX_SPAWN_DUP2, log, 2),
            (os.POSIX_SPAWN_DUP2, read_fd, 3),
            (os.POSIX_SPAWN_DUP2, write_fd, 4),
        ]
        env = {k: v for k, v in os.environ.items() if not k.startswith("FERB")}
        return os.posix_spawn(argv[0], argv, env, file_actions=actions, setpgroup=0)
    finally:
        os.close(log)


def _high(fd):
    """`fd` moved to a number above 9 (so the spawn's dup2 to 3 and 4 never overwrites a source)."""
    import fcntl
    new = fcntl.fcntl(fd, fcntl.F_DUPFD_CLOEXEC, 10)
    os.close(fd)
    return new


class Browser:
    def __init__(self, paths, pid, cdp, sink, native_host):
        self.paths = paths
        self.root = paths["root"]
        self.browser_support = paths["browser_support"]
        self.user_data = paths["user_data"]
        self.pid = pid
        self.cdp = cdp
        self.sink = sink
        self.native_host = native_host
        self.extension_id = ""
        self.chrome_version = ""
        self.stopped = False

    # --- reads ---

    def targets(self):
        return self.cdp.send("Target.getTargets").get("targetInfos", [])

    def service_worker(self, extension_id=None, timeout=10.0):
        """The extension's service worker target, waited for up to `timeout`; None if it never appears."""
        prefix = "chrome-extension://%s/" % (extension_id or self.extension_id)
        end = time.monotonic() + timeout
        while True:
            for t in self.targets():
                if t.get("type") == "service_worker" and t.get("url", "").startswith(prefix):
                    return t
            if time.monotonic() >= end:
                return None
            time.sleep(0.2)

    def attach(self, target_id):
        return self.cdp.send("Target.attachToTarget", {"targetId": target_id, "flatten": True})["sessionId"]

    def evaluate(self, target_id, expression, timeout=15.0):
        """`expression`'s value in that target (awaited, by value)."""
        session = self.attach(target_id)
        try:
            r = self.cdp.send("Runtime.evaluate", {"expression": expression, "awaitPromise": True,
                                                   "returnByValue": True}, session=session, timeout=timeout)
        finally:
            self._detach(session)
        if "exceptionDetails" in r:
            raise CDPError("Runtime.evaluate: the expression threw")
        return r.get("result", {}).get("value")

    def _detach(self, session):
        try:
            self.cdp.send("Target.detachFromTarget", {"sessionId": session}, timeout=5)
        except CDPError:
            pass

    def navigate(self, url, timeout=15.0):
        """Opens `url` in a new tab and waits for it to load: {target_id, url, title}."""
        target = self.cdp.send("Target.createTarget", {"url": "about:blank"})["targetId"]
        session = self.attach(target)
        try:
            self.cdp.send("Page.enable", session=session)
            self.cdp.send("Page.navigate", {"url": url}, session=session)
            end = time.monotonic() + timeout
            while True:
                r = self.cdp.send("Runtime.evaluate", {"expression": "[document.readyState, location.href, "
                                                       "document.title]", "returnByValue": True},
                                  session=session)
                state, href, title = r.get("result", {}).get("value") or ["", "", ""]
                if state == "complete" and href != "about:blank":
                    return {"target_id": target, "url": href, "title": title}
                if time.monotonic() >= end:
                    raise CDPError("navigate: the page didn't load in %.0f s" % timeout)
                time.sleep(0.1)
        finally:
            self._detach(session)

    def host_starts(self):
        """The native hosts this Chrome started, as the wrapper logged them: [(pid, parent pid)]."""
        try:
            with open(self.paths["host_log"]) as f:
                lines = f.read().split("\n")
        except OSError:
            return []
        out = []
        for line in lines:
            parts = line.split()
            if len(parts) == 4 and parts[0] == "started" and parts[2] == "parent":
                out.append((int(parts[1]), int(parts[3])))
        return out

    # --- the pairing ---

    def pair(self, seed, timeout=15.0):
        """Puts `seed`'s install id and key into the extension's own storage (`ferb`, as background.js
        `install()` keeps it, inside its state lock `serially`) and ends its native link the way the extension ends
        one itself (`linkEnded`, HAND-566), so it reconnects after its backoff and says a hello signed with that key.
        (`chrome.runtime.reload()` leaves a CDP-loaded extension disabled in Chrome 158, so it isn't used.) The key
        is a call argument, never part of an expression."""
        sw = self.service_worker(timeout=timeout)
        if sw is None:
            raise CDPError("pair: the extension's service worker isn't running")
        session = self.attach(sw["targetId"])
        try:
            glob = self.cdp.send("Runtime.evaluate", {"expression": "globalThis"}, session=session)
            obj = glob["result"]["objectId"]
            fn = ("async function (installId, key) {"
                  " await serially(async () => {"
                  "   await chrome.storage.local.set({ferb: {installId: installId, key: key, seq: 0}}); });"
                  " const opened = port;"
                  " if (opened) { opened.disconnect(); linkEnded(opened, 'the trial seeded a pairing'); }"
                  " setTimeout(() => ensurePort(true), retryMs + 100);"
                  " return 'ok'; }")
            r = self.cdp.send("Runtime.callFunctionOn", {
                "objectId": obj, "functionDeclaration": fn, "awaitPromise": True, "returnByValue": True,
                "arguments": [{"value": seed.install_id}, {"value": seed.key_b64()}]}, session=session)
        finally:
            self._detach(session)
        if r.get("result", {}).get("value") != "ok":
            raise CDPError("pair: the extension's storage wasn't set")

    # --- the end ---

    def _group_alive(self):
        try:
            os.killpg(self.pid, 0)
            return True
        except ProcessLookupError:
            return False
        except PermissionError:
            return True

    def _reap(self, timeout):
        end = time.monotonic() + timeout
        while time.monotonic() < end:
            try:
                pid, _ = os.waitpid(self.pid, os.WNOHANG)
            except ChildProcessError:
                pid = self.pid
            if pid == self.pid and not self._group_alive():
                return True
            time.sleep(0.1)
        return False

    def _our_hosts_alive(self):
        alive = []
        for pid, _parent in self.host_starts():
            try:
                os.kill(pid, 0)
            except (ProcessLookupError, PermissionError):
                continue
            cmd = os.popen("ps -o command= -p %d" % pid).read()
            if self.native_host in cmd:
                alive.append(pid)
        return alive

    def stop(self, remove=True):
        """Closes this Chrome (CDP Browser.close, then its own process group), the native hosts it started, and
        removes the trial root."""
        if self.stopped:
            return
        self.stopped = True
        try:
            self.cdp.send("Browser.close", timeout=5)
        except CDPError:
            pass
        if not self._reap(10):
            for sig in (signal.SIGTERM, signal.SIGKILL):
                try:
                    os.killpg(self.pid, sig)
                except ProcessLookupError:
                    break
                if self._reap(5):
                    break
        self.cdp.close()
        self.sink.close()
        end = time.monotonic() + 5
        while self._our_hosts_alive() and time.monotonic() < end:
            time.sleep(0.1)
        for pid in self._our_hosts_alive():
            try:
                os.kill(pid, signal.SIGTERM)
            except ProcessLookupError:
                pass
        if remove:
            real = os.path.realpath(self.root)
            if any(_inside(real, r) for r in allowed_roots()):
                shutil.rmtree(real, ignore_errors=True)


def start(root, ferb_home, native_host, extension_dir, headless=True, chrome=CHROME_BINARY, timeout=30.0):
    """A fresh Chrome on a temporary profile with FERB's extension loaded. `browser.browser_support` is the
    folder to give the trial daemon (`FERBD_STAND_INS`' `browser_support`); the profile is chrome/Default."""
    if not headless:
        raise ValueError("only a headless trial browser is supported: a window would take the owner's focus")
    real = check_root(root)
    for p, what in ((native_host, "native host"), (chrome, "Chrome binary")):
        if not (os.path.isfile(p) and os.access(p, os.X_OK)):
            raise ValueError("the %s isn't an executable file" % what)
    if not os.path.isfile(os.path.join(extension_dir, "manifest.json")):
        raise ValueError("the extension folder has no manifest.json")
    paths = layout(real)
    os.makedirs(real, mode=0o700, exist_ok=True)
    os.makedirs(paths["hosts_dir"], mode=0o700)
    os.makedirs(os.path.dirname(paths["wrapper"]), mode=0o700)
    shutil.copytree(extension_dir, paths["extension"])
    native_host = os.path.realpath(native_host)
    with open(paths["wrapper"], "w") as f:
        f.write(wrapper_script(ferb_home, native_host, paths["host_log"]))
    os.chmod(paths["wrapper"], 0o700)
    with open(paths["manifest"], "w") as f:
        f.write(manifest_json(paths["wrapper"]))
    os.chmod(paths["manifest"], 0o644)

    sink = SinkProxy()
    to_chrome_r, to_chrome_w = os.pipe()
    from_chrome_r, from_chrome_w = os.pipe()
    to_chrome_r, from_chrome_w = _high(to_chrome_r), _high(from_chrome_w)
    argv = [chrome] + chrome_args(paths["user_data"], sink.port, headless)
    try:
        pid = _spawn(argv, to_chrome_r, from_chrome_w, paths["chrome_log"])
    except OSError:
        sink.close()
        for fd in (to_chrome_r, to_chrome_w, from_chrome_r, from_chrome_w):
            os.close(fd)
        shutil.rmtree(real, ignore_errors=True)
        raise
    os.close(to_chrome_r)
    os.close(from_chrome_w)
    cdp = CDP(to_chrome_w, from_chrome_r)
    browser = Browser(paths, pid, cdp, sink, native_host)
    try:
        browser.chrome_version = cdp.send("Browser.getVersion", timeout=timeout).get("product", "")
        loaded = cdp.send("Extensions.loadUnpacked", {"path": paths["extension"]}, timeout=timeout)
        browser.extension_id = loaded.get("id", "")
    except Exception:
        browser.stop()
        raise
    return browser
