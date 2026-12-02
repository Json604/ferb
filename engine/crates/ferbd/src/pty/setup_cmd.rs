//! `ferb setup terminal-sessions on|off|status`: what FERB.app's Settings switch ("Terminal sessions on your phone",
//! HAND-730) runs. `on` puts the hook at the top of `~/.zshrc` naming this very program (FERB.app's
//! `Contents/Resources/bin/ferb`), `off` takes exactly that block out, `status` says whether it is there. Each prints
//! one line of JSON; the exit status is 0, or 1 with `{"error": …}` when the file couldn't be read or written.
//! Terminals already open keep their plain shell until reopened (the phone lists them as unwrapped).

use std::io::Write;
use std::path::{Path, PathBuf};

use ferb_device::zshrc_hook;
use serde_json::json;

/// `setup terminal-sessions`.
pub const SUBCOMMAND: &str = "terminal-sessions";

/// The owner's `~/.zshrc`: his `$HOME`'s (FERB.app's own), else the account's home.
pub fn zshrc() -> PathBuf {
    std::env::var_os("HOME")
        .filter(|h| !h.is_empty())
        .map(PathBuf::from)
        .or_else(ferb_core::paths::account_home)
        .unwrap_or_default()
        .join(".zshrc")
}

/// Runs `action` on `zshrc` with `program` as the hook's target; the line printed and the exit status.
pub fn run_on(action: &str, zshrc: &Path, program: &Path) -> (String, i32) {
    let shown = zshrc.to_string_lossy().into_owned();
    let outcome = match action {
        "on" => zshrc_hook::install(zshrc, program)
            .map(|changed| json!({"installed": true, "changed": changed, "zshrc": shown})),
        "off" => zshrc_hook::remove(zshrc)
            .map(|changed| json!({"installed": false, "changed": changed, "zshrc": shown})),
        "status" => Ok(json!({"installed": zshrc_hook::installed(zshrc), "zshrc": shown})),
        _ => Err("usage: ferb setup terminal-sessions on|off|status".to_string()),
    };
    match outcome {
        Ok(v) => (v.to_string(), 0),
        Err(e) => (json!({"error": e}).to_string(), 1),
    }
}

/// `ferb setup terminal-sessions <action>`.
pub fn main(args: &[String]) -> i32 {
    let action = args.get(2).map(String::as_str).unwrap_or("status");
    let program = crate::host::real_exe().unwrap_or_else(|| PathBuf::from("ferb"));
    let (line, status) = run_on(action, &zshrc(), &program);
    let mut out = std::io::stdout();
    let _ = writeln!(out, "{line}");
    status
}

#[cfg(test)]
mod tests {
    use super::*;

    // decision: HAND-730
    #[test]
    fn the_switch_adds_reports_and_removes_the_hook() {
        let dir = tempfile::tempdir().unwrap();
        let rc = dir.path().join(".zshrc");
        std::fs::write(&rc, "export A=1\n").unwrap();
        let program = Path::new("/Applications/FERB.app/Contents/Resources/bin/ferb");
        let (line, status) = run_on("status", &rc, program);
        assert_eq!(status, 0);
        assert_eq!(
            serde_json::from_str::<serde_json::Value>(&line).unwrap()["installed"],
            false
        );
        let (line, status) = run_on("on", &rc, program);
        assert_eq!(status, 0);
        let v: serde_json::Value = serde_json::from_str(&line).unwrap();
        assert_eq!(
            (v["installed"].as_bool(), v["changed"].as_bool()),
            (Some(true), Some(true))
        );
        assert!(std::fs::read_to_string(&rc).unwrap().contains("pty-wrap"));
        let (line, _) = run_on("status", &rc, program);
        assert_eq!(
            serde_json::from_str::<serde_json::Value>(&line).unwrap()["installed"],
            true
        );
        let (line, status) = run_on("off", &rc, program);
        assert_eq!(status, 0);
        assert_eq!(
            serde_json::from_str::<serde_json::Value>(&line).unwrap()["changed"],
            true
        );
        assert_eq!(std::fs::read_to_string(&rc).unwrap(), "export A=1\n");
        let (line, status) = run_on("sideways", &rc, program);
        assert_eq!(status, 1);
        assert!(line.contains("usage"));
    }
}
