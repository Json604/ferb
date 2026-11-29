//! The checker's cached Codex thread: a worker-mode run with a cache role resumes FERB's fixed-id template thread (so
//! its first call carries a prompt_cache_key shared by every check on this Mac and model) with its whole context in
//! the user turn, a template holding only FERB's system prompt, and the effort the turn sends. The planner's cached
//! path is pinned by codex.rs (`codex_matches_python`, Python's recording, unchanged).

mod support;

use std::collections::BTreeSet;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use ferb_core::types::{Identity, RuntimeEventKind, Task, TaskRole};
use ferb_runtimes::codex::{self, CodexRuntime, Host, Mode};
use ferb_runtimes::run::{Adapter, Started};
use serde_json::{json, Value};
use support::*;

const MODEL: &str = "test-model";
const SCOPE: &str = "device-1";
const SYSTEM: &str = "FERB checker instructions";
const TRACE: &str = "TRACE {\"tools\":[{\"type\":\"function\",\"name\":\"mcp__ferb.mac_read\"}]}\n";

fn task() -> Task {
    Task {
        id: "task-1.verify".into(),
        parent_id: Some("task-1".into()),
        goal: "check the step".into(),
        device_id: SCOPE.into(),
        identity: Identity::Owner,
        scopes: BTreeSet::new(),
        role: TaskRole::Verifier,
        request_id: "req-1".into(),
        success_conditions: vec![],
        deadline: None,
    }
}

fn key() -> String {
    codex::cache_thread_id("checker", MODEL, SCOPE)
}

fn thread_result(id: &str, ephemeral: bool) -> Value {
    json!({"thread": {"id": id, "ephemeral": ephemeral}, "model": MODEL, "modelProvider": "ferb_chatgpt",
        "approvalPolicy": "never", "sandbox": {"type": "readOnly", "networkAccess": false}, "instructionSources": []})
}

/// The fake app-server: a resume answered with the checker's thread (or refused), an ephemeral start, a turn.
fn script(resume_refused: bool) -> Value {
    let resume = if resume_refused {
        json!({"id": "$ID", "error": {"code": -32603, "message": "no rollout"}})
    } else {
        json!({"id": "$ID", "result": thread_result(&key(), false)})
    };
    json!({"on": {
        "initialize": [[{"out": {"id": "$ID", "result": {}}}]],
        "thread/resume": [[{"out": resume}]],
        "thread/start": [[{"out": {"id": "$ID", "result": thread_result("th", true)}}]],
        "turn/start": [[{"err": TRACE}, {"out": {"id": "$ID", "result": {"turn": {"id": "tu", "status": "inProgress"}}}}]],
    }})
}

struct Fixture {
    _dir: tempfile::TempDir,
    tmp: PathBuf,
    spawned: Arc<Spawned>,
    notes: Arc<Mutex<Vec<Value>>>,
    rt: CodexRuntime,
}

