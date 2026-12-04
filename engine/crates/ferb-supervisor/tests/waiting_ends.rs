//! A task waits on the owner ("waiting on you", needs_user) only while it has a question he can answer (ORCH-783,
//! owner 2026-12-01 "yes to all"). Live 2026-11-27 (task 7d8e3e00): the worker's question was refused at 10:23:20 as
//! the owner redirected, and one second later the task ended `needs_user`, "I need your answer to finish this task…",
//! with no question open; it stayed so four days, and the front door later continued it as old waiting work. Two tasks
//! of 2026-11-23 ended the same with no question asked at all. Through the real supervisor with stand-in models on the
//! recorded `check_in_after_five` (one booking task, its check scripted to ask) and `stop_by_chat` scenarios.
//!
//! Also APP-1158: code's own line when a continue carries an ended task on, "Picking up “<title>” from <day>." (no
//! day for a task from today).

mod common;
mod support_control;

use ferb_orchestrator::answer_marks::{DECLINED_LINE, NOT_FINISHED};
use serde_json::{json, Value};
use support_control::{run_with, world_with, World};

const QUESTION: &str = "Which booking site should I use for Friday?";
const ASKED: &str = "ap-a00000000001";

fn answered(call: &mut Value, to: Value) {
    for e in call["events"].as_array_mut().unwrap() {
        if e["kind"] == "final" {
            e["data"]["text"] = json!(ferb_py::json::dumps(&to));
        }
    }
}

/// Every check of the booking asks the owner `question` (the checker's own `ask`).
fn asks(question: &'static str) -> impl FnOnce(&mut Vec<Value>) {
    move |calls: &mut Vec<Value>| {
        for c in calls.iter_mut().filter(|c| c["key"] == "worker.verify") {
            answered(
                c,
                json!({"results": [{"index": 0, "met": null, "applies": true,
                        "evidence": "Seen in the worker's report.", "how": "Not visible from here."}],
                    "next": "ask", "findings": [], "missing": "The table isn't booked.", "instructions": "",
                    "worker_type": null, "question": question, "reason": "", "gaps": []}),
            );
        }
    }
}

/// The recorded steps with the recorded answers taken out; `reply` (the owner's tap on the question, if any) instead.
fn script(steps: &mut Vec<Value>, reply: Option<Value>) {
    steps.retain(|s| {
        !(s["do"] == "call"
            && s["lines"][0]["send"]
                .as_str()
                .is_some_and(|t| t.contains("chat.answer") || t.contains("chat.approve")))
    });
    steps.retain(|s| {
        s["do"] != "wait"
            && !(s["do"] == "call"
                && s["lines"][0]["send"]
                    .as_str()
                    .is_some_and(|t| t.contains("chat.status")))
    });
    let at = steps.iter().position(|s| s["do"] == "stream").unwrap();
    if let Some(params) = reply {
        steps.insert(
            at + 1,
            json!({"do": "wait", "until": "an approval is pending"}),
        );
        steps.insert(
            at + 2,
            json!({"do": "call", "conn": "app", "lines": [{"send": ferb_py::json::dumps(&json!({"jsonrpc": "2.0",
                "id": 90, "method": "chat.approve", "params": params}))}]}),
        );
    }
}

fn root(w: &World) -> (String, String, Value) {
    let db = w.db.lock().unwrap();
    let (id, status, outcome): (String, String, String) = db
        .conn()
        .query_row(
            "SELECT id, status, outcome_json FROM tasks WHERE id = (SELECT tree_id FROM tasks ORDER BY rowid LIMIT 1)",
            [],
            |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
        )
        .unwrap();
    (id, status, serde_json::from_str(&outcome).unwrap())
}

fn journal(w: &World, kind: &str) -> Vec<Value> {
    let db = w.db.lock().unwrap();
    let mut st = db
        .conn()
        .prepare("SELECT data_json FROM journal WHERE kind = ? ORDER BY seq")
        .unwrap();
    let rows: Vec<Value> = st
        .query_map([kind], |r| r.get::<_, String>(0))
        .unwrap()
        .map(|r| serde_json::from_str(&r.unwrap()).unwrap())
        .collect();
    rows
}

