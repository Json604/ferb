//! Reading the process table for terminal sessions (ported as tested from the owner's experiment, `macos.rs`): a
//! session's foreground program (`inspect_managed_pty`) and the terminals opened before the hook
//! (`scan_unwrapped_terminals`, HAND-730: "Terminals opened before the hook are listed in a banner only when any
//! exist"). Pure over the rows, so its filters are tested on rows written by hand.

use std::collections::{HashMap, HashSet};

use ferb_core::pty::ProcRow;
use serde_json::{json, Value};

use super::names;

/// A terminal opened before the hook: it can't be reached until it is reopened (XNU removed TIOCSTI, and its PTY's
/// master is held by the terminal app).
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Unwrapped {
    pub tty: String,
    pub pid: u32,
    pub command: String,
    pub kind: String,
    pub cwd: String,
    pub short_cwd: String,
    pub app: String,
}

impl Unwrapped {
    pub fn json(&self) -> Value {
        json!({"tty": self.tty, "pid": self.pid, "command": self.command, "kind": self.kind, "cwd": self.cwd,
               "short_cwd": self.short_cwd, "app": self.app})
    }
}

fn base(comm: &str) -> &str {
    comm.rsplit('/')
        .next()
        .unwrap_or(comm)
        .trim_start_matches('-')
}

/// Whether a process is FERB's wrapper client in a Mac tab (`ferb pty-wrap`; the experiment's `rsh`).
pub fn is_wrapper(row: &ProcRow) -> bool {
    base(&row.comm) == "ferb" && row.args.split_whitespace().nth(1) == Some(super::client::COMMAND)
}

/// `inspect_managed_pty`'s choice: the foreground group's most specific process (not a shell, `login`, `caffeinate`
/// or FERB's wrapper), else the group's last; without a foreground group, the shell itself. Its pid and how it is
/// named.
pub fn foreground(rows: &[ProcRow], fg_group: Option<u32>, shell_pid: u32) -> (u32, String) {
    if let Some(g) = fg_group {
        let in_group: Vec<&ProcRow> = rows.iter().filter(|r| r.pgid == g).collect();
        let best = in_group
            .iter()
            .find(|r| {
                let b = r.comm.rsplit('/').next().unwrap_or(&r.comm);
                !matches!(
                    b,
                    "zsh" | "-zsh" | "bash" | "-bash" | "login" | "caffeinate" | "ferb"
                )
            })
            .or_else(|| in_group.last());
        if let Some(best) = best {
            return (best.pid, names::command(&best.comm, &best.args));
        }
    } else if let Some(shell) = rows.iter().find(|r| r.pid == shell_pid) {
        return (shell_pid, names::command(&shell.comm, &shell.args));
    }
    (shell_pid, "zsh".to_string())
}

