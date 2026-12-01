//! kb APP-1159, PHN-856: what a running task's turn shows live after each frame (engine/fixtures/progress-lines, which
//! FERB.app's, Android's and the iPhone's tests read too): the turn's one live line under its plan, for a task no card
//! row or checklist line shows, in code's words from its tool calls; a two-step plan's checklist with its count and
//! each step's line; a card's rows keeping their own lines. Through the phone library's fold and live state, as a
//! phone gets them (the entries, then `{type: live}` frames).

use ferb_mobile::entries::EntrySet;
use ferb_mobile::entry::ChatEntry;
use ferb_mobile::fold::{Item, Transcript};
use ferb_mobile::live::LiveState;
use serde_json::{json, Value};

fn fixture() -> Value {
    let p = std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("../../fixtures/progress-lines/lines.json");
    serde_json::from_str(&std::fs::read_to_string(p).unwrap()).unwrap()
}

fn entry(id: &str, pos: i64, kind: &str, request: &str, task: &str, body: Value) -> ChatEntry {
    ChatEntry::read(&json!({
        "id": id, "conversation_id": "S1", "pos": pos, "seq": pos, "rev": 1, "kind": kind,
        "state": if kind == "message" { "working" } else { "done" }, "open": kind == "message",
        "request_id": request, "task_id": if kind == "message" { Value::Null } else { json!(task) },
        "client_id": "phone-1", "answers": if kind == "answer" { json!("m") } else { Value::Null },
        "placement": if kind == "answer" { json!("inline") } else { Value::Null },
        "created_at": "2026-01-02T09:00:00+00:00", "updated_at": "2026-01-02T09:00:00+00:00",
        "day": "2026-01-02", "body": body, "deleted": false,
    }))
    .unwrap()
}

/// The plan entry as the store keeps it: the plan event's fields, its checklist with its task id.
pub fn plan_body(case: &Value) -> Value {
    let mut body = case["plan"].clone();
    if let Some(c) = body.get_mut("checklist") {
        c["task_id"] = case["task_id"].clone();
    }
    body
}

fn checklist_labels(t: &Transcript) -> Vec<String> {
    t.items
        .iter()
        .find_map(|i| match i {
            Item::Turn(x) => x.checklist.as_ref(),
            _ => None,
        })
        .map(|c| c.steps.iter().map(|s| s.label.clone()).collect())
        .unwrap_or_default()
}

// decision: APP-1159, PHN-856
#[test]
fn every_live_line_the_mac_shows_a_phone_shows_after_each_frame() {
    let cases = fixture()["cases"].as_array().unwrap().clone();
    assert!(cases.len() >= 3);
    for case in &cases {
        let name = case["name"].as_str().unwrap();
        let request = case["request_id"].as_str().unwrap();
        let task = case["task_id"].as_str().unwrap();
        let mut set = EntrySet::new();
        let mut live = LiveState::new();
        for e in [
            entry(
                "m",
                10,
                "message",
                request,
                task,
                json!({"text": "do it", "attachments": [], "hidden": []}),
            ),
            entry("p", 11, "plan", request, task, plan_body(case)),
        ] {
            set.apply(e.clone());
            live.entry(&e);
        }
        for (i, step) in case["steps"].as_array().unwrap().iter().enumerate() {
            if let Some(answer) = step["answer"].as_str() {
                let e = entry(
                    "a",
                    12,
                    "answer",
                    request,
                    task,
                    json!({"text": answer, "status": "done"}),
                );
                set.apply(e.clone());
                live.entry(&e);
            } else {
                // as chat.entries.watch carries it: {type: live, request_id, frame}
                live.frame(Some(request), &step["frame"]);
            }
            let t = set.transcript(0);
            let views = live.view(&t);
            let view = views.first();
            let line = view.and_then(|v| v.line.as_ref()).map(|l| l.text.clone());
            assert_eq!(
                line.as_deref(),
                step["line"].as_str(),
                "{name} step {i}: the turn's live line"
            );
            if let Some(want) = step["checklist"].as_array() {
                let v = view.expect("a running checklist");
                let labels = checklist_labels(&t);
                let got: Vec<Value> = v
                    .checklist
                    .iter()
                    .zip(&labels)
                    .map(|(r, label)| json!([label, r.kind, r.words]))
                    .collect();
                assert_eq!(&got, want, "{name} step {i}: the checklist's lines");
                let done = v.checklist.iter().filter(|r| r.kind == "done").count();
                assert_eq!(
                    done as u64,
                    step["done"].as_u64().unwrap(),
                    "{name} step {i}: its count"
                );
            }
        }
    }
}

/// Without APP-1159 a one-part task's turn had no live line at all (only the work row's `current`): the fixture's
/// first one-part line is drawn as the turn's own line, and `current` still says the same words.
// decision: APP-1159
#[test]
fn a_one_part_tasks_line_is_the_turns_own_line_and_its_work_rows() {
    let case = fixture()["cases"]
        .as_array()
        .unwrap()
        .iter()
        .find(|c| c["name"] == "one_part")
        .unwrap()
        .clone();
    let mut set = EntrySet::new();
    let mut live = LiveState::new();
    let plan = entry("p", 11, "plan", "rq-cpu", "tk-cpu", plan_body(&case));
    set.apply(entry(
        "m",
        10,
        "message",
        "rq-cpu",
        "tk-cpu",
        json!({"text": "run a CPU stress test for a minute", "attachments": [], "hidden": []}),
    ));
    set.apply(plan.clone());
    live.entry(&plan);
    let v = live.view(&set.transcript(0));
    assert!(v[0].line.is_none(), "no line before the task says anything");
    assert_eq!(v[0].current.as_deref(), Some("Starting task…"));
    live.frame(Some("rq-cpu"), &case["steps"][0]["frame"]);
    let v = live.view(&set.transcript(0));
    assert_eq!(v[0].line.as_ref().unwrap().text, "Starting a command");
    assert!(!v[0].line.as_ref().unwrap().planning);
    assert_eq!(v[0].current.as_deref(), Some("Starting a command"));
}
