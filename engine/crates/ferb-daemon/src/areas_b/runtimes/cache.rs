//! RUN-489: the provider's cache for every model call FERB makes, decided in one place.
//!
//! What is shared by every runtime is the request's shape ([`ferb_core::types::ModelRequest`]): the instructions,
//! then the context's parts with the stable ones first and `cacheable` saying where they end, then what changes. Each
//! adapter turns that into its provider's mechanism: Claude Code's and the Anthropic API's `cache_control` marks (the
//! instructions and the last stable part, an hour), OpenAI's `prompt_cache_key` ([`ferb_runtimes::api::cache_key`])
//! and its breakpoint after the stable parts, and on Codex a thread whose id is the key: [`codex_role`] names it for
//! every call (one fixed thread per role, answer form, model and Mac, [`ferb_runtimes::codex::cache_thread_id`]; a
//! worker run's per worker type, RUN-495). A call left without a key is on [`UNCACHED`] with its reason; [`MODEL_CALLS`] lists every call site, and the guard
//! (ferb-daemon tests/b_runtimes.rs) builds each on every runtime of the catalog.

use serde_json::Value;
use sha2::{Digest, Sha256};

use super::Build;

/// The front door's Codex thread (RUN-488): its instructions (concierge.md) are not the planner's.
pub const FRONT_CACHE_ROLE: &str = "front";
/// The task architect's Codex thread (ORCH-762): its own instructions (architect.md), so its own thread.
pub const ARCHITECT_CACHE_ROLE: &str = "architect";
/// The reason a one-turn call keeps its whole context in the user turn on its cached Codex thread (RUN-416's rule for
/// any turn that is not an owner's chat turn): only the key changes, never what the model reads.
pub const ONE_TURN: &str = "a one-turn call keeps its context in the user turn";

/// A call FERB leaves without a fixed cache key, and why.
#[derive(Debug, PartialEq, Eq)]
pub struct Uncached {
    pub runtime: &'static str,
    pub calls: &'static str,
    pub why: &'static str,
}

/// RUN-489's named list: every call that gets no fixed key, with its reason. The guard accepts nothing else.
pub const UNCACHED: [Uncached; 2] = [
    Uncached {
        runtime: "google",
        calls: "every call",
        why: "Gemini's API takes no cache key and FERB sends no cache marks: the provider reuses a repeated prefix by \
              itself (implicit caching, reported as cachedContentTokenCount), so only the stable-first order applies. \
              Explicit caching (a cachedContents resource) is billed per hour stored: the owner's decision, not taken.",
    },
    // decision: RUN-492, RUN-489
    Uncached {
        runtime: "agy",
        calls: "every agy call",
        why: "agy's ACP takes no cache key and sends Google's requests itself: Gemini reuses a repeated prefix by \
              itself (agy reports cachedReadTokens), so only the stable-first order applies (agy's agent, FERB's \
              instructions, the stable parts, then what changes). Reusing one agy session per role would carry \
              every earlier call's turns into the next (measured on agy 1.5.19, 2026-11-30).",
    },
];

/// What the call answers with (its schema), as far as the cache key cares.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Form {
    /// The planner's form (`supervisor_schema`).
    Planner,
    /// The task architect's form (`architect_schema`).
    Architect,
    /// No answer form: the front door's plain run.
    Plain,
    /// Any other answer form (a question's, a fold's, a pass's, ...).
    Answer,
}

impl Form {
    /// A schema of this form, for building the call.
    pub fn schema(self) -> Value {
        match self {
            Form::Planner => ferb_context::schemas::supervisor_schema(),
            Form::Architect => ferb_context::schemas::architect_schema(),
            Form::Plain => Value::Null,
            Form::Answer => {
                serde_json::json!({"type": "object", "properties": {"ok": {"type": "boolean"}}})
            }
        }
    }
}

/// What a call is for, as far as the settings every call of its kind shares are concerned: the effort it sends
/// (`catalog::run_effort`) and its overall limit (`catalog::call_limit`). [`job`] decides it for a build; each entry
/// of [`MODEL_CALLS`] states it by hand, so a call whose form or role changes and stops being what it was fails the
/// guard (ferb-daemon tests/b_runtimes.rs) instead of silently losing the owner's settings (as the task architect did
/// with ORCH-762, and the front door with ORCH-735).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Job {
    /// The owner's chat turn: the planner's, the front door's plain run that takes its place (ORCH-735) and the task
    /// architect's (ORCH-762). The owner's planner effort, else low (RUN-460); no overall limit, only the silence
    /// guard (ORCH-528).
    ChatTurn,
    /// Any other one-turn call (supervisor mode): low effort and the 900 s limit (RUN-462, ORCH-528).
    OneTurn,
    /// A worker run: the owner's worker effort, else what the caller asked; no limit.
    Worker,
    /// A check (worker mode, the checker's role): the owner's checker effort, else the caller's; no limit.
    Check,
}

