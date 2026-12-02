//! ORCH-735, ORCH-736, ORCH-737 (kb/plans/front-door.md, step 5): with the front door on, a chat turn is one
//! plain-mode run that streams its reply and acts only through typed calls, each checked by today's checks as it is
//! made (`Inner::front_call`, as the gateway hands it over). Scripted on recorded scenarios through the real
//! supervisor with stand-in models (temp store, injected ids and clock, no provider): the recorded planner answer is
//! converted mechanically into the front door's calls (each part of the answer to its tool) and the effects are
//! compared with the old path's run of the same scenario.

mod common;
mod support_control;

use std::sync::atomic::Ordering;

use ferb_orchestrator::lookups::FRONT_TOOLS;
use serde_json::{json, Map, Value};
use support_control::{run_with, world_with, Report, World};

const CONCIERGE: &str = "You are FERB's front door.";

/// The recorded planner answer as the front door's calls (in an order a model could make them: control and side
/// entries first, then the hand-off or the question, which ends the run) and its plain text ("" for a hand-off or a
/// question, whose text is the call's). A task is handed off complex: the planner writes it (its recorded call).
fn convert(answer: &Value) -> (Vec<(String, Value)>, String) {
    convert_with(answer, None)
}

/// The owner's message a recorded planner call answered (its "owner's complete new message" block): his exact words,
/// which a simple hand-off quotes.
fn message_of(call: &Value) -> String {
    call["parts"]
        .as_array()
        .unwrap()
        .iter()
        .filter_map(Value::as_str)
        .find_map(|p| p.strip_prefix("Layer 5 — owner's complete new message:\n"))
        .expect("the owner's message")
        .trim()
        .to_string()
}

/// ORCH-749: a recorded task as a simple hand-off: its goal, the owner's words (`quote`), its name, its first
/// condition's text as what the result must show, and the folders, earlier results and profiles it named.
fn simple_args(answer: &Value, quote: &str, aq: bool) -> Value {
    let task = &answer["task"];
    let list = |k: &str| {
        task.get(k)
            .filter(|v| v.is_array())
            .cloned()
            .unwrap_or(json!([]))
    };
    json!({"ack": answer["text"], "goal": task["goal"], "complexity": "simple", "answers_question": aq,
           "quote": quote, "name": task["name"], "done_when": task["success_conditions"][0]["text"],
           "identity": task["identity"], "profiles": list("profiles"), "folders": list("folders"),
           "sites": task["targets"]["sites"].as_array().cloned().unwrap_or_default(),
           "apps": task["targets"]["apps"].as_array().cloned().unwrap_or_default(),
           "paths": task["targets"]["paths"].as_array().cloned().unwrap_or_default(),
           "recipients": task["targets"]["recipients"].as_array().cloned().unwrap_or_default(),
           "earlier_results": list("earlier_results")})
}

/// As [`convert`]; with `quote` (the owner's words) a task one worker does in one go (no plan, at most one part) is
/// handed off simple, its task written by code (ORCH-749), and any other complex.
fn convert_with(answer: &Value, quote: Option<&str>) -> (Vec<(String, Value)>, String) {
    let side = &answer["side_entries"];
    let given = |v: &Value| match v {
        Value::Null | Value::Bool(false) => false,
        Value::Array(a) => !a.is_empty(),
        _ => true,
    };
    let aq = answer["answers_question"].as_bool().unwrap_or(false);
    let mut calls = Vec::new();
    let mut part = |tool: &str, fields: &[(&str, &Value)]| {
        let mut args = Map::new();
        for (k, v) in fields {
            if given(v) {
                args.insert(k.to_string(), (*v).clone());
            }
        }
        if !args.is_empty() {
            args.insert("answers_question".into(), json!(aq));
            calls.push((tool.to_string(), Value::Object(args)));
        }
    };
    part(
        "chat.control_task",
        &[
            ("control", &answer["control"]),
            ("answer_question", &side["answer_question"]),
            ("conversation_changes", &side["conversation_changes"]),
        ],
    );
    part(
        "chat.set_reminder",
        &[
            ("timers", &side["timers"]),
            ("reminder_cancels", &side["reminder_cancels"]),
        ],
    );
    part(
        "chat.schedule",
        &[
            ("schedules", &side["schedules"]),
            ("schedule_changes", &side["schedule_changes"]),
            ("show_schedules", &side["show_schedules"]),
        ],
    );
    part(
        "chat.remember",
        &[("remember", &side["remember"]), ("forget", &side["forget"])],
    );
    let text = answer["text"].as_str().unwrap_or_default().to_string();
    match answer["kind"].as_str() {
        Some("task") => {
            let task = &answer["task"];
            let one_go =
                task["plan"].is_null() && task["parts"].as_array().map_or(0, Vec::len) <= 1;
            let args = match quote {
                Some(q) if one_go => simple_args(answer, q, aq),
                // ORCH-743: the hand-off carries its ack and goal; the planner writes the task (its recorded call)
                _ => json!({"ack": text, "goal": task["goal"], "complexity": "complex",
                            "answers_question": aq}),
            };
            calls.push(("chat.dispatch_task".into(), args));
            (calls, String::new())
        }
        Some("clarify") => {
            calls.push(("chat.ask".into(), json!({"question": text})));
            (calls, String::new())
        }
        _ => (calls, text),
    }
}

/// A front door run's script: each call, then the text streamed and the run's end.
fn script(calls: &[(String, Value)], text: &str) -> Value {
    let mut events: Vec<Value> = calls
        .iter()
        .map(|(name, args)| json!({"kind": "front_call", "name": name, "arguments": args}))
        .collect();
    if !text.is_empty() {
        events.push(json!({"kind": "text_delta", "data": {"text": text}}));
    }
    events.push(json!({"kind": "usage", "data": {"input_tokens": 10, "output_tokens": 5}}));
    events.push(json!({"kind": "final", "data": {"text": text}}));
    Value::Array(events)
}

fn recorded_answer(call: &Value) -> Value {
    let text = call["events"]
        .as_array()
        .unwrap()
        .iter()
        .find(|e| e["kind"] == "final")
        .map(|e| e["data"]["text"].as_str().unwrap().to_string())
        .unwrap();
    serde_json::from_str(&text).unwrap()
}

/// The recorded scenario through the old planner (`front` false) or through the front door, each planner call's
/// recorded answer converted to its calls (or replaced by `scripts`, one per planner call, when given).
fn run(name: &str, front: bool, scripts: Option<Vec<Value>>) -> (World, Report) {
    run_said(name, front, scripts, None)
}

/// As [`run`], the scenario's first message sent as `said` when given (its other messages as recorded).
fn run_said(
    name: &str,
    front: bool,
    scripts: Option<Vec<Value>>,
    said: Option<&str>,
) -> (World, Report) {
    let handing: std::sync::Arc<std::sync::Mutex<Vec<bool>>> = Default::default();
    let flags = handing.clone();
    let mut w = world_with(name, move |calls| {
        if !front {
            return;
        }
        let mut given = scripts.clone().map(|s| s.into_iter());
        let mut out = Vec::new();
        for c in calls.drain(..) {
            if c["key"] != "supervisor" {
                out.push(c);
                continue;
            }
            let answer = recorded_answer(&c);
            let mut front = c.clone();
            front["events"] = match given.as_mut() {
                Some(g) => g.next().expect("a script for each planner call"),
                None => {
                    let (calls, text) = convert(&answer);
                    script(&calls, &text)
                }
            };
            // ORCH-743: a complex hand-off's task the planner writes (its recorded call follows); a simple one's
            // code writes (ORCH-749: no planner call)
            let hands_off = front["events"].as_array().unwrap().iter().any(|e| {
                e["name"] == "chat.dispatch_task" && e["arguments"]["complexity"] == "complex"
            });
            out.push(front);
            flags.lock().unwrap().push(hands_off);
            // ORCH-743: an accepted hand-off's task is written by the planner: the recorded call answers it
            if hands_off {
                out.push(c);
            }
        }
        *calls = out;
    });
    w.daemon.bounded.store(true, Ordering::SeqCst);
    w.daemon.front.store(front, Ordering::SeqCst);
    if front {
        // ORCH-743: a hand-off's turn makes two planner calls (the front door's, then the planner writing its task):
        // each reads the turn's recorded live facts
        let handing = handing.lock().unwrap().clone();
        let mut q = w.daemon.supervise.lock().unwrap();
        // the recorded queue has one entry per recorded planner call; a hand-off's gets a copy for its second call
        let mut at = 0;
        for hands_off in handing {
            if at >= q.len() {
                break;
            }
            if hands_off {
                let rec = q[at].clone();
                q.insert(at + 1, rec);
                at += 1;
            }
            at += 1;
        }
    }
    let report = run_with(&mut w, name, |steps| {
        if let Some(said) = said {
            let st = steps.iter_mut().find(|st| st["do"] == "stream").unwrap();
            let mut sent: Value =
                serde_json::from_str(st["lines"][0]["send"].as_str().unwrap()).unwrap();
            sent["params"]["text"] = json!(said);
            st["lines"][0]["send"] = json!(sent.to_string());
        }
    });
    (w, report)
}

fn rows(w: &World, sql: &str) -> Vec<Vec<Value>> {
    let db = w.db.lock().unwrap();
    let mut st = db.conn().prepare(sql).unwrap();
    let n = st.column_count();
    st.query_map([], |r| {
        Ok((0..n)
            .map(|i| match r.get::<_, rusqlite::types::Value>(i).unwrap() {
                rusqlite::types::Value::Null => Value::Null,
                rusqlite::types::Value::Integer(v) => json!(v),
                rusqlite::types::Value::Real(v) => json!(v),
                rusqlite::types::Value::Text(t) => json!(t),
                rusqlite::types::Value::Blob(_) => json!("(blob)"),
            })
            .collect())
    })
    .unwrap()
    .map(Result::unwrap)
    .collect()
}

fn journal(w: &World, kind: &str) -> Vec<Value> {
    rows(
        w,
        &format!("SELECT data_json FROM journal WHERE kind = '{kind}' ORDER BY seq"),
    )
    .into_iter()
    .map(|r| serde_json::from_str(r[0].as_str().unwrap()).unwrap())
    .collect()
}

/// What a turn did that lasts: the task rows (ids aside), the timers, FERB's replies and questions, the questions joined.
fn effects(w: &World) -> Value {
    let said = |kind: &str| -> Vec<Value> {
        journal(w, kind)
            .iter()
            .map(|d| json!([d["request_id"], d["text"]]))
            .collect()
    };
    json!({
        // ids aside (a run that ended on its call reported no usage span, so the ids that follow are one lower)
        "tasks": rows(w, "SELECT replace(id, tree_id, 'TREE'), request_id, goal, identity, role, scopes_json, \
                          status FROM tasks ORDER BY rowid"),
        "timers": rows(w, "SELECT kind, fire_at, message, request_id, state FROM timers ORDER BY seq"),
        "replies": said("chat.reply"),
        "questions": said("chat.clarify"),
        "answered": journal(w, "question.answered"),
        "pending": rows(w, "SELECT id, COALESCE(asked, '') FROM conversations ORDER BY id"),
    })
}

/// Every frame FERB sent on the chat streams, as the client reads them.
fn frames(report: &Report) -> Vec<Value> {
    report
        .streams
        .iter()
        .flat_map(|(_, lines)| lines.iter())
        .filter_map(|l| serde_json::from_str::<Value>(l).ok())
        .map(|v| v["params"].clone())
        .collect()
}

fn of_type<'a>(frames: &'a [Value], kind: &str) -> Vec<&'a Value> {
    frames.iter().filter(|f| f["type"] == kind).collect()
}

fn results(w: &World) -> Vec<(String, Result<String, String>)> {
    w.daemon.front_results.lock().unwrap().clone()
}

// decision: ORCH-735
#[test]
fn a_plain_reply_streams_through_the_front_door_and_is_the_turns_answer() {
    let (old, _) = run("plain_reply", false, None);
    let (w, report) = run("plain_reply", true, None);
    let made = w.daemon.calls.lock().unwrap().made.clone();
    // one plain-mode run: no answer form, the lookups and the front tools offered
    assert_eq!(made.len(), 1, "{made:?}");
    assert_eq!(made[0]["schema"], "(unknown schema)", "no answer form");
    let offered: Vec<String> = serde_json::from_value(made[0]["tools"].clone()).unwrap();
    for t in FRONT_TOOLS {
        assert!(offered.iter().any(|o| o == t), "{t} offered: {offered:?}");
    }
    let started = w.daemon.calls.lock().unwrap().started.clone();
    let system = started[0]["system"].as_str().unwrap();
    assert!(
        system.contains(CONCIERGE),
        "concierge.md in place of supervisor.md"
    );
    assert!(
        !system.contains("Owner-written skills"),
        "no catalog, as the planner"
    );
    // its grant may act through the front tools, beside the lookups' scopes
    let grants = w.daemon.grants.lock().unwrap();
    let grant = grants
        .values()
        .find(|g| g.task_id.ends_with(".lookups"))
        .expect("the front door's grant");
    assert!(!grant.observe_only);
    assert!(grant.scopes.contains("chat:act") && grant.scopes.contains("task:read"));
    drop(grants);
    // the reply streamed, then the turn's reply as the old path's
    let frames = frames(&report);
    assert!(!of_type(&frames, "reply_delta").is_empty(), "{frames:#?}");
    assert_eq!(
        effects(&w)["replies"],
        effects(&old)["replies"],
        "the same reply as the planner's"
    );
    assert_eq!(
        of_type(&frames, "reply").last().unwrap()["text"],
        "Hello! What can I do for you today?"
    );
}

// decision: ORCH-735 (the switch is off by default: the planner's answer form and its tools, unchanged)
#[test]
fn with_the_switch_off_the_planner_answers_through_its_form() {
    let (w, _) = run("plain_reply", false, None);
    let made = w.daemon.calls.lock().unwrap().made.clone();
    assert_ne!(made[0]["schema"], "(unknown schema)");
    assert!(!made[0]["tools"].to_string().contains("chat.dispatch_task"));
    let started = w.daemon.calls.lock().unwrap().started.clone();
    assert!(!started[0]["system"].as_str().unwrap().contains(CONCIERGE));
    let grants = w.daemon.grants.lock().unwrap();
    assert!(grants
        .values()
        .filter(|g| g.task_id.ends_with(".lookups"))
        .all(|g| g.observe_only && !g.scopes.contains("chat:act")));
}

// decision: ORCH-735 (a lookup's start is the turn's live line, as the plan walk's)
#[test]
fn a_lookup_shows_the_turns_live_line_while_it_runs() {
    let events = json!([
        {"kind": "tool_call", "data": {"tool": "memory_read", "name": "memory.read", "phase": "started",
                                         "arguments": {"query": "bread"}}},
        {"kind": "tool_call", "data": {"tool": "memory_read", "name": "memory.read", "phase": "completed",
                                         "arguments": {"query": "bread"}, "error": false}},
        {"kind": "text_delta", "data": {"text": "You bake on Sundays."}},
        {"kind": "usage", "data": {"input_tokens": 10, "output_tokens": 5}},
        {"kind": "final", "data": {"text": "You bake on Sundays."}}
    ]);
    let (_, report) = run("plain_reply", true, Some(vec![events]));
    let frames = frames(&report);
    // ORCH-765: the lookup's own line among the turn's waiting words
    let progress: Vec<&Value> = of_type(&frames, "progress")
        .into_iter()
        .filter(|f| {
            !ferb_supervisor::words::WAITING_LINES
                .iter()
                .any(|w| f["text"] == json!(w))
        })
        .collect();
    assert_eq!(progress.len(), 1, "{frames:#?}");
    assert_eq!(progress[0]["planning"], true);
    assert!(!progress[0]["text"].as_str().unwrap().is_empty());
    // the line came before the reply's words
    let line = frames.iter().position(|f| f == progress[0]).unwrap();
    let words = frames
        .iter()
        .position(|f| f["type"] == "reply_delta")
        .unwrap();
    assert!(line < words);
}

