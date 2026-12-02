//! One terminal session as FERB's service keeps it (HAND-730): its replay, its facts, and whoever holds its PTY.
//!
//! Who holds the PTY ([`Holder`]):
//! - **a Mac tab's own `ferb pty-wrap`** (the owner, 2026-12-03: "The tab holds it"): the shell is the tab's (a child of
//!   the tab's app, so macOS asks and grants for it as for the tab); its wrapper streams the output here over the wrap
//!   socket and takes the phones' keys, sizes and close from here ([`super::wrap`]). FERB restarting leaves it running:
//!   the wrapper joins FERB's next start under the same id, with its own replay.
//! - **FERB's service**: a phone's session (`pty.create`), its master read and written here; it ends when FERB stops.
//!
//! Output goes into a ring of the last [`REPLAY_MAX`] bytes (the experiment's 384 KB, memory only, never stored or
//! sent anywhere but the phone link: PHN-857). Every phone's `pty.attach` follows the ring by offset, so what waits for
//! a slow phone is sent together (coalesced, up to a frame) and nothing is copied per reader. A phone that falls
//! further behind than the ring gets the replay again (`reset`).
//!
//! Locks: the session's state is a std mutex held only to copy or change it, never across an await, a closure or
//! another part (ENG-24). The reader pushes a chunk into the ring and bumps the pulse after letting it go.

use std::collections::VecDeque;
use std::os::fd::{AsFd, AsRawFd, OwnedFd};
use std::sync::atomic::{AtomicU32, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use ferb_core::pty::Ptys;
use tokio::io::unix::AsyncFd;
use tokio::io::Interest;
use tokio::sync::{mpsc, watch};

use super::modes;
use super::sizes::{self, Policy, Sizes};
use super::wrap::ToTab;

/// The replay kept per session (the experiment's `MAX_REPLAY_BYTES`), by FERB's service and by a Mac tab's wrapper.
pub const REPLAY_MAX: usize = 384 * 1024;
/// One read of the PTY (the experiment's buffer).
pub const READ_CHUNK: usize = 16 * 1024;
/// After a close's hang-up, the shell gets this long to end before it is killed.
pub const KILL_AFTER: Duration = Duration::from_secs(1);
/// How long a shell that ended by itself waits for its last output to be read, when a job of its own still holds the
/// terminal (else the reader ends at once with the terminal's other side).
pub const LAST_OUTPUT: Duration = Duration::from_millis(300);

/// Who started a session.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Side {
    /// A Mac tab, through the hook (`ferb pty-wrap`).
    Mac,
    /// A paired phone (`pty.create`).
    Phone,
}

impl Side {
    pub fn as_str(self) -> &'static str {
        match self {
            Side::Mac => "mac",
            Side::Phone => "phone",
        }
    }
}

/// What ended a session.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum By {
    /// Its Mac tab closed.
    Mac,
    /// A phone closed it (`pty.close`).
    Phone,
    /// Its shell ended.
    Shell,
    /// FERB's service stopped (a phone's session: FERB holds its PTY).
    Ferb,
}

impl By {
    pub fn as_str(self) -> &'static str {
        match self {
            By::Mac => "mac",
            By::Phone => "phone",
            By::Shell => "shell",
            By::Ferb => "ferb",
        }
    }
}

/// The last [`REPLAY_MAX`] bytes of output, addressed by their offset in everything the session wrote.
#[derive(Debug, Default)]
pub struct Ring {
    buf: VecDeque<u8>,
    total: u64,
}

/// What a reader gets from the ring at its offset.
#[derive(Debug, PartialEq, Eq)]
pub enum Read {
    /// The bytes from the offset (at most what was asked), and the offset after them.
    Bytes(Vec<u8>, u64),
    /// Nothing more yet.
    CaughtUp,
    /// The offset fell out of the ring: what is kept starts here.
    Behind(u64),
}

impl Ring {
    pub fn push(&mut self, bytes: &[u8]) {
        self.buf.extend(bytes);
        self.total += bytes.len() as u64;
        let over = self.buf.len().saturating_sub(REPLAY_MAX);
        if over > 0 {
            self.buf.drain(..over);
        }
    }

