//! RUN-494 (the owner's ORCH-764): a Codex app-server started ahead of the front door's next message. A spare is
//! taken only for exactly the call's settings, while FERB's sign-in is the one it copied and before the idle limit;
//! the run that takes it is today's run (the same token file, written at the take and read by the MCP server only
//! when the thread starts; the same thread, turn, timing and clean-up); one is started again after each such start;
//! the idle limit and the daemon's stop end it. And the pinned version is checked once per binary for every runtime
//! sharing one set of caches (the daemon's). An in-process fake app-server on tokio's paused clock: no model, no
//! network, no real time.

mod support;

use std::collections::{BTreeMap, BTreeSet};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use ferb_core::types::{Identity, ModelRequest, RuntimeEventKind as K, Task, TaskRole};
use ferb_runtimes::codex::spare::Spares;
use ferb_runtimes::codex::{self, Caches, CodexRuntime, Host, Mode};
use ferb_runtimes::process::{BoxFuture, Child, ProcControl, Spawn, Spawner};
use ferb_runtimes::run::{Adapter, Started};
use serde_json::{json, Value};
use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader, DuplexStream};
use tokio::sync::watch;

const MODEL: &str = "test-model";
const TRACE: &str =
    "TRACE {\"tools\":[{\"type\":\"function\",\"name\":\"mcp__ferb.memory_read\"}]}\n";

// ---------------------------------------------------------------------------------------------------------------
// the fake app-server
// ---------------------------------------------------------------------------------------------------------------

/// What the fake does with `initialize`.
#[derive(Clone, Copy, PartialEq)]
enum Init {
    Answer,
    /// Answered, then a request of its own to FERB (kept by a spare for the run that takes it).
    AnswerAndAsk,
}

/// One fake program: what it was given, what it read, and what it saw when its thread started.
struct App {
    argv: Vec<String>,
    env: BTreeMap<String, String>,
    lines: Mutex<Vec<Value>>,
    /// The run token file's content (or "<none>") when `thread/start` or `thread/resume` came.
    token_at_thread: Mutex<Vec<String>>,
    /// The rollout files in its Codex home when its thread was resumed, each with its line count.
    rollouts_at_resume: Mutex<Vec<Vec<(String, usize)>>>,
    out: tokio::sync::Mutex<Option<DuplexStream>>,
    err: tokio::sync::Mutex<Option<DuplexStream>>,
    status: watch::Sender<Option<i32>>,
    init: Init,
}

impl App {
    fn methods(&self) -> Vec<String> {
        self.lines
            .lock()
            .unwrap()
            .iter()
            .map(|l| l["method"].as_str().unwrap_or_default().to_string())
            .collect()
    }

    fn ended(&self) -> Option<i32> {
        *self.status.borrow()
    }

    fn end(&self, code: i32) {
        if self.status.borrow().is_some() {
            return;
        }
        if let Ok(mut o) = self.out.try_lock() {
            o.take();
        }
        if let Ok(mut e) = self.err.try_lock() {
            e.take();
        }
        self.status.send_replace(Some(code));
    }

    /// FERB_RUN_TOKEN_FILE from its MCP server's settings on the command line.
    fn token_file(&self) -> Option<PathBuf> {
        let env = self
            .argv
            .iter()
            .find(|a| a.starts_with("mcp_servers.ferb.env="))?;
        let at = env.find("FERB_RUN_TOKEN_FILE=\"")? + "FERB_RUN_TOKEN_FILE=\"".len();
        let end = env[at..].find('"')?;
        Some(PathBuf::from(&env[at..at + end]))
    }

    fn home(&self) -> PathBuf {
        PathBuf::from(&self.env["CODEX_HOME"])
    }

    async fn out(&self, v: Value) {
        let mut o = self.out.lock().await;
        if let Some(w) = o.as_mut() {
            let _ = w
                .write_all(format!("{}\n", ferb_py::json::dumps(&v)).as_bytes())
                .await;
        }
    }

    async fn err(&self, text: &str) {
        let mut e = self.err.lock().await;
        if let Some(w) = e.as_mut() {
            let _ = w.write_all(text.as_bytes()).await;
        }
    }

