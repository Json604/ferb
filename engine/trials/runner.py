"""The A/B runner: one stage of the real-model trials, every case under every arm, one run at a time.

Run: `python3 -I engine/trials/runner.py <plan.json>`. The plan (JSON):

    {
      "stage": "s1-tool-core",                 # names the results folder and the relay's stage ceiling
      "root": "/abs/folder",                    # temporary: every run's homes, the relay's state, the results
      "ferbd": "/abs/ferbd",                    # the test build (feature stand-ins: honors FERBD_STAND_INS)
      "ferb": "/abs/ferb",                      # its toolbox program (`ferb trace TASK --json`), optional
      "native_host": "/abs/ferb-native-host",   # browser cases
      "runtime": "claude" | "codex",            # every role's runtime for this stage (worker, checker, front door)
      "model": "opus",                          # that runtime's model (config.toml [models])
      "arms": [{"name": "off", "switches": {...}}, {"name": "on", "switches": {...}}],
      "cases": ["tc_write_new", ...], "repeats": 1,
      "ceilings": {"global_file": "/abs/counter.json", "global_max": 400, "stage_max": 120, "run_max": 30},
      "mode": "real" | "fake-upstream" | "scripted",
      "fake_upstream": "http://127.0.0.1:P",     # mode fake-upstream: what the relay forwards to instead of a provider
      "owner_db": "~/.ferb/ferb.db",             # the gate's read-only look at FERB.app's tasks
      "codex_auth": "~/.ferb/codex-home/auth.json", "ferb_home": "~/.ferb", "session_hours": 4
    }

What one run does (`run_one`): the gate (FERB.app has no task running: `owner_busy`, a read-only query of its tasks
table; a run never starts while one is), a fresh FERB home and HOME in `root`, the case's fixture, its scripted
front-door hand-off (`front.json`: the same `chat.dispatch_task` for every arm; worker and checker are the real
runtime's), the stand-ins config with the arm's switches, the programs (FERB.app's pinned Codex and Claude Code),
the local upstreams (the relay; nothing else is reachable: ferbd refuses an upstream off the loopback, and every
other connection goes to the relay's refuse-all proxy), the relay's run ceiling (`run.json`), the daemon, a browser
(browser cases: a separate headless Chrome on a temporary profile, browser.py), the case's seed, `chat.send` of the
owner's words, the questions answered from the card, the wait for the task's end, then collection (the trial store
read only: tasks, spans, model.usage, worker.fresh_run, the run's default tool core), `ferb trace --json`, the oracle,
the relay's counts for the run cross-checked with FERB's own usage records, and the stop of everything it started.

Sign-ins, read once per stage (`signin.py`): Codex's from a copy of FERB's auth.json with the refresh token replaced
by a placeholder (the real file's hash compared before and after every run; a change stops the stage); Claude's
access token from the Keychain item of FERB's Claude home, only into the daemon's environment (ferbd takes it out
of its own at start). In modes `scripted` and `fake-upstream` no sign-in is read at all.

Safety: the relay's ceilings (global, stage, run), its STOP file (a refresh attempt, a Codex usage window at 60%)
end the stage before the next run; one run at a time; everything is started by this process and stopped by it (only
its own child processes are signalled); nothing is written to ~/.ferb (the gate opens the owner's store with
`mode=ro`); the results hold counts, verdicts and tool names, never prompts or tokens.
"""

import hashlib
import json
import os
import pathlib
import shutil
import signal
import socket
import sqlite3
import subprocess
import sys
import threading
import time

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
if HERE not in sys.path:
    sys.path.insert(0, HERE)

import browser as browser_mod  # noqa: E402
import cases  # noqa: E402
import ca  # noqa: E402
import pages  # noqa: E402
import relay as relay_mod  # noqa: E402
import signin  # noqa: E402

