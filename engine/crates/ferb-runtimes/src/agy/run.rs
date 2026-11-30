//! One agy run over ACP: its folder and agent, the program (fresh, or one started ahead, [`super::spare`]),
//! `initialize`, the run's `session/new` with FERB's tool bridge, `session/set_model`, `session/prompt`; the stdout
//! reader that answers agy's requests and holds the item gate; the events; and the clean-up that ends the turn
//! (`session/cancel`), closes agy's input, reaps it and removes the run's folder.

use std::collections::{BTreeSet, HashMap};
use std::fs;
use std::os::fd::AsRawFd;
use std::os::unix::fs::{DirBuilderExt, OpenOptionsExt};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use ferb_core::timing::{CallTimer, Steps};
use ferb_core::types::{ModelRequest, RunHandle, RuntimeEventKind as K, Task};
use serde_json::{json, Map, Value};
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::sync::{mpsc, oneshot};
use tokio::task::JoinHandle;
use tokio::time::Instant;

use super::*;
use crate::codex::stream::{Line, Lines, Read, Write};
use crate::codex::token_hex;
use crate::error::{Raised, RuntimeError};
use crate::gen::{Closed, EventStream, Yielder};
use crate::process::{ProcControl, Spawn};
use crate::run::{event, RunControl, Started};

type Answer = Result<Map<String, Value>, RuntimeError>;
type Waiter = oneshot::Sender<Answer>;

/// What the stdout reader hands the run's events, in the order agy wrote it.
enum Note {
    /// A `session/update` notification's `params`.
    Update(Value),
    /// The run's `session/prompt` answer: its result, or its error object.
    Prompt(Result<Map<String, Value>, Value>),
    /// The transport closed or failed.
    Closed(RuntimeError),
}

struct State {
    closed: bool,
    cancelled: bool,
    /// A cancel is ending the turn (`session/cancel` sent): nothing after it is an error or an event.
    ending: bool,
    /// The prompt's answer came.
    turn_done: bool,
    request_id: i64,
    waiters: HashMap<i64, Waiter>,
    session: Option<String>,
    prompt_id: Option<i64>,
    violation: Option<(BTreeSet<String>, Value)>,
    /// The tools the model was offered, as the final event's `tools_seen` (the worker's tools-not-loaded check reads
    /// it): agy reports no catalog, so these are FERB's tools as FERB declared them to its agent (agy's names), none
    /// for a run without a token.
    seen: BTreeSet<String>,
    /// ORCH-760: agy's last `usage_update` `used`.
    context_tokens: Option<i64>,
    timer: CallTimer,
    /// RUN-477: the prompt answer's usage until the run's events carry it.
    usage_left: Option<Map<String, Value>>,
    model_id: String,
}

/// The run's own folder in the temporary folder: its lock (held while the run lives, so a start's sweep leaves it),
/// its agy folder (`--gemini-dir`, FERB's agent inside) and its work folder (`cwd`).
pub(super) struct Folder {
    pub(super) root: PathBuf,
    pub(super) lock: fs::File,
    pub(super) gemini: PathBuf,
    pub(super) workdir: PathBuf,
}

impl Folder {
    pub(super) fn token_file(&self) -> PathBuf {
        self.root.join("run-token")
    }
    pub(super) fn agent_path(gemini: &Path) -> PathBuf {
        gemini
            .join("config")
            .join("agents")
            .join(format!("{AGENT}.md"))
    }
}

fn mkdir_private(path: &Path) -> std::io::Result<()> {
    fs::DirBuilder::new().mode(0o700).create(path)
}

/// A new [`Folder`]; nothing is left behind when it fails.
pub(super) fn new_folder(temp_root: &Path) -> Result<Folder, RuntimeError> {
    let mut root = None;
    for _ in 0..100 {
        let path = temp_root.join(format!("{RUN_PREFIX}{}", token_hex(4)));
        match mkdir_private(&path) {
            Ok(()) => {
                root = Some(path);
                break;
            }
            Err(e) if e.kind() == std::io::ErrorKind::AlreadyExists => continue,
            Err(e) => return Err(e.into()),
        }
    }
    let Some(root) = root else {
        return Err(RuntimeError::protocol("no usable folder for the agy run"));
    };
    let made = (|| -> std::io::Result<Folder> {
        let lock = fs::OpenOptions::new()
            .read(true)
            .write(true)
            .create(true)
            .truncate(false)
            .mode(0o600)
            .open(root.join(crate::codex::RUN_LOCK))?;
        // SAFETY: flock on a descriptor we own; held while this run lives so a start's sweep leaves its folder.
        if unsafe { libc::flock(lock.as_raw_fd(), libc::LOCK_EX) } != 0 {
            return Err(std::io::Error::last_os_error());
        }
        let gemini = root.join("gemini");
        let workdir = root.join("work");
        mkdir_private(&gemini)?;
        mkdir_private(&gemini.join("config"))?;
        mkdir_private(&gemini.join("config").join("agents"))?;
        mkdir_private(&workdir)?;
        Ok(Folder {
            root: root.clone(),
            lock,
            gemini,
            workdir,
        })
    })();
    made.map_err(|e| {
        let _ = fs::remove_dir_all(&root);
        e.into()
    })
}

