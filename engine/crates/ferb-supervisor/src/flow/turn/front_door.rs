//! The front door (kb/plans/front-door.md, step 5): a chat turn decided by one plain-mode run (RUN-480) in place of
//! the planner's answer form and its repair round. The run streams plain text to the owner through `PlainReply`
//! (ORCH-734) and acts only through typed calls: `chat.dispatch_task`, `chat.control_task`, `chat.ask`,
//! `chat.set_reminder`, `chat.schedule` and `chat.remember` (ferb-orchestrator `FRONT_TOOLS`), and `chat.save_login`
//! (GATE-629: FERB's hidden input to save a login, opened as the turn's side entries are applied). Each call's arguments
//! are the matching part of today's answer form, field for field, and the gateway hands each one to
//! [`Inner::front_call`], which runs today's checks (`problems`, `side_quote_problems`) on it: a refusal goes back to
//! the model as the tool's error (the owner sees nothing) and the model repairs it inside the same run; an accepted
//! part is kept on the turn. When the run ends (on an accepted `chat.dispatch_task` or `chat.ask`, ORCH-733, or with
//! its last word), the accepted parts are joined in call order into one `SupervisorOutcome`, the whole passes
//! `problems` once more, and `decide` returns it: routing, side entries, the task's start and the reply are today's
//! code, in today's one apply path at the turn's end.
//!
//! A hand-off says which kind it is (step 7, ORCH-749): a simple one (one worker in one go) carries the few fields
//! code writes its task from, checked by the same `problems` as the planner's task, and starts at once with no planner
//! call; a complex one carries its goal and the planner writes its task (ORCH-743).
//!
//! decision: ORCH-735, ORCH-736, ORCH-737, GATE-629

use std::collections::BTreeSet;
use std::sync::{Arc, Mutex};

use ferb_core::types::{Identity, Task, TaskRole};
use ferb_orchestrator::models::SupervisorOutcome;
use ferb_orchestrator::reply_stream::PlainReply;
use ferb_orchestrator::validate::{dump_json_supervisor_outcome, supervisor_outcome_validate_json};
use ferb_worker::{Call, CallHooks};
use serde_json::{json, Map, Value};

use super::{text_frame, Cancel, Prepare};
use crate::flow::{Emit, Failure, Flow, Inner, SaveLogin, ShowSecret, Turn, NAMED_PLACE};
use crate::words::{FRONT_TOOLS, LOOKUPS, PLANNER_TOOLS};

/// The hand-off: one task per message (today's answer form holds one).
pub const DISPATCH: &str = "chat.dispatch_task";
pub const CONTROL: &str = "chat.control_task";
/// The question: kind `clarify`, so the next message joins it (ORCH-737).
pub const ASK: &str = "chat.ask";
pub const SET_REMINDER: &str = "chat.set_reminder";
pub const SCHEDULE: &str = "chat.schedule";
pub const REMEMBER: &str = "chat.remember";
/// GATE-629: a login to save, typed by the owner into FERB's hidden input, never into the chat.
pub const SAVE_LOGIN: &str = "chat.save_login";
/// GATE-629: a login's name when the owner gives none.
pub const LOGIN_NAME: &str = "password";
/// GATE-634: a secret to save under the owner's own name for it, tied to no site, typed into FERB's hidden input.
pub const SAVE_SECRET: &str = "chat.save_secret";
/// GATE-634: a saved secret to show the owner in a card he unlocks; the model never sees the value.
pub const SHOW_SECRET: &str = "chat.show_secret";
/// GATE-636: what a refused login save says to do when the owner's words name no site or app at all.
/// GATE-638: a secret's name with a word the owner didn't write (the model names it in his words; nothing to ask).
fn not_his_name(name: &str) -> String {
    format!("name: “{name}” has words the owner didn't write: name it in his own words")
}

pub const SECRET_FOR_NO_PLACE: &str =
    "Words that name no site's address or installed app (a WiFi network, a PIN, \"my netflix login\") are \
save_secret, under his own words for it (\"netflix login\"): never ask him which site.";

/// The calls whose acceptance ends the run (ORCH-733 `Call::ends_on`; GATE-629: code writes the login's line, so the
/// model says nothing after it).
pub const ENDS_ON: [&str; 5] = [DISPATCH, ASK, SAVE_LOGIN, SAVE_SECRET, SHOW_SECRET];

/// ORCH-771: the field of each call in [`ENDS_ON`] that carries the front door's plain answers to the rest of the
/// owner's message, said to him first, before the task's ack, the question or code's line (the run ends on the call,
/// so nothing the model would write after it is ever said). Absent or empty: nothing more is said.
pub const REPLY: &str = "reply";

/// What the model reads back when code accepted its call (never shown to the owner).
pub const ACCEPTED_TASK: &str = "Accepted: the task starts as this message ends.";
pub const ACCEPTED_QUESTION: &str = "Accepted: the owner is asked this question.";
pub const ACCEPTED: &str =
    "Accepted: it takes effect as this message ends, and code tells the owner what it did.";
pub const ACCEPTED_LOGIN: &str =
    "Accepted: FERB opens its private box for the owner to type it in as this message ends, and code tells the owner.";
pub const ACCEPTED_SHOW: &str =
    "Accepted: a card in the chat shows it to the owner once he unlocks it, as this message \
ends. You never see the value.";

/// A front door's run of one turn while it runs (on [`Turn::front`]).
pub struct FrontRun {
    /// The parts code accepted, in call order: (tool, the part as today's answer form holds it).
    pub parts: Vec<(String, SupervisorOutcome)>,
    /// Where the checks' live line goes (`problems`' walk of a plan's folders).
    pub emit: Emit,
    /// ORCH-743: the accepted complex hand-off's goal, which the planner then writes as its task (None for a simple
    /// one, whose task code wrote, ORCH-749).
    pub handoff: Option<String>,
    /// ORCH-742: the tasks a message stops beyond its first control (every control of it a stop), stopped as the
    /// app's Stop does when the run ends.
    pub stops: Vec<String>,
    /// GATE-629: the logins accepted to save, opened as the turn's side entries are applied.
    pub save_logins: Vec<SaveLogin>,
    /// GATE-634: the saved secrets accepted to show, posted as cards with the turn's side entries.
    pub show_secrets: Vec<ShowSecret>,
    /// ORCH-771: the accepted ending call's `reply`, as the model wrote it ("" for none).
    pub reply: String,
    /// ORCH-772: that reply as it was shown with an accepted hand-off's ack, once (see [`Inner::front_said`]).
    pub said: Option<String>,
    /// ORCH-797: the entries of this message's side calls that were refused and that no later call carried
    /// (ORCH-802: the same tool's entry of the same kind with the same quote, words or id).
    pub open: Vec<OpenEntry>,
    /// ORCH-797: the run was already told once what stays open: an ending call sent back, or (ORCH-802) an accepted
    /// call's answer naming it. Code then says what stays open.
    pub warned: bool,
    /// ORCH-739's entries a partly refused call already took (read once by [`Inner::front_call`]).
    pub taken_now: Vec<String>,
}

/// ORCH-797: one entry of a side call that carries the owner's words, as the run's open list keeps it.
#[derive(Clone, Debug, PartialEq)]
pub struct OpenEntry {
    pub tool: String,
    /// The list it is in ("timers", "reminder_cancels", …).
    pub field: String,
    /// The entry as [`entries`] names it in its call ("timers[0]").
    pub entry: String,
    /// His words for it, quoted, else the entry's own words, else what it does.
    pub said: String,
    /// ORCH-802: what a later entry of the same tool and field carries when it is this one again: its quote, its own
    /// words, its id (each squeezed; "" when the entry has none).
    pub quote: String,
    pub words: String,
    pub id: String,
}

impl OpenEntry {
    /// ORCH-802: `later` (an entry of a later call) carries this one: the same tool and field, and the same quote, own
    /// words or id. A resend fixed in one of them (a corrected quote, a corrected id) is still this entry.
    pub fn carried_by(&self, later: &OpenEntry) -> bool {
        let same = |a: &str, b: &str| !a.is_empty() && a == b;
        self.tool == later.tool
            && self.field == later.field
            && (same(&self.quote, &later.quote)
                || same(&self.words, &later.words)
                || same(&self.id, &later.id))
    }
}

/// ORCH-797: each entry of a side call that carries the owner's words (its quote). A control or a card's answer
/// carries no quote: its refusal is about the task or the question itself, which the run's reply answers.
fn asked_for(tool: &str, arguments: &Value) -> Vec<OpenEntry> {
    // (the list, the field holding the entry's own words, its id field, what it does)
    let fields: &[(&str, &str, &str, &str)] = match tool {
        SET_REMINDER => &[
            ("timers", "message", "", "a reminder"),
            ("reminder_cancels", "", "id", "cancelling a reminder"),
        ],
        SCHEDULE => &[
            ("schedules", "request", "", "a schedule"),
            ("schedule_changes", "request", "id", "changing a schedule"),
        ],
        REMEMBER => &[
            ("remember", "content", "", "remembering something"),
            ("forget", "", "item_id", "forgetting something"),
        ],
        CONTROL => &[("conversation_changes", "", "id", "changing a conversation")],
        _ => &[],
    };
    let mut out = Vec::new();
    for (field, words, id, what) in fields {
        let Some(each) = arguments.get(*field).and_then(Value::as_array) else {
            continue;
        };
        for (i, e) in each.iter().enumerate() {
            let text = |k: &str| {
                if k.is_empty() {
                    return String::new();
                }
                e.get(k)
                    .and_then(Value::as_str)
                    .map(ferb_orchestrator::py::squeeze)
                    .unwrap_or_default()
            };
            let (quote, own) = (text("quote"), text(words));
            let said = [quote.clone(), own.clone()]
                .into_iter()
                .find(|t| !t.is_empty())
                .map_or_else(|| what.to_string(), |t| format!("“{t}”"));
            out.push(OpenEntry {
                tool: tool.to_string(),
                field: field.to_string(),
                entry: format!("{field}[{i}]"),
                said,
                quote,
                words: own,
                id: text(id),
            });
        }
    }
    out
}

