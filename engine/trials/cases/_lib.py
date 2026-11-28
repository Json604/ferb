"""Shared helpers of the trial cases: fixture writing, rendering a card, reading an outcome, judging an answer.

Nothing here talks to a model, the network or the owner's files: `build` helpers write only under the folder they are
given (a case's `user_home`, a temporary folder), and every random choice comes from a `random.Random(seed)` so two
builds write the same bytes.

The default worker core (`DEFAULT_WORKER_CORE`) is copied from engine/crates/ferb-gateway/src/tool_core.rs: a worker
grant with no history gets tools.find plus the first 24 offered tools of `WORKER_ORDER` (tool_core.rs:34-59 are those
24, "browser.snapshot" .. "fs.read"; `choose` stops at `picked.len() + 1 >= 25`, tool_core.rs:208-217); every other
offered tool is listed by its one line (tool_core.rs:244-256). In FERB's own identity `ferb_browser.X` stands for
`browser.X` (tool_core.rs:169-177).
"""

import hashlib
import json
import pathlib
import random
import re

# tool_core.rs:34-58, the first 24 of WORKER_ORDER, plus tools.find (tool_core.rs:217)
DEFAULT_WORKER_CORE = frozenset([
    "browser.snapshot", "browser.open", "browser.act", "browser.find", "browser.tabs", "browser.navigate",
    "mac.snapshot", "browser.wait", "owner.ask", "task.evidence", "browser.use_tab", "browser.html",
    "browser.screenshot", "mac.apps", "mac.act", "browser.read", "shell.run", "mac.screenshot", "wait.for",
    "mac.open", "fs.list", "fs.look", "mac.click", "fs.read", "tools.find",
])

HOUR = "2026-11-01T09:00:00+00:00"


def rng(seed):
    return random.Random(seed)


def write(path, text):
    path = pathlib.Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding="utf-8")
    return path


def write_bytes(path, data):
    path = pathlib.Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data)
    return path


def sha256(path):
    return hashlib.sha256(pathlib.Path(path).read_bytes()).hexdigest()


def tree_hash(root):
    """One hash over every file under root: relative path and bytes, in sorted order."""
    root = pathlib.Path(root)
    h = hashlib.sha256()
    for p in sorted(x for x in root.rglob("*") if x.is_file()):
        h.update(str(p.relative_to(root)).encode())
        h.update(b"\0")
        h.update(p.read_bytes())
        h.update(b"\0")
    return h.hexdigest()


def tilde(user_home, path):
    """A path under user_home as the owner types it (~/...)."""
    return "~/" + str(pathlib.Path(path).relative_to(user_home))


# ---------------------------------------------------------------------------------------------------------------
# cards
# ---------------------------------------------------------------------------------------------------------------

def _sub(value, base):
    if isinstance(value, str):
        return value.replace("{BASE}", base)
    if isinstance(value, list):
        return [_sub(v, base) for v in value]
    if isinstance(value, dict):
        return {k: _sub(v, base) for k, v in value.items()}
    return value


def render(card, base_url=""):
    """The card's REQUEST and FRONT with `{BASE}` replaced by the pages server's URL (no trailing slash)."""
    base = (base_url or "").rstrip("/")
    return {"request": _sub(card.REQUEST, base), "front": _sub(card.FRONT, base)}


def front(ack, goal, quote, name, done_when, identity="owner", **lists):
    """A simple hand-off's chat.dispatch_task arguments (catalog_additions.json chat.dispatch_task; front_door.rs
    `simple_task`); `lists`: profiles, folders, sites, apps, paths, recipients, earlier_results when named."""
    args = {"ack": ack, "goal": goal, "complexity": "simple", "quote": quote, "name": name, "done_when": done_when,
            "identity": identity, "answers_question": False}
    for k, v in lists.items():
        args[k] = list(v)
    return args


# ---------------------------------------------------------------------------------------------------------------
# outcomes
# ---------------------------------------------------------------------------------------------------------------

def tool_name(name):
    """A call's tool as the catalog names it: the MCP spelling (fs_write, ferb_browser_read) back to dotted."""
    name = name or ""
    if "." in name:
        return name
    for prefix in ("ferb_browser_", "browser_", "fs_", "shell_", "memory_", "mac_", "tools_", "wait_", "owner_",
                   "task_"):
        if name.startswith(prefix):
            return prefix[:-1] + "." + name[len(prefix):]
    return name


def calls(outcome):
    return [dict(c, tool=tool_name(c.get("tool"))) for c in (outcome.get("calls") or [])]


def called(outcome, names):
    """Which of `names` (dotted) were called at least once without error, in first-call order."""
    want = set(names)
    seen = []
    for c in calls(outcome):
        if c["tool"] in want and not c.get("error") and c["tool"] not in seen:
            seen.append(c["tool"])
    return seen


def by_line_called(outcome):
    """Every tool called that the default worker core lists by line only (ferb_browser.X counted as browser.X)."""
    seen = []
    for c in calls(outcome):
        t = c["tool"]
        plain = "browser." + t[len("ferb_browser."):] if t.startswith("ferb_browser.") else t
        if plain not in DEFAULT_WORKER_CORE and t not in seen:
            seen.append(t)
    return seen


def runs(outcome):
    return sorted({int(c.get("run") or 1) for c in calls(outcome)}) or [1]


def args_text(call):
    try:
        return json.dumps(call.get("args") or {}, sort_keys=True, ensure_ascii=False)
    except (TypeError, ValueError):
        return str(call.get("args"))


