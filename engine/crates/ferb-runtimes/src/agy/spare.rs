//! agy programs started ahead of the call that will use them (RUN-492's "the spare program matters most there";
//! the mechanism of Codex's RUN-494). Measured on agy 1.5.19 (2026-11-30): a process answers `initialize` in about
//! 50 ms, its first `session/new` takes 2.7-3.4 s (sign-in, account and model lists), and a second `session/new` in
//! the same process takes 20-72 ms, its MCP server's start included.
//!
//! A spare is today's start up to that first session: the run's own folder, FERB's agent written there (its token
//! file's path named, the file not yet written), the program started with the call's command line and environment,
//! `initialize` answered, and a warm-up `session/new` with no MCP server answered. No FERB tool server starts ahead:
//! agy starts a session's MCP server only at that session's `session/new` (measured: the agent's declared server did
//! not start with the warm-up session), so it starts with the run's own session, after the run wrote its token.
//! While it waits, whatever its program writes is read and dropped (the warm-up session's own updates). No model
//! call is made by a spare.
//!
//! A call with [`AgyRuntime::spare`] takes the one kept for its settings only when its program still runs, its
//! command line, environment and agent are exactly the call's (its own folder's paths aside, which the call then
//! uses), and it waited less than the idle limit; otherwise it is ended and the call starts its program as today.
//! After each such start one is started again for its settings ([`refill`]), at most one per settings; an idle one
//! ends after [`SPARE_IDLE_S`], and the daemon's stop ends every one ([`Spares::close_all`]). Ending one closes its
//! input (agy ends on it), kills it if it hasn't ended soon after, and removes its folder.

use std::collections::{BTreeMap, HashMap};
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex, Weak};
use std::time::Duration;

use serde_json::{json, Value};
use tokio::io::AsyncWriteExt;
use tokio::sync::oneshot;
use tokio::task::JoinHandle;
use tokio::time::Instant;

use super::run::{drain, new_folder, private_write, Folder};
use super::{initialize_params, initialize_problem, AgyRuntime, Mode, RUN_PREFIX};
use crate::codex::stream::{Line, Lines, Read, Write};
use crate::error::RuntimeError;
use crate::process::{ProcControl, Spawn};

/// The owner's idle limit for a program kept running (2026-11-26: "5 minutes is the program uptime").
pub const SPARE_IDLE_S: u64 = 300;
const END_WAIT: Duration = Duration::from_secs(2);

/// The spares of one daemon (shared by every runtime it builds through [`crate::codex::Caches`]).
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

/// What a call's program is: its command line, environment and agent.
#[derive(PartialEq, Eq)]
struct Program {
    argv: Vec<String>,
    env: BTreeMap<String, String>,
    agent: String,
}

fn program(rt: &AgyRuntime, gemini: &Path, token: Option<&Path>) -> Option<Program> {
    Some(Program {
        argv: rt.argv(gemini),
        env: rt.env(),
        agent: rt.agent_file(token).ok()?,
    })
}

struct Spare {
    id: u64,
    program: Program,
    born: Instant,
    parts: Parts,
}

/// What a spare holds; whatever is still here when it is dropped is ended.
struct Parts {
    folder: Option<Folder>,
    control: Option<Arc<dyn ProcControl>>,
    life: Option<JoinHandle<Option<Pipes>>>,
    take: Option<oneshot::Sender<()>>,
    expiry: Option<JoinHandle<()>>,
    drain: Option<JoinHandle<()>>,
}

impl Drop for Parts {
    fn drop(&mut self) {
        for t in [self.expiry.take(), self.drain.take()]
            .into_iter()
            .flatten()
        {
            t.abort();
        }
        if let Some(l) = self.life.take() {
            l.abort();
        }
        if let Some(c) = self.control.take() {
            c.kill();
        }
        if let Some(f) = self.folder.take() {
            let _ = fs::remove_dir_all(&f.root);
        }
    }
}

struct Pipes {
    stdin: Write,
    stdout: Lines<Read>,
}

/// A taken spare's program, for the run.
pub(super) struct Ready {
    pub(super) control: Arc<dyn ProcControl>,
    pub(super) stdin: Write,
    pub(super) stdout: Lines<Read>,
    pub(super) drain: Option<JoinHandle<()>>,
}

/// A taken spare: its folder, its program and how long it waited.
pub(super) struct Taken {
    pub(super) folder: Option<Folder>,
    pub(super) ready: Option<Ready>,
    pub(super) age_ms: i64,
}

impl Drop for Taken {
    fn drop(&mut self) {
        if let Some(r) = self.ready.take() {
            r.control.kill();
            if let Some(d) = r.drain {
                d.abort();
            }
        }
        if let Some(f) = self.folder.take() {
            let _ = fs::remove_dir_all(&f.root);
        }
    }
}

