"""The MCP stand-in for one replayed check: FERB's checker tools over stdio, answered from the recorded spans.

Run by the model program (Claude Code or Codex) as its `ferb` MCP server, exactly where FERB's own bridge
(`ferb mcp`, engine/crates/ferb-runtimes/src/mcp_bridge.rs) would run:

    python3 -I mcp_evidence.py --request <off.json|on.json> --spans <spans.db> --harness <trials-harness> [--log <f>]

Protocol: newline-delimited JSON-RPC 2.0 as the bridge speaks it: `initialize` (the same version choice and answer),
`notifications/initialized` and other notifications (no answer), `ping`, `tools/list`, `tools/call`; -32602 for a
request before `initialize` or with parameters it can't read, -32601 "Method not found" for any other method, nothing
for a line that isn't a request. Frames are compact JSON, text as written (the bridge's `wire`).

What it answers:
- `tools/list`: the request file's `tools` (the check's listing as the gateway built it, `trials-harness checks`),
  each `{"description", "inputSchema", "name"}` with the MCP name (`.` becomes `_`) and the schema's keys in the `mcp`
  library's order, as the bridge lists them.
- `task_evidence`: FERB's own `TaskEvidence` over the spans recorded before the check began, by the harness's
  `evidence` subcommand (one process per call), so FERB's code answers, not this file.
- any other listed tool (a fresh look at a page, app or file): the newest result recorded for that tool at the same
  place (tab, url, path, app) before the check began, else `{"error": "not available in this replay"}`.
- FERB's check cap (ORCH-696, `CHECK_CALLS`, the request's `max_calls`): a call past it gets the gateway's
  `CHECK_CALLS_SPENT` refusal; refused calls don't count, as the gateway counts only admitted calls.

Safety: the spans database is opened read-only (`mode=ro`); the stand-in makes no network connection; the log (when
asked for) holds tool names, argument keys and outcomes only, never argument values or results.
"""

import argparse
import json
import sqlite3
import subprocess
import sys
import tempfile
import os

HANDSHAKE_VERSIONS = ["2024-11-05", "2025-03-26", "2025-06-18", "2025-11-25"]
LATEST_HANDSHAKE = "2025-11-25"
# ferb-gateway words.rs:22 (tests/test_checker.py checks it still reads so)
CHECK_CALLS_SPENT = ("this check has made its {n} calls: give your verdict now from what you have; a condition you "
                     "couldn't confirm is met: null")
NOT_AVAILABLE = "not available in this replay"
# the arguments that say where a look is (ferb-orchestrator check_evidence.rs PLACE_ARGS' places)
PLACE_KEYS = ["tab", "url", "path", "app", "bundle_id", "window", "id", "profile"]


def wire(value):
    """The bridge's JSON: compact, text as written."""
    return json.dumps(value, ensure_ascii=False, separators=(",", ":"))


def mcp_name(name):
    return name.replace(".", "_")


def input_schema(schema):
    """`inputSchema` as the `mcp` library writes it: properties, required, type, then every other key in order."""
    if not isinstance(schema, dict):
        return schema
    out = {}
    for k in ("properties", "required", "type"):
        if k in schema:
            out[k] = schema[k]
    for k, v in schema.items():
        if k not in out:
            out[k] = v
    return out


def result_frame(ident, result):
    return wire({"jsonrpc": "2.0", "id": ident, "result": result})


def error_frame(ident, code, message, data=None):
    err = {"code": code, "message": message}
    if data is not None:
        err["data"] = data
    return wire({"jsonrpc": "2.0", "id": ident, "error": err})


def text_result(text, is_error):
    return {"content": [{"text": text, "type": "text"}], "isError": is_error}


def valid_initialize(params):
    if not isinstance(params, dict):
        return None
    version = params.get("protocolVersion")
    info = params.get("clientInfo")
    if not isinstance(version, str) or not isinstance(params.get("capabilities"), dict):
        return None
    if not isinstance(info, dict) or not isinstance(info.get("name"), str) or not isinstance(info.get("version"), str):
        return None
    return version if version in HANDSHAKE_VERSIONS else LATEST_HANDSHAKE


def footer(started):
    """The time line FERB's reply ends with (ferb-clock context.rs `footer`), at the check's own start."""
    time = started[11:19] if len(started) >= 19 else "00:00:00"
    zone = started[26:] if len(started) > 26 and started[26] in "+-" else ""
    return "[now %s UTC%s]" % (time, zone)


