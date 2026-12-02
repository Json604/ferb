//! `ferb pty-wrap` (FERB.app's `Contents/Resources/bin/ferb`): what the `~/.zshrc` hook execs in a new Mac terminal
//! tab. It holds the tab's terminal session itself (the owner, 2026-12-03: "The tab holds it"): a PTY of its own with
//! the tab's login shell on it (`$SHELL -il` with the tab's environment, a child of this program and so of the tab's
//! app: macOS asks and grants for it as for the tab), its own replay of the last 384 KiB, and a connection to FERB's
//! service ([`super::wrap`]) that streams the output there and takes the phones' keys, sizes and close. FERB
//! restarting never touches the tab: the wrapper keeps the shell, tries again ([`AGAIN_FIRST`], doubling to
//! [`AGAIN_MOST`]) and joins FERB's next start under the same id, with its replay. A port of the owner's tested `rsh
//! wrap` (`bin/rsh.rs`) and rshd's PTY (`pty.rs`), with their traps kept:
//!
//! - **FERB down never locks him out** (trap 1): when FERB's service can't be reached as the tab opens (no socket,
//!   refused, no answer within [`ANSWER_WAIT`]), when the tab is already a session (`FERB_SESSION_ID`), or when FERB
//!   refuses the wrap (the tab is a session's own terminal: trap 2), it at once `exec`s `$SHELL -il` with
//!   `FERB_PTY_BYPASS=1` (the hook's guard then leaves that shell alone). Once it holds a shell, only the tab's close,
//!   the shell's end or a phone's close ends it.
//! - **fd 0 is never made non-blocking** (trap 3: it shares its file description with stdout and stderr): a thread of
//!   its own reads it and another writes fd 1, both blocking.
//! - **Raw mode is restored** on every way out ([`RawMode`] on drop).
//! - **SIGWINCH** gives the PTY the tab's new size (FERB weighs it against a phone's while joined, trap 8; alone, the
//!   tab's own); **SIGHUP** and **SIGTERM** (the tab closed) end the session in FERB at once and hang the shell up.
//! - The inner shell's environment is the tab's, less VS Code's injection and FERB's variables (trap 2, [`env`]).
//!
//! It never starts FERB's service: launchd does.

use std::ffi::OsString;
use std::os::fd::{AsFd, AsRawFd, OwnedFd, RawFd};
use std::os::unix::process::CommandExt;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use ferb_core::pty::{Ptys, Start};
use ferb_platform_macos::pty::{tty_name, window_size, MacPtys, RawMode};
use tokio::io::unix::AsyncFd;
use tokio::io::{AsyncWriteExt, Interest};
use tokio::net::unix::OwnedWriteHalf;
use tokio::net::UnixStream;
use tokio::signal::unix::{signal, Signal, SignalKind};
use tokio::sync::{mpsc, oneshot, watch};

use super::session::{self, lock, until_set, Read, Ring, KILL_AFTER, LAST_OUTPUT, READ_CHUNK};
use super::wrap::{line, read_frames, AbortOnDrop, FromTab, Hello, ToTab, TAB_FRAME};
use super::{env, modes, sizes};

/// The command the hook runs: `ferb pty-wrap`.
pub const COMMAND: &str = "pty-wrap";

/// How long FERB's service may take to connect and answer a hello (the tab's first: then it gets a plain shell).
pub const ANSWER_WAIT: Duration = Duration::from_secs(2);
/// After FERB went away, the first wait before trying again; each failed try doubles it, up to [`AGAIN_MOST`].
pub const AGAIN_FIRST: Duration = Duration::from_millis(250);
pub const AGAIN_MOST: Duration = Duration::from_secs(5);
/// After the shell ended, how long its last output may take to reach the tab and FERB.
pub const FLUSH_WAIT: Duration = Duration::from_secs(1);

/// Why the tab gets a plain shell instead.
#[derive(Debug)]
pub struct Fallback(pub String);

fn fallback(e: impl std::fmt::Display) -> Fallback {
    Fallback(e.to_string())
}

/// `exec $SHELL -il` with `FERB_PTY_BYPASS=1` (rsh.rs `fallback_bypass_shell`): the tab's own shell, untouched by FERB.
pub fn bypass() -> ! {
    let shell = std::env::var_os("SHELL")
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| "/bin/zsh".into());
    let err = std::process::Command::new(&shell)
        .arg("-il")
        .env(env::BYPASS, "1")
        .exec();
    eprintln!("ferb: the shell couldn't start: {err}");
    std::process::exit(1);
}

