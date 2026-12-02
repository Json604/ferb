//! The Mac's side of `ferb_core::pty` (kb HAND-730): real PTYs for terminal sessions, the foreground program of one,
//! the process table and a process's working folder; and what `ferb pty-wrap` needs of the terminal it runs in (raw
//! mode restored on drop, its size, its name). Ported from the owner's tested experiment
//! (`~/Desktop/remote-session/daemon/src/pty.rs`, `macos.rs`, `bin/rsh.rs`), with two differences: the PTY pair is
//! opened close-on-exec from the start (`/dev/ptmx` with `O_CLOEXEC`), so no program started on another thread
//! meanwhile inherits either end (openpty and a later `FD_CLOEXEC` leave that window open); and a terminal's foreground
//! group is read by its shell's pid (`proc_pidinfo`'s `e_tpgid`), not by `tcgetpgrp` on the master, so FERB's service
//! reads it for a Mac tab whose `ferb pty-wrap` holds the master.

use std::ffi::CStr;
use std::os::fd::{AsRawFd, BorrowedFd, FromRawFd, OwnedFd, RawFd};
use std::process::{Command, Stdio};

use ferb_core::pty::{Pair, ProcRow, Ptys, Start, Started};

/// The Mac's PTYs (`ferb_core::pty::Ptys`).
#[derive(Clone, Copy, Debug, Default)]
pub struct MacPtys;

fn last_error() -> std::io::Error {
    std::io::Error::last_os_error()
}

/// A duplicate of `fd` that closes on exec.
fn dup_cloexec(fd: RawFd) -> std::io::Result<OwnedFd> {
    // SAFETY: duplicates a descriptor the caller owns; the new one is owned by the result.
    let n = unsafe { libc::fcntl(fd, libc::F_DUPFD_CLOEXEC, 0) };
    if n < 0 {
        return Err(last_error());
    }
    // SAFETY: `n` is a fresh descriptor nobody else owns.
    Ok(unsafe { OwnedFd::from_raw_fd(n) })
}

/// The window size of the PTY whose master or slave is `fd`.
fn set_size(fd: RawFd, cols: u16, rows: u16) {
    let ws = libc::winsize {
        ws_row: rows,
        ws_col: cols,
        ws_xpixel: 0,
        ws_ypixel: 0,
    };
    // SAFETY: TIOCSWINSZ reads one winsize from a live local.
    unsafe {
        libc::ioctl(fd, libc::TIOCSWINSZ as libc::c_ulong, &ws);
    }
}

/// A new PTY pair, both ends close-on-exec: the master, the slave and the slave's name.
fn open_pair() -> std::io::Result<(OwnedFd, OwnedFd, String)> {
    // SAFETY: open with a NUL-terminated literal path; the result is checked.
    let m = unsafe {
        libc::open(
            c"/dev/ptmx".as_ptr(),
            libc::O_RDWR | libc::O_NOCTTY | libc::O_CLOEXEC,
        )
    };
    if m < 0 {
        return Err(last_error());
    }
    // SAFETY: `m` is a fresh descriptor this function owns.
    let master = unsafe { OwnedFd::from_raw_fd(m) };
    let mut name = [0 as libc::c_char; 128];
    // SAFETY: grantpt and unlockpt on our master; TIOCPTYGNAME writes at most 128 bytes, NUL-terminated, into `name`
    // (ptsname's own static buffer is not safe across threads).
    unsafe {
        if libc::grantpt(m) != 0 || libc::unlockpt(m) != 0 {
            return Err(last_error());
        }
        if libc::ioctl(m, libc::TIOCPTYGNAME as libc::c_ulong, name.as_mut_ptr()) != 0 {
            return Err(last_error());
        }
    }
    // SAFETY: the ioctl succeeded and NUL-terminated the name within the buffer.
    let path = unsafe { CStr::from_ptr(name.as_ptr()) };
    let tty = path.to_string_lossy().into_owned();
    // SAFETY: open of the slave by the NUL-terminated name just read; the result is checked.
    let s = unsafe {
        libc::open(
            path.as_ptr(),
            libc::O_RDWR | libc::O_NOCTTY | libc::O_CLOEXEC,
        )
    };
    if s < 0 {
        return Err(last_error());
    }
    // SAFETY: `s` is a fresh descriptor this function owns.
    let slave = unsafe { OwnedFd::from_raw_fd(s) };
    Ok((master, slave, tty))
}

impl Ptys for MacPtys {
    fn open(&self, cols: u16, rows: u16) -> std::io::Result<Pair> {
        let (master, slave, tty) = open_pair()?;
        // the experiment's floors (spawn_zsh_pty: rows at least 10, cols at least 20)
        set_size(slave.as_raw_fd(), cols.max(20), rows.max(10));
        // SAFETY: fcntl on our own master: non-blocking for the reactor (no child ever shares it).
        unsafe {
            let flags = libc::fcntl(master.as_raw_fd(), libc::F_GETFL);
            if flags >= 0 {
                libc::fcntl(master.as_raw_fd(), libc::F_SETFL, flags | libc::O_NONBLOCK);
            }
        }
        Ok(Pair { master, slave, tty })
    }

