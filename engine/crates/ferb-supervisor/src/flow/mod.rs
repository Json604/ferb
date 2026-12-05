//! The supervisor's flows (supervisor.py:1097 `Supervisor`), the forward path: a chat message from its arrival to its
//! result. [`turn`] takes a message in and has the planner decide (`send`, `_turn`, `_intake`, `_decide`,
//! `_supervise`, `_route`, `_exit`, `_record_reply`, `_start`); [`tree`] runs a task (`run_tree`, `_execute`,
//! `_execute_plan`, `_finish_tree`, `_final`, the plan event and the step states); [`attempt`] is one task's or
//! step's attempt loop (`_worker`, `_judge`, `_next`, `verify`, `_verifier`, `_check`, the findings round, `_context`);
//! [`host`] is what the worker reads of the supervisor (ferb-worker's `WorkerHost`); [`chat`] is the daemon's
//! `chat.send` (ack first, the turn's events stamped, the task's result recorded).
//!
//! What another part owns comes in through [`Daemon`] (the gateway's reads, the environment, the desktop, the browser,
//! memory, schedules, the change records, the literal checks) and ferb-worker's runtime factory. The store is FERB's
//! SQLite database, written through ferb-orchestrator's stores as Python writes it.
//!
//! Control and recovery are in [`control`], [`owner_wait`], [`restart`] (the shutdown's suspension, the restart's
//! recovery and resume) and [`scheduled`] (a schedule's run); a schedule made or changed from chat in
//! [`schedules_chat`]; the daemon's seams for the supervisor in `daemon_seams` (feature `daemon`).
//!
//! Also: the running summary's fold ([`fold`]), several asks and their card ([`card`]), an answer routed to an open
//! question and a worker's question routed by the orchestrator ([`answer`]), the memory and forget side entries
//! ([`memory_side`]), earlier results ([`results`]), loops ([`loops`]: the round, pacing, pause and stop, statuses,
//! waking on events); in [`tree`] the ask and wait steps, `notify_plan_event`, `owner_stopped_part`; in [`attempt`]
//! the checker's runtime trouble and the findings round on a not-done reason; in [`turn`] the planner's last call and
//! `_unbacked_parts`; in [`scheduled`] `mention_paused`; in [`steps`] `preview_status`.
//!
//! Also: delegated conversations and their changes ([`conversations`]), a big job's plan statement and its standing
//! scope, restated by a correction ([`standing`]), a task given to FERB browsing as the owner ([`browse`]), the intro's
//! preview ([`preview`]), the attention check ([`attention`]); in [`turn`] the front window at send, `_by_window`,
//! the image-refused rerun and the plan's inventory; in [`tree`] the start-of-task screenshot.
//!
//! Answering [`crate::NotPorted`] still: the memory and schedules side entries where the daemon gives no port (intended
//! guards), and `Supervisor::preview` / `Supervisor::route_question`, kept with their earlier signatures (the ported
//! paths are [`Supervisor::preview_events`] and `route_worker_question`).

pub mod answer;
pub mod attempt;
pub mod attention;
pub mod browse;
pub mod card;
pub mod card_facts;
pub mod carry_on;
pub mod chat;
// stage 2: the chat as entries, projected from the frames and events (entries) and kept (chat_log)
pub mod chat_log;
pub mod conversations;
pub mod data_delete;
pub mod data_rpc;
pub mod entries;
pub mod entries_rpc;
pub mod fold;
/// History on the Mac: what a task shows, its thing and sites, and the search (APP-1182, APP-1183).
pub mod history;
pub mod host;
pub mod library;
pub mod loops;
pub mod memory_side;
pub mod store;
pub mod stuck_waits;
// the temporary chat: held in memory, no prior context, nothing kept (ORCH-699)
pub mod temporary;
pub mod tree;
pub mod turn;
// control and recovery: stop, pause, steer and resume of running work; the stop RPCs; waits for the owner, the
// check-in and service-down; restart recovery; scheduled runs
pub mod control;
pub mod owner_wait;
pub mod preview;
pub mod restart;
pub mod results;
pub mod scheduled;
// the forward path's joins to the daemon: the gateway's observer (`_Watch`), the chat RPCs (areas/chat.py)
pub mod chat_rpc;
#[cfg(feature = "daemon")]
pub mod daemon_seams;
pub mod schedules_chat;
pub mod side;
pub mod standing;
pub mod steps;
pub mod trail;
pub mod watch;

use std::collections::{BTreeSet, HashMap};
use std::sync::{Arc, Mutex, MutexGuard, OnceLock, Weak};

use ferb_clock::clock::ZonedClock;
use ferb_context::assemble::{Assembly, ContextBlock};
use ferb_context::prompts::PromptRoot;
use ferb_context::tokens::Tokenizer;
use ferb_core::interfaces::IdSource;
use ferb_core::types::{ModelImage, Outcome, Task};
use ferb_orchestrator::models::{Condition, TaskSpec};
use ferb_orchestrator::ports::{BoxFuture, Policy};
use ferb_orchestrator::steering::Steering;
use ferb_orchestrator::verify::ConditionResult;
use ferb_sanitize::Redactor;
use ferb_store::Db;
use ferb_worker::ports::{Grant, ModelRuntime};
use ferb_worker::{Runs, Worker};
use serde_json::{Map, Value};
use tokio::sync::mpsc;

use crate::NotPorted;

/// A turn's or a tree's stream of events (the daemon's `chat.send` stamps each as it queues it).
pub type Emit = mpsc::UnboundedSender<Value>;

/// A change record a step's checker reads (ferb/act/fs/changes.py `Change`, as `_changed_files` reads it).
#[derive(Clone, Debug, PartialEq)]
pub struct Change {
    pub path: String,
    /// "new", "modified", "removed", "renamed".
    pub what: String,
    pub source: Option<String>,
    /// FERB may read its content now (a record and a look), else a fact only.
    pub content: bool,
    /// A call of the step named it exactly.
    pub named: bool,
    /// `store.describe(change)`: its redacted diff as the checker sees it.
    pub text: String,
}

/// What a planner turn's environment read gave (`EnvironmentPort.environment(words)`).
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Environment {
    pub stable: String,
    pub live: String,
}