/// `ferb pty-wrap [command…]`: the shell's exit status, or a plain shell in its place.
pub fn main(args: &[String]) -> i32 {
    if std::env::var_os(env::SESSION_ID).is_some() {
        bypass();
    }
    let runtime = match tokio::runtime::Builder::new_current_thread()
        .enable_all()
        .build()
    {
        Ok(r) => r,
        Err(_) => bypass(),
    };
    let socket = match crate::home::resolve() {
        Ok((home, _)) => home.join(super::SOCKET),
        Err(_) => bypass(),
    };
    let command = (args.len() > 1).then(|| args[1..].join(" "));
    match runtime.block_on(run(socket, command)) {
        Ok(code) => code,
        Err(Fallback(_)) => {
            drop(runtime);
            bypass()
        }
    }
}

/// The tab's login shell: `$SHELL -il`, as the plain shell would be.
fn login_shell() -> (PathBuf, Vec<OsString>) {
    let shell = std::env::var_os("SHELL")
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| "/bin/zsh".into());
    (PathBuf::from(shell), vec![OsString::from("-il")])
}

/// The tab's folder (its home when that is gone).
fn start_folder() -> PathBuf {
    std::env::current_dir()
        .ok()
        .filter(|p| p.is_dir())
        .or_else(|| {
            std::env::var_os("HOME")
                .map(PathBuf::from)
                .filter(|p| p.is_dir())
        })
        .unwrap_or_else(|| PathBuf::from("/"))
}

/// What the tab says of itself at every join.
struct Facts {
    id: String,
    /// The tab's own terminal.
    tty: String,
    cwd: String,
    app: Option<String>,
    created_ms: i64,
}

/// The replay and the two modes, as the tab's PTY printed them.
#[derive(Default)]
struct Kept {
    ring: Ring,
    modes: modes::Scanner,
}

/// The sizes the tab weighs.
struct Fit {
    /// The tab's window.
    mac: (u16, u16),
    /// The PTY's size now.
    pty: (u16, u16),
    /// The fit FERB last said, brought to its next start.
    policy: Option<String>,
}

/// What the wrapper holds: the tab's shell and PTY, its replay, its sizes.
struct Tab {
    facts: Facts,
    /// The shell: the leader of its own session and group.
    pid: u32,
    /// The PTY's terminal (the session's).
    pty: String,
    /// The master, until the shell is hung up.
    master: Mutex<Option<Arc<AsyncFd<OwnedFd>>>>,
    ptys: Arc<dyn Ptys>,
    kept: Mutex<Kept>,
    /// Bumped on output: the link follows it.
    pulse: watch::Sender<u64>,
    fit: Mutex<Fit>,
    /// To the PTY, in order: the tab's keys, a phone's, the first command.
    writes: mpsc::UnboundedSender<Vec<u8>>,
}

impl Tab {
    fn master(&self) -> Option<Arc<AsyncFd<OwnedFd>>> {
        lock(&self.master).clone()
    }

    fn output(&self, bytes: &[u8]) {
        {
            let mut k = lock(&self.kept);
            k.ring.push(bytes);
            k.modes.feed(bytes);
        }
        self.pulse.send_modify(|n| *n = n.wrapping_add(1));
    }

    /// The PTY's size (its program gets SIGWINCH when it changes).
    fn set_pty(&self, cols: u16, rows: u16) {
        if let Some(m) = self.master() {
            self.ptys.resize(m.get_ref().as_fd(), cols, rows);
        }
        lock(&self.fit).pty = (cols, rows);
    }

    /// The tab's own size for the PTY (FERB away: no phone to weigh it against).
    fn fit_mac(&self) {
        let (want, now) = {
            let f = lock(&self.fit);
            (sizes::clamp(f.mac.0, f.mac.1), f.pty)
        };
        if want != now {
            self.set_pty(want.0, want.1);
        }
    }

    /// The PTY isn't at the tab's size (a phone's, or a fit FERB holds).
    fn away_from_mac(&self) -> bool {
        let f = lock(&self.fit);
        f.pty != sizes::clamp(f.mac.0, f.mac.1)
    }

