//! decision: ORCH-783 — the start's pass over tasks an older build left "waiting on you" with nothing the owner can
//! answer. A task ends waiting on the owner only while it has a question he can answer (tree.rs `final_`); before
//! that rule a task whose question he refused, or that never asked one, stayed `needs_user` for good (live
//! 2026-11-27, task 7d8e3e00: its question refused at 10:23:20, the task left waiting four days). At each start, before
//! anything is served, every such task gets the end today's rule gives it, once (a task it ended is no longer
//! `needs_user`, so the pass finds nothing the next time):
//!
//! - its latest question (`plan.question` or `loop.question`) was refused (`question.answered` or `approval.resolved`
//!   with state `denied`): `cancelled`, "Not done, as you asked." (the owner's No, as `final_` ends it);
//! - it never asked one (no such row) and isn't a scheduled run (whose question was asked in its posted answer, as a
//!   run nobody attends asks, ORCH-680): `failed`, "I couldn't finish this task." with the worker's own summary.
//!
//! Anything else stays as it is: a task with a question it asked and the owner never refused, a paused task (status
//! `paused`, never read here), a tree that resumes. Each end is journaled (`task.wait_ended` with its why and the
//! question's approval, then `task.outcome`), its task row, plan row and result written, and its `task.result` handed
//! to the chat's entries after their own start-up pass ([`Inner::tell_ended_waits`]).

use std::collections::BTreeSet;

use rusqlite::types::Value as Sql;
use serde_json::{json, Map, Value};

use super::Inner;

impl Inner {
    /// ORCH-783: the pass (see the module). The tasks it ended, in their table order.
    pub fn end_stuck_waits(&self, resuming: &[String]) -> Vec<String> {
        let rows = {
            let db = self.db();
            ferb_orchestrator::sql::rows(
                db.conn(),
                "SELECT id, request_id, goal, outcome_json FROM tasks WHERE status = 'needs_user' AND id = tree_id \
                 ORDER BY rowid",
                &[],
            )
            .unwrap_or_default()
        };
        let mut ended = Vec::new();
        for r in rows {
            let id = ferb_orchestrator::sql::col(&r, "id");
            if resuming.contains(&id) || self.temporary_task(&id) {
                continue;
            }
            let (approval, refused, asked) = self.last_question(&id);
            let scheduled = self.scheduled_task(&id);
            let mut outcome: Map<String, Value> =
                serde_json::from_str(&ferb_orchestrator::sql::col(&r, "outcome_json"))
                    .unwrap_or_default();
            let (status, summary, why) = if refused {
                (
                    "cancelled",
                    ferb_orchestrator::answer_marks::DECLINED_LINE.to_string(),
                    "question_refused",
                )
            } else if !asked && !scheduled {
                let worker = outcome
                    .get("subtasks")
                    .and_then(|s| s.get(super::tree::WORKER))
                    .and_then(|w| w.get("summary"))
                    .and_then(Value::as_str)
                    .unwrap_or("")
                    .to_string();
                let worker = worker
                    .strip_prefix(crate::words::NEEDS_ANSWER)
                    .unwrap_or(&worker)
                    .to_string();
                let said = ferb_orchestrator::py::strip(&format!(
                    "{} {}",
                    ferb_orchestrator::answer_marks::NOT_FINISHED,
                    crate::lines::sentence(&worker)
                ))
                .to_string();
                ("failed", said, "no_question")
            } else {
                continue;
            };
            let now = self.now_iso();
            outcome.insert("status".into(), json!(status));
            outcome.insert("summary".into(), json!(summary));
            outcome.insert("answer".into(), json!(summary));
            self.set_status(&id, status, Some(&Value::Object(outcome.clone())));
            let _ = self.plans(|p| p.set_status(&id, status));
            self.journal(
                "task.wait_ended",
                json!({"task_id": id, "status": status, "why": why, "approval_id": approval}),
                None,
            );
            self.journal(
                "task.outcome",
                json!({"task_id": id, "status": status, "summary": summary, "after_restart": true}),
                None,
            );
            let goal = ferb_orchestrator::sql::col(&r, "goal");
            let name = outcome
                .get("name")
                .and_then(Value::as_str)
                .unwrap_or("")
                .to_string();
            {
                let db = self.db();
                let _ = ferb_store::task_results::TaskResults::new(&db).record(
                    &id,
                    &now,
                    status,
                    &goal,
                    &summary,
                    true,
                    Some(&json!([])),
                    &name,
                );
            }
            let event = json!({"type": "outcome", "task_id": id,
                "request_id": ferb_orchestrator::sql::col(&r, "request_id"), "status": status, "summary": summary,
                "answer": summary, "goal": goal, "name": name, "at": now, "shown": true});
            self.live().ended_waits.push(event);
            ended.push(id);
        }
        ended
    }

    /// The latest question a task asked the owner (its approval id), whether he refused it, and whether it asked any.
    fn last_question(&self, task_id: &str) -> (Option<String>, bool, bool) {
        let db = self.db();
        let asked = ferb_orchestrator::sql::rows(
            db.conn(),
            "SELECT data_json FROM journal WHERE kind IN ('plan.question', 'loop.question') \
             AND json_extract(data_json, '$.task_id') = ? ORDER BY seq DESC LIMIT 1",
            &[Sql::Text(task_id.into())],
        )
        .unwrap_or_default();
        let Some(row) = asked.first() else {
            return (None, false, false);
        };
        let data: Value = serde_json::from_str(&ferb_orchestrator::sql::col(row, "data_json"))
            .unwrap_or_default();
        let Some(approval) = data.get("approval_id").and_then(Value::as_str) else {
            return (None, false, true);
        };
        let state = ferb_orchestrator::sql::rows(
            db.conn(),
            "SELECT json_extract(data_json, '$.state') AS state FROM journal \
             WHERE kind IN ('question.answered', 'approval.resolved') \
             AND json_extract(data_json, '$.approval_id') = ? ORDER BY seq DESC LIMIT 1",
            &[Sql::Text(approval.into())],
        )
        .unwrap_or_default()
        .first()
        .map(|r| ferb_orchestrator::sql::col(r, "state"))
        .unwrap_or_default();
        (Some(approval.to_string()), state == "denied", true)
    }

    /// A schedule's run: its plan's request carries its schedule, or its chat is the schedule's.
    fn scheduled_task(&self, task_id: &str) -> bool {
        let planned = self
            .plans(|p| p.load(task_id))
            .ok()
            .and_then(|l| l.request.get("schedule").cloned())
            .is_some_and(|s| ferb_py::value::truthy(&s));
        planned
            || self
                .continuity(|c| c.conversation_of(task_id))
                .ok()
                .flatten()
                .is_some_and(|c| c.starts_with("schedule:"))
    }

    /// ORCH-783: the pass's ends, told to the chat's entries once (after their own start-up pass).
    pub(crate) fn tell_ended_waits(&self) -> BTreeSet<String> {
        let ended = std::mem::take(&mut self.live().ended_waits);
        let me = self.me();
        let mut told = BTreeSet::new();
        for ev in ended {
            if let Some(id) = ev.get("task_id").and_then(Value::as_str) {
                told.insert(id.to_string());
            }
            self.chat_log.bus(&me, "task.result", ev);
        }
        told
    }
}
