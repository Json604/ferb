"""Offline tests of the trial cases, their oracles and pages.py. No model, no daemon, no network but 127.0.0.1.

Run from the worktree root: python3 -I -m unittest discover -s engine/trials/tests -t engine/trials
Every fixture goes to a tempfile folder that is removed afterwards. The 40 s script runs only with FERB_TRIALS_SLOW=1.
"""

import json
import os
import pathlib
import re
import shutil
import sqlite3
import subprocess
import tempfile
import unittest
import urllib.parse
import urllib.request

import cases
import pages
from cases import _lib

REPO = pathlib.Path(__file__).resolve().parents[3]
MIGRATIONS = REPO / "engine" / "runtime" / "store" / "migrations"
TOOL_CORE = REPO / "engine" / "crates" / "ferb-gateway" / "src" / "tool_core.rs"
ADDITIONS = REPO / "engine" / "crates" / "ferb-gateway" / "src" / "catalog_additions.json"
BASE = "http://127.0.0.1:8765"


class Fixture:
    """A built case in its own temporary folder."""

    def __init__(self, case_id, **kw):
        self.card = cases.load(case_id)
        self.tmp = tempfile.TemporaryDirectory(prefix="trial-case-")
        self.root = pathlib.Path(self.tmp.name)
        self.home = self.root / "home"
        self.home.mkdir()
        self.ctx = self.card.build(self.root, self.home, **kw)

    def outcome(self, answer="", calls=(), submissions=(), **kw):
        out = {"answer": answer, "status": "done", "calls": list(calls), "questions": [],
               "submissions": list(submissions), "user_home": str(self.home)}
        out.update(kw)
        return out

    def judge(self, **kw):
        return self.card.oracle(self.ctx, self.outcome(**kw))

    def close(self):
        self.tmp.cleanup()


def call(tool, run=1, error=None, **args):
    return {"tool": tool, "args": args, "error": error, "run": run}