    /// Starts again from `bytes` (a Mac tab's whole replay, when FERB fell behind its tab): past every offset given
    /// out before, so every reader is behind it (a phone gets `reset` and this replay).
    pub fn reseed(&mut self, bytes: &[u8]) {
        let keep = &bytes[bytes.len().saturating_sub(REPLAY_MAX)..];
        self.total += 1 + keep.len() as u64;
        self.buf.clear();
        self.buf.extend(keep);
    }

    /// The offset of the oldest byte kept.
    pub fn start(&self) -> u64 {
        self.total - self.buf.len() as u64
    }

    /// The offset after the newest byte.
    pub fn end(&self) -> u64 {
        self.total
    }

    /// Everything kept.
    pub fn all(&self) -> Vec<u8> {
        self.buf.iter().copied().collect()
    }

    pub fn read(&self, from: u64, max: usize) -> Read {
        if from < self.start() {
            return Read::Behind(self.start());
        }
        if from >= self.total {
            return Read::CaughtUp;
        }
        let at = (from - self.start()) as usize;
        let n = max.min(self.buf.len() - at);
        let (a, b) = self.buf.as_slices();
        let mut out = Vec::with_capacity(n);
        if at < a.len() {
            let take = n.min(a.len() - at);
            out.extend_from_slice(&a[at..at + take]);
            if take < n {
                out.extend_from_slice(&b[..n - take]);
            }
        } else {
            out.extend_from_slice(&b[at - a.len()..at - a.len() + n]);
        }
        Read::Bytes(out, from + n as u64)
    }
}

/// A session's facts and its output, behind one lock.
#[derive(Debug)]
pub struct State {
    pub cwd: String,
    /// The foreground program, as the phone names it.
    pub command: String,
    pub sizes: Sizes,
    /// The Mac app a Mac tab lives in.
    pub app: Option<String>,
    /// A Mac tab's own terminal (the unwrapped scan leaves it out).
    pub outer_tty: Option<String>,
    /// Phones attached now.
    pub phones: usize,
    pub active_ms: i64,
    pub ring: Ring,
    pub modes: modes::Scanner,
    /// Bumped whenever a fact a phone shows changes.
    pub meta: u64,
    pub ended: Option<(By, Option<i32>)>,
}

/// One queued write to the PTY.
#[derive(Debug)]
pub enum Write {
    Bytes(Vec<u8>),
    /// A pause between two writes (a command typed after the shell starts; Enter after a paste, trap 7).
    Pause(Duration),
}

/// Who holds a session's PTY.
pub enum Holder {
    /// FERB's service (a phone's session): the master, until the session ends.
    Ferb(Mutex<Option<Arc<AsyncFd<OwnedFd>>>>),
    /// The Mac tab's own `ferb pty-wrap`: what FERB tells it, over its connection.
    Tab(mpsc::UnboundedSender<ToTab>),
}

/// A live (or just ended) session.
pub struct Session {
    pub id: String,
    pub started_by: Side,
    /// The phone that started it.
    pub device: Option<String>,
    /// Its PTY's terminal device.
    pub tty: String,
    /// Its shell: the leader of its own session and process group (0 until a Mac tab says it started).
    pid: AtomicU32,
    pub created_ms: i64,
    pub(super) state: Mutex<State>,
    /// Bumped on output, on a fact's change and at the end: every reader waits on it.
    pulse: watch::Sender<u64>,
    writes: mpsc::UnboundedSender<Write>,
    holder: Holder,
    /// True once the session ended: its tasks stop.
    closing: watch::Sender<bool>,
    /// True once the reader stopped (the terminal's other side closed): a shell that ended by itself has had all it
    /// wrote read. (FERB's own PTYs.)
    read_done: watch::Sender<bool>,
    /// A close's hang-up, for the task that holds the shell (FERB's own PTYs).
    hangup: mpsc::UnboundedSender<()>,
    ptys: Arc<dyn Ptys>,
    /// The area's list: a fact of this session moved it.
    list: Arc<watch::Sender<u64>>,
}