    /// The hello that joins FERB's next start, and the replay's end it carries everything before.
    fn hello_again(&self) -> (Hello, u64) {
        let (replay, end, m) = {
            let k = lock(&self.kept);
            (k.ring.all(), k.ring.end(), k.modes.modes)
        };
        let (mac, policy) = {
            let f = lock(&self.fit);
            (f.mac, f.policy.clone())
        };
        let hello = Hello {
            id: self.facts.id.clone(),
            tty: self.facts.tty.clone(),
            pty: self.pty.clone(),
            cwd: self.facts.cwd.clone(),
            cols: mac.0,
            rows: mac.1,
            app: self.facts.app.clone(),
            created_ms: self.facts.created_ms,
            rejoin: true,
            pid: self.pid,
            policy,
            alternate_screen: m.alternate_screen,
            bracketed_paste: m.bracketed_paste,
            replay,
        };
        (hello, end)
    }
}

/// A connection to FERB's service, joined.
struct Conn {
    wr: OwnedWriteHalf,
    frames: mpsc::Receiver<ToTab>,
    _reader: AbortOnDrop,
    /// The ring's offset FERB has everything before.
    offset: u64,
}

/// FERB's answer to a hello when it isn't `attached`.
#[derive(Debug)]
enum NotJoined {
    /// A phone closed this session while the tab was away (its `close` lost with the connection): the tab ends now.
    Closed,
    /// Unreachable, silent or refused: a new tab gets a plain shell, one joining again tries later.
    Not(String),
}

impl From<NotJoined> for Fallback {
    fn from(n: NotJoined) -> Fallback {
        match n {
            NotJoined::Closed => fallback("closed"),
            NotJoined::Not(why) => Fallback(why),
        }
    }
}

impl Conn {
    /// Says the hello and waits for FERB's answer.
    async fn join(stream: UnixStream, hello: Hello, offset: u64) -> Result<Conn, NotJoined> {
        let gone = || NotJoined::Not("FERB closed the connection".into());
        let (rd, wr) = stream.into_split();
        let (tx, frames) = mpsc::channel(64);
        let reader = AbortOnDrop(tokio::spawn(read_frames(rd, tx, ToTab::parse)));
        let mut c = Conn {
            wr,
            frames,
            _reader: reader,
            offset,
        };
        if !c.send(&FromTab::Hello(Box::new(hello))).await {
            return Err(gone());
        }
        match c.frames.recv().await {
            Some(ToTab::Attached { .. }) => Ok(c),
            Some(ToTab::Close) => Err(NotJoined::Closed),
            Some(ToTab::Error { message }) => Err(NotJoined::Not(message)),
            _ => Err(gone()),
        }
    }

    async fn send(&mut self, f: &FromTab) -> bool {
        self.wr.write_all(&line(&f.json())).await.is_ok()
    }
}

