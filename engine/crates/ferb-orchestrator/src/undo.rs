//! The Undo of a result (APP-1192; not Python's): the ids a card's `undo` member carries, the words FERB says for
//! each state, and the readers of what a task did to the owner's files (its finished `fs.move` and `fs.write` calls,
//! from the tools' own results). Whether an Undo can still be made is decided where the thing lives (the daemon's
//! `results.*` calls); a card just made always says `can`.
//!
//! decision: ORCH-825

use ferb_store::Db;
use serde_json::{json, Map, Value};

use crate::cards::tree_args;
use crate::sql::{self, Result};

/// The moves themselves (for the composed daemon, and a test's stand-in for it).
pub use ferb_fs::undo as on_disk;
pub use ferb_fs::undo::{stand, untouched, Made, Moved, Stand};

/// What Undo did, shown in its place (the lab's words; "Moved back" is FERB's own).
pub const REMOVED: &str = "Removed";
pub const NOT_KEPT: &str = "Not kept";
pub const MOVED_BACK: &str = "Moved back";
/// Why there is nothing to take back (the lab's words).
pub const GONE_OFF: &str = "Nothing to take back: it has gone off.";

/// Why moved files can't all go back (the lab's sentence, the number counted).
pub fn changed_since(n: usize) -> String {
    format!(
        "You’ve changed {n} of these files since, so they can’t all go back. The list shows where each one is."
    )
}

/// What an undo id names.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum What {
    /// A reminder or timer (its timer id).
    Timer(String),
    Schedule(String),
    /// A memory item.
    Memory(String),
    /// The files a request moved (its task id).
    Files(String),
    /// A file a request made (its write's span id).
    Made(String),
}

/// Makes a [`What`] from the rest of an id.
type Make = fn(String) -> What;

const KINDS: [(&str, Make); 5] = [
    ("u-timer-", What::Timer),
    ("u-schedule-", What::Schedule),
    ("u-memory-", What::Memory),
    ("u-files-", What::Files),
    ("u-made-", What::Made),
];

impl What {
    /// The id a card carries for it.
    pub fn id(&self) -> String {
        let (kind, of) = match self {
            What::Timer(i) => ("u-timer-", i),
            What::Schedule(i) => ("u-schedule-", i),
            What::Memory(i) => ("u-memory-", i),
            What::Files(i) => ("u-files-", i),
            What::Made(i) => ("u-made-", i),
        };
        format!("{kind}{of}")
    }

    /// What `id` names; None for anything else.
    pub fn of(id: &str) -> Option<What> {
        KINDS.iter().find_map(|(kind, make)| {
            id.strip_prefix(kind)
                .filter(|rest| !rest.is_empty())
                .map(|rest| make(rest.to_string()))
        })
    }
}

/// The `undo` member of a card just made: the thing is there and can be taken back.
pub fn can(what: &What) -> Value {
    json!({"id": what.id(), "state": "can"})
}

/// One undo's state as the calls and the event say it: `words` only with `undone`, `why` only with `gone`.
pub fn said(id: &str, state: &str, words: Option<&str>, why: Option<&str>) -> Value {
    let mut out = Map::new();
    out.insert("id".into(), json!(id));
    out.insert("state".into(), json!(state));
    if let Some(words) = words.filter(|_| state == "undone") {
        out.insert("words".into(), json!(words));
    }
    if let Some(why) = why.filter(|_| state == "gone") {
        out.insert("why".into(), json!(why));
    }
    Value::Object(out)
}

/// A finished call of the tree that was neither refused nor a question: its span id, task, input, output, error and
/// when it ended (seconds since 1970).
struct Call {
    id: String,
    task_id: String,
    input: Map<String, Value>,
    output: Map<String, Value>,
    failed: bool,
    at: f64,
}

const CALLS: &str = "SELECT id, task_id, input_json, output_json, error, \
                     (julianday(ended_at) - 2440587.5) * 86400.0 AS at FROM spans WHERE kind = 'tool.call' \
                     AND ended_at IS NOT NULL";

fn object(text: &str) -> Map<String, Value> {
    match sql::loads(if text.is_empty() { "{}" } else { text }) {
        Ok(Value::Object(m)) => m,
        _ => Map::new(),
    }
}