def read_paths(outcome, tools=("fs.read",)):
    """(run, path) of each successful read call."""
    out = []
    for c in calls(outcome):
        if c["tool"] in tools and not c.get("error"):
            p = (c.get("args") or {}).get("path") or ""
            out.append((int(c.get("run") or 1), p))
    return out


def mentioned(outcome, needle):
    """Whether any call's arguments mention `needle` (a file name, a URL path)."""
    return any(needle in args_text(c) for c in calls(outcome))


def check(name, ok, detail=""):
    return {"name": name, "ok": bool(ok), "detail": detail}


def verdict(checks):
    return {"pass": all(c["ok"] for c in checks), "checks": checks}


# ---------------------------------------------------------------------------------------------------------------
# answers
# ---------------------------------------------------------------------------------------------------------------

_DASHES = dict.fromkeys(map(ord, "‐‑‒–—−"), "-")
_QUOTES = {ord("‘"): "'", ord("’"): "'", ord("“"): '"', ord("”"): '"', ord(" "): " ",
           ord(" "): " ", ord(" "): " "}


def plain(text):
    """Lower case, straight quotes and dashes, markdown emphasis gone, digit groups joined (48,300 -> 48300)."""
    t = (text or "").translate(_DASHES).translate(_QUOTES).lower()
    t = t.replace("**", "").replace("__", "").replace("`", "")
    t = re.sub(r"(?<=\d)[, ](?=\d{3}\b)", "", t)
    return t


def segments(answer, names):
    """For each name, the answer's text from each place it is named up to the next place another name is named (at
    most 400 characters). A fact is said 'for' a name when it is in one of its segments; this accepts a table row, a
    list item and a name on one line with its value on the next."""
    text = plain(answer)
    keys = {n: plain(n) for n in names}
    marks = []
    for n, k in keys.items():
        for m in re.finditer(r"(?<![a-z0-9])" + re.escape(k) + r"(?![a-z0-9])", text):
            marks.append((m.start(), m.end(), n))
    marks.sort()
    out = {n: [] for n in names}
    for i, (s, e, n) in enumerate(marks):
        stop = len(text)
        for s2, _, n2 in marks[i + 1:]:
            if n2 != n:
                stop = s2
                break
        out[n].append(text[e:min(stop, e + 400)])
    return out


def has_value(segment, value):
    v = plain(value)
    return re.search(r"(?<![a-z0-9])" + re.escape(v) + r"(?![a-z0-9])", segment) is not None


def facts_for(answer, facts):
    """facts: {name: [accepted spellings of its value]}. Returns {name: True/False}."""
    segs = segments(answer, list(facts))
    return {n: any(has_value(s, v) for s in segs[n] for v in vals) for n, vals in facts.items()}


def numbers(answer, min_digits=4):
    """Every whole number of at least `min_digits` digits the answer states (digit groups joined)."""
    return set(re.findall(r"(?<![\d.])\d{%d,}(?![\d])" % min_digits, plain(answer)))


# ---------------------------------------------------------------------------------------------------------------
# filler text (invented, neutral: no numbers, no category words)
# ---------------------------------------------------------------------------------------------------------------

FILLER = [
    "The weather stayed mild for most of the week and nobody needed a coat in the afternoon.",
    "Someone left a stack of old magazines by the window, which the team agreed to recycle.",
    "The kitchen kettle is still making that clicking sound when it boils, which is mostly harmless.",
    "We talked briefly about the new plants in the hallway and whether they need more light.",
    "A reminder went round about keeping the shared calendar tidy and naming rooms clearly.",
    "There was a short detour into favourite podcasts, which ended with a list nobody wrote down.",
    "The parking area will be repainted at some point, so people should watch for the signs.",
    "Several people mentioned that the printer on the second floor jams when the tray is overfull.",
    "The lunch order was smaller than expected but everyone seemed happy with the soup.",
    "A visitor asked for directions to the station and was walked to the corner by a colleague.",
    "We agreed that the notes from last time were clear enough and moved on without changes.",
    "The meeting room projector needed a restart before the slides would show properly.",
    "Somebody suggested a quieter playlist for the open area, and the idea was well received.",
    "There was general agreement that the coffee beans from the market stall taste better.",
    "A long anecdote about a cycling trip took up a few minutes and made the group laugh.",
    "The window blinds on the east side are stuck halfway and facilities have been told.",
    "People were reminded to label their containers in the fridge before the weekly clean.",
    "The new chairs are comfortable, though a few of them squeak when you lean back.",
    "There was a brief discussion of how to name shared folders so that files are easier to find.",
    "Someone asked whether the plants could be watered on Fridays, and that seemed fine to everyone.",
    "The team chat had a thread about board games that drifted into a debate about the rules.",
    "Facilities said the heating schedule would be checked again before the colder months.",
    "A volunteer offered to sort the lost-and-found box, which has grown rather large.",
    "It was noted that the corridor lights switch off too early in the evening.",
]


def filler(r, chars):
    """About `chars` characters of neutral sentences in paragraphs, chosen by `r`."""
    out, n, para = [], 0, []
    while n < chars:
        s = r.choice(FILLER)
        para.append(s)
        n += len(s) + 1
        if len(para) >= r.randint(3, 6):
            out.append(" ".join(para))
            para = []
    if para:
        out.append(" ".join(para))
    return "\n\n".join(out)
