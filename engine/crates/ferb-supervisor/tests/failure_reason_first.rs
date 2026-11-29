//! ORCH-768: a failed task's answer carries its reason in its first line, through the real supervisor on a recorded
//! chat scenario whose scripted worker answer the test changes (invented: no recording has these answers). Every
//! place the owner reads the end (the task's outcome, its stored result, the result event FERB.app, the phone and the
//! notifications draw) reads the same first line.

mod common;
mod support_control;

use std::sync::atomic::Ordering;

use serde_json::{json, Value};
use support_control::{run_with, world_with, World};

const NAME: &str = "check_in_after_five";
const REASON: &str = "FERB saves a password only for the site or app it fills; there is no password saved on its own \
                      under a name";
const FOUND: &str = "Nothing was saved, and no password was asked for in chat.";

fn answer(call: &Value) -> Value {
    let text = call["events"]
        .as_array()
        .unwrap()
        .iter()
        .find(|e| e["kind"] == "final")
        .and_then(|e| e["data"]["text"].as_str())
        .unwrap();
    serde_json::from_str(text).unwrap()
}

fn answered(call: &mut Value, to: Value) {
    for e in call["events"].as_array_mut().unwrap() {
        if e["kind"] == "final" {
            e["data"]["text"] = json!(ferb_py::json::dumps(&to));
        }
    }
}

/// The scenario with its worker's report not done, with `reason` and `said` as its answer, and no checker run.
fn failed_with(reason: &str, said: &str) -> World {
    let mut w = world_with(NAME, |calls| {
        let at = calls.iter().position(|c| c["key"] == "worker").unwrap();
        let mut report = answer(&calls[at]);
        report["status"] = json!("not_done");
        report["reason"] = json!(reason);
        report["answer"] = json!(said);
        report["question"] = Value::Null;
        answered(&mut calls[at], report);
    });
    w.daemon.checks_every_report.store(false, Ordering::SeqCst);
    let _ = run_with(&mut w, NAME, |_| {});
    w
}

/// (status, outcome answer, outcome summary, stored result answer, the result events' answers)
fn told(w: &World) -> (String, String, String, String, Vec<String>) {
    let db = w.db.lock().unwrap();
    let c = db.conn();
    let (status, outcome): (String, String) = c
        .query_row(
            "SELECT status, outcome_json FROM tasks WHERE id = (SELECT tree_id FROM tasks ORDER BY rowid LIMIT 1)",
            [],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )
        .unwrap();
    let out: Value = serde_json::from_str(&outcome).unwrap();
    let stored: String = c
        .query_row(
            "SELECT answer FROM task_results ORDER BY rowid LIMIT 1",
            [],
            |r| r.get(0),
        )
        .unwrap();
    drop(db);
    let events: Vec<String> = w
        .daemon
        .published
        .lock()
        .unwrap()
        .iter()
        .filter(|(kind, _)| kind == "task.result")
        .filter_map(|(_, d)| d["answer"].as_str().map(str::to_string))
        .collect();
    (
        status,
        out["answer"].as_str().unwrap_or("").to_string(),
        out["summary"].as_str().unwrap_or("").to_string(),
        stored,
        events,
    )
}

fn first_line(text: &str) -> &str {
    text.lines().next().unwrap_or("")
}

/// The owner's words of 2026-11-29: the failure says why, on its first line, wherever it is shown; what the worker
/// found follows as its own paragraph.
// decision: ORCH-768
#[test]
fn a_not_done_answer_leads_with_the_workers_reason() {
    let w = failed_with(REASON, FOUND);
    let (status, said, summary, stored, events) = told(&w);
    assert_eq!(status, "failed");
    let lead = format!("I couldn't finish this task. {REASON}.");
    assert_eq!(said, format!("{lead}\n\n{FOUND}"));
    assert_eq!(first_line(&summary), lead);
    assert_eq!(stored, said);
    assert!(!events.is_empty(), "no task.result event");
    for e in &events {
        assert_eq!(first_line(e), lead, "{e}");
    }
}

/// A not-done report with no answer of its own: the reason, once, on the first line, and nothing repeated under it.
// decision: ORCH-768
#[test]
fn a_reason_without_an_answer_is_said_once_on_the_first_line() {
    let w = failed_with("The site errored.", "");
    let (_, said, _, stored, _) = told(&w);
    assert_eq!(said, "I couldn't finish this task. The site errored.");
    assert_eq!(stored, said);
}

/// The worker's answer that only repeats its reason isn't said twice.
// decision: ORCH-768
#[test]
fn an_answer_equal_to_the_reason_is_not_repeated() {
    let w = failed_with("The site errored.", "The site errored.");
    let (_, said, _, _, _) = told(&w);
    assert_eq!(said, "I couldn't finish this task. The site errored.");
}
