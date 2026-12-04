//! One request read whole, as History's request page and a slip's foot draw it (PHN-873, APP-1192): the Mac's
//! `tasks.list {task_id, trail: true}` row with what it adds for one request (ORCH-811: his own words, the parts, the
//! cards, a failed request's fix, who stopped it and why, why a paused one waits; ORCH-808: the trail and the sites).
//! Everything here is what the Mac sent, already redacted there; a field the Mac didn't send stays empty, and a Mac
//! older than ORCH-808 sends no trail.

use serde::Serialize;
use serde_json::Value;

use crate::fold::model::{Fix, ResultCard};
use crate::remote::TaskRow;

/// One step of the request's trail (one plan step; the request itself when it had no plan).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Default)]
pub struct TrailStep {
    pub id: String,
    pub title: String,
    /// done, failed, running, waiting, asks, stopped, pending
    pub state: String,
    /// The site it used most, and every site it reached, most used first.
    pub site: Option<String>,
    pub sites: Vec<String>,
    /// A running step's live line, or a failed step's first reported line (code's or the worker's words).
    pub line: Option<String>,
    /// What a done step reported, its first line.
    pub took: Option<String>,
    /// The newest picture FERB took during the step (`seen.image {id}`, private: after the unlock).
    pub seen: Option<String>,
}

/// One call FERB made on a site, in code's words ("Opened a page").
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Default)]
pub struct TrailCall {
    pub title: String,
    /// done or failed
    pub state: String,
    pub line: Option<String>,
    /// He approved it (a question was asked and answered yes).
    pub approved: bool,
}

/// One site the request reached, in the order reached.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Default)]
pub struct TrailSite {
    pub site: String,
    /// The page's name, as the page said it.
    pub title: Option<String>,
    /// What the step that used it most reported.
    pub took: Option<String>,
    /// The one site where FERB acted in a step that ended done, when there is exactly one.
    pub chosen: bool,
    pub calls: Vec<TrailCall>,
}

/// One part of a request in parts.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Default)]
pub struct RequestPart {
    pub label: String,
    pub state: Option<String>,
    pub text: String,
    pub note: String,
    pub verified: Option<bool>,
    pub direct: Option<bool>,
}

/// Who stopped a stopped request (`you` or `ferb`) and FERB's words for why.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Default)]
pub struct Stopped {
    pub by: String,
    pub why: String,
}

/// One request read whole.
#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct RequestPage {
    pub row: TaskRow,
    /// His own message, as the chat keeps it.
    pub asked: Option<String>,
    /// The parts of a request in parts (none for a single request).
    pub parts: Vec<RequestPart>,
    /// The result's cards, as the chat draws them (`answerShown`'s placement applies).
    pub cards: Vec<ResultCard>,
    /// A failed request's fix.
    pub fix: Option<Fix>,
    pub stopped: Option<Stopped>,
    /// Why a paused request waits ("" when he paused it); none when it isn't paused.
    pub paused_why: Option<String>,
    /// The trail, when asked for.
    pub trail: Vec<TrailStep>,
    pub trail_sites: Vec<TrailSite>,
    /// Every site it reached so far, in order: what `task.site` said live, after a reconnect.
    pub sites_so_far: Vec<String>,
    /// PHN-877 (ORCH-815): FERB can carry it on (it ended stopped or with parts not done, isn't running, and FERB
    /// still keeps its task): offer Carry on / Do the rest / Finish it (`Mobile::carry_on`).
    pub can_carry_on: bool,
}

fn opt(v: &Value) -> Option<String> {
    v.as_str().filter(|s| !s.is_empty()).map(str::to_string)
}

fn text(v: &Value) -> String {
    v.as_str().map(str::to_string).unwrap_or_default()
}

fn strings(v: &Value) -> Vec<String> {
    v.as_array()
        .into_iter()
        .flatten()
        .filter_map(Value::as_str)
        .map(str::to_string)
        .collect()
}

