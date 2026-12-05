//! `ferb/daemon/areas/runtimes.py` against the Python daemon: the signed-out `runtimes` scenario and the keys calls
//! of engine/fixtures/daemon (rpc_transcripts.json), and the six scenarios engine/fixtures/daemon-b/runtimes.py recorded
//! past them (signed in, keys stored and moved, checks passing and failing, a model and effort saved, a switch
//! answered, the Claude sign-in). Every answer line is compared byte for byte, and so are the journal rows, the
//! published events, every seam call FERB made (builds, starts, cancels, tokens, task holds, spans, gateway forgets,
//! model lists, offers), config.toml and the fake Keychain afterwards.
// decision: GATE-543, GATE-547, RUN-424, RUN-429, RUN-439, RUN-463, DMN-580, ORCH-315, APP-882

mod b_support;

use std::collections::{BTreeSet, HashMap, VecDeque};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use b_support::{fixture, line_text, replay, scenario, Daemon, Home};
use ferb_core::errors::FerbError;
use ferb_core::interfaces::Clock as _;
use ferb_core::types::{Identity, ModelRequest, RunHandle, RuntimeEvent, RuntimeEventKind, Task};
use ferb_core::when::DateTime;
use ferb_daemon::areas_b::runtimes::check::CheckTool;
use ferb_daemon::areas_b::runtimes::keys::{HelperError, KeyHelper, Security};
use ferb_daemon::areas_b::runtimes::{
    self, Build, Built, CheckHost, Deps, Factory, JournalReads, ModelLists, Programs, Runtimes,
    State, Supervisor, ToolRegistry,
};
use ferb_identity::Secret;
use ferb_rpc::{BoxFuture, HandlerError};
use ferb_runtimes::error::{Raised, RuntimeError};
use ferb_runtimes::gen::EventStream;
use ferb_runtimes::run::{Adapter, RunControl, Started};
use serde_json::{json, Map, Value};
use sha2::{Digest, Sha256};

// ---------- the fakes, each logging what Python's recorder logged ----------

#[derive(Default)]
struct World {
    log: Mutex<Vec<Value>>,
    script: Mutex<VecDeque<Value>>,
    tools: Mutex<HashMap<String, Arc<dyn CheckTool>>>,
    lists: Mutex<Map<String, Value>>,
    offers: Mutex<Map<String, Value>>,
    helper_items: Mutex<Map<String, Value>>,
    security_items: Mutex<Map<String, Value>>,
    reads: Mutex<Vec<String>>,
    delete_fails: Mutex<bool>,
    /// The Python fixture's stand-in: the helper is never found.
    no_helper: bool,
    ids: Mutex<u64>,
    claude_cli: Option<PathBuf>,
    home: Option<Arc<Home>>,
    /// ORCH-781: the factory readies the front door when its AI changes (the recordings' factory doesn't).
    readies: std::sync::atomic::AtomicBool,
}

impl World {
    fn log(&self, entry: Value) {
        self.log.lock().unwrap().push(entry);
    }
}

#[derive(Clone)]
struct W(Arc<World>);

fn sha(data: &[u8]) -> String {
    hex::encode(Sha256::digest(data))
}

fn exc(spec: &Value) -> RuntimeError {
    let (cls, words) = (
        spec[0].as_str().unwrap(),
        spec[1].as_str().unwrap().to_string(),
    );
    match cls {
        "Unsupported" => RuntimeError::Ferb(FerbError::Unsupported(words)),
        other => RuntimeError::Raised(Raised::new(other, words)),
    }
}

struct Control(W);

impl RunControl for Control {
    fn steer<'a>(
        &'a self,
        _message: &'a str,
    ) -> ferb_core::interfaces::BoxFuture<'a, Result<(), RuntimeError>> {
        Box::pin(async { Err(RuntimeError::unsupported("no steering in a check")) })
    }
    fn cancel(&self) -> ferb_core::interfaces::BoxFuture<'_, ()> {
        self.0 .0.log(json!(["cancel"]));
        Box::pin(async {})
    }
}

/// The scripted runtime, and whether its schema has ORCH-652's gaps (a worker report's or a check's).
struct Scripted(W, bool);

impl Adapter for Scripted {
    fn name(&self) -> &str {
        "scripted"
    }
    fn prepare(&self, with_token: bool, trigger: &str) {
        self.0 .0.log(json!(["prepare", with_token, trigger]));
    }
    fn start<'a>(
        &'a self,
        task: &'a Task,
        request: &'a ModelRequest,
        run_token: &'a str,
    ) -> ferb_core::interfaces::BoxFuture<'a, Result<Started, RuntimeError>> {
        Box::pin(async move {
            let w = self.0.clone();
            let entry =
                w.0.script
                    .lock()
                    .unwrap()
                    .pop_front()
                    .expect("a script entry for this start");
            let images: Vec<Value> = request
                .images
                .iter()
                .map(|i| json!({"sha256": sha(&i.data), "png_hex": hex::encode(&i.data), "reference": i.reference,
                                "mime": i.mime}))
                .collect();
            w.0.log(json!(["start", {"task_id": task.id, "parent_id": task.parent_id, "goal": task.goal,
                "device_id": task.device_id, "identity": task.identity, "scopes": task.scopes, "role": task.role,
                "request_id": task.request_id, "system": request.system, "parts": request.parts,
                "cacheable": request.cacheable, "images": images, "token": !run_token.is_empty()}]));
            if let Some(spec) = entry.get("raise") {
                return Err(exc(spec));
            }
            let body = w.clone();
            let gaps = self.1;
            let events = EventStream::spawn(move |mut y| async move {
                for t in entry
                    .get("tools")
                    .and_then(Value::as_array)
                    .cloned()
                    .unwrap_or_default()
                {
                    let tool = body
                        .0
                        .tools
                        .lock()
                        .unwrap()
                        .get(t[0].as_str().unwrap())
                        .cloned()
                        .unwrap();
                    tool.run(t[1].as_object().unwrap());
                }
                for e in entry
                    .get("events")
                    .and_then(Value::as_array)
                    .cloned()
                    .unwrap_or_default()
                {
                    let kind: RuntimeEventKind = serde_json::from_value(e[0].clone()).unwrap();
                    let mut data = e[1].as_object().cloned().unwrap_or_default();
                    if gaps {
                        gaps_answered(&mut data);
                    }
                    if y.emit(RuntimeEvent { kind, data }).await.is_err() {
                        return Ok(());
                    }
                }
                match entry.get("raise_in_events") {
                    Some(spec) => Err(exc(spec)),
                    None => Ok(()),
                }
            });
            Ok(Started {
                handle: RunHandle {
                    id: format!("run-{}", task.id),
                    runtime: "scripted".into(),
                    task_id: task.id.clone(),
                    state: Map::new(),
                },
                events,
                control: Arc::new(Control(w)),
            })
        })
    }
}

impl Factory for W {
    fn readies_ahead(&self) -> bool {
        self.0.readies.load(std::sync::atomic::Ordering::SeqCst)
    }

    fn retire(&self, keep: &str) -> ferb_core::interfaces::BoxFuture<'_, ()> {
        self.0.log(json!(["retire", keep]));
        Box::pin(async {})
    }

    fn build(&self, b: &Build) -> Result<Built, RuntimeError> {
        let mut entry = json!({"name": b.name, "role": b.role, "mode": b.mode, "tools": b.tool_names,
            // ORCH-652's gaps and HAND-580's task profiles (not Python's) taken out: the named changes
            "schema_sha256": sha(ferb_py::json::dumps(&ferb_context::schemas::as_recorded(&b.schema)).as_bytes()),
            "model": b.model, "effort": b.effort,
            "planner": b.planner, "limit_s": b.limit_s});
        if b.name == "codex" {
            entry["cache_role"] = json!(b.cache_role);
            entry["cache_scope"] = json!(b.cache_scope);
        }
        self.0.log(json!(["build", entry]));
        Ok(Built {
            adapter: Arc::new(Scripted(
                self.clone(),
                ferb_context::schemas::before_gaps(&b.schema) != b.schema,
            )),
            retried: Arc::new(Vec::new),
        })
    }
}

