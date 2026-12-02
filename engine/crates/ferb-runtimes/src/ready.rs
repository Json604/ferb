//! ORCH-781 (owner, 2026-12-01): the front door's program started ahead ("a ready program") on every runtime that
//! keeps one (Codex, Claude Code, agy): what started it, how long it may wait, why it ended, and what is told about
//! it for the owner's own measurement. Each runtime's pool is its own (`codex::spare`, `claude::spare`, `agy::spare`);
//! this is what they share.
//!
//! Nothing here makes a model call. Codex's warm-up trial (one short turn when its program starts) is the only model
//! call a ready program makes, and only while the owner's switch for it is on ([`WARM_UP_KEY`]).
//!
//! The rule every pool keeps (journal 347): a ready program never starts FERB's tool server before a message's run
//! token exists, and a message's run uses it only once FERB's tool server came up on it with that run's token: Codex
//! opens the run's thread only with FERB's server running and its tools listed (the server is `required`), Claude
//! Code answers `mcp_set_servers` with FERB's server added and no error, agy starts it with the run's own session.
//! A program on which it didn't come up is ended ([`why::TOOLS`]) and the message starts its program fresh, with no
//! failure shown.

use std::sync::{Arc, Mutex};

use serde_json::Value;

/// The owner's idle limit for a ready program (ORCH-781: "lets say your 15min"), on every runtime.
pub const IDLE_S: u64 = 900;

/// `[runtimes] codex_warm_up = false` in config.toml turns Codex's warm-up trial off (on by default, ORCH-781).
pub const WARM_UP_KEY: &str = "codex_warm_up";

/// What started a ready program.
pub mod trigger {
    /// The owner started typing in FERB's chat (RUN-497).
    pub const TYPING: &str = "typing";
    /// FERB.app opened, or its chat was opened.
    pub const OPENED: &str = "opened";
    /// The front door's AI (its runtime, model or effort) changed.
    pub const AI_CHANGED: &str = "ai_changed";
    /// A message's run started: one is started for the next (RUN-494).
    pub const AFTER_MESSAGE: &str = "after_message";
    /// Every trigger a caller may name; anything else is told as [`TYPING`] (FERB.app's only word before ORCH-781).
    pub const ALL: [&str; 4] = [TYPING, OPENED, AI_CHANGED, AFTER_MESSAGE];

    /// A caller's word for what started it, kept to the known ones.
    pub fn known(word: &str) -> &'static str {
        ALL.iter().find(|t| **t == word).copied().unwrap_or(TYPING)
    }
}

/// Why a ready program ended (told with its end), or why a message didn't take one (`reason` in the run's fact).
pub mod why {
    /// A message's run took it (the program is the run's from then on).
    pub const TAKEN: &str = "taken";
    /// None was waiting for the call.
    pub const NONE: &str = "none";
    /// It waited past the idle limit.
    pub const IDLE: &str = "idle";
    /// The call's settings (runtime, model, effort, tools, catalog) are not the ones it was started with.
    pub const SETTINGS: &str = "settings_changed";
    /// FERB's sign-in for the runtime changed after it started.
    pub const SIGN_IN: &str = "sign_in_changed";
    /// Its program ended, failed its start, or failed when the message came.
    pub const CRASHED: &str = "crashed";
    /// It was still starting when the message came, and a fresh start was ready first.
    pub const STARTING: &str = "still_starting";
    /// Codex's warm-up turn was still running when the message came (the trial).
    pub const WARMING: &str = "warming_up";
    /// FERB's tool server didn't come up on it with the message's run token (journal 347): it is ended and the
    /// message starts its program fresh.
    pub const TOOLS: &str = "tools_missing";
    /// The daemon stopped.
    pub const QUIT: &str = "ferb_quit";
}