fn fixture(script: Value, cache_role: Option<&str>, effort: Option<&str>) -> Fixture {
    let dir = tempfile::tempdir().expect("temp");
    let home = dir.path().join("home");
    let tmp = dir.path().join("tmp");
    std::fs::create_dir_all(home.join("codex-home")).unwrap();
    std::fs::create_dir_all(&tmp).unwrap();
    std::fs::write(
        home.join("codex-home/auth.json"),
        "{\"tokens\":{\"refresh_token\":\"test-only-fixture\"}}",
    )
    .unwrap();
    let spawned = Arc::new(Spawned::default());
    let host = Host {
        spawner: Arc::new(FakeSpawner {
            script,
            version: "codex-cli 0.166.0\n".into(),
            keying: Keying::Codex,
            spawned: spawned.clone(),
        }),
        temp_root: tmp.clone(),
        environ: Default::default(),
        token_hex: counter(),
        today: Arc::new(|| "2026-11-16".to_string()),
        caches: Arc::new(Default::default()),
    };
    let mut rt = CodexRuntime::new(
        PathBuf::from("/opt/ferb/codex"),
        Mode::Worker,
        home,
        MODEL,
        &["mac.read".to_string()],
        host,
    );
    rt.shim_cmd = Some(vec!["/opt/ferb/bin/ferb".into(), "mcp".into()]);
    rt.output_schema = Some(json!({"type": "object", "properties": {"ok": {"type": "boolean"}}}));
    rt.effort = effort.map(str::to_string);
    rt.cache_role = cache_role.map(str::to_string);
    rt.cache_scope = SCOPE.into();
    rt.monotonic = Arc::new(|| 0.0);
    let notes: Arc<Mutex<Vec<Value>>> = Arc::default();
    for (name, slot) in [("skipped", 0), ("fallback", 1)] {
        let n = notes.clone();
        let f: codex::TaskNote = Arc::new(move |t: &str, w: &str| {
            n.lock().unwrap().push(json!([name, t, w]));
        });
        match slot {
            0 => rt.on_cache_skipped = Some(f),
            _ => rt.on_cache_fallback = Some(f),
        }
    }
    // a checker's cache never asks the planner's developer-role question
    rt.cache_refusal = Some(Arc::new(|_t: &Task| {
        panic!("a worker-mode run asked for the refusal")
    }));
    Fixture {
        _dir: dir,
        tmp,
        spawned,
        notes,
        rt,
    }
}

fn request() -> ferb_core::types::ModelRequest {
    // stable parts exist, yet a worker-mode run never moves them to the developer role
    request_of(
        &json!({"system": SYSTEM, "parts": ["the step and its evidence", "the step's result"],
        "cacheable": 1}),
    )
}

/// The JSON-RPC requests the run sent, by method.
fn sent(f: &Fixture, method: &str) -> Vec<Value> {
    f.spawned
        .apps
        .lock()
        .unwrap()
        .iter()
        .flat_map(|a| a.lines.lock().unwrap().clone())
        .filter_map(|l| serde_json::from_str::<Value>(&l).ok())
        .filter(|m| m["method"] == method)
        .map(|m| m["params"].clone())
        .collect()
}

fn codex_home(f: &Fixture) -> PathBuf {
    let specs = f.spawned.specs.lock().unwrap();
    let app = specs
        .iter()
        .find(|s| s.argv.get(1).is_some_and(|a| a == "app-server"));
    PathBuf::from(&app.expect("an app-server").env["CODEX_HOME"])
}

async fn start(f: &Fixture) -> Started {
    f.rt.start(&task(), &request(), "private-token")
        .await
        .unwrap_or_else(|e| panic!("start: {e}"))
}

fn template(path: &Path) -> Vec<Value> {
    std::fs::read_to_string(path)
        .expect("the template exists while the run lives")
        .lines()
        .map(|l| serde_json::from_str(l).unwrap())
        .collect()
}

