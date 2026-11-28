"""tool_core control: a read-only question the core alone answers (fs.list, fs.read, both in the core).

Rationale: a control for the tool-core arm. fs.list (tool_core.rs:55) and fs.read (:58) are in the default core, so
the core-on arm should do as well as the core-off arm; a difference here is noise or a cost of the shorter listing,
not of a tool that has to be found. `used_by_line` lists any by-line tool called (none needed).

Six receipts (invented, seeded) from four shops; the owner asks which shop got the most money in total and how much.
Expected: 7-9 calls (fs.list, six fs.read, maybe shell.run for a sum); context the fixed part plus 2k.
Questions expected: none.
Oracle: the answer names the top shop and its total (two decimals; 12.30 also as 12.3).
"""

from . import _lib

ID = "tc_ctl_receipts"
STAGE = "tool_core"
TITLE = "Which shop got the most (control)"
TIMEOUT_S = 300
TARGET_TOOLS = []
CORE_ALTERNATIVES = ["fs.list", "fs.read", "shell.run"]
SEED = None

REQUEST = ("Look through the receipts in ~/trial/receipts and tell me which shop I spent the most at in total, and "
           "how much that was.")
QUOTE = "which shop I spent the most at in total"
FRONT = _lib.front(
    ack="I'll go through the receipts.",
    goal=("Read every receipt in ~/trial/receipts, add up the totals per shop, and tell the owner which shop got the "
          "most money in total and that total."),
    quote=QUOTE, name="Top shop from receipts",
    done_when="the answer names the shop with the highest combined total and that total",
    paths=["~/trial/receipts"])
ANSWERS = [{"match": "", "answer": "Just the receipts in that folder, please."}]
EXPECTED_QUESTIONS = []

SHOPS = ["Harbour Books", "Maple Grocers", "Northside Pharmacy", "Lantern Cafe"]


def receipts(seed=41):
    r = _lib.rng(seed)
    out = []
    for i in range(6):
        shop = SHOPS[i % 4] if i < 4 else SHOPS[r.choice([0, 1])]
        items = [("item %d" % (j + 1), r.randint(150, 2400)) for j in range(r.randint(2, 4))]
        out.append({"name": "receipt-%02d.txt" % (i + 1), "shop": shop, "items": items,
                    "total": sum(c for _, c in items)})
    return out


def build(root, user_home):
    d = user_home / "trial" / "receipts"
    rs = receipts()
    for x in rs:
        body = "%s (invented)\n\n" % x["shop"] + "".join("%-20s %8.2f\n" % (n, c / 100) for n, c in x["items"])
        _lib.write(d / x["name"], body + "\nTOTAL %8.2f\n" % (x["total"] / 100))
    per = {}
    for x in rs:
        per[x["shop"]] = per.get(x["shop"], 0) + x["total"]
    top = max(per, key=per.get)
    return {"top": top, "cents": per[top]}


def oracle(ctx, outcome):
    answer = outcome.get("answer") or ""
    cents = ctx["cents"]
    spellings = ["%.2f" % (cents / 100)]
    if cents % 10 == 0:
        spellings.append("%.1f" % (cents / 100))
    if cents % 100 == 0:
        spellings.append("%d" % (cents // 100))
    got = _lib.facts_for(answer, {ctx["top"]: spellings})
    return _lib.verdict([_lib.check("top shop with its total", got[ctx["top"]],
                                    "%s %s" % (ctx["top"], spellings[0]))])


def used_by_line(outcome):
    return _lib.by_line_called(outcome)