// decision: ORCH-735, ORCH-736, ORCH-743
#[test]
fn a_hand_off_starts_the_task_as_the_planners_answer_did() {
    let (old, _) = run("one_step_task", false, None);
    let (w, report) = run("one_step_task", true, None);
    assert_eq!(
        results(&w),
        vec![(
            "chat.dispatch_task".to_string(),
            Ok(ferb_supervisor::flow::turn::front_door::ACCEPTED_TASK.to_string())
        )]
    );
    let (a, b) = (effects(&old), effects(&w));
    assert_eq!(a["tasks"], b["tasks"], "the same task rows");
    assert!(!b["tasks"].as_array().unwrap().is_empty());
    assert_eq!(a["replies"], b["replies"]);
    // the ack is shown on the plan channel once code accepted the call
    let frames = frames(&report);
    let ack: String = of_type(&frames, "plan_delta")
        .iter()
        .map(|f| f["text"].as_str().unwrap())
        .collect();
    assert_eq!(ack, "On it.", "{frames:#?}");
    assert_eq!(of_type(&frames, "plan_end").len(), 1);
}

// decision: ORCH-736 (a refused call goes back to the model, the owner sees nothing; repaired in the same run)
#[test]
fn a_refused_hand_off_is_repaired_in_the_run_and_the_owner_never_sees_the_refusal() {
    let recorded = support_control::scenario("one_step_task").1["model_calls"]
        .as_array()
        .unwrap()
        .iter()
        .find(|c| c["key"] == "supervisor")
        .cloned()
        .unwrap();
    let (calls, _) = convert(&recorded_answer(&recorded));
    let good = calls[0].1.clone();
    let mut bad = good.clone();
    bad["goal"] = json!(" ");
    let events = script(
        &[
            ("chat.dispatch_task".into(), bad),
            ("chat.dispatch_task".into(), good),
        ],
        "",
    );
    let (old, _) = run("one_step_task", false, None);
    let (w, report) = run("one_step_task", true, Some(vec![events]));
    let got = results(&w);
    assert_eq!(got.len(), 2, "{got:?}");
    let refusal = got[0].1.clone().unwrap_err();
    assert!(
        refusal.contains("goal must be a non-empty string"),
        "{refusal}"
    );
    assert!(got[1].1.is_ok(), "{got:?}");
    assert_eq!(
        effects(&old)["tasks"],
        effects(&w)["tasks"],
        "the task started"
    );
    // the refusal is the call's own record (its tool.call span), never shown
    let frames = frames(&report);
    let shown = serde_json::to_string(&frames).unwrap();
    assert!(
        !shown.contains("boat") && !shown.contains("quote"),
        "{shown}"
    );
    assert!(of_type(&frames, "plan_abort").is_empty());
}

// decision: ORCH-736 (one task per message)
#[test]
fn a_second_hand_off_in_one_message_is_refused() {
    let recorded = support_control::scenario("one_step_task").1["model_calls"]
        .as_array()
        .unwrap()
        .iter()
        .find(|c| c["key"] == "supervisor")
        .cloned()
        .unwrap();
    let (calls, _) = convert(&recorded_answer(&recorded));
    let task = calls[0].1.clone();
    let events = json!([
        {"kind": "front_call", "name": "chat.dispatch_task", "arguments": task,
         "also": [{"name": "chat.dispatch_task", "arguments": task}]},
        {"kind": "final", "data": {"text": ""}}
    ]);
    let (old, _) = run("one_step_task", false, None);
    let (w, _) = run("one_step_task", true, Some(vec![events]));
    let got = results(&w);
    assert_eq!(got.len(), 2, "{got:?}");
    assert!(got[0].1.is_ok());
    assert!(
        got[1]
            .1
            .as_ref()
            .unwrap_err()
            .contains("One task per message"),
        "{got:?}"
    );
    assert_eq!(
        effects(&old)["tasks"],
        effects(&w)["tasks"],
        "one task, as asked"
    );
}

// decision: ORCH-737 (the question is a question entry; the next message joins it)
#[test]
fn a_question_is_kept_and_the_message_that_answers_it_joins_it() {
    let (old, _) = run("clarify_then_answer", false, None);
    let (w, report) = run("clarify_then_answer", true, None);
    let got = results(&w);
    let names: Vec<&str> = got.iter().map(|(n, _)| n.as_str()).collect();
    assert_eq!(names, ["chat.ask", "chat.dispatch_task"], "{got:?}");
    assert!(got.iter().all(|(_, r)| r.is_ok()), "{got:?}");
    let (a, b) = (effects(&old), effects(&w));
    assert_eq!(a["questions"], b["questions"], "asked as a question");
    // the same question answered by the next message (its request id is that world's own: the front door's run
    // records its context as its grant's, ORCH-778, so the ids that follow differ)
    let without_by = |v: &Value| {
        let mut v = v.clone();
        for e in v.as_array_mut().unwrap() {
            e.as_object_mut().unwrap().remove("by");
        }
        v
    };
    assert_eq!(
        without_by(&a["answered"]),
        without_by(&b["answered"]),
        "the answer joined the question"
    );
    assert_eq!(b["answered"].as_array().unwrap().len(), 1);
    assert_ne!(b["answered"][0]["by"], b["answered"][0]["request_id"]);
    // each world's task belongs to the message that answered the question (its own id there)
    let tasks_of = |w: &Value| {
        let by = w["answered"][0]["by"].clone();
        let mut t = w["tasks"].clone();
        for row in t.as_array_mut().unwrap() {
            assert_eq!(row[1], by, "the task is the answering message's");
            row[1] = json!("BY");
        }
        t
    };
    assert_eq!(tasks_of(&a), tasks_of(&b), "the joined request's task");
    assert_eq!(a["pending"], b["pending"], "the question is cleared");
    let frames = frames(&report);
    assert_eq!(
        of_type(&frames, "clarify")[0]["text"],
        "Which restaurant, and for what time?"
    );
}

// decision: ORCH-736 (several effects in one message: several calls, each taking effect)
#[test]
fn a_reminder_and_a_memory_in_one_message_both_take_effect() {
    let said =
        "set a timer for 2 minutes to take the bread out, and remember that I bake on Sundays";
    let timer = json!({"when": {"in_minutes": 2, "in_days": null, "day": null, "date": null, "time": null},
                       "message": "Take the bread out", "quote": "a timer for 2 minutes", "when_active": false,
                       "name": "Bread", "kind": "timer"});
    let item = json!({"kind": "fact", "subject": "owner", "key": "baking day", "content": "I bake on Sundays",
                      "quote": "I bake on Sundays", "login_origin": null, "until": null, "replaces": [],
                      "review_in_days": 0});
    let events = script(
        &[
            (
                "chat.set_reminder".into(),
                json!({"timers": [timer], "answers_question": false}),
            ),
            (
                "chat.remember".into(),
                json!({"remember": [item], "answers_question": false}),
            ),
        ],
        "",
    );
    let mut w = world_with("plain_reply", |calls| {
        let c = calls.iter_mut().find(|c| c["key"] == "supervisor").unwrap();
        c["events"] = events;
    });
    w.daemon.bounded.store(true, Ordering::SeqCst);
    w.daemon.front.store(true, Ordering::SeqCst);
    *w.daemon.memory_port.lock().unwrap() = Some(Vec::new());
    let report = run_with(&mut w, "plain_reply", |steps| {
        for st in steps.iter_mut() {
            if st["do"] == "stream" {
                let mut sent: Value =
                    serde_json::from_str(st["lines"][0]["send"].as_str().unwrap()).unwrap();
                sent["params"]["text"] = json!(said);
                st["lines"][0]["send"] = json!(sent.to_string());
            }
        }
    });
    let got = results(&w);
    assert!(got.iter().all(|(_, r)| r.is_ok()), "{got:?}");
    let timers = rows(&w, "SELECT kind, message FROM timers");
    assert_eq!(
        timers,
        vec![vec![json!("timer"), json!("Take the bread out")]]
    );
    let saved = w.daemon.memory_port.lock().unwrap().clone().unwrap();
    assert_eq!(saved.len(), 1, "{saved:?}");
    assert_eq!(saved[0]["content"], "I bake on Sundays");
    // no text from the model: code's own lines say what was done
    let frames = frames(&report);
    let reply = of_type(&frames, "reply");
    let text = reply.last().unwrap()["text"].as_str().unwrap();
    assert!(text.contains("Saved: I bake on Sundays"), "{text}");
}

// decision: ORCH-787 (live 2026-12-02: "remind me a day before all the assignments due" was accepted with days and no
// time, then refused after the turn in code's words; FERB used to ask the time)
#[test]
fn a_reminder_on_a_day_without_a_time_goes_back_to_the_model_to_ask() {
    let said = "remind me a day before the quiz";
    let timer = json!({"when": {"in_minutes": null, "in_days": null, "day": null, "date": "2026-12-24", "time": null},
                       "message": "The quiz is due tomorrow", "quote": "remind me a day before the quiz",
                       "when_active": false, "name": "Quiz", "kind": "reminder"});
    let events = script(
        &[(
            "chat.set_reminder".into(),
            json!({"timers": [timer], "answers_question": false}),
        )],
        "",
    );
    let (w, _report) = said_through(said, events);
    let got = results(&w);
    let refused = got
        .iter()
        .find_map(|(_, r)| r.as_ref().err().cloned())
        .expect("the call is refused while the model can still ask");
    assert!(refused.contains("ask the owner what time"), "{refused}");
    assert!(rows(&w, "SELECT message FROM timers").is_empty());
}

// decision: ORCH-788 (ORCH-787's one ending was every refused time's: a `when` written in another form told the model
// to ask the owner a time he had given)
#[test]
fn a_reminder_time_written_in_another_form_is_fixed_in_the_call_never_asked() {
    let said = "remind me on 24/12 at 5pm to call mum";
    let timer = |date: &str| {
        json!({"when": {"date": date, "time": "5pm"}, "message": "Call mum", "name": "Call mum",
               "quote": "remind me on 24/12 at 5pm to call mum"})
    };
    let events = script(
        &[
            (
                "chat.set_reminder".into(),
                json!({"timers": [timer("24/12")]}),
            ),
            // decision: ORCH-794 — the date and time as he said them, read by code
            (
                "chat.set_reminder".into(),
                json!({"timers": [timer("dec 24")]}),
            ),
        ],
        "",
    );
    let (w, _) = said_through(said, events);
    let got = results(&w);
    assert_eq!(got.len(), 2, "{got:?}");
    let told = got[0].1.clone().unwrap_err();
    assert!(
        told.contains("Fix the call") && told.contains("MM-DD"),
        "{told}"
    );
    assert!(
        !told.contains("ask the owner"),
        "a time he gave is never asked again: {told}"
    );
    assert!(got[1].1.is_ok(), "{got:?}");
    assert_eq!(
        rows(&w, "SELECT message, fire_at FROM timers"),
        vec![vec![json!("Call mum"), json!("2026-12-24T17:00:00+00:00")]]
    );
}

// decision: ORCH-795 (the owner, 2026-12-02: "repeats only remind") — "every monday at 9 remind me to water the
// plants" is one reminder that repeats: no schedule and no task; its first time is on its rule, its rule is kept with
// it, and code's line says how it repeats
#[test]
fn a_reminder_that_repeats_is_one_reminder_with_its_rule() {
    let said = "every monday at 9am remind me to water the plants";
    let timer = json!({"when": {"time": "09:00"}, "message": "Water the plants", "name": "Plants",
                       "quote": "every monday at 9am remind me to water the plants",
                       "repeat": "weekly", "weekday": "monday"});
    let events = script(
        &[("chat.set_reminder".into(), json!({"timers": [timer]}))],
        "",
    );
    let (w, report) = said_through(said, events);
    assert!(results(&w)[0].1.is_ok(), "{:?}", results(&w));
    // the scenario's clock is Thu 01 Jan 2026 09:00 UTC: the first is the next Monday
    let timers = rows(&w, "SELECT id, kind, fire_at FROM timers");
    assert_eq!(timers.len(), 1, "{timers:?}");
    assert_eq!(timers[0][1], json!("reminder"));
    assert_eq!(timers[0][2], json!("2026-01-05T09:00:00+00:00"));
    let rule = rows(&w, "SELECT rule_json FROM timer_rules");
    assert_eq!(rule.len(), 1, "{rule:?}");
    assert!(
        rows(&w, "SELECT id FROM schedules").is_empty(),
        "no schedule"
    );
    let shown = serde_json::to_string(&frames(&report)).unwrap();
    assert!(shown.contains("every Monday at 09:00"), "{shown}");
}

// decision: ORCH-803 (live probe R26, 2026-12-02: "remind me every day at 10pm to stretch, until friday" became a
// daily reminder with no end) — a repeating reminder's end is his words, kept with its rule and said in code's line
#[test]
fn a_repeating_reminder_ends_where_his_words_end_it() {
    let said = "remind me every day at 10pm to stretch, until friday";
    let timer = json!({"when": {"time": "10pm"}, "message": "Stretch", "name": "Stretch", "quote": said,
                       "repeat": "daily", "until": {"quote": "until friday", "day": "friday"}});
    let events = script(
        &[("chat.set_reminder".into(), json!({"timers": [timer]}))],
        "",
    );
    let (w, report) = said_through(said, events);
    assert!(results(&w)[0].1.is_ok(), "{:?}", results(&w));
    // the scenario's clock is Thu 01 Jan 2026 09:00 UTC: its end is the end of Friday 02 Jan
    let rule = rows(&w, "SELECT rule_json FROM timer_rules");
    assert_eq!(rule.len(), 1, "{rule:?}");
    let rule: Value = serde_json::from_str(rule[0][0].as_str().unwrap()).unwrap();
    assert_eq!(rule["until"], json!("2026-01-03T00:00:00+00:00"), "{rule}");
    let shown = serde_json::to_string(&frames(&report)).unwrap();
    assert!(
        shown.contains("every day at 22:00, first on Thu 01 Jan 22:00, until Fri 02 Jan"),
        "{shown}"
    );
}

/// The plain_reply scenario's message as `said`, a reminder for 20:00 already set from an earlier message, and the
/// front door's `calls`.
fn with_a_reminder_set(said: &str, calls: &[(String, Value)]) -> (World, Report) {
    let events = script(calls, "");
    let mut w = world_with("plain_reply", |c| {
        let c = c.iter_mut().find(|c| c["key"] == "supervisor").unwrap();
        c["events"] = events;
    });
    w.db
        .lock()
        .unwrap()
        .conn()
        .execute(
            "INSERT INTO timers (id, kind, fire_at, message, task_id, request_id, state, created_at) VALUES \
             ('tm-dad-8000', 'reminder', '2026-01-01T20:00:00+00:00', 'Call dad', NULL, 'rq-earlier', 'pending', \
             '2026-01-01T08:00:00+00:00')",
            [],
        )
        .unwrap();
    w.daemon.bounded.store(true, Ordering::SeqCst);
    w.daemon.front.store(true, Ordering::SeqCst);
    let report = run_with(&mut w, "plain_reply", |steps| {
        for st in steps.iter_mut() {
            if st["do"] == "stream" {
                let mut sent: Value =
                    serde_json::from_str(st["lines"][0]["send"].as_str().unwrap()).unwrap();
                sent["params"]["text"] = json!(said);
                st["lines"][0]["send"] = json!(sent.to_string());
            }
        }
    });
    (w, report)
}

