//! ORCH-781 (owner, 2026-12-01): a Claude Code started ahead of the front door's next message (a spare), as Codex's
//! (RUN-494) and agy's are. Measured on the pinned 2.1.310 (2026-12-01, real CLIs on the owner's Mac): a warm Claude
//! Code answers a fresh conversation's first word in 0.8-1.1 s against 1.6-2.2 s for a fresh one; its `initialize`
//! takes 0.2-0.4 s.
//!
//! ORCH-744's failure (November): a program made ahead started FERB's tool server with it, and that server needed the
//! run's token before the run existed. Here the spare starts with no MCP server at all: today's program (the same
//! command line and environment, its own relay registration under the run id it will lend the run, no `--mcp-config`),
//! `initialize` answered, nothing else. The run that takes it writes its own token file as today, then hands Claude
//! Code FERB's tool server with Claude Code's own `mcp_set_servers` control request (the server named exactly as
//! today's `--mcp-config` names it, the run's token file in its environment); Claude Code starts it then, lists its
//! tools and answers, and only then is the message sent. Checked on the pinned 2.1.310 (sandboxed, a local fake
//! upstream, no model call): `mcp_set_servers` answered `{"added": ["ferb"], "errors": {}}` in 53-80 ms, the server
//! started only then, and the model request carried exactly the tools a `--mcp-config` start carries (the request
//! bodies were identical).
//!
//! One Claude Code is one conversation: a spare is used by exactly one run (the run's own, ended with it), and one is
//! started again after each such start. It is taken only when its program still runs, its settings (command line,
//! environment but its own relay address, the tool server it will be given) are exactly the call's, FERB's Claude
//! sign-in is the one it started with, and it waited less than [`crate::ready::IDLE_S`]; otherwise it is ended and the
//! call starts its program as today. One still starting when the message comes races a fresh start: whichever is ready
//! first is used and the other ended, so no message waits on a spare longer than a fresh start would. A spare that
//! fails when the message comes (its program gone, its tool server refused) is ended and the message starts fresh,
//! with no failure shown.

use std::collections::HashMap;
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex, Weak};
use std::time::Duration;

use serde_json::json;
use tokio::task::JoinHandle;
use tokio::time::Instant;

use super::transport::{command, environment, Client};
use super::{ClaudeRuntime, Mode, ToolProxy};
use crate::error::RuntimeError;
use crate::ready::{self, why};

/// What a spare's start became.
type Connect = JoinHandle<Result<Client, RuntimeError>>;

/// The relay address a spare's key names in place of its own (each registration carries a fresh secret).
const RELAY_STAND_IN: &str = "<the run's relay address>";

/// The Claude Code spares of one daemon (shared through [`crate::codex::Caches`]).
pub struct Spares {
    inner: Mutex<Inner>,
    ids: AtomicU64,
    idle: Duration,
    /// Whether the front door's last request had text after FERB's marker (RUN-476's breakpoint is a setting of the
    /// program): a spare is started for the same.
    tail: AtomicBool,
}

#[derive(Default)]
struct Inner {
    by_key: HashMap<String, Spare>,
    closed: bool,
}

impl Default for Spares {
    fn default() -> Self {
        Spares::with_idle(Duration::from_secs(ready::IDLE_S))
    }
}

/// FERB's Claude sign-in as a spare saw it: the marker's bytes and when it was written.
type Stamp = Option<(Vec<u8>, std::time::SystemTime)>;

fn sign_in_stamp(rt: &ClaudeRuntime) -> Stamp {
    let marker = rt.ferb_home.join("claude-home").join(super::SIGNED_IN);
    let bytes = std::fs::read(&marker).ok()?;
    let when = std::fs::metadata(&marker).ok()?.modified().ok()?;
    Some((bytes, when))
}

/// One spare: its program's start (or the program), the run id its relay registration is under, and who is told.
pub(super) struct Spare {
    n: u64,
    pub(super) run_id: String,
    born: Instant,
    trigger: &'static str,
    stamp: Stamp,
    connect: Option<Connect>,
    expiry: Option<JoinHandle<()>>,
    /// The relay registration, forgotten when the spare ends unused (a run that takes it owns it).
    proxy: Option<Arc<dyn ToolProxy>>,
    tell: Option<(Arc<ready::Log>, String)>,
}

impl Drop for Spare {
    fn drop(&mut self) {
        if let Some(e) = self.expiry.take() {
            e.abort();
        }
        // a finished start's program goes with its dropped client; an unfinished one's with its aborted start
        if let Some(c) = self.connect.take() {
            c.abort();
        }
        if let Some(p) = self.proxy.take() {
            p.forget(&self.run_id);
        }
    }
}