/// Opens the tab's session: FERB's yes first, then the shell on the tab's own PTY, then the relay until the session
/// ends. A plain shell instead ([`Fallback`]) when FERB can't be reached, doesn't answer or refuses.
pub async fn run(socket: PathBuf, command: Option<String>) -> Result<i32, Fallback> {
    let ptys: Arc<dyn Ptys> = Arc::new(MacPtys);
    let (cols, rows) = window_size(libc::STDOUT_FILENO);
    let cwd = start_folder();
    let facts = Facts {
        id: super::new_id(),
        tty: tty_name(libc::STDIN_FILENO),
        cwd: cwd.to_string_lossy().into_owned(),
        app: super::names::app_from_term_program(std::env::var("TERM_PROGRAM").ok().as_deref()),
        created_ms: session::now_ms(),
    };
    // FERB's service and its yes before the shell starts (traps 1 and 2)
    let joining = async {
        let stream = UnixStream::connect(&socket).await.map_err(fallback)?;
        let pair = ptys.open(cols, rows).map_err(fallback)?;
        let hello = Hello {
            id: facts.id.clone(),
            tty: facts.tty.clone(),
            pty: pair.tty.clone(),
            cwd: facts.cwd.clone(),
            cols,
            rows,
            app: facts.app.clone(),
            created_ms: facts.created_ms,
            ..Hello::default()
        };
        let conn = Conn::join(stream, hello, 0).await.map_err(Fallback::from)?;
        Ok::<_, Fallback>((conn, pair))
    };
    let (mut conn, pair) = tokio::time::timeout(ANSWER_WAIT, joining)
        .await
        .map_err(|_| fallback("FERB didn't answer"))??;
    let pty = pair.tty.clone();
    // the tab's login shell on the tab's own PTY, a child of this program (if it can't start, the connection goes
    // with this program and FERB ends the session it just listed)
    let (program, args) = login_shell();
    let started = ptys
        .spawn(
            pair,
            &Start {
                program,
                args,
                cwd,
                env: env::for_tab(std::env::vars_os().collect(), &facts.id),
                cols,
                rows,
                nofile: None,
            },
        )
        .map_err(fallback)?;
    let mut child = started.child;
    let pid = child.id().unwrap_or(0);
    // SAFETY: the AsyncFd owns the master (an OwnedFd): it stays open for as long as it is registered, and closes
    // only when the AsyncFd, which deregisters it first, is dropped.
    let master = match unsafe {
        AsyncFd::register_with_interest(started.master, Interest::READABLE | Interest::WRITABLE)
    } {
        Ok(m) => m,
        Err(e) => {
            let _ = child.start_kill();
            return Err(fallback(e));
        }
    };
    let _ = conn.send(&FromTab::Started { pid }).await;
    let (writes, writes_rx) = mpsc::unbounded_channel();
    let tab = Arc::new(Tab {
        facts,
        pid,
        pty,
        master: Mutex::new(Some(Arc::new(master))),
        ptys,
        kept: Mutex::new(Kept::default()),
        pulse: watch::channel(0).0,
        fit: Mutex::new(Fit {
            mac: (cols, rows),
            pty: (0, 0),
            policy: None,
        }),
        writes,
    });
    tab.fit_mac();
    Ok(relay(tab, child, writes_rx, conn, socket, command).await)
}

/// From the main loop to the link.
enum Up {
    /// The tab's window changed.
    Size,
    /// The tab typed while the PTY isn't at its size.
    Typed,
    /// The shell ended: its last output, then `exited`.
    Exited(Option<i32>),
}

/// How the session ended.
enum End {
    /// The tab closed (SIGHUP, SIGTERM, its terminal gone).
    Tab,
    /// A phone closed it.
    Phone,
    /// The shell ended.
    Shell(Option<i32>),
}

/// Waits for the signal (forever when it couldn't be set up).
async fn next(s: &mut Option<Signal>) {
    if let Some(s) = s {
        if s.recv().await.is_some() {
            return;
        }
    }
    std::future::pending::<()>().await
}

/// The relay between the tab, its PTY and FERB, until the session ends; the shell's exit status.
async fn relay(
    tab: Arc<Tab>,
    mut child: tokio::process::Child,
    writes: mpsc::UnboundedReceiver<Vec<u8>>,
    conn: Conn,
    socket: PathBuf,
    command: Option<String>,
) -> i32 {
    let mut raw = RawMode::enter(libc::STDIN_FILENO);
    let mut keys = read_keys();
    let (out, flushed) = write_out();
    let (read_done_tx, mut read_done) = watch::channel(false);
    let reader = AbortOnDrop(tokio::spawn(read_pty(tab.clone(), out, read_done_tx)));
    let writer = AbortOnDrop(tokio::spawn(write_pty(tab.clone(), writes)));
    let (ups, ups_rx) = mpsc::unbounded_channel();
    let (closes_tx, mut closes) = mpsc::unbounded_channel::<()>();
    let link = tokio::spawn(link(tab.clone(), socket, conn, ups_rx, closes_tx));
    if let Some(cmd) = command
        .map(|c| c.trim().to_string())
        .filter(|c| !c.is_empty())
    {
        tokio::spawn(type_command(tab.clone(), cmd));
    }
    let mut winch = signal(SignalKind::window_change()).ok();
    let mut hup = signal(SignalKind::hangup()).ok();
    let mut term = signal(SignalKind::terminate()).ok();
    let end = loop {
        tokio::select! {
            status = child.wait() => break End::Shell(status.ok().and_then(|s| s.code())),
            _ = next(&mut hup) => break End::Tab,
            _ = next(&mut term) => break End::Tab,
            key = keys.recv() => match key {
                Some(bytes) => {
                    let _ = tab.writes.send(bytes);
                    // in Auto Fit, typing on the Mac gives the PTY the Mac's size back (FERB weighs it)
                    if tab.away_from_mac() {
                        let _ = ups.send(Up::Typed);
                    }
                }
                // the tab's terminal is gone
                None => break End::Tab,
            },
            _ = next(&mut winch) => {
                let size = window_size(libc::STDOUT_FILENO);
                lock(&tab.fit).mac = size;
                let _ = ups.send(Up::Size);
            }
            Some(()) = closes.recv() => break End::Phone,
        }
    };
    let code = match end {
        End::Tab => {
            // the session ends in FERB at once (the connection goes), then the shell is hung up
            link.abort();
            hang_up(&tab, &mut child, reader, writer).await;
            0
        }
        End::Phone => {
            let code = hang_up(&tab, &mut child, reader, writer).await;
            let _ = tokio::time::timeout(FLUSH_WAIT, flushed).await;
            let _ = ups.send(Up::Exited(code));
            let _ = tokio::time::timeout(FLUSH_WAIT, link).await;
            code.unwrap_or(0)
        }
        End::Shell(code) => {
            // its last output read to the end (at most LAST_OUTPUT while a job of its own holds the terminal), shown,
            // and given to FERB with the end
            let _ = tokio::time::timeout(LAST_OUTPUT, until_set(&mut read_done)).await;
            drop(reader);
            drop(writer);
            let _ = tokio::time::timeout(FLUSH_WAIT, flushed).await;
            let _ = ups.send(Up::Exited(code));
            let _ = tokio::time::timeout(FLUSH_WAIT, link).await;
            code.unwrap_or(0)
        }
    };
    if let Some(r) = raw.as_mut() {
        r.restore();
    }
    code
}

