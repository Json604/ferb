# Plan: the order of work from 2026-11-30

Status: the owner asked for this list on 2026-11-30 ("make a list so you remember correctly the order"). It records
the order agreed in that conversation; each item's what and why is in its task or decision. Update it as items land
(a finished item is struck from here in the commit that finishes it).

## 0. In flight

Today's batch, committed, waiting for the push gate, then push and install (FERB.app and the phone app):
- the front door: straight to the worker for one run (PRM-395), a shared step's asks on one row (ORCH-775), its own
  quick actions, round 1 (ORCH-776);
- config.toml changed outside FERB is told (T-1355, DMN-623);
- question cards: the task's reason first, the ownership line behind an info icon (T-1346, GATE-635);
- the paused-correction probe in every gate (T-1329).

## 1. Done: the prompt audit's fixes (ORCH-777, PRM-397) and Codex/agy speed fixes (RUN-499, RUN-500)

1. Calls that use no tools (recheck.md, not_done.md) stop carrying the tool catalog.
2. A chat reply can be handed to a task (earlier_results takes a reply's id, not only task results).
3. The checker's "no look" downgrade only after a step changed something (a click, a form, a submit), never for
   opening or reading pages.
4. The front door's own tool definitions slimmed (rare fields defaulted in code) and every kept field described.
5. The ask rule: a follow-up continues the current exchange; a typo gets a short reply, not a question (changes
   PRM-386).
6. T-1342: the old planner path (supervisor.md) retired; the architect keeps its plan checks; ORCH-740's fallback
   goes with it.

Dropped: workers are not given the recent chat (owner, 2026-11-30).

## 1b. Done: no waiting words or timers (APP-1156); a stop takes effect when accepted (ORCH-779)

## 1c. Done in this batch (owner, 2026-12-01)

- FERB takes no APFS snapshots (HAND-726): removed carefully, per-file copies kept.
- Automation asked by macOS at an app's first use (APP-1157): FERB.app carries the entitlement and reason. If the
  installed build still gets no prompt (LIVE-1244), setup asks for the common apps instead.

## 2. Done: front door round 2 (ORCH-776, ORCH-778, ORCH-780, HAND-727, HAND-728)

## 3. Done: a sender identity on every message (DMN-624, DMN-625); live: LIVE-1231, LIVE-1247

## 3b. Done (owner, 2026-12-01): the front door's program ready ahead (ORCH-781; live LIVE-1248, a few days of his
measuring), tasks wait on him only with a question he can answer and code says "Picking up …" (ORCH-783, APP-1158), no
work-row timer (APP-1158), the same question lines on the Mac and both phones (PHN-855)

## 4. The prompt restructure (owner: yes, with the agent's two conditions)

One prompt at a time: concierge.md, architect.md, worker.md, verifier.md, then the rest. For each: the list of the
owner's active prompt decisions mapped to their new lines, shown to him before it lands; then old and new replayed on
about 30 of his recent messages on the same model (the real-model trials harness, engine/trials, TEST-517..520), the
choices, needless questions and speed compared; it replaces the old only when it is at least as good.

## Waiting on evidence (not scheduled)

- T-1339: Claude's doubled answer, once the relay records a case.
- T-1341: every runtime's streaming, measured live.
- T-1329: the race, now watched by every gate.
- T-1357: the identity tests' launch stall (cause unknown; one shared helper made it worse; no launch-heavy
  experiments on the owner's Mac).

## Waiting on the owner

- T-1243: an iPhone to connect for the real-device checks (which one?).
- Questions: T-1067 (which claims code checks against records), T-1068 (the real-task test plan), T-1268 (how old the
  phone's unlock may be), T-1020 (the helper reporting the Keychain's error).
- Live checks on the installed build: LIVE-1220..1242 (the newest: 1236-1242).

## Later (the owner put off)

T-1272 (a terminal or agent session from the phone), T-1327 and T-1247 (the push sender for closed-app
notifications), T-1280 and T-1325 (proactive check-ins), T-1350 (a profile hint). Dropped: T-1269 (APP-1155).

## Last, in this order

1. T-1098: an independent full-device security audit, live.
2. T-508: the owner's live checks on a fresh install.
3. T-509: the docs cleanup, after he reviews each moved document.
4. T-1097: a way for the owner to navigate the code.
