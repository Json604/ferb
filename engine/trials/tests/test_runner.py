"""The runner's own parts, offline: the gate on FERB.app's tasks, the trial home's config, the scripted hand-off,
the card's answers to questions, collection from a trial store, the stage table. (Its whole loop with the real daemon
is engine/trials/selftest.py.)"""

# decision: TEST-520

import json
import os
import sqlite3
import tempfile
import time
import unittest

import cases
import runner

MIGRATIONS = os.path.join(runner.REPO, "engine", "runtime", "store", "migrations")


def read(path, mode="r"):
    with open(path, mode) as f:
        return f.read()


def store(path):
    """A temp store with FERB's own migrations applied (the tasks and spans tables as the daemon has them)."""
    conn = sqlite3.connect(path)
    for name in sorted(os.listdir(MIGRATIONS)):
        if name.endswith(".sql"):
            conn.executescript(read(os.path.join(MIGRATIONS, name)))
    conn.commit()
    return conn


def task(conn, tid, status, updated, parent=None):
    conn.execute("INSERT INTO tasks (id, tree_id, parent_id, request_id, goal, identity, role, scopes_json, status, "
                 "created_at, updated_at) VALUES (?, ?, ?, 'req-1', 'a goal', 'owner', 'worker', '[]', ?, ?, ?)",
                 (tid, parent or tid, parent, status, updated, updated))


class Gate(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.db = os.path.join(self.tmp.name, "ferb.db")

    def tearDown(self):
        self.tmp.cleanup()

    def test_no_store_is_no_task(self):
        self.assertEqual(runner.owner_busy(self.db), [])

    def test_a_root_task_not_ended_blocks_and_ended_ones_dont(self):
        conn = store(self.db)
        now = time.time()
        recent = time.strftime("%Y-%m-%dT%H:%M:%S+00:00", time.gmtime(now - 600))
        old = time.strftime("%Y-%m-%dT%H:%M:%S+00:00", time.gmtime(now - 3 * 86400))
        task(conn, "done-1", "done", recent)
        task(conn, "failed-1", "failed", recent)
        conn.commit()
        self.assertEqual(runner.owner_busy(self.db, now), [])
        task(conn, "child-1", "running", recent, parent="done-1")
        conn.commit()
        self.assertEqual(runner.owner_busy(self.db, now), [], "a step's row is not a root task")
        for status in runner.NOT_ENDED:
            task(conn, "t-" + status, status, recent)
        task(conn, "stale-1", "running", old)
        conn.commit()
        conn.close()
        busy = runner.owner_busy(self.db, now)
        self.assertEqual(sorted(b["status"] for b in busy), sorted(list(runner.NOT_ENDED) + ["running"]))
        self.assertEqual([b["id"] for b in busy if b["stale"]], ["stale-1"], "a stale one still blocks")

    def test_the_owners_store_is_opened_read_only(self):
        conn = store(self.db)
        conn.close()
        before = read(self.db, "rb")
        os.chmod(self.db, 0o400)
        runner.owner_busy(self.db)
        self.assertEqual(read(self.db, "rb"), before)

    def test_an_unreadable_store_fails_closed(self):
        with open(self.db, "wb") as f:
            f.write(b"not a database")
        with self.assertRaises(sqlite3.DatabaseError):
            runner.owner_busy(self.db)


class Home(unittest.TestCase):
    def test_config_puts_every_role_on_one_runtime_and_the_temp_profile(self):
        owner = runner.config_toml("claude", "opus", "owner")
        self.assertIn('orchestrator = "claude"\nworker = "claude"\nchecker = "claude"', owner)
        self.assertIn('[models]\nclaude = "opus"', owner)
        self.assertIn('owner_profile = "chrome/Default"', owner)
        ferb = runner.config_toml("codex", "gpt-6-astra", "ferb")
        self.assertIn('[identity]\nbrowser = "chrome"\nprofile = "Default"', ferb)

    def test_every_arm_gets_the_same_hand_off(self):
        card = cases.load("tc_write_new")
        said = cases.render(card, "")
        a = runner.front_script(said["front"])
        b = runner.front_script(said["front"])
        self.assertEqual(a, b)
        call = a["by_role"]["orchestrator"][0]["events"][0]
        self.assertEqual((call["kind"], call["name"]), ("front_call", "chat.dispatch_task"))
        self.assertIn(call["arguments"]["quote"], said["request"])
        self.assertEqual(list(a["by_role"]), ["orchestrator"], "worker and checker stay real")


class Questions(unittest.TestCase):
    def test_the_first_matching_answer_is_given(self):
        class Card:
            ANSWERS = [{"match": "send form", "answer": "yes"}, {"match": "", "answer": "Do as I asked."}]
        self.assertEqual(runner.answer_for(Card, {"kind": "approval", "summary": "Send the form to the site?"}),
                         "yes")
        self.assertEqual(runner.answer_for(Card, {"kind": "owner_question", "summary": "Which file?"}),
                         "Do as I asked.")

        class Silent:
            ANSWERS = []
        self.assertIsNone(runner.answer_for(Silent, {"summary": "anything"}))


class Collect(unittest.TestCase):
    def test_calls_carry_their_worker_run_and_checks_are_apart(self):
        with tempfile.TemporaryDirectory() as tmp:
            db = os.path.join(tmp, "ferb.db")
            conn = store(db)
            task(conn, "tree", "done", "2026-01-01T09:00:00+00:00")
            rows = [("worker", "tree", {"role": "worker"}, None, None),
                    ("tool.call", "tree", {"tool": "fs.list", "args": {"path": "~"}}, {"items": []}, None),
                    ("worker.fresh_run", "tree", {"context_tokens": 61000, "threshold": 60000, "calls": 10}, {},
                     None),
                    ("worker", "tree", {"role": "worker"}, None, None),
                    ("tool.call", "tree", {"tool": "fs.write", "args": {"path": "a"}}, None, "refused"),
                    ("worker", "tree.verify", {"role": "checker"}, None, None),
                    ("tool.call", "tree.verify", {"tool": "task.evidence", "args": {}}, {}, None),
                    ("model.usage", "tree", {"runtime": "claude"}, {"requests": 3, "input_tokens": 300,
                                                                     "output_tokens": 30}, None)]
            for i, (kind, tid, inp, out, err) in enumerate(rows):
                conn.execute("INSERT INTO spans (id, kind, task_id, started_at, input_json, output_json, error) "
                             "VALUES (?, ?, ?, '2026-01-01T09:00:00+00:00', ?, ?, ?)",
                             ("s%d" % i, kind, tid, json.dumps(inp), json.dumps(out) if out is not None else None,
                              err))
            conn.commit()
            conn.close()
            got = runner.collect(db)
        self.assertEqual(got["status"], "done")
        self.assertEqual([(c["tool"], c["run"], bool(c["error"])) for c in got["calls"]],
                         [("fs.list", 1, False), ("fs.write", 2, True)])
        self.assertEqual((got["worker_runs"], got["checks"]), (2, 1))
        self.assertEqual(got["fresh_runs"], [{"context_tokens": 61000, "threshold": 60000, "calls": 10}])
        self.assertEqual(got["usage"][0]["requests"], 3)


class Table(unittest.TestCase):
    def test_one_row_per_run(self):
        text = runner.table([{"run": "a-on-0", "arm": "on", "status": "done", "pass": True, "calls": 3,
                              "relay": {"counted": 4}}])
        self.assertEqual(len(text.strip().splitlines()), 3)
        self.assertIn("| a-on-0 | on | done | True | 3 |", text)


if __name__ == "__main__":
    unittest.main()
