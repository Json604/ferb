//! Terminal sessions on the phone (kb HAND-730, PHN-857; T-1366's protocol.md): the owner's own shells on the Mac, as
//! real terminals. Opening Terminal is signed with the phone's own unlock ([`Mobile::open_terminal`], `pty.open`, the
//! sensitive class, as `secrets.show`); everything after rides the grant that gives.
//!
//! - The list and its changes (`pty.list`, `pty.watch`), with the terminals the owner opened before the hook
//!   (`unwrapped`: show the banner only when there are some).
//! - A session's terminal (`pty.attach`): `attached` (clear), the replay in pieces, `replayed`, then its output (base64
//!   for the app's xterm.js, which takes the bytes as a `Uint8Array`: never text, a UTF-8 sequence may be split), its
//!   facts' changes, `reset` (fell behind: clear, a replay follows) and `exited`.
//! - Typing (`pty.input`) goes in order: per session at most one call is under way; keys typed meanwhile go together in
//!   the next one; a paste goes alone in its place; only a size's latest is sent. A refusal before FERB got the keys (the
//!   link's `too_many_requests`) is waited out and sent again; any other failure drops the rest of that session's queue
//!   and is told (`TerminalSink::input_failed`).
//!
//! Session bytes are held only in memory, only as long as a call or a frame needs them: never the store, a log or a
//! listener's change (PHN-857).

use std::collections::{HashMap, VecDeque};
use std::sync::{Arc, Mutex, Weak};

use base64::engine::general_purpose::STANDARD as B64;
use base64::Engine;
use serde::Serialize;
use serde_json::{json, Value};

use crate::api::{lock, parse, Mobile, MobileError, MobileResult, Shared, Signer};
use crate::transport::{codes, LinkFailure, WatchHandle, WatchSink};

/// The fit (Auto Fit, Fit Phone, Mac Width).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
pub enum Fit {
    /// Whoever types or resizes last (`latest`).
    Auto,
    /// The phone's size (`phone`).
    Phone,
    /// The Mac's size (`mac`).
    Mac,
}

impl Fit {
    pub fn wire(self) -> &'static str {
        match self {
            Fit::Auto => "latest",
            Fit::Phone => "phone",
            Fit::Mac => "mac",
        }
    }

    pub fn from_wire(s: &str) -> Fit {
        match s {
            "phone" => Fit::Phone,
            "mac" => Fit::Mac,
            _ => Fit::Auto,
        }
    }
}

/// One live session as the Mac lists it.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct TerminalSession {
    pub id: String,
    pub title: String,
    pub cwd: String,
    pub short_cwd: String,
    /// The foreground program (`claude --resume`, `zsh`).
    pub command: String,
    /// `claude`, `codex`, `agy`, `opencode`, `grok`, `aider`, `shell` or `tool`.
    pub kind: String,
    /// `mac` (a Mac tab) or `phone`.
    pub started_by: String,
    /// The Mac app a Mac tab lives in.
    pub app: Option<String>,
    pub tty: String,
    pub cols: u16,
    pub rows: u16,
    pub fit: Fit,
    pub mac_attached: bool,
    pub phones: u32,
    /// A full-screen program is on (a swipe is an arrow key there).
    pub alternate_screen: bool,
    /// The program asked for bracketed paste.
    pub bracketed_paste: bool,
    pub created_ms: i64,
    pub active_ms: i64,
}

/// A terminal opened before the hook: it can't be reached until it is reopened.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct UnwrappedTerminal {
    pub tty: String,
    pub pid: u32,
    pub command: String,
    pub kind: String,
    pub cwd: String,
    pub short_cwd: String,
    pub app: String,
}

/// The Terminal list: the live sessions, the unwrapped terminals (the banner only when not empty), the hook's state.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct TerminalList {
    pub sessions: Vec<TerminalSession>,
    pub unwrapped: Vec<UnwrappedTerminal>,
    pub hook_installed: bool,
}

fn text(v: &Value, k: &str) -> String {
    v[k].as_str().unwrap_or_default().to_string()
}

fn small(v: &Value, k: &str) -> u16 {
    v[k].as_u64()
        .map_or(0, |n| n.min(u64::from(u16::MAX)) as u16)
}