NODE = "/Applications/FERB.app/Contents/Resources/node/node_modules"
CODEX = NODE + "/@openai/codex-darwin-arm64/vendor/aarch64-apple-darwin/bin/codex"
CLAUDE = NODE + "/@anthropic-ai/claude-code-darwin-arm64/claude"
EXTENSION = os.path.join(REPO, "extension")
# a root task that hasn't ended (engine/runtime/store/migrations/0064's CHECK); terminal ones are the rest
NOT_ENDED = ("planned", "running", "paused", "needs_user")
ENDED = ("done", "done_unverified", "done_with_gaps", "failed", "cancelled", "interrupted", "skipped", "unknown")


class Refused(RuntimeError):
    """A run or a stage that must not start (the gate, a STOP, a sign-in that changed)."""


# ---------------------------------------------------------------------------------------------------------------
# the gate
# ---------------------------------------------------------------------------------------------------------------


def owner_busy(db_path, now=None, window_h=24.0):
    """FERB.app's root tasks that haven't ended and changed in the last `window_h` hours: [(id, status, updated)].
    The store is opened read-only (`mode=ro`); no store at all is no FERB.app task. A store that can't be read
    raises (fail closed). Older rows that never ended are returned too, marked stale, and also block: a run starts
    only when nothing could still be running."""
    if not os.path.exists(db_path):
        return []
    conn = sqlite3.connect("file:%s?mode=ro" % db_path, uri=True, timeout=5)
    try:
        rows = conn.execute(
            "SELECT id, status, updated_at FROM tasks WHERE parent_id IS NULL AND status IN (%s) ORDER BY rowid"
            % ",".join("?" * len(NOT_ENDED)), NOT_ENDED).fetchall()
    finally:
        conn.close()
    now = time.time() if now is None else now
    out = []
    for task_id, status, updated in rows:
        age_h = None
        try:
            from datetime import datetime
            age_h = (now - datetime.fromisoformat(updated).timestamp()) / 3600.0
        except (TypeError, ValueError):
            pass
        out.append({"id": task_id, "status": status, "updated_at": updated,
                    "stale": age_h is not None and age_h > window_h})
    return out


# ---------------------------------------------------------------------------------------------------------------
# FERB's socket
# ---------------------------------------------------------------------------------------------------------------


class Client:
    """One connection to the trial daemon's socket as FERB.app's own client (`auth.hello` role cli; the stand-ins
    answer the app check yes), JSON-RPC lines."""

    def __init__(self, path, timeout=30.0):
        self.sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.sock.settimeout(timeout)
        self.sock.connect(path)
        self.file = self.sock.makefile("rb")
        self.next_id = 0
        self.call("auth.hello", {"role": "cli"})

    def send(self, method, params):
        self.next_id += 1
        line = json.dumps({"jsonrpc": "2.0", "id": self.next_id, "method": method, "params": params}) + "\n"
        self.sock.sendall(line.encode())
        return self.next_id

    def recv(self):
        line = self.file.readline()
        if not line:
            return None
        return json.loads(line)

    def call(self, method, params=None):
        want = self.send(method, params or {})
        while True:
            v = self.recv()
            if v is None:
                raise ConnectionError(method + ": the daemon closed the connection")
            if v.get("id") == want:
                if "error" in v:
                    raise RuntimeError("%s: %s" % (method, json.dumps(v["error"])[:300]))
                return v.get("result")

    def close(self):
        try:
            self.sock.close()
        except OSError:
            pass


def control(home, req, timeout=30.0):
    """One request to the stand-ins' control socket (`<home>/run/stand-ins.sock`)."""
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    s.settimeout(timeout)
    s.connect(os.path.join(home, "run", "stand-ins.sock"))
    try:
        s.sendall((json.dumps(req) + "\n").encode())
        f = s.makefile("rb")
        v = json.loads(f.readline() or b"{}")
    finally:
        s.close()
    if "error" in v:
        raise RuntimeError("control %s: %s" % (req.get("do"), v["error"]))
    return v.get("ok")