    fn spawn(&self, pair: Pair, what: &Start) -> std::io::Result<Started> {
        let Pair { master, slave, tty } = pair;
        let mut cmd = tokio::process::Command::new(&what.program);
        cmd.args(&what.args)
            .current_dir(&what.cwd)
            .env_clear()
            .envs(what.env.iter().map(|(k, v)| (k, v)))
            .stdin(Stdio::from(dup_cloexec(slave.as_raw_fd())?))
            .stdout(Stdio::from(dup_cloexec(slave.as_raw_fd())?))
            .stderr(Stdio::from(dup_cloexec(slave.as_raw_fd())?))
            .kill_on_drop(false);
        let nofile = what.nofile;
        // SAFETY: setsid, ioctl, getrlimit and setrlimit are async-signal-safe and allocate nothing. They run in the
        // child after its standard descriptors are the slave, so the slave becomes the new session's controlling
        // terminal (the experiment's pre_exec), and the open-files limit goes back to the one the service started
        // with (it raised its own: ferbd's `raise_file_limit`).
        unsafe {
            cmd.pre_exec(move || {
                if libc::setsid() < 0 {
                    return Err(std::io::Error::last_os_error());
                }
                if libc::ioctl(0, libc::TIOCSCTTY as libc::c_ulong, 0) < 0 {
                    return Err(std::io::Error::last_os_error());
                }
                if let Some(soft) = nofile {
                    let mut lim = libc::rlimit {
                        rlim_cur: 0,
                        rlim_max: 0,
                    };
                    if libc::getrlimit(libc::RLIMIT_NOFILE, &mut lim) == 0 {
                        lim.rlim_cur = (soft as libc::rlim_t).min(lim.rlim_max);
                        libc::setrlimit(libc::RLIMIT_NOFILE, &lim);
                    }
                }
                Ok(())
            });
        }
        let child = cmd.spawn()?;
        // the starting process's copy of the slave goes now: only the program's session holds it
        drop(slave);
        Ok(Started { master, child, tty })
    }

    fn resize(&self, master: BorrowedFd<'_>, cols: u16, rows: u16) {
        // the experiment's floors (set_pty_winsize: rows at least 8, cols at least 16)
        set_size(master.as_raw_fd(), cols.max(16), rows.max(8));
    }

    fn foreground_group(&self, pid: u32) -> Option<u32> {
        terminal_group(pid)
    }

    fn processes(&self) -> Vec<ProcRow> {
        let Ok(out) = Command::new("/bin/ps")
            .args(["-eo", "pid=,ppid=,pgid=,tpgid=,tty=,stat=,comm=,args="])
            .stdin(Stdio::null())
            .stderr(Stdio::null())
            .output()
        else {
            return Vec::new();
        };
        parse_ps(&String::from_utf8_lossy(&out.stdout))
    }

    fn cwd(&self, pid: u32) -> Option<String> {
        pid_cwd(pid)
    }
}

/// `read_ps_table`: one row per line, the first seven fields split on white space and the rest the arguments (a line
/// that doesn't parse is left out).
pub fn parse_ps(text: &str) -> Vec<ProcRow> {
    let mut rows = Vec::new();
    for line in text.lines() {
        let trimmed = line.trim();
        if trimmed.is_empty() {
            continue;
        }
        let mut parts = trimmed.split_whitespace();
        let (
            Some(pid_s),
            Some(ppid_s),
            Some(pgid_s),
            Some(tpgid_s),
            Some(tty),
            Some(stat),
            Some(comm),
        ) = (
            parts.next(),
            parts.next(),
            parts.next(),
            parts.next(),
            parts.next(),
            parts.next(),
            parts.next(),
        )
        else {
            continue;
        };
        let (Ok(pid), Ok(ppid), Ok(pgid)) = (
            pid_s.parse::<u32>(),
            ppid_s.parse::<u32>(),
            pgid_s.parse::<u32>(),
        ) else {
            continue;
        };
        let tpgid = tpgid_s.parse::<i32>().unwrap_or(-1);
        let rest: Vec<&str> = parts.collect();
        let args = if rest.is_empty() {
            comm.to_string()
        } else {
            rest.join(" ")
        };
        rows.push(ProcRow {
            pid,
            ppid,
            pgid,
            tpgid,
            tty: tty.to_string(),
            stat: stat.to_string(),
            comm: comm.to_string(),
            args,
        });
    }
    rows
}

