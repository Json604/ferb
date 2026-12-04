//! The deliberate differences from the Python recordings that the replay harnesses (tests/support_control,
//! tests/replay/harness.rs, ferbd's tests/chat_replay.rs) apply before comparing, each naming its decision (ENG-6, ENG-17).
#![allow(dead_code)]

use serde_json::Value;

/// APP-1159 (owner 2026-12-01, "A and B"; a deliberate difference): a single ask whose plan has two steps shows them as
/// its checklist (CHECKLIST_STEPS two; three in the Python code the recordings came from). The recordings have no
/// checklist for a two-step plan, so a `checklist` member of exactly two steps is taken out of what the port wrote
/// (stream frames, replies, stored JSON, at any depth and inside JSON text) before it is compared; nothing else
/// changes, and a checklist of three or more is compared as recorded. Text that loses one is written again as Python's
/// json.dumps would (ASCII-escaped when it was, else as UTF-8).
///
/// APP-1165 (a deliberate difference, journal 358): a failed answer or task end carries the fix FERB offers (`fix`, an
/// object with its `kind` and `label`); the recordings have none, so it is taken out the same way, at any depth and
/// inside JSON text. A `fix` that is a string (runtimes.status's words for a runtime) is compared as recorded.
///
/// GATE-640, ORCH-821 (a deliberate difference, journal 376): a question (an object with an `approval_id`) carries the
/// facts the redesign's cards draw (`ferb_gateway::questions::LAB_KEYS`); the recordings have none, so they are taken
/// out the same way.
///
/// APP-1197, GATE-641 (deliberate differences, journal 376): the frame a message's entry is made from and the entry's
/// body say what he gave (`given`), and an answered question's record and entry say why code closed it (`why`:
/// "stopped") and the phone an answer came from (`from`); the recordings and the engine's own goldens written before
/// have none, so they are taken out the same way. The stream's own ack never has `given` (reply_to.rs asserts it).
// decision: APP-1159, APP-1165
pub fn app_1159_text(text: &str) -> String {
    if !["checklist", "fix", "approval_id", "\"given\"", "\"how\""]
        .iter()
        .any(|k| text.contains(k))
    {
        return text.to_string();
    }
    match serde_json::from_str::<Value>(text) {
        Ok(v @ (Value::Object(_) | Value::Array(_))) => {
            let out = app_1159(&v);
            if out == v {
                text.to_string()
            } else if text.is_ascii() {
                ferb_py::json::dumps(&out)
            } else {
                ferb_py::json::dumps_utf8(&out)
            }
        }
        _ => text.to_string(),
    }
}

/// APP-1159's difference on a stored chat entry (ferb-core chat_entry): a plan's two-step checklist is `null`, as the
/// entries projected from the recordings have it.
pub fn app_1159_entry(entry: &mut Value) {
    // APP-1165: an answer's fix is left out, as the recordings have none
    if let Some(body) = entry.get_mut("body").and_then(Value::as_object_mut) {
        if body.get("fix").is_some_and(offered_fix) {
            body.remove("fix");
        }
        // decision: APP-1197 — what he gave as facts, in the message's entry only (journal 376): not in the goldens
        if body.get("given").is_some_and(Value::is_array) {
            body.shift_remove("given");
        }
        // decision: GATE-641 — a closed question says why code closed it and the phone an answer came from
        if let Some(answer) = body.get_mut("answer").and_then(Value::as_object_mut) {
            answer.shift_remove("why");
            answer.shift_remove("from");
        }
    }
    if let Some(c) = entry
        .get_mut("body")
        .and_then(|b| b.get_mut("checklist"))
        .filter(|c| {
            c.get("steps")
                .and_then(Value::as_array)
                .is_some_and(|s| s.len() == 2)
        })
    {
        *c = Value::Null;
    }
}

/// APP-1159's difference on a value: every two-step `checklist` member taken out, at any depth and inside JSON text.
pub fn app_1159(v: &Value) -> Value {
    fn two_steps(x: &Value) -> bool {
        x.get("steps")
            .and_then(Value::as_array)
            .is_some_and(|s| s.len() == 2)
    }
    match v {
        Value::Object(m) => Value::Object(
            m.iter()
                .filter(|(k, x)| !(k.as_str() == "checklist" && two_steps(x)))
                .filter(|(k, x)| !(k.as_str() == "fix" && offered_fix(x)))
                // decision: GATE-640, ORCH-821 — a question's facts for the redesign's cards are not Python's
                .filter(|(k, _)| {
                    !(m.contains_key("approval_id")
                        && ferb_gateway::questions::LAB_KEYS.contains(&k.as_str()))
                })
                // decision: APP-1197 — what he gave, on the frame the message's entry is made from and in its body
                .filter(|(k, x)| {
                    !(k.as_str() == "given"
                        && x.is_array()
                        && (m.get("type").is_some_and(|t| t == "ack")
                            || m.contains_key("attachments")))
                })
                // decision: GATE-641 — why code closed a question and the phone an answer came from, on the
                // answered record and the entry's answer
                .filter(|(k, x)| {
                    !(m.contains_key("state")
                        && (m.contains_key("approval_id") || m.contains_key("how"))
                        && ((k.as_str() == "why" && *x == "stopped")
                            || (k.as_str() == "from" && x.get("device").is_some())))
                })
                .map(|(k, x)| (k.clone(), app_1159(x)))
                .collect(),
        ),
        Value::Array(a) => Value::Array(a.iter().map(app_1159).collect()),
        Value::String(s) => Value::String(app_1159_text(s)),
        other => other.clone(),
    }
}

/// APP-1165: a fix FERB offers (ferb-core `fix::Fix`): an object with its kind and words.
fn offered_fix(x: &Value) -> bool {
    x.get("kind").is_some_and(Value::is_string) && x.get("label").is_some_and(Value::is_string)
}

fn s(v: &Value) -> String {
    v.as_str().map(str::to_string).unwrap_or_default()
}