/// Everything the supervisor reads from, or hands to, another part of FERB (supervisor.py's `__init__` arguments:
/// the gateway, `ExecutionState`, `RunTokens`, the ports). Each method names the Python call it stands for.
pub trait Daemon: Send + Sync {
    // --- the gateway (ferb/daemon/gateway.py) ---
    /// `gateway.caps`: the registered tool names, registry order.
    fn tool_names(&self) -> Vec<String>;
    /// `set().union(*(c.scopes for c in gateway.caps.values()))`.
    fn all_scopes(&self) -> BTreeSet<String>;
    /// `observes(gateway.caps.get(tool))`: whether a tool only observes.
    fn observes(&self, tool: &str) -> bool;
    /// A tool offered only to a run whose token names it (a tool's `named_only` fact): a temporary chat's token lists
    /// the tools it keeps and must not name these (ORCH-699). False by default.
    fn named_only(&self, _tool: &str) -> bool {
        false
    }
    /// ORCH-654: whether a not-done report from an attempt that neither acted nor changed a file still gets its
    /// check. FERB skips that check (false); a replay of a Python recording, whose checker ran on every report, says
    /// true (the named difference: those recordings keep their checks).
    fn checks_unacted_not_done(&self) -> bool {
        false
    }
    /// ORCH-671: whether a checker's met on an outward condition of a step that acted on a page or an app needs a look
    /// of its own at that tab, app or site after the step's last action (true). A replay of a Python recording, whose
    /// scripted checkers judged without that rule, says false (the named difference).
    fn fresh_look_rule(&self) -> bool {
        true
    }
    /// ORCH-694: whether the check runs as the owner chose on 2026-11-23 (true): code's own look at the place of the
    /// step's last action and no rerun, at most CHECK_CALLS calls of its own (ORCH-696), and a not-done report after
    /// acting routed by one call without tools (ORCH-697). A replay of a Python recording, whose checker was rerun and
    /// judged every report, says false (the named difference).
    fn lean_check(&self) -> bool {
        true
    }
    /// ORCH-757: whether the owner's check reads the middle path (each run's newest look per place and what the answer
    /// cites in full, the rest one line each, the calls first and the live facts last). True here and in the tests;
    /// the real daemon keeps it off until a replay on a real model shows the checker still catches what it caught
    /// (owner 2026-11-28: faster only if the work doesn't get worse).
    fn check_middle_path(&self) -> bool {
        true
    }
    /// ORCH-760 (ORCH-719 item 4): whether a worker run whose conversation passes the size is ended and its attempt
    /// goes on in a fresh run with a hand-off note code builds (ferb-worker `WorkerConfig::fresh_run`). True here and
    /// in the tests; the real daemon keeps it off until a replay on a real model shows the work holds (owner
    /// 2026-11-28: faster only if the work doesn't get worse).
    fn fresh_run(&self) -> bool {
        true
    }
    /// ORCH-760: the size at which a worker run is ended for a fresh one, in place of the owner's threshold (ferb-worker
    /// `WorkerConfig::fresh_at`); None here and in FERB.app. Only the real-model trials lower it (engine/trials/).
    fn fresh_at(&self) -> Option<i64> {
        None
    }
    /// ORCH-760: the hand-off note's size in o200k tokens: the owner's 1,500 here and in FERB.app
    /// (`ferb_worker::fresh_run::NOTE_TOKENS`); the real-model trials compare other sizes (engine/trials/).
    fn note_tokens(&self) -> usize {
        ferb_worker::fresh_run::NOTE_TOKENS
    }
    /// GATE-609: whether the words typed in a safety check's box are read by the planner for the sites they name
    /// (true). A replay of a Python recording, whose card replies reached the task with no planner call, says false
    /// (the named difference).
    fn reads_card_replies(&self) -> bool {
        true
    }
    /// ORCH-719, ORCH-724, ORCH-725: whether the planner's context is bounded as the owner's design keeps it (true): at
    /// most 40 exchanges and 20k tokens of the chat word for word whatever the summary did, what that leaves out folded
    /// too, no line of the entries' ages, and the latest result's block only when the conversation doesn't show it. A
    /// replay of a Python recording, whose planner read the whole chat with both blocks, says false (the named
    /// difference); every test of these bounds runs with it on.
    fn bounded_planner(&self) -> bool {
        true
    }
    /// ORCH-731 (front door step 2a): whether a call with no task tree hands back its answer before its program has
    /// closed (true; ferb-worker `WorkerConfig::answer_before_close`). A replay of a Python recording, whose records
    /// show every close before the answer was used, says false (the named difference).
    fn answer_before_close(&self) -> bool {
        true
    }
    /// ORCH-735 (front door step 5): whether a chat turn is decided by the front door (a plain reply and typed
    /// tool calls, each checked by today's checks as it is made, `Inner::front_call`) in place of the planner's answer
    /// form and its repair round. False until ferbd turns it on once the recorded chats' replay through it passes;
    /// every replay of a Python recording keeps it off.
    fn front_door(&self) -> bool {
        false
    }
    /// `getattr(gateway.caps.get(tool), "reads_content", False)`.
    fn reads_content(&self, tool: &str) -> bool;
    /// `gateway.tools_for(grant)`: the rows `{name, description, input_schema}`.
    fn tools_for(&self, grant: &Grant) -> Vec<Value>;
    /// `tokens.issue(...)` (auth.py `RunTokens`); `tools`/`max_calls` for the planner's lookups.
    #[allow(clippy::too_many_arguments)] // auth.py's own arguments
    fn issue_token(
        &self,
        task_id: &str,
        worker_id: &str,
        scopes: &BTreeSet<String>,
        identity: &str,
        ttl_s: f64,
        observe_only: bool,
        tools: Option<&[String]>,
        max_calls: Option<usize>,
    ) -> String;
    /// `tokens.validate(token)`: its grant, or None (`AuthError`).
    fn validate_token(&self, token: &str) -> Option<Grant>;
    fn revoke_worker(&self, worker_id: &str);
    fn forget_calls(&self, worker_id: &str);
    /// ORCH-753 `gateway.looks_reset(worker_id)`: the run's memory was compacted; its next looks are sent whole.
    fn looks_reset(&self, _worker_id: &str) {}
    fn calls_refused(&self, watch_id: &str) -> u64;
    /// ORCH-691 `gateway.stuck(watch_id)`: the guard's stop for this run in plain words, once; None while it may
    /// go on.
    fn stuck(&self, _watch_id: &str) -> Option<String> {
        None
    }
    /// ORCH-691 `gateway.take_stuck(task_id)`: the guard stopped this step's attempt (read once per check).
    fn take_stuck(&self, _task_id: &str) -> bool {
        false
    }
    /// ORCH-691 `gateway.keep_trying(task_id)`: the owner said "keep trying": the step's counts start again.
    fn keep_trying(&self, _task_id: &str) {}
    /// ORCH-760 `gateway.calls_run(worker_id)`: the tool calls this run made that the gateway admitted.
    fn calls_run(&self, _worker_id: &str) -> u64 {
        0
    }
    /// ORCH-760 `gateway.run_holds(ids)`: one of these tasks has a call running, a question pending or a hidden
    /// answer not yet taken.
    fn run_holds(&self, _ids: &BTreeSet<String>) -> bool {
        false
    }
    fn lookups_made(&self, holder: &str) -> usize;
    fn initial_image_given(&self, task_id: &str);
    /// `gateway.ledger.unresolved(root)`.
    fn unresolved(&self, root: &str) -> Vec<Map<String, Value>>;
    /// `gateway.forget_tasks(ids)`.
    fn forget_tasks(&self, ids: &BTreeSet<String>);
    /// `gateway.task_folders[tree] = folders` (None: `pop`).
    fn task_folders(&self, tree_id: &str, folders: Option<&[String]>);
    /// `gateway.destinations.from_words(words)` recorded as named (SQ6).
    fn record_named(&self, words: &str, request_id: &str);
    /// `gateway.standing.revoke(tree_id)`.
    fn standing_revoke(&self, tree_id: &str);
    /// `gateway.standing.scopes(tree_id)` as dumped.
    fn standing_scopes(&self, tree_id: &str) -> Vec<Value>;
    /// `state.requests.record(Request(...))` (the gateway's `ExecutionState`).
    fn record_request(&self, request: &Request);
    /// `state.requests.get(request_id)`.
    fn request(&self, request_id: &str) -> Request;
    /// `state.forget_request(request_id)`.
    fn forget_request(&self, request_id: &str);
    /// `request_id in state.approvals.unattended`.
    fn unattended(&self, request_id: &str) -> bool;
    /// `state.approvals.pending()` as the planner's questions block reads them.
    fn pending_questions(&self) -> Vec<crate::planner::OpenQuestion>;

