//! Terminal sessions on the phone (kb HAND-730, PHN-857; T-1366): real PTYs, ported from the owner's tested experiment
//! (`~/Desktop/remote-session`, its FERB_HANDOFF.md).
//!
//! A session is an interactive login shell (`$SHELL -il`) in a PTY. A Mac terminal tab becomes one through the guarded
//! hook at the top of `~/.zshrc` (`ferb setup terminal-sessions on`, ferb-device `zshrc_hook`), which execs `ferb
//! pty-wrap` ([`client`]): the tab holds its PTY and shell itself (the owner, 2026-12-03: "The tab holds it") and joins
//! this area over a Unix socket in FERB's run folder ([`wrap`]), again after every restart of FERB, under the same id.
//! A phone starts one in a folder with an optional first command ([`rpc`], `pty.create`): FERB's service holds that
//! PTY, and it ends when FERB stops. Closing a Mac tab ends its session at once; ended sessions are never listed.
//! Terminals opened before the hook are listed apart ([`scan`]) so the phone shows its banner only when there are
//! some.
//!
//! What a session shows stays in memory (a 384 KiB replay each, in the tab's wrapper and here, [`session`]) and the
//! phone link: never a model, a trace, the journal, a log or the database (PHN-857, AGENTS.md rule 7). The journal gets
//! only that a session started, joined FERB again or ended, and by which side. Every `pty.*` method is the phone's
//! alone (no local role): FERB's AI can't list, read or type into sessions.
//!
//! The owner's shell, not FERB's: a Mac tab's shell is the tab's own child with the tab's environment; a phone's gets
//! a terminal app's login base ([`env`]); never FERB's sandbox, proxy or variables.

pub mod client;
pub mod env;
pub mod modes;
pub mod names;
pub mod rpc;
pub mod scan;
pub mod session;
pub mod setup_cmd;
pub mod sizes;
pub mod wrap;

use std::collections::{BTreeMap, HashSet};
use std::ffi::OsString;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Mutex};

use ferb_core::interfaces::Clock;
use ferb_core::pty::Ptys;
use serde_json::{json, Map, Value};
use tokio::sync::{mpsc, watch};

use session::{lock, By, Joined, New, Session, Side, Write};

/// The wrap socket, in FERB's home.
pub const SOCKET: &str = "run/pty.sock";

/// How long a new session waits before its first command is typed, and between it and Enter (the experiment's).
pub const COMMAND_AFTER: std::time::Duration = std::time::Duration::from_millis(180);
pub const ENTER_AFTER_COMMAND: std::time::Duration = std::time::Duration::from_millis(25);

/// A lifecycle row for the journal (`pty.started`, `pty.ended`).
pub type Note = Arc<dyn Fn(&str, Value) + Send + Sync>;

/// A program every session runs in place of the owner's shell (a test's).
#[derive(Clone, Debug)]
pub struct Shell {
    pub program: PathBuf,
    pub args: Vec<OsString>,
}

/// What the area takes from the composition.
pub struct Parts {
    pub ptys: Arc<dyn Ptys>,
    /// Monotonic seconds, for the phones' terminal grants.
    pub clock: Arc<dyn Clock>,
    /// A lifecycle row (`pty.started`, `pty.ended`): never a byte of a session.
    pub journal: Note,
    /// The owner's home: `~` in folders, `~/.zshrc`'s hook, a phone session's first folder.
    pub user_home: PathBuf,
    /// The wrap socket (`<FERB home>/run/pty.sock`).
    pub socket: PathBuf,
    /// A test's program for every phone's session; None: the owner's login shell. (A Mac tab's wrapper starts the
    /// tab's own `$SHELL`.)
    pub shell: Option<Shell>,
    /// A terminal app's login base on this Mac (a phone's session's environment).
    pub login: Arc<dyn Fn() -> env::Login + Send + Sync>,
    /// The open-files limit the service started with (`home::starting_file_limit`).
    pub nofile: Option<u64>,
}