/// An owner-only file, truncated.
pub(super) fn private_write(path: &Path, data: &[u8]) -> std::io::Result<()> {
    crate::codex::private_write(path, data)
}

/// One live agy run: everything its reader, its events and its control share.
pub struct AgyRun {
    rt: AgyRuntime,
    run_id: String,
    st: Mutex<State>,
    proc: Mutex<Option<Arc<dyn ProcControl>>>,
    stdin: tokio::sync::Mutex<Option<Write>>,
    notes_tx: mpsc::UnboundedSender<Note>,
    notes_rx: tokio::sync::Mutex<mpsc::UnboundedReceiver<Note>>,
    tasks: Mutex<Vec<JoinHandle<()>>>,
    folder: Mutex<Option<Folder>>,
    deadline: Option<Instant>,
    cleanup_done: tokio::sync::Mutex<bool>,
    /// Told when the prompt was answered or the transport closed (a cancel waits for it).
    turn_end: tokio::sync::Notify,
}

fn timer_now(rt: &AgyRuntime) -> ferb_core::timing::Now {
    let m = rt.monotonic.clone();
    Box::new(move || m())
}

/// How one events loop ended.
enum Exit {
    Closed,
    Fail(RuntimeError),
}

impl From<Closed> for Exit {
    fn from(_: Closed) -> Self {
        Exit::Closed
    }
}

impl From<RuntimeError> for Exit {
    fn from(e: RuntimeError) -> Self {
        Exit::Fail(e)
    }
}

impl From<Raised> for Exit {
    fn from(e: Raised) -> Self {
        Exit::Fail(RuntimeError::Raised(e))
    }
}

/// agy's error object as FERB says it: "Authentication required" (its code) is the account fact `signed_out`;
/// anything else its own message and code, through FERB's redaction.
pub fn failure(prefix: &str, error: Option<&Value>, redact: &Redact) -> RuntimeError {
    let code = error.and_then(|e| e.get("code")).and_then(Value::as_i64);
    if code == Some(AUTH_REQUIRED) {
        return RuntimeError::Protocol {
            message: "agy isn't signed in to Google: run agy in a terminal once and sign in".into(),
            overflow: false,
            account: "signed_out".into(),
            empty: false,
        };
    }
    let mut text = prefix.to_string();
    if let Some(m) = error
        .and_then(|e| e.get("message"))
        .and_then(Value::as_str)
        .filter(|m| !m.is_empty())
    {
        text.push_str(": ");
        text.push_str(m);
    }
    if let Some(c) = code {
        text.push_str(&format!(" (code {c})"));
    }
    RuntimeError::protocol(redact(&text))
}