/// The 27 Nov sequence: the worker's question asked in place, the owner refuses it (No / dismissed), the attempt ends.
fn refused() -> World {
    let name = "check_in_after_five";
    let mut w = world_with(name, asks(QUESTION));
    let _ = run_with(&mut w, name, |steps| {
        script(steps, Some(json!({"approval_id": ASKED, "granted": false})))
    });
    w
}

/// The worker's question the owner refused ends the task as his No, never waiting on him.
// decision: ORCH-783
#[test]
fn a_refused_question_ends_the_task_not_waiting() {
    let w = refused();
    let asked = journal(&w, "plan.question");
    assert_eq!(asked.len(), 1, "{asked:?}");
    assert_eq!(asked[0]["approval_id"], ASKED);
    let (_, status, out) = root(&w);
    assert_eq!(status, "cancelled", "{out}");
    assert_eq!(out["answer"], DECLINED_LINE, "{out}");
    let ended = journal(&w, "task.outcome");
    assert_eq!(ended.last().unwrap()["status"], "cancelled");
}

/// A run nobody attends can't be asked: its question goes into its answer, and it waits on the owner with it (a
/// question he can answer by replying), as ORCH-680 says.
// decision: ORCH-783, ORCH-680
#[test]
fn an_unattended_question_still_waits_on_the_owner() {
    let name = "check_in_after_five";
    let mut w = world_with(name, asks(QUESTION));
    w.daemon
        .unattended
        .lock()
        .unwrap()
        .insert("id-000015".into());
    let _ = run_with(&mut w, name, |steps| script(steps, None));
    let (_, status, out) = root(&w);
    assert_eq!(status, "needs_user", "{out}");
    assert!(out["answer"].as_str().unwrap().ends_with(QUESTION), "{out}");
}

/// The start's one pass: a task an older build left waiting after its question was refused (the 27 Nov row) ends as
/// the owner's No, journaled with its question's approval; a second start finds nothing to do.
// decision: ORCH-783
#[test]
fn at_start_a_task_left_waiting_on_a_refused_question_ends() {
    let name = "check_in_after_five";
    let mut w = world_with(name, asks(QUESTION));
    let _ = run_with(&mut w, name, |steps| {
        script(steps, Some(json!({"approval_id": ASKED, "granted": false})));
        steps.push(old_build_waiting());
        steps.push(json!({"do": "restart", "ids_prefix": "r1-"}));
        steps.push(json!({"do": "restart", "ids_prefix": "r2-"}));
    });
    let (id, status, out) = root(&w);
    assert_eq!(status, "cancelled", "{out}");
    assert_eq!(out["answer"], DECLINED_LINE);
    let ended = journal(&w, "task.wait_ended");
    assert_eq!(ended.len(), 1, "once: {ended:?}");
    assert_eq!(
        ended[0],
        json!({"task_id": id, "status": "cancelled", "why": "question_refused", "approval_id": ASKED})
    );
    assert_eq!(
        journal(&w, "tasks.waits_ended_after_restart"),
        vec![json!({"task_ids": [id]})]
    );
}

/// The 23 Nov rows: a task left waiting that never asked anything ends as not finished, with its own summary.
// decision: ORCH-783
#[test]
fn at_start_a_task_left_waiting_with_no_question_ends() {
    let name = "one_step_task";
    let mut w = world_with(name, |_| {});
    let _ = run_with(&mut w, name, |steps| {
        steps.push(old_build_waiting());
        steps.push(json!({"do": "restart", "ids_prefix": "r1-"}));
    });
    assert!(journal(&w, "plan.question").is_empty());
    let (_, status, out) = root(&w);
    assert_eq!(status, "failed", "{out}");
    let said = out["answer"].as_str().unwrap();
    assert!(said.starts_with(NOT_FINISHED), "{out}");
    assert!(said.contains("INVENTED-WORKER-SUMMARY"), "{out}");
    assert_eq!(journal(&w, "task.wait_ended")[0]["why"], "no_question");
}

