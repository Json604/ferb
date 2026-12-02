//! What a terminal session is called on the phone: its program's kind, its title, its folder from home, the Mac app a
//! tab lives in. Ported as tested from the owner's experiment (`protocol.rs` `classify_agent`, `shorten_home`;
//! `macos.rs` `clean_command_display`, `detect_host_app_in_map`; `bin/rsh.rs` `detect_env_host_app`; `bin/rshd.rs`
//! `summary`'s title). Structure only: a program's name, never what it shows.

use std::collections::HashMap;

use ferb_core::pty::ProcRow;

/// `classify_agent`: the kind of the foreground program (`claude`, `codex`, `agy`, `opencode`, `grok`, `aider`,
/// `shell`, `tool`).
pub fn kind(command: &str) -> &'static str {
    let lower = command.to_lowercase();
    let first = lower
        .split_whitespace()
        .next()
        .unwrap_or("")
        .rsplit('/')
        .next()
        .unwrap_or("");
    if first == "claude" || lower.contains("/claude ") || lower.ends_with("/claude") {
        "claude"
    } else if first == "codex" || lower.contains("/codex") {
        "codex"
    } else if first == "agy" || lower.contains("antigravity") {
        "agy"
    } else if first == "opencode" {
        "opencode"
    } else if first == "grok" {
        "grok"
    } else if first == "aider" {
        "aider"
    } else if matches!(
        first,
        "zsh" | "-zsh" | "bash" | "-bash" | "fish" | "sh" | "login"
    ) {
        "shell"
    } else {
        "tool"
    }
}

/// `shorten_home`: `~` for the owner's home and `~/…` under it, else the path as it is.
pub fn short_path(path: &str, home: &str) -> String {
    if home.is_empty() {
        return path.to_string();
    }
    if path == home {
        return "~".to_string();
    }
    if let Some(rest) = path.strip_prefix(&format!("{home}/")) {
        return format!("~/{rest}");
    }
    path.to_string()
}

/// The session's title: `"<command> · <folder>"` for an agent, `"<folder> (<command>)"` otherwise (rshd `summary`).
pub fn title(cwd: &str, command: &str) -> String {
    let folder = cwd.rsplit('/').find(|s| !s.is_empty()).unwrap_or("~");
    if kind(command) != "shell" {
        format!("{command} · {folder}")
    } else {
        format!("{folder} ({command})")
    }
}

/// `clean_command_display`: what a process is, as the phone names it: a script's name for node and python, an agent's
/// or tool's first arguments (48 characters at most), else the program's name.
pub fn command(comm: &str, args: &str) -> String {
    let base = comm
        .rsplit('/')
        .next()
        .unwrap_or(comm)
        .trim_start_matches('-');
    if matches!(base, "node" | "python" | "python3") {
        for token in args.split_whitespace().skip(1) {
            if !token.starts_with('-') {
                let script = token.rsplit('/').next().unwrap_or(token);
                if !script.is_empty() {
                    return script.to_string();
                }
            }
        }
    }
    let clean_args: Vec<&str> = args.split_whitespace().collect();
    if let Some(first) = clean_args.first() {
        let first_base = first
            .rsplit('/')
            .next()
            .unwrap_or(first)
            .trim_start_matches('-');
        if clean_args.len() > 1
            && matches!(
                first_base,
                "claude" | "codex" | "agy" | "opencode" | "grok" | "git" | "cargo" | "npm"
            )
        {
            let rest = clean_args[1..].join(" ");
            let combined = format!("{first_base} {rest}");
            return combined.chars().take(48).collect();
        }
        return first_base.to_string();
    }
    base.to_string()
}

/// `detect_env_host_app`: the Mac app a tab lives in, from its `TERM_PROGRAM`.
pub fn app_from_term_program(term_program: Option<&str>) -> Option<String> {
    let tp = term_program?;
    let low = tp.to_lowercase();
    if low.contains("vscode") {
        Some("VS Code".to_string())
    } else if low.contains("apple_terminal") {
        Some("Terminal".to_string())
    } else if low.contains("iterm") {
        Some("iTerm2".to_string())
    } else if low.contains("ghostty") {
        Some("Ghostty".to_string())
    } else if low.contains("warp") {
        Some("Warp".to_string())
    } else if !tp.is_empty() {
        Some(tp.to_string())
    } else {
        None
    }
}

/// `detect_host_app_in_map`: the Mac app above `start_pid`, walking its parents (16 at most).
pub fn app_above(start_pid: u32, by_pid: &HashMap<u32, &ProcRow>) -> Option<String> {
    let mut cur = start_pid;
    for _ in 0..16 {
        let Some(row) = by_pid.get(&cur) else { break };
        let hay = format!("{} {}", row.comm, row.args);
        if hay.contains("Visual Studio Code") || hay.contains("/Code Helper") {
            return Some("VS Code".to_string());
        }
        if hay.contains("Cursor.app") {
            return Some("Cursor".to_string());
        }
        if hay.contains("Ghostty.app") || hay.ends_with("/ghostty") {
            return Some("Ghostty".to_string());
        }
        if hay.contains("iTerm.app") || hay.contains("iTermServer") {
            return Some("iTerm2".to_string());
        }
        if hay.contains("Warp.app") {
            return Some("Warp".to_string());
        }
        if hay.contains("Zed.app") {
            return Some("Zed".to_string());
        }
        if hay.contains("Terminal.app") {
            return Some("Terminal".to_string());
        }
        if row.ppid <= 1 || row.ppid == cur {
            break;
        }
        cur = row.ppid;
    }
    None
}

#[cfg(test)]
mod tests {
    use super::*;

    // decision: HAND-730
    #[test]
    fn kinds_titles_and_folders_as_the_experiment_named_them() {
        assert_eq!(kind("claude --resume"), "claude");
        assert_eq!(kind("/usr/local/bin/codex"), "codex");
        assert_eq!(kind("agy"), "agy");
        assert_eq!(kind("-zsh"), "shell");
        assert_eq!(kind("vim notes.md"), "tool");
        assert_eq!(
            title("/Users/o/Desktop/FERB", "claude --resume"),
            "claude --resume · FERB"
        );
        assert_eq!(title("/Users/o/Desktop/FERB", "zsh"), "FERB (zsh)");
        assert_eq!(title("/", "zsh"), "~ (zsh)");
        assert_eq!(short_path("/Users/o", "/Users/o"), "~");
        assert_eq!(short_path("/Users/o/Desktop", "/Users/o"), "~/Desktop");
        assert_eq!(short_path("/Users/other", "/Users/o"), "/Users/other");
        assert_eq!(command("node", "node /opt/bin/claude --resume"), "claude");
        assert_eq!(command("claude", "claude --resume"), "claude --resume");
        assert_eq!(command("-zsh", "-zsh"), "zsh");
        assert_eq!(command("/bin/zsh", "/bin/zsh -il"), "zsh");
        assert_eq!(
            app_from_term_program(Some("vscode")).as_deref(),
            Some("VS Code")
        );
        assert_eq!(
            app_from_term_program(Some("Apple_Terminal")).as_deref(),
            Some("Terminal")
        );
        assert_eq!(app_from_term_program(Some("")), None);
        assert_eq!(app_from_term_program(None), None);
    }
}
