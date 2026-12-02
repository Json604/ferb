//! One worker attempt and the shared model call (worker.py:364-796).
//!
//! `run_worker` is one attempt of a task step (a worker, the checker, a fix turn or a re-check): a scoped run token,
//! the tools its grant offers, the instructions and context, the runtime the supervisor's factory builds, and a
//! typed result: the report the model wrote, or an outcome code wrote (a failure, a stop, a service down, an
//! overflow). No action-count, attempt-count or task-duration cutoff: the orchestrator chooses recovery.
//!
//! `run_call` is `_run`: every model call goes through it, the worker's once and any other (the planner's turn, a
//! summary, attention, the question router) with its silence guard: a call silent from its very start is tried once
//! more (owner 2026-10-27), except the planner's turn (ORCH-528).

use std::future::Future;
use std::pin::Pin;
use std::sync::{Arc, Mutex};
use std::time::Duration;

use ferb_clock::py::fmt_g;
use ferb_context::assemble::{assemble_with, AssembleError, ContextBlock};
use ferb_context::prompts::PromptRoot;
use ferb_context::pyvalue::{self, Dumps, Py};
use ferb_context::structured::{check_final, CheckError};
use ferb_context::tokens::Tokenizer;
use ferb_core::errors::FerbError;
use ferb_core::timing::{CallTimer, Steps};
use ferb_core::types::{
    ModelImage, ModelRequest, Outcome, OutcomeStatus, RuntimeEventKind, Task, TaskRole,
};
use ferb_orchestrator::steering::{ContinueError, Steering};
use serde_json::{json, Map, Value};

use crate::errors::{
    account_problem, ended, offers_switch, problem_of, reason, retry_stall_problem,
    too_large_problem, words, AnswerMissing, Error, MissingKind, RuntimeViolation, ServiceError,
    ServiceKind, ACCOUNT_PROBLEMS, WRONG_CALLS_CAP,
};
use crate::fresh_run::{self, FreshEnd};
use crate::ports::{ModelRuntime, RunControl, StartedRun, TaskRecord, WorkerHost, WorkerTree};
use crate::runs::{ActiveRun, ConnectionNotice, Runs, Tell};

/// worker.py:38 `NO_TOOLS_LOADED`: the fact a rerun is given when the runtime never loaded FERB's tools.
pub const NO_TOOLS_LOADED: &str = "Runtime fact: your previous attempt at this exact step never loaded FERB's tools, so it could not act or inspect anything. FERB's tools may be deferred: first call tool_search with the query \"ferb\" (and with an exact tool name if one you need is still missing), then do the step.";

const TOOLS_MEANING: &str = "tool names observed in provider request traces; not proof of invocation or complete deferred inventory";

/// How the worker runs, set once by the daemon.
#[derive(Clone, Debug)]
pub struct WorkerConfig {
    /// How often the silence watchdog looks (the supervisor's `HEARTBEAT_POLL_S`).
    pub heartbeat_poll_s: f64,
    /// Silence that stops a run (guards.py `STALL_S`, ORCH-528).
    pub stall_s: f64,
    /// How the reserve and the context are counted (o200k; the byte ceiling when the tokenizer is missing).
    pub tokenizer: Tokenizer,
    /// The package the prompt files are read from (`runtime_tools.md`).
    pub prompts: PromptRoot,
    /// The supervisor's `_approach()`: the prompts' folder ("orchestrator/prompts").
    pub approach: String,
    /// ORCH-731 (front door step 2a): a call with no task tree (the planner's turn and the other one-shot calls)
    /// returns its answer as soon as its stream ended and the answer passed its check; the run is taken out of the
    /// running calls then, and its program is closed after, in a task of its own ([`Worker::closes_done`] joins
    /// it). Its `close` step then holds only that wait (about 0 ms) and the close's own time goes in a `model.close`
    /// span. False: every call returns only once its run closed, as Python's did (the recorded replays keep it
    /// off: the late close changes the order of their records).
    pub answer_before_close: bool,
    /// ORCH-760 (ORCH-719 item 4): a worker run whose conversation passes [`fresh_run::threshold`] is ended and the
    /// attempt goes on in a fresh run with a hand-off note code builds ([`Worker::run_worker`]). False: every run
    /// goes on until it answers, as before (FERB.app until a replay on a real model shows the work holds).
    pub fresh_run: bool,
    /// The size at which a run is ended for a fresh one in place of [`fresh_run::threshold`] (the real-model trials
    /// lower it to reach the hand-off on short cases, engine/trials/); None: the owner's threshold, as FERB.app.
    pub fresh_at: Option<i64>,
}

/// What one attempt handed back (worker.py `run_worker`'s first value).
#[derive(Clone, Debug, PartialEq)]
pub enum Attempt {
    /// The model's report, as `json.loads` read it (an object; numbers and key order as Python holds them). The
    /// supervisor validates it (`WorkerReport`, `CheckerOutcome`, ...).
    Report(Py),
    /// An outcome code wrote.
    Outcome(AttemptOutcome),
}

#[derive(Clone, Debug, PartialEq)]
pub struct AttemptOutcome {
    pub outcome: Outcome,
    pub kind: OutcomeKind,
}

/// worker.py's `Outcome` subclasses.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum OutcomeKind {
    Plain,
    /// worker.py:65 `ServiceDown`: an account fact its runtime reported (`problem`: "usage_limit" | "signed_out" |
    /// "model_not_in_plan", RUN-474).
    ServiceDown {
        runtime: String,
        problem: String,
    },
    /// worker.py:85 `Overflowed`: the context overflowed (refused before sending, or the window-exceeded error).
    Overflowed,
    /// ORCH-707: the attempt couldn't run because something broke inside FERB (an error none of the kinds above
    /// names: the run's program crashed, its stream couldn't be read). Python wrote a plain `Outcome`; the supervisor
    /// retries it without counting it as one of the step's tries.
    Internal,
}

/// `run_worker`'s keyword arguments.
#[derive(Clone, Debug, Default)]
pub struct RunOptions {
    /// The reasoning effort the run asks its runtime for (L39); None keeps the runtime's default.
    pub effort: Option<String>,
    /// The role blocks the run's instructions get (`_system(roles=...)`).
    pub roles: Vec<String>,
    /// The token offers and runs observation tools only (the checker always; a worker's fix turn, ORCH-545).
    pub observe_only: bool,
    /// ORCH-696: the most tool calls the run's token allows (the check's cap); None for no cap.
    pub max_calls: Option<usize>,
}

/// A callback told one record (a usage report, the call's timing).
pub type OnRecord = Arc<dyn Fn(Map<String, Value>) + Send + Sync>;
/// A callback told a streamed piece of text.
pub type OnText = Arc<dyn Fn(&str) + Send + Sync>;
/// A callback told one runtime event's data (a tool event).
pub type OnEvent = Arc<dyn Fn(&Value) + Send + Sync>;

/// What a non-worker call tells its caller as it goes (`_run`'s callbacks).
#[derive(Clone, Default)]
pub struct CallHooks {
    /// A streamed piece of the answer.
    pub on_delta: Option<OnText>,
    /// One usage report per model call, with its timing.
    pub on_usage: Option<OnRecord>,
    /// Where a chat turn's live line goes (its stream).
    pub notify: Option<Tell>,
    /// The model called a tool, or its answer tool's call began (ORCH-516, RUN-447): once per tool event, so twice
    /// for a call a plain-mode run reports as started and completed.
    pub on_tool: Option<Arc<dyn Fn() + Send + Sync>>,
    /// ORCH-733 (front door step 4): each tool event's data as the runtime reported it, in order: in plain mode
    /// (no answer form) `{"tool", "name", "phase": "started", "arguments"}` as the call starts and
    /// `{"tool", "name", "phase": "completed", "arguments", "error"}` once its result is known; elsewhere today's
    /// events, with no `phase`. The caller's live status line reads the start.
    pub on_tool_event: Option<OnEvent>,
    /// The call's timing when it ends, however it ends (ORCH-526).
    pub on_timing: Option<OnRecord>,
    /// ORCH-760: the run may be ended for a fresh one (a worker's run of a tree, with the switch on).
    pub fresh_run: bool,
}

/// One model call through `_run`.
pub struct Call<'a> {
    pub task: &'a Task,
    pub system: String,
    pub context: Vec<ContextBlock>,
    /// The run token ("" for none: no tools).
    pub token: &'a str,
    pub parent_span: &'a str,
    pub tree: Option<&'a Arc<dyn WorkerTree>>,
    /// "" for a call that is not a worker's.
    pub worker_id: &'a str,
    pub images: Vec<ModelImage>,
    pub hooks: CallHooks,
    /// False for the planner's turn (ORCH-528): a silence is not tried again.
    pub retry_silent: bool,
    /// ORCH-733 (front door step 4): FERB capability names whose accepted call is the run's answer. When a run with
    /// no answer form reports one of them `completed` with `error: false`, the call returns at once with
    /// [`ended_on`]'s text and the run closes after, as ORCH-731's early close does. Empty: today's behaviour.
    pub ends_on: Vec<String>,
}