class StandIn:
    def __init__(self, request, spans, harness, log=None):
        self.request = request
        self.spans = spans
        self.harness = harness
        self.log = log
        self.tools = {t["name"]: t for t in request.get("tools", [])}
        self.by_mcp = {mcp_name(n): n for n in self.tools}
        self.max_calls = int(request.get("max_calls") or 0)
        self.made = 0
        self.calls = 0
        self.initialized = False

    # -- the listing and the calls

    def listing(self):
        return [{"description": t.get("description"), "inputSchema": input_schema(t.get("input_schema")),
                 "name": mcp_name(t["name"])} for t in self.request.get("tools", [])]

    def record(self, tool, args, answered, is_error):
        self.calls += 1
        if self.log:
            with open(self.log, "a", encoding="utf-8") as f:
                f.write(json.dumps({"n": self.calls, "tool": tool, "arg_keys": sorted(args), "answered": answered,
                                    "is_error": is_error}) + "\n")

    def call(self, params):
        asked = params.get("name")
        args = params.get("arguments") if isinstance(params.get("arguments"), dict) else {}
        name = self.by_mcp.get(asked) or asked.replace("_", ".", 1)
        stamp = footer(self.request.get("check_started", ""))
        if name not in self.tools:
            self.record(name, args, "unknown", True)
            return text_result(wire({"error": "this tool is not available to this run"}) + "\n" + stamp, True)
        if self.max_calls and self.made >= self.max_calls:
            self.record(name, args, "capped", True)
            spent = CHECK_CALLS_SPENT.replace("{n}", str(self.max_calls))
            return text_result(json.dumps({"error": spent}, ensure_ascii=False) + "\n" + stamp, True)
        self.made += 1
        if name == "task.evidence":
            text, is_error = self.evidence(args)
            self.record(name, args, "evidence", is_error)
            return text_result(text, is_error)
        found = self.recorded_look(name, args)
        if found is None:
            self.record(name, args, "not_available", True)
            return text_result(json.dumps({"error": NOT_AVAILABLE}) + "\n" + stamp, True)
        self.record(name, args, "recorded", False)
        return text_result(json.dumps(found, ensure_ascii=False) + "\n" + stamp, False)

    def evidence(self, args):
        r = self.request
        ask = {"caller": r["check_task"], "task_id": r["task_id"], "tree_id": r["tree_id"],
               "before_rowid": r["before_rowid"], "check_started": r["check_started"], "arguments": args}
        with tempfile.TemporaryDirectory(prefix="trials-ev-") as tmp:
            path = os.path.join(tmp, "args.json")
            with open(path, "w", encoding="utf-8") as f:
                json.dump(ask, f)
            out = subprocess.run([self.harness, "evidence", self.spans, path], capture_output=True, text=True,
                                 env={"PATH": "/usr/bin:/bin", "TMPDIR": tmp}, timeout=120)
        if out.returncode != 0:
            return json.dumps({"error": "FERB's records couldn't be read in this replay"}), True
        answer = json.loads(out.stdout)
        return answer["text"], bool(answer["is_error"])

    def recorded_look(self, tool, args):
        """The newest result of `tool` at the same place, recorded and finished before the check began."""
        r = self.request
        con = sqlite3.connect("file:%s?mode=ro" % self.spans, uri=True)
        try:
            rows = con.execute(
                "SELECT input_json, output_json FROM spans WHERE kind = 'tool.call' AND task_id IN (?, ?) AND "
                "rowid < ? AND json_extract(input_json, '$.tool') = ? AND output_json IS NOT NULL AND error IS NULL "
                "AND ended_at IS NOT NULL AND ended_at <= ? ORDER BY rowid DESC",
                (r["task_id"], r["tree_id"], r["before_rowid"], tool, r["check_started"])).fetchall()
        finally:
            con.close()
        want = {k: args[k] for k in PLACE_KEYS if args.get(k) not in (None, "")}
        for input_json, output_json in rows:
            had = (json.loads(input_json).get("args") or {})
            out = json.loads(output_json)
            if all(had.get(k) == v or (isinstance(out, dict) and out.get(k) == v) for k, v in want.items()):
                return out
        return None

    # -- the protocol

    def handle(self, line):
        """The answer frame for one input line, or None."""
        try:
            msg = json.loads(line)
        except ValueError:
            return None
        if not isinstance(msg, dict) or not isinstance(msg.get("method"), str):
            return None
        method = msg["method"]
        params = msg.get("params")
        if params is not None and not isinstance(params, dict):
            return None
        if "id" not in msg:
            return None  # a notification: notifications/initialized, notifications/cancelled
        ident = msg["id"]
        if method == "initialize":
            version = valid_initialize(params)
            if version is None:
                return error_frame(ident, -32602, "Invalid request parameters", "")
            self.initialized = True
            return result_frame(ident, {"capabilities": {"experimental": {}, "tools": {"listChanged": False}},
                                        "protocolVersion": version, "serverInfo": {"name": "ferb", "version": "1"}})
        if method == "ping":
            return result_frame(ident, {})
        if not self.initialized:
            return error_frame(ident, -32602, "Invalid request parameters", "")
        if method == "tools/list":
            return result_frame(ident, {"tools": self.listing()})
        if method == "tools/call":
            p = params or {}
            if not isinstance(p.get("name"), str) or not (p.get("arguments") is None
                                                          or isinstance(p.get("arguments"), dict)):
                return error_frame(ident, -32602, "Invalid request parameters", "")
            return result_frame(ident, self.call(p))
        return error_frame(ident, -32601, "Method not found", method)

    def serve(self, inp, out):
        for line in inp:
            frame = self.handle(line)
            if frame is not None:
                out.write(frame + "\n")
                out.flush()


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--request", required=True)
    ap.add_argument("--spans", required=True)
    ap.add_argument("--harness", required=True)
    ap.add_argument("--log")
    a = ap.parse_args(argv)
    with open(a.request, encoding="utf-8") as f:
        request = json.load(f)
    StandIn(request, a.spans, a.harness, a.log).serve(sys.stdin, sys.stdout)


if __name__ == "__main__":
    main()