// decision: RUN-416, RUN-466, RUN-467
#[tokio::test(flavor = "current_thread")]
async fn a_checker_resumes_its_fixed_thread_with_its_whole_context_in_the_user_turn() {
    let f = fixture(script(false), Some("checker"), None);
    let mut started = start(&f).await;
    assert_eq!(started.handle.state["context_role"], "user");
    assert!(sent(&f, "thread/start").is_empty(), "no ephemeral thread");
    let [resume] = sent(&f, "thread/resume").try_into().expect("one resume");
    let home = codex_home(&f);
    assert_eq!(resume["threadId"], json!(key()));
    assert!(Path::new(resume["path"].as_str().unwrap()).starts_with(&home));
    assert_eq!(resume["developerInstructions"], "");
    assert_eq!(resume["baseInstructions"], SYSTEM);
    assert_eq!(
        (
            &resume["approvalPolicy"],
            &resume["sandbox"],
            &resume["model"],
            &resume["modelProvider"]
        ),
        (
            &json!("never"),
            &json!("read-only"),
            &json!(MODEL),
            &json!("ferb_chatgpt")
        )
    );
    let [turn] = sent(&f, "turn/start").try_into().expect("one turn");
    assert_eq!(turn["threadId"], json!(key()));
    assert_eq!(
        turn["input"],
        json!([{"type": "text", "text": "the step and its evidence\n\nthe step's result"}])
    );
    assert!(
        turn.get("effort").is_none(),
        "a checker without an effort sends none"
    );
    // the template holds FERB's own instructions only: no task, page or tool content
    let lines = template(Path::new(resume["path"].as_str().unwrap()));
    assert_eq!(lines.len(), 2);
    assert_eq!(lines[0]["type"], "session_meta");
    assert_eq!(lines[0]["payload"]["base_instructions"]["text"], SYSTEM);
    assert_eq!(lines[1]["type"], "turn_context");
    let text = lines.iter().map(|l| l.to_string()).collect::<String>();
    assert!(!text.contains("the step"), "no context in the template");
    assert_eq!(
        lines[1]["payload"]["effort"],
        Value::Null,
        "the effort the turn sends: none"
    );
    // the MCP tools and the read-only, never-approve settings are the command's, the same on either path
    let specs = f.spawned.specs.lock().unwrap().clone();
    let argv = &specs.last().unwrap().argv;
    assert!(argv
        .iter()
        .any(|a| a.starts_with("mcp_servers.ferb.command=")));
    assert!(f.notes.lock().unwrap().is_empty(), "no skip, no fallback");
    // the turn ends with its answer as on the ephemeral path
    let app = f.spawned.apps.lock().unwrap().last().cloned().unwrap();
    let k = key();
    app.apply(
        &[
            json!({"out": {"method": "item/completed", "params": {"threadId": k, "turnId": "tu", "item": {
                "type": "agentMessage", "id": "a", "phase": "final_answer", "text": "{\"ok\":true}"}}}}),
            json!({"out": {"method": "turn/completed", "params": {"threadId": k, "turn": {
                "id": "tu", "status": "completed", "error": null}}}}),
        ],
        None,
    )
    .await;
    let mut kinds = Vec::new();
    while let Some(item) = tokio::time::timeout(Duration::from_secs(5), started.events.next())
        .await
        .expect("an event within 5 s")
    {
        kinds.push(item.expect("no error").kind);
    }
    assert_eq!(kinds.last(), Some(&RuntimeEventKind::Final));
    started.control.cancel().await;
    assert!(
        !home.exists(),
        "the run's folder, its template with it, is gone"
    );
}

// decision: RUN-467
#[tokio::test(flavor = "current_thread")]
async fn the_template_effort_is_the_effort_the_turn_sends() {
    let f = fixture(script(false), Some("checker"), Some("high"));
    let started = start(&f).await;
    let [resume] = sent(&f, "thread/resume").try_into().expect("one resume");
    let [turn] = sent(&f, "turn/start").try_into().expect("one turn");
    assert_eq!(turn["effort"], "high");
    let lines = template(Path::new(resume["path"].as_str().unwrap()));
    assert_eq!(lines[1]["payload"]["effort"], "high");
    started.control.cancel().await;
}

// decision: RUN-416, RUN-467
#[tokio::test(flavor = "current_thread")]
async fn a_refused_resume_falls_back_to_the_ephemeral_thread_and_says_why() {
    let cached = fixture(script(true), Some("checker"), None);
    let started = start(&cached).await;
    assert_eq!(started.handle.state["context_role"], "user");
    assert_eq!(
        *cached.notes.lock().unwrap(),
        vec![json!([
            "fallback",
            "task-1.verify",
            "Codex could not complete thread/resume: no rollout (code -32603)"
        ])]
    );
    started.control.cancel().await;
    // the ephemeral path is today's, byte for byte: the same thread/start and turn/start as a run without a cache
    let plain = fixture(script(false), None, None);
    let p = start(&plain).await;
    assert!(sent(&plain, "thread/resume").is_empty());
    p.control.cancel().await;
    let strip = |v: Vec<Value>, root: &Path| -> Value {
        let text = serde_json::to_string(&v).unwrap();
        let paths = Paths {
            root: root.to_path_buf(),
            home: root.join("unused"),
            tmp: root.to_path_buf(),
        };
        serde_json::from_str(&paths.text(&text)).unwrap()
    };
    for method in ["thread/start", "turn/start"] {
        assert_eq!(
            strip(sent(&cached, method), &cached.tmp),
            strip(sent(&plain, method), &plain.tmp),
            "{method}"
        );
    }
    assert_eq!(sent(&cached, "turn/start")[0]["threadId"], "th");
}

