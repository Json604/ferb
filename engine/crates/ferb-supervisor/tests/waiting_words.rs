//! ORCH-765 (owner 2026-11-29, option C): from the ack until FERB's first words the chat turn's stream carries the
//! waiting words, one `progress {planning: true}` frame every 2.5 s in order with the turn's one start time; a lookup
//! shows its own line while it runs and the words wait; when it ends they go on with the next word; the first text
//! frame ends them, and nothing of them follows the turn's end. The front door's run and the planner's turn alike.
//! Scripted on the recorded plain_reply scenario through the real supervisor with stand-in models (temp store,
//! injected ids and an injected clock the stand-in model moves on: no provider).

mod common;
mod support_control;

use std::sync::atomic::Ordering;

use ferb_supervisor::words::{LOOKUP_LINES, WAITING_LINES};
use serde_json::{json, Value};
use support_control::{run_with, world_with, Report, World};

/// The plain_reply scenario's one message answered by `events` (the front door's run when `front`, else the
/// planner's call), with the bounded planner on as the daemon runs it.
fn run(front: bool, events: Value) -> (World, Report) {
    let mut w = world_with("plain_reply", |calls| calls.clear());
    w.daemon.bounded.store(true, Ordering::SeqCst);
    w.daemon.front.store(front, Ordering::SeqCst);
    let call = json!({"key": "supervisor", "events": events});
    let report = run_with(&mut w, "plain_reply", |steps| {
        let at = steps.iter().position(|st| st["do"] == "stream").unwrap();
        steps.insert(at, json!({"do": "calls_from_here", "calls": [call]}));
    });
    (w, report)
}

fn frames(report: &Report) -> Vec<Value> {
    report
        .streams
        .iter()
        .flat_map(|(_, lines)| lines.iter())
        .filter_map(|l| serde_json::from_str::<Value>(l).ok())
        .map(|v| v["params"].clone())
        .collect()
}

/// The live lines in order (the turn's `progress {planning: true}` frames' words).
fn lines(frames: &[Value]) -> Vec<String> {
    frames
        .iter()
        .filter(|f| f["type"] == "progress" && f["planning"] == json!(true))
        .map(|f| f["text"].as_str().unwrap_or_default().to_string())
        .collect()
}

fn word(i: usize) -> String {
    WAITING_LINES[i].to_string()
}

fn lookup(name: &str) -> String {
    LOOKUP_LINES
        .iter()
        .find(|(n, _)| *n == name)
        .unwrap()
        .1
        .to_string()
}

fn advance(seconds: f64) -> Value {
    json!({"kind": "advance", "seconds": seconds})
}

fn tool(name: &str, phase: &str) -> Value {
    json!({"kind": "tool_call", "data": {"tool": name.replace('.', "_"), "name": name, "phase": phase,
                                          "arguments": {}, "error": false}})
}

fn ends(text: &str) -> Vec<Value> {
    vec![
        json!({"kind": "usage", "data": {"input_tokens": 10, "output_tokens": 5}}),
        json!({"kind": "final", "data": {"text": text}}),
    ]
}

// decision: ORCH-765, ORCH-766, ORCH-767
#[test]
fn the_words_change_every_two_and_a_half_seconds_a_lookup_shows_its_line_and_the_first_words_end_them(
) {
    let mut events = vec![
        advance(2.5),
        advance(2.5),
        tool("about.read", "started"),
        // the lookup runs 4 s: no word meanwhile
        advance(2.5),
        advance(1.5),
        tool("about.read", "completed"),
        // the 2.5 s start again from the lookup's end
        advance(1.0),
        advance(1.5),
        json!({"kind": "text_delta", "data": {"text": "Yes. FERB can save passwords."}}),
        // after FERB's first words: no more words
        advance(2.5),
        advance(2.5),
    ];
    events.extend(ends("Yes. FERB can save passwords."));
    let (_, report) = run(true, Value::Array(events));
    let frames = frames(&report);
    assert_eq!(
        lines(&frames),
        vec![
            word(0),
            word(1),
            word(2),
            lookup("about.read"),
            word(3),
            word(4)
        ],
        "{frames:#?}"
    );
    // one start time on every frame: the turn's, so the seconds count on
    let starts: Vec<&Value> = frames
        .iter()
        .filter(|f| f["type"] == "progress")
        .map(|f| &f["started_at"])
        .collect();
    assert!(
        starts.iter().all(|s| *s == starts[0]) && starts[0].is_string(),
        "{starts:?}"
    );
    // every word before the first text frame, none after, and none after the turn's end
    let first_text = frames
        .iter()
        .position(|f| f["type"] == "reply_delta")
        .expect("the reply streamed");
    let last_line = frames
        .iter()
        .rposition(|f| f["type"] == "progress")
        .unwrap();
    assert!(last_line < first_text, "{frames:#?}");
    let end = frames
        .iter()
        .rposition(|f| f["type"] == "reply")
        .expect("the turn's end");
    assert!(
        frames[end..].iter().all(|f| f["type"] != "progress"),
        "{frames:#?}"
    );
}

// decision: ORCH-766, ORCH-767 (two lookups at once: the words wait until both ended; the word list starts again after its last)
#[test]
fn the_words_wait_for_every_lookup_and_cycle_past_the_last() {
    let mut events = Vec::new();
    for _ in 0..WAITING_LINES.len() {
        events.push(advance(2.5));
    }
    events.extend([
        tool("memory.read", "started"),
        tool("chat.history", "started"),
        tool("memory.read", "completed"),
        advance(2.5),
        tool("chat.history", "completed"),
        json!({"kind": "text_delta", "data": {"text": "You bake on Sundays."}}),
    ]);
    events.extend(ends("You bake on Sundays."));
    let (_, report) = run(true, Value::Array(events));
    let got = lines(&frames(&report));
    let mut want: Vec<String> = (0..WAITING_LINES.len()).map(word).collect();
    want.push(word(0));
    want.push(lookup("memory.read"));
    want.push(lookup("chat.history"));
    want.push(word(1));
    assert_eq!(got, want);
}

// decision: ORCH-765, ORCH-767 (the planner's turn, the front door off or fallen back: the same words until its first words)
#[test]
fn the_planners_turn_shows_the_same_words_until_its_first_words() {
    let said = json!({"kind": "reply", "answers_question": false, "task": null, "control": null,
                      "side_entries": null, "text": "Here it is."})
    .to_string();
    let events = json!([
        advance(2.5),
        advance(2.5),
        {"kind": "text_delta", "data": {"text": said}},
        advance(2.5),
        {"kind": "usage", "data": {"input_tokens": 10, "output_tokens": 5}},
        {"kind": "final", "data": {"text": said}}
    ]);
    let (_, report) = run(false, events);
    let frames = frames(&report);
    assert_eq!(
        lines(&frames),
        vec![word(0), word(1), word(2)],
        "{frames:#?}"
    );
    let first_text = frames
        .iter()
        .position(|f| f["type"] == "reply_delta")
        .expect("the reply streamed");
    assert!(
        frames[first_text..].iter().all(|f| f["type"] != "progress"),
        "{frames:#?}"
    );
}

// decision: ORCH-767 (a replay of a Python recording keeps its frames: no words)
#[test]
fn a_replay_of_a_python_recording_shows_no_words() {
    let mut w = world_with("plain_reply", |_| {});
    let report = run_with(&mut w, "plain_reply", |_| {});
    assert!(lines(&frames(&report)).is_empty());
}
