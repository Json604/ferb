//! The fresh run's hand-off note (ORCH-760, ORCH-719 item 4): built by code from FERB's records, never by a model.
//!
//! When FERB ends a worker's run because its conversation grew past the size, the next run of the same attempt
//! starts from this note: the goal, what is still to achieve (the step's conditions), the latest page, app window
//! and file with the span id that opens each, the actions the ledger hasn't settled, the run's last words, and what
//! the attempt's runs did, one line per call, newest kept. At most `most` tokens, one builder for any size:
//!
//! - The first [`LINES_FIRST`] tokens (the owner's 1,500) hold one short line per call, newest kept: past that the
//!   oldest lines give way, counted by tool in one line; then the goal and conditions are shortened. A note of 1,500
//!   tokens is this note, plus the newest calls' findings in whatever room the lines left.
//! - Room past [`LINES_FIRST`] is shared: half more short lines, half the newest calls' findings ([`detail`]: a call's
//!   recorded key facts, as the checker's index states them, plus for a look what it found, and its span id), newest
//!   first. Room either half leaves goes to the other: findings for older calls, then older lines back.
//!
//! Everything read from the records (places, titles, arguments, results, the run's words) is inside one untrusted-data
//! wrapper; FERB's framing is outside it.

use std::collections::BTreeMap;

use serde_json::{Map, Value};

use crate::check_evidence::{self, Call, Place};

/// The note's opening (model-facing; ORCH-760).
pub const HEAD: &str = "FERB ended your earlier run of this step because its conversation had grown long, and \
started this one. This is not a new attempt: carry on from where that run stopped. Below is FERB's own record of \
it; don't redo what it did unless a fresh look shows it is needed. Pages, apps and files may have changed since: \
look again before acting on one.";

/// Calls FERB doesn't list (its own reads of the records and of its tools).
const UNLISTED: [&str; 2] = ["task.evidence", "tools.find"];

/// The tokens one short line per call may fill before any finding is added (the owner's note size, ORCH-719): a note
/// this size or smaller is the lines first, the findings in what they leave.
pub const LINES_FIRST: usize = 1_500;
/// A look's finding, at most this many characters ([`detail`]).
const FOUND_CHARS: usize = 320;
/// The ended run's last words, at most this many characters (more when the note has room past [`LINES_FIRST`]).
const WORDS_CHARS: usize = 400;
const WORDS_CHARS_ROOMY: usize = 1_200;
/// The keys of a result that say what it is, not what was found there (beside [`WHERE`]).
const NOT_FOUND: [&str; 6] = ["title", "ok", "span_id", "kind", "status", "truncated"];

/// What the note is built from.
pub struct HandOff<'a> {
    pub goal: &'a str,
    /// The step's success conditions, as the planner wrote them.
    pub conditions: &'a [String],
    /// The attempt's recorded calls, in recorded order ([`check_evidence::gather`]).
    pub calls: &'a [Call],
    /// The ledger's actions not settled (intended, executing or unknown), one line each.
    pub unsettled: &'a [String],
    /// The ended run's latest words (ORCH-640), redacted.
    pub last_words: Option<&'a str>,
}

/// A text on one line, at most `most` characters (an ellipsis when cut).
fn one_line(text: &str, most: usize) -> String {
    let flat = text.split_whitespace().collect::<Vec<_>>().join(" ");
    if flat.chars().count() <= most {
        flat
    } else {
        format!(
            "{}…",
            flat.chars()
                .take(most.saturating_sub(1))
                .collect::<String>()
        )
    }
}

fn str_field(v: &Value, key: &str) -> Option<String> {
    v.get(key)
        .filter(|x| ferb_py::value::truthy(x) && (x.is_string() || x.is_number()))
        .map(ferb_py::value::py_str)
}

fn tool(call: &Call) -> String {
    call.row
        .get("input")
        .and_then(|i| i.get("tool"))
        .map(crate::py::str_of)
        .unwrap_or_default()
}