impl Supervisor for W {
    fn runtime_offer(&self, task_id: &str) -> Option<Value> {
        self.0.log(json!(["offer", task_id]));
        self.0.offers.lock().unwrap().get(task_id).cloned()
    }
    fn answer_runtime_switch(&self, task_id: &str, runtime: &str) -> Result<Value, HandlerError> {
        self.0.log(json!(["answer", task_id, runtime]));
        let role = self.0.offers.lock().unwrap()[task_id]["role"].clone();
        Ok(json!({"task_id": task_id, "runtime": runtime, "role": role}))
    }
}

impl Programs for W {
    fn codex_binary(&self) -> Result<PathBuf, FerbError> {
        Ok(PathBuf::from(
            "/REPO/node_modules/@openai/codex-darwin-arm64/vendor/aarch64-apple-darwin/bin/codex",
        ))
    }
    fn claude_cli(&self) -> Result<PathBuf, FerbError> {
        self.0.claude_cli.clone().ok_or_else(|| {
            FerbError::Unsupported("the claude program isn't available in the fixture".into())
        })
    }
    fn bundled_catalog(&self) {}
    fn prepare_codex<'a>(&'a self, _binary: &'a Path) -> BoxFuture<'a, Result<(), FerbError>> {
        Box::pin(async { Ok(()) })
    }
    fn check_codex_version<'a>(
        &'a self,
        _binary: &'a Path,
    ) -> BoxFuture<'a, Result<(), FerbError>> {
        Box::pin(async { Ok(()) })
    }
    fn claude_pin_status(&self) -> String {
        String::new()
    }
}

/// tests/test_api_keys.py FakeKeychain, the helper's side.
impl KeyHelper for W {
    fn store(&self, account: &str, value: &Secret) -> Result<(), HelperError> {
        if self.0.no_helper {
            return Err(HelperError::Refused(
                "the signed secret helper is unavailable".into(),
            ));
        }
        self.0
            .helper_items
            .lock()
            .unwrap()
            .insert(account.into(), value.expose().into());
        Ok(())
    }
    fn lookup(&self, account: &str) -> Result<Option<Secret>, HelperError> {
        if self.0.no_helper {
            return Err(HelperError::Refused(
                "the signed secret helper is unavailable".into(),
            ));
        }
        self.0
            .reads
            .lock()
            .unwrap()
            .push(format!("helper:{account}"));
        match self.0.helper_items.lock().unwrap().get(account) {
            Some(v) => Ok(Some(Secret::new(v.as_str().unwrap().into()))),
            None => Err(HelperError::Refused(
                "the Keychain didn't show this item".into(),
            )),
        }
    }
    fn delete(&self, account: &str) -> Result<bool, HelperError> {
        if self.0.no_helper {
            return Err(HelperError::Refused(
                "the signed secret helper is unavailable".into(),
            ));
        }
        Ok(self
            .0
            .helper_items
            .lock()
            .unwrap()
            .shift_remove(account)
            .is_some())
    }
}

/// FakeKeychain's `security`.
impl Security for W {
    fn run(&self, args: &[&str]) -> (i32, Secret) {
        let none = Secret::new(String::new());
        let verb = args[0];
        let acct = args[args.iter().position(|a| *a == "-a").unwrap() + 1];
        let mut items = self.0.security_items.lock().unwrap().clone();
        for (k, v) in self.0.helper_items.lock().unwrap().iter() {
            items.insert(k.clone(), v.clone());
        }
        match verb {
            "find-generic-password" => match items.get(acct) {
                None => (44, none),
                Some(v) if args.contains(&"-w") => {
                    self.0
                        .reads
                        .lock()
                        .unwrap()
                        .push(format!("security:{acct}"));
                    (0, Secret::new(format!("{}\n", v.as_str().unwrap())))
                }
                Some(_) => (0, none),
            },
            "delete-generic-password" => {
                if *self.0.delete_fails.lock().unwrap() {
                    return (1, none);
                }
                let gone = self
                    .0
                    .security_items
                    .lock()
                    .unwrap()
                    .shift_remove(acct)
                    .is_some();
                (if gone { 0 } else { 44 }, none)
            }
            other => panic!("security {other}"),
        }
    }
}

impl ModelLists for W {
    fn provider_models<'a>(
        &'a self,
        provider: &'a str,
        key: &'a Secret,
    ) -> BoxFuture<'a, Result<Vec<String>, String>> {
        self.0
            .log(json!(["models.list", {"provider": provider, "key": key.expose()}]));
        let found = self.0.lists.lock().unwrap().get(provider).cloned();
        Box::pin(async move {
            match found {
                Some(Value::String(words)) => Err(words),
                Some(Value::Array(ids)) => Ok(ids
                    .iter()
                    .map(|i| i.as_str().unwrap().to_string())
                    .collect()),
                _ => Ok(vec![]),
            }
        })
    }
}

impl ToolRegistry for W {
    fn add(&self, tool: Arc<dyn CheckTool>) {
        self.0
            .tools
            .lock()
            .unwrap()
            .insert(tool.name().into(), tool);
    }
    fn remove(&self, name: &str) {
        self.0.tools.lock().unwrap().remove(name);
    }
}

impl CheckHost for W {
    fn new_id(&self) -> String {
        let mut n = self.0.ids.lock().unwrap();
        *n += 1;
        format!("#{}", *n)
    }
    fn span_start(&self, kind: &str, input: Value) -> String {
        self.0
            .log(json!(["span.start", {"kind": kind, "task_id": null, "input": input}]));
        "span".into()
    }
    fn span_finish(&self, _span_id: &str, output: Value) {
        self.0.log(json!(["span.finish", {"output": output}]));
    }
    fn hold_task(&self, task: &Task, started_at: &DateTime, _span_id: &str) {
        self.0.log(
            json!(["tasks.hold", {"task_id": task.id, "goal": task.goal, "scopes": task.scopes,
                                          "at": ferb_core::when::isoformat(started_at)}]),
        );
    }
    fn remove_task(&self, task_id: &str) {
        self.0.log(json!(["tasks.remove", task_id]));
    }
    fn issue_token(
        &self,
        task_id: &str,
        holder: &str,
        scopes: &BTreeSet<String>,
        identity: Identity,
        ttl_s: f64,
        observe_only: bool,
        tools: &BTreeSet<String>,
        max_calls: u32,
    ) -> String {
        self.0.log(
            json!(["token.issue", {"task_id": task_id, "holder": holder, "scopes": scopes,
            "identity": identity, "ttl_s": ttl_s, "observe_only": observe_only, "tools": tools,
            "max_calls": max_calls}]),
        );
        "run-token".into()
    }
    fn revoke_token(&self, holder: &str) {
        self.0.log(json!(["token.revoke", holder]));
    }
    fn forget_calls(&self, holder: &str) {
        self.0.log(json!(["gateway.forget", holder]));
    }
}

/// The journal's reads over the rows this test's handlers wrote (`at` is the fake clock's now).
impl JournalReads for W {
    fn latest_kind(&self, kinds: &[&str], field: &str, equals: &str) -> Option<String> {
        let home = self.0.home.as_ref().unwrap();
        home.journal_rows()
            .iter()
            .rev()
            .find(|r| kinds.contains(&r[0].as_str().unwrap()) && r[1][field] == equals)
            .map(|r| r[0].as_str().unwrap().to_string())
    }
    fn of_kind(&self, kind: &str, field: &str, equals: &str) -> Vec<(String, Value)> {
        let home = self.0.home.as_ref().unwrap();
        let at = ferb_core::when::isoformat(&home.clock.now());
        home.journal_rows()
            .iter()
            .filter(|r| r[0] == kind && r[1][field] == equals)
            .map(|r| (at.clone(), r[1].clone()))
            .collect()
    }
}

struct Setup {
    home: Arc<Home>,
    world: W,
    deps: Deps,
}