    // --- the environment (EnvironmentPort) and the facts every role reads ---
    /// `environment(words)`.
    fn environment<'a>(&'a self, words: &'a str) -> BoxFuture<'a, Environment>;
    /// `live_facts(last_runs=..., owner_state=...)` (the planner's).
    fn live_facts(&self, last_runs: bool, owner_state: bool) -> String;
    /// What `_system` reads as it assembles a role's instructions: `facts()`, `live_facts()` when `live`,
    /// `availability().text`, `identity_context()` and both catalogs. decision: ORCH-699 — `fresh` (a temporary
    /// chat's call): nothing of what FERB knows about the owner: no Tier 1 profile, no fact taken from memory (what a
    /// phrase of the owner's means), and live facts without the owner's schedules, reminders and timers.
    fn system_inputs(&self, live: bool, fresh: bool) -> crate::prompts::SystemInputs;
    /// `availability().text` (the checker's report). supervisor.py:1270 `_default_availability` (every registered
    /// scope, no problems) is only the Python tests' stand-in for it; the daemon's is ferb-daemon's environment.
    fn availability(&self) -> String;
    fn worker_types(&self) -> Vec<String>;
    /// `signals()`: when the owner was last active, the last trail event.
    fn signals(&self) -> (Option<ferb_clock::py::Time>, Option<ferb_clock::py::Time>);
    /// `relevant_context(words)`.
    fn relevant_context(&self, words: &str) -> crate::worker_context::Activity;
    fn apps(&self) -> Vec<(String, String)>;
    fn running_apps(&self) -> Vec<(String, String, i64)>;
    fn shell_process(&self, id: &str) -> Option<Map<String, Value>>;
    fn runtime_account(&self, runtime: &str, account: &str);
    /// RUN-474: `role` is pointed at `runtime` the way Settings → AI points it (`runtimes.use` with that one
    /// role): the owner's tap on an offer of another service when the plan lacks the model. Err: why it wasn't.
    fn use_runtime<'a>(
        &'a self,
        _runtime: &'a str,
        _role: &'a str,
    ) -> BoxFuture<'a, Result<(), String>> {
        Box::pin(async { Err("no runtimes here to switch".to_string()) })
    }
    fn on_violation(&self, runtime: &str, text: &str);
    fn has_route(&self) -> Option<bool>;

    // --- memory (MemoryPort) ---
    fn identity_pending(&self) -> String;
    fn settle(&self) -> BoxFuture<'_, ()>;
    /// `memory_push(query, targets)`: the ranked blocks a worker is given.
    fn memory_push<'a>(
        &'a self,
        query: &'a str,
        targets: &'a str,
    ) -> BoxFuture<'a, Vec<ContextBlock>>;
    fn on_episode<'a>(&'a self, tree_id: &'a str) -> BoxFuture<'a, ()>;
    /// `on_episode` with how it ended (supervisor.py:4980 `_capture_after_outcome` journals a refusal at shutdown,
    /// `Deferred`, as `memory.episode_deferred` and anything else the hook raised as `memory.episode_hook_failed`).
    /// The default runs `on_episode`, which reports neither.
    fn capture_episode<'a>(&'a self, tree_id: &'a str) -> BoxFuture<'a, Result<(), EpisodeFault>> {
        Box::pin(async move {
            self.on_episode(tree_id).await;
            Ok(())
        })
    }

    // --- schedules (SchedulePort) ---
    fn last_run_origins(&self) -> BTreeSet<String>;

    // --- the desktop (DesktopPort) and the resources a task holds ---
    fn on_task_start<'a>(&'a self, tree_id: &'a str) -> BoxFuture<'a, ()>;
    fn on_task_finish<'a>(&'a self, tree_id: &'a str) -> BoxFuture<'a, ()>;
    fn disturbance_context(&self, tree_id: &str) -> String;
    /// `on_task_end(tid)` watched by the disturbance sentinel (`_end_task`): what the release closed or left.
    fn on_task_end<'a>(&'a self, task_id: &'a str, span_id: &'a str) -> BoxFuture<'a, Vec<Value>>;
    /// `changes.changes(task, tree)` described (`_changed_files`); None when there is no change store.
    fn changes(&self, task_id: &str, tree_id: &str) -> Option<Result<Vec<Change>, String>>;
    /// The untrusted roots (downloads), resolved.
    fn untrusted_roots(&self) -> Vec<String>;

    // --- the browser (BrowserPort) ---
    fn browser_context(&self, task_id: &str) -> String;
    fn task_tabs(&self, task_id: &str) -> Vec<Value>;
    fn keep_tabs_open(&self, task_id: &str);

    // --- the literal checks (verify.py `Checks`) ---
    fn code_checkable(&self, condition: &Condition, task_id: &str) -> bool;
    fn code_check<'a>(
        &'a self,
        index: i64,
        condition: &'a Condition,
        task_id: &'a str,
    ) -> BoxFuture<'a, ConditionResult>;
    fn declined(&self, index: i64, condition: &Condition, task_id: &str)
        -> Option<ConditionResult>;

    // --- records other parts own ---
    /// policy/sites.py `sites_contacted(tree)`.
    fn sites_contacted(&self, tree_id: &str) -> Vec<String>;
    /// GATE-593: the gateway's lines naming every site that received one of the owner's files under the owner's "Send to
    /// every site in this task" in this tree (`Gateway::file_sent_lines`). None by default.
    fn file_sent_lines(&self, _tree_id: &str) -> Vec<String> {
        Vec::new()
    }
    /// `_schedule_label(schedule_id)`: its name, else its instruction's first clause; the id when unknown.
    fn schedule_label(&self, schedule_id: &str) -> String;
    /// launched.py `left_running(records)`: code's line for each app a task launched and left running.
    fn left_running(&self, resources: &[Value]) -> Vec<String>;
    /// cards.py `payments(tree)` + `sends(tree)`.
    fn ran_cards(&self, tree_id: &str) -> Vec<Value>;
    /// ORCH-821: the picture cards a task tree's work, or the front door's turn (its own task), showed for its reply
    /// (`owner.show_image`). None by default.
    fn shown_cards(&self, _tree_id: &str) -> Vec<Value> {
        Vec::new()
    }
    /// A plan step's notes file (`atomic_text` under the workspace's task-notes folder), its protection checked.
    fn write_notes(&self, path: &str, text: &str) -> Result<(), String>;
    /// The front window captured at send (L12), once awaited.
    fn front_window<'a>(&'a self, request_id: &'a str) -> BoxFuture<'a, Option<FrontSeen>>;
    /// The front window captured at send (L12), awaited (the planner waits at most FRONT_WINDOW_WAIT_S for it,
    /// DMN-520): the window with its redacted screenshot, None when nothing was captured, Err(the exception's class)
    /// when the capture failed. `picture` false (SENSE-432: a message sent from the phone): the window's facts only,
    /// no picture is taken, its withheld reason said. By default the earlier [`Daemon::front_window`]'s answer.
    fn front_window_capture<'a>(
        &'a self,
        request_id: &'a str,
        picture: bool,
    ) -> BoxFuture<'a, Result<Option<FrontCapture>, String>> {
        Box::pin(async move {
            Ok(self
                .front_window(request_id)
                .await
                .map(|f| FrontCapture::of(f, picture)))
        })
    }
    /// areas/chat.py:355: `chat.send` captures the owner's front window as each message arrives (`self.front_window
    /// is not None`). False: no capture here (the planner never waits for one).
    fn captures_at_send(&self) -> bool {
        false
    }

    // --- the runtime factory ---
    /// `make_runtime(role, mode=..., tool_names=..., schema=..., effort=...)`.
    fn make_runtime(
        &self,
        role: &str,
        mode: &str,
        tool_names: &[String],
        schema: &Value,
        effort: Option<&str>,
    ) -> Result<Arc<dyn ModelRuntime>, ferb_worker::Error>;

    // --- the bus ---
    fn publish(&self, topic: &str, data: Value);

    // --- control and recovery (control.rs, owner_wait.rs, restart.rs, scheduled.rs) ---
    /// `gateway.cancel_tasks(ids)`: a stop; these tasks' calls in flight end and they may call no tool again.
    fn cancel_tasks(&self, _ids: &BTreeSet<String>) {}
    /// `gateway.interrupt_tasks(ids)`: a pause; their calls in flight end, and they may call again once resumed.
    fn interrupt_tasks(&self, _ids: &BTreeSet<String>) {}
    /// `gateway.in_flight(ids)`: one of these tasks' tool calls is still running.
    fn in_flight(&self, _ids: &BTreeSet<String>) -> bool {
        false
    }
    /// `gateway.hold_poll_s`: how often a wait for the owner looks at its question.
    fn hold_poll_s(&self) -> f64 {
        0.2
    }
    /// `state.stopped`: the global stop is engaged (a scheduled run doesn't start, a restart doesn't resume).
    fn stopped(&self) -> bool {
        false
    }
    /// `state.approvals`: the gateway's questions for the owner (None: no question can be asked here).
    fn questions(&self) -> Option<Arc<dyn owner_wait::Questions>> {
        None
    }
    /// `state.approvals.unattended.add(request_id)`: nobody is at chat for this request (a scheduled run).
    fn set_unattended(&self, _request_id: &str) {}
    /// ORCH-776: the front door's grant task is quick (its actions never ask or wait), or no longer.
    fn set_quick(&self, _task_id: &str, _on: bool) {}
    /// `standing.scopes(tree_id)` held in force for a resumed tree, and `_withdraw_lapsed` (a schedule's grant).
    fn withdraw_lapsed(&self, _tree_id: &str) {}
    /// `spans.asked_origins(tree_id)` (a resumed tree's request).
    fn asked_origins(&self, _tree_id: &str) -> BTreeSet<String> {
        BTreeSet::new()
    }
    /// `gateway.reopen_noes(tree_id, request_id, source)`: the owner's own new message carrying a task on reopens
    /// each No recorded in its tree before it (L11 round 4).
    fn reopen_noes(&self, _tree_id: &str, _request_id: &str, _source: &str) {}
    /// `_grant_in_force(approval_id)`: a schedule's grant (`schedule:<id>`) holds only while that schedule may still
    /// run with it (D30).
    fn grant_in_force(&self, _approval_id: &str) -> bool {
        true
    }
    /// `standing.grant(tree_id, scopes, approval_id)`.
    fn standing_grant(&self, _tree_id: &str, _scopes: &[Value], _approval_id: &str) {}
    /// A task resumed after a restart ended (`on_resumed_outcome`, schedules.py `_resumed_outcome`): a scheduled run's
    /// result goes through its schedule's bookkeeping. True when the daemon took it; false: the supervisor records it
    /// as any task's result (`_task_result(event, shown=False)`).
    fn resumed_outcome<'a>(&'a self, _event: &'a Value) -> BoxFuture<'a, bool> {
        Box::pin(async { false })
    }
    /// The schedules port (Python's `SchedulePort`: a schedule made, edited or changed from chat, a reminder
    /// cancelled, the schedules card); None: those side entries are not available here.
    fn schedules_chat(&self) -> Option<Arc<dyn schedules_chat::SchedulesChat>> {
        None
    }
    /// `ledger.mark_unknown_after_restart()`: the intents a restart cut off, now of unknown outcome (restart.rs).
    fn mark_unknown_after_restart(&self) -> Vec<String> {
        Vec::new()
    }

    // --- the forward path's joins (watch.rs, chat.rs) ---
    /// tree.py `TaskTree.add` / `hold`: a task's live record, which the gateway reads for every call of that task
    /// (its request, start, root span and tree). Python shares the one `TaskTree` with the gateway.
    fn task_record(&self, _record: &LiveTask) {}
    /// The live record's root span changed (the worker's span, `task_set_span`).
    fn task_record_span(&self, _task_id: &str, _span_id: &str) {}
    /// tree.py `TaskTree.remove`: the live record is gone.
    fn task_record_removed(&self, _task_id: &str) {}
    /// `bus.subscribe(topics)` for a chat turn (areas/chat.py:360): every event of these topics (a pattern ending in
    /// `.*` takes a prefix) goes to `sink` the moment it is published, as (topic, data) with the redactor's marks
    /// (Python's `Redacted`). None: no bus here. The returned handle unsubscribes when called.
    fn subscribe(&self, _topics: &[&str], _sink: BusSink) -> Option<Unsubscribe> {
        None
    }
    /// `state.approvals.pending()` as the gateway holds them (a chat message's code reply is hidden while one asks
    /// for a code, areas/chat.py `_hide_code_reply`).
    fn approvals(&self) -> Vec<ferb_gateway::questions::Approval> {
        Vec::new()
    }
    /// GATE-604: keep one personal identifier from the owner's own chat message sealed for any site (the owner's
    /// saved secrets, ferb-identity `OwnerSecrets::seal_identifier`): the name it is kept under, or None when it
    /// could not be kept (the message is then only masked, as before). None by default: no store here.
    fn seal_identifier(&self, _kind: &str, _value: &str) -> Option<String> {
        None
    }
    /// GATE-629: the login place the owner's words for a site or an app name, worked out by code (ferb-identity
    /// `owner_secrets::named_place` over this Mac's installed apps), never a model's guess: Ok((the place, the app's
    /// name for an app)), Err: why not, for the front door to fix its call or ask the owner. Refused by default.
    fn login_place(&self, _words: &str) -> Result<(String, Option<String>), String> {
        Err(crate::lines::SAVE_LOGIN_UNAVAILABLE.into())
    }
    /// GATE-629: FERB's hidden input for the owner to type the login `ask` names, opened now and waited on in the
    /// background (the chat goes on); the value goes only to the Keychain (the gateway's `save_secret`) and the
    /// daemon posts the owner's line when it ends. Err: why it couldn't be opened. Refused by default.
    fn save_login(&self, _ask: &SaveLogin) -> Result<(), String> {
        Err(crate::lines::SAVE_LOGIN_UNAVAILABLE.into())
    }
    /// GATE-634: whether the owner has a secret saved as `name` for `place` (a login place, or [`NAMED_PLACE`]), read
    /// from the saved names only, never a value. Err: the names couldn't be read. Refused by default.
    fn secret_saved(&self, _place: &str, _name: &str) -> Result<bool, String> {
        Err(crate::lines::SAVE_LOGIN_UNAVAILABLE.into())
    }

    // --- the paths make_more.py records (fold.rs, card.rs, memory side entries, ...) ---
    /// memory's `settle_identity(why)` (MEM-429): the owner's core profile settles what moved into its block.
    fn settle_identity(&self, _why: &str) {}
    /// `state.approvals.get(id)`: any question of the gateway's or the supervisor's own, pending or not.
    fn approval(&self, id: &str) -> Option<ferb_gateway::questions::Approval> {
        self.approvals().into_iter().find(|a| a.id == id)
    }
    /// `state.approvals.resolve(id, granted, choice=, text=)`: the question as resolved, None when unknown.
    fn resolve_question(
        &self,
        _id: &str,
        _granted: bool,
        _choice: Option<usize>,
        _text: Option<&str>,
    ) -> Option<ferb_gateway::questions::Approval> {
        None
    }
    /// `model_limits(make_runtime("worker:" + worker_type, mode="worker", ...))`: the documented limits of the
    /// runtime a worker of this type runs on, read without starting it (`_worker_room`); None when unknown.
    fn worker_limits(&self, worker_type: &str) -> Option<ferb_core::types::ModelLimits> {
        let schema =
            ferb_context::schemas::worker_schema(ferb_context::schemas::WorkerFlags::default());
        self.make_runtime(
            &format!("worker:{worker_type}"),
            "worker",
            &[],
            &schema,
            None,
        )
        .ok()
        .and_then(|rt| rt.limits().ok())
    }
    /// `state.approvals.supersede(id)` on whichever store holds the question (the gateway's or the supervisor's own):
    /// whether it was pending and is now superseded.
    fn supersede_question(&self, id: &str) -> bool {
        self.questions().is_some_and(|q| q.supersede(id))
    }
    /// The memory port's `remember(items, words, source, sites, elsewhere, about=)`: each item's answer (`receipt`,
    /// `line`, `card`; or `guard` / `refused`). None: no memory port here.
    #[allow(clippy::too_many_arguments)]
    fn remember<'a>(
        &'a self,
        _items: &'a [Value],
        _words: &'a str,
        _source: &'a str,
        _sites: &'a [String],
        _elsewhere: &'a [String],
        _about: &'a str,
    ) -> BoxFuture<'a, Option<Vec<Value>>> {
        Box::pin(async { None })
    }
    /// The memory port's `forget_request(item_id, request_id)`: code's line (a forget asks the owner first, I2). None:
    /// no memory port here.
    fn forget_memory(&self, _item_id: &str, _request_id: &str) -> Option<String> {
        None
    }
    /// decision: ORCH-788 — whether a forget's `item_id` (an id or a card's handle) names something FERB remembers, as
    /// `forget_memory` looks it up (a memory item or a learned card), read without asking anything. None: no memory
    /// port here, or it couldn't be read (the forget is then checked when it applies, as before).
    fn memory_known(&self, _item_id: &str) -> Option<bool> {
        None
    }
    /// The memory port's forget of what FERB learned only from a turn the owner deleted (STORE-426): each memory item
    /// as Memory's Forget forgets it (its sources kept: the turn's are already gone), then the learned cards and what
    /// was derived from them. (memories, cards) forgotten; None: no memory port here.
    fn forget_learned(
        &self,
        _items: &[String],
        _nodes: &[String],
    ) -> Option<Result<(usize, usize), String>> {
        None
    }
    /// The memory port's `question_answered(ap)`: what follows an answered question (e.g. a forget the owner just said
    /// Yes to); "" for nothing.
    fn question_answered(&self, _approval: &ferb_gateway::questions::Approval) -> String {
        String::new()
    }

    // --- loops (loops.rs, L31) ---
    /// The browser drivers' `on_loop_rest(task_id, resting)`: a loop's round starts (false) or ends (true), so the
    /// owner's held tab is FERB's during a round and theirs between rounds. An error is journaled, never fatal.
    fn loop_rest<'a>(
        &'a self,
        _task_id: &'a str,
        _resting: bool,
    ) -> BoxFuture<'a, Result<(), String>> {
        Box::pin(async { Ok(()) })
    }
    /// notify.py `_loop_notice(tree_id, step_id, text, origin)`: a loop's pause or back-off notice in the owner's chat
    /// (`_tell_owner`: an attention notice journaled `chat.notice` and published, a banner while the notch isn't
    /// showing it). An error is journaled, never fatal.
    fn loop_notice<'a>(
        &'a self,
        _tree_id: &'a str,
        _step_id: &'a str,
        _text: &'a str,
        _origin: &'a str,
    ) -> BoxFuture<'a, Result<(), String>> {
        Box::pin(async { Ok(()) })
    }
    /// `gateway.caps.get(tool)` as a probe's checks read it (`probes.refusal`); None: not a FERB tool here.
    fn probe_cap(&self, _tool: &str) -> Option<Arc<dyn ferb_orchestrator::ports::CapFacts>> {
        None
    }
    /// `gateway.probe(RunGrant(task_id, worker_id, scopes, identity, inf, observe_only=True), tool, args, span)`: a
    /// loop's probe read without a model, `{is_error, content, origins}`; Err: the read raised (its words).
    #[allow(clippy::too_many_arguments)]
    fn probe_read<'a>(
        &'a self,
        _task_id: &'a str,
        _worker_id: &'a str,
        _scopes: &'a BTreeSet<String>,
        _identity: &'a str,
        _tool: &'a str,
        _args: &'a Map<String, Value>,
        _span: &'a str,
    ) -> BoxFuture<'a, Result<Value, String>> {
        Box::pin(async { Err("no probe reads here".to_string()) })
    }
    /// `changes.reset(task_id)` (L39): a loop round's check reads only the files this round changed; the paths whose
    /// records couldn't be cleared.
    fn changes_reset(&self, _task_id: &str) -> Vec<String> {
        Vec::new()
    }

    // --- the attention check (attention.rs, L10) ---
    /// supervisor.py:3808 `_memory_blocks(message, focus)`: `ranked_memory_blocks(memory_candidates(message,
    /// focus))`, each block with its origins. None: no memory port (`memory_candidates is None`).
    fn memory_blocks<'a>(
        &'a self,
        _message: &'a str,
        _focus: &'a str,
    ) -> BoxFuture<'a, Option<Vec<crate::history::Sourced>>> {
        Box::pin(async { None })
    }

    // --- the plan's inventory (turn.rs `problems`, ORCH-305, ORCH-625) ---
    /// `roots.protection.fs_denied(path, 'read')`: FERB's protection lists keep this path from being read (a plan's
    /// inputs are walked only where it may read). False: not protected (or no protection here).
    fn read_denied(&self, _path: &str) -> bool {
        false
    }

    // --- where a task FERB runs as itself browses (browse.rs, APP-777) ---
    /// areas/browsers.py `_browsing(attended, request_id)`: `{}` (FERB has its own profile, or nothing to offer),
    /// `{"as_owner": true, "label"}` (the owner's pick), `{"declined": true}`, `{"ask": approval id}` (FERB's one
    /// question, asked now with the owner here) or `{"note"}` (nobody here: it goes on without a browser).
    fn browsing(&self, _attended: bool, _request_id: &str) -> Map<String, Value> {
        Map::new()
    }
    /// ORCH-648: whether the owner's `words` name one of the browser profiles FERB may use for them (its name or its
    /// account's email, as whole words): a task as the owner then browses where those words say, not
    /// in the pick. A fact about values in the owner's words, never their intent.
    fn names_profile(&self, _words: &str) -> bool {
        false
    }
    /// HAND-580: the owner's browser profiles the planner's `profiles` name, each resolved (its folder, name, account
    /// or browser/folder) to one of the owner's own profiles FERB can see, as (browser, folder); a name that resolves
    /// to none or to several is left out (the resolver's ambiguity is never code's to settle).
    fn owner_profiles(&self, _named: &[String]) -> Vec<(String, String)> {
        Vec::new()
    }
    /// HAND-581: the owner's profiles that the owner's own `words` (an answer to the task's question) name: a
    /// profile's name or account email as whole words, or its browser/folder. A fact about values in the owner's
    /// words, never their intent.
    fn profiles_in_words(&self, _words: &str) -> Vec<(String, String)> {
        Vec::new()
    }
    // --- a stated plan's standing scope (standing.rs) ---
    /// The memory port's `typed_behind_memory(request_id)` (areas/schedules.py `_typed_behind_memory`): what the
    /// owner typed behind each active owner-stated memory item, the current request's turn left out: the words a
    /// stated scope's destinations may come from besides the request's own (final review I1). Empty: none here.
    fn typed_behind_memory(&self, _request_id: &str) -> Vec<String> {
        Vec::new()
    }

    // --- delegated conversations (conversations.rs) ---
    /// `gateway.call(RunGrant(task_id, worker_id, scopes, identity, inf, observe_only=True), tool, args)`: a call
    /// FERB itself makes for a task (a conversation turn's read of its thread, `conversation.read`), through the
    /// gateway's whole pipeline: the reply `{content, is_error, ...}`; Err: the call raised (`"<class>: <words>"`).
    #[allow(clippy::too_many_arguments)]
    fn observe_call<'a>(
        &'a self,
        _task_id: &'a str,
        _worker_id: &'a str,
        _scopes: &'a BTreeSet<String>,
        _identity: &'a str,
        _tool: &'a str,
        _args: &'a Map<String, Value>,
    ) -> BoxFuture<'a, Result<Value, String>> {
        Box::pin(async { Err("RuntimeError: no gateway calls here".to_string()) })
    }
}

