//! RUN-492 (T-1352): agy over ACP against an in-process scripted agent that answers as agy 1.5.19 answered on the
//! owner's Mac (the frames are the ones recorded there, 2026-11-30, with invented ids and text): a reply streamed
//! and ended with its usage; a FERB tool asked, allowed and told; a built-in tool, a permission for one and any
//! other request of agy's stopping the run; a cancel mid-turn; a turn agy couldn't start; the sign-in agy lacks;
//! the model agy doesn't offer; a program started ahead taken once, only for its settings, ended when idle and at
//! the daemon's stop; the version checked once. No model, no network, tokio's paused clock, temporary folders only.
//! The last test runs the owner's own agy, by hand.

use std::collections::{BTreeMap, BTreeSet};
use std::path::PathBuf;
use std::sync::{Arc, Mutex};
use std::time::Duration;

use ferb_core::types::{Identity, ModelRequest, RuntimeEventKind as K, Task, TaskRole};
use ferb_runtimes::agy::spare::Spares;
use ferb_runtimes::agy::{self, AgyRuntime};
use ferb_runtimes::codex::{Caches, Host, Mode};
use ferb_runtimes::process::{BoxFuture, Child, ProcControl, Spawn, Spawner};
use ferb_runtimes::run::{Adapter, Started};
use serde_json::{json, Value};
use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader, DuplexStream};
use tokio::sync::watch;

mod support;

const MODEL: &str = "gemini-3.8-flash";
const TOKEN: &str = "test-run-token-1";

// ---------------------------------------------------------------------------------------------------------------
// the scripted agent
// ---------------------------------------------------------------------------------------------------------------

/// What the agent does with a prompt.
#[derive(Clone, Copy, PartialEq, Debug)]
enum Turn {
    /// "Hel", "lo." then the answer with its usage.
    Reply,
    /// FERB's memory.read asked (agy's permission), then run, then "Found it."
    FerbTool,
    /// "Checking." then a FERB tool, then "Found it." (a worker's two messages).
    TalkThenTool,
    /// agy's own run_command, run without asking (as agy runs manage_task).
    BuiltIn,
    /// A permission asked for agy's own run_command.
    BuiltInPermission,
    /// A file read asked of FERB as an ACP client.
    ClientRequest,
    /// "1" then nothing until `session/cancel`.
    Slow,
    /// agy couldn't build the turn: its error as message text, no usage (measured).
    NoModel,
    /// The turn ends with no text after its last tool call.
    Silent,
}

/// What the agent does with `session/new`.
#[derive(Clone, Copy, PartialEq)]
enum Session {
    Open,
    /// Answers "Authentication required" (-32000), as agy without a sign-in.
    SignedOut,
}

struct App {
    argv: Vec<String>,
    env: BTreeMap<String, String>,
    cwd: Option<PathBuf>,
    lines: Mutex<Vec<Value>>,
    /// The run token file's content (or "<none>") at each `session/new`, with that session's MCP servers.
    at_session: Mutex<Vec<(String, Value)>>,
    out: tokio::sync::Mutex<Option<DuplexStream>>,
    status: watch::Sender<Option<i32>>,
    turn: Turn,
    session: Session,
    prompt: Mutex<Option<Value>>,
    sessions: Mutex<usize>,
}

fn update(session: &str, u: Value) -> Value {
    json!({"jsonrpc": "2.0", "method": "session/update", "params": {"sessionId": session, "update": u}})
}

fn chunk(session: &str, text: &str) -> Value {
    update(
        session,
        json!({"sessionUpdate": "agent_message_chunk", "content": {"type": "text", "text": text}}),
    )
}

fn tool(session: &str, kind: &str, name: &str, status: &str) -> Value {
    let mut u = json!({"sessionUpdate": kind, "toolCallId": format!("call_{name}"), "name": name,
        "args": {"query": "notes", "toolSummary": "Look it up"}, "status": status, "kind": "other",
        "title": format!("Run {name}"), "rawInput": {"query": "notes", "toolSummary": "Look it up"}});
    if status == "completed" {
        u["rawOutput"] = json!("found");
        u["content"] = json!([{"type": "content", "content": {"type": "text", "text": "found"}}]);
    }
    update(session, u)
}

fn usage() -> Value {
    json!({"inputTokens": 2178, "outputTokens": 40, "cachedReadTokens": 7975, "cachedWriteTokens": 0,
        "thoughtTokens": 30, "totalTokens": 10193})
}

impl App {
    fn methods(&self) -> Vec<String> {
        self.lines
            .lock()
            .unwrap()
            .iter()
            .map(|l| l["method"].as_str().unwrap_or("<answer>").to_string())
            .collect()
    }