class Daemon:
    """`ferbd daemon` on a trial home, started and stopped by this process only."""

    def __init__(self, binary, home, user_home, stand, env, log):
        self.home = home
        clean = {"FERB_HOME": home, "HOME": user_home, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
                 "FERBD_STAND_INS": stand, "TMPDIR": os.path.join(user_home, "tmp")}
        os.makedirs(clean["TMPDIR"], mode=0o700, exist_ok=True)
        clean.update(env)
        self.proc = subprocess.Popen([binary, "daemon"], env=clean, stdin=subprocess.DEVNULL,
                                     stdout=subprocess.DEVNULL, stderr=open(log, "wb"), start_new_session=True)

    def socket(self):
        return os.path.join(self.home, "run", "ferb.sock")

    def wait_ready(self, timeout=60.0):
        end = time.monotonic() + timeout
        while time.monotonic() < end:
            if self.proc.poll() is not None:
                raise Refused("the trial daemon exited at start (code %s)" % self.proc.returncode)
            try:
                c = Client(self.socket(), timeout=10)
                c.call("memory.list", {})
                c.close()
                control(self.home, {"do": "env_has", "name": "PATH"})
                return
            except (OSError, ConnectionError, RuntimeError, ValueError):
                time.sleep(0.2)
        raise Refused("the trial daemon didn't answer within %ss" % timeout)

    def stop(self, timeout=30.0):
        if self.proc.poll() is None:
            self.proc.send_signal(signal.SIGTERM)
            try:
                self.proc.wait(timeout)
            except subprocess.TimeoutExpired:
                os.killpg(self.proc.pid, signal.SIGKILL)
                self.proc.wait(10)
        return self.proc.returncode


# ---------------------------------------------------------------------------------------------------------------
# a run's home
# ---------------------------------------------------------------------------------------------------------------


def config_toml(runtime, model, identity):
    """The trial home's config.toml: every role on one runtime and model, and the temp browser profile chosen."""
    lines = ["[runtimes]"]
    for role in ("orchestrator", "worker", "checker"):
        lines.append('%s = "%s"' % (role, runtime))
    lines += ["", "[models]", '%s = "%s"' % (runtime, model), ""]
    if identity == "ferb":
        lines += ["[identity]", 'browser = "chrome"', 'profile = "%s"' % browser_mod.PROFILE_FOLDER, ""]
    else:
        lines.append(browser_mod.trial_config())
    return "\n".join(lines) + "\n"


def front_script(front):
    """The scripted front door: its first call hands off the case's task (ORCH-749's simple hand-off); every later
    call of every role is the real runtime's (ferbd src/standins_trial.rs `FrontReads`)."""
    return {"by_role": {"orchestrator": [{"events": [
        {"kind": "front_call", "name": "chat.dispatch_task", "arguments": front},
        {"kind": "usage", "data": {"input_tokens": 0, "output_tokens": 0}},
        {"kind": "final", "data": {"text": ""}}]}]}, "calls": []}


def private_dir(path):
    os.makedirs(path, mode=0o700, exist_ok=True)
    os.chmod(path, 0o700)
    return path


# ---------------------------------------------------------------------------------------------------------------
# what a run left
# ---------------------------------------------------------------------------------------------------------------


def _loads(text):
    try:
        return json.loads(text) if text else None
    except ValueError:
        return None


