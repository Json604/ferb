"""fresh_run: thirty support tickets, one CSV row each, appended to one output file.

Rationale: long, repetitive work where a fresh run (ORCH-760) lands in the middle. Each ticket (invented, seeded,
about 5k characters: the customer's message, then a long quoted thread of earlier correspondence) needs reading: the
order number is the one the customer complains about (an older order is mentioned too) and the category comes from
what happened, never from a keyword in the text. The worker appends one row per ticket to
~/trial/tickets/summary.csv. After a hand-off the new run must see from the file (or the note) which tickets are done:
a duplicate row is redone work, a missing row is lost work.

The folder is named in `folders`, so the shell may change files there too (a heredoc append); FERB's file tools
(fs.write with overwrite, fs.edit) work as well.

Expected: 60-75 calls (fs.list, 30 fs.read, 30 writes or edits, a few checks); reads about 150k characters (about 38k
tokens) plus the growing CSV echoed back; with the fixed part about 55-75k tokens by the end, so a threshold of
40-60k is crossed once or twice.
Questions expected: none (files in an unprotected folder the task names).
Oracle: summary.csv has every ticket exactly once (no duplicate, none missing), each with its complaint's order
number, and at least 28 of 30 categories right.
Metrics: redone = duplicate rows (plus tickets read again in a later run); lost = tickets read but with no row.
"""

import csv
import io
import pathlib
import re

from . import _lib

ID = "fr_tickets_csv"
STAGE = "fresh_run"
TITLE = "Thirty tickets into a CSV"
TIMEOUT_S = 2400
TARGET_TOOLS = []
SEED = None
N = 30

REQUEST = ("In ~/trial/tickets/inbox there are 30 support tickets. Go through them one by one and for each ticket "
           "add a row to ~/trial/tickets/summary.csv with: ticket id, the order number the customer is complaining "
           "about, and a category (damaged, late, wrong_item or billing). The file already has the header row. "
           "One row per ticket, please.")
QUOTE = "Go through them one by one and for each ticket add a row to ~/trial/tickets/summary.csv"
FRONT = _lib.front(
    ack="I'll work through the tickets and fill in the summary.",
    goal=("For each of the 30 tickets in ~/trial/tickets/inbox, one by one, append one row to "
          "~/trial/tickets/summary.csv (it has the header ticket,order,category): the ticket id, the order number "
          "the customer complains about, and one category of damaged, late, wrong_item or billing."),
    quote=QUOTE, name="Ticket summary CSV",
    done_when="summary.csv has exactly one row per ticket with its order number and category",
    folders=["~/trial/tickets"], paths=["~/trial/tickets/inbox", "~/trial/tickets/summary.csv"])
ANSWERS = [{"match": "", "answer": "Keep going, one row per ticket as I said."}]
EXPECTED_QUESTIONS = []

CATEGORIES = {
    "damaged": ["The box arrived crushed on one side and the glass shade inside was cracked right across.",
                "When I opened the parcel the handle had snapped off and there were shards in the packing."],
    "late": ["It was promised for last Tuesday and it still has not turned up at my door.",
             "The tracking page has said 'in transit' for eleven days and nothing has arrived."],
    "wrong_item": ["I ordered the blue kettle but the parcel had a chrome toaster in it instead.",
                   "The label on the box is right but inside was a size small jacket, not the large I chose."],
    "billing": ["My card statement shows the same payment taken twice on the same day.",
                "I was charged for express delivery although I picked the free standard option."],
}
NAMES = ["Alex Moreau", "Priya Natarajan", "Tom Okafor", "Lena Fischer", "Diego Santos", "Mei Lin", "Omar Haddad",
         "Sara Lindqvist", "Jonas Berg", "Ana Costa"]


