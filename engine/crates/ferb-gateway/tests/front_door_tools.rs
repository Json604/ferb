//! The front door's tools (kb/plans/front-door.md, step 5; ORCH-736): five take the matching part of the planner's
//! answer form (`ferb_context::schemas::supervisor_schema()`), field for field, so every check of a call stays
//! today's; the hand-off (ORCH-743, ORCH-749) takes its ack, goal and kind, and for a simple one the few fields code
//! writes its task from (a complex one's task the planner writes); the login save (GATE-629) takes the place in the
//! owner's words and a name. The rows in
//! `catalog_additions.json` are written by hand; this derives each of the five's schema from the answer form as it is
//! now and compares the bytes, so the two can never drift apart, and compares the hand-off's with its own. And they
//! are offered and admitted only to a grant that names them (the front door's), never to a worker, the checker or the
//! planner.

use std::collections::BTreeSet;
use std::sync::Arc;

use ferb_core::interfaces::BoxFuture;
use ferb_core::types::{ActionSpec, ToolContext};
use ferb_gateway::catalog::{self, Live};
use ferb_gateway::listing::tools_for;
use ferb_gateway::tool::{Args, Registry, Tool, ToolError, ToolOutput};
use ferb_orchestrator::lookups::{FRONT_SCOPES, FRONT_TOOLS, PLANNER_SCOPES, PLANNER_TOOLS};
use ferb_rpc::auth::{Identity, RunGrant};
use serde_json::{json, Map, Value};

/// Each front tool's arguments but the hand-off's, in order: the answer form's field each one is (`question` is a
/// question's `text`; `reply`, ORCH-771, the ending call's answers to the rest of the message, no field of the form),
/// and the ones a call must give.
const ARGUMENTS: [(&str, &[&str], &[&str]); 5] = [
    ("chat.ask", &["question", "reply"], &["question"]),
    (
        "chat.control_task",
        &[
            "control",
            "answer_question",
            "conversation_changes",
            "answers_question",
        ],
        &[],
    ),
    (
        "chat.remember",
        &["remember", "forget", "answers_question"],
        &[],
    ),
    (
        "chat.schedule",
        &[
            "schedules",
            "schedule_changes",
            "show_schedules",
            "answers_question",
        ],
        &[],
    ),
    (
        "chat.set_reminder",
        &["timers", "reminder_cancels", "answers_question"],
        &[],
    ),
];

/// A front tool's `Input` schema as derived from the answer form now: each field from the form's top level or its
/// side entries (`question` is the form's `text`, a string), the form's `$defs` carried when it has any,
/// then the `why` the gateway adds to every tool.
fn derived(fields: &[&str], required: &[&str]) -> Value {
    let form = ferb_context::schemas::supervisor_schema();
    let top = form["properties"].as_object().unwrap();
    let side = form["properties"]["side_entries"]["anyOf"]
        .as_array()
        .unwrap()
        .iter()
        .find(|m| m["type"] == "object")
        .unwrap()["properties"]
        .as_object()
        .unwrap();
    let mut props = Map::new();
    for f in fields {
        let field = match *f {
            "question" => top["text"].clone(),
            "reply" => reply_property(),
            _ => top
                .get(*f)
                .or_else(|| side.get(*f))
                .unwrap_or_else(|| panic!("{f} isn't a field of the answer form"))
                .clone(),
        };
        props.insert(f.to_string(), field);
    }
    props.insert("why".into(), catalog::why_property());
    let mut schema = Map::new();
    if let Some(defs) = form.get("$defs") {
        schema.insert("$defs".into(), defs.clone());
    }
    schema.insert("additionalProperties".into(), json!(false));
    schema.insert("properties".into(), Value::Object(props));
    if !required.is_empty() {
        schema.insert("required".into(), json!(required));
    }
    schema.insert("title".into(), json!("Input"));
    schema.insert("type".into(), json!("object"));
    Value::Object(schema)
}

/// ORCH-771: an ending call's `reply`, the front door's plain answers to the rest of the owner's message (optional,
/// empty when there are none).
fn reply_property() -> Value {
    json!({"type": "string", "default": ""})
}