/// ORCH-733: the final text of a run that ended on an accepted call of `Call::ends_on`: which call, its arguments as
/// the runtime reported them (an object, or null), and the plain text the run streamed before it, joined.
pub fn ended_on(name: &str, arguments: &Value, text: &str) -> String {
    json!({"ended_on": name, "arguments": arguments, "text": text}).to_string()
}

/// No answer form (`check_final`'s `if not schema`): the runtime runs in plain mode.
fn no_schema(schema: Option<&Value>) -> bool {
    match schema {
        None | Some(Value::Null) => true,
        Some(Value::Object(m)) => m.is_empty(),
        Some(_) => false,
    }
}

/// The worker: `WorkerRuns`, on its host.
pub struct Worker {
    host: Arc<dyn WorkerHost>,
    runs: Arc<Runs>,
    config: WorkerConfig,
    /// ORCH-731: the closes still running after their call returned its answer (`answer_before_close`).
    closing: Mutex<Vec<tokio::task::JoinHandle<()>>>,
}

/// worker.py:249 `reserve_tokens`: tokens kept beside the context: the instructions, the tool and answer schemas
/// (each as `json.dumps` writes it), and room for the runtime's own framing.
pub fn reserve_tokens(
    tokenizer: Tokenizer,
    system: &str,
    tool_schemas: &[Value],
    output_schema: Option<&Value>,
) -> i64 {
    let tools = pyvalue::dumps_value(&Value::Array(tool_schemas.to_vec()), Dumps::DEFAULT);
    let schema = match output_schema {
        Some(s) => pyvalue::dumps_value(s, Dumps::DEFAULT),
        None => "null".to_string(),
    };
    (tokenizer.count(system) + tokenizer.count(&tools) + tokenizer.count(&schema) + 1024) as i64
}

/// `task.id if task.id != task.request_id else None`: a chat turn's call has no task of its own.
fn span_task(task: &Task) -> Option<&str> {
    (task.id != task.request_id).then_some(task.id.as_str())
}

fn obj(v: Value) -> Map<String, Value> {
    match v {
        Value::Object(m) => m,
        _ => Map::new(),
    }
}

/// `str(value)` of a decoded JSON value, as Python writes it.
fn py_str(v: &Value) -> String {
    pyvalue::to_str(&Py::from_value(v))
}

/// `str(data.get(key, default))`.
fn get_str(data: &Map<String, Value>, key: &str, default: Option<&str>) -> String {
    match data.get(key) {
        Some(v) => py_str(v),
        None => default.unwrap_or("None").to_string(),
    }
}

fn truthy(data: &Map<String, Value>, key: &str) -> bool {
    data.get(key).is_some_and(ferb_py::value::truthy)
}

fn redact_text(host: &dyn WorkerHost, text: &str) -> String {
    match host.redact(&Value::String(text.to_string())) {
        Ok(v) => py_str(&v),
        // the owner's line can't be redacted: nothing of the words is shown
        Err(_) => String::new(),
    }
}

/// steering.py:66 `deliver`: the corrections a run hasn't been given, sent into it as one message. The caller holds
/// the tree's steering lock. A runtime that can't take same-run input leaves the update pending; any other failure
/// is journaled (`task.steering_delivery_failed`) and left pending too. The same as ferb-orchestrator's
/// `steering::deliver`, whose `&dyn Appender` journal keeps a future holding it from being `Send`; here the journal
/// is the host's.
pub async fn deliver(
    host: &dyn WorkerHost,
    tree_id: &str,
    state: &mut Steering,
    run_id: &str,
    run_task_id: &str,
    control: &dyn RunControl,
) -> bool {
    let after = state.delivered.get(run_id).copied().unwrap_or(0);
    let revision = state.messages.len();
    if after == revision {
        return true;
    }
    let text = state.messages[after..revision].join("\n\n");
    match control.steer(&text).await {
        Ok(()) => {}
        Err(ContinueError::Unsupported) => return false,
        Err(ContinueError::Failed(kind)) => {
            host.journal(
                "task.steering_delivery_failed",
                json!({"task_id": tree_id, "run_id": run_id, "error": kind, "revision": revision}),
            );
            return false;
        }
    }
    state.delivered.insert(run_id.to_string(), revision);
    host.journal(
        "task.steering_delivered",
        json!({"task_id": tree_id, "worker_task_id": run_task_id, "run_id": run_id, "revision": revision}),
    );
    true
}

/// worker.py:789 `_watch`: stops a silent run (starting or running); the owner's waits suspend it (the host's
/// liveness). Fires once.
struct Watchdog<'a> {
    host: &'a dyn WorkerHost,
    watch_id: &'a str,
    stall_s: f64,
    poll: Duration,
    sleep: Pin<Box<tokio::time::Sleep>>,
    fired: bool,
}

impl<'a> Watchdog<'a> {
    fn new(host: &'a dyn WorkerHost, watch_id: &'a str, poll_s: f64, stall_s: f64) -> Self {
        let poll = Duration::from_secs_f64(poll_s.max(0.0));
        Watchdog {
            host,
            watch_id,
            stall_s,
            poll,
            sleep: Box::pin(tokio::time::sleep(poll)),
            fired: false,
        }
    }

    /// Completes when the run has shown no sign of life for stall_s; never again after that.
    async fn fire(&mut self) {
        if self.fired {
            return std::future::pending().await;
        }
        loop {
            self.sleep.as_mut().await;
            let next = tokio::time::Instant::now() + self.poll;
            self.sleep.as_mut().reset(next);
            if self.host.activity().stalled(self.watch_id, self.stall_s) {
                self.fired = true;
                return;
            }
        }
    }
}

/// Awaits `fut` while the watchdog watches; when it fires, the run is marked stalled and cancelled, and `fut` is
/// still awaited (Python's watchdog is its own task: `stop()` cancels the run, the caller's await goes on).
async fn watched<T>(
    fut: impl Future<Output = T>,
    wd: &mut Watchdog<'_>,
    runs: &Runs,
    control: &Arc<dyn RunControl>,
) -> T {
    tokio::pin!(fut);
    loop {
        tokio::select! {
            biased;
            out = &mut fut => return out,
            _ = wd.fire() => {
                runs.mark_stalled(wd.watch_id);
                control.cancel().await;
            }
        }
    }
}

/// What Python's `finally` blocks still do when the task running an attempt or a call is cancelled (in Rust: its
/// future dropped, by a shutdown or a caller that gave up): the run is forgotten and cancelled, its liveness ends,
/// and an attempt's token and gateway counts go. Async steps can't run in `drop`: the run's cancel is spawned on the
/// current tokio runtime, and the steering bookkeeping, the result revision and the timing are not written (the
/// tree is being torn down). Disarmed on every path that finishes normally.
struct Cleanup<'a> {
    worker: &'a Worker,
    armed: bool,
    /// The started run: its id and control.
    run: Option<(String, Arc<dyn RunControl>)>,
    /// The worker id whose run, notice, token and counts go ("" for a call that is not a worker's).
    worker_id: String,
    /// A liveness id to end.
    watch: Option<String>,
    /// An attempt (`_run_worker_once`): its token is revoked and its gateway counts forgotten.
    attempt: bool,
    /// The started run's records: its task, the call's parent span and the runtime (RUN-477's usage at its end).
    records: Option<(Option<String>, String, String)>,
}

impl<'a> Cleanup<'a> {
    fn new(worker: &'a Worker, worker_id: &str) -> Self {
        Cleanup {
            worker,
            armed: true,
            run: None,
            worker_id: worker_id.to_string(),
            watch: None,
            attempt: false,
            records: None,
        }
    }
}

/// ORCH-640: a worker run's latest words go when the run ends, on every path (its report is in the records then).
struct WordsGuard<'a> {
    runs: &'a Runs,
    tree_id: String,
    task_id: String,
}

impl Drop for WordsGuard<'_> {
    fn drop(&mut self) {
        self.runs.end_latest_words(&self.tree_id, &self.task_id);
    }
}