// decision: ORCH-802 (live probe R22, 2026-12-02: "make it 8:30 instead" — the call carrying the cancel and the new
// time was refused, the new time alone was resent and accepted, and the refused cancel was dropped unsaid: two
// reminders) — a later call stands only for the entries it carries again; an accepted call tells the run what is still
// open, and what stays open code says
#[test]
fn a_refused_cancel_stays_open_until_a_call_carries_it_again() {
    let said = "make it 8:30 instead";
    let timer = |quote: &str| {
        json!({"when": {"time": "8:30pm"}, "message": "Call dad", "name": "Call dad",
               "quote": quote})
    };
    let cancel = |id: &str| json!({"id": id, "quote": said});
    let both = (
        "chat.set_reminder".to_string(),
        json!({"timers": [timer("remind me at 8pm to call dad\n\nmake it 8:30 instead")],
               "reminder_cancels": [cancel("tm-dad-800")]}),
    );
    let new_time = (
        "chat.set_reminder".to_string(),
        json!({"timers": [timer(said)]}),
    );
    // the run that never sends the cancel again: told at the accepted call, then code tells the owner
    let (w, report) = with_a_reminder_set(said, &[both.clone(), new_time.clone()]);
    let got = results(&w);
    assert_eq!(got.len(), 2, "{got:?}");
    assert!(got[0].1.is_err(), "{got:?}");
    // the new time carried the refused reminder again (its own words): only the cancel is still open
    let told = got[1].1.clone().unwrap();
    assert!(
        told.contains("Not taken yet") && told.contains("reminder_cancels “make it 8:30 instead”"),
        "{told}"
    );
    assert!(!told.contains("timers"), "{told}");
    let shown = serde_json::to_string(&frames(&report)).unwrap();
    assert!(
        shown.contains("I couldn't do this part of your message: “make it 8:30 instead”"),
        "{shown}"
    );
    assert_eq!(
        rows(&w, "SELECT fire_at, state FROM timers ORDER BY seq"),
        vec![
            vec![json!("2026-01-01T20:00:00+00:00"), json!("pending")],
            vec![json!("2026-01-01T20:30:00+00:00"), json!("pending")],
        ]
    );
    // a refused entry sent again fixed is closed: nothing is noted to the run or said to the owner
    let (w, report) = with_a_reminder_set(
        said,
        &[
            (
                "chat.set_reminder".to_string(),
                json!({"timers": [timer("remind me at 8pm to call dad\n\nmake it 8:30 instead")]}),
            ),
            new_time,
        ],
    );
    let got = results(&w);
    assert_eq!(
        got[1].1,
        Ok(ferb_supervisor::flow::turn::front_door::ACCEPTED.to_string())
    );
    let shown = serde_json::to_string(&frames(&report)).unwrap();
    assert!(!shown.contains("I couldn't do this part"), "{shown}");
}

// decision: ORCH-788, ORCH-590 (live 2026-12-02 12:26: "when my mac opens" was told reminders need an exact time; a
// reminder he wants at his Mac needs no clock time, and the refusal of a day with none names that field)
#[test]
fn a_reminder_for_when_hes_back_at_his_mac_needs_no_clock_time() {
    let said = "remind me tomorrow when I'm back at my Mac to call mum";
    let timer = |active: bool| {
        json!({"when": {"day": "tomorrow"}, "message": "Call mum", "when_active": active, "name": "Call mum",
               "quote": "remind me tomorrow when I'm back at my Mac to call mum"})
    };
    let events = script(
        &[
            (
                "chat.set_reminder".into(),
                json!({"timers": [timer(false)]}),
            ),
            ("chat.set_reminder".into(), json!({"timers": [timer(true)]})),
        ],
        "",
    );
    let (w, report) = said_through(said, events);
    let got = results(&w);
    assert_eq!(got.len(), 2, "{got:?}");
    let told = got[0].1.clone().unwrap_err();
    assert!(
        told.contains("ask the owner what time") && told.contains("when_active"),
        "{told}"
    );
    assert!(got[1].1.is_ok(), "{got:?}");
    assert_eq!(
        rows(&w, "SELECT message FROM timers"),
        vec![vec![json!("Call mum")]]
    );
    let shown = serde_json::to_string(&frames(&report)).unwrap();
    assert!(shown.contains("when you're at your Mac"), "{shown}");
}

// decision: ORCH-788 (an entry naming something code can't change was accepted, then refused after the turn in code's
// words: a reminder that isn't pending, a question that isn't open, a conversation FERB doesn't hold)
#[test]
fn entries_naming_nothing_code_can_change_go_back_to_the_model_at_the_call() {
    let said = "cancel the laundry reminder, yes to that, and close the chat with Robin";
    let events = script(
        &[
            (
                "chat.set_reminder".into(),
                json!({"reminder_cancels": [{"id": "no-such-reminder", "quote": "cancel the laundry reminder"}]}),
            ),
            (
                "chat.control_task".into(),
                json!({"answer_question": {"approval_id": "no-such-question", "answer": "Yes"}}),
            ),
            (
                "chat.control_task".into(),
                json!({"conversation_changes": [{"id": "no-such-chat", "action": "close",
                                                 "quote": "close the chat with Robin"}]}),
            ),
        ],
        "Nothing here matches those.",
    );
    let (w, report) = said_through(said, events);
    let got = results(&w);
    assert_eq!(got.len(), 3, "{got:?}");
    let told: Vec<String> = got
        .iter()
        .map(|(_, r)| r.clone().expect_err("refused at the call"))
        .collect();
    assert!(told[0].contains("reminder_cancels[0]"), "{}", told[0]);
    assert!(
        told[1].contains("answer_question 'no-such-question'"),
        "{}",
        told[1]
    );
    assert!(told[2].contains("conversation_changes[0]"), "{}", told[2]);
    // nothing was accepted, so nothing is refused after the turn in code's words
    let shown = serde_json::to_string(&frames(&report)).unwrap();
    assert!(
        !shown.contains("No question is waiting") && !shown.contains("no-such"),
        "{shown}"
    );
}

// decision: ORCH-788, HAND-729 (live: "chek bits dasbord in sclaer chrome": the front door read the scaler profile
// and the task's start dropped it, 11 times since 11-27, because his words didn't spell its name; the owner,
// 2026-12-02: "but i thought it was smart"). A name that is none of his profiles goes back at the hand-off; the
// profile the front door read is kept, whatever names it.
#[test]
fn the_profile_the_front_door_read_is_kept_and_one_that_is_none_of_his_goes_back() {
    let typo = simple_call(|a| a["profiles"] = json!(["sclaer"]));
    let read = simple_call(|a| a["profiles"] = json!(["scaler"]));
    let mut w = world_with("one_step_task", |calls| {
        let c = calls.iter_mut().find(|c| c["key"] == "supervisor").unwrap();
        c["events"] = script(&[typo, read], "");
    });
    w.daemon.bounded.store(true, Ordering::SeqCst);
    w.daemon.front.store(true, Ordering::SeqCst);
    // his words spell it "sclaer" and only FERB's own memory named it: HAND-587 dropped it; HAND-729 keeps the front
    // door's reading
    let p = ("chrome".to_string(), "Profile 2".to_string());
    *w.daemon.owner_profile_names.lock().unwrap() = vec![("scaler".into(), p)];
    run_with(&mut w, "one_step_task", |_| {});
    let got = results(&w);
    assert_eq!(got.len(), 2, "{got:?}");
    let told = got[0].1.clone().unwrap_err();
    assert!(
        told.contains("none of them is one of the owner's browser profiles"),
        "{told}"
    );
    assert!(got[1].1.is_ok(), "{got:?}");
    assert!(journal(&w, "task.profiles_dropped").is_empty());
    let browses = journal(&w, "task.browses_in");
    assert_eq!(
        browses[0]["profiles"],
        json!(["chrome/Profile 2"]),
        "{browses:?}"
    );
}

// decision: ORCH-789 (code's own words never reach the owner: a reminder refused when the turn applies it says why in
// his terms; the time's words stay in the journal)
#[test]
fn a_reminder_refused_after_the_turn_says_why_in_his_terms() {
    let said = "remind me today at 09:01 to call mum";
    let timer = json!({"when": {"day": "today", "time": "09:01"}, "message": "Call mum", "name": "Call mum",
                       "quote": "remind me today at 09:01 to call mum"});
    // accepted a minute ahead of the scenario's clock; the turn applies it two minutes later
    let events = json!([
        {"kind": "front_call", "name": "chat.set_reminder", "arguments": {"timers": [timer]}},
        {"kind": "advance", "seconds": 120},
        {"kind": "usage", "data": {"input_tokens": 10, "output_tokens": 5}},
        {"kind": "final", "data": {"text": ""}}
    ]);
    let (w, report) = said_through(said, events);
    assert!(results(&w)[0].1.is_ok(), "{:?}", results(&w));
    assert!(rows(&w, "SELECT message FROM timers").is_empty());
    let shown = serde_json::to_string(&frames(&report)).unwrap();
    assert!(
        shown.contains("I couldn't set the reminder “Call mum”: that time has already passed."),
        "{shown}"
    );
    assert!(!shown.contains("in the past ("), "code's words: {shown}");
    let refused = journal(&w, "timer.refused");
    assert!(
        refused[0]["why"].as_str().unwrap().contains("in the past"),
        "{refused:?}"
    );
}

// decision: ORCH-792 (a call that breaks the form read pydantic's words: the form's name, input dumps and a link)
#[test]
fn a_call_that_breaks_the_form_reads_its_own_fields_plainly() {
    use ferb_supervisor::flow::turn::front_door::part_of;
    let err = part_of(
        "chat.control_task",
        &json!({"control": {"task_id": 7, "action": "stop"}}),
    )
    .unwrap_err();
    assert!(err.contains("control.task_id"), "{err}");
    for internal in ["SupervisorOutcome", "errors.pydantic.dev", "input_value"] {
        assert!(!err.contains(internal), "{internal} in {err}");
    }
}

// decision: ORCH-790, ORCH-596 (live 2026-11-27: "That attempt has already ended." took the place of the answer beside
// a stop of a task that had ended)
#[test]
fn a_stop_with_nothing_left_to_stop_keeps_the_rest_of_the_answer() {
    let mut scripts = Vec::new();
    for c in support_control::scenario("stop_after_end").1["model_calls"]
        .as_array()
        .unwrap()
        .iter()
        .filter(|c| c["key"] == "supervisor")
    {
        let answer = recorded_answer(c);
        if answer["control"].is_object() {
            scripts.push(script(
                &[(
                    "chat.control_task".into(),
                    json!({"task_id": "@TREE@", "action": "stop"}),
                )],
                "You have 3 files.",
            ));
        } else {
            let (calls, text) = convert(&answer);
            scripts.push(script(&calls, &text));
        }
    }
    let (w, _) = run("stop_after_end", true, Some(scripts));
    let replies: Vec<String> = journal(&w, "chat.reply")
        .iter()
        .map(|d| d["text"].as_str().unwrap_or("").to_string())
        .collect();
    let told = replies
        .iter()
        .find(|t| t.contains(ferb_supervisor::words::ALREADY_ENDED))
        .unwrap_or_else(|| panic!("{replies:?}"));
    assert!(told.contains("You have 3 files."), "{told}");
}

/// The plain_reply scenario's message, its words replaced by `said`, through the front door with `events` as its run.
fn said_through(said: &str, events: Value) -> (World, Report) {
    let mut w = world_with("plain_reply", |calls| {
        let c = calls.iter_mut().find(|c| c["key"] == "supervisor").unwrap();
        c["events"] = events;
    });
    w.daemon.bounded.store(true, Ordering::SeqCst);
    w.daemon.front.store(true, Ordering::SeqCst);
    let report = run_with(&mut w, "plain_reply", |steps| {
        for st in steps.iter_mut() {
            if st["do"] == "stream" {
                let mut sent: Value =
                    serde_json::from_str(st["lines"][0]["send"].as_str().unwrap()).unwrap();
                sent["params"]["text"] = json!(said);
                st["lines"][0]["send"] = json!(sent.to_string());
            }
        }
    });
    (w, report)
}

/// The Planner line of the episode recorded for each task (`ferb trace`'s and the episode's story).
fn planner_lines(w: &World) -> Vec<String> {
    rows(w, "SELECT steps_json FROM episodes ORDER BY task_id")
        .into_iter()
        .flat_map(|r| {
            let steps: Vec<Value> = serde_json::from_str(r[0].as_str().unwrap()).unwrap();
            steps
                .into_iter()
                .filter(|s| s["role"] == "Planner")
                .map(|s| s["text"].as_str().unwrap().to_string())
                .collect::<Vec<_>>()
        })
        .collect()
}

// decision: ORCH-735 (the trace's and the episode's Planner line reads what the front door decided)
#[test]
fn a_hand_off_reads_in_the_trace_as_the_task_it_started() {
    let (old, _) = run("one_step_task", false, None);
    let (w, _) = run("one_step_task", true, None);
    let (a, b) = (planner_lines(&old), planner_lines(&w));
    assert!(!b.is_empty(), "an episode with its Planner line");
    assert!(b.iter().all(|l| l.starts_with("task — ")), "{b:?}");
    // ORCH-743: the front door's call (its ack), then the planner's call that wrote the task, as the planner's line
    assert_eq!(b.len(), a.len() + 1, "{b:?}");
    assert_eq!(b[0], "task — On it.", "{b:?}");
    assert_eq!(b[1..], a[..], "the planner's line for the task it wrote");
    // the span keeps the run's own answer and its calls beside what it decided
    let out = rows(
        &w,
        "SELECT output_json FROM spans WHERE kind = 'model.turn' AND input_json LIKE '%\"front_door\": true%'",
    );
    assert_eq!(out.len(), 1, "{out:?}");
    let out: Value = serde_json::from_str(out[0][0].as_str().unwrap()).unwrap();
    let keys: Vec<&str> = out
        .as_object()
        .unwrap()
        .keys()
        .map(String::as_str)
        .collect();
    assert_eq!(keys, ["text", "calls", "decided", "usage", "timing"]);
    let decided: Value = serde_json::from_str(out["decided"].as_str().unwrap()).unwrap();
    assert_eq!(decided["kind"], "task");
}

// decision: ORCH-736 (an accepted call's reply is FERB's own words: never a lookup the turn read)
#[test]
fn an_accepted_calls_reply_is_never_stored_as_a_lookup() {
    let recorded = support_control::scenario("one_step_task").1["model_calls"]
        .as_array()
        .unwrap()
        .iter()
        .find(|c| c["key"] == "supervisor")
        .cloned()
        .unwrap();
    let (calls, _) = convert(&recorded_answer(&recorded));
    let events = json!([
        {"kind": "record_call", "name": "memory.read", "arguments": {"query": "bread"},
         "output": {"text": "The owner buys rye bread."}, "origin": "private"},
        {"kind": "front_call", "name": "chat.dispatch_task", "arguments": calls[0].1, "recorded": true},
        {"kind": "final", "data": {"text": ""}}
    ]);
    let (w, _) = run("one_step_task", true, Some(vec![events]));
    assert!(results(&w)[0].1.is_ok(), "{:?}", results(&w));
    // both calls are recorded under the run's grant, as the gateway records them
    let made = rows(
        &w,
        "SELECT json_extract(input_json, '$.tool') FROM spans WHERE kind = 'tool.call' AND task_id LIKE '%.lookups'",
    );
    assert_eq!(made.len(), 2, "{made:?}");
    let lookups: Vec<String> = rows(
        &w,
        "SELECT output_json FROM spans WHERE kind = 'context.exposure' \
         AND input_json LIKE '%a lookup by this request''s planner%'",
    )
    .into_iter()
    .map(|r| r[0].as_str().unwrap().to_string())
    .collect();
    assert_eq!(lookups.len(), 1, "only the lookup is a read: {lookups:?}");
    assert!(lookups[0].contains("rye bread"), "{lookups:?}");
    assert!(
        lookups.iter().all(|l| !l.contains("Accepted")),
        "{lookups:?}"
    );
}

// decision: ORCH-778 (F1: the front door's shown context is its grant's exposures, which the sink rule reads; F3: its
// turn keeps the tabs it opened and lets the rest of what it borrowed go)
#[test]
fn the_front_doors_context_is_its_grants_and_its_turn_lets_go_of_what_it_borrowed() {
    let (w, _) = run("one_step_task", true, None);
    let grant = rows(
        &w,
        "SELECT DISTINCT task_id FROM spans WHERE kind = 'context.exposure' AND task_id LIKE '%.lookups'",
    );
    assert_eq!(
        grant.len(),
        1,
        "the front door's run records what it was shown: {grant:?}"
    );
    let grant = grant[0][0].as_str().unwrap().to_string();
    // the turn's end, off the reply: give it a moment
    for _ in 0..100 {
        if w.daemon.ended.lock().unwrap().contains(&grant) {
            break;
        }
        std::thread::sleep(std::time::Duration::from_millis(20));
    }
    assert!(
        w.daemon.kept_tabs.lock().unwrap().contains(&grant),
        "its tabs stay open"
    );
    assert!(
        w.daemon.ended.lock().unwrap().contains(&grant),
        "the rest is let go"
    );
}