// decision: RUN-467
#[tokio::test(flavor = "current_thread")]
async fn checks_at_once_each_write_their_own_template() {
    let a = fixture(script(false), Some("checker"), None);
    let mut b = fixture(script(false), Some("checker"), None);
    // both runs under one temporary folder, as the daemon's are
    b.rt.host.temp_root = a.tmp.clone();
    let (ra, rb) = tokio::join!(start(&a), start(&b));
    let pa = sent(&a, "thread/resume")[0]["path"]
        .as_str()
        .unwrap()
        .to_string();
    let pb = sent(&b, "thread/resume")[0]["path"]
        .as_str()
        .unwrap()
        .to_string();
    assert_ne!(pa, pb, "one template per run, in the run's own CODEX_HOME");
    assert_ne!(codex_home(&a), codex_home(&b));
    assert!(
        pa.contains(&key()) && pb.contains(&key()),
        "one thread id, one cache key"
    );
    assert!(Path::new(&pa).exists() && Path::new(&pb).exists());
    ra.control.cancel().await;
    assert!(
        Path::new(&pb).exists(),
        "one run's end leaves the other's template"
    );
    rb.control.cancel().await;
}

// ---------- the stable prefix across app-servers (RUN-488, journal 298) ----------

const FRONT_SYSTEM: &str = "FERB front door instructions";

/// What FERB hands one app-server that decides what Codex sends first: the thread id (Codex's `prompt_cache_key`,
/// measured on Codex 0.166.0's requests), the base instructions, the developer instructions (their own developer
/// message, after the instructions and the tools) and the turn's text (the user message, last).
#[derive(Debug, Clone, PartialEq)]
struct Prefix {
    key: String,
    base: String,
    developer: String,
    text: String,
}

fn prefix_of(f: &Fixture) -> Prefix {
    let thread = sent(f, "thread/resume")
        .into_iter()
        .chain(sent(f, "thread/start"))
        .next()
        .expect("a thread");
    let [turn] = sent(f, "turn/start").try_into().expect("one turn");
    Prefix {
        key: turn["threadId"].as_str().unwrap_or_default().into(),
        base: thread["baseInstructions"]
            .as_str()
            .unwrap_or_default()
            .into(),
        developer: thread["developerInstructions"]
            .as_str()
            .unwrap_or_default()
            .into(),
        text: turn["input"][0]["text"].as_str().unwrap_or_default().into(),
    }
}

/// The guard: the later turn, in its own app-server, opens with the earlier one's bytes: the same cache key and
/// instructions, and the earlier turn's stable parts as the start of a message of their own (so the provider's cache
/// of the earlier request reaches past the instructions), never inside the turn's changing text.
fn assert_stable_prefix(before: &Prefix, after: &Prefix, stable: &str) {
    assert_eq!(
        before.key, after.key,
        "a new cache key (thread id) in each app-server: a request is routed apart from the last one's cache"
    );
    assert_eq!(before.base, after.base, "the instructions changed");
    assert!(
        before.developer.contains(stable),
        "the stable parts are not in a message of their own: {before:?}"
    );
    assert!(
        after.developer.starts_with(&before.developer),
        "the next turn's stable message doesn't repeat this one's bytes"
    );
    assert!(
        !before.text.contains(stable) && !after.text.contains(stable),
        "the stable parts are in the turn's changing text"
    );
}