impl Drop for Cleanup<'_> {
    fn drop(&mut self) {
        if !self.armed {
            return;
        }
        let runs = &self.worker.runs;
        let host = self.worker.host();
        if let Some((run_id, control)) = self.run.take() {
            runs.remove_active(&run_id);
            runs.remove_worker_run(&self.worker_id);
            runs.remove_connection(&self.worker_id);
            if let Ok(handle) = tokio::runtime::Handle::try_current() {
                // decision: RUN-477, ORCH-731, RUN-493 — a call its caller dropped mid-run (a newer message, a stop of the task
                // architect, a shutdown) closes its program, then records the usage no event carried, as every other
                // end does; the shutdown's join (`closes_done`) waits for it
                let host = self.worker.host.clone();
                let records = self.records.take();
                let job = handle.spawn(async move {
                    control.cancel().await;
                    if let Some((task, parent, runtime)) = records {
                        record_unreported(
                            host.as_ref(),
                            control.as_ref(),
                            task.as_deref(),
                            &parent,
                            &runtime,
                        );
                    }
                });
                let mut closing = self
                    .worker
                    .closing
                    .lock()
                    .unwrap_or_else(|e| e.into_inner());
                closing.retain(|j| !j.is_finished());
                closing.push(job);
            }
        }
        if let Some(watch) = self.watch.take() {
            host.activity().end(&watch);
        }
        if self.attempt {
            runs.unmark_stalled(&self.worker_id);
            runs.take_retrying(&self.worker_id);
            host.activity().end(&self.worker_id);
            host.revoke_worker(&self.worker_id);
            host.forget_calls(&self.worker_id);
        }
    }
}

impl Worker {
    pub fn new(host: Arc<dyn WorkerHost>, runs: Arc<Runs>, config: WorkerConfig) -> Self {
        Worker {
            host,
            runs,
            config,
            closing: Mutex::new(Vec::new()),
        }
    }

    /// ORCH-731: resolves once every run closing after its call returned has closed (its program stopped, its usage
    /// and close recorded), including closes begun while this waits. The daemon's shutdown awaits it, so no program
    /// is left behind.
    pub async fn closes_done(&self) {
        loop {
            let jobs = std::mem::take(&mut *self.closing.lock().unwrap_or_else(|e| e.into_inner()));
            if jobs.is_empty() {
                return;
            }
            for job in jobs {
                let _ = job.await;
            }
        }
    }

    pub fn host(&self) -> &dyn WorkerHost {
        self.host.as_ref()
    }

    pub fn runs(&self) -> &Arc<Runs> {
        &self.runs
    }

    pub fn config(&self) -> &WorkerConfig {
        &self.config
    }

    /// worker.py:199 `reason` with this host's redactor and network fact.
    pub fn reason(&self, e: &Error) -> String {
        let host = self.host();
        reason(e, Some(&|t| redact_text(host, t)), &|| host.has_route())
    }