pub fn read_session(v: &Value) -> TerminalSession {
    TerminalSession {
        id: text(v, "id"),
        title: text(v, "title"),
        cwd: text(v, "cwd"),
        short_cwd: text(v, "short_cwd"),
        command: text(v, "command"),
        kind: text(v, "kind"),
        started_by: text(v, "started_by"),
        app: v["app"].as_str().map(str::to_string),
        tty: text(v, "tty"),
        cols: small(v, "cols"),
        rows: small(v, "rows"),
        fit: Fit::from_wire(v["policy"].as_str().unwrap_or_default()),
        mac_attached: v["mac_attached"].as_bool().unwrap_or(false),
        phones: v["phones"]
            .as_u64()
            .map_or(0, |n| n.min(u64::from(u32::MAX)) as u32),
        alternate_screen: v["alternate_screen"].as_bool().unwrap_or(false),
        bracketed_paste: v["bracketed_paste"].as_bool().unwrap_or(false),
        created_ms: v["created_ms"].as_i64().unwrap_or(0),
        active_ms: v["active_ms"].as_i64().unwrap_or(0),
    }
}

pub fn read_list(v: &Value) -> TerminalList {
    let rows = |k: &str| v[k].as_array().cloned().unwrap_or_default();
    TerminalList {
        sessions: rows("sessions").iter().map(read_session).collect(),
        unwrapped: rows("unwrapped")
            .iter()
            .map(|u| UnwrappedTerminal {
                tty: text(u, "tty"),
                pid: u["pid"]
                    .as_u64()
                    .map_or(0, |n| n.min(u64::from(u32::MAX)) as u32),
                command: text(u, "command"),
                kind: text(u, "kind"),
                cwd: text(u, "cwd"),
                short_cwd: text(u, "short_cwd"),
                app: text(u, "app"),
            })
            .collect(),
        hook_installed: v["hook"]["installed"].as_bool().unwrap_or(false),
    }
}

/// What the list's watch tells, on the link's thread: post and return.
pub trait TerminalListSink: Send + Sync {
    fn list(&self, list: TerminalList);
    /// The watch stopped: by itself (None), or with why (`fresh_unlock_required`: open Terminal again).
    fn ended(&self, failure: Option<LinkFailure>);
}

/// What one session's terminal tells, in order, on the link's thread: post and return.
pub trait TerminalSink: Send + Sync {
    /// First: clear the terminal; the replay follows.
    fn attached(&self, session: TerminalSession);
    /// Bytes for xterm.js, base64 (`replay`: part of the replay).
    fn output(&self, data_b64: &str, replay: bool);
    /// The replay is complete.
    fn replayed(&self);
    /// The phone fell behind: clear the terminal; a fresh replay follows.
    fn reset(&self);
    /// The session's facts moved.
    fn changed(&self, session: TerminalSession);
    /// Last: the session ended (`by`: `mac`, `phone`, `shell` or `ferb`).
    fn exited(&self, code: Option<i32>, by: &str);
    /// Typing that was queued for this session was refused or lost (the rest of its queue was dropped).
    fn input_failed(&self, failure: MobileError);
    /// The stream stopped: by itself (None) or with why.
    fn ended(&self, failure: Option<LinkFailure>);
}

struct ListFrames(Arc<dyn TerminalListSink>);

impl WatchSink for ListFrames {
    fn frame(&self, frame_json: String) {
        let Ok(v) = serde_json::from_str::<Value>(&frame_json) else {
            return;
        };
        if v["type"] == "list" {
            self.0.list(read_list(&v));
        }
    }
    fn ended(&self, failure: Option<LinkFailure>) {
        self.0.ended(failure);
    }
}

struct SessionFrames(Arc<dyn TerminalSink>);

impl WatchSink for SessionFrames {
    fn frame(&self, frame_json: String) {
        let Ok(v) = serde_json::from_str::<Value>(&frame_json) else {
            return;
        };
        let s = &self.0;
        match v["type"].as_str().unwrap_or_default() {
            "attached" => s.attached(read_session(&v["session"])),
            "output" => s.output(
                v["data"].as_str().unwrap_or_default(),
                v["replay"].as_bool().unwrap_or(false),
            ),
            "replayed" => s.replayed(),
            "reset" => s.reset(),
            "changed" => s.changed(read_session(&v["session"])),
            "exited" => s.exited(
                v["code"].as_i64().and_then(|c| i32::try_from(c).ok()),
                v["by"].as_str().unwrap_or_default(),
            ),
            // `tick` and anything newer
            _ => {}
        }
    }
    fn ended(&self, failure: Option<LinkFailure>) {
        self.0.ended(failure);
    }
}

