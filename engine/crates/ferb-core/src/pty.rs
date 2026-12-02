//! Terminal sessions (kb HAND-730, PHN-857): the portable seam ferbd's terminal area and `ferb pty-wrap` run real PTYs
//! through. The Mac's own side (the PTY pair, `setsid` and `TIOCSCTTY`, `TIOCSWINSZ`, `proc_pidinfo`'s terminal and
//! working folder, the process table) is `ferb_platform_macos::pty`; the area's logic never calls the system itself.
//!
//! Nothing here reads or keeps what a session shows: a session's bytes stay in memory (the tab's wrapper, ferbd) and
//! the phone link (PHN-857, AGENTS.md rule 7).

use std::ffi::OsString;
use std::os::fd::{BorrowedFd, OwnedFd};
use std::path::PathBuf;

/// What to start in a new PTY: one program in its own session, the PTY its controlling terminal.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Start {
    /// The login shell (`$SHELL`), or a test's program.
    pub program: PathBuf,
    /// Its arguments (`-il`: an interactive login shell).
    pub args: Vec<OsString>,
    pub cwd: PathBuf,
    /// The whole environment: nothing of the starting process's own reaches the program.
    pub env: Vec<(OsString, OsString)>,
    pub cols: u16,
    pub rows: u16,
    /// The open-files soft limit the program starts with: the one the service itself started with, which it raised
    /// for its own use (`raise_file_limit`); None keeps the starting process's.
    pub nofile: Option<u64>,
}

/// A PTY pair, opened and sized, nothing started on it yet.
#[derive(Debug)]
pub struct Pair {
    /// The master: close-on-exec (no program started later inherits it) and non-blocking.
    pub master: OwnedFd,
    /// The slave, close-on-exec: the started program's standard input, output and error.
    pub slave: OwnedFd,
    /// The slave's terminal device (`/dev/ttys012`).
    pub tty: String,
}

/// A program started in a PTY.
#[derive(Debug)]
pub struct Started {
    /// The PTY's master side: close-on-exec and non-blocking.
    pub master: OwnedFd,
    /// The program, the leader of its own session and process group (its pid is the group's id), reaped by the
    /// runtime's child handling.
    pub child: tokio::process::Child,
    /// The PTY's terminal device (`/dev/ttys012`).
    pub tty: String,
}

/// One row of the process table, as `ps -eo pid=,ppid=,pgid=,tpgid=,tty=,stat=,comm=,args=` lists it (the owner's
/// experiment's `PsRow`).
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct ProcRow {
    pub pid: u32,
    pub ppid: u32,
    pub pgid: u32,
    /// The terminal's foreground process group (-1 or 0: none).
    pub tpgid: i32,
    /// `ttys002`, or `??` without a terminal.
    pub tty: String,
    /// `ps`'s state letters: `s` a session leader, `+` in its terminal's foreground group.
    pub stat: String,
    pub comm: String,
    pub args: String,
}

/// The Mac's PTYs and processes, as the terminal area and `ferb pty-wrap` use them.
pub trait Ptys: Send + Sync {
    /// Opens a PTY pair and sizes it (at least 20 x 10, the experiment's floors).
    fn open(&self, cols: u16, rows: u16) -> std::io::Result<Pair>;
    /// Starts `what` on `pair`: a new session (`setsid`), the PTY its controlling terminal (`TIOCSCTTY`), the slave as
    /// its standard input, output and error; the caller's copy of the slave is closed. Called inside a tokio runtime
    /// (the child is reaped by it).
    fn spawn(&self, pair: Pair, what: &Start) -> std::io::Result<Started>;
    /// [`Ptys::open`] then [`Ptys::spawn`].
    fn start(&self, what: &Start) -> std::io::Result<Started> {
        let pair = self.open(what.cols, what.rows)?;
        self.spawn(pair, what)
    }
    /// The PTY's window size (`TIOCSWINSZ`): its program gets SIGWINCH.
    fn resize(&self, master: BorrowedFd<'_>, cols: u16, rows: u16);
    /// The foreground process group of the terminal `pid` has as its controlling terminal (`proc_pidinfo`), without
    /// holding the PTY: a session's shell's, whoever holds its master. None without one (or when `pid` is gone).
    fn foreground_group(&self, pid: u32) -> Option<u32>;
    /// Every process with its terminal (`ps`); empty when it can't be read.
    fn processes(&self) -> Vec<ProcRow>;
    /// A process's working folder (`proc_pidinfo`), without starting a program.
    fn cwd(&self, pid: u32) -> Option<String>;
}
