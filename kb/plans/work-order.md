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

## 1. The prompt audit's fixes (owner: "lets do all", 2026-11-30): built, in the next push (ORCH-777, PRM-397)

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

## 2. Front door round 2 (T-1361, ORCH-776: "all possible")

First F1 (the sink rule sees what the front door was shown) and F3 (what it opens is handed over, borrowed tabs
released), and telling a restarted turn what its quick action already did. Then files (fs.*), opening apps, files and
links (mac.open, browser.open), media in a tab (browser.media). Then new small tools: media keys, volume, Do Not
Disturb, clipboard read, Finder reveal.

## 3. T-1356: a sender identity on every message (DMN-624)

XPC with the code signature checked on every message for FERB.app and the secrets helper; a handed channel for the
phone-link helper; the power helper keeps today's check; a Mac where re-registering would ask for approval again keeps
the socket and says so.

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