    fn route(&self) -> impl Fn() -> Option<bool> + '_ {
        move || self.host.has_route()
    }

    /// worker.py:364 `run_worker`: one attempt. A run whose runtime shows FERB's tools were never loaded is a
    /// runtime fault, not a judgment: it is re-run once with that fact. Returns the result and the attempt's worker
    /// id ("" when the tree had stopped before it began). An `Err` is what Python lets escape before the attempt's
    /// own handling (the run token or the prompt file failing).
    #[allow(clippy::too_many_arguments)] // worker.py:364's own arguments, as the supervisor passes them
    pub async fn run_worker(
        &self,
        tree: &Arc<dyn WorkerTree>,
        task: &Task,
        prompt: &str,
        ctx: Vec<ContextBlock>,
        schema: &Value,
        span: &str,
        options: &RunOptions,
    ) -> Result<(Attempt, String), Error> {
        let (result, worker_id) = self
            .run_fresh(tree, task, prompt, &ctx, schema, span, options)
            .await?;
        let seen = self.runs.take_tools_seen(&worker_id);
        let offered = self.runs.take_tools_offered(&worker_id);
        if let Some(seen) = seen {
            if offered
                && !seen.iter().any(|name| name.contains("ferb"))
                && matches!(result, Attempt::Report(_))
                && tree.stop().is_empty()
            {
                let mut input = Map::new();
                input.insert("tools_seen".into(), json!(seen));
                let s = self.host.span_start(
                    "runtime.tools_not_loaded",
                    Some(&task.id),
                    Some(span),
                    None,
                    input,
                );
                self.host
                    .span_finish(&s, Some(obj(json!({"rerun": true}))), None, None);
                let mut fact =
                    ContextBlock::new(NO_TOOLS_LOADED, "runtime fact: FERB tools were not loaded");
                fact.protected = true;
                let mut ctx = ctx;
                ctx.push(fact);
                let (result, worker_id) = self
                    .run_fresh(tree, task, prompt, &ctx, schema, span, options)
                    .await?;
                self.runs.take_tools_seen(&worker_id);
                self.runs.take_tools_offered(&worker_id);
                return Ok((result, worker_id));
            }
        }
        Ok((result, worker_id))
    }

    /// ORCH-760 (ORCH-719 item 4): one attempt's runs. A run FERB ended for a fresh one (its conversation passed the
    /// size, [`fresh_run`]) is followed at once by a new run of the same task, grant, instructions and context plus
    /// the hand-off note the host builds from its records; it is not one of the step's attempts (the supervisor sees
    /// one). Each such end is a `worker.fresh_run` record; past [`fresh_run::ALARM_PAST`] in one attempt, an alarm.
    #[allow(clippy::too_many_arguments)]
    async fn run_fresh(
        &self,
        tree: &Arc<dyn WorkerTree>,
        task: &Task,
        prompt: &str,
        ctx: &[ContextBlock],
        schema: &Value,
        span: &str,
        options: &RunOptions,
    ) -> Result<(Attempt, String), Error> {
        let mut since: Option<String> = None;
        let mut note: Option<ContextBlock> = None;
        let mut fresh_runs: u32 = 0;
        loop {
            let mut run_ctx = ctx.to_vec();
            run_ctx.extend(note.take());
            let (result, worker_id, run_span, ended) = self
                .run_worker_once(tree, task, prompt, run_ctx, schema, span, options)
                .await?;
            let Some(end) = ended else {
                return Ok((result, worker_id));
            };
            let since = since.get_or_insert(run_span.clone()).clone();
            self.runs.take_tools_seen(&worker_id);
            self.runs.take_tools_offered(&worker_id);
            fresh_runs += 1;
            let host = self.host();
            let text = host.fresh_run_note(task, &tree.id(), &since, end.last_words.as_deref());
            let alarm = fresh_runs > fresh_run::ALARM_PAST;
            let mut input = Map::new();
            input.insert("ended_worker_id".into(), json!(worker_id));
            input.insert("ended_span".into(), json!(run_span));
            input.insert("fresh_runs".into(), json!(fresh_runs));
            if let Value::Object(facts) = end.as_json() {
                input.extend(facts);
            }
            let s = host.span_start("worker.fresh_run", Some(&task.id), Some(span), None, input);
            host.span_finish(
                &s,
                Some(obj(
                    json!({"note_tokens": self.config.tokenizer.count(&text),
                                "note_chars": text.chars().count(), "alarm": alarm}),
                )),
                None,
                None,
            );
            if fresh_runs == fresh_run::ALARM_PAST + 1 {
                // past 5 in one attempt: the records say so (`ferb stats`, the trace); the attempt goes on
                host.journal(
                    "worker.fresh_run_alarm",
                    json!({"task_id": task.id, "tree_id": tree.id(), "fresh_runs": fresh_runs,
                           "span_id": s}),
                );
            }
            let mut block = ContextBlock::new(text, "fresh run hand-off");
            block.protected = true;
            note = Some(block);
        }
    }

    #[allow(clippy::too_many_arguments)]
    async fn run_worker_once(
        &self,
        tree: &Arc<dyn WorkerTree>,
        task: &Task,
        prompt: &str,
        mut ctx: Vec<ContextBlock>,
        schema: &Value,
        span: &str,
        options: &RunOptions,
    ) -> Result<(Attempt, String, String, Option<FreshEnd>), Error> {
        let host = self.host();
        let stop = tree.stop();
        if !stop.is_empty() {
            return Ok((
                plain(task, OutcomeStatus::Cancelled, stop, vec![]),
                String::new(),
                String::new(),
                None,
            ));
        }
        let worker_id = format!("w-{}", host.new_id());
        self.runs.set_tree(&task.id, tree.clone());
        let started = host.clock().now();
        let mut input = Map::new();
        input.insert("goal".into(), json!(task.goal));
        input.insert("role".into(), json!(task.role.as_str()));
        input.insert(
            "scopes".into(),
            json!(task.scopes.iter().collect::<Vec<_>>()),
        );
        if let Some(effort) = options.effort.as_deref().filter(|e| !e.is_empty()) {
            input.insert("effort".into(), json!(effort));
        }
        let device_id = host.device_id();
        let wspan = host.span_start(
            "worker",
            Some(&task.id),
            Some(span),
            Some(&device_id),
            input,
        );
        if !host.task_known(&task.id) {
            let record = TaskRecord {
                task: task.clone(),
                started_at: started,
                span_id: wspan.clone(),
                tree_id: tree.id(),
            };
            host.task_add(&record, "running");
        } else {
            host.set_status(&task.id, "running", Map::new());
        }
        host.task_set_span(&task.id, &wspan);
        let ttl = match &task.deadline {
            Some(deadline) => seconds_between(&started, deadline),
            None => f64::INFINITY,
        };
        // The final checker's token is observe-only: the gateway offers and runs observation tools only (V3, W4).
        let token = host.issue_token_capped(
            task,
            &worker_id,
            &task.scopes,
            task.identity,
            ttl.max(60.0),
            options.observe_only || task.role == TaskRole::Verifier,
            options.max_calls,
        );
        let tools: Vec<String> = host
            .tools_for(&host.validate_token(&token)?)
            .iter()
            .map(|t| t.get("name").map(py_str).unwrap_or_default())
            .collect();
        self.runs.set_tools_offered(&worker_id, !tools.is_empty());
        let names = if tools.is_empty() {
            "none".to_string()
        } else {
            tools
                .iter()
                .map(|n| n.replace('.', "_"))
                .collect::<Vec<_>>()
                .join(", ")
        };
        let (owner_active, last_event) = host.signals();
        if task.role == TaskRole::Verifier {
            let mut block = ContextBlock::new(
                host.browser_context(&task.id),
                "current browser observations",
            );
            block.protected = true;
            ctx.push(block);
        }
        let mut images: Vec<ModelImage> = Vec::new();
        if task.role == TaskRole::Worker {
            // L12: the request's worker starts from what the owner saw at send
            if let Some(block) = tree.start_block() {
                ctx.push(block);
            }
            if let Some(image) = tree.start_image() {
                images.push(image);
                host.initial_image_given(&task.id);
            }
        }
        let now = host.clock().now();
        let head = ferb_clock::context::time_block(
            &now,
            &host.clock().tzname(),
            &ferb_clock::context::Facts {
                task_started: Some(&started),
                deadline: task.deadline.as_ref(),
                owner_last_active: owner_active.as_ref(),
                last_trail_event: last_event.as_ref(),
                ages: &[],
                since_last_talk: None,
            },
        );
        let tools_text = self
            .config
            .prompts
            .load(
                &format!("{}/runtime_tools.md", self.config.approach),
                &[("tool_names", &names)],
            )
            .map_err(|e| Error::other("OSError", e.to_string()))?;
        let mut block = ContextBlock::new(
            format!("{tools_text}\n\n{head}"),
            "runtime tools and time facts",
        );
        block.protected = true;
        ctx.push(block);
        let mut data = Map::new();
        data.insert("task_id".into(), json!(task.id));
        data.insert("worker_id".into(), json!(worker_id));
        host.publish("task.started", data);
        host.activity().start(&worker_id);
        let mut cleanup = Cleanup::new(self, &worker_id);
        cleanup.attempt = true;

        let timing: Arc<Mutex<Map<String, Value>>> = Arc::default();
        let outcome = async {
            if task.role == TaskRole::Worker {
                // a startup failure is a current-attempt failure, not a stale result to retry forever
                let revision = tree.steering().lock().await.messages.len();
                tree.set_result_revision(revision);
            }
            // the owner's one-tap switch for this task (ORCH-315) runs its worker and its checker there
            let runtime = tree.runtime();
            let role = if task.role == TaskRole::Verifier {
                if runtime.is_empty() {
                    "checker".to_string()
                } else {
                    format!("checker:{runtime}")
                }
            } else if runtime.is_empty() {
                format!("worker:{}", tree.worker_type())
            } else {
                format!("worker:{runtime}")
            };
            let effort = options.effort.as_deref().filter(|e| !e.is_empty());
            let rt = host.make_runtime(&role, "worker", &tools, schema, effort)?;
            let sink = timing.clone();
            let call = Call {
                task,
                system: host.system(task, prompt, &options.roles),
                context: host.with_newly_always_on(task, ctx),
                token: &token,
                parent_span: &wspan,
                tree: Some(tree),
                worker_id: &worker_id,
                images,
                hooks: CallHooks {
                    on_timing: Some(Arc::new(move |facts| {
                        sink.lock().unwrap_or_else(|e| e.into_inner()).extend(facts)
                    })),
                    // decision: ORCH-760 — a worker's own run (never the checker's, never a fix turn's)
                    fresh_run: self.config.fresh_run
                        && task.role == TaskRole::Worker
                        && !options.observe_only,
                    ..CallHooks::default()
                },
                retry_silent: true,
                ends_on: Vec::new(),
            };
            let text = self.run_call(&rt, call).await?;
            match pyvalue::loads(&text) {
                Ok(value) if value.as_dict().is_some() => Ok(value),
                Ok(_) => Err(Error::Invalid("the answer is not a JSON object".into())),
                Err(pyvalue::LoadError::Value(msg)) => {
                    Err(Error::Invalid(format!("the answer is not JSON ({msg})")))
                }
                Err(pyvalue::LoadError::TooDeep) => Err(Error::other(
                    "RecursionError",
                    "maximum recursion depth exceeded while decoding a JSON document",
                )),
            }
        }
        .await;
        cleanup.armed = false;
        let mut fresh: Option<FreshEnd> = None;
        let (result, failure) = match outcome {
            Ok(report) => (Attempt::Report(report), None),
            Err(Error::FreshRun(end)) => {
                fresh = Some(end);
                (
                    plain(task, OutcomeStatus::Unknown, String::new(), vec![]),
                    None,
                )
            }
            Err(e) => self.classify(tree, task, &worker_id, e),
        };
        self.runs.unmark_stalled(&worker_id);
        self.runs.take_retrying(&worker_id);
        host.activity().end(&worker_id);
        host.revoke_worker(&worker_id);
        host.forget_calls(&worker_id);
        let mut output = Map::new();
        match &result {
            Attempt::Outcome(o) => {
                output.insert("result".into(), json!(o.outcome.summary));
                output.insert("status".into(), json!(o.outcome.status.as_str()));
            }
            Attempt::Report(report) => {
                output.insert(
                    "result".into(),
                    json!(pyvalue::dumps(report, Dumps::DEFAULT)),
                );
                output.insert(
                    "status".into(),
                    report
                        .get("status")
                        .map(Py::to_value)
                        .unwrap_or(Value::Null),
                );
            }
        }
        if let Some(end) = &fresh {
            // ORCH-760: not a result: the attempt goes on in a fresh run
            output.insert("result".into(), json!(""));
            output.insert("status".into(), json!("fresh_run"));
            output.insert("fresh_run".into(), end.as_json());
        }
        let timing = timing.lock().unwrap_or_else(|e| e.into_inner()).clone();
        if !timing.is_empty() {
            output.insert("timing".into(), Value::Object(timing));
        }
        host.span_finish(&wspan, Some(output), failure.as_deref(), None);
        Ok((result, worker_id, wspan, fresh)) // `task.finished` is the tree's, published once when it ends
    }

    /// worker.py:446-488: an attempt's failure as the outcome code writes, and the failure the records keep.
    fn classify(
        &self,
        tree: &Arc<dyn WorkerTree>,
        task: &Task,
        worker_id: &str,
        e: Error,
    ) -> (Attempt, Option<String>) {
        let host = self.host();
        let redact = |t: &str| redact_text(host, t);
        let route = self.route();
        // RUN-465: a run the owner's stop or pause cut ends as that, whatever error the cut left it with: no failure
        // words, no failure in the record, and the record says who ended it. Fixed against Python (worker.py:446-488
        // checked `tree.stop` only for a ValueError and never the pause: a paused run was "The report from this
        // attempt wasn't usable: runtime finished without an answer", live 2026-11-15 23:02).
        let stop = tree.stop();
        let ended_by = if stop.is_empty() {
            host.paused(&tree.id())
        } else {
            Some(stop)
        };
        if let Some(by) = ended_by {
            return (plain(task, OutcomeStatus::Cancelled, by, vec![]), None);
        }
        match &e {
            Error::Violation(_) | Error::AnswerMissing(_) => {
                // plain words with the reason, which the owner may read (L11); the exact failure is evidence
                let failure = e.failure();
                let summary = format!(
                    "This attempt was stopped: {}",
                    reason(&e, Some(&redact), &route)
                );
                (
                    plain(task, OutcomeStatus::Failed, summary, vec![failure.clone()]),
                    Some(failure),
                )
            }
            Error::Service(s) => {
                let failure = format!("{}: {}", s.runtime, e.failure());
                if offers_switch(&s.account) {
                    // step 8b: code writes it and offers another runtime (RUN-474: the plan lacking the model too)
                    let outcome = outcome(
                        task,
                        OutcomeStatus::Blocked,
                        account_problem(&s.runtime, &s.account),
                        vec![failure.clone()],
                        OutcomeKind::ServiceDown {
                            runtime: s.runtime.clone(),
                            problem: s.account.clone(),
                        },
                    );
                    (outcome, Some(failure))
                } else {
                    let kind = if s.kind == ServiceKind::Overflow {
                        OutcomeKind::Overflowed
                    } else {
                        OutcomeKind::Plain
                    };
                    let outcome = outcome(
                        task,
                        OutcomeStatus::Blocked,
                        problem_of(s, &route),
                        vec![],
                        kind,
                    );
                    (outcome, Some(failure))
                }
            }
            Error::SignedOut { runtime, .. } => {
                // the runtime can't start: FERB's sign-in for it is missing
                let failure = format!("{runtime}: {}", e.failure());
                let outcome = outcome(
                    task,
                    OutcomeStatus::Blocked,
                    account_problem(runtime, "signed_out"),
                    vec![failure.clone()],
                    OutcomeKind::ServiceDown {
                        runtime: runtime.clone(),
                        problem: "signed_out".into(),
                    },
                );
                (outcome, Some(failure))
            }
            Error::Ferb(FerbError::InputTooLarge {
                chars,
                max_chars,
                runtime,
                ..
            }) => {
                // refused before sending (L28): not the service's error
                let failure = e.failure();
                let outcome = outcome(
                    task,
                    OutcomeStatus::Blocked,
                    too_large_problem(*chars, *max_chars, runtime),
                    vec![],
                    OutcomeKind::Overflowed,
                );
                (outcome, Some(failure))
            }
            _ if e.is_value_error() || matches!(e, Error::Stalled { .. }) => {
                let failure = e.failure();
                if self.runs.is_stalled(worker_id) {
                    let retried = self.runs.retrying_of(worker_id);
                    let stall = fmt_g(self.config.stall_s);
                    let summary = match &retried {
                        Some((runtime, message)) => {
                            retry_stall_problem(runtime, message, self.config.stall_s, &route)
                        }
                        None => format!(
                            "This attempt stopped responding: the service FERB thinks with showed no sign of life for {stall} s, so FERB stopped it."
                        ),
                    };
                    let evidence = format!(
                        "no sign of life for {stall} s, not counting waits on the owner{}",
                        if retried.is_some() {
                            " (only retries)"
                        } else {
                            ""
                        }
                    );
                    (
                        plain(task, OutcomeStatus::Failed, summary, vec![evidence]),
                        Some(failure),
                    )
                } else {
                    // an answer outside FERB's form says what was wrong; another ValueError here is the run's own
                    // words for why it gave no usable report ("runtime finished without an answer")
                    let why = if matches!(e, Error::Validation(_) | Error::Invalid(_)) {
                        reason(&e, Some(&redact), &route)
                    } else {
                        let mut text = e.to_string();
                        if text.is_empty() {
                            text = e.class();
                        }
                        ended(&words(&text, Some(&redact)))
                    };
                    // a stopped tree's run ended above (RUN-465)
                    let attempt = plain(
                        task,
                        OutcomeStatus::Failed,
                        format!("The report from this attempt wasn't usable: {why}"),
                        vec![failure.clone()],
                    );
                    (attempt, Some(failure))
                }
            }
            _ => {
                let failure = e.failure();
                let summary = format!(
                    "This attempt couldn't run: {}",
                    reason(&e, Some(&redact), &route)
                );
                // ORCH-707: FERB's own failure, not the model's not-done
                (
                    outcome(
                        task,
                        OutcomeStatus::Blocked,
                        summary,
                        vec![failure.clone()],
                        OutcomeKind::Internal,
                    ),
                    Some(failure),
                )
            }
        }
    }

    /// worker.py:502 `_run`: a call, once for a worker (its tree's orchestrator decides any retry); any other call
    /// is watched for silence too, and one silent from its very start is tried once more; a second silence, or a
    /// call that went quiet after answering in part, fails with that reason. `retry_silent` false (the planner's
    /// turn, ORCH-528): `Stalled` goes to the caller, which tells the owner plainly.
    pub async fn run_call(
        &self,
        rt: &Arc<dyn ModelRuntime>,
        call: Call<'_>,
    ) -> Result<String, Error> {
        if !call.worker_id.is_empty() {
            return self.run_once(rt, &call).await;
        }
        let stall = fmt_g(self.config.stall_s);
        let note = |attempt: u32| {
            let mut input = Map::new();
            input.insert("runtime".into(), json!(rt.name()));
            input.insert("attempt".into(), json!(attempt));
            let s = self.host.span_start(
                "model.stall",
                span_task(call.task),
                Some(call.parent_span),
                None,
                input,
            );
            self.host.span_finish(
                &s,
                None,
                Some(&format!("no sign of life for {stall} s")),
                None,
            );
        };
        if !call.retry_silent {
            let out = self.run_once(rt, &call).await;
            if matches!(out, Err(Error::Stalled { .. })) {
                note(1);
            }
            return out;
        }
        for attempt in 1..=2u32 {
            match self.run_once(rt, &call).await {
                Err(Error::Stalled { progressed }) => {
                    note(attempt);
                    if progressed || attempt == 2 {
                        let twice = if attempt == 2 { " twice" } else { "" };
                        return Err(Error::Service(ServiceError::new(
                            format!(
                                "the service FERB thinks with ({}) showed no sign of life for {stall} s{twice}",
                                rt.name()
                            ),
                            &rt.name(),
                            true,
                            "",
                        )));
                    }
                }
                other => return other,
            }
        }
        unreachable!("the second silence returned above")
    }

    /// worker.py:541 `_run_once`. Timing (ORCH-526), on the injected clock, never any content: prepare, start,
    /// stream, close, with the number of model calls; each usage report carries its call's timing (the runtime's
    /// own, else one from the events' arrival here).
    async fn run_once(&self, rt: &Arc<dyn ModelRuntime>, call: &Call<'_>) -> Result<String, Error> {
        let host = self.host();
        let task = call.task;
        let tree = call.tree;
        let worker_id = call.worker_id;
        let hooks = &call.hooks;
        let name = rt.name();
        let mono = {
            let h = self.host.clone();
            move || h.clock().monotonic()
        };
        let mut steps = Steps::new(Box::new(mono.clone()));
        let mut arrival = CallTimer::new(Box::new(mono), "arrival");
        let mut calls: u64 = 0;
        let mut start_state: Option<Map<String, Value>> = None;
        let tell_timing = |steps: &mut Steps,
                           last: &str,
                           calls: u64,
                           state: &Option<Map<String, Value>>| {
            steps.mark(last);
            let Some(on_timing) = &hooks.on_timing else {
                return;
            };
            let mut facts = steps.facts();
            facts.insert("model_calls".into(), json!(calls));
            if let Some(Value::Object(held)) = state.as_ref().and_then(|s| s.get("start_steps")) {
                facts.insert("start_steps_ms".into(), Value::Object(held.clone()));
            }
            // decision: ORCH-781 — whether the run took a program started ahead, why not, its age and trigger
            if let Some(ready @ Value::Object(_)) = state.as_ref().and_then(|s| s.get("spare")) {
                facts.insert("ready_program".into(), ready.clone());
            }
            on_timing(facts);
        };

        let mut ctx = call.context.clone();
        let revision = match tree {
            Some(t) => {
                let steering = t.steering().lock().await;
                let revision = steering.messages.len();
                if task.role == TaskRole::Worker {
                    // a startup failure is a current-attempt failure, not a stale result to retry forever
                    t.set_result_revision(revision);
                }
                if revision > 0 {
                    // internal adapter retries may reuse a context captured before a correction arrived
                    let mut block = ContextBlock::new(
                        steering.messages.join("\n\n"),
                        "latest owner corrections",
                    );
                    block.protected = true;
                    ctx.push(block);
                }
                revision
            }
            None => 0,
        };
        let tool_schemas = if call.token.is_empty() {
            Vec::new()
        } else {
            host.tools_for(&host.validate_token(call.token)?)
        };
        let output_schema = rt.output_schema();
        let limits = rt.limits().map_err(|e| match e {
            FerbError::ModelLimitsUnknown(m) => Error::Service(ServiceError::new(
                format!("no documented context window: {m}"),
                &name,
                false,
                "",
            )),
            other => Error::from(other),
        })?;
        let budget = limits.context_budget();
        // ORCH-760: the size at which this run is ended for a fresh one (when its hooks allow it)
        let fresh_at = self
            .config
            .fresh_at
            .unwrap_or_else(|| fresh_run::threshold(&limits));
        let reserved = reserve_tokens(
            self.config.tokenizer,
            &call.system,
            &tool_schemas,
            output_schema.as_ref(),
        );
        let assembly = match assemble_with(
            self.config.tokenizer,
            &ctx,
            budget,
            reserved,
            limits.max_input_chars,
        ) {
            Ok(a) => a,
            Err(AssembleError::TooLarge(FerbError::InputTooLarge {
                chars,
                max_chars,
                what,
                ..
            })) => {
                // refused by name, never sent to be rejected; which block was too big: its reference and size
                let blocks: Vec<Value> = ctx
                    .iter()
                    .filter(|b| !b.text.is_empty())
                    .map(|b| json!({"reference": b.reference, "chars": b.text.chars().count()}))
                    .collect();
                let e = FerbError::InputTooLarge {
                    chars,
                    max_chars,
                    what,
                    runtime: name.clone(),
                };
                let s = host.span_start(
                    "context.too_large",
                    span_task(task),
                    Some(call.parent_span),
                    None,
                    obj(json!({"runtime": name, "blocks": blocks})),
                );
                host.span_finish(
                    &s,
                    Some(obj(json!({"chars": chars, "max_input_chars": max_chars}))),
                    Some(&e.to_string()),
                    None,
                );
                tell_timing(&mut steps, "prepare", calls, &start_state);
                return Err(Error::Ferb(e));
            }
            Err(AssembleError::TooLarge(other)) => return Err(Error::from(other)),
            Err(AssembleError::Arguments(m)) => return Err(Error::Value(m)),
        };
        host.context_exposure(task, &ctx, &assembly, tree.map(|t| t.as_ref()));
        let request = ModelRequest {
            system: call.system.clone(),
            parts: assembly.parts.clone(),
            cacheable: assembly.cacheable,
            images: call.images.clone(),
        };
        let mut input = Map::new();
        input.insert("context".into(), json!(request.context()));
        input.insert("system_prompt".into(), json!(call.system));
        input.insert("context_budget_tokens".into(), json!(budget));
        input.insert(
            "model_limits".into(),
            json!({"model": limits.model, "context_window": limits.context_window,
                   "max_output": limits.max_output, "max_input_chars": limits.max_input_chars,
                   "source": limits.source}),
        );
        input.insert("cacheable_parts".into(), json!(assembly.cacheable));
        if !call.images.is_empty() {
            // the images' evidence rows, never their bytes (L12)
            let refs: Vec<&str> = call.images.iter().map(|i| i.reference.as_str()).collect();
            input.insert("image_evidence".into(), json!(refs));
        }
        host.span_update_input(call.parent_span, input);
        steps.mark("prepare");

        // The stall watchdog covers startup too, and every other call under its own id.
        let watch_id = if worker_id.is_empty() {
            format!("call:{}", call.parent_span)
        } else {
            worker_id.to_string()
        };
        let mut cleanup = Cleanup::new(self, worker_id);
        if worker_id.is_empty() {
            host.activity().start(&watch_id);
            cleanup.watch = Some(watch_id.clone());
        }
        let mut wd = Watchdog::new(
            host,
            &watch_id,
            self.config.heartbeat_poll_s,
            self.config.stall_s,
        );
        let started = {
            let start = rt.start(task, &request, call.token);
            tokio::pin!(start);
            tokio::select! {
                biased;
                out = &mut start => Some(out),
                _ = wd.fire() => {
                    self.runs.mark_stalled(&watch_id);
                    None // the start is dropped: Python's `start.cancel()`
                }
            }
        };
        let started = match started {
            Some(Ok(started)) => started,
            failed => {
                cleanup.armed = false;
                tell_timing(&mut steps, "start", calls, &start_state);
                if worker_id.is_empty() {
                    host.activity().end(&watch_id);
                }
                let stalled = self.runs.is_stalled(&watch_id);
                if worker_id.is_empty() {
                    self.runs.unmark_stalled(&watch_id);
                }
                return Err(match failed {
                    Some(Err(Error::Unavailable {
                        message,
                        account,
                        reason,
                    })) => {
                        // a login problem is never the network's
                        if ACCOUNT_PROBLEMS.contains(&account.as_str()) {
                            host.runtime_account(&name, &account); // RUN-424; Settings → AI
                        }
                        Error::Service(ServiceError::new(
                            message,
                            &name,
                            reason != "auth_required",
                            &account,
                        ))
                    }
                    // an AccountError is a RuntimeUnavailable: the same, with the adapter's own facts
                    Some(Err(Error::Adapter(a)))
                        if a.class == crate::errors::AdapterClass::Account =>
                    {
                        if ACCOUNT_PROBLEMS.contains(&a.account.as_str()) {
                            host.runtime_account(&name, &a.account); // RUN-424; Settings → AI
                        }
                        Error::Service(ServiceError::new(
                            a.message,
                            &name,
                            a.reason != "auth_required",
                            &a.account,
                        ))
                    }
                    Some(Err(e)) => e,
                    // the watchdog's cancellation, not Stop or shutdown
                    _ => {
                        debug_assert!(stalled);
                        Error::Stalled { progressed: false }
                    }
                });
            }
        };
        let StartedRun {
            handle,
            mut events,
            control,
        } = started;
        start_state = Some(handle.state.clone());
        steps.mark("start");
        arrival.begin();
        // which role held the context's parts (P20): "developer" for a cached Codex planner turn
        let role = handle
            .state
            .get("context_role")
            .map(py_str)
            .unwrap_or_else(|| "user".into());
        host.span_update_input(call.parent_span, obj(json!({"context_role": role})));
        let active = ActiveRun {
            runtime: name.clone(),
            handle: handle.clone(),
            control: control.clone(),
            parent_task_id: task.parent_id.clone(),
        };
        // registered and given its revision under the steering lock, as Python does it in one step
        let mut steering = match tree {
            Some(t) => Some(t.steering().lock().await),
            None => None,
        };
        self.runs.add_active(active.clone());
        cleanup.run = Some((handle.id.clone(), control.clone()));
        cleanup.records = Some((
            span_task(task).map(str::to_string),
            call.parent_span.to_string(),
            name.clone(),
        ));
        let tell: Option<Tell> = match (&hooks.notify, tree) {
            (Some(n), _) => Some(n.clone()),
            (None, Some(t)) => {
                let runs = self.runs.clone();
                let tree_id = t.id();
                Some(Arc::new(move |event: Map<String, Value>| {
                    if let Some(live) = runs.live_sender(&tree_id) {
                        let mut event = event;
                        event.insert("task_id".into(), Value::String(tree_id.clone()));
                        crate::bursts::tell(&live, event);
                    }
                }))
            }
            (None, None) => None,
        };
        let notice = tell.map(|tell| Arc::new(ConnectionNotice::new(&name, tell, tree.is_some())));
        if !worker_id.is_empty() {
            self.runs.add_worker_run(worker_id, active);
            if let Some(n) = &notice {
                self.runs.set_connection(worker_id, n.clone());
            }
        }
        if let Some(s) = steering.as_mut() {
            s.delivered.insert(handle.id.clone(), revision);
        }

        let mut final_text = String::new();
        // ORCH-640: a worker run's latest words, for the planner's task status row while the run runs
        let words_tree = tree
            .filter(|_| task.role == TaskRole::Worker)
            .map(|t| t.id());
        let _words = words_tree.as_ref().map(|tree_id| WordsGuard {
            runs: &self.runs,
            tree_id: tree_id.clone(),
            task_id: task.id.clone(),
        });
        let mut made_up: u64 = 0; // RUN-445: calls to tools this run wasn't offered
        let mut progressed = false;
        // ORCH-733: a plain-mode run may end on an accepted call of `ends_on`; the text it streamed before it
        let ends_on = if no_schema(output_schema.as_ref()) {
            call.ends_on.as_slice()
        } else {
            &[]
        };
        let mut streamed = String::new();
        let mut ended = false;
        // RUN-484: a plain-mode run's calls the gateway accepted (an end with no text after them is a normal end)
        let plain_run = no_schema(output_schema.as_ref());
        let mut accepted_calls: u64 = 0;
        let body = async {
            if let Some(t) = tree {
                if !t.stop().is_empty() {
                    drop(steering.take());
                    return Err(Error::value("task stopped while the runtime was starting"));
                }
                // decision: ORCH-784 — a pause that came while this run was starting found nothing to cancel (it
                // registers above, under the steering lock, after the pause's interrupt looked): it ends here, as a
                // stop does, and the step holds for the owner (RUN-465 records it as paused, never a failure)
                if host.paused(&t.id()).is_some() {
                    drop(steering.take());
                    return Err(Error::value("task paused while the runtime was starting"));
                }
                if let Some(mut s) = steering.take() {
                    let tree_id = t.id();
                    let delivery = deliver(host, &tree_id, &mut s, &handle.id, &handle.task_id, control.as_ref());
                    watched(delivery, &mut wd, &self.runs, &control).await;
                }
            }
            loop {
                let next = watched(events.next(), &mut wd, &self.runs, &control).await;
                let Some(item) = next else { break };
                let ev = item?;
                let kind = ev.kind;
                let data = &ev.data;
                // a retry is no sign of life (Codex retries a lost connection without end)
                if kind != RuntimeEventKind::Retrying {
                    host.activity().beat(&watch_id);
                    if !worker_id.is_empty() {
                        self.runs.take_retrying(worker_id);
                    }
                    progressed = progressed
                        || matches!(
                            kind,
                            RuntimeEventKind::TextDelta
                                | RuntimeEventKind::Final
                                | RuntimeEventKind::ToolCall
                                | RuntimeEventKind::Message
                        );
                }
                if let Some(n) = &notice {
                    if !matches!(
                        kind,
                        RuntimeEventKind::Retrying | RuntimeEventKind::Error | RuntimeEventKind::Violation
                    ) {
                        n.back(host)?; // a real event: the connection is back
                    }
                }
                if matches!(
                    kind,
                    RuntimeEventKind::TextDelta | RuntimeEventKind::Message | RuntimeEventKind::ToolCall
                ) {
                    arrival.output(); // model output, as it reached FERB (ORCH-526)
                }
                match kind {
                    RuntimeEventKind::TextDelta => {
                        if truthy(data, "restart") {
                            if let Some(on_tool) = &hooks.on_tool {
                                on_tool(); // the answer tool's call begins (RUN-447)
                            }
                        }
                        if !ends_on.is_empty() {
                            streamed.push_str(&get_str(data, "text", Some("")));
                        }
                        if let Some(on_delta) = &hooks.on_delta {
                            on_delta(&get_str(data, "text", Some("")));
                        }
                    }
                    RuntimeEventKind::Message => {
                        if let Some(tree_id) = &words_tree {
                            let text = redact_text(host, &get_str(data, "text", Some("")));
                            if !ferb_py::value::strip(&text).is_empty() {
                                let local = host.clock().zone().local(&host.clock().now());
                                let at = local.format("%H:%M").to_string();
                                self.runs.set_latest_words(
                                    tree_id,
                                    &task.id,
                                    json!({"at": at, "text": text}),
                                );
                            }
                        }
                    }
                    RuntimeEventKind::ToolCall => {
                        let phase = data.get("phase").and_then(Value::as_str);
                        // a plain-mode call is reported twice (started, completed): it is counted once
                        if data.get("offered") == Some(&Value::Bool(false)) && phase != Some("completed") {
                            made_up += 1;
                        }
                        if let Some(on_tool) = &hooks.on_tool {
                            on_tool();
                        }
                        if let Some(on_tool_event) = &hooks.on_tool_event {
                            on_tool_event(&Value::Object(data.clone()));
                        }
                        // ORCH-733: an accepted call of `ends_on` is the answer: the stream is read no further. A
                        // call the gateway refused (`error: true`) goes back to the model as its tool's error.
                        let accepted = phase == Some("completed") && data.get("error") == Some(&Value::Bool(false));
                        if accepted {
                            accepted_calls += 1;
                        }
                        if let Some(called) = data.get("name").and_then(Value::as_str) {
                            if accepted && ends_on.iter().any(|n| n == called) {
                                let arguments = data.get("arguments").cloned().unwrap_or(Value::Null);
                                final_text = ended_on(called, &arguments, &streamed);
                                ended = true;
                                host.runtime_account(&name, ""); // it answered, as a final answer does
                                break;
                            }
                        }
                    }
                    RuntimeEventKind::Usage => {
                        // one usage report per model call: its timing is the runtime's own, else its arrival here
                        calls += 1;
                        let seen = arrival.done();
                        let mut usage = data.clone();
                        if !data.contains_key("timing") {
                            usage.insert("timing".into(), Value::Object(seen));
                        }
                        if let Some(on_usage) = &hooks.on_usage {
                            on_usage(usage.clone());
                        }
                        let s = host.span_start(
                            "model.usage",
                            span_task(task),
                            Some(call.parent_span),
                            None,
                            obj(json!({"runtime": name})),
                        );
                        // traced, never limited
                        host.span_finish(&s, Some(usage), None, data.get("cost_usd").cloned());
                    }
                    RuntimeEventKind::Retrying => {
                        // an error the runtime retries itself: recorded, the run goes on
                        let message = get_str(data, "message", Some(""));
                        let s = host.span_start(
                            "model.retry",
                            span_task(task),
                            Some(call.parent_span),
                            None,
                            obj(json!({"runtime": name})),
                        );
                        host.span_finish(&s, None, Some(&message), None);
                        if !worker_id.is_empty() {
                            self.runs.set_retrying(worker_id, &name, &message);
                        }
                        if let Some(n) = &notice {
                            n.retrying(host, &message)?; // the owner hears at once, once per outage
                        }
                    }
                    RuntimeEventKind::Compacted => {
                        // the runtime compressed the run's memory (RUN-425)
                        let s = host.span_start(
                            "model.compacted",
                            span_task(task),
                            Some(call.parent_span),
                            None,
                            obj(json!({"runtime": name})),
                        );
                        let kept: Map<String, Value> = data
                            .iter()
                            .filter(|(_, v)| !v.is_null())
                            .map(|(k, v)| (k.clone(), v.clone()))
                            .collect();
                        host.span_finish(&s, Some(kept), None, None);
                        // ORCH-753: what the run was shown before is gone from its memory: its next looks go whole
                        if !worker_id.is_empty() {
                            host.looks_reset(worker_id);
                        }
                        // RUN-478: the provider refused FERB's edited history and FERB stopped editing it: journaled
                        // with its owner-facing line
                        if data.get("stopped").and_then(Value::as_str) == Some("history_refused") {
                            host.journal(
                                "runtime.history_refused",
                                json!({"runtime": name, "task_id": task.id,
                                       "said": data.get("said").cloned().unwrap_or(Value::Null)}),
                            );
                        }
                    }
                    RuntimeEventKind::Violation => {
                        let said = pyvalue::repr(&Py::from_value(&Value::Object(data.clone())));
                        host.on_violation(&name, &said);
                        return Err(Error::Violation(RuntimeViolation {
                            message: format!("{name}: {said}"),
                            runtime: name.clone(),
                            data: data.clone(),
                        }));
                    }
                    RuntimeEventKind::Error if truthy(data, "overflow") => {
                        // the window-exceeded error, as marked
                        let mut e = ServiceError::new(get_str(data, "message", None), &name, false, "");
                        e.kind = ServiceKind::Overflow;
                        return Err(Error::Service(e));
                    }
                    RuntimeEventKind::Error if truthy(data, "image") => {
                        // the provider refused the image, as marked
                        let mut e = ServiceError::new(get_str(data, "message", None), &name, false, "");
                        e.kind = ServiceKind::Image;
                        return Err(Error::Service(e));
                    }
                    // decision: RUN-484 — a plain-mode run that acted through accepted calls and then ended with no text
                        // has given its answer (the calls): a normal end with the text it streamed, never a missing answer
                    RuntimeEventKind::Error if truthy(data, "empty") && plain_run && accepted_calls > 0 => {
                        final_text = streamed.clone();
                        ended = true;
                        host.runtime_account(&name, "");
                        break;
                    }
                    RuntimeEventKind::Error if truthy(data, "empty") => {
                        // no answer twice, as marked (RUN-446)
                        return Err(Error::AnswerMissing(AnswerMissing {
                            kind: MissingKind::Empty,
                            message: get_str(data, "message", None),
                            runtime: name.clone(),
                        }));
                    }
                    RuntimeEventKind::Error => {
                        let account = data
                            .get("account")
                            .filter(|v| ferb_py::value::truthy(v))
                            .map(py_str)
                            .unwrap_or_default();
                        let known = offers_switch(&account);
                        if ACCOUNT_PROBLEMS.contains(&account.as_str()) {
                            host.runtime_account(&name, &account); // what the runtime said (RUN-424)
                        }
                        return Err(Error::Service(ServiceError::new(
                            get_str(data, "message", None),
                            &name,
                            account.is_empty(),
                            if known { &account } else { "" },
                        )));
                    }
                    RuntimeEventKind::InvalidAnswer => {
                        // the adapter's own schema check found the answer outside it
                        return Err(Error::Invalid(get_str(data, "message", Some(""))));
                    }
                    RuntimeEventKind::Final => {
                        if let Some(seen) = data.get("tools_seen") {
                            if !worker_id.is_empty() {
                                let names: Vec<String> = match seen {
                                    Value::Array(items) => items.iter().map(py_str).collect(),
                                    Value::String(s) => s.chars().map(String::from).collect(),
                                    _ => Vec::new(),
                                };
                                self.runs.set_tools_seen(worker_id, names);
                            }
                            let s = host.span_start(
                                "runtime.tools",
                                Some(&task.id),
                                Some(call.parent_span),
                                None,
                                obj(json!({"runtime": name})),
                            );
                            host.span_finish(
                                &s,
                                Some(obj(json!({"tools_seen": seen,
                                                "returncode": data.get("returncode").cloned().unwrap_or(Value::Null),
                                                "meaning": TOOLS_MEANING}))),
                                None,
                                None,
                            );
                        }
                        final_text = get_str(data, "text", Some(""));
                        host.runtime_account(&name, ""); // it answered: an earlier refusal no longer stands
                    }
                    // decision: RUN-506 — a runtime's own tool the run called (Codex's resource tools, which pass the
                    // item gate and answer with nothing) is in the trace, for every runtime that reports one
                    RuntimeEventKind::Progress => {
                        if let Some(Value::Object(builtin)) = data.get("builtin") {
                            let s = host.span_start(
                                "model.builtin_call",
                                span_task(task),
                                Some(call.parent_span),
                                None,
                                obj(json!({"runtime": name})),
                            );
                            host.span_finish(&s, Some(builtin.clone()), None, None);
                        }
                    }
                }
                // RUN-445: wrong calls (made-up tools, and lookups the gateway refused once they were spent) stop
                // the run at the cap; the close below cancels it
                let refused = host.calls_refused(&watch_id);
                if made_up + refused >= WRONG_CALLS_CAP && kind != RuntimeEventKind::Final {
                    let s = host.span_start(
                        "model.tool_loop",
                        span_task(task),
                        Some(call.parent_span),
                        None,
                        obj(json!({"runtime": name})),
                    );
                    host.span_finish(
                        &s,
                        Some(obj(json!({"wrong_calls": made_up + refused, "made_up": made_up,
                                        "refused_lookups": refused, "cap": WRONG_CALLS_CAP}))),
                        Some("stopped at the wrong-call cap"),
                        None,
                    );
                    return Err(Error::AnswerMissing(AnswerMissing::tool_loop(
                        &name,
                        made_up + refused,
                    )));
                }
                // ORCH-691: the step isn't getting anywhere (8 failed or unchanged on-screen actions on one app,
                // or 4 minutes without progress): the attempt stops and the supervisor asks the owner
                if kind != RuntimeEventKind::Final && task.role == TaskRole::Worker {
                    if let Some(words) = host.stuck(&watch_id) {
                        let s = host.span_start(
                            "model.stuck",
                            span_task(task),
                            Some(call.parent_span),
                            None,
                            obj(json!({"runtime": name})),
                        );
                        host.span_finish(&s, Some(obj(json!({"why": words}))), Some("stopped by FERB's guard"), None);
                        return Err(Error::AnswerMissing(AnswerMissing::stuck(&name, &words)));
                    }
                }
                // decision: ORCH-760 — the conversation as its runtime reports it passed the size, the run made its
                // 10 calls and nothing is open that its end would cut: it ends, and the attempt goes on fresh
                if hooks.fresh_run && kind != RuntimeEventKind::Final {
                    if let (Some(t), Some(size)) = (tree, control.context_tokens()) {
                        if size >= fresh_at {
                            let calls = host.calls_run(worker_id);
                            if calls >= fresh_run::MIN_CALLS
                                && !host.fresh_run_held(&task.id, &t.id(), worker_id)
                            {
                                let last_words = self
                                    .runs
                                    .latest_words(&t.id())
                                    .and_then(|w| w.get("text").and_then(Value::as_str).map(str::to_string));
                                return Err(Error::FreshRun(FreshEnd {
                                    context_tokens: size,
                                    threshold: fresh_at,
                                    context_window: limits.context_window,
                                    calls,
                                    last_words,
                                }));
                            }
                        }
                    }
                }
            }
            Ok(())
        }
        .await;
        drop(steering);
        steps.mark("stream");
        drop(wd);
        if worker_id.is_empty() {
            host.activity().end(&watch_id);
        }
        // ORCH-731: a tree-less call's good answer goes back now; its run leaves the running calls at once (nothing
        // sees it as running) and its program closes after. A failure, a stall or a call of a tree closes first.
        // ORCH-733: a run that ended on an accepted call closes after whatever the switch says: the call is the answer
        let early = if tree.is_none() && (self.config.answer_before_close || ended) && body.is_ok()
        {
            if self.runs.is_stalled(&watch_id) || final_text.is_empty() {
                None
            } else {
                check_final(&final_text, output_schema.as_ref()).ok()
            }
        } else {
            None
        };
        if let Some(text) = early {
            self.runs.remove_active(&handle.id);
            self.runs.remove_worker_run(worker_id);
            self.runs.remove_connection(worker_id);
            cleanup.armed = false;
            tell_timing(&mut steps, "close", calls, &start_state);
            self.close_after(
                control,
                span_task(task).map(str::to_string),
                call.parent_span.to_string(),
                name,
            );
            return Ok(text);
        }
        // close: under the steering lock when the call belongs to a tree
        {
            let guard = match tree {
                Some(t) => Some((t, t.steering().lock().await)),
                None => None,
            };
            if let Some((t, mut s)) = guard {
                let applied = s.delivered.shift_remove(&handle.id).unwrap_or(revision);
                if task.role == TaskRole::Worker {
                    t.set_result_revision(applied);
                }
                self.close_run(&handle.id, worker_id, &control).await;
                drop(s);
            } else {
                self.close_run(&handle.id, worker_id, &control).await;
            }
        }
        cleanup.armed = false;
        record_unreported(
            host,
            control.as_ref(),
            span_task(task),
            call.parent_span,
            &name,
        );
        tell_timing(&mut steps, "close", calls, &start_state);
        body?;
        if self.runs.is_stalled(&watch_id) {
            if worker_id.is_empty() {
                self.runs.unmark_stalled(&watch_id);
            }
            return Err(Error::Stalled { progressed });
        }
        // RUN-484: a plain-mode run whose answer was its accepted calls ends with no text
        if final_text.is_empty() && !(plain_run && accepted_calls > 0) {
            return Err(Error::value("runtime finished without an answer"));
        }
        if final_text.is_empty() {
            return Ok(final_text);
        }
        match check_final(&final_text, output_schema.as_ref()) {
            Ok(text) => Ok(text),
            Err(CheckError::Invalid(e)) => Err(Error::Invalid(e.0)),
            Err(CheckError::Schema(e)) => Err(Error::Ferb(FerbError::Unsupported(e.to_string()))),
            Err(CheckError::TooDeep) => Err(Error::other(
                "RecursionError",
                "maximum recursion depth exceeded while decoding a JSON document",
            )),
        }
    }

    async fn close_run(&self, run_id: &str, worker_id: &str, control: &Arc<dyn RunControl>) {
        self.runs.remove_active(run_id);
        self.runs.remove_worker_run(worker_id);
        self.runs.remove_connection(worker_id);
        control.cancel().await;
    }

    /// ORCH-731: the rest of a close whose call already returned its answer (the run already left the running
    /// calls), in a task of its own, in today's order: the program closed (`cancel`), the usage no event carried
    /// (RUN-477), then the close's own time: a `model.close` span under the call's parent, `{"close_ms": n}`, on the
    /// injected clock, started as the close begins.
    fn close_after(
        &self,
        control: Arc<dyn RunControl>,
        task_id: Option<String>,
        parent: String,
        runtime: String,
    ) {
        let host = self.host.clone();
        let job = tokio::spawn(async move {
            let mono = {
                let h = host.clone();
                move || h.clock().monotonic()
            };
            let mut steps = Steps::new(Box::new(mono));
            let span = host.span_start(
                "model.close",
                task_id.as_deref(),
                Some(&parent),
                None,
                obj(json!({"runtime": runtime})),
            );
            control.cancel().await;
            let close_ms = steps.mark("close");
            record_unreported(
                host.as_ref(),
                control.as_ref(),
                task_id.as_deref(),
                &parent,
                &runtime,
            );
            host.span_finish(&span, Some(obj(json!({"close_ms": close_ms}))), None, None);
        });
        let mut closing = self.closing.lock().unwrap_or_else(|e| e.into_inner());
        closing.retain(|j| !j.is_finished());
        closing.push(job);
    }
}

