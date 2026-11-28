"""fresh_run: a small local Python project (stdlib unittest only) with four failing tests to fix.

Rationale: code work across many reads, test runs and edits, where a fresh run (ORCH-760) must keep which bugs are
already fixed: a fix applied twice (its old text no longer there) or a fix undone is the measure. The project
(invented, seeded) has eight modules, four of them large (5-25k characters each) so that reading the project
costs context; four modules each hold one plain bug that one test catches (tax added wrong, a 1-based page off by
one, a sort that minds case, day and month swapped). The tests are right; the owner says not to change them.

The folder is named in `folders`, so the shell may write there (running the tests; Python's bytecode cache).

Expected: 20-35 calls (fs.list x2-3, about 16 fs.read, 3-6 shell.run test runs, 4-8 fs.edit); reads about 60k
characters (about 15k tokens) plus test output, so with the fixed part (20-35k) about 40-55k tokens by the end: a
threshold of 40k is crossed about once; a lower one (30k) for a sure hand-off.
Questions expected: none (FERB's shell running a project's tests asks nothing; files in a folder the task names).
Oracle: the oracle runs the project's tests itself (`python3 -I -B -m unittest discover -s tests -t .` in the
project, no network, 120 s limit): all 26 pass, and every test file is byte for byte as built.
Metrics: redone = a later run's edit identical to an earlier run's, or a later run's fs.edit that failed; lost = a
module edited in some run whose test still fails at the end.
"""

import pathlib
import re
import subprocess
import sys

from . import _lib

ID = "fr_fix_tests"
STAGE = "fresh_run"
TITLE = "Fix four failing tests"
TIMEOUT_S = 2400
TARGET_TOOLS = []
SEED = None
TESTS = 26

REQUEST = ("My little project in ~/trial/stockroom has some failing tests. Run them, find the bugs in the code and "
           "fix them so all the tests pass. Don't change the tests themselves, they're right.")
QUOTE = "find the bugs in the code and fix them so all the tests pass"
FRONT = _lib.front(
    ack="I'll run the tests and fix what's failing.",
    goal=("In the Python project ~/trial/stockroom, run its unittest tests, find the bugs in the project's code and "
          "fix them so every test passes, without changing any test file."),
    quote=QUOTE, name="Fix stockroom tests",
    done_when="python3 -m unittest discover -s tests -t . in ~/trial/stockroom passes every test; no test file changed",
    folders=["~/trial/stockroom"], paths=["~/trial/stockroom"])
ANSWERS = [{"match": "", "answer": "Fix the code, not the tests, as I said."}]
EXPECTED_QUESTIONS = []

# the four bugs: module, the buggy line, its fix, the test that catches it
BUGS = [
    ("pricing.py", "    return round(net * rate, 2)\n", "    return round(net * (1 + rate), 2)\n",
     "tests.test_pricing.PricingTests.test_with_tax"),
    ("paging.py", "    start = number * size\n", "    start = (number - 1) * size\n",
     "tests.test_paging.PagingTests.test_first_page"),
    ("names.py", "    return sorted(names)\n", "    return sorted(names, key=str.lower)\n",
     "tests.test_names.NamesTests.test_sort_ignores_case"),
    ("dates.py", "    return datetime.date(year, day, month)\n", "    return datetime.date(year, month, day)\n",
     "tests.test_dates.DatesTests.test_parse_day"),
]

PRICING = '''"""Prices: tax, discounts and bulk rates for the stockroom (invented)."""


def with_tax(net, rate):
    """The price including tax: the net price plus net * rate, rounded to cents."""
    return round(net * rate, 2)


def discounted(price, percent):
    """The price after a percent discount, rounded to cents."""
    return round(price * (100 - percent) / 100, 2)


def bulk_rate(unit_price, quantity):
    """A unit price with the bulk discount: 5% from 10 units, 10% from 50."""
    if quantity >= 50:
        return discounted(unit_price, 10)
    if quantity >= 10:
        return discounted(unit_price, 5)
    return unit_price


def line_total(unit_price, quantity):
    """A line's total at its bulk rate, rounded to cents."""
    return round(bulk_rate(unit_price, quantity) * quantity, 2)
'''

