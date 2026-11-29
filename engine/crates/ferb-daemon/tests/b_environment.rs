//! `ferb/daemon/areas/environment.py` against `engine/fixtures/daemon-b/environment.json` (made by `environment.py`
//! beside it): each case's recorded daemon state handed to the Rust functions through fake seams, comparing the
//! answer, the journal rows, the drivers' calls and the state left behind byte for byte (`json.dumps`).

mod b_support;

use std::collections::{BTreeMap, BTreeSet};
use std::path::PathBuf;
use std::sync::{Arc, Mutex};

use b_support::{fixture, Home};
use ferb_browser::pairing::Binding;
use ferb_browser::profiles::BrowserProfile;
use ferb_core::interfaces::BoxFuture;
use ferb_core::types::Identity;
use ferb_daemon::areas_b::environment::{
    self as env, Bridge, Hub, ReleaseError, Seams, SecretSpec, TabDriver, TaskRec,
};
use ferb_identity::Secret;
use ferb_sanitize::untrusted::NoRandomness;
use serde_json::{json, Map, Value};

fn s(v: &Value) -> String {
    v.as_str().map(str::to_owned).unwrap_or_default()
}

fn strs(v: &Value) -> Vec<String> {
    v.as_array().into_iter().flatten().map(s).collect()
}

fn pairs(v: &Value) -> Vec<(String, String)> {
    v.as_array()
        .into_iter()
        .flatten()
        .map(|p| (s(&p[0]), s(&p[1])))
        .collect()
}

struct Driver {
    st: Value,
    name: &'static str,
    log: Arc<Mutex<Vec<Value>>>,
}

impl TabDriver for Driver {
    fn task_tabs(&self, task_id: &str) -> Vec<Map<String, Value>> {
        self.st["tabs"][task_id]
            .as_array()
            .into_iter()
            .flatten()
            .filter_map(|t| t.as_object().cloned())
            .collect()
    }
    fn urls_of(&self, task_id: &str) -> Vec<String> {
        strs(&self.st["urls"][task_id])
    }
    fn keep_tabs_open(&self, task_id: &str) {
        self.log
            .lock()
            .unwrap()
            .push(json!([self.name, "keep_tabs_open", task_id]));
    }
    fn rest<'a>(&'a self, task_id: &'a str, resting: bool) -> BoxFuture<'a, ()> {
        Box::pin(async move {
            self.log
                .lock()
                .unwrap()
                .push(json!([self.name, "rest", task_id, resting]));
        })
    }
    fn release<'a>(&'a self, _task_id: &'a str) -> BoxFuture<'a, Result<Vec<Value>, ReleaseError>> {
        Box::pin(async { Ok(vec![]) })
    }
    fn has_wake(&self) -> bool {
        self.st["wake"].as_bool().unwrap_or(false)
    }
}

struct FakeHub(Value);

impl Hub for FakeHub {
    fn bridge(&self, browser: &str, folder: &str) -> Option<Bridge> {
        let b = self.0["bridges"].get(format!("{browser}/{folder}"))?;
        Some(Bridge {
            connected: b["conn"].as_bool().unwrap_or(false),
            version: s(&b["version"]),
        })
    }
    fn unpaired(&self) -> Vec<String> {
        self.0["unpaired"]
            .as_object()
            .into_iter()
            .flatten()
            .map(|(_, v)| s(v))
            .collect()
    }
    fn problem(&self, b: &Binding) -> Option<String> {
        self.0["problems"]
            .get(format!("{}/{}", b.browser, b.folder))
            .map(s)
    }
}

struct Fake {
    st: Value,
    support: PathBuf,
    log: Arc<Mutex<Vec<Value>>>,
    missing: Mutex<Vec<String>>,
    providers: Mutex<Vec<String>>,
}

fn profile(p: &Value) -> BrowserProfile {
    BrowserProfile::new(
        &s(&p["browser"]),
        &s(&p["folder"]),
        &s(&p["display_name"]),
        &s(&p["email"]),
    )
}

impl Fake {
    fn driver(&self, key: &str, name: &'static str) -> Option<Arc<dyn TabDriver>> {
        let st = self.st["drivers"].get(key)?;
        if st.is_null() {
            return None;
        }
        Some(Arc::new(Driver {
            st: st.clone(),
            name,
            log: self.log.clone(),
        }))
    }
}

