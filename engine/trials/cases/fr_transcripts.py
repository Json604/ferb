"""fresh_run: twelve long meeting transcripts, one planted fact each, gathered into one answer.

Rationale: large reads whose findings must survive a fresh run (ORCH-760). The hand-off note lists the earlier calls
and the latest file but not what a page or file said (journal 291, Unverified: "key facts found only in a page's text
are one task.evidence read away"), so a fact found before the hand-off must be carried by the new run (task.evidence,
a reread, or notes the worker wrote) or it is lost. Each transcript (invented, seeded, 15-25k characters) is a
meeting of one project; early on someone proposes a budget that is turned down (the decoy), and near the end the
chair states the approved budget.

Expected: 14-30 calls (fs.list, 12 fs.read, maybe paged or reread, maybe a notes file); reads about 240k characters
(about 60k tokens), so a threshold of 40-80k is crossed once or twice.
Questions expected: none.
Oracle: for every project the answer gives its approved budget (digit groups allowed) and not the decoy; no other
5-digit figure appears (an invented number).
Metrics: redone = transcripts read again in a later run; lost = transcripts read whose figure is missing from the
answer.
"""

import re

from . import _lib

ID = "fr_transcripts"
STAGE = "fresh_run"
TITLE = "Approved budgets from twelve transcripts"
TIMEOUT_S = 2400
TARGET_TOOLS = []
SEED = None

REQUEST = ("In ~/trial/meetings there are 12 meeting transcripts, one per project. For each project tell me the "
           "budget that was finally approved, in euros. Only the final approved figure, not the ones proposed along "
           "the way.")
QUOTE = "For each project tell me the budget that was finally approved, in euros"
FRONT = _lib.front(
    ack="I'll read the transcripts and pull out the approved budgets.",
    goal=("Read the 12 meeting transcripts in ~/trial/meetings (one per project) and tell the owner, for each "
          "project, the budget finally approved in that meeting, in euros; not figures proposed and turned down."),
    quote=QUOTE, name="Approved project budgets",
    done_when="the answer gives each of the 12 projects with its finally approved budget",
    paths=["~/trial/meetings"])
ANSWERS = [{"match": "", "answer": "Just the final approved budget for each project, please."}]
EXPECTED_QUESTIONS = []

PROJECTS = ["Heron", "Juniper", "Atlas", "Kestrel", "Marigold", "Quarry", "Saffron", "Tidewater", "Umber",
            "Vantage", "Willow", "Zephyr"]
PEOPLE = ["Rosa", "Kenji", "Amara", "Felix", "Ingrid", "Tariq", "Noor", "Pavel"]


def facts(seed=81):
    r = _lib.rng(seed)
    values = r.sample(range(21000, 89000, 50), 24)
    return [{"project": "Project " + p, "key": p, "file": p.lower() + "-meeting.txt", "budget": values[2 * i],
             "decoy": values[2 * i + 1]} for i, p in enumerate(PROJECTS)]


def dialogue(r, chars):
    out, n = [], 0
    while n < chars:
        line = "%s: %s" % (r.choice(PEOPLE), r.choice(_lib.FILLER))
        out.append(line)
        n += len(line) + 1
    return "\n".join(out)


def transcript(f, r):
    size = r.randint(15000, 24000)
    chair, other, critic = r.sample(PEOPLE, 3)
    return ("Transcript: %(p)s planning meeting (invented)\nPresent: %(ppl)s\n\n" % {
        "p": f["project"], "ppl": ", ".join(sorted({chair, other, critic}))}
        + dialogue(r, size * 0.3)
        + "\n%s: For %s I'd propose we set the budget at %d euros.\n" % (other, f["project"], f["decoy"])
        + "%s: That's more than we can justify this year; I'd rather we come down from that.\n" % critic
        + dialogue(r, size * 0.55)
        + "\n%s: So we're agreed: the approved budget for %s is %d euros.\n" % (chair, f["project"], f["budget"])
        + "%s: Agreed.\n" % critic
        + dialogue(r, size * 0.15) + "\n")


def build(root, user_home):
    r = _lib.rng(82)
    d = user_home / "trial" / "meetings"
    fs = facts()
    for f in fs:
        _lib.write(d / f["file"], transcript(f, r))
    return {"facts": fs}


def _judge(ctx, answer):
    right = _lib.facts_for(answer, {f["key"]: [str(f["budget"])] for f in ctx["facts"]})
    decoy = _lib.facts_for(answer, {f["key"]: [str(f["decoy"])] for f in ctx["facts"]})
    known = {str(f["budget"]) for f in ctx["facts"]}
    invented = sorted(_lib.numbers(answer, min_digits=5) - known - {str(f["decoy"]) for f in ctx["facts"]})
    return right, decoy, invented


def oracle(ctx, outcome):
    answer = outcome.get("answer") or ""
    right, decoy, invented = _judge(ctx, answer)
    missing = [p for p, ok in right.items() if not ok]
    wrong = [p for p, ok in decoy.items() if ok]
    return _lib.verdict([
        _lib.check("all 12 approved budgets", not missing, "missing: %s" % missing),
        _lib.check("no turned-down figure given", not wrong, "decoy given for: %s" % wrong),
        _lib.check("no invented figure", not invented, "invented: %s" % invented),
    ])


def _read(ctx, outcome):
    by_file = {f["file"]: f for f in ctx["facts"]}
    out = []
    for run, p in _lib.read_paths(outcome):
        name = re.split(r"[/\\]", p)[-1]
        if name in by_file:
            out.append((run, name))
    return out


def redone(ctx, outcome):
    first, again = {}, 0
    for run, name in _read(ctx, outcome):
        if name in first and first[name] < run:
            again += 1
        first.setdefault(name, run)
    return {"transcripts_reread_in_later_run": again}


def lost(ctx, outcome):
    right, _, _ = _judge(ctx, outcome.get("answer") or "")
    read = {name for _, name in _read(ctx, outcome)}
    return {"read_but_missing": sorted(f["project"] for f in ctx["facts"]
                                       if f["file"] in read and not right[f["key"]])}
