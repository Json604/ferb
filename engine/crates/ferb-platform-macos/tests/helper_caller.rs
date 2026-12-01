//! The security audit's A1 and A2 (2026-11-29), with real code and the real kernel:
//!
//! - A1: FERB's secret helper answers only FERB's own signed programs. The helper here is a temporary copy of the
//!   repository's pinned one (`assets/secret-helper/ferb-secrets`, this Mac's slice, signed ad hoc), so its
//!   development rule applies: a validly signed caller named as FERB's daemon. Only its `seal` operation is ever
//!   asked, which touches no Keychain (and the refusals answer before any Keychain call); the callers are
//!   `examples/helper_caller.rs` copies signed with the identifier each test names.
//! - A2: a program inside FERB.app runs that FERB.app's own helper, pinned by its own signature (an ad-hoc build: the
//!   code hash the bundle's seal names), never a helper and pin left in FERB's home.
#![cfg(target_os = "macos")]

use std::fs;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::OnceLock;

use ferb_identity::helper::Launcher;
use ferb_platform_macos::identity::{bundled_pin, SignedHelper, NOT_PINNED};
use serde_json::Value;
use tempfile::TempDir;

fn built(name: &str) -> PathBuf {
    let test = std::env::current_exe().unwrap();
    test.ancestors()
        .map(|folder| folder.join("examples").join(name))
        .find(|built| built.is_file())
        .unwrap_or_else(|| {
            panic!("examples/{name} is not built: run `cargo test -p ferb-platform-macos`")
        })
}

fn sign(path: &Path, identifier: &str) {
    let out = Command::new("/usr/bin/codesign")
        .args(["--force", "--sign", "-", "--identifier", identifier])
        .arg(path)
        .output()
        .unwrap();
    assert!(
        out.status.success(),
        "{}",
        String::from_utf8_lossy(&out.stderr)
    );
}

fn cdhash(path: &Path) -> String {
    let out = Command::new("/usr/bin/codesign")
        .args(["-dvvv"])
        .arg(path)
        .output()
        .unwrap();
    let text = String::from_utf8_lossy(&out.stderr).into_owned();
    text.lines()
        .find_map(|l| l.strip_prefix("CDHash="))
        .unwrap_or_else(|| panic!("no CDHash in {text}"))
        .to_lowercase()
}

/// This Mac's slice of the pinned helper, signed ad hoc as the helper.
fn helper() -> &'static (TempDir, PathBuf) {
    static HELPER: OnceLock<(TempDir, PathBuf)> = OnceLock::new();
    HELPER.get_or_init(|| {
        let dir = TempDir::new().unwrap();
        let path = dir.path().join("ferb-secrets");
        let pinned = Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("../../../assets/secret-helper/ferb-secrets");
        let arch = if cfg!(target_arch = "aarch64") {
            "arm64"
        } else {
            "x86_64"
        };
        let out = Command::new("/usr/bin/lipo")
            .args(["-thin", arch, "-output"])
            .arg(&path)
            .arg(&pinned)
            .output()
            .unwrap();
        assert!(
            out.status.success(),
            "{}",
            String::from_utf8_lossy(&out.stderr)
        );
        use std::os::unix::fs::PermissionsExt;
        fs::set_permissions(&path, fs::Permissions::from_mode(0o755)).unwrap();
        sign(&path, "com.ferb.secrets");
        (dir, path)
    })
}

/// A caller signed as `identifier` (and, when `becomes` is given, turning into that program after it wrote): the
/// helper's reply and its exit code.
fn ask(identifier: &str, becomes: Option<&Path>) -> (Value, Option<i32>) {
    let dir = TempDir::new().unwrap();
    let caller = dir.path().join("caller");
    fs::copy(built("helper_caller"), &caller).unwrap();
    sign(&caller, identifier);
    let out = dir.path().join("reply.json");
    let request = r#"{"operation": "seal", "key": "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=", "value": "invented", "command": "c", "origin": "o"}"#;
    let mut cmd = Command::new(&caller);
    cmd.arg(&helper().1).arg(&out);
    if let Some(program) = becomes {
        cmd.arg(program);
    }
    let mut child = cmd.stdin(Stdio::piped()).spawn().unwrap();
    child
        .stdin
        .take()
        .unwrap()
        .write_all(request.as_bytes())
        .unwrap();
    let code = if becomes.is_some() {
        // the caller turned into another program (suspended): wait for the helper's reply, then end it
        let started = std::time::Instant::now();
        while fs::metadata(&out).map(|m| m.len()).unwrap_or(0) == 0
            && started.elapsed() < std::time::Duration::from_secs(10)
        {
            std::thread::sleep(std::time::Duration::from_millis(20));
        }
        std::thread::sleep(std::time::Duration::from_millis(100));
        let _ = child.kill();
        let _ = child.wait();
        None
    } else {
        child.wait().unwrap().code()
    };
    let reply = serde_json::from_slice(&fs::read(&out).unwrap()).unwrap_or(Value::Null);
    (reply, code)
}