impl Spare {
    /// Its id, age and trigger, for the run's fact.
    pub(super) fn which(&self) -> Option<(String, i64, &'static str)> {
        Some((
            ready::id_of("claude", self.n),
            self.born.elapsed().as_millis() as i64,
            self.trigger,
        ))
    }

    fn told(&mut self, why: &str) {
        if let Some((log, id)) = self.tell.take() {
            log.ended("claude", &id, why, self.born.elapsed().as_millis() as i64);
        }
    }

    /// A run took it: told as taken, its relay registration the run's from now on.
    pub(super) fn taken(&mut self) {
        self.told(why::TAKEN);
        self.proxy = None;
    }

    /// Its program's start, for the run that waits on it.
    pub(super) fn starting(&mut self) -> Option<&mut Connect> {
        self.connect.as_mut()
    }

    /// Its start finished and its result was read by the run's race: nothing is left to end but the spare's
    /// registration and tell (a finished join handle is never polled again).
    pub(super) fn start_read(&mut self) {
        self.connect = None;
    }

    /// Its client, once its start finished (taken out of it).
    pub(super) async fn client(&mut self) -> Option<Client> {
        let c = self.connect.take()?;
        match c.await {
            Ok(Ok(client)) => Some(client),
            _ => None,
        }
    }
}

/// Ends a spare, telling why: its program asked to end as a run's is (stdin closed, then signals), its relay
/// registration forgotten.
pub(super) async fn end(mut spare: Spare, why: &'static str) {
    spare.told(why);
    if let Some(e) = spare.expiry.take() {
        e.abort();
    }
    if let Some(c) = spare.connect.take() {
        if c.is_finished() {
            if let Ok(Ok(client)) = c.await {
                client.disconnect().await;
            }
        } else {
            c.abort();
            let _ = c.await;
        }
    }
    if let Some(p) = spare.proxy.take() {
        p.forget(&spare.run_id);
    }
}

/// A call's settings as a spare's key: its program and environment (its own relay address aside) and the tool server
/// it will be given (with a stand-in token file). None when the call's program can't be described (it fails as today).
fn key_of(rt: &ClaudeRuntime, tail: bool) -> Option<String> {
    let (cli, options) = rt
        .options_with(RELAY_STAND_IN.into(), None, false, tail)
        .ok()?;
    let stand_in = PathBuf::from("/ferb-claude-run-spare/run-token");
    let servers = rt.mcp_servers(Some(&stand_in)).ok()?;
    Some(ferb_py::json::dumps(&json!([
        command(&cli, &options),
        environment(&rt.host.environ, &options),
        servers
    ])))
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
    /// One whose program is ready.
    Ready(Box<Spare>, Client),
    /// One still starting: the run races it against a fresh start.
    Starting(Box<Spare>),
}

impl Spares {
    /// Spares that end after `idle` unused.
    pub fn with_idle(idle: Duration) -> Spares {
        Spares {
            inner: Mutex::new(Inner::default()),
            ids: AtomicU64::new(0),
            idle,
            tail: AtomicBool::new(true),
        }
    }

