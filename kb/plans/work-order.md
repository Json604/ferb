# Plan: the order of work from 2026-11-30

Status: the owner asked for this list on 2026-11-30 ("make a list so you remember correctly the order"). It records
the order agreed in that conversation; each item's what and why is in its task or decision. Update it as items land
(a finished item is struck from here in the commit that finishes it).

## 0. Done 2026-12-03: terminal sessions on the phone (HAND-730, HAND-731, PHN-857, PHN-858; journal 349-351),
passed live on the Mac and the moto (LIVE-1261); the live probe's second round of fixes (journal 352).
Dropped by the owner on 2026-12-02: the Codex CLI discussion ("its just unsolvable") and the Yes/No card kept open
(ORCH-801, T-1365).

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

## 4. The prompt restructure (owner: yes, with the agent's two conditions) — done 2026-12-02 (PRM-398, journal 344)

One prompt at a time: concierge.md, architect.md, worker.md, verifier.md, then the rest. For each: the list of the
owner's active prompt decisions mapped to their new lines, shown to him before it lands; then old and new replayed on
about 30 of his recent messages on the same model (the real-model trials harness, engine/trials, TEST-517..520), the
choices, needless questions and speed compared; it replaces the old only when it is at least as good.

## 4b. Done 2026-12-02: no dumb refusals (journal 345-348)
A day with no time is asked (ORCH-787); a ready program never answers without FERB's tools (RUN-505); every front-door
call dry-run at the call and code's text kept from the owner (ORCH-788, ORCH-789); the planner's lost rules on the front
door (PRM-401, PRM-403); times as said, the next 15th, repeating reminders that only remind, a plan broken after repair
as one worker, a login for a service under his words, the front door's profile reading (ORCH-794..799, GATE-637,
HAND-729, PRM-402). Live: LIVE-1253..1259.

## Waiting on evidence (not scheduled)

- T-1339: Claude's doubled answer, once the relay records a case.
- T-1341: every runtime's streaming, measured live.
- T-1357: the identity tests' launch stall (cause unknown; one shared helper made it worse; no launch-heavy
  experiments on the owner's Mac).

## Waiting on the owner

- T-1243: an iPhone to connect for the real-device checks (which one?).
- Questions: T-1067 (which claims code checks against records), T-1068 (the real-task test plan), T-1268 (how old the
  phone's unlock may be), T-1020 (the helper reporting the Keychain's error).
- Live checks on the installed build: LIVE-1220..1260 (the newest, 2026-12-02/03: 1253-1260).

## Later (the owner put off)

T-1327 and T-1247 (the push sender for closed-app
notifications), T-1350 (a profile hint). Dropped: T-1269 (APP-1155).

## After the release, to discuss with the owner (owner, 2026-12-03)
- How FERB learns by doing (T-1368): what it keeps from each task, when it reuses it, and what he sees of it.
- Proactiveness: check-ins from what he's doing (T-1280) and reusing the paused import and session tracking (T-1325).
- Memory import run by a free, small, open-source model ("memory import by a free small opensource model like
  sentient OS", owner 2026-12-03), and how FERB learns from his tasks and usage.
- Snapshots again, only when he says yes: the question shows how many FERB's snapshots there are and how much
  space they take, all worked out by code (owner, 2026-12-03; FERB takes none now, HAND-726).
- A busy Mac: a warning that FERB's replies will be slower while the Mac is under heavy load, or a choice to turn off
  what leans on the Mac's resources (screenshots and the like) (owner, 2026-12-03).
- A warm browser profile the front door can search the web in for better answers, using any profile that's open
  (owner, 2026-12-03). Today the front door has no web search; anything on the web goes to a task.

## Last, in this order

1. T-1098: an independent full-device security audit, live.
2. T-508: the owner's live checks on a fresh install.
3. T-509: the docs cleanup, after he reviews each moved document.
4. T-1097: a way for the owner to navigate the code.
