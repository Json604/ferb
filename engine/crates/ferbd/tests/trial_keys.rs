//! The real-model trials' keys (src/standins_trial.rs, engine/trials/) through the composed `ferbd daemon` with the
//! test stand-ins (tests/life, TEST-512): each switch FERB.app keeps off (ORCH-756 tool core, ORCH-757 the checker's
//! middle path, ORCH-760 the fresh run with its size and note) set by `switches`, an upstream that isn't local refused
//! at start, the Claude token taken out of the program's environment, and the scripted front door's hand-off with the
//! rest of the calls the real runtime's. Temp folders only; no model, no network beyond the loopback.

#[path = "../../ferb-supervisor/tests/support_entries/mod.rs"]
mod entry_rules;
mod life;
mod shim;
mod support;

use std::collections::BTreeSet;
use std::time::Duration;

use ferb_gateway::tool_core;
use life::*;
use serde_json::{json, Value};
use support::*;

const GOAL: &str = "List the home folder";

fn listings(n: usize) -> Vec<(&'static str, Value)> {
    (0..n).map(|_| ("fs.list", json!({"path": "~"}))).collect()
}

fn long_run(calls: &[(&str, Value)], size: i64, answer: &str) -> Value {
    let mut c = with_tools(worker_done(answer), calls);
    c["context_tokens"] = json!(size);
    c
}

fn spans(life: &Life, kind: &str) -> Vec<Value> {
    let db = rusqlite::Connection::open(life.run.home.join("ferb.db")).unwrap();
    db.busy_timeout(Duration::from_secs(5)).unwrap();
    let mut q = db
        .prepare("SELECT input_json FROM spans WHERE kind = ?1 ORDER BY rowid")
        .unwrap();
    q.query_map([kind], |r| r.get::<_, String>(0))
        .unwrap()
        .map(|r| serde_json::from_str(&r.unwrap()).unwrap_or(Value::Null))
        .collect()
}

/// The parts of each started call of a role, in order.
fn parts_of(life: &Life, role: &str) -> Vec<Vec<String>> {
    let made = life.made();
    life.started()
        .iter()
        .filter(|s| {
            made.get(s["n"].as_u64().unwrap_or(0) as usize)
                .is_some_and(|r| r == role)
        })
        .map(|s| {
            s["parts"]
                .as_array()
                .unwrap()
                .iter()
                .map(|p| p.as_str().unwrap_or("").to_string())
                .collect()
        })
        .collect()
}

fn done(life: &Life) {
    life.wait("the task is done", 60, |l| {
        l.root_status().as_deref() == Some("done")
    });
}

fn fresh_model(size: i64) -> Model {
    Model::default()
        .planner(plan_task(GOAL, "On it."))
        .worker(long_run(&listings(10), size, "The first run's answer."))
        .worker(long_run(&[], size, "Listed it."))
        .checker(always(check_accept()))
}

/// `fresh_at` lowers the size a run is ended at and `note_tokens` sizes its note; with neither, the same run at that
/// size goes on to its answer (the owner's 200k).
// decision: ORCH-760
// decision: TEST-519
#[test]
fn the_fresh_runs_size_and_note_are_the_switches() {
    let tmp = root();
    let life = Life::start_with(
        tmp.path(),
        "01",
        fresh_model(5_000),
        json!({"switches": {"fresh_at": 4_000, "note_tokens": 300}}),
    );
    let mut turn = life.send("list my home folder");
    done(&life);
    turn.end();
    let fresh = spans(&life, "worker.fresh_run");
    assert_eq!(fresh.len(), 1, "{fresh:?}");
    assert_eq!(fresh[0]["threshold"], 4_000);
    let runs = parts_of(&life, "worker:default");
    assert_eq!(runs.len(), 2);
    let note = runs[1]
        .iter()
        .find(|p| p.starts_with("FERB ended your earlier run"))
        .unwrap_or_else(|| panic!("the note: {:?}", runs[1]))
        .clone();
    // a scripted daemon counts tokens by the byte ceiling (one per byte): 300 is the note cut to its opening
    assert!(note.len() <= 300, "{} bytes: {note}", note.len());
    assert!(!note.contains(GOAL), "too small for the goal: {note}");

    let plain = Life::start(tmp.path(), "02", fresh_model(5_000));
    let mut turn = plain.send("list my home folder");
    done(&plain);
    turn.end();
    assert!(spans(&plain, "worker.fresh_run").is_empty());
    assert_eq!(parts_of(&plain, "worker:default").len(), 1);
}

