//! What a result's cards say beyond Python's (APP-1192): a file's kind, size and folder and the site it was downloaded
//! from; the files a task moved, as one card; the page a payment went through on; the days of the week a repeat runs.
//! Each is a fact FERB already holds (the file system's own answer, the `downloads` table, the gateway's recorded
//! `fs.move` and browser calls, the schedule's rule); nothing here reads a file's contents, a page or an answer.
//!
//! decision: ORCH-812

use ferb_clock::schedules::Rule;
use ferb_orchestrator::trail::Visit;
use ferb_store::Db;
use serde_json::{json, Map, Value};

use super::Inner;

/// How many of a folder's moved files a `moves` card names.
const NAMES: usize = 3;
/// The reference of a memory FERB's code showed a run because it matched (ferb-daemon `candidates.rs`), before its id.
pub const MATCHED: &str = "memory.read item_id=";
/// The most memories a `used_memory` card lists.
pub const USED_MOST: usize = 5;

/// What a file is, from its name: the rule `phone.things` uses (ferb-daemon `phone/find.rs thing_kind`).
pub fn file_kind(name: &str, dir: bool) -> &'static str {
    if dir {
        return "folder";
    }
    let ext = name
        .rsplit_once('.')
        .map(|(_, e)| e.to_ascii_lowercase())
        .unwrap_or_default();
    match ext.as_str() {
        "jpg" | "jpeg" | "png" | "heic" | "heif" | "gif" | "webp" | "tif" | "tiff" | "bmp" => {
            "picture"
        }
        "mov" | "mp4" | "m4v" | "avi" | "mkv" | "webm" => "video",
        _ => "document",
    }
}

/// A folder in the owner's terms: its names from his home folder down (from the disk's top outside it), " › " between
/// them; "" for the home folder itself.
pub fn folder_words(folder: &str, home: &str) -> String {
    let home = home.trim_end_matches('/');
    let rest = match folder.strip_prefix(home) {
        Some(r) if !home.is_empty() && (r.is_empty() || r.starts_with('/')) => r,
        _ => folder,
    };
    rest.split('/')
        .filter(|p| !p.is_empty())
        .collect::<Vec<_>>()
        .join(" › ")
}

/// The days of the week a repeat runs, Monday first, and its time of day ("HH:MM", the schedule's own zone): `None` for
/// a repeat that isn't by the day (every N minutes, once).
pub fn week(rule: &Rule) -> Option<(Vec<bool>, String)> {
    let days: Vec<bool> = match rule.repeat.as_str() {
        "daily" => vec![true; 7],
        "weekdays" => (0..7).map(|d| d < 5).collect(),
        "weekly" => {
            let on = rule.weekday.filter(|w| (0..7).contains(w))?;
            (0..7).map(|d| d == on).collect()
        }
        _ => return None,
    };
    Some((days, rule.at.clone()))
}

/// An event card with its repeat's week (`days`, `at`), when the repeat is by the day.
pub fn with_week(mut card: Value, rule: Option<&Rule>) -> Value {
    if let Some((days, at)) = rule.and_then(week) {
        card["days"] = json!(days);
        if !at.is_empty() {
            card["at"] = json!(at);
        }
    }
    card
}

fn parent(path: &str) -> String {
    ferb_fs::pypath::parent(path)
}

/// The `moves` card of these finished moves, each (from, to) in order: `None` for fewer than two files that changed
/// folder. A file moved on again counts once, at where it ended; a rename in place is not a move.
pub fn moves_card(moves: &[(String, String)]) -> Option<Value> {
    let mut ended: Vec<(String, String)> = Vec::new();
    for (from, to) in moves {
        match ended.iter_mut().find(|(_, at)| at == from) {
            Some(slot) => slot.1 = to.clone(),
            None => ended.push((from.clone(), to.clone())),
        }
    }
    ended.retain(|(from, to)| parent(from) != parent(to));
    if ended.len() < 2 {
        return None;
    }
    let mut folders: Vec<(String, Vec<String>)> = Vec::new();
    for (_, to) in &ended {
        let folder = parent(to);
        let name = ferb_fs::pypath::name(to);
        match folders.iter_mut().find(|(f, _)| *f == folder) {
            Some(slot) => slot.1.push(name),
            None => folders.push((folder, vec![name])),
        }
    }
    let mut order: Vec<(usize, (String, Vec<String>))> = folders.into_iter().enumerate().collect();
    order.sort_by(|a, b| b.1 .1.len().cmp(&a.1 .1.len()).then(a.0.cmp(&b.0)));
    let rows: Vec<Value> = order
        .into_iter()
        .map(|(_, (folder, names))| {
            json!({"name": ferb_fs::pypath::name(&folder), "path": folder, "count": names.len(),
                   "names": names.iter().take(NAMES).collect::<Vec<_>>()})
        })
        .collect();
    let mut card = Map::new();
    card.insert("type".into(), json!("moves"));
    card.insert("count".into(), json!(ended.len()));
    card.insert("folders".into(), Value::Array(rows));
    let first = parent(&ended[0].0);
    if ended.iter().all(|(from, _)| parent(from) == first) {
        card.insert("from".into(), json!(ferb_fs::pypath::name(&first)));
        card.insert("from_path".into(), json!(first));
    }
    Some(Value::Object(card))
}