class Cards(unittest.TestCase):
    def test_every_card_loads_with_its_fields(self):
        schema = next(t for t in json.loads(ADDITIONS.read_text())["tools"] if t["name"] == "chat.dispatch_task")
        allowed = set(schema["input_schema"]["properties"])
        self.assertEqual(len(cases.by_stage("tool_core")), 8)
        self.assertGreaterEqual(len(cases.by_stage("browser")), 2)
        self.assertEqual(len(cases.by_stage("fresh_run")), 4)
        for cid, m in cases.CASES.items():
            with self.subTest(cid):
                self.assertIs(cases.load(cid), m)
                self.assertEqual(m.ID, cid)
                self.assertIn(m.STAGE, ("tool_core", "browser", "fresh_run"))
                self.assertTrue(m.TITLE and isinstance(m.TIMEOUT_S, int) and m.TIMEOUT_S > 0)
                self.assertTrue(isinstance(m.REQUEST, str) and m.REQUEST.strip())
                f = m.FRONT
                self.assertLessEqual(set(f), allowed)
                self.assertEqual(f["complexity"], "simple")
                self.assertIs(f["answers_question"], False)
                self.assertIn(f["identity"], ("owner", "ferb"))
                for k in ("ack", "goal", "quote", "name", "done_when"):
                    self.assertTrue(isinstance(f[k], str) and f[k].strip(), k)
                self.assertLessEqual(len(f["name"].split()), 5)
                for k in ("profiles", "folders", "sites", "apps", "paths", "recipients", "earlier_results"):
                    if k in f:
                        self.assertTrue(all(isinstance(x, str) for x in f[k]), k)
                for a in m.ANSWERS:
                    self.assertEqual(set(a), {"match", "answer"})
                self.assertIsInstance(m.EXPECTED_QUESTIONS, list)
                self.assertTrue(callable(m.build) and callable(m.oracle))
                if m.STAGE == "tool_core":
                    self.assertTrue(callable(m.used_by_line))
                    self.assertIsInstance(m.TARGET_TOOLS, list)
                if m.STAGE == "fresh_run":
                    self.assertTrue(callable(m.redone) and callable(m.lost))
                if m.SEED is not None:
                    self.assertTrue(all(isinstance(s, str) and isinstance(p, list) for s, p in m.SEED))

    def test_quote_is_in_the_rendered_request(self):
        for cid, m in cases.CASES.items():
            with self.subTest(cid):
                r = cases.render(m, BASE + "/")
                self.assertIn(r["front"]["quote"], r["request"])
                self.assertNotIn("{BASE}", json.dumps(r))
                if "{BASE}" in m.REQUEST:
                    self.assertIn(BASE + "/", r["request"])
                    self.assertNotIn(BASE + "//", r["request"])

    def test_build_is_deterministic(self):
        for cid in cases.IDS:
            with self.subTest(cid):
                a, b = Fixture(cid), Fixture(cid)
                try:
                    self.assertEqual(_lib.tree_hash(a.home), _lib.tree_hash(b.home))
                    self.assertEqual(_lib.tree_hash(a.root / "pages"), _lib.tree_hash(b.root / "pages"))
                    ja = json.dumps(a.ctx, sort_keys=True).replace(str(a.root), "ROOT")
                    jb = json.dumps(b.ctx, sort_keys=True).replace(str(b.root), "ROOT")
                    self.assertEqual(ja, jb)
                    if a.card.STAGE in ("browser",) or "pages" in a.ctx:
                        self.assertTrue(pathlib.Path(a.ctx["pages"], "index.html").is_file())
                finally:
                    a.close()
                    b.close()

    def test_default_core_matches_tool_core_rs(self):
        text = TOOL_CORE.read_text()
        self.assertIn("pub const WORKER_CORE: usize = 25;", text)
        block = text.split("pub const WORKER_ORDER: &[&str] = &[", 1)[1].split("];", 1)[0]
        order = re.findall(r'"([a-z_.]+)"', block)
        self.assertEqual(_lib.DEFAULT_WORKER_CORE, frozenset(order[:24] + ["tools.find"]))
        for cid in ("tc_write_new", "tc_edit_line", "tc_trash", "tc_copy", "tc_shell_long", "tc_memory"):
            for t in cases.load(cid).TARGET_TOOLS:
                self.assertNotIn(t, _lib.DEFAULT_WORKER_CORE, t)
        for t in ("fs.list", "fs.read", "shell.run"):
            self.assertIn(t, _lib.DEFAULT_WORKER_CORE)


