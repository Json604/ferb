//! Google's Antigravity CLI (`agy`) as a model runtime (RUN-492, T-1352): each run is `agy acp` (the Agent Client
//! Protocol over stdio, JSON-RPC 2.0, one frame per line) in a fresh owner-only folder of its own, on the user's own
//! agy sign-in, with agy's built-in tools off and FERB's tools only through FERB's MCP bridge (`ferb mcp` with the
//! run's token), so every tool call goes through FERB's gateway (rule 12). FERB never reads, copies or relays the
//! sign-in: agy finds it itself in the account's login Keychain, through `HOME`.
//!
//! What 1.5.19 does, as measured on the owner's Mac (2026-11-30, journal draft in the T-1352 report):
//! - `--gemini-dir <folder>` puts every file agy writes (settings, conversations, logs, caches) in that folder, so
//!   the user's own `~/.gemini` (his settings, MCP servers, skills, history) is neither read nor written.
//! - Built-in tools: `session/new`'s `_meta.disableBuiltInTools` is refused by agy's default agent ("not supported
//!   by the default agent yet, keeping them": run_command, read_file, write_file, search_web, send_message,
//!   invoke_subagent, swarm, schedule, ...). A custom main agent (`--agent ferb`, a Markdown file under
//!   `<gemini-dir>/config/agents/`) with `excludeDefaultComponents: true` drops them all, `manage_task` included.
//!   Such an agent may use only the MCP servers it declares (`mcpServers` in its front matter; a session's own
//!   server is "not allowed in this context" otherwise), and a declared tool marked `eager` is offered to the model
//!   natively as `mcp_<server>_<tool>` ([`tool_name`]).
//! - A session's MCP server starts at `session/new`, not before: an agent's declared server starts only when a
//!   session passes it. FERB passes the same server in both places (one process: agy shares a server by its spec).
//! - Every FERB tool call is asked first (`session/request_permission`, options `allow` / `deny`); FERB allows its
//!   own tools there, as Codex's approval mode does for FERB's server, and the gateway decides the rest.
//! - The answer streams as `agent_message_chunk` updates; tools as `tool_call` then `tool_call_update` (pending,
//!   in_progress, completed or failed); the turn ends with `session/prompt`'s answer (`stopReason`, `usage`). A turn
//!   agy couldn't start (no model call) ends `end_turn` with its error as message text and no `usage`.
//! - `session/cancel` ends a turn at once (`stopReason: "cancelled"`, no usage).
//! - Caching: no cache key reaches agy over ACP; Gemini reuses a repeated prefix by itself (`cachedReadTokens`), so
//!   FERB keeps the stable parts first (agy's agent, FERB's instructions, the stable context) and the changing ones
//!   last (RUN-489's list names agy, ferb-daemon runtimes::cache::UNCACHED).

pub mod run;
pub mod spare;

use std::collections::{BTreeMap, BTreeSet};
use std::path::{Path, PathBuf};
use std::sync::Arc;

use ferb_core::errors::FerbError;
use ferb_core::types::{ModelLimits, ModelRequest};
use serde_json::{json, Value};

use crate::codex::{mcp_name, Clock, Host, Mode, Redact};
use crate::error::RuntimeError;
use crate::monotonic_now;

pub use run::AgyRun;