    fn note_token(&self) {
        let seen = self
            .token_file()
            .and_then(|p| std::fs::read_to_string(p).ok())
            .unwrap_or_else(|| "<none>".into());
        self.token_at_thread.lock().unwrap().push(seen);
    }

    async fn receive(&self, msg: Value) {
        self.lines.lock().unwrap().push(msg.clone());
        let id = msg.get("id").cloned().unwrap_or(Value::Null);
        let thread = |id: &Value, ephemeral: bool| {
            json!({"thread": {"id": id, "ephemeral": ephemeral}, "model": MODEL, "modelProvider": "ferb_chatgpt",
                "approvalPolicy": "never", "sandbox": {"type": "readOnly", "networkAccess": false},
                "instructionSources": []})
        };
        match msg["method"].as_str().unwrap_or_default() {
            "initialize" => {
                self.out(json!({"id": id, "result": {"userAgent": "fake"}}))
                    .await;
                if self.init == Init::AnswerAndAsk {
                    self.out(
                        json!({"id": 99, "method": "item/tool/requestUserInput", "params": {}}),
                    )
                    .await;
                }
            }
            "thread/resume" => {
                self.note_token();
                let folder = self.home().join("sessions/2026/01/01");
                let mut found: Vec<(String, usize)> = std::fs::read_dir(&folder)
                    .map(|rd| {
                        rd.filter_map(Result::ok)
                            .map(|e| {
                                let text = std::fs::read_to_string(e.path()).unwrap_or_default();
                                (
                                    e.file_name().to_string_lossy().to_string(),
                                    text.lines().count(),
                                )
                            })
                            .collect()
                    })
                    .unwrap_or_default();
                found.sort();
                self.rollouts_at_resume.lock().unwrap().push(found);
                let tid = msg["params"]["threadId"].clone();
                self.out(json!({"id": id, "result": thread(&tid, false)}))
                    .await;
            }
            "thread/start" => {
                self.note_token();
                self.out(json!({"id": id, "result": thread(&json!("th"), true)}))
                    .await;
            }
            "turn/start" => {
                let tid = msg["params"]["threadId"].clone();
                self.err(TRACE).await;
                self.out(
                    json!({"id": id, "result": {"turn": {"id": "tu", "status": "inProgress"}}}),
                )
                .await;
                let note = |method: &str, mut p: Value| {
                    p["threadId"] = tid.clone();
                    if method != "turn/completed" {
                        p["turnId"] = json!("tu");
                    }
                    json!({"method": method, "params": p})
                };
                for v in [
                    note(
                        "item/started",
                        json!({"item": {"type": "agentMessage", "id": "a", "phase": "final_answer", "text": ""}}),
                    ),
                    note(
                        "item/agentMessage/delta",
                        json!({"itemId": "a", "delta": "Sure."}),
                    ),
                    note(
                        "item/completed",
                        json!({"item": {"type": "agentMessage", "id": "a", "phase": "final_answer", "text": "Sure."}}),
                    ),
                    note(
                        "thread/tokenUsage/updated",
                        json!({"tokenUsage": {"last": {"inputTokens": 9, "cachedInputTokens": 2,
                        "outputTokens": 1, "reasoningOutputTokens": 0}}}),
                    ),
                    note(
                        "turn/completed",
                        json!({"turn": {"id": "tu", "status": "completed", "error": null}}),
                    ),
                ] {
                    self.out(v).await;
                }
            }
            _ => {}
        }
    }
}

struct Control(Arc<App>);

impl ProcControl for Control {
    fn kill(&self) {
        self.0.end(-9);
    }
    fn terminate(&self) {
        self.0.end(-15);
    }
    fn returncode(&self) -> Option<i32> {
        self.0.ended()
    }
    fn wait(&self) -> BoxFuture<'_, i32> {
        let mut rx = self.0.status.subscribe();
        Box::pin(async move {
            loop {
                let code = *rx.borrow_and_update();
                if let Some(c) = code {
                    return c;
                }
                if rx.changed().await.is_err() {
                    return -1;
                }
            }
        })
    }
}

#[derive(Default)]
struct Fake {
    apps: Mutex<Vec<Arc<App>>>,
    versions: Mutex<usize>,
    init: Mutex<Option<Init>>,
}