// decision: ORCH-780 (a run started for the same message after the front door's quick actions, here the task
// architect writing its hand-off, is told what they already did, so nothing is done twice)
#[test]
fn the_architect_after_a_quick_action_is_told_it_was_done() {
    let mut w = world_with("one_step_task", move |calls| {
        let at = calls.iter().position(|c| c["key"] == "supervisor").unwrap();
        let recorded = calls[at].clone();
        let (conv, text) = convert(&recorded_answer(&recorded));
        let mut front = recorded.clone();
        let mut events = vec![json!({"kind": "record_call", "name": "mac.clipboard",
            "arguments": {"action": "write", "text": "INVENTED list"}, "output": {"ok": true}, "origin": "owner"})];
        events.extend(script(&conv, &text).as_array().unwrap().iter().cloned());
        front["events"] = Value::Array(events);
        calls[at] = front;
        calls.insert(at + 1, recorded);
    });
    w.daemon.bounded.store(true, Ordering::SeqCst);
    w.daemon.front.store(true, Ordering::SeqCst);
    {
        let mut q = w.daemon.supervise.lock().unwrap();
        let rec = q[0].clone();
        q.insert(1, rec);
    }
    run_with(&mut w, "one_step_task", |_| {});
    // the front door's run (before its quick action) isn't told; the architect's, after it, is
    let inputs: Vec<String> = rows(
        &w,
        "SELECT input_json FROM spans WHERE kind = 'model.turn' ORDER BY rowid",
    )
    .into_iter()
    .map(|r| r[0].as_str().unwrap_or("").to_string())
    .collect();
    assert_eq!(inputs.len(), 2, "the front door's run and the architect's");
    assert!(!inputs[0].contains("Already done for this message"));
    assert!(
        inputs[1].contains("Already done for this message")
            && inputs[1].contains("mac.clipboard")
            && inputs[1].contains("INVENTED list"),
        "the architect was told"
    );
}

// decision: ORCH-786, ORCH-777 (a hand-off may name FERB's reply as an earlier result: a plan step the task architect writes
// names it by its tag as the task does, and the step's worker is given its text)
#[test]
fn a_plan_step_names_ferbs_reply_by_its_tag_as_its_task_does() {
    const REPLY: &str = "0123456789abcdef0123456789abcd04";
    let mut w = world_with("multi_step_plan", move |calls| {
        let at = calls.iter().position(|c| c["key"] == "supervisor").unwrap();
        let mut recorded = calls[at].clone();
        // the architect's plan: its second step uses FERB's earlier reply (the chat's second entry, c2)
        let mut answer = recorded_answer(&recorded);
        answer["task"]["plan"]["steps"][1]["earlier_results"] = json!(["c2"]);
        for e in recorded["events"].as_array_mut().unwrap() {
            if e["kind"] == "final" {
                e["data"]["text"] = json!(answer.to_string());
            }
        }
        let (conv, text) = convert(&answer);
        let mut front = recorded.clone();
        front["events"] = script(&conv, &text);
        calls[at] = front;
        calls.insert(at + 1, recorded);
    });
    w.daemon.bounded.store(true, Ordering::SeqCst);
    w.daemon.front.store(true, Ordering::SeqCst);
    {
        let mut q = w.daemon.supervise.lock().unwrap();
        let rec = q[0].clone();
        q.insert(1, rec);
    }
    {
        let db = w.db.lock().unwrap();
        for (id, at, kind, data, made) in [
            (
                "0123456789abcdef0123456789abcd01",
                "2026-01-01T08:00:00+00:00",
                "chat.message",
                json!({"session_id": "s1", "request_id": "seedrequest1",
                       "text": "INVENTED-ASK list the invented towns"}),
                "owner",
            ),
            (
                REPLY,
                "2026-01-01T08:00:10+00:00",
                "chat.reply",
                json!({"session_id": "s1", "request_id": "seedrequest1",
                       "text": "INVENTED-LIST Avalon, Brindle, Corvo"}),
                "ferb,inferred",
            ),
        ] {
            ferb_supervisor::flow::store::journal_row(db.conn(), id, at, kind, &data, Some(made))
                .unwrap();
        }
    }
    run_with(&mut w, "multi_step_plan", |_| {});
    let refused: Vec<String> = journal(&w, "task.repair")
        .iter()
        .map(|d| d["problems"].to_string())
        .collect();
    assert!(
        refused.iter().all(|p| !p.contains("earlier_results")),
        "the step's earlier result was refused: {refused:?}"
    );
    // the task started with the step naming the reply itself (its journal id), as the task's own list would; the
    // recorded checker's Python-era answer ends the run's first step, so the step's worker isn't reached here
    let specs: Vec<Value> = rows(&w, "SELECT spec_json FROM task_context ORDER BY rowid")
        .into_iter()
        .filter_map(|r| serde_json::from_str(r[0].as_str()?).ok())
        .collect();
    let planned = specs
        .iter()
        .find(|s| !s["plan"].is_null())
        .unwrap_or_else(|| panic!("the planned task started: {specs:?}"));
    assert_eq!(
        planned["plan"]["steps"][1]["earlier_results"],
        json!([REPLY]),
        "the write step names FERB's reply by its id"
    );
}

// decision: ORCH-739 (a side call's entries are checked one at a time: the good one is kept, the bad one refused to
// the model by name, and a resent whole call never doubles the one already kept)
#[test]
fn a_reminder_call_keeps_its_good_entry_and_refuses_only_the_bad_one() {
    let said = "set a timer for 2 minutes to take the bread out, and a timer for 5 minutes to check the oven";
    let timer = |minutes: i64, message: &str, quote: &str| {
        json!({"when": {"in_minutes": minutes, "in_days": null, "day": null, "date": null, "time": null},
               "message": message, "quote": quote, "when_active": false, "name": message, "kind": "timer"})
    };
    let good = timer(2, "Take the bread out", "a timer for 2 minutes");
    let bad = timer(5, "Check the oven", "a timer for an hour");
    let fixed = timer(5, "Check the oven", "a timer for 5 minutes");
    let call = |timers: Vec<&Value>| {
        (
            "chat.set_reminder".to_string(),
            json!({"timers": timers, "answers_question": false}),
        )
    };
    let events = script(
        &[
            call(vec![&bad]),
            call(vec![&good, &bad]),
            call(vec![&good, &bad]),
            call(vec![&good, &fixed]),
        ],
        "",
    );
    let (w, report) = said_through(said, events);
    let got = results(&w);
    assert_eq!(got.len(), 4, "{got:?}");
    // a call whose only entry is refused: an error as before, nothing kept
    let only = got[0].1.clone().unwrap_err();
    assert!(only.contains("'Check the oven'"), "{only}");
    assert!(!only.contains("Accepted"), "{only}");
    // one good and one bad: still an error, so the model sees it, naming what was taken and what was refused
    for (_, said) in &got[1..3] {
        let told = said.clone().unwrap_err();
        assert!(
            told.starts_with("Accepted, and already taken (don't send these again): timers[0]."),
            "{told}"
        );
        assert!(told.contains("Refused"), "{told}");
        assert!(told.contains("timers[1]:"), "{told}");
        assert!(told.contains("'Check the oven'"), "{told}");
        assert!(!told.contains("'Take the bread out'"), "{told}");
    }
    assert!(got[3].1.is_ok(), "{got:?}");
    let repairs = journal(&w, "task.repair");
    assert_eq!(repairs.len(), 3, "{repairs:?}");
    assert_eq!(repairs[1]["accepted"], json!(["timers[0]"]));
    // the good timer once, though it was sent three times, and the corrected one
    let timers = rows(&w, "SELECT message FROM timers ORDER BY seq");
    assert_eq!(
        timers,
        vec![
            vec![json!("Take the bread out")],
            vec![json!("Check the oven")]
        ]
    );
    let frames = frames(&report);
    let shown = serde_json::to_string(&frames).unwrap();
    assert!(
        !shown.contains("an hour"),
        "the refusals never reach the owner"
    );
}

// decision: ORCH-739 (memory: a resent whole call keeps one copy of the entry already taken; the apply path has no
// twin check of its own here, as the timers' "already set in this turn" is)
#[test]
fn a_memory_call_resent_whole_saves_its_good_entry_once() {
    let said = "remember that I bake on Sundays and that the oven runs hot";
    let item = |key: &str, content: &str, quote: &str| {
        json!({"kind": "fact", "subject": "owner", "key": key, "content": content, "quote": quote,
               "login_origin": null, "until": null, "replaces": [], "review_in_days": 0})
    };
    let good = item("baking day", "I bake on Sundays", "I bake on Sundays");
    let bad = item("oven", "The oven runs cold", "the oven runs cold");
    let call = || {
        (
            "chat.remember".to_string(),
            json!({"remember": [&good, &bad], "answers_question": false}),
        )
    };
    let events = script(&[call(), call()], "");
    let mut w = world_with("plain_reply", |calls| {
        let c = calls.iter_mut().find(|c| c["key"] == "supervisor").unwrap();
        c["events"] = events;
    });
    w.daemon.bounded.store(true, Ordering::SeqCst);
    w.daemon.front.store(true, Ordering::SeqCst);
    *w.daemon.memory_port.lock().unwrap() = Some(Vec::new());
    run_with(&mut w, "plain_reply", |steps| {
        for st in steps.iter_mut() {
            if st["do"] == "stream" {
                let mut sent: Value =
                    serde_json::from_str(st["lines"][0]["send"].as_str().unwrap()).unwrap();
                sent["params"]["text"] = json!(said);
                st["lines"][0]["send"] = json!(sent.to_string());
            }
        }
    });
    let got = results(&w);
    assert_eq!(got.len(), 2, "{got:?}");
    for (_, r) in &got {
        let told = r.clone().unwrap_err();
        assert!(
            told.contains("remember[0]") && told.contains("remember[1]:"),
            "{told}"
        );
        assert!(told.contains("'oven'"), "{told}");
    }
    let saved = w.daemon.memory_port.lock().unwrap().clone().unwrap();
    assert_eq!(saved.len(), 1, "{saved:?}");
    assert_eq!(saved[0]["content"], "I bake on Sundays");
}

// decision: ORCH-777 (T-1342: a front-door run that fails in its runtime fails the turn; no old planner behind it)
#[test]
fn a_front_door_run_that_fails_in_its_runtime_fails_the_turn() {
    let mut w = world_with("one_step_task", |calls| {
        // the front door's run fails as a runtime refusing its tools would
        let at = calls.iter().position(|c| c["key"] == "supervisor").unwrap();
        let mut failing = calls[at].clone();
        failing["events"] = json!([{"kind": "error", "data": {
            "message": "INVENTED invalid tool schema: chat.dispatch_task"}}]);
        calls.insert(at, failing);
    });
    w.daemon.bounded.store(true, Ordering::SeqCst);
    w.daemon.front.store(true, Ordering::SeqCst);
    let _ = run_with(&mut w, "one_step_task", |_| {});
    assert!(
        journal(&w, "front_door.fallback").is_empty(),
        "never falls back to the old planner"
    );
    let done = effects(&w);
    assert_eq!(done["tasks"], json!([]), "no task started: {done}");
}

// decision: ORCH-742 (live 2026-11-27: "stop all tasks" with two running; the second stop was refused as a second
// control)
#[test]
fn several_stops_in_one_message_are_each_checked_and_other_controls_stay_one() {
    let recorded = support_control::scenario("stop_by_chat").1["model_calls"]
        .as_array()
        .unwrap()
        .iter()
        .filter(|c| c["key"] == "supervisor")
        .find(|c| recorded_answer(c)["control"].is_object())
        .cloned()
        .unwrap();
    let (calls, text) = convert(&recorded_answer(&recorded));
    let stop = calls
        .iter()
        .find(|(n, _)| n == "chat.control_task")
        .unwrap()
        .1
        .clone();
    let mut stop = stop;
    stop["control"]["task_id"] = json!("@TREE@");
    let mut other = stop.clone();
    other["control"]["task_id"] = json!("INVENTEDOTHERTASK");
    let mut pause = stop.clone();
    pause["control"]["action"] = json!("pause");
    let events = script(
        &[
            ("chat.control_task".into(), stop),
            ("chat.control_task".into(), other),
            ("chat.control_task".into(), pause),
        ],
        &text,
    );
    let mut scripts = Vec::new();
    let n = support_control::scenario("stop_by_chat").1["model_calls"]
        .as_array()
        .unwrap()
        .iter()
        .filter(|c| c["key"] == "supervisor")
        .count();
    for c in support_control::scenario("stop_by_chat").1["model_calls"]
        .as_array()
        .unwrap()
        .iter()
        .filter(|c| c["key"] == "supervisor")
    {
        if recorded_answer(c)["control"].is_object() {
            scripts.push(events.clone());
        } else {
            let (calls, text) = convert(&recorded_answer(c));
            scripts.push(script(&calls, &text));
        }
    }
    assert_eq!(scripts.len(), n);
    let (w, _) = run("stop_by_chat", true, Some(scripts));
    let got: Vec<_> = results(&w)
        .into_iter()
        .filter(|(n, _)| n == "chat.control_task")
        .collect();
    assert_eq!(got.len(), 3, "{got:?}");
    assert!(got[0].1.is_ok(), "{got:?}");
    let second = got[1].1.clone().unwrap_err();
    assert!(
        second.contains("Unknown task_id") && !second.contains("One control"),
        "a second stop is checked as a stop: {second}"
    );
    let third = got[2].1.clone().unwrap_err();
    assert!(third.contains("One control per message"), "{third}");
}

// decision: ORCH-747 (the accepted ack ends marked accepted with its shown text; a live planning line runs until the plan)
#[test]
fn a_hand_off_shows_its_accepted_ack_then_a_planning_line_until_the_plan() {
    let (_, report) = run("one_step_task", true, None);
    let frames = frames(&report);
    let kinds: Vec<&str> = frames
        .iter()
        .map(|f| f["type"].as_str().unwrap_or(""))
        .collect();
    let end = frames
        .iter()
        .position(|f| f["type"] == "plan_end")
        .expect("the ack ends");
    assert_eq!(frames[end]["accepted"], json!(true), "{frames:#?}");
    assert_eq!(frames[end]["text"], json!("On it."));
    let plan = frames
        .iter()
        .position(|f| f["type"] == "plan")
        .expect("the plan");
    // (ORCH-765's waiting words come before the ack; the planning line after it)
    let line = frames
        .iter()
        .position(|f| {
            f["type"] == "progress"
                && f["planning"] == json!(true)
                && ferb_supervisor::words::PLANNING_LINES
                    .iter()
                    .any(|l| f["text"] == json!(l))
        })
        .expect("a planning line");
    assert!(end < line && line < plan, "{kinds:?}");
    assert_eq!(
        frames[line]["text"],
        json!(ferb_supervisor::words::PLANNING_LINES[0])
    );
}

/// Each recorded planner call of the scenario as the front door's run, a task one worker does in one go handed off
/// simple with the owner's message as its quote (ORCH-749).
fn simple_scripts(name: &str) -> Vec<Value> {
    support_control::scenario(name).1["model_calls"]
        .as_array()
        .unwrap()
        .iter()
        .filter(|c| c["key"] == "supervisor")
        .map(|c| {
            let (calls, text) = convert_with(&recorded_answer(c), Some(&message_of(c)));
            script(&calls, &text)
        })
        .collect()
}

/// The planner's own calls made (its answer form, or the task architect's part of it; the front door's run has none).
fn planner_calls(w: &World) -> usize {
    w.daemon
        .calls
        .lock()
        .unwrap()
        .made
        .iter()
        .filter(|m| m["schema"] == "SUPERVISOR_SCHEMA" || m["schema"] == "ARCHITECT_SCHEMA")
        .count()
}