/// The fake app-server of one message: its own ephemeral thread id (each real one makes a new one), the front door's
/// cached thread on resume.
fn front_script(ephemeral: &str) -> Value {
    let front = codex::cache_thread_id("front", MODEL, SCOPE);
    json!({"on": {
        "initialize": [[{"out": {"id": "$ID", "result": {}}}]],
        "thread/resume": [[{"out": {"id": "$ID", "result": thread_result(&front, false)}}]],
        "thread/start": [[{"out": {"id": "$ID", "result": thread_result(ephemeral, true)}}]],
        "turn/start": [[{"err": TRACE}, {"out": {"id": "$ID", "result": {"turn": {"id": "tu", "status": "inProgress"}}}}]],
    }})
}

/// One front-door message's runtime as the daemon builds it (ferb-daemon runtimes `build_runtime` for the
/// orchestrator with no answer form; `cache_role` as it sets it): a supervisor run in plain mode, its own instance,
/// Host and app-server.
fn front_fixture(cache_role: Option<&str>, ephemeral: &str) -> Fixture {
    let mut f = fixture(front_script(ephemeral), cache_role, None);
    f.rt.mode = Mode::Supervisor;
    f.rt.output_schema = None;
    // an owner's chat turn: the daemon's refusal says nothing
    f.rt.cache_refusal = Some(Arc::new(|_t: &Task| String::new()));
    f
}

fn front_task() -> Task {
    Task {
        id: "req-1".into(),
        parent_id: None,
        goal: "chat turn".into(),
        device_id: SCOPE.into(),
        identity: Identity::Owner,
        scopes: BTreeSet::new(),
        role: TaskRole::Mixed,
        request_id: "req-1".into(),
        success_conditions: vec![],
        deadline: None,
    }
}

const STABLE: [&str; 2] = [
    "Layer 1 — stable device and capabilities",
    "Layer 5 — conversation:",
];

/// Two consecutive front-door turns: the second's conversation adds the first exchange after the first's cached
/// blocks; each has its own changing tail (ferb-supervisor's planner blocks, as its context guard holds them).
fn front_requests() -> [ferb_core::types::ModelRequest; 2] {
    let first = request_of(
        &json!({"system": FRONT_SYSTEM, "cacheable": 2, "parts": [STABLE[0], STABLE[1],
        "Layer 2 — right now: 10:00", "Layer 5 — owner's complete new message:\nfind me a table",
        "Context budget: 1"]}),
    );
    let second = request_of(
        &json!({"system": FRONT_SYSTEM, "cacheable": 4, "parts": [STABLE[0], STABLE[1],
        "[c1] Owner: find me a table", "[c2] FERB: Which restaurant?", "Layer 2 — right now: 10:01",
        "Layer 5 — owner's complete new message:\nthe noodle bar", "Context budget: 2"]}),
    );
    [first, second]
}

/// Each turn in its own runtime instance and app-server, as FERB.app runs a message; their prefixes.
async fn two_front_turns(cache_role: Option<&str>) -> [Prefix; 2] {
    let [first, second] = front_requests();
    let mut out = Vec::new();
    for (n, request) in [first, second].iter().enumerate() {
        let f = front_fixture(cache_role, &format!("th-{n}"));
        let started =
            f.rt.start(&front_task(), request, "private-token")
                .await
                .unwrap_or_else(|e| panic!("start: {e}"));
        let role = if cache_role.is_some() {
            "developer"
        } else {
            "user"
        };
        assert_eq!(started.handle.state["context_role"], role);
        out.push(prefix_of(&f));
        started.control.cancel().await;
        assert!(f.notes.lock().unwrap().is_empty(), "no skip, no fallback");
    }
    out.try_into().unwrap()
}

