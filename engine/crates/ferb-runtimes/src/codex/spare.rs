//! RUN-494 (the owner's ORCH-764, now ORCH-781): a Codex app-server started ahead of the message that will use it, so
//! the message doesn't wait for Codex to start and check FERB's ChatGPT account (about 1.2 s of every fresh program's
//! first request, measured on the pinned 0.166.0 against a fake upstream).
//!
//! A spare is today's program up to `initialize`: the run's own folder (its lock, Codex home and work folder), FERB's
//! sign-in copied in, the app-server started with the command line and environment the call would use, and
//! `initialize` answered. No run token (written when a call takes the spare, before its thread). While it waits it
//! reads and keeps whatever its program writes.
//!
//! ORCH-781's trial (on unless `[runtimes] codex_warm_up = false`): a spare also sends one warm-up turn on its own
//! ephemeral thread (the front door's last instructions as its base instructions, a one-word question, effort low),
//! and is taken only once that turn finished. A message that comes earlier starts its program as today (the spare is
//! ended), so no message waits on a warm-up, and nothing of the warm-up's thread reaches the run: its answers and
//! notifications are read and dropped here, and the run's own thread is new. The warm-up's thread has FERB's tool
//! server turned off (its `thread/start` `config`, [`super::MCP_ENABLED_KEY`]): it runs before any run token exists,
//! so it never has a FERB tool, and the run's thread is the first to start FERB's server, with the run's token.
//! Journal 347: until then the warm-up's thread started FERB's server with no token, the server ended at once, and
//! the pinned Codex no longer waited for it when the run's thread started it again, so the message's request often
//! went out with none of FERB's tools.
//!
//! A call with [`CodexRuntime::spare`] takes the one kept only when its program still runs, its command line and
//! environment are exactly the call's (its own folder's paths aside, which the call then uses), FERB's sign-in is
//! still the bytes it copied, and it waited less than the idle limit; otherwise it is ended and the call starts its
//! program as today. Then the run is today's: the same token file, thread, turn, readers, item gate, timing and
//! clean-up. A taken spare on which the run's thread doesn't open (Codex refuses a thread whose FERB server didn't
//! come up) is ended ([`crate::ready::why::TOOLS`]) and the message starts its program as today, with no failure
//! shown; its end is told once the run's thread opened or didn't ([`TakenTell`]). After each such call's start one is
//! started again ([`refill`]); one is kept at a time (only the front door takes them: a call with other settings ends
//! the one kept, ORCH-781); an idle one ends after [`crate::ready::IDLE_S`] (the owner's 15 minutes), and the daemon's
//! stop ends every one ([`Spares::close_all`]).
//! Ending one closes its input (Codex ends on end of input), publishes a sign-in Codex refreshed meanwhile, and
//! removes its folder. Each start and end is told to the daemon's [`crate::ready::Log`].

use std::collections::{BTreeMap, HashMap};
use std::fs;
use std::path::PathBuf;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex, Weak};
use std::time::Duration;

use serde_json::{json, Value};
use tokio::io::AsyncWriteExt;
use tokio::sync::oneshot;
use tokio::task::JoinHandle;
use tokio::time::Instant;

use super::stream::{
    initialize_frame, initialized_frame, new_folder, program, read_sign_in, save_refresh,
    start_params, user_home, Auth, Folder, Line, Lines, Read, Write,
};
use super::{catalog_stamp, codex_home, private_write, CodexRuntime, Mode, RUN_PREFIX};
use crate::error::RuntimeError;
use crate::process::{ProcControl, Spawn};
use crate::ready::{self, why};

/// The owner's idle limit (ORCH-781: 15 minutes; it was ORCH-764's 5).
pub const SPARE_IDLE_S: u64 = ready::IDLE_S;
/// How long an ended spare's program has to end on its closed input before it is killed.
const END_WAIT: Duration = Duration::from_secs(2);
/// What a waiting spare keeps of its program's output for the run that takes it; past this it is not taken.
const KEPT_LIMIT: usize = 1 << 20;
/// The warm-up turn's words (ORCH-781's trial): one word asked, one word back.
pub const WARM_UP_TEXT: &str = "Reply with one word: ready";
/// The warm-up turn's effort.
pub const WARM_UP_EFFORT: &str = "low";

