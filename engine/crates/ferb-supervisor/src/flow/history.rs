//! History on the Mac (APP-1182, APP-1183): what a root task shows (its name, what he asked, what came back, all
//! redacted as `tasks.list` sends them), the thing it came to and the sites it used (from its result's cards), the
//! search index of what it shows (ferb-store `task_search`, caught up here by code), and `tasks.search`: the best
//! matches by words and meaning together, then every request with his words, newest first, a batch at a time, each
//! under a time budget.
//!
//! Nothing here reads intent: the thing is the result's card types (FERB's own records), the words are matched by the
//! index, the meaning by the local model's vectors (no provider call).

use std::collections::{HashMap, HashSet};
use std::time::{Duration, Instant};

use ferb_store::task_search;
use rusqlite::Connection;
use serde_json::{json, Map, Value};

/// A batch of `tasks.search` (the owner's limit, APP-1182: 50 at a time).
pub const BATCH: usize = 50;
/// Most a call may ask for.
pub const BATCH_MAX: usize = 200;
/// Each batch's time budget (APP-1182: 0.3 s), after which it answers with what it found.
pub const BUDGET: Duration = Duration::from_millis(300);
/// Of the budget, the most a search spends catching the index up first (the rest is caught up in the background).
pub const CATCH_UP: Duration = Duration::from_millis(100);
/// The best matches (APP-1182: about ten).
pub const BEST: usize = 10;
/// The fewest characters a search starts from (APP-1182).
pub const MIN_CHARS: usize = 2;
/// Marked tasks read per step of the catch-up.
pub const CATCH_UP_STEP: usize = 200;
/// How many of each ranking the best matches fuse.
const RANKED: usize = 200;

/// What a root task shows, as `tasks.list` sends it (each redacted by the caller's redactor).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Shown {
    pub id: String,
    pub goal: String,
    pub name: String,
    pub answer: String,
}

fn text(r: &Map<String, Value>, k: &str) -> String {
    match r.get(k) {
        None | Some(Value::Null) => String::new(),
        Some(v) => ferb_py::value::py_str(v),
    }
}

/// The task's recorded outcome (`outcome_json`), `{}` when there is none.
pub fn outcome(r: &Map<String, Value>) -> Map<String, Value> {
    r.get("outcome_json")
        .and_then(Value::as_str)
        .filter(|t| !t.is_empty())
        .and_then(|t| serde_json::from_str(t).ok())
        .unwrap_or_default()
}

/// areas/rpc.py:53 `_tasks_list`'s words of one row (a `TaskResults::page` row): its goal, its short name and what
/// FERB answered (its result, else its outcome's answer, else its summary), each through `redact`.
pub fn shown(r: &Map<String, Value>, redact: &dyn Fn(&str) -> String) -> Shown {
    let outcome = outcome(r);
    let pick = |v: Option<&Value>| v.filter(|x| ferb_py::value::truthy(x)).cloned();
    let answer = pick(r.get("answer"))
        .or_else(|| pick(outcome.get("answer")))
        .or_else(|| pick(outcome.get("summary")))
        .map(|v| ferb_py::value::py_str(&v))
        .unwrap_or_default();
    let goal = text(r, "goal");
    let name = r.get("name").and_then(Value::as_str).map(str::to_string);
    Shown {
        id: text(r, "id"),
        name: redact(&ferb_orchestrator::names::shown_name(
            name.as_deref(),
            &goal,
        )),
        goal: redact(&goal),
        answer: redact(&answer),
    }
}

/// The cards a task's result carries: its result's cards (`cards_json`), else those its outcome recorded.
pub fn cards(r: &Map<String, Value>) -> Vec<Value> {
    let stored = r
        .get("cards_json")
        .and_then(Value::as_str)
        .and_then(|t| serde_json::from_str::<Value>(t).ok());
    match stored {
        Some(Value::Array(a)) if !a.is_empty() => a,
        _ => match outcome(r).get("cards") {
            Some(Value::Array(a)) => a.clone(),
            _ => Vec::new(),
        },
    }
}

fn field<'a>(card: &'a Value, k: &str) -> Option<&'a str> {
    card.get(k)
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty())
}

/// The sites a result's cards name, in their order, each once (any case): a link's host, a send's and a payment's
/// site.
// decision: APP-1183
pub fn sites(cards: &[Value]) -> Vec<String> {
    let mut seen = HashSet::new();
    let mut out = Vec::new();
    for card in cards {
        let host = match field(card, "type") {
            Some("link") => field(card, "host"),
            Some("send") | Some("payment") => field(card, "site"),
            _ => None,
        };
        if let Some(h) = host {
            if seen.insert(h.to_lowercase()) {
                out.push(h.to_string());
            }
        }
    }
    out
}