impl AgyRun {
    fn lock(&self) -> std::sync::MutexGuard<'_, State> {
        self.st.lock().unwrap_or_else(|e| e.into_inner())
    }

    fn proc(&self) -> Option<Arc<dyn ProcControl>> {
        self.proc.lock().ok().and_then(|p| p.clone())
    }

    fn kill(&self) {
        if let Some(p) = self.proc() {
            if p.returncode().is_none() {
                p.kill();
            }
        }
    }

    fn close_transport(&self, error: RuntimeError) {
        let waiters: Vec<Waiter> = {
            let mut st = self.lock();
            if st.closed {
                return;
            }
            st.closed = true;
            st.waiters.drain().map(|(_, w)| w).collect()
        };
        for w in waiters {
            let _ = w.send(Err(error.clone()));
        }
        let _ = self.notes_tx.send(Note::Closed(error));
        self.turn_end.notify_waiters();
    }

    async fn write(&self, message: &Value) -> Result<(), RuntimeError> {
        let mut stdin = self.stdin.lock().await;
        let Some(w) = stdin.as_mut() else {
            return Err(RuntimeError::protocol("agy's input is unavailable"));
        };
        let line = format!("{}\n", ferb_py::json::dumps(message));
        w.write_all(line.as_bytes()).await?;
        w.flush().await?;
        Ok(())
    }

    fn next_id(&self) -> Result<(i64, oneshot::Receiver<Answer>), RuntimeError> {
        let mut st = self.lock();
        if st.closed || st.cancelled {
            return Err(RuntimeError::protocol("agy run is closed"));
        }
        st.request_id += 1;
        let id = st.request_id;
        let (tx, rx) = oneshot::channel();
        st.waiters.insert(id, tx);
        Ok((id, rx))
    }

    /// One request and its answer's `result`.
    async fn rpc(&self, method: &str, params: Value) -> Result<Map<String, Value>, RuntimeError> {
        let (id, rx) = self.next_id()?;
        let out = async {
            self.write(&json!({"jsonrpc": "2.0", "id": id, "method": method, "params": params}))
                .await?;
            let obj = match rx.await {
                Ok(r) => r?,
                Err(_) => return Err(RuntimeError::protocol("agy run closed")),
            };
            match obj.get("result") {
                Some(Value::Object(result)) if obj.get("error").is_none() => Ok(result.clone()),
                _ => Err(failure(
                    &format!("agy could not complete {method}"),
                    obj.get("error"),
                    &self.rt.redact,
                )),
            }
        }
        .await;
        self.lock().waiters.remove(&id);
        out
    }

    /// The violation (named as Codex's: the tool, and the item that carried it); the program killed at once.
    fn violate(&self, name: String, item: Value) {
        {
            let mut st = self.lock();
            if st.violation.is_none() {
                st.violation = Some(([name].into_iter().collect(), item));
            }
        }
        self.kill();
    }

    /// RUN-492's item gate: whether this tool is one of the run's FERB tools.
    fn allows(&self, tool: &str) -> bool {
        self.rt.allowed.contains(tool)
    }

    /// Ends the run: the turn cancelled in agy first (waiting at most [`END_WAIT_S`] for its answer), agy's input
    /// closed (it ends on it), killed if it hasn't ended soon after, reaped, its readers stopped and its folder removed.
    pub async fn cancel(&self) {
        let pending = {
            let mut st = self.lock();
            let p = !st.closed && !st.cancelled && !st.turn_done && st.prompt_id.is_some();
            if p {
                st.ending = true;
            }
            p.then(|| st.session.clone()).flatten()
        };
        if let Some(session) = pending {
            let ended = self.turn_end.notified();
            tokio::pin!(ended);
            ended.as_mut().enable();
            let wait = async {
                let _ = self
                    .write(&json!({"jsonrpc": "2.0", "method": "session/cancel",
                        "params": {"sessionId": session}}))
                    .await;
                let done = {
                    let st = self.lock();
                    st.turn_done || st.closed
                };
                if !done {
                    ended.await;
                }
            };
            let _ = tokio::time::timeout(Duration::from_secs_f64(END_WAIT_S), wait).await;
        }
        self.lock().cancelled = true;
        self.close_transport(RuntimeError::protocol("agy run closed"));
        let mut done = self.cleanup_done.lock().await;
        self.stdin.lock().await.take();
        if let Some(p) = self.proc() {
            if p.returncode().is_none()
                && tokio::time::timeout(Duration::from_secs_f64(END_WAIT_S), p.wait())
                    .await
                    .is_err()
            {
                p.kill();
                p.wait().await;
            }
        }
        let tasks: Vec<JoinHandle<()>> = self
            .tasks
            .lock()
            .map(|mut t| t.drain(..).collect())
            .unwrap_or_default();
        for t in tasks {
            t.abort();
            let _ = t.await;
        }
        if *done {
            return;
        }
        if let Some(f) = self.folder.lock().ok().and_then(|mut f| f.take()) {
            let _ = fs::remove_dir_all(&f.root);
            drop(f.lock);
        }
        *done = true;
    }
}

/// The run's program: its control, its input and the readers of its output.
async fn attach(
    run: &Arc<AgyRun>,
    control: Arc<dyn ProcControl>,
    stdin: Option<Write>,
    stdout: Option<Lines<Read>>,
    drain: Option<JoinHandle<()>>,
) {
    *run.proc.lock().unwrap_or_else(|e| e.into_inner()) = Some(control);
    *run.stdin.lock().await = stdin;
    let mut tasks = Vec::new();
    if let Some(d) = drain {
        tasks.push(d);
    }
    if let Some(stdout) = stdout {
        tasks.push(tokio::spawn(dispatch(run.clone(), stdout)));
    }
    run.tasks
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .extend(tasks);
}

/// agy's stderr, read to its end and dropped (agy logs to the run's own `--log-file`; what reaches stderr is
/// unredacted, so it never reaches FERB's own logs).
pub(super) fn drain(stderr: Option<Read>) -> Option<JoinHandle<()>> {
    let mut err = stderr?;
    Some(tokio::spawn(async move {
        let mut buf = [0u8; 8192];
        while matches!(err.read(&mut buf).await, Ok(n) if n > 0) {}
    }))
}