/// Where a subscribed bus event goes: (topic, data).
pub type BusSink = Arc<dyn Fn(&str, &ferb_sanitize::Py) + Send + Sync>;
/// Leaves the bus.
pub type Unsubscribe = Box<dyn FnOnce() + Send>;

/// A task's live record (tree.py:33 `TaskRecord`) as the gateway reads it.
#[derive(Clone, Debug, PartialEq)]
pub struct LiveTask {
    pub task_id: String,
    pub request_id: String,
    /// When it was added (ISO).
    pub started_at: String,
    /// The task's deadline (ISO), if it has one.
    pub deadline: Option<String>,
    /// Its root span: tool spans hang under it.
    pub span_id: String,
    /// The request's root task.
    pub tree_id: Option<String>,
}

/// What `_screen_at_send` gave a message: its front window facts and its redacted screenshot.
#[derive(Clone, Debug, PartialEq)]
pub struct FrontSeen {
    pub facts: Map<String, Value>,
    pub image: Option<ModelImage>,
    pub origin: String,
}

/// A capture at send as the supervisor reads it: ferb/sense/front_window.py's `FrontWindow` (its facts, evidence row,
/// why it has no screenshot, its masking note, its origin) and its redacted screenshot.
#[derive(Clone, Debug, PartialEq)]
pub struct FrontCapture {
    pub window: crate::planner::FrontWindow,
    pub image: Option<ModelImage>,
}