fn setup(config: &str, s: Option<&Value>, no_helper: bool) -> Setup {
    let home = Arc::new(Home::new(config));
    let mut world = World {
        no_helper,
        home: Some(home.clone()),
        ..World::default()
    };
    if let Some(s) = s {
        for (rel, text) in s["files"].as_object().unwrap() {
            let path = home.path().join(rel);
            std::fs::create_dir_all(path.parent().unwrap()).unwrap();
            std::fs::write(path, line_text(text)).unwrap();
        }
        let kc = &s["keychain"];
        *world.helper_items.get_mut().unwrap() =
            kc["helper"].as_object().cloned().unwrap_or_default();
        *world.security_items.get_mut().unwrap() =
            kc["security"].as_object().cloned().unwrap_or_default();
        *world.delete_fails.get_mut().unwrap() = kc["delete_fails"] == true;
        *world.lists.get_mut().unwrap() = s["lists"].as_object().cloned().unwrap();
        *world.offers.get_mut().unwrap() = s["offers"].as_object().cloned().unwrap();
        *world.script.get_mut().unwrap() = s["script"].as_array().cloned().unwrap().into();
        if let Some(sh) = s["claude_sh"].as_str() {
            use std::os::unix::fs::PermissionsExt;
            let cli = home.dir.path().join("bin/claude");
            std::fs::create_dir_all(cli.parent().unwrap()).unwrap();
            std::fs::write(&cli, sh).unwrap();
            std::fs::set_permissions(&cli, std::fs::Permissions::from_mode(0o755)).unwrap();
            world.claude_cli = Some(cli);
        }
    }
    let w = W(Arc::new(world));
    let deps = Deps {
        supervisor: Arc::new(w.clone()),
        factory: Arc::new(w.clone()),
        programs: Arc::new(w.clone()),
        helper: Arc::new(w.clone()),
        security: Arc::new(w.clone()),
        tools: Arc::new(w.clone()),
        checks: Arc::new(w.clone()),
        journal_reads: Arc::new(w.clone()),
        model_lists: Arc::new(w.clone()),
        state: Arc::new(State::default()),
    };
    Setup {
        home,
        world: w,
        deps,
    }
}

/// Named difference from Python (ENG-6): a runtime check whose adapter's event stream raises answers ok false with
/// the error's class and words, where Python let the exception escape as an internal error (-32603).
fn stream_raise_fix(request: &str, expected: &str) -> Option<String> {
    if b_support::method_of(request) != "runtimes.check" || !expected.contains("\"code\": -32603") {
        return None;
    }
    let id = serde_json::from_str::<Value>(request).unwrap()["id"].clone();
    let class = serde_json::from_str::<Value>(expected).unwrap()["error"]["message"]
        .as_str()
        .unwrap()
        .to_string();
    assert_eq!(class, "ConnectionError");
    Some(format!(
        "{{\"jsonrpc\": \"2.0\", \"id\": {id}, \"result\": {{\"ok\": false, \"detail\": \"ConnectionError: invented network drop\"}}}}"
    ))
}

/// Named difference from Python (DMN-595, ORCH-663, SENSE-422): the check's planner call offers the planner's lookups as
/// the supervisor does, `about.diagnostics`, `task.trace` and `device.facts` (Rust additions) with Python's six, sorted. The recorded planner builds and their run
/// tokens are compared with it added; returns how many lists it named.
fn planner_lookups_added(log: &mut Value) -> usize {
    let python: Vec<&str> = {
        let mut six: Vec<&str> = ferb_orchestrator::lookups::PLANNER_TOOLS
            .iter()
            .copied()
            .filter(|t| !["about.diagnostics", "task.trace", "device.facts"].contains(t))
            .collect();
        six.sort();
        six
    };
    let mut rust = ferb_orchestrator::lookups::PLANNER_TOOLS.to_vec();
    rust.sort();
    let mut n = 0;
    for e in log.as_array_mut().unwrap() {
        let planner = (e[0] == "build" && e[1]["mode"] == "supervisor") || e[0] == "token.issue";
        if planner && e[1]["tools"] == json!(python) {
            e[1]["tools"] = json!(rust);
            n += 1;
        }
    }
    n
}

/// Named difference from Python (RUN-466, owner 2026-11-16): a Codex check resumes the checker's fixed thread for its
/// cache key (`cache_role` "checker", `[runtimes] codex_checker_cache` on by default), where Python's checker ran
/// an ephemeral thread (`cache_role` null). Returns how many recorded builds it named.
fn checker_cache_added(log: &mut Value) -> usize {
    let mut n = 0;
    for e in log.as_array_mut().unwrap() {
        let is_build = e[0] == "build";
        let Some(b) = e.get_mut(1) else { continue };
        let checker = b["role"]
            .as_str()
            .is_some_and(|r| r.split(':').next() == Some("checker"));
        if is_build
            && b["name"] == "codex"
            && b["mode"] == "worker"
            && checker
            && b["cache_role"].is_null()
        {
            b["cache_role"] = json!("checker");
            n += 1;
        }
    }
    n
}

/// Named difference from Python (RUN-489, owner 2026-11-29): a one-turn Codex call (supervisor mode, not the planner's
/// or the front door's) resumes its own fixed thread for its cache key, one per role and answer form
/// (`cache::codex_role`), where Python's ran an ephemeral thread (`cache_role` null). Returns how many recorded builds
/// it named.
fn one_turn_cache_added(log: &mut Value) -> usize {
    let mut n = 0;
    for e in log.as_array_mut().unwrap() {
        let is_build = e[0] == "build";
        let Some(b) = e.get_mut(1) else { continue };
        if is_build
            && b["name"] == "codex"
            && b["mode"] == "supervisor"
            && b["cache_role"].is_null()
        {
            let digest = b["schema_sha256"].as_str().unwrap()[..8].to_string();
            let base = b["role"]
                .as_str()
                .unwrap()
                .split(':')
                .next()
                .unwrap()
                .to_string();
            b["cache_role"] = json!(format!("{base}.{digest}"));
            n += 1;
        }
    }
    n
}

/// Named difference from Python (RUN-495, owner 2026-11-29): a Codex worker run (worker mode, not a check) resumes
/// its worker type's fixed thread for its cache key (`cache::codex_role`: the role as given), where Python's ran an
/// ephemeral thread (`cache_role` null). Returns how many recorded builds it named.
fn worker_cache_added(log: &mut Value) -> usize {
    let mut n = 0;
    for e in log.as_array_mut().unwrap() {
        let is_build = e[0] == "build";
        let Some(b) = e.get_mut(1) else { continue };
        let role = b["role"].as_str().unwrap_or_default().to_string();
        if is_build
            && b["name"] == "codex"
            && b["mode"] == "worker"
            && b["cache_role"].is_null()
            && (role == "worker" || role.starts_with("worker:"))
        {
            b["cache_role"] = json!(role);
            n += 1;
        }
    }
    n
}

fn renumber(log: &[Value]) -> Value {
    let text = serde_json::to_string(log).unwrap();
    let re = regex::Regex::new(r"check-#\d+").unwrap();
    let mut seen: Vec<String> = vec![];
    let out = re.replace_all(&text, |c: &regex::Captures| {
        let k = c[0].to_string();
        let n = seen.iter().position(|s| *s == k).unwrap_or_else(|| {
            seen.push(k.clone());
            seen.len() - 1
        });
        format!("check-#{}", n + 1)
    });
    serde_json::from_str(&out).unwrap()
}

/// `{"sha256"}` references in a recorded value put back.
fn expand(v: &Value) -> Value {
    match v {
        Value::Object(o) if o.len() == 1 && o.contains_key("sha256") => Value::String(line_text(v)),
        Value::Object(o) => Value::Object(o.iter().map(|(k, x)| (k.clone(), expand(x))).collect()),
        Value::Array(a) => Value::Array(a.iter().map(expand).collect()),
        other => other.clone(),
    }
}

fn diff(what: &str, python: &Value, rust: &Value, diffs: &mut Vec<String>) {
    if python != rust {
        let (p, r) = (python.as_array(), rust.as_array());
        if let (Some(p), Some(r)) = (p, r) {
            for i in 0..p.len().max(r.len()) {
                if p.get(i) != r.get(i) {
                    diffs.push(format!(
                        "{what}[{i}]:\n  python: {}\n  rust:   {}",
                        p.get(i).map_or("-".into(), |x| x.to_string()),
                        r.get(i).map_or("-".into(), |x| x.to_string())
                    ));
                    return;
                }
            }
        }
        diffs.push(format!("{what}:\n  python: {python}\n  rust:   {rust}"));
    }
}