/// One queued piece of typing.
#[derive(Debug, Clone, PartialEq, Eq)]
enum Op {
    Keys(Vec<u8>),
    Paste { bytes: Vec<u8>, submit: bool },
    Size(u16, u16),
}

#[derive(Default)]
struct Queue {
    ops: VecDeque<Op>,
    /// A call of this session's is under way (its sender thread runs).
    sending: bool,
}

/// The typing queues, per session, and where each session's failures are told.
#[derive(Default)]
pub(crate) struct Typing {
    queues: Mutex<HashMap<String, Queue>>,
    sinks: Mutex<HashMap<String, Weak<dyn TerminalSink>>>,
}

/// The longest wait for the link's `too_many_requests` before the same keys go again.
const RETRY_MAX_S: u64 = 10;

impl Typing {
    /// The next call to make: keys typed in a row together, a paste alone, sizes in a row as their latest.
    fn next(&self, id: &str) -> Option<Op> {
        let mut qs = lock(&self.queues);
        let q = qs.get_mut(id)?;
        let first = q.ops.pop_front();
        let Some(first) = first else {
            q.sending = false;
            return None;
        };
        let op = match first {
            Op::Keys(mut bytes) => {
                while let Some(Op::Keys(more)) = q.ops.front() {
                    bytes.extend_from_slice(more);
                    q.ops.pop_front();
                }
                Op::Keys(bytes)
            }
            Op::Size(mut c, mut r) => {
                while let Some(Op::Size(c2, r2)) = q.ops.front() {
                    (c, r) = (*c2, *r2);
                    q.ops.pop_front();
                }
                Op::Size(c, r)
            }
            paste => paste,
        };
        Some(op)
    }

    /// Queues `op`; true when no sender runs for the session (the caller starts one).
    fn push(&self, id: &str, op: Op) -> bool {
        let mut qs = lock(&self.queues);
        let q = qs.entry(id.to_string()).or_default();
        q.ops.push_back(op);
        if q.sending {
            false
        } else {
            q.sending = true;
            true
        }
    }

    /// A failure: the rest of the session's queue goes.
    fn drop_rest(&self, id: &str) {
        let mut qs = lock(&self.queues);
        if let Some(q) = qs.get_mut(id) {
            q.ops.clear();
            q.sending = false;
        }
    }

    fn sink(&self, id: &str) -> Option<Arc<dyn TerminalSink>> {
        lock(&self.sinks).get(id).and_then(Weak::upgrade)
    }
}

fn params_of(id: &str, op: &Op) -> (&'static str, Value) {
    match op {
        Op::Keys(bytes) => ("pty.input", json!({"id": id, "data": B64.encode(bytes)})),
        Op::Paste { bytes, submit } => (
            "pty.input",
            json!({"id": id, "data": B64.encode(bytes), "paste": true, "submit": submit}),
        ),
        Op::Size(c, r) => ("pty.resize", json!({"id": id, "cols": c, "rows": r})),
    }
}

/// Sends one session's queue in order until it is empty, one call at a time.
fn send_queue(shared: Arc<Shared>, id: String) {
    while let Some(op) = shared.terminal.next(&id) {
        let (method, params) = params_of(&id, &op);
        let mut tries = 0;
        loop {
            let t = match shared.transport_online() {
                Ok(t) => t,
                Err(e) => {
                    fail(&shared, &id, e);
                    return;
                }
            };
            match t.call(method, &params.to_string(), None) {
                Ok(_) => break,
                // refused before FERB got the keys: the same ones go again after the wait
                Err(f) if f.code == "too_many_requests" && tries < 3 => {
                    tries += 1;
                    let wait = f.retry_after_s.unwrap_or(1).min(RETRY_MAX_S);
                    std::thread::sleep(std::time::Duration::from_secs(wait));
                }
                Err(f) => {
                    fail(&shared, &id, MobileError::from_link(f));
                    return;
                }
            }
        }
    }
}