/// A task truly waiting (its question asked in its answer, never refused) is left as it is at start.
// decision: ORCH-783, ORCH-507
#[test]
fn at_start_a_task_waiting_on_a_question_it_can_be_answered_stays() {
    let name = "check_in_after_five";
    let mut w = world_with(name, asks(QUESTION));
    w.daemon
        .unattended
        .lock()
        .unwrap()
        .insert("id-000015".into());
    let _ = run_with(&mut w, name, |steps| {
        script(steps, None);
        // its question asked as a card before (a plan.question row, never answered)
        steps.push(json!({"do": "plan_event", "sql": "INSERT INTO journal (seq, id, at, kind, data_json, origin) \
            SELECT MAX(seq) + 1, 'j-asked', '2026-01-01T09:30:00+00:00', 'plan.question', \
            json_object('task_id', (SELECT tree_id FROM tasks ORDER BY rowid LIMIT 1), 'approval_id', 'ap-open'), \
            'ferb' FROM journal"}));
        steps.push(json!({"do": "restart", "ids_prefix": "r1-"}));
    });
    let (_, status, out) = root(&w);
    assert_eq!(status, "needs_user", "{out}");
    assert!(journal(&w, "task.wait_ended").is_empty());
}

/// What an older build stored for these tasks: the root `needs_user`, its answer "I need your answer …".
fn old_build_waiting() -> Value {
    json!({"do": "plan_event", "sql": "UPDATE tasks SET status = 'needs_user', outcome_json = json_object(\
        'status', 'needs_user', 'summary', 'I need your answer to finish this task. INVENTED-WORKER-SUMMARY', \
        'answer', 'I need your answer to finish this task. INVENTED-WORKER-SUMMARY', 'name', 'Table booking', \
        'subtasks', json_object('worker', json_object('status', 'needs_user', \
        'summary', 'INVENTED-WORKER-SUMMARY'))) \
        WHERE id = (SELECT tree_id FROM tasks ORDER BY rowid LIMIT 1)"})
}

// ---- APP-1158: "Picking up “<title>” from <day>." ----

const TREE: &str = "id-000021";
const WAITS_ON: &str = "Which portal has the invented assignments?";

fn call(key: &str, text: &str) -> Value {
    json!({"key": key, "events": [
        {"kind": "usage", "data": {"input_tokens": 10, "output_tokens": 5, "cost_usd": 0.001}},
        {"kind": "final", "data": {"text": text}}]})
}