impl FrontCapture {
    /// A capture from an earlier [`FrontSeen`]: as it was, or (`picture` false, SENSE-432) its facts with no picture
    /// and the phone's withheld reason.
    pub fn of(f: FrontSeen, picture: bool) -> FrontCapture {
        let image = f.image.filter(|_| picture);
        FrontCapture {
            window: crate::planner::FrontWindow {
                facts: f.facts,
                image_ref: image
                    .as_ref()
                    .map(|i| i.reference.clone())
                    .unwrap_or_default(),
                withheld: if picture {
                    String::new()
                } else {
                    crate::words::PHONE_NO_PICTURE.to_string()
                },
                masking: String::new(),
                origin: f.origin,
            },
            image,
        }
    }
}

/// `_screen_at_send`'s answer for one message (supervisor.py:2671): its front window (None: nothing was captured,
/// `missing` says why when known), the screenshot given to the planner, and why it no longer is (`image_withheld`,
/// the image-refused rerun). `said`: the messages a window was sent with, when several were read together
/// (`_by_window`).
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Seen {
    pub front: Option<crate::planner::FrontWindow>,
    pub image: Option<ModelImage>,
    pub missing: Option<String>,
    pub withheld: Option<String>,
    pub said: Vec<String>,
}

impl Seen {
    /// `_window_of`: what makes two captures the same window (its app, title and page; a missing capture: why).
    pub fn window_key(&self) -> Vec<String> {
        match &self.front {
            None => vec!["missing".into(), self.missing.clone().unwrap_or_default()],
            Some(f) => {
                let fact = |k: &str| match f.facts.get(k) {
                    None | Some(Value::Null) => String::new(),
                    Some(v) => ferb_py::value::py_str(v),
                };
                vec![
                    fact("bundle_id"),
                    fact("app"),
                    fact("window_title"),
                    fact("url"),
                ]
            }
        }
    }

    /// The capture as the earlier seam carried it.
    pub fn front_seen(&self) -> Option<FrontSeen> {
        self.front.as_ref().map(|f| FrontSeen {
            facts: f.facts.clone(),
            image: self.image.clone(),
            origin: f.origin.clone(),
        })
    }
}

/// tree.py / state.py `Request`: what the gateway knows of a request.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Request {
    pub request_id: String,
    pub words: String,
    /// (apps, sites, paths, recipients).
    pub targets: [Vec<String>; 4],
    pub payload: String,
    pub asked_origins: BTreeSet<String>,
}

/// What the daemon builds the supervisor from.
pub struct Deps {
    pub db: Arc<Mutex<Db>>,
    pub clock: Arc<dyn ZonedClock>,
    pub ids: Arc<dyn IdSource>,
    pub redactor: Arc<Redactor>,
    pub policy: Arc<dyn Policy>,
    pub daemon: Arc<dyn Daemon>,
    pub prompts: PromptRoot,
    pub tokenizer: Tokenizer,
    pub device_id: String,
    pub workspace: String,
    pub home: String,
    /// The untrusted-data wrapper (`wrap_untrusted`, its id injected in tests).
    pub wrap: Arc<dyn Fn(&str) -> String + Send + Sync>,
    /// `"chat-" + token_hex(6)`'s hex (continuity's new chat ids).
    pub new_chat: Arc<dyn Fn() -> String + Send + Sync>,
    pub stall_s: f64,
    pub heartbeat_poll_s: f64,
    /// The folder a temporary chat's files from a phone are moved into at send (ferb-core `temporary::FILES_FOLDER`
    /// in the account's own temporary folder; a test's own): removed whole when the chat ends and at every start.
    pub temporary_files: std::path::PathBuf,
}

/// ORCH-779: a stop the front door's accepted call already applied: the task, its tree and members then, whether its
/// work had finished, and whether the stop found it running.
#[derive(Clone)]
pub struct EarlyStop {
    pub task_id: String,
    pub tree: Arc<Tree>,
    pub ids: std::collections::BTreeSet<String>,
    pub finished: bool,
    pub was_running: bool,
}

