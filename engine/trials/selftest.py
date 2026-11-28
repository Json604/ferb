"""The runner's end-to-end check with zero model calls: `python3 -I engine/trials/selftest.py <ferbd> <ferb> <root>`.

1. The gate: a stand-in FERB.app store with a running task refuses the run before anything starts.
2. Mode `scripted` (stand-in models, fakes.py) on tc_write_new, two arms: a worker that writes the right file (the
   oracle passes) and one that writes four of five lines (the oracle fails); the arms' switches reach the daemon,
   the relay's run ceiling is set, collection, `ferb trace --json`, the stop.
Prints one JSON line per check and the stage table. Everything is under `root` (a temporary folder).
"""

import json
import os
import sqlite3
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
if HERE not in sys.path:
    sys.path.insert(0, HERE)

import fakes  # noqa: E402
import runner  # noqa: E402


def busy_store(path):
    """A stand-in for FERB.app's store with one root task running (the gate's columns only)."""
    conn = sqlite3.connect(path)
    conn.execute("CREATE TABLE tasks (id TEXT, parent_id TEXT, status TEXT, updated_at TEXT)")
    conn.execute("INSERT INTO tasks VALUES ('t-1', NULL, 'running', '2026-11-29T00:00:00+00:00')")
    conn.commit()
    conn.close()


def main(argv):
    ferbd, ferb, root = argv[1], argv[2], argv[3]
    os.makedirs(root, mode=0o700, exist_ok=True)
    idle = os.path.join(root, "idle.db")
    busy = os.path.join(root, "busy.db")
    busy_store(busy)
    plan = {"stage": "selftest", "root": root, "ferbd": ferbd, "ferb": ferb, "runtime": "claude", "model": "opus",
            "mode": "scripted", "owner_db": busy, "cases": ["tc_write_new"],
            "ceilings": {"global_file": os.path.join(root, "counter.json"), "global_max": 10, "stage_max": 5,
                         "run_max": 3},
            "arms": [{"name": "good", "switches": {"tool_core": False},
                      "script": lambda front: fakes.script(front, fakes.write_new(True), "Made the list.")},
                     {"name": "bad", "switches": {"tool_core": True, "check_middle_path": True},
                      "script": lambda front: fakes.script(front, fakes.write_new(False), "Made the list.")}]}
    try:
        runner.run_stage(plan)
        print(json.dumps({"check": "gate", "ok": False, "why": "a busy FERB.app didn't stop the run"}))
    except runner.Refused as e:
        print(json.dumps({"check": "gate", "ok": "not ended" in str(e), "why": str(e)}))
    plan["owner_db"] = idle
    rows = runner.run_stage(plan)
    good, bad = rows
    print(json.dumps({"check": "good arm passes", "ok": good["pass"] is True and good["status"] in runner.ENDED,
                      "row": {k: good.get(k) for k in ("status", "pass", "calls", "tools", "trace")}}))
    print(json.dumps({"check": "bad arm fails", "ok": bad["pass"] is False, "failed": bad["checks_failed"]}))
    print(json.dumps({"check": "the tool core switch reached the daemon",
                      "ok": good["tool_core"]["in_full"] == good["tool_core"]["listed"]
                      and bad["tool_core"]["in_full"] < bad["tool_core"]["listed"],
                      "good": good["tool_core"], "bad": bad["tool_core"]}))
    print(runner.table(rows))
    if "--claude" in argv:
        claude_through_the_relay(ferbd, ferb, root)
    if "--browser" in argv:
        browser_through_the_extension(ferbd, ferb, root, argv[argv.index("--browser") + 1])
    if "--codex" in argv:
        codex_through_the_relay(ferbd, ferb, root, argv[argv.index("--codex") + 1])
    return 0


def browser_through_the_extension(ferbd, ferb, root, native_host):
    """5. A browser case in mode `scripted`: a separate headless Chrome on a temporary profile with FERB's real
    extension, paired by the seed, its native host started by Chrome and connected to the trial daemon; the
    stand-in worker opens the case's local index page in FERB's own browser and takes a snapshot of it."""
    plan = {"stage": "selftest-browser", "root": root, "ferbd": ferbd, "ferb": ferb, "runtime": "claude",
            "model": "opus", "mode": "scripted", "owner_db": os.path.join(root, "idle.db"),
            "native_host": native_host, "cases": ["br_multi_read"],
            "ceilings": {"global_file": os.path.join(root, "counter.json"), "global_max": 40, "stage_max": 20,
                         "run_max": 10},
            "arms": [{"name": "look", "switches": {},
                      "script": lambda front: fakes.script(front, fakes.browse(front), "Looked.")}]}
    rows = runner.run_stage(plan)
    row = rows[0]
    result = json.load(open(os.path.join(root, "r", sorted(os.listdir(os.path.join(root, "r")))[-1],
                                         "result.json")))
    print(json.dumps({"check": "the extension connected and the browser tools worked",
                      "ok": row.get("browser_paired") is True and row["calls"] == 2,
                      "paired": row.get("browser_paired"), "tools": row["tools"],
                      "proxy": row.get("proxy_attempts"), "status": row["status"],
                      "failed": result["verdict"]["checks"][:1]}))


def _jwt(claims):
    import base64
    enc = lambda d: base64.urlsafe_b64encode(json.dumps(d).encode()).decode().rstrip("=")  # noqa: E731
    return "%s.%s.%s" % (enc({"alg": "none"}), enc(claims), "c2lnbmF0dXJl")


