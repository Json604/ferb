"""Tests for ferb-dash on invented data in a temporary folder.

Run: python3 -I -m unittest discover -s tools/ferb-dash
"""

import http.client
import json
import os
import sqlite3
import sys
import tempfile
import threading
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import dash  # noqa: E402

SCHEMA = """
CREATE TABLE spans (id TEXT PRIMARY KEY, parent_id TEXT, task_id TEXT, kind TEXT NOT NULL, device_id TEXT,
  started_at TEXT NOT NULL, ended_at TEXT, input_json TEXT NOT NULL, output_json TEXT, cost_usd REAL, error TEXT,
  origin TEXT, summary TEXT);
CREATE INDEX spans_task ON spans(task_id);
CREATE INDEX spans_parent ON spans(parent_id);
CREATE TABLE journal (seq INTEGER PRIMARY KEY AUTOINCREMENT, id TEXT NOT NULL UNIQUE, at TEXT NOT NULL,
  kind TEXT NOT NULL, data_json TEXT NOT NULL, origin TEXT);
CREATE INDEX journal_kind ON journal(kind, seq);
CREATE TABLE tasks (id TEXT PRIMARY KEY, tree_id TEXT NOT NULL, parent_id TEXT, request_id TEXT NOT NULL,
  goal TEXT NOT NULL, identity TEXT NOT NULL, role TEXT NOT NULL, scopes_json TEXT NOT NULL, status TEXT NOT NULL,
  outcome_json TEXT NOT NULL DEFAULT '{}', created_at TEXT NOT NULL, updated_at TEXT NOT NULL);
"""
CHAT_ENTRIES = """
CREATE TABLE chat_entries (id TEXT PRIMARY KEY, conversation_id TEXT NOT NULL, kind TEXT NOT NULL,
  state TEXT NOT NULL, request_id TEXT, task_id TEXT, created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
  body_json TEXT NOT NULL);
CREATE INDEX chat_entries_request ON chat_entries (request_id);
CREATE INDEX chat_entries_task ON chat_entries (task_id);
"""
CHAT_HISTORY = """
CREATE TABLE chat_history (id TEXT PRIMARY KEY, kind TEXT NOT NULL, at TEXT NOT NULL, day TEXT NOT NULL,
  open INTEGER NOT NULL DEFAULT 0, ref TEXT, body_json TEXT NOT NULL, updated_at TEXT NOT NULL);
"""

T = "2030-01-02T10:00:%s+00:00"
J = json.dumps


def span(c, sid, kind, start, end, inp, out=None, parent=None, task=None, error=None, cost=None):
    c.execute("INSERT INTO spans (id, parent_id, task_id, kind, started_at, ended_at, input_json, output_json, "
              "cost_usd, error) VALUES (?,?,?,?,?,?,?,?,?,?)",
              (sid, parent, task, kind, T % start, T % end if end else None, J(inp),
               J(out) if out is not None else None, cost, error))