async fn wait_sign_in(state: &State, want: &str, url: bool) {
    let until = std::time::Instant::now() + Duration::from_secs(20);
    loop {
        let st = state.sign_in.status();
        if st["state"] == want && (st["url"] != "") == url {
            return;
        }
        assert!(
            std::time::Instant::now() < until,
            "the sign-in never became {want}: {st:?}"
        );
        tokio::time::sleep(Duration::from_millis(20)).await;
    }
}

/// (lines the same, answers named, planner builds named).
async fn play(name: &str) -> (usize, usize, usize) {
    let file = fixture("daemon-b/runtimes.json");
    let sc = scenario(&file, name);
    let s = &sc["setup"];
    let st = setup(&line_text(&s["config"]), Some(s), false);
    let rt = Runtimes::new(st.home.host.clone(), st.deps.clone());
    let deps = st.deps.clone();
    let host = st.home.host.clone();
    let daemon = Daemon::start(move |server| runtimes::register(server, &host, &deps)).await;
    let steps = sc["steps"].as_array().unwrap();
    let (mut same, mut named) = (0, 0);
    let mut segment: Vec<Value> = vec![];
    let mut all_diffs = vec![];
    for step in steps.iter().chain([json!({"do": "end"})].iter()) {
        let what = step["do"].as_str().unwrap();
        if !["act", "wait_sign_in", "keychain", "end"].contains(&what) {
            segment.push(step.clone());
            continue;
        }
        if !segment.is_empty() {
            let out = replay(&daemon, &segment, &|_| true, &[], &stream_raise_fix).await;
            same += out.same.values().sum::<usize>();
            named += out.named.values().sum::<usize>();
            all_diffs.extend(out.diffs);
            segment.clear();
        }
        match what {
            "act" => match step["what"].as_str().unwrap() {
                "runtime_account" => rt
                    .runtime_account(
                        step["args"][0].as_str().unwrap(),
                        step["args"][1].as_str().unwrap(),
                    )
                    .unwrap(),
                "forget_refusals" => st.deps.state.forget_refusals(),
                other => panic!("act {other}"),
            },
            "wait_sign_in" => {
                wait_sign_in(
                    &st.deps.state,
                    step["state"].as_str().unwrap(),
                    step["url"] == true,
                )
                .await
            }
            "keychain" => {
                *st.world.0.delete_fails.lock().unwrap() = step["delete_fails"] == true;
                for (k, v) in step["security"].as_object().unwrap() {
                    st.world
                        .0
                        .security_items
                        .lock()
                        .unwrap()
                        .insert(k.clone(), v.clone());
                }
            }
            _ => {}
        }
    }
    // a sign-in's end is told after its last state change: let it land before reading the journal
    tokio::time::sleep(Duration::from_millis(100)).await;
    let python_journal: Vec<Value> = sc["journal"]
        .as_array()
        .unwrap()
        .iter()
        .filter(|r| r[0] != "daemon.internal_error") // the stream-raise fix: Rust answers instead of crashing
        .cloned()
        .collect();
    diff(
        &format!("{name} journal"),
        &json!(python_journal),
        &json!(st.home.journal_rows()),
        &mut all_diffs,
    );
    // decision: RUN-508 (a named difference) — the test's running count is an event Python never sent: kept apart
    // from the compared events, and checked here against the test calls the recording made
    let (progress, events): (Vec<Value>, Vec<Value>) = st
        .home
        .events()
        .into_iter()
        .partition(|e| e[0] == ferb_daemon::areas_b::runtimes::CHECK_PROGRESS);
    let tested: Vec<String> = sc["steps"]
        .as_array()
        .unwrap()
        .iter()
        .flat_map(|s| s["lines"].as_array().cloned().unwrap_or_default())
        .filter_map(|l| serde_json::from_str::<Value>(&line_text(l.get("send")?)).ok())
        .filter(|r| r["method"] == "runtimes.check_calls")
        .filter_map(|r| r["params"]["runtime"].as_str().map(str::to_string))
        .collect();
    let counted: Vec<Value> = tested
        .iter()
        .flat_map(|rt| (0..=4).map(move |done| json!([ferb_daemon::areas_b::runtimes::CHECK_PROGRESS, {"runtime": rt, "done": done, "total": 4}])))
        .collect();
    assert_eq!(
        json!(progress),
        json!(counted),
        "{name}: the test's running count"
    );
    diff(
        &format!("{name} published"),
        &sc["published"],
        &json!(events),
        &mut all_diffs,
    );
    let rust_log = renumber(&st.world.0.log.lock().unwrap());
    let mut python_log = expand(&sc["log"]);
    let lookups = planner_lookups_added(&mut python_log);
    let checker_cache = checker_cache_added(&mut python_log);
    assert_eq!(
        checker_cache,
        usize::from(name == "checks"),
        "{name}: the Codex checker builds named (the runtime check's one checker call)"
    );
    // decision: RUN-489
    let one_turn = one_turn_cache_added(&mut python_log);
    assert_eq!(
        one_turn,
        if name == "checks" { 3 } else { 0 },
        "{name}: the Codex one-turn builds named (the runtime checks' and the connection check's one-turn calls)"
    );
    // decision: RUN-495
    let workers = worker_cache_added(&mut python_log);
    assert_eq!(
        workers,
        usize::from(name == "checks"),
        "{name}: the Codex worker builds named (the connection check's worker call)"
    );
    diff(
        &format!("{name} log"),
        &python_log,
        &rust_log,
        &mut all_diffs,
    );
    let after = expand(&sc["after"]);
    let config = std::fs::read_to_string(st.home.path().join("config.toml")).unwrap();
    diff(
        &format!("{name} config.toml"),
        &after["config"],
        &json!(config),
        &mut all_diffs,
    );
    let keychain = json!({"helper": *st.world.0.helper_items.lock().unwrap(),
                          "security": *st.world.0.security_items.lock().unwrap(),
                          "reads": *st.world.0.reads.lock().unwrap()});
    diff(
        &format!("{name} keychain"),
        &sort_items(&after["keychain"]),
        &sort_items(&keychain),
        &mut all_diffs,
    );
    let signed = st.home.path().join("claude-home/.ferb-signed-in").is_file();
    diff(
        &format!("{name} signed in"),
        &after["claude_signed_in"],
        &json!(signed),
        &mut all_diffs,
    );
    assert!(
        st.world.0.script.lock().unwrap().is_empty(),
        "{name}: script entries left"
    );
    assert!(
        all_diffs.is_empty(),
        "{} difference(s):\n{}",
        all_diffs.len(),
        all_diffs.join("\n")
    );
    assert!(same > 0);
    (same, named, lookups)
}

fn sort_items(v: &Value) -> Value {
    let mut out = v.clone();
    for k in ["helper", "security"] {
        if let Some(Value::Object(o)) = out.get_mut(k) {
            o.sort_keys();
        }
    }
    out
}

#[tokio::test(flavor = "multi_thread")]
async fn status_and_choice() {
    let (same, _, lookups) = play("status_and_choice").await;
    assert_eq!(lookups, 0);
    eprintln!("status_and_choice: {same} lines");
}

#[tokio::test(flavor = "multi_thread")]
async fn keys() {
    let (same, _, lookups) = play("keys").await;
    assert_eq!(lookups, 0);
    eprintln!("keys: {same} lines");
}

// decision: DMN-595, ORCH-641, RUN-466, ORCH-675, RUN-492
#[tokio::test(flavor = "multi_thread")]
async fn checks() {
    let (same, named, lookups) = play("checks").await;
    assert_eq!(
        named, 2,
        "the named differences: a stream that raises, and agy in the runtimes (RUN-492)"
    );
    assert_eq!(
        lookups, 6,
        "three planner calls' lookups, built and granted, about.diagnostics added"
    );
    eprintln!("checks: {same} lines, {named} named");
}