/// The one decision of a call's [`Job`] (RUN-490's guard reads it for every call kind).
// decision: RUN-460, ORCH-528, RUN-493 — the owner's chat turn is the planner's job, whichever form its run has
pub fn job(role: &str, mode: &str, schema: &Value) -> Job {
    let base = role.split(':').next().unwrap_or_default();
    if mode == "worker" {
        return if base == "checker" {
            Job::Check
        } else {
            Job::Worker
        };
    }
    let chat_turn = base == "orchestrator"
        && (schema.is_null()
            || *schema == ferb_context::schemas::supervisor_schema()
            || *schema == ferb_context::schemas::architect_schema());
    if chat_turn {
        Job::ChatTurn
    } else {
        Job::OneTurn
    }
}

/// Which shared path runs a call (where its watchdog, usage, timing, clean-up and answer check live).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Path {
    /// ferb-worker `Worker::run_call` / `run_worker`.
    Run,
    /// ferb-learning `calls::learning_call`.
    Learning,
    /// The runtimes area's own connection checks (`check_runtime`, `check_call`): diagnostics the owner starts.
    Check,
}

/// One kind of model call and where it is made.
#[derive(Debug, Clone, Copy)]
pub struct ModelCall {
    pub name: &'static str,
    /// The file (under engine/crates) that builds its runtime.
    pub site: &'static str,
    pub role: &'static str,
    pub mode: &'static str,
    pub form: Form,
    /// What it is for (stated by hand: the guard compares it with [`job`]).
    pub job: Job,
    /// The shared path it runs through (the guard reads the site's source for it).
    pub path: Path,
}

const fn call(
    name: &'static str,
    site: &'static str,
    role: &'static str,
    mode: &'static str,
    form: Form,
    job: Job,
    path: Path,
) -> ModelCall {
    ModelCall {
        name,
        site,
        role,
        mode,
        form,
        job,
        path,
    }
}