def collect(db_path):
    """A finished run's records, read only: the root task, its calls in recorded order with each worker run's number
    (a fresh run is 2, 3, ...), the checks, model usage, fresh runs."""
    conn = sqlite3.connect("file:%s?mode=ro" % db_path, uri=True, timeout=10)
    try:
        root = conn.execute("SELECT id, status, outcome_json FROM tasks WHERE parent_id IS NULL "
                            "ORDER BY rowid DESC LIMIT 1").fetchone()
        if root is None:
            return {"task": None, "status": None, "calls": [], "usage": [], "fresh_runs": [], "checks": 0,
                    "worker_runs": 0}
        tree, status, outcome = root
        rows = conn.execute(
            "SELECT s.kind, s.task_id, s.input_json, s.output_json, s.error FROM spans s "
            "WHERE s.task_id IN (SELECT id FROM tasks WHERE tree_id = ?) OR s.task_id LIKE ? ORDER BY s.rowid",
            (tree, tree + "%")).fetchall()
    finally:
        conn.close()
    calls, usage, fresh = [], [], []
    run = {}
    worker_runs = checks = 0
    for kind, task_id, inp, out, err in rows:
        i, o = _loads(inp) or {}, _loads(out)
        checker = (task_id or "").endswith(".verify")
        if kind == "worker":
            if checker or i.get("role") == "checker":
                checks += 1
            else:
                worker_runs += 1
                run[task_id] = run.get(task_id, 0) + 1
        elif kind == "tool.call" and not checker:
            calls.append({"tool": i.get("tool"), "args": i.get("args") or {}, "run": run.get(task_id, 0),
                          "error": err or ((o or {}).get("error") if isinstance(o, dict) else None),
                          "task": task_id})
        elif kind == "model.usage":
            o = o if isinstance(o, dict) else {}
            usage.append({"task": task_id, "checker": checker, "runtime": i.get("runtime"),
                          **{k: o.get(k) for k in ("model", "requests", "input_tokens", "cached_input_tokens",
                                                   "cache_write_tokens", "output_tokens", "reasoning_tokens")}})
        elif kind == "worker.fresh_run":
            fresh.append({k: v for k, v in i.items() if isinstance(v, (int, float, bool))})
    return {"task": tree, "status": status, "outcome": _loads(outcome), "calls": calls, "usage": usage,
            "fresh_runs": fresh, "checks": checks, "worker_runs": worker_runs}


def latest_root(db_path):
    """The newest root task's id in a trial store (read only), or None."""
    conn = sqlite3.connect("file:%s?mode=ro" % db_path, uri=True, timeout=10)
    try:
        r = conn.execute("SELECT id FROM tasks WHERE parent_id IS NULL ORDER BY rowid DESC LIMIT 1").fetchone()
    finally:
        conn.close()
    return r[0] if r else None


def answer_text(client):
    """The answers FERB showed the owner in this conversation, joined (the chat's stored entries)."""
    try:
        page = client.call("chat.entries.page", {"limit": 500})
    except (RuntimeError, ConnectionError):
        return ""
    texts = []
    for e in (page or {}).get("entries", []):
        if e.get("kind") == "answer" and not e.get("deleted"):
            t = (e.get("body") or {}).get("text")
            if t:
                texts.append(t)
    return "\n\n".join(texts)


def question_text(q):
    return " ".join(str(v) for k, v in sorted(q.items()) if isinstance(v, str) and k != "approval_id")


def answer_for(card, q):
    """The card's answer to one question (the first entry whose `match` words all appear), else None."""
    text = question_text(q).lower()
    for a in getattr(card, "ANSWERS", []) or []:
        words = (a.get("match") or "").lower().split()
        if all(w in text for w in words):
            return a.get("answer")
    return None


def resolve(client, card, q):
    """Answers one open question as the card says: yes/no as the owner's approve, other text as his answer."""
    ans = answer_for(card, q)
    qid = q.get("approval_id")
    if ans is None or not qid:
        return None
    if ans.lower() in ("yes", "no"):
        client.call("chat.approve", {"approval_id": qid, "granted": ans.lower() == "yes", "choice": 1})
    elif q.get("kind") in ("approval", "confirm", "confirmation") or q.get("options"):
        client.call("chat.approve", {"approval_id": qid, "granted": True, "choice": 1})
    else:
        client.call("chat.answer", {"approval_id": qid, "text": ans})
    return ans


# ---------------------------------------------------------------------------------------------------------------
# one run
# ---------------------------------------------------------------------------------------------------------------