#[tokio::test(flavor = "multi_thread")]
async fn model_choice() {
    let (same, _, lookups) = play("model_choice").await;
    assert_eq!(lookups, 0);
    eprintln!("model_choice: {same} lines");
}

#[tokio::test(flavor = "multi_thread")]
async fn switch_task() {
    let (same, _, lookups) = play("switch_task").await;
    assert_eq!(lookups, 0);
    eprintln!("switch_task: {same} lines");
}

#[tokio::test(flavor = "multi_thread")]
async fn sign_in() {
    let (same, _, lookups) = play("sign_in").await;
    assert_eq!(lookups, 0);
    eprintln!("sign_in: {same} lines");
}

// decision: APP-1161
/// APP-1161 (owner, 2026-12-03; a named difference from Python): ChatGPT's sign-in is one step into Settings → AI, under
/// ChatGPT, so the refusal of a ChatGPT sign-in names Settings → AI → ChatGPT → Sign in with ChatGPT where Python named
/// Settings → AI → Sign in with ChatGPT. Every other line is compared as recorded.
fn app_1161(_request: &str, want: &str) -> Option<String> {
    const PYTHON: &str = "with Settings \\u2192 AI \\u2192 Sign in with ChatGPT";
    const RUST: &str = "with Settings \\u2192 AI \\u2192 ChatGPT \\u2192 Sign in with ChatGPT";
    want.contains(PYTHON).then(|| want.replace(PYTHON, RUST))
}

/// The Python daemon's own recording (signed out; helper never found; `security` finds nothing).
#[tokio::test(flavor = "multi_thread")]
async fn signed_out_transcripts() {
    let file = fixture("daemon/rpc_transcripts.json");
    let mut total = 0;
    for (name, keep) in [("runtimes", "runtimes."), ("settings_setup_about", "keys.")] {
        let st = setup("", None, true);
        let (deps, host) = (st.deps.clone(), st.home.host.clone());
        let daemon = Daemon::start(move |server| runtimes::register(server, &host, &deps)).await;
        let sc = scenario(&file, name);
        let out = replay(
            &daemon,
            sc["steps"].as_array().unwrap(),
            &|m: &str| m.starts_with(keep),
            &["pid"],
            &app_1161,
        )
        .await;
        out.assert_clean();
        let n: usize = out
            .same
            .iter()
            .filter(|(m, _)| m.starts_with(keep))
            .map(|x| x.1)
            .sum();
        assert!(n > 0, "{name}: nothing compared");
        total += n;
    }
    eprintln!("signed-out transcripts: {total} lines");
}

/// Per role: the cache role built, and whether the planner's developer-role refusal came with it.
type Roles = Vec<(String, Option<String>, bool)>;

/// What the daemon builds for each role on Codex, with and without `[runtimes] codex_checker_cache`.
fn cache_roles(config: &str) -> (Runtimes, Setup, Roles) {
    let st = setup(config, None, false);
    let auth = st.home.path().join("codex-home/auth.json");
    std::fs::create_dir_all(auth.parent().unwrap()).unwrap();
    std::fs::write(&auth, "{\"tokens\":{}}").unwrap();
    let rt = Runtimes::new(st.home.host.clone(), st.deps.clone());
    let planner = ferb_context::schemas::supervisor_schema();
    let mut out = vec![];
    for (role, mode, schema) in [
        ("orchestrator", "supervisor", planner.clone()),
        ("orchestrator", "supervisor", json!({"type": "object"})),
        // the front door's run (ferb-supervisor turn.rs `planner_blocks(.., front)`): no answer form
        ("orchestrator", "supervisor", Value::Null),
        ("checker", "worker", json!({"type": "object"})),
        ("checker:codex", "worker", json!({"type": "object"})),
        ("worker:default", "worker", json!({"type": "object"})),
        ("worker:codex", "worker", json!({"type": "object"})),
        // the task architect's form (ORCH-762), a not-done router (a supervisor-mode checker call)
        (
            "orchestrator",
            "supervisor",
            ferb_context::schemas::architect_schema(),
        ),
        ("checker:codex", "supervisor", json!({"type": "object"})),
    ] {
        let (b, _) = rt
            .build_runtime("codex", role, mode, &[], &schema, None, "", "")
            .unwrap_or_else(|e| panic!("{role}: {e}"));
        let refusal = b.cache_hooks.as_ref().is_some_and(|h| h.refusal.is_some());
        assert_eq!(b.cache_hooks.is_some(), b.cache_role.is_some(), "{role}");
        out.push((role.to_string(), b.cache_role, refusal));
    }
    (rt, st, out)
}

// decision: RUN-401, RUN-416, RUN-466, RUN-467, RUN-488, RUN-489, RUN-490, RUN-495
#[tokio::test(flavor = "multi_thread")]
async fn codex_cache_roles_and_their_journal_lines() {
    let (rt, st, roles) = cache_roles("");
    let r = |s: &str| Some(s.to_string());
    let one_turn =
        runtimes::cache::codex_role("orchestrator", "supervisor", &json!({"type": "object"}))
            .unwrap();
    let router =
        runtimes::cache::codex_role("checker:codex", "supervisor", &json!({"type": "object"}))
            .unwrap();
    assert!(
        one_turn.starts_with("orchestrator.") && router.starts_with("checker."),
        "{one_turn} {router}"
    );
    assert_eq!(
        roles,
        vec![
            ("orchestrator".into(), r("planner"), true),
            // RUN-489: a one-turn call that isn't the planner's chat turn resumes the thread of its role and answer
            // form, its whole context in the user turn (a standing refusal)
            ("orchestrator".into(), r(&one_turn), true),
            // RUN-488: the front door resumes its own fixed thread (one prompt_cache_key per Mac and model, not a
            // new one per message) and asks the planner's developer-role question
            ("orchestrator".into(), r("front"), true),
            ("checker".into(), r("checker"), false),
            ("checker:codex".into(), r("checker"), false), // the owner's one-tap switch (ORCH-315)
            // RUN-495: a worker run resumes its worker type's thread (one key per type, model and Mac), its whole
            // context in the user turn as the checker's: no developer-role question
            ("worker:default".into(), r("worker:default"), false),
            ("worker:codex".into(), r("worker:codex"), false),
            // the architect has its own thread and the planner's question (RUN-489)
            ("orchestrator".into(), r("architect"), true),
            ("checker:codex".into(), r(&router), true),
        ]
    );
    // a one-turn call's hooks: the standing refusal, no journal line for its user-turn context, a fallback by task
    let call = rt.cache_hooks(&one_turn);
    let task = Task {
        id: "q-1".into(),
        parent_id: None,
        goal: "a one-turn call".into(),
        device_id: "d".into(),
        identity: Identity::Owner,
        scopes: BTreeSet::new(),
        role: ferb_core::types::TaskRole::Mixed,
        request_id: "req-q".into(),
        success_conditions: vec![],
        deadline: None,
    };
    assert_eq!(
        (call.refusal.as_ref().unwrap())(&task),
        runtimes::cache::ONE_TURN
    );
    (call.skipped)("q-1", runtimes::cache::ONE_TURN);
    assert!(
        st.home.journal_rows().is_empty(),
        "{:?}",
        st.home.journal_rows()
    );
    // the hooks the factory hands Codex: a fallback journaled by role, a skipped planner turn as before
    let checker = rt.cache_hooks("checker");
    (checker.fallback)(
        "task-1.verify",
        "Codex could not complete thread/resume: no rollout",
    );
    let planner = rt.cache_hooks("planner");
    (planner.fallback)(
        "req-1",
        "the planner template could not be written (OSError)",
    );
    (planner.skipped)("req-1", "a scheduled run's turn");
    // the front door's lines name its request, as the planner's do
    let front = rt.cache_hooks("front");
    (front.fallback)("req-2", "the front template could not be written (OSError)");
    (front.skipped)("req-2", "a scheduled run's turn");
    assert_eq!(
        st.home.journal_rows(),
        vec![
            json!(["runtime.cache_fallback", {"runtime": "codex", "role": "checker", "task_id": "task-1.verify",
                "why": "Codex could not complete thread/resume: no rollout"}, "ferb"]),
            json!(["runtime.cache_fallback", {"runtime": "codex", "role": "planner", "request_id": "req-1",
                "why": "the planner template could not be written (OSError)"}, "ferb"]),
            json!(["runtime.cache_skipped", {"runtime": "codex", "role": "planner", "request_id": "req-1",
                "why": "a scheduled run's turn"}, "ferb"]),
            json!(["runtime.cache_fallback", {"runtime": "codex", "role": "front", "request_id": "req-2",
                "why": "the front template could not be written (OSError)"}, "ferb"]),
            json!(["runtime.cache_skipped", {"runtime": "codex", "role": "front", "request_id": "req-2",
                "why": "a scheduled run's turn"}, "ferb"]),
        ]
    );
    // each switch turns off only its own roles: the planner's covers the front door, the planner's successor for a
    // chat turn
    let (_, _, off) = cache_roles("[runtimes]\ncodex_checker_cache = false\n");
    assert_eq!((&off[0].1, &off[2].1), (&r("planner"), &r("front")));
    assert_eq!(off[3].1, None);
    assert_eq!((&off[1].1, &off[7].1), (&r(&one_turn), &r("architect")));
    let (_, _, off) = cache_roles("[runtimes]\ncodex_planner_cache = false\n");
    assert_eq!((&off[0].1, &off[2].1), (&None, &None));
    // the supervisor-mode calls are all under the planner's switch
    assert_eq!((&off[1].1, &off[7].1, &off[8].1), (&None, &None, &None));
    assert_eq!(off[3].1, r("checker"));
    assert_eq!(off[5].1, r("worker:default"));
    // RUN-495: the worker runs have their own switch, and it turns off only theirs
    let (_, _, off) = cache_roles("[runtimes]\ncodex_worker_cache = false\n");
    assert_eq!((&off[5].1, &off[6].1), (&None, &None));
    assert_eq!(
        (&off[0].1, &off[2].1, &off[3].1),
        (&r("planner"), &r("front"), &r("checker"))
    );
    // a worker run's hooks are the checker's: no developer-role question, its fallback journaled by its task
    let worker = rt.cache_hooks("worker:default");
    assert!(worker.refusal.is_none());
}