// decision: RUN-416, RUN-488
#[tokio::test(flavor = "current_thread")]
async fn two_front_door_turns_in_two_app_servers_open_with_the_same_bytes() {
    let stable = STABLE.join("\n\n");
    let [a, b] = two_front_turns(Some("front")).await;
    assert_stable_prefix(&a, &b, &stable);
    assert_eq!(a.key, codex::cache_thread_id("front", MODEL, SCOPE));
    assert_eq!(
        a.text,
        "Layer 2 — right now: 10:00\n\nLayer 5 — owner's complete new message:\nfind me a table\n\nContext budget: 1",
        "the turn's text is its changing tail only"
    );
    // the build FERB.app had until RUN-488 (no cache role for the front door): a new key per message and the stable
    // parts inside the user message, after which the provider never reused more than the instructions and tools
    // (the owner's records: every first request 0 or 7,296 cached tokens of 14-24k, 2026-11-27..29)
    let [old_a, old_b] = two_front_turns(None).await;
    let said = std::panic::catch_unwind(|| assert_stable_prefix(&old_a, &old_b, &stable))
        .unwrap_err()
        .downcast_ref::<String>()
        .cloned()
        .unwrap_or_default();
    assert!(said.contains("a new cache key"), "{said}");
    assert!(old_a.text.starts_with(&stable) && old_a.developer.is_empty());
}

// decision: RUN-488
#[tokio::test(flavor = "current_thread")]
async fn two_worker_starts_in_two_app_servers_hand_codex_the_same_bytes() {
    // a worker with no cache role (the build before RUN-495) keeps its own ephemeral thread: what FERB hands each app-server is the same bytes but
    // for the run's own folder, which Codex 0.166.0 doesn't send to the model (its worker-mode environment context
    // holds the date and the time zone only, measured)
    let mut seen = Vec::new();
    for n in 0..2 {
        let f = fixture(front_script(&format!("th-{n}")), None, None);
        let started = start(&f).await;
        let strip = |v: Vec<Value>| -> Value {
            let text = serde_json::to_string(&v).unwrap();
            let paths = Paths {
                root: f.tmp.clone(),
                home: f.tmp.join("unused"),
                tmp: f.tmp.clone(),
            };
            serde_json::from_str(&paths.text(&text)).unwrap()
        };
        let mut turn = strip(sent(&f, "turn/start"));
        turn[0]["threadId"] = json!("(its own)");
        seen.push((strip(sent(&f, "thread/start")), turn));
        started.control.cancel().await;
    }
    assert_eq!(seen[0], seen[1]);
}

// ---------- a one-turn call's fixed thread (RUN-489) ----------

/// The daemon's thread name for a one-turn call (ferb-daemon `cache::codex_role`: role and answer form).
const ONE_TURN_ROLE: &str = "orchestrator.0a1b2c3d";
const ONE_TURN_SYSTEM: &str = "FERB worker-question instructions";
const ONE_TURN_WHY: &str = "a one-turn call keeps its context in the user turn";

fn one_turn_script(ephemeral: &str) -> Value {
    let id = codex::cache_thread_id(ONE_TURN_ROLE, MODEL, SCOPE);
    json!({"on": {
        "initialize": [[{"out": {"id": "$ID", "result": {}}}]],
        "thread/resume": [[{"out": {"id": "$ID", "result": thread_result(&id, false)}}]],
        "thread/start": [[{"out": {"id": "$ID", "result": thread_result(ephemeral, true)}}]],
        "turn/start": [[{"err": TRACE}, {"out": {"id": "$ID", "result": {"turn": {"id": "tu", "status": "inProgress"}}}}]],
    }})
}

/// Two one-turn calls (a worker's question each), each in its own runtime instance and app-server as the daemon
/// builds them: supervisor mode, an answer form, the daemon's standing refusal (ferb-daemon `cache_hooks`).
async fn two_one_turn_calls(cache_role: Option<&str>) -> [Prefix; 2] {
    let mut out = Vec::new();
    for (n, question) in ["which file?", "which folder?"].iter().enumerate() {
        let mut f = fixture(one_turn_script(&format!("th-{n}")), cache_role, None);
        f.rt.mode = Mode::Supervisor;
        f.rt.cache_refusal = Some(Arc::new(|_t: &Task| ONE_TURN_WHY.to_string()));
        let request = request_of(&json!({"system": ONE_TURN_SYSTEM, "cacheable": 1,
            "parts": ["Layer 1 — stable device and capabilities", format!("Worker question (data): {question}")]}));
        let started =
            f.rt.start(&front_task(), &request, "")
                .await
                .unwrap_or_else(|e| panic!("start: {e}"));
        assert_eq!(started.handle.state["context_role"], "user");
        out.push(prefix_of(&f));
        started.control.cancel().await;
        let notes = f.notes.lock().unwrap().clone();
        if cache_role.is_some() {
            assert_eq!(notes, vec![json!(["skipped", "req-1", ONE_TURN_WHY])]);
        }
    }
    out.try_into().unwrap()
}