/// Every model call FERB makes (RUN-489). The guard also reads the source: a file that builds a runtime and is not
/// named here (or in [`NOT_CALLS`]) fails it.
pub const MODEL_CALLS: [ModelCall; 22] = [
    call(
        "front door",
        "ferb-supervisor/src/flow/turn.rs",
        "orchestrator",
        "supervisor",
        Form::Plain,
        Job::ChatTurn,
        Path::Run,
    ),
    call(
        "planner",
        "ferb-supervisor/src/flow/turn.rs",
        "orchestrator",
        "supervisor",
        Form::Planner,
        Job::ChatTurn,
        Path::Run,
    ),
    call(
        "task architect",
        "ferb-supervisor/src/flow/turn.rs",
        "orchestrator",
        "supervisor",
        Form::Architect,
        Job::ChatTurn,
        Path::Run,
    ),
    call(
        "attention",
        "ferb-supervisor/src/flow/attention.rs",
        "orchestrator",
        "supervisor",
        Form::Answer,
        Job::OneTurn,
        Path::Run,
    ),
    call(
        "worker's question",
        "ferb-supervisor/src/flow/answer.rs",
        "orchestrator",
        "supervisor",
        Form::Answer,
        Job::OneTurn,
        Path::Run,
    ),
    call(
        "conversation fold",
        "ferb-supervisor/src/flow/fold.rs",
        "orchestrator",
        "supervisor",
        Form::Answer,
        Job::OneTurn,
        Path::Run,
    ),
    call(
        "not-done router",
        "ferb-supervisor/src/flow/attempt.rs",
        "checker",
        "supervisor",
        Form::Answer,
        Job::OneTurn,
        Path::Run,
    ),
    call(
        "not-done router (switched)",
        "ferb-supervisor/src/flow/attempt.rs",
        "checker:codex",
        "supervisor",
        Form::Answer,
        Job::OneTurn,
        Path::Run,
    ),
    call(
        "worker run",
        "ferb-worker/src/worker.rs",
        "worker:default",
        "worker",
        Form::Answer,
        Job::Worker,
        Path::Run,
    ),
    call(
        "worker run (switched)",
        "ferb-worker/src/worker.rs",
        "worker:codex",
        "worker",
        Form::Answer,
        Job::Worker,
        Path::Run,
    ),
    call(
        "check",
        "ferb-worker/src/worker.rs",
        "checker",
        "worker",
        Form::Answer,
        Job::Check,
        Path::Run,
    ),
    call(
        "check (switched)",
        "ferb-worker/src/worker.rs",
        "checker:codex",
        "worker",
        Form::Answer,
        Job::Check,
        Path::Run,
    ),
    call(
        "profile pass",
        "ferb-daemon/src/areas_a/memory.rs",
        "worker",
        "supervisor",
        Form::Answer,
        Job::OneTurn,
        Path::Learning,
    ),
    call(
        "Mac profile",
        "ferb-daemon/src/areas_a/persona.rs",
        "worker",
        "supervisor",
        Form::Answer,
        Job::OneTurn,
        Path::Learning,
    ),
    call(
        "memory import",
        "ferb-daemon/src/areas_a/memory_import.rs",
        "worker",
        "supervisor",
        Form::Answer,
        Job::OneTurn,
        Path::Learning,
    ),
    call(
        "librarian",
        "ferb-daemon/src/areas_a/library.rs",
        "librarian",
        "supervisor",
        Form::Answer,
        Job::OneTurn,
        Path::Learning,
    ),
    call(
        "playbooks",
        "ferbd/src/compose/memory_loops.rs",
        "worker",
        "supervisor",
        Form::Answer,
        Job::OneTurn,
        Path::Learning,
    ),
    call(
        "first tasks to show",
        "ferbd/src/compose/memory_loops.rs",
        "orchestrator",
        "supervisor",
        Form::Answer,
        Job::OneTurn,
        Path::Learning,
    ),
    call(
        "runtime check",
        "ferb-daemon/src/areas_b/runtimes/mod.rs",
        "orchestrator",
        "supervisor",
        Form::Answer,
        Job::OneTurn,
        Path::Check,
    ),
    call(
        "connection check (planner)",
        "ferb-daemon/src/areas_b/runtimes/mod.rs",
        "orchestrator",
        "supervisor",
        Form::Planner,
        Job::ChatTurn,
        Path::Check,
    ),
    call(
        "connection check (worker)",
        "ferb-daemon/src/areas_b/runtimes/mod.rs",
        "worker",
        "worker",
        Form::Answer,
        Job::Worker,
        Path::Check,
    ),
    call(
        "connection check (checker)",
        "ferb-daemon/src/areas_b/runtimes/mod.rs",
        "checker",
        "worker",
        Form::Answer,
        Job::Check,
        Path::Check,
    ),
];

/// Files that name the runtime builder but make no model call of their own: definitions, forwarders, a worker
/// type's limits read without a call, the stand-ins.
pub const NOT_CALLS: [(&str, &str); 13] = [
    (
        "ferb-daemon/src/areas_a/mod.rs",
        "the learners' factory type",
    ),
    (
        "ferb-learning/src/calls.rs",
        "learning_call itself: its callers are the sites",
    ),
    (
        "ferb-learning/src/import_job.rs",
        "the import's pass, built by memory_import.rs's factory",
    ),
    (
        "ferb-learning/src/mac_profile.rs",
        "the Mac profile's pass, built by persona.rs's factory",
    ),
    (
        "ferb-learning/src/playbooks.rs",
        "the playbooks' pass, built by memory_loops.rs's factory",
    ),
    (
        "ferb-learning/src/profile.rs",
        "the profile pass, built by memory.rs's factory",
    ),
    (
        "ferb-supervisor/src/flow/host.rs",
        "the supervisor's forwarder",
    ),
    (
        "ferb-supervisor/src/flow/mod.rs",
        "the trait, and a worker type's limits without a call",
    ),
    ("ferb-worker/src/ports.rs", "the worker's port"),
    (
        "ferbd/src/compose/mod.rs",
        "wires memory_loops.rs's factory",
    ),
    (
        "ferbd/src/compose/runtimes.rs",
        "the factory every build goes through",
    ),
    (
        "ferbd/src/compose/supervisor.rs",
        "forwarders, and a worker type's limits without a call",
    ),
    (
        "ferbd/src/standins_chat.rs",
        "the stand-in models (tests); standins_trial.rs is the trials' (tests)",
    ),
];