/// Why a session can't start: a new Mac tab's `ferb pty-wrap` then opens a plain shell (one joining again tries
/// later).
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Refused {
    /// The tab is itself a session's terminal (a nested `ferb pty-wrap`, trap 2).
    Nested,
    /// FERB is stopping.
    Stopping,
    /// The PTY or the shell couldn't be started.
    Failed(String),
    /// A phone closed this Mac tab's session while the tab was away: the tab is told `close`, not refused.
    Closed,
}

impl Refused {
    pub fn words(&self) -> String {
        match self {
            Refused::Nested => "Already inside a FERB terminal session".into(),
            Refused::Stopping => "FERB is stopping".into(),
            Refused::Failed(why) => format!("The terminal session couldn't start ({why})"),
            Refused::Closed => "That terminal session has ended.".into(),
        }
    }
}

/// How many Mac tabs' sessions phones closed are remembered (a tab whose `close` was lost and joins again is told it).
const CLOSED_KEPT: usize = 256;

pub(super) struct Inner {
    parts: Parts,
    sessions: Mutex<BTreeMap<String, Arc<Session>>>,
    /// Bumped when the list moves: a session started or ended, or a fact of one changed.
    list: Arc<watch::Sender<u64>>,
    pub(super) grants: Mutex<rpc::Grants>,
    /// Phone streams open now: the foreground programs are looked at only while one is.
    watching: AtomicUsize,
    /// True once FERB is stopping: no session starts or joins, and the tabs' connections let go.
    stopping: watch::Sender<bool>,
    /// The Mac tabs' sessions phones closed, newest last (at most [`CLOSED_KEPT`]).
    closed: Mutex<std::collections::VecDeque<String>>,
}

/// The terminal area: every live session, the phones' grants.
#[derive(Clone)]
pub struct Area(pub(super) Arc<Inner>);

/// A new session's id: 12 hex characters (a Mac tab's wrapper makes its own the same way).
pub fn new_id() -> String {
    let mut b = [0u8; 6];
    if getrandom::fill(&mut b).is_err() {
        let n = session::now_ms() as u64 ^ u64::from(std::process::id());
        b.copy_from_slice(&n.to_le_bytes()[..6]);
    }
    hex::encode(b)
}

/// An id a tab may bring: 1–64 ASCII letters and digits.
fn valid_id(id: &str) -> bool {
    (1..=64).contains(&id.len()) && id.bytes().all(|b| b.is_ascii_alphanumeric())
}

/// A folder the owner named: `~` and `~/…` from his home; anything that isn't a folder is his home (rshd's
/// `valid_cwd`).
fn folder(given: Option<&str>, home: &Path) -> PathBuf {
    let path = match given.map(str::trim).filter(|s| !s.is_empty()) {
        None => home.to_path_buf(),
        Some("~") => home.to_path_buf(),
        Some(p) => match p.strip_prefix("~/") {
            Some(rest) => home.join(rest),
            None => PathBuf::from(p),
        },
    };
    if path.is_absolute() && path.is_dir() {
        path
    } else {
        home.to_path_buf()
    }
}

impl Area {
    pub fn new(parts: Parts) -> Area {
        Area(Arc::new(Inner {
            parts,
            sessions: Mutex::new(BTreeMap::new()),
            list: Arc::new(watch::channel(0).0),
            grants: Mutex::new(rpc::Grants::default()),
            watching: AtomicUsize::new(0),
            stopping: watch::channel(false).0,
            closed: Mutex::new(std::collections::VecDeque::new()),
        }))
    }

    /// FERB is stopping.
    pub fn stopping(&self) -> bool {
        *self.0.stopping.borrow()
    }

    /// Set once FERB is stopping.
    pub fn stopping_watch(&self) -> watch::Receiver<bool> {
        self.0.stopping.subscribe()
    }

    pub fn socket(&self) -> &Path {
        &self.0.parts.socket
    }

    pub fn user_home(&self) -> &Path {
        &self.0.parts.user_home
    }

    fn home_text(&self) -> String {
        self.0.parts.user_home.to_string_lossy().into_owned()
    }

    pub(super) fn clock(&self) -> &Arc<dyn Clock> {
        &self.0.parts.clock
    }