/// XNU's `proc_pidinfo(PROC_PIDTBSDINFO)` of a process: None for one this user can't read or one that is gone.
fn bsd_info(pid: u32) -> Option<libc::proc_bsdinfo> {
    if pid == 0 || pid > i32::MAX as u32 {
        return None;
    }
    // SAFETY: proc_pidinfo writes at most `size` bytes into a zeroed proc_bsdinfo we own; it is used only when the
    // whole struct was filled.
    unsafe {
        let mut info: libc::proc_bsdinfo = std::mem::zeroed();
        let size = std::mem::size_of::<libc::proc_bsdinfo>() as libc::c_int;
        let ret = libc::proc_pidinfo(
            pid as libc::c_int,
            libc::PROC_PIDTBSDINFO,
            0,
            (&mut info as *mut libc::proc_bsdinfo).cast(),
            size,
        );
        (ret == size).then_some(info)
    }
}

/// The foreground process group of the terminal `pid` has as its controlling terminal (its session's `e_tpgid`), read
/// without holding the terminal: FERB's service reads a Mac tab's this way while the tab's `ferb pty-wrap` holds its
/// master. None when the process has no controlling terminal, can't be read or is gone.
pub fn terminal_group(pid: u32) -> Option<u32> {
    let info = bsd_info(pid)?;
    (info.e_tpgid > 0 && info.e_tpgid <= i32::MAX as u32).then_some(info.e_tpgid)
}

/// A process's parent (`proc_pidinfo`); None when it can't be read or is gone.
pub fn parent_pid(pid: u32) -> Option<u32> {
    bsd_info(pid).map(|info| info.pbi_ppid)
}

/// A process's working folder from XNU's `proc_pidinfo(PROC_PIDVNODEPATHINFO)`, with no program started. None for a
/// process this user can't read (root's, EPERM) or one that is gone.
pub fn pid_cwd(pid: u32) -> Option<String> {
    if pid == 0 || pid > i32::MAX as u32 {
        return None;
    }
    // SAFETY: proc_pidinfo writes at most `size` bytes into a zeroed proc_vnodepathinfo we own; the path is read only
    // when the whole struct was filled, and CStr stops at the NUL within its fixed buffer (zeroed, so one is there).
    unsafe {
        let mut info: libc::proc_vnodepathinfo = std::mem::zeroed();
        let size = std::mem::size_of::<libc::proc_vnodepathinfo>() as libc::c_int;
        let ret = libc::proc_pidinfo(
            pid as libc::c_int,
            libc::PROC_PIDVNODEPATHINFO,
            0,
            (&mut info as *mut libc::proc_vnodepathinfo).cast(),
            size,
        );
        if ret != size {
            return None;
        }
        let path = info.pvi_cdir.vip_path.as_ptr().cast::<libc::c_char>();
        let s = CStr::from_ptr(path).to_string_lossy().into_owned();
        (!s.is_empty()).then_some(s)
    }
}

// ---- the terminal `ferb pty-wrap` runs in -----------------------------------------------------------------------------

/// Raw mode on a terminal, restored when dropped (rsh.rs `RawTermGuard`): `cfmakeraw` on entry, the saved settings
/// back with `TCSADRAIN` on `restore` or drop, once.
pub struct RawMode {
    fd: RawFd,
    saved: libc::termios,
    active: bool,
}

impl RawMode {
    /// None when `fd` is not a terminal or its settings can't be changed (then nothing was changed).
    pub fn enter(fd: RawFd) -> Option<RawMode> {
        // SAFETY: isatty, tcgetattr and tcsetattr on a descriptor the caller holds, with termios values we own.
        unsafe {
            if libc::isatty(fd) == 0 {
                return None;
            }
            let mut saved: libc::termios = std::mem::zeroed();
            if libc::tcgetattr(fd, &mut saved) != 0 {
                return None;
            }
            let mut raw = saved;
            libc::cfmakeraw(&mut raw);
            if libc::tcsetattr(fd, libc::TCSANOW, &raw) != 0 {
                return None;
            }
            Some(RawMode {
                fd,
                saved,
                active: true,
            })
        }
    }

    /// The terminal's own settings back (once; drop does it too).
    pub fn restore(&mut self) {
        if self.active {
            // SAFETY: tcsetattr with the settings saved at entry, on the same descriptor.
            unsafe {
                libc::tcsetattr(self.fd, libc::TCSADRAIN, &self.saved);
            }
            self.active = false;
        }
    }
}

impl Drop for RawMode {
    fn drop(&mut self) {
        self.restore();
    }
}