fn refused_caller(reply: &Value) -> bool {
    reply["error"] == "secret operation failed" && reply["refused"] == "caller"
}

// decision: GATE-630
#[test]
fn the_helper_answers_ferb_s_daemon() {
    let (reply, code) = ask("com.ferb.daemon", None);
    assert_eq!(code, Some(0), "{reply}");
    assert!(
        reply["nonce"].is_string() && reply["ct"].is_string(),
        "{reply}"
    );
}

/// Before, the helper answered any program that started it: a same-user program could ask it for any saved secret.
// decision: GATE-630
#[test]
fn the_helper_refuses_any_other_program() {
    let (reply, code) = ask("com.example.other", None);
    assert_eq!(code, Some(1));
    assert!(refused_caller(&reply), "{reply}");
}

/// The toolbox (`ferb`) may ask whether an item is there, and nothing else.
// decision: GATE-630
#[test]
fn the_toolbox_may_not_seal_or_read() {
    let (reply, code) = ask("ferb", None);
    assert_eq!(code, Some(1));
    assert_eq!(reply["error"], "secret operation failed");
    assert!(!refused_caller(&reply), "{reply}");
}

/// A program that wrote the request and then turned itself into FERB's daemon's program (exec, as A4 did on the socket)
/// is still not FERB's: the kernel kept which program used the socket.
// decision: GATE-630
#[test]
fn a_caller_that_became_ferb_s_program_after_writing_is_refused() {
    let dir = TempDir::new().unwrap();
    let daemon = dir.path().join("daemon");
    fs::copy(built("fake_helper"), &daemon).unwrap();
    sign(&daemon, "com.ferb.daemon");
    let (reply, _) = ask("com.example.other", Some(&daemon));
    assert!(refused_caller(&reply), "{reply}");
}

/// A request on a plain pipe (no socket for the kernel to name a caller by) is refused.
// decision: GATE-630
#[test]
fn a_request_on_a_pipe_is_refused() {
    let mut child = Command::new(&helper().1)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .spawn()
        .unwrap();
    child.stdin.take().unwrap().write_all(b"{}").unwrap();
    let out = child.wait_with_output().unwrap();
    let reply: Value = serde_json::from_slice(&out.stdout).unwrap();
    assert!(refused_caller(&reply), "{reply}");
}

/// DMN-624: started with `--xpc`, the helper takes its stdin as a nonce only (never as a request, whoever wrote it) and
/// reaches nothing but a daemon it can hold to the daemon's signature: this ad-hoc copy has no team and no FERB.app
/// beside it, so it connects to nothing, performs nothing and says which step stopped it.
// decision: DMN-624
#[test]
fn over_xpc_the_helper_takes_no_request_from_its_stdin_and_reaches_only_ferb_s_daemon() {
    let request = br#"{"operation": "seal", "key": "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=", "value": "invented", "command": "c", "origin": "o"}"#;
    let mut child = Command::new(&helper().1)
        .arg("--xpc")
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .spawn()
        .unwrap();
    child.stdin.take().unwrap().write_all(request).unwrap();
    let out = child.wait_with_output().unwrap();
    assert_eq!(out.status.code(), Some(1));
    let reply: Value = serde_json::from_slice(&out.stdout).unwrap();
    assert_eq!(reply["error"], "secret operation failed", "{reply}");
    assert!(reply.get("nonce").is_none() && reply.get("ct").is_none());
    // the request's bytes were taken as a nonce: it stopped where the daemon's signature is needed
    assert_eq!(reply["at"], "xpc:requirement", "{reply}");
    // more than a nonce's length is no nonce
    let mut child = Command::new(&helper().1)
        .arg("--xpc")
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .spawn()
        .unwrap();
    child.stdin.take().unwrap().write_all(&[b'0'; 200]).unwrap();
    let out = child.wait_with_output().unwrap();
    assert_eq!(out.status.code(), Some(1));
    let reply: Value = serde_json::from_slice(&out.stdout).unwrap();
    assert_eq!(reply["at"], "xpc:nonce", "{reply}");
}