/// The hand-off's `Input` schema: the line the owner reads, the goal and which kind it is (ORCH-743, ORCH-749); for a
/// simple one the few flat fields code writes its task from (the supervisor's `part_of` requires quote, name and
/// done_when when it is simple), nothing of the task form; then the `why` the gateway adds to every tool.
fn dispatch_schema() -> Value {
    let strings = json!({"type": "array", "items": {"type": "string"}});
    json!({
        "additionalProperties": false,
        "properties": {
            "ack": {"type": "string"},
            "goal": {"type": "string"},
            "complexity": {"enum": ["simple", "complex"], "type": "string"},
            "answers_question": {"type": "boolean", "default": false},
            "quote": {"type": "string", "default": ""},
            "name": {"type": "string", "default": ""},
            "done_when": {"type": "string", "default": ""},
            "identity": {"enum": ["owner", "ferb"], "type": "string"},
            "profiles": strings,
            // decision: ORCH-798 — a folder is a full path or one from ~/, never one of FERB's own work folder
            "folders": {"type": "array", "items": {"type": "string"},
                        "description": "Folders the owner named, each a full path or one from ~/ (\"in documents\" is \
                                        ~/Documents); leave out for none."},
            "sites": strings,
            "apps": strings,
            "paths": strings,
            "recipients": strings,
            "earlier_results": strings,
            "reply": reply_property(),
            "why": catalog::why_property(),
        },
        "required": ["ack", "goal", "complexity"],
        "title": "Input",
        "type": "object",
    })
}

// decision: ORCH-736, ORCH-743
// decision: PRM-393
#[test]
fn each_front_tool_takes_the_matching_part_of_the_answer_form() {
    let mine: Vec<&catalog::Addition> = catalog::additions()
        .iter()
        .filter(|a| FRONT_TOOLS.contains(&a.name.as_str()))
        .collect();
    assert_eq!(
        mine.iter().map(|a| a.name.as_str()).collect::<Vec<_>>(),
        FRONT_TOOLS,
        "every front tool, in FRONT_TOOLS' order"
    );
    let dispatch = mine
        .iter()
        .find(|a| a.name == "chat.dispatch_task")
        .unwrap();
    assert_eq!(
        ferb_py::json::dumps(&dispatch.row["input_schema"]),
        ferb_py::json::dumps(&dispatch_schema()),
        "chat.dispatch_task: its schema is no longer the hand-off's"
    );
    // decision: GATE-629 — the login save takes the place in the owner's words and the name he gives, nothing of the
    // answer form
    let save = mine.iter().find(|a| a.name == "chat.save_login").unwrap();
    assert_eq!(
        ferb_py::json::dumps(&save.row["input_schema"]),
        ferb_py::json::dumps(&json!({
            "additionalProperties": false,
            "properties": {
                "destination": {"type": "string"},
                "name": {"type": "string", "default": ""},
                "answers_question": {"type": "boolean", "default": false},
                "reply": reply_property(),
                "why": catalog::why_property(),
            },
            "required": ["destination"],
            "title": "Input",
            "type": "object",
        })),
        "chat.save_login: its schema changed"
    );
    let parts = ARGUMENTS.map(|(name, fields, required)| (name, Some(derived(fields, required))));
    for (name, schema) in parts
        .into_iter()
        .chain([("chat.dispatch_task", None), ("chat.save_login", None)])
    {
        let a = mine.iter().find(|a| a.name == name).unwrap();
        if let Some(schema) = schema {
            // decision: ORCH-777, ORCH-793 — the tool may leave a form field optional (code fills it) and describe
            // it; every field, type and enum is still the form's, and nothing it requires is outside the form's
            // required list
            // RUN-500: control_task's flat task_id and action are the tool's own (folded into control by the front door)
            let mut own = a.row["input_schema"].clone();
            if let Some(props) = own.get_mut("properties").and_then(Value::as_object_mut) {
                for extra in ["task_id", "action"] {
                    if schema["properties"].get(extra).is_none() {
                        props.shift_remove(extra);
                    }
                }
            }
            // decision: ORCH-795 — a reminder's repeat is set_reminder's own (the front door reads it beside the form);
            // ORCH-803 its end too
            if let Some(timer) = own
                .pointer_mut("/properties/timers/items/properties")
                .and_then(Value::as_object_mut)
            {
                for extra in ["repeat", "weekday", "every_minutes", "until"] {
                    timer.shift_remove(extra);
                }
            }
            let (tool, form) = (lenient(&own), lenient(&schema));
            assert_eq!(
                ferb_py::json::dumps(&tool),
                ferb_py::json::dumps(&form),
                "{name}: its schema is no longer the answer form's part"
            );
            assert!(
                required_within(&a.row["input_schema"], &schema),
                "{name}: it requires a field the answer form doesn't"
            );
        }
        let decision = if name == "chat.save_login" {
            "GATE-629"
        } else {
            "ORCH-736"
        };
        assert_eq!(a.decision, decision);
        assert_eq!(a.after, "chat.history");
        assert_eq!(a.row["identities"], json!(["owner"]));
        assert_eq!(a.row["scopes"], json!(FRONT_SCOPES));
        assert_eq!(a.row["added_by_gateway"], json!(["why"]));
        assert_eq!(a.row["acts"], json!(false));
        let f = &a.row["facts"];
        assert_eq!(f["named_only"], json!(true), "{name}");
        assert_eq!(f["observation"], json!(false), "{name}");
        assert_eq!(f["reversible"], json!(true), "{name}");
        // what it returns is FERB's own words (accepted, or why not), never content read from outside
        assert_eq!(f["origin"], json!("ferb"), "{name}");
    }
    // the catalog keeps the file's order after chat.history
    let names: Vec<&str> = catalog::catalog()
        .entries
        .iter()
        .map(|e| e.name.as_str())
        .collect();
    let at = names.iter().position(|n| *n == "chat.history").unwrap();
    assert_eq!(names[at + 1..at + 1 + FRONT_TOOLS.len()], FRONT_TOOLS);
}