impl Fake {
    fn apps(&self) -> Vec<Arc<App>> {
        self.apps.lock().unwrap().clone()
    }
}

struct FakeSpawner(Arc<Fake>);

impl Spawner for FakeSpawner {
    fn spawn(&self, spec: Spawn) -> std::io::Result<Child> {
        if spec.argv.get(1).map(String::as_str) == Some("--version") {
            *self.0.versions.lock().unwrap() += 1;
            let (tx, _) = watch::channel(Some(0));
            let app = Arc::new(App {
                argv: spec.argv,
                env: spec.env,
                lines: Mutex::default(),
                token_at_thread: Mutex::default(),
                rollouts_at_resume: Mutex::default(),
                out: tokio::sync::Mutex::new(None),
                err: tokio::sync::Mutex::new(None),
                status: tx,
                init: Init::Answer,
            });
            return Ok(Child {
                stdin: None,
                stdout: Some(Box::new(std::io::Cursor::new(
                    b"codex-cli 0.166.0\n".to_vec(),
                ))),
                stderr: None,
                control: Arc::new(Control(app)),
            });
        }
        let (stdin_w, stdin_r) = tokio::io::duplex(1 << 20);
        let (out_w, out_r) = tokio::io::duplex(1 << 20);
        let (err_w, err_r) = tokio::io::duplex(1 << 20);
        let (tx, _) = watch::channel(None);
        let app = Arc::new(App {
            argv: spec.argv,
            env: spec.env,
            lines: Mutex::default(),
            token_at_thread: Mutex::default(),
            rollouts_at_resume: Mutex::default(),
            out: tokio::sync::Mutex::new(Some(out_w)),
            err: tokio::sync::Mutex::new(Some(err_w)),
            status: tx,
            init: self.0.init.lock().unwrap().unwrap_or(Init::Answer),
        });
        self.0.apps.lock().unwrap().push(app.clone());
        let reader = app.clone();
        tokio::spawn(async move {
            let mut lines = BufReader::new(stdin_r);
            loop {
                let mut buf = String::new();
                match lines.read_line(&mut buf).await {
                    Ok(0) | Err(_) => break,
                    Ok(_) => {
                        if let Ok(v) = serde_json::from_str::<Value>(&buf) {
                            reader.receive(v).await;
                        }
                    }
                }
            }
            // measured on 0.166.0: the app-server ends on end of input (its MCP children with it)
            reader.end(0);
        });
        Ok(Child {
            stdin: Some(Box::new(stdin_w)),
            stdout: Some(Box::new(out_r)),
            stderr: Some(Box::new(err_r)),
            control: Arc::new(Control(app)),
        })
    }
}

// ---------------------------------------------------------------------------------------------------------------
// the runs
// ---------------------------------------------------------------------------------------------------------------

struct Mac {
    _dir: tempfile::TempDir,
    home: PathBuf,
    tmp: PathBuf,
    fake: Arc<Fake>,
    caches: Arc<Caches>,
}

fn mac_with(spares: Spares) -> Mac {
    let dir = tempfile::tempdir().unwrap();
    let home = dir.path().join("home");
    let tmp = dir.path().join("tmp");
    std::fs::create_dir_all(home.join("codex-home")).unwrap();
    std::fs::create_dir_all(&tmp).unwrap();
    sign_in(&home, "one");
    Mac {
        _dir: dir,
        home,
        tmp,
        fake: Arc::new(Fake::default()),
        caches: Arc::new(Caches {
            spares: Arc::new(spares),
            ..Default::default()
        }),
    }
}

fn mac() -> Mac {
    mac_with(Spares::default())
}

fn sign_in(home: &Path, refresh: &str) {
    std::fs::write(
        home.join("codex-home/auth.json"),
        format!("{{\"tokens\":{{\"refresh_token\":\"test-only-{refresh}\"}}}}"),
    )
    .unwrap();
}

fn task() -> Task {
    Task {
        id: "req-1.lookups".into(),
        parent_id: None,
        goal: "reply".into(),
        device_id: "device-1".into(),
        identity: Identity::Owner,
        scopes: BTreeSet::new(),
        role: TaskRole::Mixed,
        request_id: "req-1".into(),
        success_conditions: vec![],
        deadline: None,
    }
}