/// The terminal's size on `fd` (`TIOCGWINSZ`), 80 x 24 when it has none (rsh.rs `current_winsize`).
pub fn window_size(fd: RawFd) -> (u16, u16) {
    // SAFETY: TIOCGWINSZ writes one winsize into a zeroed local.
    unsafe {
        let mut ws: libc::winsize = std::mem::zeroed();
        if libc::ioctl(fd, libc::TIOCGWINSZ as libc::c_ulong, &mut ws) == 0
            && ws.ws_col > 0
            && ws.ws_row > 0
        {
            (ws.ws_col, ws.ws_row)
        } else {
            (80, 24)
        }
    }
}

/// The terminal device `fd` is (`ttyname`: `/dev/ttys004`), empty when it is none (rsh.rs `current_tty_name`).
pub fn tty_name(fd: RawFd) -> String {
    let mut buf = [0 as libc::c_char; 128];
    // SAFETY: ttyname_r writes at most `buf.len()` bytes, NUL-terminated, into our buffer.
    unsafe {
        if libc::ttyname_r(fd, buf.as_mut_ptr(), buf.len()) != 0 {
            return String::new();
        }
        CStr::from_ptr(buf.as_ptr()).to_string_lossy().into_owned()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_process_table_s_lines_parse_with_their_arguments_whole() {
        let rows = parse_ps(
            "  501   1   501   502 ttys002  Ss   -zsh             -zsh\n\
             602 501   602   602 ttys002  S+   claude           claude --resume\n\
             \n\
             bad line\n\
             700 1 700 -1 ?? Ss /usr/sbin/cfprefsd /usr/sbin/cfprefsd agent\n",
        );
        assert_eq!(rows.len(), 3);
        assert_eq!(rows[0].comm, "-zsh");
        assert_eq!(rows[0].args, "-zsh");
        assert_eq!(rows[1].args, "claude --resume");
        assert_eq!(rows[1].tpgid, 602);
        assert_eq!(rows[2].tty, "??");
        assert_eq!(rows[2].tpgid, -1);
    }

    // decision: HAND-730
    #[test]
    fn a_terminal_s_foreground_group_is_read_by_its_shell_s_pid_without_its_master() {
        let rt = tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
            .unwrap();
        rt.block_on(async {
            let dir = tempfile::tempdir().unwrap();
            let start = |program: &str, args: &[&str]| Start {
                program: program.into(),
                args: args.iter().map(std::ffi::OsString::from).collect(),
                cwd: dir.path().to_path_buf(),
                env: vec![("PATH".into(), "/usr/bin:/bin".into())],
                cols: 80,
                rows: 24,
                nofile: None,
            };
            // a program alone in its PTY: the leader of its session, its own group in the foreground
            let mut lone = MacPtys.start(&start("/bin/sleep", &["30"])).unwrap();
            let pid = lone.child.id().unwrap();
            assert_eq!(MacPtys.foreground_group(pid), Some(pid));
            assert_eq!(parent_pid(pid), Some(std::process::id()));
            // a job the shell put in the foreground: the terminal's group is the job's, read by the shell's pid
            let mut sh = MacPtys
                .start(&start("/bin/sh", &["-ic", "/bin/sleep 30; exit 0"]))
                .unwrap();
            let shell = sh.child.id().unwrap();
            let until = std::time::Instant::now() + std::time::Duration::from_secs(10);
            let job = loop {
                if let Some(g) = MacPtys.foreground_group(shell).filter(|g| *g != shell) {
                    break g;
                }
                assert!(std::time::Instant::now() < until, "no foreground job");
                tokio::time::sleep(std::time::Duration::from_millis(20)).await;
            };
            assert_eq!(parent_pid(job), Some(shell), "the job is the shell's");
            // no controlling terminal: none
            let mut none = std::process::Command::new("/bin/sleep");
            none.arg("30");
            // SAFETY: setsid is async-signal-safe: the child leaves this process's terminal.
            unsafe {
                std::os::unix::process::CommandExt::pre_exec(&mut none, || {
                    libc::setsid();
                    Ok(())
                });
            }
            let mut none = none.spawn().unwrap();
            assert_eq!(MacPtys.foreground_group(none.id()), None);
            assert_eq!(MacPtys.foreground_group(0), None);
            let _ = none.kill();
            let _ = none.wait();
            // SAFETY: SIGKILL to the groups of the children this test started (each leads its own).
            unsafe {
                libc::kill(-(shell as i32), libc::SIGKILL);
                libc::kill(-(job as i32), libc::SIGKILL);
            }
            let _ = lone.child.kill().await;
            let _ = sh.child.wait().await;
        });
    }

    #[test]
    fn this_process_s_working_folder_is_read_without_a_program() {
        let cwd = std::env::current_dir().unwrap();
        let got = pid_cwd(std::process::id()).expect("our own working folder");
        assert_eq!(
            std::fs::canonicalize(got).unwrap(),
            std::fs::canonicalize(cwd).unwrap()
        );
        assert_eq!(pid_cwd(0), None);
    }
}
