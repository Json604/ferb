//! Each site's own icon (migration 0072, APP-1183): fetched once by code for a host a task's result names, kept as a
//! small PNG (`png`), or the reason the site had none FERB could use (`png` NULL, asked again after a while).

use rusqlite::{params, Connection, OptionalExtension};

use crate::Result;

/// What the store holds for one host.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Kept {
    /// The icon, None when the site had none FERB could use.
    pub png: Option<Vec<u8>>,
    /// When it was fetched or found missing (ISO).
    pub at: String,
    pub why: String,
}

pub fn get(conn: &Connection, host: &str) -> Result<Option<Kept>> {
    Ok(conn
        .query_row(
            "SELECT png, at, why FROM site_icons WHERE host = ?",
            [host],
            |r| {
                Ok(Kept {
                    png: r.get(0)?,
                    at: r.get(1)?,
                    why: r.get(2)?,
                })
            },
        )
        .optional()?)
}

/// The host's icon, or (`png` None) why it has none, replacing what was kept.
pub fn put(conn: &Connection, host: &str, png: Option<&[u8]>, at: &str, why: &str) -> Result<()> {
    conn.execute(
        "INSERT OR REPLACE INTO site_icons (host, png, at, why) VALUES (?, ?, ?, ?)",
        params![host, png, at, why],
    )?;
    Ok(())
}

/// APP-1198: whether a message the owner sent holds an address of `host` in his own words (its entry's `given`).
pub fn given_by_the_owner(conn: &Connection, host: &str) -> Result<bool> {
    let quoted = format!("\"{host}\"");
    Ok(conn
        .query_row(
            "SELECT 1 FROM chat_entries WHERE kind = 'message' AND instr(body_json, '\"given\"') > 0 \
             AND instr(body_json, ?) > 0 LIMIT 1",
            [&quoted],
            |_| Ok(()),
        )
        .optional()?
        .is_some())
}

/// Whether a task's result names `host` (a link's host, a send's or a payment's site) or a task reached it while it
/// worked (ORCH-809): the only hosts FERB fetches an icon for. Its result cards first, then the cards its outcome
/// recorded, then the journal's `task.site`.
pub fn named_by_a_result(conn: &Connection, host: &str) -> Result<bool> {
    let quoted = format!("\"{host}\"");
    let found = conn
        .query_row(
            "SELECT 1 FROM task_result_cards WHERE instr(cards_json, ?) > 0 LIMIT 1",
            [&quoted],
            |_| Ok(()),
        )
        .optional()?
        .is_some();
    if found {
        return Ok(true);
    }
    let in_outcome = conn
        .query_row(
            "SELECT 1 FROM tasks WHERE parent_id IS NULL AND instr(outcome_json, ?) > 0 \
             AND instr(outcome_json, '\"cards\"') > 0 LIMIT 1",
            [&quoted],
            |_| Ok(()),
        )
        .optional()?
        .is_some();
    if in_outcome {
        return Ok(true);
    }
    reached_by_a_task(conn, host)
}

/// ORCH-809: whether a task reached `host` while it worked (the journal's `task.site`, written once per site per
/// request): a running request's sites have their icons before its result names them.
pub fn reached_by_a_task(conn: &Connection, host: &str) -> Result<bool> {
    Ok(conn
        .query_row(
            "SELECT 1 FROM journal WHERE kind = 'task.site' AND json_extract(data_json, '$.host') = ? LIMIT 1",
            [host],
            |_| Ok(()),
        )
        .optional()?
        .is_some())
}
