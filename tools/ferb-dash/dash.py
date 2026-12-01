#!/usr/bin/env python3
"""ferb-dash: a local, read-only dashboard over FERB's databases.

Run:  python3 -I tools/ferb-dash/dash.py [--no-open] [--port N]

What it reads (found by glob at start):
  ~/.ferb/ferb.db                     the live store (WAL, written by the daemon): opened with mode=ro
  ~/.ferb/ferb.db.fresh-*             earlier fresh installs (main files only)
  ~/FERB-archive-*/.ferb/ferb.db      archived stores (the Python era included)

Safety:
  - Every database is opened read-only, and the connection runs with PRAGMA query_only.
  - A copy that is not being written is opened with immutable=1 when it has no WAL content; when its WAL holds
    data, with mode=ro&readonly_shm=1, which reads the WAL without writing the -shm file (plain mode=ro would).
  - Nothing is copied or written anywhere. The server listens on 127.0.0.1 only, needs a random token on every
    request and refuses any Host header but 127.0.0.1:<port> or localhost:<port>.
  - The page loads nothing from the network: its HTML, CSS and JS are all inline below.

Python standard library only.
"""

import argparse
import datetime as dt
import functools
import glob
import hmac
import http.server
import json
import os
import re
import secrets
import socketserver
import sqlite3
import sys
import threading
import time
import urllib.parse
import webbrowser

PAGE = 50
MAX_SPANS = 4000
MAX_JOURNAL = 1500
CHUNK = 400

# ---------------------------------------------------------------------------------------------------------- helpers


@functools.lru_cache(maxsize=200_000)
def ts(s):
    """An ISO 8601 string as epoch seconds, or None."""
    if not s or not isinstance(s, str):
        return None
    try:
        d = dt.datetime.fromisoformat(s.replace("Z", "+00:00"))
    except ValueError:
        return None
    if d.tzinfo is None:
        d = d.astimezone()
    return d.timestamp()


def ms_between(a, b):
    ta, tb = ts(a), ts(b)
    if ta is None or tb is None:
        return None
    return round((tb - ta) * 1000)


def loads(s):
    if s is None:
        return None
    try:
        return json.loads(s)
    except (ValueError, TypeError):
        return s


def obj(v):
    """A dict out of a value that may be a dict, a JSON string holding one, or anything else."""
    if isinstance(v, dict):
        return v
    if isinstance(v, str) and v[:1] == "{":
        try:
            p = json.loads(v)
            return p if isinstance(p, dict) else {}
        except ValueError:
            return {}
    return {}


def num(v):
    return v if isinstance(v, (int, float)) and not isinstance(v, bool) else None


def chunks(seq, n=CHUNK):
    seq = list(seq)
    for i in range(0, len(seq), n):
        yield seq[i:i + n]


def pct(values, p):
    v = sorted(x for x in values if x is not None)
    if not v:
        return None
    k = max(0, min(len(v) - 1, int(round(p / 100 * len(v) + 0.5)) - 1))
    return v[k]


def median(values):
    v = sorted(x for x in values if x is not None)
    if not v:
        return None
    m = len(v) // 2
    return v[m] if len(v) % 2 else (v[m - 1] + v[m]) / 2


def tree_where(root_id):
    """Mirrors ferb_store::spans::tree_where: the root's own spans and every `<root>.…` id, as a range on the
    task_id index ("/" is the character right after ".")."""
    return "(task_id = ? OR (task_id >= ? AND task_id < ?))", [root_id, root_id + ".", root_id + "/"]


HEAD_FIELDS = ("tool", "runtime", "role", "operation", "label", "step", "goal", "reason", "question")
HEAD_RX = {k: re.compile(r'"%s"\s*:\s*"((?:[^"\\]|\\.){0,120})' % k) for k in HEAD_FIELDS}
RID_RX = re.compile(r'"request_id"\s*:\s*"([^"\\]+)"')


def head_label(head):
    """A short label from the first few hundred characters of a span's input."""
    if not head:
        return ""
    for k in HEAD_FIELDS:
        m = HEAD_RX[k].search(head)
        if m:
            v = m.group(1).replace('\\"', '"')
            return v if k in ("tool", "runtime", "role", "operation") else f"{k}: {v}"
    return ""


# ---------------------------------------------------------------------------------------------------------- sources


class SourceError(Exception):
    pass


class Source:
    def __init__(self, sid, path, live=False):
        self.id = sid
        self.path = path
        self.live = live
        self.lock = threading.Lock()
        self._index = None
        self._sig = None
        self._cols = None
        self.build_ms = None
        self.mode, self.uri, self.error = self._choose_mode()

    def _choose_mode(self):
        q = urllib.parse.quote(self.path, safe="/")
        if self.live:
            # The daemon writes it: read it as a WAL reader would (never immutable, which reads it stale).
            return "live, mode=ro", f"file:{q}?mode=ro", None
        wal, shm = self.path + "-wal", self.path + "-shm"
        if os.path.exists(wal) and os.path.getsize(wal) > 0:
            if not os.path.exists(shm):
                return "skipped", None, "has WAL content but no -shm file: reading it would create one"
            return "mode=ro, readonly_shm (WAL read in place)", f"file:{q}?mode=ro&readonly_shm=1", None
        return "mode=ro, immutable", f"file:{q}?mode=ro&immutable=1", None

    def connect(self):
        if self.uri is None:
            raise SourceError(self.error)
        c = sqlite3.connect(self.uri, uri=True, timeout=5, check_same_thread=False, autocommit=True)
        c.execute("PRAGMA query_only = 1")
        return c

    def cols(self, c):
        if self._cols is None:
            names = [r[0] for r in c.execute("SELECT name FROM sqlite_master WHERE type = 'table'")]
            cols = {}
            for n in names:
                if n.startswith("sqlite_") or "fts" in n:
                    continue
                cols[n] = {r[1] for r in c.execute(f'PRAGMA table_info("{n}")')}
            self._cols = cols
        return self._cols

    def has(self, c, table, *columns):
        t = self.cols(c).get(table)
        return t is not None and all(x in t for x in columns)

    def signature(self, c):
        if not self.live and self._sig is not None:
            return self._sig
        parts = []
        if self.has(c, "spans"):
            parts.append(c.execute("SELECT max(rowid) FROM spans").fetchone()[0])
        if self.has(c, "journal", "seq"):
            parts.append(c.execute("SELECT max(seq) FROM journal").fetchone()[0])
        if self.has(c, "tasks", "updated_at"):
            parts.append(tuple(c.execute("SELECT count(*), max(updated_at) FROM tasks").fetchone()))
        if self.has(c, "chat_entries"):
            parts.append(c.execute("SELECT max(rowid) FROM chat_entries").fetchone()[0])
        return tuple(parts)

    def index(self):
        """The source's request and task summaries, rebuilt only when the store changed."""
        with self.lock:
            c = self.connect()
            try:
                sig = self.signature(c)
                if self._index is not None and sig == self._sig:
                    return self._index
                t0 = time.perf_counter()
                self._index = build_index(self, c)
                self.build_ms = round((time.perf_counter() - t0) * 1000)
                self._sig = sig
                return self._index
            finally:
                c.close()


def discover(home):
    """Every FERB database under `home`, the live one first, then fresh installs, then archives (newest first)."""
    found, seen = [], set()

    def add(sid, path, live=False):
        base, n = sid, 2
        while sid in seen:
            sid, n = f"{base}-{n}", n + 1
        seen.add(sid)
        found.append(Source(sid, path, live))

    live = os.path.join(home, ".ferb", "ferb.db")
    if os.path.isfile(live):
        add("live", live, live=True)
    eh = glob.escape(home)
    fresh = [p for p in glob.glob(os.path.join(eh, ".ferb", "ferb.db.fresh-*"))
             if os.path.isfile(p) and not p.endswith(("-wal", "-shm", "-journal"))]
    for p in sorted(fresh, reverse=True):
        add(os.path.basename(p)[len("ferb.db."):], p)
    arch = [p for p in glob.glob(os.path.join(eh, "FERB-archive-*", ".ferb", "ferb.db")) if os.path.isfile(p)]
    for p in sorted(arch, key=os.path.getmtime, reverse=True):
        add(os.path.basename(os.path.dirname(os.path.dirname(p))).removeprefix("FERB-"), p)
    return found


# ---------------------------------------------------------------------------------------------------------- index


def ended_of(decided_kind, journal_kinds, has_error, n_tasks):
    if has_error or "chat.failed" in journal_kinds:
        return "error"
    m = {"reply": "reply", "task": "hand-off", "tasks": "hand-off", "clarify": "question", "question": "question",
         "control": "control"}
    if decided_kind:
        return m.get(decided_kind, decided_kind)
    if "chat.clarify" in journal_kinds:
        return "question"
    if "chat.plan" in journal_kinds or n_tasks:
        return "hand-off"
    if "chat.reply" in journal_kinds:
        return "reply"
    return ""


