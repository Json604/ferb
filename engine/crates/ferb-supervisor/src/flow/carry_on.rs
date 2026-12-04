//! Carrying an ended request on by a button, and three facts the clients' running and stopped states read (APP-1192;
//! not Python's). A carry-on is a `chat.send` whose `carry_on` names the request: the press is the owner's decision,
//! so code writes the turn's choice ("continue this task") and no planner is called; everything after the choice is
//! the planner's own continue path (control.rs `resume_ended`): the same task id, its done steps kept, its
//! confirmations asked as before.
//!
//! decision: ORCH-815, ORCH-816, ORCH-817

use std::sync::{Arc, Mutex};

use ferb_orchestrator::models::{StandingSends, SupervisorOutcome, TaskControl};
use serde_json::{json, Map, Value};

use super::{Inner, Turn};

pub const CARRY_ON_ID: &str = "carry_on must be a request's id";
pub const CARRY_ON_TEMPORARY: &str = "A temporary chat can't carry a request on.";
pub const CARRY_ON_RUNNING: &str = "That request is still running.";
pub const CARRY_ON_NOTHING: &str = "FERB has nothing kept to carry that request on from.";
pub const CARRY_ON_ENDED: &str =
    "That request wasn't stopped part-way, so there is nothing to carry on.";
/// The stored ends a request is carried on from: stopped, or done with parts left.
pub const CARRIES_ON: [&str; 2] = ["cancelled", "done_with_gaps"];

impl Inner {
    /// decision: ORCH-815 — whether FERB can carry this request on now: it is not running or restarting, FERB still
    /// keeps its task for a chat (`conversation`, else the chat it belongs to), and it ended stopped or with parts
    /// left. The refusal's words otherwise.
    pub fn can_carry_on(
        &self,
        task_id: &str,
        conversation: Option<&str>,
    ) -> Result<(), &'static str> {
        if self.live().tree_of.contains_key(task_id) || self.restart_pending(task_id) {
            return Err(CARRY_ON_RUNNING);
        }
        let chat = match conversation {
            Some(c) => Some(c.to_string()),
            None => self
                .continuity(|c| c.conversation_of(task_id))
                .ok()
                .flatten(),
        };
        let kept = chat.and_then(|c| self.continuity(|s| s.load(task_id, &c)).ok().flatten());
        if kept.is_none() {
            return Err(CARRY_ON_NOTHING);
        }
        let status = self
            .task_column(task_id, "status")
            .and_then(|v| v.as_str().map(str::to_string))
            .unwrap_or_default();
        if !CARRIES_ON.contains(&status.as_str()) {
            return Err(CARRY_ON_ENDED);
        }
        Ok(())
    }

    /// decision: ORCH-815 — the choice of a turn whose one message is a carry-on: continue that task as it was, with
    /// no new goal. `None` for any other turn, for a carry-on that arrived with another message or answered FERB's
    /// own question (the planner reads the words then), and for a request that can no longer be carried on.
    pub(crate) fn carried_on(&self, turn: &Arc<Mutex<Turn>>) -> Option<SupervisorOutcome> {
        let (request_id, session, alone) = {
            let t = turn.lock().unwrap_or_else(|e| e.into_inner());
            (
                t.request_id.clone(),
                t.session.clone(),
                t.entries.len() <= 1 && !t.joined,
            )
        };
        let task_id = self.live().carry_on.remove(&request_id)?;
        if !alone || self.can_carry_on(&task_id, Some(&session)).is_err() {
            return None;
        }
        self.journal(
            "chat.carry_on",
            json!({"request_id": request_id, "task_id": task_id}),
            None,
        );
        Some(SupervisorOutcome {
            control: Some(TaskControl {
                task_id,
                action: "continue".into(),
                new_goal: false,
                standing_sends: StandingSends::Unchanged,
                supersedes: Vec::new(),
            }),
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
        })
    }

    /// decision: ORCH-816 — what `ping` adds while FERB is stopped: when the stop was engaged (the newest
    /// `stop.engaged` journal row) and how many requests it ended (root tasks that failed with the global stop's words as
    /// their outcome's summary, ORCH-829, since the stop before it was lifted). Empty when no stop is on record.
    pub fn stop_facts(&self) -> Map<String, Value> {
        let db = self.db();
        let newest = |kind: &str| -> Option<String> {
            db.conn()
                .query_row(
                    "SELECT at FROM journal WHERE kind = ?1 ORDER BY seq DESC LIMIT 1",
                    [kind],
                    |r| r.get::<_, String>(0),
                )
                .ok()
        };
        let mut out = Map::new();
        let Some(at) = newest("stop.engaged") else {
            return out;
        };
        let since = newest("stop.lifted").unwrap_or_default();
        let ended: i64 = db
            .conn()
            .query_row(
                "SELECT COUNT(*) FROM tasks WHERE parent_id IS NULL AND status = 'failed' AND updated_at >= ?1 \
                 AND json_valid(outcome_json) AND json_extract(outcome_json, '$.summary') IN (?2, ?3)",
                rusqlite::params![
                    since,
                    crate::words::FERB_STOPPED,
                    format!(
                        "{}{}",
                        crate::words::COULD_NOT_FINISH,
                        crate::words::FERB_STOPPED
                    )
                ],
                |r| r.get(0),
            )
            .unwrap_or(0);
        out.insert("stopped_at".into(), json!(at));
        out.insert("stopped_tasks".into(), json!(ended));
        out
    }

    /// decision: ORCH-817 — a running request's live line, as its card shows it now; `None` when it has none.
    pub fn running_line(&self, tree_id: &str) -> Option<String> {
        self.runs
            .last_step(tree_id)
            .and_then(|l| l.get("line").and_then(Value::as_str).map(str::to_string))
            .map(|l| self.redact_text(&l))
            .filter(|l| !l.trim().is_empty())
    }
}