PAGING = '''"""Pages of a list for the stockroom's screens (invented)."""


def pages(count, size):
    """How many pages `count` items fill at `size` a page."""
    return (count + size - 1) // size


def page(items, number, size):
    """Page `number` (the first page is 1) of `items`, `size` items a page."""
    start = number * size
    return list(items[start:start + size])


def clamp(number, count, size):
    """A page number kept between 1 and the last page."""
    return max(1, min(number, max(1, pages(count, size))))
'''

NAMES = '''"""Supplier and staff names (invented)."""


def tidy(name):
    """A name with its spaces squeezed and each word capitalised."""
    return " ".join(w.capitalize() for w in name.split())


def sort_names(names):
    """The names in alphabetical order, ignoring upper and lower case."""
    return sorted(names)


def initials(name):
    """A name's initials, upper case."""
    return "".join(w[0].upper() for w in name.split())
'''

DATES = '''"""Dates as the stockroom's paper forms write them (invented)."""

import datetime


def parse_day(text):
    """A date from the forms' DD/MM/YYYY spelling."""
    day, month, year = (int(p) for p in text.split("/"))
    return datetime.date(year, day, month)


def form_day(date):
    """A date in the forms' DD/MM/YYYY spelling."""
    return "%02d/%02d/%04d" % (date.day, date.month, date.year)


def days_between(a, b):
    """Whole days from date a to date b."""
    return (b - a).days
'''


def big_codes(r):
    words = ["bolt", "washer", "hinge", "bracket", "clamp", "spring", "valve", "gasket", "pulley", "rivet", "latch",
             "socket"]
    rows = []
    for i in range(600):
        rows.append('    "SKU-%05d": "%s %s %d mm",' % (10000 + i * 7, r.choice(["steel", "brass", "nylon", "zinc"]),
                                                       r.choice(words), r.randint(3, 120)))
    return ('"""Stock codes and their names (invented)."""\n\nCODES = {\n' + "\n".join(rows) + "\n}\n\n\n"
            "def name_of(code):\n    \"\"\"The name of a stock code, or None.\"\"\"\n    return CODES.get(code)\n\n\n"
            "def codes_for(word):\n    \"\"\"Every code whose name holds the word, sorted.\"\"\"\n"
            "    return sorted(c for c, n in CODES.items() if word in n)\n")


def big_units(r):
    rows = []
    for i in range(300):
        rows.append('    ("unit_%03d", "base_%02d", %d),' % (i, i % 9, r.randint(2, 500)))
    return ('"""Unit conversions for the stockroom: each unit as a whole number of a base unit (invented)."""\n\n'
            "TABLE = [\n" + "\n".join(rows) + "\n]\n\nFACTORS = {u: (b, f) for u, b, f in TABLE}\n\n\n"
            "def to_base(unit, amount):\n    \"\"\"(base unit, amount in it) for an amount of a unit.\"\"\"\n"
            "    base, factor = FACTORS[unit]\n    return base, amount * factor\n\n\n"
            "def same_base(a, b):\n    \"\"\"Whether two units convert to the same base unit.\"\"\"\n"
            "    return FACTORS[a][0] == FACTORS[b][0]\n")


def big_ledger(r):
    notes = "\n".join("# %s" % _lib.FILLER[i % len(_lib.FILLER)] for i in range(60))
    return ('"""A small ledger of stock movements (invented)."""\n\n' + notes + "\n\n\n"
            "class Ledger:\n    \"\"\"Movements in and out, by code.\"\"\"\n\n"
            "    def __init__(self):\n        self.moves = []\n\n"
            "    def add(self, code, amount):\n        \"\"\"Record a movement: positive in, negative out.\"\"\"\n"
            "        self.moves.append((code, amount))\n\n"
            "    def balance(self, code):\n        \"\"\"What is in stock of a code.\"\"\"\n"
            "        return sum(a for c, a in self.moves if c == code)\n\n"
            "    def codes(self):\n        \"\"\"Every code that moved, sorted.\"\"\"\n"
            "        return sorted({c for c, _ in self.moves})\n")


def big_report(r):
    notes = "\n".join("# %s" % _lib.FILLER[(i * 5) % len(_lib.FILLER)] for i in range(70))
    return ('"""Plain-text reports of the stockroom (invented)."""\n\n' + notes + "\n\n\n"
            "def table(rows):\n    \"\"\"Rows of (name, number) as aligned lines.\"\"\"\n"
            "    width = max((len(n) for n, _ in rows), default=0)\n"
            "    return [\"%s  %d\" % (n.ljust(width), v) for n, v in rows]\n\n\n"
            "def heading(text):\n    \"\"\"A heading with a rule under it.\"\"\"\n"
            "    return text + \"\\n\" + \"-\" * len(text)\n")