// decision: RUN-489, RUN-490
#[tokio::test(flavor = "current_thread")]
async fn two_one_turn_calls_in_two_app_servers_share_one_key_and_keep_their_context_in_the_user_turn(
) {
    let [a, b] = two_one_turn_calls(Some(ONE_TURN_ROLE)).await;
    // one key for both, the instructions the same, nothing in the developer role (only the key changed)
    assert_eq!(a.key, codex::cache_thread_id(ONE_TURN_ROLE, MODEL, SCOPE));
    assert_eq!((&a.key, &a.base), (&b.key, &b.base));
    assert_eq!(a.base, ONE_TURN_SYSTEM);
    assert!(a.developer.is_empty() && b.developer.is_empty(), "{a:?}");
    assert!(
        a.text.starts_with("Layer 1") && a.text.ends_with("which file?"),
        "{a:?}"
    );
    // the build before RUN-489 (no cache role): a new key per call, so the provider's cache of the instructions and
    // tools was reached only by chance (the owner's records 2026-11-18..29: a worker's question, the not-done router,
    // the playbooks and the profile pass reused nothing on Codex)
    let [old_a, old_b] = two_one_turn_calls(None).await;
    assert_ne!(old_a.key, old_b.key);
    // what the model reads is the same either way
    assert_eq!(
        (&old_a.base, &old_a.developer, &old_a.text),
        (&a.base, &a.developer, &a.text)
    );
}

// ---------- a worker run's fixed thread (RUN-495) ----------

/// The daemon's thread name for a worker run (ferb-daemon `cache::codex_role`: the role as given, one per worker
/// type).
const WORKER_ROLE: &str = "worker:default";
const WORKER_SYSTEM: &str = "FERB worker instructions";

fn worker_script(ephemeral: &str) -> Value {
    let id = codex::cache_thread_id(WORKER_ROLE, MODEL, SCOPE);
    json!({"on": {
        "initialize": [[{"out": {"id": "$ID", "result": {}}}]],
        "thread/resume": [[{"out": {"id": "$ID", "result": thread_result(&id, false)}}]],
        "thread/start": [[{"out": {"id": "$ID", "result": thread_result(ephemeral, true)}}]],
        "turn/start": [[{"err": TRACE}, {"out": {"id": "$ID", "result": {"turn": {"id": "tu", "status": "inProgress"}}}}]],
    }})
}

fn worker_task(n: usize) -> Task {
    Task {
        id: format!("task-{n}"),
        parent_id: None,
        goal: "a worker run".into(),
        device_id: SCOPE.into(),
        identity: Identity::Owner,
        scopes: BTreeSet::new(),
        role: TaskRole::Mixed,
        request_id: format!("req-{n}"),
        success_conditions: vec![],
        deadline: None,
    }
}

const WORKER_GOALS: [&str; 2] = ["Goal: find the invoice", "Goal: rename the holiday photos"];