/// A tool of the catalog, by name only.
struct Named(String);

impl Tool for Named {
    fn name(&self) -> &str {
        &self.0
    }
    fn describe(&self, _args: &Args) -> ActionSpec {
        ActionSpec::new("read")
    }
    fn run<'a>(
        &'a self,
        _args: &'a Args,
        _ctx: &'a ToolContext,
    ) -> BoxFuture<'a, Result<ToolOutput, ToolError>> {
        Box::pin(async { Err(ToolError::failed("NotImplementedError", "")) })
    }
}

fn grant(scopes: &[&str], tools: &[&str], observe_only: bool) -> RunGrant {
    RunGrant {
        task_id: "t".into(),
        worker_id: "w".into(),
        scopes: scopes.iter().map(|s| s.to_string()).collect(),
        identity: Identity::Owner,
        expires_at: 1e9,
        observe_only,
        tools: tools.iter().map(|s| s.to_string()).collect(),
        max_calls: 0,
    }
}

// decision: ORCH-735
// decision: ORCH-736
#[test]
fn the_front_tools_are_offered_and_admitted_only_to_the_front_door() {
    let mut r = Registry::new();
    for e in &catalog::catalog().entries {
        r.add(Arc::new(Named(e.name.clone()))).unwrap();
    }
    let names = |g: &RunGrant| -> Vec<String> {
        tools_for(&r, g, &Live::default())
            .iter()
            .map(|t| t["name"].as_str().unwrap().to_string())
            .collect()
    };
    let every_scope: BTreeSet<String> = catalog::catalog()
        .entries
        .iter()
        .flat_map(|e| e.scopes.iter().cloned())
        .collect();
    let every: Vec<&str> = every_scope.iter().map(String::as_str).collect();
    let worker = grant(&every, &[], false);
    let checker = grant(&every, &[], true);
    let planner = grant(&PLANNER_SCOPES, &PLANNER_TOOLS, true);
    let front_scopes: Vec<&str> = PLANNER_SCOPES
        .iter()
        .chain(&FRONT_SCOPES)
        .copied()
        .collect();
    let front_tools: Vec<&str> = PLANNER_TOOLS.iter().chain(&FRONT_TOOLS).copied().collect();
    let front = grant(&front_scopes, &front_tools, false);
    for g in [&worker, &checker, &planner] {
        let listed = names(g);
        for t in FRONT_TOOLS {
            assert!(!listed.iter().any(|n| n == t), "{t} offered: {listed:?}");
            let tool = r.get(t).unwrap();
            assert!(
                ferb_gateway::admit::admit(g, Some(tool.as_ref()), t, false, true, 0).is_err(),
                "{t} admitted"
            );
        }
    }
    let listed = names(&front);
    let at = listed.iter().position(|n| n == "chat.history").unwrap();
    assert_eq!(
        listed[at + 1..at + 1 + FRONT_TOOLS.len()],
        FRONT_TOOLS,
        "{listed:?}"
    );
    for t in FRONT_TOOLS {
        let tool = r.get(t).unwrap();
        assert!(ferb_gateway::admit::admit(&front, Some(tool.as_ref()), t, false, true, 0).is_ok());
        // their schema as listed: the answer form's part and `why`; nothing that acts, so no `effect`
        let schema = ferb_gateway::listing::listed_schema(tool.as_ref());
        assert!(schema["properties"].get("effect").is_none(), "{t}");
    }
    // without chat:act (the planner's own scopes) none is offered, even by name
    let unscoped = grant(&PLANNER_SCOPES, &front_tools, false);
    assert!(!names(&unscoped)
        .iter()
        .any(|n| n.starts_with("chat.") && n != "chat.history"));
}