fn fail(shared: &Arc<Shared>, id: &str, e: MobileError) {
    shared.terminal.drop_rest(id);
    if let Some(sink) = shared.terminal.sink(id) {
        sink.input_failed(e);
    }
}

impl Mobile {
    fn start_typing(&self, id: &str, op: Op) -> MobileResult<()> {
        self.shared.transport_online()?;
        if self.shared.terminal.push(id, op) {
            let (shared, id) = (self.shared.clone(), id.to_string());
            self.shared
                .env
                .spawner
                .spawn(Box::new(move || send_queue(shared, id)));
        }
        Ok(())
    }

    /// Opens Terminal (`pty.open`): signed with the phone's own unlock, by the signer the app gives (its fingerprint
    /// key, after its own prompt), as a saved secret's look is. The list, and this phone's grant for the other calls.
    /// Network and the prompt.
    pub fn open_terminal(&self, signer: Arc<dyn Signer>) -> MobileResult<TerminalList> {
        let t = self.shared.transport_online()?;
        let v = Shared::call_signed(&t, "pty.open", json!({}), Some(&signer))?;
        Ok(read_list(&v))
    }

    /// The list now (`pty.list`). Network.
    pub fn terminal_list(&self) -> MobileResult<TerminalList> {
        let t = self.shared.transport_online()?;
        Ok(read_list(&Shared::call(&t, "pty.list", json!({}))?))
    }

    /// The list at once and whenever it moves (`pty.watch`) until the handle is closed.
    pub fn watch_terminals(
        &self,
        sink: Arc<dyn TerminalListSink>,
    ) -> MobileResult<Box<dyn WatchHandle>> {
        let t = self.shared.transport_online()?;
        t.stream("pty.watch", "{}", None, Arc::new(ListFrames(sink)))
            .map_err(MobileError::from_link)
    }

    /// A new session on the Mac in `cwd` (its home when that isn't a folder), with `command` typed into it once it
    /// starts (`pty.create`). Network.
    pub fn create_terminal(
        &self,
        cwd: Option<&str>,
        command: Option<&str>,
        cols: u16,
        rows: u16,
    ) -> MobileResult<TerminalSession> {
        let t = self.shared.transport_online()?;
        let mut params = json!({"cols": cols, "rows": rows});
        if let Some(c) = cwd.filter(|c| !c.trim().is_empty()) {
            params["cwd"] = json!(c);
        }
        if let Some(c) = command.filter(|c| !c.trim().is_empty()) {
            params["command"] = json!(c);
        }
        let v = Shared::call(&t, "pty.create", params)?;
        Ok(read_session(&v["session"]))
    }

    /// One session's terminal (`pty.attach`) at the phone's size, its frames to `sink` until the handle is closed;
    /// `sink` also hears this session's typing failures.
    pub fn attach_terminal(
        &self,
        id: &str,
        cols: u16,
        rows: u16,
        sink: Arc<dyn TerminalSink>,
    ) -> MobileResult<Box<dyn WatchHandle>> {
        let t = self.shared.transport_online()?;
        lock(&self.shared.terminal.sinks).insert(id.to_string(), Arc::downgrade(&sink));
        let params = json!({"id": id, "cols": cols, "rows": rows});
        t.stream(
            "pty.attach",
            &params.to_string(),
            None,
            Arc::new(SessionFrames(sink)),
        )
        .map_err(MobileError::from_link)
    }

    /// Keys typed into a session (text and control characters, as UTF-8): queued in order, sent at once or with the
    /// next call. Returns at once.
    pub fn terminal_input(&self, id: &str, text: &str) -> MobileResult<()> {
        if text.is_empty() {
            return Ok(());
        }
        self.start_typing(id, Op::Keys(text.as_bytes().to_vec()))
    }

    /// A paste (bracketed when the program asked for it; Enter 28 ms after it with `submit`): queued in its place.
    /// Returns at once.
    pub fn terminal_paste(&self, id: &str, text: &str, submit: bool) -> MobileResult<()> {
        self.start_typing(
            id,
            Op::Paste {
                bytes: text.as_bytes().to_vec(),
                submit,
            },
        )
    }

    /// The phone's terminal size (its FitAddon's): queued in order, only the latest sent. Returns at once.
    pub fn terminal_resize(&self, id: &str, cols: u16, rows: u16) -> MobileResult<()> {
        self.start_typing(id, Op::Size(cols, rows))
    }