/// The answer form's fields each front tool takes as its arguments (`ack` is the form's `text` for a hand-off, and
/// `question` its `text` for a question).
pub fn arguments_of(tool: &str) -> Option<&'static [&'static str]> {
    Some(match tool {
        DISPATCH => &[
            "ack",
            "goal",
            "complexity",
            "answers_question",
            "quote",
            "name",
            "done_when",
            "identity",
            "profiles",
            "folders",
            "sites",
            "apps",
            "paths",
            "recipients",
            "earlier_results",
            REPLY,
        ],
        CONTROL => &[
            "control",
            "answer_question",
            "conversation_changes",
            "answers_question",
            "task_id",
            "action",
        ],
        ASK => &["question", REPLY],
        SET_REMINDER => &["timers", "reminder_cancels", "answers_question"],
        SCHEDULE => &[
            "schedules",
            "schedule_changes",
            "show_schedules",
            "answers_question",
        ],
        REMEMBER => &["remember", "forget", "answers_question"],
        SAVE_LOGIN => &["destination", "name", "answers_question", REPLY],
        SAVE_SECRET => &["name", "answers_question", REPLY],
        SHOW_SECRET => &["name", "site", "answers_question", REPLY],
        _ => return None,
    })
}

/// decision: ORCH-777 — the fields a front-door call may leave out, each with its "not given" value, filled before the
/// form's own check (which, as Python's, requires every field). The tools' schemas list them as optional.
const DEFAULTS: &[(&str, &str, &str)] = &[
    // (tool's list or object, field, default as JSON)
    ("control", "new_goal", "false"),
    ("control", "standing_sends", "\"unchanged\""),
    ("control", "supersedes", "[]"),
    ("remember", "login_origin", "null"),
    ("remember", "until", "null"),
    ("remember", "replaces", "[]"),
    ("remember", "review_in_days", "0"),
    ("remember.until", "day", "null"),
    ("remember.until", "date", "null"),
    ("remember.until", "in_days", "null"),
    ("timers", "when_active", "false"),
    ("timers", "name", "\"\""),
    ("timers", "kind", "\"reminder\""),
    ("timers.when", "in_minutes", "null"),
    ("timers.when", "in_days", "null"),
    ("timers.when", "day", "null"),
    ("timers.when", "date", "null"),
    ("timers.when", "time", "null"),
    ("schedules", "name", "\"\""),
    // decision: ORCH-793 — a schedule given no when (live probe 2026-12-02 read pydantic's "Field required") is checked
    // as one with none, so the dry run says what to give
    ("schedules", "when", "{}"),
    ("schedules", "weekday", "null"),
    ("schedules", "every_minutes", "null"),
    ("schedules", "times", "[]"),
    ("schedules", "random", "[]"),
    (
        "schedules",
        "targets",
        "{\"apps\": [], \"sites\": [], \"paths\": [], \"recipients\": []}",
    ),
    ("schedules", "standing_sends", "[]"),
    ("schedules", "watch", "\"none\""),
    ("schedules", "until", "null"),
    ("schedules", "when_active", "false"),
    ("schedules", "folders", "[]"),
    ("schedules", "worker_type", "\"\""),
    ("schedules", "profile", "\"\""),
    ("schedules", "account", "\"\""),
    ("schedules.when", "in_minutes", "null"),
    ("schedules.when", "in_days", "null"),
    ("schedules.when", "day", "null"),
    ("schedules.when", "date", "null"),
    ("schedules.when", "time", "null"),
    ("schedules.targets", "apps", "[]"),
    ("schedules.targets", "sites", "[]"),
    ("schedules.targets", "paths", "[]"),
    ("schedules.targets", "recipients", "[]"),
    // decision: ORCH-793 (code-audit 16: a pause needed ten placeholder fields) — an end's unused parts ("" and 0 are
    // "not given" to the form, `ScheduleUntil._unused`) and what only an edit or a set_end carries
    ("schedules.until", "day", "\"\""),
    ("schedules.until", "date", "\"\""),
    ("schedules.until", "in_days", "0"),
    ("schedules.until", "time", "\"\""),
    ("schedules.until", "in_minutes", "0"),
    ("schedule_changes", "request", "\"\""),
    (
        "schedule_changes",
        "timing",
        "{\"repeat\": \"\", \"times\": [], \"every_minutes\": 0, \"weekday\": \"\", \"random\": []}",
    ),
    ("schedule_changes", "until", "null"),
    ("schedule_changes", "name", "\"\""),
    ("schedule_changes.timing", "repeat", "\"\""),
    ("schedule_changes.timing", "times", "[]"),
    ("schedule_changes.timing", "every_minutes", "0"),
    ("schedule_changes.timing", "weekday", "\"\""),
    ("schedule_changes.timing", "random", "[]"),
    ("schedule_changes.until", "day", "\"\""),
    ("schedule_changes.until", "date", "\"\""),
    ("schedule_changes.until", "in_days", "0"),
    ("schedule_changes.until", "time", "\"\""),
    ("schedule_changes.until", "in_minutes", "0"),
];

/// [`DEFAULTS`] filled into a call's arguments where it left a field out (a list's every item, an object as given).
fn with_defaults(tool: &str, given: &mut Map<String, Value>) {
    let _ = tool;
    fn fill(v: &mut Value, path: &str) {
        match v {
            Value::Array(items) => items.iter_mut().for_each(|x| fill(x, path)),
            Value::Object(m) => {
                for (at, field, default) in DEFAULTS {
                    if *at == path && !m.contains_key(*field) {
                        m.insert(
                            (*field).to_string(),
                            serde_json::from_str(default).expect("a default is JSON"),
                        );
                    }
                }
                let nested: Vec<String> = m.keys().cloned().collect();
                for k in nested {
                    let sub = format!("{path}.{k}");
                    if DEFAULTS.iter().any(|(at, _, _)| *at == sub) {
                        if let Some(x) = m.get_mut(&k) {
                            fill(x, &sub);
                        }
                    }
                }
            }
            _ => {}
        }
    }
    for top in [
        "control",
        "remember",
        "timers",
        "schedules",
        "schedule_changes",
    ] {
        if let Some(v) = given.get_mut(top) {
            fill(v, top);
        }
    }
}

