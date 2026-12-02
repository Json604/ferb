//! Terminal sessions on the phone (kb HAND-730, PHN-857; T-1366): real PTYs in temporary folders, a stand-in shell
//! (`/bin/sh`, never the owner's login shell or dotfiles), the phone's `pty.*` calls on a real ferb-rpc server as a
//! phone session (the link's helper and the phone gate's own checks are ferb-rpc's, ferb-daemon's and ferb-link's
//! tests), the real `ferb pty-wrap` program in a PTY of the test's own (it holds its tab's session: the owner,
//! 2026-12-03), FERB's restart under it (a new area on the same socket, and the composed `ferbd daemon` stopped and
//! started), and the composed daemon for what reaches its journal and store. The process table is a stand-in's (the
//! unwrapped scan's filters are scan.rs's tests): no test reads this Mac's other processes.

mod support;

use std::ffi::OsString;
use std::os::fd::{AsFd, AsRawFd, OwnedFd};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use base64::engine::general_purpose::STANDARD as B64;
use base64::Engine;
use ferb_core::interfaces::{BoxFuture, Clock};
use ferb_core::pty::{Pair, ProcRow, Ptys, Start, Started};
use ferb_platform_macos::pty::MacPtys;
use ferb_rpc::phone_gate::{PhoneGate, PhoneSession, Refusal};
use ferb_rpc::server::HandlerResult;
use ferb_rpc::{Params, RunTokens, Server};
use ferbd::pty::session::Session;
use ferbd::pty::{self, env, Area, Parts, Shell};
use serde_json::{json, Value};
use tokio::io::unix::AsyncFd;
use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader, Interest};
use tokio::net::unix::{OwnedReadHalf, OwnedWriteHalf};
use tokio::net::UnixStream;

const WAIT: Duration = Duration::from_secs(10);
const FERB: &str = env!("CARGO_BIN_EXE_ferb");

// ---- the world: the area, a server with a phone session's entry, a clock, the journal -----------------------------

/// Monotonic seconds a test moves.
struct TestClock(Mutex<f64>);

impl Clock for TestClock {
    fn now(&self) -> ferb_core::when::DateTime {
        use chrono::TimeZone;
        chrono::FixedOffset::east_opt(0)
            .unwrap()
            .with_ymd_and_hms(2026, 12, 2, 10, 0, 0)
            .unwrap()
    }
    fn monotonic(&self) -> f64 {
        *self.0.lock().unwrap()
    }
    fn sleep_until(&self, _t: ferb_core::when::DateTime) -> BoxFuture<'_, ()> {
        Box::pin(async {})
    }
}

/// The Mac's PTYs, with a stand-in process table (one terminal opened before the hook).
struct Table(MacPtys);

impl Ptys for Table {
    fn open(&self, cols: u16, rows: u16) -> std::io::Result<Pair> {
        self.0.open(cols, rows)
    }
    fn spawn(&self, pair: Pair, what: &Start) -> std::io::Result<Started> {
        self.0.spawn(pair, what)
    }
    fn resize(&self, master: std::os::fd::BorrowedFd<'_>, cols: u16, rows: u16) {
        self.0.resize(master, cols, rows)
    }
    fn foreground_group(&self, pid: u32) -> Option<u32> {
        self.0.foreground_group(pid)
    }
    fn processes(&self) -> Vec<ProcRow> {
        let row = |pid, ppid, stat: &str, comm: &str, args: &str| ProcRow {
            pid,
            ppid,
            pgid: pid,
            tpgid: 90002,
            tty: if ppid == 1 {
                "??".into()
            } else {
                "ttys900".into()
            },
            stat: stat.into(),
            comm: comm.into(),
            args: args.into(),
        };
        vec![
            row(
                90000,
                1,
                "S",
                "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal",
                "Terminal",
            ),
            row(90001, 90000, "Ss", "-zsh", "-zsh"),
            row(90002, 90001, "S+", "claude", "claude --resume"),
        ]
    }
    fn cwd(&self, pid: u32) -> Option<String> {
        if pid >= 90000 {
            return Some("/Users/o/Desktop/FERB".into());
        }
        self.0.cwd(pid)
    }
}

/// Every phone is paired and every call admitted: the class checks are the phone gate's (its own tests).
#[derive(Clone, Default)]
struct OpenGate;

impl PhoneGate for OpenGate {
    fn open(&self, _device: &str, _session: &str) -> Result<(), Refusal> {
        Ok(())
    }
    fn admit(&self, _p: &PhoneSession, _m: &str, _params: &mut Params) -> Result<(), Refusal> {
        Ok(())
    }
    fn reply(&self, _p: &PhoneSession, _m: &str, result: HandlerResult) -> HandlerResult {
        result
    }
}

type Journal = Arc<Mutex<Vec<(String, Value)>>>;

struct World {
    _root: tempfile::TempDir,
    root: PathBuf,
    /// The owner's home (temporary).
    home: PathBuf,
    /// FERB's home (temporary): the wrap socket is in its run folder.
    ferb_home: PathBuf,
    area: Area,
    rpc: PathBuf,
    _server: Server,
    clock: Arc<TestClock>,
    journal: Journal,
}

fn shell() -> Shell {
    Shell {
        program: "/bin/sh".into(),
        args: vec![OsString::from("-i")],
    }
}

/// One start of FERB's terminal area on the homes' paths (the wrap socket in `ferb_home`), its calls on a server at
/// `rpc` for phones, its own journal.
async fn ferb(
    home: &Path,
    ferb_home: &Path,
    rpc: &Path,
    clock: Arc<TestClock>,
) -> (Area, Server, Journal) {
    let journal: Journal = Arc::default();
    let login_home = home.to_path_buf();
    let area = Area::new(Parts {
        ptys: Arc::new(Table(MacPtys)),
        clock,
        journal: {
            let j = journal.clone();
            Arc::new(move |k: &str, v: Value| j.lock().unwrap().push((k.to_string(), v)))
        },
        user_home: home.to_path_buf(),
        socket: ferb_home.join(pty::SOCKET),
        shell: Some(shell()),
        login: Arc::new(move || env::Login {
            home: login_home.clone().into_os_string(),
            user: "tester".into(),
            shell: "/bin/sh".into(),
            tmpdir: None,
            locale: Vec::new(),
            ssh_auth_sock: None,
        }),
        nofile: None,
    });
    let server = Server::new(
        rpc.to_path_buf(),
        Arc::new(RunTokens::new(Arc::new(ferb_rpc::SystemClock::default()))),
    );
    server.set_is_link(|_| true);
    server.set_phone_gate(OpenGate);
    pty::rpc::register(&server, &area);
    server.start().await.unwrap();
    (area, server, journal)
}

async fn world() -> World {
    let root_dir = support::root();
    let root = root_dir.path().to_path_buf();
    let home = root.join("user");
    let ferb_home = root.join("ferb");
    std::fs::create_dir_all(home.join("proj")).unwrap();
    std::fs::create_dir_all(ferb_home.join("run")).unwrap();
    let clock = Arc::new(TestClock(Mutex::new(1000.0)));
    let rpc = root.join("r.sock");
    let (area, server, journal) = ferb(&home, &ferb_home, &rpc, clock.clone()).await;
    World {
        _root: root_dir,
        root,
        home,
        ferb_home,
        area,
        rpc,
        _server: server,
        clock,
        journal,
    }
}