/// decision: ORCH-825 — the files a request moved can all go back: its moves card says so when the card's own count is
/// the count of moves FERB can take back (the same calls, read once more with their times).
pub fn moves_undo(card: &mut Value, tree_id: &str, undoable: u64) {
    if card.get("count").and_then(Value::as_u64) == Some(undoable) {
        card["undo"] = ferb_orchestrator::undo::can(&ferb_orchestrator::undo::What::Files(
            tree_id.to_string(),
        ));
    }
}

/// decision: ORCH-825 — a file this request made new (`made`: each with its write's span id), still as it wrote it,
/// can be taken back: its file card says so. Never an overwritten or edited file, never one changed since.
pub fn made_undo(card: &mut Value, home: &str, made: &[(String, ferb_orchestrator::undo::Made)]) {
    let path = card
        .get("path")
        .and_then(Value::as_str)
        .unwrap_or("")
        .to_string();
    let full = ferb_fs::pypath::expanduser(&path, home);
    let new = made
        .iter()
        .find(|(_, m)| m.path == full || m.path == path)
        .filter(|(_, m)| ferb_orchestrator::undo::untouched(m));
    if let Some((span, _)) = new {
        card["undo"] =
            ferb_orchestrator::undo::can(&ferb_orchestrator::undo::What::Made(span.clone()));
    }
}

/// The tree's finished `fs.move` calls that moved something, in order: (from, to), as the tool's own result says.
fn moved(db: &Db, tree_id: &str) -> Vec<(String, String)> {
    ferb_orchestrator::cards::recorded(db, tree_id)
        .unwrap_or_default()
        .iter()
        .filter(|r| r.tool() == "fs.move" && r.error.is_none())
        .filter_map(|r| {
            let at = |k: &str| {
                r.output
                    .get(k)
                    .and_then(Value::as_str)
                    .filter(|s| !s.is_empty())
                    .map(str::to_string)
            };
            Some((at("moved_from")?, at("path")?))
        })
        .collect()
}

/// Where each file the tree's downloads took came from: (the file's path, the host it was downloaded from).
fn download_hosts(db: &Db, tree_id: &str) -> Vec<(String, String)> {
    let under = format!("{tree_id}.");
    let Ok(mut stmt) = db.conn().prepare(
        "SELECT path, source_url FROM downloads WHERE state = 'taken' AND path IS NOT NULL \
         AND source_url IS NOT NULL AND (task_id = ?1 OR substr(task_id, 1, ?2) = ?3) ORDER BY at, rowid",
    ) else {
        return Vec::new();
    };
    let rows = stmt.query_map(rusqlite::params![tree_id, under.len() as i64, under], |r| {
        Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?))
    });
    match rows {
        Ok(rows) => rows
            .flatten()
            .map(|(path, url)| (path, ferb_orchestrator::trail::web_host(&url)))
            .filter(|(_, host)| !host.is_empty())
            .collect(),
        Err(_) => Vec::new(),
    }
}

/// decision: ORCH-831 — the memories a request relied on: of the ones its done steps named in `followed`, in that
/// order, only those FERB really gave it (ORCH-814: shown by FERB's code because they matched, a `context.exposure`
/// span of the tree whose `reference` names the item, or opened by a worker, a finished `memory.read` call); each
/// still kept and current; at most [`USED_MOST`]. Rows: (id, the memory's words, its origin, when it was kept).
pub fn used_memory(
    db: &Db,
    tree_id: &str,
    followed: &[String],
) -> Vec<(String, String, String, String)> {
    let mut ids: Vec<String> = Vec::new();
    let (where_, args) = ferb_orchestrator::cards::tree_args(tree_id);
    if let Ok(mut stmt) = db.conn().prepare(&format!(
        "SELECT json_extract(input_json, '$.reference') FROM spans WHERE kind = 'context.exposure' AND {where_} \
         AND json_valid(input_json) ORDER BY started_at, rowid"
    )) {
        if let Ok(rows) = stmt.query_map(rusqlite::params_from_iter(args.iter()), |r| {
            r.get::<_, Option<String>>(0)
        }) {
            ids.extend(
                rows.flatten()
                    .flatten()
                    .filter_map(|r| r.strip_prefix(MATCHED).map(str::to_string)),
            );
        }
    }
    for r in ferb_orchestrator::cards::recorded(db, tree_id).unwrap_or_default() {
        if r.tool() == "memory.read" && r.error.is_none() {
            if let Some(id) = r
                .input
                .get("args")
                .and_then(|a| a.get("item_id"))
                .and_then(Value::as_str)
            {
                ids.push(id.to_string());
            }
        }
    }
    let mut out: Vec<(String, String, String, String)> = Vec::new();
    for id in followed.iter().filter(|f| ids.contains(f)).cloned() {
        if out.len() == USED_MOST || id.is_empty() || out.iter().any(|(have, ..)| *have == id) {
            continue;
        }
        let row = db.conn().query_row(
            "SELECT content, origin, observed_at FROM memory_items WHERE id = ?1 AND status = 'active' \
             AND valid_to IS NULL",
            [&id],
            |r| {
                Ok((
                    r.get::<_, String>(0)?,
                    r.get::<_, String>(1)?,
                    r.get::<_, String>(2)?,
                ))
            },
        );
        if let Ok((words, origin, kept_at)) = row {
            out.push((id, words, origin, kept_at));
        }
    }
    out
}

