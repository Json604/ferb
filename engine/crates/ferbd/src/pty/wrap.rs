//! The wrap socket (`<FERB home>/run/pty.sock`): how a Mac tab's `ferb pty-wrap`, which holds its tab's PTY and shell
//! (the owner, 2026-12-03: "The tab holds it"), joins FERB's service as one terminal session (rshd.rs
//! `handle_unix_client`, its `Wrap` branch, turned around). Newline-delimited JSON, the owner's processes only (peer
//! uid), the socket itself owner-only. It offers no list, attach or input to another session: a local program can
//! only bring its own (FERB's AI can't reach a session through it; its commands' sandbox refuses every Unix socket
//! anyway).
//!
//! The tab says `hello` first ([`VERSION`]): its session's id (its own, kept for its life), its terminal and its PTY's,
//! folder, window size, app and start time; when it joins FERB's next start (`rejoin`), also its shell, fit, modes and
//! replay. FERB answers `attached`, `error` (a first hello refused: the tab opens a plain shell instead, trap 2; one
//! joining again tries later) or `close` (a phone closed the session while the tab was away: the tab ends). Then:
//! - the tab: `started {pid}` (its shell, once), `output {data, reset?}` (everything its PTY printed, in order; `reset`:
//!   FERB fell further behind than the replay and this is the tab's whole replay), `size {cols, rows}` (its own
//!   window), `typed` (its keys while the PTY isn't at its size: in Auto Fit the Mac's size comes back), `exited
//!   {code}` (its shell ended);
//! - FERB: `input {data}` (a phone's keys), `resize {cols, rows}` (the size the PTY takes, trap 8), `policy {policy}`
//!   (the fit, which the tab brings to its next join), `close` (a phone closed the session: the tab ends).
//!
//! Bytes are standard base64. Either side leaves out a line it doesn't know.
//!
//! The tab's connection is its session here: when it ends (the tab closed, `Cmd+W`, VS Code's trash icon) the session
//! ends at once and leaves the list (the experiment's 0 ms fix, HAND-730: "also it shows closed sessions too, why??").
//! When FERB stops, the connections just close: the tabs carry on and join FERB's next start.

use std::os::unix::fs::PermissionsExt;
use std::path::Path;
use std::sync::Arc;
use std::time::Duration;

use base64::engine::general_purpose::STANDARD as B64;
use base64::Engine;
use serde_json::{json, Value};
use tokio::io::{AsyncBufReadExt, AsyncReadExt, AsyncWriteExt, BufReader};
use tokio::net::unix::{OwnedReadHalf, OwnedWriteHalf};
use tokio::net::{UnixListener, UnixStream};
use tokio::sync::mpsc;

use super::session::{until_set, By, Session};
use super::{Area, Refused};

/// The wrap socket's version: a tab says it in its hello.
pub const VERSION: u64 = 1;
/// The longest line either side sends (a hello carries the tab's replay).
pub const LINE_MAX: u64 = 4 * 1024 * 1024;
/// How long a new connection may take to say its hello.
pub const HELLO_WAIT: Duration = Duration::from_secs(5);
/// Raw bytes per output line from the tab (a local socket: larger than a phone's frames).
pub const TAB_FRAME: usize = 64 * 1024;
/// After a phone closed a tab's session, how long its tab may take to end before FERB lets its connection go (the
/// tab's hang-up takes at most about two seconds; one that joins again later is told `close` once more).
pub const CLOSE_WAIT: Duration = Duration::from_secs(5);

/// What the tab says first.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Hello {
    /// The session's id: the tab's own, the same at every join.
    pub id: String,
    /// The tab's own terminal (`ttyname` of its standard input).
    pub tty: String,
    /// The tab's PTY: the session's terminal.
    pub pty: String,
    pub cwd: String,
    /// The tab's window.
    pub cols: u16,
    pub rows: u16,
    pub app: Option<String>,
    pub created_ms: i64,
    /// Joining FERB's next start (FERB restarted under it).
    pub rejoin: bool,
    /// Its shell (on a rejoin; 0 before it started).
    pub pid: u32,
    pub policy: Option<String>,
    pub alternate_screen: bool,
    pub bracketed_paste: bool,
    /// What the tab showed (on a rejoin).
    pub replay: Vec<u8>,
}

/// One line from the tab.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum FromTab {
    Hello(Box<Hello>),
    Started { pid: u32 },
    Output { data: Vec<u8>, reset: bool },
    Size { cols: u16, rows: u16 },
    Typed,
    Exited { code: Option<i32> },
}

/// One line to the tab.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum ToTab {
    Attached { id: String },
    Error { message: String },
    Input { data: Vec<u8> },
    Resize { cols: u16, rows: u16 },
    Policy { policy: String },
    Close,
}

