//! What FERB's running work and waiting questions show outside the app (PHN-872): the iPhone's Live Activity, Dynamic
//! Island and lock-screen card, Android's Live Update and status-bar chip (the redesign's re.phone.island,
//! re.phone.lock, re.phone.android). One reading both phones use, from what the phone already has: the Mac's status
//! (what runs, what waits and what each question needs) and the chat's transcript (a followed task's count and live
//! line in code's words).
//!
//! The lock screen's rules are applied here, never by a view: no words of a hidden input or of words the Mac held back
//! (PHN-126), and with the owner's switch on (PHN-422, on by default) none of FERB's own checks (money, deletion,
//! account security: the gateway's own capabilities); answer buttons only for a routine question whose words it may
//! show. No picture of any kind (PHN-454).

use std::collections::HashMap;

use serde::Serialize;

use crate::api::TranscriptView;
use crate::fold::{Item, TurnItem};
use crate::question::CLARIFY;
use crate::status::{PhoneStatus, StatusQuestion};

/// The gateway's own consequential checks (ferb-link role.rs `OWN_CHECKS`, the gateway's OWN_CHECKS): the questions
/// whose words the lock screen leaves out with the owner's switch on (PHN-422).
pub const OWN_CHECKS: [&str; 6] = [
    "ferb.confirm",
    "ferb.retry",
    "conversation.approve",
    "memory.forget",
    "downloads.delete",
    "browsing.choose",
];
const SECRET_KINDS: [&str; 3] = ["owner_login_code", "owner_admin_password", "owner_secret"];

/// A task running now.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct ActivityTask {
    pub task_id: String,
    /// Its short name (empty while the Mac holds the words back).
    pub name: String,
    /// Its count ("2 of 4"), when the chat holds its card or checklist.
    pub done: Option<u32>,
    pub total: Option<u32>,
    /// What FERB is doing now, in code's words, when the chat follows it.
    pub line: Option<String>,
    /// The sites it has used so far (none until the Mac sends them).
    pub sites: Vec<String>,
}

/// A question waiting on the owner.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct ActivityAsk {
    pub approval_id: String,
    pub task_id: Option<String>,
    /// The Mac takes the answer with no proof: it may be answered from the notification (after the phone's own
    /// unlock, PHN-854).
    pub routine: bool,
    /// The words the lock screen may show (the Mac's banner text for it); none when it must not show them.
    pub words: Option<String>,
    /// The answer buttons: only for a routine question with words.
    pub answers: Vec<String>,
    /// The Mac wants the phone's fingerprint for the answer.
    pub needs_fingerprint: bool,
}

/// What runs and what waits, for the surfaces outside the app.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Default)]
pub struct ActivityShown {
    pub running: Vec<ActivityTask>,
    pub asks: Vec<ActivityAsk>,
}

fn count(t: &TurnItem) -> (Option<u32>, Option<u32>) {
    if let Some(c) = &t.card {
        return (Some(c.done.max(0) as u32), Some(c.total.max(0) as u32));
    }
    if let Some(c) = &t.checklist {
        return (Some(c.ended.len() as u32), Some(c.steps.len() as u32));
    }
    (None, None)
}

fn ask(q: &StatusQuestion, words_given: bool, hide_checks: bool) -> ActivityAsk {
    let hidden = q.needs.hidden || SECRET_KINDS.contains(&q.kind.as_str());
    let check = q
        .capability
        .as_deref()
        .is_some_and(|c| OWN_CHECKS.contains(&c));
    let quiet = q.held || !words_given || hidden || (hide_checks && check);
    let routine = q.needs.routine() && !q.needs.fingerprint && !hidden;
    let words = if quiet {
        None
    } else {
        q.words
            .as_ref()
            .map(|w| crate::notify::question(w).text)
            .or_else(|| Some(q.reason.clone()))
            .filter(|w| !w.trim().is_empty())
    };
    let answers = match (&words, &q.words) {
        (Some(_), Some(w)) if routine && q.kind != CLARIFY => w.buttons.clone(),
        _ => Vec::new(),
    };
    ActivityAsk {
        approval_id: q.approval_id.clone(),
        task_id: q.task_id.clone(),
        routine,
        words,
        answers,
        needs_fingerprint: q.needs.fingerprint,
    }
}

/// The running tasks (in the status's order) with what the chat knows of them, and the open questions (in the status's
/// order) as the lock screen may show them. `hide_checks`: the owner's switch for FERB's checks on the lock screen.
// decision: PHN-872, PHN-422, PHN-454
pub fn shown(
    status: &PhoneStatus,
    view: Option<&TranscriptView>,
    hide_checks: bool,
) -> ActivityShown {
    let mut turns: HashMap<&str, &TurnItem> = HashMap::new();
    let mut lines: HashMap<&str, String> = HashMap::new();
    let mut counts: HashMap<&str, (u32, u32)> = HashMap::new();
    let mut sites: HashMap<&str, Vec<String>> = HashMap::new();
    if let Some(v) = view {
        for item in &v.items {
            if let Item::Turn(t) = item {
                let id = t
                    .task_id
                    .as_deref()
                    .or(t.card.as_ref().map(|c| c.task_id.as_str()))
                    .or(t.checklist.as_ref().map(|c| c.task_id.as_str()));
                if let Some(id) = id.filter(|i| !i.is_empty()) {
                    turns.insert(id, t);
                }
            }
        }
        for l in &v.live {
            let line = l
                .line
                .as_ref()
                .map(|x| x.text.clone())
                .or_else(|| l.activity.clone())
                .or_else(|| {
                    l.rows
                        .iter()
                        .find(|r| r.spinner)
                        .and_then(|r| r.words.clone())
                })
                .filter(|x| !x.trim().is_empty());
            if let Some(line) = line {
                lines.insert(l.entry.as_str(), line);
            }
            sites.insert(l.entry.as_str(), l.sites.clone());
            // the live checklist's count is newer than the stored one (FERB.app's count while it runs)
            if !l.checklist.is_empty() {
                let done = l.checklist.iter().filter(|r| r.kind == "done").count() as u32;
                counts.insert(l.entry.as_str(), (done, l.checklist.len() as u32));
            }
        }
    }
    let running = status
        .running
        .iter()
        .map(|r| {
            let turn = turns.get(r.task_id.as_str());
            // the chat's live count first; else the turn's; else the Mac's own for a task the chat doesn't hold (PHN-876)
            let (done, total) = match turn.and_then(|t| counts.get(t.entry.as_str())) {
                Some((d, n)) => (Some(*d), Some(*n)),
                None => match turn.map(|t| count(t)) {
                    Some((Some(d), Some(n))) => (Some(d), Some(n)),
                    _ => (r.steps_done, r.steps_total),
                },
            };
            ActivityTask {
                task_id: r.task_id.clone(),
                name: r.name.clone(),
                done,
                total,
                line: if r.held || !status.words {
                    None
                } else {
                    turn.and_then(|t| lines.get(t.entry.as_str()).cloned())
                        .or_else(|| r.line.clone().filter(|l| !l.trim().is_empty()))
                },
                sites: turn
                    .and_then(|t| sites.get(t.entry.as_str()).cloned())
                    .unwrap_or_default(),
            }
        })
        .collect();
    ActivityShown {
        running,
        asks: status
            .questions
            .iter()
            .map(|q| ask(q, status.words, hide_checks))
            .collect(),
    }
}
