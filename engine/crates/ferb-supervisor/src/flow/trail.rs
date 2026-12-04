//! A request's trail for FERB.app and the phones (APP-1192; not Python's): the sites a running task reaches, told
//! once each as it reaches them (`task.site`), and, for one request read by its id, its steps with the site each
//! used and the line its worker reported, and its sites with what FERB's recorded calls did on each. Everything is
//! read from FERB's own records (the gateway's `tool.call` spans, the plan's stored steps, the evidence rows); no
//! model is called and no page text is read.
//!
//! decision: ORCH-808, ORCH-809

use serde_json::{json, Map, Value};

use super::tree::{step_task, WORKER};
use super::Inner;

/// The most of a step's reported line the trail carries.
const LINE_CHARS: usize = 200;
/// The browser tool families (ferb-orchestrator `progress::BROWSERS`).
const BROWSER: [&str; 2] = ["browser.", "ferb_browser."];

fn obj(v: Value) -> Map<String, Value> {
    match v {
        Value::Object(m) => m,
        _ => Map::new(),
    }
}

/// The first line of a worker's reported words, cut to `LINE_CHARS`.
fn first_line(text: &str) -> String {
    let line = text
        .lines()
        .map(str::trim)
        .find(|l| !l.is_empty())
        .unwrap_or("");
    let mut out: String = line.chars().take(LINE_CHARS).collect();
    if line.chars().count() > LINE_CHARS {
        out.push('…');
    }
    out
}

/// A plan step's stored status as the trail says it.
fn stored_state(status: &str) -> &'static str {
    match status {
        "done" | "done_unverified" | "done_with_gaps" => "done",
        "failed" | "blocked" => "failed",
        "cancelled" => "stopped",
        "needs_user" | "paused" => "asks",
        "running" | "interrupted" => "running",
        _ => "waiting",
    }
}

/// A live step state's status (`step_state`) as the trail says it.
fn live_state(status: &str) -> &'static str {
    match status {
        "done" | "done_with_gaps" => "done",
        "failed" => "failed",
        "stopped" | "not_finished" => "stopped",
        "needs_you" => "asks",
        "wont_run" => "skipped",
        "running" | "starting" => "running",
        _ => "waiting",
    }
}

impl Inner {
    /// decision: ORCH-809 — a running task reached a site: told once per site per request, on the bus (`task.site`)
    /// and in the journal (so the site's icon can be fetched while the task still runs). `task_id` is the calling
    /// worker's task; `site` the gateway's checked target of an authorized browser call (a host), else the host of the
    /// address it was asked to open.
    pub fn site_reached(
        &self,
        task_id: &str,
        tool: &str,
        args: &Map<String, Value>,
        site: Option<&str>,
    ) {
        if !BROWSER.iter().any(|f| tool.starts_with(f)) {
            return;
        }
        let asked = args.get("url").and_then(Value::as_str).unwrap_or("");
        let host = match site.map(str::trim).filter(|s| !s.is_empty()) {
            Some(s) => s.to_ascii_lowercase(),
            None => ferb_orchestrator::trail::web_host(asked),
        };
        if host.is_empty() || !host.contains('.') || host.contains('/') || host.contains(' ') {
            return;
        }
        let root = self.tree_of_task(task_id);
        if self.root(&root).is_none() {
            return; // no running request to show it on
        }
        {
            let mut live = self.live();
            let seen = live.sites_reached.entry(root.clone()).or_default();
            if seen.contains(&host) {
                return;
            }
            seen.push(host.clone());
        }
        let step = task_id
            .strip_prefix(&format!("{root}.step."))
            .map(|s| s.split('.').next().unwrap_or(s).to_string());
        let part = step
            .as_deref()
            .and_then(|s| self.part_of(&root, s))
            .map(|(_, p)| p.id);
        // decision: ORCH-826 — and the request the task was started for (its row's), so a client can file the site by
        // its request as well as by its task; null when the row names none
        let request = {
            let db = self.db();
            db.conn()
                .query_row("SELECT request_id FROM tasks WHERE id = ?", [&root], |r| {
                    r.get::<_, Option<String>>(0)
                })
                .ok()
                .flatten()
                .filter(|r| !r.is_empty())
        };
        let data = json!({"task_id": root, "request_id": request, "host": host, "step": step, "part": part});
        self.journal("task.site", data.clone(), None);
        self.deps.daemon.publish("task.site", data);
    }

