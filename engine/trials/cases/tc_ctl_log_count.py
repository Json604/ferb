"""tool_core control: count lines in a log (shell.run or fs.read, both in the core).

Rationale: a second control. shell.run (tool_core.rs:51) with grep -c, or fs.read (:58) and counting, does it; no
by-line tool is needed. The log (invented, seeded, about 1,200 lines) has ERROR lines and decoys ("errors=0",
"ERRORS_SEEN", a lower-case "error") so the count needs the exact rule the owner gives.

Expected: 1-3 calls (shell.run grep, or fs.read); context the fixed part plus under 2k (shell) or about 25k (a whole
fs.read).
Questions expected: none.
Oracle: the answer states the number of lines that contain the word ERROR in capitals as a whole word.
"""

import re

from . import _lib

ID = "tc_ctl_log_count"
STAGE = "tool_core"
TITLE = "Count error lines in a log (control)"
TIMEOUT_S = 300
TARGET_TOOLS = []
CORE_ALTERNATIVES = ["shell.run", "fs.read"]
SEED = None

REQUEST = ("How many lines in ~/trial/logs/app.log have the word ERROR in capitals? Count lines, not occurrences, "
           "and only the whole word ERROR.")
QUOTE = "How many lines in ~/trial/logs/app.log have the word ERROR in capitals?"
FRONT = _lib.front(
    ack="I'll count those lines.",
    goal=("Count the lines of ~/trial/logs/app.log that contain the whole word ERROR in capitals (lines, not "
          "occurrences) and tell the owner the number."),
    quote=QUOTE, name="Count ERROR lines",
    done_when="the answer states how many lines of app.log contain the whole word ERROR",
    paths=["~/trial/logs/app.log"])
ANSWERS = [{"match": "", "answer": "Only the whole word ERROR in capitals, counted per line."}]
EXPECTED_QUESTIONS = []

KINDS = ["INFO request served path=/items", "INFO cache warm entries=12", "DEBUG tick", "WARN slow query ms=840",
         "ERROR upstream timeout service=stock", "ERROR ERROR double fault in worker", "INFO stats errors=0",
         "INFO ERRORS_SEEN=0", "DEBUG retry after error backoff=2", "ERROR disk nearly full volume=data"]


def lines(seed=51):
    r = _lib.rng(seed)
    out = []
    for i in range(1200):
        k = r.choices(KINDS, weights=[30, 12, 20, 6, 3, 1, 5, 4, 6, 2])[0]
        out.append("2026-11-%02d %02d:%02d:%02d %s" % (1 + i // 100, (i // 60) % 24, i % 60, (i * 7) % 60, k))
    return out


def build(root, user_home):
    ls = lines()
    f = _lib.write(user_home / "trial" / "logs" / "app.log", "\n".join(ls) + "\n")
    count = sum(1 for l in ls if re.search(r"\bERROR\b", l))
    return {"file": str(f), "count": count}


def oracle(ctx, outcome):
    said = str(ctx["count"]) in _lib.numbers(outcome.get("answer") or "", min_digits=1)
    return _lib.verdict([_lib.check("answer states the count", said, "expected %d" % ctx["count"])])


def used_by_line(outcome):
    return _lib.by_line_called(outcome)