impl std::fmt::Debug for Session {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("Session")
            .field("id", &self.id)
            .field("started_by", &self.started_by)
            .field("tty", &self.tty)
            .field("pid", &self.pid())
            .finish_non_exhaustive()
    }
}

pub(super) fn lock<T>(m: &Mutex<T>) -> std::sync::MutexGuard<'_, T> {
    m.lock().unwrap_or_else(|p| p.into_inner())
}

/// Waits until the flag is set (or its sender is gone), holding nothing of the channel across another wait.
pub async fn until_set(rx: &mut watch::Receiver<bool>) {
    let _ = rx.wait_for(|v| *v).await;
}

pub fn now_ms() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_millis() as i64)
        .unwrap_or(0)
}

/// What a new session needs besides its PTY.
pub struct New {
    pub id: String,
    pub started_by: Side,
    pub device: Option<String>,
    pub cwd: String,
    pub cols: u16,
    pub rows: u16,
    pub app: Option<String>,
    pub outer_tty: Option<String>,
}

/// What a Mac tab's wrapper brings when it joins (its `hello`).
pub struct Joined {
    /// The tab's PTY (the session's terminal).
    pub tty: String,
    /// Its shell, 0 until it started.
    pub pid: u32,
    pub created_ms: i64,
    /// What the tab showed, when it joins FERB's next start.
    pub replay: Vec<u8>,
    pub modes: modes::Modes,
    pub policy: Option<Policy>,
}

/// The tasks a session FERB holds runs, handed to the area to start.
pub struct Tasks {
    pub child: tokio::process::Child,
    pub writes: mpsc::UnboundedReceiver<Write>,
    pub hangup: mpsc::UnboundedReceiver<()>,
}

struct Parts {
    id: String,
    started_by: Side,
    device: Option<String>,
    tty: String,
    pid: u32,
    created_ms: i64,
    state: State,
    holder: Holder,
}

impl Session {
    fn build(
        p: Parts,
        ptys: Arc<dyn Ptys>,
        list: Arc<watch::Sender<u64>>,
    ) -> (
        Arc<Session>,
        mpsc::UnboundedReceiver<Write>,
        mpsc::UnboundedReceiver<()>,
    ) {
        let (writes, writes_rx) = mpsc::unbounded_channel();
        let (hangup, hangup_rx) = mpsc::unbounded_channel();
        let s = Arc::new(Session {
            id: p.id,
            started_by: p.started_by,
            device: p.device,
            tty: p.tty,
            pid: AtomicU32::new(p.pid),
            created_ms: p.created_ms,
            state: Mutex::new(p.state),
            pulse: watch::channel(0).0,
            writes,
            holder: p.holder,
            closing: watch::channel(false).0,
            read_done: watch::channel(false).0,
            hangup,
            ptys,
            list,
        });
        (s, writes_rx, hangup_rx)
    }

    fn state(new: &New, sizes: Sizes, ring: Ring, modes: modes::Scanner, now: i64) -> State {
        State {
            cwd: new.cwd.clone(),
            command: "zsh".to_string(),
            sizes,
            app: new.app.clone(),
            outer_tty: new.outer_tty.clone().filter(|t| !t.is_empty()),
            phones: 0,
            active_ms: now,
            ring,
            modes,
            meta: 0,
            ended: None,
        }
    }

    /// A session over a PTY FERB started (a phone's), and what its tasks take.
    pub fn local(
        new: New,
        started: ferb_core::pty::Started,
        ptys: Arc<dyn Ptys>,
        list: Arc<watch::Sender<u64>>,
    ) -> std::io::Result<(Arc<Session>, Tasks)> {
        let pid = started.child.id().unwrap_or(0);
        // SAFETY: the AsyncFd owns the master (an OwnedFd): it stays open for as long as it is registered, and closes
        // only when the AsyncFd, which deregisters it first, is dropped.
        let io = unsafe {
            AsyncFd::register_with_interest(started.master, Interest::READABLE | Interest::WRITABLE)
        }?;
        let now = now_ms();
        let state = Session::state(
            &new,
            Sizes::new(new.cols, new.rows),
            Ring::default(),
            modes::Scanner::default(),
            now,
        );
        let (s, writes, hangup) = Session::build(
            Parts {
                id: new.id,
                started_by: new.started_by,
                device: new.device,
                tty: started.tty,
                pid,
                created_ms: now,
                state,
                holder: Holder::Ferb(Mutex::new(Some(Arc::new(io)))),
            },
            ptys,
            list,
        );
        Ok((
            s,
            Tasks {
                child: started.child,
                writes,
                hangup,
            },
        ))
    }