def make_live(path):
    c = sqlite3.connect(path)
    c.execute("PRAGMA journal_mode=wal")
    c.executescript(SCHEMA + CHAT_ENTRIES)
    rid = "req1"
    c.execute("INSERT INTO journal (id, at, kind, data_json) VALUES ('j1', ?, 'chat.message', ?)",
              (T % "00.000", J({"request_id": rid, "text": "Please tidy the invented folder"})))
    span(c, "prep", "planner.prepare", "00.100", "00.300", {"role": "supervisor", "request_id": rid},
         {"steps_ms": {"messages": 50, "blocks": 150}, "total_ms": 200})
    span(c, "turn", "model.turn", "00.300", "04.300",
         {"role": "supervisor", "request_id": rid, "front_door": True, "context": "invented context",
          "system_prompt": "invented prompt"},
         {"text": "On it.", "decided": J({"kind": "task", "text": "On it."}),
          "timing": {"steps_ms": {"ferb_before": 5, "model_call": 3990, "ferb_after": 5}, "total_ms": 4000,
                     "call": {"steps_ms": {"prepare": 10, "start": 80, "stream": 3900, "close": 0},
                              "start_steps_ms": {"options": 1, "spare": 60, "query": 2},
                              "ready_program": {"taken": True, "reason": "taken", "id": "claude-1",
                                                "age_ms": 42000, "trigger": "typing"}},
                     "first_text_ms": 2500}})
    span(c, "use1", "model.usage", "04.200", "04.200", {"runtime": "claude"},
         {"model": "invented-model", "input_tokens": 1000, "cached_input_tokens": 600, "cache_write_tokens": 300,
          "output_tokens": 50, "reasoning_tokens": 0, "cost_usd": 0.01, "blocks": ["thinking", "text"],
          "timing": {"ttft_ms": 1800, "generate_ms": 900, "total_ms": 2700}}, parent="turn")
    span(c, "close1", "model.close", "04.300", "04.400", {"runtime": "claude"}, {"close_ms": 100}, parent="turn")
    # ORCH-781: the program started ahead that this message took, sampled while it waited, and a Codex warm-up
    span(c, "rp1", "runtime.ready", "00.000", "00.300",
         {"runtime": "claude", "id": "claude-1", "trigger": "typing", "model": "sonnet", "effort": "low", "pid": 7},
         {"why": "taken", "age_ms": 120000, "samples": 2})
    for n, cpu in (("rs1", None), ("rs2", 1.25)):
        span(c, n, "runtime.ready.sample", "00.100", "00.100", {"runtime": "claude", "id": "claude-1"},
             {"resident_bytes": 337000000, "footprint_bytes": 300000000, "cpu_s": cpu, "cpu_s_total": 3.0,
              "processes": 2}, parent="rp1")
    span(c, "rp2", "runtime.ready", "00.000", "00.200",
         {"runtime": "codex", "id": "codex-1", "trigger": "opened", "model": "invented", "effort": "low"},
         {"why": "idle", "age_ms": 900000, "samples": 0})
    span(c, "warm1", "model.usage", "00.050", "00.090",
         {"runtime": "codex", "role": "front_door_warm_up", "warm_up": True},
         {"status": "completed", "instructions": "front_door", "total_ms": 1400, "first_text_ms": 1100,
          "thread_ms": 30, "input_tokens": 3100, "cached_input_tokens": 2900, "output_tokens": 2,
          "warm_up": True, "ready_id": "codex-1"}, parent="rp2")
    span(c, "look1", "tool.call", "01.000", "01.200", {"tool": "chat.dispatch_task", "args": {}}, {"result": "ok"},
         parent="turn", task=rid + ".lookups")
    span(c, "reply", "planner.reply", "04.400", "04.500", {"role": "supervisor", "request_id": rid, "kind": "task"},
         {"after_decision_ms": 20})
    # the task it started, its worker and a tool call
    c.execute("INSERT INTO tasks VALUES ('task1', 'task1', NULL, ?, 'Tidy the invented folder', 'ferb', 'mixed',"
              " '[]', 'done', '{\"summary\": \"tidied\"}', ?, ?)", (rid, T % "04.500", T % "09.000"))
    c.execute("INSERT INTO tasks VALUES ('task1.worker', 'task1', 'task1', ?, 'Tidy it', 'ferb', 'worker', '[]',"
              " 'done', '{}', ?, ?)", (rid, T % "04.600", T % "08.000"))
    span(c, "troot", "task", "04.500", "09.000", {"goal": "Tidy the invented folder", "request_id": rid},
         {"status": "done"}, task="task1")
    span(c, "wk", "worker", "04.600", "08.000", {"goal": "Tidy it", "role": "worker"}, {"status": "done"},
         parent="troot", task="task1.worker")
    span(c, "wtool", "tool.call", "05.000", "05.500", {"tool": "files.move", "args": {}}, None, parent="wk",
         task="task1.worker", error="invented failure")
    # a decoy whose task id shares the prefix but not the tree
    span(c, "decoy", "task", "05.000", "06.000", {"goal": "other"}, {}, task="task10")
    c.execute("INSERT INTO tasks VALUES ('task10', 'task10', NULL, 'req9', 'Another invented goal', 'ferb', 'mixed',"
              " '[]', 'failed', '{}', ?, ?)", (T % "05.000", T % "06.000"))
    c.execute("INSERT INTO journal (id, at, kind, data_json) VALUES ('j2', ?, 'chat.plan', ?)",
              (T % "04.450", J({"request_id": rid, "task_id": "task1"})))
    c.execute("INSERT INTO journal (id, at, kind, data_json) VALUES ('j3', ?, 'task.outcome', ?)",
              (T % "09.000", J({"task_id": "task1", "status": "done"})))
    c.execute("INSERT INTO journal (id, at, kind, data_json) VALUES ('j4', ?, 'task.outcome', ?)",
              (T % "06.000", J({"task_id": "task10", "status": "failed"})))
    c.execute("INSERT INTO chat_entries VALUES ('ce1', 'conv', 'plan', 'done', ?, 'task1', ?, ?, ?)",
              (rid, T % "04.450", T % "04.450", J({"text": "On it."})))
    c.commit()
    c.close()


