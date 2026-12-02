//! The phone's terminal calls (`pty.*`, protocol.md; kb HAND-730, PHN-857). Every method is the phone's alone: no
//! local role has one (ferb-rpc `auth::PTY`), so neither FERB.app's socket nor a model's tools reach them.
//!
//! **The unlock on opening** (PHN-857: "Opening Terminal on a phone needs that phone's own unlock, as a saved secret
//! does"): `pty.open` is the sensitive class, as `secrets.show` is: the phone gate takes it only with a proof signed
//! over this exact call with a fresh challenge, by the phone's fingerprint-only key. It gives that phone a terminal
//! grant ([`Grants`]); every other `pty.*` call rides the grant (the plain class, allowed while the app's unlock window
//! is closed, as an upload's chunks ride their begin's unlock), and is refused `fresh_unlock_required` without one.
//! The grant ends on `pty.leave`, the phone's lock or removal, [`IDLE_S`] after its last call while no terminal stream
//! is open, and [`MAX_S`] after the open; its streams end with it.
//!
//! **Bytes** are standard base64 on the wire (`data`): a phone writes them to xterm.js as a `Uint8Array` (trap 4). Output
//! frames are coalesced (everything waiting, up to [`FRAME`]; [`FRAME_SHARED`] on the public relay); the replay comes in
//! pieces; a phone further behind than the replay gets `reset` and the replay again. Every path carries terminals, the
//! public relay included (the owner, 2026-12-02): a session never ends because of the path.

use std::collections::HashMap;
use std::sync::Arc;

use base64::engine::general_purpose::STANDARD as B64;
use base64::Engine;
use ferb_rpc::phone_gate::{self, PhoneSession};
use ferb_rpc::server::{EventStream, HandlerError, HandlerResult};
use ferb_rpc::{Params, Server, Session as RpcSession};
use serde_json::{json, Map, Value};
use tokio::sync::{mpsc, watch};

use super::session::{lock, until_set, By, Read, Session, Write};
use super::sizes::Policy;
use super::Area;

/// A grant lasts this long after its last call while no terminal stream is open (the unlock window's idle time,
/// PHN-15).
pub const IDLE_S: f64 = 300.0;
/// And at most this long after the open (PHN-141's 12 hours).
pub const MAX_S: f64 = 12.0 * 3600.0;
/// Raw bytes in one output frame (the link's control frame is 64 KiB, base64 adds a third).
pub const FRAME: usize = 32 * 1024;
/// On the public relay, smaller frames: each one flushes sooner on a slow path.
pub const FRAME_SHARED: usize = 16 * 1024;
/// While a list is watched, the terminals opened before the hook are looked at again this often.
pub const UNWRAPPED_EVERY: std::time::Duration = std::time::Duration::from_secs(3);
/// After a paste, Enter waits this long, so the program sees the text before it (trap 7).
pub const ENTER_AFTER_PASTE: std::time::Duration = std::time::Duration::from_millis(28);
/// A terminal stream that sent nothing this long sends a `tick`: a phone that is gone (its app killed, its link
/// dropped) is noticed at the link's next write, so its stream ends and no longer keeps the grant alive.
pub const TICK_EVERY: std::time::Duration = std::time::Duration::from_secs(30);

/// The methods, all the phone's (ferb-rpc `auth::PTY`).
pub const METHODS: [&str; 9] = [
    "pty.attach",
    "pty.close",
    "pty.create",
    "pty.input",
    "pty.leave",
    "pty.list",
    "pty.open",
    "pty.resize",
    "pty.watch",
];

struct Grant {
    opened: f64,
    last: f64,
    streams: usize,
    /// True when the grant ends: its streams stop.
    revoked: watch::Sender<bool>,
}

/// Each phone's terminal grant, in memory (a restart of FERB ends every one, as it ends the unlock windows).
#[derive(Default)]
pub struct Grants {
    by_device: HashMap<String, Grant>,
}

impl Grants {
    /// A verified `pty.open`: a new grant (an older one of this phone ends, its streams too).
    pub fn open(&mut self, device: &str, now: f64) {
        self.end(device);
        self.by_device.insert(
            device.to_string(),
            Grant {
                opened: now,
                last: now,
                streams: 0,
                revoked: watch::channel(false).0,
            },
        );
    }

    fn live(g: &Grant, now: f64) -> bool {
        now - g.opened <= MAX_S && (g.streams > 0 || now - g.last <= IDLE_S)
    }

