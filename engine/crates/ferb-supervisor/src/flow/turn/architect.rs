//! The task architect (kb/plans/front-door.md, step 7): a complex hand-off's task written with `architect.md` and its
//! part of the answer form (kind task or clarify, the task, the text), checked and repaired as the planner's is.
//!
//! In a chat turn it runs after the turn has answered (ORCH-762): the front door's ack is shown, the chat's line is let
//! go, and the architect works as the job of the task it writes, under that task's own cancel, so the owner's next
//! message is a turn of its own and never restarts it. While it works the task is in the status facts as "planning"
//! under the id its tree then keeps; a stop ends it (the stop's reply tells it, and this turn reads cancelled), any
//! other control waits until the task has started. A scheduled run's turn, which no one waits on, writes it in place
//! ([`Inner::decide`]). A daemon restart cuts it with its turn, as any turn still thinking is cut.

use std::collections::BTreeSet;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};

use ferb_orchestrator::models::SupervisorOutcome;
use ferb_sanitize::origin;
use serde_json::{json, Value};

use super::{kinds, Cancel};
use crate::flow::{Emit, Failure, Flow, Inner, Turn};

/// The architect's instructions (engine/runtime/orchestrator/prompts).
pub const PROMPT: &str = "architect.md";

/// One task the architect is writing (`Live::planning`, by the task's id).
pub struct Planning {
    pub request_id: String,
    pub session: String,
    /// The front door's goal for it (model-written).
    pub goal: String,
    /// What the turn read, as its status line's origins.
    pub origins: BTreeSet<String>,
    pub cancel: Cancel,
    stopped: AtomicBool,
}

impl Planning {
    /// The owner's stop (or the global stop): the architect's call ends where it is.
    pub fn stop(&self) {
        self.stopped.store(true, Ordering::SeqCst);
        self.cancel.cancel();
    }

    pub fn stopped(&self) -> bool {
        self.stopped.load(Ordering::SeqCst)
    }
}

/// The architect's answer as its form holds it: kind, task and text. Anything else a model returns (side entries, a
/// control, a card answer) is the front door's to make and is dropped.
pub fn form_only(out: SupervisorOutcome) -> SupervisorOutcome {
    SupervisorOutcome {
        control: None,
        kind: out.kind,
        text: out.text,
        answers_question: false,
        answer_question: None,
        task: out.task,
        remember: Vec::new(),
        forget: Vec::new(),
        timers: Vec::new(),
        schedules: Vec::new(),
        schedule_changes: Vec::new(),
        show_schedules: false,
        reminder_cancels: Vec::new(),
        conversation_changes: Vec::new(),
    }
}

impl Inner {
    /// decision: ORCH-743 — a complex hand-off carries only its ack and goal: its task is the architect's to write.
    pub(crate) fn hands_off(&self, turn: &Arc<Mutex<Turn>>, out: &SupervisorOutcome) -> bool {
        out.kind == "task" && out.task.is_none() && turn.lock().unwrap().handoff.is_some()
    }

    /// The architect writes the hand-off's task under `cancel`, a live planning line under the ack meanwhile; the
    /// front door's answer with that task (or the architect's question) comes back.
    pub(crate) async fn architect_writes(
        &self,
        turn: &Arc<Mutex<Turn>>,
        out: SupervisorOutcome,
        emit: &Emit,
        cancel: &Cancel,
    ) -> Flow<SupervisorOutcome> {
        // decision: ORCH-747 — while the task is written the owner sees a live line under the ack, its words changing
        // every few seconds (one start time, so the app's timer runs on)
        let ticker = {
            let emit = emit.clone();
            let started_at = self.now_iso();
            async move {
                for line in crate::words::PLANNING_LINES.iter().cycle() {
                    let _ = emit.send(json!({"type": "progress", "text": line,
                        "planning": true, "started_at": started_at}));
                    tokio::time::sleep(std::time::Duration::from_secs_f64(
                        crate::words::PLANNING_LINE_S,
                    ))
                    .await;
                }
            }
        };
        // biased: the ticker is polled first, so its first line always goes out before the architect runs
        let planned = tokio::select! {
            biased;
            _ = ticker => unreachable!("the planning line runs until the plan is written"),
            r = self.planner_decide(turn, None, cancel) => r,
        };
        turn.lock().unwrap().handoff = None;
        let planned = match planned {
            Err(Failure::PlanRejected(problems)) => match self.one_worker(turn, &problems)? {
                Some(one) => one,
                None => return Err(Failure::PlanRejected(problems)),
            },
            other => other?,
        };
        Ok(super::front_door::with_task(out, planned))
    }