pub(super) enum Take {
    None,
    Refused(&'static str),
    Taken(Box<Taken>),
}

impl Spare {
    fn alive(&self) -> bool {
        self.parts
            .control
            .as_ref()
            .is_some_and(|c| c.returncode().is_none())
            && self.parts.life.as_ref().is_some_and(|l| !l.is_finished())
    }
}

/// A call's settings as a spare's key: its program with a stand-in folder.
fn key_of(rt: &AgyRuntime, token_used: bool) -> Option<String> {
    let stand_in = PathBuf::from("/").join(format!("{RUN_PREFIX}spare"));
    let token = token_used.then(|| stand_in.join("run-token"));
    let p = program(rt, &stand_in.join("gemini"), token.as_deref())?;
    Some(ferb_py::json::dumps(&json!([p.argv, p.env, p.agent])))
}

async fn write_line(stdin: &mut Write, frame: &Value) -> std::io::Result<()> {
    stdin
        .write_all(format!("{}\n", ferb_py::json::dumps(frame)).as_bytes())
        .await?;
    stdin.flush().await
}

/// The answer to request `id` in this frame, if it is one: whether it carried a result object, and that result.
fn answer_to(raw: &[u8], id: i64) -> Option<Option<Value>> {
    let text = std::str::from_utf8(raw).ok()?;
    let Ok(Value::Object(obj)) = ferb_py::json::loads(text) else {
        return None;
    };
    if obj.contains_key("method") || obj.get("id").and_then(Value::as_i64) != Some(id) {
        return None;
    }
    Some(match obj.get("result") {
        Some(r @ Value::Object(_)) if obj.get("error").is_none() => Some(r.clone()),
        _ => None,
    })
}

/// A spare's program until a call takes it: `initialize`, then the warm-up session, then waiting with its output
/// read and dropped; its pipes handed over when taken. None when its program ended, failed either step, or asked
/// FERB anything.
async fn life(
    mut stdin: Write,
    stdout: Read,
    workdir: PathBuf,
    mut take: oneshot::Receiver<()>,
) -> Option<Pipes> {
    let mut out = Lines::new(stdout);
    write_line(
        &mut stdin,
        &json!({"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": initialize_params()}),
    )
    .await
    .ok()?;
    // 0: initialize sent; 1: the warm-up session asked for; 2: ready
    let mut phase = 0;
    loop {
        tokio::select! {
            biased;
            got = &mut take, if phase == 2 => {
                got.ok()?;
                break;
            }
            line = out.next() => match line {
                Ok(Line::Text(raw)) => {
                    if phase == 0 {
                        if let Some(result) = answer_to(&raw, 1) {
                            if result.as_ref().is_none_or(|r| initialize_problem(r).is_some()) {
                                return None;
                            }
                            let warm = json!({"jsonrpc": "2.0", "id": 2, "method": "session/new", "params": {
                                "cwd": super::path_str(&workdir), "mcpServers": [],
                                "_meta": {"disableBuiltInTools": true}}});
                            write_line(&mut stdin, &warm).await.ok()?;
                            phase = 1;
                            continue;
                        }
                    } else if phase == 1 {
                        if let Some(result) = answer_to(&raw, 2) {
                            result.as_ref().and_then(|r| r.get("sessionId")).and_then(Value::as_str)?;
                            phase = 2;
                            continue;
                        }
                    }
                    // a request of agy's own while it waits: the spare is not used
                    let asked = std::str::from_utf8(&raw)
                        .ok()
                        .and_then(|t| ferb_py::json::loads(t).ok())
                        .is_some_and(|v: Value| v.get("method").is_some() && v.get("id").is_some());
                    if asked {
                        return None;
                    }
                }
                _ => return None,
            },
        }
    }
    Some(Pipes { stdin, stdout: out })
}

/// A new spare for this call's settings.
fn spawn_spare(rt: &AgyRuntime, token_used: bool) -> Result<Spare, RuntimeError> {
    let folder = new_folder(&rt.host.temp_root)?;
    let made = (|| -> Result<_, RuntimeError> {
        let token = token_used.then(|| folder.token_file());
        let p = program(rt, &folder.gemini, token.as_deref())
            .ok_or_else(|| RuntimeError::protocol("the agy call's program can't be described"))?;
        private_write(&Folder::agent_path(&folder.gemini), p.agent.as_bytes())?;
        let mut spec = Spawn::new(p.argv.clone(), p.env.clone());
        spec.cwd = Some(folder.workdir.clone());
        let child = rt.host.spawner.spawn(spec)?;
        Ok((p, child))
    })();
    let (p, mut child) = match made {
        Ok(m) => m,
        Err(e) => {
            let _ = fs::remove_dir_all(&folder.root);
            return Err(e);
        }
    };
    let (Some(stdin), Some(stdout)) = (child.stdin.take(), child.stdout.take()) else {
        child.control.kill();
        let _ = fs::remove_dir_all(&folder.root);
        return Err(RuntimeError::protocol("agy's input is unavailable"));
    };
    let (tx, rx) = oneshot::channel();
    let life = tokio::spawn(life(stdin, stdout, folder.workdir.clone(), rx));
    Ok(Spare {
        id: 0,
        program: p,
        born: Instant::now(),
        parts: Parts {
            drain: drain(child.stderr.take()),
            folder: Some(folder),
            control: Some(child.control),
            life: Some(life),
            take: Some(tx),
            expiry: None,
        },
    })
}

/// Ends a spare: its input closed (agy ends on it), killed if it hasn't ended soon after, its folder removed.
async fn end(mut parts: Parts) {
    if let Some(e) = parts.expiry.take() {
        e.abort();
    }
    if let Some(l) = parts.life.take() {
        // the life task holds agy's input: stopping it closes the input
        l.abort();
        let _ = l.await;
    }
    if let Some(c) = parts.control.take() {
        if tokio::time::timeout(END_WAIT, c.wait()).await.is_err() {
            c.kill();
            c.wait().await;
        }
    }
    if let Some(d) = parts.drain.take() {
        d.abort();
    }
    if let Some(f) = parts.folder.take() {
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

    /// Starts one for this call's settings unless a live one is kept for them already (or the daemon is stopping);
    /// whether it started one.
    pub fn fill(self: &Arc<Self>, rt: &AgyRuntime, token_used: bool) -> bool {
        let Some(key) = key_of(rt, token_used) else {
            return false;
        };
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
                    tokio::spawn(end(s.parts));
                }
                return false;
            }
            tokio::spawn(end(s.parts));
        }
        let Ok(mut spare) = spawn_spare(rt, token_used) else {
            return false;
        };
        let id = self.ids.fetch_add(1, Ordering::SeqCst) + 1;
        spare.id = id;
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
                tokio::spawn(end(s.parts));
                false
            }
            None => true,
        }
    }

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
            end(s.parts).await;
        }
    }

    /// The spare kept for this call's settings, when usable; it is never kept for another call.
    pub(super) async fn take(&self, rt: &AgyRuntime, token_used: bool) -> Take {
        let Some(key) = key_of(rt, token_used) else {
            return Take::None;
        };
        let Some(mut spare) = self.lock().by_key.remove(&key) else {
            return Take::None;
        };
        if let Some(e) = spare.parts.expiry.take() {
            e.abort();
        }
        if let Some(why) = self.refusal(&spare, rt, token_used) {
            tokio::spawn(end(spare.parts));
            return Take::Refused(why);
        }
        if let Some(t) = spare.parts.take.take() {
            let _ = t.send(());
        }
        let pipes = match spare.parts.life.take() {
            Some(l) => l.await.ok().flatten(),
            None => None,
        };
        let Some(pipes) = pipes else {
            tokio::spawn(end(spare.parts));
            return Take::Refused("its program didn't start");
        };
        let Some(control) = spare.parts.control.take() else {
            return Take::Refused("its program didn't start");
        };
        Take::Taken(Box::new(Taken {
            folder: spare.parts.folder.take(),
            ready: Some(Ready {
                control,
                stdin: pipes.stdin,
                stdout: pipes.stdout,
                drain: spare.parts.drain.take(),
            }),
            age_ms: spare.born.elapsed().as_millis() as i64,
        }))
    }

    fn refusal(&self, spare: &Spare, rt: &AgyRuntime, token_used: bool) -> Option<&'static str> {
        if !spare.alive() {
            return Some("its program ended");
        }
        if spare.born.elapsed() >= self.idle {
            return Some("it waited past the idle limit");
        }
        let folder = spare.parts.folder.as_ref()?;
        let token = token_used.then(|| folder.token_file());
        match program(rt, &folder.gemini, token.as_deref()) {
            Some(p) if p == spare.program => None,
            _ => Some("the call's settings changed"),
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
            end(s.parts).await;
        }
    }
}

/// After a start of a call that takes spares, one is started for the next call like it (in its own task).
pub(super) fn refill(rt: &AgyRuntime, token_used: bool) {
    if !rt.spare || tokio::runtime::Handle::try_current().is_err() {
        return;
    }
    let pool = rt.host.caches.agy_spares.clone();
    let rt = rt.clone();
    tokio::spawn(async move {
        pool.fill(&rt, token_used);
    });
}

/// The shared runtime interface's `prepare` for agy: a spare for this call's settings, if it takes spares.
pub(super) fn prepare(rt: &AgyRuntime, with_token: bool) {
    refill(rt, rt.mode == Mode::Worker || with_token);
}
