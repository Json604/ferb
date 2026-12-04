//! History's search index (migration 0072, APP-1182): one full-text row a root task, holding what History shows of it
//! (redacted by the caller, as `tasks.list` shows it), its rowid the instant the task was asked, so newest first is the
//! index's own order and a batch goes on from a rowid. Writes mark the tasks whose words may have changed
//! (`task_search_dirty`, by trigger); [`pending`] and [`put`] / [`forget`] catch the index up. Reads run under a time
//! budget ([`newest`], [`count`]): a read stopped by it says so, with what it found.
//!
//! Nothing here composes or redacts text: ferb-supervisor's `history` does, with the daemon's redactor.

use std::time::{Duration, Instant};

use rusqlite::{params, Connection, OptionalExtension};

use crate::Result;

/// Migration 0072's tables (APP-1182, APP-1183): History's index, made by code from the tasks' own rows, and the sites'
/// icons. Nothing Python recorded holds them: the replays leave them out.
pub const TABLES: [&str; 4] = [
    "task_search",
    "task_search_docs",
    "task_search_dirty",
    "site_icons",
];

/// The statuses of a request still going (FERB.app's `PlaceRequest.ongoing`): History lists what ended.
pub const ONGOING: [&str; 4] = ["planned", "running", "needs_user", "paused"];

/// The words of a search as the index's tokenizer (`unicode61`) reads them: runs of letters and digits, any case.
pub fn words(text: &str) -> Vec<String> {
    text.split(|c: char| !c.is_alphanumeric())
        .filter(|w| !w.is_empty())
        .map(str::to_lowercase)
        .collect()
}

/// The FTS5 query for "his words, as typed": the words in order, the last one a word's start (`"sign the lea"*`):
/// "lease" finds "Leases", never "please". None when the text has no word.
pub fn phrase(text: &str) -> Option<String> {
    let w = words(text);
    (!w.is_empty()).then(|| format!("\"{}\"*", w.join(" ")))
}

/// The FTS5 query for a ranking by any of the words (each a word's start).
pub fn any_word(text: &str) -> Option<String> {
    let w = words(text);
    (!w.is_empty()).then(|| {
        w.iter()
            .map(|t| format!("\"{t}\"*"))
            .collect::<Vec<_>>()
            .join(" OR ")
    })
}

/// Days from 1970-01-01 to a proleptic Gregorian date.
fn days_from_civil(y: i64, m: i64, d: i64) -> i64 {
    let y = if m <= 2 { y - 1 } else { y };
    let era = if y >= 0 { y } else { y - 399 } / 400;
    let yoe = y - era * 400;
    let mp = (m + 9) % 12;
    let doy = (153 * mp + 2) / 5 + d - 1;
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    era * 146_097 + doe - 719_468
}

/// The instant of a stored ISO time, in microseconds since 1970 (a time without an offset is read as UTC); 0 when it
/// isn't one.
pub fn instant_micros(at: &str) -> i64 {
    let Ok(t) = ferb_py::time::DateTime::from_isoformat(at) else {
        return 0;
    };
    let Ok(t) = t.to_utc() else { return 0 };
    let days = days_from_civil(i64::from(t.year), i64::from(t.month), i64::from(t.day));
    let seconds =
        days * 86_400 + i64::from(t.hour) * 3600 + i64::from(t.minute) * 60 + i64::from(t.second);
    seconds * 1_000_000 + i64::from(t.microsecond)
}

/// Up to `limit` marked tasks, the newest asked first (a task no longer in the store last).
pub fn pending(conn: &Connection, limit: usize) -> Result<Vec<String>> {
    let mut stmt = conn.prepare(
        "SELECT d.task FROM task_search_dirty d LEFT JOIN tasks t ON t.id = d.task \
         ORDER BY t.created_at IS NULL, t.created_at DESC LIMIT ?",
    )?;
    let out = stmt
        .query_map([limit as i64], |r| r.get::<_, String>(0))?
        .collect::<std::result::Result<Vec<_>, _>>()?;
    Ok(out)
}

/// How many tasks are marked.
pub fn pending_count(conn: &Connection) -> Result<i64> {
    Ok(conn.query_row("SELECT COUNT(*) FROM task_search_dirty", [], |r| r.get(0))?)
}

/// A task's shown words, indexed (its row kept in place when it has one, else placed at the instant it was asked, one
/// microsecond later on a tie), and its mark cleared.
pub fn put(conn: &Connection, task: &str, created_at: &str, text: &str) -> Result<()> {
    let kept: Option<i64> = conn
        .query_row(
            "SELECT doc FROM task_search_docs WHERE task = ?",
            [task],
            |r| r.get(0),
        )
        .optional()?;
    let doc = match kept {
        Some(doc) => doc,
        None => {
            let mut doc = instant_micros(created_at);
            while conn
                .query_row(
                    "SELECT 1 FROM task_search_docs WHERE doc = ?",
                    [doc],
                    |_| Ok(()),
                )
                .optional()?
                .is_some()
            {
                doc += 1;
            }
            conn.execute(
                "INSERT INTO task_search_docs (task, doc) VALUES (?, ?)",
                params![task, doc],
            )?;
            doc
        }
    };
    conn.execute("DELETE FROM task_search WHERE rowid = ?", [doc])?;
    conn.execute(
        "INSERT INTO task_search (rowid, task, text) VALUES (?, ?, ?)",
        params![doc, task, text],
    )?;
    conn.execute("DELETE FROM task_search_dirty WHERE task = ?", [task])?;
    Ok(())
}