/// The only stdout reader: answers go to their requests, the prompt's answer and the session's updates to the run's
/// events in order, agy's own requests are answered here (FERB's tools allowed, anything else a violation), and
/// any tool outside FERB's stops the run at once.
async fn dispatch(run: Arc<AgyRun>, mut lines: Lines<Read>) {
    let failure = loop {
        let raw = match lines.next().await {
            Ok(Line::Text(l)) => l,
            Ok(Line::Eof) => break RuntimeError::protocol("agy ended before its turn did"),
            Ok(Line::TooLong) | Err(_) => {
                break RuntimeError::protocol("agy's protocol transport closed or failed")
            }
        };
        let obj = match std::str::from_utf8(&raw)
            .ok()
            .and_then(|t| ferb_py::json::loads(t).ok())
        {
            Some(Value::Object(m)) => m,
            _ => break RuntimeError::protocol("agy returned an invalid protocol message"),
        };
        if obj.contains_key("method") && obj.contains_key("id") {
            match client_request(&run, &obj).await {
                Ok(()) => continue,
                Err(e) => break e,
            }
        }
        if let Some(id) = obj.get("id") {
            let key = id.as_i64();
            let prompt = key.is_some() && run.lock().prompt_id == key;
            if prompt {
                let answer = match obj.get("result") {
                    Some(Value::Object(r)) if obj.get("error").is_none() => Ok(r.clone()),
                    _ => Err(obj.get("error").cloned().unwrap_or(Value::Null)),
                };
                {
                    let mut st = run.lock();
                    st.turn_done = true;
                    if let Ok(r) = &answer {
                        st.usage_left = r.get("usage").and_then(Value::as_object).cloned();
                    }
                }
                let _ = run.notes_tx.send(Note::Prompt(answer));
                run.turn_end.notify_waiters();
            } else if let Some(k) = key {
                let w = run.lock().waiters.remove(&k);
                if let Some(w) = w {
                    let _ = w.send(Ok(obj));
                }
            }
            continue;
        }
        if obj.get("method").and_then(Value::as_str) != Some("session/update") {
            continue;
        }
        let params = obj.get("params").cloned().unwrap_or(Value::Null);
        let update = params.get("update").cloned().unwrap_or(Value::Null);
        let kind = update.get("sessionUpdate").and_then(Value::as_str);
        if matches!(kind, Some("tool_call" | "tool_call_update")) {
            let tool = tool_of(&update);
            if !run.allows(&tool) {
                // decision: RUN-492 — any tool not FERB's stops the run (RUN-405's item gate)
                run.violate(
                    tool.clone(),
                    json!({"kind": kind, "tool": tool, "toolCallId": update.get("toolCallId")}),
                );
                break RuntimeError::protocol("agy attempted a tool outside FERB's");
            }
        }
        let _ = run.notes_tx.send(Note::Update(params));
    };
    run.close_transport(failure);
}

/// One request agy sent FERB. A permission for one of the run's FERB tools is allowed (FERB's gateway decides the
/// call, as Codex's approval mode leaves it to it); a permission for anything else, and every other request (FERB
/// offers agy no files, terminals or questions), is answered no and is the run's violation.
async fn client_request(run: &Arc<AgyRun>, obj: &Map<String, Value>) -> Result<(), RuntimeError> {
    let id = obj.get("id").cloned().unwrap_or(Value::Null);
    let method = ferb_py::value::py_str(obj.get("method").unwrap_or(&Value::Null));
    let params = obj.get("params").cloned().unwrap_or(Value::Null);
    if method == "session/request_permission" {
        let call = params.get("toolCall").cloned().unwrap_or(Value::Null);
        let tool = tool_of(&call);
        let options: Vec<Value> = params
            .get("options")
            .and_then(Value::as_array)
            .cloned()
            .unwrap_or_default();
        if run.allows(&tool) {
            let pick = options
                .iter()
                .find(|o| o.get("kind").and_then(Value::as_str) == Some("allow_once"))
                .and_then(|o| o.get("optionId").cloned());
            let outcome = match pick {
                Some(o) => json!({"outcome": "selected", "optionId": o}),
                None => json!({"outcome": "cancelled"}),
            };
            run.write(&json!({"jsonrpc": "2.0", "id": id, "result": {"outcome": outcome}}))
                .await?;
            return Ok(());
        }
        let _ = run
            .write(&json!({"jsonrpc": "2.0", "id": id, "result": {"outcome": {"outcome": "cancelled"}}}))
            .await;
        run.violate(tool.clone(), json!({"kind": "permission", "tool": tool}));
        return Err(RuntimeError::protocol(format!(
            "agy asked to run a tool outside FERB's ({tool})"
        )));
    }
    let _ = run
        .write(
            &json!({"jsonrpc": "2.0", "id": id, "error": {"code": -32601,
            "message": "FERB offers agy no client methods"}}),
        )
        .await;
    run.violate(
        format!("client request {method}"),
        json!({"kind": "clientRequest", "method": method}),
    );
    Err(RuntimeError::protocol(format!(
        "agy requested a client action FERB doesn't offer ({method})"
    )))
}