/// The arguments that only say where (the place shows them).
const WHERE: [&str; 8] = [
    "tab",
    "url",
    "app",
    "bundle_id",
    "window",
    "path",
    "id",
    "profile",
];

/// One call's line: number, time, tool, where, and a short fact (a failure; a look's title; an action's arguments).
fn line(n: usize, call: &Call, place: &Place, observes: &dyn Fn(&str) -> bool) -> String {
    let row = &call.row;
    let name = tool(call);
    let started = row
        .get("started_at")
        .map(crate::py::str_of)
        .unwrap_or_default();
    let time: String = if started.chars().count() >= 19 {
        started.chars().skip(11).take(5).collect()
    } else {
        started
    };
    let out = row.get("output").cloned().unwrap_or(Value::Null);
    let mut facts: Vec<String> = Vec::new();
    if let Some(e) = row.get("error").filter(|e| !e.is_null()) {
        facts.push(format!("failed: {}", one_line(&crate::py::str_of(e), 90)));
    } else if let Some(e) = out.get("error").filter(|e| ferb_py::value::truthy(e)) {
        facts.push(format!("error: {}", one_line(&crate::py::str_of(e), 90)));
    } else if out.is_null() {
        facts.push("no result recorded".into());
    }
    if observes(&name) {
        if let Some(title) = str_field(&out, "title") {
            facts.push(format!("title {}", one_line(&title, 60)));
        }
    } else {
        let rest: Map<String, Value> = row
            .get("input")
            .and_then(|i| i.get("args"))
            .and_then(Value::as_object)
            .map(|a| {
                a.iter()
                    .filter(|(k, _)| !WHERE.contains(&k.as_str()))
                    .map(|(k, v)| (k.clone(), v.clone()))
                    .collect()
            })
            .unwrap_or_default();
        if !rest.is_empty() {
            facts.push(one_line(
                &ferb_py::json::dumps_utf8(&Value::Object(rest)),
                110,
            ));
        }
    }
    let at = if place.shown.is_empty() {
        String::new()
    } else {
        format!(" at {}", one_line(&place.shown, 90))
    };
    let facts = if facts.is_empty() {
        String::new()
    } else {
        format!("; {}", facts.join("; "))
    };
    format!("{n}. {time} {name}{at}{facts}")
}

/// What a look found: the text of its result's leaves in recorded order (without where it was or its title), on one
/// line, at most `most` characters; "" when the result holds no text.
fn found(out: &Value, most: usize) -> String {
    fn walk(v: &Value, top: bool, into: &mut Vec<String>, left: &mut usize) {
        if *left == 0 {
            return;
        }
        match v {
            Value::String(s) => {
                let flat = s.split_whitespace().collect::<Vec<_>>().join(" ");
                if !flat.is_empty() {
                    *left = left.saturating_sub(flat.chars().count() + 3);
                    into.push(flat);
                }
            }
            Value::Array(a) => a.iter().for_each(|x| walk(x, false, into, left)),
            Value::Object(o) => {
                for (k, x) in o {
                    if top && (WHERE.contains(&k.as_str()) || NOT_FOUND.contains(&k.as_str())) {
                        continue;
                    }
                    walk(x, false, into, left);
                }
            }
            _ => {}
        }
    }
    let mut parts = Vec::new();
    let mut left = most + 1;
    walk(out, true, &mut parts, &mut left);
    one_line(&parts.join(" | "), most)
}