/// Hangs the shell up as a terminal app closing its tab would, and more surely: SIGHUP to its group and to its
/// terminal's foreground group, the master closed (whatever ignored the SIGHUP finds its terminal gone), SIGKILL to the
/// shell after [`KILL_AFTER`]. Its exit status.
async fn hang_up(
    tab: &Tab,
    child: &mut tokio::process::Child,
    reader: AbortOnDrop,
    writer: AbortOnDrop,
) -> Option<i32> {
    let reaped = child.try_wait().ok().flatten();
    if reaped.is_none() {
        session::hang_up_groups(tab.ptys.as_ref(), tab.pid);
    }
    drop(reader);
    drop(writer);
    lock(&tab.master).take();
    if let Some(st) = reaped {
        return st.code();
    }
    match tokio::time::timeout(KILL_AFTER, child.wait()).await {
        Ok(st) => st.ok().and_then(|s| s.code()),
        Err(_) => {
            let _ = child.start_kill();
            child.wait().await.ok().and_then(|s| s.code())
        }
    }
}

/// The tab's keys: a thread of its own reads fd 0, blocking (never O_NONBLOCK on the tab's shared descriptor, trap
/// 3). The channel closes when the tab's terminal is gone.
fn read_keys() -> mpsc::UnboundedReceiver<Vec<u8>> {
    let (tx, rx) = mpsc::unbounded_channel();
    let _ = std::thread::Builder::new()
        .name("ferb-pty-wrap-stdin".into())
        .spawn(move || {
            let mut buf = [0u8; 4096];
            loop {
                // SAFETY: read into our own buffer of its stated length, from fd 0.
                let n =
                    unsafe { libc::read(libc::STDIN_FILENO, buf.as_mut_ptr().cast(), buf.len()) };
                if n > 0 {
                    if tx.send(buf[..n as usize].to_vec()).is_err() {
                        return;
                    }
                    continue;
                }
                if n < 0 {
                    match std::io::Error::last_os_error().kind() {
                        std::io::ErrorKind::Interrupted => continue,
                        // another program made the shared descriptor non-blocking: wait, never change it back
                        std::io::ErrorKind::WouldBlock => {
                            std::thread::sleep(Duration::from_millis(5));
                            continue;
                        }
                        _ => {}
                    }
                }
                return;
            }
        });
    rx
}