    /// The fit (`pty.resize {policy}`). Network.
    pub fn terminal_fit(&self, id: &str, fit: Fit) -> MobileResult<TerminalSession> {
        let t = self.shared.transport_online()?;
        let v = Shared::call(&t, "pty.resize", json!({"id": id, "policy": fit.wire()}))?;
        Ok(read_session(&v["session"]))
    }

    /// Ends a session (`pty.close`): its shell and programs are hung up; a Mac tab's closes. Network.
    pub fn close_terminal(&self, id: &str) -> MobileResult<bool> {
        let t = self.shared.transport_online()?;
        let v = Shared::call(&t, "pty.close", json!({"id": id}))?;
        self.shared.terminal.drop_rest(id);
        lock(&self.shared.terminal.sinks).remove(id);
        Ok(v["closed"].as_bool().unwrap_or(false))
    }

    /// The phone left Terminal (`pty.leave`): its grant ends, so opening it again asks the unlock again. Network.
    pub fn leave_terminal(&self) -> MobileResult<()> {
        let t = self.shared.transport_online()?;
        let reply = t
            .call("pty.leave", "{}", None)
            .map_err(MobileError::from_link)?;
        parse(&reply)?;
        Ok(())
    }
}

/// The failure a terminal call got when the link carries no terminal (an app's own transport).
pub fn unsupported() -> LinkFailure {
    LinkFailure::new(codes::UNSUPPORTED, "This connection carries no terminal.")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn typing_in_a_row_goes_together_a_paste_alone_and_only_a_size_s_latest() {
        let t = Typing::default();
        assert!(
            t.push("s", Op::Keys(b"g".to_vec())),
            "the first starts a sender"
        );
        assert!(
            !t.push("s", Op::Keys(b"it".to_vec())),
            "one sender per session"
        );
        t.push("s", Op::Size(50, 20));
        t.push("s", Op::Size(57, 42));
        t.push(
            "s",
            Op::Paste {
                bytes: b"a\nb".to_vec(),
                submit: true,
            },
        );
        t.push("s", Op::Keys(b"\r".to_vec()));
        assert_eq!(t.next("s"), Some(Op::Keys(b"git".to_vec())));
        assert_eq!(t.next("s"), Some(Op::Size(57, 42)));
        assert_eq!(
            t.next("s"),
            Some(Op::Paste {
                bytes: b"a\nb".to_vec(),
                submit: true
            })
        );
        assert_eq!(t.next("s"), Some(Op::Keys(b"\r".to_vec())));
        assert_eq!(t.next("s"), None);
        assert!(
            t.push("s", Op::Keys(b"x".to_vec())),
            "idle again: a new sender"
        );
        t.drop_rest("s");
        assert_eq!(t.next("s"), None);
        let (m, p) = params_of("s", &Op::Keys(vec![0xff, 0x00, b'\x1b']));
        assert_eq!(m, "pty.input");
        assert_eq!(p["data"], "/wAb");
    }

    #[test]
    fn the_list_and_a_session_read_as_the_mac_says_them() {
        let v = json!({"sessions": [{"id": "abc", "title": "claude · FERB", "cwd": "/Users/o/FERB", "short_cwd": "~/FERB",
            "command": "claude", "kind": "claude", "started_by": "mac", "app": "VS Code", "tty": "/dev/ttys004",
            "cols": 120, "rows": 40, "policy": "mac", "mac_attached": true, "phones": 1, "alternate_screen": true,
            "bracketed_paste": true, "created_ms": 5, "active_ms": 6}],
            "unwrapped": [{"tty": "ttys002", "pid": 42, "command": "zsh", "kind": "shell", "cwd": "/Users/o",
            "short_cwd": "~", "app": "Terminal"}], "hook": {"installed": true}});
        let l = read_list(&v);
        assert_eq!(l.sessions.len(), 1);
        assert_eq!(l.sessions[0].fit, Fit::Mac);
        assert_eq!(l.sessions[0].app.as_deref(), Some("VS Code"));
        assert!(l.sessions[0].alternate_screen && l.hook_installed);
        assert_eq!(l.unwrapped[0].pid, 42);
        let empty = read_list(&json!({}));
        assert!(empty.sessions.is_empty() && empty.unwrapped.is_empty() && !empty.hook_installed);
    }
}
