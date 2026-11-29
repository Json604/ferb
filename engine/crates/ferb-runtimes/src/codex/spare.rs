//! RUN-494 (the owner's ORCH-764): a Codex app-server started ahead of the message that will use it, so the message
//! doesn't wait for Codex to start and check FERB's ChatGPT account (about 1.2 s of every fresh program's first
//! request, measured on the pinned 0.166.0 against a fake upstream).
//!
//! A spare is today's program up to `initialize`: the run's own folder (its lock, Codex home and work folder), FERB's
//! sign-in copied in, the app-server started with the command line and environment the call would use, and
//! `initialize` answered. Nothing else: no thread (Codex starts the MCP server only with `thread/start` or
//! `thread/resume`, so a thread made ahead would start it before the run's token exists) and no run token (written
//! when a call takes the spare, before its thread). While it waits it reads and keeps whatever its program writes.
//!
//! A call with [`CodexRuntime::spare`] takes the one kept for its settings only when its program still runs, its
//! command line and environment are exactly the call's (its own folder's paths aside, which the call then uses), FERB's
//! sign-in is still the bytes it copied, and it waited less than the idle limit; otherwise it is ended and the call
//! starts its program as today. Then the run is today's: the same token file, thread, turn, readers, item gate,
//! timing and clean-up. After each such call's start one is started again for its settings ([`refill`]), at most one
//! per settings; an idle one ends after [`SPARE_IDLE_S`] (the owner's 5 minutes), and the daemon's stop ends every
//! one ([`Spares::close_all`]). Ending one closes its input (Codex ends on end of input), publishes a sign-in Codex
//! refreshed meanwhile, and removes its folder.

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
    user_home, Auth, Folder, Line, Lines, Read, Write,
};
use super::{catalog_stamp, codex_home, private_write, CodexRuntime, Mode, RUN_PREFIX};
use crate::error::RuntimeError;
use crate::process::{ProcControl, Spawn};

/// The owner's idle limit (2026-11-26: "5 minutes is the program uptime").
pub const SPARE_IDLE_S: u64 = 300;
/// How long an ended spare's program has to end on its closed input before it is killed.
const END_WAIT: Duration = Duration::from_secs(2);
/// What a waiting spare keeps of its program's output for the run that takes it; past this it is not taken.
const KEPT_LIMIT: usize = 1 << 20;

/// The spares of one daemon (shared by every runtime it builds through [`super::Caches`]): at most one per settings.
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
    parts: Parts,
}

/// What a spare holds; whatever is still here when it is dropped is ended (its program killed, its folder removed).
struct Parts {
    folder: Option<Folder>,
    auth: Auth,
    control: Option<Arc<dyn ProcControl>>,
    life: Option<JoinHandle<Option<Pipes>>>,
    take: Option<oneshot::Sender<()>>,
    expiry: Option<JoinHandle<()>>,
}

/// A spare's pipes once its program answered `initialize`, with what it wrote since still to be read.
struct Pipes {
    stdin: Write,
    stdout: Lines<Read>,
    stderr: Option<Lines<Read>>,
}

/// A taken spare's program, for the run.
pub(super) struct Ready {
    pub(super) control: Arc<dyn ProcControl>,
    pub(super) stdin: Write,
    pub(super) stdout: Lines<Read>,
    pub(super) stderr: Option<Lines<Read>>,
}

/// A taken spare: its folder, the sign-in bytes it copied, its program and how long it waited.
pub(super) struct Taken {
    pub(super) folder: Option<Folder>,
    pub(super) original: Vec<u8>,
    pub(super) ready: Option<Ready>,
    pub(super) age_ms: i64,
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
    /// One was kept but not usable (it was ended): why, for the run's state.
    Refused(&'static str),
    Taken(Box<Taken>),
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
        catalog_stamp(&rt.ferb_home)
    ])))
}