fn text(v: &Value, key: &str) -> String {
    v[key].as_str().unwrap_or_default().to_string()
}

fn size(v: &Value, key: &str) -> u16 {
    v[key]
        .as_u64()
        .map_or(0, |n| n.min(u64::from(u16::MAX)) as u16)
}

fn bytes(v: &Value, key: &str) -> Option<Vec<u8>> {
    B64.decode(v[key].as_str().unwrap_or_default()).ok()
}

impl FromTab {
    pub fn json(&self) -> Value {
        match self {
            FromTab::Hello(h) => json!({
                "type": "hello", "v": VERSION, "id": h.id, "tty": h.tty, "pty": h.pty, "cwd": h.cwd,
                "cols": h.cols, "rows": h.rows, "app": h.app, "created_ms": h.created_ms, "rejoin": h.rejoin,
                "pid": h.pid, "policy": h.policy, "alternate_screen": h.alternate_screen,
                "bracketed_paste": h.bracketed_paste, "replay": B64.encode(&h.replay),
            }),
            FromTab::Started { pid } => json!({"type": "started", "pid": pid}),
            FromTab::Output { data, reset } => {
                if *reset {
                    json!({"type": "output", "data": B64.encode(data), "reset": true})
                } else {
                    json!({"type": "output", "data": B64.encode(data)})
                }
            }
            FromTab::Size { cols, rows } => json!({"type": "size", "cols": cols, "rows": rows}),
            FromTab::Typed => json!({"type": "typed"}),
            FromTab::Exited { code } => json!({"type": "exited", "code": code}),
        }
    }

    pub fn parse(line: &[u8]) -> Option<FromTab> {
        let v: Value = serde_json::from_slice(line).ok()?;
        match v["type"].as_str()? {
            "hello" => Some(FromTab::Hello(Box::new(Hello {
                id: text(&v, "id"),
                tty: text(&v, "tty"),
                pty: text(&v, "pty"),
                cwd: text(&v, "cwd"),
                cols: size(&v, "cols"),
                rows: size(&v, "rows"),
                app: v["app"].as_str().map(str::to_string),
                created_ms: v["created_ms"].as_i64().unwrap_or(0),
                rejoin: v["rejoin"].as_bool() == Some(true),
                pid: v["pid"]
                    .as_u64()
                    .and_then(|p| u32::try_from(p).ok())
                    .unwrap_or(0),
                policy: v["policy"].as_str().map(str::to_string),
                alternate_screen: v["alternate_screen"].as_bool() == Some(true),
                bracketed_paste: v["bracketed_paste"].as_bool() == Some(true),
                replay: bytes(&v, "replay")?,
            }))),
            "started" => Some(FromTab::Started {
                pid: u32::try_from(v["pid"].as_u64()?).ok()?,
            }),
            "output" => Some(FromTab::Output {
                data: bytes(&v, "data")?,
                reset: v["reset"].as_bool() == Some(true),
            }),
            "size" => Some(FromTab::Size {
                cols: size(&v, "cols"),
                rows: size(&v, "rows"),
            }),
            "typed" => Some(FromTab::Typed),
            "exited" => Some(FromTab::Exited {
                code: v["code"].as_i64().and_then(|c| i32::try_from(c).ok()),
            }),
            _ => None,
        }
    }
}

impl ToTab {
    pub fn json(&self) -> Value {
        match self {
            ToTab::Attached { id } => json!({"type": "attached", "id": id}),
            ToTab::Error { message } => json!({"type": "error", "message": message}),
            ToTab::Input { data } => json!({"type": "input", "data": B64.encode(data)}),
            ToTab::Resize { cols, rows } => json!({"type": "resize", "cols": cols, "rows": rows}),
            ToTab::Policy { policy } => json!({"type": "policy", "policy": policy}),
            ToTab::Close => json!({"type": "close"}),
        }
    }

    pub fn parse(line: &[u8]) -> Option<ToTab> {
        let v: Value = serde_json::from_slice(line).ok()?;
        match v["type"].as_str()? {
            "attached" => Some(ToTab::Attached { id: text(&v, "id") }),
            "error" => Some(ToTab::Error {
                message: text(&v, "message"),
            }),
            "input" => Some(ToTab::Input {
                data: bytes(&v, "data")?,
            }),
            "resize" => Some(ToTab::Resize {
                cols: size(&v, "cols"),
                rows: size(&v, "rows"),
            }),
            "policy" => Some(ToTab::Policy {
                policy: text(&v, "policy"),
            }),
            "close" => Some(ToTab::Close),
            _ => None,
        }
    }
}