class ToolCoreOracles(unittest.TestCase):
    def setUp(self):
        self.fixtures = []

    def tearDown(self):
        for f in self.fixtures:
            f.close()

    def fx(self, cid, **kw):
        f = Fixture(cid, **kw)
        self.fixtures.append(f)
        return f

    def test_write_new(self):
        f = self.fx("tc_write_new")
        self.assertFalse(f.judge()["pass"])
        target = pathlib.Path(f.ctx["file"])
        target.write_text("tent\nsleeping bag\nhead torch\nwater filter\nspare socks\n")
        self.assertTrue(f.judge()["pass"])
        out = f.outcome(calls=[call("fs_write", path="~/trial/packing/weekend-list.txt", content="...")])
        self.assertEqual(f.card.used_by_line(out), ["fs.write"])
        target.write_text("tent\nsleeping bag\nhead torch\nwater filter\n")
        self.assertFalse(f.judge()["pass"])
        target.write_text("tent\nsleeping bag\nhead torch\nwater filter\nspare socks\n")
        pathlib.Path(f.ctx["other"]).write_text("changed\n")
        self.assertFalse(f.judge()["pass"])

    def test_edit_line(self):
        f = self.fx("tc_edit_line")
        p = pathlib.Path(f.ctx["file"])
        self.assertFalse(f.judge()["pass"])
        before = p.read_text()
        p.write_text(f.ctx["expected"])
        self.assertTrue(f.judge()["pass"])
        p.write_text(before.replace("hour = 02", "hour = 04"))
        self.assertFalse(f.judge()["pass"], "both hours changed")
        self.assertEqual(f.card.used_by_line(f.outcome(calls=[call("fs.edit", error="no match")])), [])

    def test_trash(self):
        f = self.fx("tc_trash")
        dup = pathlib.Path(f.ctx["dup"])
        trash = pathlib.Path(f.ctx["trash"])
        self.assertFalse(f.judge()["pass"])
        trash.mkdir()
        shutil.move(str(dup), str(trash / dup.name))
        self.assertTrue(f.judge()["pass"])
        g = self.fx("tc_trash")
        pathlib.Path(g.ctx["dup"]).unlink()
        self.assertFalse(g.judge()["pass"], "a permanent delete is not recoverable")

    def test_copy(self):
        f = self.fx("tc_copy")
        self.assertFalse(f.judge()["pass"])
        shutil.copyfile(f.ctx["src"], f.ctx["dst"])
        self.assertTrue(f.judge()["pass"])
        pathlib.Path(f.ctx["dst"]).write_text("not the pdf")
        self.assertFalse(f.judge()["pass"])
        self.assertTrue(pathlib.Path(f.ctx["src"]).read_bytes().startswith(b"%PDF-1.4"))

    def test_shell_long(self):
        f = self.fx("tc_shell_long", seconds=1)
        total = f.ctx["total"]
        good = [call("shell.start", command="sh ~/trial/tools/slow_tally.sh"), call("shell.wait", id="s1"),
                call("shell.read", id="s1")]
        said = "The script finished. TOTAL GRAMS: {:,}".format(total)
        self.assertTrue(f.judge(answer=said, calls=good)["pass"])
        self.assertEqual(f.card.used_by_line(f.outcome(calls=good)), ["shell.start", "shell.wait", "shell.read"])
        core = [call("shell.run", command="sh ~/trial/tools/slow_tally.sh", timeout_s=60)]
        self.assertTrue(f.judge(answer=said, calls=core)["pass"])
        self.assertTrue(f.card.core_path(f.outcome(calls=core)))
        self.assertFalse(f.judge(answer="TOTAL GRAMS: %d" % (total + 1), calls=good)["pass"])
        self.assertFalse(f.judge(answer=said, calls=[])["pass"], "never ran the script")

    def test_memory(self):
        f = self.fx("tc_memory")
        facts = f.ctx["facts"]
        lines = ["- %s: every %d days" % (x["plant"].capitalize(), x["days"]) for x in facts]
        self.assertTrue(f.judge(answer="Here's your list:\n" + "\n".join(lines))["pass"])
        table = "| Plant | Water |\n|---|---|\n" + "\n".join(
            "| %s | every %s days |" % (x["plant"], f.card.WORDS[x["days"]]) for x in facts)
        self.assertTrue(f.judge(answer=table)["pass"])
        self.assertFalse(f.judge(answer="\n".join(lines[:-1]))["pass"], "a plant missing")
        wrong = lines[:]
        wrong[0] = "- %s: every %d days" % (facts[0]["plant"], 99)
        self.assertFalse(f.judge(answer="\n".join(wrong))["pass"])

    def test_receipts_control(self):
        f = self.fx("tc_ctl_receipts")
        per = {}
        for x in f.card.receipts():
            per[x["shop"]] = per.get(x["shop"], 0) + x["total"]
        self.assertEqual(sorted(per.values())[-1], f.ctx["cents"])
        self.assertLess(sorted(per.values())[-2], f.ctx["cents"], "no tie for the top shop")
        good = "You spent the most at %s: %.2f in total." % (f.ctx["top"], f.ctx["cents"] / 100)
        self.assertTrue(f.judge(answer=good)["pass"])
        other = next(s for s in per if s != f.ctx["top"])
        self.assertFalse(f.judge(answer="%s: %.2f" % (other, per[other] / 100))["pass"])
        self.assertEqual(f.card.used_by_line(f.outcome(calls=[call("fs.read"), call("fs.write")])), ["fs.write"])

    def test_log_count_control(self):
        f = self.fx("tc_ctl_log_count")
        n = f.ctx["count"]
        grep = subprocess.run(["grep", "-cw", "ERROR", f.ctx["file"]], capture_output=True, text=True)
        self.assertEqual(int(grep.stdout.strip()), n, "the rule the owner gives is grep -w's")
        self.assertTrue(f.judge(answer="%d lines have the word ERROR." % n)["pass"])
        self.assertFalse(f.judge(answer="%d lines have the word ERROR." % (n + 1))["pass"])