    /// What `tasks.list {task_id, trail: true}` adds to the row of the root task `tree_id` (its `status` as stored,
    /// `name` as shown): `trail`, one row per plan step (the request itself when it has no plan); `trail_sites`, one
    /// row per site; `sites_so_far`. Every word through the redactor.
    pub fn trail_of(&self, tree_id: &str, status: &str, name: &str) -> Map<String, Value> {
        let (visits, pictures) = {
            let db = self.db();
            let visits = ferb_orchestrator::trail::visits(&db, tree_id).unwrap_or_default();
            (visits, pictures(&db, tree_id))
        };
        let plan = self.plans(|p| p.load(tree_id)).ok();
        let stored = self.plans(|p| p.steps(tree_id)).unwrap_or_default();
        let live = self.root(tree_id).map(|t| t.lock().step_states.clone());
        let running = live.is_some();
        let last = if running {
            self.runs.last_step(tree_id)
        } else {
            None
        };
        let stopped = status == "cancelled";
        let mut steps: Vec<Value> = Vec::new();
        let mut took: Vec<(String, String)> = Vec::new();
        let planned: Vec<(String, String)> = match &plan {
            Some(loaded) => loaded
                .plan
                .steps
                .iter()
                .map(|s| (s.id.clone(), ferb_orchestrator::plans::step_label(s)))
                .collect(),
            None => vec![(WORKER.to_string(), String::new())],
        };
        let whole = planned.len() == 1;
        for (id, label) in &planned {
            let task = step_task(tree_id, id);
            let kept = stored.iter().find(|(k, _)| k == id).map(|(_, s)| s);
            let live_status = live
                .as_ref()
                .and_then(|m| m.get(id))
                .and_then(|s| s.get("status"))
                .and_then(Value::as_str);
            let mut state = match (live_status, kept) {
                (Some(s), _) => live_state(s),
                (None, Some(s)) => stored_state(&s.status),
                (None, None) if whole && !running => stored_state(match status {
                    "done" | "done_unverified" | "done_with_gaps" => "done",
                    "failed" => "failed",
                    "cancelled" => "cancelled",
                    _ => "pending",
                }),
                (None, None) => "waiting",
            };
            if stopped && state != "done" && state != "failed" {
                state = "stopped";
            }
            let title = if id == WORKER || label.is_empty() {
                name.to_string()
            } else {
                self.redact_text(label)
            };
            let mut row = obj(json!({"id": id, "title": title, "state": state}));
            let sites = ferb_orchestrator::trail::step_sites(&visits, &task, whole);
            if let Some(first) = sites.first() {
                row.insert("site".into(), json!(first));
                row.insert("sites".into(), json!(sites));
            }
            let reported = kept
                .and_then(|s| s.output.get("summary"))
                .and_then(Value::as_str)
                .map(first_line)
                .filter(|l| !l.is_empty())
                .map(|l| self.said(&l));
            match state {
                "done" => {
                    if let Some(line) = reported {
                        if let Some(first) = sites.first() {
                            took.push((first.clone(), line.clone()));
                        }
                        row.insert("took".into(), json!(line));
                    }
                }
                "failed" => {
                    if let Some(line) = reported {
                        row.insert("line".into(), json!(line));
                    }
                }
                "running" => {
                    let line = live
                        .as_ref()
                        .and_then(|m| m.get(id))
                        .and_then(|s| s.get("line"))
                        .and_then(Value::as_str)
                        .map(str::to_string)
                        .or_else(|| {
                            last.as_ref()
                                .and_then(|l| l.get("line"))
                                .and_then(Value::as_str)
                                .map(str::to_string)
                        });
                    if let Some(line) = line.filter(|l| !l.is_empty()) {
                        row.insert("line".into(), json!(line));
                    }
                }
                _ => {}
            }
            let under = format!("{task}.");
            if let Some((seen, _)) = pictures
                .iter()
                .rev()
                .find(|(_, t)| whole || *t == task || t.starts_with(&under))
            {
                row.insert("seen".into(), json!(seen));
            }
            steps.push(Value::Object(row));
        }
        let done = |task: &str| -> bool {
            if whole {
                return ferb_orchestrator::cards::DONE_STEP.contains(&status);
            }
            planned.iter().any(|(id, _)| {
                let step = step_task(tree_id, id);
                (task == step || task.starts_with(&format!("{step}.")))
                    && stored.iter().any(|(k, s)| {
                        k == id && ferb_orchestrator::cards::DONE_STEP.contains(&s.status.as_str())
                    })
            })
        };
        let sites: Vec<Value> = ferb_orchestrator::trail::sites(&visits, &done)
            .into_iter()
            .map(|site| {
                let mut site = obj(site);
                if let Some(t) = site.get("title").and_then(Value::as_str) {
                    let shown = self.redact_text(t);
                    site.insert("title".into(), json!(shown));
                }
                if let Some(rows) = site.get_mut("steps").and_then(Value::as_array_mut) {
                    for row in rows {
                        if let Some(l) = row.get("line").and_then(Value::as_str) {
                            let shown = self.redact_text(l);
                            row["line"] = json!(shown);
                        }
                    }
                }
                // what a step's worker reported, on the site that step used most; a site two steps share keeps the
                // later one's line
                let host = site
                    .get("site")
                    .and_then(Value::as_str)
                    .unwrap_or("")
                    .to_string();
                if let Some((_, line)) = took.iter().rev().find(|(h, _)| *h == host) {
                    site.insert("took".into(), json!(line));
                }
                Value::Object(site)
            })
            .collect();
        let mut out = Map::new();
        out.insert("trail".into(), Value::Array(steps));
        out.insert("trail_sites".into(), Value::Array(sites));
        out.insert(
            "sites_so_far".into(),
            json!(ferb_orchestrator::trail::hosts(&visits)),
        );
        out
    }
}

/// The pictures FERB's evidence store still holds of a request's tree, oldest first: (evidence id, the task that took
/// it). Kept as long as evidence is (7 days), painted at capture; served by `seen.image {id}`.
fn pictures(db: &ferb_store::Db, tree_id: &str) -> Vec<(String, String)> {
    let under = format!("{tree_id}.");
    let Ok(mut stmt) = db.conn().prepare(
        "SELECT id, task_id FROM evidence WHERE (task_id = ?1 OR substr(task_id, 1, ?2) = ?3) \
         AND mime = 'image/jpeg' AND path IS NOT NULL ORDER BY captured_at, rowid",
    ) else {
        return Vec::new();
    };
    let rows = stmt.query_map(rusqlite::params![tree_id, under.len() as i64, under], |r| {
        Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?))
    });
    match rows {
        Ok(rows) => rows.flatten().collect(),
        Err(_) => Vec::new(),
    }
}