    fn lock(&self) -> std::sync::MutexGuard<'_, Inner> {
        self.inner.lock().unwrap_or_else(|e| e.into_inner())
    }

    /// How many are kept (started or ready).
    pub fn kept(&self) -> usize {
        self.lock().by_key.len()
    }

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

    /// Starts one for the front door's settings unless one is kept for them already (or the daemon is stopping);
    /// whether it started one. One kept for other settings is ended (one front door). Its program starts in its own
    /// task: `-v`, the program, `initialize`.
    pub async fn fill(self: &Arc<Self>, rt: &ClaudeRuntime, trigger: &str) -> bool {
        let tail = self.tail.load(Ordering::SeqCst);
        let Some(key) = key_of(rt, tail) else {
            return false;
        };
        for s in self.others(&key) {
            tokio::spawn(end(s, why::SETTINGS));
        }
        let kept = {
            let mut inner = self.lock();
            if inner.closed {
                return false;
            }
            inner.by_key.remove(&key)
        };
        if let Some(mut s) = kept {
            // one still starting is kept; a finished start is looked at (its program still running) and kept, or
            // replaced
            let usable = match s.connect.as_ref() {
                Some(c) if !c.is_finished() => true,
                Some(_) => match s.client().await {
                    Some(client) if client.alive() => {
                        s.connect = Some(tokio::spawn(async move { Ok(client) }));
                        true
                    }
                    Some(client) => {
                        client.disconnect().await;
                        false
                    }
                    None => false,
                },
                None => false,
            };
            if usable {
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
                    tokio::spawn(end(s, why::SETTINGS));
                }
                return false;
            }
            tokio::spawn(end(s, why::CRASHED));
        }
        let n = self.ids.fetch_add(1, Ordering::SeqCst) + 1;
        let run_id = format!("run-{}", (rt.host.token_hex)(6));
        let url = rt.relay_url(&run_id);
        let Ok((cli, options)) = rt.options_with(url, None, false, tail) else {
            rt.proxy.forget(&run_id);
            return false;
        };
        let (spawner, environ, urandom4) = (
            rt.host.spawner.clone(),
            rt.host.environ.clone(),
            rt.host.urandom4.clone(),
        );
        let name = ready::id_of("claude", n);
        let (log, told) = (rt.ready.clone(), name.clone());
        let connect = tokio::spawn(async move {
            let c = Client::connect(spawner.as_ref(), &cli, &environ, &options, urandom4).await;
            if let Some(pid) = c.as_ref().ok().and_then(Client::pid) {
                log.running("claude", &told, pid);
            }
            c
        });
        let trigger = ready::trigger::known(trigger);
        rt.ready.started(&ready::Started {
            runtime: "claude".into(),
            id: name.clone(),
            trigger: trigger.into(),
            pid: None,
            model: rt.model.clone().unwrap_or_default(),
            effort: rt.effort.clone().unwrap_or_default(),
        });
        let born = Instant::now();
        let weak: Weak<Spares> = Arc::downgrade(self);
        let (k, idle) = (key.clone(), self.idle);
        let spare = Spare {
            n,
            run_id,
            born,
            trigger,
            stamp: sign_in_stamp(rt),
            connect: Some(connect),
            expiry: Some(tokio::spawn(async move {
                tokio::time::sleep(idle).await;
                if let Some(pool) = weak.upgrade() {
                    pool.expire(&k, n).await;
                }
            })),
            proxy: Some(rt.proxy.clone()),
            tell: Some((rt.ready.clone(), name)),
        };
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
                tokio::spawn(end(s, if closed { why::QUIT } else { why::SETTINGS }));
                false
            }
            None => true,
        }
    }

    /// The idle limit passed: the spare `n` is ended if it is still kept.
    async fn expire(&self, key: &str, n: u64) {
        let spare = {
            let mut inner = self.lock();
            match inner.by_key.get(key) {
                Some(s) if s.n == n => inner.by_key.remove(key),
                _ => None,
            }
        };
        if let Some(mut s) = spare {
            // this task is the expiry: let it go, not abort itself
            drop(s.expiry.take());
            end(s, why::IDLE).await;
        }
    }

    /// The spare kept for this call's settings, when usable (see the module). One kept for other settings is ended.
    pub(super) async fn take(&self, rt: &ClaudeRuntime, tail: bool) -> Take {
        self.tail.store(tail, Ordering::SeqCst);
        let Some(key) = key_of(rt, tail) else {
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
            tokio::spawn(end(s, why::SETTINGS));
        }
        let Some(mut spare) = mine else {
            return refused.unwrap_or(Take::None);
        };
        if let Some(e) = spare.expiry.take() {
            e.abort();
        }
        let which = spare.which();
        if spare.born.elapsed() >= self.idle {
            tokio::spawn(end(spare, why::IDLE));
            return Take::Refused("it waited past the idle limit", why::IDLE, which);
        }
        if sign_in_stamp(rt) != spare.stamp {
            tokio::spawn(end(spare, why::SIGN_IN));
            return Take::Refused("FERB's sign-in changed", why::SIGN_IN, which);
        }
        if spare.connect.as_ref().is_some_and(|c| !c.is_finished()) {
            return Take::Starting(Box::new(spare));
        }
        match spare.client().await {
            Some(client) if client.alive() => Take::Ready(Box::new(spare), client),
            other => {
                if let Some(c) = other {
                    tokio::spawn(async move { c.disconnect().await });
                }
                tokio::spawn(end(spare, why::CRASHED));
                Take::Refused("its program ended", why::CRASHED, which)
            }
        }
    }

    /// ORCH-781: every one kept ended because the front door's settings changed (another runtime was chosen).
    pub async fn end_all(&self, why: &'static str) {
        let all: Vec<Spare> = {
            let mut inner = self.lock();
            inner.by_key.drain().map(|(_, s)| s).collect()
        };
        for s in all {
            end(s, why).await;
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
            end(s, why::QUIT).await;
        }
    }
}

/// After a front-door start (or when asked to prepare), one is started for the next message (in its own task).
pub(super) fn refill(rt: &ClaudeRuntime, trigger: &'static str) {
    if !rt.spare || rt.mode != Mode::Supervisor || tokio::runtime::Handle::try_current().is_err() {
        return;
    }
    let pool = rt.spares.clone();
    let rt = rt.clone();
    tokio::spawn(async move {
        pool.fill(&rt, trigger).await;
    });
}