fn request() -> ModelRequest {
    ModelRequest {
        system: "FERB".into(),
        parts: vec!["stable".into(), "ok no worries".into()],
        cacheable: 1,
        images: vec![],
    }
}

impl Mac {
    /// The front door's run as the daemon builds it (RUN-488's thread, a run token, spares on).
    fn front(&self) -> CodexRuntime {
        let host = Host {
            spawner: Arc::new(FakeSpawner(self.fake.clone())),
            temp_root: self.tmp.clone(),
            environ: [("PATH".to_string(), "/usr/bin:/bin".to_string())]
                .into_iter()
                .collect(),
            token_hex: support::counter(),
            today: Arc::new(|| "2026-11-29".into()),
            caches: self.caches.clone(),
        };
        let mut rt = CodexRuntime::new(
            PathBuf::from("/opt/ferb/codex"),
            Mode::Supervisor,
            self.home.clone(),
            MODEL,
            &["memory.read".to_string()],
            host,
        );
        rt.shim_cmd = Some(vec!["/opt/ferb/bin/ferb".into(), "mcp".into()]);
        rt.cache_role = Some("front".into());
        rt.cache_scope = "device-1".into();
        rt.effort = Some("low".into());
        rt.spare = true;
        rt
    }

    fn folders(&self) -> Vec<PathBuf> {
        let mut out: Vec<PathBuf> = std::fs::read_dir(&self.tmp)
            .unwrap()
            .map(|e| e.unwrap().path())
            .collect();
        out.sort();
        out
    }

    fn spares(&self) -> &Spares {
        &self.caches.spares
    }
}

async fn until(what: &str, f: impl Fn() -> bool) {
    for _ in 0..500 {
        if f() {
            return;
        }
        tokio::time::sleep(Duration::from_millis(5)).await;
    }
    panic!("never: {what}");
}

/// The spare program (the last one started) answered `initialize` and was told `initialized`.
async fn ready(m: &Mac, n: usize) -> Arc<App> {
    until("a spare program started", || m.fake.apps().len() >= n).await;
    let app = m.fake.apps()[n - 1].clone();
    let a = app.clone();
    until("the spare initialized", move || {
        a.methods() == ["initialize", "initialized"]
    })
    .await;
    app
}

async fn finish(started: &mut Started) -> Vec<Value> {
    let mut out = Vec::new();
    while let Some(item) = tokio::time::timeout(Duration::from_secs(5), started.events.next())
        .await
        .expect("an event within 5 s")
    {
        let ev = item.expect("no error raised");
        if matches!(ev.kind, K::Final | K::Error | K::Violation | K::Usage) {
            out.push(json!({"kind": ev.kind.as_str(), "data": Value::Object(ev.data)}));
        }
    }
    out
}

// ---------------------------------------------------------------------------------------------------------------
// the tests
// ---------------------------------------------------------------------------------------------------------------

// decision: RUN-494, ORCH-764 — the pinned version is checked once per binary for every runtime of a daemon
// (Python's module global); a runtime with its own caches checked it again on every run
#[tokio::test(start_paused = true)]
async fn the_version_is_checked_once_for_every_runtime_sharing_the_daemons_caches() {
    let m = mac();
    for _ in 0..3 {
        let mut rt = m.front();
        rt.spare = false;
        let mut s = rt.start(&task(), &request(), "tok").await.expect("started");
        finish(&mut s).await;
    }
    assert_eq!(*m.fake.versions.lock().unwrap(), 1);
    // each with caches of its own (what every build had before): once per run
    for _ in 0..2 {
        let mut rt = m.front();
        rt.spare = false;
        rt.host.caches = Arc::new(Caches::default());
        let mut s = rt.start(&task(), &request(), "tok").await.expect("started");
        finish(&mut s).await;
    }
    assert_eq!(*m.fake.versions.lock().unwrap(), 3);
}

