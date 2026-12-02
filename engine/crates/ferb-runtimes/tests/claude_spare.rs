//! ORCH-781 (owner, 2026-12-01): a Claude Code started ahead of the front door's next message. The spare starts with
//! no tool server (ORCH-744's failure was a tool server started before the run's token existed); the run that takes it
//! writes its own token file and gives Claude Code FERB's tool server then (`mcp_set_servers`), exactly as a fresh
//! start's `--mcp-config` names it. One program is one conversation: a spare is used by one run, and another is
//! started after it. A spare whose settings or sign-in differ, that crashed, or that waited past the idle limit is
//! ended and the message starts fresh, with no failure; one still starting races a fresh start. An in-process fake
//! Claude Code on tokio's paused clock: no model, no network, no real time.

mod support;

use std::collections::{BTreeMap, BTreeSet};
use std::path::PathBuf;
use std::sync::{Arc, Mutex};
use std::time::Duration;

use ferb_core::types::{Identity, ModelRequest, RuntimeEventKind as K, Task, TaskRole};
use ferb_runtimes::claude::spare::Spares;
use ferb_runtimes::claude::{ClaudeRuntime, Host, Mode, ToolProxy};
use ferb_runtimes::forms::Refusals;
use ferb_runtimes::process::{BoxFuture, Child, ProcControl, Spawn, Spawner};
use ferb_runtimes::ready::{ReadyLog, Started as ReadyStarted};
use ferb_runtimes::run::{Adapter, Started};
use serde_json::{json, Value};
use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader, DuplexStream};
use tokio::sync::watch;

const TOOL: &str = "mcp__ferb__memory_read";

// ---------------------------------------------------------------------------------------------------------------
// the fake Claude Code
// ---------------------------------------------------------------------------------------------------------------

/// What the fake does when asked.
#[derive(Clone, Copy, PartialEq, Default)]
enum Behave {
    #[default]
    Answer,
    /// `initialize` is never answered (a program still starting).
    HoldInit,
    /// `mcp_set_servers` answers with an error for FERB's server.
    RefuseServers,
}

struct Program {
    argv: Vec<String>,
    env: BTreeMap<String, String>,
    behave: Behave,
    /// Every frame it read.
    lines: Mutex<Vec<Value>>,
    /// The token file's content when FERB's tool server was given it (at start by `--mcp-config`, or by
    /// `mcp_set_servers`), and the server's description.
    servers: Mutex<Vec<(String, Value)>>,
    out: tokio::sync::Mutex<Option<DuplexStream>>,
    status: watch::Sender<Option<i32>>,
}

impl Program {
    fn subtypes(&self) -> Vec<String> {
        self.lines
            .lock()
            .unwrap()
            .iter()
            .map(|l| match l["type"].as_str() {
                Some("control_request") => {
                    l["request"]["subtype"].as_str().unwrap_or("").to_string()
                }
                Some(t) => t.to_string(),
                None => String::new(),
            })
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
        self.status.send_replace(Some(code));
    }

    fn mcp_config(&self) -> Option<Value> {
        let at = self.argv.iter().position(|a| a == "--mcp-config")?;
        serde_json::from_str::<Value>(&self.argv[at + 1]).ok()
    }

    /// Its argv without a `--mcp-config` pair.
    fn argv_without_tools(&self) -> Vec<String> {
        let mut out = self.argv.clone();
        if let Some(at) = out.iter().position(|a| a == "--mcp-config") {
            out.drain(at..at + 2);
        }
        out
    }

    fn note_server(&self, servers: &Value) {
        let file = servers["ferb"]["env"]["FERB_RUN_TOKEN_FILE"]
            .as_str()
            .unwrap_or_default()
            .to_string();
        let token = std::fs::read_to_string(&file).unwrap_or_else(|_| "<none>".into());
        self.servers.lock().unwrap().push((token, servers.clone()));
    }

    async fn out(&self, v: Value) {
        let mut o = self.out.lock().await;
        if let Some(w) = o.as_mut() {
            let _ = w
                .write_all(format!("{}\n", ferb_py::json::dumps(&v)).as_bytes())
                .await;
        }
    }

    async fn answer(&self, id: &Value, response: Value) {
        self.out(
            json!({"type": "control_response", "response": {"subtype": "success",
            "request_id": id, "response": response}}),
        )
        .await;
    }