/// Picture files a tile shows as themselves.
const PICTURES: [&str; 8] = ["png", "jpg", "jpeg", "heic", "gif", "webp", "tiff", "bmp"];
/// The event kinds that are a reminder's face (an hour), not a booking's (a day and date).
const REMINDING: [&str; 3] = ["reminder", "timer", "schedule"];

/// The thing a request came to, as the redesign's `Thing` draws it (APP-1183), from its result's card types alone: a
/// payment is its receipt, a booking or a booked event its day, a send a letter, a picture file the picture itself,
/// another file its document, a reminder, timer or schedule its hour, anything else (a note, a page, links, nothing)
/// a brief.
// decision: APP-1183
pub fn thing(cards: &[Value]) -> Value {
    let of = |t: &str| cards.iter().find(|c| field(c, "type") == Some(t));
    if let Some(c) = of("payment") {
        return json!({"kind": "receipt", "amount": field(c, "amount").unwrap_or("")});
    }
    // decision: ORCH-827 — a booking the worker declared (ORCH-822's `booking` card) counts as a booked event does;
    // its time is the `when` it gave, when it gave one that parsed
    let booked = cards.iter().find(|c| match field(c, "type") {
        Some("booking") => true,
        Some("event") => {
            field(c, "when").is_some() && !REMINDING.contains(&field(c, "kind").unwrap_or(""))
        }
        _ => false,
    });
    if let Some(c) = booked {
        return json!({"kind": "booking", "at": field(c, "when").unwrap_or("")});
    }
    if of("send").is_some() {
        return json!({"kind": "letter"});
    }
    if let Some(c) = of("file") {
        let path = field(c, "path").unwrap_or("");
        let name = field(c, "name").unwrap_or(path);
        let ext = name
            .rsplit_once('.')
            .map(|(_, e)| e.to_lowercase())
            .filter(|e| !e.is_empty() && e.len() <= 5)
            .unwrap_or_default();
        if PICTURES.contains(&ext.as_str()) {
            return json!({"kind": "picture", "path": path});
        }
        return json!({"kind": "document", "type": ext.to_uppercase()});
    }
    let reminded = cards.iter().find(|c| match field(c, "type") {
        Some("reminder") => true,
        Some("event") => REMINDING.contains(&field(c, "kind").unwrap_or("")),
        _ => false,
    });
    if let Some(c) = reminded {
        let at = field(c, "when")
            .or_else(|| field(c, "due"))
            .or_else(|| field(c, "next_run"))
            .unwrap_or("");
        return json!({"kind": "reminder", "at": at});
    }
    json!({"kind": "brief"})
}

/// decision: ORCH-829 — who stopped a request, from its recorded outcome: the stop's own words are the outcome's
/// `summary` (code writes them, tree.rs and card.rs), never its `stop_reason` (a check's reason). The owner's stop
/// ends a request cancelled ("stopped by you"; a request in parts: "Stopped, as you asked."); FERB's global stop
/// ends it failed ("FERB was stopped"; in parts behind "I couldn't finish that: "). `(by, why)`; None for any
/// other end (a No, a restart with his change, a failure).
pub fn stopped(status: &str, outcome: &Map<String, Value>) -> Option<(&'static str, &'static str)> {
    use crate::words::{FERB_STOPPED, STOPPED_BY_YOU};
    let summary = outcome.get("summary").and_then(Value::as_str).unwrap_or("");
    match status {
        "cancelled"
            if summary == STOPPED_BY_YOU || summary == ferb_orchestrator::answer_marks::STOPPED =>
        {
            Some(("you", STOPPED_BY_YOU))
        }
        "failed"
            if summary == FERB_STOPPED
                || summary.strip_prefix(crate::words::COULD_NOT_FINISH) == Some(FERB_STOPPED) =>
        {
            Some(("ferb", FERB_STOPPED))
        }
        _ => None,
    }
}

/// What a tile adds to a row (`tasks.list {cards: true}`, `tasks.search`): its sites and its thing.
pub fn tile(row: &mut Map<String, Value>, r: &Map<String, Value>) {
    let cards = cards(r);
    row.insert("sites".into(), json!(sites(&cards)));
    row.insert("thing".into(), thing(&cards));
}

/// The index's text of a root task: what History shows of it, one line each.
pub fn indexed(s: &Shown) -> String {
    [s.name.as_str(), s.goal.as_str(), s.answer.as_str()].join("\n")
}