/// One planning turn (supervisor.py:511 `_Turn`), shared while it runs (`_turns`).
#[derive(Default)]
pub struct Turn {
    pub request_id: String,
    pub session: String,
    pub words: String,
    pub payload: String,
    pub own_words: String,
    pub typed: String,
    pub typed_lines: String,
    pub for_model: String,
    pub untrusted: bool,
    /// Its chat.message rows (id, origin, request id), the lead's first.
    pub entries: Vec<store::Entry>,
    pub carried: Vec<store::Entry>,
    pub clarified: String,
    pub open: Option<Start>,
    pub joined: bool,
    pub asked_outside: BTreeSet<String>,
    pub input_paths: Vec<String>,
    pub attached: bool,
    pub message_origin: BTreeSet<String>,
    pub environment: Environment,
    pub screen: Option<FrontSeen>,
    /// `turn.screen`: the lead's (the last captured) message's capture at send, a missing one included.
    pub seen: Option<Seen>,
    /// `turn.screens`: with several messages read together, each window once (`_by_window`).
    pub screens: Vec<Seen>,
    pub turn_origins: BTreeSet<String>,
    /// (labels, text, values) it saw (GATE-519).
    pub shown: Vec<(BTreeSet<String>, String, Option<Value>)>,
    pub exposures: Vec<Map<String, Value>>,
    pub looked: i64,
    pub assembly: Option<Assembly>,
    pub planner_sources: String,
    pub intake_receipts: Vec<String>,
    pub side_lines: Vec<String>,
    pub side_cards: Vec<Value>,
    pub acknowledged: String,
    pub said_first: String,
    pub said_first_cards: Vec<Value>,
    /// ORCH-820: code's "Picking up …" line of a continue that carries an ended task on, for that task's plan event.
    pub picking_up: String,
    pub decided: Option<f64>,
    /// ORCH-732: when this turn's intake began (its `planner.prepare` span's start, the injected monotonic clock).
    pub intake_at: Option<f64>,
    /// ORCH-732: this turn's first text frame's time is recorded (once per turn, on the call that sent it).
    pub first_text_told: bool,
    pub preview: bool,
    /// The planner's pre-call span, open from intake to its first call (ORCH-525).
    pub prepare: Option<turn::Prepare>,
    /// Trees whose Noes this turn reopened (`reopened`, control.rs).
    pub reopened: BTreeSet<String>,
    /// A scheduled run's: what the message that made it carried (L4), its request's origins for the sink rule.
    pub request_origins: BTreeSet<String>,
    /// A scheduled run's previous run that left an answer (`schedule_previous`).
    pub schedule_previous: Option<scheduled::Previous>,
    /// What FERB itself asked this chat about an answer last turn (`_Focus`, answer.rs).
    pub focus: Option<answer::Focus>,
    /// The tree whose question this turn answered (`answered_tree`).
    pub answered_tree: Option<String>,
    /// Trees whose loops this turn's correction wakes (`wake_loops` in `steering.apply`), handed over once the
    /// correction is applied (loops.rs `hand_over`).
    pub wake_after: BTreeSet<String>,
    /// The hand-overs this turn holds: each woken loop's round waits, after its span, until the reply is recorded; so
    /// does the step whose question this turn answered (keyed by its approval id).
    pub held: Vec<(String, Arc<loops::SteerHold>)>,
    /// ORCH-735, ORCH-736: the front door's run of this turn while it runs (the parts its accepted calls made, in call
    /// order); None for the planner's turn and once the run ended.
    pub front: Option<turn::front_door::FrontRun>,
    /// ORCH-743: the front door's hand-off goal while the planner writes its task (its tail says so); None otherwise.
    pub handoff: Option<String>,
    /// ORCH-796: the task the planner wrote last when its plan was rejected after the repair, for the one-worker run.
    pub rejected_task: Option<TaskSpec>,
    /// ORCH-797: what of the owner's message the front door's refused calls asked for and no call took, in his terms.
    pub unapplied: Vec<String>,
    /// ORCH-779: the front door's stop already applied as its call was accepted; the turn's reply still tells it, from
    /// what was true when it stopped.
    pub early_stop: Option<EarlyStop>,
    /// GATE-629: the logins the front door's run accepted to save, opened as the turn's side entries are applied.
    pub save_logins: Vec<SaveLogin>,
    /// GATE-634: the saved secrets the front door's run accepted to show the owner, posted as cards with the turn's
    /// side entries.
    pub show_secrets: Vec<ShowSecret>,
    /// ORCH-771, ORCH-772: the front door's answers to the rest of the message that came with its ending call (redacted
    /// and marked as a reply's words are), said once and first: before the task's plan line in its plan event, else
    /// before the turn's reply, question or failure ("" for none; `Inner::said_first_reply` takes it).
    pub front_reply: String,
    /// Front door step 7: the id the task architect's task has while it is written, which its tree keeps (run_tree);
    /// None otherwise.
    pub planned_task: Option<String>,
    /// Front door step 8: what each conversation tag the planner was shown names.
    pub tags: std::collections::BTreeMap<String, crate::history::Tagged>,
    /// ORCH-765: a chat turn's waiting words while it thinks; None for a scheduled run's turn and a replay.
    pub waiting: Option<Arc<turn::waiting::Waiting>>,
}

impl Turn {
    /// `request_ids`: the turn's request and its messages'.
    pub fn request_ids(&self) -> BTreeSet<String> {
        let mut out: BTreeSet<String> = self.entries.iter().map(|e| e.request_id.clone()).collect();
        out.insert(self.request_id.clone());
        out
    }
}

/// What a chat turn continues (`_Start`): FERB's open question and the request it asked about.
#[derive(Clone, Debug, Default)]
pub struct Start {
    pub pending: String,
    pub asked: String,
    pub payload: String,
    pub asked_outside: BTreeSet<String>,
    pub carried: Vec<store::Entry>,
    pub paths: Vec<String>,
    /// `_answer_focus.pop(session)`: what FERB itself asked this chat about an answer (answer.rs).
    pub focus: Option<answer::Focus>,
}

/// GATE-634: the place of a secret saved under the owner's own name, tied to no site (ferb-identity
/// `owner_secrets::NAMED`; ferbd's composition checks the two agree).
pub const NAMED_PLACE: &str = "named";

/// GATE-634: a saved secret the front door accepted to show the owner: a card in the chat that shows it after his Touch
/// ID or Mac password, or his phone's lock (FERB.app's `secrets.show`); the value never passes through here.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ShowSecret {
    /// A login place ([`Daemon::login_place`]) or [`NAMED_PLACE`].
    pub place: String,
    /// The app's name for an app place.
    pub shown: Option<String>,
    /// The entry's name, as saved.
    pub name: String,
}

/// GATE-629: a login the owner asked the front door to save ([`Daemon::save_login`]): where, under which name, for
/// which message. Never a value.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct SaveLogin {
    /// The login place code worked out ([`Daemon::login_place`]): an HTTPS origin or `app:<bundle id>`, or
    /// [`NAMED_PLACE`] for a secret saved under the owner's own name (GATE-634).
    pub place: String,
    /// The app's name for an app place.
    pub shown: Option<String>,
    /// The entry's name: the owner's words, else "password".
    pub name: String,
    pub request_id: String,
}