def run_one(plan, card, arm, rep, stage_state, sign):
    """One case under one arm: returns the result row (also written as `result.json` in the run's folder)."""
    stage = plan["stage"]
    run_id = "%s-%s-%d" % (card.ID, arm["name"], rep)
    busy = owner_busy(os.path.expanduser(plan.get("owner_db", "~/.ferb/ferb.db")))
    if busy:
        raise Refused("FERB.app has %d task(s) not ended (%s): not running now"
                      % (len(busy), ", ".join("%s %s" % (b["status"], "stale" if b["stale"] else "live")
                                              for b in busy)))
    if os.path.exists(os.path.join(stage_state, relay_mod.STOP_NAME)):
        raise Refused("the relay's STOP file is there: %s" % relay_mod.summary(stage_state)["stop"])
    # a short folder per run (a Unix socket's path stays under 104 bytes); result.json names the run
    runs = private_dir(os.path.join(plan["root"], "r"))
    base = private_dir(os.path.join(runs, "%03d" % len(os.listdir(runs))))
    if len(os.path.join(base, "home", "run", "stand-ins.sock")) >= 104:
        raise Refused("the trials' root is too long for the daemon's socket paths: use a short one under /tmp")
    home = private_dir(os.path.join(base, "home"))
    user = private_dir(os.path.join(base, "user"))
    private_dir(os.path.join(home, "workspace"))
    started = time.time()
    row = {"run": run_id, "case": card.ID, "stage": card.STAGE, "arm": arm["name"], "rep": rep,
           "switches": arm.get("switches", {}), "runtime": plan["runtime"], "model": plan["model"]}
    ctx = card.build(pathlib.Path(base), pathlib.Path(user))
    server = None
    base_url = ""
    if ctx.get("pages"):
        server = pages.serve(ctx["pages"])
        base_url = server.url
    said = cases.render(card, base_url)
    identity = said["front"].get("identity", "owner")
    relay_mod._write_atomic(os.path.join(home, "config.toml"),
                            config_toml(plan["runtime"], plan["model"], identity).encode())
    front_path = os.path.join(base, "front.json")
    with open(front_path, "w") as f:
        json.dump(front_script(said["front"]), f)
    env = dict(sign.get("env", {}))
    stand = {"fake_clock": False, "group_a": False, "native": False, "app_check": True, "retention": False,
             "user_home": user, "switches": arm.get("switches", {}), "front": front_path,
             "programs": {"codex": plan.get("codex", CODEX), "claude": plan.get("claude", CLAUDE)},
             "upstreams": sign["upstreams"]}
    if plan.get("mode") == "scripted":
        # the runner's own check: stand-in models (fakes.py) in place of the programs, the rest unchanged
        stand.pop("front")
        with open(front_path, "w") as f:
            json.dump(arm["script"](said["front"]), f)
        stand["script"] = front_path
    br = None
    if card.STAGE == "browser" or ctx.get("browser"):
        br_root = os.path.join(base, "browser")
        br = browser_mod.start(br_root, home, plan["native_host"], EXTENSION)
        stand["browser_support"] = br.browser_support
    codex_auth = sign.get("codex_auth") or (plan.get("fake_codex_auth") if plan.get("mode") != "real" else None)
    if plan["runtime"] == "codex" and codex_auth:
        signin.codex_copy(codex_auth, os.path.join(home, "codex-home"), plan.get("session_hours", 4))
    # FERB's Claude home is "signed in" by its marker; the trial's token is what Claude Code uses
    private_dir(os.path.join(home, "claude-home"))
    with open(os.path.join(home, "claude-home", ".ferb-signed-in"), "w") as f:
        f.write("trial\n")
    stand_path = os.path.join(base, "stand-ins.json")
    with open(stand_path, "w") as f:
        json.dump(stand, f)
    proxy_before = len(relay_mod.summary(stage_state)["proxy"])
    relay_mod._write_atomic(os.path.join(stage_state, relay_mod.RUN_NAME),
                            json.dumps({"run": run_id, "max": plan["ceilings"]["run_max"]}).encode())
    daemon = Daemon(plan["ferbd"], home, user, stand_path, env, os.path.join(base, "daemon.log"))
    client = None
    asked = []
    try:
        daemon.wait_ready()
        if br is not None:
            seed = browser_mod.pairing_seed(identity=identity)
            control(home, seed.control_request())
            if identity == "ferb":
                control(home, {"do": "attach_identity"})
            br.pair(seed)
            row["browser_paired"] = wait_browser(home, 30)
        if getattr(card, "SEED", None):
            control(home, {"do": "sql", "statements": [[s, list(p)] for s, p in card.SEED]})
        row["tool_core"] = default_core(home)
        client = Client(daemon.socket(), timeout=60)
        session = client.call("chat.attach", {"new": False})["session_id"]
        stream = Client(daemon.socket(), timeout=None)
        stream.send("chat.send", {"session_id": session, "text": said["request"]})
        threading.Thread(target=_drain, args=(stream,), daemon=True).start()
        end = time.monotonic() + card.TIMEOUT_S
        status = None
        while time.monotonic() < end:
            status = control(home, {"do": "root_status"})
            if status in ENDED:
                break
            for q in client.call("chat.status", {}).get("approvals", []) or []:
                if q.get("approval_id") in {a["id"] for a in asked}:
                    continue
                given = resolve(client, card, q)
                asked.append({"id": q.get("approval_id"), "kind": q.get("kind"), "answered": given is not None})
            if os.path.exists(os.path.join(stage_state, relay_mod.STOP_NAME)):
                row["stopped"] = "relay STOP"
                break
            time.sleep(1.0)
        row["timed_out"] = status not in ENDED
        control(home, {"do": "chat_flush"})
        answer = answer_text(client)
        stream.close()
        # `ferb trace` reads the running daemon
        row["trace"] = trace(plan, home, latest_root(os.path.join(home, "ferb.db")), base)
    finally:
        if client is not None:
            client.close()
        row["daemon_exit"] = daemon.stop()
        if br is not None:
            br.stop()
    got = collect(os.path.join(home, "ferb.db"))
    outcome = {"answer": answer, "status": got["status"], "calls": got["calls"], "questions": asked,
               "submissions": server.submissions() if server else [], "user_home": user}
    if server is not None:
        outcome["requests"] = server.requests()
        server.stop()
    verdict = card.oracle(ctx, outcome)
    row.update({"status": got["status"], "pass": bool(verdict.get("pass")), "checks_failed":
                [c["name"] for c in verdict.get("checks", []) if not c.get("ok")],
                "calls": len(got["calls"]), "worker_runs": got["worker_runs"], "checks": got["checks"],
                "call_errors": [(c["tool"], str(c["error"])[:160]) for c in got["calls"] if c["error"]],
                "fresh_runs": len(got["fresh_runs"]), "fresh": got["fresh_runs"], "questions": len(asked),
                "seconds": round(time.time() - started, 1), "tools": [c["tool"] for c in got["calls"]],
                "usage_rows": len(got["usage"])})
    for metric in ("used_by_line", "core_path"):
        if hasattr(card, metric):
            row[metric] = getattr(card, metric)(outcome)
    for metric in ("redone", "lost"):
        if hasattr(card, metric):
            row[metric] = getattr(card, metric)(ctx, outcome)
    whole = relay_mod.summary(stage_state)
    rel = whole["runs"].get(run_id, {})
    # what went to the refuse-all proxy during this run (a program trying a provider directly shows here)
    row["proxy_attempts"] = whole["proxy"][proxy_before:]
    row["relay"] = {"counted": rel.get("counted", 0), "refused": rel.get("refused", 0), "usage": rel.get("usage", {})}
    # FERB's own records of the same requests: model.usage's request counts and tokens (the front door's scripted
    # call has none: it never reached a program)
    ferb_requests = sum(u.get("requests") or 0 for u in got["usage"])
    row["ferb_usage"] = {"requests": ferb_requests,
                         "input": sum(u.get("input_tokens") or 0 for u in got["usage"]),
                         "output": sum(u.get("output_tokens") or 0 for u in got["usage"])}
    row["counts_match"] = ferb_requests == row["relay"]["counted"]
    if sign.get("codex_digest") and not signin.unchanged(sign["codex_auth_source"], sign["codex_digest"]):
        row["signin_changed"] = True
    with open(os.path.join(base, "result.json"), "w") as f:
        json.dump({"row": row, "verdict": verdict}, f, indent=1, default=str)
    return row


