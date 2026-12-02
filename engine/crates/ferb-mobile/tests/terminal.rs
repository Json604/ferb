//! Terminal sessions on the phone's side (kb HAND-730, PHN-857; T-1366's protocol.md) against a stand-in Mac: opening
//! Terminal is signed over exactly `pty.open`; typing goes in order, one call at a time, joining what waits; a refusal
//! before FERB got the keys is sent again, any other drops the rest and is told; a session's frames and the list reach
//! their sinks in order.

mod common;

use std::collections::VecDeque;
use std::sync::{Arc, Mutex};

use base64::engine::general_purpose::STANDARD as B64;
use base64::Engine;
use common::phone::{online, Phone};
use ferb_mobile::transport::{LinkFailure, Transport, WatchHandle, WatchSink};
use ferb_mobile::{
    Fit, Mobile, MobileError, Signer, TerminalList, TerminalListSink, TerminalSession, TerminalSink,
};
use serde_json::{json, Value};

/// A stream the phone opened: its method, params and where its frames go.
type Opened = (String, Value, Arc<dyn WatchSink>);

/// The Mac's side of the terminal calls, recorded; failures queued per method.
#[derive(Default)]
struct Mac {
    calls: Mutex<Vec<(String, Value, Option<Value>)>>,
    refuse: Mutex<VecDeque<(String, LinkFailure)>>,
    streams: Mutex<Vec<Opened>>,
}

fn session(id: &str) -> Value {
    json!({"id": id, "title": "proj (zsh)", "cwd": "/Users/o/proj", "short_cwd": "~/proj", "command": "zsh",
           "kind": "shell", "started_by": "phone", "app": null, "tty": "/dev/ttys009", "cols": 57, "rows": 42,
           "policy": "latest", "mac_attached": false, "phones": 1, "alternate_screen": false,
           "bracketed_paste": true, "created_ms": 1, "active_ms": 2})
}

fn list() -> Value {
    json!({"sessions": [session("s1")], "unwrapped": [], "hook": {"installed": true}})
}

struct Handle;
impl WatchHandle for Handle {
    fn close(&self) {}
}

impl Transport for Mac {
    fn call(
        &self,
        method: &str,
        params_json: &str,
        proof_json: Option<&str>,
    ) -> Result<String, LinkFailure> {
        let params: Value = serde_json::from_str(params_json).unwrap();
        let proof = proof_json.map(|p| serde_json::from_str(p).unwrap());
        self.calls
            .lock()
            .unwrap()
            .push((method.to_string(), params.clone(), proof));
        let refused = {
            let mut r = self.refuse.lock().unwrap();
            match r.front() {
                Some((m, _)) if m == method => r.pop_front().map(|(_, f)| f),
                _ => None,
            }
        };
        if let Some(f) = refused {
            return Err(f);
        }
        let out = match method {
            "link.challenge" => json!({"challenge": "c1", "ttl_s": 120}),
            "pty.open" => {
                let mut l = list();
                l["grant"] = json!({"idle_s": 300, "max_s": 43200});
                l
            }
            "pty.list" => list(),
            "pty.create" | "pty.resize" => json!({"session": session("s1")}),
            "pty.input" => json!({"written": 1}),
            "pty.close" => json!({"closed": true}),
            "pty.leave" => json!({"ok": true}),
            _ => return Err(LinkFailure::new("unsupported", "not this stand-in's")),
        };
        Ok(out.to_string())
    }
    fn send(&self, _p: &str) -> Result<String, LinkFailure> {
        Err(LinkFailure::new("unsupported", "no chat here"))
    }
    fn watch(&self, _p: &str, _s: Arc<dyn WatchSink>) -> Result<Box<dyn WatchHandle>, LinkFailure> {
        Err(LinkFailure::new("unsupported", "no chat here"))
    }
    fn stream(
        &self,
        method: &str,
        params_json: &str,
        _proof: Option<&str>,
        sink: Arc<dyn WatchSink>,
    ) -> Result<Box<dyn WatchHandle>, LinkFailure> {
        let params: Value = serde_json::from_str(params_json).unwrap();
        self.streams
            .lock()
            .unwrap()
            .push((method.to_string(), params, sink));
        Ok(Box::new(Handle))
    }
}

impl Mac {
    fn terminal_calls(&self) -> Vec<(String, Value)> {
        self.calls
            .lock()
            .unwrap()
            .iter()
            .filter(|(m, _, _)| m.starts_with("pty."))
            .map(|(m, p, _)| (m.clone(), p.clone()))
            .collect()
    }
    fn frame(&self, i: usize, v: Value) {
        let sink = self.streams.lock().unwrap()[i].2.clone();
        sink.frame(v.to_string());
    }
}