fn call(row: &Map<String, Value>) -> Option<Call> {
    let input = object(&sql::col(row, "input_json"));
    let truthy = |k: &str| input.get(k).is_some_and(ferb_py::value::truthy);
    if truthy("boundary_refused") || truthy("ferb_question") {
        return None;
    }
    Some(Call {
        id: sql::col(row, "id"),
        task_id: sql::col(row, "task_id"),
        output: object(&sql::col(row, "output_json")),
        failed: row.get("error").is_some_and(|e| !e.is_null()),
        at: row.get("at").and_then(Value::as_f64).unwrap_or(0.0),
        input,
    })
}

fn calls(db: &Db, tree_id: &str) -> Result<Vec<Call>> {
    let (where_, args) = tree_args(tree_id);
    Ok(sql::rows(
        db.conn(),
        &format!("{CALLS} AND {where_} ORDER BY started_at, rowid"),
        &args,
    )?
    .iter()
    .filter_map(call)
    .collect())
}

fn tool(c: &Call) -> &str {
    c.input.get("tool").and_then(Value::as_str).unwrap_or("")
}

fn text<'a>(m: &'a Map<String, Value>, key: &str) -> Option<&'a str> {
    m.get(key).and_then(Value::as_str).filter(|s| !s.is_empty())
}

/// The files the tree's finished `fs.move` calls moved to another folder, each once from where it first was to
/// where it ended (a chain of moves is one move), with when its last move ended: what the `moves` card counts
/// (two or more, else none), and so what its Undo takes back.
pub fn moves(db: &Db, tree_id: &str) -> Result<Vec<Moved>> {
    let mut ended: Vec<Moved> = Vec::new();
    for c in calls(db, tree_id)? {
        if tool(&c) != "fs.move" || c.failed {
            continue;
        }
        let (Some(from), Some(to)) = (text(&c.output, "moved_from"), text(&c.output, "path"))
        else {
            continue;
        };
        match ended.iter_mut().find(|m| m.to == from) {
            Some(slot) => {
                slot.to = to.to_string();
                slot.at = c.at;
            }
            None => ended.push(Moved {
                from: from.to_string(),
                to: to.to_string(),
                at: c.at,
            }),
        }
    }
    ended.retain(|m| ferb_fs::pypath::parent(&m.from) != ferb_fs::pypath::parent(&m.to));
    if ended.len() < 2 {
        ended.clear();
    }
    Ok(ended)
}

/// A finished `fs.write` that made a new file (nothing was there: no copy was kept, nothing written in place), as
/// the tool's own result names it.
fn made_by(c: &Call) -> Option<Made> {
    if tool(c) != "fs.write" || c.failed {
        return None;
    }
    let o = &c.output;
    if o.contains_key("recoverable") || o.contains_key("in_place") || o.contains_key("error") {
        return None;
    }
    Some(Made {
        path: text(o, "path")?.to_string(),
        device: o.get("device")?.as_i64()?,
        inode: o.get("inode")?.as_u64()?,
        mtime_ns: o.get("mtime_ns")?.as_i64()?,
    })
}

/// The files the tree made new, each with its write's span id: for a path written more than once, only its last
/// write counts, and only when that one made it new.
pub fn made_in(db: &Db, tree_id: &str) -> Result<Vec<(String, Made)>> {
    let mut last: Vec<(String, String, Option<Made>)> = Vec::new();
    for c in calls(db, tree_id)? {
        if tool(&c) != "fs.write" || c.failed {
            continue;
        }
        let Some(path) = text(&c.output, "path").map(str::to_string) else {
            continue;
        };
        let made = made_by(&c);
        match last.iter_mut().find(|(p, _, _)| *p == path) {
            Some(slot) => *slot = (path, c.id.clone(), made),
            None => last.push((path, c.id.clone(), made)),
        }
    }
    Ok(last
        .into_iter()
        .filter_map(|(_, id, made)| Some((id, made?)))
        .collect())
}

/// The file one write made new, with the task that wrote it: None when that span is not such a write, or when a
/// later write of the same task tree wrote the path again.
pub fn made(db: &Db, span_id: &str) -> Result<Option<(Made, String)>> {
    let rows = sql::rows(
        db.conn(),
        &format!("{CALLS} AND id = ?"),
        &[sql::text(span_id)],
    )?;
    let Some(c) = rows.first().and_then(call) else {
        return Ok(None);
    };
    let root = c.task_id.split('.').next().unwrap_or("").to_string();
    Ok(made_in(db, &root)?
        .into_iter()
        .find(|(id, _)| *id == c.id)
        .map(|(_, made)| (made, c.task_id)))
}