/// Catches the search index up: each marked root task's shown words (redacted by `redact`) indexed, any other marked
/// task (a step, a temporary chat's, one gone) taken out; at most until `deadline`. Returns how many it read and whether
/// any are left.
pub fn catch_up(
    db: &ferb_store::Db,
    redact: &dyn Fn(&str) -> String,
    deadline: Instant,
) -> ferb_store::Result<(usize, bool)> {
    let conn = db.conn();
    let mut done = 0;
    loop {
        if Instant::now() >= deadline {
            return Ok((done, task_search::pending_count(conn)? > 0));
        }
        let ids = task_search::pending(conn, CATCH_UP_STEP)?;
        if ids.is_empty() {
            return Ok((done, false));
        }
        let rows = ferb_store::task_results::TaskResults::new(db).rows_of(&ids)?;
        let by_id: HashMap<String, &Map<String, Value>> =
            rows.iter().map(|r| (text(r, "id"), r)).collect();
        conn.execute_batch("BEGIN IMMEDIATE")?;
        let step = (|| -> ferb_store::Result<usize> {
            let mut n = 0;
            for id in &ids {
                match by_id.get(id) {
                    Some(r) => {
                        let s = shown(r, redact);
                        task_search::put(conn, id, &text(r, "created_at"), &indexed(&s))?;
                    }
                    None => task_search::forget(conn, id)?,
                }
                n += 1;
                if Instant::now() >= deadline {
                    break;
                }
            }
            Ok(n)
        })();
        match step {
            Ok(n) => {
                conn.execute_batch("COMMIT")?;
                done += n;
            }
            Err(e) => {
                let _ = conn.execute_batch("ROLLBACK");
                return Err(e);
            }
        }
    }
}

/// A search's words: trimmed, at least [`MIN_CHARS`] characters, with a word the index can read.
pub fn query(text: &str) -> Result<String, &'static str> {
    let t = text.trim();
    if t.chars().count() < MIN_CHARS || task_search::phrase(t).is_none() {
        return Err("say at least two letters or digits to look for");
    }
    Ok(t.to_string())
}

/// One batch's findings, before the rows are drawn.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct Found {
    /// The best matches by words and meaning (first batch only), best first.
    pub best: Vec<String>,
    /// Every request with his words, newest first.
    pub rows: Vec<String>,
    pub cursor: Option<i64>,
    pub more: bool,
    pub stopped: bool,
    /// How many ended requests hold his words (first batch only, when the budget allowed).
    pub total: Option<i64>,
}

/// The chat index's root tasks for its matches: `request` names a message's request, a task or a step (its tree).
fn roots_of(conn: &Connection, requests: &[String]) -> ferb_store::Result<Vec<String>> {
    let mut out: Vec<String> = Vec::new();
    let mut seen = HashSet::new();
    let mut stmt = conn.prepare(
        "SELECT t.id FROM tasks t WHERE t.parent_id IS NULL AND (t.request_id = ?1 OR t.id = ?1 \
         OR t.id = (SELECT tree_id FROM tasks WHERE id = ?1)) ORDER BY t.created_at",
    )?;
    for r in requests {
        if r.is_empty() {
            continue;
        }
        let ids = stmt
            .query_map([r], |row| row.get::<_, String>(0))?
            .collect::<Result<Vec<_>, _>>()?;
        for id in ids {
            if seen.insert(id.clone()) {
                out.push(id);
            }
        }
    }
    Ok(out)
}

fn ranking(ids: &[String]) -> ferb_memory::search::Ranking {
    let mut r = ferb_memory::search::Ranking::default();
    for (n, id) in ids.iter().enumerate() {
        if !r.iter().any(|(k, _)| k == id) {
            r.set(id, n);
        }
    }
    r
}