    /// The live sessions.
    pub fn live(&self) -> Vec<Arc<Session>> {
        lock(&self.0.sessions).values().cloned().collect()
    }

    pub fn get(&self, id: &str) -> Option<Arc<Session>> {
        lock(&self.0.sessions).get(id).cloned()
    }

    /// Waits for the list to move.
    pub fn list_changes(&self) -> watch::Receiver<u64> {
        self.0.list.subscribe()
    }

    fn moved(&self) {
        self.0.list.send_modify(|n| *n = n.wrapping_add(1));
    }

    fn journal(&self, kind: &str, data: Value) {
        (self.0.parts.journal)(kind, data);
    }

    /// A phone stream opened or closed (the foreground programs are looked at while one is open).
    pub(super) fn watching(&self, open: bool) {
        if open {
            self.0.watching.fetch_add(1, Ordering::SeqCst);
        } else {
            self.0.watching.fetch_sub(1, Ordering::SeqCst);
        }
    }

    fn start(
        &self,
        new: New,
        program: PathBuf,
        args: Vec<OsString>,
        env: Vec<(OsString, OsString)>,
        command: Option<String>,
    ) -> Result<Arc<Session>, Refused> {
        if self.stopping() {
            return Err(Refused::Stopping);
        }
        let start = ferb_core::pty::Start {
            program,
            args,
            cwd: PathBuf::from(&new.cwd),
            env,
            cols: new.cols,
            rows: new.rows,
            nofile: self.0.parts.nofile,
        };
        let started = self
            .0
            .parts
            .ptys
            .start(&start)
            .map_err(|e| Refused::Failed(e.to_string()))?;
        let (s, tasks) =
            Session::local(new, started, self.0.parts.ptys.clone(), self.0.list.clone())
                .map_err(|e| Refused::Failed(e.to_string()))?;
        lock(&self.0.sessions).insert(s.id.clone(), s.clone());
        let me = self.clone();
        let weak = Arc::downgrade(&s);
        s.run_local(tasks, move |code| {
            if let Some(s) = weak.upgrade() {
                me.end(&s, By::Shell, code);
            }
        });
        if let Some(cmd) = command
            .map(|c| c.trim().to_string())
            .filter(|c| !c.is_empty())
        {
            // typed into the interactive login shell once it starts, so its PATH is loaded and leaving the program
            // drops back to the shell (HAND-730)
            s.write(Write::Pause(COMMAND_AFTER));
            s.write(Write::Bytes(cmd.into_bytes()));
            s.write(Write::Pause(ENTER_AFTER_COMMAND));
            s.write(Write::Bytes(b"\r".to_vec()));
        }
        let mut row = Map::new();
        row.insert("id".into(), json!(s.id));
        row.insert("by".into(), json!(s.started_by.as_str()));
        if let Some(d) = &s.device {
            row.insert("device".into(), json!(d));
        }
        self.journal("pty.started", Value::Object(row));
        self.moved();
        Ok(s)
    }

    /// The owner's login shell, as the account database names it.
    fn login_shell(&self, login: &env::Login) -> (PathBuf, Vec<OsString>) {
        if let Some(sh) = &self.0.parts.shell {
            return (sh.program.clone(), sh.args.clone());
        }
        let shell = if login.shell.is_empty() {
            OsString::from("/bin/zsh")
        } else {
            login.shell.clone()
        };
        (PathBuf::from(shell), vec![OsString::from("-il")])
    }

    /// `pty.create`: a session a phone starts in `cwd` (its home when that isn't a folder), with `command` typed
    /// into it once it starts.
    pub fn start_phone(
        &self,
        device: &str,
        cwd: Option<&str>,
        command: Option<&str>,
        cols: u16,
        rows: u16,
    ) -> Result<Arc<Session>, Refused> {
        let login = (self.0.parts.login)();
        let id = new_id();
        let cwd = folder(cwd, &self.0.parts.user_home);
        let (program, args) = self.login_shell(&login);
        let env = env::for_phone(&login, &id);
        self.start(
            New {
                id,
                started_by: Side::Phone,
                device: Some(device.to_string()),
                cwd: cwd.to_string_lossy().into_owned(),
                cols,
                rows,
                app: None,
                outer_tty: None,
            },
            program,
            args,
            env,
            command.map(str::to_string),
        )
    }

