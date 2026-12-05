//! Carrying a stopped request on by a button (ORCH-815): `chat.send {carry_on}` continues the task in place with no
//! planner call; what `ping` adds while FERB is stopped (ORCH-816). A recorded scenario (a task stopped by the Stop
//! button) with a test's own steps after it; stand-in models, a temporary store.

mod common;
mod support_control;

use ferb_supervisor::flow::carry_on::{CARRY_ON_ID, CARRY_ON_NOTHING, CARRY_ON_TEMPORARY};
use serde_json::{json, Value};

/// The recorded scenario's task (its `task.stop` step names it).
const TASK: &str = "id-000021";

fn send(params: Value) -> String {
    json!({"jsonrpc": "2.0", "id": 9, "method": "chat.send", "params": params}).to_string()
}

// decision: ORCH-815
#[test]
fn a_stopped_request_is_carried_on_by_a_button_without_a_planner_call() {
    let name = "stop_by_task_stop";
    // the run that carries on: a worker that finishes and its check, as `one_step_task` recorded them
    let (_, done) = support_control::scenario("one_step_task");
    let more: Vec<Value> = done["model_calls"].as_array().unwrap()[1..].to_vec();
    let mut w = support_control::world_with(name, |calls| calls.extend(more));
    // the harness reads a turn's environment from a recorded planner call: the carry-on's turn has none of its own,
    // so the first message's stands in (the turn reads it and calls no planner)
    let first = w.daemon.supervise.lock().unwrap()[0].clone();
    w.daemon.supervise.lock().unwrap().push(first);
    let _ = support_control::run_with(&mut w, name, |steps| {
        steps.push(json!({"do": "stream", "conn": "again", "lines": [
            {"send": send(json!({"session_id": "s1", "text": "Carry on", "carry_on": TASK}))}]}));
        steps.push(json!({"do": "stream_end", "conn": "again", "lines": []}));
    });
    let made = w.daemon.calls.lock().unwrap().made.clone();
    let by = |role: &str| {
        made.iter()
            .filter(|c| {
                c["runtime_role"]
                    .as_str()
                    .is_some_and(|r| r.starts_with(role))
            })
            .count()
    };
    // the first message's planner call only: the carry-on's turn called none
    assert_eq!(by("orchestrator"), 1, "{made:?}");
    // the stopped run's worker, then the run that carried on
    assert!(by("worker") >= 2, "{made:?}");
    let db = w.db.lock().unwrap();
    let carried: String = db
        .conn()
        .query_row(
            "SELECT data_json FROM journal WHERE kind = 'chat.carry_on'",
            [],
            |r| r.get(0),
        )
        .unwrap();
    assert!(carried.contains(TASK), "{carried}");
    let (status, rows): (String, i64) = db
        .conn()
        .query_row(
            "SELECT (SELECT status FROM tasks WHERE id = ?1), (SELECT COUNT(*) FROM tasks WHERE parent_id IS NULL)",
            [TASK],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )
        .unwrap();
    // the same task went on (no second request was made) and no longer reads as stopped
    assert_eq!(rows, 1);
    assert_ne!(status, "cancelled");
}

/// A phone's outbox sends its carry-on again when the first acceptance didn't reach it: the retry gets that same
/// acceptance, never "still running", and starts nothing more.
// decision: ENG-14
// decision: ORCH-815
#[test]
fn a_retried_carry_on_gets_its_first_acceptance_and_starts_nothing_more() {
    let name = "stop_by_task_stop";
    let (_, done) = support_control::scenario("one_step_task");
    let more: Vec<Value> = done["model_calls"].as_array().unwrap()[1..].to_vec();
    let mut w = support_control::world_with(name, |calls| calls.extend(more));
    let first = w.daemon.supervise.lock().unwrap()[0].clone();
    w.daemon.supervise.lock().unwrap().push(first);
    let carry = send(
        json!({"session_id": "s1", "text": "Carry on", "carry_on": TASK,
                            "client_id": "phone-1", "submission_id": "sub-7"}),
    );
    let report = support_control::run_with(&mut w, name, |steps| {
        steps.push(json!({"do": "stream", "conn": "again", "lines": [{"send": carry.clone()}]}));
        steps.push(json!({"do": "stream_end", "conn": "again", "lines": []}));
        steps.push(json!({"do": "stream", "conn": "retry", "lines": [{"send": carry.clone()}]}));
        steps.push(json!({"do": "stream_end", "conn": "retry", "lines": []}));
    });
    let lines = |conn: &str| {
        report
            .streams
            .iter()
            .find(|(c, _)| c == conn)
            .map(|(_, l)| l.join("\n"))
            .unwrap_or_else(|| panic!("no stream {conn}"))
    };
    let request = |text: &str| {
        text.lines()
            .filter_map(|l| serde_json::from_str::<Value>(l).ok())
            .find_map(|v| {
                let ack = &v["params"];
                (ack["type"] == "ack").then(|| ack["request_id"].as_str().unwrap().to_string())
            })
    };
    let retry = lines("retry");
    assert!(!retry.contains("still running"), "{retry}");
    assert_eq!(request(&retry), request(&lines("again")), "{retry}");
    assert!(request(&retry).is_some(), "{retry}");
    let db = w.db.lock().unwrap();
    let carried: i64 = db
        .conn()
        .query_row(
            "SELECT COUNT(*) FROM journal WHERE kind = 'chat.carry_on'",
            [],
            |r| r.get(0),
        )
        .unwrap();
    assert_eq!(carried, 1, "carried on once");
}