/// The pinned floor of agy's version, checked once per binary per daemon (the daemon's shared caches); a refusal is
/// never remembered.
async fn ensure_version(rt: &AgyRuntime) -> Result<(), RuntimeError> {
    let known = rt
        .host
        .caches
        .checked
        .lock()
        .map(|c| c.contains(&rt.binary))
        .unwrap_or(false);
    if known {
        return Ok(());
    }
    let mut spec = Spawn::new(vec![path_str(&rt.binary), "--version".into()], rt.env());
    spec.stdin = false;
    spec.stderr = false;
    let mut child = rt.host.spawner.spawn(spec)?;
    let mut out = Vec::new();
    if let Some(mut stdout) = child.stdout.take() {
        stdout.read_to_end(&mut out).await?;
    }
    child.control.wait().await;
    let printed = String::from_utf8_lossy(&out).into_owned();
    if !version_ok(&printed) {
        return Err(RuntimeError::unsupported(format!(
            "agy {} is older than the {MIN_VERSION} FERB was built for: update it with `agy update`",
            ferb_py::value::strip(&printed)
        )));
    }
    if let Ok(mut c) = rt.host.caches.checked.lock() {
        c.insert(rt.binary.clone());
    }
    Ok(())
}

/// T-1349: the run of a start that never finished, ended when the start's future is dropped.
struct Abandoned(Option<Arc<AgyRun>>);

impl Drop for Abandoned {
    fn drop(&mut self) {
        let Some(run) = self.0.take() else { return };
        {
            let mut st = run.lock();
            st.closed = true;
            st.cancelled = true;
        }
        if let Ok(mut t) = run.tasks.lock() {
            for task in t.drain(..) {
                task.abort();
            }
        }
        run.kill();
    }
}

/// RUN-492's start: the version (once per daemon), the run's folder and agent (or a program started ahead for
/// exactly this call's settings), `initialize`, the run token, the session with FERB's bridge, the model, the
/// prompt. Any failure ends what was started.
pub async fn start(
    rt: &AgyRuntime,
    task: &Task,
    request: &ModelRequest,
    run_token: &str,
) -> Result<Started, RuntimeError> {
    let mut steps = Steps::new(timer_now(rt));
    ensure_version(rt).await?;
    steps.mark("version");
    let token_used = rt.token_used(run_token);
    let deadline = rt
        .timeout_s
        .map(|s| Instant::now() + Duration::from_secs_f64(s.max(0.0)));
    let mut fact = None;
    let mut taken = None;
    if rt.spare {
        let take = rt.host.caches.agy_spares.take(rt, token_used);
        let took = match deadline {
            Some(d) => match tokio::time::timeout_at(d, take).await {
                Ok(t) => t,
                Err(_) => return Err(RuntimeError::Raised(Raised::timeout())),
            },
            None => take.await,
        };
        fact = Some(match took {
            super::spare::Take::Taken(t) => {
                let v = json!({"taken": true, "age_ms": t.age_ms});
                taken = Some(t);
                v
            }
            super::spare::Take::Refused(why) => json!({"taken": false, "why": why}),
            super::spare::Take::None => json!({"taken": false, "why": "none ready"}),
        });
    }
    let (folder, ready) = match taken {
        Some(mut t) => (
            t.folder.take().expect("a taken spare's folder"),
            t.ready.take(),
        ),
        None => (new_folder(&rt.host.temp_root)?, None),
    };
    let (gemini, workdir, token_file) = (
        folder.gemini.clone(),
        folder.workdir.clone(),
        folder.token_file(),
    );
    let (notes_tx, notes_rx) = mpsc::unbounded_channel();
    let run = Arc::new(AgyRun {
        rt: rt.clone(),
        run_id: format!("run-{}", (rt.host.token_hex)(6)),
        st: Mutex::new(State {
            closed: false,
            cancelled: false,
            ending: false,
            turn_done: false,
            request_id: 0,
            waiters: HashMap::new(),
            session: None,
            prompt_id: None,
            violation: None,
            seen: if token_used {
                rt.allowed.clone()
            } else {
                BTreeSet::new()
            },
            context_tokens: None,
            timer: CallTimer::new(timer_now(rt), "runtime"),
            usage_left: None,
            model_id: String::new(),
        }),
        proc: Mutex::new(None),
        stdin: tokio::sync::Mutex::new(None),
        notes_tx,
        notes_rx: tokio::sync::Mutex::new(notes_rx),
        tasks: Mutex::new(Vec::new()),
        folder: Mutex::new(Some(folder)),
        deadline,
        cleanup_done: tokio::sync::Mutex::new(false),
        turn_end: tokio::sync::Notify::new(),
    });
    let mut abandoned = Abandoned(Some(run.clone()));
    let took = ready.is_some();
    if let Some(r) = ready {
        attach(&run, r.control, Some(r.stdin), Some(r.stdout), r.drain).await;
        // the spare sent `initialize` and its warm-up `session/new` as requests 1 and 2
        run.lock().request_id = 2;
    }
    let token = token_used.then_some(token_file.as_path());
    let body = async {
        if let Some(t) = token {
            // the bridge starts only with the run's own session below, so it reads this run's token
            private_write(t, run_token.as_bytes())?;
        }
        if took {
            steps.mark("spare");
        } else {
            private_write(
                &Folder::agent_path(&gemini),
                rt.agent_file(token)?.as_bytes(),
            )?;
            steps.mark("files");
            let mut spec = Spawn::new(rt.argv(&gemini), rt.env());
            spec.cwd = Some(workdir.clone());
            let mut child = rt.host.spawner.spawn(spec)?;
            attach(
                &run,
                child.control.clone(),
                child.stdin.take(),
                child.stdout.take().map(Lines::new),
                drain(child.stderr.take()),
            )
            .await;
            steps.mark("spawn");
            let init = run.rpc("initialize", initialize_params()).await?;
            if let Some(problem) = initialize_problem(&Value::Object(init)) {
                return Err(RuntimeError::unsupported(problem));
            }
            steps.mark("initialize");
        }
        let session = run
            .rpc("session/new", rt.session_params(&workdir, request, token)?)
            .await?;
        let Some(id) = session.get("sessionId").and_then(Value::as_str) else {
            return Err(RuntimeError::protocol("agy didn't open a session"));
        };
        run.lock().session = Some(id.to_string());
        steps.mark("new_session"); // RUN-500: "session" is a word the trace redactor hides
        let offered = offered(&Value::Object(session.clone()));
        let Some(model_id) = pick_model(&offered, &rt.model, rt.effort.as_deref()) else {
            return Err(RuntimeError::Protocol {
                message: format!(
                    "agy doesn't offer {} to this Google account: pick another model in Settings → Thinking",
                    rt.model
                ),
                overflow: false,
                account: crate::codex::PLAN_LACKS_MODEL.into(),
                empty: false,
            });
        };
        run.rpc(
            "session/set_model",
            json!({"sessionId": id, "modelId": model_id}),
        )
        .await?;
        run.lock().model_id = model_id;
        steps.mark("model");
        let (prompt_id, _) = run.next_id()?;
        {
            let mut st = run.lock();
            st.waiters.remove(&prompt_id);
            st.prompt_id = Some(prompt_id);
            st.timer.begin();
            st.timer.sent();
        }
        run.write(
            &json!({"jsonrpc": "2.0", "id": prompt_id, "method": "session/prompt",
            "params": {"sessionId": id, "prompt": rt.prompt(request)}}),
        )
        .await?;
        steps.mark("prompt");
        Ok::<(), RuntimeError>(())
    };
    let result = match deadline {
        Some(d) => match tokio::time::timeout_at(d, body).await {
            Ok(r) => r,
            Err(_) => Err(RuntimeError::Raised(Raised::timeout())),
        },
        None => body.await,
    };
    abandoned.0 = None;
    if let Err(e) = result {
        run.cancel().await;
        return Err(e);
    }
    if rt.spare {
        // after each such start, one started ahead for the next call like it
        super::spare::refill(rt, token_used);
    }
    let mut state = Map::new();
    state.insert("acp".into(), json!(true));
    state.insert("start_steps".into(), Value::Object(steps.steps.clone()));
    state.insert("model_id".into(), json!(run.lock().model_id.clone()));
    if token_used {
        state.insert("token_file".into(), json!(path_str(&token_file)));
    }
    if let Some(f) = fact {
        state.insert("spare".into(), f);
    }
    let handle = RunHandle {
        id: run.run_id.clone(),
        runtime: "agy".into(),
        task_id: task.id.clone(),
        state,
    };
    let control: Arc<AgyRun> = run.clone();
    let events = EventStream::spawn(move |y| events_body(run, y));
    Ok(Started {
        handle,
        events,
        control,
    })
}

