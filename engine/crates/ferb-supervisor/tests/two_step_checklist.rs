//! APP-1159 (owner 2026-12-01, "A and B"): a single ask whose plan has two steps shows them counted, as its checklist
//! (CHECKLIST_STEPS two; three in the Python code). Run through the supervisor on the recorded two-step scenario
//! (`stop_while_step_asks`: "Sort the downloads", then "Report what was sorted"), its model and tools stand-ins: the
//! plan the app gets carries the checklist with both steps' labels and step tasks, and the task's recorded end keeps
//! it. The replays compare everything else as recorded (named_diffs::app_1159).

mod common;
mod support_control;

use serde_json::Value;
use support_control::{run, world};

// decision: APP-1159
#[test]
fn a_two_step_plan_carries_its_checklist_to_the_app() {
    let name = "stop_while_step_asks";
    let mut w = world(name);
    let report = run(&mut w, name);
    eprintln!("{name}: {}", report.verdict());
    let db = w.db.lock().unwrap();
    let outcome: String = db
        .conn()
        .query_row(
            "SELECT outcome_json FROM tasks WHERE outcome_json LIKE '%checklist%' LIMIT 1",
            [],
            |r| r.get(0),
        )
        .expect("the task's end keeps its checklist");
    let outcome: Value = serde_json::from_str(&outcome).unwrap();
    let steps = outcome["checklist"]["steps"].as_array().expect("its steps");
    let labels: Vec<&str> = steps.iter().filter_map(|s| s["label"].as_str()).collect();
    assert_eq!(labels, ["Sort the downloads", "Report what was sorted"]);
    assert!(steps
        .iter()
        .all(|s| s["step_task_id"].as_str().is_some_and(|t| !t.is_empty())));
    // the steps' ends, for "1 of 2 steps done" and the ticks
    assert!(outcome["checklist"]["states"].is_object());
}