/// RUN-477: what the provider counted that no usage event carried (the run stopped, failed or was cancelled first),
/// read once after the run's `cancel`, is recorded as the run's other usage is.
fn record_unreported(
    host: &dyn WorkerHost,
    control: &dyn RunControl,
    task_id: Option<&str>,
    parent: &str,
    runtime: &str,
) {
    for usage in control.unreported_usage() {
        let s = host.span_start(
            "model.usage",
            task_id,
            Some(parent),
            None,
            obj(json!({"runtime": runtime})),
        );
        let cost = usage.get("cost_usd").cloned();
        host.span_finish(&s, Some(usage), None, cost);
    }
}

/// `(b - a).total_seconds()`: whole microseconds over 10**6.
fn seconds_between(a: &ferb_clock::py::Time, b: &ferb_clock::py::Time) -> f64 {
    let d = *b - *a;
    let us = d.num_microseconds().unwrap_or(i64::MAX);
    us as f64 / 1e6
}

fn plain(task: &Task, status: OutcomeStatus, summary: String, evidence: Vec<String>) -> Attempt {
    outcome(task, status, summary, evidence, OutcomeKind::Plain)
}

fn outcome(
    task: &Task,
    status: OutcomeStatus,
    summary: String,
    evidence: Vec<String>,
    kind: OutcomeKind,
) -> Attempt {
    Attempt::Outcome(AttemptOutcome {
        outcome: Outcome {
            task_id: task.id.clone(),
            status,
            summary,
            artifacts: vec![],
            evidence,
        },
        kind,
    })
}