    /// A Mac tab's wrapper joins (its `hello`, [`wrap`]): its session, which the tab holds, from now on fed by its
    /// connection (`to_tab`: what FERB tells it). On a join after FERB restarted (`rejoin`), the same id with the
    /// tab's replay, modes and fit. Refused when FERB is stopping, or when the tab is a session's own terminal (trap 2).
    pub fn join_tab(
        &self,
        hello: wrap::Hello,
        peer: Option<u32>,
        to_tab: mpsc::UnboundedSender<wrap::ToTab>,
    ) -> Result<Arc<Session>, Refused> {
        if self.stopping() {
            return Err(Refused::Stopping);
        }
        if !valid_id(&hello.id) {
            return Err(Refused::Failed("its id".into()));
        }
        if hello.rejoin && lock(&self.0.closed).contains(&hello.id) {
            return Err(Refused::Closed);
        }
        let nested = !hello.tty.is_empty()
            && self
                .live()
                .iter()
                .any(|s| s.tty == hello.tty && s.ended().is_none());
        if nested {
            return Err(Refused::Nested);
        }
        let ptys = self.0.parts.ptys.clone();
        let app = hello.app.clone().filter(|a| !a.is_empty()).or_else(|| {
            peer.and_then(|pid| {
                let rows = ptys.processes();
                let by_pid: std::collections::HashMap<u32, &ferb_core::pty::ProcRow> =
                    rows.iter().map(|r| (r.pid, r)).collect();
                names::app_above(pid, &by_pid)
            })
        });
        // the shell's folder now (it may have moved while FERB was away), else the tab's
        let cwd = (hello.pid > 0)
            .then(|| ptys.cwd(hello.pid))
            .flatten()
            .unwrap_or_else(|| {
                folder(Some(&hello.cwd), &self.0.parts.user_home)
                    .to_string_lossy()
                    .into_owned()
            });
        let rejoin = hello.rejoin;
        let (s, writes) = Session::tab(
            New {
                id: hello.id,
                started_by: Side::Mac,
                device: None,
                cwd,
                cols: hello.cols,
                rows: hello.rows,
                app,
                outer_tty: Some(hello.tty),
            },
            Joined {
                tty: hello.pty,
                pid: hello.pid,
                created_ms: hello.created_ms,
                replay: hello.replay,
                modes: modes::Modes {
                    alternate_screen: hello.alternate_screen,
                    bracketed_paste: hello.bracketed_paste,
                },
                policy: hello.policy.as_deref().map(sizes::Policy::parse),
            },
            to_tab,
            ptys,
            self.0.list.clone(),
        );
        let taken = {
            let mut map = lock(&self.0.sessions);
            let taken = map.contains_key(&s.id);
            if !taken {
                map.insert(s.id.clone(), s.clone());
            }
            taken
        };
        if taken {
            return Err(Refused::Failed("its id".into()));
        }
        s.run_tab(writes);
        let kind = if rejoin {
            "pty.rejoined"
        } else {
            "pty.started"
        };
        self.journal(kind, json!({"id": s.id, "by": Side::Mac.as_str()}));
        self.moved();
        Ok(s)
    }

    /// Ends a session (the first end counts): out of the list at once, the journal told, its shell hung up.
    pub fn end(&self, s: &Arc<Session>, by: By, code: Option<i32>) {
        if !s.mark_ended(by, code) {
            return;
        }
        lock(&self.0.sessions).remove(&s.id);
        if by == By::Phone && s.mac_attached() {
            let mut closed = lock(&self.0.closed);
            closed.push_back(s.id.clone());
            if closed.len() > CLOSED_KEPT {
                closed.pop_front();
            }
        }
        let mut row = Map::new();
        row.insert("id".into(), json!(s.id));
        row.insert("by".into(), json!(by.as_str()));
        if let Some(c) = code {
            row.insert("code".into(), json!(c));
        }
        if let Some(d) = &s.device {
            row.insert("device".into(), json!(d));
        }
        self.journal("pty.ended", Value::Object(row));
        self.moved();
        s.hang_up();
    }