/// One call's detailed line: the short line's number, time, tool and place, then the facts the checker's index states
/// for a call (a failure; a look's title, and what it found; an action's other arguments and its result) and the span
/// id that opens its whole record.
fn detail(n: usize, call: &Call, place: &Place, observes: &dyn Fn(&str) -> bool) -> String {
    let row = &call.row;
    let name = tool(call);
    let started = row
        .get("started_at")
        .map(crate::py::str_of)
        .unwrap_or_default();
    let time: String = if started.chars().count() >= 19 {
        started.chars().skip(11).take(8).collect()
    } else {
        started
    };
    let out = row.get("output").cloned().unwrap_or(Value::Null);
    let mut facts: Vec<String> = Vec::new();
    let failed = if let Some(e) = row.get("error").filter(|e| !e.is_null()) {
        facts.push(format!("failed: {}", one_line(&crate::py::str_of(e), 160)));
        true
    } else if let Some(e) = out.get("error").filter(|e| ferb_py::value::truthy(e)) {
        facts.push(format!("error: {}", one_line(&crate::py::str_of(e), 160)));
        true
    } else {
        if out.is_null() {
            facts.push("no result recorded".into());
        }
        false
    };
    if observes(&name) {
        if let Some(title) = str_field(&out, "title") {
            facts.push(format!("title {}", one_line(&title, 100)));
        }
        let saw = found(&out, FOUND_CHARS);
        if !failed && !saw.is_empty() {
            facts.push(format!("found: {saw}"));
        }
    } else {
        let rest: Map<String, Value> = row
            .get("input")
            .and_then(|i| i.get("args"))
            .and_then(Value::as_object)
            .map(|a| {
                a.iter()
                    .filter(|(k, _)| !WHERE.contains(&k.as_str()))
                    .map(|(k, v)| (k.clone(), v.clone()))
                    .collect()
            })
            .unwrap_or_default();
        if !rest.is_empty() {
            facts.push(one_line(
                &ferb_py::json::dumps_utf8(&Value::Object(rest)),
                200,
            ));
        }
        if !out.is_null() && !failed {
            facts.push(format!(
                "result {}",
                one_line(&ferb_py::json::dumps_utf8(&out), 160)
            ));
        }
    }
    let id = row.get("id").map(crate::py::str_of).unwrap_or_default();
    if !id.is_empty() {
        facts.push(format!("span_id={id}"));
    }
    let at = if place.shown.is_empty() {
        String::new()
    } else {
        format!(" at {}", one_line(&place.shown, 160))
    };
    format!("{n}. {time} {name}{at}; {}", facts.join("; "))
}

/// The newest page, app window and file the calls name, each with the span id of the newest look there (else of the
/// newest call there).
fn latest(calls: &[Call], places: &[Place], observes: &dyn Fn(&str) -> bool) -> Vec<String> {
    let newest = |want: &dyn Fn(&Place) -> bool| places.iter().rposition(want);
    let look_at = |i: usize| {
        (0..=i)
            .rev()
            .find(|&j| places[j].shown == places[i].shown && observes(&tool(&calls[j])))
            .unwrap_or(i)
    };
    let page = newest(&|p: &Place| p.url.is_some()).map(look_at).map(|i| {
        let title = str_field(calls[i].row.get("output").unwrap_or(&Value::Null), "title")
            .unwrap_or_default();
        (i, title)
    });
    let app = newest(&|p: &Place| p.shown.starts_with("app ")).map(look_at);
    let file = newest(&|p: &Place| p.path.is_some());
    let id = |i: usize| {
        calls[i]
            .row
            .get("id")
            .map(crate::py::str_of)
            .unwrap_or_default()
    };
    let mut out = Vec::new();
    if let Some((i, title)) = page {
        let title = if title.is_empty() {
            String::new()
        } else {
            format!(" \"{}\"", one_line(&title, 80))
        };
        out.push(format!(
            "page: {}{title} (span_id={})",
            one_line(&places[i].shown, 160),
            id(i)
        ));
    }
    if let Some(i) = app {
        let shown = &places[i].shown;
        out.push(format!(
            "app: {} (span_id={})",
            one_line(shown.strip_prefix("app ").unwrap_or(shown), 120),
            id(i)
        ));
    }
    if let Some(i) = file {
        out.push(format!(
            "file: {} (span_id={})",
            one_line(places[i].path.as_deref().unwrap_or_default(), 160),
            id(i)
        ));
    }
    out
}