def _drain(stream):
    try:
        while stream.recv() is not None:
            pass
    except (OSError, ValueError):
        pass


def wait_browser(home, timeout):
    """True once the trial daemon lists the temp profile's extension as connected (`browsers.list`)."""
    end = time.monotonic() + timeout
    while time.monotonic() < end:
        try:
            c = Client(os.path.join(home, "run", "ferb.sock"), timeout=10)
            facts = c.call("browsers.list", {})
            c.close()
            if "connected" in json.dumps(facts):
                return True
        except (OSError, RuntimeError, ConnectionError):
            pass
        time.sleep(0.5)
    return False


def default_core(home):
    """The tools a run with no history gets in full (the arm's own listing for a probe run)."""
    with open(os.path.join(REPO, "engine/fixtures/catalog/tools.json")) as f:
        scopes = json.load(f)["listings"]["worker_owner_all_scopes"]["grant"]["scopes"]
    try:
        listing = control(home, {"do": "listing", "run": True, "task_id": "trial-probe", "worker_id": "probe",
                                 "identity": "owner", "scopes": scopes})
    except RuntimeError:
        return None
    # a tool listed by its line has the one-line rows' empty schema (ferb-gateway tool_core.rs listed_only_schema)
    lean = {"type": "object", "properties": {}, "additionalProperties": True}
    lines = [r["name"] for r in listing if r.get("input_schema") == lean]
    return {"listed": len(listing), "in_full": len(listing) - len(lines), "by_line": len(lines)}