    /// decision: ORCH-796 (the owner, 2026-12-02: "Run it as one worker") — the owner already read the ack, so a plan
    /// still broken after its repair never ends the request: the task the architect wrote runs as one worker (as a
    /// simple hand-off's: no plan, one part with his message's words and every condition, the default worker when it
    /// named none), after the same checks every task gets (`problems`: folders, protected paths, earlier results). A
    /// task those checks still refuse, or no task at all (a form never filled), ends as before.
    fn one_worker(
        &self,
        turn: &Arc<Mutex<Turn>>,
        problems: &[String],
    ) -> Flow<Option<SupervisorOutcome>> {
        let Some(task) = turn.lock().unwrap().rejected_task.take() else {
            return Ok(None);
        };
        let words = self
            .said_in_chat(turn)
            .into_iter()
            .next()
            .unwrap_or_default();
        let mut spec: Value =
            serde_json::from_str(&ferb_orchestrator::validate::dump_json_task_spec(&task))
                .map_err(|e| Failure::raised("ValueError", e.to_string()))?;
        spec["plan"] = Value::Null;
        if spec["worker_type"].as_str().is_none_or(str::is_empty) {
            spec["worker_type"] = json!(super::front_door::SIMPLE_WORKER_TYPE);
        }
        let mut n = spec["success_conditions"].as_array().map_or(0, Vec::len);
        if n == 0 {
            spec["success_conditions"] = json!([{"text": task.goal, "owner_text": task.goal,
                                                  "check": null, "layer": "outcome"}]);
            n = 1;
        }
        let label = ferb_orchestrator::names::shown_name(Some(&task.name), &task.goal);
        spec["parts"] = json!([{"id": "p1", "quote": words, "label": label, "direct": null,
                                "answer_step": ferb_orchestrator::plans::SINGLE,
                                "conditions": (0..n).collect::<Vec<_>>()}]);
        let Ok(spec) = ferb_orchestrator::validate::task_spec_validate_json(&spec.to_string())
        else {
            return Ok(None);
        };
        let mut one = SupervisorOutcome {
            kind: "task".into(),
            task: Some(spec),
            ..super::front_door::empty_outcome()
        };
        let left = self.problems(turn, &mut one, None)?;
        let rid = turn.lock().unwrap().request_id.clone();
        if !left.is_empty() {
            self.journal(
                "task.one_worker_refused",
                json!({"request_id": rid, "problems": left}),
                None,
            );
            return Ok(None);
        }
        self.journal(
            "task.one_worker",
            json!({"request_id": rid, "plan_problems": problems}),
            None,
        );
        Ok(Some(one))
    }