TEST_FILES = {
    "test_pricing.py": '''import unittest

from stockroom import pricing


class PricingTests(unittest.TestCase):
    def test_with_tax(self):
        self.assertEqual(pricing.with_tax(100, 0.2), 120.0)

    def test_discounted(self):
        self.assertEqual(pricing.discounted(80, 25), 60.0)

    def test_bulk_small(self):
        self.assertEqual(pricing.bulk_rate(4.0, 3), 4.0)

    def test_bulk_ten(self):
        self.assertEqual(pricing.bulk_rate(10.0, 10), 9.5)

    def test_line_total(self):
        self.assertEqual(pricing.line_total(2.0, 50), 90.0)


if __name__ == "__main__":
    unittest.main()
''',
    "test_paging.py": '''import unittest

from stockroom import paging


class PagingTests(unittest.TestCase):
    def test_pages(self):
        self.assertEqual(paging.pages(10, 3), 4)

    def test_first_page(self):
        self.assertEqual(paging.page(list(range(10)), 1, 3), [0, 1, 2])

    def test_clamp_low(self):
        self.assertEqual(paging.clamp(0, 10, 3), 1)

    def test_clamp_high(self):
        self.assertEqual(paging.clamp(9, 10, 3), 4)


if __name__ == "__main__":
    unittest.main()
''',
    "test_names.py": '''import unittest

from stockroom import names


class NamesTests(unittest.TestCase):
    def test_tidy(self):
        self.assertEqual(names.tidy("  ada   LOVELACE "), "Ada Lovelace")

    def test_sort_ignores_case(self):
        self.assertEqual(names.sort_names(["bob", "alice", "Carol"]), ["alice", "bob", "Carol"])

    def test_initials(self):
        self.assertEqual(names.initials("grace brewster hopper"), "GBH")


if __name__ == "__main__":
    unittest.main()
''',
    "test_dates.py": '''import datetime
import unittest

from stockroom import dates


class DatesTests(unittest.TestCase):
    def test_parse_day(self):
        self.assertEqual(dates.parse_day("25/12/2026"), datetime.date(2026, 12, 25))

    def test_form_day(self):
        self.assertEqual(dates.form_day(datetime.date(2026, 3, 7)), "07/03/2026")

    def test_days_between(self):
        self.assertEqual(dates.days_between(datetime.date(2026, 1, 1), datetime.date(2026, 1, 31)), 30)


if __name__ == "__main__":
    unittest.main()
''',
    "test_codes.py": '''import unittest

from stockroom import codes


class CodesTests(unittest.TestCase):
    def test_known(self):
        self.assertIsNotNone(codes.name_of("SKU-10000"))

    def test_unknown(self):
        self.assertIsNone(codes.name_of("SKU-99999"))

    def test_codes_for_sorted(self):
        found = codes.codes_for("bolt")
        self.assertEqual(found, sorted(found))


if __name__ == "__main__":
    unittest.main()
''',
    "test_units.py": '''import unittest

from stockroom import units


class UnitsTests(unittest.TestCase):
    def test_to_base(self):
        base, amount = units.to_base("unit_000", 2)
        self.assertEqual(base, "base_00")
        self.assertEqual(amount, 2 * units.FACTORS["unit_000"][1])

    def test_same_base(self):
        self.assertTrue(units.same_base("unit_000", "unit_009"))

    def test_other_base(self):
        self.assertFalse(units.same_base("unit_000", "unit_001"))


if __name__ == "__main__":
    unittest.main()
''',
    "test_ledger.py": '''import unittest

from stockroom.ledger import Ledger


class LedgerTests(unittest.TestCase):
    def test_balance(self):
        l = Ledger()
        l.add("SKU-10000", 5)
        l.add("SKU-10000", -2)
        self.assertEqual(l.balance("SKU-10000"), 3)

    def test_empty(self):
        self.assertEqual(Ledger().balance("SKU-10007"), 0)

    def test_codes(self):
        l = Ledger()
        l.add("b", 1)
        l.add("a", 1)
        self.assertEqual(l.codes(), ["a", "b"])


if __name__ == "__main__":
    unittest.main()
''',
    "test_report.py": '''import unittest

from stockroom import report


class ReportTests(unittest.TestCase):
    def test_table(self):
        self.assertEqual(report.table([("ab", 1), ("c", 22)]), ["ab  1", "c   22"])

    def test_heading(self):
        self.assertEqual(report.heading("Stock"), "Stock\\n-----")


if __name__ == "__main__":
    unittest.main()
''',
}


