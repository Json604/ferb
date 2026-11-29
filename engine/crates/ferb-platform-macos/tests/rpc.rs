//! The Rust RPC server with the Mac's answers in place: the peer's pid and audit token from the kernel, and
//! the FERB.app check against the real Security framework. The server's own tests (with no platform) are in
//! `ferb-rpc/tests`; the stub handlers and the test client are theirs.
#![cfg(target_os = "macos")]

#[path = "../../ferb-rpc/tests/common/mod.rs"]
mod common;

use std::io::{BufRead, BufReader, Write};
use std::path::PathBuf;
use std::process::{Command, Stdio};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use common::{new_server, ok, Raw};
use ferb_platform_macos::security::SecurityFramework;
use ferb_rpc::app_peer::Security;
use ferb_rpc::wire::{self, Params};
use ferb_rpc::{Server, Session};
use serde_json::json;

/// The FERB.app check is asked on every FERB.app-only call, with the audit token of the process on the connection as
/// it is then (security audit 2026-11-29, A4); before, it was asked once per connection.
// decision: DMN-402
// decision: DMN-622
#[tokio::test]
async fn the_ferb_app_check_gets_the_peer_s_audit_token_on_every_app_only_call() {
    let dir = tempfile::tempdir().unwrap();
    let (server, _) = new_server(dir.path());
    server.set_peer_lookup(ferb_platform_macos::peer::facts);
    let asked: Arc<Mutex<Vec<Option<ferb_rpc::AuditToken>>>> = Arc::default();
    {
        let asked = asked.clone();
        server.set_is_app(move |token| {
            asked.lock().unwrap().push(token);
            true
        });
    }
    let seen: Arc<Mutex<Vec<Session>>> = Arc::default();
    {
        let seen = seen.clone();
        server.register_unary("tasks.preview", move |session: Session, _: Params| {
            seen.lock().unwrap().push(session);
            async { ok(json!({})) }
        });
    }
    server.start().await.unwrap();
    let mut cli = Raw::cli(server.path()).await;
    for _ in 0..3 {
        assert!(cli.call("tasks.preview", json!({})).await.is_ok());
    }
    assert!(cli.call("ping", json!({})).await.is_ok()); // not FERB.app-only: no check
    let asked = asked.lock().unwrap().clone();
    assert_eq!(asked.len(), 3);
    assert!(asked.iter().all(|t| *t == asked[0]));
    // the token names this very process (audit_token_t.val[5] is the pid), as does the session's pid
    let token = asked[0].expect("the socket gave a token");
    assert_eq!(
        u32::from_ne_bytes(token[20..24].try_into().unwrap()),
        std::process::id()
    );
    let seen = seen.lock().unwrap().clone();
    assert_eq!(seen[0].pid, Some(std::process::id() as i32));
    assert_eq!((seen[0].token, seen[0].app), (Some(token), Some(true)));
    server.close().await;
}

// decision: DMN-402
#[tokio::test]
async fn the_real_check_refuses_this_test_process() {
    // The real Security framework, in the mode this test binary runs in (a checkout): this process is not
    // signed as the notch, so it is not FERB.app. FERB's home is a folder that does not exist.
    let dir = tempfile::tempdir().unwrap();
    let (server, _) = new_server(dir.path());
    ferb_platform_macos::rpc::attach(&server, &dir.path().join("no-home"));
    server.start().await.unwrap();
    let mut cli = Raw::cli(server.path()).await;
    let refused = cli.call("tasks.preview", json!({})).await.unwrap_err();
    assert_eq!(
        refused,
        (
            wire::APP_ONLY_REFUSED,
            "tasks.preview is for FERB.app only".to_owned()
        )
    );
    server.close().await;
}

/// The audit's probe (`examples/exec_peer_probe.rs`), built with this package's tests.
fn probe() -> PathBuf {
    let test = std::env::current_exe().unwrap();
    test.ancestors()
        .map(|folder| folder.join("examples/exec_peer_probe"))
        .find(|built| built.is_file())
        .expect("examples/exec_peer_probe is not built: run the tests with `cargo test -p ferb-platform-macos`")
}