/// ORCH-822: a date and time as a worker wrote it from a page ("2026-12-10T20:00", with or without an offset) as an
/// ISO time with its offset: the Mac's own zone for one without. None for a day alone or anything else.
pub fn local_time(zone: &ferb_clock::zone::Zone, text: &str) -> Option<String> {
    if !text.contains('T') {
        return None;
    }
    match ferb_clock::py::parse_maybe_naive(text) {
        Ok(Some(t)) => Some(ferb_clock::py::iso(&t)),
        Ok(None) => {
            let d = ferb_py::time::DateTime::from_isoformat(text).ok()?;
            let naive = chrono::NaiveDate::from_ymd_opt(d.year, d.month, d.day)?
                .and_hms_opt(d.hour, d.minute, d.second)?;
            zone.wall_dt(naive).ok().map(|t| ferb_clock::py::iso(&t))
        }
        Err(_) => None,
    }
}

impl Inner {
    /// decision: ORCH-812 — a result's cards with the facts FERB holds about them: a `file` card's `kind`, `size`,
    /// `folder` and `from`; a `payment` card's `url` (the page the approved payment went through on); and one `moves`
    /// card for the files the task moved.
    pub(crate) fn card_facts(
        &self,
        tree_id: &str,
        cards: Vec<Value>,
        visits: &[Visit],
    ) -> Vec<Value> {
        let (from, moves, undo_moves, made) = {
            let db = self.db();
            (
                download_hosts(&db, tree_id),
                moved(&db, tree_id),
                // decision: ORCH-825 — only while every one of them is where FERB left it and unwritten since (a
                // file the request itself wrote after moving it would not go back whole)
                ferb_orchestrator::undo::moves(&db, tree_id)
                    .ok()
                    .filter(|m| {
                        ferb_orchestrator::undo::stand(m) == ferb_orchestrator::undo::Stand::Can
                    })
                    .map_or(0, |m| m.len() as u64),
                ferb_orchestrator::undo::made_in(&db, tree_id).unwrap_or_default(),
            )
        };
        let home = self.deps.home.clone();
        // decision: ORCH-818 — which part of a request with parts a card belongs to, when FERB's records tie it to
        // exactly one: every call on a link's or payment's site was that part's; a file is among the artifacts that
        // part's step reported
        let part_of_task = |task: &str| -> Option<String> {
            let step = task
                .strip_prefix(&format!("{tree_id}.step."))?
                .split('.')
                .next()?
                .to_string();
            self.part_of(tree_id, &step).map(|(_, p)| p.id)
        };
        let site_part = |host: &str| -> Option<String> {
            let mut parts = visits
                .iter()
                .filter(|v| v.host == host)
                .map(|v| part_of_task(&v.task_id));
            let first = parts.next()??;
            parts
                .all(|p| p.as_deref() == Some(first.as_str()))
                .then_some(first)
        };
        let steps = self.plans(|p| p.steps(tree_id)).unwrap_or_default();
        // decision: ORCH-831 — the memory items the request's done steps said they relied on
        let followed: Vec<String> = steps
            .iter()
            .filter(|(_, state)| {
                ferb_orchestrator::cards::DONE_STEP.contains(&state.status.as_str())
            })
            .flat_map(|(_, state)| {
                state
                    .output
                    .get("followed")
                    .and_then(Value::as_array)
                    .into_iter()
                    .flatten()
                    .filter_map(Value::as_str)
                    .map(str::to_string)
                    .collect::<Vec<_>>()
            })
            .collect();
        let used = if followed.is_empty() {
            Vec::new()
        } else {
            used_memory(&self.db(), tree_id, &followed)
        };
        let made_by: Vec<(String, String)> = steps
            .iter()
            .filter_map(|(step, state)| {
                let part = self.part_of(tree_id, step).map(|(_, p)| p.id)?;
                Some(
                    state
                        .output
                        .get("artifacts")
                        .and_then(Value::as_array)
                        .cloned()
                        .unwrap_or_default()
                        .into_iter()
                        .filter_map(|a| a.as_str().map(|a| (a.to_string(), part.clone())))
                        .collect::<Vec<_>>(),
                )
            })
            .flatten()
            .collect();
        let mut out: Vec<Value> = cards
            .into_iter()
            .map(|mut card| {
                let part = match card.get("type").and_then(Value::as_str) {
                    Some("link") => site_part(
                        &card
                            .get("host")
                            .and_then(Value::as_str)
                            .unwrap_or("")
                            .to_ascii_lowercase(),
                    ),
                    Some("payment") => site_part(
                        &card
                            .get("site")
                            .and_then(Value::as_str)
                            .unwrap_or("")
                            .to_ascii_lowercase(),
                    ),
                    Some("file") => {
                        let path = card.get("path").and_then(Value::as_str).unwrap_or("");
                        let mut parts = made_by.iter().filter(|(a, _)| a == path).map(|(_, p)| p);
                        match (parts.next(), parts.next()) {
                            (Some(one), None) => Some(one.clone()),
                            _ => None,
                        }
                    }
                    _ => None,
                };
                if let Some(part) = part {
                    card["part"] = json!(part);
                }
                match card.get("type").and_then(Value::as_str) {
                    Some("file") => {
                        self.file_facts(&mut card, &home, &from);
                        made_undo(&mut card, &home, &made);
                    }
                    Some("payment") => {
                        let site = card
                            .get("site")
                            .and_then(Value::as_str)
                            .unwrap_or("")
                            .to_ascii_lowercase();
                        let paid = visits.iter().rev().find(|v| {
                            v.host == site
                                && v.error.is_none()
                                && v.kinds.contains("pay")
                                && v.url.starts_with("https://")
                        });
                        if let Some(v) = paid.filter(|_| !site.is_empty()) {
                            card["url"] = json!(self.redact_text(&v.url));
                        }
                    }
                    _ => {}
                }
                card
            })
            .collect();
        // decision: ORCH-822 — what only the worker could say (a booking, an event it made, a call, a refund, its
        // pick, a list, a picture's caption): the `things` of each step that ended done, as cards marked the worker's
        let reached = ferb_orchestrator::trail::hosts(visits);
        let zone = self.deps.clock.zone();
        let when = |text: &str| local_time(&zone, text);
        for (step, state) in &steps {
            if !ferb_orchestrator::cards::DONE_STEP.contains(&state.status.as_str()) {
                continue;
            }
            let things: Vec<Value> = state
                .output
                .get("things")
                .and_then(Value::as_array)
                .map(|t| t.iter().map(|t| self.redact(t)).collect())
                .unwrap_or_default();
            if things.is_empty() {
                continue;
            }
            let part = self.part_of(tree_id, step).map(|(_, p)| p.id);
            let made = ferb_orchestrator::things::cards(&things, &mut out, &reached, &when);
            out.extend(made.into_iter().map(|mut card| {
                if let Some(part) = &part {
                    card["part"] = json!(part);
                }
                card
            }));
        }
        if let Some(card) = moves_card(&moves) {
            let mut card = self.redact(&card);
            moves_undo(&mut card, tree_id, undo_moves);
            out.push(card);
        }
        if !used.is_empty() {
            // decision: ORCH-831 — the memories this request relied on, as one card
            let items: Vec<Value> = used
                .iter()
                .map(|(id, words, origin, kept_at)| {
                    json!({"id": id, "words": self.redact_text(words), "origin": origin, "kept_at": kept_at})
                })
                .collect();
            out.push(json!({"type": "used_memory", "items": items}));
        }
        out
    }

    fn file_facts(&self, card: &mut Value, home: &str, from: &[(String, String)]) {
        let Some(path) = card.get("path").and_then(Value::as_str).map(str::to_string) else {
            return;
        };
        let full = ferb_fs::pypath::expanduser(&path, home);
        if self.deps.daemon.read_denied(&full) {
            return;
        }
        let Ok(meta) = std::fs::metadata(&full) else {
            return;
        };
        let name = ferb_fs::pypath::name(&full);
        card["kind"] = json!(file_kind(&name, meta.is_dir()));
        if meta.is_file() {
            card["size"] = json!(meta.len());
        }
        let folder = folder_words(&parent(&full), home);
        if !folder.is_empty() {
            card["folder"] = json!(self.redact_text(&folder));
        }
        if let Some((_, host)) = from.iter().rev().find(|(p, _)| *p == full || *p == path) {
            card["from"] = json!(host);
        }
    }
}