/// The agy whose ACP, agent front matter and tool names FERB was built and measured against; an older one is refused.
pub const MIN_VERSION: &str = "1.5.19";
/// The ACP version agy 1.5.19 answers `initialize` with.
pub const PROTOCOL_VERSION: i64 = 1;
/// FERB's agent in each run's own agy folder ([`agent_file`]).
pub const AGENT: &str = "ferb";
/// FERB's MCP server's name, in the agent and the session alike.
pub const SERVER: &str = "ferb";
/// Each run's own folder in the temporary folder (swept after a day like Codex's, [`sweep_stale_runs`]).
pub const RUN_PREFIX: &str = "ferb-agy-run-";
/// agy's thinking level when the call sets none (its `thought_level` option's default on a new session).
pub const DEFAULT_EFFORT: &str = "high";
/// agy's thinking levels (`thought_level`'s options).
pub const EFFORTS: [&str; 4] = ["low", "medium", "high", "xhigh"];
/// How long a cancel waits for agy to end the turn, and an ended program to exit on its closed input, before it is
/// killed (clean-up waits, not limits on the run; agy took 7 ms and 30 ms).
pub const END_WAIT_S: f64 = 2.0;
/// The argument agy adds to every tool's schema for its own display (it requires it: "missing or invalid
/// toolSummary in arguments"); not FERB's, so left out of the arguments FERB reports.
pub const TOOL_SUMMARY: &str = "toolSummary";
/// What agy's own environment variables would switch to another sign-in or endpoint: never inherited (FERB runs
/// agy only on the user's own agy sign-in, RUN-492).
pub const DROPPED_ENV: [&str; 9] = [
    "GEMINI_API_KEY",
    "GOOGLE_API_KEY",
    "GOOGLE_APPLICATION_CREDENTIALS",
    "GOOGLE_CLOUD_PROJECT",
    "GOOGLE_CLOUD_LOCATION",
    "GOOGLE_CLOUD_QUOTA_PROJECT",
    "GOOGLE_GEMINI_BASE_URL",
    "AGY_ADC_AUTH",
    "GOOGLE_GENAI_USE_VERTEXAI",
];
/// The ACP error code agy answers a session with when no sign-in is found ("Authentication required").
pub const AUTH_REQUIRED: i64 = -32000;

/// The models agy 1.5.19 offered a Google AI Pro account (`session/new`'s `configOptions` model values, 2026-11-30),
/// with the windows FERB knows: (id, context window, max output); 0 where FERB doesn't know it.
pub const MODELS: [(&str, i64, i64); 10] = [
    ("gemini-4-neon", 1_048_576, 65_536),
    ("gemini-4-carbon", 0, 0),
    ("gemini-4-argon", 0, 0),
    ("gemini-4-hydrogen", 0, 0),
    ("gemini-pro-orchestrator", 0, 0),
    ("gemini-pro-orchestrator-neon", 0, 0),
    ("gemini-pro-orchestrator-argon", 0, 0),
    ("gemini-3.8-flash", 1_048_576, 65_536),
    ("claude-opus-5-5", 0, 0),
    ("claude-sonnet-5-5", 0, 0),
];
pub const LIMITS_SOURCE: &str = "agy 1.5.19's own usage_update `size` on a session of the model (1,048,576, measured 2026-11-30); max output: Gemini 3.8 Flash's documented 65,536 (https://ai.google.dev/gemini-api/docs/models, checked 2026-10-14), the only one documented";
/// The agent's own system prompt (its H1 section); FERB's instructions for the call follow it (`systemPrompt.append`).
pub const AGENT_PROMPT: &str = "You are FERB's model. FERB's instructions for this request follow. The only tools you have are FERB's.";

/// agy's name for a FERB capability's tool: its MCP name on FERB's server, as agy declares an eager MCP tool.
pub fn tool_name(capability: &str) -> String {
    format!("mcp_{SERVER}_{}", mcp_name(capability))
}

/// The user's agy: where its installer puts it (`~/.local/bin/agy`), else Homebrew's or the system's folder.
pub fn find_binary(environ: &BTreeMap<String, String>) -> Option<PathBuf> {
    let mut places = Vec::new();
    if let Some(home) = environ.get("HOME").filter(|h| !h.is_empty()) {
        places.push(Path::new(home).join(".local/bin/agy"));
    }
    places.push(PathBuf::from("/opt/homebrew/bin/agy"));
    places.push(PathBuf::from("/usr/local/bin/agy"));
    places.into_iter().find(|p| p.is_file())
}

/// The run's documented limits (L28): FERB refuses a model whose window it doesn't know before any call.
pub fn limits_for(model: &str) -> Result<ModelLimits, FerbError> {
    let base = base_model(model);
    match MODELS.iter().find(|(m, _, _)| *m == base) {
        Some((_, window, output)) if *window > 0 => Ok(ModelLimits {
            model: model.into(),
            context_window: *window,
            max_output: *output,
            source: LIMITS_SOURCE.into(),
            window_includes_output: true,
            max_input_chars: None,
        }),
        Some(_) => Err(FerbError::ModelLimitsUnknown(format!(
            "agy doesn't say how large {model}'s context window is, so FERB can't run it yet"
        ))),
        None => Err(FerbError::ModelLimitsUnknown(format!(
            "{model} isn't one of the models agy offers"
        ))),
    }
}

