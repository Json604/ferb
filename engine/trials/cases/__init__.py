"""The trial cases: one module per case, each a card the runner reads. `CASES` maps id -> module; `load(id)`.

A card (module) defines:

- `ID`, `STAGE` ("tool_core", "browser" or "fresh_run"), `TITLE`, `TIMEOUT_S` (the runner's limit for one run).
- `REQUEST`: the owner's message, plain words, invented content. Browser cases write the pages server's URL as
  `{BASE}` (no trailing slash).
- `FRONT`: the scripted front-door hand-off both arms get: `chat.dispatch_task` arguments of a simple hand-off
  (`ack`, `goal`, `complexity: "simple"`, `quote`, `name`, `done_when`, `identity`, `answers_question: false`, and
  the `paths`, `folders` or `sites` the owner's words name; catalog_additions.json chat.dispatch_task, ferb-supervisor
  flow/turn/front_door.rs `simple_task`). `quote` is an exact substring of the rendered REQUEST. Identity is "owner"
  for the file cases and "ferb" for the browser ones (ordinary web work with no profile named: FERB's own browser,
  no browsing question).
- `render(card, base_url) -> {"request", "front"}` (here): REQUEST and FRONT with `{BASE}` replaced.
- `build(root, user_home) -> ctx`: writes the fixture (deterministic: seeded, invented data) under `user_home`
  (`user_home/"trial"/...`); browser cases also write their pages under `root/"pages"/<id>` and return
  `ctx["pages"]`, the folder to serve with `pages.serve(folder)`. ctx is JSON-serialisable and holds what the oracle
  needs.
- `SEED`: None, or SQL the runner runs through the test daemon's control socket after start, as
  `[(sql, params)]` -> `{"do": "sql", "statements": [[sql, params], ...]}` (ferbd standins.rs "sql"). Only tc_memory
  has one.
- `ANSWERS`: answers for questions FERB may ask the owner during the run: `[{"match": words, "answer": "yes" | "no" |
  text}]`; the runner takes the first entry whose `match` words all appear (case-insensitive) in the question's text
  or its kind; an empty `match` matches any question. `EXPECTED_QUESTIONS` lists what the card expects (mostly none).
- `oracle(ctx, outcome) -> {"pass": bool, "checks": [{"name", "ok", "detail"}]}`. `outcome` (the runner fills it):
  `answer` (the worker's final answer text to the owner), `status` (task status), `calls` (`[{"tool", "args",
  "error", "run"}]` in recorded order; `run` = the worker run number, a fresh run is 2, 3, ...), `questions`
  (asked), `submissions` (browser cases: `Server.submissions()`), optionally `requests` (`Server.requests()`), and
  `user_home`. Oracles judge the outcome (files, what the server received, the answer's facts), never wording.
- tool_core cases: `TARGET_TOOLS` and `used_by_line(outcome)`: which target tools were called (the A/B metric; for
  the two controls, every tool called that the default core lists by line). `CORE_ALTERNATIVES`: core tools that can
  also do it.
- fresh_run cases: `redone(ctx, outcome)` and `lost(ctx, outcome)`, dicts of counts or lists (work done twice; facts
  or rows found, then missing).

Which tools are by line for a default worker with no history (ferb-gateway tool_core.rs): the core is tools.find
plus the first 24 offered tools of WORKER_ORDER (tool_core.rs:34-58, `choose` :183-219); `_lib.DEFAULT_WORKER_CORE`
copies it. Of the brief's six targets, all are outside it: fs.write (:81), fs.edit (not in the order), fs.trash (not
in the order), fs.copy (:80), shell.start/shell.wait/shell.read (:93, :94, :71) and memory.read (:70). The shell case
is the weak one: shell.run and wait.for are in the core and can do it (tc_shell_long's docstring).

Nothing here starts a model, a daemon or a server; the cases only describe and judge.
"""

import importlib

from ._lib import render  # noqa: F401  (part of the card interface)

IDS = [
    "tc_write_new", "tc_edit_line", "tc_trash", "tc_copy", "tc_shell_long", "tc_memory", "tc_ctl_receipts",
    "tc_ctl_log_count",
    "br_form_fill", "br_multi_read",
    "fr_tickets_csv", "fr_transcripts", "fr_fix_tests", "fr_pages_many",
]

CASES = {i: importlib.import_module("." + i, __name__) for i in IDS}


def load(case_id):
    """The card module of a case id (KeyError for an unknown one)."""
    return CASES[case_id]


def by_stage(stage):
    return [m for m in CASES.values() if m.STAGE == stage]