def make_archive(path):
    c = sqlite3.connect(path)
    c.executescript(SCHEMA + CHAT_HISTORY)
    c.execute("INSERT INTO tasks VALUES ('old1', 'old1', NULL, 'reqold', 'An older invented goal', 'owner', 'mixed',"
              " '[]', 'done', '{}', '2029-12-01T09:00:00+00:00', '2029-12-01T09:01:00+00:00')")
    c.execute("INSERT INTO journal (id, at, kind, data_json) VALUES ('o1', '2029-12-01T08:59:59+00:00', "
              "'chat.message', ?)", (J({"request_id": "reqold", "text": "An older invented message"}),))
    c.commit()
    c.close()


def listing(root):
    out = {}
    for d, _, files in os.walk(root):
        for f in files:
            p = os.path.join(d, f)
            st = os.stat(p)
            out[p] = (st.st_size, st.st_mtime_ns)
    return out


class DashTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory()
        home = cls.tmp.name
        os.makedirs(os.path.join(home, ".ferb"))
        os.makedirs(os.path.join(home, "FERB-archive-2029-12-01", ".ferb"))
        make_live(os.path.join(home, ".ferb", "ferb.db"))
        cls.archive_dir = os.path.join(home, "FERB-archive-2029-12-01")
        make_archive(os.path.join(cls.archive_dir, ".ferb", "ferb.db"))
        os.makedirs(os.path.join(home, "FERB-archive-2029-11-30", ".ferb"))
        make_archive(os.path.join(home, "FERB-archive-2029-11-30", ".ferb", "ferb.db"))  # an overlapping copy
        os.utime(os.path.join(home, "FERB-archive-2029-11-30", ".ferb", "ferb.db"), (1, 1))
        cls.before = listing(cls.archive_dir)
        cls.sources = dash.discover(home)
        cls.app = dash.App(cls.sources)
        cls.token = "invented-token"
        cls.srv = dash.Server(cls.app, cls.token)
        cls.port = cls.srv.server_address[1]
        threading.Thread(target=cls.srv.serve_forever, daemon=True).start()

    @classmethod
    def tearDownClass(cls):
        cls.srv.shutdown()
        cls.srv.server_close()
        cls.tmp.cleanup()

    def get(self, path, host=None):
        c = http.client.HTTPConnection("127.0.0.1", self.port, timeout=10)
        c.request("GET", path, headers={"Host": host or f"127.0.0.1:{self.port}"})
        r = c.getresponse()
        body = r.read()
        c.close()
        return r.status, body

    def api(self, path):
        sep = "&" if "?" in path else "?"
        status, body = self.get(f"/api/{path}{sep}t={self.token}")
        self.assertEqual(status, 200, body)
        return json.loads(body)

    def test_sources_found(self):
        self.assertEqual([s.id for s in self.sources], ["live", "archive-2029-12-01", "archive-2029-11-30"])
        self.assertIn("mode=ro", self.sources[0].uri)
        self.assertNotIn("immutable", self.sources[0].uri)
        self.assertIn("immutable=1", self.sources[1].uri)

    def test_request_list(self):
        d = self.api("requests?src=all")
        self.assertEqual(d["total"], 2)
        r = d["rows"][0]
        self.assertEqual(r["rid"], "req1")
        self.assertEqual(r["text"], "Please tidy the invented folder")
        self.assertEqual(r["runtimes"], ["claude"])
        self.assertEqual(r["models"], ["invented-model"])
        self.assertEqual(r["total_ms"], 4400)  # prepare start 00.100 to reply end 04.500
        self.assertEqual(r["first_text_ms"], 2500)
        self.assertEqual(r["ttft_ms"], 1800)
        self.assertEqual(r["generate_ms"], 900)
        self.assertEqual(r["tokens"]["in"], 1000)
        self.assertEqual(r["tokens"]["cached"], 600)
        self.assertEqual(r["tokens"]["write"], 300)
        self.assertEqual(r["tokens"]["out"], 50)
        self.assertTrue(r["thinking"])
        self.assertAlmostEqual(r["cost"], 0.01)
        self.assertEqual(r["ended"], "hand-off")
        self.assertEqual(r["tasks"], 2)
        self.assertEqual(d["rows"][1]["src"], "archive-2029-12-01")
        # a request in two sources is listed once, naming the other source once however often it is asked for
        self.assertEqual(self.api("requests?src=all")["rows"][1]["also_in"], ["archive-2029-11-30"])
        # filters
        self.assertEqual(self.api("requests?q=an%20older")["total"], 1)
        self.assertEqual(self.api("requests?runtime=claude")["total"], 1)
        self.assertEqual(self.api("requests?slow=5")["total"], 0)
        self.assertEqual(self.api("requests?slow=4")["total"], 1)
        self.assertEqual(self.api("requests?from=2030-01-02")["total"], 1)

    def test_request_detail(self):
        d = self.api("request?src=live&rid=req1")
        ids = [s["id"] for s in d["spans"]]
        for want in ("prep", "turn", "use1", "close1", "look1", "reply", "troot", "wk", "wtool"):
            self.assertIn(want, ids)
        self.assertNotIn("decoy", ids)
        by = {s["id"]: s for s in d["spans"]}
        self.assertEqual(by["use1"]["depth"], 1)
        self.assertEqual(by["wtool"]["depth"], 2)
        self.assertEqual(by["wtool"]["error"], "invented failure")
        self.assertEqual(by["turn"]["off_ms"], 200)
        self.assertEqual(by["turn"]["dur_ms"], 4000)
        self.assertEqual(by["wtool"]["label"], "files.move")
        self.assertLess(ids.index("turn"), ids.index("use1"))
        self.assertEqual(len(d["turns"]), 1)
        self.assertEqual(d["turns"][0]["decided"]["kind"], "task")
        kinds = {j["kind"] for j in d["journal"]}
        self.assertEqual(kinds, {"chat.message", "chat.plan", "task.outcome"})
        self.assertNotIn("j4", [j["id"] for j in d["journal"]])
        self.assertEqual([e["id"] for e in d["chat"]], ["ce1"])
        self.assertEqual({t["id"] for t in d["tasks"]}, {"task1", "task1.worker"})
        span = self.api("span?src=live&id=turn")
        self.assertEqual(span["input"]["request_id"], "req1")
        self.assertEqual(span["output"]["timing"]["first_text_ms"], 2500)

    def test_tasks_combined(self):
        d = self.api("tasks?src=all")
        ids = [(t["src"], t["id"]) for t in d["rows"]]
        self.assertEqual(set(ids), {("live", "task1"), ("live", "task1.worker"), ("live", "task10"),
                                    ("archive-2029-12-01", "old1")})
        by = {t["id"]: t for t in d["rows"]}
        self.assertEqual(by["task1"]["message"], "Please tidy the invented folder")
        self.assertEqual(by["old1"]["message"], "An older invented message")
        self.assertEqual(by["task1"]["duration_ms"], 4500)
        self.assertEqual(self.api("tasks?status=failed")["total"], 1)
        self.assertEqual(self.api("tasks?roots=1")["total"], 3)
        t = self.api("task?src=live&id=task1")
        self.assertEqual(t["task"]["outcome_json"], {"summary": "tidied"})
        self.assertEqual({s["id"] for s in t["spans"]}, {"troot", "wk", "wtool"})
        self.assertEqual(self.api("summary?src=all")["groups"][0]["day"], "*")

    def test_ready_programs(self):
        d = self.api("ready?src=live")
        self.assertEqual(d["total"], 1)
        m = d["messages"][0]
        self.assertEqual((m["rid"], m["runtime"], m["taken"], m["trigger"], m["age_ms"]),
                         ("req1", "claude", True, "typing", 42000))
        self.assertEqual(m["start_ms"], 63)
        self.assertEqual(m["first_text_ms"], 2500)
        self.assertEqual(m["tokens"]["cached"], 600)
        self.assertEqual(d["reasons"], {"taken": 1})
        self.assertEqual([(g["runtime"], g["taken"], g["count"]) for g in d["compare"]],
                         [("*", True, 1), ("claude", True, 1)])
        self.assertEqual(len(d["warm_ups"]), 1)
        w = d["warm_ups"][0]
        self.assertEqual((w["status"], w["in"], w["cached"], w["total_ms"], w["id"]),
                         ("completed", 3100, 2900, 1400, "codex-1"))
        by = {p["id"]: p for p in d["programs"]}
        self.assertEqual(set(by), {"claude-1", "codex-1"})
        self.assertEqual((by["claude-1"]["why"], by["claude-1"]["samples"], by["claude-1"]["max_resident"]),
                         ("taken", 2, 337000000))
        self.assertAlmostEqual(by["claude-1"]["cpu_s"], 1.25)
        self.assertEqual(by["codex-1"]["why"], "idle")
        self.assertEqual(d["ends"], {"taken": 1, "idle": 1})
        # a warm-up is never one of the owner's messages
        self.assertEqual(self.api("requests?src=live")["total"], 1)
        self.assertEqual(self.api("request?src=live&rid=req1")["turns"][0]["decided"]["kind"], "task")

    def test_refusals(self):
        self.assertEqual(self.get("/api/requests")[0], 403)
        self.assertEqual(self.get("/?t=wrong")[0], 403)
        self.assertEqual(self.get(f"/?t={self.token}", host=f"evil.example:{self.port}")[0], 403)
        self.assertEqual(self.get(f"/?t={self.token}", host="127.0.0.1:1")[0], 403)
        status, body = self.get(f"/?t={self.token}", host=f"localhost:{self.port}")
        self.assertEqual(status, 200)
        self.assertNotIn(b"http://", body.replace(b"http://www.w3.org/2000/svg", b""))
        c = http.client.HTTPConnection("127.0.0.1", self.port, timeout=10)
        c.request("POST", f"/api/requests?t={self.token}", body=b"", headers={"Host": f"127.0.0.1:{self.port}"})
        self.assertEqual(c.getresponse().status, 405)
        c.close()

    def test_archive_untouched(self):
        self.api("requests?src=all")
        self.api("tasks?src=archive-2029-12-01")
        self.assertEqual(listing(self.archive_dir), self.before)


if __name__ == "__main__":
    unittest.main()