/// `scan_unwrapped_terminals`: every `ttys*` terminal with an interactive shell as its session leader, except the
/// sessions' own terminals (`managed_slaves`), the Mac tabs FERB wraps (`managed_outers`, or one running FERB's
/// wrapper), the PTY a wrapper holds (its shell is the wrapper's child: a Mac tab's session, also while it waits to
/// join FERB again) and command runners (`zsh -c …` with no interactive leader). Each with its foreground program,
/// folder (`cwd_of`, the leader's when the program's can't be read) and the Mac app above it; sorted by terminal.
pub fn unwrapped(
    rows: &[ProcRow],
    managed_slaves: &HashSet<String>,
    managed_outers: &HashSet<String>,
    home: &str,
    cwd_of: &dyn Fn(u32) -> Option<String>,
) -> Vec<Unwrapped> {
    let by_pid: HashMap<u32, &ProcRow> = rows.iter().map(|r| (r.pid, r)).collect();
    let wrappers: HashSet<u32> = rows
        .iter()
        .filter(|r| is_wrapper(r))
        .map(|r| r.pid)
        .collect();
    let mut by_tty: HashMap<&str, Vec<&ProcRow>> = HashMap::new();
    for r in rows {
        if r.tty.starts_with("ttys") {
            by_tty.entry(r.tty.as_str()).or_default().push(r);
        }
    }
    let known = |set: &HashSet<String>, tty: &str| {
        set.contains(tty) || set.contains(&format!("/dev/{tty}"))
    };
    let mut out = Vec::new();
    for (tty, tty_rows) in by_tty {
        if known(managed_slaves, tty) || known(managed_outers, tty) {
            continue;
        }
        if tty_rows
            .iter()
            .any(|r| is_wrapper(r) || wrappers.contains(&r.ppid))
        {
            continue;
        }
        // an interactive shell as the session leader (`Ss`), never `-c` execution
        let Some(leader) = tty_rows.iter().find(|r| {
            if !r.stat.contains('s') {
                return false;
            }
            if r.args.contains(" -c ") || r.args.contains(" -lc ") || r.args.contains(" -ilc ") {
                return false;
            }
            matches!(base(&r.comm), "zsh" | "bash" | "fish" | "login")
        }) else {
            continue;
        };
        // the foreground program (`+`, or its group is the terminal's), past background helpers
        let fg = tty_rows
            .iter()
            .filter(|r| r.stat.contains('+') || (r.tpgid > 0 && r.pgid == r.tpgid as u32))
            .find(|r| {
                !matches!(
                    base(&r.comm),
                    "zsh"
                        | "bash"
                        | "login"
                        | "caffeinate"
                        | "clangd"
                        | "sourcekit-lsp"
                        | "npm"
                        | "chrome-devtools-mcp"
                )
            })
            .or_else(|| tty_rows.iter().find(|r| r.stat.contains('+')))
            .unwrap_or(leader);
        let command = names::command(&fg.comm, &fg.args);
        let cwd = cwd_of(fg.pid)
            .or_else(|| cwd_of(leader.pid))
            .unwrap_or_else(|| "~".to_string());
        out.push(Unwrapped {
            tty: tty.to_string(),
            pid: fg.pid,
            kind: names::kind(&command).to_string(),
            command,
            short_cwd: names::short_path(&cwd, home),
            cwd,
            app: names::app_above(leader.pid, &by_pid).unwrap_or_else(|| "Terminal".to_string()),
        });
    }
    out.sort_by(|a, b| a.tty.cmp(&b.tty));
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[allow(clippy::too_many_arguments)] // ps's eight columns, one argument each
    fn row(
        pid: u32,
        ppid: u32,
        pgid: u32,
        tpgid: i32,
        tty: &str,
        stat: &str,
        comm: &str,
        args: &str,
    ) -> ProcRow {
        ProcRow {
            pid,
            ppid,
            pgid,
            tpgid,
            tty: tty.into(),
            stat: stat.into(),
            comm: comm.into(),
            args: args.into(),
        }
    }

    fn table() -> Vec<ProcRow> {
        vec![
            // VS Code's terminal: a login zsh running claude in the foreground
            row(
                100,
                1,
                100,
                -1,
                "??",
                "S",
                "/Applications/Visual Studio Code.app/Contents/MacOS/Code",
                "Code",
            ),
            row(
                110,
                100,
                110,
                -1,
                "??",
                "S",
                "/Applications/Visual Studio Code.app/Contents/Frameworks/Code",
                "Helper",
            ),
            row(200, 110, 200, 210, "ttys002", "Ss", "-zsh", "-zsh"),
            row(
                210,
                200,
                210,
                210,
                "ttys002",
                "S+",
                "claude",
                "claude --resume",
            ),
            row(
                211,
                210,
                210,
                210,
                "ttys002",
                "S+",
                "caffeinate",
                "caffeinate -i",
            ),
            // Terminal.app: login, then zsh at its prompt
            row(
                300,
                1,
                300,
                -1,
                "??",
                "S",
                "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal",
                "Terminal",
            ),
            row(310, 300, 310, 320, "ttys003", "Ss", "login", "login -pf o"),
            row(320, 310, 320, 320, "ttys003", "S+", "-zsh", "-zsh"),
            // a tab FERB wraps: its outer zsh exec'd `ferb pty-wrap`
            row(
                400,
                300,
                400,
                400,
                "ttys004",
                "Ss+",
                "/Applications/FERB.app/Contents/Resources/bin/ferb",
                "/Applications/FERB.app/Contents/Resources/bin/ferb pty-wrap",
            ),
            // a FERB session's own terminal (its slave)
            row(
                500,
                1,
                500,
                500,
                "ttys005",
                "Ss+",
                "/bin/zsh",
                "/bin/zsh -il",
            ),
            // a command runner: zsh -c, no interactive leader
            row(
                600,
                1,
                600,
                600,
                "ttys006",
                "Ss+",
                "/bin/zsh",
                "/bin/zsh -c make test",
            ),
            // a tab whose outer terminal FERB registered (its wrapper not seen in this table)
            row(700, 1, 700, 700, "ttys007", "Ss+", "-zsh", "-zsh"),
            // no terminal at all
            row(
                800,
                1,
                800,
                -1,
                "??",
                "Ss",
                "/usr/sbin/cfprefsd",
                "/usr/sbin/cfprefsd agent",
            ),
            // the PTY the wrapper (400) holds, its shell its child: a Mac tab's session not joined to FERB yet
            row(
                900,
                400,
                900,
                900,
                "ttys008",
                "Ss+",
                "/bin/zsh",
                "/bin/zsh -il",
            ),
        ]
    }

    // decision: HAND-730
    #[test]
    fn only_interactive_terminals_ferb_doesn_t_hold_are_unwrapped() {
        let slaves: HashSet<String> = ["/dev/ttys005".to_string()].into();
        let outers: HashSet<String> = ["ttys007".to_string()].into();
        let cwd = |pid: u32| match pid {
            210 => Some("/Users/o/Desktop/FERB".to_string()),
            310 => Some("/Users/o".to_string()),
            _ => None,
        };
        let found = unwrapped(&table(), &slaves, &outers, "/Users/o", &cwd);
        let ttys: Vec<&str> = found.iter().map(|u| u.tty.as_str()).collect();
        assert_eq!(ttys, ["ttys002", "ttys003"]);
        assert_eq!(found[0].command, "claude --resume");
        assert_eq!(found[0].kind, "claude");
        assert_eq!(found[0].pid, 210);
        assert_eq!(found[0].short_cwd, "~/Desktop/FERB");
        assert_eq!(found[0].app, "VS Code");
        assert_eq!(found[1].command, "zsh");
        assert_eq!(found[1].kind, "shell");
        assert_eq!(
            found[1].cwd, "/Users/o",
            "the leader's folder when the program's can't be read"
        );
        assert_eq!(found[1].app, "Terminal");
        // nothing open before the hook: nothing to show (the phone shows no banner)
        // (Terminal.app's tab, ttys003, now also wrapped)
        let none = unwrapped(
            &table()[5..],
            &slaves,
            &["ttys003".to_string(), "/dev/ttys007".to_string()].into(),
            "/Users/o",
            &cwd,
        );
        assert!(none.is_empty(), "{none:?}");
    }

    // decision: HAND-730
    #[test]
    fn a_session_s_foreground_program_is_the_group_s_own_not_its_helpers() {
        let rows = table();
        assert_eq!(
            foreground(&rows, Some(210), 200),
            (210, "claude --resume".to_string())
        );
        assert_eq!(foreground(&rows, None, 200), (200, "zsh".to_string()));
        assert_eq!(foreground(&rows, Some(320), 320), (320, "zsh".to_string()));
        assert_eq!(foreground(&[], Some(9), 9), (9, "zsh".to_string()));
        assert!(is_wrapper(&rows[8]));
        assert!(!is_wrapper(&rows[2]));
    }
}