// decision: RUN-494
#[tokio::test(start_paused = true)]
async fn a_message_takes_the_spare_and_its_mcp_server_reads_the_token_written_at_the_take() {
    let m = mac();
    m.front().prepare(true);
    let spare = ready(&m, 1).await;
    // waiting: initialized, no thread, no token yet
    assert!(!spare.token_file().unwrap().exists());
    assert_eq!(m.spares().kept(), 1);
    let mut s = m
        .front()
        .start(&task(), &request(), "tok-for-this-message")
        .await
        .expect("started");
    // the spare's program is the run's: one initialize ever, then the thread and the turn
    assert_eq!(
        spare.methods(),
        ["initialize", "initialized", "thread/resume", "turn/start"]
    );
    assert_eq!(
        *spare.token_at_thread.lock().unwrap(),
        ["tok-for-this-message"]
    );
    let state = &s.handle.state;
    assert_eq!(state["spare"]["taken"], json!(true));
    let steps: Vec<&String> = state["start_steps"].as_object().unwrap().keys().collect();
    assert_eq!(
        steps,
        ["version", "spare", "thread_resume", "turn_start"],
        "no files, spawn or initialize step: they were done ahead"
    );
    assert_eq!(state["context_role"], json!("developer"));
    let token_file = spare.token_file().unwrap();
    assert_eq!(
        state["token_file"],
        json!(token_file.to_string_lossy().to_string())
    );
    // the run answers as today's does, with its call's timing
    let events = finish(&mut s).await;
    assert_eq!(events.last().unwrap()["kind"], json!("final"));
    assert_eq!(events.last().unwrap()["data"]["text"], json!("Sure."));
    let timing = &events[0]["data"]["timing"];
    for k in [
        "by",
        "runtime_ms",
        "ttft_ms",
        "generate_ms",
        "tail_ms",
        "total_ms",
    ] {
        assert!(timing.get(k).is_some(), "timing has {k}: {timing}");
    }
    // the run's end is today's: its program and folder gone, its token with it
    until("the taken run's program ended", || spare.ended().is_some()).await;
    until("the taken run's folder removed", || {
        !token_file.parent().unwrap().exists()
    })
    .await;
    // and one more was started for the next message
    let next = ready(&m, 2).await;
    assert_eq!(m.spares().kept(), 1);
    assert_ne!(next.home(), spare.home());
}

// decision: RUN-494, RUN-405 — what the program wrote while it waited reaches the run that takes it, in order: a
// request it made of FERB then ends the run at the take (FERB answers none), as it would have during today's start
#[tokio::test(start_paused = true)]
async fn what_the_spare_said_while_it_waited_reaches_the_run() {
    let m = mac();
    *m.fake.init.lock().unwrap() = Some(Init::AnswerAndAsk);
    m.front().prepare(true);
    let spare = ready(&m, 1).await;
    tokio::time::sleep(Duration::from_millis(20)).await;
    let failed = m.front().start(&task(), &request(), "tok").await;
    let Err(e) = failed else {
        panic!("a spare's client request was let through")
    };
    // the reader refused the request (FERB answers none) and closed the run before its turn
    assert_eq!(e.to_string(), "Codex run is closed");
    let lines = spare.lines.lock().unwrap().clone();
    assert!(lines.contains(
        &json!({"id": 99, "error": {"code": -32601, "message": "FERB exposes no client tools"}})
    ));
    assert!(!spare.methods().iter().any(|m| m == "turn/start"));
    until("its program ended", || spare.ended().is_some()).await;
}

// decision: RUN-494 — two messages on the fixed thread, each on its own spare: each program's Codex home holds only
// FERB's two-line template when its thread is resumed, so no history is carried from one message to the next
#[tokio::test(start_paused = true)]
async fn two_taken_spares_carry_no_history_between_messages() {
    let m = mac();
    m.front().prepare(true);
    let first = ready(&m, 1).await;
    let mut s = m.front().start(&task(), &request(), "t1").await.unwrap();
    finish(&mut s).await;
    let second = ready(&m, 2).await;
    let mut s = m.front().start(&task(), &request(), "t2").await.unwrap();
    assert_eq!(s.handle.state["spare"]["taken"], json!(true));
    finish(&mut s).await;
    let thread = codex::cache_thread_id("front", MODEL, "device-1");
    let template = vec![(format!("rollout-2026-01-01T00-00-00-{thread}.jsonl"), 2)];
    for (app, token) in [(&first, "t1"), (&second, "t2")] {
        assert_eq!(
            *app.rollouts_at_resume.lock().unwrap(),
            vec![template.clone()]
        );
        assert_eq!(*app.token_at_thread.lock().unwrap(), [token]);
        let resumed = app
            .lines
            .lock()
            .unwrap()
            .iter()
            .find(|l| l["method"] == "thread/resume")
            .cloned()
            .unwrap();
        assert!(resumed["params"]["path"]
            .as_str()
            .unwrap()
            .starts_with(app.home().to_str().unwrap()));
        assert_eq!(resumed["params"]["excludeTurns"], json!(true));
    }
    assert_ne!(first.home(), second.home());
}