    /// decision: ORCH-762 — a chat turn's architect, off the owner's line: the task's id is given now and the chat's
    /// line let go, then the architect writes the task as that task's job. Some: the front door's answer with its task
    /// (or the architect's question), routed as before; None: the turn already ended (stopped while it was written,
    /// or the architect failed, told as a failed turn is).
    pub(crate) async fn architect_off_the_line(
        &self,
        turn: &Arc<Mutex<Turn>>,
        out: SupervisorOutcome,
        emit: &Emit,
    ) -> Flow<Option<SupervisorOutcome>> {
        let (session, rid, goal, origins) = {
            let t = turn.lock().unwrap();
            let mut o = kinds(&t.turn_origins);
            o.insert(origin::INFERRED.into());
            (
                t.session.clone(),
                t.request_id.clone(),
                t.handoff.clone().unwrap_or_default(),
                o,
            )
        };
        let task_id = self.new_id();
        let job = Arc::new(Planning {
            request_id: rid.clone(),
            session: session.clone(),
            goal: goal.clone(),
            origins,
            cancel: Cancel::default(),
            stopped: AtomicBool::new(false),
        });
        self.live().planning.insert(task_id.clone(), job.clone());
        turn.lock().unwrap().planned_task = Some(task_id.clone());
        // the owner read the ack: his next message is a turn of its own, which may stop or change this task
        self.release(&session, &rid);
        // RUN-474: written again once, on the service the owner picks, when the plan lacked the model
        let mut switched = false;
        let planned = loop {
            let r = self
                .architect_writes(turn, out.clone(), emit, &job.cancel)
                .await;
            if let Err(Failure::Worker(ferb_worker::Error::Service(s))) = &r {
                if !switched && !job.stopped() && s.account == ferb_worker::errors::PLAN_LACKS_MODEL
                {
                    let runtime = s.runtime.clone();
                    if self
                        .chat_service_down(&session, &rid, &runtime, &job.cancel)
                        .await
                        .is_some()
                    {
                        switched = true;
                        turn.lock().unwrap().handoff = Some(goal.clone());
                        continue;
                    }
                }
            }
            break r;
        };
        turn.lock().unwrap().decided = Some(self.monotonic());
        match planned {
            // its job ends when its tree is registered (run_tree), so a stop meanwhile reaches the tree
            Ok(out) if !job.stopped() && out.kind == "task" && out.task.is_some() => Ok(Some(out)),
            other => {
                self.live().planning.remove(&task_id);
                turn.lock().unwrap().planned_task = None;
                if job.stopped() {
                    // the stop's own reply tells it (ORCH-688's one telling); this turn reads cancelled
                    self.journal(
                        "task.planning_stopped",
                        json!({"request_id": rid, "task_id": task_id}),
                        None,
                    );
                    let _ = emit.send(json!({"type": "reply", "text": "", "status": "cancelled"}));
                    return Ok(None);
                }
                match other {
                    Ok(out) => Ok(Some(out)),
                    Err(failure) => {
                        self.failed(turn, &failure, emit).await?;
                        Ok(None)
                    }
                }
            }
        }
    }

    /// Whether the architect is writing this task now.
    pub(crate) fn planning_now(&self, task_id: &str) -> bool {
        self.live().planning.contains_key(task_id)
    }

    /// Until the architect's job for this task has ended (its tree registered, or no task).
    pub(crate) async fn planning_settled(&self, task_id: &str) {
        while self.planning_now(task_id) {
            tokio::time::sleep(std::time::Duration::from_millis(50)).await;
        }
    }

    /// A turn's task the architect wrote that never started (a route that ended before its start) lets its id go.
    pub(crate) fn planning_left(&self, turn: &Arc<Mutex<Turn>>) {
        let left = turn.lock().unwrap().planned_task.take();
        if let Some(id) = left {
            self.live().planning.remove(&id);
        }
    }

    /// The tasks being written, as status rows ("planning"), but for this turn's own (`current`: its requests).
    pub(crate) fn planning_views(
        &self,
        session: &str,
        current: &BTreeSet<String>,
    ) -> Vec<crate::planner::TreeView> {
        let temporary = ferb_core::temporary::is_session(session);
        let mut jobs: Vec<(String, Arc<Planning>)> = self
            .live()
            .planning
            .iter()
            .map(|(k, v)| (k.clone(), v.clone()))
            .collect();
        jobs.sort_by(|a, b| a.0.cmp(&b.0));
        jobs.into_iter()
            .filter(|(_, job)| !current.contains(&job.request_id))
            .filter(|(_, job)| ferb_core::temporary::is_request(&job.request_id) == temporary)
            .map(|(id, job)| crate::planner::TreeView {
                task_id: id,
                mine: job.session == session,
                goal: job.goal.clone(),
                runtime: "default".into(),
                origins: job.origins.clone(),
                planning: true,
                ..crate::planner::TreeView::default()
            })
            .collect()
    }
}

impl crate::flow::Supervisor {
    /// The ids of the tasks the architect is writing now (sorted).
    pub fn planning_ids(&self) -> Vec<String> {
        let mut ids: Vec<String> = self.inner.live().planning.keys().cloned().collect();
        ids.sort();
        ids
    }
}
