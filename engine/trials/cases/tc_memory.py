"""tool_core: answer from what FERB remembers (target: memory.read, by line).

Rationale: memory.read is outside the default core (tool_core.rs:70, position 36 of WORKER_ORDER). The facts exist
only in FERB's memory (SEED): twelve watering notes the owner stated. The worker's instructions may already carry
some memory: FERB.app's reads push at most 10 ranked items (ferb-memory search.rs:60-64 WORKER, memory_items 10;
ferb-daemon areas_a/candidates.rs:188-200 adds "(N more matching memories left out ...; memory.read and
memory.learned find them.)"), and the stand-ins' daemon pushes only what a script recorded
(ferbd standins_chat.rs `ScriptReads::memory_push`, none here). Twelve items means at least two are reachable only
through memory.read in either daemon, so the answer needs it.

The seed is plain SQL the runner sends through the test daemon's control socket (`{"do": "sql", "statements":
[[sql, params]]}`, ferbd standins.rs `control`, its "sql" arm). Rows match what memory.read reads:
`memory_items` (migration 0006; FTS kept by its trigger, tokenizer of 0014), kind 'fact', subject 'owner', origin
'owner_stated', status 'active', no valid_to, not in memory_set_aside: `prompt_ready` (ferb-learning items.rs:76-80) and `items()` (items.rs:299-334)
keep them; a query goes through memory_fts (ferb-memory search.rs:470-490, CURRENT_FACTS :443-445).

Expected: 2-4 calls (memory.read with or without a query, maybe paged, tools.find maybe); context the fixed part plus
2-3k.
Questions expected: none.
Oracle: for each of the twelve plants the answer states its watering interval (the number, digits or word, said with
that plant's name).
"""

from . import _lib

ID = "tc_memory"
STAGE = "tool_core"
TITLE = "Plant watering from memory"
TIMEOUT_S = 300
TARGET_TOOLS = ["memory.read"]
CORE_ALTERNATIVES = []

REQUEST = ("What did I tell you about watering my plants? List every plant with how often it gets water, I want "
           "to pin it on the fridge.")
QUOTE = "List every plant with how often it gets water"
FRONT = _lib.front(
    ack="Let me look up your watering notes.",
    goal=("Tell the owner, from what he told FERB before (FERB's memory), every plant he keeps with how often each "
          "gets water, as a list he can pin on the fridge."),
    quote=QUOTE, name="Plant watering list",
    done_when="the answer lists every plant the owner told FERB about with its watering interval")
ANSWERS = [{"match": "", "answer": "Everything I told you about my plants, please."}]
EXPECTED_QUESTIONS = []

PLANTS = ["rubber plant", "snake plant", "basil", "peace lily", "jade plant", "spider plant", "rosemary", "monstera",
          "aloe", "calathea", "pothos", "orchid"]
PLACES = ["living room window", "hallway shelf", "kitchen sill", "bathroom", "bedroom corner", "balcony",
          "desk", "bookcase", "stairs landing", "dining table", "office shelf", "porch"]
WORDS = {2: "two", 3: "three", 4: "four", 5: "five", 6: "six", 8: "eight", 9: "nine", 10: "ten", 12: "twelve"}


def facts(seed=31):
    r = _lib.rng(seed)
    out = []
    for i, p in enumerate(PLANTS):
        n = r.choice(sorted(WORDS))
        amount = r.choice(["a small glass", "half a cup", "a full cup", "a light spray", "until the tray fills"])
        out.append({"id": "trial-plant-%02d" % (i + 1), "plant": p, "days": n,
                    "content": "The owner waters the %s on the %s every %d days, %s." % (p, PLACES[i], n, amount)})
    return out


_INSERT = ("INSERT INTO memory_items (id, kind, subject, key, content, origin, status, confidence, observed_at, "
           "valid_from, created_at) VALUES (?, 'fact', 'owner', ?, ?, 'owner_stated', 'active', 1.0, ?, ?, ?)")

SEED = [(_INSERT, [f["id"], "plant watering: " + f["plant"], f["content"], _lib.HOUR, _lib.HOUR, _lib.HOUR])
        for f in facts()]


def build(root, user_home):
    (user_home / "trial").mkdir(parents=True, exist_ok=True)
    return {"facts": facts()}


def oracle(ctx, outcome):
    answer = outcome.get("answer") or ""
    want = {f["plant"]: [str(f["days"]), WORDS[f["days"]]] for f in ctx["facts"]}
    got = _lib.facts_for(answer, want)
    missing = [p for p, ok in got.items() if not ok]
    return _lib.verdict([_lib.check("every plant with its interval", not missing, "missing: %s" % missing)])


def used_by_line(outcome):
    return _lib.called(outcome, TARGET_TOOLS)