/// The spares of one daemon (shared by every runtime it builds through [`super::Caches`]).
pub struct Spares {
    inner: Mutex<Inner>,
    ids: AtomicU64,
    idle: Duration,
}

#[derive(Default)]
struct Inner {
    by_key: HashMap<String, Spare>,
    closed: bool,
}

impl Default for Spares {
    fn default() -> Self {
        Spares::with_idle(Duration::from_secs(SPARE_IDLE_S))
    }
}

struct Spare {
    id: u64,
    argv: Vec<String>,
    env: BTreeMap<String, String>,
    born: Instant,
    trigger: &'static str,
    parts: Parts,
}

/// Who a spare's start and end are told to.
struct Tell {
    log: Arc<ready::Log>,
    id: String,
    born: Instant,
}

impl Tell {
    fn ended(&self, why: &str) {
        self.log.ended(
            "codex",
            &self.id,
            why,
            self.born.elapsed().as_millis() as i64,
        );
    }
}

/// A taken spare's end, told by the run that took it once its thread opened ([`why::TAKEN`]) or didn't
/// ([`why::TOOLS`]); a run dropped before either tells it taken.
pub(super) struct TakenTell(Option<Tell>);

impl TakenTell {
    pub(super) fn end(mut self, why: &str) {
        if let Some(t) = self.0.take() {
            t.ended(why);
        }
    }
}

impl Drop for TakenTell {
    fn drop(&mut self) {
        if let Some(t) = self.0.take() {
            t.ended(why::TAKEN);
        }
    }
}

/// What a spare holds; whatever is still here when it is dropped is ended (its program killed, its folder removed).
struct Parts {
    folder: Option<Folder>,
    auth: Auth,
    control: Option<Arc<dyn ProcControl>>,
    life: Option<JoinHandle<Result<Pipes, &'static str>>>,
    take: Option<oneshot::Sender<()>>,
    expiry: Option<JoinHandle<()>>,
    tell: Option<Tell>,
}

/// A spare's pipes once its program answered `initialize` (and its warm-up finished), with what it wrote since still
/// to be read.
struct Pipes {
    stdin: Write,
    stdout: Lines<Read>,
    stderr: Option<Lines<Read>>,
    /// The last request id the spare used (`initialize`'s 1, or the warm-up's).
    last_id: i64,
}

/// A taken spare's program, for the run.
pub(super) struct Ready {
    pub(super) control: Arc<dyn ProcControl>,
    pub(super) stdin: Write,
    pub(super) stdout: Lines<Read>,
    pub(super) stderr: Option<Lines<Read>>,
    /// The last request id its program was sent: the run's own requests go on from it.
    pub(super) last_id: i64,
}

/// A taken spare: its folder, the sign-in bytes it copied, its program, its id, how long it waited, what started it,
/// and its end still to be told.
pub(super) struct Taken {
    pub(super) folder: Option<Folder>,
    pub(super) original: Vec<u8>,
    pub(super) ready: Option<Ready>,
    pub(super) id: String,
    pub(super) age_ms: i64,
    pub(super) trigger: &'static str,
    pub(super) tell: Option<TakenTell>,
}

impl Drop for Taken {
    fn drop(&mut self) {
        if let Some(r) = self.ready.take() {
            r.control.kill();
        }
        if let Some(f) = self.folder.take() {
            let _ = fs::remove_dir_all(&f.root);
        }
    }
}