/// ORCH-650 (fixed against Python): a check reads the owner's answers to its step's questions in a block of its own,
/// which Python's checker never had. A call is compared without that block; the blocks taken out are kept, so a
/// scenario where the owner answered a step's question asserts its check had them.
// decision: ORCH-650
pub fn without_step_answers(parts: &Value, taken: &mut Vec<String>) -> Value {
    let Some(list) = parts.as_array() else {
        return parts.clone();
    };
    let (block, rest): (Vec<Value>, Vec<Value>) = list.iter().cloned().partition(|p| {
        p.as_str()
            .is_some_and(|t| t.starts_with("Layer 6 — FERB's questions to the owner in this step"))
    });
    taken.extend(block.iter().map(s));
    Value::Array(rest)
}

/// GATE-641 (a deliberate difference, journal 376): the journal's `question.answered` row says the phone an answer
/// came from (`from`) and why code closed a question (`why`); Python's row had neither. The written row is compared
/// without them when the recorded row has none.
// decision: GATE-641
pub fn answered_how(cols: &[String], python: &[Value], rust: &mut [Value]) {
    let (Some(k), Some(d)) = (
        cols.iter().position(|c| c == "kind"),
        cols.iter().position(|c| c == "data_json"),
    ) else {
        return;
    };
    if rust[k] != "question.answered" || python[k] != "question.answered" {
        return;
    }
    let (Some(want), Some(got)) = (python[d].as_str(), rust[d].as_str()) else {
        return;
    };
    let Ok(Value::Object(mut row)) = serde_json::from_str::<Value>(got) else {
        return;
    };
    for key in ["from", "why"] {
        if !want.contains(&format!("\"{key}\"")) {
            row.shift_remove(key);
        }
    }
    let out = Value::Object(row);
    rust[d] = Value::String(if got.is_ascii() {
        ferb_py::json::dumps(&out)
    } else {
        ferb_py::json::dumps_utf8(&out)
    });
}