    /// A Mac tab's session, held by its wrapper: what FERB queues for the tab goes to `to_tab` (the writer
    /// [`Session::run_tab`] starts turns the queue into the tab's `input` lines).
    pub fn tab(
        new: New,
        joined: Joined,
        to_tab: mpsc::UnboundedSender<ToTab>,
        ptys: Arc<dyn Ptys>,
        list: Arc<watch::Sender<u64>>,
    ) -> (Arc<Session>, mpsc::UnboundedReceiver<Write>) {
        let (cols, rows) = sizes::clamp(new.cols, new.rows);
        let mut sz = Sizes::new(cols, rows);
        sz.mac = Some((cols, rows));
        if let Some(p) = joined.policy {
            sz.policy = p;
        }
        let mut ring = Ring::default();
        ring.push(&joined.replay);
        let state = Session::state(&new, sz, ring, modes::Scanner::with(joined.modes), now_ms());
        let (s, writes, _hangup) = Session::build(
            Parts {
                id: new.id,
                started_by: Side::Mac,
                device: None,
                tty: joined.tty,
                pid: joined.pid,
                created_ms: joined.created_ms,
                state,
                holder: Holder::Tab(to_tab),
            },
            ptys,
            list,
        );
        (s, writes)
    }

    /// Its shell (0 until a Mac tab says it started).
    pub fn pid(&self) -> u32 {
        self.pid.load(Ordering::SeqCst)
    }

    /// A Mac tab's shell started.
    pub(super) fn set_pid(&self, pid: u32) {
        self.pid.store(pid, Ordering::SeqCst);
    }

    /// A Mac tab's wrapper holds the PTY (and is connected: a tab's session ends with its connection).
    pub fn mac_attached(&self) -> bool {
        matches!(self.holder, Holder::Tab(_))
    }

    /// Waits for output, a fact's change or the end.
    pub fn pulse(&self) -> watch::Receiver<u64> {
        self.pulse.subscribe()
    }

    /// True once the session ended.
    pub fn closing(&self) -> watch::Receiver<bool> {
        self.closing.subscribe()
    }

    fn bump(&self) {
        self.pulse.send_modify(|n| *n = n.wrapping_add(1));
    }

    /// A fact a phone shows changed (the list moves with it).
    pub fn touched(&self) {
        lock(&self.state).meta += 1;
        self.bump();
        self.list.send_modify(|n| *n = n.wrapping_add(1));
    }

    pub fn meta(&self) -> u64 {
        lock(&self.state).meta
    }

    pub fn ended(&self) -> Option<(By, Option<i32>)> {
        lock(&self.state).ended
    }

    /// Marks the end (the first one counts): true when this call ended it.
    pub(super) fn mark_ended(&self, by: By, code: Option<i32>) -> bool {
        let first = {
            let mut st = lock(&self.state);
            if st.ended.is_some() {
                false
            } else {
                st.ended = Some((by, code));
                true
            }
        };
        if first {
            self.closing.send_replace(true);
            self.bump();
        }
        first
    }

    /// Hangs the shell up: FERB's own PTY by the task that holds its shell (SIGHUP, then SIGKILL after
    /// [`KILL_AFTER`]); a Mac tab's by its wrapper (`close`: it hangs its shell up the same way and ends).
    pub(super) fn hang_up(&self) {
        match &self.holder {
            Holder::Ferb(_) => {
                let _ = self.hangup.send(());
            }
            Holder::Tab(to_tab) => {
                let _ = to_tab.send(ToTab::Close);
            }
        }
    }

    /// The master FERB holds, while the session is live.
    fn io(&self) -> Option<Arc<AsyncFd<OwnedFd>>> {
        match &self.holder {
            Holder::Ferb(io) => lock(io).clone(),
            Holder::Tab(_) => None,
        }
    }