/// Writes all of `bytes` to `fd`, blocking.
fn write_fd(fd: RawFd, bytes: &[u8]) -> std::io::Result<()> {
    let mut at = 0;
    while at < bytes.len() {
        // SAFETY: write from our own buffer of its stated length.
        let n = unsafe { libc::write(fd, bytes[at..].as_ptr().cast(), bytes.len() - at) };
        if n >= 0 {
            at += n as usize;
            continue;
        }
        let e = std::io::Error::last_os_error();
        match e.kind() {
            std::io::ErrorKind::Interrupted => {}
            std::io::ErrorKind::WouldBlock => std::thread::sleep(Duration::from_millis(5)),
            _ => return Err(e),
        }
    }
    Ok(())
}

/// What the tab shows: a thread of its own writes fd 1, blocking (trap 3); the PTY waits while the tab doesn't read,
/// as with any terminal app. The receiver hears when everything sent before the sender went was written.
fn write_out() -> (mpsc::Sender<Vec<u8>>, oneshot::Receiver<()>) {
    let (tx, mut rx) = mpsc::channel::<Vec<u8>>(4);
    let (done_tx, done) = oneshot::channel();
    let _ = std::thread::Builder::new()
        .name("ferb-pty-wrap-stdout".into())
        .spawn(move || {
            let mut gone = false;
            while let Some(bytes) = rx.blocking_recv() {
                // the tab's terminal gone: what follows is let go
                if !gone && write_fd(libc::STDOUT_FILENO, &bytes).is_err() {
                    gone = true;
                }
            }
            let _ = done_tx.send(());
        });
    (tx, done)
}

/// Reads the PTY into the replay and the tab, until its other side is gone.
async fn read_pty(tab: Arc<Tab>, out: mpsc::Sender<Vec<u8>>, done: watch::Sender<bool>) {
    if let Some(io) = tab.master() {
        let mut buf = vec![0u8; READ_CHUNK];
        loop {
            let Ok(mut guard) = io.readable().await else {
                break;
            };
            let got = guard.try_io(|fd| {
                // SAFETY: read into our own buffer of its stated length, from the live master.
                let n = unsafe {
                    libc::read(fd.get_ref().as_raw_fd(), buf.as_mut_ptr().cast(), buf.len())
                };
                if n < 0 {
                    Err(std::io::Error::last_os_error())
                } else {
                    Ok(n as usize)
                }
            });
            match got {
                Ok(Ok(0)) => break,
                Ok(Ok(n)) => {
                    let bytes = buf[..n].to_vec();
                    tab.output(&bytes);
                    let _ = out.send(bytes).await;
                }
                Ok(Err(e)) if e.kind() == std::io::ErrorKind::Interrupted => {}
                // EIO: every holder of the terminal's other side is gone
                Ok(Err(_)) => break,
                Err(_would_block) => {}
            }
        }
    }
    done.send_replace(true);
}

/// Writes what is queued for the PTY, in order.
async fn write_pty(tab: Arc<Tab>, mut rx: mpsc::UnboundedReceiver<Vec<u8>>) {
    let Some(io) = tab.master() else { return };
    // (the task is aborted when the shell is hung up: nothing else stops a write)
    let (_open, mut never) = watch::channel(false);
    while let Some(bytes) = rx.recv().await {
        if !session::write_all(&io, &bytes, &mut never).await {
            return;
        }
    }
}

/// `ferb pty-wrap <command>`: the command typed into the shell once it starts, then Enter.
async fn type_command(tab: Arc<Tab>, cmd: String) {
    tokio::time::sleep(super::COMMAND_AFTER).await;
    let _ = tab.writes.send(cmd.into_bytes());
    tokio::time::sleep(super::ENTER_AFTER_COMMAND).await;
    let _ = tab.writes.send(b"\r".to_vec());
}

/// How a connection to FERB ended.
enum Served {
    /// FERB went (stopped, restarted): join its next start.
    Away,
    /// The session ended here: no more joins.
    Done,
}