    fn sent(&self, method: &str) -> Vec<Value> {
        self.lines
            .lock()
            .unwrap()
            .iter()
            .filter(|l| l["method"] == method)
            .cloned()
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

    fn gemini(&self) -> PathBuf {
        let at = self.argv.iter().position(|a| a == "--gemini-dir").unwrap();
        PathBuf::from(&self.argv[at + 1])
    }

    fn agent(&self) -> String {
        std::fs::read_to_string(self.gemini().join("config/agents/ferb.md")).unwrap_or_default()
    }

    async fn out(&self, v: Value) {
        let mut o = self.out.lock().await;
        if let Some(w) = o.as_mut() {
            let _ = w
                .write_all(format!("{}\n", ferb_py::json::dumps(&v)).as_bytes())
                .await;
        }
    }

    async fn answer_prompt(&self, result: Value) {
        let id = self.prompt.lock().unwrap().take();
        if let Some(id) = id {
            self.out(json!({"jsonrpc": "2.0", "id": id, "result": result}))
                .await;
        }
    }

    fn session_id(&self) -> String {
        format!("s{}", *self.sessions.lock().unwrap())
    }

    async fn receive(&self, msg: Value) {
        self.lines.lock().unwrap().push(msg.clone());
        let id = msg.get("id").cloned().unwrap_or(Value::Null);
        let s = self.session_id();
        match msg["method"].as_str() {
            Some("initialize") => {
                self.out(json!({"jsonrpc": "2.0", "id": id, "result": {"protocolVersion": 1,
                    "agentCapabilities": {"loadSession": true, "promptCapabilities": {"image": true,
                    "audio": false, "embeddedContext": true}, "_meta": {"antigravity": {"tier": true,
                    "systemPrompt": {"append": true}}}}, "agentInfo": {"name": "Antigravity ACP Server",
                    "version": "1.5.19"}}}))
                .await;
            }
            Some("session/new") => {
                // the token file the session's server names, else (a warm-up session) the one the agent names
                let token = msg["params"]["mcpServers"][0]["env"]
                    .as_array()
                    .and_then(|e| e.iter().find(|v| v["name"] == "FERB_RUN_TOKEN_FILE"))
                    .and_then(|v| v["value"].as_str())
                    .map(|p| std::fs::read_to_string(p).unwrap_or_else(|_| "<none>".into()))
                    .unwrap_or_else(|| {
                        let agent = self.agent();
                        let file = agent
                            .lines()
                            .find_map(|l| l.trim().strip_prefix("FERB_RUN_TOKEN_FILE: "))
                            .map(|p| p.trim_matches('"').to_string());
                        match file {
                            Some(f) => {
                                std::fs::read_to_string(f).unwrap_or_else(|_| "<none>".into())
                            }
                            None => "<no tools>".into(),
                        }
                    });
                self.at_session
                    .lock()
                    .unwrap()
                    .push((token, msg["params"]["mcpServers"].clone()));
                if self.session == Session::SignedOut {
                    self.out(json!({"jsonrpc": "2.0", "id": id, "error": {"code": -32000,
                        "message": "Authentication required"}}))
                        .await;
                    return;
                }
                *self.sessions.lock().unwrap() += 1;
                let s = self.session_id();
                self.out(json!({"jsonrpc": "2.0", "id": id, "result": {"sessionId": s, "models": {
                    "availableModels": [{"modelId": "gemini-4-neon-high", "name": "Gemini 4 Neon (High)"},
                        {"modelId": "gemini-3.8-flash-high", "name": "Gemini 3.8 Flash (High)"},
                        {"modelId": "gemini-3.8-flash-low", "name": "Gemini 3.8 Flash (Low)"}],
                    "currentModelId": "gemini-4-neon-high"}}}))
                .await;
                self.out(update(
                    &s,
                    json!({"sessionUpdate": "available_commands_update",
                    "availableCommands": [{"name": "goal", "description": "Run until done."}]}),
                ))
                .await;
            }
            Some("session/set_model") => {
                self.out(json!({"jsonrpc": "2.0", "id": id, "result": {}}))
                    .await;
            }
            Some("session/prompt") => {
                *self.prompt.lock().unwrap() = Some(id);
                self.out(update(
                    &s,
                    json!({"sessionUpdate": "usage_update", "used": 0, "size": 1048576}),
                ))
                .await;
                match self.turn {
                    Turn::Reply => {
                        self.out(chunk(&s, "Hel")).await;
                        self.out(chunk(&s, "lo.")).await;
                        self.out(update(
                            &s,
                            json!({"sessionUpdate": "usage_update", "used": 10193, "size": 1048576}),
                        ))
                        .await;
                        self.answer_prompt(json!({"stopReason": "end_turn", "usage": usage()}))
                            .await;
                    }
                    Turn::FerbTool | Turn::TalkThenTool => {
                        if self.turn == Turn::TalkThenTool {
                            self.out(chunk(&s, "Checking.")).await;
                        }
                        self.out(tool(&s, "tool_call", "mcp_ferb_memory_read", "in_progress"))
                            .await;
                        self.out(tool(
                            &s,
                            "tool_call_update",
                            "mcp_ferb_memory_read",
                            "pending",
                        ))
                        .await;
                        let asked = tool(&s, "tool_call", "mcp_ferb_memory_read", "pending");
                        self.out(json!({"jsonrpc": "2.0", "id": "1", "method": "session/request_permission",
                            "params": {"sessionId": s, "toolCall": asked["params"]["update"],
                            "options": [{"optionId": "allow", "name": "Allow", "kind": "allow_once"},
                                {"optionId": "deny", "name": "Deny", "kind": "reject_once"}]}}))
                            .await;
                    }
                    Turn::BuiltIn => {
                        self.out(tool(&s, "tool_call", "run_command", "in_progress"))
                            .await;
                        self.out(chunk(&s, "Done.")).await;
                        self.answer_prompt(json!({"stopReason": "end_turn", "usage": usage()}))
                            .await;
                    }
                    Turn::BuiltInPermission => {
                        let asked = tool(&s, "tool_call", "run_command", "pending");
                        self.out(json!({"jsonrpc": "2.0", "id": "1", "method": "session/request_permission",
                            "params": {"sessionId": s, "toolCall": asked["params"]["update"],
                            "options": [{"optionId": "allow", "name": "Allow", "kind": "allow_once"}]}}))
                            .await;
                    }
                    Turn::ClientRequest => {
                        self.out(
                            json!({"jsonrpc": "2.0", "id": 7, "method": "fs/read_text_file",
                            "params": {"sessionId": s, "path": "/etc/hosts"}}),
                        )
                        .await;
                    }
                    Turn::Slow => {
                        self.out(chunk(&s, "1\n")).await;
                    }
                    Turn::NoModel => {
                        self.out(chunk(&s, "\n⚠ failed to construct executor: failed to resolve components: unknown component: tool \"x\" not found in registry\n")).await;
                        self.answer_prompt(json!({"stopReason": "end_turn"})).await;
                    }
                    Turn::Silent => {
                        self.out(chunk(&s, "Let me look.")).await;
                        self.out(tool(&s, "tool_call", "mcp_ferb_memory_read", "in_progress"))
                            .await;
                        self.out(tool(
                            &s,
                            "tool_call_update",
                            "mcp_ferb_memory_read",
                            "completed",
                        ))
                        .await;
                        self.answer_prompt(json!({"stopReason": "end_turn", "usage": usage()}))
                            .await;
                    }
                }
            }
            Some("session/cancel") => {
                self.answer_prompt(json!({"stopReason": "cancelled"})).await;
            }
            None if msg.get("result").is_some() => {
                // FERB's answer to the permission request
                let picked = msg["result"]["outcome"]["optionId"].as_str() == Some("allow");
                if picked {
                    self.out(tool(
                        &s,
                        "tool_call_update",
                        "mcp_ferb_memory_read",
                        "in_progress",
                    ))
                    .await;
                    self.out(tool(
                        &s,
                        "tool_call_update",
                        "mcp_ferb_memory_read",
                        "completed",
                    ))
                    .await;
                    self.out(chunk(&s, "Found it.")).await;
                    self.answer_prompt(json!({"stopReason": "end_turn", "usage": usage()}))
                        .await;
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

struct Fake {
    apps: Mutex<Vec<Arc<App>>>,
    versions: Mutex<usize>,
    version: Mutex<String>,
    turn: Mutex<Turn>,
    session: Mutex<Session>,
}

impl Default for Fake {
    fn default() -> Self {
        Fake {
            apps: Mutex::default(),
            versions: Mutex::default(),
            version: Mutex::new("1.5.19\n".into()),
            turn: Mutex::new(Turn::Reply),
            session: Mutex::new(Session::Open),
        }
    }
}

impl Fake {
    fn apps(&self) -> Vec<Arc<App>> {
        self.apps.lock().unwrap().clone()
    }
}

struct FakeSpawner(Arc<Fake>);

impl Spawner for FakeSpawner {
    fn spawn(&self, spec: Spawn) -> std::io::Result<Child> {
        let (tx, _) = watch::channel(None);
        let make = |out| {
            Arc::new(App {
                argv: spec.argv.clone(),
                env: spec.env.clone(),
                cwd: spec.cwd.clone(),
                lines: Mutex::default(),
                at_session: Mutex::default(),
                out: tokio::sync::Mutex::new(out),
                status: tx.clone(),
                turn: *self.0.turn.lock().unwrap(),
                session: *self.0.session.lock().unwrap(),
                prompt: Mutex::default(),
                sessions: Mutex::default(),
            })
        };
        if spec.argv.get(1).map(String::as_str) == Some("--version") {
            *self.0.versions.lock().unwrap() += 1;
            tx.send_replace(Some(0));
            let app = make(None);
            return Ok(Child {
                stdin: None,
                stdout: Some(Box::new(std::io::Cursor::new(
                    self.0.version.lock().unwrap().clone().into_bytes(),
                ))),
                stderr: None,
                control: Arc::new(Control(app)),
            });
        }
        let (stdin_w, stdin_r) = tokio::io::duplex(1 << 20);
        let (out_w, out_r) = tokio::io::duplex(1 << 20);
        let (_err_w, err_r) = tokio::io::duplex(1 << 10);
        let app = make(Some(out_w));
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
            // measured on 1.5.19: agy ends on end of input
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
    std::fs::create_dir_all(&home).unwrap();
    std::fs::create_dir_all(&tmp).unwrap();
    Mac {
        _dir: dir,
        home,
        tmp,
        fake: Arc::new(Fake::default()),
        caches: Arc::new(Caches {
            agy_spares: Arc::new(spares),
            ..Default::default()
        }),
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
        system: "FERB's instructions".into(),
        parts: vec!["stable".into(), "ok no worries".into()],
        cacheable: 1,
        images: vec![],
    }
}

impl Mac {
    /// A run as the daemon would build the front door's (a run token, FERB's memory.read).
    fn rt(&self, mode: Mode, tools: &[&str]) -> AgyRuntime {
        let host = Host {
            spawner: Arc::new(FakeSpawner(self.fake.clone())),
            temp_root: self.tmp.clone(),
            environ: [
                ("PATH", "/usr/bin:/bin"),
                ("HOME", "/Users/someone"),
                ("GEMINI_API_KEY", "test-only-not-a-key"),
                ("GOOGLE_CLOUD_PROJECT", "test-only-project"),
            ]
            .into_iter()
            .map(|(k, v)| (k.to_string(), v.to_string()))
            .collect(),
            token_hex: support::counter(),
            today: Arc::new(|| "2026-11-30".into()),
            caches: self.caches.clone(),
        };
        let tools: Vec<String> = tools.iter().map(|t| t.to_string()).collect();
        let mut rt = AgyRuntime::new(
            PathBuf::from("/opt/agy/bin/agy"),
            mode,
            self.home.clone(),
            MODEL,
            &tools,
            host,
        );
        rt.shim_cmd = Some(vec!["/opt/ferb/bin/ferb".into(), "mcp".into()]);
        rt.effort = Some("low".into());
        rt.monotonic = Arc::new(|| 0.0);
        rt
    }

    fn front(&self) -> AgyRuntime {
        self.rt(Mode::Supervisor, &["memory.read"])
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
        &self.caches.agy_spares
    }

    fn turn(&self, t: Turn) {
        *self.fake.turn.lock().unwrap() = t;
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

/// Every event of the run, its timing left out of the usage (the clock is a stand-in).
async fn finish(started: &mut Started) -> Vec<Value> {
    let mut out = Vec::new();
    while let Some(item) = tokio::time::timeout(Duration::from_secs(5), started.events.next())
        .await
        .expect("an event within 5 s")
    {
        let ev = item.expect("no error raised");
        if ev.kind == K::Progress {
            continue;
        }
        let mut data = Value::Object(ev.data);
        if ev.kind == K::Usage {
            assert!(data["timing"].is_object(), "the usage carries its timing");
            data.as_object_mut().unwrap().remove("timing");
        }
        out.push(json!({"kind": ev.kind.as_str(), "data": data}));
    }
    out
}

async fn run(_m: &Mac, rt: &AgyRuntime) -> (Started, Vec<Value>) {
    let mut started = rt.start(&task(), &request(), TOKEN).await.expect("started");
    let events = finish(&mut started).await;
    (started, events)
}

fn kinds(events: &[Value]) -> Vec<String> {
    events
        .iter()
        .map(|e| e["kind"].as_str().unwrap().to_string())
        .collect()
}

// ---------------------------------------------------------------------------------------------------------------
// the tests
// ---------------------------------------------------------------------------------------------------------------

// decision: RUN-492, RUN-498 — a reply streams as agy writes it, then the turn's usage (agy's input leaves the cached part out,
// its output holds the thoughts), then the answer; agy runs as FERB's own agent in the run's own folder, with only
// FERB's bridge (the run's token by its file), FERB's instructions after agy's, the stable context first
#[tokio::test(start_paused = true)]
async fn a_plain_reply_streams_its_chunks_and_ends_with_its_usage_and_the_answer() {
    let m = mac();
    let rt = m.front();
    let (started, events) = run(&m, &rt).await;
    assert_eq!(
        events,
        vec![
            json!({"kind": "text_delta", "data": {"text": "Hel"}}),
            json!({"kind": "text_delta", "data": {"text": "lo."}}),
            json!({"kind": "usage", "data": {"model": MODEL, "input_tokens": 10153,
                "cached_input_tokens": 7975, "cache_write_tokens": 0, "output_tokens": 40, "reasoning_tokens": 30,
                "cost_usd": events[2]["data"]["cost_usd"], "cost_basis": events[2]["data"]["cost_basis"],
                "billing": "subscription", "cache_write_5m_tokens": 0, "cache_write_1h_tokens": 0,
                "cache_write_reported": true}}),
            json!({"kind": "final", "data": {"text": "Hello.", "returncode": 0,
                "tools_seen": ["mcp_ferb_memory_read"]}}),
        ]
    );
    let app = m.fake.apps()[0].clone();
    // the program: agy's ACP server as FERB's agent, its files in the run's own folder, no telemetry
    let gemini = app.gemini();
    assert_eq!(
        app.argv,
        vec![
            "/opt/agy/bin/agy".to_string(),
            "acp".into(),
            "--agent".into(),
            "ferb".into(),
            "--gemini-dir".into(),
            gemini.to_string_lossy().into(),
            "--log-file".into(),
            gemini.join("agy.log").to_string_lossy().into(),
            "--disable-telemetry".into(),
        ]
    );
    assert!(gemini.starts_with(&m.tmp));
    assert!(gemini
        .parent()
        .unwrap()
        .file_name()
        .unwrap()
        .to_string_lossy()
        .starts_with(agy::RUN_PREFIX));
    assert_eq!(
        app.cwd.as_deref(),
        Some(gemini.parent().unwrap().join("work").as_path())
    );
    // never another sign-in or endpoint: the user's own agy sign-in, found through HOME
    assert!(!app.env.contains_key("GEMINI_API_KEY"));
    assert!(!app.env.contains_key("GOOGLE_CLOUD_PROJECT"));
    assert_eq!(app.env["HOME"], "/Users/someone");
    assert_eq!(
        app.methods(),
        [
            "initialize",
            "session/new",
            "session/set_model",
            "session/prompt"
        ]
    );
    let session = &app.sent("session/new")[0]["params"];
    assert_eq!(session["_meta"]["disableBuiltInTools"], json!(true));
    assert_eq!(
        session["_meta"]["antigravity"]["systemPrompt"]["append"],
        json!("FERB's instructions")
    );
    let token_file = started.handle.state["token_file"]
        .as_str()
        .unwrap()
        .to_string();
    assert_eq!(
        session["mcpServers"],
        json!([{"name": "ferb", "command": "/opt/ferb/bin/ferb", "args": ["mcp"], "env": [
            {"name": "FERB_RUN_TOKEN_FILE", "value": token_file},
            {"name": "FERB_HOME", "value": m.home.to_string_lossy()},
            {"name": "FERB_MCP_SCHEMAS", "value": "gemini"}]}])
    );
    // the bridge started only with this session, the token already written
    assert_eq!(app.at_session.lock().unwrap()[0].0, TOKEN);
    assert_eq!(
        app.sent("session/set_model")[0]["params"]["modelId"],
        json!("gemini-3.8-flash-low")
    );
    assert_eq!(
        app.sent("session/prompt")[0]["params"]["prompt"],
        json!([{"type": "text", "text": "stable\n\nok no worries"}])
    );
    assert_eq!(started.handle.runtime, "agy");
    assert_eq!(
        started.handle.state["model_id"],
        json!("gemini-3.8-flash-low")
    );
    assert_eq!(started.control.context_tokens(), Some(10193));
    // the run's end: agy's input closed (it ends on it, not killed) and its folder gone
    until("the program ended", || app.ended().is_some()).await;
    assert_eq!(app.ended(), Some(0));
    assert!(m.folders().is_empty(), "{:?}", m.folders());
}

// decision: RUN-492, RUN-498 — the final event names the tools the model was offered (the worker reruns an attempt whose
// model had no FERB tool): FERB's declared tools for a run with a token, called or not; none without one, and then
// no bridge at all
#[tokio::test(start_paused = true)]
async fn the_answer_names_the_tools_offered_and_a_run_without_a_token_gets_no_bridge() {
    let m = mac();
    let rt = m.front();
    let mut started = rt.start(&task(), &request(), "").await.unwrap();
    let events = finish(&mut started).await;
    assert_eq!(
        events.last().unwrap()["data"]["tools_seen"],
        json!([]),
        "{events:?}"
    );
    let app = m.fake.apps()[0].clone();
    assert_eq!(
        app.sent("session/new")[0]["params"]["mcpServers"],
        json!([])
    );
    assert!(!app.agent().contains("mcpServers"));
    assert!(started.handle.state.get("token_file").is_none());
}

// decision: RUN-492, RUN-498 — FERB's agent leaves out agy's default components (every built-in tool) and declares FERB's
// bridge as its only server, each of the run's tools up front (agy then offers it as mcp_ferb_<tool>)
#[tokio::test(start_paused = true)]
async fn the_agent_has_no_built_in_tools_and_only_ferbs_server() {
    let m = mac();
    let rt = m.rt(Mode::Worker, &["memory.read", "files.read"]);
    let token = m.tmp.join("t/run-token");
    let agent = rt.agent_file(Some(&token)).unwrap();
    assert_eq!(
        agent,
        format!(
            "---\nname: \"ferb\"\ndescription: \"FERB's runtime: FERB's tools only\"\nexcludeDefaultComponents: true\n\
             inheritMcp: true\nmainAgent: true\nsubagent: false\ncommandExecutionPolicy: off\nmcpServers:\n  - name: \"ferb\"\n\
             \x20   command: \"/opt/ferb/bin/ferb\"\n    args: [\"mcp\"]\n    env:\n      FERB_RUN_TOKEN_FILE: \"{}\"\n\
             \x20     FERB_HOME: \"{}\"\n      FERB_MCP_SCHEMAS: \"gemini\"\n    tools:\n      \"files_read\":\n        eager: true\n      \"memory_read\":\n\
             \x20       eager: true\n---\n# System Prompt\n{}\n",
            token.display(),
            m.home.display(),
            agy::AGENT_PROMPT
        )
    );
    assert_eq!(
        rt.allowed,
        ["mcp_ferb_files_read", "mcp_ferb_memory_read"]
            .into_iter()
            .map(String::from)
            .collect::<BTreeSet<_>>()
    );
    // a run with no token gets no server at all
    let none = rt.agent_file(None).unwrap();
    assert!(!none.contains("mcpServers"));
    assert!(none.contains("excludeDefaultComponents: true"));
    assert_eq!(rt.mcp_server(None).unwrap(), None);
}

// decision: RUN-492, RUN-498, RUN-480 — FERB's own tool is allowed when agy asks, told when it started and when it completed
// (its capability named, agy's own toolSummary left out), and the answer is what agy wrote after it
#[tokio::test(start_paused = true)]
async fn a_ferb_tool_call_is_allowed_and_told_started_and_completed() {
    let m = mac();
    m.turn(Turn::FerbTool);
    let (_started, events) = run(&m, &m.front()).await;
    assert_eq!(
        kinds(&events),
        ["tool_call", "tool_call", "text_delta", "usage", "final"]
    );
    assert_eq!(
        events[0]["data"],
        json!({"tool": "memory_read", "name": "memory.read", "phase": "started", "arguments": {"query": "notes"}})
    );
    assert_eq!(
        events[1]["data"],
        json!({"tool": "memory_read", "name": "memory.read", "phase": "completed",
            "arguments": {"query": "notes"}, "error": false})
    );
    assert_eq!(
        events[4]["data"],
        json!({"text": "Found it.", "returncode": 0, "tools_seen": ["mcp_ferb_memory_read"]})
    );
    let app = m.fake.apps()[0].clone();
    let answer = app
        .lines
        .lock()
        .unwrap()
        .iter()
        .find(|l| l["id"] == "1")
        .cloned()
        .unwrap();
    assert_eq!(
        answer["result"],
        json!({"outcome": {"outcome": "selected", "optionId": "allow"}})
    );
}

// decision: RUN-492, RUN-498 — a worker's text before a tool call is a message of its own, its answer the one after; its
// tool events are the worker path's (tool, status, arguments)
#[tokio::test(start_paused = true)]
async fn a_worker_tells_each_message_and_each_finished_tool() {
    let m = mac();
    m.turn(Turn::TalkThenTool);
    let (_s, events) = run(&m, &m.rt(Mode::Worker, &["memory.read"])).await;
    assert_eq!(
        events
            .iter()
            .filter(|e| e["kind"] != "usage")
            .cloned()
            .collect::<Vec<_>>(),
        vec![
            json!({"kind": "message", "data": {"text": "Checking."}}),
            json!({"kind": "tool_call", "data": {"tool": "memory_read", "status": "completed",
                "arguments": {"query": "notes"}}}),
            json!({"kind": "message", "data": {"text": "Found it."}}),
            json!({"kind": "final", "data": {"text": "Found it.", "returncode": 0,
                "tools_seen": ["mcp_ferb_memory_read"]}}),
        ]
    );
}

// decision: RUN-492, RUN-405 — a tool not FERB's (agy's own, run without asking) stops the run as a violation
// naming it: no answer, the program killed, the folder gone
#[tokio::test(start_paused = true)]
async fn a_built_in_tool_stops_the_run_as_a_violation() {
    let m = mac();
    m.turn(Turn::BuiltIn);
    let (_s, events) = run(&m, &m.front()).await;
    assert_eq!(
        events,
        vec![
            json!({"kind": "violation", "data": {"unexpected_tools": ["run_command"],
            "item": {"kind": "tool_call", "tool": "run_command", "toolCallId": "call_run_command"}}})
        ]
    );
    let app = m.fake.apps()[0].clone();
    until("the program ended", || app.ended().is_some()).await;
    assert_eq!(app.ended(), Some(-9));
    assert!(m.folders().is_empty());
}

// decision: RUN-492, RUN-405 — agy asking to run a tool not FERB's is answered no and stops the run; so does any
// other request of agy's (FERB offers it no files, terminals or questions)
#[tokio::test(start_paused = true)]
async fn a_permission_for_another_tool_or_any_other_request_is_refused_and_stops_the_run() {
    for (turn, expected, answer) in [
        (
            Turn::BuiltInPermission,
            json!({"unexpected_tools": ["run_command"], "item": {"kind": "permission", "tool": "run_command"}}),
            json!({"jsonrpc": "2.0", "id": "1", "result": {"outcome": {"outcome": "cancelled"}}}),
        ),
        (
            Turn::ClientRequest,
            json!({"unexpected_tools": ["client request fs/read_text_file"],
                "item": {"kind": "clientRequest", "method": "fs/read_text_file"}}),
            json!({"jsonrpc": "2.0", "id": 7, "error": {"code": -32601,
                "message": "FERB offers agy no client methods"}}),
        ),
    ] {
        let m = mac();
        m.turn(turn);
        let (_s, events) = run(&m, &m.front()).await;
        assert_eq!(
            events,
            vec![json!({"kind": "violation", "data": expected})],
            "{turn:?}"
        );
        let app = m.fake.apps()[0].clone();
        let lines = app.lines.lock().unwrap().clone();
        assert!(lines.contains(&answer), "{turn:?}: {lines:?}");
        assert!(m.folders().is_empty());
    }
}

// decision: RUN-492, RUN-498 — a cancel ends the turn in agy first (`session/cancel` for its session, answered `cancelled`), so
// nothing more is told and nothing is an error; then agy's input is closed and it ends on it; the folder goes
#[tokio::test(start_paused = true)]
async fn a_cancel_mid_turn_ends_the_turn_in_agy_then_the_program() {
    let m = mac();
    m.turn(Turn::Slow);
    let rt = m.front();
    let mut started = rt.start(&task(), &request(), TOKEN).await.unwrap();
    let first = loop {
        let ev = started.events.next().await.unwrap().unwrap();
        if ev.kind != K::Progress {
            break ev;
        }
    };
    assert_eq!(first.kind, K::TextDelta);
    started.control.cancel().await;
    let app = m.fake.apps()[0].clone();
    assert_eq!(
        app.sent("session/cancel"),
        vec![json!({"jsonrpc": "2.0", "method": "session/cancel", "params": {"sessionId": "s1"}})]
    );
    let rest = finish(&mut started).await;
    assert!(rest.is_empty(), "nothing after the cancel: {rest:?}");
    assert_eq!(
        app.ended(),
        Some(0),
        "ended on its closed input, not killed"
    );
    assert!(m.folders().is_empty());
    assert!(started.control.unreported_usage().is_empty());
}

// decision: RUN-492, RUN-498 — a turn agy couldn't start (no model call: no usage) is an error carrying agy's words, never an
// answer; a turn with no text after its last tool call is an empty answer
#[tokio::test(start_paused = true)]
async fn a_turn_without_a_model_call_or_without_an_answer_is_an_error() {
    let m = mac();
    m.turn(Turn::NoModel);
    let (_s, events) = run(&m, &m.front()).await;
    assert_eq!(kinds(&events), ["text_delta", "error"]);
    let said = events[1]["data"]["message"].as_str().unwrap();
    assert!(
        said.starts_with("agy didn't run the model: ⚠ failed to construct executor"),
        "{said}"
    );
    let m = mac();
    m.turn(Turn::Silent);
    let (_s, events) = run(&m, &m.front()).await;
    assert_eq!(
        events.last().unwrap(),
        &json!({"kind": "error", "data": {"message": "agy ended its turn without an answer", "empty": true}})
    );
}

// decision: RUN-492, RUN-498 — agy without a sign-in is FERB's account fact signed_out (its "Authentication required"); a
// model agy doesn't offer this account is refused by name before any prompt
#[tokio::test(start_paused = true)]
async fn a_missing_sign_in_and_a_model_not_offered_are_account_facts() {
    let m = mac();
    *m.fake.session.lock().unwrap() = Session::SignedOut;
    let Err(e) = m.front().start(&task(), &request(), TOKEN).await else {
        panic!("started without a sign-in")
    };
    assert_eq!(e.account(), "signed_out");
    assert!(m.folders().is_empty());
    let m = mac();
    let mut rt = m.front();
    rt.model = "gemini-9-ultra".into();
    let Err(e) = rt.start(&task(), &request(), TOKEN).await else {
        panic!("started on a model agy doesn't offer")
    };
    assert_eq!(e.account(), "model_not_in_plan");
    assert!(e.to_string().contains("gemini-9-ultra"), "{e}");
    assert!(m.fake.apps()[0].sent("session/prompt").is_empty());
    assert!(m.folders().is_empty());
}

// decision: RUN-492, RUN-498 — the model id agy is given: the model at the call's thinking level, else as named, else at
// agy's default level
#[test]
fn the_model_id_is_the_model_at_the_calls_thinking_level() {
    let offered: Vec<String> = [
        "gemini-3.8-flash-low",
        "gemini-3.8-flash-high",
        "gpt-oss-120b-medium",
    ]
    .into_iter()
    .map(String::from)
    .collect();
    assert_eq!(
        agy::pick_model(&offered, "gemini-3.8-flash", Some("low")).as_deref(),
        Some("gemini-3.8-flash-low")
    );
    assert_eq!(
        agy::pick_model(&offered, "gemini-3.8-flash", None).as_deref(),
        Some("gemini-3.8-flash-high")
    );
    assert_eq!(
        agy::pick_model(&offered, "gemini-3.8-flash", Some("medium")).as_deref(),
        Some("gemini-3.8-flash-high")
    );
    assert_eq!(
        agy::pick_model(&offered, "gpt-oss-120b-medium", Some("low")).as_deref(),
        Some("gpt-oss-120b-medium")
    );
    assert_eq!(
        agy::pick_model(&offered, "gemini-4-neon", Some("low")),
        None
    );
    assert_eq!(agy::base_model("gemini-3.8-flash-low"), "gemini-3.8-flash");
    assert!(agy::limits_for("gemini-3.8-flash-low").is_ok());
    assert!(agy::limits_for("gemini-4-carbon").is_err());
}

// decision: RUN-492, RUN-494 — the version is checked once per binary for every runtime sharing the daemon's caches;
// one older than FERB's floor is refused, and the refusal isn't remembered
#[tokio::test(start_paused = true)]
async fn the_version_is_checked_once_for_every_runtime_sharing_the_daemons_caches() {
    let m = mac();
    *m.fake.version.lock().unwrap() = "1.5.18\n".into();
    let Err(e) = m.front().start(&task(), &request(), TOKEN).await else {
        panic!("an older agy ran")
    };
    assert!(e.to_string().contains("1.5.18"), "{e}");
    assert!(m.fake.apps().is_empty(), "nothing started");
    *m.fake.version.lock().unwrap() = "1.5.20\n".into();
    for _ in 0..3 {
        run(&m, &m.front()).await;
    }
    assert_eq!(*m.fake.versions.lock().unwrap(), 2);
    assert_eq!(m.fake.apps().len(), 3);
    assert!(agy::version_ok("1.6.0"));
    assert!(!agy::version_ok("agy"));
}

// decision: RUN-492, RUN-494 — a program started ahead is today's start up to a warm-up session with no MCP server
// (so FERB's bridge never starts before the run's token); a call with its settings takes it once (only its own
// session then gets the bridge, the token written), and one is started again for the next
#[tokio::test(start_paused = true)]
async fn a_spare_is_taken_once_by_a_call_with_its_settings_and_starts_no_bridge_ahead() {
    let m = mac();
    let mut rt = m.front();
    rt.spare = true;
    rt.prepare(true, "typing");
    until("a spare started", || m.fake.apps().len() == 1).await;
    let spare = m.fake.apps()[0].clone();
    let s = spare.clone();
    until("its warm-up session opened", move || {
        s.methods() == ["initialize", "session/new"]
    })
    .await;
    assert_eq!(
        spare.at_session.lock().unwrap().clone(),
        vec![("<none>".to_string(), json!([]))],
        "the warm-up session has no server and no token exists yet"
    );
    let (started, events) = run(&m, &rt).await;
    assert_eq!(
        kinds(&events),
        ["text_delta", "text_delta", "usage", "final"]
    );
    assert_eq!(started.handle.state["spare"]["taken"], json!(true));
    assert_eq!(
        spare.methods(),
        [
            "initialize",
            "session/new",
            "session/new",
            "session/set_model",
            "session/prompt"
        ],
        "the run went on in the spare's program"
    );
    let at = spare.at_session.lock().unwrap().clone();
    assert_eq!(
        at[1].0, TOKEN,
        "the bridge started with the run's own session"
    );
    assert_eq!(at[1].1[0]["name"], json!("ferb"));
    // its ids go on after the spare's two requests (initialize, the warm-up session)
    assert_eq!(spare.sent("session/new")[1]["id"], json!(3));
    assert_eq!(spare.sent("session/set_model")[0]["id"], json!(4));
    // one started again for the next call like it
    until("a spare started again", || m.fake.apps().len() == 2).await;
    until("it is kept", || m.spares().kept() == 1).await;
    let (again, _) = run(&m, &rt).await;
    assert_eq!(again.handle.state["spare"]["taken"], json!(true));
    assert_eq!(m.fake.apps()[1].sent("session/prompt").len(), 1);
}

// decision: RUN-492, RUN-494, ORCH-781 — a spare is never used for other settings (another tool set is another agent):
// that call starts fresh, and the spare (one front door, one kept) is ended as its settings changed, unused
#[tokio::test(start_paused = true)]
async fn a_spare_is_not_taken_by_a_call_with_other_settings() {
    let m = mac();
    let mut rt = m.front();
    rt.spare = true;
    rt.prepare(true, "typing");
    until("a spare is kept", || {
        m.spares().kept() == 1 && m.fake.apps().len() == 1
    })
    .await;
    let s = m.fake.apps()[0].clone();
    until("its warm-up session opened", move || s.methods().len() == 2).await;
    let mut other = m.rt(Mode::Supervisor, &["files.read"]);
    other.spare = true;
    let (started, _) = run(&m, &other).await;
    let fact = &started.handle.state["spare"];
    assert_eq!(
        (&fact["taken"], &fact["why"], &fact["reason"], &fact["id"]),
        (
            &json!(false),
            &json!("the call's settings changed"),
            &json!("settings_changed"),
            &json!("agy-1")
        )
    );
    assert_eq!(m.fake.apps()[1].sent("session/prompt").len(), 1);
    // the first settings' spare was ended unused
    let first = m.fake.apps()[0].clone();
    until("the other settings' spare ended", move || {
        first.ended().is_some()
    })
    .await;
    assert_eq!(m.fake.apps()[0].sent("session/prompt").len(), 0);
}

// decision: RUN-492, RUN-494 — an unused spare ends after the idle limit (its input closed, its folder gone), and the
// daemon's stop ends every one and starts none again
#[tokio::test(start_paused = true)]
async fn an_idle_spare_ends_and_the_daemons_stop_ends_every_one() {
    let m = mac_with(Spares::with_idle(Duration::from_secs(300)));
    let mut rt = m.front();
    rt.spare = true;
    rt.prepare(true, "typing");
    until("a spare is kept", || m.spares().kept() == 1).await;
    let spare = m.fake.apps()[0].clone();
    assert_eq!(m.folders().len(), 1);
    tokio::time::sleep(Duration::from_secs(301)).await;
    until("it ended", || {
        spare.ended().is_some() && m.folders().is_empty()
    })
    .await;
    assert_eq!(spare.ended(), Some(0), "ended on its closed input");
    assert_eq!(m.spares().kept(), 0);
    rt.prepare(true, "typing");
    until("another is kept", || m.spares().kept() == 1).await;
    m.caches.close_all().await;
    assert_eq!(m.spares().kept(), 0);
    assert!(m.fake.apps()[1].ended().is_some());
    assert!(m.folders().is_empty());
    rt.prepare(true, "typing");
    tokio::time::sleep(Duration::from_millis(50)).await;
    assert_eq!(m.fake.apps().len(), 2, "none started after the stop");
}

// decision: RUN-492, RUN-498 — a run that takes no spares leaves none, and preparing one does nothing
#[tokio::test(start_paused = true)]
async fn a_run_without_spares_starts_fresh_and_leaves_none() {
    let m = mac();
    let rt = m.front();
    rt.prepare(true, "typing");
    run(&m, &rt).await;
    tokio::time::sleep(Duration::from_millis(50)).await;
    assert_eq!(m.fake.apps().len(), 1);
    assert_eq!(m.spares().kept(), 0);
}

// decision: RUN-492, RUN-498 — the owner's own agy, one short reply (no tools, no token): by hand only, with the owner's
// go. It reads agy's own sign-in from his login Keychain; agy refreshes it there itself if it is within 5 minutes of
// expiry, so run it only right after his own agy refreshed. One model request, plus agy's own title request.
#[tokio::test]
#[ignore = "runs the owner's agy: by hand"]
async fn the_owners_agy_answers_one_short_reply() {
    let dir = tempfile::tempdir().unwrap();
    let mut host = Host::system();
    host.temp_root = dir.path().to_path_buf();
    let binary = agy::find_binary(&host.environ).expect("agy is installed");
    let mut rt = AgyRuntime::new(
        binary,
        Mode::Supervisor,
        dir.path().join("ferb-home"),
        "gemini-3.8-flash",
        &[],
        host,
    );
    rt.effort = Some("low".into());
    rt.timeout_s = Some(120.0);
    let request = ModelRequest {
        system: "Answer in one word.".into(),
        parts: vec!["Reply with exactly the word: pong".into()],
        cacheable: 0,
        images: vec![],
    };
    let mut started = rt.start(&task(), &request, "").await.expect("started");
    let mut text = String::new();
    let mut usage = None;
    while let Some(item) = started.events.next().await {
        let ev = item.expect("no error raised");
        match ev.kind {
            K::Final => text = ev.data["text"].as_str().unwrap_or_default().to_string(),
            K::Usage => usage = Some(ev.data.clone()),
            K::Error | K::Violation => panic!("{:?}", ev.data),
            _ => {}
        }
    }
    assert!(text.to_lowercase().contains("pong"), "{text}");
    assert!(usage.is_some(), "agy reported its usage");
    assert_eq!(
        std::fs::read_dir(dir.path()).unwrap().count(),
        0,
        "its folder went"
    );
}

// decision: RUN-499 — Gemini refuses a function declaration whose enum holds "" ("enum[0]: cannot be empty"): agy's
// bridge writes such an enum as a plain string listing every value, "" included; everything else is unchanged
#[test]
fn an_enum_with_an_empty_value_becomes_a_described_string_for_gemini() {
    let mut schema = serde_json::json!({"type": "object", "properties": {
        "repeat": {"type": "string", "enum": ["", "none", "daily"]},
        "day": {"type": "string", "enum": ["", "today"], "description": "When."},
        "kind": {"type": "string", "enum": ["reminder", "timer"]}}});
    ferb_runtimes::mcp_bridge::gemini_schema(&mut schema);
    let p = &schema["properties"];
    assert!(p["repeat"].get("enum").is_none());
    assert_eq!(
        p["repeat"]["description"],
        "One of: \"\", \"none\", \"daily\"."
    );
    assert_eq!(p["day"]["description"], "When. One of: \"\", \"today\".");
    assert_eq!(p["kind"]["enum"], serde_json::json!(["reminder", "timer"]));
}