/// A call's arguments as the matching part of today's answer form, validated as the form is (the same model, the same
/// field names, types and errors): kind `task` with the ack as its text for a hand-off (a simple one with the task code
/// writes from its fields, ORCH-749; a complex one with none, the planner writing it, ORCH-743), `clarify` with the
/// question as its text for a question, else `reply` with no text. An argument the tool doesn't take, a missing ack or
/// question, a hand-off's complexity that is neither simple nor complex, a simple one missing its quote, name or
/// done_when, or a call that carries nothing is refused. A complex hand-off's simple fields are ignored.
/// `answers_question` is false unless the call says true.
pub fn part_of(tool: &str, arguments: &Value) -> Result<SupervisorOutcome, String> {
    let Some(takes) = arguments_of(tool) else {
        return Err(format!(
            "{tool} isn't one of the front door's tools: {}.",
            FRONT_TOOLS.join(", ")
        ));
    };
    let given = match arguments {
        Value::Object(m) => m.clone(),
        Value::Null => Map::new(),
        _ => return Err(format!("{tool}: its arguments must be an object.")),
    };
    let unknown: Vec<&str> = given
        .keys()
        .map(String::as_str)
        .filter(|k| !takes.contains(k))
        .collect();
    if !unknown.is_empty() {
        return Err(format!(
            "{tool} takes only {}; not: {}.",
            takes.join(", "),
            unknown.join(", ")
        ));
    }
    // decision: ORCH-771 — the answers to the rest of his message are words, said as written: a string or nothing
    if !matches!(
        given.get(REPLY),
        None | Some(Value::Null) | Some(Value::String(_))
    ) {
        return Err(format!("{tool}: {REPLY} must be a string."));
    }
    // decision: ORCH-777 — the rare fields a call left out get their "not given" value before the form's check
    let mut given = given;
    // decision: RUN-500 — a control given flat (task_id and action beside the rest, as a model may send it) is the
    // control; the call's own control object wins. A control object given without its task_id or action, with them
    // beside it ({"task_id": …, "control": {"action": …, "new_goal": true}}, the replay of 2026-12-02 and live
    // 2026-12-01 14:01), is the same one control: the flat fields fill only what the object leaves out
    if tool == CONTROL {
        let (task, action) = (given.remove("task_id"), given.remove("action"));
        match given.get_mut("control") {
            Some(Value::Object(control)) => {
                if let Some(task) = task {
                    control.entry("task_id").or_insert(task);
                }
                if let Some(action) = action {
                    control.entry("action").or_insert(action);
                }
            }
            None | Some(Value::Null) => {
                if let (Some(task), Some(action)) = (task, action) {
                    given.insert("control".into(), json!({"task_id": task, "action": action}));
                }
            }
            Some(_) => {}
        }
    }
    with_defaults(tool, &mut given);
    let given = given;
    let said = |key: &str| -> Result<String, String> {
        match given.get(key) {
            Some(Value::String(s)) if !ferb_orchestrator::py::strip(s).is_empty() => Ok(s.clone()),
            _ => Err(format!("{tool}: {key} must be a non-empty string.")),
        }
    };
    let mut form = Map::new();
    let mut simple = None;
    let (kind, text) = match tool {
        DISPATCH => {
            let goal = said("goal")?;
            let ack = said("ack")?;
            match given.get("complexity").and_then(Value::as_str) {
                // decision: ORCH-749 — a simple hand-off's task is written by code from its fields, no planner
                Some(SIMPLE) => {
                    simple = Some(simple_task(&given, goal)?);
                    ("task", ack)
                }
                // ORCH-743: the form's own check wants a task for kind "task"; a complex hand-off has none yet (the
                // planner writes it), so its part is checked as a reply and marked a hand-off after
                Some(COMPLEX) => ("reply", ack),
                _ => {
                    return Err(format!(
                        "{tool}: complexity must be \"{SIMPLE}\" or \"{COMPLEX}\"."
                    ))
                }
            }
        }
        ASK => ("clarify", said("question")?),
        SAVE_LOGIN => {
            said("destination")?;
            ("reply", String::new())
        }
        SAVE_SECRET | SHOW_SECRET => {
            said("name")?;
            ("reply", String::new())
        }
        _ => ("reply", String::new()),
    };
    form.insert("kind".into(), json!(kind));
    form.insert("text".into(), json!(text));
    form.insert("answers_question".into(), json!(false));
    if let Some(task) = simple {
        form.insert("task".into(), task);
    }
    for (k, v) in &given {
        // a hand-off's and a question's own fields are read above; the rest of each call is the form's part
        let passed = match tool {
            DISPATCH | ASK | SAVE_LOGIN | SAVE_SECRET | SHOW_SECRET => k == "answers_question",
            _ => true,
        };
        if passed {
            form.insert(k.clone(), v.clone());
        }
    }
    // decision: ORCH-792 — the form's errors as the call's own fields, plainly (never the form's name or a link)
    let mut part = supervisor_outcome_validate_json(&Value::Object(form).to_string())
        .map_err(|e| format!("{tool}: {}", e.plain()))?;
    if tool == DISPATCH {
        part.kind = "task".into();
    }
    // decision: ORCH-795 — a reminder's repeat is set_reminder's own field (no field of Python's form), read beside the
    // form's: "none" or nothing is a one-off
    if tool == SET_REMINDER {
        if let Some(Value::Array(given_timers)) = given.get("timers") {
            for (i, (t, g)) in part.timers.iter_mut().zip(given_timers).enumerate() {
                let text = |k: &str| {
                    g.get(k)
                        .and_then(Value::as_str)
                        .map(|s| ferb_orchestrator::py::strip(s).to_string())
                        .filter(|s| !s.is_empty())
                };
                // decision: ORCH-803 — a repeating reminder's end, read as a schedule's (its unused parts "" and 0)
                let until = match g.get("until") {
                    None | Some(Value::Null) => None,
                    Some(u) => Some(
                        ferb_orchestrator::validate::schedule_until_validate_json(&u.to_string())
                            .map_err(|e| format!("{tool}: timers[{i}].until: {}", e.plain()))?,
                    ),
                };
                match text("repeat").filter(|r| r != "none") {
                    Some(repeat) => {
                        t.repeat = Some(ferb_orchestrator::models::TimerRepeat {
                            repeat,
                            weekday: text("weekday"),
                            every_minutes: g.get("every_minutes").and_then(Value::as_i64),
                            until,
                        });
                    }
                    None if until.is_some() => {
                        return Err(format!(
                            "{tool}: timers[{i}].until: only a reminder that repeats has an end; leave until out, \
                             or give repeat as their words say."
                        ));
                    }
                    None => {}
                }
            }
        }
    }
    let carries = match tool {
        DISPATCH | ASK | SAVE_LOGIN | SAVE_SECRET | SHOW_SECRET => true,
        CONTROL => {
            part.control.is_some()
                || part.answer_question.is_some()
                || !part.conversation_changes.is_empty()
        }
        SET_REMINDER => !part.timers.is_empty() || !part.reminder_cancels.is_empty(),
        SCHEDULE => {
            !part.schedules.is_empty() || !part.schedule_changes.is_empty() || part.show_schedules
        }
        _ => !part.remember.is_empty() || !part.forget.is_empty(),
    };
    if !carries {
        return Err(format!(
            "{tool}: the call carries nothing to do; give at least one of {}.",
            takes
                .iter()
                .filter(|k| **k != "answers_question" && **k != "ack")
                .copied()
                .collect::<Vec<_>>()
                .join(", ")
        ));
    }
    Ok(part)
}

/// ORCH-771: an ending call's `reply` as the model wrote it ("" when it gives none).
/// A front call's text argument, trimmed; None when absent or empty.
fn text_arg(arguments: &Value, key: &str) -> Option<String> {
    arguments
        .get(key)
        .and_then(Value::as_str)
        .map(|s| ferb_orchestrator::py::strip(s).to_string())
        .filter(|s| !s.is_empty())
}

pub fn reply_of(arguments: &Value) -> String {
    arguments
        .get(REPLY)
        .and_then(Value::as_str)
        .unwrap_or_default()
        .to_string()
}

/// A hand-off one worker can do in one go (ORCH-749): code writes its task, no planner call.
pub const SIMPLE: &str = "simple";
/// A hand-off the planner plans from its goal (ORCH-743).
pub const COMPLEX: &str = "complex";
/// The worker type a simple hand-off's task runs on: "default", the configured runtime, which the daemon always offers
/// first (ferb-daemon runtimes `worker_types`) and the answer form's own default (schemas.py `TaskSpec.worker_type`).
pub const SIMPLE_WORKER_TYPE: &str = "default";

/// ORCH-749: a simple hand-off's task, written by code from the call's fields in the answer form's task shape (so the
/// form's own validation fills the rest as for the planner's): the goal and name given, identity owner, the default
/// worker type, no targets, one part (his quote, labelled with the name, answered by the one worker as a task without
/// a plan is, owning the one condition), one outcome condition whose text and owner text are `done_when` and whose
/// check is none (a checker judges it from evidence, as for a condition with no code check), no plan, the folders,
/// earlier results and profiles named. A simple hand-off missing its quote, name or done_when is refused naming it.
fn simple_task(given: &Map<String, Value>, goal: String) -> Result<Value, String> {
    let field = |key: &str| -> Result<String, String> {
        match given.get(key) {
            Some(Value::String(s)) if !ferb_orchestrator::py::strip(s).is_empty() => Ok(s.clone()),
            _ => Err(format!(
                "{DISPATCH}: a simple task needs {key}, a non-empty string ({}).",
                match key {
                    "quote" => "the owner's exact words for it",
                    "name" => "two to five words",
                    _ => "what the result must show",
                }
            )),
        }
    };
    let list = |key: &str| -> Result<Value, String> {
        match given.get(key) {
            None | Some(Value::Null) => Ok(json!([])),
            Some(Value::Array(a)) if a.iter().all(Value::is_string) => Ok(Value::Array(a.clone())),
            Some(_) => Err(format!("{DISPATCH}: {key} must be a list of strings.")),
        }
    };
    let (quote, name, done_when) = (field("quote")?, field("name")?, field("done_when")?);
    // decision: ORCH-749 — the identity PRM-302 gives (ferb for ordinary web work with no profile named, owner when it
    // needs his accounts or names his profile) is the Concierge's to say, as it was the planner's; code takes only these
    let identity = match given.get("identity").and_then(Value::as_str) {
        Some(i @ ("owner" | "ferb")) => i.to_string(),
        _ => {
            return Err(format!(
                "{DISPATCH}: a simple task needs identity, \"ferb\" (FERB's own profile and accounts) or \"owner\" \
                 (his accounts or a profile he names)."
            ))
        }
    };
    Ok(json!({
        "goal": goal,
        "name": name,
        "identity": identity,
        "worker_type": SIMPLE_WORKER_TYPE,
        // what he named, in his words (PRM-346): the worker's and checker's "What the owner named", ORCH-648's browsing
        // question, the recipients a send is checked against
        "targets": {"apps": list("apps")?, "sites": list("sites")?, "paths": list("paths")?,
                    "recipients": list("recipients")?},
        "success_conditions": [
            {"text": done_when, "owner_text": done_when, "check": null, "layer": "outcome"}
        ],
        "plan": null,
        "folders": list("folders")?,
        "keep_tabs_open": false,
        // the one part's answer_step is the one worker's (plans.rs SINGLE), as `part_problems` asks of a part of a
        // task with no plan: a part with neither a direct answer nor an answer step is refused
        "parts": [
            {"id": "p1", "quote": quote, "label": name, "direct": null,
             "answer_step": ferb_orchestrator::plans::SINGLE, "conditions": [0]}
        ],
        "earlier_results": list("earlier_results")?,
        "profiles": list("profiles")?,
    }))
}

/// decision: ORCH-788 (fixes ORCH-787's one ending for every refusal) — what a refused `when` asks of the model, by
/// whose gap it is: a time the owner's words don't give is asked (never picked; ORCH-590's at-the-Mac reminder needs
/// none), a time that has passed is told or asked, and a `when` written in a form code doesn't take is fixed in the
/// call, its forms named.
pub(crate) fn when_fix(e: &ferb_clock::when::WhenError) -> String {
    if e.unsaid() {
        "Their words give no clock time for it: ask the owner what time they mean (chat.ask), never pick one \
         yourself. One they want when they're at their Mac takes when_active true and needs no time."
            .into()
    } else if e.passed() {
        "That time has already passed: tell the owner, or ask them what time they mean.".into()
    } else if e.ambiguous() {
        "A bare hour is morning or evening: give the one their words mean (\"at 7 tonight\" is \"7pm\"), and when \
         they don't say, ask which (chat.ask), never pick one yourself."
            .into()
    } else {
        format!("Fix the call: when takes {}.", ferb_clock::when::WHEN_FORMS)
    }
}