def build_index(src, c):
    reqs = {}

    def req(rid):
        r = reqs.get(rid)
        if r is None:
            r = reqs[rid] = {"rid": rid, "src": src.id, "at": None, "text": None, "msg_seq": None,
                             "_spans": [], "_jk": set()}
        return r

    # 1. the owner's messages: the journal (indexed by kind), then the chat records
    if src.has(c, "journal", "kind", "data_json", "seq", "at"):
        for seq, at, data in c.execute(
                "SELECT seq, at, data_json FROM journal WHERE kind = 'chat.message' ORDER BY seq"):
            d = obj(data)
            rid = d.get("request_id")
            if not isinstance(rid, str) or not rid:
                continue
            r = req(rid)
            r["at"] = r["at"] or at
            r["msg_seq"] = r["msg_seq"] or seq
            if r["text"] is None and isinstance(d.get("text"), str):
                r["text"] = d["text"]
        for kind, data in c.execute(
                "SELECT kind, data_json FROM journal WHERE kind IN "
                "('chat.reply', 'chat.plan', 'chat.clarify', 'chat.failed', 'chat.ack')"):
            rid = obj(data).get("request_id")
            if isinstance(rid, str) and rid in reqs:
                reqs[rid]["_jk"].add(kind)
    if src.has(c, "chat_entries", "kind", "request_id", "created_at", "body_json"):
        for rid, at, body in c.execute(
                "SELECT request_id, created_at, body_json FROM chat_entries "
                "WHERE kind = 'message' AND request_id IS NOT NULL"):
            r = req(rid)
            r["at"] = r["at"] or at
            if r["text"] is None:
                t = obj(body).get("text")
                r["text"] = t if isinstance(t, str) else None
    if src.has(c, "chat_history", "kind", "at", "body_json"):
        for at, body in c.execute("SELECT at, body_json FROM chat_history WHERE kind = 'turn'"):
            b = obj(body)
            rid = b.get("requestID")
            if isinstance(rid, str) and rid:
                r = req(rid)
                r["at"] = r["at"] or at
                if r["text"] is None and isinstance(b.get("request"), str):
                    r["text"] = b["request"]

    # 2. the planner's spans: request_id sits near the start of their input, so read only its first characters
    turns = {}
    if src.has(c, "spans", "kind", "input_json"):
        missing = []
        for sid, kind, st, en, err, head in c.execute(
                "SELECT id, kind, started_at, ended_at, error, substr(input_json, 1, 400) FROM spans "
                "WHERE kind IN ('model.turn', 'planner.prepare', 'planner.reply')"):
            m = RID_RX.search(head or "")
            if not m:
                missing.append((sid, kind, st, en, err))
                continue
            req(m.group(1))["_spans"].append({"id": sid, "kind": kind, "st": st, "en": en, "err": err})
            if kind == "model.turn":
                turns[sid] = m.group(1)
        for part in chunks(missing):
            ids = [p[0] for p in part]
            q = ",".join("?" * len(ids))
            got = dict(c.execute(
                f"SELECT id, json_extract(input_json, '$.request_id') FROM spans WHERE id IN ({q})", ids))
            for sid, kind, st, en, err in part:
                rid = got.get(sid)
                if isinstance(rid, str) and rid:
                    req(rid)["_spans"].append({"id": sid, "kind": kind, "st": st, "en": en, "err": err})
                    if kind == "model.turn":
                        turns[sid] = rid

    turn_out, prep_out = {}, {}
    usage = {}  # turn id -> [usage dicts]
    close = {}
    if turns:
        for part in chunks(turns):
            q = ",".join("?" * len(part))
            for sid, out in c.execute(f"SELECT id, output_json FROM spans WHERE id IN ({q})", part):
                turn_out[sid] = obj(loads(out))
            for pid, kind, inp, out, cost, st in c.execute(
                    f"SELECT parent_id, kind, substr(input_json, 1, 200), output_json, cost_usd, started_at "
                    f"FROM spans WHERE parent_id IN ({q}) AND kind IN ('model.usage', 'model.close')", part):
                o = obj(loads(out))
                if kind == "model.close":
                    close.setdefault(pid, []).append(o)
                    continue
                m = HEAD_RX["runtime"].search(inp or "")
                o["_runtime"] = m.group(1) if m else None
                o["_cost"] = num(o.get("cost_usd")) if num(o.get("cost_usd")) is not None else num(cost)
                o["_st"] = st
                usage.setdefault(pid, []).append(o)
    prep_ids = [s["id"] for r in reqs.values() for s in r["_spans"] if s["kind"] == "planner.prepare"]
    for part in chunks(prep_ids):
        q = ",".join("?" * len(part))
        for sid, out in c.execute(f"SELECT id, output_json FROM spans WHERE id IN ({q})", part):
            prep_out[sid] = obj(loads(out))

    # 3. tasks
    tasks = []
    n_tasks = {}
    if src.has(c, "tasks", "id"):
        want = ["id", "tree_id", "parent_id", "request_id", "goal", "identity", "role", "status",
                "created_at", "updated_at"]
        have = src.cols(c)["tasks"]
        sel = ", ".join(w if w in have else f"NULL AS {w}" for w in want)
        span_time = {}
        if src.has(c, "spans", "kind", "task_id"):
            for tid, st, en in c.execute(
                    "SELECT task_id, min(started_at), max(ended_at) FROM spans "
                    "WHERE kind IN ('task', 'worker') AND task_id IS NOT NULL GROUP BY task_id"):
                span_time[tid] = (st, en)
        for row in c.execute(f"SELECT {sel} FROM tasks"):
            t = dict(zip(want, row))
            t["src"] = src.id
            st, en = span_time.get(t["id"], (None, None))
            t["duration_ms"] = ms_between(st, en) if st and en else ms_between(t["created_at"], t["updated_at"])
            t["duration_from"] = "spans" if st and en else "created→updated"
            t["goal"] = (t["goal"] or "")[:400]
            tasks.append(t)
            if t["request_id"]:
                n_tasks[t["request_id"]] = n_tasks.get(t["request_id"], 0) + 1
        tasks.sort(key=lambda t: ts(t["created_at"]) or 0, reverse=True)

    # 4. one summary per request
    out = {}
    for rid, r in reqs.items():
        sp = r["_spans"]
        preps = [s for s in sp if s["kind"] == "planner.prepare"]
        trns = sorted((s for s in sp if s["kind"] == "model.turn"), key=lambda s: ts(s["st"]) or 0)
        reps = [s for s in sp if s["kind"] == "planner.reply"]
        starts = [s["st"] for s in preps] or ([r["at"]] if r["at"] else []) or [s["st"] for s in trns]
        intake = min(starts, key=lambda x: ts(x) or 0) if starts else None
        ends = [s["en"] for s in reps + trns if s["en"]]
        end = max(ends, key=lambda x: ts(x) or 0) if ends else None
        us = sorted((u for s in trns for u in usage.get(s["id"], [])), key=lambda u: ts(u["_st"]) or 0)
        tok = {"in": 0, "cached": 0, "write": 0, "out": 0, "reasoning": 0}
        cost, think, any_usage = 0.0, None, False
        runtimes, models = [], []
        ttft, gen = None, None
        for u in us:
            any_usage = True
            for k, f in (("in", "input_tokens"), ("cached", "cached_input_tokens"), ("write", "cache_write_tokens"),
                         ("out", "output_tokens"), ("reasoning", "reasoning_tokens")):
                tok[k] += num(u.get(f)) or 0
            cost += u["_cost"] or 0
            if u["_runtime"] and u["_runtime"] not in runtimes:
                runtimes.append(u["_runtime"])
            if isinstance(u.get("model"), str) and u["model"] not in models:
                models.append(u["model"])
            blocks = u.get("blocks") if isinstance(u.get("blocks"), list) else []
            if "thinking" in blocks or (num(u.get("reasoning_tokens")) or 0) > 0:
                think = True
            elif think is None and ("blocks" in u or "reasoning_tokens" in u):
                think = False
            tm = obj(u.get("timing"))
            if ttft is None and num(tm.get("ttft_ms")) is not None:
                ttft = tm["ttft_ms"]
            if num(tm.get("generate_ms")) is not None:
                gen = (gen or 0) + tm["generate_ms"]
        if not any_usage:
            for s in trns:
                u = obj(turn_out.get(s["id"], {}).get("usage"))
                if u:
                    any_usage = True
                    tok["in"] += num(u.get("input_tokens")) or 0
                    tok["cached"] += num(u.get("cached_input_tokens")) or 0
                    tok["write"] += num(u.get("cache_write_tokens")) or 0
                    tok["out"] += num(u.get("output_tokens")) or 0
        first_text = None
        decided_kind = None
        model_ms = 0
        ready, start_steps = None, None
        for s in trns:
            o = turn_out.get(s["id"], {})
            tm = obj(o.get("timing"))
            call = obj(tm.get("call"))
            # ORCH-781: the front door's run took a program started ahead, or why not (the first turn that says)
            if ready is None and isinstance(call.get("ready_program"), dict):
                ready = call["ready_program"]
                start_steps = obj(call.get("start_steps_ms")) or None
            if first_text is None and num(tm.get("first_text_ms")) is not None:
                first_text = tm["first_text_ms"]
            model_ms += num(obj(tm.get("steps_ms")).get("model_call")) or 0
            d = obj(o.get("decided"))
            if isinstance(d.get("kind"), str):
                decided_kind = d["kind"]
        err = any(s["err"] for s in sp)
        out[rid] = {
            "rid": rid, "src": src.id, "at": r["at"] or intake, "ts": ts(r["at"] or intake) or 0,
            "text": (r["text"] or "")[:600], "has_text": r["text"] is not None, "msg_seq": r["msg_seq"],
            "turns": len(trns), "runtimes": runtimes, "models": models,
            "total_ms": ms_between(intake, end) if intake and end else None,
            "first_text_ms": first_text, "ttft_ms": ttft, "generate_ms": gen, "model_ms": model_ms or None,
            "tokens": tok if any_usage else None, "thinking": think, "cost": round(cost, 6) if any_usage else None,
            "ended": ended_of(decided_kind, r["_jk"], err, n_tasks.get(rid, 0)), "tasks": n_tasks.get(rid, 0),
            "error": err, "span_ids": [s["id"] for s in sp],
            "prepare_ms": num(prep_out.get(preps[0]["id"], {}).get("total_ms")) if preps else None,
            "ready": ready, "start_steps": start_steps,
        }
    order = sorted(out, key=lambda k: out[k]["ts"], reverse=True)
    return {"requests": out, "order": order, "tasks": tasks}


# ---------------------------------------------------------------------------------------------------------- app