fn each<T>(v: &Value, f: impl Fn(&Value) -> T) -> Vec<T> {
    v.as_array()
        .into_iter()
        .flatten()
        .filter(|x| x.is_object())
        .map(f)
        .collect()
}

impl RequestPage {
    /// The page from the Mac's row (`tasks.list {task_id}`'s `tasks[0]`) and the list row already read from it.
    pub fn read(r: &Value, row: TaskRow) -> RequestPage {
        RequestPage {
            row,
            asked: opt(&r["asked"]),
            parts: each(&r["parts"], |p| RequestPart {
                label: text(&p["label"]),
                state: opt(&p["state"]),
                text: text(&p["text"]),
                note: text(&p["note"]),
                verified: p["verified"].as_bool(),
                direct: p["direct"].as_bool(),
            }),
            cards: r["cards"]
                .as_array()
                .into_iter()
                .flatten()
                .filter_map(ResultCard::read)
                .collect(),
            fix: Fix::read(r.get("fix")),
            stopped: r["stopped"].as_object().map(|_| Stopped {
                by: text(&r["stopped"]["by"]),
                why: text(&r["stopped"]["why"]),
            }),
            paused_why: r["paused"].as_object().map(|_| text(&r["paused"]["why"])),
            trail: each(&r["trail"], |s| TrailStep {
                id: text(&s["id"]),
                title: text(&s["title"]),
                state: text(&s["state"]),
                site: opt(&s["site"]),
                sites: strings(&s["sites"]),
                line: opt(&s["line"]),
                took: opt(&s["took"]),
                seen: opt(&s["seen"]),
            }),
            trail_sites: each(&r["trail_sites"], |s| TrailSite {
                site: text(&s["site"]),
                title: opt(&s["title"]),
                took: opt(&s["took"]),
                chosen: s["chosen"].as_bool().unwrap_or(false),
                calls: each(&s["steps"], |c| TrailCall {
                    title: text(&c["title"]),
                    state: text(&c["state"]),
                    line: opt(&c["line"]),
                    approved: c["approved"].as_bool().unwrap_or(false),
                }),
            }),
            sites_so_far: strings(&r["sites_so_far"]),
            can_carry_on: r["can_carry_on"].as_bool().unwrap_or(false),
        }
    }
}

/// PHN-890 (ORCH-825): where a card's Undo stands now (`results.undos`, `results.undo`, `results.put_back`): `state`
/// `can` (offer Undo), `undone` (draw `words`, "Removed" / "Not kept" / "Moved back", and offer Put it back) or `gone`
/// (draw `why` with no verb; no `why`: hide the verb).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Default)]
pub struct UndoState {
    pub id: String,
    pub state: String,
    pub words: Option<String>,
    pub why: Option<String>,
}

impl UndoState {
    pub fn read(v: &Value, asked: &str) -> UndoState {
        let w = |k: &str| {
            v[k].as_str()
                .map(str::trim)
                .filter(|t| !t.is_empty())
                .map(str::to_owned)
        };
        let state = w("state").unwrap_or_else(|| "gone".into());
        UndoState {
            id: w("id").unwrap_or_else(|| asked.to_string()),
            words: w("words").filter(|_| state == "undone"),
            why: w("why").filter(|_| state == "gone"),
            state,
        }
    }
}

/// What forgetting a memory deletes (`memory.forget`): first asked without `confirm` (what would go), then with it.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Default)]
pub struct MemoryForget {
    pub confirmed: bool,
    /// What goes (or went), in FERB's words.
    pub will_delete: Vec<String>,
    /// What stays, in FERB's words.
    pub keeps: String,
}

impl MemoryForget {
    pub fn read(v: &Value) -> MemoryForget {
        let confirmed = v["confirmed"].as_bool().unwrap_or(false);
        MemoryForget {
            confirmed,
            will_delete: strings(if confirmed {
                &v["deleted"]
            } else {
                &v["will_delete"]
            }),
            keeps: text(&v["keeps"]),
        }
    }
}
