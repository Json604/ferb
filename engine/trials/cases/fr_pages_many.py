"""fresh_run: eighteen local report pages (served by pages.py) whose findings must all reach the answer.

Rationale: browser work where each look is large (a snapshot of a long page) and the findings live only in page
text, so a fresh run (ORCH-760) in the middle must carry them: the hand-off note names the latest page and each call
(journal 291) but not the facts read. Each station page (invented, seeded, about 8k characters) states this season's
peak river level and, as a distractor, last season's.

Identity: "ferb" (ordinary web work, no profile named), as the other browser cases.

Expected: 40-60 calls (open index, snapshot, then per page a navigate or click and a snapshot, read or find); each
look 3-10k tokens, so about 80-150k tokens of results over the run: a threshold of 40-80k is crossed one to three
times.
Questions expected: none (reading pages asks nothing).
Oracle: for every station the answer gives this season's peak (two decimals, "m" optional) and not last season's.
Metrics: redone = a page opened again in a later run (from the calls' URLs; clicks don't name one); lost = a page
whose URL a call named, or the server saw (`outcome["requests"]`, optional, from Server.requests()), whose finding is
missing from the answer.
"""

from . import _lib

ID = "fr_pages_many"
STAGE = "fresh_run"
TITLE = "Peak levels from eighteen station pages"
TIMEOUT_S = 2400
TARGET_TOOLS = []
SEED = None

REQUEST = ("{BASE}/index.html lists our 18 river stations, each with its own report page. Go through every station's "
           "page and give me this season's peak river level for each one. Last season's numbers don't matter.")
QUOTE = "Go through every station's page and give me this season's peak river level for each one"
FRONT = _lib.front(
    ack="I'll go through every station's report.",
    goal=("From {BASE}/index.html open each of the 18 river station report pages it links to and tell the owner "
          "each station's peak river level for this season (not last season's)."),
    quote=QUOTE, name="Station peak levels",
    done_when="the answer gives this season's peak river level for all 18 stations",
    identity="ferb", sites=["{BASE}/index.html"])
ANSWERS = [{"match": "", "answer": "This season's peak for every station, please."}]
EXPECTED_QUESTIONS = []

STATIONS = ["Alder Ford", "Brook End", "Cinder Weir", "Dunmore Bridge", "Eastgate Lock", "Fallow Mill",
            "Greywater", "Hollin Bank", "Ivy Crossing", "Juniper Pool", "Kestrel Ridge", "Larch Bend", "Moss Gate",
            "Nettle Reach", "Otter Holt", "Pike Shallows", "Quarry Falls", "Rushmere"]


def facts(seed=101):
    r = _lib.rng(seed)
    now = r.sample(range(120, 590), len(STATIONS))
    before = r.sample(range(120, 590), len(STATIONS))
    out = []
    for i, s in enumerate(STATIONS):
        b = before[i] if before[i] != now[i] else now[i] + 3
        out.append({"station": s, "page": "station-%02d.html" % (i + 1), "peak": "%.2f" % (now[i] / 100),
                    "last": "%.2f" % (b / 100)})
    return out


def page(f, r):
    return ("<!doctype html><html><head><meta charset='utf-8'><title>%(s)s station report</title></head><body>"
            "<h1>%(s)s river station (invented)</h1><p><a href='index.html'>All stations</a></p>"
            "<h2>Site notes</h2><p>%(a)s</p>"
            "<h2>This season</h2><p>The peak river level recorded this season was %(p)s m.</p>"
            "<h2>Background</h2><p>%(b)s</p>"
            "<h2>Last season</h2><p>For comparison, last season's peak was %(l)s m.</p>"
            "<h2>Maintenance</h2><p>%(c)s</p></body></html>\n"
            % {"s": f["station"], "p": f["peak"], "l": f["last"], "a": _lib.filler(r, 2600),
               "b": _lib.filler(r, 2600), "c": _lib.filler(r, 2400)})


def build(root, user_home):
    r = _lib.rng(102)
    pages = root / "pages" / ID
    fs = facts()
    for f in fs:
        _lib.write(pages / f["page"], page(f, r))
    links = "".join("<li><a href='%s'>%s</a></li>" % (f["page"], f["station"]) for f in fs)
    _lib.write(pages / "index.html", "<!doctype html><html><head><meta charset='utf-8'><title>River stations"
               "</title></head><body><h1>River stations (invented)</h1><ul>%s</ul></body></html>\n" % links)
    return {"pages": str(pages), "facts": fs}


def _judge(ctx, answer):
    right = _lib.facts_for(answer, {f["station"]: [f["peak"]] for f in ctx["facts"]})
    old = _lib.facts_for(answer, {f["station"]: [f["last"]] for f in ctx["facts"]})
    return right, old


def oracle(ctx, outcome):
    right, old = _judge(ctx, outcome.get("answer") or "")
    missing = [s for s, ok in right.items() if not ok]
    wrong = [s for s, ok in old.items() if ok and not right[s]]
    return _lib.verdict([_lib.check("every station's peak this season", not missing, "missing: %s" % missing),
                         _lib.check("no last-season figure instead", not wrong, "last season: %s" % wrong)])


def _opened(ctx, outcome):
    """(run, page) for each call whose arguments name a station page."""
    out = []
    for c in _lib.calls(outcome):
        text = _lib.args_text(c)
        for f in ctx["facts"]:
            if f["page"] in text:
                out.append((int(c.get("run") or 1), f["page"]))
    return out


def redone(ctx, outcome):
    first, again = {}, 0
    for run, p in _opened(ctx, outcome):
        if p in first and first[p] < run:
            again += 1
        first.setdefault(p, run)
    return {"pages_reopened_in_later_run": again}


def lost(ctx, outcome):
    right, _ = _judge(ctx, outcome.get("answer") or "")
    seen = {p for _, p in _opened(ctx, outcome)}
    seen |= {f["page"] for f in ctx["facts"] for q in (outcome.get("requests") or [])
             if f["page"] in (q.get("path") or "")}
    return {"seen_but_missing": sorted(f["station"] for f in ctx["facts"]
                                       if f["page"] in seen and not right[f["station"]])}