/// The best matches: the History index's bm25 by any of his words, the conversation's own index (what he asked and
/// what came back, ferb-memory's chat_fts) and the local model's nearest conversation entries (`vector`, from
/// `model`), each turned into root tasks and fused by reciprocal rank; ended requests only, at most [`BEST`].
pub fn best(
    conn: &Connection,
    text: &str,
    vector: Option<(&str, &[i8])>,
    deadline: Instant,
) -> ferb_store::Result<Vec<String>> {
    let Some(any) = task_search::any_word(text) else {
        return Ok(Vec::new());
    };
    let mut rankings = Vec::new();
    let own: Vec<String> = task_search::ranked(conn, &any, RANKED, deadline)?
        .into_iter()
        .map(|(id, _)| id)
        .collect();
    rankings.push(ranking(&own));
    let said = task_search::within(conn, deadline, || {
        let mut stmt = conn.prepare(
            "SELECT request FROM chat_fts WHERE chat_fts MATCH ? ORDER BY bm25(chat_fts) LIMIT ?",
        )?;
        let out = stmt
            .query_map(rusqlite::params![any, RANKED as i64], |r| {
                r.get::<_, String>(0)
            })?
            .collect::<Result<Vec<_>, _>>()?;
        Ok(out)
    })?
    .unwrap_or_default();
    rankings.push(ranking(&roots_of(conn, &said)?));
    if let Some((model, v)) = vector {
        if Instant::now() < deadline {
            let near = ferb_memory::vectors::nearest(
                conn,
                model,
                v,
                &["chat"],
                ferb_memory::search::NEAREST,
            )
            .unwrap_or_default();
            let docs: Vec<String> = near
                .into_iter()
                .filter(|(_, s)| *s >= ferb_memory::search::MIN_SIMILARITY)
                .map(|(d, _)| d)
                .collect();
            let mut requests = Vec::new();
            let mut stmt = conn.prepare("SELECT request FROM chat_fts WHERE doc = ?")?;
            for d in &docs {
                if let Some(r) = stmt
                    .query_map([d], |r| r.get::<_, String>(0))?
                    .next()
                    .transpose()?
                {
                    requests.push(r);
                }
            }
            rankings.push(ranking(&roots_of(conn, &requests)?));
        }
    }
    let mut fused = ferb_memory::search::fused(&rankings);
    fused.sort_by(|a, b| b.1.partial_cmp(&a.1).unwrap_or(std::cmp::Ordering::Equal));
    let ids: Vec<String> = fused.into_iter().map(|(id, _)| id).collect();
    // ended requests only, as History lists them; a temporary chat's are never indexed or listed
    let ended = ended_of(conn, &ids)?;
    Ok(ids
        .into_iter()
        .filter(|id| ended.contains(id))
        .take(BEST)
        .collect())
}

/// Which of these root tasks have ended (not still going) and are History's (not a temporary chat's).
fn ended_of(conn: &Connection, ids: &[String]) -> ferb_store::Result<HashSet<String>> {
    let mut out = HashSet::new();
    let ongoing = vec!["?"; task_search::ONGOING.len()].join(",");
    for chunk in ids.chunks(400) {
        let marks = vec!["?"; chunk.len()].join(",");
        let mut stmt = conn.prepare(&format!(
            "SELECT id FROM tasks WHERE parent_id IS NULL AND id IN ({marks}) AND status NOT IN ({ongoing}) \
             AND COALESCE(request_id, '') NOT LIKE '{}%'",
            ferb_core::temporary::REQUEST_PREFIX
        ))?;
        let mut args: Vec<String> = chunk.to_vec();
        args.extend(task_search::ONGOING.iter().map(|s| s.to_string()));
        for id in stmt.query_map(rusqlite::params_from_iter(args), |r| r.get::<_, String>(0))? {
            out.insert(id?);
        }
    }
    Ok(out)
}

/// One batch of `tasks.search` on `db` (a connection that may write: the indexes are caught up first): the first
/// (`cursor` None) adds the best matches and the count. Everything is done by `deadline`; what the budget cut says
/// `stopped`, and the next batch goes on from `cursor`.
// decision: APP-1182
pub fn search(
    db: &ferb_store::Db,
    redact: &dyn Fn(&str) -> String,
    text: &str,
    cursor: Option<i64>,
    limit: usize,
    vector: Option<(&str, &[i8])>,
    deadline: Instant,
) -> ferb_store::Result<Found> {
    let conn = db.conn();
    // a busy store (the writer holding it past busy_timeout) leaves the catch-up to the background pass: the search
    // answers from what is indexed
    let _ = catch_up(db, redact, task_search::slice(deadline, CATCH_UP));
    let Some(phrase) = task_search::phrase(text) else {
        return Ok(Found::default());
    };
    let batch = task_search::newest(conn, &phrase, cursor, limit, deadline)?;
    let mut found = Found {
        rows: batch.found.into_iter().map(|(_, id)| id).collect(),
        cursor: batch.cursor,
        more: batch.more,
        stopped: batch.stopped,
        ..Found::default()
    };
    if cursor.is_none() {
        found.total = task_search::count(conn, &phrase, deadline)?;
        // the conversation's own index, caught up as far as the budget allows (its background embedder does the rest)
        if Instant::now() < deadline {
            let clock = NoClock;
            let memory = ferb_memory::search::MemorySearch::new(conn, &clock, None);
            let _ = memory.index_chat(&|| Instant::now() >= deadline);
        }
        found.best = best(conn, text, vector, deadline)?;
    }
    Ok(found)
}

/// The chat index's catch-up reads no clock.
struct NoClock;

impl ferb_memory::search::Clock for NoClock {
    fn now(&self) -> ferb_memory::times::DateTime {
        ferb_py::time::DateTime::utc_from_unix(0, 0)
    }
}