    /// The phone's grant, used now (its idle time starts again): what ends it, and when it can last until at most.
    pub fn take(&mut self, device: &str, now: f64) -> Option<(watch::Receiver<bool>, f64)> {
        let live = self
            .by_device
            .get(device)
            .is_some_and(|g| Self::live(g, now));
        if !live {
            self.end(device);
            return None;
        }
        let g = self.by_device.get_mut(device)?;
        g.last = now;
        Some((g.revoked.subscribe(), g.opened + MAX_S - now))
    }

    pub fn stream(&mut self, device: &str, open: bool, now: f64) {
        if let Some(g) = self.by_device.get_mut(device) {
            if open {
                g.streams += 1;
            } else {
                g.streams = g.streams.saturating_sub(1);
                g.last = now;
            }
        }
    }

    /// Ends the phone's grant (its streams end).
    pub fn end(&mut self, device: &str) {
        if let Some(g) = self.by_device.remove(device) {
            g.revoked.send_replace(true);
        }
    }
}

fn refused(code: i64, message: &str) -> HandlerError {
    HandlerError::coded(code, message)
}

/// Without a live grant (or a phone session at all).
fn no_grant() -> HandlerError {
    refused(
        phone_gate::FRESH_UNLOCK_REQUIRED,
        "Open Terminal again: it needs your phone's unlock.",
    )
}

fn not_found() -> HandlerError {
    refused(phone_gate::NOT_FOUND, "That terminal session has ended.")
}

fn bad(message: &str) -> HandlerError {
    refused(phone_gate::BAD_REQUEST, message)
}

fn phone_of(s: &RpcSession) -> Result<PhoneSession, HandlerError> {
    s.phone.clone().ok_or_else(no_grant)
}

fn now(area: &Area) -> f64 {
    area.clock().monotonic()
}

/// The calling phone's grant, used now.
fn granted(
    area: &Area,
    s: &RpcSession,
) -> Result<(PhoneSession, watch::Receiver<bool>, f64), HandlerError> {
    let phone = phone_of(s)?;
    let t = now(area);
    let (revoked, left) = lock(&area.0.grants)
        .take(&phone.device, t)
        .ok_or_else(no_grant)?;
    Ok((phone, revoked, left))
}

fn session_of(area: &Area, p: &Params) -> Result<Arc<Session>, HandlerError> {
    let id = p
        .get("id")
        .and_then(Value::as_str)
        .ok_or_else(|| bad("id is missing"))?;
    area.get(id).ok_or_else(not_found)
}

fn size_param(p: &Params, key: &str) -> Option<u16> {
    p.get(key)
        .and_then(Value::as_u64)
        .map(|n| n.min(u64::from(u16::MAX)) as u16)
}

fn object(v: Value) -> Params {
    match v {
        Value::Object(m) => m,
        _ => Map::new(),
    }
}

/// The list as a phone gets it (blocking: the process table).
async fn list(area: &Area) -> Value {
    let a = area.clone();
    tokio::task::spawn_blocking(move || {
        a.refresh();
        let unwrapped = a.unwrapped();
        a.list_with(&unwrapped)
    })
    .await
    .unwrap_or_else(|_| json!({"sessions": [], "unwrapped": [], "hook": {"installed": false}}))
}