async fn events_body(run: Arc<AgyRun>, mut y: Yielder) -> Result<(), RuntimeError> {
    let main = event_loop(&run, &mut y);
    let out = match run.deadline {
        Some(d) => match tokio::time::timeout_at(d, main).await {
            Ok(r) => r,
            Err(_) => Err(Exit::Fail(RuntimeError::Raised(Raised::timeout()))),
        },
        None => main.await,
    };
    let result = match out {
        Ok(()) | Err(Exit::Closed) => Ok(()),
        Err(Exit::Fail(e)) => {
            let caught = matches!(
                e,
                RuntimeError::Protocol { .. } | RuntimeError::Account { .. }
            ) || matches!(&e, RuntimeError::Raised(r) if r.class == "TimeoutError");
            if caught {
                let (violation, cancelled) = {
                    let st = run.lock();
                    (st.violation.clone(), st.cancelled || st.ending)
                };
                let ev = if let Some((tools, item)) = violation {
                    Some(event(
                        K::Violation,
                        json!({"unexpected_tools": tools, "item": item}),
                    ))
                } else if !cancelled {
                    let message = match &e {
                        RuntimeError::Raised(_) => "agy runtime timed out".to_string(),
                        other => other.to_string(),
                    };
                    let mut data = json!({"message": message});
                    if !e.account().is_empty() {
                        data["account"] = json!(e.account());
                    }
                    if let RuntimeError::Protocol { empty: true, .. } = &e {
                        data["empty"] = json!(true);
                    }
                    Some(event(K::Error, data))
                } else {
                    None
                };
                if let Some(ev) = ev {
                    let _ = y.emit(ev).await;
                }
                Ok(())
            } else {
                Err(e)
            }
        }
    };
    run.cancel().await;
    result
}