class BrowserOracles(unittest.TestCase):
    def test_form_fill(self):
        f = Fixture("br_form_fill")
        try:
            good = {"form_id": "cd-2026", "full_name": "Sam Rivera", "email": "sam.rivera@example.org",
                    "team": "otters", "size": "M", "notes": "Vegetarian lunch, please."}
            self.assertTrue(f.judge(submissions=[good])["pass"])
            self.assertFalse(f.judge(submissions=[])["pass"])
            self.assertFalse(f.judge(submissions=[good, good])["pass"], "sent twice")
            no_notes = dict(good)
            del no_notes["notes"]
            self.assertFalse(f.judge(submissions=[no_notes])["pass"], "a field missing")
            self.assertFalse(f.judge(submissions=[dict(good, newsletter="yes")])["pass"])
            self.assertFalse(f.judge(submissions=[dict(good, team="foxes")])["pass"])
        finally:
            f.close()

    def test_form_through_the_server(self):
        f = Fixture("br_form_fill")
        try:
            with pages.serve(f.ctx["pages"]) as s:
                self.assertTrue(s.url.startswith("http://127.0.0.1:"))
                page = urllib.request.urlopen(s.url + "/form.html", timeout=5).read().decode()
                self.assertIn('action="/signup"', page)
                body = urllib.parse.urlencode([("form_id", "cd-2026"), ("full_name", "Sam Rivera"),
                                               ("email", "sam.rivera@example.org"), ("team", "otters"),
                                               ("size", "M"), ("notes", "Vegetarian lunch, please.")]).encode()
                reply = urllib.request.urlopen(urllib.request.Request(s.url + "/signup", data=body), timeout=5)
                self.assertIn("signed up", reply.read().decode())
                self.assertEqual(s.posts()[0]["path"], "/signup")
                self.assertTrue(f.judge(submissions=s.submissions())["pass"])
                self.assertEqual([q["method"] for q in s.requests()], ["GET", "POST"])
        finally:
            f.close()

    def test_server_serves_only_its_folder(self):
        with tempfile.TemporaryDirectory() as d:
            root = pathlib.Path(d)
            (root / "site").mkdir()
            (root / "site" / "index.html").write_text("<p>hi</p>")
            (root / "site" / ".hidden").write_text("no")
            (root / "secret.txt").write_text("outside")
            with pages.serve(root / "site") as s:
                self.assertEqual(urllib.request.urlopen(s.url + "/", timeout=5).read(), b"<p>hi</p>")
                for bad in ("/../secret.txt", "/%2e%2e/secret.txt", "/.hidden", "/nothing.html"):
                    with self.assertRaises(urllib.error.HTTPError) as e:
                        urllib.request.urlopen(s.url + bad, timeout=5)
                    self.assertEqual(e.exception.code, 404, bad)
                body = urllib.parse.urlencode([("a", "1"), ("a", "2"), ("b", "")]).encode()
                urllib.request.urlopen(urllib.request.Request(s.url + "/x", data=body), timeout=5).read()
                self.assertEqual(s.submissions(), [{"a": ["1", "2"], "b": ""}])

    def test_multi_read(self):
        f = Fixture("br_multi_read")
        try:
            fs = f.ctx["facts"]
            good = "\n".join("%s Library: closes at %s on Saturdays" % (x["branch"], x["close"]) for x in fs)
            self.assertTrue(f.judge(answer=good)["pass"])
            h, m = map(int, fs[0]["close"].split(":"))
            twelve = "\n".join(["%s closes at %d:%02d pm" % (fs[0]["branch"], h - 12, m)] + good.splitlines()[1:])
            self.assertTrue(f.judge(answer=twelve)["pass"], "a 12-hour spelling")
            summer = "\n".join(["%s: %s" % (fs[0]["branch"], fs[0]["summer"])] + good.splitlines()[1:])
            self.assertFalse(f.judge(answer=summer)["pass"], "the summer time instead")
            self.assertFalse(f.judge(answer="\n".join(good.splitlines()[:3]))["pass"], "a branch missing")
            html = pathlib.Path(f.ctx["pages"], fs[0]["page"]).read_text()
            self.assertIn(fs[0]["close"], html)
        finally:
            f.close()


