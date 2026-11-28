//! ORCH-642: what a plan's wait step can wait for is FERB's own table, and the planner's instructions name exactly it.

use std::collections::BTreeSet;
use std::path::{Path, PathBuf};

use ferb_orchestrator::models::{EventMatch, Plan, Repeat, Step};
use ferb_orchestrator::waits;
use serde_json::{json, Value};

fn repo() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("../../..")
}

fn rust_sources(dir: &Path, out: &mut Vec<PathBuf>) {
    for entry in std::fs::read_dir(dir).unwrap() {
        let path = entry.unwrap().path();
        let name = path.file_name().unwrap().to_string_lossy().to_string();
        if path.is_dir() {
            if name != "target" && name != "tests" {
                rust_sources(&path, out);
            }
        } else if name.ends_with(".rs") {
            out.push(path);
        }
    }
}

// Every topic the Rust engine publishes by name is on the bus (so the table above covers what can reach a plan): a
// `publish("…"` or `(…publish)("…"` with a literal topic, anywhere in the crates' sources.
// decision: ORCH-642
#[test]
fn every_topic_the_engine_publishes_is_on_the_bus() {
    let bus: BTreeSet<&str> = ferb_core::bus::CRITICAL
        .iter()
        .chain(ferb_core::bus::TELEMETRY)
        .copied()
        .collect();
    let mut files = Vec::new();
    rust_sources(&repo().join("engine/crates"), &mut files);
    let literal = regex::Regex::new(r#"publish\w*\)?\(\s*"([a-z_]+(?:\.[a-z_]+)+)""#).unwrap();
    let mut seen = BTreeSet::new();
    for file in files {
        let text = std::fs::read_to_string(&file).unwrap();
        for c in literal.captures_iter(&text) {
            let topic = c[1].to_string();
            assert!(
                bus.contains(topic.as_str()),
                "{} publishes {topic}, which isn't on the bus",
                file.display()
            );
            seen.insert(topic);
        }
    }
    assert!(
        seen.contains(waits::TASK_FINISHED),
        "the scan found task.finished: {seen:?}"
    );
    assert!(seen.len() >= 30, "the scan found the publishers: {seen:?}");
}

fn wait(id: &str, event: &str, matched: &[(&str, &str)]) -> Step {
    let mut s = Step::new(id, "wait");
    s.event = Some(event.into());
    s.event_match = matched
        .iter()
        .map(|(f, v)| EventMatch {
            field: (*f).into(),
            value: (*v).into(),
        })
        .collect();
    s
}

fn plan(steps: Vec<Step>) -> Plan {
    Plan::of(steps)
}

// The live case (task 15737cce, 2026-11-14): the planner invented `task_completed`; refused with the names.
// decision: ORCH-642
#[test]
fn a_wait_on_an_event_ferb_never_publishes_is_refused_with_the_names() {
    let p = plan(vec![wait(
        "wait_research",
        "task_completed",
        &[("task_id", "153f1603811f42dcb57fe90de1d620d9")],
    )]);
    let problems = waits::problems(&p);
    assert_eq!(problems.len(), 1, "{problems:?}");
    assert!(problems[0]
        .starts_with("wait_research: FERB never publishes an event named 'task_completed'"));
    assert!(problems[0].contains("task.finished (task_id, status:"));
    assert!(problems[0].contains("timer.fired"));
    // the right shape passes
    let ok = plan(vec![wait(
        "wait_research",
        "task.finished",
        &[("task_id", "153f1603811f42dcb57fe90de1d620d9")],
    )]);
    assert!(waits::problems(&ok).is_empty());
    assert_eq!(
        waits::awaited_task(&ok.steps[0]),
        Some("153f1603811f42dcb57fe90de1d620d9")
    );
    // a field the event doesn't carry could never match
    let bad_field = plan(vec![wait("w", "task.finished", &[("task", "x")])]);
    assert_eq!(
        waits::problems(&bad_field),
        vec!["w: task.finished carries only the fields task_id, status; event_match names task, so this wait \
              would never end."
            .to_string()]
    );
    // a time wait and a step with no event are not this check's
    let mut timed = Step::new("t", "wait");
    timed.until = Some("2026-11-15T09:00:00+05:30".into());
    assert!(waits::problems(&plan(vec![timed, Step::new("d", "do")])).is_empty());
}

/// Every `event` beside an `event_match` in `schema` (a step's and a repeat's), at any depth.
fn event_fields(schema: &Value, out: &mut Vec<Value>) {
    match schema {
        Value::Object(o) => {
            if let Some(p) = o.get("properties").and_then(Value::as_object) {
                if p.contains_key("event_match") {
                    out.push(p["event"].clone());
                }
            }
            o.values().for_each(|v| event_fields(v, out));
        }
        Value::Array(a) => a.iter().for_each(|v| event_fields(v, out)),
        _ => {}
    }
}

/// The names an event field's form accepts besides null.
fn enumerated(field: &Value) -> Vec<String> {
    let branches = field["anyOf"].as_array().expect("null or a name");
    assert!(
        branches.iter().any(|b| b == &json!({"type": "null"})),
        "{field}"
    );
    let named: Vec<&Value> = branches.iter().filter(|b| b["type"] == "string").collect();
    assert_eq!(named.len(), 1, "{field}");
    named[0]["enum"]
        .as_array()
        .expect("an enum")
        .iter()
        .map(|v| v.as_str().unwrap().to_string())
        .collect()
}

// The planner's answer form lists, for a wait step's and a loop's event, exactly the events the admission check
// accepts (one list, `WAIT_EVENTS`), and every provider's form of it keeps that list.
// decision: ORCH-761, ORCH-642
#[test]
fn the_plan_form_lists_exactly_the_events_a_wait_can_name() {
    let accepted: Vec<String> = waits::WAIT_EVENTS
        .iter()
        .map(|e| e.topic.to_string())
        .collect();
    assert!(accepted.contains(&waits::TASK_FINISHED.to_string()));
    let form = ferb_context::schemas::supervisor_schema();
    let mut fields = Vec::new();
    event_fields(&form, &mut fields);
    assert_eq!(
        fields.len(),
        2,
        "a step's event and its repeat's: {fields:?}"
    );
    for field in &fields {
        assert_eq!(enumerated(field), accepted);
    }
    // each name the form offers passes the check
    for topic in &accepted {
        assert!(waits::problems(&plan(vec![wait("w", topic, &[])])).is_empty());
    }
    // Anthropic's form (the API and Claude Code) and Gemini's keep the list
    let list = serde_json::to_string(&accepted).unwrap();
    for wire in [
        ferb_context::shape::for_anthropic(&form).unwrap().wire,
        ferb_context::shape::for_gemini(&form).unwrap().wire,
    ] {
        let text = wire.to_string();
        assert_eq!(text.matches(&list).count(), 2, "{text}");
    }
    // Python's recorded form took any string there
    let mut recorded = Vec::new();
    event_fields(&ferb_context::schemas::as_recorded(&form), &mut recorded);
    assert_eq!(recorded.len(), 2);
    assert!(recorded
        .iter()
        .all(|f| f == &json!({"type": ["string", "null"]})));
}

/// A step in the plan form's shape, as a model writes it.
fn step_answer(event: Value, repeat_event: Option<Value>) -> String {
    let kind = if repeat_event.is_some() { "do" } else { "wait" };
    let repeat = repeat_event.map(|e| json!({"end_when": "", "event": e, "event_match": []}));
    json!({
        "id": "wait_go", "kind": kind, "label": "", "goal": "go on", "depends_on": [], "inputs": [],
        "worker_type": "default", "conditions": [], "until": null, "event": event, "event_match": [],
        "question": "", "options": [], "conversation": null, "repeat": repeat, "earlier_results": [],
    })
    .to_string()
}

// The live case (2026-11-28): the planner waited for the owner's go on `owner_message`, an event FERB never sends.
// The form refuses it wherever an answer is checked against it (check_final runs on every answer), and code's own
// admission check still refuses a plan that names it, whatever path the plan came by.
// decision: ORCH-761, ORCH-642
#[test]
fn a_wait_on_owner_message_is_refused_by_the_form_and_by_code() {
    let step = ferb_context::schemas::step_schema();
    let check = |text: String| ferb_context::structured::check_final(&text, Some(&step));
    for topic in waits::WAIT_EVENTS.iter().map(|e| e.topic) {
        assert!(check(step_answer(json!(topic), None)).is_ok());
        assert!(check(step_answer(Value::Null, Some(json!(topic)))).is_ok());
    }
    assert!(check(step_answer(Value::Null, None)).is_ok());
    assert!(check(step_answer(json!("owner_message"), None)).is_err());
    assert!(check(step_answer(Value::Null, Some(json!("owner_message")))).is_err());
    // the code check is the floor
    let problems = waits::problems(&plan(vec![wait("wait_go", "owner_message", &[])]));
    assert_eq!(problems.len(), 1, "{problems:?}");
    assert!(problems[0].starts_with("wait_go: FERB never publishes an event named 'owner_message'"));
    let mut looping = Step::new("keep", "do");
    looping.repeat = Some(Repeat {
        end_when: String::new(),
        event: Some("owner_message".into()),
        event_match: Vec::new(),
    });
    assert_eq!(waits::problems(&plan(vec![looping])).len(), 1);
}