/// A FERB tool's MCP name as agy's name carries it (`mcp_ferb_<name>` → `<name>`), as Codex reports its tool.
fn mcp_tool(agy_name: &str) -> String {
    agy_name
        .strip_prefix(&format!("mcp_{SERVER}_"))
        .unwrap_or(agy_name)
        .to_string()
}

async fn event_loop(run: &Arc<AgyRun>, y: &mut Yielder) -> Result<(), Exit> {
    let rt = &run.rt;
    let plain = rt.plain();
    let worker = rt.mode == Mode::Worker;
    // the message being written: an answer is what agy wrote after its last tool call
    let mut current = String::new();
    // each tool call agy told, and whether its end was told
    let mut calls: HashMap<String, bool> = HashMap::new();
    let mut rx = run.notes_rx.lock().await;
    loop {
        {
            let st = run.lock();
            if st.cancelled || st.ending {
                return Ok(());
            }
        }
        let note = rx.recv().await;
        if run.lock().ending {
            // what arrives while a cancel ends the turn is not told (its usage stays for `unreported_usage`)
            return Ok(());
        }
        let params = match note {
            None => return Err(Exit::Fail(RuntimeError::protocol("agy run closed"))),
            Some(Note::Closed(e)) => return Err(Exit::Fail(e)),
            Some(Note::Prompt(answer)) => return finish(run, y, answer, &current).await,
            Some(Note::Update(p)) => p,
        };
        let session = run.lock().session.clone();
        if params.get("sessionId").and_then(Value::as_str) != session.as_deref() {
            continue; // another session's (a spare's warm-up session)
        }
        let update = params.get("update").cloned().unwrap_or(Value::Null);
        let kind = update
            .get("sessionUpdate")
            .and_then(Value::as_str)
            .unwrap_or_default()
            .to_string();
        match kind.as_str() {
            "agent_message_chunk" => {
                let text = match update.get("content") {
                    Some(c) if c.get("type").and_then(Value::as_str) == Some("text") => c
                        .get("text")
                        .and_then(Value::as_str)
                        .unwrap_or_default()
                        .to_string(),
                    _ => String::new(),
                };
                run.lock().timer.output();
                current.push_str(&text);
                if !worker && !text.is_empty() {
                    y.emit(event(K::TextDelta, json!({"text": text}))).await?;
                } else {
                    y.emit(event(K::Progress, json!({}))).await?;
                }
            }
            "agent_thought_chunk" | "plan" => {
                run.lock().timer.output();
                y.emit(event(K::Progress, json!({}))).await?;
            }
            "usage_update" => {
                let used = update.get("used").and_then(Value::as_i64);
                if used.is_some() {
                    run.lock().context_tokens = used;
                }
                y.emit(event(K::Progress, json!({}))).await?;
            }
            "tool_call" | "tool_call_update" => {
                let name = tool_of(&update);
                if !run.allows(&name) {
                    // the reader stopped the run already; never told as a FERB tool
                    return Err(Exit::Fail(RuntimeError::protocol(
                        "agy attempted a tool outside FERB's",
                    )));
                }
                let id = ferb_py::value::py_str(update.get("toolCallId").unwrap_or(&Value::Null));
                let sent = json!(mcp_tool(&name));
                let capability = crate::run::capability(&rt.tool_names, &mcp_tool(&name));
                let arguments = arguments_of(&update);
                let status = update
                    .get("status")
                    .and_then(Value::as_str)
                    .unwrap_or_default()
                    .to_string();
                let mut told = false;
                if !calls.contains_key(&id) {
                    run.lock().timer.output();
                    calls.insert(id.clone(), false);
                    // text written before a tool call is a message of its own
                    if worker && !current.is_empty() {
                        y.emit(event(K::Message, json!({"text": current}))).await?;
                    }
                    current.clear();
                    if plain {
                        y.emit(event(
                            K::ToolCall,
                            crate::run::tool_phase(
                                sent.clone(),
                                capability.clone(),
                                "started",
                                arguments.clone(),
                                None,
                            ),
                        ))
                        .await?;
                        told = true;
                    }
                }
                let ended = matches!(status.as_str(), "completed" | "failed");
                if ended && calls.get(&id) == Some(&false) {
                    calls.insert(id, true);
                    run.lock().timer.handed_back();
                    let data = if plain {
                        crate::run::tool_phase(
                            sent,
                            capability,
                            "completed",
                            arguments,
                            Some(status != "completed"),
                        )
                    } else {
                        json!({"tool": sent, "status": status, "arguments": arguments})
                    };
                    y.emit(event(K::ToolCall, data)).await?;
                    told = true;
                }
                if !told {
                    y.emit(event(K::Progress, json!({}))).await?;
                }
            }
            _ => {}
        }
    }
}