class App:
    def __init__(self, sources):
        self.sources = sources
        self.by_id = {s.id: s for s in sources}

    def src(self, sid):
        s = self.by_id.get(sid)
        if s is None:
            raise KeyError(f"no source {sid!r}")
        return s

    def chosen(self, sid):
        if not sid or sid == "all":
            return [s for s in self.sources if s.uri]
        return [self.src(sid)]

    def all_requests(self, sid):
        rows, seen = [], {}
        for s in self.chosen(sid):
            try:
                ix = s.index()
            except (sqlite3.Error, SourceError):
                continue
            for rid in ix["order"]:
                if rid in seen:
                    seen[rid].setdefault("also_in", []).append(s.id)
                    continue
                r = dict(ix["requests"][rid])  # a copy: the cached index stays as built
                seen[rid] = r
                rows.append(r)
        rows.sort(key=lambda r: r["ts"], reverse=True)
        return rows

    def all_tasks(self, sid):
        rows, seen, texts = [], {}, {}
        for s in self.chosen(sid):
            try:
                ix = s.index()
            except (sqlite3.Error, SourceError):
                continue
            for rid, r in ix["requests"].items():
                if r["has_text"]:
                    texts.setdefault(rid, r["text"])
            for t in ix["tasks"]:
                if t["id"] in seen:
                    seen[t["id"]].setdefault("also_in", []).append(s.id)
                    continue
                t = dict(t)
                seen[t["id"]] = t
                rows.append(t)
        for t in rows:
            t["message"] = (texts.get(t["request_id"]) or "")[:300]
        rows.sort(key=lambda t: ts(t["created_at"]) or 0, reverse=True)
        return rows

    # -- views

    def sources_view(self):
        out = []
        for s in self.sources:
            d = {"id": s.id, "path": s.path, "mode": s.mode, "error": s.error, "live": s.live}
            try:
                st = os.stat(s.path)
                d["size"] = st.st_size
                d["mtime"] = dt.datetime.fromtimestamp(st.st_mtime).isoformat(timespec="seconds")
                wal = s.path + "-wal"
                d["wal_size"] = os.path.getsize(wal) if os.path.exists(wal) else None
            except OSError as e:
                d["error"] = str(e)
            if s.uri:
                try:
                    c = s.connect()
                    try:
                        counts = {}
                        for t in ("spans", "tasks", "journal", "chat_entries", "chat_history", "resource_samples"):
                            if s.has(c, t):
                                counts[t] = c.execute(f'SELECT count(*) FROM "{t}"').fetchone()[0]
                        lo, hi = None, None
                        if s.has(c, "spans", "started_at"):
                            lo, hi = c.execute("SELECT min(started_at), max(started_at) FROM spans").fetchone()
                        if s.has(c, "journal", "at", "seq"):
                            jl = c.execute("SELECT at FROM journal ORDER BY seq LIMIT 1").fetchone()
                            jh = c.execute("SELECT at FROM journal ORDER BY seq DESC LIMIT 1").fetchone()
                            for v in (jl and jl[0], jh and jh[0]):
                                if v and (lo is None or (ts(v) or 0) < (ts(lo) or 0)):
                                    lo = v
                                if v and (hi is None or (ts(v) or 0) > (ts(hi) or 0)):
                                    hi = v
                        d["counts"], d["first"], d["last"] = counts, lo, hi
                    finally:
                        c.close()
                    ix = s.index()
                    d["counts"]["requests"] = len(ix["requests"])
                    d["build_ms"] = s.build_ms
                except (sqlite3.Error, SourceError) as e:
                    d["error"] = str(e)
            out.append(d)
        return {"sources": out}

    def requests_view(self, q):
        t0 = time.perf_counter()
        rows = self.all_requests(q.get("src"))
        runtimes = sorted({rt for r in rows for rt in r["runtimes"]})
        text = (q.get("q") or "").strip().lower()
        rt = q.get("runtime") or ""
        d_from, d_to = q.get("from") or "", q.get("to") or ""
        ended = q.get("ended") or ""
        try:
            slow = float(q.get("slow") or 0)
        except ValueError:
            slow = 0
        sel = []
        for r in rows:
            if text and text not in (r["text"] or "").lower() and not r["rid"].startswith(text):
                continue
            if rt and rt not in r["runtimes"]:
                continue
            day = (r["at"] or "")[:10]
            if d_from and day < d_from or d_to and day > d_to:
                continue
            if slow and (r["total_ms"] is None or r["total_ms"] < slow * 1000):
                continue
            if ended and r["ended"] != ended:
                continue
            sel.append(r)
        page = max(1, int(q.get("page") or 1))
        rows_out = [{k: v for k, v in r.items() if k != "span_ids"} for r in sel[(page - 1) * PAGE:page * PAGE]]
        return {"rows": rows_out, "total": len(sel), "page": page, "pages": max(1, -(-len(sel) // PAGE)),
                "runtimes": runtimes, "took_ms": round((time.perf_counter() - t0) * 1000)}

    def tasks_view(self, q):
        t0 = time.perf_counter()
        rows = self.all_tasks(q.get("src"))
        statuses = sorted({t["status"] or "" for t in rows})
        roles = sorted({t["role"] or "" for t in rows})
        text = (q.get("q") or "").strip().lower()
        st, role, roots = q.get("status") or "", q.get("role") or "", q.get("roots") == "1"
        sel = []
        for t in rows:
            if st and t["status"] != st or role and t["role"] != role:
                continue
            if roots and t["parent_id"]:
                continue
            if text and text not in (t["goal"] or "").lower() and text not in (t["message"] or "").lower() \
                    and not t["id"].startswith(text) and text not in (t["identity"] or "").lower():
                continue
            sel.append(t)
        page = max(1, int(q.get("page") or 1))
        return {"rows": sel[(page - 1) * PAGE:page * PAGE], "total": len(sel), "page": page,
                "pages": max(1, -(-len(sel) // PAGE)), "statuses": statuses, "roles": roles,
                "took_ms": round((time.perf_counter() - t0) * 1000)}

    def summary_view(self, q):
        t0 = time.perf_counter()
        rows = self.all_requests(q.get("src"))
        groups = {}
        for r in rows:
            day = (r["at"] or "")[:10] or "?"
            rt = r["runtimes"][0] if r["runtimes"] else "(none)"
            for key in ((day, rt), (day, "*"), ("*", rt), ("*", "*")):
                groups.setdefault(key, []).append(r)

        def stats(rs):
            tk = [r["tokens"] for r in rs if r["tokens"]]
            return {
                "count": len(rs),
                "total_med": median(r["total_ms"] for r in rs), "total_p90": pct((r["total_ms"] for r in rs), 90),
                "first_med": median(r["first_text_ms"] for r in rs),
                "first_p90": pct((r["first_text_ms"] for r in rs), 90),
                "ttft_med": median(r["ttft_ms"] for r in rs),
                "in": sum(t["in"] for t in tk), "cached": sum(t["cached"] for t in tk),
                "write": sum(t["write"] for t in tk), "out": sum(t["out"] for t in tk),
                "cost": round(sum(r["cost"] or 0 for r in rs), 4),
                "thinking": sum(1 for r in rs if r["thinking"]),
            }

        out = [{"day": d, "runtime": rt, **stats(rs)} for (d, rt), rs in groups.items()]
        out.sort(key=lambda g: (g["day"] != "*", g["day"]), reverse=False)
        res = {"groups": out, "resources": self.resources(q.get("src")),
               "took_ms": round((time.perf_counter() - t0) * 1000)}
        return res

    def ready_view(self, q):
        """ORCH-781: the front door's ready programs, for the owner's own measurement: each front-door message (a
        ready program used or a fresh start and why, its age and trigger, the start's steps, first text, tokens),
        each Codex warm-up (timing, tokens), and each program that waited (memory and CPU each minute, its end)."""
        t0 = time.perf_counter()
        msgs = []
        for r in self.all_requests(q.get("src")):
            f = r.get("ready")
            if not isinstance(f, dict):
                continue
            steps = r.get("start_steps") or {}
            msgs.append({
                "rid": r["rid"], "src": r["src"], "at": r["at"], "text": (r["text"] or "")[:160],
                "runtime": r["runtimes"][0] if r["runtimes"] else None, "taken": bool(f.get("taken")),
                "reason": f.get("reason") or ("taken" if f.get("taken") else "none"), "why": f.get("why"),
                "age_ms": num(f.get("age_ms")), "trigger": f.get("trigger"), "id": f.get("id"),
                "start_steps": steps, "start_ms": sum(num(v) or 0 for v in steps.values()) if steps else None,
                "first_text_ms": r["first_text_ms"], "ttft_ms": r["ttft_ms"], "total_ms": r["total_ms"],
                "tokens": r["tokens"],
            })
        groups = {}
        for m in msgs:
            for key in ((m["runtime"] or "?", m["taken"]), ("*", m["taken"])):
                groups.setdefault(key, []).append(m)
        compare = []
        for (rt, taken), ms in sorted(groups.items(), key=lambda kv: (kv[0][0] != "*", kv[0][0], not kv[0][1])):
            compare.append({
                "runtime": rt, "taken": taken, "count": len(ms),
                "first_med": median(m["first_text_ms"] for m in ms),
                "first_p90": pct((m["first_text_ms"] for m in ms), 90),
                "start_med": median(m["start_ms"] for m in ms), "total_med": median(m["total_ms"] for m in ms),
                "cached": sum((m["tokens"] or {}).get("cached", 0) for m in ms),
                "in": sum((m["tokens"] or {}).get("in", 0) for m in ms),
            })
        reasons = {}
        for m in msgs:
            reasons[m["reason"]] = reasons.get(m["reason"], 0) + 1
        warm, programs = [], []
        for s in self.chosen(q.get("src")):
            try:
                c = s.connect()
            except SourceError:
                continue
            try:
                if not s.has(c, "spans", "kind", "input_json", "output_json", "parent_id"):
                    continue
                for sid, st, en, inp, out in c.execute(
                        "SELECT id, started_at, ended_at, input_json, output_json FROM spans "
                        "WHERE kind = 'model.usage' AND json_extract(input_json, '$.warm_up') = 1 "
                        "ORDER BY started_at DESC LIMIT 2000"):
                    o, i = obj(loads(out)), obj(loads(inp))
                    warm.append({"src": s.id, "at": st, "runtime": i.get("runtime"), "id": o.get("ready_id"),
                                 "status": o.get("status"), "instructions": o.get("instructions"),
                                 "thread_ms": num(o.get("thread_ms")), "first_text_ms": num(o.get("first_text_ms")),
                                 "total_ms": num(o.get("total_ms")), "in": num(o.get("input_tokens")),
                                 "cached": num(o.get("cached_input_tokens")), "out": num(o.get("output_tokens")),
                                 "error": o.get("error")})
                samples = {}
                for pid, n, mres, ares, mfp, cpu in c.execute(
                        "SELECT parent_id, count(*), max(json_extract(output_json, '$.resident_bytes')), "
                        "avg(json_extract(output_json, '$.resident_bytes')), "
                        "max(json_extract(output_json, '$.footprint_bytes')), "
                        "sum(json_extract(output_json, '$.cpu_s')) FROM spans "
                        "WHERE kind = 'runtime.ready.sample' GROUP BY parent_id"):
                    samples[pid] = {"samples": n, "max_resident": mres, "avg_resident": ares, "max_footprint": mfp,
                                    "cpu_s": cpu}
                for sid, st, en, inp, out in c.execute(
                        "SELECT id, started_at, ended_at, input_json, output_json FROM spans "
                        "WHERE kind = 'runtime.ready' ORDER BY started_at DESC LIMIT 2000"):
                    i, o = obj(loads(inp)), obj(loads(out))
                    sm = samples.get(sid, {})
                    age = num(o.get("age_ms"))
                    programs.append({"src": s.id, "at": st, "ended_at": en, "runtime": i.get("runtime"),
                                     "id": i.get("id"), "trigger": i.get("trigger"), "model": i.get("model"),
                                     "effort": i.get("effort"), "why": o.get("why") if en else "(waiting or lost)",
                                     "age_ms": age, **sm,
                                     "cpu_per_min": round(sm["cpu_s"] * 60000 / age, 3)
                                     if sm.get("cpu_s") is not None and age else None})
            except sqlite3.Error:
                continue
            finally:
                c.close()
        ends = {}
        for p in programs:
            ends[p["why"]] = ends.get(p["why"], 0) + 1
        page = max(1, int(q.get("page") or 1))
        return {"compare": compare, "reasons": reasons, "messages": msgs[(page - 1) * PAGE:page * PAGE],
                "total": len(msgs), "page": page, "pages": max(1, -(-len(msgs) // PAGE)),
                "warm_ups": warm[:200], "warm_total": len(warm), "programs": programs[:200],
                "program_total": len(programs), "ends": ends,
                "took_ms": round((time.perf_counter() - t0) * 1000)}

    def resources(self, sid):
        days = {}
        for s in self.chosen(sid):
            try:
                c = s.connect()
            except SourceError:
                continue
            try:
                if not s.has(c, "resource_samples", "day", "window_s", "cpu_s"):
                    continue
                hv = s.cols(c)["resource_samples"]
                fp = "max(footprint)" if "footprint" in hv else "NULL"
                db = "max(db_bytes)" if "db_bytes" in hv else "NULL"
                ch = "sum(child_cpu_s)" if "child_cpu_s" in hv else "0"
                for day, n, win, cpu, cpu2, mfp, mdb in c.execute(
                        f"SELECT day, count(*), sum(window_s), sum(cpu_s), {ch}, {fp}, {db} "
                        f"FROM resource_samples GROUP BY day"):
                    d = days.setdefault(day, {"day": day, "samples": 0, "window_s": 0, "cpu_s": 0, "child_cpu_s": 0,
                                              "max_footprint": None, "max_db": None, "src": []})
                    d["samples"] += n
                    d["window_s"] += win or 0
                    d["cpu_s"] += cpu or 0
                    d["child_cpu_s"] += cpu2 or 0
                    d["max_footprint"] = max(filter(None, [d["max_footprint"], mfp]), default=None)
                    d["max_db"] = max(filter(None, [d["max_db"], mdb]), default=None)
                    d["src"].append(s.id)
            except sqlite3.Error:
                continue
            finally:
                c.close()
        return sorted(days.values(), key=lambda d: d["day"], reverse=True)

    # -- detail

    @staticmethod
    def span_meta(c, where, params, limit=MAX_SPANS):
        cols = ("rowid, id, parent_id, task_id, kind, started_at, ended_at, substr(error, 1, 500), cost_usd, "
                "substr(summary, 1, 300), origin, substr(input_json, 1, 400), octet_length(input_json), "
                "octet_length(output_json)")
        rows = c.execute(f"SELECT {cols} FROM spans WHERE {where} ORDER BY rowid LIMIT {int(limit)}", params)
        out = []
        for (rowid, sid, pid, tid, kind, st, en, err, cost, summ, origin, head, lin, lout) in rows:
            out.append({"id": sid, "parent_id": pid, "task_id": tid, "kind": kind, "started_at": st,
                        "ended_at": en, "error": err, "cost": cost, "summary": summ, "origin": origin,
                        "label": head_label(head), "in_bytes": lin, "out_bytes": lout, "rowid": rowid})
        return out

    @staticmethod
    def arrange(spans, base):
        """Spans in tree order (parent before children, siblings by start), with depth and offsets from base."""
        by_id = {s["id"]: s for s in spans}
        kids = {}
        roots = []
        for s in spans:
            p = s["parent_id"]
            if p and p in by_id and p != s["id"]:
                kids.setdefault(p, []).append(s)
            else:
                roots.append(s)
        key = lambda s: (ts(s["started_at"]) or 0, s["rowid"])  # noqa: E731
        out, seen = [], set()

        def walk(s, depth):
            if s["id"] in seen:
                return
            seen.add(s["id"])
            s["depth"] = depth
            s["off_ms"] = ms_between(base, s["started_at"]) if base else None
            s["dur_ms"] = ms_between(s["started_at"], s["ended_at"]) if s["ended_at"] else None
            out.append(s)
            for k in sorted(kids.get(s["id"], []), key=key):
                walk(k, depth + 1)

        for r in sorted(roots, key=key):
            walk(r, 0)
        for s in spans:  # cycles, if any
            if s["id"] not in seen:
                walk(s, 0)
        return out

    def collect_tree(self, c, ids, trees):
        """Spans by id, their descendants (by parent_id, indexed) and every span of the given task trees."""
        got = {}

        def add(rows):
            for s in rows:
                got.setdefault(s["id"], s)

        for part in chunks(ids):
            add(self.span_meta(c, f"id IN ({','.join('?' * len(part))})", part))
        for root in trees:
            if len(got) >= MAX_SPANS:
                break
            w, p = tree_where(root)
            add(self.span_meta(c, w, p, MAX_SPANS - len(got)))
        frontier = list(got)
        for _ in range(8):
            if not frontier or len(got) >= MAX_SPANS:
                break
            new = []
            for part in chunks(frontier):
                rows = self.span_meta(c, f"parent_id IN ({','.join('?' * len(part))})", part,
                                      MAX_SPANS - len(got))
                for s in rows:
                    if s["id"] not in got:
                        got[s["id"]] = s
                        new.append(s["id"])
            frontier = new
        return list(got.values())

    def journal_for(self, s, c, needles, from_seq=None):
        if not s.has(c, "journal", "seq", "data_json") or not needles:
            return []
        cond = " OR ".join("instr(data_json, ?) > 0" for _ in needles)
        lo = max(0, (from_seq or 0) - 50)
        orig = ", origin" if s.has(c, "journal", "origin") else ", NULL"
        rows = c.execute(f"SELECT seq, id, at, kind, data_json{orig} FROM journal WHERE seq >= ? AND ({cond}) "
                         f"ORDER BY seq LIMIT {MAX_JOURNAL}", [lo, *needles])
        whole = [re.compile(re.escape(n) + r"(?![A-Za-z0-9_-])") for n in needles]
        out = []
        for seq, jid, at, kind, data, origin in rows:
            if not any(w.search(data) for w in whole):  # instr() also matched longer ids sharing the prefix
                continue
            d = loads(data)
            o = obj(d)
            direct = o.get("request_id") in needles or any(
                isinstance(o.get("task_id"), str) and (o["task_id"] == n or o["task_id"].startswith(n + "."))
                for n in needles)
            out.append({"seq": seq, "id": jid, "at": at, "kind": kind, "data": d, "origin": origin,
                        "direct": bool(direct)})
        return out

    def chat_for(self, s, c, rid, task_ids):
        out = []
        if s.has(c, "chat_entries", "request_id", "task_id", "body_json"):
            have = s.cols(c)["chat_entries"]
            want = ["id", "kind", "state", "request_id", "task_id", "created_at", "updated_at", "body_json"]
            sel = ", ".join(w if w in have else f"NULL AS {w}" for w in want)
            rows = list(c.execute(f"SELECT {sel} FROM chat_entries WHERE request_id = ?", [rid]))
            for part in chunks(task_ids):
                rows += list(c.execute(
                    f"SELECT {sel} FROM chat_entries WHERE task_id IN ({','.join('?' * len(part))})", part))
            seen = set()
            for row in rows:
                d = dict(zip(want, row))
                if d["id"] in seen:
                    continue
                seen.add(d["id"])
                d["body"] = loads(d.pop("body_json"))
                d["table"] = "chat_entries"
                out.append(d)
        if s.has(c, "chat_history", "body_json", "kind", "at"):
            needles = [rid, *task_ids[:20]]
            cond = " OR ".join("instr(body_json, ?) > 0" for _ in needles)
            for cid, kind, at, body in c.execute(
                    f"SELECT id, kind, at, body_json FROM chat_history WHERE {cond} ORDER BY at", needles):
                out.append({"id": cid, "kind": kind, "created_at": at, "body": loads(body), "table": "chat_history"})
        out.sort(key=lambda d: ts(d.get("created_at")) or 0)
        return out

    def find_request(self, sid, rid):
        for s in self.chosen(sid):
            ix = s.index()
            if rid in ix["requests"]:
                return s, ix
        raise KeyError(f"no request {rid!r}")

    def request_detail(self, q):
        t0 = time.perf_counter()
        s, ix = self.find_request(q.get("src"), q.get("rid") or "")
        r = ix["requests"][q["rid"]]
        rid = r["rid"]
        tasks = [t for t in ix["tasks"] if t["request_id"] == rid]
        trees = sorted({t["tree_id"] or t["id"] for t in tasks})
        c = s.connect()
        try:
            spans = self.collect_tree(c, r["span_ids"], [rid, *trees])
            base = min((x["started_at"] for x in spans if x["kind"] == "planner.prepare"),
                       key=lambda v: ts(v) or 0, default=None) or r["at"]
            arranged = self.arrange(spans, base)
            # the planner's own records, in full (they are small apart from the turn's input)
            turns = []
            for t in [x for x in arranged if x["kind"] == "model.turn" and x["id"] in r["span_ids"]]:
                o = obj(loads(c.execute("SELECT output_json FROM spans WHERE id = ?", [t["id"]]).fetchone()[0]))
                inp = c.execute(
                    "SELECT json_extract(input_json, '$.context_role'), json_extract(input_json, '$.context_budget_tokens'), "
                    "json_extract(input_json, '$.cacheable_parts'), json_extract(input_json, '$.model_limits'), "
                    "length(json_extract(input_json, '$.context')), length(json_extract(input_json, '$.system_prompt')), "
                    "json_extract(input_json, '$.front_door'), json_extract(input_json, '$.repair'), "
                    "octet_length(input_json) FROM spans WHERE id = ?", [t["id"]]).fetchone()
                kids = []
                for kind, kinp, kout, kst, ken in c.execute(
                        "SELECT kind, substr(input_json, 1, 200), output_json, started_at, ended_at FROM spans "
                        "WHERE parent_id = ? AND kind IN ('model.usage', 'model.close') ORDER BY rowid", [t["id"]]):
                    m = HEAD_RX["runtime"].search(kinp or "")
                    kids.append({"kind": kind, "runtime": m.group(1) if m else None, "out": loads(kout),
                                 "off_ms": ms_between(base, kst), "dur_ms": ms_between(kst, ken)})
                d = o.get("decided")
                turns.append({
                    "id": t["id"], "off_ms": t["off_ms"], "dur_ms": t["dur_ms"], "error": t["error"],
                    "timing": o.get("timing"), "usage": o.get("usage"),
                    "decided": obj(d) if obj(d) else d, "children": kids,
                    "input": {"context_role": inp[0], "context_budget_tokens": inp[1],
                              "cacheable_parts": loads(inp[2]), "model_limits": loads(inp[3]),
                              "context_chars": inp[4], "system_prompt_chars": inp[5], "front_door": inp[6],
                              "repair": inp[7], "input_bytes": inp[8]},
                })
            planner = []
            for x in arranged:
                if x["kind"] in ("planner.prepare", "planner.reply") and x["id"] in r["span_ids"]:
                    o = loads(c.execute("SELECT output_json FROM spans WHERE id = ?", [x["id"]]).fetchone()[0])
                    planner.append({"kind": x["kind"], "off_ms": x["off_ms"], "dur_ms": x["dur_ms"], "out": o})
            task_ids = [t["id"] for t in ix["tasks"] if (t["tree_id"] or t["id"]) in trees]
            journal = self.journal_for(s, c, [rid, *trees], r["msg_seq"])
            chat = self.chat_for(s, c, rid, task_ids)
        finally:
            c.close()
        for j in journal:
            j["off_ms"] = ms_between(base, j["at"])
        for e in chat:
            e["off_ms"] = ms_between(base, e.get("created_at"))
        summ = {k: v for k, v in r.items() if k != "span_ids"}
        return {"request": summ, "base": base, "spans": arranged, "truncated": len(spans) >= MAX_SPANS,
                "turns": turns, "planner": planner, "tasks": tasks, "journal": journal, "chat": chat,
                "context": [x for x in arranged if x["kind"] in ("context.exposure", "context.source")],
                "took_ms": round((time.perf_counter() - t0) * 1000)}

    def task_detail(self, q):
        t0 = time.perf_counter()
        tid = q.get("id") or ""
        for s in self.chosen(q.get("src")):
            ix = s.index()
            task = next((t for t in ix["tasks"] if t["id"] == tid), None)
            if task:
                break
        else:
            raise KeyError(f"no task {tid!r}")
        root = task["tree_id"] or task["id"]
        c = s.connect()
        try:
            have = s.cols(c)["tasks"]
            extra = [x for x in ("outcome_json", "scopes_json", "goal") if x in have]
            row = c.execute(f"SELECT {', '.join(extra)} FROM tasks WHERE id = ?", [tid]).fetchone() if extra else ()
            full = {k: loads(v) for k, v in zip(extra, row or ())}
            w, p = tree_where(root)
            spans = self.span_meta(c, w, p)
            base = min((x["started_at"] for x in spans), key=lambda v: ts(v) or 0, default=task["created_at"])
            arranged = self.arrange(spans, base)
            tree_tasks = [t for t in ix["tasks"] if (t["tree_id"] or t["id"]) == root]
            journal = self.journal_for(s, c, [root], None)
            chat = self.chat_for(s, c, task["request_id"] or "\x00", [t["id"] for t in tree_tasks])
        finally:
            c.close()
        for j in journal:
            j["off_ms"] = ms_between(base, j["at"])
        for e in chat:
            e["off_ms"] = ms_between(base, e.get("created_at"))
        req = ix["requests"].get(task["request_id"])
        return {"task": {**task, **full}, "src": s.id, "base": base, "spans": arranged,
                "truncated": len(spans) >= MAX_SPANS, "tree_tasks": tree_tasks, "journal": journal, "chat": chat,
                "request": {k: v for k, v in req.items() if k != "span_ids"} if req else None,
                "took_ms": round((time.perf_counter() - t0) * 1000)}

    def span_detail(self, q):
        s = self.src(q.get("src") or "")
        c = s.connect()
        try:
            row = c.execute("SELECT id, parent_id, task_id, kind, device_id, started_at, ended_at, input_json, "
                            "output_json, cost_usd, error, origin, summary FROM spans WHERE id = ?",
                            [q.get("id") or ""]).fetchone()
        finally:
            c.close()
        if not row:
            raise KeyError("no such span")
        keys = ("id", "parent_id", "task_id", "kind", "device_id", "started_at", "ended_at", "input", "output",
                "cost_usd", "error", "origin", "summary")
        d = dict(zip(keys, row))
        d["input"], d["output"] = loads(d["input"]), loads(d["output"])
        d["duration_ms"] = ms_between(d["started_at"], d["ended_at"])
        return d


# ---------------------------------------------------------------------------------------------------------- server


class Server(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True
    allow_reuse_address = False

    def __init__(self, app, token, port=0):
        self.app = app
        self.token = token
        super().__init__(("127.0.0.1", port), Handler)


SECURITY_HEADERS = {
    "Cache-Control": "no-store",
    "X-Content-Type-Options": "nosniff",
    "Referrer-Policy": "no-referrer",
    "X-Frame-Options": "DENY",
    "Content-Security-Policy": "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; "
                               "connect-src 'self'; img-src 'self' data:; base-uri 'none'; form-action 'none'; "
                               "frame-ancestors 'none'",
}


class Handler(http.server.BaseHTTPRequestHandler):
    server_version = "ferb-dash"
    sys_version = ""

    def log_message(self, fmt, *args):  # quiet: URLs carry the token
        pass

    def send(self, code, body, ctype="application/json; charset=utf-8"):
        if not isinstance(body, bytes):
            body = json.dumps(body, ensure_ascii=False, default=str).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        for k, v in SECURITY_HEADERS.items():
            self.send_header(k, v)
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def allowed(self, query):
        port = self.server.server_address[1]
        host = self.headers.get("Host", "")
        if host not in (f"127.0.0.1:{port}", f"localhost:{port}"):
            return False
        tok = query.get("t", "")
        return hmac.compare_digest(tok.encode("utf-8", "replace"), self.server.token.encode())

    def do_GET(self):
        u = urllib.parse.urlsplit(self.path)
        query = {k: v[-1] for k, v in urllib.parse.parse_qs(u.query, keep_blank_values=True).items()}
        if not self.allowed(query):
            return self.send(403, {"error": "forbidden"})
        app = self.server.app
        routes = {
            "/api/sources": lambda: app.sources_view(),
            "/api/requests": lambda: app.requests_view(query),
            "/api/request": lambda: app.request_detail(query),
            "/api/tasks": lambda: app.tasks_view(query),
            "/api/task": lambda: app.task_detail(query),
            "/api/span": lambda: app.span_detail(query),
            "/api/summary": lambda: app.summary_view(query),
            "/api/ready": lambda: app.ready_view(query),
        }
        try:
            if u.path == "/":
                return self.send(200, PAGE_HTML.encode("utf-8"), "text/html; charset=utf-8")
            fn = routes.get(u.path)
            if fn is None:
                return self.send(404, {"error": "not found"})
            return self.send(200, fn())
        except KeyError as e:
            return self.send(404, {"error": str(e.args[0] if e.args else e)})
        except (sqlite3.Error, SourceError, ValueError) as e:
            return self.send(500, {"error": f"{type(e).__name__}: {e}"})
        except (BrokenPipeError, ConnectionResetError):
            return None

    do_HEAD = do_GET

    def refuse(self):
        self.send(405, {"error": "read-only"})

    do_POST = do_PUT = do_DELETE = do_PATCH = do_OPTIONS = refuse


def main(argv=None):
    ap = argparse.ArgumentParser(description="FERB's records, read-only, on 127.0.0.1.")
    ap.add_argument("--no-open", action="store_true", help="don't open the browser")
    ap.add_argument("--port", type=int, default=0, help="port (default: a free one)")
    ap.add_argument("--home", default=os.path.expanduser("~"), help=argparse.SUPPRESS)
    a = ap.parse_args(argv)
    sources = discover(a.home)
    if not sources:
        print("No FERB databases found.", file=sys.stderr)
        return 1
    token = secrets.token_urlsafe(24)
    srv = Server(App(sources), token, a.port)
    port = srv.server_address[1]
    url = f"http://127.0.0.1:{port}/?t={token}"
    for s in sources:
        print(f"  source {s.id:<34} {s.mode:<42} {s.path}" + (f"  ({s.error})" if s.error else ""))

    def warm():
        for s in sources:
            if s.uri:
                try:
                    s.index()
                except (sqlite3.Error, SourceError) as e:
                    print(f"  {s.id}: {e}", file=sys.stderr)

    threading.Thread(target=warm, daemon=True).start()
    print(f"FERB dashboard (read-only): {url}\nCtrl-C stops it.", flush=True)
    if not a.no_open:
        webbrowser.open(url)
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        srv.server_close()
    return 0


# ---------------------------------------------------------------------------------------------------------- page

PAGE_HTML = r"""<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>FERB records</title>
<style>
:root{--bg:#f7f7f5;--card:#fff;--fg:#1d1d1f;--muted:#6b6b70;--line:#e3e3e0;--soft:#f0f0ed;--accent:#2f6fde;
--model:#4a7fe0;--tool:#2d9a6a;--worker:#8a5cd6;--verify:#c88a12;--task:#7d8590;--ctx:#c25ea0;--err:#d93b3b;--ok:#2d9a6a;
--mono:ui-monospace,SFMono-Regular,Menlo,monospace;--sans:-apple-system,BlinkMacSystemFont,"SF Pro Text","Helvetica Neue",sans-serif}
@media (prefers-color-scheme:dark){:root{--bg:#141416;--card:#1c1c1f;--fg:#e8e8ea;--muted:#9a9aa2;--line:#2e2e33;--soft:#232327;
--accent:#6a9cff;--model:#6a9cff;--tool:#4cc28e;--worker:#a885ee;--verify:#e0a83a;--task:#8b949e;--ctx:#de7fbf;--err:#ff6b6b;--ok:#4cc28e}}
*{box-sizing:border-box}
body{margin:0;background:var(--bg);color:var(--fg);font:13px/1.45 var(--sans)}
header{position:sticky;top:0;z-index:5;display:flex;gap:18px;align-items:center;padding:10px 20px;background:var(--card);border-bottom:1px solid var(--line)}
header b{font-size:14px;letter-spacing:.02em}
header nav a{color:var(--muted);text-decoration:none;margin-right:14px;font-weight:500}
header nav a.on{color:var(--fg);border-bottom:2px solid var(--accent);padding-bottom:3px}
header .ro{margin-left:auto;color:var(--muted);font-size:12px}
main{padding:16px 20px;max-width:1700px;margin:0 auto}
.bar{display:flex;flex-wrap:wrap;gap:8px;align-items:center;margin-bottom:12px}
input,select,button{font:inherit;color:inherit;background:var(--card);border:1px solid var(--line);border-radius:6px;padding:5px 8px}
button{cursor:pointer}button:hover{border-color:var(--accent)}
input[type=search]{min-width:260px}
label.f{color:var(--muted);font-size:12px;display:flex;gap:5px;align-items:center}
table{border-collapse:collapse;width:100%;background:var(--card);border:1px solid var(--line);border-radius:8px;overflow:hidden}
th,td{padding:6px 8px;border-bottom:1px solid var(--line);text-align:left;vertical-align:top}
th{font-weight:600;color:var(--muted);font-size:11.5px;text-transform:uppercase;letter-spacing:.03em;background:var(--soft)}
tr.click{cursor:pointer}tr.click:hover td{background:var(--soft)}
td.n,th.n{text-align:right;font-variant-numeric:tabular-nums;white-space:nowrap}
td.msg{max-width:440px}
.clip{display:-webkit-box;-webkit-line-clamp:2;-webkit-box-orient:vertical;overflow:hidden;word-break:break-word}
.muted{color:var(--muted)}.err{color:var(--err)}.ok{color:var(--ok)}
.pill{display:inline-block;padding:1px 7px;border-radius:10px;font-size:11.5px;background:var(--soft);border:1px solid var(--line);white-space:nowrap}
.pill.reply{color:var(--ok)}.pill.hand-off{color:var(--worker)}.pill.question{color:var(--verify)}.pill.error{color:var(--err)}
.pager{display:flex;gap:8px;align-items:center;margin:10px 0;color:var(--muted)}
h2{font-size:16px;margin:4px 0 10px}h3{font-size:13px;margin:22px 0 8px;text-transform:uppercase;letter-spacing:.04em;color:var(--muted)}
.card{background:var(--card);border:1px solid var(--line);border-radius:8px;padding:12px 14px}
.msgbig{font-size:14.5px;white-space:pre-wrap;word-break:break-word;margin:6px 0 10px}
.chips{display:flex;flex-wrap:wrap;gap:6px}.chip{background:var(--soft);border:1px solid var(--line);border-radius:6px;padding:4px 8px}
.chip span{color:var(--muted);margin-right:5px;font-size:11.5px}
.split{display:grid;grid-template-columns:minmax(0,1.25fr) minmax(0,1fr);gap:14px;align-items:start}
@media (max-width:1100px){.split{grid-template-columns:1fr}}
.insp{position:sticky;top:56px;max-height:calc(100vh - 70px);overflow:auto}
.wf{background:var(--card);border:1px solid var(--line);border-radius:8px;overflow:hidden}
.wrow{display:grid;grid-template-columns:minmax(180px,38%) 1fr 120px;align-items:center;border-bottom:1px solid var(--line);cursor:pointer;min-height:24px}
.wrow:hover,.wrow.sel{background:var(--soft)}
.wlab{padding:3px 8px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;font-size:12px}
.wlab .k{font-family:var(--mono);font-size:11.5px}
.wtrack{position:relative;height:22px;border-left:1px solid var(--line);border-right:1px solid var(--line)}
.wbar{position:absolute;top:6px;height:10px;border-radius:3px;min-width:2px;background:var(--task)}
.wbar.open{background:repeating-linear-gradient(45deg,var(--task),var(--task) 4px,transparent 4px,transparent 7px)}
.wnum{padding:0 8px;text-align:right;font-variant-numeric:tabular-nums;font-size:11.5px;color:var(--muted);white-space:nowrap}
.wrow.e .wlab{color:var(--err)}.wrow.e .wbar{background:var(--err)!important}
.c-model{background:var(--model)!important}.c-tool{background:var(--tool)!important}.c-worker{background:var(--worker)!important}
.c-verify{background:var(--verify)!important}.c-ctx{background:var(--ctx)!important}
.legend{display:flex;gap:12px;flex-wrap:wrap;font-size:11.5px;color:var(--muted);margin:6px 0}
.legend i{display:inline-block;width:10px;height:10px;border-radius:2px;margin-right:4px;vertical-align:-1px}
.jv{font-family:var(--mono);font-size:12px;line-height:1.5}
.jv details{margin-left:14px}.jv>details{margin-left:0}
.jv summary{cursor:pointer;color:var(--muted)}
.jk{color:var(--accent)}.js{color:var(--fg);white-space:pre-wrap;word-break:break-word}.jn{color:var(--worker)}.jb{color:var(--verify)}.jnull{color:var(--muted)}
.jrow{margin-left:14px}
pre{font-family:var(--mono);font-size:12px;white-space:pre-wrap;word-break:break-word;margin:0}
.more{font:11px var(--sans);padding:0 6px;margin-left:6px}
.tabs{display:flex;gap:6px;margin-bottom:8px}.tabs button.on{border-color:var(--accent);color:var(--accent)}
.kv{display:grid;grid-template-columns:max-content 1fr;gap:3px 12px}.kv div:nth-child(odd){color:var(--muted)}
.spark{vertical-align:middle}
.empty{padding:30px;text-align:center;color:var(--muted)}
a{color:var(--accent)}
.mono{font-family:var(--mono);font-size:12px}
</style></head>
<body>
<header><b>FERB records</b><nav id="nav"><a href="#/requests">Requests</a><a href="#/tasks">Tasks</a><a href="#/summary">Summary</a><a href="#/ready">Ready programs</a><a href="#/sources">Sources</a></nav><span class="ro">read-only · local</span></header>
<main id="main"><div class="empty">Loading…</div></main>
<script>
"use strict";
const TOKEN = new URLSearchParams(location.search).get('t') || '';
const $main = document.getElementById('main');
const put = (...kids) => $main.replaceChildren(...kids.flat(9).filter(k => k !== null && k !== undefined && k !== false));
let SOURCES = null;

async function api(path, params) {
  const u = new URLSearchParams();
  for (const [k, v] of Object.entries(params || {})) if (v !== undefined && v !== null && v !== '') u.set(k, v);
  u.set('t', TOKEN);
  const r = await fetch('/api/' + path + '?' + u.toString());
  const j = await r.json().catch(() => ({error: 'HTTP ' + r.status}));
  if (!r.ok) throw new Error(j.error || ('HTTP ' + r.status));
  return j;
}
function h(tag, attrs, ...kids) {
  const e = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs || {})) {
    if (v === undefined || v === null || v === false) continue;
    if (k === 'class') e.className = v;
    else if (k.startsWith('on')) e.addEventListener(k.slice(2), v);
    else if (k === 'style') e.setAttribute('style', v);
    else e.setAttribute(k, v === true ? '' : v);
  }
  for (const k of kids.flat(9)) if (k !== null && k !== undefined && k !== false) e.append(k instanceof Node ? k : String(k));
  return e;
}
const fmtMs = v => v == null ? '—' : (Math.abs(v) < 1000 ? Math.round(v) + ' ms' : (v / 1000).toFixed(v < 10000 ? 2 : 1) + ' s');
const fmtTok = v => v == null ? '—' : (v >= 1e6 ? (v / 1e6).toFixed(2) + 'M' : v >= 1000 ? (v / 1000).toFixed(1) + 'k' : String(v));
const fmtCost = v => v == null ? '—' : '$' + (v < 0.01 ? v.toFixed(4) : v.toFixed(3));
const fmtBytes = v => v == null ? '—' : v >= 1e9 ? (v / 1e9).toFixed(2) + ' GB' : v >= 1e6 ? (v / 1e6).toFixed(1) + ' MB' : v >= 1e3 ? (v / 1e3).toFixed(1) + ' kB' : v + ' B';
function fmtTime(s) {
  if (!s) return '—';
  const d = new Date(s); if (isNaN(d)) return s;
  const p = n => String(n).padStart(2, '0');
  return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())} ${p(d.getHours())}:${p(d.getMinutes())}:${p(d.getSeconds())}`;
}
function route() {
  const raw = location.hash.slice(1) || '/requests';
  const [path, qs] = raw.split('?');
  return {parts: path.split('/').filter(Boolean).map(decodeURIComponent), q: Object.fromEntries(new URLSearchParams(qs || ''))};
}
function go(path, q) {
  const qs = new URLSearchParams(Object.entries(q || {}).filter(([, v]) => v !== '' && v != null)).toString();
  location.hash = '#' + path + (qs ? '?' + qs : '');
}
function setNav(name) { for (const a of document.querySelectorAll('#nav a')) a.classList.toggle('on', a.getAttribute('href') === '#/' + name); }
function fail(e) { put(h('div', {class: 'empty err'}, 'Error: ' + e.message)); }
async function sources() { if (!SOURCES) SOURCES = (await api('sources')).sources; return SOURCES; }
async function srcSelect(cur, onchange) {
  const ss = await sources();
  return h('select', {onchange: e => onchange(e.target.value)},
    h('option', {value: 'all', selected: !cur || cur === 'all'}, 'All sources'),
    ss.filter(s => !s.error).map(s => h('option', {value: s.id, selected: cur === s.id}, s.id)));
}
function pager(d, q, path) {
  return h('div', {class: 'pager'},
    h('button', {disabled: d.page <= 1, onclick: () => go(path, {...q, page: d.page - 1})}, '‹ Newer'),
    `Page ${d.page} of ${d.pages} · ${d.total} rows · ${d.took_ms} ms`,
    h('button', {disabled: d.page >= d.pages, onclick: () => go(path, {...q, page: d.page + 1})}, 'Older ›'));
}
function debounce(fn, ms) { let t; return (...a) => { clearTimeout(t); t = setTimeout(() => fn(...a), ms); }; }

// ---------------------------------------------------------------- JSON viewer
function jsonView(v, open) {
  const root = h('div', {class: 'jv'});
  root.append(jnode(v, 0, open === undefined ? 2 : open));
  return root;
}
function jscalar(v) {
  if (v === null) return h('span', {class: 'jnull'}, 'null');
  if (typeof v === 'number') return h('span', {class: 'jn'}, String(v));
  if (typeof v === 'boolean') return h('span', {class: 'jb'}, String(v));
  const s = String(v);
  const t = s.trim();
  if ((t.startsWith('{') && t.endsWith('}')) || (t.startsWith('[') && t.endsWith(']'))) {
    try { const p = JSON.parse(t); if (p && typeof p === 'object') return h('span', {}, h('span', {class: 'muted'}, '(JSON text) '), jnode(p, 1, 1)); } catch (e) {}
  }
  const LIM = 600;
  if (s.length <= LIM) return h('span', {class: 'js'}, JSON.stringify(s).length > s.length + 2 && s.includes('\n') ? s : '"' + s + '"');
  const span = h('span', {class: 'js'}, s.slice(0, LIM) + '…');
  const b = h('button', {class: 'more', onclick: () => { span.textContent = s; b.remove(); }}, `show all ${s.length.toLocaleString()} chars`);
  return h('span', {}, span, b);
}
function jnode(v, depth, openDepth) {
  if (v === null || typeof v !== 'object') return jscalar(v);
  const arr = Array.isArray(v);
  const keys = arr ? v.map((_, i) => i) : Object.keys(v);
  if (!keys.length) return h('span', {class: 'jnull'}, arr ? '[]' : '{}');
  const d = h('details', {});
  d.append(h('summary', {}, arr ? `[ ${keys.length} items ]` : `{ ${keys.slice(0, 6).join(', ')}${keys.length > 6 ? ', …' : ''} }`));
  let filled = false;
  const fill = () => {
    if (filled) return; filled = true;
    for (const k of keys) d.append(h('div', {class: 'jrow'}, h('span', {class: 'jk'}, arr ? k + ': ' : k + ': '), jnode(v[k], depth + 1, openDepth)));
  };
  if (depth < openDepth && keys.length <= 80) { d.open = true; fill(); }
  d.addEventListener('toggle', fill);
  return d;
}
function rawToggle(v) {
  const box = h('div', {});
  const tree = jsonView(v);
  let raw = null;
  const bt = h('button', {class: 'on'}, 'Tree'), br = h('button', {}, 'Raw');
  bt.onclick = () => { bt.classList.add('on'); br.classList.remove('on'); box.replaceChildren(tree); };
  br.onclick = () => { br.classList.add('on'); bt.classList.remove('on'); raw = raw || h('pre', {}, JSON.stringify(v, null, 2)); box.replaceChildren(raw); };
  box.append(tree);
  return h('div', {}, h('div', {class: 'tabs'}, bt, br), box);
}

// ---------------------------------------------------------------- waterfall
function kindClass(k) {
  if (k.startsWith('model.') || k.startsWith('planner.')) return 'c-model';
  if (k === 'tool.call' || k === 'tool.refused' || k === 'runtime.tools') return 'c-tool';
  if (k === 'worker') return 'c-worker';
  if (k.startsWith('verify.')) return 'c-verify';
  if (k.startsWith('context.')) return 'c-ctx';
  return '';
}
function legend() {
  const it = (c, t) => h('span', {}, h('i', {class: c, style: 'background:var(--task)'}), t);
  return h('div', {class: 'legend'}, it('c-model', 'model / planner'), it('c-tool', 'tools'), it('c-worker', 'worker'),
    it('c-verify', 'checker'), it('c-ctx', 'context'), it('', 'task / other'), h('span', {class: 'err'}, 'red: error'), h('span', {}, 'striped: no end recorded'));
}
function waterfall(rows, onpick, opts) {
  opts = opts || {};
  if (!rows.length) return h('div', {class: 'empty'}, 'No spans recorded.');
  let lo = 0, hi = 1;
  for (const r of rows) {
    if (r.off_ms == null) continue;
    lo = Math.min(lo, r.off_ms); hi = Math.max(hi, r.off_ms + (r.dur_ms || 0));
  }
  const span = Math.max(1, hi - lo);
  const box = h('div', {class: 'wf'});
  const head = h('div', {class: 'wrow', style: 'cursor:default;background:var(--soft)'},
    h('div', {class: 'wlab muted'}, opts.title || 'span'), h('div', {class: 'wtrack', style: 'height:18px'},
      [0, .25, .5, .75, 1].map(f => h('span', {class: 'muted', style: `position:absolute;top:1px;font-size:10.5px;white-space:nowrap;left:${f * 100}%;transform:translateX(${f === 1 ? '-100%' : f ? '-50%' : '0'});padding:0 3px`}, fmtMs(lo + f * span)))),
    h('div', {class: 'wnum'}, 'start · duration'));
  box.append(head);
  for (const r of rows) {
    const left = r.off_ms == null ? 0 : (r.off_ms - lo) / span * 100;
    const dur = r.dur_ms == null ? (hi - (r.off_ms || 0)) : r.dur_ms;
    const width = Math.max(0.15, dur / span * 100);
    const bar = h('div', {class: 'wbar ' + kindClass(r.kind || '') + (r.dur_ms == null && !r.marker ? ' open' : ''), style: `left:${left}%;width:${Math.min(width, 100 - left)}%`});
    const label = h('div', {class: 'wlab', title: (r.kind || '') + ' ' + (r.label || '') + (r.task_id ? '\n' + r.task_id : '') + (r.error ? '\n' + r.error : '')},
      h('span', {style: `display:inline-block;width:${(r.depth || 0) * 12}px`}), h('span', {class: 'k'}, r.kind || ''), ' ', h('span', {class: 'muted'}, r.label || ''));
    const row = h('div', {class: 'wrow' + (r.error ? ' e' : '')}, label, h('div', {class: 'wtrack'}, bar),
      h('div', {class: 'wnum'}, (r.off_ms == null ? '' : '+' + fmtMs(r.off_ms)) + ' · ' + (r.dur_ms == null ? (r.marker ? '' : 'open') : fmtMs(r.dur_ms))));
    if (onpick) row.addEventListener('click', () => { for (const x of box.querySelectorAll('.sel')) x.classList.remove('sel'); row.classList.add('sel'); onpick(r); });
    else row.style.cursor = 'default';
    box.append(row);
  }
  return box;
}
function inspector() {
  const el = h('div', {class: 'card insp'}, h('div', {class: 'muted'}, 'Click a span to see its full input and output.'));
  const show = async (src, r) => {
    el.replaceChildren(h('div', {class: 'muted'}, 'Loading ' + r.kind + '…'));
    try {
      const d = await api('span', {src, id: r.id});
      el.replaceChildren(
        h('h2', {}, d.kind, ' ', h('span', {class: 'muted'}, r.label || '')),
        h('div', {class: 'kv'},
          h('div', {}, 'span'), h('div', {class: 'mono'}, d.id),
          h('div', {}, 'parent'), h('div', {class: 'mono'}, d.parent_id || '—'),
          h('div', {}, 'task'), h('div', {class: 'mono'}, d.task_id || '—'),
          h('div', {}, 'started'), h('div', {}, fmtTime(d.started_at), r.off_ms != null ? ` (+${fmtMs(r.off_ms)})` : ''),
          h('div', {}, 'duration'), h('div', {}, d.ended_at ? fmtMs(d.duration_ms) : 'no end recorded'),
          h('div', {}, 'cost'), h('div', {}, d.cost_usd == null ? '—' : fmtCost(d.cost_usd)),
          h('div', {}, 'origin'), h('div', {}, d.origin || '—'),
          d.summary ? [h('div', {}, 'summary'), h('div', {}, d.summary)] : null,
          d.error ? [h('div', {class: 'err'}, 'error'), h('div', {class: 'err', style: 'white-space:pre-wrap'}, d.error)] : null),
        h('h3', {}, 'input ', h('span', {class: 'muted'}, fmtBytes(r.in_bytes))), rawToggle(d.input),
        h('h3', {}, 'output ', h('span', {class: 'muted'}, fmtBytes(r.out_bytes))), d.output == null ? h('div', {class: 'muted'}, 'none') : rawToggle(d.output));
    } catch (e) { el.replaceChildren(h('div', {class: 'err'}, e.message)); }
  };
  return {el, show};
}

// ---------------------------------------------------------------- requests
const endedPill = e => e ? h('span', {class: 'pill ' + e}, e) : h('span', {class: 'muted'}, '—');
async function viewRequests(q) {
  setNav('requests');
  const d = await api('requests', q);
  const upd = patch => go('/requests', {...q, ...patch, page: ''});
  const search = h('input', {type: 'search', placeholder: 'Search message text or request id', value: q.q || ''});
  search.addEventListener('input', debounce(() => upd({q: search.value}), 350));
  const bar = h('div', {class: 'bar'},
    await srcSelect(q.src, v => upd({src: v})), search,
    h('select', {onchange: e => upd({runtime: e.target.value})}, h('option', {value: ''}, 'Any runtime'), d.runtimes.map(r => h('option', {value: r, selected: q.runtime === r}, r))),
    h('select', {onchange: e => upd({ended: e.target.value})}, h('option', {value: ''}, 'Any ending'), ['reply', 'hand-off', 'question', 'error'].map(r => h('option', {value: r, selected: q.ended === r}, r))),
    h('label', {class: 'f'}, 'from', h('input', {type: 'date', value: q.from || '', onchange: e => upd({from: e.target.value})})),
    h('label', {class: 'f'}, 'to', h('input', {type: 'date', value: q.to || '', onchange: e => upd({to: e.target.value})})),
    h('label', {class: 'f'}, 'slower than', h('input', {type: 'number', min: 0, step: 1, style: 'width:70px', value: q.slow || '', onchange: e => upd({slow: e.target.value})}), 's'));
  const rows = d.rows.map(r => h('tr', {class: 'click', onclick: () => go('/request/' + encodeURIComponent(r.src) + '/' + encodeURIComponent(r.rid))},
    h('td', {class: 'n'}, fmtTime(r.at)),
    h('td', {class: 'msg'}, h('div', {class: 'clip'}, r.has_text ? r.text : h('span', {class: 'muted'}, '(message not stored)'))),
    h('td', {}, r.runtimes.join(', ') || '—', h('div', {class: 'muted'}, r.models.join(', '))),
    h('td', {class: 'n'}, fmtMs(r.total_ms)), h('td', {class: 'n'}, fmtMs(r.first_text_ms)),
    h('td', {class: 'n'}, fmtMs(r.ttft_ms)), h('td', {class: 'n'}, fmtMs(r.generate_ms)),
    h('td', {class: 'n'}, fmtTok(r.tokens && r.tokens.in)), h('td', {class: 'n'}, fmtTok(r.tokens && r.tokens.cached)),
    h('td', {class: 'n'}, fmtTok(r.tokens && r.tokens.write)), h('td', {class: 'n'}, fmtTok(r.tokens && r.tokens.out)),
    h('td', {}, r.thinking == null ? '—' : r.thinking ? 'yes' : 'no'),
    h('td', {class: 'n'}, fmtCost(r.cost)),
    h('td', {}, endedPill(r.ended), r.tasks ? h('span', {class: 'muted'}, ` ${r.tasks} task${r.tasks > 1 ? 's' : ''}`) : null),
    h('td', {class: 'muted'}, r.src, r.also_in ? h('div', {}, '+ ' + r.also_in.join(', ')) : null)));
  const th = (t, n) => h('th', {class: n ? 'n' : ''}, t);
  put(bar, h('table', {},
    h('thead', {}, h('tr', {}, th('time', 1), th('message'), th('runtime / model'), th('total', 1), th('first text', 1), th('ttft', 1), th('generate', 1),
      th('in', 1), th('cached', 1), th('cache write', 1), th('out', 1), th('thinking'), th('cost', 1), th('ended'), th('source'))),
    h('tbody', {}, rows.length ? rows : h('tr', {}, h('td', {colspan: 15, class: 'empty'}, 'No requests match.')))), pager(d, q, '/requests'),
    h('div', {class: 'muted'}, 'Total: from intake (planner.prepare start) to the reply. First text: FERB\'s first word shown, from intake. TTFT and generate: the provider\'s first byte and generation time of the model calls.'));
}

function turnSteps(t, planner) {
  // Rows (label, off, dur, depth) for the timing breakdown of one model.turn.
  const out = [];
  // the prepare that came last before this turn, and the first reply after it
  const before = planner.filter(p => p.kind === 'planner.prepare' && (p.off_ms ?? 0) <= (t.off_ms ?? 0));
  const prep = before.length ? before[before.length - 1] : null;
  if (prep) {
    out.push({kind: 'planner.prepare', label: 'FERB before: prepare', off_ms: prep.off_ms, dur_ms: prep.dur_ms, depth: 0});
    const st = (prep.out && prep.out.steps_ms) || {};
    let o = prep.off_ms || 0;
    for (const [k, v] of Object.entries(st)) { out.push({kind: '', label: k, off_ms: o, dur_ms: v, depth: 1}); o += v || 0; }
  }
  const tm = t.timing || {};
  const s = tm.steps_ms || {};
  let o = t.off_ms || 0;
  out.push({kind: 'model.turn', label: 'model.turn', off_ms: o, dur_ms: t.dur_ms, depth: 0, error: t.error});
  if (s.ferb_before != null) { out.push({kind: '', label: 'FERB before (in turn)', off_ms: o, dur_ms: s.ferb_before, depth: 1}); o += s.ferb_before; }
  const call = tm.call || {};
  const cs = call.steps_ms || {};
  if (s.model_call != null) out.push({kind: 'model.call', label: 'model call' + (call.model_calls != null ? ` (${call.model_calls} provider calls)` : ''), off_ms: o, dur_ms: s.model_call, depth: 1});
  let co = o;
  for (const k of ['prepare', 'start', 'stream', 'close']) {
    if (cs[k] == null) continue;
    out.push({kind: '', label: k, off_ms: co, dur_ms: cs[k], depth: 2});
    if (k === 'start' && call.start_steps_ms) {
      let so = co;
      for (const [sk, sv] of Object.entries(call.start_steps_ms)) { out.push({kind: '', label: sk, off_ms: so, dur_ms: sv, depth: 3}); so += sv || 0; }
    }
    if (k === 'stream') {
      let uo = co;
      for (const u of t.children.filter(c => c.kind === 'model.usage')) {
        const ut = (u.out && u.out.timing) || {};
        if (ut.ttft_ms == null && ut.generate_ms == null) continue;
        const pre = ut.runtime_ms || 0;
        if (ut.runtime_ms != null) out.push({kind: '', label: 'runtime before request', off_ms: uo, dur_ms: ut.runtime_ms, depth: 3});
        if (ut.ttft_ms != null) out.push({kind: 'model.usage', label: `ttft (${u.out.model || u.runtime || ''})`, off_ms: uo + pre, dur_ms: ut.ttft_ms, depth: 3});
        if (ut.generate_ms != null) out.push({kind: 'model.usage', label: 'generate', off_ms: uo + pre + (ut.ttft_ms || 0), dur_ms: ut.generate_ms, depth: 3});
        if (ut.tail_ms != null) out.push({kind: '', label: 'tail', off_ms: uo + pre + (ut.ttft_ms || 0) + (ut.generate_ms || 0), dur_ms: ut.tail_ms, depth: 3});
        uo += ut.total_ms || ((ut.ttft_ms || 0) + (ut.generate_ms || 0));
      }
    }
    co += cs[k];
  }
  if (s.model_call != null) o += s.model_call;
  if (s.ferb_after != null) out.push({kind: '', label: 'FERB after (in turn)', off_ms: o, dur_ms: s.ferb_after, depth: 1});
  if (tm.first_text_ms != null) out.push({kind: 'planner.first', label: '◆ first text shown', off_ms: tm.first_text_ms, dur_ms: 0, depth: 0, marker: true});
  for (const c of t.children.filter(c => c.kind === 'model.close')) out.push({kind: 'model.close', label: 'model.close' + (c.out && c.out.close_ms != null ? ` (close_ms ${c.out.close_ms})` : ''), off_ms: c.off_ms, dur_ms: c.dur_ms, depth: 0});
  const rep = planner.find(p => p.kind === 'planner.reply' && (p.off_ms ?? 0) >= (t.off_ms ?? 0));
  if (rep) out.push({kind: 'planner.reply', label: 'FERB after: reply' + (rep.out && rep.out.after_decision_ms != null ? ` (after decision ${rep.out.after_decision_ms} ms)` : ''), off_ms: rep.off_ms, dur_ms: rep.dur_ms, depth: 0});
  return out;
}
function usageTable(turns) {
  const us = [];
  for (const t of turns) for (const c of t.children) if (c.kind === 'model.usage') us.push(c);
  if (!us.length) return h('div', {class: 'muted'}, 'No model.usage records.');
  return h('table', {}, h('thead', {}, h('tr', {}, ['runtime', 'model', 'in', 'cached', 'write 5m/1h', 'out', 'reasoning', 'ttft', 'generate', 'stop', 'blocks', 'requests', 'cost', 'billing'].map(x => h('th', {}, x)))),
    h('tbody', {}, us.map(u => { const o = u.out || {}; const tm = o.timing || {};
      return h('tr', {}, h('td', {}, u.runtime || '—'), h('td', {}, o.model || '—'), h('td', {class: 'n'}, fmtTok(o.input_tokens)), h('td', {class: 'n'}, fmtTok(o.cached_input_tokens)),
        h('td', {class: 'n'}, fmtTok(o.cache_write_tokens), o.cache_write_5m_tokens != null ? h('div', {class: 'muted'}, `${fmtTok(o.cache_write_5m_tokens)} / ${fmtTok(o.cache_write_1h_tokens)}`) : null),
        h('td', {class: 'n'}, fmtTok(o.output_tokens)), h('td', {class: 'n'}, fmtTok(o.reasoning_tokens)), h('td', {class: 'n'}, fmtMs(tm.ttft_ms)), h('td', {class: 'n'}, fmtMs(tm.generate_ms)),
        h('td', {}, o.stop || '—'), h('td', {}, Array.isArray(o.blocks) ? o.blocks.join(', ') : '—'), h('td', {class: 'n'}, o.requests ?? '—'), h('td', {class: 'n'}, fmtCost(o.cost_usd)), h('td', {}, o.billing || '—')); })));
}
function journalTable(rows) {
  if (!rows.length) return h('div', {class: 'muted'}, 'No journal events.');
  return h('table', {}, h('thead', {}, h('tr', {}, h('th', {class: 'n'}, 'offset'), h('th', {}, 'time'), h('th', {}, 'kind'), h('th', {}, 'data'))),
    h('tbody', {}, rows.map(j => h('tr', {}, h('td', {class: 'n'}, j.off_ms == null ? '—' : '+' + fmtMs(j.off_ms)), h('td', {class: 'n'}, fmtTime(j.at)),
      h('td', {class: 'mono'}, j.kind, j.direct ? null : h('div', {class: 'muted', title: 'its data mentions the id but does not name it as its request or task'}, 'mention')),
      h('td', {}, jsonView(j.data, 0))))));
}
function chatTable(rows) {
  if (!rows.length) return h('div', {class: 'muted'}, 'No chat entries.');
  return h('table', {}, h('thead', {}, h('tr', {}, h('th', {class: 'n'}, 'offset'), h('th', {}, 'kind'), h('th', {}, 'state'), h('th', {}, 'text'), h('th', {}, 'record'))),
    h('tbody', {}, rows.map(e => { const b = e.body || {}; const txt = typeof b === 'object' ? (b.text || b.display_text || b.answer || b.title || b.request || '') : String(b);
      return h('tr', {}, h('td', {class: 'n'}, e.off_ms == null ? fmtTime(e.created_at) : '+' + fmtMs(e.off_ms)), h('td', {}, e.kind), h('td', {}, e.state || '—'),
        h('td', {style: 'white-space:pre-wrap;max-width:560px'}, typeof txt === 'string' ? txt : JSON.stringify(txt)), h('td', {}, jsonView(e, 0))); })));
}
function taskTable(ts) {
  return h('table', {}, h('thead', {}, h('tr', {}, ['created', 'status', 'role', 'goal', 'identity', 'duration', 'task'].map(x => h('th', {}, x)))),
    h('tbody', {}, ts.map(t => h('tr', {class: 'click', onclick: () => go('/task/' + encodeURIComponent(t.src) + '/' + encodeURIComponent(t.id))},
      h('td', {class: 'n'}, fmtTime(t.created_at)), h('td', {}, h('span', {class: 'pill'}, t.status)), h('td', {}, t.role), h('td', {class: 'msg'}, h('div', {class: 'clip'}, t.goal)),
      h('td', {}, t.identity), h('td', {class: 'n'}, fmtMs(t.duration_ms)), h('td', {class: 'mono muted'}, t.id)))));
}
const chip = (k, v) => h('span', {class: 'chip'}, h('span', {}, k), v);

async function viewRequest(src, rid) {
  setNav('requests');
  const d = await api('request', {src, rid});
  const r = d.request;
  const insp = inspector();
  const turnBlocks = d.turns.map((t, i) => h('div', {},
    h('h3', {}, `Turn ${i + 1} timing`, t.error ? h('span', {class: 'err'}, ' (failed)') : null),
    waterfall(turnSteps(t, d.planner), null, {title: 'step'}),
    h('div', {class: 'chips', style: 'margin-top:8px'},
      chip('decided', t.decided && t.decided.kind ? t.decided.kind : '—'),
      chip('front door', String(t.input.front_door)), chip('repair', String(t.input.repair)),
      chip('context role', t.input.context_role || '—'), chip('context budget', fmtTok(t.input.context_budget_tokens)),
      chip('context', (t.input.context_chars ?? '—') + ' chars'), chip('system prompt', (t.input.system_prompt_chars ?? '—') + ' chars'),
      chip('turn input', fmtBytes(t.input.input_bytes)),
      t.input.cacheable_parts != null ? chip('cacheable parts', JSON.stringify(t.input.cacheable_parts)) : null,
      t.input.model_limits && t.input.model_limits.model ? chip('limits', `${t.input.model_limits.model}: window ${fmtTok(t.input.model_limits.context_window)}, max out ${fmtTok(t.input.model_limits.max_output)}`) : null)));
  put(
    h('div', {class: 'bar'}, h('button', {onclick: () => history.back()}, '‹ Back'), h('span', {class: 'muted mono'}, r.rid + ' · ' + d.request.src + ' · ' + d.took_ms + ' ms')),
    h('div', {class: 'card'},
      h('div', {class: 'muted'}, fmtTime(r.at)),
      h('div', {class: 'msgbig'}, r.has_text ? r.text : h('span', {class: 'muted'}, '(message not stored)')),
      h('div', {class: 'chips'}, chip('ended', endedPill(r.ended)), chip('runtime', r.runtimes.join(', ') || '—'), chip('model', r.models.join(', ') || '—'),
        chip('total', fmtMs(r.total_ms)), chip('first text', fmtMs(r.first_text_ms)), chip('ttft', fmtMs(r.ttft_ms)), chip('generate', fmtMs(r.generate_ms)),
        chip('in', fmtTok(r.tokens && r.tokens.in)), chip('cached', fmtTok(r.tokens && r.tokens.cached)), chip('cache write', fmtTok(r.tokens && r.tokens.write)),
        chip('out', fmtTok(r.tokens && r.tokens.out)), chip('reasoning', fmtTok(r.tokens && r.tokens.reasoning)), chip('thinking', r.thinking == null ? '—' : r.thinking ? 'yes' : 'no'),
        chip('cost', fmtCost(r.cost)), chip('turns', r.turns), chip('tasks', r.tasks))),
    turnBlocks,
    h('h3', {}, 'Every span ', h('span', {class: 'muted'}, `(${d.spans.length}${d.truncated ? ', capped' : ''}; offsets from intake)`)),
    legend(),
    h('div', {class: 'split'}, waterfall(d.spans, s => insp.show(r.src, s)), insp.el),
    h('h3', {}, 'Model usage'), usageTable(d.turns),
    h('h3', {}, 'Context blocks'), d.context.length ? waterfall(d.context.map(c => ({...c, depth: 0})), s => insp.show(r.src, s)) : h('div', {class: 'muted'}, 'No context.exposure or context.source spans. The front door\'s own context is in model.turn\'s input (click it above).'),
    h('h3', {}, 'Tasks it started'), d.tasks.length ? taskTable(d.tasks) : h('div', {class: 'muted'}, 'None.'),
    h('h3', {}, 'Chat entries'), chatTable(d.chat),
    h('h3', {}, 'Journal'), journalTable(d.journal));
  window.scrollTo(0, 0);
}

// ---------------------------------------------------------------- tasks
async function viewTasks(q) {
  setNav('tasks');
  const d = await api('tasks', q);
  const upd = patch => go('/tasks', {...q, ...patch, page: ''});
  const search = h('input', {type: 'search', placeholder: 'Search goal, message, identity or id', value: q.q || ''});
  search.addEventListener('input', debounce(() => upd({q: search.value}), 350));
  const bar = h('div', {class: 'bar'}, await srcSelect(q.src, v => upd({src: v})), search,
    h('select', {onchange: e => upd({status: e.target.value})}, h('option', {value: ''}, 'Any status'), d.statuses.map(s => h('option', {value: s, selected: q.status === s}, s))),
    h('select', {onchange: e => upd({role: e.target.value})}, h('option', {value: ''}, 'Any role'), d.roles.map(s => h('option', {value: s, selected: q.role === s}, s))),
    h('label', {class: 'f'}, h('input', {type: 'checkbox', checked: q.roots === '1', onchange: e => upd({roots: e.target.checked ? '1' : ''})}), 'root tasks only'));
  const rows = d.rows.map(t => h('tr', {class: 'click', onclick: () => go('/task/' + encodeURIComponent(t.src) + '/' + encodeURIComponent(t.id))},
    h('td', {class: 'muted'}, t.src, t.also_in ? h('div', {}, '+ ' + t.also_in.join(', ')) : null), h('td', {class: 'n'}, fmtTime(t.created_at)),
    h('td', {}, h('span', {class: 'pill'}, t.status)), h('td', {}, t.role), h('td', {class: 'msg'}, h('div', {class: 'clip'}, t.goal)),
    h('td', {}, t.identity), h('td', {class: 'n', title: 'from ' + t.duration_from}, fmtMs(t.duration_ms)),
    h('td', {class: 'msg'}, h('div', {class: 'clip muted'}, t.message || '—'))));
  put(bar, h('table', {}, h('thead', {}, h('tr', {}, ['source', 'created', 'status', 'role', 'goal', 'identity', 'duration', 'request message'].map(x => h('th', {}, x)))),
    h('tbody', {}, rows.length ? rows : h('tr', {}, h('td', {colspan: 8, class: 'empty'}, 'No tasks match.')))), pager(d, q, '/tasks'));
}
async function viewTask(src, id) {
  setNav('tasks');
  const d = await api('task', {src, id});
  const t = d.task;
  const insp = inspector();
  const mine = d.spans.map(s => ({...s}));
  put(
    h('div', {class: 'bar'}, h('button', {onclick: () => history.back()}, '‹ Back'), h('span', {class: 'muted mono'}, t.id + ' · ' + d.src + ' · ' + d.took_ms + ' ms')),
    h('div', {class: 'card'},
      h('div', {class: 'muted'}, fmtTime(t.created_at), ' → ', fmtTime(t.updated_at)),
      h('div', {class: 'msgbig'}, t.goal),
      h('div', {class: 'chips'}, chip('status', h('span', {class: 'pill'}, t.status)), chip('role', t.role), chip('identity', t.identity), chip('duration', fmtMs(t.duration_ms)),
        chip('tree', h('span', {class: 'mono'}, t.tree_id || '—')), t.parent_id ? chip('parent', h('span', {class: 'mono'}, t.parent_id)) : null),
      d.request ? h('div', {style: 'margin-top:10px'}, h('span', {class: 'muted'}, 'Request: '),
        h('a', {href: '#/request/' + encodeURIComponent(d.src) + '/' + encodeURIComponent(d.request.rid)}, d.request.has_text ? d.request.text.slice(0, 200) : d.request.rid)) : null),
    h('h3', {}, 'Outcome'), t.outcome_json != null ? h('div', {class: 'card'}, rawToggle(t.outcome_json)) : h('div', {class: 'muted'}, 'none'),
    t.scopes_json != null ? [h('h3', {}, 'Scopes'), h('div', {class: 'card'}, jsonView(t.scopes_json, 1))] : null,
    h('h3', {}, 'Tasks in this tree'), taskTable(d.tree_tasks),
    h('h3', {}, 'Spans of the tree ', h('span', {class: 'muted'}, `(${d.spans.length}${d.truncated ? ', capped' : ''}; offsets from its first span)`)), legend(),
    h('div', {class: 'split'}, waterfall(mine, s => insp.show(d.src, s)), insp.el),
    h('h3', {}, 'Chat entries'), chatTable(d.chat),
    h('h3', {}, 'Journal'), journalTable(d.journal));
  window.scrollTo(0, 0);
}

// ---------------------------------------------------------------- summary
function spark(vals, w, hgt) {
  w = w || 140; hgt = hgt || 26;
  const v = vals.map(x => x == null ? null : x);
  const nums = v.filter(x => x != null);
  if (nums.length < 2) return h('span', {class: 'muted'}, '—');
  const mx = Math.max(...nums), mn = Math.min(...nums);
  const pts = v.map((x, i) => x == null ? null : [(i / (v.length - 1)) * (w - 4) + 2, hgt - 2 - ((x - mn) / (mx - mn || 1)) * (hgt - 4)]).filter(Boolean);
  const NS = 'http://www.w3.org/2000/svg';
  const svg = document.createElementNS(NS, 'svg'); svg.setAttribute('width', w); svg.setAttribute('height', hgt); svg.setAttribute('class', 'spark');
  const p = document.createElementNS(NS, 'polyline'); p.setAttribute('fill', 'none'); p.setAttribute('stroke', 'var(--accent)'); p.setAttribute('stroke-width', '1.5');
  p.setAttribute('points', pts.map(q => q.map(n => n.toFixed(1)).join(',')).join(' ')); svg.append(p);
  return svg;
}
async function viewSummary(q) {
  setNav('summary');
  const d = await api('summary', q);
  const g = d.groups;
  const days = [...new Set(g.filter(x => x.day !== '*').map(x => x.day))].sort();
  const rts = [...new Set(g.filter(x => x.runtime !== '*').map(x => x.runtime))].sort();
  const get = (day, rt) => g.find(x => x.day === day && x.runtime === rt);
  const head = ['count', 'total median', 'total p90', 'first text median', 'first text p90', 'ttft median', 'in', 'cached', 'cache write', 'out', 'thinking', 'cost'];
  const cells = x => [h('td', {class: 'n'}, x.count), h('td', {class: 'n'}, fmtMs(x.total_med)), h('td', {class: 'n'}, fmtMs(x.total_p90)), h('td', {class: 'n'}, fmtMs(x.first_med)),
    h('td', {class: 'n'}, fmtMs(x.first_p90)), h('td', {class: 'n'}, fmtMs(x.ttft_med)), h('td', {class: 'n'}, fmtTok(x.in)), h('td', {class: 'n'}, fmtTok(x.cached)),
    h('td', {class: 'n'}, fmtTok(x.write)), h('td', {class: 'n'}, fmtTok(x.out)), h('td', {class: 'n'}, x.thinking), h('td', {class: 'n'}, fmtCost(x.cost))];
  const byRt = h('table', {}, h('thead', {}, h('tr', {}, h('th', {}, 'runtime'), head.map(x => h('th', {class: 'n'}, x)), h('th', {}, 'daily count'), h('th', {}, 'daily median total'))),
    h('tbody', {}, ['*', ...rts].map(rt => { const x = get('*', rt); if (!x) return null;
      return h('tr', {}, h('td', {}, rt === '*' ? h('b', {}, 'all') : rt), cells(x),
        h('td', {}, spark(days.map(dy => (get(dy, rt) || {}).count ?? 0))), h('td', {}, spark(days.map(dy => (get(dy, rt) || {}).total_med ?? null)))); })));
  const byDay = h('table', {}, h('thead', {}, h('tr', {}, h('th', {}, 'day'), h('th', {}, 'runtime'), head.map(x => h('th', {class: 'n'}, x)))),
    h('tbody', {}, days.slice().reverse().flatMap(dy => ['*', ...rts].map(rt => { const x = get(dy, rt); if (!x) return null;
      return h('tr', {style: rt === '*' ? 'font-weight:600' : ''}, h('td', {}, rt === '*' ? dy : ''), h('td', {}, rt === '*' ? 'all' : rt), cells(x)); }))));
  const res = d.resources.length ? h('table', {}, h('thead', {}, h('tr', {}, ['day', 'samples', 'daemon CPU', 'children CPU', 'max footprint', 'max DB + WAL', 'source'].map(x => h('th', {}, x)))),
    h('tbody', {}, d.resources.map(x => h('tr', {}, h('td', {}, x.day), h('td', {class: 'n'}, x.samples), h('td', {class: 'n'}, x.window_s ? (100 * x.cpu_s / x.window_s).toFixed(1) + ' %' : '—'),
      h('td', {class: 'n'}, x.window_s ? (100 * x.child_cpu_s / x.window_s).toFixed(1) + ' %' : '—'), h('td', {class: 'n'}, fmtBytes(x.max_footprint)), h('td', {class: 'n'}, fmtBytes(x.max_db)), h('td', {class: 'muted'}, x.src.join(', ')))))) : h('div', {class: 'muted'}, 'No resource samples.');
  put(h('div', {class: 'bar'}, await srcSelect(q.src, v => go('/summary', {src: v})), h('span', {class: 'muted'}, d.took_ms + ' ms · runtime = the first runtime a request used')),
    h('h3', {}, 'By runtime'), byRt, h('h3', {}, 'By day'), byDay, h('h3', {}, 'Daemon resources by day (resource_samples)'), res);
}

// ---------------------------------------------------------------- ready programs (ORCH-781)
async function viewReady(q) {
  setNav('ready');
  const d = await api('ready', q);
  const yes = t => t ? h('span', {class: 'ok'}, 'ready program') : h('span', {class: 'muted'}, 'fresh start');
  const cmp = h('table', {}, h('thead', {}, h('tr', {}, ['runtime', 'program', 'messages', 'first text median', 'first text p90', 'start median', 'total median', 'in', 'cached'].map(x => h('th', {}, x)))),
    h('tbody', {}, d.compare.map(x => h('tr', {style: x.runtime === '*' ? 'font-weight:600' : ''}, h('td', {}, x.runtime === '*' ? 'all' : x.runtime), h('td', {}, yes(x.taken)),
      h('td', {class: 'n'}, x.count), h('td', {class: 'n'}, fmtMs(x.first_med)), h('td', {class: 'n'}, fmtMs(x.first_p90)), h('td', {class: 'n'}, fmtMs(x.start_med)),
      h('td', {class: 'n'}, fmtMs(x.total_med)), h('td', {class: 'n'}, fmtTok(x.in)), h('td', {class: 'n'}, fmtTok(x.cached))))));
  const chips = obj => h('div', {class: 'chips'}, Object.entries(obj).map(([k, v]) => h('div', {class: 'chip'}, h('span', {}, k), v)));
  const msgs = h('table', {}, h('thead', {}, h('tr', {}, ['time', 'message', 'runtime', 'program', 'why not', 'its age', 'started by', 'start', 'start steps', 'first text', 'ttft', 'in', 'cached', 'out'].map(x => h('th', {}, x)))),
    h('tbody', {}, d.messages.map(m => h('tr', {class: 'click', onclick: () => go('/request/' + m.src + '/' + m.rid)},
      h('td', {class: 'n'}, fmtTime(m.at)), h('td', {class: 'msg'}, h('div', {class: 'clip'}, m.text)), h('td', {}, m.runtime || '—'), h('td', {}, yes(m.taken)),
      h('td', {}, m.taken ? '' : (m.why || m.reason)), h('td', {class: 'n'}, fmtMs(m.age_ms)), h('td', {}, m.trigger || '—'), h('td', {class: 'n'}, fmtMs(m.start_ms)),
      h('td', {class: 'mono'}, Object.entries(m.start_steps || {}).map(([k, v]) => k + ' ' + Math.round(v)).join(' · ')),
      h('td', {class: 'n'}, fmtMs(m.first_text_ms)), h('td', {class: 'n'}, fmtMs(m.ttft_ms)),
      h('td', {class: 'n'}, fmtTok((m.tokens || {}).in)), h('td', {class: 'n'}, fmtTok((m.tokens || {}).cached)), h('td', {class: 'n'}, fmtTok((m.tokens || {}).out))))));
  const warm = d.warm_ups.length ? h('table', {}, h('thead', {}, h('tr', {}, ['time', 'program', 'status', 'instructions', 'thread', 'first text', 'total', 'in', 'cached', 'out'].map(x => h('th', {}, x)))),
    h('tbody', {}, d.warm_ups.map(w => h('tr', {}, h('td', {class: 'n'}, fmtTime(w.at)), h('td', {}, w.id || '—'), h('td', {class: w.status === 'completed' ? 'ok' : 'err'}, w.status, w.error ? ' · ' + w.error : ''),
      h('td', {}, w.instructions || '—'), h('td', {class: 'n'}, fmtMs(w.thread_ms)), h('td', {class: 'n'}, fmtMs(w.first_text_ms)), h('td', {class: 'n'}, fmtMs(w.total_ms)),
      h('td', {class: 'n'}, fmtTok(w.in)), h('td', {class: 'n'}, fmtTok(w.cached)), h('td', {class: 'n'}, fmtTok(w.out)))))) : h('div', {class: 'muted'}, 'No warm-ups recorded.');
  const progs = d.programs.length ? h('table', {}, h('thead', {}, h('tr', {}, ['started', 'program', 'runtime', 'model', 'started by', 'waited', 'ended because', 'samples', 'max memory (resident)', 'avg memory', 'CPU while waiting', 'CPU per min'].map(x => h('th', {}, x)))),
    h('tbody', {}, d.programs.map(p => h('tr', {}, h('td', {class: 'n'}, fmtTime(p.at)), h('td', {}, p.id), h('td', {}, p.runtime), h('td', {}, [p.model, p.effort].filter(Boolean).join(' · ')),
      h('td', {}, p.trigger), h('td', {class: 'n'}, fmtMs(p.age_ms)), h('td', {}, p.why), h('td', {class: 'n'}, p.samples ?? 0), h('td', {class: 'n'}, fmtBytes(p.max_resident)),
      h('td', {class: 'n'}, fmtBytes(p.avg_resident == null ? null : Math.round(p.avg_resident))), h('td', {class: 'n'}, p.cpu_s == null ? '—' : p.cpu_s.toFixed(2) + ' s'),
      h('td', {class: 'n'}, p.cpu_per_min == null ? '—' : p.cpu_per_min.toFixed(2) + ' s'))))) : h('div', {class: 'muted'}, 'No ready programs recorded.');
  put(h('div', {class: 'bar'}, await srcSelect(q.src, v => go('/ready', {src: v})), h('span', {class: 'muted'}, d.took_ms + ' ms · front-door messages only')),
    h('h3', {}, 'Ready program against fresh start'), cmp,
    h('h3', {}, 'Why a message started fresh'), chips(d.reasons),
    h('h3', {}, `Front-door messages (${d.total})`), msgs, pager({page: d.page, pages: d.pages, total: d.total, took_ms: d.took_ms}, q, '/ready'),
    h('h3', {}, `Codex warm-ups (${d.warm_total}) — model calls, never counted as messages`), warm,
    h('h3', {}, `Programs started ahead (${d.program_total})`), chips(d.ends), progs);
}

// ---------------------------------------------------------------- sources
async function viewSources() {
  setNav('sources');
  SOURCES = null;
  const ss = await sources();
  put(h('table', {}, h('thead', {}, h('tr', {}, ['source', 'path', 'opened as', 'size', 'WAL', 'modified', 'first record', 'last record', 'requests', 'spans', 'tasks', 'journal', 'chat', 'resource samples', 'index built'].map(x => h('th', {}, x)))),
    h('tbody', {}, ss.map(s => { const c = s.counts || {};
      return h('tr', {}, h('td', {}, h('b', {}, s.id)), h('td', {class: 'mono'}, s.path), h('td', {}, s.mode, s.error ? h('div', {class: 'err'}, s.error) : null), h('td', {class: 'n'}, fmtBytes(s.size)),
        h('td', {class: 'n'}, s.wal_size == null ? '—' : fmtBytes(s.wal_size)), h('td', {class: 'n'}, fmtTime(s.mtime)), h('td', {class: 'n'}, fmtTime(s.first)), h('td', {class: 'n'}, fmtTime(s.last)),
        h('td', {class: 'n'}, c.requests ?? '—'), h('td', {class: 'n'}, c.spans ?? '—'), h('td', {class: 'n'}, c.tasks ?? '—'), h('td', {class: 'n'}, c.journal ?? '—'),
        h('td', {class: 'n'}, c.chat_entries != null ? c.chat_entries + ' entries' : '', c.chat_history != null ? h('div', {}, c.chat_history + ' history') : null),
        h('td', {class: 'n'}, c.resource_samples ?? '—'), h('td', {class: 'n'}, s.build_ms == null ? '—' : s.build_ms + ' ms')); }))),
    h('p', {class: 'muted'}, 'Every database is opened read-only. The live store is read as a WAL reader; copies with WAL content are read with readonly_shm, so their -shm file is not written; the rest are opened immutable. In "All sources", a request or task found in several databases is shown once, from the first source listed here, with the others named under it.'));
}

async function render() {
  const {parts, q} = route();
  try {
    if (parts[0] === 'request' && parts.length >= 3) await viewRequest(parts[1], parts.slice(2).join('/'));
    else if (parts[0] === 'task' && parts.length >= 3) await viewTask(parts[1], parts.slice(2).join('/'));
    else if (parts[0] === 'tasks') await viewTasks(q);
    else if (parts[0] === 'summary') await viewSummary(q);
    else if (parts[0] === 'ready') await viewReady(q);
    else if (parts[0] === 'sources') await viewSources();
    else await viewRequests(q);
  } catch (e) { fail(e); }
}
window.addEventListener('hashchange', render);
if (!TOKEN) fail(new Error('The address has no token: open the URL the script printed.')); else render();
</script>
</body></html>
"""

if __name__ == "__main__":
    sys.exit(main())