fn connected(phone: &Phone, mac: &Arc<Mac>) -> Mobile {
    let m = phone.open();
    m.connect(mac.clone()).unwrap();
    m.link_event(&online("direct"));
    phone.jobs.run();
    m
}

#[derive(Default)]
struct Recorded(Mutex<Vec<String>>);
impl Signer for Recorded {
    fn sign(&self, payload: &str) -> Option<String> {
        self.0.lock().unwrap().push(payload.to_string());
        Some("SIG".into())
    }
}

/// What a session's sink heard, as lines.
#[derive(Default)]
struct Heard(Mutex<Vec<String>>);
impl TerminalSink for Heard {
    fn attached(&self, s: TerminalSession) {
        self.0.lock().unwrap().push(format!("attached {}", s.id));
    }
    fn output(&self, data: &str, replay: bool) {
        let bytes = B64.decode(data).unwrap();
        self.0.lock().unwrap().push(format!(
            "output {replay} {}",
            String::from_utf8_lossy(&bytes)
        ));
    }
    fn replayed(&self) {
        self.0.lock().unwrap().push("replayed".into());
    }
    fn reset(&self) {
        self.0.lock().unwrap().push("reset".into());
    }
    fn changed(&self, s: TerminalSession) {
        self.0
            .lock()
            .unwrap()
            .push(format!("changed {} {}x{}", s.id, s.cols, s.rows));
    }
    fn exited(&self, code: Option<i32>, by: &str) {
        self.0.lock().unwrap().push(format!("exited {code:?} {by}"));
    }
    fn input_failed(&self, f: MobileError) {
        self.0
            .lock()
            .unwrap()
            .push(format!("input_failed {}", f.link_code.unwrap_or_default()));
    }
    fn ended(&self, f: Option<LinkFailure>) {
        self.0
            .lock()
            .unwrap()
            .push(format!("ended {}", f.map(|f| f.code).unwrap_or_default()));
    }
}

#[derive(Default)]
struct Lists(Mutex<Vec<TerminalList>>, Mutex<Vec<Option<String>>>);
impl TerminalListSink for Lists {
    fn list(&self, l: TerminalList) {
        self.0.lock().unwrap().push(l);
    }
    fn ended(&self, f: Option<LinkFailure>) {
        self.1.lock().unwrap().push(f.map(|f| f.code));
    }
}