/// One ready program as it started.
#[derive(Debug, Clone, PartialEq)]
pub struct Started {
    /// "codex", "claude" or "agy".
    pub runtime: String,
    /// Its id in this daemon (`<runtime>-<n>`).
    pub id: String,
    /// What started it ([`trigger`]).
    pub trigger: String,
    /// Its program's process id, when the platform gives one (its tree's memory and CPU are sampled by it).
    pub pid: Option<u32>,
    /// What it was started for: the model and effort (never content).
    pub model: String,
    pub effort: String,
}

/// Where ready programs are told (the daemon writes them to FERB's store; tests keep them).
pub trait ReadyLog: Send + Sync {
    fn started(&self, p: &Started);
    /// Its program's process id once known, when [`Started::pid`] had none (Claude Code's starts in a task).
    fn running(&self, _runtime: &str, _id: &str, _pid: u32) {}
    /// It ended: why ([`why`]) and how long after it started.
    fn ended(&self, runtime: &str, id: &str, why: &str, age_ms: i64);
    /// Codex's warm-up turn finished (or failed): its timing and tokens, never its text.
    fn warm_up(&self, runtime: &str, id: &str, facts: Value);
}

/// The daemon's one log, shared by every runtime it builds (none until the daemon sets it).
#[derive(Default)]
pub struct Log(Mutex<Option<Arc<dyn ReadyLog>>>);

impl Log {
    pub fn set(&self, log: Arc<dyn ReadyLog>) {
        *self.0.lock().unwrap_or_else(|e| e.into_inner()) = Some(log);
    }

    fn get(&self) -> Option<Arc<dyn ReadyLog>> {
        self.0.lock().unwrap_or_else(|e| e.into_inner()).clone()
    }

    pub fn started(&self, p: &Started) {
        if let Some(l) = self.get() {
            l.started(p);
        }
    }

    pub fn running(&self, runtime: &str, id: &str, pid: u32) {
        if let Some(l) = self.get() {
            l.running(runtime, id, pid);
        }
    }

    pub fn ended(&self, runtime: &str, id: &str, why: &str, age_ms: i64) {
        if let Some(l) = self.get() {
            l.ended(runtime, id, why, age_ms);
        }
    }

    pub fn warm_up(&self, runtime: &str, id: &str, facts: Value) {
        if let Some(l) = self.get() {
            l.warm_up(runtime, id, facts);
        }
    }
}

/// A message's fact about the ready program (the run's state `spare`, told in the turn's timing as
/// `ready_program`): taken or not, why in words and as a code, and the program's id, age and trigger when there was
/// one.
pub fn fact(taken: bool, words: &str, reason: &str, program: Option<(&str, i64, &str)>) -> Value {
    let mut m = serde_json::Map::new();
    m.insert("taken".into(), Value::Bool(taken));
    if !taken {
        m.insert("why".into(), Value::String(words.into()));
    }
    m.insert("reason".into(), Value::String(reason.into()));
    if let Some((id, age_ms, trigger)) = program {
        m.insert("id".into(), Value::String(id.into()));
        m.insert("age_ms".into(), Value::from(age_ms));
        m.insert("trigger".into(), Value::String(trigger.into()));
    }
    Value::Object(m)
}

/// A pool's ids: `<runtime>-<n>`.
pub fn id_of(runtime: &str, n: u64) -> String {
    format!("{runtime}-{n}")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn an_unknown_trigger_is_told_as_typing() {
        assert_eq!(trigger::known("opened"), "opened");
        assert_eq!(trigger::known(""), "typing");
        assert_eq!(trigger::known("anything"), "typing");
    }

    #[test]
    fn a_taken_fact_has_no_why_words() {
        let f = fact(true, "", why::TAKEN, Some(("codex-1", 1200, "typing")));
        assert_eq!(
            f,
            serde_json::json!({"taken": true, "reason": "taken", "id": "codex-1", "age_ms": 1200,
                "trigger": "typing"})
        );
        let f = fact(false, "none ready", why::NONE, None);
        assert_eq!(
            f,
            serde_json::json!({"taken": false, "why": "none ready", "reason": "none"})
        );
    }
}