/// A model id without agy's thinking-level suffix (`gemini-3.8-flash-low` → `gemini-3.8-flash`).
pub fn base_model(model: &str) -> &str {
    for e in EFFORTS {
        if let Some(b) = model.strip_suffix(&format!("-{e}")) {
            if MODELS.iter().any(|(m, _, _)| *m == b) {
                return b;
            }
        }
    }
    model
}

/// The id `session/set_model` gets: agy offers each model once per thinking level (`<model>-<level>`, measured on
/// 1.5.19), so the call's effort picks one; else the id as given, else the model at agy's default level. None when
/// agy offers none of them to this account.
pub fn pick_model(available: &[String], model: &str, effort: Option<&str>) -> Option<String> {
    let mut wanted = Vec::new();
    if let Some(e) = effort.filter(|e| !e.is_empty()) {
        wanted.push(format!("{model}-{e}"));
    }
    wanted.push(model.to_string());
    wanted.push(format!("{model}-{DEFAULT_EFFORT}"));
    wanted
        .into_iter()
        .find(|w| available.iter().any(|a| a == w))
}

/// The model ids a `session/new` answer offers (`models.availableModels[].modelId`).
pub fn offered(session: &Value) -> Vec<String> {
    session
        .get("models")
        .and_then(|m| m.get("availableModels"))
        .and_then(Value::as_array)
        .map(|a| {
            a.iter()
                .filter_map(|m| m.get("modelId").and_then(Value::as_str))
                .map(str::to_string)
                .collect()
        })
        .unwrap_or_default()
}

/// One agy runtime as the daemon builds it for one call.
#[derive(Clone)]
pub struct AgyRuntime {
    /// The user's agy ([`find_binary`]).
    pub binary: PathBuf,
    pub mode: Mode,
    pub ferb_home: PathBuf,
    /// How agy starts FERB's tool bridge (`ferb mcp`), as Codex and Claude Code get it.
    pub shim_cmd: Option<Vec<String>>,
    /// The call's answer form: stated after FERB's instructions (agy's ACP has no typed answer), the answer unfenced.
    pub output_schema: Option<Value>,
    pub model: String,
    /// catalog.run_effort, as agy's thinking level; None is agy's default.
    pub effort: Option<String>,
    /// The one overall limit on this call, start and answer together (catalog.call_limit).
    pub timeout_s: Option<f64>,
    /// agy's own error text passes through this before it is raised or reported.
    pub redact: Redact,
    /// The clock the run's timing reads (RUN-419, RUN-420).
    pub monotonic: Clock,
    /// FERB's capability names the run was given.
    pub tool_names: Vec<String>,
    /// agy's names of those tools ([`tool_name`]): the only tools the item gate lets through.
    pub allowed: BTreeSet<String>,
    /// The daemon's programs, temporary folder, environment, ids, date and once-per-daemon caches (Codex's).
    pub host: Host,
    /// This call takes a program started ahead for its settings when one is ready, and leaves one for the next call
    /// like it ([`spare::Spares`]); false (the default) starts every run's program fresh.
    pub spare: bool,
}

impl AgyRuntime {
    pub fn new(
        binary: PathBuf,
        mode: Mode,
        ferb_home: PathBuf,
        model: &str,
        tool_names: &[String],
        host: Host,
    ) -> AgyRuntime {
        let redactor = Arc::new(ferb_sanitize::redact::Redactor::new(&[], &[]));
        AgyRuntime {
            binary,
            mode,
            ferb_home,
            shim_cmd: None,
            output_schema: None,
            model: model.to_string(),
            effort: None,
            timeout_s: None,
            redact: Arc::new(move |s: &str| redactor.text(s)),
            monotonic: Arc::new(monotonic_now),
            tool_names: tool_names.to_vec(),
            allowed: tool_names.iter().map(|n| tool_name(n)).collect(),
            host,
            spare: false,
        }
    }

    /// RUN-480: a supervisor run with no answer form: its answer streams as written and each FERB tool call is told
    /// when it starts and when it completed.
    pub fn plain(&self) -> bool {
        self.mode == Mode::Supervisor && self.output_schema.is_none()
    }

    /// Whether the run gets FERB's tools (a worker always does; a supervisor run when it was given a token).
    pub fn token_used(&self, run_token: &str) -> bool {
        self.mode == Mode::Worker || !run_token.is_empty()
    }