/// An empty answer: a plain reply with no text and nothing else.
pub(crate) fn empty_outcome() -> SupervisorOutcome {
    SupervisorOutcome {
        control: None,
        kind: "reply".into(),
        text: String::new(),
        answers_question: false,
        answer_question: None,
        task: None,
        remember: Vec::new(),
        forget: Vec::new(),
        timers: Vec::new(),
        schedules: Vec::new(),
        schedule_changes: Vec::new(),
        show_schedules: false,
        reminder_cancels: Vec::new(),
        conversation_changes: Vec::new(),
    }
}

/// `into` with `part`'s side entries added after its own (call order), its control or card answer if it holds one.
/// An entry identical to one already in `into` is dropped (ORCH-739): a model that resends a whole call after part of
/// it was accepted never doubles a reminder, a schedule or a memory.
fn add(into: &mut SupervisorOutcome, part: &SupervisorOutcome) {
    fn new_ones<T: Clone + PartialEq>(into: &mut Vec<T>, from: &[T]) {
        for e in from {
            if !into.contains(e) {
                into.push(e.clone());
            }
        }
    }
    into.answers_question |= part.answers_question;
    if part.control.is_some() {
        into.control = part.control.clone();
    }
    if part.answer_question.is_some() {
        into.answer_question = part.answer_question.clone();
    }
    new_ones(&mut into.remember, &part.remember);
    new_ones(&mut into.forget, &part.forget);
    new_ones(&mut into.timers, &part.timers);
    new_ones(&mut into.schedules, &part.schedules);
    new_ones(&mut into.schedule_changes, &part.schedule_changes);
    into.show_schedules |= part.show_schedules;
    new_ones(&mut into.reminder_cancels, &part.reminder_cancels);
    new_ones(&mut into.conversation_changes, &part.conversation_changes);
}

/// A side call's entries, each alone (ORCH-739): (its name in the call, the index its schedule is named by, a part
/// holding only it, with the call's `answers_question`). A control and a card answer are one entry each;
/// `show_schedules` is no entry (it rides on whatever of the call is accepted). Empty for a hand-off or a question,
/// which are checked whole.
fn entries(tool: &str, part: &SupervisorOutcome) -> Vec<(String, usize, SupervisorOutcome)> {
    if !matches!(tool, CONTROL | SET_REMINDER | SCHEDULE | REMEMBER) {
        return Vec::new();
    }
    let base = || SupervisorOutcome {
        answers_question: part.answers_question,
        ..empty_outcome()
    };
    let mut out = Vec::new();
    if let Some(c) = &part.control {
        out.push((
            "control".to_string(),
            0,
            SupervisorOutcome {
                control: Some(c.clone()),
                ..base()
            },
        ));
    }
    if let Some(a) = &part.answer_question {
        out.push((
            "answer_question".to_string(),
            0,
            SupervisorOutcome {
                answer_question: Some(a.clone()),
                ..base()
            },
        ));
    }
    macro_rules! each {
        ($field:ident) => {
            for (i, e) in part.$field.iter().enumerate() {
                out.push((
                    format!("{}[{i}]", stringify!($field)),
                    i,
                    SupervisorOutcome {
                        $field: vec![e.clone()],
                        ..base()
                    },
                ));
            }
        };
    }
    each!(remember);
    each!(forget);
    each!(timers);
    each!(schedules);
    each!(schedule_changes);
    each!(reminder_cancels);
    each!(conversation_changes);
    out
}

/// The accepted parts joined in call order into one answer (kb/plans/front-door.md, "After the run"): kind `task`
/// with the hand-off's task, else `clarify` with a question, else `reply`; its text is the streamed text, else the ack
/// or the question. None when nothing was accepted and nothing was said.
pub fn joined(parts: &[(String, SupervisorOutcome)], streamed: &str) -> Option<SupervisorOutcome> {
    let mut out = empty_outcome();
    let mut said = String::new();
    for (tool, part) in parts {
        add(&mut out, part);
        match tool.as_str() {
            DISPATCH => {
                out.kind = "task".into();
                out.task = part.task.clone();
                said = part.text.clone();
            }
            ASK if out.kind != "task" => {
                out.kind = "clarify".into();
                said = part.text.clone();
            }
            _ => {}
        }
    }
    out.text = if ferb_orchestrator::py::strip(streamed).is_empty() {
        said
    } else {
        streamed.to_string()
    };
    if parts.is_empty() && ferb_orchestrator::py::strip(&out.text).is_empty() {
        return None;
    }
    Some(out)
}

impl Inner {
    /// ORCH-736: one call of the front door's tools, as the gateway hands it over (`task_id` is the run grant's task,
    /// `{request}.lookups`). An answer to FERB's earlier question joins it first (`answers_question`, once per turn);
    /// the arguments are parsed as today's answer form's part; today's checks run on it (`problems` with the side
    /// entries already accepted in this message beside a hand-off, so a part an entry answers is backed;
    /// `side_quote_problems` on the part alone). Err: the problems, one a line, for the model as the tool's error (the
    /// owner sees nothing). Ok: the part is kept on the turn and the model reads a short line. ORCH-739: a side call
    /// (reminders, schedules, memory, a task's control) that fails is checked again entry by entry; when some entries
    /// pass, they are kept and the error names what was taken and what was refused, so the model resends only those.
    pub async fn front_call(
        &self,
        task_id: &str,
        tool: &str,
        arguments: &Value,
    ) -> Result<String, String> {
        let turn = task_id
            .strip_suffix(LOOKUPS)
            .and_then(|rid| self.turn_of(rid));
        // decision: ORCH-797 — a call that ends the turn while a refused part of this message is still open is sent
        // back once, so no part of the message disappears behind a hand-off (live probe H02: a reminder refused, the
        // flight search handed off, and the reminder never set or said); what stays open code says at the end
        if let (Some(turn), true) = (&turn, ENDS_ON.contains(&tool)) {
            let warned = {
                let mut t = turn.lock().unwrap();
                let rid = t.request_id.clone();
                t.front
                    .as_mut()
                    .filter(|f| !f.open.is_empty() && !f.warned)
                    .map(|front| {
                        front.warned = true;
                        let open: Vec<&str> = front.open.iter().map(|o| o.said.as_str()).collect();
                        (rid, open.join(", "))
                    })
            };
            if let Some((rid, open)) = warned {
                // a question can take it in; a hand-off or a secret's call can't, so it is never traded for one
                let or = if tool == ASK {
                    "Make your question cover it too, or send it again fixed"
                } else {
                    "Send it again fixed if his words give what it needs"
                };
                let said = format!(
                    "Not taken yet from this message: {open}. {or}; else FERB tells him it wasn't done. Then make \
                     this call again."
                );
                self.journal(
                    "task.repair",
                    json!({"request_id": rid, "tool": tool, "problems": [said]}),
                    None,
                );
                return Err(said);
            }
        }
        let mut answer = self.front_call_checked(task_id, tool, arguments).await;
        if let Some(turn) = &turn {
            let mut t = turn.lock().unwrap();
            if let Some(front) = t.front.as_mut() {
                let taken = std::mem::take(&mut front.taken_now);
                let asked = asked_for(tool, arguments);
                if !asked.is_empty() {
                    // decision: ORCH-802 (live probe R22, 2026-12-02: a refused cancel was dropped when the next
                    // reminder call was accepted, and "make it 8:30 instead" left two reminders) — a later call stands
                    // only for the entries it carries again (same kind, and the same quote, words or id), not for
                    // every entry its tool's earlier refused call asked
                    front
                        .open
                        .retain(|o| !asked.iter().any(|later| o.carried_by(later)));
                    if answer.is_err() {
                        front.open.extend(
                            asked
                                .into_iter()
                                .filter(|later| !taken.contains(&later.entry)),
                        );
                    }
                }
                // a question the owner is asked after being told what is open is the run's word on it
                if tool == ASK && answer.is_ok() {
                    front.open.clear();
                }
                // decision: ORCH-802 — a side call accepted while an earlier refused entry is still open says so,
                // once, while the model can still send it fixed; code then says what stays open with its lines
                if let Ok(said) = &answer {
                    if !ENDS_ON.contains(&tool) && !front.open.is_empty() && !front.warned {
                        front.warned = true;
                        let open: Vec<String> = front
                            .open
                            .iter()
                            .map(|o| format!("{} {}", o.field, o.said))
                            .collect();
                        answer = Ok(format!(
                            "{said}\nNot taken yet from this message: {}. Send it again fixed if his words give what \
                             it needs; else FERB tells him it wasn't done.",
                            open.join(", ")
                        ));
                    }
                }
            }
        }
        answer
    }