/// The tab's link to FERB's service for the session's life: the first connection, then, whenever FERB goes away, the
/// tab's own size for the PTY and a join of FERB's next start (tries [`AGAIN_FIRST`] apart, doubling to
/// [`AGAIN_MOST`]).
async fn link(
    tab: Arc<Tab>,
    socket: PathBuf,
    first: Conn,
    mut ups: mpsc::UnboundedReceiver<Up>,
    closes: mpsc::UnboundedSender<()>,
) {
    let mut conn = Some(first);
    let mut wait = AGAIN_FIRST;
    loop {
        let c = match conn.take() {
            Some(c) => c,
            None => match tokio::time::timeout(ANSWER_WAIT, join_again(&tab, &socket)).await {
                Ok(Ok(c)) => {
                    wait = AGAIN_FIRST;
                    c
                }
                // a phone closed it while the tab was away: the tab ends as on a close
                Ok(Err(NotJoined::Closed)) => {
                    let _ = closes.send(());
                    if !pause(&tab, &mut ups, AGAIN_MOST).await {
                        return;
                    }
                    continue;
                }
                _ => {
                    if !pause(&tab, &mut ups, wait).await {
                        return;
                    }
                    wait = (wait * 2).min(AGAIN_MOST);
                    continue;
                }
            },
        };
        match serve(&tab, c, &mut ups, &closes).await {
            Served::Away => tab.fit_mac(),
            Served::Done => return,
        }
    }
}

/// Joins FERB's next start: the same id, with the shell, the fit, the modes and the replay.
async fn join_again(tab: &Tab, socket: &Path) -> Result<Conn, NotJoined> {
    let stream = UnixStream::connect(socket)
        .await
        .map_err(|e| NotJoined::Not(e.to_string()))?;
    let (hello, end) = tab.hello_again();
    Conn::join(stream, hello, end).await
}

/// Waits `wait` before the next try, the PTY following the tab's size meanwhile; false when the shell ended.
async fn pause(tab: &Tab, ups: &mut mpsc::UnboundedReceiver<Up>, wait: Duration) -> bool {
    let until = tokio::time::Instant::now() + wait;
    loop {
        tokio::select! {
            _ = tokio::time::sleep_until(until) => return true,
            up = ups.recv() => match up {
                Some(Up::Size) => tab.fit_mac(),
                Some(Up::Typed) => {}
                Some(Up::Exited(_)) | None => return false,
            }
        }
    }
}

/// One connection's life: the PTY's output to FERB as it comes, FERB's lines to the tab.
async fn serve(
    tab: &Tab,
    mut c: Conn,
    ups: &mut mpsc::UnboundedReceiver<Up>,
    closes: &mpsc::UnboundedSender<()>,
) -> Served {
    let mut pulse = tab.pulse.subscribe();
    loop {
        if !send_output(tab, &mut c).await {
            return Served::Away;
        }
        tokio::select! {
            changed = pulse.changed() => {
                if changed.is_err() {
                    return Served::Done;
                }
            }
            f = c.frames.recv() => match f {
                Some(ToTab::Input { data }) => {
                    let _ = tab.writes.send(data);
                }
                Some(ToTab::Resize { cols, rows }) => tab.set_pty(cols, rows),
                Some(ToTab::Policy { policy }) => lock(&tab.fit).policy = Some(policy),
                Some(ToTab::Close) => {
                    let _ = closes.send(());
                }
                Some(_) => {}
                // FERB went
                None => return Served::Away,
            },
            up = ups.recv() => match up {
                Some(Up::Size) => {
                    let (cols, rows) = lock(&tab.fit).mac;
                    if !c.send(&FromTab::Size { cols, rows }).await {
                        return Served::Away;
                    }
                }
                Some(Up::Typed) => {
                    if !c.send(&FromTab::Typed).await {
                        return Served::Away;
                    }
                }
                Some(Up::Exited(code)) => {
                    if send_output(tab, &mut c).await {
                        let _ = c.send(&FromTab::Exited { code }).await;
                    }
                    return Served::Done;
                }
                None => return Served::Done,
            },
        }
    }
}

/// Everything the PTY printed since the last send, in order (frames of at most [`TAB_FRAME`]); when FERB fell further
/// behind than the replay, the whole replay again (`reset`). False when FERB went.
async fn send_output(tab: &Tab, c: &mut Conn) -> bool {
    loop {
        let read = lock(&tab.kept).ring.read(c.offset, TAB_FRAME);
        match read {
            Read::Bytes(data, next) => {
                if !c.send(&FromTab::Output { data, reset: false }).await {
                    return false;
                }
                c.offset = next;
            }
            Read::CaughtUp => return true,
            Read::Behind(_) => {
                let (data, end) = {
                    let k = lock(&tab.kept);
                    (k.ring.all(), k.ring.end())
                };
                if !c.send(&FromTab::Output { data, reset: true }).await {
                    return false;
                }
                c.offset = end;
            }
        }
    }
}