/// `fresh_run: false` keeps a run past the size going (as FERB.app), whatever the script's default.
// decision: ORCH-760
#[test]
fn the_fresh_run_switch_turns_it_off() {
    let tmp = root();
    let life = Life::start_with(
        tmp.path(),
        "01",
        fresh_model(250_000),
        json!({"switches": {"fresh_run": false}}),
    );
    let mut turn = life.send("list my home folder");
    done(&life);
    turn.end();
    assert!(spans(&life, "worker.fresh_run").is_empty());
    assert_eq!(parts_of(&life, "worker:default").len(), 1);
}

/// `check_middle_path: true` gives the check the middle path's block (each run's newest look in full, the rest one
/// line each); without it the check reads every call in full (FERB.app today).
// decision: ORCH-757
#[test]
fn the_middle_path_is_the_switch() {
    let tmp = root();
    let model = || {
        Model::default()
            .planner(plan_task(GOAL, "On it."))
            .worker(with_tools(worker_done("Listed it."), &listings(3)))
            .checker(always(check_accept()))
            .script("lean_check", json!(true))
    };
    let on = Life::start_with(
        tmp.path(),
        "01",
        model(),
        json!({"switches": {"check_middle_path": true}}),
    );
    let mut turn = on.send("list my home folder");
    done(&on);
    turn.end();
    let checks = parts_of(&on, "checker");
    assert_eq!(checks.len(), 1);
    let head = &ferb_orchestrator::check_evidence::HEAD[..60];
    assert!(
        checks[0].iter().any(|p| p.contains(head)),
        "{:?}",
        checks[0]
    );

    let off = Life::start(tmp.path(), "02", model());
    let mut turn = off.send("list my home folder");
    done(&off);
    turn.end();
    let checks = parts_of(&off, "checker");
    assert!(!checks[0].iter().any(|p| p.contains(head)));
    assert!(checks[0]
        .iter()
        .any(|p| p.contains("Recorded tool calls of this task: ")));
}

/// `tool_core: false` lists every tool in full (FERB.app today); a test daemon otherwise has the core.
// decision: ORCH-756
#[test]
fn the_tool_core_is_the_switch() {
    let tmp = root();
    let listing = |run: &Run| {
        run.control(
            json!({"do": "listing", "run": true, "task_id": "t", "worker_id": "w",
                           "identity": "owner", "scopes": shim::all_scopes()}),
        )
    };
    let lean = tool_core::listed_only_schema();
    let lines = |v: &Value| -> BTreeSet<String> {
        v.as_array()
            .unwrap()
            .iter()
            .filter(|r| r["input_schema"] == lean)
            .map(|r| r["name"].as_str().unwrap().to_string())
            .collect()
    };
    let off = Run::start(tmp.path(), "01", json!({"switches": {"tool_core": false}}));
    assert!(lines(&listing(&off)).is_empty(), "every tool in full");
    let on = Run::start(tmp.path(), "02", json!({}));
    assert!(!lines(&listing(&on)).is_empty(), "the core and lines");
}

/// An upstream that isn't on this Mac's loopback stops the daemon at start: a trial's programs reach only its relay.
// decision: TEST-520
#[test]
fn an_upstream_off_the_loopback_is_refused_at_start() {
    let tmp = root();
    for (n, up) in [
        json!({"claude": "https://api.anthropic.com"}),
        json!({"codex": {"base_url": "https://chatgpt.com/backend-api/codex"}}),
        json!({"proxy": "http://10.1.2.3:3128"}),
    ]
    .into_iter()
    .enumerate()
    {
        let (home, user) = Run::paths(tmp.path(), &format!("{n:02}"));
        std::fs::create_dir_all(&home).unwrap();
        std::fs::create_dir_all(&user).unwrap();
        let stand = tmp.path().join(format!("{n:02}-stand.json"));
        std::fs::write(
            &stand,
            json!({"upstreams": up, "user_home": user.to_string_lossy()}).to_string(),
        )
        .unwrap();
        let out = std::process::Command::new(BIN)
            .arg("daemon")
            .env_clear()
            .env("FERB_HOME", &home)
            .env("HOME", &user)
            .env("PATH", "/usr/bin:/bin")
            .env("FERBD_STAND_INS", &stand)
            .output()
            .unwrap();
        assert_eq!(out.status.code(), Some(78), "{up}");
        assert!(String::from_utf8_lossy(&out.stderr).contains("not a local address"));
    }
}

