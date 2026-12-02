//! ORCH-804 (live probe 2026-12-02, journal 352): the front door's schedule calls as the composed `ferbd daemon` checks
//! and applies them (tests/life, TEST-512's stand-ins; the scripted front door makes each call through the socket as
//! the tool bridge does, and the real schedules port checks it). A schedule's times are read as people say them and,
//! with no when, its first run is the soonest of them (S05, S17, W10 were sent back to ask the owner a time he had
//! given); a watch given no pace goes back for one, never to ask him a start time (S04). Temp folders only; no model.

#[path = "../../ferb-supervisor/tests/support_entries/mod.rs"]
mod entry_rules;
mod life;
mod support;

use life::*;
use serde_json::{json, Value};

/// The front door's run: each call to chat.schedule, then nothing said (code writes the line).
fn front(calls: &[Value]) -> Value {
    let mut events: Vec<Value> = calls
        .iter()
        .map(|args| json!({"kind": "front_call", "name": "chat.schedule", "arguments": args}))
        .collect();
    events.push(json!({"kind": "usage", "data": {"input_tokens": 10, "output_tokens": 5}}));
    events.push(json!({"kind": "final", "data": {"text": ""}}));
    json!({"events": events})
}

/// What the front door's calls were told when code refused them (task.repair's problems).
fn refused(life: &Life) -> Vec<String> {
    life.journal("task.repair")
        .iter()
        .flat_map(|r| r["problems"].as_array().cloned().unwrap_or_default())
        .filter_map(|p| p.as_str().map(str::to_string))
        .collect()
}

// decision: ORCH-804
#[test]
fn a_schedules_times_as_he_said_them_are_its_runs_with_no_question() {
    let said = "every weekday at 6pm tell me what meetings i have tomorrow";
    let tmp = support::root();
    let model = Model::default()
        .planner(front(&[json!({"schedules": [{
            "quote": said, "request": "Tell me what meetings I have tomorrow.", "name": "Tomorrow's meetings",
            "repeat": "weekdays", "times": ["6pm"], "identity": "owner"}]})]))
        .script("front_door", json!(true));
    let life = Life::start(tmp.path(), "01", model);
    let mut turn = life.send(said);
    turn.end();
    life.settle();
    assert!(refused(&life).is_empty(), "{:?}", refused(&life));
    let line = turn
        .frames("reply")
        .last()
        .map(|r| r["text"].to_string())
        .unwrap_or_default();
    assert!(line.contains("weekdays at 18:00"), "{line}");
}

// decision: ORCH-804
#[test]
fn a_watch_given_no_pace_goes_back_for_one_never_to_ask_a_start_time() {
    let said = "tell me when Rohan replies on whatsapp";
    let watch = |extra: Value| {
        let mut s = json!({"quote": said, "request": "Tell me when Rohan replies on WhatsApp.",
                           "name": "Rohan's reply", "watch": "until_met", "identity": "owner"});
        for (k, v) in extra.as_object().unwrap() {
            s[k] = v.clone();
        }
        json!({"schedules": [s]})
    };
    let tmp = support::root();
    let model = Model::default()
        .planner(front(&[
            watch(json!({"repeat": "none"})),
            watch(json!({"repeat": "every", "every_minutes": 15})),
        ]))
        .script("front_door", json!(true));
    let life = Life::start(tmp.path(), "01", model);
    let mut turn = life.send(said);
    turn.end();
    life.settle();
    let told = refused(&life);
    assert_eq!(told.len(), 1, "{told:?}");
    assert!(
        told[0].contains("A watch looks again and again"),
        "{told:?}"
    );
    assert!(!told[0].contains("ask the owner"), "{told:?}");
    let line = turn
        .frames("reply")
        .last()
        .map(|r| r["text"].to_string())
        .unwrap_or_default();
    assert!(line.contains("Scheduled"), "{line}");
}