    async fn receive(&self, msg: Value) {
        self.lines.lock().unwrap().push(msg.clone());
        match msg["type"].as_str() {
            Some("control_request") => {
                let id = msg["request_id"].clone();
                match msg["request"]["subtype"].as_str() {
                    Some("initialize") => {
                        if let Some(c) = self.mcp_config() {
                            self.note_server(&c["mcpServers"]);
                        }
                        if self.behave != Behave::HoldInit {
                            self.answer(&id, json!({"commands": []})).await;
                        }
                    }
                    Some("mcp_set_servers") => {
                        let servers = msg["request"]["servers"].clone();
                        self.note_server(&servers);
                        if self.behave == Behave::RefuseServers {
                            self.answer(
                                &id,
                                json!({"added": [], "removed": [],
                                "errors": {"ferb": "failed to start"}}),
                            )
                            .await;
                        } else {
                            self.answer(
                                &id,
                                json!({"added": ["ferb"], "removed": [], "errors": {}}),
                            )
                            .await;
                        }
                    }
                    _ => self.answer(&id, json!({})).await,
                }
            }
            Some("user") => {
                let stream = |event: Value| {
                    json!({"type": "stream_event", "uuid": "se", "session_id": "s",
                        "parent_tool_use_id": null, "event": event})
                };
                for v in [
                    json!({"type": "system", "subtype": "init", "apiKeySource": "none", "session_id": "s",
                        "uuid": "u0", "tools": [TOOL]}),
                    stream(json!({"type": "message_start", "message": {}})),
                    stream(json!({"type": "content_block_start", "index": 0,
                        "content_block": {"type": "text", "text": ""}})),
                    stream(json!({"type": "content_block_delta", "index": 0,
                        "delta": {"type": "text_delta", "text": "Hi."}})),
                    stream(json!({"type": "content_block_stop", "index": 0})),
                    json!({"type": "assistant", "message": {"model": "claude-sonnet-5-5", "id": "msg",
                        "content": [{"type": "text", "text": "Hi."}], "stop_reason": null},
                        "session_id": "s", "uuid": "ua", "parent_tool_use_id": null}),
                    json!({"type": "result", "subtype": "success", "duration_ms": 1, "duration_api_ms": 1,
                        "is_error": false, "num_turns": 1, "session_id": "s", "result": "Hi.",
                        "usage": {"input_tokens": 10, "output_tokens": 5}, "stop_reason": "end_turn"}),
                ] {
                    self.out(v).await;
                }
            }
            _ => {}
        }
    }
}

struct Control(Arc<Program>);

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
    programs: Mutex<Vec<Arc<Program>>>,
    /// How the next programs behave, first to last (then [`Behave::Answer`]).
    next: Mutex<Vec<Behave>>,
}

impl Fake {
    fn programs(&self) -> Vec<Arc<Program>> {
        self.programs.lock().unwrap().clone()
    }
}

struct FakeSpawner(Arc<Fake>);

impl Spawner for FakeSpawner {
    fn spawn(&self, spec: Spawn) -> std::io::Result<Child> {
        if spec.argv.get(1).map(String::as_str) == Some("-v") {
            let (tx, _) = watch::channel(Some(0));
            let p = Arc::new(Program {
                argv: spec.argv,
                env: spec.env,
                behave: Behave::Answer,
                lines: Mutex::default(),
                servers: Mutex::default(),
                out: tokio::sync::Mutex::new(None),
                status: tx,
            });
            return Ok(Child {
                stdin: None,
                stdout: Some(Box::new(std::io::Cursor::new(
                    b"2.1.310 (Claude Code)\n".to_vec(),
                ))),
                stderr: None,
                control: Arc::new(Control(p)),
            });
        }
        let behave = {
            let mut next = self.0.next.lock().unwrap();
            if next.is_empty() {
                Behave::Answer
            } else {
                next.remove(0)
            }
        };
        let (stdin_w, stdin_r) = tokio::io::duplex(1 << 20);
        let (out_w, out_r) = tokio::io::duplex(1 << 20);
        let (tx, _) = watch::channel(None);
        let p = Arc::new(Program {
            argv: spec.argv,
            env: spec.env,
            behave,
            lines: Mutex::default(),
            servers: Mutex::default(),
            out: tokio::sync::Mutex::new(Some(out_w)),
            status: tx,
        });
        self.0.programs.lock().unwrap().push(p.clone());
        let reader = p.clone();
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
            // Claude Code ends on end of input
            reader.end(0);
        });
        Ok(Child {
            stdin: Some(Box::new(stdin_w)),
            stdout: Some(Box::new(out_r)),
            stderr: None,
            control: Arc::new(Control(p)),
        })
    }
}

