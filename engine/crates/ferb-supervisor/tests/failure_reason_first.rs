//! ORCH-769 (superseding ORCH-768's opener): a failed task's answer leads with its reason, through the real
//! supervisor on recorded chat scenarios whose scripted worker or check answer the test changes (invented: no
//! recording has these answers). The first line is the line the worker or the check wrote for the owner with that
//! reason; when there is none (an older recording, an empty field, code's own sentence) it is "I couldn't finish this
//! task." and the reason. Every place the owner reads the end (the task's outcome, its stored result, the result event
//! FERB.app, the phone and the notifications draw) reads the same first line.

mod common;
mod support_control;

use std::sync::atomic::Ordering;

use serde_json::{json, Value};
use support_control::{run_with, world_with, World};

const NAME: &str = "check_in_after_five";
const REASON: &str = "FERB saves a password only for the site or app it fills; there is no password saved on its own \
                      under a name";
const FOUND: &str = "Nothing was saved, and no password was asked for in chat.";
const LINE: &str =
    "Couldn't save \u{201c}test\u{201d}: FERB only saves a password for a specific site or app.";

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

fn index(calls: &[Value], key: &str) -> usize {
    calls.iter().position(|c| c["key"] == key).unwrap()
}

/// The scenario with its worker's report not done, with `reason` and `said` as its answer, and no checker run.
fn failed_with(reason: &str, said: &str) -> World {
    failed_with_line(reason, said, None)
}

/// [`failed_with`], the report carrying `line` as its `owner_line` (None: no such field, as Python's reports).
fn failed_with_line(reason: &str, said: &str, line: Option<&str>) -> World {
    let mut w = world_with(NAME, |calls| {
        let at = index(calls, "worker");
        let mut report = answer(&calls[at]);
        report["status"] = json!("not_done");
        report["reason"] = json!(reason);
        report["answer"] = json!(said);
        report["question"] = Value::Null;
        if let Some(line) = line {
            report["owner_line"] = json!(line);
        }
        answered(&mut calls[at], report);
    });
    w.daemon.checks_every_report.store(false, Ordering::SeqCst);
    let _ = run_with(&mut w, NAME, |_| {});
    w
}

/// one_step_task with its check choosing fail with `reason`, and `line` as its `owner_line` (None: no such field).
fn check_failed(reason: &str, line: Option<&str>) -> World {
    let name = "one_step_task";
    let mut w = world_with(name, |calls| {
        let v = index(calls, "worker.verify");
        let mut verdict = answer(&calls[v]);
        verdict["results"][0]["met"] = json!(false);
        verdict["next"] = json!("fail");
        verdict["reason"] = json!(reason);
        if let Some(line) = line {
            verdict["owner_line"] = json!(line);
        }
        answered(&mut calls[v], verdict);
    });
    let _ = run_with(&mut w, name, |_| {});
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
/// found follows as its own paragraph. A report without a line for the owner (a recording from before ORCH-769)
/// opens as ORCH-768 did.
// decision: ORCH-769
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
// decision: ORCH-769
#[test]
fn a_reason_without_an_answer_is_said_once_on_the_first_line() {
    let w = failed_with("The site errored.", "");
    let (_, said, _, stored, _) = told(&w);
    assert_eq!(said, "I couldn't finish this task. The site errored.");
    assert_eq!(stored, said);
}

/// The worker's answer that only repeats its reason isn't said twice.
// decision: ORCH-769
#[test]
fn an_answer_equal_to_the_reason_is_not_repeated() {
    let w = failed_with("The site errored.", "The site errored.");
    let (_, said, _, _, _) = told(&w);
    assert_eq!(said, "I couldn't finish this task. The site errored.");
}

/// The owner's "agree to both C": the worker's line for the owner is the first line, with no fixed opener, wherever
/// the end is shown; what it found follows; the reason stays in the record (the summary).
// decision: ORCH-769
#[test]
fn a_not_done_report_leads_with_its_line_for_the_owner() {
    let w = failed_with_line(REASON, FOUND, Some(LINE));
    let (status, said, summary, stored, events) = told(&w);
    assert_eq!(status, "failed");
    assert_eq!(said, format!("{LINE}\n\n{FOUND}"));
    assert_eq!(
        first_line(&summary),
        format!("I couldn't finish this task. {REASON}.")
    );
    assert_eq!(stored, said);
    assert!(!events.is_empty(), "no task.result event");
    for e in &events {
        assert_eq!(first_line(e), LINE, "{e}");
    }
}

/// A line with no answer: the line alone (the reason isn't repeated under it); a line written over several lines is
/// shown on one; an empty line opens as ORCH-768 did.
// decision: ORCH-769
#[test]
fn the_owners_line_stands_alone_on_one_line_and_an_empty_one_falls_back() {
    let w = failed_with_line(REASON, "", Some(LINE));
    assert_eq!(told(&w).1, LINE);
    let w = failed_with_line(
        "The site errored.",
        "",
        Some("Couldn't send it:\n  the site\terrored."),
    );
    assert_eq!(told(&w).1, "Couldn't send it: the site errored.");
    let w = failed_with_line("The site errored.", "", Some("  "));
    assert_eq!(told(&w).1, "I couldn't finish this task. The site errored.");
}

/// The check's fail: its line for the owner leads the answer; without one, ORCH-768's opener and the check's reason.
// decision: ORCH-769
#[test]
fn a_checks_fail_leads_with_its_line_for_the_owner() {
    let why = "The message wasn't sent: the chat still shows it typed and not sent.";
    let line = "Couldn't say hello: the message is typed but wasn't sent.";
    let (status, said, _, stored, _) = told(&check_failed(why, Some(line)));
    assert_eq!(status, "failed");
    assert_eq!(first_line(&said), line, "{said}");
    assert_eq!(stored, said);
    let (_, said, _, _, _) = told(&check_failed(why, None));
    assert_eq!(
        first_line(&said),
        format!("I couldn't finish this task. {why}"),
        "{said}"
    );
}

/// ORCH-770 (the owner's "agree to both C"): a plan that ended at a step the owner stopped (cancelled, "stopped by
/// you") reads as FERB's stop line, never as a step that "couldn't be done"; any other ended step still names itself.
// decision: ORCH-770
#[test]
fn a_step_the_owner_stopped_reads_as_his_stop() {
    let step = |id: &str, goal: &str| {
        ferb_orchestrator::validate::step_validate(&ferb_context::Py::from_value(&json!({
            "id": id, "kind": "do", "label": "", "goal": goal, "depends_on": [], "inputs": [],
            "worker_type": "default", "conditions": [], "until": null, "event": null, "event_match": [],
            "conversation": null, "question": "", "options": [], "repeat": null, "earlier_results": []})))
        .unwrap()
    };
    let steps = vec![
        step("worker", "Find every assignment due"),
        step("answer", "Report them"),
    ];
    let status = |id: &str| {
        Some(
            if id == "worker" {
                "cancelled"
            } else {
                "pending"
            }
            .to_string(),
        )
    };
    let summary = |by_owner: bool| {
        ferb_supervisor::lines::stopped_plan_summary(&steps, &status, &|id: &str| {
            by_owner && id == "worker"
        })
    };
    assert_eq!(summary(true), ferb_orchestrator::answer_marks::STOPPED);
    assert_eq!(
        summary(false),
        "The step \u{201c}Find every assignment due\u{201d} couldn't be done."
    );
}