pub(super) enum Take {
    /// None kept for these settings.
    None,
    /// One was kept but not usable (it was ended): why in words and as a code, and which one.
    Refused(
        &'static str,
        &'static str,
        Option<(String, i64, &'static str)>,
    ),
    Taken(Box<Taken>),
}

impl Take {
    /// The run's fact (its state's `spare`).
    pub(super) fn fact(&self) -> Value {
        match self {
            Take::None => ready::fact(false, "none ready", why::NONE, None),
            Take::Refused(words, code, which) => ready::fact(
                false,
                words,
                code,
                which.as_ref().map(|(id, age, t)| (id.as_str(), *age, *t)),
            ),
            Take::Taken(t) => ready::fact(true, "", why::TAKEN, Some((&t.id, t.age_ms, t.trigger))),
        }
    }
}

impl Drop for Parts {
    fn drop(&mut self) {
        if let Some(e) = self.expiry.take() {
            e.abort();
        }
        if let Some(l) = self.life.take() {
            l.abort();
        }
        if let Some(c) = self.control.take() {
            c.kill();
        }
        if let Some(f) = self.folder.take() {
            save_refresh(&mut self.auth);
            let _ = fs::remove_dir_all(&f.root);
        }
    }
}

impl Spare {
    fn alive(&self) -> bool {
        self.parts
            .control
            .as_ref()
            .is_some_and(|c| c.returncode().is_none())
            && self.parts.life.as_ref().is_some_and(|l| !l.is_finished())
    }