/// A server whose FERB.app is any program Apple signed (so `/bin/sleep` and `/usr/bin/nc` can stand in for it), with
/// the Mac's lookup slowed so that the facts of a new connection are read only after its process had time to exec:
/// the race the audit's probe wins sometimes (1 in 10 against the installed daemon), made certain.
async fn apple_signed_is_the_app(dir: &std::path::Path, requirement: &str) -> Server {
    let (server, _) = new_server(dir);
    server.set_peer_lookup(|fd| {
        std::thread::sleep(Duration::from_millis(100));
        ferb_platform_macos::peer::facts(fd)
    });
    let required = SecurityFramework.requirement(requirement).unwrap();
    server
        .set_is_app(move |token| token.is_some_and(|t| SecurityFramework.satisfies(&t, &required)));
    server.register_unary("tasks.preview", |_s: Session, _p: Params| async {
        ok(json!({}))
    });
    server.start().await.unwrap();
    server
}

fn run_probe(server: &Server, sender: &str) -> String {
    let out = Command::new(probe())
        .args([
            "--socket",
            &server.path().to_string_lossy(),
            "--app",
            "/bin/sleep",
        ])
        .args([
            "--method",
            "tasks.preview",
            "--attempts",
            "2",
            "--sender",
            sender,
        ])
        .output()
        .unwrap();
    String::from_utf8_lossy(&out.stdout).into_owned()
}

/// A4: a process connects, forks, and turns itself into the app's own signed program (here `/bin/sleep`, signed by
/// Apple, as the app is for this server), while its child keeps the connection and asks a FERB.app-only call. The
/// connection's facts are read after the exec, so the token names the app's program: before the fix the call was
/// answered; now the token the connection was accepted with is not the one of the process that speaks, and the call is
/// refused.
// decision: DMN-622
#[tokio::test(flavor = "multi_thread")]
async fn a_child_speaking_for_a_process_that_became_the_app_is_refused() {
    let dir = tempfile::tempdir().unwrap();
    let server = apple_signed_is_the_app(dir.path(), "anchor apple").await;
    let out = tokio::task::spawn_blocking({
        let server = server.clone();
        move || run_probe(&server, "child")
    })
    .await
    .unwrap();
    assert!(out.contains("accepted 0 of 2"), "{out}");
    assert_eq!(out.matches("refused -32005").count(), 2, "{out}");
    server.close().await;
}

/// A4: the process that connected sends the call itself and only then turns into the app's program; its child reads
/// the answer. The token now names the app's program and nobody else spoke, but the kernel kept which program used the
/// socket (its executable UUID), and that is not the program running now: no token, refused.
// decision: DMN-622
#[tokio::test(flavor = "multi_thread")]
async fn a_process_that_sent_and_then_became_the_app_is_refused() {
    let dir = tempfile::tempdir().unwrap();
    let server = apple_signed_is_the_app(dir.path(), "anchor apple").await;
    let out = tokio::task::spawn_blocking({
        let server = server.clone();
        move || run_probe(&server, "connector")
    })
    .await
    .unwrap();
    assert!(out.contains("accepted 0 of 2"), "{out}");
    assert_eq!(out.matches("refused -32005").count(), 2, "{out}");
    server.close().await;
}

/// The checks the fix added refuse nothing the app does itself: a signed program that connects and speaks on its own
/// connection (`/usr/bin/nc`, the app for this server) is answered, every call.
// decision: DMN-622
#[tokio::test(flavor = "multi_thread")]
async fn a_signed_program_speaking_on_its_own_connection_is_answered() {
    let dir = tempfile::tempdir().unwrap();
    let server =
        apple_signed_is_the_app(dir.path(), r#"identifier "com.apple.nc" and anchor apple"#).await;
    let path = server.path().to_owned();
    let lines = tokio::task::spawn_blocking(move || {
        let mut nc = Command::new("/usr/bin/nc")
            .arg("-U")
            .arg(&path)
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .spawn()
            .unwrap();
        let mut input = nc.stdin.take().unwrap();
        let mut output = BufReader::new(nc.stdout.take().unwrap());
        let mut lines = Vec::new();
        let calls = [
            r#"{"jsonrpc": "2.0", "id": 1, "method": "auth.hello", "params": {"role": "cli"}}"#,
            r#"{"jsonrpc": "2.0", "id": 2, "method": "tasks.preview", "params": {}}"#,
            r#"{"jsonrpc": "2.0", "id": 3, "method": "tasks.preview", "params": {}}"#,
        ];
        for call in calls {
            writeln!(input, "{call}").unwrap();
            let mut line = String::new();
            output.read_line(&mut line).unwrap();
            lines.push(line);
        }
        let _ = nc.kill();
        let _ = nc.wait();
        lines
    })
    .await
    .unwrap();
    for line in &lines {
        let reply: serde_json::Value = serde_json::from_str(line).unwrap();
        assert!(reply.get("result").is_some(), "{line}");
    }
    server.close().await;
}