// decision: RUN-494 — FERB's sign-in changed after the spare copied it: the spare is ended and the message starts its
// program as today
#[tokio::test(start_paused = true)]
async fn a_spare_whose_sign_in_changed_is_not_taken() {
    let m = mac();
    m.front().prepare(true);
    let spare = ready(&m, 1).await;
    let folder = spare.token_file().unwrap().parent().unwrap().to_path_buf();
    sign_in(&m.home, "two");
    let mut s = m.front().start(&task(), &request(), "tok").await.unwrap();
    assert_eq!(
        s.handle.state["spare"],
        json!({"taken": false, "why": "FERB's sign-in changed"})
    );
    let fresh = m.fake.apps()[1].clone();
    assert_eq!(
        fresh.methods(),
        ["initialize", "initialized", "thread/resume", "turn/start"]
    );
    let steps: Vec<&String> = s.handle.state["start_steps"]
        .as_object()
        .unwrap()
        .keys()
        .collect();
    assert_eq!(
        steps,
        [
            "version",
            "files",
            "spawn",
            "initialize",
            "thread_resume",
            "turn_start"
        ]
    );
    finish(&mut s).await;
    until("the refused spare ended", || spare.ended().is_some()).await;
    until("its folder removed", || !folder.exists()).await;
    assert_eq!(spare.methods(), ["initialize", "initialized"]);
}

// decision: RUN-494 — a spare is never taken by a call with other settings (here: another effort, another
// environment): that call starts its program as today, and the spare stays for its own settings
#[tokio::test(start_paused = true)]
async fn a_call_with_other_settings_finds_none() {
    let m = mac();
    m.front().prepare(true);
    let spare = ready(&m, 1).await;
    let mut other = m.front();
    other.effort = Some("high".into());
    let mut s = other.start(&task(), &request(), "tok").await.unwrap();
    assert_eq!(
        s.handle.state["spare"],
        json!({"taken": false, "why": "none ready"})
    );
    finish(&mut s).await;
    let mut other = m.front();
    other
        .host
        .environ
        .insert("LANG".into(), "en_US.UTF-8".into());
    let mut s = other.start(&task(), &request(), "tok").await.unwrap();
    assert_eq!(s.handle.state["spare"]["taken"], json!(false));
    finish(&mut s).await;
    // a call without a run token (its program has no MCP server) neither
    let mut s = m.front().start(&task(), &request(), "").await.unwrap();
    assert_eq!(s.handle.state["spare"]["taken"], json!(false));
    finish(&mut s).await;
    assert!(spare.ended().is_none());
    assert_eq!(spare.methods(), ["initialize", "initialized"]);
    let mut s = m.front().start(&task(), &request(), "tok").await.unwrap();
    assert_eq!(s.handle.state["spare"]["taken"], json!(true));
    finish(&mut s).await;
}

// decision: RUN-494, ORCH-764 — the owner's idle limit: a spare unused that long is ended (its input closed, so its
// program ends; its folder removed), and the next message starts its program as today
#[tokio::test(start_paused = true)]
async fn an_idle_spare_ends_after_the_limit() {
    let m = mac_with(Spares::with_idle(Duration::from_millis(150)));
    m.front().prepare(true);
    let spare = ready(&m, 1).await;
    let folder = spare.token_file().unwrap().parent().unwrap().to_path_buf();
    until("the idle spare ended", || spare.ended() == Some(0)).await;
    until("its folder removed", || !folder.exists()).await;
    assert_eq!(m.spares().kept(), 0);
    let mut s = m.front().start(&task(), &request(), "tok").await.unwrap();
    assert_eq!(s.handle.state["spare"]["why"], json!("none ready"));
    finish(&mut s).await;
}