    /// Lets the session's own hold on FERB's master go (it closes when its tasks have let theirs go too).
    fn close_io(&self) {
        if let Holder::Ferb(io) = &self.holder {
            lock(io).take();
        }
    }

    /// Bytes from `offset` (at most `max`), with the ring's state.
    pub fn read(&self, offset: u64, max: usize) -> Read {
        lock(&self.state).ring.read(offset, max)
    }

    /// The ring's span now (its oldest offset, its end).
    pub fn span(&self) -> (u64, u64) {
        let st = lock(&self.state);
        (st.ring.start(), st.ring.end())
    }

    /// Output from the PTY (read here, or streamed by a Mac tab's wrapper).
    pub(super) fn output(&self, bytes: &[u8]) {
        let moved = {
            let mut st = lock(&self.state);
            st.ring.push(bytes);
            st.active_ms = now_ms();
            st.modes.feed(bytes)
        };
        if moved {
            self.touched();
        } else {
            self.bump();
        }
    }

    /// A Mac tab's whole replay again (FERB fell further behind its tab than the replay): phones start over from it.
    pub(super) fn reseed(&self, bytes: &[u8]) {
        let moved = {
            let mut st = lock(&self.state);
            st.ring.reseed(bytes);
            st.active_ms = now_ms();
            st.modes.feed(bytes)
        };
        if moved {
            self.touched();
        } else {
            self.bump();
        }
    }

    /// Queues bytes for the PTY, in order with everything queued before.
    pub fn write(&self, w: Write) {
        let _ = self.writes.send(w);
    }

    /// A resize from one side (`force`: whatever the policy); the PTY's size is set when it changes.
    pub fn resize(&self, cols: u16, rows: u16, from_mac: bool, force: bool) {
        let changed = lock(&self.state).sizes.apply(cols, rows, from_mac, force);
        if let Some((c, r)) = changed {
            self.set_size(c, r);
        }
    }

    /// Typing from one side: in Auto Fit the PTY takes that side's size.
    pub fn typed(&self, from_mac: bool) {
        let changed = lock(&self.state).sizes.typed(from_mac);
        if let Some((c, r)) = changed {
            self.set_size(c, r);
        }
    }

    /// The fit, and the size it forces now. A Mac tab keeps it for its next join.
    pub fn set_policy(&self, policy: Policy) {
        if let Holder::Tab(to_tab) = &self.holder {
            let _ = to_tab.send(ToTab::Policy {
                policy: policy.as_str().to_string(),
            });
        }
        let target = lock(&self.state).sizes.set_policy(policy);
        match target {
            Some((c, r, from_mac)) => {
                let changed = lock(&self.state).sizes.apply(c, r, from_mac, true);
                match changed {
                    Some((c, r)) => self.set_size(c, r),
                    None => self.touched(),
                }
            }
            None => self.touched(),
        }
    }

    fn set_size(&self, cols: u16, rows: u16) {
        match &self.holder {
            Holder::Ferb(_) => {
                if let Some(io) = self.io() {
                    self.ptys.resize(io.get_ref().as_fd(), cols, rows);
                }
            }
            Holder::Tab(to_tab) => {
                let _ = to_tab.send(ToTab::Resize { cols, rows });
            }
        }
        self.touched();
    }

    /// The terminal's foreground process group now, read by its shell's pid (whoever holds the master).
    pub fn foreground_group(&self) -> Option<u32> {
        let pid = self.pid();
        if pid == 0 {
            return None;
        }
        self.ptys.foreground_group(pid)
    }

    /// The tasks of a session FERB holds: the reader, the writer and the one that holds the shell. `ended` is told
    /// the shell's end (the area ends the session with it).
    pub fn run_local(
        self: &Arc<Self>,
        tasks: Tasks,
        ended: impl FnOnce(Option<i32>) + Send + 'static,
    ) {
        let Some(io) = self.io() else { return };
        tokio::spawn(read(self.clone(), io.clone()));
        tokio::spawn(write(self.clone(), io, tasks.writes));
        tokio::spawn(hold(self.clone(), tasks.child, tasks.hangup, ended));
    }