/// A line of JSON, newline-terminated.
pub fn line(v: &Value) -> Vec<u8> {
    let mut out = serde_json::to_vec(v).unwrap_or_default();
    out.push(b'\n');
    out
}

/// One line of at most [`LINE_MAX`] bytes (without its newline); None at the end.
pub async fn read_line<R: tokio::io::AsyncBufRead + Unpin>(
    r: &mut R,
) -> std::io::Result<Option<Vec<u8>>> {
    let mut buf = Vec::new();
    let n = (&mut *r).take(LINE_MAX).read_until(b'\n', &mut buf).await?;
    if n == 0 {
        return Ok(None);
    }
    if buf.last() != Some(&b'\n') && n as u64 >= LINE_MAX {
        return Err(std::io::Error::other("a line too long"));
    }
    if buf.last() == Some(&b'\n') {
        buf.pop();
    }
    Ok(Some(buf))
}

/// Reads the other side's lines into `tx`, in order, until its end (or a line too long); a line it doesn't know is
/// left out. Its own task: a line is never cut by another wait (`read_until` is not cancel-safe).
pub async fn read_frames<F>(rd: OwnedReadHalf, tx: mpsc::Sender<F>, parse: fn(&[u8]) -> Option<F>) {
    let mut rd = BufReader::new(rd);
    while let Ok(Some(l)) = read_line(&mut rd).await {
        if let Some(f) = parse(&l) {
            if tx.send(f).await.is_err() {
                return;
            }
        }
    }
}

/// Binds the socket afresh (a stale one from an earlier run is removed), owner-only.
pub fn bind(path: &Path) -> std::io::Result<UnixListener> {
    if let Some(dir) = path.parent() {
        std::fs::create_dir_all(dir)?;
    }
    match std::fs::remove_file(path) {
        Ok(()) => {}
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => {}
        Err(e) => return Err(e),
    }
    let listener = UnixListener::bind(path)?;
    std::fs::set_permissions(path, std::fs::Permissions::from_mode(0o600))?;
    Ok(listener)
}

/// Accepts Mac tabs until the listener fails.
pub async fn serve(area: Area, listener: UnixListener) -> Result<(), String> {
    // SAFETY: getuid takes nothing and can't fail.
    let me = unsafe { libc::getuid() };
    loop {
        let (stream, _) = listener.accept().await.map_err(|e| e.to_string())?;
        let cred = stream.peer_cred().ok();
        if cred.map(|c| c.uid()) != Some(me) {
            continue; // only the owner's own programs
        }
        let pid = cred
            .and_then(|c| c.pid())
            .and_then(|p| u32::try_from(p).ok());
        tokio::spawn(connection(area.clone(), stream, pid));
    }
}

async fn send(wr: &mut OwnedWriteHalf, msg: &ToTab) -> bool {
    wr.write_all(&line(&msg.json())).await.is_ok()
}

/// One tab's connection: its session for as long as it is connected.
async fn connection(area: Area, stream: UnixStream, peer: Option<u32>) {
    let (rd, mut wr) = stream.into_split();
    let (frames, mut from_tab) = mpsc::channel(64);
    let reader = tokio::spawn(read_frames(rd, frames, FromTab::parse));
    let _reader = AbortOnDrop(reader);
    let hello = match tokio::time::timeout(HELLO_WAIT, from_tab.recv()).await {
        Ok(Some(FromTab::Hello(h))) => *h,
        _ => return,
    };
    let (to_tab, mut to_tab_rx) = mpsc::unbounded_channel();
    let s = match area.join_tab(hello, peer, to_tab) {
        Ok(s) => s,
        // a phone closed it while the tab was away (its `close` lost with the connection): the tab ends now
        Err(Refused::Closed) => {
            let _ = send(&mut wr, &ToTab::Close).await;
            return;
        }
        Err(why) => {
            let _ = send(
                &mut wr,
                &ToTab::Error {
                    message: why.words(),
                },
            )
            .await;
            return;
        }
    };
    if !send(&mut wr, &ToTab::Attached { id: s.id.clone() }).await {
        if !area.stopping() {
            area.end(&s, By::Mac, None);
        }
        return;
    }
    let mut stopping = area.stopping_watch();
    let mut closing = s.closing();
    let mut let_go: Option<tokio::time::Instant> = None;
    loop {
        tokio::select! {
            f = from_tab.recv() => match f {
                Some(f) => from(&area, &s, f),
                // the tab's connection ended
                None => break,
            },
            m = to_tab_rx.recv() => match m {
                Some(m) => {
                    if !send(&mut wr, &m).await {
                        break;
                    }
                }
                None => break,
            },
            // FERB stops: the tab carries on alone and joins FERB's next start
            _ = until_set(&mut stopping) => return,
            // ended here (a phone closed it): the tab gets a moment to go
            _ = until_set(&mut closing), if let_go.is_none() => {
                let_go = Some(tokio::time::Instant::now() + CLOSE_WAIT);
            }
            _ = tokio::time::sleep_until(let_go.unwrap_or_else(tokio::time::Instant::now)), if let_go.is_some() => break,
        }
    }
    // the tab went (closed, or its wrapper ended): its session ends at once (no change when it already ended)
    if !area.stopping() {
        area.end(&s, By::Mac, None);
    }
}