// decision: ORCH-815
#[test]
fn the_page_offers_it_for_a_stopped_request_and_ferb_refuses_what_it_cannot_carry_on() {
    let name = "stop_by_task_stop";
    let mut w = support_control::world(name);
    let _ = support_control::run(&mut w, name);
    let inner = w.sup.inner();
    assert_eq!(inner.can_carry_on(TASK, None), Ok(()));
    assert_eq!(inner.can_carry_on(TASK, Some("s1")), Ok(()));
    // another chat's request, and one FERB never had
    assert_eq!(inner.can_carry_on(TASK, Some("s9")), Err(CARRY_ON_NOTHING));
    assert_eq!(inner.can_carry_on("id-nope", None), Err(CARRY_ON_NOTHING));
    let refused = |params: Value| {
        w.sup
            .chat_send_params(params.as_object().unwrap())
            .err()
            .map(|r| r.0)
    };
    assert_eq!(
        refused(json!({"session_id": "s1", "text": "Carry on", "carry_on": 7})).as_deref(),
        Some(CARRY_ON_ID)
    );
    assert_eq!(
        refused(json!({"session_id": "s1", "text": "Carry on", "carry_on": "id-nope"})).as_deref(),
        Some(CARRY_ON_NOTHING)
    );
    assert_eq!(
        refused(json!({"text": "Carry on", "carry_on": TASK, "fresh": true})).as_deref(),
        Some(CARRY_ON_TEMPORARY)
    );
}

// decision: ORCH-816, ORCH-829
#[test]
fn ping_s_stop_facts_are_when_the_stop_was_engaged_and_the_requests_it_ended() {
    let w = support_control::world("plain_reply");
    let inner = w.sup.inner();
    assert!(inner.stop_facts().is_empty());
    {
        let db = w.db.lock().unwrap();
        let c = db.conn();
        // each task as FERB records its end: the stop's words are the outcome's summary (ORCH-829)
        let task = |id: &str, parent: Option<&str>, status: &str, at: &str, summary: &str| {
            c.execute(
                "INSERT INTO tasks (id, tree_id, parent_id, request_id, goal, identity, role, scopes_json, status, \
                 outcome_json, created_at, updated_at) VALUES (?1, ?1, ?2, ?1, 'A goal', 'owner', 'worker', '[]', ?3, \
                 ?4, ?5, ?5)",
                rusqlite::params![id, parent, status, json!({"summary": summary, "stop_reason": ""}).to_string(), at],
            )
            .unwrap();
        };
        let note = |id: &str, kind: &str, at: &str| {
            c.execute(
                "INSERT INTO journal (id, at, kind, data_json) VALUES (?1, ?2, ?3, '{}')",
                rusqlite::params![id, at, kind],
            )
            .unwrap();
        };
        // an earlier stop and its lift, with the request that stop ended
        task(
            "t-old",
            None,
            "failed",
            "2026-12-03T08:00:01+00:00",
            "FERB was stopped",
        );
        note("j1", "stop.engaged", "2026-12-03T08:00:00+00:00");
        note("j2", "stop.lifted", "2026-12-03T09:00:00+00:00");
        // this stop: two requests it ended (one a moment before its journal row), one he stopped himself, a step
        task(
            "t-a",
            None,
            "failed",
            "2026-12-04T11:19:59+00:00",
            "FERB was stopped",
        );
        note("j3", "stop.engaged", "2026-12-04T11:20:00+00:00");
        task(
            "t-b",
            None,
            "failed",
            "2026-12-04T11:20:02+00:00",
            // a request in parts: its headline
            "I couldn't finish that: FERB was stopped",
        );
        task(
            "t-c",
            None,
            "cancelled",
            "2026-12-04T11:10:00+00:00",
            "stopped by you",
        );
        task(
            "t-b.step.s1",
            Some("t-b"),
            "cancelled",
            "2026-12-04T11:20:02+00:00",
            "FERB was stopped",
        );
        task("t-d", None, "done", "2026-12-04T11:00:00+00:00", "");
        // one that failed on its own after the stop was engaged is not the stop's
        task(
            "t-e",
            None,
            "failed",
            "2026-12-04T11:20:03+00:00",
            "The page didn't load.",
        );
    }
    assert_eq!(
        Value::Object(inner.stop_facts()),
        json!({"stopped_at": "2026-12-04T11:20:00+00:00", "stopped_tasks": 2})
    );
}