    /// A Mac tab's session's writer: what is queued for its PTY goes to its wrapper as `input`, in order, the pauses
    /// kept.
    pub fn run_tab(self: &Arc<Self>, writes: mpsc::UnboundedReceiver<Write>) {
        tokio::spawn(write_tab(self.clone(), writes));
    }
}

/// Reads the PTY into the ring until it ends or the session does.
async fn read(s: Arc<Session>, io: Arc<AsyncFd<OwnedFd>>) {
    read_until_done(&s, &io).await;
    s.read_done.send_replace(true);
}

async fn read_until_done(s: &Arc<Session>, io: &Arc<AsyncFd<OwnedFd>>) {
    let mut closing = s.closing.subscribe();
    let mut buf = vec![0u8; READ_CHUNK];
    loop {
        tokio::select! {
            _ = until_set(&mut closing) => return,
            ready = io.readable() => {
                let Ok(mut guard) = ready else { return };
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
                    Ok(Ok(0)) => return,
                    Ok(Ok(n)) => s.output(&buf[..n]),
                    Ok(Err(e)) if e.kind() == std::io::ErrorKind::Interrupted => {}
                    // EIO: every holder of the terminal's other side is gone
                    Ok(Err(_)) => return,
                    Err(_would_block) => {}
                }
            }
        }
    }
}

/// Writes all of `bytes` to the master, unless `closing` comes first; false when it can't.
pub async fn write_all(
    io: &AsyncFd<OwnedFd>,
    bytes: &[u8],
    closing: &mut watch::Receiver<bool>,
) -> bool {
    let mut at = 0;
    while at < bytes.len() {
        let ready = tokio::select! {
            r = io.writable() => r,
            _ = until_set(closing) => return false,
        };
        let Ok(mut guard) = ready else { return false };
        let rest = &bytes[at..];
        let done = guard.try_io(|fd| {
            // SAFETY: write from our own buffer of its stated length, to the live master.
            let n =
                unsafe { libc::write(fd.get_ref().as_raw_fd(), rest.as_ptr().cast(), rest.len()) };
            if n < 0 {
                Err(std::io::Error::last_os_error())
            } else {
                Ok(n as usize)
            }
        });
        match done {
            Ok(Ok(n)) => at += n,
            Ok(Err(e)) if e.kind() == std::io::ErrorKind::Interrupted => {}
            Ok(Err(_)) => return false,
            Err(_would_block) => {}
        }
    }
    true
}

/// Writes what is queued, in order, until the session ends.
async fn write(s: Arc<Session>, io: Arc<AsyncFd<OwnedFd>>, mut rx: mpsc::UnboundedReceiver<Write>) {
    let mut closing = s.closing.subscribe();
    loop {
        let w = tokio::select! {
            w = rx.recv() => w,
            _ = until_set(&mut closing) => None,
        };
        match w {
            None => return,
            Some(Write::Pause(d)) => {
                tokio::select! {
                    _ = tokio::time::sleep(d) => {}
                    _ = until_set(&mut closing) => return,
                }
            }
            Some(Write::Bytes(bytes)) => {
                if !write_all(&io, &bytes, &mut closing).await {
                    return;
                }
            }
        }
    }
}

/// A Mac tab's writer: the queue to its wrapper as `input` lines, the pauses kept, until the session ends.
async fn write_tab(s: Arc<Session>, mut rx: mpsc::UnboundedReceiver<Write>) {
    let Holder::Tab(to_tab) = &s.holder else {
        return;
    };
    let mut closing = s.closing.subscribe();
    loop {
        let w = tokio::select! {
            w = rx.recv() => w,
            _ = until_set(&mut closing) => None,
        };
        match w {
            None => return,
            Some(Write::Pause(d)) => {
                tokio::select! {
                    _ = tokio::time::sleep(d) => {}
                    _ = until_set(&mut closing) => return,
                }
            }
            Some(Write::Bytes(data)) => {
                if to_tab.send(ToTab::Input { data }).is_err() {
                    return;
                }
            }
        }
    }
}