/// What the tab said, to its session.
fn from(area: &Area, s: &Arc<Session>, f: FromTab) {
    match f {
        FromTab::Output { data, reset } => {
            if reset {
                s.reseed(&data);
            } else {
                s.output(&data);
            }
        }
        FromTab::Started { pid } => {
            s.set_pid(pid);
            s.touched();
        }
        FromTab::Size { cols, rows } => s.resize(cols, rows, true, false),
        // in Auto Fit, typing on the Mac gives the PTY the Mac's size back
        FromTab::Typed => s.typed(true),
        FromTab::Exited { code } => area.end(s, By::Shell, code),
        FromTab::Hello(_) => {}
    }
}

/// A task aborted when this is dropped.
pub struct AbortOnDrop(pub tokio::task::JoinHandle<()>);

impl Drop for AbortOnDrop {
    fn drop(&mut self) {
        self.0.abort();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_tab_s_lines_round_trip() {
        let hello = FromTab::Hello(Box::new(Hello {
            id: "3f9a1c2b7d4e".into(),
            tty: "/dev/ttys004".into(),
            pty: "/dev/ttys012".into(),
            cwd: "/Users/o".into(),
            cols: 120,
            rows: 40,
            app: Some("VS Code".into()),
            created_ms: 1_764_652_800_000,
            rejoin: true,
            pid: 4242,
            policy: Some("phone".into()),
            alternate_screen: true,
            bracketed_paste: false,
            replay: b"\x1b[?1049hscreen \xe2\x95\xad".to_vec(),
        }));
        let text = line(&hello.json());
        assert!(text.ends_with(b"\n"));
        assert_eq!(FromTab::parse(&text[..text.len() - 1]).unwrap(), hello);
        let v: serde_json::Value = serde_json::from_slice(&text).unwrap();
        assert_eq!(
            (v["type"].as_str(), v["v"].as_u64()),
            (Some("hello"), Some(1))
        );
        for f in [
            FromTab::Started { pid: 7 },
            FromTab::Output {
                data: vec![0, 0xff, b'\n'],
                reset: false,
            },
            FromTab::Output {
                data: b"all".to_vec(),
                reset: true,
            },
            FromTab::Size {
                cols: 100,
                rows: 30,
            },
            FromTab::Typed,
            FromTab::Exited { code: Some(3) },
            FromTab::Exited { code: None },
        ] {
            assert_eq!(FromTab::parse(&line(&f.json())).unwrap(), f);
        }
        for t in [
            ToTab::Attached { id: "abc".into() },
            ToTab::Error {
                message: "no".into(),
            },
            ToTab::Input {
                data: b"\x03ls\r".to_vec(),
            },
            ToTab::Resize { cols: 57, rows: 42 },
            ToTab::Policy {
                policy: "mac".into(),
            },
            ToTab::Close,
        ] {
            assert_eq!(ToTab::parse(&line(&t.json())).unwrap(), t);
        }
        assert_eq!(
            ToTab::parse(br#"{"type":"input","data":"aGk="}"#),
            Some(ToTab::Input {
                data: b"hi".to_vec()
            })
        );
        // what a side doesn't know is left out
        assert_eq!(FromTab::parse(br#"{"type":"nope"}"#), None);
        assert_eq!(ToTab::parse(br#"{"type":"exited","code":1}"#), None);
        assert_eq!(FromTab::parse(br#"{"type":"output","data":"%%"}"#), None);
    }

    #[tokio::test]
    async fn a_line_longer_than_the_most_is_refused() {
        let mut ok = BufReader::new(&b"one\ntwo"[..]);
        assert_eq!(read_line(&mut ok).await.unwrap(), Some(b"one".to_vec()));
        assert_eq!(read_line(&mut ok).await.unwrap(), Some(b"two".to_vec()));
        assert_eq!(read_line(&mut ok).await.unwrap(), None);
        let long = vec![b'x'; LINE_MAX as usize + 10];
        let mut r = BufReader::new(&long[..]);
        assert!(read_line(&mut r).await.is_err());
    }
}