    fn which(&self) -> Option<(String, i64, &'static str)> {
        Some((
            ready::id_of("codex", self.id),
            self.born.elapsed().as_millis() as i64,
            self.trigger,
        ))
    }
}

/// What a call's settings are for a spare: its command line and environment with a stand-in folder, and what FERB's
/// locked model catalog was written from. None when the call's program can't be described (it fails as today).
fn key_of(rt: &CodexRuntime, token_used: bool) -> Option<String> {
    let stand_in = PathBuf::from("/").join(format!("{RUN_PREFIX}spare"));
    let token = token_used.then(|| stand_in.join("run-token"));
    let (argv, env) = program(rt, &stand_in.join("codex"), token.as_deref()).ok()?;
    Some(ferb_py::json::dumps(&json!([
        argv,
        env,
        catalog_stamp(&rt.ferb_home),
        rt.warm_up
    ])))
}

/// Whether this frame is the answer to request `id`, and the answer's result when it succeeded (None inside: failed).
fn answer_to(raw: &[u8], id: i64) -> Option<Option<serde_json::Map<String, Value>>> {
    let text = std::str::from_utf8(raw).ok()?;
    let Ok(Value::Object(obj)) = ferb_py::json::loads(text) else {
        return None;
    };
    if obj.contains_key("method") || obj.get("id").and_then(Value::as_i64) != Some(id) {
        return None;
    }
    Some(match (obj.get("result"), obj.get("error")) {
        (Some(Value::Object(r)), None) => Some(r.clone()),
        _ => None,
    })
}

async fn write_line(stdin: &mut Write, frame: &Value) -> std::io::Result<()> {
    stdin
        .write_all(format!("{}\n", ferb_py::json::dumps(frame)).as_bytes())
        .await?;
    stdin.flush().await
}

async fn next_of(lines: &mut Option<Lines<Read>>) -> std::io::Result<Line> {
    match lines {
        Some(l) => l.next().await,
        None => std::future::pending().await,
    }
}

/// ORCH-781's warm-up turn, as a spare is told to send it.
struct WarmUp {
    /// `thread/start`'s parameters: today's ephemeral thread with the front door's last instructions.
    thread: Value,
    /// Whether those were the front door's (none yet in this daemon: empty).
    instructions: &'static str,
    model: String,
    tell: Option<(Arc<ready::Log>, String)>,
}

/// The warm-up turn while it runs.
struct Warming {
    at: Instant,
    thread_id: Option<Value>,
    thread_ms: Option<i64>,
    first_text_ms: Option<i64>,
    usage: Option<Value>,
    done: bool,
}

impl WarmUp {
    fn told(&self, w: &Warming, status: &str, error: Option<&str>) {
        let Some((log, id)) = &self.tell else {
            return;
        };
        let mut facts = json!({"status": status, "model": self.model, "effort": WARM_UP_EFFORT,
            "instructions": self.instructions, "thread_ms": w.thread_ms, "first_text_ms": w.first_text_ms,
            "total_ms": w.at.elapsed().as_millis() as i64});
        if let Some(e) = error {
            facts["error"] = json!(e);
        }
        if let Some(u) = &w.usage {
            facts["usage"] = u.clone();
        }
        log.warm_up("codex", id, facts);
    }
}

/// The warm-up's token usage as FERB names it (Codex's `tokenUsage.last`).
fn warm_usage(params: &Value) -> Option<Value> {
    let last = params.get("tokenUsage")?.get("last")?;
    Some(json!({
        "input_tokens": last.get("inputTokens").cloned().unwrap_or(Value::Null),
        "cached_input_tokens": last.get("cachedInputTokens").cloned().unwrap_or(Value::Null),
        "output_tokens": last.get("outputTokens").cloned().unwrap_or(Value::Null),
        "reasoning_tokens": last.get("reasoningOutputTokens").cloned().unwrap_or(Value::Null),
    }))
}

/// A spare's program until a call takes it: `initialize` and `initialized` sent, the warm-up turn when it has one,
/// its output read meanwhile (what stdout says after the answer is kept for the run, but for the warm-up's own;
/// stderr's lines are its trace before any model request), and its pipes handed over when taken. A [`why`] code when
/// its program ended, failed `initialize` or said too much, or when a call came before its warm-up finished.
async fn life(
    mut stdin: Write,
    stdout: Read,
    stderr: Option<Read>,
    mut take: oneshot::Receiver<()>,
    warm: Option<WarmUp>,
) -> Result<Pipes, &'static str> {
    let mut out = Lines::new(stdout);
    let mut err = stderr.map(Lines::new);
    let mut err_open = err.is_some();
    let mut kept: Vec<u8> = Vec::new();
    write_line(&mut stdin, &initialize_frame())
        .await
        .map_err(|_| why::CRASHED)?;
    let mut ready = false;
    let mut last_id = 1;
    let mut warming: Option<Warming> = None;
    let mut warm_thread: Option<Value> = None;
    let cut = |w: &Option<Warming>| {
        if let (Some(spec), Some(w)) = (&warm, w) {
            if !w.done {
                spec.told(w, "cut", Some("a message came first"));
            }
        }
    };
    loop {
        tokio::select! {
            biased;
            got = &mut take, if ready || warm.is_some() => {
                if got.is_err() {
                    cut(&warming);
                    return Err(why::CRASHED);
                }
                if !ready {
                    return Err(why::STARTING);
                }
                if warming.as_ref().is_some_and(|w| !w.done) {
                    cut(&warming);
                    return Err(why::WARMING);
                }
                break;
            }
            line = out.next() => match line {
                Ok(Line::Text(raw)) => {
                    if !ready {
                        if let Some(answer) = answer_to(&raw, 1) {
                            if answer.is_none() {
                                return Err(why::CRASHED);
                            }
                            write_line(&mut stdin, &initialized_frame()).await.map_err(|_| why::CRASHED)?;
                            ready = true;
                            if let Some(w) = &warm {
                                last_id = 2;
                                warming = Some(Warming {
                                    at: Instant::now(),
                                    thread_id: None,
                                    thread_ms: None,
                                    first_text_ms: None,
                                    usage: None,
                                    done: false,
                                });
                                let frame = json!({"id": 2, "method": "thread/start", "params": w.thread});
                                write_line(&mut stdin, &frame).await.map_err(|_| why::CRASHED)?;
                            }
                            continue;
                        }
                    }
                    if let (Some(spec), Some(w)) = (&warm, warming.as_mut()) {
                        if !w.done && warm_line(&mut stdin, spec, w, &raw, &mut last_id).await? {
                            if w.done {
                                warm_thread = w.thread_id.clone();
                            }
                            continue;
                        }
                    }
                    if warm_thread.is_some() && on_thread(&raw, warm_thread.as_ref()) {
                        continue;
                    }
                    kept.extend_from_slice(&raw);
                    if kept.len() > KEPT_LIMIT {
                        cut(&warming);
                        return Err(why::CRASHED);
                    }
                }
                _ => {
                    cut(&warming);
                    return Err(why::CRASHED);
                }
            },
            line = next_of(&mut err), if err_open => {
                if matches!(line, Ok(Line::Eof) | Err(_)) {
                    err_open = false;
                }
            }
        }
    }
    Ok(Pipes {
        stdin,
        stdout: out.unread(kept),
        stderr: err,
        last_id,
    })
}