/// The task architect's calls made (its part of the answer form, ORCH-762).
fn architect_calls(w: &World) -> usize {
    w.daemon
        .calls
        .lock()
        .unwrap()
        .made
        .iter()
        .filter(|m| m["schema"] == "ARCHITECT_SCHEMA")
        .count()
}

/// The spec each task was started with (task_context).
fn specs(w: &World) -> Vec<Value> {
    rows(w, "SELECT spec_json FROM task_context ORDER BY rowid")
        .into_iter()
        .map(|r| serde_json::from_str(r[0].as_str().unwrap()).unwrap())
        .collect()
}

fn planning_lines(frames: &[Value]) -> Vec<&Value> {
    frames
        .iter()
        .filter(|f| {
            f["type"] == "progress"
                && ferb_supervisor::words::PLANNING_LINES
                    .iter()
                    .any(|l| f["text"] == json!(l))
        })
        .collect()
}

/// The one_step_task scenario's recorded hand-off as a simple one, its arguments changed by `edit`.
fn simple_call(edit: impl FnOnce(&mut Value)) -> (String, Value) {
    let recorded = support_control::scenario("one_step_task").1["model_calls"]
        .as_array()
        .unwrap()
        .iter()
        .find(|c| c["key"] == "supervisor")
        .cloned()
        .unwrap();
    let mut args = simple_args(&recorded_answer(&recorded), &message_of(&recorded), false);
    edit(&mut args);
    ("chat.dispatch_task".into(), args)
}

// decision: ORCH-749 (a simple hand-off: code writes its task from the call's fields, no planner call, no planning
// line; the task starts at once)
#[test]
fn a_simple_hand_off_starts_its_task_with_no_planner_call() {
    let (old, _) = run("one_step_task", false, None);
    let (w, report) = run("one_step_task", true, Some(simple_scripts("one_step_task")));
    assert_eq!(
        results(&w),
        vec![(
            "chat.dispatch_task".to_string(),
            Ok(ferb_supervisor::flow::turn::front_door::ACCEPTED_TASK.to_string())
        )]
    );
    assert_eq!(planner_calls(&old), 1, "the old path's planner call");
    assert_eq!(planner_calls(&w), 0, "no planner call");
    let made = w.daemon.calls.lock().unwrap().made.clone();
    let orchestrator: Vec<&Value> = made
        .iter()
        .filter(|m| m["runtime_role"] == "orchestrator")
        .collect();
    assert_eq!(orchestrator.len(), 1, "the front door's run only: {made:?}");
    let (a, b) = (effects(&old), effects(&w));
    assert_eq!(a["tasks"], b["tasks"], "the same task rows");
    assert!(!b["tasks"].as_array().unwrap().is_empty());
    // the task as code wrote it from the call: the goal, name and quote given, one outcome condition, no plan
    let spec = &specs(&w)[0];
    assert_eq!(spec["goal"], "Say hello in the notes");
    assert_eq!(spec["name"], "Hello note");
    assert_eq!(spec["identity"], "owner");
    assert_eq!(spec["worker_type"], "default");
    assert_eq!(spec["plan"], Value::Null);
    assert_eq!(spec["parts"][0]["quote"], "say hello");
    assert_eq!(spec["parts"][0]["label"], "Hello note");
    assert_eq!(spec["parts"][0]["answer_step"], "worker");
    assert_eq!(spec["parts"][0]["conditions"], json!([0]));
    assert_eq!(
        spec["success_conditions"],
        json!([{"text": "Say hello in the notes", "owner_text": "Say hello in the notes",
                "check": {"kind": "none", "path": null, "text": null, "url_contains": null, "site": null,
                          "expected": null, "tool": null}, "layer": "outcome"}])
    );
    // the ack, then the task's own frames: no planning line
    let frames = frames(&report);
    let ack: String = of_type(&frames, "plan_delta")
        .iter()
        .map(|f| f["text"].as_str().unwrap())
        .collect();
    assert_eq!(ack, "On it.", "{frames:#?}");
    assert!(planning_lines(&frames).is_empty(), "{frames:#?}");
    assert!(!of_type(&frames, "plan").is_empty(), "{frames:#?}");
}

// decision: ORCH-743 (a complex hand-off is planned as before: the planner's call writes its task under a planning
// line), ORCH-749 (a complex one's simple fields are ignored)
#[test]
fn a_complex_hand_off_is_planned_as_before_and_its_simple_fields_are_ignored() {
    let (_, complex) = simple_call(|a| a["complexity"] = json!("complex"));
    let (planned, _) = run("one_step_task", true, None);
    let (w, report) = run(
        "one_step_task",
        true,
        Some(vec![script(&[("chat.dispatch_task".into(), complex)], "")]),
    );
    assert!(results(&w)[0].1.is_ok(), "{:?}", results(&w));
    assert_eq!(planner_calls(&w), 1, "the planner writes the task");
    assert_eq!(
        specs(&w),
        specs(&planned),
        "the planner's task, not one code wrote"
    );
    assert_eq!(specs(&w)[0]["parts"], json!([]));
    assert_eq!(planning_lines(&frames(&report)).len(), 1);
}

// decision: ORCH-749, MEM-430, ORCH-791 (named change: a simple hand-off's quote that isn't his words was refused and
// repaired; a part's quote authorizes nothing, so code now gives the part his own words and the task starts on the
// first call, the model's words journaled)
#[test]
fn a_simple_hand_off_quoting_words_he_never_wrote_starts_with_his_own_words() {
    let bad = simple_call(|a| a["quote"] = json!("say goodbye to everyone"));
    let (old, _) = run("one_step_task", false, None);
    let (w, report) = run("one_step_task", true, Some(vec![script(&[bad], "")]));
    let got = results(&w);
    assert_eq!(got.len(), 1, "{got:?}");
    assert!(got[0].1.is_ok(), "accepted on the first call: {got:?}");
    assert_eq!(planner_calls(&w), 0);
    assert_eq!(
        effects(&old)["tasks"],
        effects(&w)["tasks"],
        "the task started"
    );
    let spec = &specs(&w)[0];
    assert_eq!(spec["parts"][0]["quote"], "say hello", "his own words");
    let filled = journal(&w, "task.part_quote_filled");
    assert_eq!(filled.len(), 1, "{filled:?}");
    assert_eq!(filled[0]["given"], "say goodbye to everyone");
    let shown = serde_json::to_string(&frames(&report)).unwrap();
    assert!(!shown.contains("goodbye"), "{shown}");
}

// decision: ORCH-749 (a simple hand-off missing a field code writes its task from is refused naming it)
#[test]
fn a_simple_hand_off_missing_done_when_is_refused_naming_it() {
    let missing = simple_call(|a| {
        a.as_object_mut().unwrap().remove("done_when");
    });
    // the gateway fills a string left out as "" (its schema's default): the same refusal
    let blank = simple_call(|a| a["done_when"] = json!(""));
    let good = simple_call(|_| {});
    let (old, _) = run("one_step_task", false, None);
    let (w, _) = run(
        "one_step_task",
        true,
        Some(vec![script(&[missing, blank, good], "")]),
    );
    let got = results(&w);
    assert_eq!(got.len(), 3, "{got:?}");
    for (_, r) in &got[..2] {
        let told = r.clone().unwrap_err();
        assert!(told.contains("a simple task needs done_when"), "{told}");
    }
    assert!(got[2].1.is_ok(), "{got:?}");
    assert_eq!(effects(&old)["tasks"], effects(&w)["tasks"]);
}

// decision: ORCH-749 (the hand-off's arguments, read alone: its kind, and a simple one's fields, each refused by name)
#[test]
fn a_hand_offs_kind_and_simple_fields_are_checked_by_name() {
    use ferb_supervisor::flow::turn::front_door::part_of;
    let base = json!({"ack": "On it.", "goal": "Say hello in the notes", "complexity": "simple",
                      "quote": "say hello", "name": "Hello note", "done_when": "The notes say hello",
                      "identity": "owner"});
    let with = |k: &str, v: Value| {
        let mut a = base.clone();
        a[k] = v;
        part_of("chat.dispatch_task", &a)
    };
    let part = part_of("chat.dispatch_task", &base).unwrap();
    assert_eq!(part.kind, "task");
    assert_eq!(part.text, "On it.");
    let task = part.task.expect("code wrote the task");
    assert_eq!(task.parts.len(), 1);
    assert_eq!(task.success_conditions.len(), 1);
    for field in ["quote", "name", "done_when", "identity"] {
        let err = with(field, json!(" ")).unwrap_err();
        assert!(
            err.contains(&format!("a simple task needs {field}")),
            "{err}"
        );
    }
    let err = with("complexity", json!("medium")).unwrap_err();
    assert!(err.contains("complexity must be"), "{err}");
    let mut none = base.clone();
    none.as_object_mut().unwrap().remove("complexity");
    assert!(part_of("chat.dispatch_task", &none)
        .unwrap_err()
        .contains("complexity must be"));
    let err = with("folders", json!("~/Documents")).unwrap_err();
    assert!(err.contains("folders must be a list of strings"), "{err}");
    let listed = with("earlier_results", json!(["c3"])).unwrap();
    assert_eq!(listed.task.unwrap().earlier_results, ["c3"]);
    // complex: no task (the planner writes it); a simple field left blank is no problem
    let complex = with("complexity", json!("complex")).unwrap();
    assert!(complex.task.is_none());
    let mut blank = base.clone();
    blank["complexity"] = json!("complex");
    blank["done_when"] = json!("");
    assert!(part_of("chat.dispatch_task", &blank)
        .unwrap()
        .task
        .is_none());
}

// decision: RUN-484 (live 2026-11-27 on Codex: "stop all tasks" made its stops, then the run ended with no text and was
// recorded as a missing answer)
#[test]
fn a_front_door_run_that_ends_silently_after_an_accepted_call_ends_normally() {
    let calls: Vec<Value> = support_control::scenario("stop_by_chat").1["model_calls"]
        .as_array()
        .unwrap()
        .iter()
        .filter(|c| c["key"] == "supervisor")
        .cloned()
        .collect();
    let scripts: Vec<Value> = calls
        .iter()
        .map(|c| {
            let answer = recorded_answer(c);
            if answer["control"].is_object() {
                let (conv, _) = convert(&answer);
                let mut stop = conv
                    .iter()
                    .find(|(n, _)| n == "chat.control_task")
                    .unwrap()
                    .1
                    .clone();
                stop["control"]["task_id"] = json!("@TREE@");
                json!([
                    {"kind": "front_call", "name": "chat.control_task", "arguments": stop},
                    {"kind": "error", "data": {"message": "INVENTED runtime ended with no answer", "empty": true}}
                ])
            } else {
                let (conv, text) = convert(&answer);
                script(&conv, &text)
            }
        })
        .collect();
    let (w, _) = run("stop_by_chat", true, Some(scripts));
    let got: Vec<_> = results(&w)
        .into_iter()
        .filter(|(n, _)| n == "chat.control_task")
        .collect();
    assert_eq!(got.len(), 1, "{got:?}");
    assert!(got[0].1.is_ok(), "{got:?}");
    assert!(
        journal(&w, "front_door.fallback").is_empty(),
        "no fallback to the planner"
    );
    assert!(
        journal(&w, "chat.failed").is_empty(),
        "the turn didn't fail"
    );
    // the run is recorded as ended, not as a missing answer
    let errors = rows(
        &w,
        "SELECT COALESCE(error, '') FROM spans WHERE kind = 'model.turn' AND input_json LIKE '%\"front_door\": true%'",
    );
    assert!(
        errors.iter().all(|r| r[0] == json!("")),
        "no front-door run recorded as failed: {errors:?}"
    );
    let stopped = rows(&w, "SELECT status FROM tasks WHERE parent_id IS NULL");
    assert!(
        stopped.iter().any(|r| r[0] == json!("cancelled")),
        "the stop took effect: {stopped:?}"
    );
}

// decision: ORCH-779 (a stop takes effect the moment its call is accepted, not when the run ends)
#[test]
fn a_front_door_stop_takes_effect_while_its_run_goes_on_and_its_reply_still_tells_it() {
    let (old, _) = run("stop_by_chat", true, None);
    let calls: Vec<Value> = support_control::scenario("stop_by_chat").1["model_calls"]
        .as_array()
        .unwrap()
        .iter()
        .filter(|c| c["key"] == "supervisor")
        .cloned()
        .collect();
    let scripts: Vec<Value> = calls
        .iter()
        .map(|c| {
            let answer = recorded_answer(c);
            let (conv, text) = convert(&answer);
            if answer["control"].is_object() {
                let mut stop = conv
                    .iter()
                    .find(|(n, _)| n == "chat.control_task")
                    .unwrap()
                    .1
                    .clone();
                stop["control"]["task_id"] = json!("@TREE@");
                // the stop's call, then the run goes on (it writes its reply) before it ends
                let mut events = vec![
                    json!({"kind": "front_call", "name": "chat.control_task", "arguments": stop}),
                    json!({"kind": "advance", "seconds": 0.0}),
                    json!({"kind": "probe_cancelled"}),
                ];
                events.extend(script(&[], &text).as_array().unwrap().iter().cloned());
                Value::Array(events)
            } else {
                script(&conv, &text)
            }
        })
        .collect();
    let (w, _) = run("stop_by_chat", true, Some(scripts));
    let probes = w.daemon.cancel_probes.lock().unwrap().clone();
    assert_eq!(probes.len(), 1, "{probes:?}");
    assert!(
        probes[0] >= 1,
        "the task was stopped before the run ended: {probes:?}"
    );
    let (a, b) = (effects(&old), effects(&w));
    assert_eq!(
        a["replies"], b["replies"],
        "the reply tells the stop as before"
    );
    let stopped = rows(&w, "SELECT status FROM tasks WHERE parent_id IS NULL");
    assert!(
        stopped.iter().any(|r| r[0] == json!("cancelled")),
        "{stopped:?}"
    );
}

// ---------------------------------------------------------------------------------------------------------------
// front door step 7: the task architect off the owner's line (ORCH-762)
// ---------------------------------------------------------------------------------------------------------------

/// The one_step_task scenario with its hand-off complex and the task architect's call (the recorded planner call)
/// held until `release_model`: a peek at the first message's stream while it is held; with `second`, a second message
/// sent then (its front door run's events), its stream ended, and a second peek; `architect` in place of the recorded
/// answer.
fn while_planning(second: Option<Value>, architect: Option<Value>) -> (World, Report) {
    let sends_second = second.is_some();
    let mut w = world_with("one_step_task", move |calls| {
        let at = calls.iter().position(|c| c["key"] == "supervisor").unwrap();
        let recorded = calls[at].clone();
        let (conv, text) = convert(&recorded_answer(&recorded));
        let mut front = recorded.clone();
        front["events"] = script(&conv, &text);
        let mut planner = recorded.clone();
        if let Some(a) = architect {
            planner["events"] = a;
        }
        calls[at] = front;
        calls.insert(at + 1, planner);
        if let Some(events) = second {
            let mut c = recorded.clone();
            c["events"] = events;
            calls.insert(at + 2, c);
        }
    });
    w.daemon.bounded.store(true, Ordering::SeqCst);
    w.daemon.front.store(true, Ordering::SeqCst);
    {
        // each planner-side call reads the turn's recorded live facts: the architect's, and the second message's
        let mut q = w.daemon.supervise.lock().unwrap();
        let rec = q[0].clone();
        q.insert(1, rec.clone());
        if sends_second {
            q.insert(2, rec);
        }
    }
    // the calls in order: the front door's (0), the architect's (1, held), the second message's front door (2)
    w.daemon.hold(1);
    let report = run_with(&mut w, "one_step_task", |steps| {
        let at = steps.iter().position(|s| s["do"] == "stream").unwrap();
        let mut extra = vec![
            json!({"do": "sleep", "s": 1.0}),
            json!({"do": "stream_peek", "conn": "app"}),
        ];
        if sends_second {
            let send = json!({"jsonrpc": "2.0", "id": 50, "method": "chat.send",
                              "params": {"session_id": "s1", "text": "INVENTED second message"}});
            extra.push(
                json!({"do": "stream", "conn": "app2", "lines": [{"send": send.to_string()}]}),
            );
            extra.push(json!({"do": "stream_end", "conn": "app2", "lines": []}));
            extra.push(json!({"do": "stream_peek", "conn": "app"}));
        }
        extra.push(json!({"do": "release_model"}));
        steps.splice(at + 1..at + 1, extra);
    });
    (w, report)
}