    /// [`Self::front_call`] itself: the call checked and, when it passes, kept on the turn.
    async fn front_call_checked(
        &self,
        task_id: &str,
        tool: &str,
        arguments: &Value,
    ) -> Result<String, String> {
        let turn = task_id
            .strip_suffix(LOOKUPS)
            .and_then(|rid| self.turn_of(rid))
            .ok_or_else(|| "No chat message is being answered for this call.".to_string())?;
        let (emit, accepted) = {
            let t = turn.lock().unwrap();
            let Some(front) = t.front.as_ref() else {
                return Err("No chat message is being answered for this call.".into());
            };
            (front.emit.clone(), front.parts.clone())
        };
        let mut part = part_of(tool, arguments)?;
        if tool == SAVE_LOGIN || tool == SAVE_SECRET {
            return self.front_save_login(&turn, &accepted, part, arguments, tool == SAVE_SECRET);
        }
        if tool == SHOW_SECRET {
            return self.front_show_secret(&turn, part, arguments);
        }
        let had = |name: &str| accepted.iter().any(|(t, _)| t == name);
        if tool == DISPATCH && had(DISPATCH) {
            return Err(
                "One task per message: a task was already handed off for this message.".into(),
            );
        }
        // the same control or card answer sent again (a whole call resent after part of it was refused, ORCH-739) is
        // the one already taken, not a second one
        // decision: ORCH-742 — several stops in one message ("stop all tasks") each stop their task; any other
        // control stays one per message
        let mut extra_stop = None;
        if let Some(c) = &part.control {
            let earlier: Vec<&ferb_orchestrator::models::TaskControl> = accepted
                .iter()
                .filter_map(|(_, p)| p.control.as_ref())
                .collect();
            if earlier.iter().any(|e| *e != c) {
                if c.action == "stop" && earlier.iter().all(|e| e.action == "stop") {
                    extra_stop = Some(c.task_id.clone());
                } else {
                    return Err(
                        "One control per message, except stops: a task was already controlled for this message."
                            .into(),
                    );
                }
            }
        }
        if part.answer_question.is_some()
            && accepted.iter().any(|(_, p)| {
                p.answer_question.is_some() && p.answer_question != part.answer_question
            })
        {
            return Err(
                "One card answer per message: a question was already answered for this message."
                    .into(),
            );
        }
        // decision: ORCH-737 — the earlier question joins the message before its words are checked
        self.join_question(&turn, &part);
        let given = part.clone();
        let mut problems = if tool == DISPATCH {
            let mut backed = part.clone();
            for (_, p) in &accepted {
                add(&mut backed, p);
            }
            let found = self
                .problems(&turn, &mut backed, Some(&emit))
                .map_err(|f| f.message())?;
            part.task = backed.task;
            found
        } else {
            self.problems(&turn, &mut part, Some(&emit))
                .map_err(|f| f.message())?
        };
        problems.extend(
            self.side_quote_problems(&turn, &part)
                .await
                .map_err(|f| f.message())?,
        );
        // decision: ORCH-788 — every entry dry-run as code will apply it, while the model can still fix it or ask
        problems.extend(self.dry_run(&turn, &part, 0).await);
        let rid = turn.lock().unwrap().request_id.clone();
        let mut answer = Ok(match tool {
            DISPATCH => ACCEPTED_TASK,
            ASK => ACCEPTED_QUESTION,
            _ => ACCEPTED,
        }
        .to_string());
        let mut taken_now = Vec::new();
        if !problems.is_empty() {
            // decision: ORCH-739 — a side call's entries are checked one at a time: the ones that pass are kept, the
            // model is told which were refused and why, and resends only those
            let Some((kept, taken, refused)) = self.entries_apart(&turn, tool, &given).await?
            else {
                self.journal(
                    "task.repair",
                    json!({"request_id": rid, "tool": tool, "problems": problems}),
                    None,
                );
                return Err(problems.join("\n"));
            };
            self.journal(
                "task.repair",
                json!({"request_id": rid, "tool": tool, "problems": refused, "accepted": taken}),
                None,
            );
            part = kept;
            answer = Err(format!(
                "Accepted, and already taken (don't send these again): {}. A stop has already taken effect; the rest take effect as this message ends.\n\
                 Refused (send only these again, corrected, or leave them out):\n{}",
                taken.join(", "),
                refused.join("\n")
            ));
            taken_now = taken;
        }
        // decision: ORCH-779 — an accepted stop takes effect now: the first through `route`'s state, told by this
        // turn's reply; a further one as the app's Stop (its end tells it), unless it waits to restart (the turn's end)
        let first_stop = part
            .control
            .as_ref()
            .filter(|c| c.action == "stop" && extra_stop.is_none())
            .map(|c| c.task_id.clone());
        let stop_extra_now = extra_stop
            .as_ref()
            .is_some_and(|id| !self.restart_pending(id));
        let mut t = turn.lock().unwrap();
        let Some(front) = t.front.as_mut() else {
            return Err("No chat message is being answered for this call.".into());
        };
        front.taken_now = taken_now;
        if let Some(task_id) = extra_stop.clone() {
            part.control = None;
            if !stop_extra_now {
                front.stops.push(task_id);
            }
        }
        // ORCH-743: a complex hand-off's goal, which the planner then writes as its task (a simple one carries its task)
        if tool == DISPATCH && part.task.is_none() {
            front.handoff = arguments["goal"].as_str().map(str::to_string);
        }
        // decision: ORCH-771 — the ending call's answers to the rest of his message, said first when the run ends
        if ENDS_ON.contains(&tool) {
            front.reply = reply_of(arguments);
        }
        front.parts.push((tool.to_string(), part));
        drop(t);
        if let Some(task_id) = first_stop {
            self.stop_now(&turn, &task_id);
        }
        if let Some(task_id) = extra_stop.filter(|_| stop_extra_now) {
            self.stop_tree(&task_id);
        }
        answer
    }

    /// GATE-629 (owner 2026-11-29: "yes build it"): the front door's call to save a login. Its destination (and its
    /// name, when given) must be the owner's own words, held by this message or a recent one of his (the one quote
    /// check); code then works out the place ([`crate::flow::Daemon::login_place`]: a site's HTTPS origin or an
    /// installed app, never a guess). One per message. Accepted, it is kept on the turn and its hidden input opens as
    /// the turn's side entries are applied; refused, the model reads why and fixes the call or asks the owner.
    ///
    /// GATE-634: `named` (`chat.save_secret`): a secret saved under the owner's own name for it, tied to no site
    /// ([`NAMED_PLACE`]); its name must be his words. One login or secret per message.
    fn front_save_login(
        &self,
        turn: &Arc<Mutex<Turn>>,
        accepted: &[(String, SupervisorOutcome)],
        part: SupervisorOutcome,
        arguments: &Value,
        named: bool,
    ) -> Result<String, String> {
        if accepted
            .iter()
            .any(|(t, _)| t == SAVE_LOGIN || t == SAVE_SECRET)
        {
            return Err(
                "One login per message: a login was already accepted for this message.".into(),
            );
        }
        if named {
            return self.front_save_named(turn, part, arguments);
        }
        // decision: ORCH-737 — the earlier question joins the message before its words are checked
        self.join_question(turn, &part);
        let text = |key: &str| {
            arguments
                .get(key)
                .and_then(Value::as_str)
                .map(|s| ferb_orchestrator::py::strip(s).to_string())
                .filter(|s| !s.is_empty())
        };
        let destination = text("destination").unwrap_or_default();
        let name = text("name");
        let mut problems = Vec::new();
        if self.owner_said(turn, &destination).is_none() {
            problems.push(format!(
                "destination: “{destination}” isn't in the owner's words: pass the site or app exactly as he wrote \
                 it, or ask him which."
            ));
        }
        if let Some(n) = name.as_deref().filter(|n| !self.named_by_owner(turn, n)) {
            problems.push(format!("{} or leave name out.", not_his_name(n)));
        }
        let rid = turn.lock().unwrap().request_id.clone();
        let found = if problems.is_empty() {
            match self.deps.daemon.login_place(&destination) {
                Ok(found) => Some(found),
                Err(why) => {
                    problems.push(format!("destination: {why}."));
                    None
                }
            }
        } else {
            None
        };
        if found.is_none() {
            // decision: GATE-636 — the refusal names what to do when his words name no site or app at all (live
            // 2026-11-30: a WiFi password was refused four times as a login)
            problems.push(SECRET_FOR_NO_PLACE.into());
        }
        let Some((place, shown)) = found else {
            self.journal(
                "task.repair",
                json!({"request_id": rid, "tool": SAVE_LOGIN, "problems": problems}),
                None,
            );
            return Err(problems.join("\n"));
        };
        let mut t = turn.lock().unwrap();
        let Some(front) = t.front.as_mut() else {
            return Err("No chat message is being answered for this call.".into());
        };
        front.save_logins.push(SaveLogin {
            place,
            shown,
            name: name.unwrap_or_else(|| LOGIN_NAME.to_string()),
            request_id: rid,
        });
        // decision: ORCH-771 — its answers to the rest of his message, said before code's line
        front.reply = reply_of(arguments);
        front.parts.push((SAVE_LOGIN.to_string(), part));
        Ok(ACCEPTED_LOGIN.to_string())
    }

    /// GATE-634: `chat.save_secret`: its name must be the owner's own words (the one quote check); the hidden input
    /// opens for it as the turn's side entries are applied, at [`NAMED_PLACE`].
    fn front_save_named(
        &self,
        turn: &Arc<Mutex<Turn>>,
        part: SupervisorOutcome,
        arguments: &Value,
    ) -> Result<String, String> {
        self.join_question(turn, &part);
        let name = text_arg(arguments, "name").unwrap_or_default();
        let rid = turn.lock().unwrap().request_id.clone();
        if !self.named_by_owner(turn, &name) {
            let problems = vec![format!("{}.", not_his_name(&name))];
            self.journal(
                "task.repair",
                json!({"request_id": rid, "tool": SAVE_SECRET, "problems": problems}),
                None,
            );
            return Err(problems.join("\n"));
        }
        let mut t = turn.lock().unwrap();
        let Some(front) = t.front.as_mut() else {
            return Err("No chat message is being answered for this call.".into());
        };
        front.save_logins.push(SaveLogin {
            place: NAMED_PLACE.to_string(),
            shown: None,
            name,
            request_id: rid,
        });
        front.reply = reply_of(arguments);
        front.parts.push((SAVE_SECRET.to_string(), part));
        Ok(ACCEPTED_LOGIN.to_string())
    }