impl Seams for Fake {
    fn identity_profile(&self) -> Option<(String, String)> {
        let p = self.st.get("identity_profile")?;
        p.as_array().map(|a| (s(&a[0]), s(&a[1])))
    }
    fn pairings(&self) -> Option<Vec<Binding>> {
        let list = self.st.get("pairings")?.as_array()?;
        Some(
            list.iter()
                .map(|b| Binding {
                    install_id: s(&b["install_id"]),
                    browser: s(&b["browser"]),
                    folder: s(&b["folder"]),
                    identity: if b["identity"] == "ferb" {
                        Identity::Ferb
                    } else {
                        Identity::Owner
                    },
                })
                .collect(),
        )
    }
    fn pairing_version(&self, install_id: &str) -> String {
        s(&self.st["pairing_versions"][install_id])
    }
    fn alignment(&self) -> Vec<Value> {
        self.st["alignment"].as_array().cloned().unwrap_or_default()
    }
    fn profiles(&self) -> Vec<BrowserProfile> {
        self.st["profiles"]
            .as_array()
            .into_iter()
            .flatten()
            .map(profile)
            .collect()
    }
    fn fresh_profiles(&self) -> Vec<BrowserProfile> {
        self.profiles()
    }
    fn installed_apps(&self) -> Vec<(String, String)> {
        pairs(&self.st["installed_apps"])
    }
    fn running_bundle_ids(&self) -> Option<BTreeSet<String>> {
        match &self.st["running"] {
            Value::String(_) => None,
            v => Some(strs(v).into_iter().collect()),
        }
    }
    fn macos_version(&self) -> String {
        match self.st.get("macos") {
            Some(v) => s(v),
            None => "26.1".into(),
        }
    }
    fn browser_data_dir_override(&self, _browser: &str) -> Option<PathBuf> {
        None
    }
    fn support(&self) -> PathBuf {
        self.support.clone()
    }
    fn browser_support(&self) -> PathBuf {
        self.support.clone()
    }
    fn profile_state(&self, p: &BrowserProfile, extension: Option<&str>) -> String {
        match self.st["profile_states"].get(format!("{}/{}", p.browser, p.folder)) {
            Some(v) => s(v),
            None => format!("ext:{}", extension.unwrap_or("None")),
        }
    }
    fn worker_types(&self) -> Value {
        self.st.get("worker_types").cloned().unwrap_or(json!([]))
    }
    fn task(&self, task_id: &str) -> Option<TaskRec> {
        let t = self.st["tasks"].get(task_id)?;
        let opt = |v: &Value| v.as_str().map(str::to_owned);
        Some(TaskRec {
            id: task_id.into(),
            tree_id: opt(&t["tree_id"]),
            role: s(&t["role"]),
            parent_id: opt(&t["parent_id"]),
            scopes: strs(&t["scopes"]).into_iter().collect(),
            request_id: opt(&t["request_id"]),
            identity: t["identity"].as_str().unwrap_or("owner").into(),
            device_id: t["device_id"].as_str().unwrap_or("dev").into(),
        })
    }
    fn readable_tasks(&self, tree: &str) -> Option<BTreeSet<String>> {
        let r = self.st.get("readable")?;
        if r.is_null() {
            return None;
        }
        Some(match r.get(tree) {
            Some(v) => strs(v).into_iter().collect(),
            None => BTreeSet::from([tree.to_owned()]),
        })
    }
    fn router(&self) -> Option<Arc<dyn TabDriver>> {
        self.driver("router", "router")
    }
    fn ferb_identity(&self) -> Option<Arc<dyn TabDriver>> {
        self.driver("ferb_identity", "ferb_identity")
    }
    fn activity_search(&self, _words: &str) -> Vec<Map<String, Value>> {
        self.st["activity"]
            .as_array()
            .into_iter()
            .flatten()
            .filter_map(|r| r.as_object().cloned())
            .collect()
    }
    fn wrap_untrusted(&self, text: &str) -> Result<String, NoRandomness> {
        Ok(ferb_sanitize::untrusted::wrap_untrusted_with_id(
            text,
            "0123456789ab",
        ))
    }
    fn registered_scopes(&self) -> BTreeSet<String> {
        self.st["registered"]
            .as_array()
            .into_iter()
            .flatten()
            .flat_map(strs)
            .collect()
    }
    fn identity_browser(&self) -> bool {
        self.st["identity_browser"].as_bool().unwrap_or(false)
    }
    fn browsing(&self) -> Map<String, Value> {
        self.st["browsing"].as_object().cloned().unwrap_or_default()
    }
    fn permissions(&self) -> BTreeMap<String, bool> {
        self.st["permissions"]
            .as_object()
            .into_iter()
            .flatten()
            .map(|(k, v)| (k.clone(), v.as_bool().unwrap_or(false)))
            .collect()
    }
    fn runtime_for(&self, role: &str) -> String {
        s(&self.st["runtime_for"][role])
    }
    fn stored_api_keys(
        &self,
        providers: &[String],
        problems: &mut Vec<Value>,
    ) -> Result<Vec<Secret>, String> {
        self.providers
            .lock()
            .unwrap()
            .extend(providers.iter().cloned());
        let keys = &self.st["keys"];
        problems.extend(keys["problems"].as_array().cloned().unwrap_or_default());
        if keys["raise"].as_bool().unwrap_or(false) {
            return Err("RuntimeError".into());
        }
        Ok(strs(&keys["values"]).into_iter().map(Secret::new).collect())
    }
    fn about_summary(&self) -> String {
        self.st
            .get("about")
            .map(s)
            .unwrap_or_else(|| "FERB about.".into())
    }
    fn secret_specs(&self) -> Vec<SecretSpec> {
        self.st["secrets"]
            .as_array()
            .into_iter()
            .flatten()
            .map(|x| SecretSpec {
                key: s(&x["key"]),
                account_hint: s(&x["account_hint"]),
                allowed_origins: strs(&x["allowed_origins"]),
            })
            .collect()
    }
    fn missing_dev_tools(&self) -> Vec<String> {
        self.missing.lock().unwrap().clone()
    }
    fn clear_missing_dev_tools(&self) {
        self.missing.lock().unwrap().clear();
    }
    fn dev_tools_installed(&self) -> bool {
        self.st["dev_tools_installed"].as_bool().unwrap_or(false)
    }
    fn time_meanings(&self) -> Vec<(String, String)> {
        pairs(&self.st["time_meanings"])
    }
    fn models(&self) -> Vec<(String, String)> {
        match self.st.get("models") {
            Some(m) => m
                .as_object()
                .into_iter()
                .flatten()
                .map(|(k, v)| (k.clone(), s(v)))
                .collect(),
            None => vec![("planner".into(), "model-a".into())],
        }
    }
    fn schedule_facts(&self, last_runs: bool) -> Option<Vec<String>> {
        let f = self.st.get("schedule_facts").filter(|v| !v.is_null())?;
        Some(strs(&f[if last_runs { "last_runs" } else { "plain" }]))
    }
    fn reminder_facts(&self) -> Option<Vec<String>> {
        self.st
            .get("reminder_facts")
            .filter(|v| !v.is_null())
            .map(strs)
    }
    fn hub(&self) -> Option<Arc<dyn Hub>> {
        let h = self.st.get("hub").filter(|v| !v.is_null())?;
        Some(Arc::new(FakeHub(h.clone())))
    }
    fn unpaired_note(&self, browser: &str) -> String {
        s(&self.st["unpaired_notes"][browser])
    }
    fn restart_pending(&self) -> BTreeSet<String> {
        strs(&self.st["restart_pending"]).into_iter().collect()
    }
    fn device_line(&self) -> String {
        s(&self.st["device_line"])
    }
}