    /// FERB's instructions as agy gets them (`systemPrompt.append`): the request's own, then the answer form when the
    /// call has one.
    pub fn instructions(&self, request: &ModelRequest) -> String {
        match &self.output_schema {
            Some(schema) => [request.system.clone(), crate::forms::stated(schema)]
                .into_iter()
                .filter(|s| !s.is_empty())
                .collect::<Vec<_>>()
                .join("\n\n"),
            None => request.system.clone(),
        }
    }

    /// The command line for a run whose agy folder is `gemini`.
    pub fn argv(&self, gemini: &Path) -> Vec<String> {
        vec![
            path_str(&self.binary),
            "acp".into(),
            "--agent".into(),
            AGENT.into(),
            "--gemini-dir".into(),
            path_str(gemini),
            "--log-file".into(),
            path_str(&gemini.join("agy.log")),
            "--disable-telemetry".into(),
        ]
    }

    /// The whole environment agy runs with: the daemon's, without anything that would switch agy to another sign-in
    /// or endpoint. `HOME` stays the account's: that is how agy finds its own sign-in in the login Keychain.
    pub fn env(&self) -> BTreeMap<String, String> {
        let mut env = self.host.environ.clone();
        for k in DROPPED_ENV {
            env.remove(k);
        }
        env
    }

    /// FERB's tool bridge as an ACP stdio MCP server, the token only by its file's path; None without a token.
    pub fn mcp_server(&self, token_file: Option<&Path>) -> Result<Option<Value>, RuntimeError> {
        let Some(token_file) = token_file else {
            return Ok(None);
        };
        let shim = self.shim()?;
        Ok(Some(
            json!({"name": SERVER, "command": shim[0], "args": &shim[1..], "env": [
            {"name": "FERB_RUN_TOKEN_FILE", "value": path_str(token_file)},
            {"name": "FERB_HOME", "value": path_str(&self.ferb_home)},
            {"name": crate::mcp_bridge::SCHEMAS_ENV, "value": "gemini"}]}),
        ))
    }

    fn shim(&self) -> Result<&[String], RuntimeError> {
        match &self.shim_cmd {
            Some(s) if !s.is_empty() => Ok(s),
            _ => Err(crate::codex::value_error(
                "worker mode needs the ferb mcp shim",
            )),
        }
    }

    /// FERB's agent for a run: agy's default components (its prompt sections and every built-in tool) left out, no
    /// subagent, no command execution, and only FERB's server, each of the run's tools declared up front. Every value
    /// is written as a JSON string, which YAML reads as the same string.
    pub fn agent_file(&self, token_file: Option<&Path>) -> Result<String, RuntimeError> {
        let q = |s: &str| ferb_py::json::dumps(&json!(s));
        let mut out = String::from("---\n");
        out.push_str(&format!("name: {}\n", q(AGENT)));
        out.push_str(&format!(
            "description: {}\n",
            q("FERB's runtime: FERB's tools only")
        ));
        out.push_str("excludeDefaultComponents: true\ninheritMcp: true\nmainAgent: true\nsubagent: false\ncommandExecutionPolicy: off\n");
        if let Some(token_file) = token_file {
            let shim = self.shim()?;
            out.push_str(&format!("mcpServers:\n  - name: {}\n", q(SERVER)));
            out.push_str(&format!("    command: {}\n", q(&shim[0])));
            out.push_str(&format!(
                "    args: {}\n",
                ferb_py::json::dumps(&json!(&shim[1..]))
            ));
            // RUN-499: the bridge writes the tools' schemas as Gemini takes them
            out.push_str(&format!(
                "    env:\n      FERB_RUN_TOKEN_FILE: {}\n      FERB_HOME: {}\n      {}: {}\n",
                q(&path_str(token_file)),
                q(&path_str(&self.ferb_home)),
                crate::mcp_bridge::SCHEMAS_ENV,
                q("gemini")
            ));
            let mut names: Vec<String> = self.tool_names.iter().map(|n| mcp_name(n)).collect();
            names.sort();
            names.dedup();
            if !names.is_empty() {
                out.push_str("    tools:\n");
                for n in names {
                    out.push_str(&format!("      {}:\n        eager: true\n", q(&n)));
                }
            }
        }
        out.push_str("---\n# System Prompt\n");
        out.push_str(AGENT_PROMPT);
        out.push('\n');
        Ok(out)
    }