/// A worker's done report that names a booking: the task's result carries it as a card marked the worker's, and the
/// step's stored output keeps what the report named.
// decision: ORCH-822
#[test]
fn a_done_report_s_thing_is_a_card_of_the_result() {
    let name = "one_step_task";
    let mut w = support_control::world_with(name, |calls| {
        for call in calls.iter_mut().filter(|c| c["key"] == "worker") {
            for event in call["events"].as_array_mut().unwrap() {
                if event["kind"] != "final" {
                    continue;
                }
                let mut report: Value =
                    serde_json::from_str(event["data"]["text"].as_str().unwrap()).unwrap();
                report["things"] = json!([{"kind": "booking", "title": "Lantern Kitchen",
                    "when": "2026-12-10T20:00", "detail": "table for four", "foot": "", "end": "", "who": "",
                    "amount": "", "url": "https://never-reached.example/b", "path": "", "items": [], "pick": ""}]);
                event["data"]["text"] = json!(report.to_string());
            }
        }
    });
    let report = support_control::run(&mut w, name);
    let frames: Vec<Value> = report
        .sent
        .iter()
        .flat_map(|(_, frames)| frames.iter().cloned())
        .collect();
    let cards: Vec<Value> = frames
        .iter()
        .filter_map(|f| f["cards"].as_array().cloned())
        .flatten()
        .filter(|c| c["type"] == "booking")
        .collect();
    assert!(!cards.is_empty(), "no booking card in {frames:?}");
    assert_eq!(cards[0]["place"], "Lantern Kitchen");
    assert_eq!(cards[0]["by"], "worker");
    assert_eq!(cards[0]["detail"], "table for four");
    assert!(cards[0]["when"]
        .as_str()
        .is_some_and(|t| t.starts_with("2026-12-10T20:00:00")));
    assert!(
        cards[0].get("url").is_none(),
        "a site the task never reached"
    );
    let db = w.db.lock().unwrap();
    let stored: String = db
        .conn()
        .query_row(
            "SELECT group_concat(output, ' ') FROM plan_steps WHERE task_id = ?1",
            [TASK],
            |r| r.get(0),
        )
        .unwrap();
    assert!(stored.contains("Lantern Kitchen"), "{stored}");
}

/// A change made while a request runs: the event names the message that made it and the words it was taken from.
// decision: ORCH-823
#[test]
fn a_steer_s_event_says_which_message_steered_the_task() {
    let name = "steer_running_task";
    let mut w = support_control::world(name);
    let _ = support_control::run(&mut w, name);
    let published = w.daemon.published.lock().unwrap().clone();
    let steered: Vec<&Value> = published
        .iter()
        .filter(|(topic, _)| topic == "task.steered")
        .map(|(_, data)| data)
        .collect();
    assert_eq!(steered.len(), 1, "{published:?}");
    assert_eq!(steered[0]["task_id"], TASK);
    // the steering turn's request, as the journal's own task.steered row names it
    assert_eq!(steered[0]["request_id"], "id-000031");
    assert_eq!(steered[0]["said"], "mention it starts at 3pm");
    assert_eq!(steered[0]["revision"], 1);
}