/// The Claude token the runner gives the program is gone from its environment before anything starts: a shell
/// command FERB runs never sees it.
// decision: TEST-518
#[test]
fn the_claude_token_leaves_the_programs_environment() {
    let tmp = root();
    let run = Run::start_env(
        tmp.path(),
        "01",
        json!({}),
        vec![(
            "FERB_TRIAL_CLAUDE_TOKEN".into(),
            "invented-trial-token-7f3a".into(),
        )],
    );
    // the live environment the runtimes copy for every program (ferb_runtimes' `Host::system`)
    let has = run.control(json!({"do": "env_has", "name": "FERB_TRIAL_CLAUDE_TOKEN"}));
    assert_eq!(has, json!(false));
    let has = run.control(json!({"do": "env_has", "name": "FERBD_STAND_INS"}));
    assert_eq!(has, json!(true), "the check reads the live environment");
}

/// The scripted front door's hand-off starts the task with the scripted goal; the worker's call is the real
/// runtime's (here no program is installed, so it fails as FERB.app's would without Codex).
// decision: ORCH-749
#[test]
fn the_scripted_front_door_hands_off_and_the_worker_is_real() {
    let tmp = root();
    let front = tmp.path().join("front.json");
    let hand_off = json!({"ack": "On it.", "goal": "Write hello into a.txt", "complexity": "simple",
                          "quote": "write hello into a.txt", "name": "Hello file",
                          "done_when": "a.txt holds hello", "identity": "owner", "answers_question": false});
    std::fs::write(
        &front,
        json!({"by_role": {"orchestrator": [{"events": [
            {"kind": "front_call", "name": "chat.dispatch_task", "arguments": hand_off},
            {"kind": "usage", "data": {"input_tokens": 10, "output_tokens": 5}},
            {"kind": "final", "data": {"text": ""}}]}]}, "calls": []})
        .to_string(),
    )
    .unwrap();
    let run = Run::start(
        tmp.path(),
        "01",
        json!({"group_a": false, "front": front.to_string_lossy(), "fake_clock": false}),
    );
    let mut c = Raw::connect(&run.socket()).unwrap();
    c.hello("cli").unwrap();
    c.send(
        &json!({"jsonrpc": "2.0", "id": 1, "method": "chat.attach", "params": {"new": false}})
            .to_string(),
    );
    let attached: Value = loop {
        let v: Value = serde_json::from_str(&c.recv().unwrap()).unwrap();
        if v["id"] == json!(1) {
            break v;
        }
    };
    let session = attached["result"]["session_id"]
        .as_str()
        .unwrap()
        .to_string();
    c.send(
        &json!({"jsonrpc": "2.0", "id": 2, "method": "chat.send",
                "params": {"session_id": session, "text": "Please write hello into a.txt"}})
        .to_string(),
    );
    let until = std::time::Instant::now() + Duration::from_secs(60);
    let db = rusqlite::Connection::open(run.home.join("ferb.db")).unwrap();
    db.busy_timeout(Duration::from_secs(5)).unwrap();
    let goal = loop {
        let g: Option<String> = db
            .query_row(
                "SELECT goal FROM tasks WHERE parent_id IS NULL LIMIT 1",
                [],
                |r| r.get(0),
            )
            .ok();
        if let Some(g) = g {
            break g;
        }
        assert!(std::time::Instant::now() < until, "no task started");
        std::thread::sleep(Duration::from_millis(100));
    };
    assert_eq!(goal, "Write hello into a.txt");
    // the worker's call went to the real runtimes (none installed in a test home), never the script
    let worker_spans = loop {
        let n: i64 = db
            .query_row(
                "SELECT count(*) FROM spans WHERE kind = 'worker' AND json_extract(input_json, '$.role') = 'worker'",
                [],
                |r| r.get(0),
            )
            .unwrap_or(0);
        if n > 0 || std::time::Instant::now() >= until {
            break n;
        }
        std::thread::sleep(Duration::from_millis(100));
    };
    assert!(worker_spans > 0, "a worker run started");
    let script = run.control(json!({"do": "script"}));
    let roles: Vec<String> = script["made"]
        .as_array()
        .unwrap()
        .iter()
        .map(|m| m["runtime_role"].as_str().unwrap_or("").to_string())
        .collect();
    assert_eq!(
        roles,
        vec!["orchestrator"],
        "only the front door's call was scripted"
    );
}