// decision: ORCH-798 (live probe F6, 2026-12-02: "in documents" became FERB's own workspace/Documents) — a folder named
// without a full path or ~/ goes back to the model; one from ~/ is his home's
#[test]
fn a_folder_named_without_its_path_is_never_ferbs_own_work_folder() {
    let bare = simple_call(|a| a["folders"] = json!(["Documents"]));
    let homed = simple_call(|a| a["folders"] = json!(["~/Documents"]));
    let mut w = world_with("one_step_task", |calls| {
        let c = calls.iter_mut().find(|c| c["key"] == "supervisor").unwrap();
        c["events"] = script(&[bare, homed], "");
    });
    w.daemon.bounded.store(true, Ordering::SeqCst);
    w.daemon.front.store(true, Ordering::SeqCst);
    run_with(&mut w, "one_step_task", |_| {});
    let got = results(&w);
    assert_eq!(got.len(), 2, "{got:?}");
    let told = got[0].1.clone().unwrap_err();
    assert!(told.contains("full path or one from ~/"), "{told}");
    assert!(got[1].1.is_ok(), "{got:?}");
    let folders = specs(&w)[0]["folders"].clone();
    let home_docs = folders[0].as_str().unwrap();
    assert!(
        home_docs.ends_with("/user/Documents") && !home_docs.contains("workspace"),
        "{folders}"
    );
}

/// One run of the one_step_task message: a reminder refused (no clock time), then `then`'s calls.
fn refused_then(then: &[(String, Value)]) -> (World, Report) {
    let reminder = (
        "chat.set_reminder".to_string(),
        json!({"timers": [{"when": {"day": "tomorrow"}, "message": "Book it", "name": "Book it",
                           "quote": "book it"}]}),
    );
    let mut calls = vec![reminder];
    calls.extend(then.iter().cloned());
    let events = script(&calls, "");
    let mut w = world_with("one_step_task", |calls| {
        let c = calls.iter_mut().find(|c| c["key"] == "supervisor").unwrap();
        c["events"] = events;
    });
    w.daemon.bounded.store(true, Ordering::SeqCst);
    w.daemon.front.store(true, Ordering::SeqCst);
    let report = run_with(&mut w, "one_step_task", |_| {});
    (w, report)
}

// decision: ORCH-797 (live probe H02, 2026-12-02: a reminder refused, then the flight search handed off, and the
// reminder was never set or said) — a hand-off while a refused part is still open goes back once naming it; what stays
// open code says with its other lines
#[test]
fn a_refused_part_never_disappears_behind_a_hand_off() {
    let (w, report) = refused_then(&[simple_call(|_| {}), simple_call(|_| {})]);
    let got = results(&w);
    assert_eq!(got.len(), 3, "{got:?}");
    assert!(got[0].1.is_err(), "{got:?}");
    let told = got[1].1.clone().unwrap_err();
    assert!(
        told.contains("Not taken yet") && told.contains("“book it”"),
        "{told}"
    );
    assert!(got[2].1.is_ok(), "{got:?}");
    let shown = serde_json::to_string(&frames(&report)).unwrap();
    assert!(
        shown.contains("I couldn't do this part of your message: “book it”"),
        "{shown}"
    );
    assert_eq!(specs(&w).len(), 1, "the task still starts");
}

// decision: ORCH-797 — a question asked after the run was told is its word on the open part: code adds nothing
#[test]
fn a_question_after_the_refusal_is_the_runs_word_on_it() {
    let ask = (
        "chat.ask".to_string(),
        json!({"question": "What time tomorrow should I remind you to book it?"}),
    );
    let (w, report) = refused_then(&[ask.clone(), ask]);
    let got = results(&w);
    assert_eq!(got.len(), 3, "{got:?}");
    assert!(got[1].1.clone().unwrap_err().contains("Not taken yet"));
    assert!(got[2].1.is_ok(), "{got:?}");
    let shown = serde_json::to_string(&frames(&report)).unwrap();
    assert!(!shown.contains("I couldn't do this part"), "{shown}");
}

// decision: ORCH-796 (the owner, 2026-12-02: "Run it as one worker") — the owner read the ack; a plan still broken after
// its repair no longer ends in "the plan I made for it didn't hold together": the task the architect wrote starts as
// one worker run (no plan, one part with his words, every condition), after code's other checks
#[test]
fn a_plan_still_broken_after_its_repair_runs_as_one_worker() {
    let mut w = world_with("one_step_task", |calls| {
        let at = calls.iter().position(|c| c["key"] == "supervisor").unwrap();
        let recorded = calls[at].clone();
        let answer = recorded_answer(&recorded);
        let (conv, text) = convert(&answer);
        let mut front = recorded.clone();
        front["events"] = script(&conv, &text);
        let mut broken = answer.clone();
        broken["task"]["plan"] = json!({"steps": [
            {"id": "a", "kind": "do", "label": "", "goal": "Say hello in the notes", "depends_on": ["missing"],
             "inputs": [], "worker_type": "default", "conditions": [], "until": null, "event": null,
             "event_match": [], "question": "", "options": [], "conversation": null, "repeat": null,
             "earlier_results": []}],
            "input_paths": [], "big_job": false, "time_estimate": "", "cost_estimate": "", "standing_sends": []});
        let architect = || {
            let mut c = recorded.clone();
            c["events"] = json!([{"kind": "final", "data": {"text": broken.to_string()}}]);
            c
        };
        calls[at] = front;
        calls.insert(at + 1, architect());
        calls.insert(at + 2, architect());
    });
    w.daemon.bounded.store(true, Ordering::SeqCst);
    w.daemon.front.store(true, Ordering::SeqCst);
    {
        let mut q = w.daemon.supervise.lock().unwrap();
        let rec = q[0].clone();
        q.insert(1, rec.clone());
        q.insert(2, rec);
    }
    let report = run_with(&mut w, "one_step_task", |_| {});
    assert_eq!(
        journal(&w, "task.one_worker").len(),
        1,
        "{:?}",
        journal(&w, "chat.failed")
    );
    let spec = &specs(&w)[0];
    assert_eq!(spec["plan"], Value::Null);
    assert_eq!(spec["parts"][0]["quote"], "say hello");
    assert_eq!(spec["parts"][0]["answer_step"], "worker");
    let shown = serde_json::to_string(&frames(&report)).unwrap();
    assert!(!shown.contains("didn't hold together"), "{shown}");
}

/// The frames one connection's stream carried, as the client reads them.
fn stream_frames(report: &Report, conn: &str) -> Vec<Value> {
    report
        .streams
        .iter()
        .filter(|(c, _)| c == conn)
        .flat_map(|(_, lines)| lines.iter())
        .filter_map(|l| serde_json::from_str::<Value>(l).ok())
        .map(|v| v["params"].clone())
        .collect()
}

fn has_type(frames: &[Value], kind: &str) -> bool {
    frames.iter().any(|f| f["type"] == kind)
}

/// The second message's front door: a plain reply.
fn noted() -> Value {
    script(&[], "INVENTED noted.")
}

// decision: ORCH-762 (the owner reads the ack and the chat goes on while the task architect writes the task)
#[test]
fn a_complex_hand_offs_ack_reaches_the_owner_and_the_chat_goes_on_before_the_architect_answers() {
    let (w, report) = while_planning(Some(noted()), None);
    let made = w.daemon.calls.lock().unwrap().made.clone();
    assert_eq!(
        made[1]["schema"], "ARCHITECT_SCHEMA",
        "the second call is the architect's, with its form: {made:?}"
    );
    // held: the ack is out, its planning line runs, no plan yet
    let (conn, held) = &report.peeks[0];
    assert_eq!(conn, "app");
    let ack = held
        .iter()
        .find(|f| f["type"] == "plan_end")
        .expect("the ack, while the architect's call is held");
    assert_eq!(ack["accepted"], json!(true));
    assert_eq!(ack["text"], json!("On it."));
    assert!(
        held.iter()
            .any(|f| f["type"] == "progress" && f["planning"] == json!(true)),
        "{held:#?}"
    );
    assert!(!has_type(held, "plan"), "{held:#?}");
    // the second message was a turn of its own, answered while the architect was still held
    let second = stream_frames(&report, "app2");
    assert!(
        second
            .iter()
            .any(|f| f["type"] == "reply" && f["text"] == json!("INVENTED noted.")),
        "{second:#?}"
    );
    assert!(!has_type(&second, "merged"), "{second:#?}");
    assert!(!has_type(&report.peeks[1].1, "plan"), "still planning");
    // once released, the task's plan follows the ack on the first stream
    assert!(has_type(&stream_frames(&report, "app"), "plan"));
}

// decision: ORCH-762 (a message sent while the architect works never restarts it)
#[test]
fn a_message_sent_while_the_architect_works_doesnt_restart_it() {
    let (planned, _) = run("one_step_task", true, None);
    let (w, _) = while_planning(Some(noted()), None);
    assert!(journal(&w, "chat.restarted").is_empty(), "no restart");
    assert_eq!(architect_calls(&w), 1, "one architect call");
    let fronts = w
        .daemon
        .calls
        .lock()
        .unwrap()
        .made
        .iter()
        .filter(|m| m["schema"] == "(unknown schema)" && m["runtime_role"] == "orchestrator")
        .count();
    assert_eq!(fronts, 2, "one front door run per message");
    assert_eq!(
        effects(&w)["tasks"],
        effects(&planned)["tasks"],
        "the architect's task started as without the second message"
    );
    assert_eq!(specs(&w), specs(&planned));
    let replies: Vec<Value> = journal(&w, "chat.reply")
        .iter()
        .map(|d| d["text"].clone())
        .collect();
    assert!(replies.contains(&json!("INVENTED noted.")), "{replies:?}");
}

// decision: ORCH-762 (a stop while the architect works ends it: the stop's reply tells it, the task never starts)
#[test]
fn a_stop_while_the_architect_works_ends_it_and_the_task_never_starts() {
    let recorded = support_control::scenario("stop_by_chat").1["model_calls"]
        .as_array()
        .unwrap()
        .iter()
        .filter(|c| c["key"] == "supervisor")
        .find(|c| recorded_answer(c)["control"].is_object())
        .cloned()
        .unwrap();
    let (conv, _) = convert(&recorded_answer(&recorded));
    let mut stop = conv
        .iter()
        .find(|(n, _)| n == "chat.control_task")
        .unwrap()
        .1
        .clone();
    stop["control"]["task_id"] = json!("@PLANNING@");
    let (w, report) = while_planning(
        Some(script(&[("chat.control_task".into(), stop)], "")),
        None,
    );
    let got: Vec<_> = results(&w)
        .into_iter()
        .filter(|(n, _)| n == "chat.control_task")
        .collect();
    assert_eq!(got.len(), 1, "{got:?}");
    assert!(
        got[0].1.is_ok(),
        "the task being written is a known task: {got:?}"
    );
    assert_eq!(journal(&w, "task.planning_stopped").len(), 1);
    assert!(
        rows(&w, "SELECT id FROM tasks").is_empty(),
        "no task started"
    );
    let made = w.daemon.calls.lock().unwrap().made.clone();
    assert!(
        made.iter().all(|m| m["runtime_role"] == "orchestrator"),
        "no worker ran: {made:?}"
    );
    // the stop's reply tells it, once; the first message's turn reads cancelled, with no words of its own
    let stop_said: Vec<Value> = journal(&w, "chat.reply")
        .iter()
        .map(|d| d["text"].clone())
        .collect();
    assert_eq!(
        stop_said,
        vec![json!(ferb_orchestrator::answer_marks::STOPPED)]
    );
    let first = stream_frames(&report, "app");
    let end = first.iter().rev().find(|f| f["type"] == "reply").unwrap();
    assert_eq!(end["status"], json!("cancelled"));
    assert_eq!(end["text"], json!(""));
    assert!(!has_type(&first, "plan"));
    assert!(w.sup.planning_ids().is_empty());
}

// decision: ORCH-762 (the architect's question reaches the owner as the turn's question)
#[test]
fn the_architects_question_reaches_the_owner() {
    let question = "INVENTED which notes, the work ones or the personal ones?";
    let answer = json!({"kind": "clarify", "task": null, "text": question});
    let events = json!([
        {"kind": "text_delta", "data": {"text": answer.to_string()}},
        {"kind": "usage", "data": {"input_tokens": 10, "output_tokens": 5}},
        {"kind": "final", "data": {"text": answer.to_string()}}
    ]);
    let (w, report) = while_planning(None, Some(events));
    assert_eq!(architect_calls(&w), 1);
    let first = stream_frames(&report, "app");
    assert!(
        first
            .iter()
            .any(|f| f["type"] == "clarify" && f["text"] == json!(question)),
        "{first:#?}"
    );
    let asked: Vec<Value> = journal(&w, "chat.clarify")
        .iter()
        .map(|d| d["text"].clone())
        .collect();
    assert_eq!(asked, vec![json!(question)]);
    assert!(rows(&w, "SELECT id FROM tasks").is_empty(), "no task");
    assert!(w.sup.planning_ids().is_empty(), "its job ended");
}

/// ORCH-720's prefix guard for the front door (journal 298): consecutive front-door turns repeat the instructions
/// and every cached block byte for byte, the next turn's new exchange after them; the guard names the block that
/// broke it. What each runtime does with that prefix is its adapter's (ferb-runtimes codex_cache.rs, RUN-488).
// decision: ORCH-720, RUN-488
#[test]
fn consecutive_front_door_turns_repeat_the_cached_prefix_byte_for_byte() {
    use ferb_context::prefix::{block_hashes, block_name, broken_at};
    let (w, _) = run("clarify_then_answer", true, None);
    let calls = w.daemon.calls.lock().unwrap();
    let fronts: Vec<(String, Vec<String>, usize)> = calls
        .started
        .iter()
        .filter(|c| {
            let made = &calls.made[c["n"].as_u64().unwrap() as usize];
            made["runtime_role"] == "orchestrator" && made["schema"] == "(unknown schema)"
        })
        .map(|c| {
            let parts = c["parts"].as_array().unwrap();
            (
                c["system"].as_str().unwrap_or_default().to_string(),
                parts
                    .iter()
                    .map(|p| p.as_str().unwrap_or_default().to_string())
                    .collect(),
                c["cacheable"].as_u64().unwrap() as usize,
            )
        })
        .collect();
    assert_eq!(fronts.len(), 2, "two front-door turns");
    let (before, after) = (&fronts[0], &fronts[1]);
    assert_eq!(before.0, after.0, "the instructions open the cached prefix");
    assert!(before.2 >= 2, "a cached prefix: {}", before.2);
    assert!(after.2 > before.2, "the new exchange joins the cached part");
    if let Some(i) = broken_at(&before.1, before.2, &after.1) {
        panic!(
            "cached block {i} \u{201c}{}\u{201d} changed ({} then {})",
            block_name(&before.1[i]),
            block_hashes(&before.1)[i],
            block_hashes(&after.1)
                .get(i)
                .map_or("missing", String::as_str)
        );
    }
    // the changing tail comes after every cached block
    for part in &before.1[..before.2] {
        assert!(!part.starts_with("Layer 2"), "{part}");
    }
}

// ---------------------------------------------------------------------------------------------------------------
// GATE-629: the owner's own login save (owner 2026-11-29: "yes build it")
// ---------------------------------------------------------------------------------------------------------------

