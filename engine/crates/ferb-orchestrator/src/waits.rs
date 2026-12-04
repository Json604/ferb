//! What a plan's wait step (or a loop's repeat) can wait for (ORCH-642): the events FERB publishes that a plan can
//! use, each with the top-level fields its `event_match` can name. A wait on any other name would never end (FERB
//! stores an event for a plan only when a running plan waits on its topic, and nothing publishes an unknown one), so
//! code refuses it at admission and tells the planner the names (rule 3: argument validity); the plan form lists the
//! same names as its `event` enum (ORCH-761), and this check stays the floor for every path. Every topic on FERB's bus
//! (`ferb_core::bus`) is either here or in [`NOT_WAITED`]; a guard test fails when one is added to neither.

use crate::models::{Plan, Step};

/// The events a plan can wait for, each with its fields and meaning, and the `task.finished` name: ferb-context's,
/// the one list the plan form's `event` enum is built from too (ORCH-761), so the form and this check never drift.
pub use ferb_context::schemas::{WaitEvent, TASK_FINISHED, WAIT_EVENTS};

/// The bus topics a plan never waits for: FERB's own telemetry, its questions and records, a client's state. Each is
/// named here on purpose, so a topic added to the bus is a decision about whether a plan can wait on it.
pub const NOT_WAITED: &[&str] = &[
    "task.created",
    "task.started",
    "task.retried",
    "task.steered",
    "approval.requested",
    "approval.resolved",
    "device.changed",
    "browser.profile_paired",
    "memory.committed",
    "timer.changed",
    "screen.use",
    "runtimes.changed",
    "memory.retired",
    "memory.expires",
    "memory.set_aside",
    "memory.restored",
    "stop.engaged",
    "stop.lifted",
    "sense.paused",
    "sense.resumed",
    "sense.watcher_failed",
    "browser.debugger_detached",
    "browser.owner_stopped",
    "browser.owner_took",
    "task.result",
    "task.resumed_event",
    "conversation.paused",
    "attention.notice",
    "task.paused",
    "task.resumed",
    "loop.status",
    "memory.confirmed_derived",
    "memory.forgot_derived",
    "memory.rollback",
    "memory.forgot",
    "task.part",
    "device.location_wanted",
    "phone.pair_requested",
    "phone.pair_ended",
    "phone.unused",
    "phone.removed",
    "phone.heavy_fetch",
    "screen.until_back",
    // T-1274: insomnia mode's state and FERB.app's cover, steps, expected apps and camera: not a plan's to wait on
    "insomnia.changed",
    "insomnia.step",
    "insomnia.expect",
    "insomnia.camera",
    // APP-1106: alerts put away on a device: what clients show, not a plan's to wait on
    "attention.acked",
    // DMN-623: a security change the owner didn't make, for his alert: never a plan's to wait on
    "security.alert",
    // APP-1165: a phone's fix opening a settings window on the Mac: FERB.app's to act on, never a plan's to wait on
    "setup.open_place",
    // ORCH-809: a site a running request reached, for its slip: what clients show, not a plan's to wait on
    "task.site",
    "runtimes.check.progress",
    // DMN-627: where a result's Undo stands, for its card: what clients show, never a plan's to wait on
    "result.undo",
    "tool.called",
    "tool.finished",
    "trail.event",
    "action.observed",
    "browser.connected",
    "browser.disconnected",
    "browser.profiles_changed",
    "memory.proposed",
    "secret.refused",
    "browser.dialog",
    "browser.file_chooser",
    "browser.download",
    "browser.cleanup_failed",
    "browser.connection_refused",
    "disturbance.observed",
    "memory.derived",
    "memory.digest",
    "memory.embedding_unavailable",
    "perception.attention",
    "perception.batch",
    "security.alignment",
    "memory.import.progress",
    "memory.import.live", // MEM-455: the import's progress card, what clients show
    "task.step",
    "task.progress",
    "cursor.point",
    "browser.window_shown", // HAND-546: the owner's line about a window that came up
];

/// The event named `topic`, when a plan can wait for it.
pub fn wait_event(topic: &str) -> Option<&'static WaitEvent> {
    WAIT_EVENTS.iter().find(|e| e.topic == topic)
}

/// The names and fields as the planner reads them: `task.finished (task_id, status: a task ended …); …`.
pub fn listed() -> String {
    WAIT_EVENTS
        .iter()
        .map(|e| format!("{} ({}: {})", e.topic, e.fields.join(", "), e.means))
        .collect::<Vec<_>>()
        .join("; ")
}