    /// GATE-634: `chat.show_secret`: the saved secret's name (and a login's site) must be the owner's own words; code
    /// works out a login's place as for saving it, and the entry must be saved (names only, never a value). Accepted,
    /// a card goes into the chat with the turn's side entries; FERB.app's card shows the value after his Touch ID or
    /// Mac password (or the phone's after its lock), so the model never sees it.
    fn front_show_secret(
        &self,
        turn: &Arc<Mutex<Turn>>,
        part: SupervisorOutcome,
        arguments: &Value,
    ) -> Result<String, String> {
        self.join_question(turn, &part);
        let name = text_arg(arguments, "name").unwrap_or_default();
        let site = text_arg(arguments, "site");
        let rid = turn.lock().unwrap().request_id.clone();
        let mut problems = Vec::new();
        if !self.named_by_owner(turn, &name) {
            problems.push(format!("{}.", not_his_name(&name)));
        }
        if let Some(s) = site
            .as_deref()
            .filter(|s| self.owner_said(turn, s).is_none())
        {
            problems.push(format!(
                "site: “{s}” isn't in the owner's words: pass the site or app as he wrote it, or leave it empty."
            ));
        }
        let found = if !problems.is_empty() {
            None
        } else if let Some(s) = site.as_deref() {
            match self.deps.daemon.login_place(s) {
                Ok(found) => Some(found),
                Err(why) => {
                    // decision: GATE-637 — one saved under his own words ("netflix login") is shown by its name
                    problems.push(format!(
                        "site: {why}. A secret saved under his own words for it is shown by that name alone: \
                         leave site out."
                    ));
                    None
                }
            }
        } else {
            Some((NAMED_PLACE.to_string(), None))
        };
        if let Some((place, _)) = &found {
            match self.deps.daemon.secret_saved(place, &name) {
                Ok(true) => {}
                Ok(false) => problems.push(format!(
                    "nothing is saved as “{name}”{}: about.read's saved_logins lists what is saved.",
                    site.as_deref().map(|s| format!(" for {s}")).unwrap_or_default()
                )),
                Err(why) => problems.push(why),
            }
        }
        let Some((place, shown)) = found.filter(|_| problems.is_empty()) else {
            self.journal(
                "task.repair",
                json!({"request_id": rid, "tool": SHOW_SECRET, "problems": problems}),
                None,
            );
            return Err(problems.join("\n"));
        };
        let mut t = turn.lock().unwrap();
        let Some(front) = t.front.as_mut() else {
            return Err("No chat message is being answered for this call.".into());
        };
        front.show_secrets.push(ShowSecret { place, shown, name });
        front.reply = reply_of(arguments);
        front.parts.push((SHOW_SECRET.to_string(), part));
        Ok(ACCEPTED_SHOW.to_string())
    }

    /// decision: GATE-638 (refines GATE-634's "his words"; live probe F7, 2026-12-02: "Wi-Fi password" refused for
    /// "save my wifi password", then a question) — a saved secret's name is a label code shows back at once, never a
    /// destination: it passes when each of its words is one the owner wrote in one message of his (letters and digits
    /// only, case aside: "Wi-Fi password" for "save my wifi password", "router password" for "the password for my
    /// router"). A login's site stays his exact words (GATE-629).
    fn named_by_owner(&self, turn: &Arc<Mutex<Turn>>, name: &str) -> bool {
        let fold = |w: &str| -> String {
            w.chars()
                .filter(|c| c.is_alphanumeric())
                .flat_map(char::to_lowercase)
                .collect()
        };
        let wanted: Vec<String> = name
            .split_whitespace()
            .map(fold)
            .filter(|w| !w.is_empty())
            .collect();
        !wanted.is_empty()
            && self.said_in_chat(turn).iter().any(|said| {
                let have: BTreeSet<String> = said.split_whitespace().map(fold).collect();
                wanted.iter().all(|w| have.contains(w))
            })
    }

    /// decision: ORCH-788 (generalises ORCH-787) — one dry run of a call's entries when the call is made, as code will
    /// apply them as the turn ends, so nothing is accepted and then refused after the turn in code's words: each
    /// reminder's time worked out (ORCH-787's check, its refusal by whose gap it is: a time the owner didn't give is
    /// asked, a time that has passed is told or asked, a `when` written in another form is fixed), each reminder cancel
    /// naming a pending reminder, each schedule change naming a schedule it can change (the schedules port, as it will
    /// apply it), each conversation change naming one of this chat's conversations it can make, a card answer naming an
    /// open question of this chat, a forget naming something FERB remembers, and a simple hand-off's profiles each one
    /// of his (HAND-729). `first`: the place in the call of the part's first entry of each list (an entry checked
    /// alone, ORCH-739, is named by its place in the call).
    pub(crate) async fn dry_run(
        &self,
        turn: &Arc<Mutex<Turn>>,
        part: &SupervisorOutcome,
        first: usize,
    ) -> Vec<String> {
        let repr = |s: &str| ferb_orchestrator::py::repr_str(s);
        let now = self.deps.clock.now();
        let session = turn.lock().unwrap().session.clone();
        let mut out = Vec::new();
        for (i, it) in part.timers.iter().enumerate() {
            // decision: ORCH-803 — a repeating reminder's end is worked out as a schedule's, at the call
            if let Some(u) = it.repeat.as_ref().and_then(|r| r.until.as_ref()) {
                let end = super::super::schedules_chat::clock_when(&u.when());
                if let Err(e) = ferb_clock::when::end_at(&end, &now, &self.deps.clock.zone()) {
                    out.push(format!(
                        "timers[{}] ({}) until: {}. {}",
                        first + i,
                        repr(&it.message),
                        e.message(),
                        when_fix(&e)
                    ));
                    continue;
                }
            }
            if let Err(e) = self.reminder_time(it, &now, it.when_active) {
                out.push(format!(
                    "timers[{}] ({}): {}. {}",
                    first + i,
                    repr(&it.message),
                    e.message(),
                    when_fix(&e)
                ));
            }
        }
        for (i, rc) in part.reminder_cancels.iter().enumerate() {
            // as the cancel applies it (a reminder or a timer, still to come): `reminder_cancel_from_chat`
            let found = self.timers(|t| t.get(&rc.id)).ok().flatten();
            let live = found.is_some_and(|t| {
                (t.kind == "reminder" || t.kind == "timer")
                    && (t.state == "pending" || t.state == "claimed")
            });
            if !live {
                out.push(format!(
                    "reminder_cancels[{}] {}: no reminder or timer still to come has that id: cancel one the \
                     reminders list names, by its id.",
                    first + i,
                    repr(&rc.id)
                ));
            }
        }
        // an edit is the schedules port's already (side_quote_problems); the other changes are asked of it here
        let changes: Vec<super::super::schedules_chat::Entry> = part
            .schedule_changes
            .iter()
            .filter(|ch| ch.action != "edit")
            .cloned()
            .map(|ch| super::super::schedules_chat::Entry::Change(Box::new(ch)))
            .collect();
        if !changes.is_empty() {
            if let Some(port) = self.deps.daemon.schedules_chat() {
                for entry in changes {
                    out.extend(port.problems(entry).await);
                }
            }
        }
        if !part.conversation_changes.is_empty() {
            // as `side_entries_named` applies them: one of this chat's conversations, a resume only of an approved one
            let permitted = self
                .continuity(|c| c.task_ids(&session))
                .unwrap_or_default();
            for (i, c) in part.conversation_changes.iter().enumerate() {
                let name = format!("conversation_changes[{}] {}", first + i, repr(&c.id));
                let Ok(row) = self.conversations().get(&c.id) else {
                    out.push(format!(
                        "{name}: FERB holds no conversation with that id: change one the open items list."
                    ));
                    continue;
                };
                let text = |k: &str| row.get(k).map(ferb_py::value::py_str).unwrap_or_default();
                if !permitted.contains(&text("tree_id")) {
                    out.push(format!(
                        "{name}: that conversation belongs to another chat, so it can't be changed from this one."
                    ));
                } else if c.action == "resume"
                    && (!row.get("approval_id").is_some_and(ferb_py::value::truthy)
                        || text("status") == "declined")
                {
                    out.push(format!(
                        "{name}: it was never approved or was declined, so it can't resume: carrying it on needs \
                         a new task."
                    ));
                }
            }
        }
        if let Some(a) = &part.answer_question {
            // as `answer` reads it: an open question of this chat that chat can answer, still waiting
            let ap = self
                .deps
                .daemon
                .approval(&a.approval_id)
                .filter(|ap| {
                    ap.kind == "owner_question" && super::super::answer::routable(&ap.capability)
                })
                .filter(|ap| self.question_in(&session, &ap.task_id));
            match ap {
                None => out.push(format!(
                    "answer_question {}: no open question of this chat has that id: answer one the open questions \
                     list gives with its id, or leave answer_question out (a reply to FERB's own question is \
                     answers_question).",
                    repr(&a.approval_id)
                )),
                Some(ap) if ap.state != ferb_gateway::questions::State::Pending => {
                    out.push(format!(
                        "answer_question {}: that question isn't waiting for an answer any more: leave \
                         answer_question out.",
                        repr(&a.approval_id)
                    ))
                }
                Some(_) => {}
            }
        }
        for (i, wanted) in part.forget.iter().enumerate() {
            if self.deps.daemon.memory_known(&wanted.item_id) == Some(false) {
                out.push(format!(
                    "forget[{}] {}: FERB remembers nothing with that id: look it up (memory.read) and forget it by \
                     its id.",
                    first + i,
                    repr(&wanted.item_id)
                ));
            }
        }
        if let Some(task) = part.task.as_ref().filter(|t| !t.profiles.is_empty()) {
            out.extend(self.profile_problems(&task.profiles));
        }
        out
    }