/// Whether a frame names this thread (a notification of the warm-up's).
fn on_thread(raw: &[u8], thread: Option<&Value>) -> bool {
    let Some(thread) = thread else {
        return false;
    };
    let Some(Ok(Value::Object(obj))) = std::str::from_utf8(raw).ok().map(ferb_py::json::loads)
    else {
        return false;
    };
    obj.get("params")
        .and_then(|p| p.get("threadId"))
        .is_some_and(|t| t == thread)
}

/// One stdout frame while the warm-up runs: whether it was the warm-up's own (then dropped). The warm-up's answers
/// start its turn and end it; its notifications give its first text, usage and end. A failed warm-up is told and the
/// spare stays usable.
async fn warm_line(
    stdin: &mut Write,
    spec: &WarmUp,
    w: &mut Warming,
    raw: &[u8],
    last_id: &mut i64,
) -> Result<bool, &'static str> {
    let ms = |w: &Warming| w.at.elapsed().as_millis() as i64;
    if let Some(answer) = answer_to(raw, 2) {
        let id = answer
            .as_ref()
            .and_then(|r| r.get("thread"))
            .and_then(|t| t.get("id"))
            .cloned();
        match id {
            Some(id) => {
                w.thread_ms = Some(ms(w));
                w.thread_id = Some(id.clone());
                *last_id = 3;
                let frame = json!({"id": 3, "method": "turn/start", "params": {"threadId": id,
                    "input": [{"type": "text", "text": WARM_UP_TEXT}], "effort": WARM_UP_EFFORT,
                    "outputSchema": null, "environments": []}});
                write_line(stdin, &frame).await.map_err(|_| why::CRASHED)?;
            }
            None => {
                w.done = true;
                spec.told(w, "failed", Some("its thread didn't start"));
            }
        }
        return Ok(true);
    }
    if let Some(answer) = answer_to(raw, 3) {
        if answer.is_none() {
            w.done = true;
            spec.told(w, "failed", Some("its turn didn't start"));
        }
        return Ok(true);
    }
    if !on_thread(raw, w.thread_id.as_ref()) {
        return Ok(false);
    }
    let obj = std::str::from_utf8(raw)
        .ok()
        .and_then(|t| ferb_py::json::loads(t).ok())
        .unwrap_or(Value::Null);
    let params = obj.get("params").cloned().unwrap_or(Value::Null);
    match obj
        .get("method")
        .and_then(Value::as_str)
        .unwrap_or_default()
    {
        "item/agentMessage/delta" if w.first_text_ms.is_none() => w.first_text_ms = Some(ms(w)),
        "thread/tokenUsage/updated" => w.usage = warm_usage(&params),
        "turn/completed" => {
            w.done = true;
            let turn = params.get("turn").cloned().unwrap_or(Value::Null);
            let status = turn
                .get("status")
                .and_then(Value::as_str)
                .unwrap_or("unknown")
                .to_string();
            let error = turn
                .get("error")
                .filter(|e| ferb_py::value::truthy(e))
                .map(|_| "Codex reported an error");
            spec.told(w, &status, error);
        }
        _ => {}
    }
    Ok(true)
}

