//! RUN-485, RUN-487: a Codex worker run starts with its own compaction at the net FERB gives it; a supervisor run
//! keeps its compaction out of reach (RUN-402). The Claude Code side is in tests/claude.rs, the API loop's in api.rs.

use std::path::{Path, PathBuf};

use ferb_runtimes::codex::{command, CodexRuntime, Host, Mode, AUTO_COMPACT_KEY, NO_AUTO_COMPACT};

fn runtime(mode: Mode, compact_at: Option<i64>) -> CodexRuntime {
    let mut rt = CodexRuntime::new(
        PathBuf::from("/opt/ferb/codex"),
        mode,
        PathBuf::from("/tmp/ferb-home-not-read"),
        "gpt-6-astra",
        &["mac.read".to_string()],
        Host::system(),
    );
    rt.shim_cmd = Some(vec!["/opt/ferb/bin/ferb".into(), "mcp".into()]);
    rt.compact_at = compact_at;
    rt
}

fn settings(cmd: &[String], key: &str) -> Vec<String> {
    cmd.windows(2)
        .filter(|w| w[0] == "-c" && w[1].starts_with(&format!("{key}=")))
        .map(|w| w[1].clone())
        .collect()
}

// decision: RUN-487
#[test]
fn a_codex_worker_run_compacts_itself_at_the_net_and_a_supervisor_run_never_does() {
    let token = Path::new("/tmp/token-not-read");
    for (at, want) in [
        (245_000, "model_auto_compact_token_limit=245000"),
        (115_200, "model_auto_compact_token_limit=115200"),
    ] {
        let cmd = command(&runtime(Mode::Worker, Some(at)), None, Some(token)).unwrap();
        assert_eq!(settings(&cmd, AUTO_COMPACT_KEY), [want]);
    }
    // nothing given: Codex's own default, as every recorded worker command
    let cmd = command(&runtime(Mode::Worker, None), None, Some(token)).unwrap();
    assert!(settings(&cmd, AUTO_COMPACT_KEY).is_empty());
    // a supervisor run: out of reach only, whatever it was given
    let cmd = command(&runtime(Mode::Supervisor, Some(245_000)), None, None).unwrap();
    assert_eq!(settings(&cmd, AUTO_COMPACT_KEY), [NO_AUTO_COMPACT[1]]);
}