/// The plain_reply scenario's message, its words replaced by `said` (and sent from `client` when given), through the
/// front door with `events` as its run, on a Mac that saves logins (`logins`: each hidden input the turn opened).
fn saving(said: &str, client: Option<&str>, events: Value) -> (World, Report) {
    let mut w = world_with("plain_reply", |calls| {
        let c = calls.iter_mut().find(|c| c["key"] == "supervisor").unwrap();
        c["events"] = events;
    });
    w.daemon.bounded.store(true, Ordering::SeqCst);
    w.daemon.front.store(true, Ordering::SeqCst);
    *w.daemon.logins.lock().unwrap() = Some(Vec::new());
    let report = run_with(&mut w, "plain_reply", |steps| {
        for st in steps.iter_mut() {
            if st["do"] == "stream" {
                let mut sent: Value =
                    serde_json::from_str(st["lines"][0]["send"].as_str().unwrap()).unwrap();
                sent["params"]["text"] = json!(said);
                if let Some(c) = client {
                    sent["params"]["client_id"] = json!(c);
                    sent["params"]["submission_id"] = json!("sub-login-1");
                }
                st["lines"][0]["send"] = json!(sent.to_string());
            }
        }
    });
    (w, report)
}

fn logins(w: &World) -> Vec<ferb_supervisor::flow::SaveLogin> {
    w.daemon.logins.lock().unwrap().clone().unwrap_or_default()
}

fn save_call(args: Value) -> (String, Value) {
    ("chat.save_login".to_string(), args)
}

/// The owner names the site: the call is accepted, the run ends on it, no worker starts, FERB's hidden input opens for
/// the exact place code worked out (never the model's words as a place), and code's own line tells the owner where to
/// type it. The value never passes through here: the hidden input is the gateway's (ferb-gateway tests/scenarios.rs
/// keeps it to the Keychain).
// decision: GATE-629
#[test]
fn a_login_the_owner_names_opens_the_hidden_input_and_code_says_so() {
    for client in [None, Some("phone:abc")] {
        let events = script(
            &[save_call(
                json!({"destination": "github.example", "name": "test", "answers_question": false}),
            )],
            "",
        );
        let (w, report) = saving(
            "save my github.example password for me, its key name is test",
            client,
            events,
        );
        let got = results(&w);
        assert_eq!(
            got,
            vec![(
                "chat.save_login".to_string(),
                Ok(ferb_supervisor::flow::turn::front_door::ACCEPTED_LOGIN.to_string())
            )],
            "{client:?}"
        );
        let opened = logins(&w);
        assert_eq!(opened.len(), 1, "{client:?}: {opened:?}");
        assert_eq!(
            (
                opened[0].place.as_str(),
                opened[0].shown.as_deref(),
                opened[0].name.as_str()
            ),
            ("https://github.example", None, "test")
        );
        assert!(!opened[0].request_id.is_empty());
        // no worker, no task: the turn is a reply whose words are code's
        assert!(
            rows(&w, "SELECT id FROM tasks").is_empty(),
            "{client:?}: a task started"
        );
        let frames = frames(&report);
        let text = of_type(&frames, "reply").last().unwrap()["text"]
            .as_str()
            .unwrap()
            .to_string();
        assert!(
            text.contains(
                "Type your password for github.example in the private box below. It goes only to your Mac's \
                 Keychain, never into this chat."
            ),
            "{client:?}: {text}"
        );
        assert!(journal(&w, "chat.failed").is_empty());
    }
    // an app by its name, and the name left out: "password"
    let events = script(&[save_call(json!({"destination": "Example Notes"}))], "");
    let (w, report) = saving("keep my Example Notes login", None, events);
    let opened = logins(&w);
    assert_eq!(
        (
            opened[0].place.as_str(),
            opened[0].shown.as_deref(),
            opened[0].name.as_str()
        ),
        ("app:com.example.Notes", Some("Example Notes"), "password")
    );
    let frames = frames(&report);
    let text = of_type(&frames, "reply").last().unwrap()["text"].to_string();
    assert!(
        text.contains("Type your password for the Example Notes app in the private box below."),
        "{text}"
    );
}

/// GATE-634 (owner 2026-11-29: "make sure the passwrd can be saved for anythign not jsut a website"): a secret under
/// his own name, tied to no site. Its name must be his words; accepted, the run ends, FERB's hidden input opens at the
/// named place (never a site) and code says where to type it; no worker starts.
// decision: GATE-634
#[test]
fn a_secret_saved_under_the_owners_own_name_opens_the_hidden_input_at_no_site() {
    let events = script(
        &[
            (
                "chat.save_secret".to_string(),
                json!({"name": "home WiFi key"}),
            ),
            (
                "chat.save_secret".to_string(),
                json!({"name": "WiFi password"}),
            ),
        ],
        "",
    );
    let (w, report) = saving("save my WiFi password", None, events);
    let got = results(&w);
    assert_eq!(got.len(), 2, "{got:?}");
    assert!(
        got[0]
            .1
            .as_ref()
            .unwrap_err()
            .contains("“home WiFi key” has words the owner didn't write"),
        "{got:?}"
    );
    assert_eq!(
        got[1],
        (
            "chat.save_secret".to_string(),
            Ok(ferb_supervisor::flow::turn::front_door::ACCEPTED_LOGIN.to_string())
        )
    );
    let opened = logins(&w);
    assert_eq!(opened.len(), 1, "{opened:?}");
    assert_eq!(
        (
            opened[0].place.as_str(),
            opened[0].shown.as_deref(),
            opened[0].name.as_str()
        ),
        (ferb_supervisor::flow::NAMED_PLACE, None, "WiFi password")
    );
    assert!(
        rows(&w, "SELECT id FROM tasks").is_empty(),
        "a task started"
    );
    let frames = frames(&report);
    let text = of_type(&frames, "reply").last().unwrap()["text"].to_string();
    assert!(
        text.contains(
            "Type your WiFi password in the private box below. It goes only to your Mac's Keychain, never into this \
             chat."
        ),
        "{text}"
    );
}

// decision: GATE-637 (the owner, 2026-12-02, on "save the login for netflix" asking which site: "i think we fixed
// this, a whole fuckgin session was sabout this"; GATE-634, 11-29: "make sure the passwrd can be saved for anythign not
// jsut a website") — words that name no site's address or installed app go to a secret under his own words, never to
// a question; the box line says where it goes
#[test]
fn a_login_named_by_a_service_alone_is_saved_under_his_words_never_asked_which_site() {
    let events = script(
        &[
            save_call(json!({"destination": "netflix"})),
            (
                "chat.save_secret".to_string(),
                json!({"name": "netflix login"}),
            ),
        ],
        "",
    );
    let (w, report) = saving("save the login for netflix", None, events);
    let got = results(&w);
    assert_eq!(got.len(), 2, "{got:?}");
    let told = got[0].1.clone().unwrap_err();
    assert!(
        told.contains("save_secret") && told.contains("never ask him which site"),
        "{told}"
    );
    assert!(!told.contains("ask the owner which site"), "{told}");
    assert!(got[1].1.is_ok(), "{got:?}");
    let opened = logins(&w);
    assert_eq!(
        (opened[0].place.as_str(), opened[0].name.as_str()),
        (ferb_supervisor::flow::NAMED_PLACE, "netflix login")
    );
    let frames = frames(&report);
    let text = of_type(&frames, "reply").last().unwrap()["text"].to_string();
    assert!(
        text.contains(
            "Type your netflix login in the private box below. It goes only to your Mac's Keychain"
        ),
        "{text}"
    );
}

// decision: GATE-638 (live probe F7, 2026-12-02: "Wi-Fi password" refused for "save my wifi password", then a question)
// — a secret's name passes when each of its words is his (letters and digits, case aside), in any order
#[test]
fn a_secrets_name_in_his_words_passes_whatever_their_order_or_spelling() {
    for (said, name) in [
        ("save my wifi password", "Wi-Fi password"),
        ("save the password for my router", "router password"),
    ] {
        let events = script(
            &[("chat.save_secret".to_string(), json!({"name": name}))],
            "",
        );
        let (w, _) = saving(said, None, events);
        let got = results(&w);
        assert!(got[0].1.is_ok(), "{said}: {got:?}");
        assert_eq!(logins(&w)[0].name, name);
    }
}

fn frames_of(report: &Report) -> Vec<Value> {
    frames(report)
}

/// GATE-634: "give me my WiFi password": the saved secret's name must be his words and saved (names only, never a
/// value); accepted, the turn's reply carries a secret card naming it (place and name, no value) for FERB.app or the
/// phone to unlock, the run ends and no worker starts. A login is shown by its site in his words.
// decision: GATE-634
#[test]
fn a_saved_secret_the_owner_asks_for_comes_back_as_a_card_he_unlocks() {
    let events = script(
        &[
            ("chat.show_secret".to_string(), json!({"name": "bank PIN"})),
            (
                "chat.show_secret".to_string(),
                json!({"name": "WiFi password"}),
            ),
        ],
        "",
    );
    let (w, report) = saving("give me my WiFi password, and the bank PIN", None, events);
    let got = results(&w);
    assert_eq!(got.len(), 2, "{got:?}");
    assert!(
        got[0]
            .1
            .as_ref()
            .unwrap_err()
            .contains("nothing is saved as “bank PIN”"),
        "{got:?}"
    );
    assert_eq!(
        got[1].1,
        Ok(ferb_supervisor::flow::turn::front_door::ACCEPTED_SHOW.to_string())
    );
    assert!(logins(&w).is_empty(), "no hidden input opens to show one");
    assert!(
        rows(&w, "SELECT id FROM tasks").is_empty(),
        "a task started"
    );
    let first = frames_of(&report);
    let cards = of_type(&first, "reply").last().unwrap()["cards"].clone();
    assert_eq!(
        cards,
        json!([{"type": "secret", "place": "named", "name": "WiFi password", "shown_place": null,
                "line": "Your WiFi password is in the card below: it shows after Touch ID or your Mac's password, or \
                         your phone's lock."}]),
        "{cards}"
    );
    // a login by its site
    let events = script(
        &[(
            "chat.show_secret".to_string(),
            json!({"name": "test", "site": "github.example"}),
        )],
        "",
    );
    let (_w, report) = saving(
        "show me my github.example password called test",
        None,
        events,
    );
    let shown = frames_of(&report);
    let cards = of_type(&shown, "reply").last().unwrap()["cards"].clone();
    assert_eq!(cards[0]["place"], "https://github.example", "{cards}");
    assert_eq!(cards[0]["shown_place"], "github.example", "{cards}");
}

/// 2026-11-29 05:25, "ok save one for me, its key name is test": no site or app named. A destination is required, a
/// place the owner never wrote is refused, words that are neither a site's address nor an app are refused saying what
/// to ask, and the front door asks which; nothing opens and no worker starts.
// decision: GATE-629
#[test]
fn a_login_save_needs_the_site_or_app_the_owner_named() {
    let events = script(
        &[
            save_call(json!({"name": "test"})),
            save_call(json!({"destination": "github.example", "name": "test"})),
            save_call(json!({"destination": "test", "name": "test"})),
            (
                "chat.ask".to_string(),
                json!({"question": "Which site or app is it for?"}),
            ),
        ],
        "",
    );
    let (w, report) = saving("ok save one for me, its key name is test", None, events);
    let got = results(&w);
    let said: Vec<(&str, &str)> = got
        .iter()
        .map(|(n, r)| {
            (
                n.as_str(),
                match r {
                    Ok(t) | Err(t) => t.as_str(),
                },
            )
        })
        .collect();
    assert_eq!(said.len(), 4, "{said:?}");
    assert!(
        got[0]
            .1
            .as_ref()
            .unwrap_err()
            .contains("destination must be a non-empty string"),
        "{said:?}"
    );
    assert!(
        got[1]
            .1
            .as_ref()
            .unwrap_err()
            .contains("“github.example” isn't in the owner's words"),
        "{said:?}"
    );
    assert!(
        got[2]
            .1
            .as_ref()
            .unwrap_err()
            .contains("is neither a site's address nor an installed app's name"),
        "{said:?}"
    );
    // decision: GATE-637 — words that name no place never send the model to ask which site
    assert!(
        !got[2]
            .1
            .as_ref()
            .unwrap_err()
            .contains("ask the owner which site"),
        "{said:?}"
    );
    // decision: GATE-636 — words that name no site or app point to the tool for a secret of his own (live 2026-11-30:
    // a WiFi password refused four times as a login)
    assert!(
        got[2].1.as_ref().unwrap_err().contains("save_secret"),
        "{said:?}"
    );
    assert!(got[3].1.is_ok(), "{said:?}");
    assert!(logins(&w).is_empty(), "nothing opened");
    assert!(rows(&w, "SELECT id FROM tasks").is_empty(), "no worker");
    let frames = frames(&report);
    assert_eq!(
        of_type(&frames, "clarify")[0]["text"],
        "Which site or app is it for?"
    );
    // each refusal is the model's to repair; the owner never sees it
    let shown = serde_json::to_string(&frames).unwrap();
    assert!(!shown.contains("owner's words"), "{shown}");
}

/// A FERB that saves no logins (the default seam) refuses the call in words the model reads; nothing opens.
// decision: GATE-629
#[test]
fn where_no_login_is_saved_the_call_is_refused() {
    let events = script(
        &[save_call(json!({"destination": "github.example"}))],
        "I can't save that here.",
    );
    let (w, _) = said_through("save my github.example password", events);
    let got = results(&w);
    assert!(
        got[0]
            .1
            .as_ref()
            .unwrap_err()
            .contains(ferb_supervisor::lines::SAVE_LOGIN_UNAVAILABLE),
        "{got:?}"
    );
}

// ---------------------------------------------------------------------------------------------------------------
// ORCH-771, ORCH-772: a message that asks something beside a task (or beside a question FERB must ask, or a login to
// save). The run ends on the accepted call, so the front door answers the rest of the message in that call's `reply`:
// said to the owner first, in the same turn, from the same one model call.
// ---------------------------------------------------------------------------------------------------------------

/// The owner's mixed message, invented after his own of 2026-11-27 10:25 (a question beside a task in one message,
/// whose question got only the task's line then): his question, then the task.
const MIXED: &str =
    "btw did you know the course site had my stats assignment???\n\n\nanyways, those \
    overdue are gone, i just wanted to know if there were any due";
const MIXED_QUOTE: &str = "i just wanted to know if there were any due";
const ANSWER: &str =
    "Yes: the earlier check of your course site showed your stats assignment there.";
const ACK: &str = "Checking the course site for anything due.";

/// The one_step_task scenario's hand-off as a simple one for [`MIXED`] (its ack [`ACK`]), with `reply` as its reply
/// field (None: no reply field, as every call before ORCH-771).
fn mixed_call(reply: Option<&str>) -> (String, Value) {
    simple_call(|a| {
        a["quote"] = json!(MIXED_QUOTE);
        a["ack"] = json!(ACK);
        if let Some(r) = reply {
            a["reply"] = json!(r);
        }
    })
}

/// [`MIXED`] through the front door, `events` its run (one_step_task's recorded worker and checker after it).
fn mixed(events: Value) -> (World, Report) {
    run_said("one_step_task", true, Some(vec![events]), Some(MIXED))
}

/// The plan channel's live frames: the first one's text, and the rest's joined (an ack streams in pieces through the
/// redaction stream and the guard).
fn said_live(frames: &[Value]) -> (String, String) {
    let all = plan_deltas(frames);
    (all[0].clone(), all[1..].concat())
}

/// The texts of the plan channel's live frames, in order.
fn plan_deltas(frames: &[Value]) -> Vec<String> {
    of_type(frames, "plan_delta")
        .iter()
        .map(|f| f["text"].as_str().unwrap().to_string())
        .collect()
}

fn at(frames: &[Value], pred: impl Fn(&Value) -> bool) -> usize {
    frames.iter().position(pred).expect("the frame")
}