/// A task that is not History's (a step, a temporary chat's, one no longer stored): out of the index, its mark cleared.
pub fn forget(conn: &Connection, task: &str) -> Result<()> {
    conn.execute(
        "DELETE FROM task_search WHERE rowid IN (SELECT doc FROM task_search_docs WHERE task = ?)",
        [task],
    )?;
    conn.execute("DELETE FROM task_search_docs WHERE task = ?", [task])?;
    conn.execute("DELETE FROM task_search_dirty WHERE task = ?", [task])?;
    Ok(())
}

/// Runs `f` with SQLite interrupted at `deadline`: Ok(None) when it was.
pub fn within<T>(
    conn: &Connection,
    deadline: Instant,
    f: impl FnOnce() -> Result<T>,
) -> Result<Option<T>> {
    let left = deadline.saturating_duration_since(Instant::now());
    if left.is_zero() {
        return Ok(None);
    }
    let handle = conn.get_interrupt_handle();
    let (done_tx, done_rx) = std::sync::mpsc::channel::<()>();
    let watchdog = std::thread::spawn(move || {
        if done_rx.recv_timeout(left).is_err() {
            handle.interrupt();
        }
    });
    let out = f();
    let _ = done_tx.send(());
    let _ = watchdog.join();
    match out {
        Ok(v) => Ok(Some(v)),
        Err(e) if interrupted(&e) => Ok(None),
        Err(e) => Err(e),
    }
}

fn interrupted(e: &crate::Error) -> bool {
    matches!(e, crate::Error::Sqlite(rusqlite::Error::SqliteFailure(f, _))
        if f.code == rusqlite::ErrorCode::OperationInterrupted)
}

/// One batch of [`newest`].
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Batch {
    /// (rowid, task id), newest first.
    pub found: Vec<(i64, String)>,
    /// The rowid to go on from (the last match read, one still going included; the one given when none was read).
    pub cursor: Option<i64>,
    /// There may be more below the cursor (the index's end wasn't reached).
    pub more: bool,
    /// The time budget ended the batch before `limit` or the index's end.
    pub stopped: bool,
}

/// The ended requests holding `query` (an FTS5 query), newest asked first, below rowid `before`, at most `limit`;
/// stopped at `deadline` with what was read so far.
pub fn newest(
    conn: &Connection,
    query: &str,
    before: Option<i64>,
    limit: usize,
    deadline: Instant,
) -> Result<Batch> {
    // every match is read, one still going passed over here, so the cursor moves past whatever the budget read
    let sql = "SELECT s.rowid, s.task, t.status FROM task_search s JOIN tasks t ON t.id = s.task \
               WHERE task_search MATCH ? AND s.rowid < ? ORDER BY s.rowid DESC";
    let mut found: Vec<(i64, String)> = Vec::new();
    let mut last: Option<i64> = None;
    let mut ended = false;
    let read = within(conn, deadline, || {
        let mut stmt = conn.prepare(sql)?;
        let mut rows = stmt.query(rusqlite::params![query, before.unwrap_or(i64::MAX)])?;
        while found.len() < limit {
            if Instant::now() >= deadline {
                return Ok(());
            }
            match rows.next()? {
                Some(r) => {
                    let doc: i64 = r.get(0)?;
                    let status: String = r.get(2)?;
                    last = Some(doc);
                    if !ONGOING.contains(&status.as_str()) {
                        found.push((doc, r.get(1)?));
                    }
                }
                None => {
                    ended = true;
                    return Ok(());
                }
            }
        }
        Ok(())
    })?;
    let stopped = read.is_none() || (!ended && found.len() < limit);
    Ok(Batch {
        cursor: last.or(before),
        more: !ended,
        found,
        stopped,
    })
}

/// How many ended requests hold `query`; None when the time budget ran out first.
pub fn count(conn: &Connection, query: &str, deadline: Instant) -> Result<Option<i64>> {
    let marks = vec!["?"; ONGOING.len()].join(",");
    within(conn, deadline, || {
        let mut args: Vec<rusqlite::types::Value> = vec![query.to_string().into()];
        args.extend(
            ONGOING
                .iter()
                .map(|s| rusqlite::types::Value::from(s.to_string())),
        );
        Ok(conn.query_row(
            &format!(
                "SELECT COUNT(*) FROM task_search s JOIN tasks t ON t.id = s.task \
                 WHERE task_search MATCH ? AND t.status NOT IN ({marks})"
            ),
            rusqlite::params_from_iter(args),
            |r| r.get(0),
        )?)
    })
}

/// The ended requests ranked by bm25 for `query` (best first, at most `limit`), with their scores; empty when the
/// budget ran out.
pub fn ranked(
    conn: &Connection,
    query: &str,
    limit: usize,
    deadline: Instant,
) -> Result<Vec<(String, f64)>> {
    let marks = vec!["?"; ONGOING.len()].join(",");
    Ok(within(conn, deadline, || {
        let mut stmt = conn.prepare(&format!(
            "SELECT s.task, bm25(task_search) FROM task_search s JOIN tasks t ON t.id = s.task \
             WHERE task_search MATCH ? AND t.status NOT IN ({marks}) ORDER BY 2 LIMIT ?"
        ))?;
        let mut args: Vec<rusqlite::types::Value> = vec![query.to_string().into()];
        args.extend(
            ONGOING
                .iter()
                .map(|s| rusqlite::types::Value::from(s.to_string())),
        );
        args.push((limit as i64).into());
        let out = stmt
            .query_map(rusqlite::params_from_iter(args), |r| {
                Ok((r.get::<_, String>(0)?, r.get::<_, f64>(1)?))
            })?
            .collect::<std::result::Result<Vec<_>, _>>()?;
        Ok(out)
    })?
    .unwrap_or_default())
}

/// The budget left until `deadline`, at most `most`.
pub fn slice(deadline: Instant, most: Duration) -> Instant {
    let now = Instant::now();
    (now + most).min(deadline.max(now))
}