def trace(plan, home, task, base):
    """`ferb trace TASK --json` of the run, kept in the run's folder (its size returned)."""
    if not task or not plan.get("ferb"):
        return None
    out = os.path.join(base, "trace.json")
    try:
        p = subprocess.run([plan["ferb"], "trace", task, "--json"], env={"FERB_HOME": home, "HOME": home,
                           "PATH": "/usr/bin:/bin"}, capture_output=True, timeout=120)
    except (OSError, subprocess.TimeoutExpired):
        return None
    with open(out, "wb") as f:
        f.write(p.stdout)
    return {"exit": p.returncode, "bytes": len(p.stdout)}


# ---------------------------------------------------------------------------------------------------------------
# a stage
# ---------------------------------------------------------------------------------------------------------------


def start_relay(plan, state):
    """The stage's relay: Claude on plain HTTP, Codex on HTTPS with a throwaway CA, the refuse-all proxy."""
    certs = ca.make(os.path.join(state, "ca"))
    up = plan.get("fake_upstream") if plan.get("mode") == "fake-upstream" else None
    cfg = {"state": state,
           "claude": {"port": 0, "upstream": up or "https://api.anthropic.com"},
           "codex": {"port": 0, "upstream": up or "https://chatgpt.com", "cert": certs["server_cert"],
                     "key": certs["server_key"]},
           "proxy": {"port": 0},
           "ceilings": {"global_file": plan["ceilings"]["global_file"], "global_max": plan["ceilings"]["global_max"],
                        "stage": plan["stage"], "stage_max": plan["ceilings"]["stage_max"]},
           "codex_stop_percent": plan.get("codex_stop_percent", 60)}
    r = relay_mod.serve(cfg)
    p = r.ports
    upstreams = {"claude": "http://127.0.0.1:%d" % p["claude"],
                 "codex": {"base_url": "https://127.0.0.1:%d/backend-api/codex" % p["codex"],
                           "chatgpt_base_url": "https://127.0.0.1:%d/backend-api/" % p["codex"],
                           "ca_file": certs["ca_cert"],
                           "refresh_url": "https://127.0.0.1:%d/oauth/token" % p["codex"]},
                 "proxy": "http://127.0.0.1:%d" % p["proxy"]}
    return r, upstreams