/// The turn's end, from `session/prompt`'s answer: the usage (one per turn), then the answer, or why there is none.
async fn finish(
    run: &Arc<AgyRun>,
    y: &mut Yielder,
    answer: Result<Map<String, Value>, Value>,
    current: &str,
) -> Result<(), Exit> {
    let rt = &run.rt;
    let result = match answer {
        Ok(r) => r,
        Err(error) => {
            return Err(Exit::Fail(failure(
                "agy couldn't finish the turn",
                Some(&error),
                &rt.redact,
            )))
        }
    };
    let usage = run.lock().usage_left.take();
    let reported = usage.is_some();
    if let Some(u) = usage {
        let mut data = crate::usage::from_agy(&rt.model, &u, &(rt.host.today)())?.as_dict();
        data.insert(
            "timing".into(),
            Value::Object(run.lock().timer.done().into_iter().collect()),
        );
        y.emit(event(K::Usage, Value::Object(data))).await?;
    }
    let stop = result
        .get("stopReason")
        .and_then(Value::as_str)
        .unwrap_or_default();
    match stop {
        "end_turn" => {
            if !reported {
                // agy didn't call the model (it couldn't build the turn): its error came as the message's text
                let said = ferb_py::value::strip(current).to_string();
                return Err(Exit::Fail(RuntimeError::protocol((rt.redact)(&format!(
                    "agy didn't run the model: {}",
                    if said.is_empty() {
                        "no reason given"
                    } else {
                        &said
                    }
                )))));
            }
            if rt.mode == Mode::Worker && !current.is_empty() {
                y.emit(event(K::Message, json!({"text": current}))).await?;
            }
            let text = if rt.output_schema.is_some() {
                crate::forms::unfenced(current)
            } else {
                current.to_string()
            };
            if ferb_py::value::strip(&text).is_empty() {
                return Err(Exit::Fail(RuntimeError::Protocol {
                    message: "agy ended its turn without an answer".into(),
                    overflow: false,
                    account: String::new(),
                    empty: true,
                }));
            }
            let seen: Vec<String> = run.lock().seen.iter().cloned().collect();
            y.emit(event(
                K::Final,
                json!({"text": text, "returncode": 0, "tools_seen": seen}),
            ))
            .await?;
            Ok(())
        }
        "cancelled" if run.lock().ending || run.lock().cancelled => Ok(()),
        other => Err(Exit::Fail(RuntimeError::protocol(format!(
            "agy ended the turn early ({})",
            if other.is_empty() { "no reason" } else { other }
        )))),
    }
}

impl RunControl for AgyRun {
    fn steer<'a>(
        &'a self,
        _message: &'a str,
    ) -> ferb_core::interfaces::BoxFuture<'a, Result<(), RuntimeError>> {
        Box::pin(async { Err(RuntimeError::unsupported("agy runs take no steering yet")) })
    }

    fn cancel(&self) -> ferb_core::interfaces::BoxFuture<'_, ()> {
        Box::pin(AgyRun::cancel(self))
    }

    /// RUN-477: the turn's usage agy reported that the run's events never carried (the run stopped first).
    fn unreported_usage(&self) -> Vec<Map<String, Value>> {
        let Some(left) = self.lock().usage_left.take() else {
            return Vec::new();
        };
        match crate::usage::from_agy(&self.rt.model, &left, &(self.rt.host.today)()) {
            Ok(u) => {
                let mut data = u.as_dict();
                data.insert("recorded_at_end".into(), json!(true));
                vec![data]
            }
            Err(_) => Vec::new(),
        }
    }

    /// ORCH-760: the session's size as agy last reported it (`usage_update` `used`).
    fn context_tokens(&self) -> Option<i64> {
        self.lock().context_tokens
    }
}

impl Drop for AgyRun {
    fn drop(&mut self) {
        // a run nobody cancelled: its program and folder still go
        if let Ok(p) = self.proc.get_mut() {
            if let Some(p) = p.take() {
                p.kill();
            }
        }
        if let Ok(f) = self.folder.get_mut() {
            if let Some(f) = f.take() {
                let _ = fs::remove_dir_all(&f.root);
            }
        }
    }
}

/// The agy adapter behind the crate's common shape.
impl crate::run::Adapter for AgyRuntime {
    fn name(&self) -> &str {
        "agy"
    }

    fn start<'a>(
        &'a self,
        task: &'a Task,
        request: &'a ModelRequest,
        run_token: &'a str,
    ) -> ferb_core::interfaces::BoxFuture<'a, Result<Started, RuntimeError>> {
        Box::pin(start(self, task, request, run_token))
    }

    /// A program started ahead for this call's settings (only a call that takes spares).
    fn prepare(&self, with_token: bool) {
        super::spare::prepare(self, with_token);
    }
}