/// One task tree or plan step as its attempt loop runs it (supervisor.py:892 `_Tree`): the fields the forward path
/// reads and writes.
#[derive(Default, Clone)]
pub struct TreeState {
    pub spec: Option<TaskSpec>,
    pub outcome: Option<Outcome>,
    pub verification: Vec<ConditionResult>,
    pub stop: String,
    pub prior_task: Option<String>,
    pub reports: Vec<Map<String, Value>>,
    pub resources: Vec<Value>,
    pub cleanup_errors: Vec<String>,
    pub intake_receipts: Vec<String>,
    pub context_sources: HashMap<String, String>,
    pub owner_question: String,
    pub stop_reason: String,
    pub stop_by_code: bool,
    pub stands_unconfirmed: bool,
    /// ORCH-738: the last check's few words naming what it couldn't confirm (redacted), for the unconfirmed line's
    /// bracket; "" for none.
    pub unconfirmed_short: String,
    pub kept_contradicted: bool,
    pub declined: bool,
    /// ORCH-770: this run's plan ended on a step the owner had stopped (cancelled, "stopped by you"): its end is told
    /// as his stop, "Stopped, as you asked.", never as a failure.
    pub plan_owner_stopped: bool,
    pub check_told: String,
    pub checker_judged: BTreeSet<i64>,
    pub check_problem: String,
    pub owner_answer: String,
    pub reason: String,
    /// ORCH-769: the not-done report's one line for the owner ("Couldn't <what>: <why>", redacted, on one line); ""
    /// for a done report or none given.
    pub owner_line: String,
    /// ORCH-769: the check's one line for the owner with the fail that set `stop_reason` from its own reason; "" when
    /// code or the worker gave that reason, or the check wrote none.
    pub fail_line: String,
    pub worker_question: String,
    pub how: String,
    pub confirmed: HashMap<i64, ConditionResult>,
    pub unconfirmed: String,
    pub runtime: String,
    pub runtime_switch: Option<Value>,
    pub input_notes: Vec<Value>,
    pub conversation_proposals: Vec<Value>,
    pub part_updates: Vec<Value>,
    /// ORCH-822: the `things` of this member's last done report.
    pub things: Vec<Value>,
    /// ORCH-831: the memory items this member's last done report said it relied on.
    pub followed: Vec<String>,
    pub answer_settled: bool,
    pub answer_unmarked: String,
    pub watch: bool,
    pub watch_met: Option<bool>,
    pub step_context: String,
    pub parent_goal: String,
    pub required_inputs: Vec<String>,
    pub accepting_updates: bool,
    pub work_done: bool,
    pub side_lines: Vec<String>,
    pub side_cards: Vec<Value>,
    pub said_first: String,
    pub said_first_cards: Vec<Value>,
    /// ORCH-820: the turn's `picking_up`, told once as the plan event's own member.
    pub picking_up: String,
    pub start_block: Option<ContextBlock>,
    pub start_image: Option<ModelImage>,
    pub planner_reads: bool,
    pub unattended_scopes: Option<Vec<Value>>,
    pub schedule_id: Option<String>,
    pub schedule_facts: Map<String, Value>,
    /// The root's: each step's latest live state (ORCH-531).
    pub step_states: Map<String, Value>,
    /// The root's, when the task asks several things (ORCH-319): its card (card.rs).
    pub card: Option<Arc<card::TaskCard>>,
    pub attempt: usize,
    /// The root's: each answer step's tree and each step's tree, as they ran here (ORCH-319, ORCH-627).
    pub answers: Vec<(String, Arc<Tree>)>,
    pub ran: Vec<(String, Arc<Tree>)>,
    pub answering: Option<Arc<Tree>>,
    /// A single task's one step: the outcome its attempt loop returned (`_execute_plan`'s `ran`).
    pub single_ran: Option<Outcome>,
    /// ORCH-579: the request whose reply tells the owner's stop of this task (`stop_told_in`, control.rs).
    pub stop_told_in: String,
    /// ORCH-683, ORCH-689: that request's reply doesn't say this end's words (a restart's first run): the end keeps
    /// them on its own turn (`keeps_words`, control.rs `told_in`).
    pub stop_keeps_words: bool,
    /// ORCH-579 (ORCH-689): an end was composed naming `stop_told_in`'s reply as the one that says it; that
    /// reply then waits for the end and says it, whatever the stop's wait (control.rs).
    pub stop_told_claimed: bool,
    /// The wait a restart asks again as itself (`restored_wait`: a check-in or a runtime switch, owner_wait.rs).
    pub restored_wait: Map<String, Value>,
    /// A restart came during the step's fix round (ORCH-545): what the plan row kept (`restored_fix`).
    pub restored_fix: Map<String, Value>,
    /// A loop round's worker: continue / finished / blocked (L31).
    pub loop_action: Option<String>,
    /// A loop round's probe, as its worker reported it.
    pub probe: Option<ferb_orchestrator::models::Probe>,
    /// A delegated conversation's turn: its worker's action.
    pub conversation_action: Option<String>,
    /// A loop round: what it starts stays the loop's until the loop ends (L31).
    pub hold_resources: bool,
    /// A loop round: its check reads only the calls recorded after this span cursor (a rowid).
    pub calls_since: i64,
    /// A loop round that only looked (`_look_only`): why its model check was skipped (L31).
    pub unchecked: String,
    /// A correction's goal for the tree's own worker (steering.py: `tree.worker.goal = tree.spec.goal`): the Rust
    /// `Task` is fixed, so the corrected goal rides here and [`Tree::worker_task`] reads it.
    pub worker_goal: Option<String>,
    /// A correction's conditions for the tree's own worker (`tree.worker.success_conditions`).
    pub worker_conditions: Option<Vec<String>>,
    /// APP-777: the task browses as the owner (`tree.as_owner`): its worker's identity is the owner's.
    pub as_owner: bool,
    /// HAND-580, HAND-581: the owner's profiles their own words named for this task (planned, said in a later
    /// message, given in an answer to the task's question), as (browser, folder): the browser tools keep the task to
    /// these (and the pick, when `as_owner`). Its worker's identity is the owner's.
    pub profiles: Vec<(String, String)>,
    /// ORCH-652: the latest report's gaps, as the worker named them (condition text, reason).
    pub worker_gaps: Vec<(String, String)>,
    /// ORCH-654: the latest report was a valid not_done report (not a runtime outcome or an unusable one).
    pub reported_not_done: bool,
    /// ORCH-652: the conditions the check accepted as not done (a step's), or every step's (the root's, when its plan
    /// ended): what the owner sees as "Not done:" lines. Empty: no gap.
    pub gaps: Vec<Gap>,
    /// ORCH-679: the step's conditions that were unmet when the step took a retry (the rule's "already retried").
    pub retried: BTreeSet<i64>,
    /// ORCH-679: the owner said "keep trying" to the step's question: it isn't asked again in this step (the 5-attempt
    /// check-in governs).
    pub kept_trying: bool,
    /// ORCH-697: the guard's stop (ORCH-691) was read before a not-done report was routed, so the full check that
    /// runs instead still sees it.
    pub stuck_taken: bool,
    /// The owner said No to (or dismissed) the latest question this tree waited on: a step that then ends waiting on
    /// him has no question he can answer, so the task ends instead (ORCH-783). Set by every wait for the owner
    /// (`wait_for_owner`); an answer or a reply clears it.
    pub question_refused: bool,
}

/// ORCH-652: one stated condition a check accepted as not done, with what code shows the owner.
#[derive(Clone, Debug, PartialEq)]
pub struct Gap {
    /// The condition's index among the step's checked conditions.
    pub index: i64,
    /// The condition in the owner's terms (its owner_text, else its text).
    pub condition: String,
    /// The check's plain reason.
    pub reason: String,
    /// The check's evidence for that condition.
    pub evidence: String,
}

impl Gap {
    /// The record kept in a step's output and the final frame: `{"index", "condition", "reason", "evidence"}`.
    pub fn as_json(&self) -> Value {
        serde_json::json!({"index": self.index, "condition": self.condition, "reason": self.reason,
            "evidence": self.evidence})
    }

    pub fn of_json(v: &Value) -> Option<Gap> {
        let text = |k: &str| v.get(k).and_then(Value::as_str).unwrap_or("").to_string();
        let condition = text("condition");
        (!condition.is_empty()).then(|| Gap {
            index: v.get("index").and_then(Value::as_i64).unwrap_or(-1),
            condition,
            reason: text("reason"),
            evidence: text("evidence"),
        })
    }
}

/// A tree (or a plan step's member tree): its ids, its state and the corrections it shares with its root.
pub struct Tree {
    pub id: String,
    pub worker: Task,
    pub step_id: String,
    pub asks_in_place: bool,
    pub st: Mutex<TreeState>,
    pub steering: Arc<tokio::sync::Mutex<Steering>>,
    pub result_revision: Mutex<usize>,
}

impl Tree {
    pub fn lock(&self) -> MutexGuard<'_, TreeState> {
        self.st.lock().unwrap_or_else(|e| e.into_inner())
    }

    pub fn spec(&self) -> TaskSpec {
        self.lock().spec.clone().expect("a tree's spec")
    }

    /// The tree's worker as Python's mutable `tree.worker` reads now: its goal and conditions after a correction
    /// (steering.py), its identity the owner's once the task browses as the owner (`_browse_as`).
    pub fn worker_task(&self) -> Task {
        let mut task = self.worker.clone();
        let st = self.lock();
        if let Some(goal) = &st.worker_goal {
            task.goal = goal.clone();
        }
        if let Some(conditions) = &st.worker_conditions {
            task.success_conditions = conditions.clone();
        }
        if st.as_owner || !st.profiles.is_empty() {
            task.identity = ferb_core::types::Identity::Owner;
        }
        task
    }
}

/// How an episode capture after a task's outcome ended other than done (`_capture_after_outcome`).
#[derive(Clone, Debug, PartialEq)]
pub enum EpisodeFault {
    /// `Deferred`: FERB is stopping; the hourly pass captures the card again.
    Deferred,
    /// The hook raised: `"<class>: <message>"`.
    Failed(String),
}

/// The supervisor's live state (`_lines`, `_turns`, `_tree_of`, `_step_seq`, the sessions).
#[derive(Default)]
pub struct Live {
    pub lines: HashMap<String, turn::Line>,
    pub turns: HashMap<String, Arc<Mutex<Turn>>>,
    pub tree_of: HashMap<String, Arc<Tree>>,
    pub step_seq: String,
    /// Live task records (tree.py `TaskTree._tasks`): task id -> (tree id, span id).
    pub records: HashMap<String, (String, String)>,
    /// `continuity.lend`: a planner's lookups task -> the chat it reads.
    pub lent: HashMap<String, String>,
    /// The trees whose live line is open now (`_live`'s keys): a bus event about one rides its line (chat.rs).
    pub live_lines: BTreeSet<String>,
    /// ORCH-809: tree id -> the sites its calls have reached so far, in order (trail.rs); gone when the tree ends.
    pub sites_reached: HashMap<String, Vec<String>>,
    /// ORCH-815: request id -> the task its message carries on, from its `chat.send` until its turn decides.
    pub carry_on: HashMap<String, String>,
    /// supervisor.py `_sleeping` (ORCH-598): tree id -> its worker's sleep or wait while it lasts (steps.rs).
    pub sleeping: HashMap<String, Map<String, Value>>,
    /// supervisor.py:1177 `_pauses`: tree id -> its pause, until resumed (owner_wait.rs).
    pub pauses: HashMap<String, Arc<owner_wait::Wait>>,
    /// `_waiting`: tree id -> how many of its steps wait for the owner now.
    pub waiting: HashMap<String, usize>,
    /// `_questions`: tree id -> the question its latest open wait asked.
    pub questions: HashMap<String, String>,
    /// `_suspending`: FERB is shutting down; its trees resume after the restart (restart.rs).
    pub suspending: bool,
    /// `_plan_runs`' keys: the trees whose plan runner runs now.
    pub plan_runs: BTreeSet<String>,
    /// `_summarizing`' keys: the chats whose running summary is being folded now (fold.rs).
    pub summarizing: BTreeSet<String>,
    /// Each running plan's wake (`PlanExecutor.wake`): a wait step's or a loop's look now.
    pub plan_wakes: HashMap<String, Arc<tokio::sync::Notify>>,
    /// `_answer_focus`: chat -> what FERB itself just asked it about an answer (answer.rs).
    pub answer_focus: HashMap<String, answer::Focus>,
    /// `_loops`: tree id -> the wakes of its running loops (loops.rs).
    pub loop_wakes: HashMap<String, Vec<Arc<ferb_orchestrator::loops::Wake>>>,
    /// `_loop_status`: (tree id, step id) -> its last `loop.status`, in the order the loops first reported.
    pub loop_status: Vec<((String, String), Map<String, Value>)>,
    /// `_resting`: loop task ids between rounds (L31).
    pub resting: BTreeSet<String>,
    /// `_answer_checks`: (tree id, step id) -> an answering loop's or conversation's end check of the task's conditions.
    pub answer_checks: Vec<((String, String), Map<String, Value>)>,
    /// tree id -> a correction's hand-over to its resting loop (loops.rs `SteerHold`).
    pub steer_holds: HashMap<String, Arc<loops::SteerHold>>,
    /// approval id -> a chat turn's answer to a waiting step's question, handed over once the turn's reply is recorded
    /// (loops.rs `SteerHold`, answer.rs).
    pub answer_holds: HashMap<String, Arc<loops::SteerHold>>,
    /// `_episode_jobs`: the episode captures after a task's outcome still under way (tree id, job).
    pub episode_jobs: Vec<(String, tokio::task::JoinHandle<()>)>,
    /// `_capture_lock`: one capture at a time, so two never race on the same cards.
    pub capture_lock: Arc<tokio::sync::Mutex<()>>,
    /// ORCH-684 (not Python's): tree id -> the restart under way (the follow-up's request; once the owner's stop
    /// called it off, whether that stop's own reply told it), from the retry's stop until the new run is registered:
    /// one resume per tree.
    pub restarts: HashMap<String, (String, Option<bool>)>,
    /// Front door step 7: task id -> the task architect writing that complex hand-off's task, after the turn answered,
    /// until its tree is registered (or the architect ended without one).
    pub planning: HashMap<String, Arc<turn::architect::Planning>>,
    /// ORCH-783: the ends the start's one pass gave tasks left waiting on the owner with nothing to answer
    /// (`task.result` events), told to the chat's entries after their start-up pass (stuck_waits.rs).
    pub ended_waits: Vec<Value>,
}