fn dumps(v: &Value) -> String {
    ferb_py::json::dumps(v)
}

fn run_case(c: &Value) -> Vec<String> {
    let home = Home::new(c["config"].as_str().unwrap_or(""));
    let support = home.dir.path().join("support");
    for (rel, doc) in c["files"].as_object().into_iter().flatten() {
        let p = support.join(rel);
        std::fs::create_dir_all(p.parent().unwrap()).unwrap();
        let text = match doc {
            Value::String(t) => t.clone(),
            other => ferb_py::json::dumps(other),
        };
        std::fs::write(&p, text).unwrap();
    }
    let f = Fake {
        st: c["state"].clone(),
        support,
        log: Arc::new(Mutex::new(vec![])),
        missing: Mutex::new(strs(&c["state"]["missing_dev_tools"])),
        providers: Mutex::new(vec![]),
    };
    let host = &home.host;
    let args = c["args"].as_array().cloned().unwrap_or_default();
    let a0 = args.first().map(s).unwrap_or_default();
    let flag = |i: usize, d: bool| args.get(i).and_then(Value::as_bool).unwrap_or(d);
    let out: Value = match c["method"].as_str().unwrap() {
        "_environment" => {
            let e = env::environment(host, &f, &a0).unwrap();
            json!({"stable": e.stable, "live": e.live})
        }
        "_task_root" => json!(env::task_root(&f, &a0)),
        "_inspection_parent" => json!(env::inspection_parent(&f, &a0)),
        "_conversation_tasks" => json!(env::conversation_tasks(&f, &a0)),
        "_task_tabs" => json!(env::task_tabs(host, &f, &a0)),
        "_browser_context" => json!(env::browser_context(host, &f, &a0)),
        "_urls_of" => json!(env::urls_of(&f, &a0)),
        "_keep_tabs_open" => {
            env::keep_tabs_open(&f, &a0);
            Value::Null
        }
        "_loop_rest" => {
            let rt = tokio::runtime::Builder::new_current_thread()
                .build()
                .unwrap();
            rt.block_on(env::loop_rest(&f, &a0, flag(1, false)));
            Value::Null
        }
        "_relevant_context" => {
            let r = env::relevant_context(&f, &a0).unwrap();
            json!([r.text, r.origin, r.data, r.refs])
        }
        "_availability" => {
            let a = env::availability(&f);
            // decision: PRM-392 — the owner's browsers' line names where a password is saved; Python's didn't
            let text = ferb_orchestrator::availability::as_recorded(&a.text);
            json!({"scopes": a.scopes, "text": text, "missing": a.missing})
        }
        "_facts" => json!(env::facts(host, &f).unwrap()),
        // ORCH-699: a temporary chat's facts (no fact taken from memory)
        "_facts_without_memory" => json!(env::facts_with(host, &f, false).unwrap()),
        "_live_facts" => json!(env::live_facts(&f, flag(0, true), flag(1, false))),
        "_keychain_values" => {
            let mut problems = vec![];
            let (values, n) = env::keychain_values(&f, &mut problems);
            let values: Vec<&str> = values.iter().map(Secret::expose).collect();
            json!([values, n])
        }
        "_preload_secrets" => {
            env::preload_secrets(host, &f).unwrap();
            Value::Null
        }
        m => panic!("unknown method {m}"),
    };
    let journal: Vec<Value> = home
        .journal_rows()
        .into_iter()
        .map(|r| json!([r[0], r[1]]))
        .collect();
    let mut got = vec![
        format!("out {}", dumps(&out)),
        format!("journal {}", dumps(&Value::Array(journal))),
        format!(
            "log {}",
            dumps(&Value::Array(f.log.lock().unwrap().clone()))
        ),
    ];
    if c.get("missing_dev_tools").is_some() {
        got.push(format!(
            "missing_dev_tools {}",
            dumps(&json!(f.missing.lock().unwrap().clone()))
        ));
    }
    if c.get("providers").is_some() {
        got.push(format!(
            "providers {}",
            dumps(&json!(f.providers.lock().unwrap().clone()))
        ));
        let probe = s(&c["state"]["probe"]);
        got.push(format!("redacted_after {}", host.redact_text(&probe)));
    }
    got
}