/// A home signed in to Codex and Claude, so every runtime of the catalog builds.
fn signed_in_everywhere() -> Setup {
    signed_in_with("")
}

/// [`signed_in_everywhere`] with this config.toml.
fn signed_in_with(config: &str) -> Setup {
    let st = setup(config, None, false);
    let auth = st.home.path().join("codex-home/auth.json");
    std::fs::create_dir_all(auth.parent().unwrap()).unwrap();
    std::fs::write(&auth, "{\"tokens\":{}}").unwrap();
    let claude = runtimes::sign_in::home_dir(st.home.path());
    std::fs::create_dir_all(&claude).unwrap();
    std::fs::write(claude.join(runtimes::sign_in::SIGNED_IN), "").unwrap();
    st
}

/// The files under engine/crates whose code builds a model runtime (`make_runtime`, `build_runtime(`, a learning
/// call), tests left out.
fn files_that_build_runtimes() -> BTreeSet<String> {
    let crates = Path::new(env!("CARGO_MANIFEST_DIR")).parent().unwrap();
    let mut out = BTreeSet::new();
    let mut stack = vec![crates.to_path_buf()];
    while let Some(dir) = stack.pop() {
        for e in std::fs::read_dir(&dir).unwrap() {
            let p = e.unwrap().path();
            let name = p.file_name().unwrap().to_string_lossy().to_string();
            if p.is_dir() {
                if !["tests", "target", "benches", "examples"].contains(&name.as_str()) {
                    stack.push(p);
                }
            } else if name.ends_with(".rs") {
                let text = std::fs::read_to_string(&p).unwrap();
                if text.contains("make_runtime")
                    || text.contains("build_runtime(")
                    || text.contains("learning_call(")
                {
                    out.insert(
                        p.strip_prefix(crates)
                            .unwrap()
                            .to_string_lossy()
                            .to_string(),
                    );
                }
            }
        }
    }
    out
}

/// The files under engine/crates (tests and test modules left out) that start a runtime's run: `.start(task,
/// request ...)` in any spacing.
fn files_that_start_runs(crates: &Path) -> BTreeSet<String> {
    let mut out = BTreeSet::new();
    let mut stack = vec![crates.to_path_buf()];
    while let Some(dir) = stack.pop() {
        for e in std::fs::read_dir(&dir).unwrap() {
            let p = e.unwrap().path();
            let name = p.file_name().unwrap().to_string_lossy().to_string();
            if p.is_dir() {
                if !["tests", "target", "benches", "examples"].contains(&name.as_str()) {
                    stack.push(p);
                }
                continue;
            }
            if !name.ends_with(".rs") {
                continue;
            }
            let text = std::fs::read_to_string(&p).unwrap();
            let code = text.split("#[cfg(test)]").next().unwrap_or_default();
            let flat: String = code.chars().filter(|c| !c.is_whitespace()).collect();
            let starts = flat.match_indices(".start(").any(|(at, _)| {
                let rest = flat[at + ".start(".len()..].trim_start_matches('&');
                rest.strip_prefix("task,")
                    .is_some_and(|r| r.trim_start_matches('&').starts_with("request"))
            });
            if starts {
                out.insert(
                    p.strip_prefix(crates)
                        .unwrap()
                        .to_string_lossy()
                        .to_string(),
                );
            }
        }
    }
    out
}

/// RUN-489's guard: every model call FERB makes ([`cache::MODEL_CALLS`], checked against the source), built on every
/// runtime of the catalog (CATALOG), gets a cache key fixed per role, model and Mac (the same from two separate
/// builds, another for another model, never the run's) or is on [`cache::UNCACHED`] with its reason.
// decision: RUN-489, RUN-490, RUN-495
#[test]
fn every_model_call_on_every_runtime_has_a_fixed_cache_key_or_a_named_reason() {
    use runtimes::cache::{self, Cache, Miss};
    // the table names every site that builds a runtime, and only those
    let named: BTreeSet<String> = cache::MODEL_CALLS
        .iter()
        .map(|c| c.site.to_string())
        .chain(cache::NOT_CALLS.iter().map(|(f, _)| f.to_string()))
        .chain(cache::STAND_INS.iter().map(|f| f.to_string()))
        .collect();
    let found = files_that_build_runtimes();
    let unnamed: Vec<&String> = found.difference(&named).collect();
    assert!(
        unnamed.is_empty(),
        "files that build a model runtime but aren't in cache::MODEL_CALLS: {unnamed:?}"
    );
    let gone: Vec<&String> = named.difference(&found).collect();
    assert!(
        gone.is_empty(),
        "cache::MODEL_CALLS names files that build no runtime: {gone:?}"
    );
    // two separate builds of the daemon's runtimes area on one Mac
    let st = signed_in_everywhere();
    let first = Runtimes::new(st.home.host.clone(), st.deps.clone());
    let second = Runtimes::new(st.home.host.clone(), st.deps.clone());
    let mut misses = Vec::new();
    let mut listed = BTreeSet::new();
    let mut keys: HashMap<String, String> = HashMap::new();
    for rt in ferb_runtimes::catalog::CATALOG.iter() {
        for call in cache::MODEL_CALLS.iter() {
            let schema = call.form.schema();
            let built = |r: &Runtimes, model: &str| {
                let (b, _) = r
                    .build_runtime(rt.name, call.role, call.mode, &[], &schema, None, model, "")
                    .unwrap_or_else(|e| panic!("{} on {}: {e}", call.name, rt.name));
                cache::cache_of(&b)
            };
            let what = format!("{} on {}", call.name, rt.name);
            match built(&first, rt.default_model) {
                Ok(c) => {
                    assert_eq!(
                        built(&second, rt.default_model),
                        Ok(c.clone()),
                        "{what}: another build, another key"
                    );
                    if let Cache::Thread { id, role } = &c {
                        let other = built(&first, "another-model");
                        assert!(
                            matches!(&other, Ok(Cache::Thread { id: o, .. }) if o != id),
                            "{what}: the {role} thread is the same for another model: {other:?}"
                        );
                        // one thread per kind of call: two calls share one only when they are the same kind
                        if let Some(was) =
                            keys.insert(format!("{}:{id}", rt.name), call.name.to_string())
                        {
                            let same_kind = cache::MODEL_CALLS.iter().any(|c| {
                                c.name == was
                                    && c.form == call.form
                                    && c.mode == call.mode
                                    && c.role.split(':').next() == call.role.split(':').next()
                            });
                            assert!(same_kind, "{what} shares the {role} thread with {was}");
                        }
                    }
                }
                Err(Miss::Listed(u)) => {
                    assert_eq!(u.runtime, rt.name, "{what}: listed under another runtime");
                    assert!(!u.why.is_empty(), "{what}: no reason");
                    listed.insert(u.calls);
                }
                Err(Miss::Unkeyed(why)) => misses.push(format!("{what}: {why}")),
            }
        }
    }
    assert!(
        misses.is_empty(),
        "calls with no fixed cache key and not on cache::UNCACHED:\n{}",
        misses.join("\n")
    );
    // every entry of the list is one some call needs
    for u in cache::UNCACHED.iter() {
        assert!(
            listed.contains(u.calls),
            "cache::UNCACHED names {} on {}, which no call needs",
            u.calls,
            u.runtime
        );
    }
}