// decision: RUN-494 — the first message (none ready) leaves one for the next; at most one is kept per settings
#[tokio::test(start_paused = true)]
async fn a_start_that_found_none_leaves_one_and_never_two() {
    let m = mac();
    let mut s = m.front().start(&task(), &request(), "tok").await.unwrap();
    finish(&mut s).await;
    let _spare = ready(&m, 2).await;
    assert_eq!(m.spares().kept(), 1);
    m.front().prepare(true);
    m.front().prepare(true);
    tokio::time::sleep(Duration::from_millis(50)).await;
    assert_eq!(m.fake.apps().len(), 2, "prepare with one kept starts none");
    assert_eq!(m.spares().kept(), 1);
}

// decision: RUN-494 — a runtime built without spares (every call but the front door's) never takes or leaves one
#[tokio::test(start_paused = true)]
async fn a_call_without_spares_neither_takes_nor_leaves_one() {
    let m = mac();
    m.front().prepare(true);
    let spare = ready(&m, 1).await;
    let mut rt = m.front();
    rt.spare = false;
    rt.prepare(true);
    let mut s = rt.start(&task(), &request(), "tok").await.unwrap();
    assert!(s.handle.state.get("spare").is_none());
    finish(&mut s).await;
    tokio::time::sleep(Duration::from_millis(50)).await;
    assert_eq!(m.fake.apps().len(), 2);
    assert_eq!(spare.methods(), ["initialize", "initialized"]);
}

// decision: RUN-494, RUN-420 — T-1349 for a spare: a taken run stopped, or a start dropped while it takes the
// spare, ends its program and removes its folder as today's run does
#[tokio::test(start_paused = true)]
async fn a_taken_run_is_cleaned_up_as_todays() {
    let m = mac();
    // stopped
    m.front().prepare(true);
    let spare = ready(&m, 1).await;
    let s = m.front().start(&task(), &request(), "tok").await.unwrap();
    let folder = spare.token_file().unwrap().parent().unwrap().to_path_buf();
    s.control.cancel().await;
    assert!(spare.ended().is_some());
    assert!(!folder.exists());
    // its start dropped while it takes the spare
    let spare = ready(&m, 2).await;
    let folder = spare.token_file().unwrap().parent().unwrap().to_path_buf();
    let (rt, t, r) = (m.front(), task(), request());
    {
        let start = rt.start(&t, &r, "tok");
        // one poll: the spare is out of the kept ones and its program not yet handed over
        let mut start = Box::pin(start);
        let _ = tokio::time::timeout(Duration::from_millis(0), &mut start).await;
    }
    until("the abandoned start's program ended", || {
        spare.ended().is_some()
    })
    .await;
    until("its folder removed", || !folder.exists()).await;
}

// decision: RUN-494 — the daemon's stop ends every spare: no program left, no folder, and none started after
#[tokio::test(start_paused = true)]
async fn the_daemons_stop_leaves_no_spare_program() {
    let m = mac();
    m.front().prepare(true);
    let spare = ready(&m, 1).await;
    m.spares().close_all().await;
    assert_eq!(spare.ended(), Some(0), "ended on its closed input");
    assert!(m.folders().is_empty(), "left: {:?}", m.folders());
    assert_eq!(m.spares().kept(), 0);
    m.front().prepare(true);
    let mut s = m.front().start(&task(), &request(), "tok").await.unwrap();
    finish(&mut s).await;
    tokio::time::sleep(Duration::from_millis(50)).await;
    assert_eq!(m.fake.apps().len(), 2, "only the message's own program");
    assert_eq!(m.spares().kept(), 0);
}

// decision: RUN-494 — a spare whose program ended while it waited is not taken
#[tokio::test(start_paused = true)]
async fn a_spare_whose_program_ended_is_not_taken() {
    let m = mac();
    m.front().prepare(true);
    let spare = ready(&m, 1).await;
    spare.end(1);
    let mut s = m.front().start(&task(), &request(), "tok").await.unwrap();
    assert_eq!(
        s.handle.state["spare"],
        json!({"taken": false, "why": "its program ended"})
    );
    finish(&mut s).await;
}