/// Hangs a shell up: SIGHUP to its process group and to its terminal's foreground group (a program it runs as a
/// job). Only while the shell is not reaped, so its pid can't be anyone else's.
pub fn hang_up_groups(ptys: &dyn Ptys, pid: u32) {
    let fg = ptys.foreground_group(pid);
    // SAFETY: kill with plain values; the caller holds the shell unreaped, so its group id is still its own.
    unsafe {
        libc::kill(-(pid as i32), libc::SIGHUP);
        if let Some(g) = fg.filter(|g| *g != pid) {
            libc::kill(-(g as i32), libc::SIGHUP);
        }
    }
}

/// Holds the shell of a PTY FERB holds: reaps it when it ends (and tells `ended`, once what it wrote was read), and
/// on a close hangs it up: SIGHUP to its process group and to the terminal's foreground group, the master closed,
/// SIGKILL to the shell after [`KILL_AFTER`].
async fn hold(
    s: Arc<Session>,
    mut child: tokio::process::Child,
    mut hangup: mpsc::UnboundedReceiver<()>,
    ended: impl FnOnce(Option<i32>) + Send + 'static,
) {
    let status = tokio::select! {
        status = child.wait() => {
            let mut done = s.read_done.subscribe();
            tokio::select! {
                _ = until_set(&mut done) => {}
                _ = tokio::time::sleep(LAST_OUTPUT) => {}
            }
            status
        }
        asked = hangup.recv() => {
            // (None: the session was dropped; the shell is waited for alone)
            if asked.is_some() {
                if child.try_wait().ok().flatten().is_none() {
                    hang_up_groups(s.ptys.as_ref(), s.pid());
                }
                s.close_io();
            }
            tokio::select! {
                status = child.wait() => status,
                _ = tokio::time::sleep(KILL_AFTER), if asked.is_some() => {
                    let _ = child.start_kill();
                    child.wait().await
                }
            }
        }
    };
    let code = status.ok().and_then(|st| st.code());
    ended(code);
    s.close_io();
}

#[cfg(test)]
mod tests {
    use super::*;

    // decision: HAND-730
    #[test]
    fn the_ring_keeps_the_last_384_kib_and_readers_follow_it_by_offset() {
        let mut r = Ring::default();
        assert_eq!(r.read(0, 10), Read::CaughtUp);
        r.push(b"hello ");
        r.push(b"world");
        assert_eq!(r.read(0, 32), Read::Bytes(b"hello world".to_vec(), 11));
        assert_eq!(r.read(6, 3), Read::Bytes(b"wor".to_vec(), 9));
        assert_eq!(r.read(11, 3), Read::CaughtUp);
        // past the cap the oldest go; a reader behind them is told where the ring starts now
        let big = vec![b'x'; REPLAY_MAX];
        r.push(&big);
        assert_eq!(r.start(), 11);
        assert_eq!(r.end(), 11 + REPLAY_MAX as u64);
        assert_eq!(r.read(0, 5), Read::Behind(11));
        r.push(b"tail");
        assert_eq!(r.start(), 15);
        // a read across the deque's two halves comes out whole
        match r.read(r.end() - 6, 32) {
            Read::Bytes(b, next) => {
                assert_eq!(b, b"xxtail");
                assert_eq!(next, r.end());
            }
            other => panic!("{other:?}"),
        }
    }

    // decision: HAND-730
    #[test]
    fn a_tab_s_replay_again_puts_every_reader_behind_it() {
        let mut r = Ring::default();
        r.push(b"before");
        let caught_up = r.end();
        r.reseed(b"the tab's screen");
        assert_eq!(r.all(), b"the tab's screen");
        // a reader that was caught up (or anywhere before) starts over from the new replay
        assert_eq!(r.read(caught_up, 64), Read::Behind(r.start()));
        assert_eq!(r.read(0, 64), Read::Behind(r.start()));
        assert_eq!(
            r.read(r.start(), 64),
            Read::Bytes(b"the tab's screen".to_vec(), r.end())
        );
        // never more than the replay's cap
        r.reseed(&vec![b'y'; REPLAY_MAX + 10]);
        assert_eq!(r.all().len(), REPLAY_MAX);
    }
}