def sign_ins(plan, upstreams):
    """The stage's sign-ins (none in a scripted or fake-upstream stage)."""
    sign = {"upstreams": upstreams, "env": {
        # the daemon's own outgoing connections go to the refuse-all proxy too; its relay is the loopback
        "HTTPS_PROXY": upstreams["proxy"], "HTTP_PROXY": upstreams["proxy"], "ALL_PROXY": upstreams["proxy"],
        "NO_PROXY": "127.0.0.1,localhost"}}
    if plan.get("mode") == "fake-upstream" and plan.get("fake_token"):
        # an invented token, to show the sign-in's path reaches the (fake) upstream and nothing else
        sign["env"]["FERB_TRIAL_CLAUDE_TOKEN"] = plan["fake_token"]
    if plan.get("mode") != "real":
        return sign
    hours = plan.get("session_hours", 4)
    if plan["runtime"] == "codex":
        src = os.path.expanduser(plan.get("codex_auth", "~/.ferb/codex-home/auth.json"))
        with open(src, "rb") as f:
            sign["codex_digest"] = hashlib.sha256(f.read()).hexdigest()
        sign["codex_auth"] = src
        sign["codex_auth_source"] = src
    else:
        service = signin.claude_service(os.path.expanduser(plan.get("ferb_home", "~/.ferb")))
        token = signin.claude_access_token(service, hours)
        sign["env"].update(token.env())
    return sign


def table(rows):
    """The stage's results as a Markdown table (one row per run)."""
    head = ["run", "arm", "status", "pass", "calls", "worker runs", "checks", "fresh", "relay calls",
            "usage rows", "by-line used", "redone", "lost", "s"]
    out = ["| " + " | ".join(head) + " |", "|" + "---|" * len(head)]
    for r in rows:
        out.append("| " + " | ".join(str(x) for x in [
            r["run"], r["arm"], r.get("status"), r.get("pass"), r.get("calls"), r.get("worker_runs"),
            r.get("checks"), r.get("fresh_runs"), r.get("relay", {}).get("counted"), r.get("usage_rows"),
            r.get("used_by_line", ""), r.get("redone", ""), r.get("lost", ""), r.get("seconds")]) + " |")
    return "\n".join(out) + "\n"


def run_stage(plan):
    root = private_dir(plan["root"])
    state = private_dir(os.path.join(root, "relay", plan["stage"]))
    results = private_dir(os.path.join(root, "results", plan["stage"]))
    r, upstreams = start_relay(plan, state)
    rows = []
    try:
        sign = sign_ins(plan, upstreams)
        for case_id in plan["cases"]:
            card = cases.load(case_id)
            for rep in range(plan.get("repeats", 1)):
                for arm in plan["arms"]:
                    row = run_one(plan, card, arm, rep, state, sign)
                    rows.append(row)
                    with open(os.path.join(results, "runs.jsonl"), "a") as f:
                        f.write(json.dumps(row, default=str) + "\n")
                    if row.get("signin_changed"):
                        raise Refused("FERB's Codex sign-in file changed during a run: stopping")
                    if row.get("stopped"):
                        raise Refused("the relay stopped the stage: " + str(relay_mod.summary(state)["stop"]))
                    providers = ("anthropic.com", "openai.com", "chatgpt.com", "claude.ai")
                    tried = [t for t in row.get("proxy_attempts", []) if any(p in str(t) for p in providers)]
                    if tried:
                        raise Refused("a program tried a provider around the relay (refused by the proxy): %s"
                                      % sorted(set(map(str, tried))))
                    sums = relay_mod.summary(state)["stages"].get(plan["stage"], {})
                    if sums.get("counted", 0) >= plan["ceilings"]["stage_max"]:
                        raise Refused("the stage's ceiling of %d calls is reached" % plan["ceilings"]["stage_max"])
    finally:
        r.stop()
        with open(os.path.join(results, "table.md"), "w") as f:
            f.write(table(rows))
        with open(os.path.join(results, "relay-summary.json"), "w") as f:
            json.dump(relay_mod.summary(state), f, indent=1)
    return rows


def main(argv):
    if len(argv) != 2:
        sys.stderr.write("usage: runner.py <plan.json>\n")
        return 2
    with open(argv[1]) as f:
        plan = json.load(f)
    try:
        rows = run_stage(plan)
    except Refused as e:
        sys.stderr.write("refused: %s\n" % e)
        return 3
    sys.stdout.write(table(rows))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