/// The wrap socket served for an area, until the task is aborted.
fn serve_wrap(area: &Area) -> tokio::task::JoinHandle<Result<(), String>> {
    let listener = pty::wrap::bind(area.socket()).unwrap();
    tokio::spawn(pty::wrap::serve(area.clone(), listener))
}

// ---- a phone session on the server, as the link's helper speaks for a phone -----------------------------------------

struct Phone {
    rd: BufReader<OwnedReadHalf>,
    wr: OwnedWriteHalf,
    id: i64,
}

#[derive(Debug)]
enum Frame {
    Event(Value),
    End,
    /// The error's code (its words are the phone's to show).
    Error(i64),
}

impl Phone {
    async fn connect(socket: &Path, device: &str) -> Phone {
        let s = UnixStream::connect(socket).await.unwrap();
        let (rd, wr) = s.into_split();
        let mut p = Phone {
            rd: BufReader::new(rd),
            wr,
            id: 0,
        };
        p.send(
            "auth.hello",
            json!({"role": "phone", "device": device, "session": format!("s-{device}")}),
        )
        .await;
        let v = p.line().await;
        assert!(v.get("result").is_some(), "the hello: {v}");
        p
    }

    async fn send(&mut self, method: &str, params: Value) {
        self.id += 1;
        let line = json!({"jsonrpc": "2.0", "id": self.id, "method": method, "params": params});
        self.wr
            .write_all(format!("{line}\n").as_bytes())
            .await
            .unwrap();
    }

    async fn line(&mut self) -> Value {
        let mut l = String::new();
        let n = tokio::time::timeout(WAIT, self.rd.read_line(&mut l))
            .await
            .expect("an answer in time")
            .unwrap();
        assert!(n > 0, "the server closed the connection");
        serde_json::from_str(&l).unwrap()
    }

    async fn call(&mut self, method: &str, params: Value) -> Result<Value, (i64, String)> {
        self.send(method, params).await;
        let v = self.line().await;
        match v.get("error") {
            Some(e) => Err((
                e["code"].as_i64().unwrap(),
                e["message"].as_str().unwrap_or_default().to_string(),
            )),
            None => Ok(v["result"].clone()),
        }
    }

    async fn next(&mut self) -> Frame {
        let v = self.line().await;
        if let Some(e) = v.get("error") {
            return Frame::Error(e["code"].as_i64().unwrap());
        }
        if v.get("result").is_some() {
            return Frame::End;
        }
        Frame::Event(v["params"].clone())
    }

    /// The next event frame (skipping `tick`), else a panic naming what came.
    async fn event(&mut self) -> Value {
        loop {
            match self.next().await {
                Frame::Event(e) if e["type"] == "tick" => {}
                Frame::Event(e) => return e,
                other => panic!("expected an event, got {other:?}"),
            }
        }
    }
}

fn b64(s: &[u8]) -> String {
    B64.encode(s)
}

fn contains(hay: &[u8], needle: &[u8]) -> bool {
    hay.windows(needle.len()).any(|w| w == needle)
}

/// Reads `pty.attach` frames until the output holds `marker`; the bytes seen (and whether each was replay).
async fn output_until(a: &mut Phone, seen: &mut Vec<u8>, marker: &[u8]) {
    let until = Instant::now() + WAIT;
    while !contains(seen, marker) {
        assert!(
            Instant::now() < until,
            "no {:?} in {:?}",
            String::from_utf8_lossy(marker),
            String::from_utf8_lossy(seen)
        );
        let e = a.event().await;
        if e["type"] == "output" {
            seen.extend(B64.decode(e["data"].as_str().unwrap()).unwrap());
        }
    }
}

async fn type_in(p: &mut Phone, id: &str, text: &[u8]) {
    let out = p
        .call("pty.input", json!({"id": id, "data": b64(text)}))
        .await
        .unwrap();
    assert_eq!(out["written"], json!(text.len()));
}

fn rows_of(j: &Journal, kind: &str) -> Vec<Value> {
    j.lock()
        .unwrap()
        .iter()
        .filter(|(k, _)| k == kind)
        .map(|(_, v)| v.clone())
        .collect()
}

fn alive(pid: u32) -> bool {
    // SAFETY: signal 0 only asks whether the pid exists.
    unsafe { libc::kill(pid as i32, 0) == 0 }
}