/// The gateway's argument model takes a hand-off (ORCH-743: its ack, goal and kind; ORCH-749: a simple one's fields)
/// and gives the same values back; what is left out is filled as the supervisor reads it (`answers_question` false,
/// a simple field "", a list []), and the old task form is refused.
// decision: ORCH-736, ORCH-743, ORCH-749
#[test]
fn a_hand_off_passes_the_argument_model_unchanged() {
    let r = {
        let mut r = Registry::new();
        r.add(Arc::new(Named("chat.dispatch_task".into()))).unwrap();
        r
    };
    let tool = r.get("chat.dispatch_task").unwrap();
    let goal = "Write hello into a.txt in my Documents folder";
    let args = json!({"ack": "On it.", "goal": goal, "complexity": "complex"});
    let checked = ferb_gateway::args::check(tool.as_ref(), args.as_object().unwrap());
    match checked {
        Ok(c) => {
            assert_eq!(c.args["ack"], json!("On it."));
            assert_eq!(c.args["goal"], json!(goal));
            assert_eq!(c.args["complexity"], json!("complex"));
            assert_eq!(c.args["answers_question"], json!(false));
            assert_eq!(c.args["quote"], json!(""));
            assert_eq!(c.args["folders"], json!([]));
        }
        Err(e) => panic!("refused: {e:?}"),
    }
    let simple = json!({"ack": "On it.", "goal": goal, "complexity": "simple",
                        "quote": "write hello into a.txt", "name": "Hello file",
                        "done_when": "a.txt in Documents holds hello", "folders": ["~/Documents"],
                        "identity": "owner",
                        "profiles": [], "earlier_results": ["c2"]});
    match ferb_gateway::args::check(tool.as_ref(), simple.as_object().unwrap()) {
        Ok(c) => {
            for (k, v) in simple.as_object().unwrap() {
                assert_eq!(&c.args[k], v, "{k}");
            }
        }
        Err(e) => panic!("refused: {e:?}"),
    }
    let check =
        |v: Value| ferb_gateway::args::check(tool.as_ref(), v.as_object().unwrap()).is_err();
    // a missing ack, goal or complexity is the argument model's own error, and so is a kind that is neither
    assert!(check(json!({"goal": goal, "complexity": "complex"})));
    assert!(check(json!({"ack": "On it.", "complexity": "complex"})));
    assert!(check(json!({"ack": "On it.", "goal": goal})));
    assert!(check(
        json!({"ack": "On it.", "goal": goal, "complexity": "medium"})
    ));
    assert!(check(
        json!({"ack": "On it.", "goal": goal, "complexity": "simple", "folders": "~/Documents"})
    ));
    // the task form is no longer the hand-off's
    assert!(check(
        json!({"ack": "On it.", "goal": goal, "complexity": "complex", "task": {"goal": goal}})
    ));
}

/// A schema with its descriptions and required lists left out (ORCH-777: what may differ from the form's part).
fn lenient(v: &Value) -> Value {
    match v {
        Value::Object(m) => Value::Object(
            m.iter()
                .filter(|(k, _)| *k != "description" && *k != "required")
                .map(|(k, x)| (k.clone(), lenient(x)))
                .collect(),
        ),
        Value::Array(a) => Value::Array(a.iter().map(lenient).collect()),
        other => other.clone(),
    }
}

/// Every required list of `tool` holds only names the matching list of `form` holds.
fn required_within(tool: &Value, form: &Value) -> bool {
    match (tool, form) {
        (Value::Object(t), Value::Object(f)) => t.iter().all(|(k, x)| match f.get(k) {
            Some(y) if k == "required" => x
                .as_array()
                .unwrap_or(&Vec::new())
                .iter()
                .all(|n| y.as_array().is_some_and(|ys| ys.contains(n))),
            Some(y) => required_within(x, y),
            None => true,
        }),
        (Value::Array(t), Value::Array(f)) => t.iter().zip(f).all(|(x, y)| required_within(x, y)),
        _ => true,
    }
}
