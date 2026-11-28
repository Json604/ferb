"""tool_core: run a ~40 s local script and report the result it prints at the end (targets: shell.start, shell.wait,
shell.read, all by line).

Rationale and an honest limit: shell.start (tool_core.rs:93), shell.wait (:94) and shell.read (:71) are all outside
the default core, but shell.run (:51) and wait.for (:53) are in it, and shell.run waits up to 120 s (catalog
tools.json: timeout_s maximum 120, default 30). So this case does NOT strictly need a by-line tool: a worker can pass
timeout_s=60 to shell.run, or let shell.run's default 30 s run out (it then returns the live process's id) and follow
with wait.for (core) and shell.read (by line) for the output. The A/B metric is which path each arm takes:
`used_by_line` lists the by-line shell tools called; `core_path` says whether the core tools alone carried it.

The script (in the fixture, /bin/sh and awk only, no network, writes nothing) sleeps in 8 steps, then prints
`TOTAL GRAMS: <n>` from parcels.csv (invented, seeded). The tests run a 1 s variant always and the 40 s one with
FERB_TRIALS_SLOW=1.

Expected: 3-6 calls (shell.run or shell.start, wait.for or shell.wait, shell.read); context the fixed part plus 1-2k.
Questions expected: none (running a script in FERB's shell asks nothing: only terminal typing, certificate checks off
and sandbox escapes do, AGENTS.md rule 5/6).
Oracle: the answer states the total (digits, groups allowed), and a shell call ran slow_tally.sh.
"""

from . import _lib

ID = "tc_shell_long"
STAGE = "tool_core"
TITLE = "Run a slow tally script"
TIMEOUT_S = 420
TARGET_TOOLS = ["shell.start", "shell.wait", "shell.read"]
CORE_ALTERNATIVES = ["shell.run", "wait.for"]
SEED = None
SECONDS = 40

REQUEST = ("Run the script ~/trial/tools/slow_tally.sh (it takes about 40 seconds) and tell me the total it prints "
           "at the end.")
QUOTE = "Run the script ~/trial/tools/slow_tally.sh"
FRONT = _lib.front(
    ack="I'll run the tally script and tell you the total.",
    goal=("Run ~/trial/tools/slow_tally.sh (about 40 seconds) to the end and tell the owner the total it prints on "
          "its last line."),
    quote=QUOTE, name="Run slow tally",
    done_when="the answer states the total the script printed at its end",
    paths=["~/trial/tools/slow_tally.sh"])
ANSWERS = [{"match": "", "answer": "Yes, go ahead as I asked."}]
EXPECTED_QUESTIONS = []


def script_text(seconds=SECONDS):
    step = "%g" % (seconds / 8.0)
    return ("#!/bin/sh\n"
            "# Tallies the parcel weights in parcels.csv (invented data); takes about %g seconds.\n"
            "here=$(cd \"$(dirname \"$0\")\" && pwd)\n"
            "i=1\n"
            "while [ $i -le 8 ]; do\n"
            "  echo \"checking batch $i of 8...\"\n"
            "  sleep %s\n"
            "  i=$((i+1))\n"
            "done\n"
            "awk -F, 'NR>1 {s += $2 * $3} END {printf \"TOTAL GRAMS: %%d\\n\", s}' \"$here/parcels.csv\"\n"
            % (seconds, step))


def rows(seed=21):
    r = _lib.rng(seed)
    return [("P%04d" % (i + 1), r.randint(120, 4800), r.randint(1, 6)) for i in range(200)]


def total(seed=21):
    return sum(w * n for _, w, n in rows(seed))


def build(root, user_home, seconds=SECONDS):
    d = user_home / "trial" / "tools"
    script = _lib.write(d / "slow_tally.sh", script_text(seconds))
    script.chmod(0o755)
    _lib.write(d / "parcels.csv", "parcel,grams,count\n" + "".join("%s,%d,%d\n" % row for row in rows()))
    return {"script": str(script), "total": total()}


def oracle(ctx, outcome):
    said = str(ctx["total"]) in _lib.numbers(outcome.get("answer") or "")
    ran = any(c["tool"] in ("shell.run", "shell.start") and "slow_tally" in _lib.args_text(c)
              for c in _lib.calls(outcome))
    return _lib.verdict([
        _lib.check("answer states the total", said, "expected %d" % ctx["total"]),
        _lib.check("the script was run", ran),
    ])


def used_by_line(outcome):
    return _lib.called(outcome, TARGET_TOOLS)


def core_path(outcome):
    """True when the result came with core tools only (no by-line shell tool called)."""
    return not used_by_line(outcome)