/// Registers every `pty.*` method on `server`.
pub fn register(server: &Server, area: &Area) {
    // pty.open: the gate verified the fingerprint proof (sensitive class); the phone's grant starts
    let a = area.clone();
    server.register_unary("pty.open", move |s: RpcSession, _p: Params| {
        let a = a.clone();
        async move {
            let phone = phone_of(&s)?;
            lock(&a.0.grants).open(&phone.device, now(&a));
            let mut out = object(list(&a).await);
            out.insert(
                "grant".into(),
                json!({"idle_s": IDLE_S as u64, "max_s": MAX_S as u64}),
            );
            Ok(out)
        }
    });
    let a = area.clone();
    server.register_unary("pty.list", move |s: RpcSession, _p: Params| {
        let a = a.clone();
        async move {
            granted(&a, &s)?;
            Ok(object(list(&a).await))
        }
    });
    let a = area.clone();
    server.register_unary("pty.create", move |s: RpcSession, p: Params| {
        let a = a.clone();
        async move {
            let (phone, _, _) = granted(&a, &s)?;
            let cols = size_param(&p, "cols").unwrap_or(80).clamp(24, 300);
            let rows = size_param(&p, "rows").unwrap_or(28).clamp(10, 150);
            let cwd = p.get("cwd").and_then(Value::as_str);
            let command = p.get("command").and_then(Value::as_str);
            let started = a
                .start_phone(&phone.device, cwd, command, cols, rows)
                .map_err(|why| HandlerError::refusal("Refused", why.words()))?;
            Ok(object(json!({"session": a.summary(&started)})))
        }
    });
    let a = area.clone();
    server.register_unary("pty.input", move |s: RpcSession, p: Params| {
        let a = a.clone();
        async move {
            granted(&a, &s)?;
            let session = session_of(&a, &p)?;
            let data = p
                .get("data")
                .and_then(Value::as_str)
                .ok_or_else(|| bad("data is missing"))?;
            let mut bytes = B64
                .decode(data)
                .map_err(|_| bad("data must be standard base64"))?;
            let paste = p.get("paste").and_then(Value::as_bool) == Some(true);
            let submit = p.get("submit").and_then(Value::as_bool) == Some(true);
            if paste {
                bytes = paste_bytes(&session, &bytes);
            }
            let written = bytes.len();
            // in Auto Fit, typing on the phone gives the PTY the phone's size (trap 8)
            session.typed(false);
            session.write(Write::Bytes(bytes));
            if submit {
                session.write(Write::Pause(ENTER_AFTER_PASTE));
                session.write(Write::Bytes(b"\r".to_vec()));
            }
            Ok(object(json!({"written": written})))
        }
    });
    let a = area.clone();
    server.register_unary("pty.resize", move |s: RpcSession, p: Params| {
        let a = a.clone();
        async move {
            granted(&a, &s)?;
            let session = session_of(&a, &p)?;
            if let Some(policy) = p.get("policy").and_then(Value::as_str) {
                session.set_policy(Policy::parse(policy));
            }
            if let (Some(c), Some(r)) = (size_param(&p, "cols"), size_param(&p, "rows")) {
                let force = p.get("force").and_then(Value::as_bool) == Some(true);
                session.resize(c, r, false, force);
            }
            Ok(object(json!({"session": a.summary(&session)})))
        }
    });
    let a = area.clone();
    server.register_unary("pty.close", move |s: RpcSession, p: Params| {
        let a = a.clone();
        async move {
            granted(&a, &s)?;
            let id = p
                .get("id")
                .and_then(Value::as_str)
                .ok_or_else(|| bad("id is missing"))?;
            let closed = match a.get(id) {
                Some(session) => {
                    a.end(&session, By::Phone, None);
                    true
                }
                None => false,
            };
            Ok(object(json!({"closed": closed})))
        }
    });
    let a = area.clone();
    server.register_unary("pty.leave", move |s: RpcSession, _p: Params| {
        let a = a.clone();
        async move {
            if let Some(phone) = s.phone.as_ref() {
                lock(&a.0.grants).end(&phone.device);
            }
            Ok(object(json!({"ok": true})))
        }
    });
    let a = area.clone();
    server.register_stream(
        "pty.watch",
        move |s: RpcSession, _p: Params| -> Box<dyn EventStream> {
            let (tx, rx) = mpsc::channel(2);
            tokio::spawn(watch_list(a.clone(), s, tx));
            Box::new(rx)
        },
    );
    let a = area.clone();
    server.register_stream(
        "pty.attach",
        move |s: RpcSession, p: Params| -> Box<dyn EventStream> {
            let (tx, rx) = mpsc::channel(2);
            tokio::spawn(attach(a.clone(), s, p, tx));
            Box::new(rx)
        },
    );
}

/// A paste as the program asked for it: CRLF as LF, inside `ESC[200~ … ESC[201~` when it turned bracketed paste on
/// (trap 7), else as it is.
pub fn paste_bytes(session: &Session, bytes: &[u8]) -> Vec<u8> {
    let mut clean = Vec::with_capacity(bytes.len() + 12);
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'\r' && bytes.get(i + 1) == Some(&b'\n') {
            i += 1;
            continue;
        }
        clean.push(bytes[i]);
        i += 1;
    }
    if lock(&session.state).modes.modes.bracketed_paste {
        let mut out = b"\x1b[200~".to_vec();
        out.extend_from_slice(&clean);
        out.extend_from_slice(b"\x1b[201~");
        out
    } else {
        clean
    }
}