/// Opening Terminal is a proof over exactly `pty.open` and its empty params with a fresh challenge, signed by the key
/// the app gives (its fingerprint's): the same signed call as a saved secret's look.
// decision: PHN-857
#[test]
fn opening_terminal_is_signed_over_exactly_its_call() {
    let phone = Phone::new();
    let mac = Arc::new(Mac::default());
    let m = connected(&phone, &mac);
    let signer = Arc::new(Recorded::default());
    let l = m.open_terminal(signer.clone()).unwrap();
    assert_eq!(l.sessions[0].id, "s1");
    assert!(l.hook_installed);
    let signed = signer.0.lock().unwrap().clone();
    assert_eq!(
        signed,
        [r#"{"challenge":"c1","method":"pty.open","params":{}}"#]
    );
    let calls = mac.calls.lock().unwrap().clone();
    let open = calls.iter().find(|(m, _, _)| m == "pty.open").unwrap();
    assert_eq!(open.1, json!({}));
    assert_eq!(
        open.2,
        Some(json!({"payload": signed[0], "sig": "SIG"})),
        "the proof travels with the call"
    );
}

/// Typing goes in order with one call under way per session: keys typed meanwhile go together, a paste alone in its
/// place, only a size's latest; any byte crosses as base64.
// decision: PHN-857
#[test]
fn typing_goes_in_order_one_call_at_a_time_and_joins_what_waits() {
    let phone = Phone::new();
    let mac = Arc::new(Mac::default());
    let m = connected(&phone, &mac);
    m.terminal_input("s1", "g").unwrap();
    m.terminal_input("s1", "it").unwrap();
    m.terminal_resize("s1", 50, 20).unwrap();
    m.terminal_resize("s1", 57, 42).unwrap();
    m.terminal_paste("s1", "a\r\nb", true).unwrap();
    m.terminal_input("s1", "\u{7f}\u{1b}[A\r").unwrap();
    assert_eq!(phone.jobs.pending(), 1, "one sender for the session");
    phone.jobs.run();
    assert_eq!(
        mac.terminal_calls(),
        vec![
            (
                "pty.input".to_string(),
                json!({"id": "s1", "data": B64.encode("git")})
            ),
            (
                "pty.resize".to_string(),
                json!({"id": "s1", "cols": 57, "rows": 42})
            ),
            (
                "pty.input".to_string(),
                json!({"id": "s1", "data": B64.encode("a\r\nb"), "paste": true, "submit": true})
            ),
            (
                "pty.input".to_string(),
                json!({"id": "s1", "data": B64.encode("\u{7f}\u{1b}[A\r")})
            ),
        ]
    );
}

/// The link's `too_many_requests` came before FERB got the keys: they go again. Any other failure drops the rest of
/// that session's queue and tells its sink (here: the session ended).
// decision: PHN-857
#[test]
fn a_refusal_before_ferb_got_the_keys_is_sent_again_and_any_other_drops_the_rest() {
    let phone = Phone::new();
    let mac = Arc::new(Mac::default());
    let m = connected(&phone, &mac);
    let heard = Arc::new(Heard::default());
    let _h = m.attach_terminal("s1", 57, 42, heard.clone()).unwrap();
    let mut busy = LinkFailure::new("too_many_requests", "slow down");
    busy.retry_after_s = Some(0);
    mac.refuse
        .lock()
        .unwrap()
        .push_back(("pty.input".into(), busy));
    m.terminal_input("s1", "x").unwrap();
    phone.jobs.run();
    let typed: Vec<Value> = mac
        .terminal_calls()
        .into_iter()
        .filter(|(m, _)| m == "pty.input")
        .map(|(_, p)| p)
        .collect();
    assert_eq!(typed, vec![json!({"id": "s1", "data": "eA=="}); 2]);
    // the session ended on the Mac: the rest goes, and the sink is told
    mac.refuse.lock().unwrap().push_back((
        "pty.input".into(),
        LinkFailure::new("not_found", "That terminal session has ended."),
    ));
    m.terminal_input("s1", "y").unwrap();
    m.terminal_resize("s1", 60, 20).unwrap();
    phone.jobs.run();
    assert!(
        heard
            .0
            .lock()
            .unwrap()
            .contains(&"input_failed not_found".to_string()),
        "{:?}",
        heard.0.lock().unwrap()
    );
    let after: Vec<String> = mac.terminal_calls().into_iter().map(|(m, _)| m).collect();
    assert_eq!(
        after,
        ["pty.input", "pty.input", "pty.input"],
        "the size queued after the refused keys was dropped with the rest"
    );
    // the next keys start afresh
    m.terminal_input("s1", "w").unwrap();
    phone.jobs.run();
    assert_eq!(mac.terminal_calls().len(), 4);
}

/// A session's frames reach its sink in order (an unknown frame, a `tick`, is left out); the list's watch gives the
/// parsed list and its end.
// decision: HAND-730
#[test]
fn a_session_s_frames_and_the_list_reach_their_sinks() {
    let phone = Phone::new();
    let mac = Arc::new(Mac::default());
    let m = connected(&phone, &mac);
    let heard = Arc::new(Heard::default());
    let _h = m.attach_terminal("s1", 57, 42, heard.clone()).unwrap();
    {
        let s = mac.streams.lock().unwrap();
        assert_eq!(s[0].0, "pty.attach");
        assert_eq!(s[0].1, json!({"id": "s1", "cols": 57, "rows": 42}));
    }
    let b = |s: &str| B64.encode(s);
    mac.frame(0, json!({"type": "attached", "session": session("s1")}));
    mac.frame(
        0,
        json!({"type": "output", "data": b("old"), "replay": true}),
    );
    mac.frame(0, json!({"type": "replayed"}));
    mac.frame(0, json!({"type": "output", "data": b("new")}));
    mac.frame(0, json!({"type": "tick"}));
    mac.frame(0, json!({"type": "changed", "session": session("s1")}));
    mac.frame(0, json!({"type": "reset"}));
    mac.frame(0, json!({"type": "exited", "code": 0, "by": "mac"}));
    assert_eq!(
        *heard.0.lock().unwrap(),
        [
            "attached s1",
            "output true old",
            "replayed",
            "output false new",
            "changed s1 57x42",
            "reset",
            "exited Some(0) mac"
        ]
    );
    let lists = Arc::new(Lists::default());
    let _w = m.watch_terminals(lists.clone()).unwrap();
    let mut l = list();
    l["type"] = json!("list");
    mac.frame(1, l);
    mac.frame(1, json!({"type": "tick"}));
    assert_eq!(lists.0.lock().unwrap().len(), 1);
    assert_eq!(lists.0.lock().unwrap()[0].sessions[0].fit, Fit::Auto);
    let sink = mac.streams.lock().unwrap()[1].2.clone();
    sink.ended(Some(LinkFailure::new(
        "fresh_unlock_required",
        "open again",
    )));
    assert_eq!(
        *lists.1.lock().unwrap(),
        [Some("fresh_unlock_required".to_string())]
    );
}