    /// FERB is stopping: no session starts or joins; a phone's session ends (journaled `by: ferb`: FERB holds its PTY);
    /// a Mac tab's goes on in its tab, whose connection lets go (the tab joins FERB's next start).
    pub fn shutdown(&self) {
        self.0.stopping.send_replace(true);
        for s in self.live() {
            if !s.mac_attached() {
                self.end(&s, By::Ferb, None);
            }
        }
        let _ = std::fs::remove_file(&self.0.parts.socket);
    }

    /// One session as a phone sees it (protocol.md §5).
    pub fn summary(&self, s: &Session) -> Value {
        let home = self.home_text();
        let st = lock(&s.state);
        json!({
            "id": s.id,
            "title": names::title(&st.cwd, &st.command),
            "cwd": st.cwd,
            "short_cwd": names::short_path(&st.cwd, &home),
            "command": st.command,
            "kind": names::kind(&st.command),
            "started_by": s.started_by.as_str(),
            "app": st.app,
            "tty": s.tty,
            "cols": st.sizes.cols,
            "rows": st.sizes.rows,
            "policy": st.sizes.policy.as_str(),
            "mac_attached": s.mac_attached(),
            "phones": st.phones,
            "alternate_screen": st.modes.modes.alternate_screen,
            "bracketed_paste": st.modes.modes.bracketed_paste,
            "created_ms": s.created_ms,
            "active_ms": st.active_ms,
        })
    }

    /// Looks again at each session's foreground program and folder (`proc_pidinfo` by its shell's pid, the process
    /// table): blocking, one process table for every session.
    pub fn refresh(&self) {
        let live: Vec<Arc<Session>> = self.live().into_iter().filter(|s| s.pid() > 0).collect();
        if live.is_empty() {
            return;
        }
        let ptys = self.0.parts.ptys.clone();
        let rows = ptys.processes();
        let mut moved = false;
        for s in live {
            let shell = s.pid();
            let fg = s.foreground_group();
            let (pid, command) = scan::foreground(&rows, fg, shell);
            let cwd = ptys.cwd(pid).or_else(|| ptys.cwd(shell));
            let changed = {
                let mut st = lock(&s.state);
                let mut changed = false;
                if st.command != command {
                    st.command = command;
                    changed = true;
                }
                if let Some(c) = cwd.filter(|c| *c != st.cwd) {
                    st.cwd = c;
                    changed = true;
                }
                changed
            };
            if changed {
                s.touched();
                moved = true;
            }
        }
        if moved {
            self.moved();
        }
    }

    /// The terminals opened before the hook (blocking: the process table).
    pub fn unwrapped(&self) -> Vec<scan::Unwrapped> {
        let live = self.live();
        let mut slaves = HashSet::new();
        let mut outers = HashSet::new();
        for s in &live {
            slaves.insert(s.tty.clone());
            let outer = lock(&s.state).outer_tty.clone();
            if let Some(t) = outer {
                outers.insert(t);
            }
        }
        let ptys = self.0.parts.ptys.clone();
        let rows = ptys.processes();
        scan::unwrapped(&rows, &slaves, &outers, &self.home_text(), &|pid| {
            ptys.cwd(pid)
        })
    }

    /// Whether the hook is in `~/.zshrc` now.
    pub fn hook_installed(&self) -> bool {
        ferb_device::zshrc_hook::installed(&self.0.parts.user_home.join(".zshrc"))
    }

    /// The list a phone shows (protocol.md §5): the live sessions, most recently active first; the unwrapped
    /// terminals; whether the hook is on.
    pub fn list_with(&self, unwrapped: &[scan::Unwrapped]) -> Value {
        let mut live = self.live();
        live.sort_by_key(|s| std::cmp::Reverse(lock(&s.state).active_ms));
        let sessions: Vec<Value> = live.iter().map(|s| self.summary(s)).collect();
        let unwrapped: Vec<Value> = unwrapped.iter().map(scan::Unwrapped::json).collect();
        json!({"sessions": sessions, "unwrapped": unwrapped, "hook": {"installed": self.hook_installed()}})
    }