/// A phone's stream: counted for its grant and the inspector while it is open.
struct Open {
    area: Area,
    device: String,
}

impl Open {
    fn new(area: &Area, device: &str) -> Open {
        lock(&area.0.grants).stream(device, true, now(area));
        area.watching(true);
        Open {
            area: area.clone(),
            device: device.to_string(),
        }
    }
}

impl Drop for Open {
    fn drop(&mut self) {
        let t = now(&self.area);
        lock(&self.area.0.grants).stream(&self.device, false, t);
        self.area.watching(false);
    }
}

/// Sends one frame; false when the phone left.
async fn frame(tx: &mpsc::Sender<HandlerResult>, v: Value) -> bool {
    tx.send(Ok(object(v))).await.is_ok()
}

/// `pty.watch`: the list at once, then whenever it moves.
async fn watch_list(area: Area, s: RpcSession, tx: mpsc::Sender<HandlerResult>) {
    let (phone, mut revoked, left) = match granted(&area, &s) {
        Ok(g) => g,
        Err(e) => {
            let _ = tx.send(Err(e)).await;
            return;
        }
    };
    let _open = Open::new(&area, &phone.device);
    let mut changes = area.list_changes();
    let deadline = tokio::time::sleep(std::time::Duration::from_secs_f64(left.max(0.0)));
    tokio::pin!(deadline);
    let mut unwrapped = {
        let a = area.clone();
        tokio::task::spawn_blocking(move || {
            a.refresh();
            a.unwrapped()
        })
        .await
        .unwrap_or_default()
    };
    let mut last = Value::Null;
    let mut sent = tokio::time::Instant::now();
    loop {
        let mut v = area.list_with(&unwrapped);
        if v != last {
            last = v.clone();
            if let Value::Object(m) = &mut v {
                m.insert("type".into(), json!("list"));
            }
            if !frame(&tx, v).await {
                return;
            }
            sent = tokio::time::Instant::now();
        }
        tokio::select! {
            changed = changes.changed() => {
                if changed.is_err() {
                    return;
                }
            }
            _ = tokio::time::sleep(UNWRAPPED_EVERY) => {
                let a = area.clone();
                unwrapped = tokio::task::spawn_blocking(move || a.unwrapped()).await.unwrap_or_default();
                if sent.elapsed() >= TICK_EVERY {
                    if !frame(&tx, json!({"type": "tick"})).await {
                        return;
                    }
                    sent = tokio::time::Instant::now();
                }
            }
            _ = until_set(&mut revoked) => {
                let _ = tx.send(Err(no_grant())).await;
                return;
            }
            _ = &mut deadline => {
                lock(&area.0.grants).end(&phone.device);
                let _ = tx.send(Err(no_grant())).await;
                return;
            }
            _ = tx.closed() => return,
        }
    }
}

/// The replay from `from` to the ring's end at the time, in pieces, then `replayed`. The offset after it.
async fn replay(session: &Session, tx: &mpsc::Sender<HandlerResult>, max: usize) -> Option<u64> {
    let (mut at, end) = session.span();
    while at < end {
        match session.read(at, max.min((end - at) as usize)) {
            Read::Bytes(bytes, next) => {
                if !frame(
                    tx,
                    json!({"type": "output", "data": B64.encode(&bytes), "replay": true}),
                )
                .await
                {
                    return None;
                }
                at = next;
            }
            // the ring moved on while the replay was sent: start from what it keeps now
            Read::Behind(start) => at = start,
            Read::CaughtUp => break,
        }
    }
    if !frame(tx, json!({"type": "replayed"})).await {
        return None;
    }
    Some(at)
}