/// Whether this frame is the answer to the spare's `initialize` (request 1), and whether it succeeded.
fn initialize_answer(raw: &[u8]) -> Option<bool> {
    let text = std::str::from_utf8(raw).ok()?;
    let Ok(Value::Object(obj)) = ferb_py::json::loads(text) else {
        return None;
    };
    if obj.contains_key("method") || obj.get("id").and_then(Value::as_i64) != Some(1) {
        return None;
    }
    Some(matches!(obj.get("result"), Some(Value::Object(_))) && obj.get("error").is_none())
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

/// A spare's program until a call takes it: `initialize` and `initialized` sent, its output read meanwhile (what
/// stdout says after the answer is kept for the run, stderr's lines are its trace before any model request), and
/// its pipes handed over when taken. None when its program ended or failed `initialize`, or it said too much.
async fn life(
    mut stdin: Write,
    stdout: Read,
    stderr: Option<Read>,
    mut take: oneshot::Receiver<()>,
) -> Option<Pipes> {
    let mut out = Lines::new(stdout);
    let mut err = stderr.map(Lines::new);
    let mut err_open = err.is_some();
    let mut kept: Vec<u8> = Vec::new();
    write_line(&mut stdin, &initialize_frame()).await.ok()?;
    let mut ready = false;
    loop {
        tokio::select! {
            biased;
            got = &mut take, if ready => {
                got.ok()?;
                break;
            }
            line = out.next() => match line {
                Ok(Line::Text(raw)) => {
                    if !ready {
                        if let Some(ok) = initialize_answer(&raw) {
                            if !ok {
                                return None;
                            }
                            write_line(&mut stdin, &initialized_frame()).await.ok()?;
                            ready = true;
                            continue;
                        }
                    }
                    kept.extend_from_slice(&raw);
                    if kept.len() > KEPT_LIMIT {
                        return None;
                    }
                }
                _ => return None,
            },
            line = next_of(&mut err), if err_open => {
                if matches!(line, Ok(Line::Eof) | Err(_)) {
                    err_open = false;
                }
            }
        }
    }
    Some(Pipes {
        stdin,
        stdout: out.unread(kept),
        stderr: err,
    })
}

/// A new spare for this call's settings: today's start up to `initialize` (sent by [`life`]).
fn spawn_spare(rt: &CodexRuntime, token_used: bool) -> Result<Spare, RuntimeError> {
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
    let (tx, rx) = oneshot::channel();
    let life = tokio::spawn(life(stdin, stdout, child.stderr.take(), rx));
    Ok(Spare {
        id: 0,
        argv,
        env,
        born: Instant::now(),
        parts: Parts {
            folder: Some(folder),
            auth,
            control: Some(child.control),
            life: Some(life),
            take: Some(tx),
            expiry: None,
        },
    })
}

/// Ends a spare: its input closed (Codex ends on it), killed if it hasn't ended soon after, a sign-in Codex refreshed
/// meanwhile published, its folder removed.
async fn end(mut parts: Parts) {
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

    /// Starts one for this call's settings unless one is kept for them already (or the daemon is stopping); whether
    /// it started one. Its program starts now; `initialize` is sent by its own task.
    pub fn fill(self: &Arc<Self>, rt: &CodexRuntime, token_used: bool) -> bool {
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
            end(s.parts).await;
        }
    }

    /// The spare kept for this call's settings, when usable (see the module); it is never kept for another call.
    pub(super) async fn take(&self, rt: &CodexRuntime, token_used: bool) -> Take {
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
            original: std::mem::take(&mut spare.parts.auth.original),
            ready: Some(Ready {
                control,
                stdin: pipes.stdin,
                stdout: pipes.stdout,
                stderr: pipes.stderr,
            }),
            age_ms: spare.born.elapsed().as_millis() as i64,
        }))
    }

    /// Why a kept spare may not be used for this call, if it may not.
    fn refusal(&self, spare: &Spare, rt: &CodexRuntime, token_used: bool) -> Option<&'static str> {
        if !spare.alive() {
            return Some("its program ended");
        }
        if spare.born.elapsed() >= self.idle {
            return Some("it waited past the idle limit");
        }
        if fs::read(&spare.parts.auth.source).ok().as_deref()
            != Some(spare.parts.auth.original.as_slice())
        {
            return Some("FERB's sign-in changed");
        }
        let folder = spare.parts.folder.as_ref()?;
        let token = token_used.then(|| folder.root.join("run-token"));
        match program(rt, &folder.isolated, token.as_deref()) {
            Ok((argv, env)) if argv == spare.argv && env == spare.env => None,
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

/// RUN-494: after a start of a call that takes spares, one is started for the next call like it (in its own task, so
/// the start doesn't wait for it).
pub(super) fn refill(rt: &CodexRuntime, token_used: bool) {
    if !rt.spare || tokio::runtime::Handle::try_current().is_err() {
        return;
    }
    let pool = rt.host.caches.spares.clone();
    let rt = rt.clone();
    tokio::spawn(async move {
        pool.fill(&rt, token_used);
    });
}

/// The shared runtime interface's `prepare` for Codex: a spare for this call's settings, if it takes spares.
pub(super) fn prepare(rt: &CodexRuntime, with_token: bool) {
    refill(rt, rt.mode == Mode::Worker || with_token);
}