/// The recorded `stop_by_chat` task, left waiting on the owner (its row as a waiting task's), made `made_at`; then
/// a third message the planner answers as a continue of it. The third stream's frames.
fn continued(made_at: &str) -> (World, Vec<Value>) {
    let name = "stop_by_chat";
    let answer = json!({"kind": "task", "answers_question": false, "task": {
        "goal": "Wait for the invented build to finish", "name": "Build watch",
        "identity": "owner", "worker_type": "default",
        "targets": {"apps": [], "sites": [], "paths": [], "recipients": []},
        "success_conditions": [{"text": "The build's state is reported", "owner_text": "", "layer": "outcome",
                                "check": null}],
        "plan": null, "folders": [], "keep_tabs_open": false, "parts": [], "earlier_results": []},
        "control": {"task_id": TREE, "action": "continue", "new_goal": false, "standing_sends": "unchanged",
                    "supersedes": []},
        "side_entries": null, "text": ""})
    .to_string();
    let worker =
        json!({"status": "done", "reason": "", "question": null, "answer": "The build finished.",
        "artifacts": [], "how": ""})
        .to_string();
    let check = json!({"results": [{"index": 0, "met": true, "applies": true,
        "evidence": "Seen in the worker's report.", "how": null}], "next": "accept", "findings": [],
        "missing": "", "instructions": "", "worker_type": null, "question": "", "reason": ""})
    .to_string();
    let mut w = world_with(name, |calls| {
        calls.push(call("supervisor", &answer));
        calls.push(call("worker", &worker));
        calls.push(call("worker.verify", &check));
    });
    {
        let mut q = w.daemon.supervise.lock().unwrap();
        let last = q.last().cloned().unwrap();
        q.push(last);
    }
    let report = run_with(&mut w, name, |steps| {
        steps.extend([
            json!({"do": "plan_event", "sql": format!("UPDATE tasks SET status = 'needs_user', created_at = \
                '{made_at}', updated_at = '{made_at}', outcome_json = json_object('status', 'needs_user', \
                'summary', 'I need your answer to finish this task. {WAITS_ON}') WHERE id = '{TREE}'")}),
            json!({"do": "connect", "conn": "third"}),
            json!({"do": "stream", "conn": "third", "lines": [{"send": json!({"jsonrpc": "2.0", "id": 3,
                "method": "chat.send", "params": {"session_id": "s1", "text": "yes, carry on with it"}})
                .to_string()}]}),
            json!({"do": "stream_end", "conn": "third", "lines": []}),
        ]);
    });
    let frames: Vec<Value> = report
        .streams
        .iter()
        .find(|(c, _)| c == "third")
        .map(|(_, lines)| lines.clone())
        .unwrap_or_else(|| panic!("no third stream: {}", report.verdict()))
        .iter()
        .map(|l| serde_json::from_str::<Value>(l).unwrap()["params"].clone())
        .collect();
    (w, frames)
}

fn plan_frame(frames: &[Value]) -> Value {
    frames
        .iter()
        .find(|f| f["type"] == "plan")
        .cloned()
        .unwrap_or_else(|| panic!("no plan frame: {frames:?}"))
}

fn plan_text(frames: &[Value]) -> String {
    frames
        .iter()
        .find(|f| f["type"] == "plan")
        .and_then(|f| f["text"].as_str())
        .unwrap_or_else(|| panic!("no plan frame: {frames:?}"))
        .to_string()
}

/// A continue of a task from an earlier day says so, with the day as FERB's dated lines write it.
// decision: APP-1158
#[test]
fn a_continue_of_an_older_task_says_picking_up_with_its_day() {
    let (w, frames) = continued("2025-11-27T10:20:00+00:00");
    let said = "Picking up “Build watch” from 27 Nov.";
    // decision: ORCH-820 — the plan event's own member, no longer among the plan's words
    assert_eq!(plan_frame(&frames)["picking_up"], said, "{frames:?}");
    assert!(!plan_text(&frames).contains("Picking up"), "{frames:?}");
    assert!(
        !plan_frame(&frames)["receipts"]
            .to_string()
            .contains("Picking up"),
        "{frames:?}"
    );
    assert!(
        journal(&w, "chat.reply").iter().any(|r| r["text"] == said),
        "recorded as the turn's reply"
    );
    // ORCH-782: the planner that continued it read since when it waited and what it asked
    let calls = w.daemon.calls.lock().unwrap();
    let read = calls
        .made
        .iter()
        .chain(calls.started.iter())
        .map(|c| c.to_string())
        .rfind(|t| t.contains("waiting_on_the_owner_in_this_chat") && t.contains(TREE))
        .expect("a planner call read the waiting task");
    assert!(
        read.contains(r#"\"waiting_since\": \"Thu 27 Nov 10:20\""#),
        "{read}"
    );
    assert!(
        read.contains(&format!(r#"\"question\": \"{WAITS_ON}\""#)),
        "{read}"
    );
}

/// The same for a task from today: no date.
// decision: APP-1158
#[test]
fn a_continue_of_todays_task_says_picking_up_without_a_date() {
    let (_, frames) = continued("2026-01-01T09:00:00+00:00");
    assert_eq!(
        plan_frame(&frames)["picking_up"],
        "Picking up “Build watch”.",
        "{frames:?}"
    );
}