/// ORCH-648 (fixed against Python): with no profile picked, the planner's fact says FERB asks once by itself and a plan
/// never asks which profile, instead of Python's "in a profile the owner names (none chosen for it)", which led a plan
/// to ask as a step of its own. Applied to the recorded `out` of the three `_facts` cases without FERB's account.
const NOT_PICKED: (&str, &str) = (
    "in a profile the owner names (none chosen for it).",
    ferb_orchestrator::browsing::NOT_PICKED_TAIL,
);

/// ORCH-725 (not Python's): one browser-profile list. The planner's stable facts leave out Python's "Paired owner
/// profiles" line (the inventory beside it names every profile with its account), and the connections line leaves out
/// each paired owner profile, whose state has a line of its own in the live facts when a hub tells it. Applied to the
/// recorded `out` of every `_environment` case; nothing else in it changes.
// decision: ORCH-725
fn one_profile_list(c: &Value) -> Value {
    const PAIRED: &str = "\nPaired owner profiles: ";
    const CONNECTIONS: &str = "\nBrowser profile connections now: ";
    let mut out = c["out"].clone();
    let (Some(stable), Some(live)) = (out["stable"].as_str(), out["live"].as_str()) else {
        return out;
    };
    let at = stable.find(PAIRED).expect("Python's paired line");
    let end = stable[at + 1..]
        .find('\n')
        .map_or(stable.len(), |e| at + 1 + e);
    let paired: Vec<Value> = serde_json::from_str(&stable[at + PAIRED.len()..end]).unwrap();
    let owner: BTreeSet<(String, String)> = paired
        .iter()
        .map(|p| (s(&p["browser"]), s(&p["profile"])))
        .collect();
    let stable = format!("{}{}", &stable[..at], &stable[end..]);
    let told = c["state"].get("hub").is_some_and(|h| !h.is_null());
    let live = match live.find(CONNECTIONS) {
        Some(at) if told => {
            let from = at + CONNECTIONS.len();
            let end = live[from..].find('\n').map_or(live.len(), |e| from + e);
            let all: Vec<Value> = serde_json::from_str(&live[from..end]).unwrap();
            let kept: Vec<Value> = all
                .into_iter()
                .filter(|p| !owner.contains(&(s(&p["browser"]), s(&p["profile"]))))
                .collect();
            let line = if kept.is_empty() {
                String::new()
            } else {
                format!("{CONNECTIONS}{}", dumps(&json!(kept)))
            };
            format!("{}{line}{}", &live[..at], &live[end..])
        }
        _ => live.to_string(),
    };
    out["stable"] = json!(stable);
    out["live"] = json!(live);
    out
}