/// A fake FERB.app whose seal names its helper's code hash, as an ad-hoc build's does.
fn bundle(root: &Path, helper_bytes: &Path) -> PathBuf {
    let app = root.join("FERB.app");
    fs::create_dir_all(app.join("Contents/Helpers")).unwrap();
    fs::create_dir_all(app.join("Contents/_CodeSignature")).unwrap();
    let helper = app.join("Contents/Helpers/ferb-secrets");
    fs::copy(helper_bytes, &helper).unwrap();
    sign(&helper, "com.ferb.secrets.test-fake");
    let mut entry = plist::Dictionary::new();
    let hash = cdhash(&helper);
    let raw: Vec<u8> = (0..hash.len() / 2)
        .map(|i| u8::from_str_radix(&hash[2 * i..2 * i + 2], 16).unwrap())
        .collect();
    entry.insert("cdhash".into(), plist::Value::Data(raw));
    let mut files = plist::Dictionary::new();
    files.insert(
        "Helpers/ferb-secrets".into(),
        plist::Value::Dictionary(entry),
    );
    let mut seal = plist::Dictionary::new();
    seal.insert("files2".into(), plist::Value::Dictionary(files));
    plist::Value::Dictionary(seal)
        .to_file_xml(app.join("Contents/_CodeSignature/CodeResources"))
        .unwrap();
    app
}

/// A2: a program inside FERB.app runs that FERB.app's own helper. A helper and a pin put in FERB's home (which the
/// owner, and any program running as the owner, can write) are not used: before, they were the only ones used. A
/// helper inside the bundle that its seal doesn't name is refused.
// decision: GATE-631
#[test]
fn a_bundled_program_runs_its_own_bundle_s_helper_and_never_one_in_ferb_s_home() {
    let dir = TempDir::new().unwrap();
    let app = bundle(dir.path(), &built("fake_helper"));
    // an attacker's helper and a pin that names it, in FERB's home
    let home = dir.path().join("home");
    fs::create_dir_all(home.join("bin")).unwrap();
    let planted = home.join("bin/ferb-secrets");
    fs::copy(built("fake_helper"), &planted).unwrap();
    sign(&planted, "com.example.planted");
    fs::write(
        home.join("bin/ferb-secrets.requirement"),
        format!("cdhash H\"{}\"\n", cdhash(&planted)),
    )
    .unwrap();
    let launcher = SignedHelper::bundled(&app);
    assert_eq!(
        launcher.verified(&home).unwrap(),
        app.join("Contents/Helpers/ferb-secrets")
    );
    // the home's pair is what a checkout's launcher takes (and HEAD's for every build)
    assert_eq!(SignedHelper::default().verified(&home).unwrap(), planted);
    // the bundle's helper replaced by other code: refused, whatever the home holds
    let inside = app.join("Contents/Helpers/ferb-secrets");
    fs::copy(&planted, &inside).unwrap();
    let refused = launcher.verified(&home).unwrap_err();
    assert!(refused.to_string().contains(NOT_PINNED), "{refused}");
}

/// The pin a Developer ID build holds its helper to: the helper's identifier, this program's team and the mark only the
/// caller-checking helper has; a team that isn't a team's form makes no pin.
// decision: GATE-631
#[test]
fn a_team_signed_program_pins_the_helper_by_its_team_and_the_mark() {
    let dir = TempDir::new().unwrap();
    assert_eq!(
        bundled_pin(Some("AB12CD34EF"), dir.path()).unwrap(),
        "identifier \"com.ferb.secrets\" and anchor apple generic and certificate leaf[subject.OU] = \"AB12CD34EF\" \
         and info[FERBCallerChecked] = \"1\""
    );
    assert_eq!(bundled_pin(Some("AB\" or true"), dir.path()), None);
    assert_eq!(bundled_pin(None, dir.path()), None, "no seal, no pin");
}

/// FERB's own launcher (the daemon's spawn: started suspended, checked, then resumed) gives the helper a stdin whose
/// peer the kernel can name. POSIX_SPAWN_CLOEXEC_DEFAULT left it no peer token, so on the owner's Developer ID build the
/// helper refused FERB itself at its first check (2026-11-29); the callers above spawn on their own, so they never
/// went through this path. This test isn't FERB's daemon, so it is refused, but only for who it is: every check of the
/// connection passed first.
// decision: GATE-630
#[test]
fn ferb_s_own_launcher_gives_the_helper_a_peer_it_can_name() {
    let dir = TempDir::new().unwrap();
    let app = bundle(dir.path(), &helper().1);
    let launcher = SignedHelper::bundled(&app);
    let program = launcher.verified(dir.path()).unwrap();
    let request = br#"{"operation": "seal", "key": "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=", "value": "invented", "command": "c", "origin": "o"}"#;
    let (_failed, out) = launcher.run(&program, request).unwrap();
    let reply: Value = serde_json::from_slice(&out).unwrap();
    assert!(refused_caller(&reply), "{reply}");
    assert_eq!(
        reply["at"], "caller",
        "refused before it could name its caller: {reply}"
    );
}