def codex_through_the_relay(ferbd, ferb, root, model):
    """4. Mode `fake-upstream` with FERB.app's real pinned Codex: HTTPS to the relay with its throwaway CA, the
    provider and account addresses the relay's, an invented sign-in copied with its refresh token replaced, the
    refresh address the relay's (which refuses it), every other connection to the refuse-all proxy."""
    import time
    import fake_upstream
    import relay
    access = _jwt({"exp": int(time.time()) + 30 * 86400, "https://api.openai.com/auth": {
        "chatgpt_plan_type": "plus", "chatgpt_account_id": "acct-invented"}})
    auth = os.path.join(root, "fake-auth.json")
    with open(auth, "w") as f:
        json.dump({"auth_mode": "chatgpt", "OPENAI_API_KEY": None,
                   "tokens": {"id_token": _jwt({"exp": int(time.time()) + 30 * 86400, "email": "trial@example.invalid",
                                                "https://api.openai.com/auth": {"chatgpt_plan_type": "plus",
                                                                                "chatgpt_account_id": "acct-invented"}}),
                              "access_token": access, "refresh_token": "invented-refresh",
                              "account_id": "acct-invented"},
                   "last_refresh": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())}, f)
    fake = fake_upstream.Fake(
        [("mcp__ferb__fs_write", {"path": "~/trial/packing/weekend-list.txt",
                                  "content": "tent\nsleeping bag\nhead torch\nwater filter\nspare socks\n"})],
        "Made the list.", access)
    plan = {"stage": "selftest-codex", "root": root, "ferbd": ferbd, "ferb": ferb, "runtime": "codex",
            "model": model, "mode": "fake-upstream", "fake_upstream": fake.url, "fake_codex_auth": auth,
            "owner_db": os.path.join(root, "idle.db"), "cases": ["tc_write_new"],
            "ceilings": {"global_file": os.path.join(root, "counter.json"), "global_max": 40, "stage_max": 20,
                         "run_max": 10},
            "arms": [{"name": "core-on", "switches": {"tool_core": True}}]}
    try:
        rows = runner.run_stage(plan)
    finally:
        fake.stop()
    row = rows[0]
    seen = fake.requests()
    state = os.path.join(root, "relay", "selftest-codex")
    s = relay.summary(state)
    print(json.dumps({"check": "codex worker and checker through the relay", "ok": row["pass"] is True,
                      "row": {k: row.get(k) for k in ("status", "pass", "calls", "tools", "worker_runs", "checks",
                                                      "relay", "ferb_usage", "counts_match", "timed_out")}}))
    print(json.dumps({"check": "every codex request carried the copied sign-in", "ok": bool(seen) and all(
        r["bearer_ok"] for r in seen), "requests": [(r["path"], r["role"], r["bearer_ok"]) for r in seen]}))
    print(json.dumps({"check": "nothing reached the refuse-all proxy or a refresh", "ok": not s["stop"],
                      "proxy_refused": s["proxy"], "stop": s["stop"], "uncounted": s["uncounted"],
                      "refused": s["refused"]}))


def claude_through_the_relay(ferbd, ferb, root):
    """3. Mode `fake-upstream`: FERB.app's real pinned Claude Code as worker and checker, through FERB's relay and
    the trials' counting relay, to fake_upstream.py (never a provider): the worker's scripted fs.write runs through
    FERB's real gateway, the run's ceiling counts every request, the token reaches the upstream and nowhere else."""
    import fake_upstream
    import relay
    token = "invented-trial-token-not-real"
    fake = fake_upstream.Fake(
        [("mcp__ferb__fs_write", {"path": "~/trial/packing/weekend-list.txt",
                                  "content": "tent\nsleeping bag\nhead torch\nwater filter\nspare socks\n"})],
        "Made the list.", token)
    plan = {"stage": "selftest-claude", "root": root, "ferbd": ferbd, "ferb": ferb, "runtime": "claude",
            "model": "opus", "mode": "fake-upstream", "fake_upstream": fake.url, "fake_token": token,
            "owner_db": os.path.join(root, "idle.db"), "cases": ["tc_write_new"],
            "ceilings": {"global_file": os.path.join(root, "counter.json"), "global_max": 40, "stage_max": 20,
                         "run_max": 10},
            "arms": [{"name": "core-off", "switches": {"tool_core": False}}]}
    try:
        rows = runner.run_stage(plan)
    finally:
        fake.stop()
    row = rows[0]
    seen = fake.requests()
    state = os.path.join(root, "relay", "selftest-claude")
    s = relay.summary(state)
    print(json.dumps({"check": "claude worker and checker through the relay", "ok": row["pass"] is True,
                      "row": {k: row.get(k) for k in ("status", "pass", "calls", "tools", "worker_runs", "checks",
                                                      "relay", "usage_rows", "timed_out")}}))
    print(json.dumps({"check": "every upstream request carried the trial token", "ok": bool(seen) and all(
        r["bearer_ok"] for r in seen), "requests": [(r["path"], r["role"], r["bearer_ok"]) for r in seen]}))
    print(json.dumps({"check": "the relay counted what the upstream saw",
                      "ok": row["relay"]["counted"] == sum(1 for r in seen if r["path"].endswith("/v1/messages")),
                      "relay": row["relay"], "proxy_refused": s["proxy"], "stop": s["stop"]}))
    log = open(os.path.join(state, relay.LOG_NAME)).read()
    print(json.dumps({"check": "no token in the relay's log", "ok": token not in log}))


if __name__ == "__main__":
    sys.exit(main(sys.argv))