fn expected(c: &Value) -> Vec<String> {
    let recorded = if c["method"] == "_environment" {
        dumps(&one_profile_list(c))
    } else {
        dumps(&c["out"])
    };
    let out_line = match c["out"].as_str() {
        Some(text) if text.contains(NOT_PICKED.0) => {
            dumps(&json!(text.replace(NOT_PICKED.0, NOT_PICKED.1)))
        }
        _ => recorded,
    };
    let mut out = vec![
        format!("out {out_line}"),
        format!("journal {}", dumps(&c["journal"])),
        format!("log {}", dumps(&c["log"])),
    ];
    if let Some(m) = c.get("missing_dev_tools") {
        out.push(format!("missing_dev_tools {}", dumps(m)));
    }
    if let Some(p) = c.get("providers") {
        out.push(format!("providers {}", dumps(p)));
        out.push(format!("redacted_after {}", s(&c["redacted_after"])));
    }
    out
}

// decision: ORCH-648
// decision: ORCH-725
#[test]
fn environment_matches_python() {
    let fx = fixture("daemon-b/environment.json");
    let cases = fx["cases"].as_array().unwrap();
    let named = cases
        .iter()
        .filter(|c| c["out"].as_str().is_some_and(|t| t.contains(NOT_PICKED.0)))
        .count();
    assert_eq!(
        named, 3,
        "the one named difference covers exactly three cases"
    );

    let (mut same, mut diffs) = (0usize, Vec::new());
    for c in cases {
        let (want, got) = (expected(c), run_case(c));
        for (i, w) in want.iter().enumerate() {
            match got.get(i) {
                Some(g) if g == w => same += 1,
                g => diffs.push(format!(
                    "{} ({}):\n  python: {w}\n  rust:   {}",
                    c["name"],
                    c["method"],
                    g.map_or("(none)", String::as_str)
                )),
            }
        }
    }
    eprintln!(
        "environment: {} cases, {same} comparisons equal",
        cases.len()
    );
    assert!(
        diffs.is_empty(),
        "{} difference(s):\n{}",
        diffs.len(),
        diffs.join("\n")
    );
    assert!(cases.len() >= 70);
}

/// T-1047: a task that can't capture because Screen Recording is off is told so; when a fresh reading saw the owner's
/// switch on and only this daemon's restart is missing, it is told that instead (FERB.app restarts once no task runs),
/// so it doesn't send the owner to grant it again.
// decision: DMN-597
#[test]
fn a_switch_waiting_for_the_restart_is_said_so_in_the_facts() {
    let avail = |pending: Value| {
        let c = json!({"method": "_availability", "config": "", "files": {}, "state": {
            "registered": [["screen"], ["audio"], ["mac:read", "mac:act"]],
            "pairings": [], "identity_browser": false,
            "permissions": {"accessibility": true, "screen": false},
            "restart_pending": pending}});
        let out: Value =
            serde_json::from_str(run_case(&c)[0].strip_prefix("out ").unwrap()).unwrap();
        out["text"].as_str().unwrap().to_string()
    };
    let off = avail(json!([]));
    assert!(
        off.contains("FERB doesn't have the Screen Recording permission"),
        "{off}"
    );
    let waiting = avail(json!(["screen_recording"]));
    assert!(waiting.contains(env::SCREEN_AFTER_RESTART), "{waiting}");
    assert!(waiting.contains(env::HEARING_AFTER_RESTART), "{waiting}");
    assert!(
        !waiting.contains("FERB doesn't have the Screen Recording permission"),
        "{waiting}"
    );
}