async fn gone(pid: u32) -> bool {
    let until = Instant::now() + Duration::from_secs(5);
    while Instant::now() < until {
        if !alive(pid) {
            return true;
        }
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    false
}

// ---- the phone's side ----------------------------------------------------------------------------------------------

/// A phone opens Terminal, starts a session in a folder with a first command, and types into it live; the bytes go
/// both ways as base64, any byte; the size is the phone's; nothing works before the open.
// decision: HAND-730
// decision: PHN-857
#[tokio::test(flavor = "multi_thread")]
async fn a_phone_opens_terminal_starts_a_session_and_types_into_it() {
    let w = world().await;
    let mut p = Phone::connect(&w.rpc, "p1").await;
    assert_eq!(p.call("pty.list", json!({})).await.unwrap_err().0, -32014);
    let opened = p.call("pty.open", json!({})).await.unwrap();
    assert_eq!(opened["sessions"], json!([]));
    assert_eq!(opened["grant"], json!({"idle_s": 300, "max_s": 43200}));
    // the banner's list: the terminal opened before the hook
    assert_eq!(opened["unwrapped"].as_array().unwrap().len(), 1, "{opened}");
    assert_eq!(opened["unwrapped"][0]["command"], "claude --resume");
    assert_eq!(opened["unwrapped"][0]["app"], "Terminal");
    let proj = w.home.join("proj");
    let created = p
        .call(
            "pty.create",
            json!({"cwd": proj.to_string_lossy(), "command": "echo created-$((6*7))", "cols": 80, "rows": 24}),
        )
        .await
        .unwrap();
    let s = &created["session"];
    let id = s["id"].as_str().unwrap().to_string();
    assert_eq!(s["started_by"], "phone");
    assert_eq!(s["cwd"], json!(proj.to_string_lossy()));
    assert_eq!(s["short_cwd"], "~/proj");
    assert_eq!(s["app"], Value::Null);
    let mut a = Phone::connect(&w.rpc, "p1").await;
    a.send("pty.attach", json!({"id": id, "cols": 70, "rows": 20}))
        .await;
    let first = a.event().await;
    assert_eq!(first["type"], "attached", "{first}");
    assert_eq!(first["session"]["id"], json!(id));
    let mut seen = Vec::new();
    output_until(&mut a, &mut seen, b"created-42").await;
    type_in(&mut p, &id, b"echo typed-$((2+3))\r").await;
    output_until(&mut a, &mut seen, b"typed-5").await;
    // any byte crosses (base64 both ways)
    type_in(&mut p, &id, b"printf 'A\\377\\376\\001B\\n'\r").await;
    output_until(&mut a, &mut seen, &[b'A', 0xff, 0xfe, 0x01, b'B']).await;
    // the PTY has the phone's size from the attach, then from its resize
    type_in(&mut p, &id, b"stty size\r").await;
    output_until(&mut a, &mut seen, b"20 70").await;
    let resized = p
        .call("pty.resize", json!({"id": id, "cols": 90, "rows": 30}))
        .await
        .unwrap();
    assert_eq!(
        (
            resized["session"]["cols"].as_u64(),
            resized["session"]["rows"].as_u64()
        ),
        (Some(90), Some(30))
    );
    type_in(&mut p, &id, b"stty size\r").await;
    output_until(&mut a, &mut seen, b"30 90").await;
    // the program's own terminal modes reach the phone (bracketed paste on, then off)
    type_in(&mut p, &id, b"printf '\\033[?2004h'\r").await;
    let until = Instant::now() + WAIT;
    loop {
        let e = a.event().await;
        if e["type"] == "changed" && e["session"]["bracketed_paste"] == true {
            break;
        }
        assert!(Instant::now() < until, "bracketed paste never seen");
    }
    let listed = p.call("pty.list", json!({})).await.unwrap();
    let row = &listed["sessions"][0];
    assert_eq!(row["id"], json!(id));
    assert_eq!(row["phones"], 1);
    assert_eq!(row["bracketed_paste"], true);
    let started = rows_of(&w.journal, "pty.started");
    assert_eq!(
        started,
        vec![json!({"id": id, "by": "phone", "device": "p1"})]
    );
    w.area.shutdown();
}

/// A phone that comes back gets the session's screen again: `attached`, the replay in pieces, `replayed`, then live
/// output.
// decision: HAND-730
#[tokio::test(flavor = "multi_thread")]
async fn a_reattached_phone_gets_the_replay_then_the_live_output() {
    let w = world().await;
    let mut p = Phone::connect(&w.rpc, "p1").await;
    p.call("pty.open", json!({})).await.unwrap();
    let id = p.call("pty.create", json!({})).await.unwrap()["session"]["id"]
        .as_str()
        .unwrap()
        .to_string();
    {
        let mut a = Phone::connect(&w.rpc, "p1").await;
        a.send("pty.attach", json!({"id": id})).await;
        assert_eq!(a.event().await["type"], "attached");
        type_in(&mut p, &id, b"echo before-$((40+2))\r").await;
        let mut seen = Vec::new();
        output_until(&mut a, &mut seen, b"before-42").await;
    } // the phone's stream goes (its link dropped)
    let mut b = Phone::connect(&w.rpc, "p1").await;
    b.send("pty.attach", json!({"id": id})).await;
    assert_eq!(b.event().await["type"], "attached");
    let mut replay = Vec::new();
    loop {
        let e = b.event().await;
        match e["type"].as_str().unwrap() {
            "output" => {
                assert_eq!(e["replay"], true, "{e}");
                replay.extend(B64.decode(e["data"].as_str().unwrap()).unwrap());
            }
            "replayed" => break,
            "changed" => {}
            other => panic!("{other}: {e}"),
        }
    }
    assert!(
        contains(&replay, b"before-42"),
        "{}",
        String::from_utf8_lossy(&replay)
    );
    type_in(&mut p, &id, b"echo after-$((1+1))\r").await;
    let mut seen = Vec::new();
    output_until(&mut b, &mut seen, b"after-2").await;
    w.area.shutdown();
}

/// Closing a session ends it at once: out of the list before the call returns, its phones told `exited`, its shell
/// gone, the journal told; a call for it after that is `not_found`.
// decision: HAND-730
#[tokio::test(flavor = "multi_thread")]
async fn a_closed_session_ends_at_once_and_is_never_listed() {
    let w = world().await;
    let mut p = Phone::connect(&w.rpc, "p1").await;
    p.call("pty.open", json!({})).await.unwrap();
    let id = p.call("pty.create", json!({})).await.unwrap()["session"]["id"]
        .as_str()
        .unwrap()
        .to_string();
    let pid = w.area.get(&id).unwrap().pid();
    assert!(alive(pid));
    let mut a = Phone::connect(&w.rpc, "p1").await;
    a.send("pty.attach", json!({"id": id})).await;
    assert_eq!(a.event().await["type"], "attached");
    assert_eq!(
        p.call("pty.close", json!({"id": id})).await.unwrap(),
        json!({"closed": true})
    );
    let listed = p.call("pty.list", json!({})).await.unwrap();
    assert_eq!(listed["sessions"], json!([]), "never listed once ended");
    let until = Instant::now() + WAIT;
    let exited = loop {
        let e = a.event().await;
        if e["type"] == "exited" {
            break e;
        }
        assert!(Instant::now() < until);
    };
    assert_eq!(exited["by"], "phone");
    assert!(matches!(a.next().await, Frame::End));
    assert!(gone(pid).await, "the shell is gone");
    assert_eq!(
        rows_of(&w.journal, "pty.ended"),
        vec![json!({"id": id, "by": "phone", "device": "p1"})]
    );
    let refused = p
        .call("pty.input", json!({"id": id, "data": b64(b"x")}))
        .await
        .unwrap_err();
    assert_eq!(refused.0, -32018);
    assert_eq!(
        p.call("pty.close", json!({"id": id})).await.unwrap(),
        json!({"closed": false})
    );
}

/// The grant `pty.open` gives ends with the phone's lock (its streams too), after five idle minutes with no stream
/// open, and on `pty.leave`; an open stream keeps it; one phone's grant is never another's.
// decision: PHN-857
#[tokio::test(flavor = "multi_thread")]
async fn the_grant_ends_with_the_lock_the_idle_time_and_the_leave() {
    let w = world().await;
    let mut p = Phone::connect(&w.rpc, "p1").await;
    let mut other = Phone::connect(&w.rpc, "p2").await;
    p.call("pty.open", json!({})).await.unwrap();
    assert_eq!(
        other.call("pty.list", json!({})).await.unwrap_err().0,
        -32014
    );
    let id = p.call("pty.create", json!({})).await.unwrap()["session"]["id"]
        .as_str()
        .unwrap()
        .to_string();
    let mut a = Phone::connect(&w.rpc, "p1").await;
    a.send("pty.attach", json!({"id": id})).await;
    assert_eq!(a.event().await["type"], "attached");
    // the lock: the stream ends with the refusal, and every call after it
    w.area.phone_locked("p1");
    let until = Instant::now() + WAIT;
    loop {
        match a.next().await {
            Frame::Error(code) => {
                assert_eq!(code, -32014);
                break;
            }
            Frame::Event(_) => assert!(Instant::now() < until),
            Frame::End => panic!("ended without the refusal"),
        }
    }
    assert_eq!(p.call("pty.list", json!({})).await.unwrap_err().0, -32014);
    // idle: five minutes with no call and no stream
    p.call("pty.open", json!({})).await.unwrap();
    *w.clock.0.lock().unwrap() += 299.0;
    p.call("pty.list", json!({})).await.unwrap();
    *w.clock.0.lock().unwrap() += 301.0;
    assert_eq!(p.call("pty.list", json!({})).await.unwrap_err().0, -32014);
    // an open stream keeps it however long nothing is called
    p.call("pty.open", json!({})).await.unwrap();
    let mut watch = Phone::connect(&w.rpc, "p1").await;
    watch.send("pty.watch", json!({})).await;
    let list = watch.event().await;
    assert_eq!(list["type"], "list");
    assert_eq!(list["sessions"][0]["id"], json!(id));
    *w.clock.0.lock().unwrap() += 1000.0;
    p.call("pty.list", json!({})).await.unwrap();
    // the phone left Terminal
    p.call("pty.leave", json!({})).await.unwrap();
    assert_eq!(p.call("pty.list", json!({})).await.unwrap_err().0, -32014);
    w.area.shutdown();
}

// ---- a Mac tab, through the real `ferb pty-wrap` ---------------------------------------------------------------------

/// A program in a PTY of the test's own: its master, read and written as a terminal app does.
struct Outer {
    io: AsyncFd<OwnedFd>,
    child: tokio::process::Child,
    seen: Vec<u8>,
}

impl Outer {
    fn start(program: &str, args: &[&str], cwd: &Path, env: &[(&str, &str)]) -> Outer {
        let started = MacPtys
            .start(&Start {
                program: program.into(),
                args: args.iter().map(OsString::from).collect(),
                cwd: cwd.to_path_buf(),
                env: env
                    .iter()
                    .map(|(k, v)| (OsString::from(k), OsString::from(v)))
                    .collect(),
                cols: 100,
                rows: 30,
                nofile: None,
            })
            .unwrap();
        // SAFETY: the AsyncFd owns the master for as long as it is registered.
        let io = unsafe {
            AsyncFd::register_with_interest(started.master, Interest::READABLE | Interest::WRITABLE)
        }
        .unwrap();
        Outer {
            io,
            child: started.child,
            seen: Vec::new(),
        }
    }

    async fn write(&self, bytes: &[u8]) {
        let mut at = 0;
        while at < bytes.len() {
            let mut g = self.io.writable().await.unwrap();
            if let Ok(Ok(n)) = g.try_io(|fd| {
                // SAFETY: write from our own buffer to the live master.
                let n = unsafe {
                    libc::write(
                        fd.get_ref().as_raw_fd(),
                        bytes[at..].as_ptr().cast(),
                        bytes.len() - at,
                    )
                };
                if n < 0 {
                    Err(std::io::Error::last_os_error())
                } else {
                    Ok(n as usize)
                }
            }) {
                at += n;
            }
        }
    }

    /// Reads one chunk (at most until `end`); false when the other side is gone or the time is up.
    async fn read_some(&mut self, end: tokio::time::Instant) -> bool {
        let mut buf = [0u8; 4096];
        let ready = tokio::time::timeout_at(end, self.io.readable()).await;
        let Ok(Ok(mut g)) = ready else { return false };
        match g.try_io(|fd| {
            // SAFETY: read into our own buffer from the live master.
            let n =
                unsafe { libc::read(fd.get_ref().as_raw_fd(), buf.as_mut_ptr().cast(), buf.len()) };
            if n < 0 {
                Err(std::io::Error::last_os_error())
            } else {
                Ok(n as usize)
            }
        }) {
            Ok(Ok(0)) | Ok(Err(_)) => false,
            Ok(Ok(n)) => {
                self.seen.extend_from_slice(&buf[..n]);
                true
            }
            Err(_) => true,
        }
    }

    /// Reads until `marker` was seen after `from` (an offset in what was seen), at most `secs`.
    async fn until_from(&mut self, from: usize, marker: &[u8], secs: u64) -> bool {
        let end = tokio::time::Instant::now() + Duration::from_secs(secs);
        while !contains(&self.seen[from.min(self.seen.len())..], marker) {
            if !self.read_some(end).await {
                return contains(&self.seen[from.min(self.seen.len())..], marker);
            }
        }
        true
    }

    /// Reads until `marker` was seen, at most `secs`.
    async fn until(&mut self, marker: &[u8], secs: u64) -> bool {
        self.until_from(0, marker, secs).await
    }

    /// The tab's window, as its terminal app sets it (the program in it gets SIGWINCH).
    fn resize(&self, cols: u16, rows: u16) {
        MacPtys.resize(self.io.get_ref().as_fd(), cols, rows);
    }

    /// Types `stty size` in the tab until the shell says `want` ("rows cols"), at most ten seconds: a size FERB gives
    /// back reaches the PTY a moment after the keys that asked for it.
    async fn size_becomes(&mut self, want: &str) -> bool {
        let end = Instant::now() + WAIT;
        while Instant::now() < end {
            let from = self.seen.len();
            self.write(b"stty size\r").await;
            if self.until_from(from, want.as_bytes(), 1).await {
                return true;
            }
        }
        false
    }

    /// Reads on (as a terminal app does) until the program ends, at most `secs`: its exit status.
    async fn ended(&mut self, secs: u64) -> Option<std::process::ExitStatus> {
        let end = tokio::time::Instant::now() + Duration::from_secs(secs);
        loop {
            tokio::select! {
                status = self.child.wait() => return status.ok(),
                more = Outer::read_on(&self.io, &mut self.seen, end) => {
                    if !more {
                        return tokio::time::timeout_at(end, self.child.wait())
                            .await
                            .ok()
                            .and_then(|s| s.ok());
                    }
                }
            }
        }
    }

    async fn read_on(io: &AsyncFd<OwnedFd>, seen: &mut Vec<u8>, end: tokio::time::Instant) -> bool {
        let mut buf = [0u8; 4096];
        let Ok(Ok(mut g)) = tokio::time::timeout_at(end, io.readable()).await else {
            return false;
        };
        match g.try_io(|fd| {
            // SAFETY: read into our own buffer from the live master.
            let n =
                unsafe { libc::read(fd.get_ref().as_raw_fd(), buf.as_mut_ptr().cast(), buf.len()) };
            if n < 0 {
                Err(std::io::Error::last_os_error())
            } else {
                Ok(n as usize)
            }
        }) {
            Ok(Ok(0)) | Ok(Err(_)) => false,
            Ok(Ok(n)) => {
                seen.extend_from_slice(&buf[..n]);
                true
            }
            Err(_) => true,
        }
    }
}

/// A shell script that says it ran as the plain fallback, with what it was given.
fn fallback_shell(dir: &Path) -> PathBuf {
    let p = dir.join("fallback-shell");
    std::fs::write(
        &p,
        "#!/bin/sh\necho \"bypassed=$FERB_PTY_BYPASS args=$*\"\nsleep 2\n",
    )
    .unwrap();
    use std::os::unix::fs::PermissionsExt;
    std::fs::set_permissions(&p, std::fs::Permissions::from_mode(0o755)).unwrap();
    p
}

/// The tab's session once its shell started (the area lists it with its shell).
async fn tab_session(area: &Area) -> Arc<Session> {
    let until = Instant::now() + WAIT;
    loop {
        if let Some(s) = area
            .live()
            .into_iter()
            .find(|s| s.mac_attached() && s.pid() > 0)
        {
            return s;
        }
        assert!(Instant::now() < until, "no session for the tab");
        tokio::time::sleep(Duration::from_millis(20)).await;
    }
}

/// A Mac tab running `ferb pty-wrap` is a session the tab holds (the owner, 2026-12-03: "The tab holds it"): its
/// shell is the wrapper's child, so the tab app's, with the tab's environment without FERB's; its keys and output pass
/// through the wrapper; its window size reaches the PTY; a phone attaches, types and fits it to itself, and the Mac's
/// typing gives the Mac's size back (Auto Fit); closing the tab ends the session at once, and its shell.
// decision: HAND-730
#[tokio::test(flavor = "multi_thread")]
async fn a_mac_tab_holds_its_session_a_phone_attaches_and_closing_the_tab_ends_it_at_once() {
    let w = world().await;
    let _serving = serve_wrap(&w.area);
    let proj = w.home.join("proj");
    let home = w.home.to_string_lossy().into_owned();
    let fh = w.ferb_home.to_string_lossy().into_owned();
    let mut tab = Outer::start(
        FERB,
        &["pty-wrap"],
        &proj,
        &[
            ("HOME", home.as_str()),
            ("FERB_HOME", fh.as_str()),
            ("SHELL", "/bin/sh"),
            ("TERM_PROGRAM", "vscode"),
            ("PATH", "/usr/bin:/bin"),
            ("TERM", "xterm-256color"),
            ("TAB_OWN", "kept"),
        ],
    );
    let s = tab_session(&w.area).await;
    let shell = s.pid();
    // the tab holds it: its shell is the wrapper's child, not FERB's
    assert_eq!(
        ferb_platform_macos::pty::parent_pid(shell),
        tab.child.id(),
        "the shell's parent"
    );
    let summary = w.area.summary(&s);
    assert_eq!(summary["started_by"], "mac");
    assert_eq!(summary["app"], "VS Code");
    assert_eq!(summary["mac_attached"], true);
    assert_eq!(
        summary["cwd"],
        json!(proj.canonicalize().unwrap().to_string_lossy())
    );
    assert_eq!(
        rows_of(&w.journal, "pty.started"),
        vec![json!({"id": s.id, "by": "mac"})]
    );
    tab.write(b"echo wrapped-$((1+1))\r").await;
    assert!(
        tab.until(b"wrapped-2", 10).await,
        "{}",
        String::from_utf8_lossy(&tab.seen)
    );
    // the tab's own environment, without FERB's, with the session's marker
    tab.write(b"echo \"own=$TAB_OWN fh=${FERB_HOME:-none} sid=$FERB_SESSION_ID term=$TERM\"\r")
        .await;
    let want = format!("own=kept fh=none sid={} term=xterm-256color", s.id);
    assert!(
        tab.until(want.as_bytes(), 10).await,
        "{}",
        String::from_utf8_lossy(&tab.seen)
    );
    // the tab's window is the PTY's, and a new one reaches it
    assert!(tab.size_becomes("30 100").await, "the tab's first size");
    tab.resize(110, 33);
    assert!(tab.size_becomes("33 110").await, "the tab's new size");
    // a phone attaches with its size (Auto Fit: the PTY takes it); the replay holds what the tab showed
    let mut p = Phone::connect(&w.rpc, "p1").await;
    p.call("pty.open", json!({})).await.unwrap();
    let mut a = Phone::connect(&w.rpc, "p1").await;
    a.send("pty.attach", json!({"id": s.id, "cols": 60, "rows": 20}))
        .await;
    assert_eq!(a.event().await["type"], "attached");
    let mut seen = Vec::new();
    output_until(&mut a, &mut seen, b"wrapped-2").await;
    // the phone's typing shows in the tab, at the phone's size
    type_in(&mut p, &s.id, b"echo from-phone-$((3*3)); stty size\r").await;
    assert!(tab.until(b"from-phone-9", 10).await);
    output_until(&mut a, &mut seen, b"20 60").await;
    // the Mac types: the Mac's size comes back
    assert!(
        tab.size_becomes("33 110").await,
        "the Mac's size after its typing"
    );
    // the tab closes as a terminal app closes one: its side of the PTY goes (the kernel hangs the wrapper up); the
    // session ends at once, and its shell
    let Outer { io, child, .. } = tab;
    let mut tab_child = child;
    drop(io);
    let until = Instant::now() + Duration::from_secs(2);
    while !w.area.live().is_empty() {
        assert!(Instant::now() < until, "the session outlived its tab");
        tokio::time::sleep(Duration::from_millis(10)).await;
    }
    assert!(gone(shell).await, "the tab's shell is gone");
    assert_eq!(
        rows_of(&w.journal, "pty.ended"),
        vec![json!({"id": s.id, "by": "mac"})]
    );
    let _ = tab_child.wait().await;
    let until = Instant::now() + WAIT;
    loop {
        let e = a.event().await;
        if e["type"] == "exited" {
            assert_eq!(e["by"], "mac");
            break;
        }
        assert!(Instant::now() < until);
    }
}

/// The wrapper ended by SIGTERM (or SIGHUP) while its tab is still read: raw mode back, the wrapper gone, the session
/// ended at once with it, its shell hung up.
// decision: HAND-730
#[tokio::test(flavor = "multi_thread")]
async fn a_wrapper_ended_by_a_signal_ends_its_session_at_once() {
    let w = world().await;
    let _serving = serve_wrap(&w.area);
    let fh = w.ferb_home.to_string_lossy().into_owned();
    let mut tab = Outer::start(
        FERB,
        &["pty-wrap"],
        &w.home,
        &[
            ("HOME", w.home.to_str().unwrap()),
            ("FERB_HOME", fh.as_str()),
            ("SHELL", "/bin/sh"),
            ("PATH", "/usr/bin:/bin"),
        ],
    );
    let s = tab_session(&w.area).await;
    let shell = s.pid();
    tab.write(b"echo up-$((4+4))\r").await;
    assert!(tab.until(b"up-8", 10).await);
    let wrapper = tab.child.id().unwrap();
    // SAFETY: SIGTERM to the wrapper this test started.
    unsafe { libc::kill(wrapper as i32, libc::SIGTERM) };
    // the tab is still read (a terminal app keeps reading its side)
    let status = tab.ended(10).await.expect("the wrapper ends");
    assert_eq!(status.code(), Some(0), "{status:?}");
    let until = Instant::now() + Duration::from_secs(2);
    while !w.area.live().is_empty() {
        assert!(Instant::now() < until, "the session outlived its wrapper");
        tokio::time::sleep(Duration::from_millis(10)).await;
    }
    assert!(gone(shell).await);
    assert_eq!(
        rows_of(&w.journal, "pty.ended"),
        vec![json!({"id": s.id, "by": "mac"})]
    );
}

/// A phone closing a Mac tab's session ends it: out of the list at once, the tab's wrapper hangs its shell up and
/// ends (the tab shows its process ended), the journal says the phone closed it.
// decision: HAND-730
#[tokio::test(flavor = "multi_thread")]
async fn a_phone_closing_a_tab_s_session_hangs_up_its_shell_and_ends_the_tab() {
    let w = world().await;
    let _serving = serve_wrap(&w.area);
    let fh = w.ferb_home.to_string_lossy().into_owned();
    let mut tab = Outer::start(
        FERB,
        &["pty-wrap"],
        &w.home,
        &[
            ("HOME", w.home.to_str().unwrap()),
            ("FERB_HOME", fh.as_str()),
            ("SHELL", "/bin/sh"),
            ("PATH", "/usr/bin:/bin"),
        ],
    );
    let s = tab_session(&w.area).await;
    let shell = s.pid();
    tab.write(b"echo up-$((4+5))\r").await;
    assert!(tab.until(b"up-9", 10).await);
    let mut p = Phone::connect(&w.rpc, "p1").await;
    p.call("pty.open", json!({})).await.unwrap();
    assert_eq!(
        p.call("pty.close", json!({"id": s.id})).await.unwrap(),
        json!({"closed": true})
    );
    assert!(w.area.live().is_empty(), "out of the list at once");
    let status = tab.ended(10).await.expect("the wrapper ends");
    assert!(status.code().is_some(), "{status:?}");
    assert!(gone(shell).await, "the tab's shell is hung up");
    assert_eq!(
        rows_of(&w.journal, "pty.ended"),
        vec![json!({"id": s.id, "by": "phone"})]
    );
}

/// A Mac tab's session lives through FERB's restart (the owner, 2026-12-03: "The tab holds it"). FERB stops: the tab
/// goes on as before (its shell, keys and output; the PTY back at the tab's own size from the phone's), while a
/// phone's session ends with FERB. FERB's next start gets the tab back under the same id with its replay (from before
/// and while FERB was away); a phone attaches and types into it; closing the tab then ends it at once.
// decision: HAND-730
#[tokio::test(flavor = "multi_thread")]
async fn a_tab_s_session_lives_through_ferb_s_restart_and_joins_its_next_start() {
    let w = world().await;
    let serving = serve_wrap(&w.area);
    let fh = w.ferb_home.to_string_lossy().into_owned();
    let mut tab = Outer::start(
        FERB,
        &["pty-wrap"],
        &w.home,
        &[
            ("HOME", w.home.to_str().unwrap()),
            ("FERB_HOME", fh.as_str()),
            ("SHELL", "/bin/sh"),
            ("PATH", "/usr/bin:/bin"),
        ],
    );
    let s = tab_session(&w.area).await;
    let (id, shell, created) = (s.id.clone(), s.pid(), s.created_ms);
    tab.write(b"echo before-$((2+2))\r").await;
    assert!(tab.until(b"before-4", 10).await);
    // a phone fits the tab's PTY to itself, and starts a session of its own
    let mut p = Phone::connect(&w.rpc, "p1").await;
    p.call("pty.open", json!({})).await.unwrap();
    p.call("pty.resize", json!({"id": id, "cols": 60, "rows": 20}))
        .await
        .unwrap();
    type_in(&mut p, &id, b"stty size\r").await;
    assert!(tab.until(b"20 60", 10).await, "the phone's size");
    let phone_id = p.call("pty.create", json!({})).await.unwrap()["session"]["id"]
        .as_str()
        .unwrap()
        .to_string();
    let phone_shell = w.area.get(&phone_id).unwrap().pid();
    // FERB stops
    w.area.shutdown();
    serving.abort();
    assert_eq!(
        rows_of(&w.journal, "pty.ended"),
        vec![json!({"id": phone_id, "by": "ferb", "device": "p1"})],
        "only the phone's session ends with FERB"
    );
    assert!(gone(phone_shell).await, "the phone's session's shell");
    // the tab goes on: the PTY back at its own size, its shell, keys and output
    assert!(
        tab.size_becomes("30 100").await,
        "the tab's own size while FERB is away"
    );
    tab.write(b"echo during-$((3+3))\r").await;
    assert!(tab.until(b"during-6", 10).await);
    assert!(alive(shell));
    // FERB's next start (a new area on the same socket): the tab joins it under the same id, with its replay
    let rpc2 = w.root.join("r2.sock");
    let (area2, _server2, journal2) = ferb(&w.home, &w.ferb_home, &rpc2, w.clock.clone()).await;
    let _serving2 = serve_wrap(&area2);
    let until = Instant::now() + Duration::from_secs(15);
    let s2 = loop {
        if let Some(s2) = area2.get(&id) {
            break s2;
        }
        assert!(
            Instant::now() < until,
            "the tab never joined FERB's next start"
        );
        tokio::time::sleep(Duration::from_millis(20)).await;
    };
    assert_eq!(s2.pid(), shell);
    assert_eq!(s2.created_ms, created);
    assert_eq!(
        rows_of(&journal2, "pty.rejoined"),
        vec![json!({"id": id, "by": "mac"})]
    );
    assert!(rows_of(&journal2, "pty.started").is_empty());
    let summary = area2.summary(&s2);
    assert_eq!(
        (summary["cols"].as_u64(), summary["rows"].as_u64()),
        (Some(100), Some(30))
    );
    // a phone on the next start: the replay holds what the tab showed before FERB stopped and while it was away
    let mut p2 = Phone::connect(&rpc2, "p1").await;
    p2.call("pty.open", json!({})).await.unwrap();
    let mut a = Phone::connect(&rpc2, "p1").await;
    a.send("pty.attach", json!({"id": id})).await;
    assert_eq!(a.event().await["type"], "attached");
    let mut seen = Vec::new();
    output_until(&mut a, &mut seen, b"during-6").await;
    assert!(
        contains(&seen, b"before-4"),
        "{}",
        String::from_utf8_lossy(&seen)
    );
    type_in(&mut p2, &id, b"echo after-$((4*4))\r").await;
    assert!(tab.until(b"after-16", 10).await);
    output_until(&mut a, &mut seen, b"after-16").await;
    // closing the tab ends it at once
    let Outer { io, child, .. } = tab;
    let mut tab_child = child;
    drop(io);
    let until = Instant::now() + Duration::from_secs(2);
    while area2.get(&id).is_some() {
        assert!(Instant::now() < until, "the session outlived its tab");
        tokio::time::sleep(Duration::from_millis(10)).await;
    }
    assert_eq!(
        rows_of(&journal2, "pty.ended"),
        vec![json!({"id": id, "by": "mac"})]
    );
    assert!(gone(shell).await);
    let _ = tab_child.wait().await;
}

/// The next line from a tab (a stand-in FERB's reading).
async fn tab_line(rd: &mut BufReader<OwnedReadHalf>) -> pty::wrap::FromTab {
    loop {
        let l = tokio::time::timeout(WAIT, pty::wrap::read_line(rd))
            .await
            .expect("a line in time")
            .unwrap()
            .expect("a line");
        if let Some(f) = pty::wrap::FromTab::parse(&l) {
            return f;
        }
    }
}

/// The tab's side of joining again, against a stand-in FERB on the socket: after FERB goes away the wrapper joins
/// again under the same id, with its shell, start time, PTY and replay; told `close` (a phone closed the session while
/// the tab was away), it hangs its shell up and ends.
// decision: HAND-730
#[tokio::test(flavor = "multi_thread")]
async fn a_tab_joining_again_brings_its_replay_and_ends_when_told_close() {
    use pty::wrap::{line, FromTab, ToTab};
    let w = world().await;
    let listener = pty::wrap::bind(w.area.socket()).unwrap();
    let fh = w.ferb_home.to_string_lossy().into_owned();
    let mut tab = Outer::start(
        FERB,
        &["pty-wrap"],
        &w.home,
        &[
            ("HOME", w.home.to_str().unwrap()),
            ("FERB_HOME", fh.as_str()),
            ("SHELL", "/bin/sh"),
            ("PATH", "/usr/bin:/bin"),
        ],
    );
    // FERB's first start: the hello, `attached`, the shell's start
    let (first, _) = tokio::time::timeout(WAIT, listener.accept())
        .await
        .unwrap()
        .unwrap();
    let (rd, mut wr) = first.into_split();
    let mut rd = BufReader::new(rd);
    let FromTab::Hello(h) = tab_line(&mut rd).await else {
        panic!("a hello first")
    };
    assert!(!h.rejoin);
    wr.write_all(&line(&ToTab::Attached { id: h.id.clone() }.json()))
        .await
        .unwrap();
    let pid = loop {
        if let FromTab::Started { pid } = tab_line(&mut rd).await {
            break pid;
        }
    };
    tab.write(b"echo here-$((1+6))\r").await;
    assert!(tab.until(b"here-7", 10).await);
    // FERB goes away; the tab joins its next start
    drop(rd);
    drop(wr);
    let (second, _) = tokio::time::timeout(Duration::from_secs(15), listener.accept())
        .await
        .expect("the tab joins again")
        .unwrap();
    let (rd, mut wr) = second.into_split();
    let mut rd = BufReader::new(rd);
    let FromTab::Hello(again) = tab_line(&mut rd).await else {
        panic!("a hello first")
    };
    assert!(again.rejoin);
    assert_eq!(
        (
            again.id.as_str(),
            again.pid,
            again.created_ms,
            again.pty.as_str()
        ),
        (h.id.as_str(), pid, h.created_ms, h.pty.as_str())
    );
    assert!(
        contains(&again.replay, b"here-7"),
        "{}",
        String::from_utf8_lossy(&again.replay)
    );
    // told `close`: it hangs its shell up and ends
    wr.write_all(&line(&ToTab::Close.json())).await.unwrap();
    let status = tab.ended(10).await.expect("the wrapper ends");
    assert!(status.code().is_some(), "{status:?}");
    assert!(gone(pid).await, "the shell is hung up");
}

/// FERB remembers a Mac tab's session a phone closed: a tab that joins again with its id (its `close` lost with its
/// connection) is told `close`, and the session never comes back to the list.
// decision: HAND-730
#[tokio::test(flavor = "multi_thread")]
async fn a_tab_session_a_phone_closed_is_never_joined_again() {
    use pty::wrap::{line, read_line, FromTab, Hello, ToTab};
    let w = world().await;
    let _serving = serve_wrap(&w.area);
    let id = "a1b2c3d4e5f6";
    let hello = |rejoin: bool| {
        FromTab::Hello(Box::new(Hello {
            id: id.into(),
            pty: "/dev/ttys999".into(),
            cwd: w.home.to_string_lossy().into_owned(),
            cols: 80,
            rows: 24,
            created_ms: 1,
            rejoin,
            ..Hello::default()
        }))
    };
    // a stand-in tab: its hello, and FERB's answer
    async fn say(
        sock: &Path,
        first: &FromTab,
    ) -> (BufReader<OwnedReadHalf>, OwnedWriteHalf, Option<ToTab>) {
        let s = UnixStream::connect(sock).await.unwrap();
        let (rd, mut wr) = s.into_split();
        let mut rd = BufReader::new(rd);
        wr.write_all(&line(&first.json())).await.unwrap();
        let l = tokio::time::timeout(WAIT, read_line(&mut rd))
            .await
            .unwrap()
            .unwrap()
            .unwrap();
        (rd, wr, ToTab::parse(&l))
    }
    let sock = w.area.socket().to_path_buf();
    let (mut rd, wr, answer) = say(&sock, &hello(false)).await;
    assert_eq!(answer, Some(ToTab::Attached { id: id.into() }));
    let mut p = Phone::connect(&w.rpc, "p1").await;
    p.call("pty.open", json!({})).await.unwrap();
    assert_eq!(
        p.call("pty.close", json!({"id": id})).await.unwrap(),
        json!({"closed": true})
    );
    // the tab is told `close`; it never hears it (the connection goes)
    let l = tokio::time::timeout(WAIT, read_line(&mut rd))
        .await
        .unwrap()
        .unwrap()
        .unwrap();
    assert_eq!(ToTab::parse(&l), Some(ToTab::Close));
    drop(rd);
    drop(wr);
    // joining again: told `close`, never listed again
    let (_rd, _wr, again) = say(&sock, &hello(true)).await;
    assert_eq!(again, Some(ToTab::Close));
    assert!(w.area.get(id).is_none());
    assert!(rows_of(&w.journal, "pty.rejoined").is_empty());
    assert_eq!(
        rows_of(&w.journal, "pty.ended"),
        vec![json!({"id": id, "by": "phone"})]
    );
}

/// FERB's service can't be reached: the tab gets its plain login shell at once, marked so the hook leaves it alone.
// decision: HAND-730
#[tokio::test(flavor = "multi_thread")]
async fn a_tab_gets_a_plain_shell_at_once_when_ferb_isn_t_there() {
    let w = world().await; // no wrap socket served
    let fallback = fallback_shell(&w.root);
    let fh = w.ferb_home.to_string_lossy().into_owned();
    let began = Instant::now();
    let mut tab = Outer::start(
        FERB,
        &["pty-wrap"],
        &w.home,
        &[
            ("HOME", w.home.to_str().unwrap()),
            ("FERB_HOME", fh.as_str()),
            ("SHELL", fallback.to_str().unwrap()),
            ("PATH", "/usr/bin:/bin"),
        ],
    );
    assert!(
        tab.until(b"bypassed=1 args=-il", 10).await,
        "{}",
        String::from_utf8_lossy(&tab.seen)
    );
    assert!(
        began.elapsed() < Duration::from_secs(2),
        "{:?}",
        began.elapsed()
    );
    assert!(w.area.live().is_empty());
}

/// A tab that is already a session never wraps again: by its marker, and by its terminal when the marker was cleared
/// (`env -i`); either way a plain shell, and no second session.
// decision: HAND-730
#[tokio::test(flavor = "multi_thread")]
async fn a_session_s_own_terminal_is_never_wrapped_again() {
    let w = world().await;
    let _serving = serve_wrap(&w.area);
    let fallback = fallback_shell(&w.root);
    let fh = w.ferb_home.to_string_lossy().into_owned();
    // by the marker
    let mut marked = Outer::start(
        FERB,
        &["pty-wrap"],
        &w.home,
        &[
            ("HOME", w.home.to_str().unwrap()),
            ("FERB_HOME", fh.as_str()),
            ("SHELL", fallback.to_str().unwrap()),
            ("FERB_SESSION_ID", "abc"),
        ],
    );
    assert!(marked.until(b"bypassed=1 args=-il", 10).await);
    assert!(w.area.live().is_empty());
    // by the terminal: `ferb pty-wrap` run on a session's own terminal, its marker gone
    let mut p = Phone::connect(&w.rpc, "p1").await;
    p.call("pty.open", json!({})).await.unwrap();
    let id = p.call("pty.create", json!({})).await.unwrap()["session"]["id"]
        .as_str()
        .unwrap()
        .to_string();
    let s = w.area.get(&id).unwrap();
    let mut a = Phone::connect(&w.rpc, "p1").await;
    a.send("pty.attach", json!({"id": id})).await;
    assert_eq!(a.event().await["type"], "attached");
    let open = |write: bool| {
        std::fs::OpenOptions::new()
            .read(!write)
            .write(write)
            .open(&s.tty)
            .unwrap()
    };
    let mut nested = std::process::Command::new(FERB)
        .arg("pty-wrap")
        .env_clear()
        .env("HOME", &w.home)
        .env("FERB_HOME", &w.ferb_home)
        .env("SHELL", &fallback)
        .stdin(open(false))
        .stdout(open(true))
        .stderr(open(true))
        .spawn()
        .unwrap();
    let mut seen = Vec::new();
    output_until(&mut a, &mut seen, b"bypassed=1 args=-il").await;
    assert_eq!(w.area.live().len(), 1, "no second session");
    let _ = nested.wait();
    w.area.shutdown();
}

/// `ferb setup terminal-sessions on|status|off` (FERB.app's switch) on a temporary home: the block at the top naming
/// this program, then the file byte for byte as it was.
// decision: HAND-730
#[test]
fn the_switch_adds_the_hook_and_takes_exactly_it_away() {
    let dir = support::root();
    let rc = dir.path().join(".zshrc");
    let original = b"# mine\nexport PATH=\"$HOME/bin:$PATH\"\n";
    std::fs::write(&rc, original).unwrap();
    let run = |action: &str| -> Value {
        let out = std::process::Command::new(FERB)
            .args(["setup", "terminal-sessions", action])
            .env_clear()
            .env("HOME", dir.path())
            .env("PATH", "/usr/bin:/bin")
            .output()
            .unwrap();
        assert!(
            out.status.success(),
            "{action}: {}",
            String::from_utf8_lossy(&out.stdout)
        );
        serde_json::from_slice(&out.stdout).unwrap()
    };
    assert_eq!(run("status")["installed"], false);
    let on = run("on");
    assert_eq!(
        (on["installed"].as_bool(), on["changed"].as_bool()),
        (Some(true), Some(true))
    );
    let text = std::fs::read_to_string(&rc).unwrap();
    let program = std::fs::canonicalize(FERB).unwrap();
    let block = ferb_device::zshrc_hook::block(&program);
    assert!(text.starts_with(&block), "{text}");
    assert!(text.ends_with(std::str::from_utf8(original).unwrap()));
    assert_eq!(run("status")["installed"], true);
    assert_eq!(run("off")["changed"], true);
    assert_eq!(std::fs::read(&rc).unwrap(), original);
}

// ---- the composed daemon: its restart under a live tab, and what reaches its journal and store ----------------------

/// Waits until the composed daemon's journal has a row of `kind`.
fn journal_has(run: &support::Run, kind: &str, secs: u64) {
    let until = Instant::now() + Duration::from_secs(secs);
    let quoted = format!("\"{kind}\"");
    while !run.table("journal").to_string().contains(&quoted) {
        assert!(Instant::now() < until, "no {kind} in the journal");
        std::thread::sleep(Duration::from_millis(100));
    }
}

/// A Mac tab's session through the composed `ferbd daemon`, which goes through FERB's own stop and start while the
/// tab lives: the tab's shell goes on while FERB is away and joins its next start; the journal gets that the session
/// started, joined again and ended, by which side; and not one byte of what was typed or shown reaches FERB's database
/// or any file in its home, the owner's or the test's folder.
// decision: PHN-857
// decision: HAND-730
#[tokio::test(flavor = "multi_thread")]
async fn a_tab_lives_through_ferb_s_restart_and_no_byte_of_it_reaches_the_journal_the_store_or_a_file(
) {
    use tokio::task::block_in_place;
    let tmp = support::root();
    let mut run = block_in_place(|| {
        support::Run::start(
            tmp.path(),
            "01",
            json!({"terminal_shell": "/bin/sh", "terminal_args": ["-i"]}),
        )
    });
    let sock = run.home.join(pty::SOCKET);
    let until = Instant::now() + WAIT;
    while std::os::unix::net::UnixStream::connect(&sock).is_err() {
        assert!(Instant::now() < until, "no wrap socket");
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    let user = run.user.to_string_lossy().into_owned();
    let fh = run.home.to_string_lossy().into_owned();
    let mut tab = Outer::start(
        FERB,
        &["pty-wrap"],
        &run.user,
        &[
            ("HOME", user.as_str()),
            ("FERB_HOME", fh.as_str()),
            ("SHELL", "/bin/sh"),
            ("PATH", "/usr/bin:/bin"),
        ],
    );
    block_in_place(|| journal_has(&run, "pty.started", 10));
    tab.write(b"echo MARK-$((7*6))-PRIVATE\r").await;
    assert!(
        tab.until(b"MARK-42-PRIVATE", 10).await,
        "{}",
        String::from_utf8_lossy(&tab.seen)
    );
    // FERB's own stop, then its start, under the live tab
    block_in_place(|| run.stop());
    tab.write(b"echo ALIVE-$((5*5))-PRIVATE\r").await;
    assert!(
        tab.until(b"ALIVE-25-PRIVATE", 10).await,
        "the tab's shell outlives FERB: {}",
        String::from_utf8_lossy(&tab.seen)
    );
    block_in_place(|| run.spawn());
    block_in_place(|| journal_has(&run, "pty.rejoined", 20));
    tab.write(b"echo AFTER-$((8*8))-PRIVATE\r").await;
    assert!(tab.until(b"AFTER-64-PRIVATE", 10).await);
    // the tab closes: its session ends at once
    let Outer { io, child, .. } = tab;
    let mut tab_child = child;
    drop(io);
    block_in_place(|| journal_has(&run, "pty.ended", 10));
    let _ = tab_child.wait().await;
    block_in_place(|| run.stop());
    let db = rusqlite::Connection::open(run.home.join("ferb.db")).unwrap();
    let kinds: Vec<(String, String)> = db
        .prepare("SELECT kind, data_json FROM journal WHERE kind LIKE 'pty.%' ORDER BY seq")
        .unwrap()
        .query_map([], |r| Ok((r.get(0)?, r.get(1)?)))
        .unwrap()
        .collect::<Result<_, _>>()
        .unwrap();
    let names: Vec<&str> = kinds.iter().map(|(k, _)| k.as_str()).collect();
    assert_eq!(
        names,
        ["pty.started", "pty.rejoined", "pty.ended"],
        "{kinds:?}"
    );
    let rows: Vec<Value> = kinds
        .iter()
        .map(|(_, d)| serde_json::from_str(d).unwrap())
        .collect();
    for row in &rows {
        assert_eq!(row["id"], rows[0]["id"], "one session: {kinds:?}");
        assert_eq!(row["by"], "mac");
        assert_eq!(row.as_object().unwrap().len(), 2, "id and by only: {row}");
    }
    let marks: [&[u8]; 6] = [
        b"MARK-42",
        b"MARK-$((7*6))",
        b"ALIVE-25",
        b"ALIVE-$((5*5))",
        b"AFTER-64",
        b"AFTER-$((8*8))",
    ];
    // every table, every column: nothing typed or shown
    let tables: Vec<String> = db
        .prepare("SELECT name FROM sqlite_master WHERE type = 'table'")
        .unwrap()
        .query_map([], |r| r.get(0))
        .unwrap()
        .collect::<Result<_, _>>()
        .unwrap();
    for t in tables {
        let mut q = db.prepare(&format!("SELECT * FROM \"{t}\"")).unwrap();
        let n = q.column_count();
        let mut rows = q.query([]).unwrap();
        while let Some(r) = rows.next().unwrap() {
            for i in 0..n {
                let cell: Option<Vec<u8>> = match r.get_ref(i).unwrap() {
                    rusqlite::types::ValueRef::Text(b) | rusqlite::types::ValueRef::Blob(b) => {
                        Some(b.to_vec())
                    }
                    _ => None,
                };
                if let Some(b) = cell {
                    for m in marks {
                        assert!(!contains(&b, m), "in {t}");
                    }
                }
            }
        }
    }
    // and no file in FERB's home, the owner's or the test's folder (logs, state) holds it
    fn walk(dir: &Path, out: &mut Vec<PathBuf>) {
        for e in std::fs::read_dir(dir).into_iter().flatten().flatten() {
            let p = e.path();
            if p.is_dir() {
                walk(&p, out);
            } else {
                out.push(p);
            }
        }
    }
    let mut files = Vec::new();
    walk(tmp.path(), &mut files);
    assert!(files.iter().any(|f| f.starts_with(&run.home)));
    // (the owner's own shell keeps its history in his home, as in any terminal: `/bin/sh` writes ~/.bash_history when
    // it is hung up; that is his shell's, not FERB's)
    let history = run.user.join(".bash_history");
    for f in files.into_iter().filter(|f| *f != history) {
        if let Ok(b) = std::fs::read(&f) {
            for m in marks {
                assert!(!contains(&b, m), "{}", f.display());
            }
        }
    }
}