/// `pty.attach`: `attached`, the replay, then the session's output, its changes and its end.
async fn attach(area: Area, s: RpcSession, p: Params, tx: mpsc::Sender<HandlerResult>) {
    let (phone, mut revoked, left) = match granted(&area, &s) {
        Ok(g) => g,
        Err(e) => {
            let _ = tx.send(Err(e)).await;
            return;
        }
    };
    let session = match session_of(&area, &p) {
        Ok(x) => x,
        Err(e) => {
            let _ = tx.send(Err(e)).await;
            return;
        }
    };
    let max = if phone.tier.as_deref() == Some("shared_relay") {
        FRAME_SHARED
    } else {
        FRAME
    };
    let _open = Open::new(&area, &phone.device);
    lock(&session.state).phones += 1;
    session.touched();
    let _attached = Attached(session.clone());
    if let (Some(c), Some(r)) = (size_param(&p, "cols"), size_param(&p, "rows")) {
        session.resize(c, r, false, false);
    }
    let mut pulse = session.pulse();
    let deadline = tokio::time::sleep(std::time::Duration::from_secs_f64(left.max(0.0)));
    tokio::pin!(deadline);
    let mut meta = session.meta();
    if !frame(
        &tx,
        json!({"type": "attached", "session": area.summary(&session)}),
    )
    .await
    {
        return;
    }
    let Some(mut offset) = replay(&session, &tx, max).await else {
        return;
    };
    loop {
        // everything waiting, coalesced into frames of at most `max`
        loop {
            match session.read(offset, max) {
                Read::Bytes(bytes, next) => {
                    if !frame(&tx, json!({"type": "output", "data": B64.encode(&bytes)})).await {
                        return;
                    }
                    offset = next;
                }
                Read::CaughtUp => break,
                // further behind than the replay: the phone starts again from what is kept
                Read::Behind(_) => {
                    if !frame(&tx, json!({"type": "reset"})).await {
                        return;
                    }
                    match replay(&session, &tx, max).await {
                        Some(at) => offset = at,
                        None => return,
                    }
                }
            }
        }
        if session.meta() != meta {
            meta = session.meta();
            if !frame(
                &tx,
                json!({"type": "changed", "session": area.summary(&session)}),
            )
            .await
            {
                return;
            }
        }
        if let Some((by, code)) = session.ended() {
            if matches!(session.read(offset, 1), Read::CaughtUp) {
                let _ = frame(
                    &tx,
                    json!({"type": "exited", "code": code, "by": by.as_str()}),
                )
                .await;
                return;
            }
            continue;
        }
        tokio::select! {
            changed = pulse.changed() => {
                if changed.is_err() {
                    return;
                }
            }
            _ = tokio::time::sleep(TICK_EVERY) => {
                if !frame(&tx, json!({"type": "tick"})).await {
                    return;
                }
            }
            _ = until_set(&mut revoked) => {
                let _ = tx.send(Err(no_grant())).await;
                return;
            }
            _ = &mut deadline => {
                lock(&area.0.grants).end(&phone.device);
                let _ = tx.send(Err(no_grant())).await;
                return;
            }
            _ = tx.closed() => return,
        }
    }
}

/// A phone attached to a session, counted while its stream is open.
struct Attached(Arc<Session>);

impl Drop for Attached {
    fn drop(&mut self) {
        {
            let mut st = lock(&self.0.state);
            st.phones = st.phones.saturating_sub(1);
        }
        self.0.touched();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    // decision: PHN-857
    #[test]
    fn a_grant_lives_while_used_or_watched_and_never_past_its_twelve_hours() {
        let mut g = Grants::default();
        assert!(g.take("p1", 0.0).is_none(), "no open, no grant");
        g.open("p1", 100.0);
        assert!(g.take("p1", 100.0 + IDLE_S - 1.0).is_some());
        assert!(
            g.take("p1", 100.0 + 2.0 * IDLE_S - 2.0).is_some(),
            "each use starts the idle time again"
        );
        assert!(
            g.take("p1", 100.0 + 3.0 * IDLE_S).is_none(),
            "idle too long"
        );
        assert!(
            g.take("p1", 100.0 + 3.0 * IDLE_S).is_none(),
            "and it stays ended"
        );
        // a stream open keeps it however long nothing is called, up to the twelve hours
        g.open("p1", 1000.0);
        g.stream("p1", true, 1000.0);
        assert!(g.take("p1", 1000.0 + 4.0 * IDLE_S).is_some());
        assert!(
            g.take("p1", 1000.0 + MAX_S + 1.0).is_none(),
            "twelve hours at most"
        );
        // the lock (or pty.leave) ends it, and its streams hear so
        g.open("p2", 0.0);
        let (mut revoked, left) = g.take("p2", 1.0).unwrap();
        assert!((left - (MAX_S - 1.0)).abs() < 1e-6);
        g.end("p2");
        assert!(*revoked.borrow_and_update());
        assert!(g.take("p2", 2.0).is_none());
        // one phone's grant is never another's
        g.open("p3", 0.0);
        assert!(g.take("p4", 0.0).is_none());
    }
}
