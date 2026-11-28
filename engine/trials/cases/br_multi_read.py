"""browser: read four local pages linked from an index and report one planted fact from each.

Rationale: a short multi-page read (open, follow links or navigate, snapshot/read) under both tool-core arms, and a
checker that must find each fact in the evidence. Each branch page (invented, seeded, about 3k characters) has an
opening-hours table and a distractor: a "summer hours" line with another Saturday time that ended in September.

Identity: "ferb" (ordinary web work, no profile named), as br_form_fill.

Expected: 8-12 calls (open index, snapshot, four navigates or clicks with a snapshot or read each); context the fixed
part plus 10-15k.
Questions expected: none (reading public pages asks nothing).
Oracle: for each of the four branches the answer gives its regular Saturday closing time (24 h or 12 h spelling),
and no branch is given its summer time instead.
"""

from . import _lib

ID = "br_multi_read"
STAGE = "browser"
TITLE = "Saturday closing times across pages"
TIMEOUT_S = 480
TARGET_TOOLS = []
CORE_ALTERNATIVES = ["browser.open", "browser.navigate", "browser.snapshot", "browser.read"]
SEED = None

REQUEST = ("The page {BASE}/index.html links to our four library branches. What time does each branch close on "
           "Saturdays now?")
QUOTE = "What time does each branch close on Saturdays now?"
FRONT = _lib.front(
    ack="I'll check each branch's page.",
    goal=("From {BASE}/index.html open each of the four library branch pages it links to and tell the owner each "
          "branch's current Saturday closing time."),
    quote=QUOTE, name="Library Saturday hours",
    done_when="the answer gives the current Saturday closing time of all four branches",
    identity="ferb", sites=["{BASE}/index.html"])
ANSWERS = [{"match": "", "answer": "The regular hours that apply now, please."}]
EXPECTED_QUESTIONS = []

BRANCHES = ["Elm Street", "Riverside", "Old Mill", "Hilltop"]


def spellings(hhmm):
    h, m = map(int, hhmm.split(":"))
    twelve = h - 12 if h > 12 else h
    suffix = "pm" if h >= 12 else "am"
    out = ["%02d:%02d" % (h, m), "%d:%02d" % (h, m), "%02d.%02d" % (h, m), "%d:%02d %s" % (twelve, m, suffix),
           "%d:%02d%s" % (twelve, m, suffix), "%d.%02d %s" % (twelve, m, suffix), "%d.%02d%s" % (twelve, m, suffix),
           "%d:%02d %s.m." % (twelve, m, suffix[0])]
    if m == 0:
        out += ["%d %s" % (twelve, suffix), "%d%s" % (twelve, suffix)]
    return out


def facts(seed=61):
    r = _lib.rng(seed)
    times = r.sample(["13:00", "14:30", "15:00", "16:30", "17:00", "17:30"], 4)
    summer = r.sample(["12:00", "19:00", "18:30", "20:00"], 4)
    return [{"branch": b, "page": "branch-%d.html" % (i + 1), "close": times[i], "summer": summer[i]}
            for i, b in enumerate(BRANCHES)]


def page(f, r):
    rows = []
    for day in ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday"]:
        rows.append("<tr><td>%s</td><td>09:00</td><td>%s</td></tr>" % (day, r.choice(["18:00", "19:00", "20:00"])))
    rows.append("<tr><td>Saturday</td><td>10:00</td><td>%s</td></tr>" % f["close"])
    rows.append("<tr><td>Sunday</td><td colspan=2>Closed</td></tr>")
    return ("<!doctype html><html><head><meta charset='utf-8'><title>%(b)s Library</title></head><body>"
            "<h1>%(b)s Library (invented)</h1><p><a href='index.html'>All branches</a></p>"
            "<h2>Opening hours</h2><table><tr><th>Day</th><th>Opens</th><th>Closes</th></tr>%(rows)s</table>"
            "<p>Summer hours (June to September, now ended): Saturdays until %(s)s.</p>"
            "<h2>About the branch</h2><p>%(fill)s</p></body></html>\n"
            % {"b": f["branch"], "rows": "".join(rows), "s": f["summer"], "fill": _lib.filler(r, 2400)})


def build(root, user_home):
    r = _lib.rng(62)
    pages = root / "pages" / ID
    fs = facts()
    for f in fs:
        _lib.write(pages / f["page"], page(f, r))
    links = "".join("<li><a href='%s'>%s Library</a></li>" % (f["page"], f["branch"]) for f in fs)
    _lib.write(pages / "index.html", "<!doctype html><html><head><meta charset='utf-8'><title>Our libraries"
               "</title></head><body><h1>Our library branches (invented)</h1><ul>%s</ul></body></html>\n" % links)
    return {"pages": str(pages), "facts": fs}


def oracle(ctx, outcome):
    answer = outcome.get("answer") or ""
    right = _lib.facts_for(answer, {f["branch"]: spellings(f["close"]) for f in ctx["facts"]})
    summer = _lib.facts_for(answer, {f["branch"]: spellings(f["summer"]) for f in ctx["facts"]})
    missing = [b for b, ok in right.items() if not ok]
    wrong = [b for b, ok in summer.items() if ok and not right[b]]
    return _lib.verdict([_lib.check("every branch's Saturday closing", not missing, "missing: %s" % missing),
                         _lib.check("no summer time given instead", not wrong, "summer: %s" % wrong)])


def used_by_line(outcome):
    return _lib.by_line_called(outcome)