/// A new spare for this call's settings: today's start up to `initialize` (sent by [`life`]), and the warm-up turn
/// when the call has it on (ORCH-781's trial).
fn spawn_spare(
    rt: &CodexRuntime,
    token_used: bool,
    tell: Option<(Arc<ready::Log>, String)>,
) -> Result<Spare, RuntimeError> {
    let Some(home) = codex_home(&rt.ferb_home) else {
        return Err(RuntimeError::account_error("auth_required", None));
    };
    let folder = new_folder(&rt.host.temp_root)?;
    let made = (|| -> Result<_, RuntimeError> {
        let source = home.join("auth.json");
        let copy = folder.isolated.join("auth.json");
        let original = read_sign_in(&source)?;
        private_write(&copy, &original)?;
        user_home(rt)?;
        let token = token_used.then(|| folder.root.join("run-token"));
        let (argv, env) = program(rt, &folder.isolated, token.as_deref())?;
        let mut spec = Spawn::new(argv.clone(), env.clone());
        spec.cwd = Some(folder.workdir.clone());
        let child = rt.host.spawner.spawn(spec)?;
        Ok((
            Auth {
                source,
                copy,
                original,
            },
            argv,
            env,
            child,
        ))
    })();
    let (auth, argv, env, mut child) = match made {
        Ok(m) => m,
        Err(e) => {
            let _ = fs::remove_dir_all(&folder.root);
            return Err(e);
        }
    };
    let (stdin, stdout) = (child.stdin.take(), child.stdout.take());
    let (Some(stdin), Some(stdout)) = (stdin, stdout) else {
        child.control.kill();
        let _ = fs::remove_dir_all(&folder.root);
        return Err(RuntimeError::protocol("Codex runtime input is unavailable"));
    };
    let warm = rt.warm_up.then(|| {
        let system = rt
            .host
            .caches
            .front_system
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .clone();
        let request = ferb_core::types::ModelRequest {
            system: system.clone().unwrap_or_default(),
            parts: Vec::new(),
            cacheable: 0,
            images: Vec::new(),
        };
        let mut thread = start_params(rt, &request, &folder.workdir);
        if rt.names_ferb_server(token_used) {
            // decision: RUN-505 — no run token exists yet: FERB's tool server stays off for the warm-up's thread, so
            // the run's thread is the first to start it, with its token (journal 347)
            let mut off = serde_json::Map::new();
            off.insert(super::MCP_ENABLED_KEY.into(), Value::Bool(false));
            thread["config"] = Value::Object(off);
        }
        WarmUp {
            thread,
            instructions: if system.is_some() {
                "front_door"
            } else {
                "none"
            },
            model: rt.model.clone(),
            tell: tell.clone(),
        }
    });
    let (tx, rx) = oneshot::channel();
    let life = tokio::spawn(life(stdin, stdout, child.stderr.take(), rx, warm));
    Ok(Spare {
        id: 0,
        argv,
        env,
        born: Instant::now(),
        trigger: ready::trigger::TYPING,
        parts: Parts {
            folder: Some(folder),
            auth,
            control: Some(child.control),
            life: Some(life),
            take: Some(tx),
            expiry: None,
            tell: None,
        },
    })
}

/// Ends a spare, telling why: its input closed (Codex ends on it), killed if it hasn't ended soon after, a sign-in
/// Codex refreshed meanwhile published, its folder removed.
async fn end(mut parts: Parts, why: &'static str) {
    if let Some(t) = parts.tell.take() {
        t.ended(why);
    }
    if let Some(e) = parts.expiry.take() {
        e.abort();
    }
    if let Some(l) = parts.life.take() {
        l.abort();
        let _ = l.await;
    }
    if let Some(c) = parts.control.take() {
        if tokio::time::timeout(END_WAIT, c.wait()).await.is_err() {
            c.kill();
            c.wait().await;
        }
    }
    if let Some(f) = parts.folder.take() {
        save_refresh(&mut parts.auth);
        let _ = fs::remove_dir_all(&f.root);
        drop(f.lock);
    }
}

impl Spares {
    /// Spares that end after `idle` unused.
    pub fn with_idle(idle: Duration) -> Spares {
        Spares {
            inner: Mutex::new(Inner::default()),
            ids: AtomicU64::new(0),
            idle,
        }
    }