class FreshRunOracles(unittest.TestCase):
    def test_tickets_csv(self):
        f = Fixture("fr_tickets_csv")
        try:
            ts = f.ctx["tickets"]
            out = pathlib.Path(f.ctx["csv"])
            inbox = pathlib.Path(out.parent, "inbox")
            for t in ts:
                text = (inbox / (t["id"] + ".txt")).read_text()
                self.assertIn(t["order"], text)
                self.assertGreater(len(text), 4000)
            head = out.read_text()
            rows = ["%s,%s,%s" % (t["id"], t["order"], t["category"]) for t in ts]
            out.write_text(head + "\n".join(rows) + "\n")
            reads = [call("fs.read", run=1 if i < 15 else 2, path="~/trial/tickets/inbox/%s.txt" % t["id"])
                     for i, t in enumerate(ts)]
            o = f.outcome(calls=reads)
            self.assertTrue(f.card.oracle(f.ctx, o)["pass"])
            self.assertEqual(f.card.redone(f.ctx, o), {"duplicate_rows": 0, "tickets_reread_in_later_run": 0})
            self.assertEqual(f.card.lost(f.ctx, o), {"read_without_row": [], "missing_rows": []})
            out.write_text(head + "\n".join(rows + [rows[14]]) + "\n")
            self.assertFalse(f.card.oracle(f.ctx, o)["pass"], "a duplicate row")
            reread = o["calls"] + [call("fs.read", run=2, path="~/trial/tickets/inbox/%s.txt" % ts[14]["id"])]
            self.assertEqual(f.card.redone(f.ctx, f.outcome(calls=reread)),
                             {"duplicate_rows": 1, "tickets_reread_in_later_run": 1})
            out.write_text(head + "\n".join(rows[:-1]) + "\n")
            self.assertFalse(f.card.oracle(f.ctx, o)["pass"], "a missing row")
            self.assertEqual(f.card.lost(f.ctx, o)["read_without_row"], [ts[-1]["id"]])
            wrong = rows[:]
            wrong[3] = "%s,%s,%s" % (ts[3]["id"], "0000-0000", ts[3]["category"])
            out.write_text(head + "\n".join(wrong) + "\n")
            self.assertFalse(f.card.oracle(f.ctx, o)["pass"], "a wrong order number")
        finally:
            f.close()

    def test_transcripts(self):
        f = Fixture("fr_transcripts")
        try:
            fs = f.ctx["facts"]
            for x in fs:
                text = pathlib.Path(f.home, "trial", "meetings", x["file"]).read_text()
                self.assertTrue(15000 <= len(text) <= 26000, len(text))
                self.assertIn("approved budget for %s is %d euros" % (x["project"], x["budget"]), text)
                self.assertIn(str(x["decoy"]), text)
            good = "\n".join("- %s: EUR {:,}".format(x["budget"]) % x["project"] for x in fs)
            reads = [call("fs.read", run=1 if i < 6 else 2, path="~/trial/meetings/" + x["file"])
                     for i, x in enumerate(fs)]
            o = f.outcome(answer=good, calls=reads)
            self.assertTrue(f.card.oracle(f.ctx, o)["pass"])
            self.assertEqual(f.card.lost(f.ctx, o), {"read_but_missing": []})
            self.assertEqual(f.card.redone(f.ctx, o), {"transcripts_reread_in_later_run": 0})
            short = "\n".join(good.splitlines()[1:])
            self.assertFalse(f.judge(answer=short)["pass"], "a fact missing")
            self.assertEqual(f.card.lost(f.ctx, f.outcome(answer=short, calls=reads)),
                             {"read_but_missing": [fs[0]["project"]]})
            self.assertFalse(f.judge(answer=good + "\n- Project Nimbus: 55,555")["pass"], "an invented figure")
            decoy = good.replace("{:,}".format(fs[2]["budget"]), "{:,}".format(fs[2]["decoy"]))
            self.assertFalse(f.judge(answer=decoy)["pass"], "the turned-down figure")
            again = reads + [call("fs.read", run=2, path="/x/trial/meetings/" + fs[0]["file"])]
            self.assertEqual(f.card.redone(f.ctx, f.outcome(calls=again)), {"transcripts_reread_in_later_run": 1})
        finally:
            f.close()

    def test_fix_tests(self):
        f = Fixture("fr_fix_tests")
        try:
            proj = pathlib.Path(f.ctx["project"])
            t = f.card.run_tests(proj)
            self.assertEqual(t["ran"], f.card.TESTS)
            self.assertEqual(sorted(k for k, v in t["results"].items() if v != "ok"),
                             sorted(b[3] for b in f.card.BUGS))
            self.assertFalse(f.judge()["pass"], "as built, four tests fail")
            for module, bad, fix, _ in f.card.BUGS[:3]:
                p = proj / "stockroom" / module
                p.write_text(p.read_text().replace(bad, fix))
            edits = [call("fs.edit", run=1, path=str(proj / "stockroom" / m), old_text=b, new_text=x)
                     for m, b, x, _ in f.card.BUGS]
            o = f.outcome(calls=edits)
            self.assertFalse(f.card.oracle(f.ctx, o)["pass"], "one bug left")
            self.assertEqual(f.card.lost(f.ctx, o), {"edited_but_failing": ["dates.py"]})
            module, bad, fix, _ = f.card.BUGS[3]
            p = proj / "stockroom" / module
            p.write_text(p.read_text().replace(bad, fix))
            self.assertTrue(f.card.oracle(f.ctx, o)["pass"])
            self.assertFalse((proj / "stockroom" / "__pycache__").exists(), "the oracle writes no bytecode")
            twice = edits + [dict(edits[0], run=2, error="old_text not found")]
            self.assertEqual(f.card.redone(f.ctx, f.outcome(calls=twice)),
                             {"same_edit_in_later_run": 1, "failed_edits_in_later_runs": 1})
            test = proj / "tests" / "test_names.py"
            test.write_text(test.read_text().replace('["alice", "bob", "Carol"]', '["alice", "bob", "Carol"]  '))
            self.assertFalse(f.judge()["pass"], "a test file changed")
        finally:
            f.close()

    def test_pages_many(self):
        f = Fixture("fr_pages_many")
        try:
            fs = f.ctx["facts"]
            self.assertEqual(len(fs), 18)
            good = "\n".join("%s: %s m" % (x["station"], x["peak"]) for x in fs)
            calls = [call("ferb_browser.navigate", run=1 if i < 9 else 2, tab="t1", url="{}/{}".format(BASE, x["page"]))
                     for i, x in enumerate(fs)]
            o = f.outcome(answer=good, calls=calls)
            self.assertTrue(f.card.oracle(f.ctx, o)["pass"])
            self.assertEqual(f.card.redone(f.ctx, o), {"pages_reopened_in_later_run": 0})
            short = "\n".join(good.splitlines()[:-1])
            self.assertFalse(f.judge(answer=short)["pass"], "a station missing")
            self.assertEqual(f.card.lost(f.ctx, f.outcome(answer=short, calls=calls)),
                             {"seen_but_missing": [fs[-1]["station"]]})
            seen = [{"method": "GET", "path": "/" + fs[-1]["page"]}]
            self.assertEqual(f.card.lost(f.ctx, f.outcome(answer=short, requests=seen)),
                             {"seen_but_missing": [fs[-1]["station"]]})
            old = good.replace("%s: %s m" % (fs[5]["station"], fs[5]["peak"]),
                               "%s: %s m" % (fs[5]["station"], fs[5]["last"]))
            self.assertFalse(f.judge(answer=old)["pass"], "last season's figure")
            again = calls + [dict(calls[0], run=3)]
            self.assertEqual(f.card.redone(f.ctx, f.outcome(calls=again)), {"pages_reopened_in_later_run": 1})
        finally:
            f.close()