/// The note, at most `most` tokens as `count` measures them.
pub fn note(
    h: &HandOff<'_>,
    observes: &dyn Fn(&str) -> bool,
    wrap: &dyn Fn(&str) -> String,
    count: &dyn Fn(&str) -> usize,
    most: usize,
) -> String {
    let listed: Vec<Call> = h
        .calls
        .iter()
        .filter(|c| !UNLISTED.contains(&tool(c).as_str()))
        .cloned()
        .collect();
    let places = check_evidence::places(&listed);
    let lines: Vec<String> = listed
        .iter()
        .enumerate()
        .map(|(i, c)| line(i + 1, c, &places[i], observes))
        .collect();
    let details: Vec<String> = listed
        .iter()
        .enumerate()
        .map(|(i, c)| detail(i + 1, c, &places[i], observes))
        .collect();
    let latest = latest(&listed, &places, observes);
    let words_chars = if most > LINES_FIRST {
        WORDS_CHARS_ROOMY
    } else {
        WORDS_CHARS
    };
    // the short lines' share: all of a note up to LINES_FIRST, half of the room past it
    let lines_room = most - most.saturating_sub(LINES_FIRST) / 2;
    // (goal characters, condition characters): shortened only when the rest can't make room
    for (goal_chars, condition_chars) in [(2_000, 300), (600, 120), (200, 60)] {
        let framing = framing(h, goal_chars, condition_chars);
        let ctx = Compose {
            h,
            framing: &framing,
            latest: &latest,
            calls: &listed,
            lines: &lines,
            details: &details,
            words_chars,
            wrap,
        };
        // the oldest lines give way first within the lines' share; what they did is counted by tool on one line
        let mut first = 0;
        let mut detailed = vec![false; lines.len()];
        let fits = loop {
            if count(&ctx.text(first, &detailed)) <= lines_room {
                break true;
            }
            if first >= lines.len() {
                break false;
            }
            // drop about a tenth at a time, at least one
            first += (lines.len() - first).div_ceil(10).max(1);
            first = first.min(lines.len());
        };
        if !fits && count(&ctx.text(first, &detailed)) > most {
            continue;
        }
        if let Some(text) = ctx.fill(first, &mut detailed, count, most) {
            return text;
        }
    }
    // the last resort: the framing alone, cut to fit
    let framing = framing(h, 200, 60);
    let mut chars: Vec<char> = framing.chars().collect();
    while count(&chars.iter().collect::<String>()) > most && !chars.is_empty() {
        let keep = chars.len() * 9 / 10;
        chars.truncate(keep);
    }
    chars.into_iter().collect()
}

/// FERB's own part: the opening, the goal and what is still to achieve.
fn framing(h: &HandOff<'_>, goal_chars: usize, condition_chars: usize) -> String {
    let mut out = format!("{HEAD}\n\nYour goal: {}", one_line(h.goal, goal_chars));
    let conditions: Vec<&String> = h
        .conditions
        .iter()
        .filter(|c| !c.trim().is_empty())
        .take(10)
        .collect();
    if !conditions.is_empty() {
        out.push_str("\n\nStill to achieve (the step's conditions; FERB's check looks at each):");
        for c in conditions {
            out.push_str(&format!("\n- {}", one_line(c, condition_chars)));
        }
    }
    out
}

/// The parts a note is composed from at one framing.
struct Compose<'a> {
    h: &'a HandOff<'a>,
    framing: &'a str,
    latest: &'a [String],
    calls: &'a [Call],
    lines: &'a [String],
    details: &'a [String],
    words_chars: usize,
    wrap: &'a dyn Fn(&str) -> String,
}