    /// HAND-729 as the task's start applies it (browse.rs `owners_own`), at the call: a named profile that is none of
    /// the owner's profiles FERB can see goes back, so the model can name one as the list does, ask, or leave it out,
    /// instead of the task going on as if none was named. Which profile his words mean is the model's reading.
    fn profile_problems(&self, named: &[String]) -> Vec<String> {
        if !self.deps.daemon.owner_profiles(named).is_empty() {
            return Vec::new();
        }
        vec![format!(
            "profiles {}: none of them is one of the owner's browser profiles FERB can see: name it as the browser \
             profiles list does, or leave profiles out.",
            ferb_py::json::dumps_utf8(&json!(named))
        )]
    }

    /// ORCH-739: a side call that failed its checks, its entries checked one at a time (each alone, as the whole call
    /// was). Some((the call with only the entries that passed, their names, the refused ones' lines: each name, then
    /// its problems)) when some passed and some didn't; None when the call is checked whole (a hand-off, a question,
    /// one entry), when no entry passed, or when every entry passed alone (the whole call's problems stand, as
    /// before).
    async fn entries_apart(
        &self,
        turn: &Arc<Mutex<Turn>>,
        tool: &str,
        given: &SupervisorOutcome,
    ) -> Result<Option<(SupervisorOutcome, Vec<String>, Vec<String>)>, String> {
        let each = entries(tool, given);
        if each.len() < 2 {
            return Ok(None);
        }
        let mut kept = SupervisorOutcome {
            answers_question: given.answers_question,
            show_schedules: given.show_schedules,
            ..empty_outcome()
        };
        let (mut accepted, mut refused, mut advised) = (Vec::new(), Vec::new(), false);
        for (name, first, mut one) in each {
            let mut found = self
                .problems(turn, &mut one, None)
                .map_err(|f| f.message())?;
            found.extend(
                self.side_quote_problems_at(turn, &one, first)
                    .await
                    .map_err(|f| f.message())?,
            );
            found.extend(self.dry_run(turn, &one, first).await);
            if found.is_empty() {
                add(&mut kept, &one);
                accepted.push(name);
                continue;
            }
            refused.push(format!("{name}:"));
            for line in found {
                if line == super::QUOTE_ADVICE {
                    advised = true;
                } else {
                    refused.push(line);
                }
            }
        }
        if accepted.is_empty() || refused.is_empty() {
            return Ok(None);
        }
        if advised {
            refused.push(super::QUOTE_ADVICE.into());
        }
        Ok(Some((kept, accepted, refused)))
    }