    /// Every second while a phone has a terminal stream open: the foreground programs and folders looked at again.
    pub async fn inspect(self) -> Result<(), String> {
        loop {
            tokio::time::sleep(std::time::Duration::from_secs(1)).await;
            if self.0.watching.load(Ordering::SeqCst) == 0 || self.live().is_empty() {
                continue;
            }
            let me = self.clone();
            tokio::task::spawn_blocking(move || me.refresh())
                .await
                .map_err(|e| format!("JoinError: {e}"))?;
        }
    }

    /// A phone locked its app or was removed: its terminal grant ends, and its terminal streams with it (PHN-857).
    pub fn phone_locked(&self, device: &str) {
        lock(&self.0.grants).end(device);
    }
}

/// The real daemon's area (compose): the Mac's PTYs, the account's login base, the service's starting file limit.
pub fn real_parts(
    ferb_home: &Path,
    user_home: &Path,
    clock: Arc<dyn Clock>,
    journal: Note,
    shell: Option<Shell>,
) -> Parts {
    let home = user_home.to_path_buf();
    Parts {
        ptys: Arc::new(ferb_platform_macos::pty::MacPtys),
        clock,
        journal,
        user_home: user_home.to_path_buf(),
        socket: ferb_home.join(SOCKET),
        shell,
        login: Arc::new(move || login_base(&home)),
        nofile: crate::home::starting_file_limit(),
    }
}

/// What a terminal app's login shell starts from on this Mac: the account's home, name and shell, its temporary
/// folder, the service's language from launchd, and launchd's ssh agent for the session.
pub fn login_base(user_home: &Path) -> env::Login {
    let account = crate::host::Account::read();
    let (home, user, shell) = match account {
        Some(a) => (a.dir, a.name, a.shell),
        None => (
            user_home.as_os_str().to_owned(),
            std::env::var_os("USER").unwrap_or_default(),
            OsString::from("/bin/zsh"),
        ),
    };
    env::Login {
        home,
        user,
        shell,
        tmpdir: crate::host::account_temp_dir(),
        locale: env::locale_of(std::env::vars_os()),
        ssh_auth_sock: launchd_ssh_agent(),
    }
}

/// `launchctl getenv SSH_AUTH_SOCK`: the ssh agent launchd keeps for the login session (the service's own environment
/// no longer has it: host.rs rebuilt it).
fn launchd_ssh_agent() -> Option<OsString> {
    use std::os::unix::ffi::OsStringExt;
    let out = std::process::Command::new("/bin/launchctl")
        .args(["getenv", "SSH_AUTH_SOCK"])
        .stdin(std::process::Stdio::null())
        .stderr(std::process::Stdio::null())
        .output()
        .ok()?;
    let mut v = out.stdout;
    while v.last().is_some_and(|b| *b == b'\n') {
        v.pop();
    }
    (out.status.success() && !v.is_empty()).then(|| OsString::from_vec(v))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_folder_the_owner_names_is_used_only_when_it_is_one() {
        let dir = tempfile::tempdir().unwrap();
        let home = dir.path();
        std::fs::create_dir_all(home.join("Desktop/FERB")).unwrap();
        std::fs::write(home.join("file"), b"x").unwrap();
        assert_eq!(folder(None, home), home);
        assert_eq!(folder(Some("~"), home), home);
        assert_eq!(
            folder(Some("~/Desktop/FERB"), home),
            home.join("Desktop/FERB")
        );
        assert_eq!(
            folder(Some(&home.join("Desktop").to_string_lossy()), home),
            home.join("Desktop")
        );
        assert_eq!(folder(Some("~/file"), home), home, "a file is no folder");
        assert_eq!(folder(Some("relative"), home), home);
        assert_eq!(folder(Some("/no/such/folder"), home), home);
        assert_eq!(new_id().len(), 12);
    }
}