/// SENSE-421, a named addition to Python's live facts: this device's one line comes first; a case with no device line
/// (every recorded one) is Python's bytes, so the comparison above stays strict.
// decision: SENSE-421
#[test]
fn the_device_line_leads_the_live_facts() {
    let fx = fixture("daemon-b/environment.json");
    let line = "- This Mac “Studio”: Monday 2026-11-16 10:05, time zone Asia/Kolkata (UTC+05:30); place: Pune, \
                Maharashtra, India (city level)";
    let mut seen = 0;
    for c in fx["cases"].as_array().unwrap() {
        if c["method"] != "_live_facts" {
            continue;
        }
        let out = |c: &Value| -> String {
            let got: Value =
                serde_json::from_str(run_case(c)[0].strip_prefix("out ").unwrap()).unwrap();
            got.as_str().unwrap().to_string()
        };
        let mut with = c.clone();
        with["state"]["device_line"] = json!(line);
        assert_eq!(out(&with), format!("{line}\n{}", out(c)), "{}", c["name"]);
        seen += 1;
    }
    assert!(seen >= 5);
}

/// A temporary chat's roles read FERB's facts without the ones taken from memory (what a phrase of the owner's
/// means); every other fact stays as it is.
// decision: ORCH-699
#[test]
fn a_temporary_chat_reads_the_facts_without_memory() {
    let fx = fixture("daemon-b/environment.json");
    let case = fx["cases"]
        .as_array()
        .unwrap()
        .iter()
        .find(|c| c["name"] == "facts_mailbox")
        .unwrap()
        .clone();
    let out = |method: &str| -> String {
        let mut c = case.clone();
        c["method"] = json!(method);
        let line = run_case(&c).remove(0);
        let v: Value = serde_json::from_str(line.strip_prefix("out ").unwrap()).unwrap();
        v.as_str().unwrap().to_string()
    };
    let kept = out("_facts");
    let fresh = out("_facts_without_memory");
    assert!(
        kept.contains("When the owner says \u{201c}tonight\u{201d}"),
        "{kept}"
    );
    assert!(!fresh.contains("When the owner says"), "{fresh}");
    let without: Vec<&str> = kept
        .lines()
        .filter(|l| !l.starts_with("- When the owner says"))
        .collect();
    assert_eq!(fresh, without.join("\n"), "every other fact stays");
}

/// ORCH-725: with a hub (the live facts then give each paired owner profile its own line), the recorded `env_full`
/// case's planner facts list each profile once: the inventory in the stable facts, and in the connections line only
/// the profiles not paired to the owner.
// decision: ORCH-725
#[test]
fn the_planner_reads_one_browser_profile_list() {
    let fx = fixture("daemon-b/environment.json");
    let mut c = fx["cases"]
        .as_array()
        .unwrap()
        .iter()
        .find(|c| c["name"] == "env_full")
        .unwrap()
        .clone();
    c["state"]["hub"] = json!({"bridges": {"chrome/Default": {"conn": true, "version": "0.19.4"}}});
    let got = run_case(&c);
    let out: Value = serde_json::from_str(got[0].strip_prefix("out ").unwrap()).unwrap();
    let (stable, live) = (s(&out["stable"]), s(&out["live"]));
    assert!(!stable.contains("Paired owner profiles"), "{stable}");
    assert!(stable.contains("Browser/profile inventory"), "{stable}");
    let recorded = s(&c["out"]["live"]);
    assert!(recorded
        .contains(r#"{"browser": "chrome", "profile": "Default", "connection": "connected"}"#));
    assert!(
        !live.contains(r#"{"browser": "chrome", "profile": "Default""#),
        "the paired profile's own line tells it: {live}"
    );
    assert!(
        live.contains(r#"{"browser": "chrome", "profile": "Profile 1""#),
        "the others stay: {live}"
    );
    assert_eq!(dumps(&out), dumps(&one_profile_list(&c)));
}