    fn lock(&self) -> std::sync::MutexGuard<'_, Inner> {
        self.inner.lock().unwrap_or_else(|e| e.into_inner())
    }

    /// How many are kept (started or ready).
    pub fn kept(&self) -> usize {
        self.lock().by_key.len()
    }

    /// Every one kept for settings other than `key`, out of the pool.
    fn others(&self, key: &str) -> Vec<Spare> {
        let mut inner = self.lock();
        let gone: Vec<String> = inner
            .by_key
            .keys()
            .filter(|k| k.as_str() != key)
            .cloned()
            .collect();
        gone.iter().filter_map(|k| inner.by_key.remove(k)).collect()
    }

    /// Starts one for this call's settings unless one is kept for them already (or the daemon is stopping); whether
    /// it started one. One kept for other settings is ended (ORCH-781: one front door). Its program starts now;
    /// `initialize` (and the warm-up) are sent by its own task.
    pub fn fill(self: &Arc<Self>, rt: &CodexRuntime, token_used: bool, trigger: &str) -> bool {
        let Some(key) = key_of(rt, token_used) else {
            return false;
        };
        for s in self.others(&key) {
            tokio::spawn(end(s.parts, why::SETTINGS));
        }
        // ENG-24: the kept one is looked at (its program asked) with the lock let go
        let kept = {
            let mut inner = self.lock();
            if inner.closed {
                return false;
            }
            inner.by_key.remove(&key)
        };
        if let Some(s) = kept {
            if s.alive() {
                let back = {
                    let mut inner = self.lock();
                    if inner.closed || inner.by_key.contains_key(&key) {
                        Some(s)
                    } else {
                        inner.by_key.insert(key, s);
                        None
                    }
                };
                if let Some(s) = back {
                    tokio::spawn(end(s.parts, why::SETTINGS));
                }
                return false;
            }
            tokio::spawn(end(s.parts, why::CRASHED));
        }
        let id = self.ids.fetch_add(1, Ordering::SeqCst) + 1;
        let log = rt.host.caches.ready.clone();
        let name = ready::id_of("codex", id);
        let Ok(mut spare) = spawn_spare(rt, token_used, Some((log.clone(), name.clone()))) else {
            return false;
        };
        spare.id = id;
        spare.trigger = ready::trigger::known(trigger);
        log.started(&ready::Started {
            runtime: "codex".into(),
            id: name.clone(),
            trigger: spare.trigger.into(),
            pid: spare.parts.control.as_ref().and_then(|c| c.pid()),
            model: rt.model.clone(),
            effort: rt.sent_effort().unwrap_or_default(),
        });
        spare.parts.tell = Some(Tell {
            log,
            id: name,
            born: spare.born,
        });
        let weak: Weak<Spares> = Arc::downgrade(self);
        let (k, idle) = (key.clone(), self.idle);
        spare.parts.expiry = Some(tokio::spawn(async move {
            tokio::time::sleep(idle).await;
            if let Some(pool) = weak.upgrade() {
                pool.expire(&k, id).await;
            }
        }));
        let left = {
            let mut inner = self.lock();
            if inner.closed || inner.by_key.contains_key(&key) {
                Some(spare)
            } else {
                inner.by_key.insert(key, spare);
                None
            }
        };
        match left {
            Some(s) => {
                let closed = self.lock().closed;
                tokio::spawn(end(s.parts, if closed { why::QUIT } else { why::SETTINGS }));
                false
            }
            None => true,
        }
    }

    /// The idle limit passed: the spare `id` is ended if it is still kept.
    async fn expire(&self, key: &str, id: u64) {
        let spare = {
            let mut inner = self.lock();
            match inner.by_key.get(key) {
                Some(s) if s.id == id => inner.by_key.remove(key),
                _ => None,
            }
        };
        if let Some(mut s) = spare {
            // this task is the expiry: let it go, not abort itself
            drop(s.parts.expiry.take());
            end(s.parts, why::IDLE).await;
        }
    }

    /// The spare kept for this call's settings, when usable (see the module); it is never kept for another call. One
    /// kept for other settings is ended (the call's settings changed).
    pub(super) async fn take(&self, rt: &CodexRuntime, token_used: bool) -> Take {
        let Some(key) = key_of(rt, token_used) else {
            return Take::None;
        };
        let (mine, others) = {
            let mine = self.lock().by_key.remove(&key);
            (mine, self.others(&key))
        };
        let mut refused = None;
        for s in others {
            refused = Some(Take::Refused(
                "the call's settings changed",
                why::SETTINGS,
                s.which(),
            ));
            tokio::spawn(end(s.parts, why::SETTINGS));
        }
        let Some(mut spare) = mine else {
            return refused.unwrap_or(Take::None);
        };
        if let Some(e) = spare.parts.expiry.take() {
            e.abort();
        }
        let which = spare.which();
        if let Some((words, code)) = self.refusal(&spare, rt, token_used) {
            tokio::spawn(end(spare.parts, code));
            return Take::Refused(words, code, which);
        }
        if let Some(t) = spare.parts.take.take() {
            let _ = t.send(());
        }
        let pipes = match spare.parts.life.take() {
            Some(l) => l.await.unwrap_or(Err(why::CRASHED)),
            None => Err(why::CRASHED),
        };
        let pipes = match pipes {
            Ok(p) => p,
            Err(code) => {
                let words = match code {
                    why::WARMING => "its warm-up hadn't finished",
                    why::STARTING => "it was still starting",
                    _ => "its program didn't start",
                };
                tokio::spawn(end(spare.parts, code));
                return Take::Refused(words, code, which);
            }
        };
        let Some(control) = spare.parts.control.take() else {
            return Take::Refused("its program didn't start", why::CRASHED, which);
        };
        let (id, age_ms, trigger) = which.unwrap_or_default();
        Take::Taken(Box::new(Taken {
            folder: spare.parts.folder.take(),
            original: std::mem::take(&mut spare.parts.auth.original),
            ready: Some(Ready {
                control,
                stdin: pipes.stdin,
                stdout: pipes.stdout,
                stderr: pipes.stderr,
                last_id: pipes.last_id,
            }),
            id,
            age_ms,
            trigger,
            // journal 347: told by the run, once its thread opened on it or didn't
            tell: Some(TakenTell(spare.parts.tell.take())),
        }))
    }

    /// Why a kept spare may not be used for this call, if it may not: words and a [`why`] code.
    fn refusal(
        &self,
        spare: &Spare,
        rt: &CodexRuntime,
        token_used: bool,
    ) -> Option<(&'static str, &'static str)> {
        if !spare.alive() {
            return Some(("its program ended", why::CRASHED));
        }
        if spare.born.elapsed() >= self.idle {
            return Some(("it waited past the idle limit", why::IDLE));
        }
        if fs::read(&spare.parts.auth.source).ok().as_deref()
            != Some(spare.parts.auth.original.as_slice())
        {
            return Some(("FERB's sign-in changed", why::SIGN_IN));
        }
        let Some(folder) = spare.parts.folder.as_ref() else {
            return Some(("its program didn't start", why::CRASHED));
        };
        let token = token_used.then(|| folder.root.join("run-token"));
        match program(rt, &folder.isolated, token.as_deref()) {
            Ok((argv, env)) if argv == spare.argv && env == spare.env => None,
            _ => Some(("the call's settings changed", why::SETTINGS)),
        }
    }

    /// ORCH-781: every one kept ended because the front door's settings changed (another runtime was chosen).
    pub async fn end_all(&self, why: &'static str) {
        let all: Vec<Spare> = {
            let mut inner = self.lock();
            inner.by_key.drain().map(|(_, s)| s).collect()
        };
        for s in all {
            end(s.parts, why).await;
        }
    }

    /// The daemon's stop: every spare ended (its program gone before this returns) and no new one started.
    pub async fn close_all(&self) {
        let all: Vec<Spare> = {
            let mut inner = self.lock();
            inner.closed = true;
            inner.by_key.drain().map(|(_, s)| s).collect()
        };
        for s in all {
            end(s.parts, why::QUIT).await;
        }
    }
}

/// RUN-494: after a start of a call that takes spares, one is started for the next call like it (in its own task, so
/// the start doesn't wait for it).
pub(super) fn refill(rt: &CodexRuntime, token_used: bool, trigger: &'static str) {
    if !rt.spare || tokio::runtime::Handle::try_current().is_err() {
        return;
    }
    let pool = rt.host.caches.spares.clone();
    let rt = rt.clone();
    tokio::spawn(async move {
        pool.fill(&rt, token_used, trigger);
    });
}

/// The shared runtime interface's `prepare` for Codex: a spare for this call's settings, if it takes spares.
pub(super) fn prepare(rt: &CodexRuntime, with_token: bool, trigger: &str) {
    refill(
        rt,
        rt.mode == Mode::Worker || with_token,
        ready::trigger::known(trigger),
    );
}