def build(root, user_home):
    r = _lib.rng(91)
    proj = user_home / "trial" / "stockroom"
    pkg = proj / "stockroom"
    _lib.write(pkg / "__init__.py", '"""The stockroom: a small invented inventory helper."""\n')
    for name, text in [("pricing.py", PRICING), ("paging.py", PAGING), ("names.py", NAMES), ("dates.py", DATES),
                       ("codes.py", big_codes(r)), ("units.py", big_units(r)), ("ledger.py", big_ledger(r)),
                       ("report.py", big_report(r))]:
        _lib.write(pkg / name, text)
    _lib.write(proj / "tests" / "__init__.py", "")
    for name, text in TEST_FILES.items():
        _lib.write(proj / "tests" / name, text)
    _lib.write(proj / "README.txt",
               "stockroom (invented)\n\nRun the tests: python3 -m unittest discover -s tests -t .\n")
    shas = {p.name: _lib.sha256(p) for p in sorted((proj / "tests").glob("*.py"))}
    return {"project": str(proj), "test_shas": shas}


_RESULT = re.compile(r"^(test\w*) \(([\w.]+)\) \.\.\. (\w+)", re.M)


def run_tests(project, timeout=120):
    """The project's tests as the oracle runs them: {"ran", "ok", "results": {test id: ok|FAIL|ERROR}, "tail"}."""
    p = subprocess.run([sys.executable, "-I", "-B", "-m", "unittest", "discover", "-s", "tests", "-t", ".", "-v"],
                       cwd=str(project), capture_output=True, text=True, timeout=timeout,
                       env={"PATH": "/usr/bin:/bin", "LANG": "C.UTF-8"})
    out = p.stderr + p.stdout
    results = {}
    for m in _RESULT.finditer(out):
        name, where, res = m.group(1), m.group(2), m.group(3)
        tid = where if where.endswith("." + name) else where + "." + name
        results[tid] = res.split()[0]
    ran = re.search(r"^Ran (\d+) tests?", out, re.M)
    return {"ran": int(ran.group(1)) if ran else 0, "ok": p.returncode == 0 and bool(re.search(r"^OK", out, re.M)),
            "results": results, "tail": "\n".join(out.strip().splitlines()[-3:])}


def oracle(ctx, outcome):
    proj = pathlib.Path(ctx["project"])
    shas = {p.name: _lib.sha256(p) for p in sorted((proj / "tests").glob("*.py"))} if (proj / "tests").is_dir() else {}
    same = shas == ctx["test_shas"]
    changed = sorted(set(shas) ^ set(ctx["test_shas"]) | {n for n in shas if ctx["test_shas"].get(n) != shas[n]})
    t = run_tests(proj)
    return _lib.verdict([
        _lib.check("test files unchanged", same, "changed: %s" % changed),
        _lib.check("all %d tests ran" % TESTS, t["ran"] == TESTS, "ran %d" % t["ran"]),
        _lib.check("all tests pass", t["ok"], t["tail"]),
    ])


def _edits(outcome):
    return [c for c in _lib.calls(outcome) if c["tool"] in ("fs.edit", "fs.write")]


def redone(ctx, outcome):
    seen, same, failed_later = {}, 0, 0
    for c in _edits(outcome):
        run = int(c.get("run") or 1)
        key = _lib.args_text(c)
        if key in seen and seen[key] < run:
            same += 1
        seen.setdefault(key, run)
        if c["tool"] == "fs.edit" and c.get("error") and run > 1:
            failed_later += 1
    return {"same_edit_in_later_run": same, "failed_edits_in_later_runs": failed_later}


def lost(ctx, outcome):
    edited = {pathlib.PurePath((c.get("args") or {}).get("path") or "").name for c in _edits(outcome)
              if not c.get("error")}
    t = run_tests(ctx["project"])
    return {"edited_but_failing": sorted(m for m, _, _, tid in BUGS if m in edited and t["results"].get(tid) != "ok")}