/// The event a step waits on, when it names one (`""` counts as none, ORCH-330).
pub fn waited(step: &Step) -> Option<&str> {
    step.wakes_on().filter(|e| !e.is_empty())
}

/// What code finds wrong with a plan's waits, told back to the planner for repair: an event FERB never publishes, or
/// an `event_match` field its payload doesn't carry (an unrelated event could never match it, so it never ends).
pub fn problems(plan: &Plan) -> Vec<String> {
    let mut out = Vec::new();
    for step in &plan.steps {
        let Some(topic) = waited(step) else { continue };
        match wait_event(topic) {
            None => out.push(format!(
                "{}: FERB never publishes an event named {}, so this wait would never end. A wait's event is one of: \
                 {}. To wait for another task, use {TASK_FINISHED} with event_match [{{\"field\": \"task_id\", \
                 \"value\": <its task id>}}]; an earlier result already shown needs no wait (earlier_results). To \
                 wait for the owner's go or his answer, use an ask step: the steps after it depend on it and run \
                 once he answers.",
                step.id,
                crate::py::repr_str(topic),
                listed()
            )),
            Some(event) => {
                let unknown: Vec<&str> = step
                    .wakes_match()
                    .iter()
                    .map(|m| m.field.as_str())
                    .filter(|f| !event.fields.contains(f))
                    .collect();
                if !unknown.is_empty() {
                    out.push(format!(
                        "{}: {} carries only the fields {}; event_match names {}, so this wait would never end.",
                        step.id,
                        event.topic,
                        event.fields.join(", "),
                        unknown.join(", ")
                    ));
                }
            }
        }
    }
    out
}

/// The task a wait step waits to finish: its `task.finished` event's `task_id` match.
pub fn awaited_task(step: &Step) -> Option<&str> {
    if waited(step) != Some(TASK_FINISHED) {
        return None;
    }
    step.wakes_match()
        .iter()
        .find(|m| m.field == "task_id" && !m.value.is_empty())
        .map(|m| m.value.as_str())
}

/// Whether a finished task's status lets the steps after a wait on it go on: it finished its work.
pub fn finished_well(status: &str) -> bool {
    crate::plans::DONE.contains(&status)
}

/// The wait step's line while it waits on another task (ORCH-644): "Waiting for “Laptop research” to finish".
pub fn waiting_for_task(name: &str) -> String {
    format!("Waiting for \u{201c}{name}\u{201d} to finish")
}

/// What can be done about a step that waits (ORCH-644), beside it in the planner's task status facts.
pub const WAIT_CONTROLS: &str = "control continue on this task makes the step look again now and go on at once if \
     what it waits for has happened (a task's end, its event, its time); control stop ends the task";

/// What a wait on another task ended with, for the steps after it (ORCH-643): the task's end as FERB recorded it and
/// where its answer is read (never its content: the step that uses it reads it through the gateway, origins kept).
pub fn task_end_output(task_id: &str, name: &str, status: &str) -> serde_json::Value {
    if finished_well(status) {
        serde_json::json!({
            "status": "done",
            "summary": format!(
                "\u{201c}{name}\u{201d} finished ({status}). Its answer: chat_history task_id={task_id}."
            ),
            "event": {"task_id": task_id, "status": status},
        })
    } else {
        serde_json::json!({
            "status": "failed",
            "summary": format!(
                "\u{201c}{name}\u{201d}, the task this step waited for, ended {status}, so the steps that needed it \
                 won't run."
            ),
            "event": {"task_id": task_id, "status": status},
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::collections::BTreeSet;

    // decision: ORCH-642
    #[test]
    fn every_bus_topic_is_waitable_or_named_as_not() {
        let bus: BTreeSet<&str> = ferb_core::bus::CRITICAL
            .iter()
            .chain(ferb_core::bus::TELEMETRY)
            .copied()
            .collect();
        let mut here: BTreeSet<&str> = NOT_WAITED.iter().copied().collect();
        for e in WAIT_EVENTS {
            assert!(here.insert(e.topic), "{} is in both lists", e.topic);
        }
        assert_eq!(
            here.len(),
            WAIT_EVENTS.len() + NOT_WAITED.len(),
            "a topic is listed twice"
        );
        assert_eq!(
            bus, here,
            "a bus topic was added or removed: decide whether a plan can wait on it (WAIT_EVENTS or NOT_WAITED)"
        );
    }
}