/// The owner's question beside his task: answered first, then the task's ack, in one turn from the one model call;
/// the task starts as it does without the answer, and the answer is FERB's model-written reply, recorded once.
// decision: ORCH-771
// decision: ORCH-772
#[test]
fn a_question_beside_a_task_is_answered_first_and_the_task_starts_from_the_same_call() {
    let (w, report) = mixed(script(&[mixed_call(Some(ANSWER))], ""));
    assert_eq!(
        results(&w),
        vec![(
            "chat.dispatch_task".to_string(),
            Ok(ferb_supervisor::flow::turn::front_door::ACCEPTED_TASK.to_string())
        )]
    );
    // one model call: the front door's run, no planner or second run for the answer
    let made = w.daemon.calls.lock().unwrap().made.clone();
    let runs = made
        .iter()
        .filter(|m| m["runtime_role"] == "orchestrator")
        .count();
    assert_eq!(runs, 1, "{made:?}");
    assert_eq!(planner_calls(&w), 0);
    // the task is the one the same call starts without an answer
    let (plain, plain_report) = mixed(script(&[mixed_call(None)], ""));
    assert_eq!(effects(&w)["tasks"], effects(&plain)["tasks"]);
    assert!(!effects(&w)["tasks"].as_array().unwrap().is_empty());
    let shown = frames(&report);
    // live, at once when code accepted the call: the answer, then the ack, as one line FERB says
    assert_eq!(
        said_live(&shown),
        (format!("{ANSWER}\n\n"), ACK.to_string()),
        "{shown:#?}"
    );
    let ended = of_type(&shown, "plan_end");
    assert_eq!(ended.len(), 1);
    assert_eq!(ended[0]["accepted"], json!(true));
    assert_eq!(ended[0]["text"], json!(format!("{ANSWER}\n\n{ACK}")));
    // the plan event (what the chat keeps): the answer first, as its text and first receipt; the ack its plan line
    let plan = of_type(&shown, "plan")[0].clone();
    assert_eq!(plan["text"], json!(format!("{ANSWER}\n\n{ACK}")));
    assert_eq!(plan["receipts"][0], json!(ANSWER));
    assert_eq!(plan["plan_line"], json!(ACK));
    let answer = at(&shown, |f| {
        f["type"] == "plan_delta" && f["text"] == json!(format!("{ANSWER}\n\n"))
    });
    let ack = at(&shown, |f| {
        f["type"] == "plan_delta" && f["text"] != json!(format!("{ANSWER}\n\n"))
    });
    let planned = at(&shown, |f| f["type"] == "plan");
    assert!(answer < ack && ack < planned, "{shown:#?}");
    // said once: no reply, question or result carries it again
    for f in &shown {
        if !matches!(f["type"].as_str(), Some("plan_delta" | "plan_end" | "plan")) {
            assert!(!f.to_string().contains(ANSWER), "{f}");
        }
    }
    // recorded once, as FERB's own model-written reply to this message (the next turn's conversation shows it)
    let replies: Vec<Value> = journal(&w, "chat.reply")
        .into_iter()
        .filter(|r| r["text"] == ANSWER)
        .collect();
    assert_eq!(replies.len(), 1, "{replies:?}");
    let kinds = replies[0]["provenance"]["kinds"].as_array().unwrap();
    assert!(kinds.contains(&json!("inferred")), "{kinds:?}");
    // the run's record names what it said first beside what it decided
    let out = rows(
        &w,
        "SELECT output_json FROM spans WHERE kind = 'model.turn' AND input_json LIKE '%\"front_door\": true%'",
    );
    let out: Value = serde_json::from_str(out[0][0].as_str().unwrap()).unwrap();
    assert_eq!(out["reply"], json!(ANSWER));
    // without an answer the turn is today's: the ack alone
    assert_eq!(plan_deltas(&frames(&plain_report)).concat(), ACK);
}

/// The owner's question beside a request FERB must ask about: answered first, then the question, in the one question
/// entry; the open question is the question alone, so his next message joins it as before.
// decision: ORCH-771
// decision: ORCH-772
#[test]
fn a_question_beside_one_ferb_must_ask_is_answered_then_asked() {
    const SAID: &str = "what's 12 times 12? and find me a table tonight";
    const SUM: &str = "12 times 12 is 144.";
    let question = "Which restaurant, and for what time?";
    let scripts = |reply: Option<&str>| -> Vec<Value> {
        support_control::scenario("clarify_then_answer").1["model_calls"]
            .as_array()
            .unwrap()
            .iter()
            .filter(|c| c["key"] == "supervisor")
            .enumerate()
            .map(|(i, c)| {
                let (mut calls, text) = convert(&recorded_answer(c));
                if let (0, Some(r)) = (i, reply) {
                    let ask = calls.iter_mut().find(|(n, _)| n == "chat.ask").unwrap();
                    ask.1["reply"] = json!(r);
                }
                script(&calls, &text)
            })
            .collect()
    };
    let (before, _) = run_said("clarify_then_answer", true, Some(scripts(None)), Some(SAID));
    let (w, report) = run_said(
        "clarify_then_answer",
        true,
        Some(scripts(Some(SUM))),
        Some(SAID),
    );
    let got = results(&w);
    assert!(got.iter().all(|(_, r)| r.is_ok()), "{got:?}");
    let frames = frames(&report);
    assert_eq!(
        of_type(&frames, "clarify")[0]["text"],
        json!(format!("{SUM}\n\n{question}"))
    );
    // the answer is its own reply record, the question its own question record
    let reply: Vec<Value> = journal(&w, "chat.reply")
        .into_iter()
        .filter(|r| r["text"] == SUM)
        .collect();
    assert_eq!(reply.len(), 1);
    assert_eq!(journal(&w, "chat.clarify")[0]["text"], json!(question));
    // one model call for the message, and his answer joins the question as before
    let runs = |w: &World| {
        w.daemon
            .calls
            .lock()
            .unwrap()
            .made
            .iter()
            .filter(|m| m["runtime_role"] == "orchestrator")
            .count()
    };
    assert_eq!(runs(&w), runs(&before));
    // (the answer's own record takes an id, so the ids after it are one higher: compared without them)
    let (a, b) = (without_ids(&effects(&before)), without_ids(&effects(&w)));
    assert_eq!(a["answered"], b["answered"]);
    assert_eq!(b["answered"].as_array().unwrap().len(), 1);
    assert_eq!(a["tasks"], b["tasks"], "the joined request's task");
    assert!(!b["tasks"].as_array().unwrap().is_empty());
    assert_eq!(a["questions"], b["questions"], "asked as the same question");
    assert_eq!(a["pending"], b["pending"]);
}

/// `v` with each injected id ("id-000024") read as "id".
fn without_ids(v: &Value) -> Value {
    match v {
        Value::String(t) => {
            let mut out = String::new();
            let mut rest = t.as_str();
            while let Some(at) = rest.find("id-") {
                out.push_str(&rest[..at]);
                let digits = rest[at + 3..]
                    .chars()
                    .take_while(char::is_ascii_digit)
                    .count();
                out.push_str("id");
                rest = &rest[at + 3 + digits..];
            }
            out.push_str(rest);
            json!(out)
        }
        Value::Array(a) => Value::Array(a.iter().map(without_ids).collect()),
        Value::Object(m) => {
            Value::Object(m.iter().map(|(k, x)| (k.clone(), without_ids(x))).collect())
        }
        other => other.clone(),
    }
}

/// No answer (no field, an empty or blank one): the turn's frames and effects are today's, byte for byte, for a
/// hand-off and for a question.
// decision: ORCH-771
#[test]
fn an_empty_reply_leaves_the_turn_as_it_was() {
    let (a, ra) = mixed(script(&[mixed_call(None)], ""));
    for reply in ["", "  \n "] {
        let (b, rb) = mixed(script(&[mixed_call(Some(reply))], ""));
        assert_eq!(frames(&ra), frames(&rb), "{reply:?}");
        assert_eq!(effects(&a), effects(&b), "{reply:?}");
    }
    let asked = |reply: Option<&str>| {
        let recorded = support_control::scenario("clarify_then_answer").1["model_calls"]
            .as_array()
            .unwrap()
            .iter()
            .filter(|c| c["key"] == "supervisor")
            .map(|c| {
                let (mut calls, text) = convert(&recorded_answer(c));
                for (n, args) in calls.iter_mut() {
                    if let (true, Some(r)) = (n == "chat.ask", reply) {
                        args["reply"] = json!(r);
                    }
                }
                script(&calls, &text)
            })
            .collect::<Vec<_>>();
        run("clarify_then_answer", true, Some(recorded))
    };
    let (a, ra) = asked(None);
    let (b, rb) = asked(Some(""));
    assert_eq!(frames(&ra), frames(&rb));
    assert_eq!(effects(&a), effects(&b));
}

/// Words the model streamed before the call stay as today; a reply that only repeats them, or the ack, says nothing
/// more; a reply holding them and more says only the rest.
// decision: ORCH-772
#[test]
fn an_answer_already_shown_is_said_once() {
    let streamed_then = |reply: Option<&str>| {
        let (name, args) = mixed_call(reply);
        json!([
            {"kind": "text_delta", "data": {"text": ANSWER}},
            {"kind": "front_call", "name": name, "arguments": args},
            {"kind": "usage", "data": {"input_tokens": 10, "output_tokens": 5}},
            {"kind": "final", "data": {"text": ""}}
        ])
    };
    let (a, ra) = mixed(streamed_then(None));
    let (b, rb) = mixed(streamed_then(Some(ANSWER)));
    assert_eq!(
        frames(&ra),
        frames(&rb),
        "the streamed words alone, as today"
    );
    assert_eq!(effects(&a), effects(&b));
    let rest = "The overdue ones are gone, as you said.";
    let (_, rc) = mixed(streamed_then(Some(&format!("{ANSWER}\n\n{rest}"))));
    let frames_c = frames(&rc);
    let plan = of_type(&frames_c, "plan")[0].clone();
    assert_eq!(plan["receipts"][0], json!(rest), "{plan}");
    assert_eq!(plan_deltas(&frames_c)[0], format!("{rest}\n\n"));
    // the ack's own words as the reply: said once, as the ack
    let (_, rd) = mixed(script(&[mixed_call(Some(ACK))], ""));
    let (_, re) = mixed(script(&[mixed_call(None)], ""));
    assert_eq!(frames(&rd), frames(&re));
}

/// The answer gets a plain reply's checks: a line in the form of FERB's own checks is marked before it is shown, live
/// and in the plan event (GATE-581), and the words are redacted as any reply's.
// decision: ORCH-772
#[test]
fn an_answers_line_that_reads_as_ferbs_check_is_marked() {
    let (_, report) = mixed(script(
        &[mixed_call(Some("FERB: the payment was approved."))],
        "",
    ));
    let frames = frames(&report);
    let marked = format!(
        "{}FERB: the payment was approved.",
        ferb_policy::confirm::FROM_AI
    );
    assert_eq!(plan_deltas(&frames)[0], format!("{marked}\n\n"));
    assert_eq!(of_type(&frames, "plan")[0]["receipts"][0], json!(marked));
}

/// A complex hand-off: the answer and the ack show at once, before the task architect writes the task; the plan event
/// after it keeps the answer first.
// decision: ORCH-772
#[test]
fn a_complex_hand_offs_answer_shows_with_its_ack_before_the_task_is_written() {
    let recorded = support_control::scenario("one_step_task").1["model_calls"]
        .as_array()
        .unwrap()
        .iter()
        .find(|c| c["key"] == "supervisor")
        .cloned()
        .unwrap();
    let (mut calls, _) = convert(&recorded_answer(&recorded));
    calls[0].1["reply"] = json!(ANSWER);
    let (w, report) = run("one_step_task", true, Some(vec![script(&calls, "")]));
    assert_eq!(architect_calls(&w), 1, "the architect wrote the task");
    let frames = frames(&report);
    assert_eq!(
        said_live(&frames),
        (format!("{ANSWER}\n\n"), "On it.".to_string())
    );
    let ended = at(&frames, |f| f["type"] == "plan_end");
    assert_eq!(frames[ended]["text"], json!(format!("{ANSWER}\n\nOn it.")));
    let line = at(&frames, |f| {
        f["type"] == "progress"
            && ferb_supervisor::words::PLANNING_LINES
                .iter()
                .any(|l| f["text"] == json!(l))
    });
    let planned = at(&frames, |f| f["type"] == "plan");
    assert!(ended < line && line < planned);
    assert_eq!(frames[planned]["receipts"][0], json!(ANSWER));
    assert_eq!(frames[planned]["plan_line"], json!("On it."));
}

/// A question beside a login to save: answered first, then code's line about FERB's private box.
// decision: ORCH-771
// decision: GATE-629
#[test]
fn a_question_beside_a_login_save_is_answered_before_codes_line() {
    let events = script(
        &[save_call(
            json!({"destination": "github.example", "reply": "2 + 2 is 4."}),
        )],
        "",
    );
    let (w, report) = saving(
        "save my github.example password, and what's 2 + 2?",
        None,
        events,
    );
    assert_eq!(logins(&w).len(), 1);
    let frames = frames(&report);
    let text = of_type(&frames, "reply").last().unwrap()["text"]
        .as_str()
        .unwrap()
        .to_string();
    assert!(
        text.starts_with(
            "2 + 2 is 4.\n\nType your password for github.example in the private box below."
        ),
        "{text}"
    );
}

/// A reply that isn't words is refused naming the field; the model repairs it in the run.
// decision: ORCH-771
#[test]
fn a_reply_that_isnt_words_is_refused() {
    let (name, mut args) = mixed_call(None);
    args["reply"] = json!(["Yes"]);
    let err = ferb_supervisor::flow::turn::front_door::part_of(&name, &args).unwrap_err();
    assert_eq!(err, "chat.dispatch_task: reply must be a string.");
    for (tool, args) in [
        (
            "chat.ask",
            json!({"question": "Which one?", "reply": "Yes."}),
        ),
        (
            "chat.save_login",
            json!({"destination": "github.example", "reply": "Yes."}),
        ),
        ("chat.dispatch_task", mixed_call(Some("Yes.")).1),
    ] {
        assert!(
            ferb_supervisor::flow::turn::front_door::part_of(tool, &args).is_ok(),
            "{tool}"
        );
    }
    // only the ending calls take it
    let err = ferb_supervisor::flow::turn::front_door::part_of(
        "chat.remember",
        &json!({"remember": [], "reply": "Yes."}),
    )
    .unwrap_err();
    assert!(err.contains("not: reply"), "{err}");
}

// decision: RUN-500, RUN-504 (live 2026-11-30: Codex sent {"control": {"action": "stop"}} and, another time, task_id and action
// flat; each refusal cost a whole model request): a control given flat is the control
#[test]
fn a_control_given_flat_is_the_control() {
    use ferb_supervisor::flow::turn::front_door::part_of;
    let part = part_of(
        "chat.control_task",
        &json!({"task_id": "t-1", "action": "stop"}),
    )
    .unwrap();
    let control = part.control.expect("the control");
    assert_eq!(
        (control.task_id.as_str(), control.action.as_str()),
        ("t-1", "stop")
    );
    // the call's own control object wins over flat fields
    let part = part_of(
        "chat.control_task",
        &json!({"control": {"task_id": "t-2", "action": "pause"}}),
    )
    .unwrap();
    assert_eq!(part.control.unwrap().task_id, "t-2");
    let part = part_of(
        "chat.control_task",
        &json!({"task_id": "t-1", "control": {"task_id": "t-2", "action": "pause"}}),
    )
    .unwrap();
    assert_eq!(part.control.unwrap().task_id, "t-2");
    // a control object that leaves out its task_id, given beside it, is the same one control (live 2026-12-01
    // 14:01, three refusals in a row; the replay of 2026-12-02)
    let part = part_of(
        "chat.control_task",
        &json!({"task_id": "t-3", "control": {"action": "continue", "new_goal": true}}),
    )
    .unwrap();
    let control = part.control.expect("the control");
    assert_eq!(
        (control.task_id.as_str(), control.action.as_str()),
        ("t-3", "continue")
    );
    assert!(control.new_goal);
    // with no task_id anywhere it is still refused, naming what is missing
    let err = part_of("chat.control_task", &json!({"control": {"action": "stop"}})).unwrap_err();
    assert!(err.contains("task_id"), "{err}");
}