/// RUN-490's guard for the settings a call's kind shares (the parity audit, journal 300): every call of
/// [`cache::MODEL_CALLS`], built on every runtime of the catalog with and without the owner's per-role efforts, sends
/// its job's effort (the owner's planner effort for every chat-turn run: the planner's, the front door's, the task
/// architect's; low for any other one-turn call; the owner's worker or checker effort, else the caller's) and gets its
/// job's overall limit (none for a chat turn or a worker-mode run, 900 s for another one-turn call); the job the
/// table states by hand is the one the build decides; and the call's site runs it through the shared path the table
/// names. It failed before the fix on the front door (effort "low" and the 900 s limit with the owner's planner effort
/// set), and would have on the task architect before RUN-490.
// decision: RUN-500, RUN-462, ORCH-528, RUN-490, RUN-493
#[test]
fn every_model_call_gets_its_kinds_effort_and_limit_and_runs_through_a_shared_path() {
    use runtimes::cache::{self, Job, Path as Via};
    let crates = Path::new(env!("CARGO_MANIFEST_DIR")).parent().unwrap();
    for call in cache::MODEL_CALLS.iter() {
        let text = std::fs::read_to_string(crates.join(call.site)).unwrap();
        // a learner's site is its factory: what it makes only ferb-learning's learning_call can run (below)
        let through: &[&str] = match call.path {
            Via::Run => &["run_call(", "run_worker("],
            Via::Learning => &["learning_call(", "make_runtime"],
            Via::Check => &["fn check_runtime(", "fn check_call("],
        };
        assert!(
            through.iter().any(|n| text.contains(n)),
            "{} ({}): its site doesn't run it through {:?}",
            call.name,
            call.site,
            call.path
        );
    }
    // a model run is started only by the shared paths (and the glue between the runtime traits): a new call that
    // starts its runtime itself would skip the watchdog, the usage records, the clean-up and the answer check
    let starters = files_that_start_runs(crates);
    let shared: BTreeSet<String> = [
        "ferb-worker/src/worker.rs",
        "ferb-learning/src/calls.rs",
        "ferb-daemon/src/areas_b/runtimes/mod.rs",
        "ferb-runtimes/src/run.rs",
        "ferb-runtimes/src/worker.rs",
        "ferbd/src/compose/memory_loops.rs",
    ]
    .into_iter()
    .map(String::from)
    .collect();
    let elsewhere: Vec<&String> = starters.difference(&shared).collect();
    assert!(
        elsewhere.is_empty(),
        "files that start a model run outside the shared paths: {elsewhere:?}"
    );
    let mut misses = Vec::new();
    for rt in ferb_runtimes::catalog::CATALOG.iter() {
        let set = format!(
            "[role_models]\norchestrator = {{runtime = \"{n}\", effort = \"planner-e\"}}\n\
             worker = {{runtime = \"{n}\", effort = \"worker-e\"}}\n\
             checker = {{runtime = \"{n}\", effort = \"checker-e\"}}\n",
            n = rt.name
        );
        for (config, owners) in [(set.as_str(), true), ("", false)] {
            let st = signed_in_with(config);
            let area = Runtimes::new(st.home.host.clone(), st.deps.clone());
            for call in cache::MODEL_CALLS.iter() {
                let what = format!(
                    "{} on {} ({})",
                    call.name,
                    rt.name,
                    if owners {
                        "the owner's efforts set"
                    } else {
                        "none set"
                    }
                );
                let schema = call.form.schema();
                let decided = cache::job(call.role, call.mode, &schema);
                if decided != call.job {
                    misses.push(format!("{what}: built as {decided:?}, is {:?}", call.job));
                }
                let (b, _) = area
                    .build_runtime(
                        rt.name,
                        call.role,
                        call.mode,
                        &[],
                        &schema,
                        Some("asked-e"),
                        rt.default_model,
                        "",
                    )
                    .unwrap_or_else(|e| panic!("{what}: {e}"));
                let (effort, limit) = match (call.job, owners) {
                    (Job::ChatTurn, true) => ("planner-e", None),
                    (Job::ChatTurn, false) => ("low", None),
                    (Job::OneTurn, _) => ("low", Some(900.0)),
                    (Job::Worker, true) => ("worker-e", None),
                    (Job::Check, true) => ("checker-e", None),
                    (Job::Worker | Job::Check, false) => ("asked-e", None),
                };
                if b.effort.as_deref() != Some(effort) || b.limit_s != limit {
                    misses.push(format!(
                        "{what}: effort {:?} and limit {:?}, its job's are {effort:?} and {limit:?}",
                        b.effort, b.limit_s
                    ));
                }
                if b.planner != (call.job == Job::ChatTurn) {
                    misses.push(format!("{what}: planner {}", b.planner));
                }
            }
        }
    }
    assert!(misses.is_empty(), "{}", misses.join("\n"));
}

/// ORCH-652's, ORCH-679's and ORCH-738's named differences: a report or check recorded against Python's schema,
/// answered as a model given today's (whose `gaps`, and a check's `progress`, each result's `left` and its
/// `unconfirmed_short`, are required) answers it: with `"gaps": []`, `"progress": null`, `"left": null` and
/// `"unconfirmed_short": ""`; and ORCH-769's: a report's and a check's `"owner_line": ""`; and ORCH-822's: a worker
/// report's `"things": []`; and ORCH-831's: a worker report's `"followed": []`.
// decision: ORCH-675, ORCH-679, ORCH-738, ORCH-769, ORCH-822, PRM-406, ORCH-831
fn gaps_answered(data: &mut Map<String, Value>) {
    for v in data.values_mut() {
        let Some(text) = v.as_str() else { continue };
        let Ok(Value::Object(mut report)) = serde_json::from_str::<Value>(text) else {
            continue;
        };
        let check = report.contains_key("next");
        let answers = report.contains_key("how") || check;
        let mut changed = false;
        if answers && !report.contains_key("gaps") {
            report.insert("gaps".into(), json!([]));
            changed = true;
        }
        if check && !report.contains_key("progress") {
            report.insert("progress".into(), Value::Null);
            if let Some(Value::Array(results)) = report.get_mut("results") {
                for r in results.iter_mut().filter_map(Value::as_object_mut) {
                    r.entry("left").or_insert(Value::Null);
                }
            }
            changed = true;
        }
        if check && !report.contains_key("unconfirmed_short") {
            report.insert("unconfirmed_short".into(), json!(""));
            changed = true;
        }
        if answers && !report.contains_key("owner_line") {
            report.insert("owner_line".into(), json!(""));
            changed = true;
        }
        // ORCH-822, PRM-406: a worker's report says what only it can (`things`), nothing here
        if answers && !check && !report.contains_key("things") {
            report.insert("things".into(), json!([]));
            changed = true;
        }
        // ORCH-831: a worker's report names the memories its work relied on (`followed`), none here
        if answers && !check && !report.contains_key("followed") {
            report.insert("followed".into(), json!([]));
            changed = true;
        }
        if changed {
            *v = Value::String(ferb_py::json::dumps(&Value::Object(report)));
        }
    }
}

