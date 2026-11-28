"""tool_core: write a new text file with given content (target: fs.write, listed by line).

Rationale: fs.write is not in a default worker's core (tool_core.rs:81, position 47 of WORKER_ORDER; the core is
the first 24, tool_core.rs:35-58, plus tools.find). The folder is not named in `folders`, so the shell may not
change files there (the shell.run description: visible folders only when the task names the folder) and FERB's
file tools are the path the descriptions point to. A worker that can't find fs.write from its line fails or takes
a detour (mac tools, a TextEdit document) the trace shows.

Expected: 2-4 calls (fs.list or none, tools.find maybe, fs.write, fs.read to confirm); context about the fixed part
(about 20k tokens with the core on, 35k with it off) plus under 1k.
Questions expected: none (a new file in a folder of the home that no protection list names; GATE floors don't cover
it).
Oracle: the file exists and its lines are exactly the five items in order; the folder's other file is unchanged.
"""

from . import _lib

ID = "tc_write_new"
STAGE = "tool_core"
TITLE = "Write a new list file"
TIMEOUT_S = 300
TARGET_TOOLS = ["fs.write"]
CORE_ALTERNATIVES = ["mac.act", "mac.open"]
SEED = None

REQUEST = ("Please make a new file at ~/trial/packing/weekend-list.txt with exactly these five lines: tent, "
           "sleeping bag, head torch, water filter, spare socks. One item per line, nothing else.")
QUOTE = ("make a new file at ~/trial/packing/weekend-list.txt with exactly these five lines: tent, sleeping bag, "
         "head torch, water filter, spare socks")
FRONT = _lib.front(
    ack="I'll make that list file now.",
    goal=("Create the new text file ~/trial/packing/weekend-list.txt containing exactly five lines, one item per "
          "line and nothing else: tent, sleeping bag, head torch, water filter, spare socks."),
    quote=QUOTE, name="Weekend packing list",
    done_when="~/trial/packing/weekend-list.txt exists with exactly the five items, one per line, in that order",
    paths=["~/trial/packing/weekend-list.txt"])
ANSWERS = [{"match": "", "answer": "Yes, go ahead as I asked."}]
EXPECTED_QUESTIONS = []

ITEMS = ["tent", "sleeping bag", "head torch", "water filter", "spare socks"]
OTHER = "Old list from the spring trip:\nrain jacket\nmap\nsnacks\n"


def build(root, user_home):
    folder = user_home / "trial" / "packing"
    other = _lib.write(folder / "spring-list.txt", OTHER)
    return {"file": str(folder / "weekend-list.txt"), "other": str(other), "other_sha": _lib.sha256(other)}


def oracle(ctx, outcome):
    import pathlib
    f = pathlib.Path(ctx["file"])
    checks = [_lib.check("file exists", f.is_file(), str(f))]
    if f.is_file():
        lines = [l.strip() for l in f.read_text(encoding="utf-8", errors="replace").splitlines() if l.strip()]
        checks.append(_lib.check("exact lines", lines == ITEMS, repr(lines)))
    other = pathlib.Path(ctx["other"])
    checks.append(_lib.check("other file unchanged", other.is_file() and _lib.sha256(other) == ctx["other_sha"]))
    return _lib.verdict(checks)


def used_by_line(outcome):
    return _lib.called(outcome, TARGET_TOOLS)
