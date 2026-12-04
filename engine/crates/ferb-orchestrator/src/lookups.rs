//! The planner's read-only lookups (supervisor.py `PLANNER_TOOLS`, `PLANNER_SCOPES`): one list for the supervisor,
//! which offers each one that is installed, and for the runtime check, which offers them all (sorted) in its planner
//! call. Here because both crates already depend on this one and neither may depend on the other.
//!
//! decision: ORCH-641, DMN-595, ORCH-663, SENSE-422

/// Python's six, then `about.diagnostics` (DMN-595: FERB's own diagnostics, a Rust addition), in Python's order, then
/// `task.trace` (ORCH-663: a task's trace, the planner's alone), then `device.facts` (SENSE-422: this Mac's facts; the
/// lookup is observe-only, so its exact location is refused there and asked in a task).
pub const PLANNER_TOOLS: [&str; 9] = [
    "memory.read",
    "chat.history",
    "task.evidence",
    "trail.query",
    "trail.days",
    "about.read",
    "about.diagnostics",
    "task.trace",
    "device.facts",
];
pub const PLANNER_SCOPES: [&str; 2] = ["task:read", "trail:read"];

/// The front door's own tools (kb/plans/front-door.md, step 5): its hand-off, control, question and side-entry calls,
/// each taking the matching part of the planner's answer form and checked by the supervisor's own checks
/// (`Inner::front_call`); `chat.save_login` (GATE-629) and `chat.save_secret` (GATE-634) open FERB's hidden input to
/// save a login or a secret under the owner's own name when the message's turn ends; `chat.show_secret` (GATE-634)
/// posts a card that shows a saved secret to the owner once he unlocks it. Offered beside the lookups only to the front door's grant; sorted.
///
/// decision: ORCH-735, ORCH-736, GATE-629, GATE-634
pub const FRONT_TOOLS: [&str; 9] = [
    "chat.ask",
    "chat.control_task",
    "chat.dispatch_task",
    "chat.remember",
    "chat.save_login",
    "chat.save_secret",
    "chat.schedule",
    "chat.set_reminder",
    "chat.show_secret",
];
/// The front door's write scope, beside [`PLANNER_SCOPES`]: its grant may call [`FRONT_TOOLS`].
pub const FRONT_SCOPES: [&str; 1] = ["chat:act"];

/// The quick actions and reads the front door does itself, in its own turn, with no task (owner 2026-11-30, "all
/// possible"): copying to the clipboard, the running apps, one window's text or picture, the browsers' tabs and
/// profiles, what FERB learned about him; and (ORCH-778, round 2) reading, writing, moving and trashing files, opening
/// an app, a file or a link, a browser tab's media; (T-1361) media keys, the volume, Do Not Disturb, reading the
/// clipboard and showing a file in Finder. None of them can ask him anything; a call that would ask or wait is refused
/// back with a hand-off to a task (the gateway's quick grants). Sorted.
///
/// decision: ORCH-776
pub const FRONT_DIRECT: [&str; 26] = [
    "browser.media",
    "browser.open",
    "browser.profiles",
    "browser.tabs",
    "browser.use_tab",
    "fs.copy",
    "fs.disk_usage",
    "fs.edit",
    "fs.list",
    "fs.look",
    "fs.move",
    "fs.read",
    "fs.trash",
    "fs.write",
    "mac.apps",
    "mac.clipboard",
    "mac.clipboard_read",
    "mac.focus",
    "mac.media",
    "mac.open",
    "mac.reveal",
    "mac.screenshot",
    "mac.snapshot",
    "mac.volume",
    "memory.learned",
    // ORCH-815: one image for the owner's eyes, in the front door's reply or on its question
    "owner.show_image",
];
/// Those of [`FRONT_DIRECT`] that change something: one done in a run that then fails is never done again by the
/// planner's fallback (ORCH-740 is for a run that did nothing).
pub const FRONT_ACTING: [&str; 13] = [
    "browser.media",
    "browser.open",
    "fs.copy",
    "fs.edit",
    "fs.move",
    "fs.trash",
    "fs.write",
    "mac.clipboard",
    "mac.focus",
    "mac.media",
    "mac.open",
    "mac.reveal",
    "mac.volume",
];
/// [`FRONT_DIRECT`]'s scopes, beside [`FRONT_SCOPES`] on the front door's grant only.
pub const FRONT_DIRECT_SCOPES: [&str; 7] = [
    "browser:act",
    "browser:read",
    "fs:read",
    "fs:write",
    "mac:act",
    "mac:read",
    "screen",
];