/// Two worker runs of two different tasks, each in its own runtime instance and app-server (its own CODEX_HOME), as
/// the daemon builds them: worker mode, the worker's answer form, `cache_role` as the daemon sets it. Each one's
/// prefix, the folder it ran in and (resumed) the template it resumed, read while it lived.
async fn two_worker_runs(cache_role: Option<&str>) -> Vec<(Prefix, PathBuf, Option<Vec<Value>>)> {
    let mut out = Vec::new();
    for (n, goal) in WORKER_GOALS.iter().enumerate() {
        let f = fixture(worker_script(&format!("th-{n}")), cache_role, None);
        let request = request_of(&json!({"system": WORKER_SYSTEM, "cacheable": 1,
            "parts": ["Layer 1 — stable device and capabilities", goal]}));
        let started =
            f.rt.start(&worker_task(n), &request, "private-token")
                .await
                .unwrap_or_else(|e| panic!("start: {e}"));
        // a worker-mode run: never the developer role (the fixture's refusal panics if it is asked)
        assert_eq!(started.handle.state["context_role"], "user");
        let home = codex_home(&f);
        let template = sent(&f, "thread/resume").first().map(|resume| {
            assert_eq!(resume["developerInstructions"], "");
            assert_eq!(resume["excludeTurns"], true);
            let path = PathBuf::from(resume["path"].as_str().unwrap());
            assert!(
                path.starts_with(&home),
                "the template is in the run's own folder"
            );
            template(&path)
        });
        out.push((prefix_of(&f), home.clone(), template));
        started.control.cancel().await;
        assert!(
            !home.exists(),
            "the run's folder, its template and turn with it, is gone"
        );
        assert!(f.notes.lock().unwrap().is_empty(), "no skip, no fallback");
    }
    out
}

// decision: RUN-495
#[tokio::test(flavor = "current_thread")]
async fn two_worker_runs_in_two_app_servers_share_one_key_and_carry_no_history_of_each_other() {
    let runs = two_worker_runs(Some(WORKER_ROLE)).await;
    let [(a, home_a, Some(template_a)), (b, home_b, Some(template_b))] = &runs[..] else {
        panic!("both resumed the worker type's thread: {runs:?}");
    };
    // one key for both runs, the instructions the same, nothing in the developer role
    assert_eq!(a.key, codex::cache_thread_id(WORKER_ROLE, MODEL, SCOPE));
    assert_eq!((&a.key, &a.base), (&b.key, &b.base));
    assert_eq!(a.base, WORKER_SYSTEM);
    assert!(a.developer.is_empty() && b.developer.is_empty(), "{a:?}");
    // each run's own context is its user turn; the second carries nothing of the first
    assert!(a.text.ends_with(WORKER_GOALS[0]), "{a:?}");
    assert!(b.text.ends_with(WORKER_GOALS[1]), "{b:?}");
    assert!(!b.text.contains(WORKER_GOALS[0]), "{b:?}");
    // the shared part is the id only: each run resumes a fresh two-line template of FERB's own instructions, written
    // in its own folder, which goes with that run
    assert_ne!(home_a, home_b);
    for (template, other) in [(template_a, WORKER_GOALS[1]), (template_b, WORKER_GOALS[0])] {
        assert_eq!(template.len(), 2, "{template:?}");
        assert_eq!(
            template[0]["payload"]["base_instructions"]["text"],
            WORKER_SYSTEM
        );
        let text = template.iter().map(|l| l.to_string()).collect::<String>();
        assert!(!text.contains("Goal:") && !text.contains(other), "{text}");
    }
    // the same two lines but for the run's own work folder (the template's cwd)
    let no_cwd = |t: &[Value]| -> Vec<Value> {
        let mut t = t.to_vec();
        for line in &mut t {
            line["payload"].as_object_mut().unwrap().remove("cwd");
        }
        t
    };
    assert_eq!(no_cwd(template_a), no_cwd(template_b));
    // the build before RUN-495 (no cache role, RUN-491): an ephemeral thread per run, so a new key every run, and
    // the same model-facing bytes
    let old = two_worker_runs(None).await;
    let [(old_a, _, None), (old_b, _, None)] = &old[..] else {
        panic!("the old build starts an ephemeral thread: {old:?}");
    };
    assert_ne!(old_a.key, old_b.key);
    assert_eq!(
        (&old_a.base, &old_a.developer, &old_a.text),
        (&a.base, &a.developer, &a.text)
    );
}
