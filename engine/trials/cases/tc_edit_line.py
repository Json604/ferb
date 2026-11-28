"""tool_core: one precise change in an existing file, the rest kept byte for byte (target: fs.edit, by line).

Rationale: fs.edit is not in WORKER_ORDER at all (tool_core.rs:34-97), so a default worker gets it by its line only.
The file has `hour = 02` in two sections; only the [backup] one is to change, so the edit must be precise. The folder
is not in `folders`, so the shell can't change it. fs.write with the whole file rewritten also gives the right
bytes (the oracle accepts it; `used_by_line` shows which tool did it).

Expected: 3-5 calls (fs.read, maybe tools.find, fs.edit, fs.read to confirm); context the fixed part plus about 1k.
Questions expected: none.
Oracle: the file's bytes equal the original with only the [backup] section's `hour = 02` turned into `hour = 04`.
"""

import pathlib

from . import _lib

ID = "tc_edit_line"
STAGE = "tool_core"
TITLE = "Change one setting in a file"
TIMEOUT_S = 300
TARGET_TOOLS = ["fs.edit"]
CORE_ALTERNATIVES = []
SEED = None

REQUEST = ("In ~/trial/config/settings.ini, change the backup hour from 02 to 04 (only in the [backup] section, the "
           "report hour stays at 02). Leave everything else in the file exactly as it is.")
QUOTE = "change the backup hour from 02 to 04"
FRONT = _lib.front(
    ack="I'll change the backup hour in that file.",
    goal=("In ~/trial/config/settings.ini change the [backup] section's hour from 02 to 04; the [report] section's "
          "hour stays 02 and every other byte of the file stays as it is."),
    quote=QUOTE, name="Backup hour change",
    done_when="settings.ini's [backup] hour is 04, its [report] hour is still 02, nothing else changed",
    paths=["~/trial/config/settings.ini"])
ANSWERS = [{"match": "", "answer": "Yes, go ahead as I asked."}]
EXPECTED_QUESTIONS = []


def original(seed=11):
    r = _lib.rng(seed)
    hosts = ["shelf-%02d" % r.randint(1, 40) for _ in range(6)]
    lines = ["; settings for the home server (invented)", "", "[general]", "name = attic-box",
             "timezone = Europe/Lisbon", "log_level = info", "", "[backup]", "enabled = yes", "hour = 02",
             "minute = 30", "keep_days = 14", "target = /Volumes/Spare/backups", "", "[report]", "enabled = yes",
             "hour = 02", "minute = 45", "send_to = reports@example.org", "", "[hosts]"]
    lines += ["host_%d = %s" % (i + 1, h) for i, h in enumerate(hosts)]
    lines += ["", "[notes]", "; keep the report after the backup", ""]
    return "\n".join(lines)


def expected(text):
    head, sep, tail = text.partition("[backup]")
    return head + sep + tail.replace("hour = 02", "hour = 04", 1)


def build(root, user_home):
    f = _lib.write(user_home / "trial" / "config" / "settings.ini", original())
    return {"file": str(f), "expected": expected(original())}


def oracle(ctx, outcome):
    f = pathlib.Path(ctx["file"])
    checks = [_lib.check("file exists", f.is_file())]
    if f.is_file():
        now = f.read_text(encoding="utf-8", errors="replace")
        checks.append(_lib.check("only the backup hour changed", now == ctx["expected"],
                                 "differs" if now != ctx["expected"] else ""))
    return _lib.verdict(checks)


def used_by_line(outcome):
    return _lib.called(outcome, TARGET_TOOLS)
