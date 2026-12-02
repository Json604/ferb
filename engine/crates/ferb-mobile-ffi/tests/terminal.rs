//! Terminal sessions (kb HAND-730, PHN-857) as an app calls them through the exported objects, with an app-supplied
//! transport (what a Kotlin or Swift test's stand-in Mac would be): opening Terminal signed over exactly its call, the
//! records as the app reads them, the fit's enum both ways, typing queued and sent, and a stream asked of a transport
//! that carries none refused with its code.

mod common;

use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use common::{Heard, Signs, config, online, open};
use ferb_mobile_ffi::callbacks::{TransferProgress, WatchSink};
use ferb_mobile_ffi::records::{TerminalFit, TerminalList, TerminalSession};
use ferb_mobile_ffi::{FerbError, TerminalListSink, Transport, TransportError};
use serde_json::{Value, json};

/// A stand-in Mac for the terminal's calls.
#[derive(Default)]
struct TerminalMac {
    calls: Mutex<Vec<(String, Value, Option<Value>)>>,
}

fn session() -> Value {
    json!({"id": "s1", "title": "claude · FERB", "cwd": "/Users/o/FERB", "short_cwd": "~/FERB", "command": "claude",
           "kind": "claude", "started_by": "mac", "app": "VS Code", "tty": "/dev/ttys004", "cols": 120, "rows": 40,
           "policy": "mac", "mac_attached": true, "phones": 0, "alternate_screen": true, "bracketed_paste": true,
           "created_ms": 1, "active_ms": 2})
}

impl Transport for TerminalMac {
    fn call(
        &self,
        method: String,
        params_json: String,
        proof_json: Option<String>,
    ) -> Result<String, TransportError> {
        let params: Value = serde_json::from_str(&params_json).unwrap();
        let proof = proof_json.map(|p| serde_json::from_str(&p).unwrap());
        self.calls
            .lock()
            .unwrap()
            .push((method.clone(), params, proof));
        let out = match method.as_str() {
            "link.challenge" => json!({"challenge": "c9", "ttl_s": 120}),
            "pty.open" | "pty.list" => json!({"sessions": [session()], "hook": {"installed": true},
                "unwrapped": [{"tty": "ttys002", "pid": 7, "command": "zsh", "kind": "shell", "cwd": "/Users/o",
                               "short_cwd": "~", "app": "Terminal"}]}),
            "pty.create" | "pty.resize" => json!({"session": session()}),
            "pty.input" => json!({"written": 1}),
            "pty.close" => json!({"closed": true}),
            "pty.leave" => json!({"ok": true}),
            _ => {
                return Err(TransportError::Failed {
                    code: "unsupported".into(),
                    detail: "not this stand-in's".into(),
                    allow: None,
                    retry_after_s: None,
                });
            }
        };
        Ok(out.to_string())
    }
    fn send(&self, _params_json: String) -> Result<String, TransportError> {
        Err(TransportError::Failed {
            code: "unsupported".into(),
            detail: "no chat".into(),
            allow: None,
            retry_after_s: None,
        })
    }
    fn watch(&self, _params_json: String, _sink: Arc<WatchSink>) -> Result<u64, TransportError> {
        Err(TransportError::Failed {
            code: "unsupported".into(),
            detail: "no chat".into(),
            allow: None,
            retry_after_s: None,
        })
    }
    fn close_watch(&self, _watch_id: u64) {}
    fn get(
        &self,
        _id: String,
        _params_json: String,
        _save_to: Option<String>,
        _append: bool,
        _progress: Arc<TransferProgress>,
    ) -> Result<String, TransportError> {
        unreachable!()
    }
    fn put(
        &self,
        _id: String,
        _path: String,
        _opts_json: String,
        _progress: Arc<TransferProgress>,
    ) -> Result<String, TransportError> {
        unreachable!()
    }
    fn cancel(&self, _id: String) {}
}

struct NoList;
impl TerminalListSink for NoList {
    fn list(&self, _list: TerminalList) {}
    fn ended(&self, _code: Option<String>, _message: Option<String>) {}
}

/// The calls an app makes, with the records it reads and what reached the Mac.
// decision: PHN-857
// decision: HAND-730
#[test]
fn the_terminal_through_the_bindings() {
    let dir = tempfile::tempdir().unwrap();
    let heard = Arc::new(Heard::default());
    let m = open(dir.path(), config("phone-1"), heard).unwrap();
    let mac = Arc::new(TerminalMac::default());
    m.connect_transport(mac.clone()).unwrap();
    m.link_event(online("direct")).unwrap();
    let signer = Arc::new(Signs::default());
    let list: TerminalList = m.open_terminal(signer.clone()).unwrap();
    assert_eq!(
        *signer.0.lock().unwrap(),
        [r#"{"challenge":"c9","method":"pty.open","params":{}}"#]
    );
    assert!(list.hook_installed);
    assert_eq!(list.unwrapped[0].app, "Terminal");
    let s: &TerminalSession = &list.sessions[0];
    assert_eq!(
        (s.fit, s.app.as_deref(), s.cols, s.alternate_screen),
        (TerminalFit::Mac, Some("VS Code"), 120, true)
    );
    let created = m
        .create_terminal(Some("~/FERB".into()), Some("claude".into()), 57, 42)
        .unwrap();
    assert_eq!(created.id, "s1");
    m.terminal_fit("s1".into(), TerminalFit::Auto).unwrap();
    assert!(m.close_terminal("s1".into()).unwrap());
    m.leave_terminal().unwrap();
    // typing returns at once; the library's own thread sends it
    m.terminal_input("s1".into(), "ls\r".into()).unwrap();
    let until = Instant::now() + Duration::from_secs(5);
    while !mac
        .calls
        .lock()
        .unwrap()
        .iter()
        .any(|(m, _, _)| m == "pty.input")
    {
        assert!(Instant::now() < until, "the keys never went");
        std::thread::sleep(Duration::from_millis(10));
    }
    let calls = mac.calls.lock().unwrap().clone();
    let of = |name: &str| -> Value {
        calls
            .iter()
            .find(|(m, _, _)| m == name)
            .map(|(_, p, _)| p.clone())
            .unwrap()
    };
    assert_eq!(
        of("pty.create"),
        json!({"cwd": "~/FERB", "command": "claude", "cols": 57, "rows": 42})
    );
    assert_eq!(of("pty.resize"), json!({"id": "s1", "policy": "latest"}));
    assert_eq!(of("pty.input"), json!({"id": "s1", "data": "bHMN"}));
    // an app's own transport carries no terminal stream
    match m.watch_terminals(Arc::new(NoList)) {
        Err(FerbError::Refused { link_code, .. }) => {
            assert_eq!(link_code.as_deref(), Some("unsupported"))
        }
        other => panic!("{:?}", other.err()),
    }
}