/// RUN-465 (fixed against Python): a worker run the owner's pause cut is recorded as paused ("paused by you",
/// cancelled, no error) and its episode step says so; Python recorded "The report from this attempt wasn't usable:
/// runtime finished without an answer." as a failure (`stop_while_paused`). A recorded row with that failure is
/// compared as the paused one when the written row is the paused one; nothing else changes.
// decision: RUN-465
pub fn paused_run(table: &str, cols: &[String], python: &mut [Value], rust: &[Value]) {
    const FAILED: &str =
        "The report from this attempt wasn't usable: runtime finished without an answer.";
    // the owner's pause, and FERB's own (a closed tab's question: `owner_closed_tab`)
    const PAUSED: [&str; 2] = ["paused by you", "paused by FERB to ask you"];
    let at = |name: &str| cols.iter().position(|c| c == name);
    let text = |v: &Value| v.as_str().unwrap_or("").to_string();
    match table {
        "spans" => {
            let (Some(out), Some(err)) = (at("output_json"), at("error")) else {
                return;
            };
            let (p, r) = (text(&python[out]), text(&rust[out]));
            let paused = PAUSED
                .iter()
                .any(|w| r.contains(&format!(r#""result": "{w}", "status": "cancelled""#)));
            if p.contains(FAILED) && paused {
                python[out] = rust[out].clone();
                python[err] = Value::Null;
            }
        }
        "episodes" => {
            let Some(steps) = at("steps_json") else {
                return;
            };
            let from = format!("worker reported failed: {FAILED}");
            for w in PAUSED {
                let to = format!("stopped: {w}");
                if text(&python[steps]).contains(&from) && text(&rust[steps]).contains(&to) {
                    python[steps] = Value::String(text(&python[steps]).replace(&from, &to));
                }
            }
        }
        _ => {}
    }
}

pub const STEP_ANSWERS: &str = "Layer 6 — FERB's questions to the owner in this step";

/// ORCH-650: a text with the step-answer block taken out and the context budget's estimate (which counts it) left
/// unnumbered, for the comparison with Python's.
pub fn answers_out(t: &str) -> String {
    let mut t = t.to_string();
    if let Some(at) = t.find(STEP_ANSWERS) {
        let close = t[at..].find("</untrusted-data id=").map(|c| at + c);
        if let Some(close) = close {
            let end = t[close..].find('>').map_or(t.len(), |e| close + e + 1);
            let end = if t[end..].starts_with("\n\n") {
                end + 2
            } else {
                end
            };
            t.replace_range(at..end, "");
        }
    }
    let key = "\"content_tokens_estimate\": ";
    if let Some(at) = t.find(key) {
        let from = at + key.len();
        let to = t[from..]
            .find(|c: char| !c.is_ascii_digit())
            .map_or(t.len(), |e| from + e);
        t.replace_range(from..to, "N");
    }
    t
}

pub fn answers_out_value(v: &Value) -> Value {
    match v {
        Value::String(t) => Value::String(answers_out(t)),
        Value::Array(a) => Value::Array(a.iter().map(answers_out_value).collect()),
        Value::Object(o) => Value::Object(
            o.iter()
                .map(|(k, v)| (k.clone(), answers_out_value(v)))
                .collect(),
        ),
        other => other.clone(),
    }
}

/// ORCH-650: a recorded and a written span's input, both without the step-answer block, when the written one has it.
pub fn span_inputs_without_answers(python: &Value, rust: &Value) -> Option<(Value, Value)> {
    let parsed = |c: &Value| {
        c.as_str()
            .and_then(|t| serde_json::from_str::<Value>(t).ok())
    };
    let (p, r) = (parsed(python)?, parsed(rust)?);
    if !r.to_string().contains(STEP_ANSWERS) {
        return None;
    }
    let dump = |v: &Value| Value::String(ferb_py::json::dumps(&answers_out_value(v)));
    Some((dump(&p), dump(&r)))
}

/// RUN-465 (fixed against Python): a worker run the owner's stop or pause cut ends with no failure in its span; Python
/// kept the cut's error ("ValueError: runtime finished without an answer"). Recorded cancelled worker spans are compared
/// without it; every other cell as recorded.
// decision: RUN-465
pub fn stop_records_no_failure(cols: &[String], rows: Vec<Vec<Value>>) -> Vec<Vec<Value>> {
    let at = |name: &str| cols.iter().position(|c| c == name);
    let (Some(kind), Some(output), Some(error)) = (at("kind"), at("output_json"), at("error"))
    else {
        return rows;
    };
    rows.into_iter()
        .map(|mut r| {
            let cancelled = r[output]
                .as_str()
                .and_then(|o| serde_json::from_str::<Value>(o).ok())
                .is_some_and(|o| o["status"] == "cancelled");
            if r[kind] == "worker" && cancelled {
                r[error] = Value::Null;
            }
            r
        })
        .collect()
}

/// RUN-465: so a check the stop cut reads in the task's episode as what it is (nothing checked), not as Python's
/// "check failed: ValueError: runtime finished without an answer" (`stop_while_checking`).
// decision: RUN-465
pub fn stopped_check_in_episode(rows: Vec<Vec<Value>>) -> Vec<Vec<Value>> {
    let python = r#"check failed: ValueError: runtime finished without an answer", "mark": "✗""#;
    let now = r#"checked nothing — 1 condition unknown", "mark": "⚠""#;
    // the episode's problem line follows from that step, so it changes in that row only
    let swaps = [
        (python, now),
        (
            "\"✗ 1 step failed\"",
            "\"⚠ 1 check left conditions unknown\"",
        ),
    ];
    rows.into_iter()
        .map(|r| {
            let cut = r
                .iter()
                .any(|c| c.as_str().is_some_and(|t| t.contains(python)));
            r.into_iter()
                .map(|c| match c {
                    Value::String(t) if cut => {
                        Value::String(swaps.iter().fold(t, |t, (from, to)| t.replace(from, to)))
                    }
                    other => other,
                })
                .collect()
        })
        .collect()
}

/// A table's recorded rows and the written ones, each with the named differences above applied.
pub fn named_rows(
    table: &str,
    cols: &[String],
    python: Vec<Vec<Value>>,
    rust: &[Vec<Value>],
) -> (Vec<Vec<Value>>, Vec<Vec<Value>>) {
    let mut python = match table {
        "spans" => stop_records_no_failure(cols, python),
        "episodes" => stopped_check_in_episode(python),
        _ => python,
    };
    let mut rust = rust.to_vec();
    for (a, b) in python.iter_mut().zip(rust.iter_mut()) {
        if table == "journal" {
            answered_how(cols, a, b);
        }
        paused_run(table, cols, a, b);
        if table == "spans" {
            recheck_scopes(cols, a, b);
            recheck_span_lines(cols, a, b);
        }
        if table == "tasks" {
            recheck_task_scopes(cols, a, b);
        }
        downgrade_words_stored(cols, a, b);
        waiting_facts_stored(a, b);
        bracket_origins(cols, a, b);
        if table == "spans" {
            if let Some(c) = cols.iter().position(|c| c == "input_json") {
                if let Value::String(t) = &a[c] {
                    a[c] = Value::String(attempts_last_text(t));
                }
                if let Some((x, y)) = span_inputs_without_answers(&a[c], &b[c]) {
                    a[c] = x;
                    b[c] = y;
                }
                b[c] = without_tool_core(&b[c]);
            }
        }
    }
    (python, rust)
}

/// ORCH-782 (not Python's): the tasks block's row of a paused or waiting task says since when it waits
/// (`waiting_since`, a field Python never had). A call or a cell is compared without it, its context budget's
/// estimate less the bytes it took (the recordings' tokenizer counts UTF-8 bytes).
// decision: ORCH-782
fn waiting_taken(t: &str) -> (String, usize) {
    let mut out = t.to_string();
    let mut taken = 0;
    // as written, and JSON-escaped once and twice
    for q in ["\"", "\\\"", "\\\\\\\""] {
        let key = format!(", {q}waiting_since{q}: {q}");
        while let Some(at) = out.find(&key) {
            let from = at + key.len();
            let Some(end) = out[from..].find(q) else {
                break;
            };
            // as the block holds it: `, "waiting_since": "<value>"`
            taken += ", \"waiting_since\": \"".len() + end + 1;
            out.replace_range(at..from + end + q.len(), "");
        }
    }
    (out, taken)
}

fn estimate_less(t: &str, taken: usize) -> String {
    let mut out = t.to_string();
    for q in ["\"", "\\\"", "\\\\\\\""] {
        let key = format!("{q}content_tokens_estimate{q}: ");
        if let Some(at) = out.find(&key) {
            let from = at + key.len();
            let to = out[from..]
                .find(|c: char| !c.is_ascii_digit())
                .map_or(out.len(), |e| from + e);
            if let Ok(n) = out[from..to].parse::<usize>() {
                out.replace_range(from..to, &n.saturating_sub(taken).to_string());
            }
        }
    }
    out
}

pub fn without_waiting_text(t: &str) -> String {
    let (out, taken) = waiting_taken(t);
    if taken == 0 {
        return out;
    }
    estimate_less(&out, taken)
}

/// A call's parts: the row and the budget's estimate are in different parts.
fn without_waiting_facts(v: Value) -> Value {
    fn strip(v: Value, taken: &mut usize) -> Value {
        match v {
            Value::String(t) => {
                let (out, n) = waiting_taken(&t);
                *taken += n;
                Value::String(out)
            }
            Value::Array(a) => Value::Array(a.into_iter().map(|x| strip(x, taken)).collect()),
            Value::Object(m) => {
                Value::Object(m.into_iter().map(|(k, x)| (k, strip(x, taken))).collect())
            }
            other => other,
        }
    }
    fn less(v: Value, taken: usize) -> Value {
        match v {
            Value::String(t) => Value::String(estimate_less(&t, taken)),
            Value::Array(a) => Value::Array(a.into_iter().map(|x| less(x, taken)).collect()),
            Value::Object(m) => {
                Value::Object(m.into_iter().map(|(k, x)| (k, less(x, taken))).collect())
            }
            other => other,
        }
    }
    let mut taken = 0;
    let v = strip(v, &mut taken);
    if taken == 0 {
        v
    } else {
        less(v, taken)
    }
}

// decision: ORCH-782
fn waiting_facts_stored(python: &[Value], rust: &mut [Value]) {
    for (p, r) in python.iter().zip(rust.iter_mut()) {
        if let (Value::String(p), Value::String(t)) = (p, &*r) {
            if !p.contains("waiting_since") && t.contains("waiting_since") {
                *r = Value::String(without_waiting_text(t));
            }
        }
    }
}

/// ORCH-773 (not Python's): code's own downgrade of a check (a changed file not opened, a place not looked at) stores
/// its words for the bracket as the verdict's and the outcome's `unconfirmed_short`, a field Python never had. A Rust
/// cell holding one that starts with code's words, where the recorded cell has none, is compared without it.
// decision: ORCH-773
fn downgrade_words_stored(cols: &[String], python: &[Value], rust: &mut [Value]) {
    const OPENINGS: [&str; 2] = ["the changes to ", "the details from "];
    for c in 0..cols.len().min(python.len()).min(rust.len()) {
        let (Value::String(p), Value::String(r)) = (&python[c], &rust[c]) else {
            continue;
        };
        if p.contains("unconfirmed_short") || !r.contains("unconfirmed_short") {
            continue;
        }
        let mut out = r.clone();
        // as written, and JSON-escaped once and twice
        for q in ["\"", "\\\"", "\\\\\\\""] {
            for opening in OPENINGS {
                let key = format!(", {q}unconfirmed_short{q}: {q}{opening}");
                while let Some(at) = out.find(&key) {
                    let from = at + key.len();
                    let Some(end) = out[from..].find(q) else {
                        break;
                    };
                    out.replace_range(at..from + end + q.len(), "");
                }
            }
        }
        rust[c] = Value::String(out);
    }
}

/// ORCH-773 (not Python's): an answer's unconfirmed line always says what in its bracket, so the words there carry
/// their own origins in the answer's provenance. A journal row whose answer has the bracket is compared with Python's
/// provenance values kept exactly (every value Python recorded, with the same classes) and the bracket's words added.
// decision: ORCH-773
fn bracket_origins(cols: &[String], python: &mut [Value], rust: &mut [Value]) {
    let Some(c) = cols.iter().position(|c| c == "data_json") else {
        return;
    };
    let (Some(Value::String(p)), Some(Value::String(r))) = (python.get(c), rust.get(c)) else {
        return;
    };
    if !r.contains("I couldn't confirm part of this (") {
        return;
    }
    let (Ok(mut pv), Ok(rv)) = (
        serde_json::from_str::<Value>(p),
        serde_json::from_str::<Value>(r),
    ) else {
        return;
    };
    if pv.get("text") != rv.get("text") {
        return;
    }
    let values = |v: &Value| {
        v.pointer("/provenance/values")
            .and_then(Value::as_object)
            .cloned()
    };
    let (Some(pvals), Some(rvals)) = (values(&pv), values(&rv)) else {
        return;
    };
    if !pvals.iter().all(|(k, v)| rvals.get(k) == Some(v)) {
        return;
    }
    pv["provenance"]["values"] = Value::Object(rvals);
    python[c] = Value::String(ferb_py::json::dumps(&pv));
    rust[c] = Value::String(ferb_py::json::dumps(&rv));
}

/// ORCH-756 (not Python's): a model run's span records which tools its listing gave in full and which by line
/// (`tool_core`); a span's input as Python stored it, without that record.
// decision: ORCH-756
pub fn without_tool_core(input: &Value) -> Value {
    let Value::String(t) = input else {
        return input.clone();
    };
    // cut out the key and its object as written (the record is the input's last key; its strings hold no braces),
    // so the rest keeps the bytes the store wrote, ASCII-escaped or not
    let key = ", \"tool_core\": {";
    let Some(at) = t.find(key) else {
        return input.clone();
    };
    let mut depth = 0;
    for (i, ch) in t[at + key.len() - 1..].char_indices() {
        match ch {
            '{' => depth += 1,
            '}' => {
                depth -= 1;
                if depth == 0 {
                    let end = at + key.len() - 1 + i + 1;
                    return Value::String(format!("{}{}", &t[..at], &t[end..]));
                }
            }
            _ => {}
        }
    }
    input.clone()
}

/// ORCH-655 (not Python's order): a check's previous-attempts block comes last among the task's blocks, just before
/// FERB's code facts. A recorded check's parts in that order; any other call's as recorded.
// decision: ORCH-655
pub fn attempts_last(parts: &Value) -> Value {
    const ATTEMPTS: &str = "Previous attempts (data):\n";
    const FACTS: &str = "FERB's code facts about how this work was done";
    let Some(list) = parts.as_array() else {
        return parts.clone();
    };
    let starts = |p: &Value, with: &str| p.as_str().is_some_and(|t| t.starts_with(with));
    let (Some(at), Some(facts)) = (
        list.iter().position(|p| starts(p, ATTEMPTS)),
        list.iter().position(|p| starts(p, FACTS)),
    ) else {
        return parts.clone();
    };
    if at > facts {
        return parts.clone();
    }
    let mut out = list.clone();
    let block = out.remove(at);
    out.insert(facts - 1, block);
    Value::Array(out)
}

/// ORCH-655 in a recorded text that holds a check's context (a span's input, escaped once or more): the
/// previous-attempts block moved to just before FERB's code facts; any other text as recorded.
// decision: ORCH-655
pub fn attempts_last_text(t: &str) -> String {
    const FACTS: &str = "FERB's code facts about how this work was done";
    let esc = |x: &str| {
        let d = ferb_py::json::dumps(&Value::String(x.to_string()));
        d[1..d.len() - 1].to_string()
    };
    let (mut head, mut sep) = (
        "Previous attempts (data):\n".to_string(),
        "\n\n".to_string(),
    );
    for _ in 0..3 {
        if let (Some(at), Some(facts)) = (t.find(&head), t.find(FACTS)) {
            if at > facts {
                return t.to_string();
            }
            let Some(close) = t[at..].find("</untrusted-data id=").map(|c| at + c) else {
                return t.to_string();
            };
            let Some(end) = t[close..].find('>').map(|e| close + e + 1) else {
                return t.to_string();
            };
            let end = if t[end..].starts_with(&sep) {
                end + sep.len()
            } else {
                end
            };
            let block = &t[at..end];
            let rest = format!("{}{}", &t[..at], &t[end..]);
            let to = rest.find(FACTS).expect("the facts follow");
            return format!("{}{block}{}", &rest[..to], &rest[to..]);
        }
        head = esc(&head);
        sep = esc(&sep);
    }
    t.to_string()
}

/// A recorded model call and the one made, compared without a check's step-answer block (ORCH-650), which is kept
/// in `taken`; with one taken out, the budget line's estimate (which counted it) is not compared. A check's recorded
/// parts are in ORCH-655's order first.
pub fn named_call(
    mut expected: Value,
    mut actual: Value,
    taken: &mut Vec<String>,
) -> (Value, Value) {
    recheck_without_tools(&mut expected, &actual);
    actual = without_waiting_facts(actual);
    if let Some(parts) = expected.get("parts").cloned() {
        expected["parts"] = attempts_last(&parts);
    }
    let before = taken.len();
    if let Some(parts) = actual.get("parts").cloned() {
        actual["parts"] = without_step_answers(&parts, taken);
    }
    if taken.len() > before {
        (answers_out_value(&expected), answers_out_value(&actual))
    } else {
        (expected, actual)
    }
}

/// ORCH-777 (owner, 2026-11-30; a named difference from Python): the answer's re-check runs with no tools: it is
/// offered only FERB's always-on lookups, a subset of what Python offered, and its instructions end before the
/// skills and abilities catalog. A recorded re-check call is compared with those taken as the port has them, only
/// when the port's tools are within Python's.
// decision: ORCH-777
fn recheck_without_tools(expected: &mut Value, actual: &Value) {
    let recheck = expected
        .get("task_id")
        .and_then(Value::as_str)
        .is_some_and(|t| t.ends_with(".recheck"));
    if !recheck {
        return;
    }
    let names = |v: &Value| -> Vec<String> {
        v.as_array()
            .map(|a| {
                a.iter()
                    .filter_map(Value::as_str)
                    .map(String::from)
                    .collect()
            })
            .unwrap_or_default()
    };
    let (python, rust) = (names(&expected["tools"]), names(&actual["tools"]));
    if !rust.iter().all(|t| python.contains(t)) {
        return;
    }
    expected["tools"] = actual["tools"].clone();
    // the tools line of its context names the same tools, and its budget line reserves for the smaller instructions
    align_recheck_lines(&mut expected["parts"], &actual["parts"]);
    if let Some(Value::String(system)) = expected.get_mut("system") {
        if let Some(at) = system
            .find("\nOwner-written skills (read bodies with skills.read only when relevant):\n")
        {
            system.truncate(at);
        }
    }
}

/// The re-check's context lines that follow from its tools (ORCH-777): "Your FERB tools …" and the budget line, taken
/// from the port's run wherever the recorded text has them.
fn align_recheck_lines(expected: &mut Value, actual: &Value) {
    const LINES: [&str; 2] = ["Your FERB tools (MCP server `ferb`): ", "Context budget: "];
    fn line_of(v: &Value, mark: &str) -> Option<String> {
        match v {
            Value::String(t) => t.find(mark).map(|at| {
                let rest = &t[at..];
                rest[..rest.find('\n').unwrap_or(rest.len())].to_string()
            }),
            Value::Array(a) => a.iter().find_map(|x| line_of(x, mark)),
            Value::Object(m) => m.values().find_map(|x| line_of(x, mark)),
            _ => None,
        }
    }
    fn swap(v: &mut Value, mark: &str, now: &str) {
        match v {
            Value::String(t) => {
                if let Some(at) = t.find(mark) {
                    let end = t[at..].find('\n').map_or(t.len(), |e| at + e);
                    t.replace_range(at..end, now);
                }
            }
            Value::Array(a) => a.iter_mut().for_each(|x| swap(x, mark, now)),
            Value::Object(m) => m.values_mut().for_each(|x| swap(x, mark, now)),
            _ => {}
        }
    }
    for mark in LINES {
        if let Some(now) = line_of(actual, mark) {
            swap(expected, mark, &now);
        }
    }
}

/// ORCH-777: the re-check's model run, as its span records it: the same lines as [`align_recheck_lines`].
fn recheck_span_lines(cols: &[String], python: &mut [Value], rust: &mut [Value]) {
    let Some(c) = cols.iter().position(|c| c == "input_json") else {
        return;
    };
    let (Some(Value::String(p)), Some(Value::String(r))) = (python.get(c), rust.get(c)) else {
        return;
    };
    let recheck = r.contains(".recheck") || r.starts_with("{\"goal\": \"recheck\"");
    if !recheck || !r.contains("Your FERB tools (MCP server `ferb`): ") {
        return;
    }
    let (Ok(mut pv), Ok(rv)) = (
        serde_json::from_str::<Value>(p),
        serde_json::from_str::<Value>(r),
    ) else {
        return;
    };
    align_recheck_lines(&mut pv, &rv);
    // and its instructions end before the catalog (ORCH-777)
    const CATALOG: &str =
        "\nOwner-written skills (read bodies with skills.read only when relevant):\n";
    if let Some(Value::String(system)) = pv.get_mut("system_prompt") {
        if let Some(at) = system.find(CATALOG) {
            system.truncate(at);
        }
    }
    python[c] = Value::String(ferb_py::json::dumps(&pv));
    rust[c] = Value::String(ferb_py::json::dumps(&rv));
}

/// ORCH-777: the re-check's task row holds no scopes.
fn recheck_task_scopes(cols: &[String], python: &mut [Value], rust: &[Value]) {
    let (Some(id), Some(c)) = (
        cols.iter().position(|c| c == "id"),
        cols.iter().position(|c| c == "scopes_json"),
    ) else {
        return;
    };
    let is_recheck = rust
        .get(id)
        .and_then(Value::as_str)
        .is_some_and(|t| t.ends_with(".recheck"));
    if is_recheck && rust.get(c) == Some(&Value::String("[]".into())) {
        python[c] = Value::String("[]".into());
    }
}

/// ORCH-777: the re-check's task carries no scopes (Python gave it the checker's); its recorded span input is compared
/// with them as the port has them.
fn recheck_scopes(cols: &[String], python: &mut [Value], rust: &[Value]) {
    let Some(c) = cols.iter().position(|c| c == "input_json") else {
        return;
    };
    let (Some(Value::String(p)), Some(Value::String(r))) = (python.get(c), rust.get(c)) else {
        return;
    };
    if !p.starts_with("{\"goal\": \"recheck\"") || !r.contains("\"scopes\": []") {
        return;
    }
    let Ok(mut pv) = serde_json::from_str::<Value>(p) else {
        return;
    };
    pv["scopes"] = serde_json::json!([]);
    python[c] = Value::String(ferb_py::json::dumps(&pv));
}

// decision: APP-926
/// APP-926 (owner, 2026-11-16, and the owner's "ya change it" of 2026-11-17 for the older strings): the one named
/// difference in these Python recordings. Owner-facing words don't speak of AI: each pair is a phrase Python said and
/// the words the Rust engine says instead. Nothing else in a recording changes.
pub const APP_926: &[(&str, &str)] = &[
    ("unknown AI service ", "unknown service "),
    ("the AI service (", "the service FERB thinks with ("),
    ("the AI service I use", "the service I think with"),
    ("The AI service I use", "The service I think with"),
    ("the AI runtime", "the service FERB thinks with"),
    (
        "the AI's answer didn't fit",
        "the answer that came back didn't fit",
    ),
    (
        "; FERB's AI never sees it.",
        "; it never reaches the service FERB thinks with.",
    ),
    (
        ". FERB's AI never sees it.",
        ". It never reaches the service FERB thinks with.",
    ),
    (
        "(no AI sees it)",
        "(it never reaches the service FERB thinks with)",
    ),
    (
        "nothing came back from the AI service for",
        "nothing came back from the service I think with for",
    ),
    (
        "Pick another AI to finish it",
        "Pick another service to finish it",
    ),
    (
        "No other AI service is signed in for FERB",
        "No other service is signed in for FERB",
    ),
    ("Switch AI?", "Switch service?"),
    ("What the AI was given", "What FERB sent for thinking"),
    ("shown to the AI", "read by FERB"),
    (
        "sign in to its AI service if it says signed out",
        "sign in again in Settings → AI if it says signed out",
    ),
];

/// [`APP_926`] applied to every string of a recording.
pub fn app_926(value: serde_json::Value) -> serde_json::Value {
    use serde_json::Value;
    match value {
        Value::String(s) => Value::String(
            APP_926
                .iter()
                .fold(s, |s, (python, rust)| s.replace(python, rust)),
        ),
        Value::Array(items) => Value::Array(items.into_iter().map(app_926).collect()),
        Value::Object(m) => Value::Object(m.into_iter().map(|(k, v)| (k, app_926(v))).collect()),
        other => other,
    }
}

// decision: ORCH-769
/// ORCH-768 (owner, 2026-11-29; supersedes ORCH-605), kept by ORCH-769 for a report with no line for the owner, as
/// every Python recording's is: a failed task's answer says why on its first line. Python's
/// failed answer was "I couldn't finish this task." alone, then the worker's one text; the Rust engine's first line is
/// "I couldn't finish this task." and the not-done worker's reason (else the end's, the summary's), and the worker's
/// text follows only when it isn't that reason again. Each recorded failed outcome (an object with a failed status, a summary and an answer, also inside a
/// string holding JSON) gives one (Python's answer, the Rust answer) pair, replaced in every string of the recording,
/// as written and JSON-escaped (once and twice). Nothing else in a recording changes.
pub fn orch_764(value: Value) -> Value {
    orch_764_with(value, &[])
}

// decision: ORCH-773
/// ORCH-773 (agent, for the owner's ORCH-738): an answer with something unconfirmed always says what in the line's
/// bracket, where Python's line ended "I couldn't confirm part of this." bare: what the check named, else (as in
/// these recordings) code's downgrade's own words or the answer's unconfirmed note, the condition the check couldn't
/// confirm. The recordings' four such answers, each (Python's, the Rust engine's), replaced in every string of the
/// recording, as written and JSON-escaped (once and twice). Nothing else changes.
pub fn orch_773(value: Value) -> Value {
    const OPENING: &str = "\n\nI couldn't confirm part of this";
    const PAIRS: [(&str, &str); 4] = [
        ("Wrote pack.md.", "the changes to pack.md"),
        (
            "Conversation handed back to you.",
            "Arrange the invented seed swap with Robin",
        ),
        (
            "The song ended.",
            "Keep the invented radio playing until the song ends",
        ),
        (
            "The status file says done.",
            "Watch the invented status file until it says done",
        ),
    ];
    let pairs: Vec<(String, String)> = PAIRS
        .iter()
        .map(|(answer, what)| {
            (
                format!("{answer}{OPENING}."),
                format!("{answer}{OPENING} ({what})."),
            )
        })
        .collect();
    replaced_everywhere(value, &pairs)
}

/// Each (old, new) replaced in every string of `v`, as written and JSON-escaped (once and twice, ASCII and UTF-8).
fn replaced_everywhere(v: Value, pairs: &[(String, String)]) -> Value {
    fn escaped(t: &str, ascii: bool) -> String {
        let q = if ascii {
            ferb_py::json::dumps(&Value::String(t.to_string()))
        } else {
            ferb_py::json::dumps_utf8(&Value::String(t.to_string()))
        };
        q[1..q.len() - 1].to_string()
    }
    match v {
        Value::String(s) => Value::String(pairs.iter().fold(s, |s, (old, new)| {
            let mut s = s.replace(old.as_str(), new);
            for ascii in [true, false] {
                let (o1, n1) = (escaped(old, ascii), escaped(new, ascii));
                s = s
                    .replace(&escaped(&o1, ascii), &escaped(&n1, ascii))
                    .replace(&o1, &n1);
            }
            s
        })),
        Value::Array(items) => Value::Array(
            items
                .into_iter()
                .map(|x| replaced_everywhere(x, pairs))
                .collect(),
        ),
        Value::Object(m) => Value::Object(
            m.into_iter()
                .map(|(k, x)| (k, replaced_everywhere(x, pairs)))
                .collect(),
        ),
        other => other,
    }
}

// decision: ORCH-770
/// ORCH-770 (owner, 2026-11-29, fixed against Python): a plan that ended at a step the owner stopped says "Stopped, as
/// you asked." where Python's `_stopped_plan_summary` said "The step “…” couldn't be done.". Each recorded object with
/// status cancelled (the owner's stop of the run) and that summary (also inside a string holding JSON) gives one
/// pair, replaced in every string of the recording, as written and JSON-escaped (once and twice). Nothing else
/// changes.
pub fn orch_770(value: Value) -> Value {
    const STOPPED: &str = "Stopped, as you asked.";
    fn collect(v: &Value, found: &mut Vec<String>) {
        match v {
            Value::Object(m) => {
                let text = |k: &str| m.get(k).and_then(Value::as_str);
                if let (Some("cancelled"), Some(s)) = (text("status"), text("summary")) {
                    if s.starts_with("The step \u{201c}")
                        && s.ends_with("\u{201d} couldn't be done.")
                        && !found.iter().any(|f| f == s)
                    {
                        found.push(s.to_string());
                    }
                }
                m.values().for_each(|x| collect(x, found));
            }
            Value::Array(items) => items.iter().for_each(|x| collect(x, found)),
            Value::String(t) if t.contains("couldn't be done") => {
                if let Ok(inner) = serde_json::from_str::<Value>(t) {
                    if inner.is_object() || inner.is_array() {
                        collect(&inner, found);
                    }
                }
            }
            _ => {}
        }
    }
    fn escaped(t: &str, ascii: bool) -> String {
        let q = if ascii {
            ferb_py::json::dumps(&Value::String(t.to_string()))
        } else {
            ferb_py::json::dumps_utf8(&Value::String(t.to_string()))
        };
        q[1..q.len() - 1].to_string()
    }
    fn apply(v: Value, olds: &[String]) -> Value {
        match v {
            Value::String(s) => Value::String(olds.iter().fold(s, |s, old| {
                let mut s = s.replace(old.as_str(), STOPPED);
                for ascii in [true, false] {
                    let (o1, n1) = (escaped(old, ascii), escaped(STOPPED, ascii));
                    s = s
                        .replace(&escaped(&o1, ascii), &escaped(&n1, ascii))
                        .replace(&o1, &n1);
                }
                s
            })),
            Value::Array(items) => {
                Value::Array(items.into_iter().map(|x| apply(x, olds)).collect())
            }
            Value::Object(m) => {
                Value::Object(m.into_iter().map(|(k, x)| (k, apply(x, olds))).collect())
            }
            other => other,
        }
    }
    let mut found = Vec::new();
    collect(&value, &mut found);
    apply(value, &found)
}

/// [`orch_764`] reading the not-done reports also from `sources` (the recordings a golden was built from).
pub fn orch_764_with(value: Value, sources: &[&Value]) -> Value {
    const NOT_FINISHED: &str = "I couldn't finish this task.";
    fn bare(t: &str) -> &str {
        t.trim().trim_end_matches(['.', '!', '?'])
    }
    /// (Python's answer, its summary, the worker's one text) of each failed outcome; the reasons of not-done reports
    /// that wrote no answer (Python showed that reason as the one text; the Rust engine says the end's reason once).
    #[derive(Default)]
    struct Found {
        ends: Vec<(String, String, String)>,
        bare_reasons: Vec<String>,
        /// a not-done report's (answer, reason)
        reasons: Vec<(String, String)>,
    }
    fn collect(v: &Value, found: &mut Found) {
        match v {
            Value::Object(m) => {
                let text = |k: &str| m.get(k).and_then(Value::as_str);
                let status = text("status");
                if let (Some(s), Some(a)) = (text("summary"), text("answer")) {
                    let lead = format!("{NOT_FINISHED}\n\n");
                    if status == Some("failed")
                        && a.starts_with(&lead)
                        && s.starts_with(NOT_FINISHED)
                        && s != NOT_FINISHED
                        && !s.contains('\n')
                        && !found.ends.iter().any(|(old, _, _)| old == a)
                    {
                        let own = a[lead.len()..].to_string();
                        found.ends.push((a.to_string(), s.to_string(), own));
                    }
                }
                if let (Some("not_done"), Some(r), Some(a)) =
                    (status, text("reason"), text("answer"))
                {
                    if a.trim().is_empty() {
                        found.bare_reasons.push(r.trim().to_string());
                    } else {
                        found
                            .reasons
                            .push((a.trim().to_string(), r.trim().to_string()));
                    }
                }
                m.values().for_each(|x| collect(x, found));
            }
            Value::Array(items) => items.iter().for_each(|x| collect(x, found)),
            Value::String(t) if t.contains(NOT_FINISHED) || t.contains("not_done") => {
                if let Ok(inner) = serde_json::from_str::<Value>(t) {
                    if inner.is_object() || inner.is_array() {
                        collect(&inner, found);
                    }
                }
            }
            _ => {}
        }
    }
    fn escaped(t: &str) -> String {
        let q = ferb_py::json::dumps(&Value::String(t.to_string()));
        q[1..q.len() - 1].to_string()
    }
    fn apply(v: Value, pairs: &[(String, String)]) -> Value {
        match v {
            Value::String(s) => Value::String(pairs.iter().fold(s, |s, (old, new)| {
                let (o1, n1) = (escaped(old), escaped(new));
                s.replace(old, new)
                    .replace(&o1, &n1)
                    .replace(&escaped(&o1), &escaped(&n1))
            })),
            Value::Array(items) => {
                Value::Array(items.into_iter().map(|x| apply(x, pairs)).collect())
            }
            Value::Object(m) => {
                Value::Object(m.into_iter().map(|(k, x)| (k, apply(x, pairs))).collect())
            }
            other => other,
        }
    }
    let mut found = Found::default();
    collect(&value, &mut found);
    // the sources give reports only: their failed outcomes are rewritten where they are read
    let ends = found.ends.len();
    for source in sources {
        collect(source, &mut found);
    }
    found.ends.truncate(ends);
    let ended = |t: &str| {
        if t.ends_with(['.', '!', '?']) {
            t.to_string()
        } else {
            format!("{t}.")
        }
    };
    let pairs: Vec<(String, String)> = found
        .ends
        .iter()
        .map(|(old, summary, own)| {
            let own = own.trim();
            // the first line's reason: the worker's (its reason standing in for an answer, or the reason its report
            // gave with that answer), else the end's (the summary's)
            let first = if found.bare_reasons.iter().any(|r| r == own) {
                own.to_string()
            } else if let Some((_, r)) = found.reasons.iter().find(|(a, _)| a == own) {
                r.clone()
            } else {
                summary[NOT_FINISHED.len()..].trim().to_string()
            };
            let lead = format!("{NOT_FINISHED} {}", ended(&first));
            let new = if bare(own) == bare(&first) {
                lead
            } else {
                format!("{lead}\n\n{own}")
            };
            (old.clone(), new)
        })
        .collect();
    apply(value, &pairs)
}

/// APP-1192's cards (ORCH-812, MEM-491; a deliberate difference, journal 370): a `file` card also says what the file is
/// and how big (`kind`, `size`), and a `note` card carries the owner's own words it was kept from (`kept`). The
/// goldens written before (`chat-entries/scenarios.json`, `engine_*.json`; FERB.app's and the phones' tests read them
/// too, and a card without these members is still what an older build sent) get exactly these members on exactly these
/// cards, by scenario; every other card is compared as written.
// decision: ORCH-812, MEM-491
const APP_1192_NOTES: [(&str, &str, &str); 3] = [
    (
        "remember_then_forget",
        "Prefers tea over coffee",
        "I prefer tea over coffee",
    ),
    (
        "displaced_question",
        "Prefers tea over coffee",
        "I prefer tea over coffee",
    ),
    (
        "login_sites",
        "my login there is robin.gardener",
        "my login there is robin.gardener",
    ),
];
/// ORCH-825 (a deliberate difference, the journal's entry on a result's Undo): a card just made for something FERB
/// can take back whole says so (`undo`). (scenario, the card's type, the member that holds its id, that id, the undo's
/// id): the three kept notes above, the timer and the schedule just set.
// decision: ORCH-825
const APP_1192_UNDOS: [(&str, &str, &str, &str, &str); 5] = [
    (
        "remember_then_forget",
        "note",
        "item_id",
        "id-000021",
        "u-memory-id-000021",
    ),
    (
        "displaced_question",
        "note",
        "item_id",
        "id-000021",
        "u-memory-id-000021",
    ),
    (
        "login_sites",
        "note",
        "item_id",
        "id-000040",
        "u-memory-id-000040",
    ),
    (
        "timer_set_and_fired",
        "event",
        "id",
        "tm-id-000021",
        "u-timer-tm-id-000021",
    ),
    (
        "schedule_created_and_fired",
        "event",
        "id",
        "sc-id-000023",
        "u-schedule-sc-id-000023",
    ),
];
/// (scenario, the file card's path, its kind, its size): the 17 bytes the scenario's worker wrote.
const APP_1192_FILES: [(&str, &str, &str, u64); 1] = [("confirm_yes", "~/.zshrc", "document", 17)];

fn app_1192_walk(name: &str, v: &mut Value) {
    match v {
        Value::Object(m) => {
            let is = |k: &str, want: &str| m.get(k).and_then(Value::as_str) == Some(want);
            let undo = APP_1192_UNDOS
                .iter()
                .find(|(n, ty, key, id, _)| *n == name && is("type", ty) && is(key, id))
                .map(|(_, _, _, _, undo)| *undo);
            if is("type", "note") && m.contains_key("item_id") {
                let text = s(m.get("text").unwrap_or(&Value::Null));
                if let Some((_, _, kept)) = APP_1192_NOTES
                    .iter()
                    .find(|(n, t, _)| *n == name && *t == text)
                {
                    m.insert("kept".into(), Value::String((*kept).into()));
                }
            } else if is("type", "file") {
                let path = s(m.get("path").unwrap_or(&Value::Null));
                if let Some((_, _, kind, size)) = APP_1192_FILES
                    .iter()
                    .find(|(n, p, _, _)| *n == name && *p == path)
                {
                    m.insert("kind".into(), Value::String((*kind).into()));
                    m.insert("size".into(), Value::from(*size));
                }
            }
            if let Some(undo) = undo {
                m.insert(
                    "undo".into(),
                    serde_json::json!({"id": undo, "state": "can"}),
                );
            }
            for x in m.values_mut() {
                app_1192_walk(name, x);
            }
        }
        Value::Array(a) => a.iter_mut().for_each(|x| app_1192_walk(name, x)),
        _ => {}
    }
}

/// A golden file (`{"scenarios": [{"name", …}]}`) with APP-1192's card members where the port now sends them.
pub fn app_1192_cards(mut golden: Value) -> Value {
    if let Some(list) = golden.get_mut("scenarios").and_then(Value::as_array_mut) {
        for sc in list {
            let name = s(&sc["name"]);
            app_1192_walk(&name, sc);
        }
    }
    golden
}