impl Compose<'_> {
    /// The note with calls before `first` counted by tool and each later call as its short line, or its detailed one
    /// where `detailed` says.
    fn text(&self, first: usize, detailed: &[bool]) -> String {
        let shown: Vec<String> = (first..self.lines.len())
            .map(|i| {
                if detailed[i] {
                    self.details[i].clone()
                } else {
                    self.lines[i].clone()
                }
            })
            .collect();
        compose(
            self.h,
            self.framing,
            self.latest,
            self.calls,
            &shown,
            first,
            self.words_chars,
            self.wrap,
        )
    }

    /// From lines that fit: the newest calls' findings first, newest first, then older lines back while there is room;
    /// at most `most` tokens (a finding that would pass it is left out, and the note is measured whole at the end).
    fn fill(
        &self,
        mut first: usize,
        detailed: &mut [bool],
        count: &dyn Fn(&str) -> usize,
        most: usize,
    ) -> Option<String> {
        let mut used = count(&self.text(first, detailed));
        // each line's cost as its own text (lines join with one newline: about additive)
        for i in (first..self.lines.len()).rev() {
            let extra = count(&self.details[i]).saturating_sub(count(&self.lines[i]));
            if used + extra > most {
                break;
            }
            detailed[i] = true;
            used += extra;
        }
        while first > 0 {
            let back = first - 1;
            let more = count(&self.lines[back]) + 1;
            if used + more > most {
                break;
            }
            first = back;
            used += more;
        }
        // measured whole: past `most`, the oldest finding goes back to its line, then the oldest line gives way
        loop {
            let text = self.text(first, detailed);
            if count(&text) <= most {
                return Some(text);
            }
            if first >= self.lines.len() {
                return None;
            }
            match (first..self.lines.len()).find(|&i| detailed[i]) {
                Some(i) => detailed[i] = false,
                None => first += 1,
            }
        }
    }
}

#[allow(clippy::too_many_arguments)]
fn compose(
    h: &HandOff<'_>,
    framing: &str,
    latest: &[String],
    calls: &[Call],
    shown: &[String],
    first: usize,
    words_chars: usize,
    wrap: &dyn Fn(&str) -> String,
) -> String {
    let total = first + shown.len();
    let mut data: Vec<String> = Vec::new();
    if !latest.is_empty() {
        data.push("The latest of each:".into());
        data.extend(latest.iter().map(|l| format!("- {l}")));
    }
    if !h.unsettled.is_empty() {
        data.push("Actions not settled (look before trying one again):".into());
        data.extend(
            h.unsettled
                .iter()
                .map(|u| format!("- {}", one_line(u, 160))),
        );
    }
    if let Some(words) = h
        .last_words
        .map(|w| one_line(w, words_chars))
        .filter(|w| !w.is_empty())
    {
        data.push(format!("The earlier run's last words: {words}"));
    }
    if total > 0 {
        data.push(format!(
            "What the earlier runs did, oldest first ({} calls):",
            total
        ));
        if first > 0 {
            let mut by_tool: BTreeMap<String, usize> = BTreeMap::new();
            for c in &calls[..first] {
                *by_tool.entry(tool(c)).or_default() += 1;
            }
            let mut counted: Vec<(String, usize)> = by_tool.into_iter().collect();
            counted.sort_by(|a, b| b.1.cmp(&a.1).then_with(|| a.0.cmp(&b.0)));
            let counted: Vec<String> = counted.iter().map(|(t, n)| format!("{t} ×{n}")).collect();
            data.push(format!(
                "Calls 1-{first}, not listed one by one: {}",
                counted.join(", ")
            ));
        }
        data.extend(shown.iter().cloned());
    }
    if data.is_empty() {
        return framing.to_string();
    }
    format!(
        "{framing}\n\nFrom FERB's records (task_evidence span_id=<id> opens one; task_evidence query=<words> searches them all):\n{}",
        wrap(&data.join("\n"))
    )
}