/// The supervisor. Cheap to clone; every flow runs on a shared [`Inner`].
#[derive(Clone)]
pub struct Supervisor {
    pub(crate) inner: Arc<Inner>,
}

pub struct Inner {
    pub deps: Deps,
    pub runs: Arc<Runs>,
    pub(crate) worker: OnceLock<Arc<Worker>>,
    pub(crate) live: Mutex<Live>,
    pub(crate) me: Weak<Inner>,
    /// The workers' liveness (guards.py `Activity`, `self.activity`).
    pub(crate) activity: Arc<ferb_orchestrator::guards::Activity>,
    /// The daemon's shutdown has begun (main.py `shutdown`'s drain of the chat turns): every turn and run stops where
    /// it is, as Python's cancellation does (restart.rs).
    pub(crate) shutdown: tokio::sync::watch::Sender<bool>,
    /// The chat turns and resumed runs under way (the daemon's `_turns | _runs`), drained at shutdown.
    pub(crate) jobs: Mutex<Vec<tokio::task::JoinHandle<()>>>,
    /// L34 Phase G (`hold_new_work`): false while an update holds new work.
    pub(crate) work_open: tokio::sync::watch::Sender<bool>,
    /// `self.conversations`: the delegated conversations' one store (conversations.rs).
    pub(crate) conversations: ferb_orchestrator::conversations::ConversationStoreShared,
    /// Stage 2: the chat as entries, kept (chat_log.rs).
    pub chat_log: chat_log::ChatLog,
    /// The temporary chat, held in memory only (temporary.rs, ORCH-699).
    pub(crate) temporary: temporary::TemporaryChats,
}

impl Supervisor {
    pub fn new(deps: Deps) -> Supervisor {
        let clock = deps.clock.clone();
        let conversations = conversations::store_of(&deps);
        let inner = Arc::new_cyclic(|me| Inner {
            conversations,
            activity: Arc::new(ferb_orchestrator::guards::Activity::new(move || {
                clock.monotonic()
            })),
            deps,
            runs: Arc::new(Runs::new()),
            worker: OnceLock::new(),
            live: Mutex::new(Live::default()),
            me: me.clone(),
            shutdown: tokio::sync::watch::channel(false).0,
            jobs: Mutex::new(Vec::new()),
            work_open: tokio::sync::watch::channel(true).0,
            chat_log: chat_log::ChatLog::default(),
            temporary: temporary::TemporaryChats::default(),
        });
        let host = Arc::new(host::Host {
            sup: Arc::downgrade(&inner),
            clock: inner.deps.clock.clone(),
            policy: inner.deps.policy.clone(),
            activity: inner.activity.clone(),
            live_held: Default::default(),
            rules_held: Default::default(),
        });
        let config = ferb_worker::WorkerConfig {
            heartbeat_poll_s: inner.deps.heartbeat_poll_s,
            stall_s: inner.deps.stall_s,
            tokenizer: inner.deps.tokenizer,
            prompts: inner.deps.prompts.clone(),
            approach: crate::prompts::APPROACH.to_string(),
            answer_before_close: inner.deps.daemon.answer_before_close(),
            fresh_run: inner.deps.daemon.fresh_run(),
            fresh_at: inner.deps.daemon.fresh_at(),
        };
        let worker = Arc::new(Worker::new(host, inner.runs.clone(), config));
        let _ = inner.worker.set(worker);
        Supervisor { inner }
    }

    pub fn inner(&self) -> &Arc<Inner> {
        &self.inner
    }

    /// `supervisor.activity.waiting(worker_id, on)` (guards.py:31): a wait on the owner (a human check handed to
    /// them, browsers.py:652) pauses that worker's stall timer while it lasts.
    pub fn worker_waiting(&self, worker: &str, on: bool) {
        self.inner.activity.waiting(worker, on);
    }

    /// supervisor.py:2422 `preview`: kept for its earlier callers (its signature carries no request); the intro's
    /// plan-only turn is [`Supervisor::preview_events`] (preview.rs).
    pub fn preview(&self) -> Result<(), NotPorted> {
        Err(NotPorted("Supervisor.preview"))
    }
    // control and recovery's entry points: `stop_task`, `pause_task`, `correct_from_card` (control.rs), `shut_down`,
    // `resume_saved_plans` (restart.rs), `run_scheduled_rest` (scheduled.rs)

    /// supervisor.py:7054 `route_question`: kept for its earlier callers; the router is
    /// [`Inner::route_worker_question`], and `Supervisor` implements ferb-gateway's `QuestionRouter` with it
    /// (answer.rs).
    pub fn route_question(&self) -> Result<(), NotPorted> {
        Err(NotPorted(
            "Supervisor.route_question (use route_worker_question)",
        ))
    }
}

/// An error a flow ends with, as Python's exception would have ended it.
#[derive(Clone, Debug, PartialEq)]
pub enum Failure {
    /// A path not ported yet.
    NotPorted(NotPorted),
    /// An exception by its class name and words (`type(e).__name__`, `str(e)`).
    Raised { class: String, message: String },
    /// The worker's failure classes (the planner's call).
    Worker(ferb_worker::Error),
    /// `PlanRejected(problems)`.
    PlanRejected(Vec<String>),
    /// The flow was cancelled (a newer message, a stop).
    Cancelled,
}

impl Failure {
    pub fn raised(class: &str, message: impl Into<String>) -> Failure {
        Failure::Raised {
            class: class.to_string(),
            message: message.into(),
        }
    }

    pub fn class(&self) -> String {
        match self {
            Failure::NotPorted(_) => "NotImplementedError".into(),
            Failure::Raised { class, .. } => class.clone(),
            Failure::Worker(e) => e.class(),
            Failure::PlanRejected(_) => "PlanRejected".into(),
            Failure::Cancelled => "CancelledError".into(),
        }
    }

    /// `str(exc)`.
    pub fn message(&self) -> String {
        match self {
            Failure::NotPorted(n) => n.to_string(),
            Failure::Raised { message, .. } => message.clone(),
            Failure::Worker(e) => e.to_string(),
            Failure::PlanRejected(p) => plan_rejected(p),
            Failure::Cancelled => String::new(),
        }
    }
}

impl From<NotPorted> for Failure {
    fn from(n: NotPorted) -> Failure {
        Failure::NotPorted(n)
    }
}

impl From<ferb_orchestrator::sql::Error> for Failure {
    fn from(e: ferb_orchestrator::sql::Error) -> Failure {
        let class = match &e {
            ferb_orchestrator::sql::Error::Value(_) => "ValueError",
            ferb_orchestrator::sql::Error::Key(_) => "KeyError",
            _ => "OperationalError",
        };
        Failure::raised(class, e.to_string())
    }
}

impl From<ferb_store::Error> for Failure {
    fn from(e: ferb_store::Error) -> Failure {
        Failure::raised("OperationalError", e.to_string())
    }
}

impl From<rusqlite::Error> for Failure {
    fn from(e: rusqlite::Error) -> Failure {
        Failure::raised("OperationalError", e.to_string())
    }
}

/// errors.py `PlanRejected`'s words: which checks the plan still failed.
fn plan_rejected(problems: &[String]) -> String {
    format!(
        "The planner's answer still had problems after one repair: {}",
        problems.join("; ")
    )
}

pub type Flow<T> = Result<T, Failure>;