/// RUN-494 (the owner's ORCH-781): only the front door's run on Codex, agy and Claude Code takes a program started
/// ahead and leaves one for the next message; every other call on every runtime starts its program fresh. And the
/// front door's runtime is made ready (its adapter's `prepare`, with a run token as the front door has) without a
/// model call.
// decision: RUN-494, ORCH-781
#[test]
fn only_the_front_doors_codex_run_takes_spares_and_it_can_be_made_ready_ahead() {
    use runtimes::cache;
    let st = signed_in_everywhere();
    let area = Runtimes::new(st.home.host.clone(), st.deps.clone());
    for rt in ferb_runtimes::catalog::CATALOG.iter() {
        for call in cache::MODEL_CALLS.iter() {
            let (b, _) = area
                .build_runtime(
                    rt.name,
                    call.role,
                    call.mode,
                    &[],
                    &call.form.schema(),
                    None,
                    rt.default_model,
                    "",
                )
                .unwrap();
            assert_eq!(
                runtimes::takes_spares(&b),
                ["codex", "agy", "claude"].contains(&rt.name) && call.name == "front door",
                "{} on {}",
                call.name,
                rt.name
            );
        }
    }
    let st = signed_in_with("[role_models]\norchestrator = {runtime = \"codex\"}\n");
    let area = Runtimes::new(st.home.host.clone(), st.deps.clone());
    area.prepare_front_door("typing").expect("built");
    let log = st.world.0.log.lock().unwrap().clone();
    let built: Vec<&Value> = log.iter().filter(|e| e[0] == "build").collect();
    assert_eq!(built.len(), 1);
    assert_eq!(
        (
            &built[0][1]["name"],
            &built[0][1]["role"],
            &built[0][1]["mode"]
        ),
        (
            &json!("codex"),
            &json!("orchestrator"),
            &json!("supervisor")
        )
    );
    assert!(runtimes::takes_spares(
        &area
            .make_runtime("orchestrator", "supervisor", &[], &Value::Null, None)
            .unwrap()
            .0
    ));
    assert_eq!(log.last(), Some(&json!(["prepare", true, "typing"])));
    assert!(!log.iter().any(|e| e[0] == "start"), "no model call");
}

/// RUN-497: FERB.app says the owner started typing (`runtimes.prepare`): the call answers at once and the front
/// door's runtime is made ready behind it, as `prepare_front_door` makes it, with no model call.
// decision: RUN-497, RUN-494, ORCH-781
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn the_apps_typing_word_makes_the_front_door_ready_without_a_model_call() {
    let st = signed_in_with("[role_models]\norchestrator = {runtime = \"codex\"}\n");
    let (deps, host) = (st.deps.clone(), st.home.host.clone());
    let daemon = Daemon::start(move |server| runtimes::register(server, &host, &deps)).await;
    let mut c = daemon.connect().await;
    c.send(r#"{"jsonrpc": "2.0", "id": 1, "method": "auth.hello", "params": {"role": "cli"}}"#)
        .await;
    c.recv().await.expect("hello answered");
    c.send(r#"{"jsonrpc": "2.0", "id": 2, "method": "runtimes.prepare", "params": {}}"#)
        .await;
    let answer: Value = serde_json::from_str(&c.recv().await.expect("answered")).unwrap();
    assert_eq!(answer["result"], json!({}), "{answer}");
    // made ready behind the call
    let mut log = vec![];
    for _ in 0..200 {
        log = st.world.0.log.lock().unwrap().clone();
        if log.iter().any(|e| e[0] == "prepare") {
            break;
        }
        tokio::time::sleep(std::time::Duration::from_millis(10)).await;
    }
    let built: Vec<&Value> = log.iter().filter(|e| e[0] == "build").collect();
    assert_eq!(built.len(), 1, "{log:?}");
    assert_eq!(
        (&built[0][1]["name"], &built[0][1]["role"]),
        (&json!("codex"), &json!("orchestrator"))
    );
    assert_eq!(log.last(), Some(&json!(["prepare", true, "typing"])));
    assert!(!log.iter().any(|e| e[0] == "start"), "no model call");
}

/// ORCH-781: FERB.app says the owner opened FERB (`runtimes.prepare` with `trigger` "opened"): the front door is made
/// ready naming it; a word the daemon doesn't know is told as typing.
// decision: ORCH-781
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn opening_ferb_makes_the_front_door_ready_and_says_so() {
    let st = signed_in_with("[role_models]\norchestrator = {runtime = \"codex\"}\n");
    let (deps, host) = (st.deps.clone(), st.home.host.clone());
    let daemon = Daemon::start(move |server| runtimes::register(server, &host, &deps)).await;
    let mut c = daemon.connect().await;
    c.send(r#"{"jsonrpc": "2.0", "id": 1, "method": "auth.hello", "params": {"role": "cli"}}"#)
        .await;
    c.recv().await.expect("hello answered");
    for (id, trigger) in [(2, "opened"), (3, "something else")] {
        c.send(&format!(
            r#"{{"jsonrpc": "2.0", "id": {id}, "method": "runtimes.prepare", "params": {{"trigger": "{trigger}"}}}}"#
        ))
        .await;
        let answer: Value = serde_json::from_str(&c.recv().await.expect("answered")).unwrap();
        assert_eq!(answer["result"], json!({}), "{answer}");
    }
    let mut said = vec![];
    for _ in 0..200 {
        said = st
            .world
            .0
            .log
            .lock()
            .unwrap()
            .iter()
            .filter(|e| e[0] == "prepare")
            .cloned()
            .collect();
        if said.len() == 2 {
            break;
        }
        tokio::time::sleep(std::time::Duration::from_millis(10)).await;
    }
    said.sort_by_key(|e| e[2].as_str().unwrap_or_default().to_string());
    assert_eq!(
        said,
        vec![
            json!(["prepare", true, "opened"]),
            json!(["prepare", true, "typing"])
        ]
    );
    let log = st.world.0.log.lock().unwrap().clone();
    assert!(
        log.iter()
            .filter(|e| e[0] == "build")
            .all(|e| e[1]["name"] == "codex" && e[1]["role"] == "orchestrator"),
        "{log:?}"
    );
    assert!(!log.iter().any(|e| e[0] == "start"), "no model call");
}

/// ORCH-781: the front door's AI changing (`runtimes.use`) ends the other runtimes' ready programs and readies the
/// new one, naming the change; no model call.
// decision: ORCH-781
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn changing_the_front_doors_ai_readies_the_new_one_and_retires_the_rest() {
    let st = signed_in_with("[role_models]\norchestrator = {runtime = \"codex\"}\n");
    st.world
        .0
        .readies
        .store(true, std::sync::atomic::Ordering::SeqCst);
    let area = Runtimes::new(st.home.host.clone(), st.deps.clone());
    let mut p = Map::new();
    p.insert("runtime".into(), json!("claude"));
    area.use_runtime(&p).await.expect("set");
    let mut log = vec![];
    for _ in 0..200 {
        log = st.world.0.log.lock().unwrap().clone();
        if log.iter().any(|e| e[0] == "prepare") {
            break;
        }
        tokio::time::sleep(std::time::Duration::from_millis(10)).await;
    }
    assert!(log.contains(&json!(["retire", "claude"])), "{log:?}");
    assert_eq!(log.last(), Some(&json!(["prepare", true, "ai_changed"])));
    let built: Vec<&Value> = log.iter().filter(|e| e[0] == "build").collect();
    assert_eq!(built.last().unwrap()[1]["name"], json!("claude"));
    let retired = log.iter().position(|e| e[0] == "retire").unwrap();
    let readied = log.iter().position(|e| e[0] == "prepare").unwrap();
    assert!(retired < readied, "the old ones end first: {log:?}");
    assert!(!log.iter().any(|e| e[0] == "start"), "no model call");
}