    /// `session/new`'s parameters for the run's own session.
    pub fn session_params(
        &self,
        workdir: &Path,
        request: &ModelRequest,
        token_file: Option<&Path>,
    ) -> Result<Value, RuntimeError> {
        let servers: Vec<Value> = self.mcp_server(token_file)?.into_iter().collect();
        Ok(
            json!({"cwd": path_str(workdir), "mcpServers": servers, "_meta": {"disableBuiltInTools": true,
            "antigravity": {"systemPrompt": {"append": self.instructions(request)}}}}),
        )
    }

    /// The prompt's content blocks: FERB's context, its stable parts first, then the images (L12).
    pub fn prompt(&self, request: &ModelRequest) -> Vec<Value> {
        let mut blocks = vec![json!({"type": "text", "text": request.context()})];
        for i in &request.images {
            blocks.push(json!({"type": "image", "mimeType": i.mime, "data": i.base64()}));
        }
        blocks
    }

    pub fn limits(&self) -> Result<ModelLimits, FerbError> {
        limits_for(&self.model)
    }
}

/// `initialize`'s request.
pub fn initialize_params() -> Value {
    json!({"protocolVersion": PROTOCOL_VERSION, "clientCapabilities": {"fs": {"readTextFile": false,
        "writeTextFile": false}, "terminal": false}, "clientInfo": {"name": "ferb", "title": "FERB", "version": "0.28"}})
}

/// What an `initialize` answer must say for FERB to run: ACP version 1, and agy taking FERB's instructions after its
/// own (`_meta.antigravity.systemPrompt.append`). The problem, else None.
pub fn initialize_problem(result: &Value) -> Option<String> {
    if result.get("protocolVersion").and_then(Value::as_i64) != Some(PROTOCOL_VERSION) {
        return Some(format!(
            "agy answered with ACP version {}, not {PROTOCOL_VERSION}",
            ferb_py::value::py_str(result.get("protocolVersion").unwrap_or(&Value::Null))
        ));
    }
    let append = result
        .pointer("/agentCapabilities/_meta/antigravity/systemPrompt/append")
        .and_then(Value::as_bool);
    if append != Some(true) {
        return Some("agy doesn't take FERB's instructions (systemPrompt.append)".into());
    }
    None
}

/// The version `agy --version` printed, as numbers; None when it printed none.
pub fn version_of(printed: &str) -> Option<Vec<u64>> {
    let word = printed.split_whitespace().last()?;
    let parts: Option<Vec<u64>> = word.split('.').map(|p| p.parse().ok()).collect();
    parts.filter(|p| !p.is_empty())
}

/// Whether the printed version is at least [`MIN_VERSION`].
pub fn version_ok(printed: &str) -> bool {
    let min = version_of(MIN_VERSION).unwrap_or_default();
    version_of(printed).is_some_and(|v| v >= min)
}

/// The tool a `tool_call` or `tool_call_update` (or a permission request's `toolCall`) names: agy's `name`, else its
/// title's (`Run <name>`).
pub fn tool_of(call: &Value) -> String {
    if let Some(n) = call.get("name").and_then(Value::as_str) {
        return n.to_string();
    }
    let title = call
        .get("title")
        .and_then(Value::as_str)
        .unwrap_or_default();
    title.strip_prefix("Run ").unwrap_or(title).to_string()
}

/// A tool call's arguments as FERB reports them: agy's own `toolSummary` left out.
pub fn arguments_of(call: &Value) -> Value {
    match call.get("rawInput").or_else(|| call.get("args")) {
        Some(Value::Object(m)) => {
            let mut m = m.clone();
            m.remove(TOOL_SUMMARY);
            Value::Object(m)
        }
        Some(other) => other.clone(),
        None => Value::Null,
    }
}

/// The run folders of agy runs left in `root` for a day or more, removed (Codex's rules: never a link, only this
/// user's owner-only folders, never one whose lock a live run holds); their names.
pub fn sweep_stale_runs(root: &Path, now: f64) -> Vec<String> {
    crate::codex::sweep_prefixed(root, RUN_PREFIX, now)
}

pub(crate) fn path_str(path: &Path) -> String {
    path.to_string_lossy().into_owned()
}