/// Files of the stand-ins, never in a release build.
pub const STAND_INS: [&str; 1] = ["ferbd/src/standins_trial.rs"];

/// The Codex thread a call resumes for its cache key (RUN-489), or the entry of [`UNCACHED`] that names why it has
/// none. The planner, the front door and the architect each have their own (the owner's chat turns, RUN-416); a check
/// has the checker's (RUN-466); a worker run its worker type's (RUN-495: the role as given, `worker:<type>`); every
/// other one-turn call has one per role and answer form.
// decision: RUN-495 — a Codex worker run resumes its worker type's fixed thread, its context in the user turn
pub fn codex_role(role: &str, mode: &str, schema: &Value) -> Result<String, &'static Uncached> {
    let base = role.split(':').next().unwrap_or_default();
    if mode == "worker" {
        return Ok(if base == "checker" {
            "checker".into()
        } else {
            role.to_string()
        });
    }
    if base == "orchestrator" {
        if schema.is_null() {
            return Ok(FRONT_CACHE_ROLE.into());
        }
        if *schema == ferb_context::schemas::supervisor_schema() {
            return Ok("planner".into());
        }
        if *schema == ferb_context::schemas::architect_schema() {
            return Ok(ARCHITECT_CACHE_ROLE.into());
        }
    }
    Ok(format!("{base}.{}", form_digest(schema)))
}

/// A worker run's cached Codex role (RUN-495): `worker` or `worker:<type>`, never a one-turn call's `worker.<form>`.
/// Like the checker's, its run is in worker mode: it resumes the template for the key only, its whole context in the
/// user turn (ferb-runtimes codex stream.rs).
pub fn worker_run_role(role: &str) -> bool {
    role == "worker" || role.starts_with("worker:")
}

/// The cached Codex roles whose run is an owner's chat turn (its task's request is the chat message): only they may
/// hold their stable context in the developer role (RUN-416, RUN-488).
pub fn chat_turn_role(role: &str) -> bool {
    role == "planner" || role == FRONT_CACHE_ROLE || role == ARCHITECT_CACHE_ROLE
}

/// A one-turn call's cached Codex role (one of [`codex_role`]'s per-form names).
pub fn one_turn_role(role: &str) -> bool {
    !chat_turn_role(role) && role != "checker" && !worker_run_role(role)
}

/// Eight hex digits of the answer form's bytes: the same form gives the same thread on every Mac start.
fn form_digest(schema: &Value) -> String {
    let digest = Sha256::digest(ferb_py::json::dumps(schema).as_bytes());
    hex::encode(&digest[..4])
}

/// How a built call is told what to reuse.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Cache {
    /// Codex: the fixed thread it resumes, so its prompt_cache_key.
    Thread { role: String, id: String },
    /// The API loop's key (OpenAI's prompt_cache_key).
    Key(String),
    /// Claude Code and the Anthropic API: no key; the provider reuses a marked prefix (`cache_control`).
    Marks,
}

/// Why a built call has no fixed key.
#[derive(Debug, PartialEq, Eq)]
pub enum Miss {
    Listed(&'static Uncached),
    /// A call [`codex_role`] gives a thread was built without one: switched off by the owner's config, or missed.
    Unkeyed(String),
}

/// The cache a [`Build`] carries, read off what the factory gets.
pub fn cache_of(b: &Build) -> Result<Cache, Miss> {
    match b.name.as_str() {
        "codex" => match &b.cache_role {
            Some(role) => Ok(Cache::Thread {
                role: role.clone(),
                id: ferb_runtimes::codex::cache_thread_id(role, &b.model, &b.cache_scope),
            }),
            None => match codex_role(&b.role, &b.mode, &b.schema) {
                Err(u) => Err(Miss::Listed(u)),
                Ok(role) => Err(Miss::Unkeyed(format!(
                    "{} ({}) would resume the {role} thread but was built without one",
                    b.role, b.mode
                ))),
            },
        },
        "openai" => Ok(Cache::Key(ferb_runtimes::api::cache_key(
            &b.role,
            b.mode == "supervisor",
        ))),
        "claude" | "anthropic" => Ok(Cache::Marks),
        "google" => Err(Miss::Listed(&UNCACHED[0])),
        "agy" => Err(Miss::Listed(&UNCACHED[1])),
        other => Err(Miss::Unkeyed(format!("{other}: no cache mechanism named"))),
    }
}