    /// ORCH-735: the front door's run of a turn, in place of `supervise` and its repair: the planner's blocks, the
    /// shared rules with `concierge.md`, no answer form, the lookups and the front tools on a grant that may act,
    /// text through `PlainReply`, a lookup's start shown as the turn's `progress` line, and the run ended on an
    /// accepted hand-off or question. The accepted parts joined; the one cross-part check (`unbacked_parts`) runs on the whole.
    pub(super) async fn front_decide(
        &self,
        turn: &Arc<Mutex<Turn>>,
        emit: &Emit,
        cancel: &Cancel,
    ) -> Flow<SupervisorOutcome> {
        let rid = turn.lock().unwrap().request_id.clone();
        let held = turn.lock().unwrap().prepare.take();
        let mut prep = held.unwrap_or_else(|| Prepare::start(self, &rid, false));
        let (rt, ctx, sourced, lookups) = match self.planner_blocks(turn, None, "", &mut prep, true)
        {
            Ok(b) => b,
            Err(e) => {
                prep.finish(self, Some(&e));
                return Err(e);
            }
        };
        prep.finish(self, None);
        let span = self.span_start(
            "model.turn",
            None,
            None,
            None,
            json!({"role": "supervisor", "request_id": rid, "repair": false, "front_door": true}),
        );
        // decision: ORCH-732 — the time to the owner's first word, as the planner's call records it
        let first_text: Arc<Mutex<Option<f64>>> = Arc::default();
        // decision: APP-1156 — the turn's waiting words: a lookup's line in their place, and FERB's first words end them
        let waiting = turn.lock().unwrap().waiting.clone();
        let plain = {
            let emit = emit.clone();
            let first = first_text.clone();
            let clock = self.deps.clock.clone();
            let waiting = waiting.clone();
            Arc::new(Mutex::new(PlainReply::new(
                self.deps.redactor.clone(),
                self.deps.policy.clone(),
                Arc::new(move |v: Value| {
                    if text_frame(&v) {
                        first
                            .lock()
                            .unwrap()
                            .get_or_insert_with(|| clock.monotonic());
                        if let Some(w) = &waiting {
                            w.said();
                        }
                    }
                    let _ = emit.send(v);
                }),
            )))
        };
        let streamed: Arc<Mutex<String>> = Arc::default();
        let usage: Arc<Mutex<Map<String, Value>>> = Arc::default();
        let call_timing: Arc<Mutex<Map<String, Value>>> = Arc::default();
        let mut clocked = {
            let clock = self.deps.clock.clone();
            ferb_core::timing::Steps::new(Box::new(move || clock.monotonic()))
        };
        let offered: Vec<String> = lookups
            .iter()
            .cloned()
            .chain(FRONT_TOOLS.iter().map(|n| n.to_string()))
            .chain(self.front_direct(&rid))
            .collect();
        turn.lock().unwrap().front = Some(FrontRun {
            parts: Vec::new(),
            stops: Vec::new(),
            save_logins: Vec::new(),
            show_secrets: Vec::new(),
            handoff: None,
            emit: emit.clone(),
            reply: String::new(),
            said: None,
            open: Vec::new(),
            warned: false,
            taken_now: Vec::new(),
        });
        let (token, looker) = self.lookup_grant(turn, &span, &offered, true);
        let system = self.system_for_request("concierge.md", false, &[], &rid);
        clocked.mark("ferb_before");
        let task = Task {
            id: rid.clone(),
            parent_id: None,
            goal: "chat turn".into(),
            device_id: self.deps.device_id.clone(),
            identity: Identity::Owner,
            scopes: Default::default(),
            role: TaskRole::Mixed,
            request_id: rid.clone(),
            success_conditions: Vec::new(),
            deadline: None,
        };
        let images = turn.lock().unwrap().planner_images();
        let on_tool_event = {
            let me = self.me();
            let plain = plain.clone();
            let turn = turn.clone();
            let emit = emit.clone();
            let streamed = streamed.clone();
            Arc::new(move |data: &Value| {
                let name = data.get("name").and_then(Value::as_str).unwrap_or("");
                match data.get("phase").and_then(Value::as_str) {
                    // a lookup's start: the turn's live line, as the walk of a plan's folders shows it (ORCH-625), in
                    // its own words (ORCH-765)
                    Some("started") if PLANNER_TOOLS.contains(&name) => {
                        let text = super::waiting::lookup_text(&me, name, data);
                        match &waiting {
                            Some(w) => w.lookup(&text),
                            None => {
                                let _ = emit.send(json!({"type": "progress", "text": text,
                                    "planning": true, "started_at": me.now_iso()}));
                            }
                        }
                    }
                    // decision: APP-1156 — a lookup's end: the waiting words go on
                    Some("completed") if PLANNER_TOOLS.contains(&name) => {
                        if let Some(w) = &waiting {
                            w.looked();
                        }
                    }
                    // the hand-off's ack, shown only once code accepted the call; a refused one is withdrawn
                    Some("completed") if name == DISPATCH => {
                        if data.get("error") == Some(&Value::Bool(false)) {
                            let held = turn.lock().unwrap().front.as_ref().and_then(|f| {
                                f.parts
                                    .iter()
                                    .rev()
                                    .find(|(t, _)| t == DISPATCH)
                                    .map(|(_, p)| (p.text.clone(), f.reply.clone()))
                            });
                            if let Some((ack, reply)) = held {
                                // decision: ORCH-772 — his other answers first, then the ack: as the plan event will
                                // read, and said once (the same words are never said again after the run)
                                let so_far = streamed.lock().unwrap().clone();
                                let said = me.front_said(&reply, &[&so_far, &ack]);
                                {
                                    let mut t = turn.lock().unwrap();
                                    if let Some(f) = t.front.as_mut() {
                                        f.said = Some(said.clone());
                                    }
                                }
                                let mut p = plain.lock().unwrap();
                                p.said_first(&said);
                                p.ack(&ack);
                                p.ack_end(&ack);
                            }
                        } else {
                            plain.lock().unwrap().withdraw();
                        }
                    }
                    _ => {}
                }
            }) as ferb_worker::worker::OnEvent
        };
        let hooks = CallHooks {
            on_delta: Some({
                let plain = plain.clone();
                let streamed = streamed.clone();
                Arc::new(move |t: &str| {
                    streamed.lock().unwrap().push_str(t);
                    plain.lock().unwrap().feed(t);
                }) as ferb_worker::worker::OnText
            }),
            on_usage: Some({
                let usage = usage.clone();
                Arc::new(move |m: Map<String, Value>| usage.lock().unwrap().extend(m))
            }),
            notify: None,
            on_tool: Some({
                let plain = plain.clone();
                Arc::new(move || plain.lock().unwrap().restart()) as Arc<dyn Fn() + Send + Sync>
            }),
            on_timing: Some({
                let t = call_timing.clone();
                Arc::new(move |m: Map<String, Value>| t.lock().unwrap().extend(m))
            }),
            on_tool_event: Some(on_tool_event),
            fresh_run: false,
        };
        let ctx = self.context_final(&rid, ctx);
        let worker = self.worker.get().expect("the worker").clone();
        let call = Call {
            task: &task,
            system,
            context: ctx.clone(),
            token: &token,
            parent_span: &span,
            tree: None,
            worker_id: "",
            images,
            hooks,
            retry_silent: false,
            ends_on: ENDS_ON.iter().map(|n| n.to_string()).collect(),
        };
        let ran = tokio::select! {
            r = worker.run_call(&rt, call) => Some(r),
            _ = cancel.wait() => None,
        };
        clocked.mark("model_call");
        // the run is over: a call still on its way finds no run open
        let (parts, stops, handoff, (save_logins, show_secrets), reply, said_live, open) = turn
            .lock()
            .unwrap()
            .front
            .take()
            .map(|f| {
                (
                    f.parts,
                    f.stops,
                    f.handoff,
                    (f.save_logins, f.show_secrets),
                    f.reply,
                    f.said,
                    if f.warned {
                        f.open.into_iter().map(|o| o.said).collect()
                    } else {
                        Vec::new()
                    },
                )
            })
            .unwrap_or_default();
        // decision: ORCH-797 — what of his message stayed open after the run was told: code says it with the turn's
        // other lines (a run that ended in its own reply said it there)
        turn.lock().unwrap().unapplied = open;
        // ORCH-743: the planner writes the hand-off's task (decide), its tail naming this goal
        turn.lock().unwrap().handoff = handoff;
        let streamed = streamed.lock().unwrap().clone();
        let timing = |clocked: &ferb_core::timing::Steps| -> Value {
            let mut t = clocked.facts();
            let call = call_timing.lock().unwrap().clone();
            if !call.is_empty() {
                t.insert("call".into(), Value::Object(call));
            }
            // decision: ORCH-732 — once per turn, on the call that sent its first text frame: ms from its intake
            let sent = *first_text.lock().unwrap();
            if let Some(sent) = sent {
                let mut held = turn.lock().unwrap();
                if let (false, Some(intake)) = (held.first_text_told, held.intake_at) {
                    held.first_text_told = true;
                    let ms = ((sent - intake) * 1000.0).round_ties_even() as i64;
                    t.insert("first_text_ms".into(), json!(ms));
                }
            }
            Value::Object(t)
        };
        let calls: Vec<&str> = parts.iter().map(|(t, _)| t.as_str()).collect();
        let failure = match &ran {
            None => Some(Failure::Cancelled),
            Some(Err(e)) => Some(Failure::Worker(e.clone())),
            Some(Ok(_)) => None,
        };
        // a cancelled run (a newer message restarts the turn) or a failed one that left nothing accepted: today's
        // failure; a failed run keeps the parts code already accepted
        if let Some(f) = failure
            .clone()
            .filter(|f| *f == Failure::Cancelled || parts.is_empty())
        {
            plain.lock().unwrap().abort();
            if matches!(f, Failure::Cancelled) {
                let mut call = call_timing.lock().unwrap();
                if call.is_empty() {
                    let mut steps = Map::new();
                    for step in ["prepare", "start", "stream", "close"] {
                        steps.insert(step.into(), json!(0));
                    }
                    call.insert("steps_ms".into(), Value::Object(steps));
                    call.insert("total_ms".into(), json!(0));
                    call.insert("model_calls".into(), json!(0));
                }
            }
            self.span_finish(
                &span,
                Some(json!({"text": "", "timing": timing(&clocked)})),
                Some(&format!("{}: {}", f.class(), f.message())),
                None,
                None,
            );
            self.lookups_read(turn);
            self.lookups_end(&rid, &looker);
            self.front_released(&rid);
            self.early_stop_untold(turn);
            if let Failure::Worker(we @ ferb_worker::Error::Service(s)) = &f {
                if matches!(s.kind, ferb_worker::errors::ServiceKind::Image)
                    && !turn.lock().unwrap().planner_images().is_empty()
                {
                    // ORCH-524, L12: a model that won't take the screenshot must not fail the message: once more
                    // without it, as the planner's call does
                    self.journal(
                        "screen.image_refused",
                        json!({"request_id": rid, "error": we.to_string()}),
                        None,
                    );
                    self.withhold_images(turn);
                    return Box::pin(self.front_decide(turn, emit, cancel)).await;
                }
            }
            return Err(f);
        }
        // GATE-629: the run's accepted logins open with the turn's side entries (a cancelled run's never do)
        turn.lock().unwrap().save_logins = save_logins;
        // GATE-634: the secrets to show, posted as cards with the same side entries
        turn.lock().unwrap().show_secrets = show_secrets;
        // the plain answer: what streamed, else (a runtime that streamed nothing) the run's own answer, unless the
        // run ended on its hand-off or question (its answer is then that call's record)
        let ended = parts.iter().any(|(t, _)| ENDS_ON.contains(&t.as_str()));
        let final_ = match &ran {
            Some(Ok(text)) => text.clone(),
            _ => String::new(),
        };
        let text = if !streamed.is_empty() || ended {
            streamed.clone()
        } else {
            final_.clone()
        };
        plain.lock().unwrap().finish(&text);
        // decision: ORCH-771 — the ending call's answers to the rest of his message, as shown with its ack (a hand-off),
        // else made ready now: said first when the turn shows its task, its question or code's line
        let said = match said_live {
            Some(said) => said,
            None => {
                let own = parts
                    .iter()
                    .rev()
                    .find(|(t, _)| ENDS_ON.contains(&t.as_str()))
                    .map(|(_, p)| p.text.clone())
                    .unwrap_or_default();
                self.front_said(&reply, &[&streamed, &own])
            }
        };
        self.after_decision(turn, &ctx, &sourced);
        self.lookups_read(turn);
        clocked.mark("ferb_after");
        let held = usage.lock().unwrap().clone();
        let mut kept = Map::new();
        for k in [
            "input_tokens",
            "cached_input_tokens",
            "cache_write_tokens",
            "output_tokens",
            "reasoning_tokens",
        ] {
            if let Some(v) = held.get(k) {
                kept.insert(k.into(), v.clone());
            }
        }
        let error = failure.map(|f| format!("{}: {}", f.class(), f.message()));
        // decision: ORCH-742 — the message's further stops, each as the app's Stop (its end is told in its own task's
        // answer); the first control goes through `route` as any control does
        for task_id in &stops {
            if self.restart_pending(task_id) {
                self.call_off_restart(task_id, Some(&rid));
            } else {
                self.stop_tree(task_id);
            }
        }
        let decided = joined(&parts, &text);
        let mut output = Map::new();
        output.insert("text".into(), json!(final_));
        output.insert("calls".into(), json!(calls));
        if let Some(d) = &decided {
            // what the run decided, in the planner's answer form as its span holds it (`ferb trace`, episodes)
            output.insert("decided".into(), json!(dump_json_supervisor_outcome(d)));
        }
        if !said.is_empty() {
            // ORCH-772: what the owner is told first, beside what the run decided
            output.insert(REPLY.into(), json!(said));
        }
        output.insert("usage".into(), Value::Object(kept));
        output.insert("timing".into(), timing(&clocked));
        self.span_finish(
            &span,
            Some(Value::Object(output)),
            error.as_deref(),
            None,
            None,
        );
        self.lookups_end(&rid, &looker);
        self.front_released(&rid);
        let Some(out) = decided else {
            // nothing accepted and nothing said: today's empty answer
            return Err(Failure::Worker(ferb_worker::Error::value(
                "runtime finished without an answer",
            )));
        };
        // the one check that looks across parts (a task part an entry of this message answers, ORCH-736): every other
        // check already ran on its own call, so a hand-off's folders, inputs and earlier results aren't read twice
        let problems = self.unbacked_parts(turn, &out);
        if !problems.is_empty() {
            self.journal(
                "chat.failed",
                json!({"request_id": rid, "why": "the front door's accepted calls are invalid together",
                       "problems": problems}),
                None,
            );
            return Err(Failure::PlanRejected(problems));
        }
        turn.lock().unwrap().front_reply = said;
        Ok(out)
    }

    /// ORCH-772: the front door's `reply` as the owner reads it, or "" for nothing to say: shown once, so it is left out
    /// when what is already shown (`shown`: the text streamed before the call, the ack or the question) holds it, and
    /// a line or paragraph of it that is exactly one of those is taken out (ORCH-549's `without_whole`); then the checks
    /// a plain reply's words get (`exit`): the conversation's labels taken off, redacted, and a line in the form of
    /// FERB's own checks marked (GATE-581). The quote check is for the call's own fields; these words quote nothing.
    pub fn front_said(&self, reply: &str, shown: &[&str]) -> String {
        let mut said = ferb_orchestrator::py::strip(reply).to_string();
        for seen in shown {
            let seen = ferb_orchestrator::py::strip(seen);
            if said.is_empty() || (!seen.is_empty() && seen.contains(said.as_str())) {
                return String::new();
            }
            said = crate::lines::without_whole(&said, seen);
        }
        if ferb_orchestrator::py::strip(&said).is_empty() {
            return String::new();
        }
        let redacted = self.redact_text(&crate::lines::without_history_labels(&said));
        ferb_policy::confirm::reply_lines(&redacted)
    }
}

/// ORCH-743: the front door's answer with the task the planner wrote for its hand-off. The front door's own effects
/// (side entries, a control, a card answer) and its ack stand; the planner's side entries are dropped (they were the
/// front door's to make). When the planner asks or replies instead of writing a task, its words stand.
pub fn with_task(front: SupervisorOutcome, planned: SupervisorOutcome) -> SupervisorOutcome {
    if planned.kind == "task" && planned.task.is_some() {
        return SupervisorOutcome {
            kind: "task".into(),
            task: planned.task,
            ..front
        };
    }
    SupervisorOutcome {
        kind: planned.kind,
        text: planned.text,
        task: planned.task,
        control: front.control.or(planned.control),
        answer_question: front.answer_question.or(planned.answer_question),
        ..front
    }
}