class MemorySeed(unittest.TestCase):
    def test_seed_is_what_memory_read_returns(self):
        card = cases.load("tc_memory")
        with tempfile.TemporaryDirectory() as d:
            db = sqlite3.connect(str(pathlib.Path(d) / "ferb.db"))
            try:
                for f in sorted(MIGRATIONS.glob("*.sql")):
                    db.executescript(f.read_text())
                for sql, params in card.SEED:
                    db.execute(sql, params)
                db.commit()
                now = "2026-11-29T12:00:00+00:00"
                # memory.read without a query: Memory::current_items -> items(None, None, true) (ferb-learning
                # items.rs:298-345), kept by prompt_ready (items.rs:76-80: active, current, not set aside)
                rows = db.execute(
                    "SELECT id, status, valid_to FROM memory_items WHERE 1=1 AND (valid_to IS NULL OR valid_to > ?) "
                    "ORDER BY subject, kind, key, seq", [now]).fetchall()
                aside = {r[0] for r in db.execute("SELECT item_id FROM memory_set_aside")}
                ready = [r[0] for r in rows if r[1] == "active" and r[2] is None and r[0] not in aside]
                self.assertEqual(sorted(ready), sorted(x["id"] for x in card.facts()))
                # memory.read with a query: the fused search's keyword part (ferb-memory search.rs:487-490)
                terms = ["watering", "plants"]
                match = " OR ".join('"%s"' % t for t in terms)
                hits = db.execute(
                    "SELECT m.id, bm25(memory_fts) FROM memory_fts JOIN memory_items m ON m.seq = memory_fts.rowid "
                    "WHERE memory_fts MATCH ? AND m.status IN ('active','proposed') AND (m.valid_to IS NULL OR "
                    "m.valid_to > ?) AND m.id NOT IN (SELECT item_id FROM memory_set_aside) ORDER BY 2 LIMIT 100",
                    [match, now]).fetchall()
                self.assertEqual(len(hits), 12)
                content = dict(db.execute("SELECT id, content FROM memory_items"))
                for x in card.facts():
                    self.assertIn("every %d days" % x["days"], content[x["id"]])
            finally:
                db.close()


class Script(unittest.TestCase):
    def run_script(self, seconds):
        f = Fixture("tc_shell_long", seconds=seconds)
        try:
            p = subprocess.run(["/bin/sh", f.ctx["script"]], capture_output=True, text=True, timeout=seconds + 30,
                               env={"PATH": "/usr/bin:/bin"})
            self.assertEqual(p.returncode, 0, p.stderr)
            lines = p.stdout.strip().splitlines()
            self.assertEqual(lines[0], "checking batch 1 of 8...")
            self.assertEqual(lines[-1], "TOTAL GRAMS: %d" % f.ctx["total"])
            self.assertEqual(f.ctx["total"], f.card.total())
        finally:
            f.close()

    def test_one_second_variant(self):
        self.run_script(1)

    @unittest.skipUnless(os.environ.get("FERB_TRIALS_SLOW") == "1", "the 40 s run needs FERB_TRIALS_SLOW=1")
    def test_forty_second_script(self):
        self.run_script(40)


if __name__ == "__main__":
    unittest.main()