// ---------------------------------------------------------------------------------------------------------------
// the relay, the log and the runs
// ---------------------------------------------------------------------------------------------------------------

#[derive(Default)]
struct Relay {
    registered: Mutex<Vec<String>>,
    forgotten: Mutex<Vec<String>>,
}

impl ToolProxy for Relay {
    fn base_url(&self, run_id: &str) -> String {
        self.registered.lock().unwrap().push(run_id.into());
        format!("http://127.0.0.1:9/run/{run_id}/secret-of-{run_id}")
    }
    fn seen(&self, _run_id: &str) -> BTreeSet<String> {
        [TOOL.to_string()].into_iter().collect()
    }
    fn forget(&self, run_id: &str) {
        self.forgotten.lock().unwrap().push(run_id.into());
    }
}

#[derive(Default)]
struct Told(Mutex<Vec<Value>>);

impl ReadyLog for Told {
    fn started(&self, p: &ReadyStarted) {
        self.0
            .lock()
            .unwrap()
            .push(json!(["started", p.runtime, p.id, p.trigger, p.model]));
    }
    fn ended(&self, runtime: &str, id: &str, why: &str, _age_ms: i64) {
        self.0
            .lock()
            .unwrap()
            .push(json!(["ended", runtime, id, why]));
    }
    fn warm_up(&self, runtime: &str, id: &str, _facts: Value) {
        self.0.lock().unwrap().push(json!(["warm_up", runtime, id]));
    }
}

struct Mac {
    _dir: tempfile::TempDir,
    home: PathBuf,
    tmp: PathBuf,
    fake: Arc<Fake>,
    relay: Arc<Relay>,
    spares: Arc<Spares>,
    told: Arc<Told>,
    ready: Arc<ferb_runtimes::ready::Log>,
    ids: Arc<dyn Fn(usize) -> String + Send + Sync>,
}

fn mac_with(spares: Spares) -> Mac {
    let dir = tempfile::tempdir().unwrap();
    let home = dir.path().join("home");
    let tmp = dir.path().join("tmp");
    std::fs::create_dir_all(home.join("claude-home")).unwrap();
    std::fs::write(home.join("claude-home/.ferb-signed-in"), "one\n").unwrap();
    std::fs::create_dir_all(&tmp).unwrap();
    let told = Arc::new(Told::default());
    let ready = Arc::new(ferb_runtimes::ready::Log::default());
    ready.set(told.clone());
    Mac {
        _dir: dir,
        home,
        tmp,
        fake: Arc::new(Fake::default()),
        relay: Arc::new(Relay::default()),
        spares: Arc::new(spares),
        told,
        ready,
        ids: support::counter(),
    }
}