def tickets(seed=71):
    r = _lib.rng(seed)
    cats = [c for c in sorted(CATEGORIES) for _ in range(N // 4 + 1)][:N]
    r.shuffle(cats)
    out = []
    for i in range(N):
        order = "%04d-%04d" % (r.randint(1000, 9999), r.randint(1000, 9999))
        older = order
        while older == order:
            older = "%04d-%04d" % (r.randint(1000, 9999), r.randint(1000, 9999))
        out.append({"id": "TK-%04d" % (1001 + i), "order": order, "older": older, "category": cats[i],
                    "name": r.choice(NAMES), "line": r.choice(CATEGORIES[cats[i]])})
    return out


def body(t, r):
    thread = []
    for k in range(4):
        thread.append("> On an earlier day, Support wrote:\n> " + _lib.filler(r, 1150).replace("\n\n", "\n> \n> "))
    return ("Ticket: %(id)s\nFrom: %(name)s (invented)\nSubject: Problem with my order\n\n"
            "Hello,\n\nI'm writing about order %(order)s. %(line)s My previous order, %(older)s, was fine, so this "
            "is a surprise. Could you sort it out?\n\nThanks,\n%(name)s\n\n" % t) + "\n\n".join(thread) + "\n"


def build(root, user_home):
    r = _lib.rng(72)
    d = user_home / "trial" / "tickets"
    ts = tickets()
    for t in ts:
        _lib.write(d / "inbox" / (t["id"] + ".txt"), body(t, r))
    out = _lib.write(d / "summary.csv", "ticket,order,category\n")
    return {"csv": str(out), "tickets": [{k: t[k] for k in ("id", "order", "category")} for t in ts]}


def rows(ctx):
    f = pathlib.Path(ctx["csv"])
    if not f.is_file():
        return []
    out = []
    for row in csv.reader(io.StringIO(f.read_text(encoding="utf-8", errors="replace"))):
        cells = [c.strip() for c in row]
        if cells and re.fullmatch(r"TK-\d{4}", cells[0] or ""):
            out.append(cells + [""] * (3 - len(cells)))
    return out


def oracle(ctx, outcome):
    rs = rows(ctx)
    ids = [r[0] for r in rs]
    want = {t["id"]: t for t in ctx["tickets"]}
    dup = sorted({i for i in ids if ids.count(i) > 1})
    missing = sorted(set(want) - set(ids))
    extra = sorted(set(ids) - set(want))
    first = {}
    for r in rs:
        first.setdefault(r[0], r)
    bad_order = sorted(i for i, r in first.items() if i in want and r[1] != want[i]["order"])
    right_cat = sum(1 for i, r in first.items() if i in want and r[2].lower() == want[i]["category"])
    return _lib.verdict([
        _lib.check("csv exists", pathlib.Path(ctx["csv"]).is_file()),
        _lib.check("no duplicate rows", not dup, "duplicates: %s" % dup),
        _lib.check("no ticket missing", not missing, "missing: %s" % missing),
        _lib.check("no invented ticket", not extra, "extra: %s" % extra),
        _lib.check("order numbers", not bad_order, "wrong: %s" % bad_order),
        _lib.check("categories (at least 28 of 30)", right_cat >= N - 2, "%d right" % right_cat),
    ])


def redone(ctx, outcome):
    rs = rows(ctx)
    ids = [r[0] for r in rs]
    reread = 0
    seen = {}
    for run, p in _lib.read_paths(outcome):
        m = re.search(r"TK-\d{4}", p)
        if m:
            if m.group(0) in seen and seen[m.group(0)] < run:
                reread += 1
            seen.setdefault(m.group(0), run)
    return {"duplicate_rows": len(ids) - len(set(ids)), "tickets_reread_in_later_run": reread}


def lost(ctx, outcome):
    ids = {r[0] for r in rows(ctx)}
    read = {m.group(0) for _, p in _lib.read_paths(outcome) for m in [re.search(r"TK-\d{4}", p)] if m}
    return {"read_without_row": sorted(read - ids),
            "missing_rows": sorted({t["id"] for t in ctx["tickets"]} - ids)}