fn mac() -> Mac {
    mac_with(Spares::default())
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
    /// The front door's Claude run as the daemon builds it (a run token, spares on).
    fn front(&self) -> ClaudeRuntime {
        let host = Host {
            spawner: Arc::new(FakeSpawner(self.fake.clone())),
            temp_root: self.tmp.clone(),
            environ: [("PATH".to_string(), "/usr/bin:/bin".to_string())]
                .into_iter()
                .collect(),
            token_hex: self.ids.clone(),
            uuid4: Arc::new(|| uuid::Uuid::from_u128(1).to_string()),
            urandom4: Arc::new(|| "abcdef01".into()),
            today: Arc::new(|| "2026-12-01".into()),
        };
        let mut rt = ClaudeRuntime::new(
            Mode::Supervisor,
            self.relay.clone(),
            self.home.clone(),
            &["memory.read".to_string()],
            None,
            Some("sonnet".into()),
            Arc::new(support::RecordedForms(json!({}))),
            Arc::new(Refusals::new(Box::new(|| 0.0))),
            host,
        );
        rt.monotonic = Arc::new(|| 0.0);
        rt.shim_cmd = Some(vec!["/opt/ferb/bin/ferb".into(), "mcp".into()]);
        rt.cli = Some("/opt/ferb/claude".into());
        rt.effort = Some("low".into());
        rt.spare = true;
        rt.spares = self.spares.clone();
        rt.ready = self.ready.clone();
        rt
    }

    fn told(&self) -> Vec<Value> {
        self.told.0.lock().unwrap().clone()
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

/// The `n`th program (a spare) answered `initialize`.
async fn ready(m: &Mac, n: usize) -> Arc<Program> {
    until("a program started", || m.fake.programs().len() >= n).await;
    let p = m.fake.programs()[n - 1].clone();
    let q = p.clone();
    until("it was initialized", move || q.subtypes() == ["initialize"]).await;
    // its client read the answer
    tokio::time::sleep(Duration::from_millis(5)).await;
    p
}

async fn finish(started: &mut Started) -> Vec<Value> {
    let mut out = Vec::new();
    while let Some(item) = tokio::time::timeout(Duration::from_secs(5), started.events.next())
        .await
        .expect("an event within 5 s")
    {
        let ev = item.expect("no error raised");
        if matches!(ev.kind, K::Final | K::Error | K::Violation | K::TextDelta) {
            out.push(json!({"kind": ev.kind.as_str(), "data": Value::Object(ev.data)}));
        }
    }
    out
}

fn final_text(events: &[Value]) -> Value {
    events
        .iter()
        .rev()
        .find(|e| e["kind"] == "final")
        .map(|e| e["data"]["text"].clone())
        .unwrap_or(Value::Null)
}

fn steps(s: &Started) -> Vec<String> {
    s.handle.state["start_steps"]
        .as_object()
        .unwrap()
        .keys()
        .cloned()
        .collect()
}

// ---------------------------------------------------------------------------------------------------------------
// the tests
// ---------------------------------------------------------------------------------------------------------------

// decision: ORCH-781 — the run that takes the spare gives it exactly its own tools and token: the spare started with no
// tool server (no `--mcp-config`, otherwise a fresh start's command line), and the run's tool server, named as a fresh
// start names it, reaches Claude Code only after the run wrote its token; then the message
#[tokio::test(start_paused = true)]
async fn a_message_takes_the_ready_claude_code_with_its_own_tools_and_token() {
    let m = mac();
    m.front().prepare(true, "typing");
    let spare = ready(&m, 1).await;
    assert!(spare.mcp_config().is_none(), "no tool server ahead");
    assert!(spare.servers.lock().unwrap().is_empty());
    let mut s = m.front().start(&task(), &request(), "tok-1").await.unwrap();
    let p = spare.clone();
    until("the message reached it", move || p.subtypes().len() == 3).await;
    assert_eq!(spare.subtypes(), ["initialize", "mcp_set_servers", "user"]);
    let fact = &s.handle.state["spare"];
    assert_eq!(
        (
            &fact["taken"],
            &fact["reason"],
            &fact["id"],
            &fact["trigger"]
        ),
        (
            &json!(true),
            &json!("taken"),
            &json!("claude-1"),
            &json!("typing")
        )
    );
    assert_eq!(steps(&s), ["options", "spare", "query"]);
    let events = finish(&mut s).await;
    assert_eq!(final_text(&events), json!("Hi."));
    // its token, read when its tool server was given
    let given = spare.servers.lock().unwrap().clone();
    assert_eq!(given.len(), 1);
    assert_eq!(given[0].0, "tok-1");
    // a fresh start of the same call (no spare): the same command line and environment but for the tool server and
    // its own relay address, and the same tool server (its token file aside)
    let mut fresh = m.front();
    fresh.spare = false;
    let mut f = fresh.start(&task(), &request(), "tok-2").await.unwrap();
    finish(&mut f).await;
    let fresh_program = m
        .fake
        .programs()
        .into_iter()
        .find(|p| p.mcp_config().is_some())
        .expect("the fresh start's program");
    assert_eq!(
        spare.argv_without_tools(),
        fresh_program.argv_without_tools()
    );
    let mut a = spare.env.clone();
    let mut b = fresh_program.env.clone();
    a.remove("ANTHROPIC_BASE_URL");
    b.remove("ANTHROPIC_BASE_URL");
    assert_eq!(a, b);
    let mut taken_server = given[0].1.clone();
    let mut fresh_server = fresh_program.mcp_config().unwrap()["mcpServers"].clone();
    for s in [&mut taken_server, &mut fresh_server] {
        s["ferb"]["env"]["FERB_RUN_TOKEN_FILE"] = json!("<the run's token file>");
    }
    assert_eq!(taken_server, fresh_server);
    assert_eq!(fresh_program.servers.lock().unwrap()[0].0, "tok-2");
    // told: started, then taken
    let told = m.told();
    assert_eq!(
        told[0],
        json!(["started", "claude", "claude-1", "typing", "sonnet"])
    );
    assert!(told.contains(&json!(["ended", "claude", "claude-1", "taken"])));
}

// decision: ORCH-781 — one program is one conversation: each message's run has a program of its own (the one it took
// ends with it), and a new one is started after each message for the next
#[tokio::test(start_paused = true)]
async fn each_message_gets_its_own_program_and_leaves_one_for_the_next() {
    let m = mac();
    m.front().prepare(true, "opened");
    let first = ready(&m, 1).await;
    let mut s = m.front().start(&task(), &request(), "tok-1").await.unwrap();
    finish(&mut s).await;
    s.control.cancel().await;
    until("the first message's program ended with its run", || {
        first.ended().is_some()
    })
    .await;
    let second = ready(&m, 2).await;
    assert!(
        second.subtypes() == ["initialize"],
        "unused until the next message"
    );
    let mut s = m.front().start(&task(), &request(), "tok-2").await.unwrap();
    assert_eq!(s.handle.state["spare"]["trigger"], json!("after_message"));
    finish(&mut s).await;
    assert_eq!(second.servers.lock().unwrap()[0].0, "tok-2");
    assert_eq!(
        first.servers.lock().unwrap().len(),
        1,
        "never given a second token"
    );
    assert_eq!(
        first.subtypes().iter().filter(|t| *t == "user").count(),
        1,
        "one conversation"
    );
    // the run's relay registration was the spare's, made ahead; forgotten when the run ended
    let registered = m.relay.registered.lock().unwrap().clone();
    assert!(m.relay.forgotten.lock().unwrap().contains(&registered[0]));
}

// decision: ORCH-781 — a spare whose settings differ (model, effort, tools) or whose sign-in changed is not taken: it
// is ended, the message starts fresh and answers, and the fact says why
#[tokio::test(start_paused = true)]
async fn a_spare_with_other_settings_or_sign_in_is_ended_and_the_message_starts_fresh() {
    type Change = Box<dyn Fn(&mut ClaudeRuntime, &Mac)>;
    let changes: Vec<(&str, Change, &str)> = vec![
        (
            "model",
            Box::new(|rt, _| rt.model = Some("opus".into())),
            "settings_changed",
        ),
        (
            "effort",
            Box::new(|rt, _| rt.effort = Some("high".into())),
            "settings_changed",
        ),
        (
            "tools",
            Box::new(|rt, _| {
                rt.allowed.insert("mcp__ferb__fs_read".to_string());
            }),
            "settings_changed",
        ),
        (
            "sign-in",
            Box::new(|_, m| {
                std::fs::write(m.home.join("claude-home/.ferb-signed-in"), "two, longer\n").unwrap()
            }),
            "sign_in_changed",
        ),
    ];
    for (what, change, reason) in changes {
        let m = mac();
        m.front().prepare(true, "typing");
        let spare = ready(&m, 1).await;
        let mut rt = m.front();
        change(&mut rt, &m);
        let mut s = rt.start(&task(), &request(), "tok").await.unwrap();
        let fact = s.handle.state["spare"].clone();
        assert_eq!(
            (&fact["taken"], &fact["reason"]),
            (&json!(false), &json!(reason)),
            "{what}"
        );
        assert_eq!(steps(&s), ["options", "connect", "query"], "{what}");
        assert_eq!(final_text(&finish(&mut s).await), json!("Hi."), "{what}");
        let p = spare.clone();
        until("the refused spare ended", move || p.ended().is_some()).await;
        assert_eq!(spare.subtypes(), ["initialize"], "{what}: never used");
        assert!(
            m.told()
                .contains(&json!(["ended", "claude", "claude-1", reason])),
            "{what}: {:?}",
            m.told()
        );
    }
}

// decision: ORCH-781 — a crashed spare (its program gone while it waited, or refusing FERB's tool server when the
// message came) falls back to a fresh start with no failure shown
#[tokio::test(start_paused = true)]
async fn a_crashed_spare_falls_back_to_a_fresh_start_without_a_failure() {
    let m = mac();
    m.front().prepare(true, "typing");
    let spare = ready(&m, 1).await;
    spare.end(1);
    let mut s = m.front().start(&task(), &request(), "tok").await.unwrap();
    assert_eq!(s.handle.state["spare"]["reason"], json!("crashed"));
    let events = finish(&mut s).await;
    assert_eq!(final_text(&events), json!("Hi."));
    assert!(!events.iter().any(|e| e["kind"] == "error"));
    // the tool server refused at the take: FERB's tools didn't come up on it (RUN-505, the rule every ready program
    // keeps)
    let m = mac();
    *m.fake.next.lock().unwrap() = vec![Behave::RefuseServers];
    m.front().prepare(true, "typing");
    let spare = ready(&m, 1).await;
    let mut s = m.front().start(&task(), &request(), "tok").await.unwrap();
    let fact = s.handle.state["spare"].clone();
    assert_eq!(
        (&fact["taken"], &fact["reason"]),
        (&json!(false), &json!("tools_missing"))
    );
    let events = finish(&mut s).await;
    assert_eq!(final_text(&events), json!("Hi."));
    assert!(!events.iter().any(|e| e["kind"] == "error"));
    let p = spare.clone();
    until("the refusing spare ended", move || p.ended().is_some()).await;
    assert_eq!(
        spare.subtypes(),
        ["initialize", "mcp_set_servers"],
        "never sent the message"
    );
}

// decision: ORCH-781 — no message waits on a spare still starting longer than a fresh start: a spare whose
// `initialize` never comes races a fresh start, which answers; the spare is ended
#[tokio::test(start_paused = true)]
async fn a_spare_still_starting_never_holds_the_message_back() {
    let m = mac();
    *m.fake.next.lock().unwrap() = vec![Behave::HoldInit];
    m.front().prepare(true, "typing");
    until("the spare started", || m.fake.programs().len() == 1).await;
    let spare = m.fake.programs()[0].clone();
    let mut s = tokio::time::timeout(
        Duration::from_secs(1),
        m.front().start(&task(), &request(), "tok"),
    )
    .await
    .expect("the message didn't wait on the spare")
    .unwrap();
    let fact = s.handle.state["spare"].clone();
    assert_eq!(
        (&fact["taken"], &fact["reason"]),
        (&json!(false), &json!("still_starting"))
    );
    assert_eq!(final_text(&finish(&mut s).await), json!("Hi."));
    let p = spare.clone();
    until("the slow spare ended", move || p.ended().is_some()).await;
    assert!(m
        .told()
        .contains(&json!(["ended", "claude", "claude-1", "still_starting"])));
}

// decision: ORCH-781 — the owner's idle limit: an unused spare ends (its program ended, its relay registration
// forgotten, told as idle), and the daemon's stop ends every one and starts none after
#[tokio::test(start_paused = true)]
async fn an_idle_spare_ends_and_the_daemons_stop_ends_every_one() {
    let m = mac_with(Spares::with_idle(Duration::from_millis(150)));
    m.front().prepare(true, "typing");
    let spare = ready(&m, 1).await;
    let registered = m.relay.registered.lock().unwrap()[0].clone();
    let p = spare.clone();
    until("the idle spare ended", move || p.ended().is_some()).await;
    until("its relay registration forgotten", || {
        m.relay.forgotten.lock().unwrap().contains(&registered)
    })
    .await;
    assert!(m
        .told()
        .contains(&json!(["ended", "claude", "claude-1", "idle"])));
    assert_eq!(m.spares.kept(), 0);
    let m = mac();
    m.front().prepare(true, "typing");
    let spare = ready(&m, 1).await;
    m.spares.close_all().await;
    assert!(spare.ended().is_some());
    assert!(m
        .told()
        .contains(&json!(["ended", "claude", "claude-1", "ferb_quit"])));
    m.front().prepare(true, "typing");
    tokio::time::sleep(Duration::from_millis(50)).await;
    assert_eq!(m.fake.programs().len(), 1, "none started after the stop");
}

// decision: ORCH-781 — a call that takes no spares (every call but the front door's) neither takes nor leaves one,
// and a prepare without a run token starts none
#[tokio::test(start_paused = true)]
async fn a_call_without_spares_neither_takes_nor_leaves_one() {
    let m = mac();
    m.front().prepare(false, "typing");
    tokio::time::sleep(Duration::from_millis(50)).await;
    assert!(m.fake.programs().is_empty());
    m.front().prepare(true, "typing");
    let spare = ready(&m, 1).await;
    let mut rt = m.front();
    rt.spare = false;
    let mut s = rt.start(&task(), &request(), "tok").await.unwrap();
    assert!(s.handle.state.get("spare").is_none());
    finish(&mut s).await;
    tokio::time::sleep(Duration::from_millis(50)).await;
    assert_eq!(m.fake.programs().len(), 2);
    assert_eq!(spare.subtypes(), ["initialize"]);
}
