//! The Claude adapter (ferb/runtimes/claude_sdk.py; RUN-409, RUN-413, RUN-415, RUN-419..421, RUN-427, RUN-440,
//! RUN-445, RUN-446) driving the pinned, bundled Claude Code directly over its stream-json protocol, as the Python
//! SDK did (ENG-2). Lockdown: no built-in tools, `dontAsk`, no setting sources, strict MCP, no plugins, agents or
//! skills, telemetry off, FERB's own sign-in only (an inherited key or token is blanked; a run whose init reports an
//! API key is refused), the run token in a 0600 file, and the tool list the API receives checked through FERB's
//! tool-list proxy after every turn.

pub mod proxy;
pub mod spare;
pub mod steps;
pub mod tally;
pub mod transport;

use std::collections::{BTreeMap, BTreeSet};
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use ferb_core::errors::FerbError;
use ferb_core::timing::{CallTimer, Steps};
use ferb_core::types::{ModelLimits, ModelRequest, RunHandle, RuntimeEventKind as K, Task};
use serde_json::{json, Map, Value};
use tokio::time::Instant;

use crate::answer_rules::FOLLOW_UP;
use crate::codex::{mcp_name, Clock};
use crate::error::{Raised, RuntimeError};
use crate::forms::{repair_note, stated, unfenced, Forms, Refusals, Shape};
use crate::gen::{Closed, EventStream, Yielder};
use crate::process::Spawner;
use crate::pyjson::repr_str;
use crate::run::{event, RunControl, Started};
use transport::{Block, Client, Message, Options, Urandom4};

/// The tool the SDK adds when output_format is set (claude_sdk.py:49).
pub const STRUCTURED_OUTPUT: &str = "StructuredOutput";
/// The result subtype when the model's answers never matched output_format.
pub const STRUCTURED_RETRIES: &str = "error_max_structured_output_retries";
/// FERB's breakpoint on its stable prefix: one hour (P20).
pub fn cache_marker() -> Value {
    json!({"type": "ephemeral", "ttl": "1h"})
}
/// L28: Claude Code's aliases and the models they resolve to on the Anthropic API.
pub const ALIASES: [(&str, &str); 4] = [
    ("opus", "claude-opus-5-5"),
    ("sonnet", "claude-sonnet-5-5"),
    ("haiku", "claude-haiku-5-5"),
    ("fable", "claude-fable-5-1"),
];
/// The marker FERB's finished sign-in leaves (claude_login.py SIGNED_IN).
pub const SIGNED_IN: &str = ".ferb-signed-in";

pub fn alias(model: &str) -> &str {
    ALIASES
        .iter()
        .find(|(a, _)| *a == model)
        .map(|(_, m)| *m)
        .unwrap_or(model)
}

/// claude_login.py `claude_home`: FERB's own Claude home once a sign-in there finished; never the owner's.
pub fn claude_home(ferb_home: &Path) -> Option<PathBuf> {
    let home = ferb_home.join("claude-home");
    home.join(SIGNED_IN).is_file().then_some(home)
}

/// claude_sdk.py `limits_for`.
pub fn limits_for(model: Option<&str>) -> Result<ModelLimits, FerbError> {
    let model = model.filter(|m| !m.is_empty()).ok_or_else(|| {
        FerbError::ModelLimitsUnknown(
            "no model is chosen for Claude, so its context window is the account's plan-dependent default"
                .into(),
        )
    })?;
    let resolved = crate::api::anthropic::limits_for(alias(model));
    Ok(ModelLimits {
        model: model.into(),
        context_window: resolved.context_window,
        max_output: resolved.max_output,
        source: format!(
            "{}; aliases: https://code.claude.com/docs/en/model-config",
            resolved.source
        ),
        window_includes_output: true,
        max_input_chars: None,
    })
}

/// RUN-487: the pinned Claude Code's setting for the window its own compaction works within (100k to 1M tokens,
/// capped at the model's own window). Read from Claude Code 2.1.310's bundled code: it compacts a conversation once
/// it reaches that window less its reply room (the model's max output, at most [`REPLY_ROOM`]) less
/// [`COMPACT_BUFFER`]. This setting comes before Claude Code's own default and any window its server or settings
/// name.
pub const AUTO_COMPACT_WINDOW: &str = "CLAUDE_CODE_AUTO_COMPACT_WINDOW";
/// Claude Code 2.1.310: the reply room its compaction keeps, at most (every model FERB lists has 64k or more).
pub const REPLY_ROOM: i64 = 20_000;
/// Claude Code 2.1.310: what its compaction keeps free below the window less the reply room.
pub const COMPACT_BUFFER: i64 = 13_000;
/// Claude Code 2.1.310: the window setting's bounds (a value outside is taken as the bound).
pub const WINDOW_BOUNDS: (i64, i64) = (100_000, 1_000_000);

/// RUN-487: the window to give Claude Code so that it compacts at `at` tokens. Claude Code takes the lower of it and
/// the model's own window, so on a model whose window is smaller than `at` plus the room it keeps, it compacts at its
/// own window less that room (a 200k model: 167,000).
pub fn auto_compact_window(at: i64) -> i64 {
    (at + REPLY_ROOM + COMPACT_BUFFER).clamp(WINDOW_BOUNDS.0, WINDOW_BOUNDS.1)
}

/// RUN-476: the pinned Claude Code's switch for its own message breakpoints (the end of each request it sends).
/// "5m" is the only value it takes; its system and FERB's own marker keep CLAUDE_CODE_PROMPT_CACHE_TTL's hour.
pub const MESSAGES_TTL: (&str, &str) = ("CLAUDE_CODE_MESSAGES_PROMPT_CACHE_TTL", "5m");

/// RUN-476: whether the request's text has a tail after FERB's marker, so Claude Code's own end breakpoint lands on
/// a block of its own. When FERB's marked block is the message's last (Claude Code drops blank text blocks), Claude
/// Code's breakpoint would replace that marker, so the hour stays (as RUN-437 for the API loop).
pub fn tail_after_marker(request: &ModelRequest) -> bool {
    let blocks = content(request);
    let kept: Vec<&Value> = blocks
        .iter()
        .filter(|b| b["type"] != "text" || b["text"].as_str().is_some_and(|t| !t.trim().is_empty()))
        .collect();
    match kept.iter().rposition(|b| b.get("cache_control").is_some()) {
        Some(i) => i + 1 < kept.len(),
        None => true,
    }
}

/// The Agent SDK's AssistantMessageError kinds that are account facts (claude_sdk.py:142).
fn account_error(kind: &str) -> &'static str {
    match kind {
        "authentication_failed" => "signed_out",
        "billing_error" | "rate_limit" => "usage_limit",
        _ => "",
    }
}

/// claude_sdk.py `_content`: FERB's text as the one user message's blocks, the cache breakpoint on the last stable
/// part (or the system text), then the images.
pub fn content(request: &ModelRequest) -> Vec<Value> {
    let mut texts = vec![request.system.clone()];
    texts.extend(request.parts.iter().cloned());
    let marked = if 0 < request.cacheable && request.cacheable <= request.parts.len() {
        request.cacheable
    } else {
        0
    };
    let mut blocks: Vec<Value> = Vec::new();
    for (index, text) in texts.iter().enumerate() {
        if !text.is_empty() {
            blocks.push(json!({"type": "text", "text": text}));
        }
        if index == marked {
            if let Some(Value::Object(last)) = blocks.last_mut() {
                last.insert("cache_control".into(), cache_marker());
            }
        }
    }
    for i in &request.images {
        blocks.push(
            json!({"type": "image", "source": {"type": "base64", "media_type": i.mime,
            "data": i.base64()}}),
        );
    }
    blocks
}

/// The tool-list proxy every Claude run's ANTHROPIC_BASE_URL points at (proxy.py), as the runtime uses it.
pub trait ToolProxy: Send + Sync {
    /// Registers the run (until `forget`) and returns its base URL, carrying a fresh secret.
    fn base_url(&self, run_id: &str) -> String;
    /// The tool names the run's requests carried.
    fn seen(&self, run_id: &str) -> BTreeSet<String>;
    fn forget(&self, run_id: &str);
    /// RUN-470: the run's requests are compacted by `policy` from now on (until `forget`).
    fn compact(&self, _run_id: &str, _policy: crate::compact::Policy) {}
    /// RUN-470: the compactions made on the run's requests since the last call.
    fn compactions(&self, _run_id: &str) -> Vec<crate::compact::Compaction> {
        Vec::new()
    }
    /// RUN-477: the usage Anthropic reported for the run's model requests since the last call; None when none.
    fn take_usage(&self, _run_id: &str) -> Option<tally::Tally> {
        None
    }
    /// RUN-478: how many of the run's edited requests Anthropic refused for their edited history since the last
    /// call (each went again unedited, and the run is not edited again).
    fn history_refusals(&self, _run_id: &str) -> usize {
        0
    }
    /// T-1338: the run's model steps (tool names called, tool results' error flags, stop reasons, times) since the
    /// last call; None when none.
    fn take_steps(&self, _run_id: &str) -> Option<steps::Steps> {
        None
    }
    /// ORCH-760: the run's newest model request's whole prompt (uncached, read from cache and newly cached), as
    /// Anthropic reported it through the relay; None before any. Read, not taken.
    fn context_tokens(&self, _run_id: &str) -> Option<i64> {
        None
    }
}

/// What the daemon lends every Claude run: how programs start, the daemon's environment, random ids, the date.
#[derive(Clone)]
pub struct Host {
    pub spawner: Arc<dyn Spawner>,
    /// Where the run token's owner-only folder goes (`tempfile.mkdtemp`).
    pub temp_root: PathBuf,
    pub environ: BTreeMap<String, String>,
    /// `secrets.token_hex(n)` (the run id).
    pub token_hex: Arc<dyn Fn(usize) -> String + Send + Sync>,
    /// `uuid.uuid4()` (a steering frame's id).
    pub uuid4: Arc<dyn Fn() -> String + Send + Sync>,
    /// `os.urandom(4).hex()` (a control request's id).
    pub urandom4: Urandom4,
    pub today: Arc<dyn Fn() -> String + Send + Sync>,
}

impl Host {
    pub fn system() -> Host {
        Host {
            spawner: Arc::new(crate::process::OsSpawner),
            temp_root: std::env::temp_dir(),
            environ: std::env::vars().collect(),
            token_hex: Arc::new(crate::codex::token_hex),
            uuid4: Arc::new(|| uuid::Uuid::new_v4().to_string()),
            urandom4: Arc::new(|| crate::codex::token_hex(4)),
            today: Arc::new(crate::usage::today),
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Mode {
    Supervisor,
    Worker,
}

/// claude_sdk.ClaudeRuntime.
#[derive(Clone)]
pub struct ClaudeRuntime {
    pub mode: Mode,
    pub proxy: Arc<dyn ToolProxy>,
    pub ferb_home: PathBuf,
    pub shim_cmd: Option<Vec<String>>,
    pub output_schema: Option<Value>,
    pub model: Option<String>,
    pub effort: Option<String>,
    /// One overall limit on this call (catalog.call_limit); None for a worker.
    pub limit_s: Option<f64>,
    pub monotonic: Clock,
    pub refusals: Arc<Refusals>,
    pub forms: Arc<dyn Forms>,
    /// The pinned Claude Code FERB bundles; `None`: missing (every run is refused).
    pub cli: Option<PathBuf>,
    pub shape: Option<Shape>,
    pub stated_only: bool,
    pub format_key: String,
    pub allowed: BTreeSet<String>,
    pub host: Host,
    /// RUN-470: a worker's requests compacted through the relay; None sends every result again on every call (and
    /// always once the fresh run is on, RUN-486).
    pub compaction: Option<crate::compact::Policy>,
    /// RUN-485, RUN-487: a worker run's own compaction at this many tokens (`ferb_worker::fresh_run::net`), through
    /// [`auto_compact_window`]; None leaves Claude Code's own default. Supervisor runs are unchanged.
    pub compact_at: Option<i64>,
    /// A trial daemon's environment and sign-in (crate::trial; only ferbd's test-only stand-ins build sets it): None
    /// is FERB.app's own sign-in in its Claude home, with no token from the environment.
    pub trial: Option<Arc<crate::trial::Trial>>,
    /// FERB's capability names the run was given (a plain-mode tool event names its call's, RUN-480).
    pub tool_names: Vec<String>,
    /// ORCH-781: this call (the front door's) takes a Claude Code started ahead ([`spare`]) when one is ready, and
    /// leaves one started for the next message; false (the default) starts every run's program fresh.
    pub spare: bool,
    /// The daemon's Claude Code spares (one pool per daemon, [`crate::codex::Caches::claude_spares`]).
    pub spares: Arc<spare::Spares>,
    /// Where ready programs are told ([`crate::codex::Caches::ready`]).
    pub ready: Arc<crate::ready::Log>,
}

impl ClaudeRuntime {
    #[allow(clippy::too_many_arguments)]
    pub fn new(
        mode: Mode,
        proxy: Arc<dyn ToolProxy>,
        ferb_home: PathBuf,
        tool_names: &[String],
        output_schema: Option<Value>,
        model: Option<String>,
        forms: Arc<dyn Forms>,
        refusals: Arc<Refusals>,
        host: Host,
    ) -> ClaudeRuntime {
        let mut shape = None;
        let mut stated_only = false;
        if let Some(schema) = output_schema.as_ref().filter(|s| ferb_py::value::truthy(s)) {
            match forms.anthropic(schema) {
                Ok(s) => shape = Some(s),
                Err(_) => {
                    shape = Some(Shape::same(schema));
                    stated_only = true;
                }
            }
        }
        let format_key = shape
            .as_ref()
            .map(|s| {
                Refusals::key(
                    "anthropic",
                    alias(model.as_deref().unwrap_or_default()),
                    &s.wire,
                )
            })
            .unwrap_or_default();
        let mut allowed: BTreeSet<String> = tool_names
            .iter()
            .map(|n| format!("mcp__ferb__{}", mcp_name(n)))
            .collect();
        if output_schema.as_ref().is_some_and(ferb_py::value::truthy) {
            allowed.insert(STRUCTURED_OUTPUT.into());
        }
        ClaudeRuntime {
            mode,
            proxy,
            ferb_home,
            shim_cmd: None,
            output_schema,
            model,
            effort: None,
            limit_s: None,
            // RUN-419, RUN-420: the real clock unless a test gives another (claude_sdk.py:151 `time.monotonic`)
            monotonic: Arc::new(crate::monotonic_now),
            refusals,
            forms,
            cli: None,
            shape,
            stated_only,
            format_key,
            allowed,
            host,
            compaction: None,
            compact_at: None,
            trial: None,
            tool_names: tool_names.to_vec(),
            spare: false,
            spares: Arc::default(),
            ready: Arc::default(),
        }
    }

    /// RUN-480: a supervisor run with no answer form. Its answer is plain text, streamed as written, and each tool
    /// call is reported when it starts and when its result is known (kb/plans/front-door.md, step 4).
    pub fn plain(&self) -> bool {
        self.mode == Mode::Supervisor && self.output_schema.is_none()
    }

    pub fn limits(&self) -> Result<ModelLimits, FerbError> {
        limits_for(self.model.as_deref())
    }

    /// The run's base URL on the relay; a worker's requests compacted there when the runtime has a policy (RUN-470).
    pub(crate) fn relay_url(&self, run_id: &str) -> String {
        let url = self.proxy.base_url(run_id);
        if let (Mode::Worker, Some(p)) = (self.mode, self.compaction) {
            self.proxy.compact(run_id, p);
        }
        url
    }

    fn now(&self) -> ferb_core::timing::Now {
        let m = self.monotonic.clone();
        Box::new(move || m())
    }

    /// claude_sdk.py `_options`: FERB's own sign-in and bundled Claude Code, or the run is refused. `tail`: the
    /// request has text after FERB's marker ([`tail_after_marker`]).
    fn options(
        &self,
        run_id: &str,
        token_file: Option<&Path>,
        stated_form: bool,
        tail: bool,
    ) -> Result<(String, Options), RuntimeError> {
        self.options_with(self.relay_url(run_id), token_file, stated_form, tail)
    }

    /// FERB's tool server as Claude Code is given it (`--mcp-config`'s servers, or a spare's `mcp_set_servers`): a
    /// worker run's, or a run with a token; None for a supervisor run without one.
    pub(crate) fn mcp_servers(
        &self,
        token_file: Option<&Path>,
    ) -> Result<Option<Value>, RuntimeError> {
        if self.mode != Mode::Worker && token_file.is_none() {
            return Ok(None);
        }
        let shim = match &self.shim_cmd {
            Some(s) if !s.is_empty() => s,
            _ => {
                return Err(crate::codex::value_error(
                    "worker mode needs the ferb mcp shim",
                ))
            }
        };
        let Some(token_file) = token_file else {
            return Err(crate::codex::value_error(
                "worker mode needs a run token file",
            ));
        };
        Ok(Some(
            json!({"ferb": {"type": "stdio", "command": shim[0], "args": &shim[1..],
            "env": {"FERB_RUN_TOKEN_FILE": token_file.to_string_lossy(),
                "FERB_HOME": self.ferb_home.to_string_lossy()}}}),
        ))
    }

    /// [`Self::options`] with the relay address given (ORCH-781: a spare's key names a stand-in for it).
    pub(crate) fn options_with(
        &self,
        base_url: String,
        token_file: Option<&Path>,
        stated_form: bool,
        tail: bool,
    ) -> Result<(String, Options), RuntimeError> {
        let Some(own) = claude_home(&self.ferb_home) else {
            return Err(RuntimeError::unsupported(
                "Claude isn't signed in for FERB: sign in to Claude in Settings → Thinking",
            ));
        };
        let Some(cli) = self.cli.as_ref() else {
            return Err(RuntimeError::unsupported(
                "the Claude Agent SDK's bundled Claude Code is missing",
            ));
        };
        let mut env = BTreeMap::new();
        for (k, v) in [
            ("ANTHROPIC_BASE_URL", base_url),
            ("DISABLE_TELEMETRY", "1".into()),
            ("CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC", "1".into()),
            ("DISABLE_ERROR_REPORTING", "1".into()),
            ("ANTHROPIC_API_KEY", String::new()),
            ("ANTHROPIC_AUTH_TOKEN", String::new()),
            ("CLAUDE_CODE_OAUTH_TOKEN", String::new()),
            ("CLAUDE_CODE_MCP_TOOL_IDLE_TIMEOUT", "0".into()),
            ("CLAUDE_CONFIG_DIR", own.to_string_lossy().into_owned()),
            ("CLAUDE_CODE_PROMPT_CACHE_TTL", "1h".into()),
            ("ENABLE_TOOL_SEARCH", "false".into()),
        ] {
            env.insert(k.to_string(), v);
        }
        // a trial daemon's refuse-all proxy and the owner's access token (crate::trial; never in FERB.app, whose
        // CLAUDE_CODE_OAUTH_TOKEN stays blank above)
        if let Some(t) = &self.trial {
            env.extend(t.env.iter().map(|(k, v)| (k.clone(), v.clone())));
            if let Some(token) = &t.claude_token {
                env.insert(
                    crate::trial::CLAUDE_TOKEN_VAR.to_string(),
                    token.expose().to_string(),
                );
            }
        }
        // RUN-476: Claude Code's end breakpoint covers the changing tail, which the next turn never reads; a run's
        // later calls, seconds apart, still read it within five minutes
        if tail {
            env.insert(MESSAGES_TTL.0.to_string(), MESSAGES_TTL.1.to_string());
        }
        // decision: RUN-487 — a worker run's own compaction is the safety net above FERB's fresh run (RUN-485)
        if let (Mode::Worker, Some(at)) = (self.mode, self.compact_at) {
            env.insert(
                AUTO_COMPACT_WINDOW.to_string(),
                auto_compact_window(at).to_string(),
            );
        }
        let mcp = self.mcp_servers(token_file)?;
        let allowed: Vec<String> = self
            .allowed
            .iter()
            .filter(|n| n.as_str() != STRUCTURED_OUTPUT)
            .cloned()
            .collect();
        let options = Options {
            allowed_tools: allowed,
            model: self.model.clone(),
            mcp_servers: mcp,
            // RUN-480: a plain-mode run streams its text too
            include_partial_messages: self.mode == Mode::Supervisor
                && (self.output_schema.is_some() || self.plain()),
            effort: self.effort.clone(),
            json_schema: match (&self.shape, stated_form) {
                (Some(s), false) => Some(s.wire.clone()),
                _ => None,
            },
            env,
        };
        Ok((cli.to_string_lossy().into_owned(), options))
    }

    /// claude_sdk.py `_request`: the answer form stated after FERB's instructions when the typed format isn't used.
    fn request_as_sent(&self, request: &ModelRequest, typed: &str) -> ModelRequest {
        let Some(schema) = self.output_schema.as_ref() else {
            return request.clone();
        };
        if !typed.starts_with("stated") {
            return request.clone();
        }
        let mut out = request.clone();
        out.system = [request.system.clone(), stated(schema)]
            .into_iter()
            .filter(|s| !s.is_empty())
            .collect::<Vec<_>>()
            .join("\n\n");
        out
    }

    async fn connect(
        &self,
        run_id: &str,
        token_file: Option<&Path>,
        stated_form: bool,
        tail: bool,
    ) -> Result<Client, RuntimeError> {
        let (cli, options) = self.options(run_id, token_file, stated_form, tail)?;
        Client::connect(
            self.host.spawner.as_ref(),
            &cli,
            &self.host.environ,
            &options,
            self.host.urandom4.clone(),
        )
        .await
    }
}

/// claude_sdk.py `write_token_file`: the run token in a fresh owner-only folder, as a 0600 file.
pub fn write_token_file(temp_root: &Path, run_token: &str) -> std::io::Result<PathBuf> {
    use std::io::Write;
    use std::os::unix::fs::OpenOptionsExt;
    let folder = tempfile::Builder::new()
        .prefix("ferb-claude-run-")
        .tempdir_in(temp_root)?
        .keep();
    let path = folder.join("run-token");
    let mut f = fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(0o600)
        .open(&path)?;
    f.write_all(run_token.as_bytes())?;
    Ok(path)
}

/// T-1349: what a start that never finished registered, undone when its future is dropped (ORCH-781: a spare's run id
/// as well as the fresh one).
struct Abandoned {
    proxy: Option<Arc<dyn ToolProxy>>,
    run_ids: Arc<Mutex<Vec<String>>>,
    token: Option<PathBuf>,
}

impl Drop for Abandoned {
    fn drop(&mut self) {
        if let Some(proxy) = self.proxy.take() {
            for id in self
                .run_ids
                .lock()
                .unwrap_or_else(|e| e.into_inner())
                .iter()
            {
                proxy.forget(id);
            }
            remove_token(self.token.as_ref());
        }
    }
}

/// ORCH-781: how long a taken spare has to start FERB's tool server and list its tools (initialize's own limit).
const SET_SERVERS_S: f64 = 60.0;

/// The program a run starts with: a spare's (its run id and client) or a fresh one, and the run's fact about the
/// spare (None when the call takes none).
struct Begun {
    run_id: String,
    client: Client,
    fact: Option<Value>,
    spare: bool,
}

/// ORCH-781: a front-door run's program: the spare kept for its settings when it is ready (given FERB's tool server
/// with the run's own token), raced against a fresh start while it is still starting, else a fresh start as today. A
/// spare that fails at the take is ended and the run starts fresh; nothing of that is shown as a failure.
async fn begin(
    rt: &ClaudeRuntime,
    fresh_id: &str,
    token_file: Option<&Path>,
    stated: bool,
    tail: bool,
    ids: &Arc<Mutex<Vec<String>>>,
) -> Result<Begun, RuntimeError> {
    let fresh = || rt.connect(fresh_id, token_file, stated, tail);
    if !rt.spare || rt.mode != Mode::Supervisor || token_file.is_none() || stated {
        return Ok(Begun {
            run_id: fresh_id.into(),
            client: fresh().await?,
            fact: None,
            spare: false,
        });
    }
    let servers = rt.mcp_servers(token_file)?.unwrap_or(Value::Null);
    let took = rt.spares.take(rt, tail).await;
    let (mut spare, client) = match took {
        spare::Take::None => {
            return Ok(Begun {
                run_id: fresh_id.into(),
                client: fresh().await?,
                fact: Some(crate::ready::fact(
                    false,
                    "none ready",
                    crate::ready::why::NONE,
                    None,
                )),
                spare: false,
            })
        }
        spare::Take::Refused(words, code, which) => {
            let which = which.as_ref().map(|(id, age, t)| (id.as_str(), *age, *t));
            return Ok(Begun {
                run_id: fresh_id.into(),
                client: fresh().await?,
                fact: Some(crate::ready::fact(false, words, code, which)),
                spare: false,
            });
        }
        spare::Take::Ready(spare, client) => (spare, Some(client)),
        spare::Take::Starting(spare) => (spare, None),
    };
    ids.lock()
        .unwrap_or_else(|e| e.into_inner())
        .push(spare.run_id.clone());
    let which = spare.which();
    let as_fact = |taken: bool, words: &str, code: &str| {
        let w = which.as_ref().map(|(id, age, t)| (id.as_str(), *age, *t));
        Some(crate::ready::fact(taken, words, code, w))
    };
    let client = match client {
        Some(c) => Some(c),
        None => {
            // still starting: whichever of it and a fresh start is ready first
            enum Race {
                Spare(Option<Client>),
                Fresh(Result<Client, RuntimeError>),
            }
            let mut fresh_start = Box::pin(fresh());
            let race = {
                let starting = spare.starting().expect("a spare still starting");
                tokio::select! {
                    biased;
                    got = starting => Race::Spare(got.ok().and_then(Result::ok)),
                    c = &mut fresh_start => Race::Fresh(c),
                }
            };
            if matches!(race, Race::Spare(_)) {
                spare.start_read();
            }
            match race {
                Race::Spare(Some(c)) => {
                    // the fresh start goes (its program with its dropped client), its relay registration too
                    drop(fresh_start);
                    rt.proxy.forget(fresh_id);
                    Some(c)
                }
                Race::Spare(None) => {
                    let c = fresh_start.await?;
                    tokio::spawn(spare::end(*spare, crate::ready::why::CRASHED));
                    return Ok(Begun {
                        run_id: fresh_id.into(),
                        client: c,
                        fact: as_fact(
                            false,
                            "its program didn't start",
                            crate::ready::why::CRASHED,
                        ),
                        spare: false,
                    });
                }
                Race::Fresh(c) => {
                    let c = c?;
                    tokio::spawn(spare::end(*spare, crate::ready::why::STARTING));
                    return Ok(Begun {
                        run_id: fresh_id.into(),
                        client: c,
                        fact: as_fact(false, "it was still starting", crate::ready::why::STARTING),
                        spare: false,
                    });
                }
            }
        }
    };
    let Some(client) = client else {
        unreachable!("a ready or started spare's client")
    };
    // the run's own tool server, with the token file the run just wrote: started by Claude Code now, not ahead
    match client.set_mcp_servers(servers, SET_SERVERS_S).await {
        Ok(()) => {
            spare.taken();
            Ok(Begun {
                run_id: spare.run_id.clone(),
                client,
                fact: as_fact(true, "", crate::ready::why::TAKEN),
                spare: true,
            })
        }
        Err(_) => {
            // decision: RUN-505 — FERB's tool server didn't come up on it with the run's token (or its program
            // ended): ended, and the message starts fresh (the rule every ready program keeps, crate::ready)
            let (words, code) = if client.alive() {
                (
                    "FERB's tools didn't come up on it",
                    crate::ready::why::TOOLS,
                )
            } else {
                ("its program ended", crate::ready::why::CRASHED)
            };
            tokio::spawn(async move { client.disconnect().await });
            tokio::spawn(spare::end(*spare, code));
            Ok(Begun {
                run_id: fresh_id.into(),
                client: fresh().await?,
                fact: as_fact(false, words, code),
                spare: false,
            })
        }
    }
}

fn remove_token(path: Option<&PathBuf>) {
    if let Some(p) = path.and_then(|p| p.parent()) {
        let _ = fs::remove_dir_all(p);
    }
}

struct State {
    client: Option<Arc<Client>>,
    checked_auth: bool,
    token_file: Option<PathBuf>,
    timer: CallTimer,
    typed: String,
    closed: bool,
    pending_updates: BTreeSet<String>,
    emitted: bool,
    structured: Option<Value>,
    account: String,
    blocks: Vec<String>,
    cost_so_far: f64,
    follow_up: String,
    /// RUN-484: a plain-mode run's tool calls so far (an end with no text after one is not followed up).
    plain_calls: u64,
    restart: bool,
    remembered: bool,
    repaired: bool,
    /// RUN-477: usage the relay counted that no result frame reported, kept when the run is cancelled.
    unreported: tally::Tally,
    /// T-1338: the relay's step records no result frame carried, kept with that usage.
    unreported_steps: steps::Steps,
    /// RUN-480: the run was cancelled; a plain-mode run's events then end quietly.
    cancelled: bool,
}

/// One live Claude run.
pub struct ClaudeRun {
    rt: ClaudeRuntime,
    id: String,
    request: ModelRequest,
    deadline: Option<Instant>,
    st: Mutex<State>,
    input_lock: tokio::sync::Mutex<()>,
}

impl ClaudeRun {
    fn lock(&self) -> std::sync::MutexGuard<'_, State> {
        self.st.lock().unwrap_or_else(|e| e.into_inner())
    }

    fn client(&self) -> Option<Arc<Client>> {
        self.lock().client.clone()
    }

    /// claude_sdk.py `continue_`: a second stream-json user frame on the same live Claude Code, its uuid the
    /// acknowledgement Claude Code replays (`--replay-user-messages`).
    pub async fn steer(&self, message: &str) -> Result<(), RuntimeError> {
        let _guard = self.input_lock.lock().await;
        let client = {
            let st = self.lock();
            match (&st.client, st.closed) {
                (Some(c), false) => c.clone(),
                _ => {
                    return Err(RuntimeError::unsupported(
                        "the Claude run has already ended",
                    ))
                }
            }
        };
        let ident = (self.rt.host.uuid4)();
        self.lock().pending_updates.insert(ident.clone());
        let frame = json!({"type": "user", "message": {"role": "user", "content": message},
            "parent_tool_use_id": null, "uuid": ident});
        if let Err(e) = client.query(vec![frame]).await {
            self.lock().pending_updates.remove(&ident);
            self.cancel().await;
            return Err(e);
        }
        Ok(())
    }

    /// claude_sdk.py `cancel`. RUN-480: a plain-mode run is first asked to stop its turn (the SDK's interrupt,
    /// waited for at most [`INTERRUPT_WAIT_S`]), so Claude Code doesn't go on to its next model request before stdin
    /// closes; then the program is ended as always.
    pub async fn cancel(&self) {
        let client = {
            let mut st = self.lock();
            st.closed = true;
            st.cancelled = true;
            st.client.take()
        };
        if let Some(c) = &client {
            if self.rt.plain() {
                let _ = c.interrupt(INTERRUPT_WAIT_S).await;
            }
            c.disconnect().await;
        }
        // RUN-477: what the relay counted since the last result frame stays with the run once the relay forgets it;
        // read after the program ended, so a request it finished on its way out is counted too
        if let Some(t) = self.rt.proxy.take_usage(&self.id) {
            self.lock().unreported.add(&t);
        }
        if let Some(s) = self.rt.proxy.take_steps(&self.id) {
            self.lock().unreported_steps.add(s);
        }
        if client.is_some() {
            self.rt.proxy.forget(&self.id);
        }
        let token = self.lock().token_file.take();
        remove_token(token.as_ref());
    }

    /// claude_sdk.py `_restart` (RUN-427): the typed format refused before any output; the same run starts again
    /// in a fresh Claude Code with the answer form stated.
    async fn restart(&self) -> Result<(), RuntimeError> {
        let old = {
            let mut st = self.lock();
            st.typed = "stated_after_refusal".into();
            st.checked_auth = false;
            st.client.take()
        };
        if let Some(old) = old {
            old.disconnect().await;
        }
        let token = self.lock().token_file.clone();
        let client = Arc::new(
            self.rt
                .connect(
                    &self.id,
                    token.as_deref(),
                    true,
                    tail_after_marker(&self.request),
                )
                .await?,
        );
        self.lock().client = Some(client.clone());
        self.lock().timer.begin();
        let request = self
            .rt
            .request_as_sent(&self.request, "stated_after_refusal");
        client.query(vec![first_frame(&request)]).await
    }
}

/// RUN-480: how long a plain-mode cancel waits for Claude Code to acknowledge the interrupt before it closes stdin
/// (a clean-up wait, not a limit on the run).
pub const INTERRUPT_WAIT_S: f64 = 2.0;

/// The `mcp__ferb__` prefix Claude Code puts on FERB's tools.
const FERB_PREFIX: &str = "mcp__ferb__";

/// RUN-480: a plain-mode tool event for a call Claude Code named `tool`.
fn plain_tool(
    rt: &ClaudeRuntime,
    tool: &Value,
    phase: &str,
    arguments: Value,
    error: Option<bool>,
) -> Value {
    let name = tool
        .as_str()
        .and_then(|t| t.strip_prefix(FERB_PREFIX))
        .and_then(|t| crate::run::capability(&rt.tool_names, t));
    let mut data = crate::run::tool_phase(tool.clone(), name, phase, arguments, error);
    let offered = tool.as_str().is_some_and(|n| rt.allowed.contains(n));
    if phase == "started" && !offered {
        data["offered"] = json!(false); // counted once per call, as a wrong call (RUN-445)
    }
    data
}

fn first_frame(request: &ModelRequest) -> Value {
    json!({"type": "user", "parent_tool_use_id": null,
        "message": {"role": "user", "content": content(request)}})
}

/// claude_sdk.py `start`.
pub async fn start(
    rt: &ClaudeRuntime,
    task: &Task,
    request: &ModelRequest,
    run_token: &str,
) -> Result<Started, RuntimeError> {
    let fresh_id = format!("run-{}", (rt.host.token_hex)(6));
    let deadline = rt
        .limit_s
        .map(|s| Instant::now() + Duration::from_secs_f64(s.max(0.0)));
    let mut steps = Steps::new(rt.now());
    let mut timer = CallTimer::new(rt.now(), "runtime");
    let token_file = if rt.mode == Mode::Worker || !run_token.is_empty() {
        Some(write_token_file(&rt.host.temp_root, run_token)?)
    } else {
        None
    };
    // T-1349: a start dropped part way leaves no run token or relay registration behind (its program goes with the
    // dropped `Client`)
    let ids = Arc::new(Mutex::new(vec![fresh_id.clone()]));
    let mut abandoned = Abandoned {
        proxy: Some(rt.proxy.clone()),
        run_ids: ids.clone(),
        token: token_file.clone(),
    };
    let typed = match &rt.shape {
        Some(_) if rt.stated_only || rt.refusals.refused(&rt.format_key) => "stated",
        Some(_) => "strict",
        None => "",
    }
    .to_string();
    let mut client: Option<Arc<Client>> = None;
    let mut run_id = fresh_id.clone();
    let mut fact = None;
    let tail = tail_after_marker(request);
    let body = async {
        // the call's settings are checked before anything starts, as today (a spare or a fresh start then)
        rt.options_with(
            String::new(),
            token_file.as_deref(),
            typed == "stated",
            tail,
        )?;
        steps.mark("options");
        let inner = async {
            let begun = begin(
                rt,
                &fresh_id,
                token_file.as_deref(),
                typed == "stated",
                tail,
                &ids,
            )
            .await?;
            let c = Arc::new(begun.client);
            client = Some(c.clone());
            run_id = begun.run_id;
            fact = begun.fact;
            steps.mark(if begun.spare { "spare" } else { "connect" });
            timer.begin();
            c.query(vec![first_frame(&rt.request_as_sent(request, &typed))])
                .await?;
            steps.mark("query");
            Ok::<(), RuntimeError>(())
        };
        match deadline {
            Some(d) => match tokio::time::timeout_at(d, inner).await {
                Ok(r) => r,
                Err(_) => Err(RuntimeError::Raised(Raised::timeout())),
            },
            None => inner.await,
        }
    };
    let result = body.await;
    abandoned.proxy = None;
    if let Err(e) = result {
        if let Some(c) = &client {
            c.disconnect().await;
        }
        for id in ids.lock().unwrap_or_else(|e| e.into_inner()).iter() {
            rt.proxy.forget(id);
        }
        remove_token(token_file.as_ref());
        return Err(e);
    }
    if rt.spare {
        // ORCH-781: after each front-door start, one started ahead for the next message
        spare::refill(rt, crate::ready::trigger::AFTER_MESSAGE);
    }
    let mut state = Map::new();
    state.insert("start_steps".into(), Value::Object(steps.steps.clone()));
    state.insert("typed".into(), json!(typed));
    if let Some(t) = &token_file {
        state.insert("token_file".into(), json!(t.to_string_lossy()));
    }
    if let Some(f) = fact {
        state.insert("spare".into(), f);
    }
    let run = Arc::new(ClaudeRun {
        rt: rt.clone(),
        id: run_id.clone(),
        request: request.clone(),
        deadline,
        st: Mutex::new(State {
            client,
            checked_auth: false,
            token_file,
            timer,
            typed,
            closed: false,
            pending_updates: BTreeSet::new(),
            emitted: false,
            structured: None,
            account: String::new(),
            blocks: Vec::new(),
            cost_so_far: 0.0,
            follow_up: String::new(),
            plain_calls: 0,
            restart: false,
            remembered: false,
            repaired: false,
            unreported: tally::Tally::default(),
            unreported_steps: steps::Steps::default(),
            cancelled: false,
        }),
        input_lock: tokio::sync::Mutex::new(()),
    });
    let handle = RunHandle {
        id: run_id,
        runtime: "claude".into(),
        task_id: task.id.clone(),
        state,
    };
    let control: Arc<ClaudeRun> = run.clone();
    let events = EventStream::spawn(move |y| events_body(run, y));
    Ok(Started {
        handle,
        events,
        control,
    })
}

enum Exit {
    Closed,
    Fail(RuntimeError),
}

impl From<Closed> for Exit {
    fn from(_: Closed) -> Self {
        Exit::Closed
    }
}

impl From<RuntimeError> for Exit {
    fn from(e: RuntimeError) -> Self {
        Exit::Fail(e)
    }
}

impl From<Raised> for Exit {
    fn from(e: Raised) -> Self {
        Exit::Fail(RuntimeError::Raised(e))
    }
}

/// claude_sdk.py `events`: the turn's events, once more in a fresh Claude Code after a refused typed format.
async fn events_body(run: Arc<ClaudeRun>, mut y: Yielder) -> Result<(), RuntimeError> {
    {
        let st = run.lock();
        if st.client.is_none() || st.closed {
            return Ok(());
        }
    }
    let main = async {
        loop {
            let client = match run.client() {
                Some(c) => c,
                None => return Ok(()),
            };
            inner_events(&run, &client, &mut y).await?;
            let again = std::mem::take(&mut run.lock().restart);
            if !again {
                return Ok(());
            }
            run.restart().await?;
        }
    };
    let out: Result<(), Exit> = match run.deadline {
        Some(d) => match tokio::time::timeout_at(d, main).await {
            Ok(r) => r,
            Err(_) => Err(Exit::Fail(RuntimeError::Raised(Raised::timeout()))),
        },
        None => main.await,
    };
    let result = match out {
        Ok(()) | Err(Exit::Closed) => Ok(()),
        Err(Exit::Fail(RuntimeError::Raised(r))) if r.class == "TimeoutError" => {
            let _ = y
                .emit(event(
                    K::Error,
                    json!({"message": "Claude runtime timed out"}),
                ))
                .await;
            Ok(())
        }
        Err(Exit::Fail(e)) => Err(e),
    };
    run.lock().closed = true;
    result
}

/// claude_sdk.py `_events`.
async fn inner_events(run: &Arc<ClaudeRun>, client: &Client, y: &mut Yielder) -> Result<(), Exit> {
    let rt = &run.rt;
    let mut structured_blocks: BTreeSet<String> = BTreeSet::new();
    let typed = run.lock().typed.clone();
    // RUN-480: a plain-mode run's text blocks in the message being streamed, and its calls not yet answered (by
    // tool_use id: the name Claude Code sent and the arguments once known)
    let plain = rt.plain();
    let mut text_blocks: BTreeSet<String> = BTreeSet::new();
    let mut open: BTreeMap<String, (Value, Value)> = BTreeMap::new();
    loop {
        let raw = match client.next_raw().await {
            None => return Ok(()),
            // a plain-mode run FERB cancelled ends quietly: nothing after the cancel is an error
            Some(_) if plain && run.lock().cancelled => return Ok(()),
            Some(Err(e)) => return Err(Exit::Fail(e)),
            Some(Ok(v)) => v,
        };
        let m = transport::parse_message(&raw)?;
        if matches!(m, Message::Stream { .. } | Message::Assistant { .. }) {
            run.lock().timer.output();
        }
        match m {
            Message::User { blocks, uuid } => {
                if blocks
                    .as_ref()
                    .is_some_and(|b| b.iter().any(|b| matches!(b, Block::ToolResult { .. })))
                {
                    run.lock().timer.handed_back();
                    if plain {
                        // the results Claude Code handed back (`--replay-user-messages`): each call completed
                        for b in blocks.iter().flatten() {
                            let Block::ToolResult {
                                tool_use_id,
                                is_error,
                            } = b
                            else {
                                continue;
                            };
                            let id = ferb_py::value::py_str(tool_use_id);
                            if let Some((tool, arguments)) = open.remove(&id) {
                                let data =
                                    plain_tool(rt, &tool, "completed", arguments, Some(*is_error));
                                y.emit(event(K::ToolCall, data)).await?;
                            }
                        }
                    } else {
                        y.emit(event(K::Progress, json!({}))).await?;
                    }
                }
                if let Value::String(id) = &uuid {
                    run.lock().pending_updates.remove(id);
                }
                continue;
            }
            Message::System { subtype, data } => {
                if subtype.as_str() == Some("init") {
                    let source = data.get("apiKeySource").cloned().unwrap_or(json!("none"));
                    if source.as_str() != Some("none") {
                        run.cancel().await;
                        let shown = match &source {
                            Value::String(s) => repr_str(s),
                            other => crate::pyjson::py_repr(other),
                        };
                        y.emit(event(
                            K::Violation,
                            json!({"auth": format!(
                            "API key source {shown}; only the subscription login is allowed")}),
                        ))
                        .await?;
                        return Ok(());
                    }
                    run.lock().checked_auth = true;
                }
                // decision: RUN-487 — Claude Code compacted the conversation itself (its compact_boundary): reported
                // as Codex's own compaction is, so the run's next looks go whole (ORCH-753)
                if subtype.as_str() == Some("compact_boundary") {
                    let meta = data.get("compact_metadata").cloned().unwrap_or(Value::Null);
                    y.emit(event(
                        K::Compacted,
                        json!({"by": "claude", "trigger": meta.get("trigger").cloned().unwrap_or(Value::Null),
                               "context_tokens_before": meta.get("pre_tokens").cloned().unwrap_or(Value::Null)}),
                    ))
                    .await?;
                }
            }
            Message::Stream {
                event: ev,
                parent_tool_use_id,
            } => {
                if !run.lock().checked_auth || !parent_tool_use_id.is_null() {
                    continue;
                }
                let get = |k: &str| -> Result<Option<Value>, Raised> {
                    Ok(crate::pyjson::get(&ev, k)?.cloned())
                };
                let kind = get("type")?;
                let index_key = |v: Option<Value>| -> Result<String, Raised> {
                    match v {
                        Some(Value::Array(_)) | Some(Value::Object(_)) => {
                            Err(Raised::new("TypeError", "unhashable type"))
                        }
                        Some(v) => Ok(ferb_py::json::dumps(&normalize_number(&v))),
                        None => Ok("null".into()),
                    }
                };
                if plain {
                    let started_call = kind.as_ref().and_then(Value::as_str)
                        == Some("content_block_start")
                        && ev
                            .get("content_block")
                            .and_then(|b| b.get("type"))
                            .and_then(Value::as_str)
                            == Some("tool_use");
                    if started_call {
                        run.lock().plain_calls += 1;
                    }
                    if let Some(()) = plain_stream(rt, &ev, &mut text_blocks, &mut open, y).await? {
                        continue;
                    }
                }
                match kind.as_ref().and_then(Value::as_str) {
                    Some("message_start") => structured_blocks.clear(),
                    Some("content_block_start") => {
                        let block = match get("content_block")? {
                            Some(b) if ferb_py::value::truthy(&b) => b,
                            _ => json!({}),
                        };
                        let btype = crate::pyjson::get(&block, "type")?.cloned();
                        let name = crate::pyjson::get(&block, "name")?.cloned();
                        let is_answer = (btype.as_ref().and_then(Value::as_str)
                            == Some("tool_use")
                            && name.as_ref().and_then(Value::as_str) == Some(STRUCTURED_OUTPUT))
                            || (btype.as_ref().and_then(Value::as_str) == Some("text")
                                && typed.starts_with("stated"));
                        if is_answer {
                            let index = ev
                                .get("index")
                                .cloned()
                                .ok_or_else(|| Raised::key_error("index"))?;
                            structured_blocks.insert(index_key(Some(index))?);
                        }
                    }
                    Some("content_block_delta")
                        if structured_blocks.contains(&index_key(get("index")?)?) =>
                    {
                        let delta = match get("delta")? {
                            Some(d) if ferb_py::value::truthy(&d) => d,
                            _ => json!({}),
                        };
                        let dtype = crate::pyjson::get(&delta, "type")?.cloned();
                        let piece = match dtype.as_ref().and_then(Value::as_str) {
                            Some("input_json_delta") => {
                                crate::pyjson::get(&delta, "partial_json")?.cloned()
                            }
                            Some("text_delta") => crate::pyjson::get(&delta, "text")?.cloned(),
                            _ => None,
                        };
                        if let Some(p) = piece.filter(ferb_py::value::truthy) {
                            run.lock().emitted = true;
                            y.emit(event(K::TextDelta, json!({"text": p}))).await?;
                            continue;
                        }
                    }
                    Some("content_block_stop") => {
                        structured_blocks.remove(&index_key(get("index")?)?);
                    }
                    _ => {}
                }
                y.emit(event(K::Progress, json!({}))).await?;
            }
            Message::Assistant { blocks, error } => {
                let account = account_error(&match &error {
                    Value::Null => String::new(),
                    v if !ferb_py::value::truthy(v) => String::new(),
                    v => ferb_py::value::py_str(v),
                });
                if !account.is_empty() {
                    run.lock().account = account.into();
                }
                for b in blocks {
                    run.lock().blocks.push(b.kind().into());
                    match b {
                        Block::ToolUse { id, name, input } if plain => {
                            // RUN-480: started when the stream showed it (else now), completed from its result
                            run.lock().emitted = true;
                            let id = ferb_py::value::py_str(&id);
                            if !open.contains_key(&id) {
                                let data = plain_tool(rt, &name, "started", input.clone(), None);
                                y.emit(event(K::ToolCall, data)).await?;
                            }
                            open.insert(id, (name, input));
                        }
                        Block::ToolUse { name, input, .. } => {
                            run.lock().emitted = true;
                            if name.as_str() == Some(STRUCTURED_OUTPUT) {
                                run.lock().structured = Some(input);
                            } else {
                                let offered = name.as_str().is_some_and(|n| rt.allowed.contains(n));
                                let mut data = json!({"tool": name, "arguments": input});
                                if !offered {
                                    data["offered"] = json!(false);
                                }
                                y.emit(event(K::ToolCall, data)).await?;
                            }
                        }
                        Block::Text(text) if !text.is_empty() => {
                            run.lock().emitted = true;
                            y.emit(event(K::Message, json!({"text": text}))).await?;
                        }
                        _ => {}
                    }
                }
            }
            Message::Result(m) => {
                if result_message(run, client, &m, y).await? {
                    return Ok(());
                }
            }
            Message::Other => {}
        }
    }
}

/// RUN-480: a plain-mode run's stream event: its answer text as written, a call as soon as it starts. `Some` when
/// the event was told on (nothing more to do), `None` to treat it as any run would.
async fn plain_stream(
    rt: &ClaudeRuntime,
    ev: &Value,
    text_blocks: &mut BTreeSet<String>,
    open: &mut BTreeMap<String, (Value, Value)>,
    y: &mut Yielder,
) -> Result<Option<()>, Exit> {
    let get = |v: &Value, k: &str| -> Result<Option<Value>, Raised> {
        Ok(crate::pyjson::get(v, k)?.cloned())
    };
    let index = || -> String {
        ev.get("index")
            .map(|i| ferb_py::json::dumps(&normalize_number(i)))
            .unwrap_or_else(|| "null".into())
    };
    match get(ev, "type")?.as_ref().and_then(Value::as_str) {
        Some("message_start") => text_blocks.clear(),
        Some("content_block_start") => {
            let block = match get(ev, "content_block")? {
                Some(b) if ferb_py::value::truthy(&b) => b,
                _ => json!({}),
            };
            match get(&block, "type")?.as_ref().and_then(Value::as_str) {
                Some("text") => {
                    text_blocks.insert(index());
                    if let Some(Value::String(t)) = get(&block, "text")? {
                        if !t.is_empty() {
                            y.emit(event(K::TextDelta, json!({"text": t}))).await?;
                            return Ok(Some(()));
                        }
                    }
                }
                Some("tool_use") => {
                    let id = ferb_py::value::py_str(&get(&block, "id")?.unwrap_or(Value::Null));
                    let name = get(&block, "name")?.unwrap_or(Value::Null);
                    if let std::collections::btree_map::Entry::Vacant(slot) = open.entry(id) {
                        let data = plain_tool(rt, &name, "started", Value::Null, None);
                        slot.insert((name, Value::Null));
                        y.emit(event(K::ToolCall, data)).await?;
                        return Ok(Some(()));
                    }
                }
                _ => {}
            }
        }
        Some("content_block_delta") if text_blocks.contains(&index()) => {
            let delta = match get(ev, "delta")? {
                Some(d) if ferb_py::value::truthy(&d) => d,
                _ => json!({}),
            };
            if get(&delta, "type")?.as_ref().and_then(Value::as_str) == Some("text_delta") {
                if let Some(Value::String(t)) = get(&delta, "text")? {
                    if !t.is_empty() {
                        y.emit(event(K::TextDelta, json!({"text": t}))).await?;
                        return Ok(Some(()));
                    }
                }
            }
        }
        Some("content_block_stop") => {
            text_blocks.remove(&index());
        }
        _ => {}
    }
    Ok(None)
}

fn normalize_number(v: &Value) -> Value {
    match v {
        Value::Number(n) if n.is_f64() => match n.as_f64() {
            Some(f) if f.fract() == 0.0 => json!(f as i64),
            _ => v.clone(),
        },
        Value::Bool(b) => json!(i64::from(*b)),
        other => other.clone(),
    }
}

fn opt(m: &Value, key: &str) -> Value {
    m.get(key).cloned().unwrap_or(Value::Null)
}

/// One ResultMessage; true when the run's events end here.
async fn result_message(
    run: &Arc<ClaudeRun>,
    client: &Client,
    m: &Value,
    y: &mut Yielder,
) -> Result<bool, Exit> {
    let rt = &run.rt;
    let typed = run.lock().typed.clone();
    let is_error = opt(m, "is_error");
    let is_error = ferb_py::value::truthy(&is_error);
    let result_text = match opt(m, "result") {
        Value::String(s) => s,
        Value::Null => String::new(),
        other => ferb_py::value::py_str(&other),
    };
    let subtype = ferb_py::value::py_str(&opt(m, "subtype"));
    // total_cost_usd is cumulative across one session's turns; usage is per turn
    let mut cost = match opt(m, "total_cost_usd") {
        Value::Null => None,
        v => v.as_f64(),
    };
    if let Some(c) = cost {
        let mut st = run.lock();
        let so_far = st.cost_so_far;
        st.cost_so_far = c;
        cost = Some((c - so_far).max(0.0));
    }
    let structured_output = opt(m, "structured_output");
    let empty = {
        let st = run.lock();
        !is_error
            && st.pending_updates.is_empty()
            && structured_output.is_null()
            && st.structured.is_none()
            && ferb_py::value::strip(&result_text).is_empty()
    };
    let mut follow = String::new();
    {
        let mut st = run.lock();
        if st.follow_up == "asked" && st.pending_updates.is_empty() {
            follow = if empty || is_error { "failed" } else { "fixed" }.into();
            st.follow_up = "done".into();
        } else if empty && st.follow_up.is_empty() && !(rt.plain() && st.plain_calls > 0) {
            // decision: RUN-484 — a plain-mode run that called tools and then ended with no text is not followed up:
            // its calls were its answer (the worker reads the end as normal when the gateway accepted one)
            follow = "asked".into();
        }
    }
    let usage_raw = match opt(m, "usage") {
        Value::Object(u) => u,
        Value::Null => Map::new(),
        v if !ferb_py::value::truthy(&v) => Map::new(),
        other => {
            return Err(Exit::Fail(RuntimeError::Raised(Raised::new(
                "TypeError",
                format!("'{}' object is not iterable", crate::error::py_type(&other)),
            ))))
        }
    };
    let usage = crate::usage::from_anthropic(
        rt.model.as_deref().unwrap_or("claude"),
        &usage_raw,
        "subscription",
        cost,
        &(rt.host.today)(),
    )?;
    let mut data = usage.as_dict();
    data.insert("timing".into(), Value::Object(run.lock().timer.done()));
    if !typed.is_empty() {
        data.insert("typed".into(), json!(typed));
    }
    if !empty {
        if let Some(mark) = repair_mark(run, m, &typed, is_error) {
            data.insert("repair".into(), json!(mark));
        }
    }
    let stop = match opt(m, "stop_reason") {
        v if ferb_py::value::truthy(&v) => ferb_py::value::py_str(&v),
        _ => {
            let s = opt(m, "subtype");
            if ferb_py::value::truthy(&s) {
                ferb_py::value::py_str(&s)
            } else {
                String::new()
            }
        }
    };
    data.insert("stop".into(), json!(stop));
    data.insert(
        "blocks".into(),
        json!(std::mem::take(&mut run.lock().blocks)),
    );
    if !follow.is_empty() {
        data.insert("follow_up".into(), json!(follow));
    }
    // RUN-477: the relay's count of this turn's model requests (Claude Code reports one total per turn)
    if let Some(t) = rt.proxy.take_usage(&run.id) {
        data.insert("requests".into(), json!(t.requests));
    }
    // T-1338: what each of those requests called and got back, by name and error flag only
    if let Some(s) = rt.proxy.take_steps(&run.id) {
        s.insert_into(&mut data);
    }
    for made in rt.proxy.compactions(&run.id) {
        y.emit(event(K::Compacted, made.as_event())).await?;
    }
    for _ in 0..rt.proxy.history_refusals(&run.id) {
        y.emit(event(K::Compacted, history_refused_event())).await?;
    }
    y.emit(event(K::Usage, Value::Object(data))).await?;
    if is_error {
        let emitted = run.lock().emitted;
        let status_400 = opt(m, "api_error_status").as_i64() == Some(400);
        if typed == "strict" && status_400 && !emitted && subtype != STRUCTURED_RETRIES {
            run.lock().restart = true; // RUN-427: once more without the typed format
            return Ok(true);
        }
        run.lock().closed = true;
        let detail = if !result_text.is_empty() {
            result_text.clone()
        } else {
            // str(errors): "None" when absent, which is never empty
            let shown = match opt(m, "errors") {
                Value::Null => "None".to_string(),
                Value::String(s) => s,
                v @ (Value::Array(_) | Value::Object(_)) => crate::pyjson::py_repr(&v),
                v => ferb_py::value::py_str(&v),
            };
            if !shown.is_empty() {
                shown
            } else {
                subtype.clone()
            }
        };
        let kind = if subtype == STRUCTURED_RETRIES {
            K::InvalidAnswer
        } else {
            K::Error
        };
        let mut data = json!({"message": detail});
        let account = run.lock().account.clone();
        if !account.is_empty() {
            data["account"] = json!(account);
        }
        y.emit(event(kind, data)).await?;
        return Ok(true);
    }
    let extra: Vec<String> = rt
        .proxy
        .seen(&run.id)
        .difference(&rt.allowed)
        .cloned()
        .collect();
    if !extra.is_empty() {
        run.cancel().await;
        y.emit(event(K::Violation, json!({"unexpected_tools": extra})))
            .await?;
        return Ok(true);
    }
    if !run.lock().pending_updates.is_empty() {
        // a late result from the previous input can't finish accepted corrections
        run.lock().structured = None;
        return Ok(false);
    }
    if empty {
        if follow == "asked" {
            run.lock().follow_up = "asked".into();
            steer_inner(run, client, FOLLOW_UP).await?;
            return Ok(false);
        }
        run.lock().closed = true;
        y.emit(event(
            K::Error,
            json!({"message": "claude: the model ended without an answer twice", "empty": true}),
        ))
        .await?;
        return Ok(true);
    }
    let structured = if !structured_output.is_null() {
        Some(structured_output)
    } else {
        run.lock().structured.clone()
    };
    let mut text = result_text.clone();
    if let Some(s) = &structured {
        let value = rt.shape.as_ref().map_or(s.clone(), |sh| sh.value_json(s));
        text = ferb_py::json::dumps(&value);
    } else if let Some(sh) = &rt.shape {
        text = sh.answer_text(&if typed.starts_with("stated") {
            unfenced(&text)
        } else {
            text.clone()
        });
    }
    if typed == "stated_after_refusal" && !run.lock().remembered {
        run.lock().remembered = true;
        rt.refusals.remember(&rt.format_key);
    }
    if typed.starts_with("stated") && !run.lock().repaired {
        if let Some(schema) = &rt.output_schema {
            if let Err(e) = rt.forms.check_final(&text, schema) {
                run.lock().repaired = true;
                steer_inner(run, client, &repair_note(&e)).await?;
                return Ok(false);
            }
        }
    }
    run.lock().closed = true;
    let seen: Vec<String> = rt.proxy.seen(&run.id).into_iter().collect();
    y.emit(event(K::Final, json!({"text": text, "tools_seen": seen})))
        .await?;
    Ok(true)
}

/// `continue_` from inside the run's own events (FOLLOW_UP, a repair note).
async fn steer_inner(run: &Arc<ClaudeRun>, _client: &Client, message: &str) -> Result<(), Exit> {
    run.steer(message).await.map_err(Exit::Fail)
}

/// claude_sdk.py `_repair_mark` (RUN-440).
fn repair_mark(run: &ClaudeRun, m: &Value, typed: &str, is_error: bool) -> Option<&'static str> {
    if !typed.starts_with("stated") || is_error || !run.lock().pending_updates.is_empty() {
        return None;
    }
    let rt = &run.rt;
    let structured = match opt(m, "structured_output") {
        Value::Null => run.lock().structured.clone(),
        v => Some(v),
    };
    let text = match structured {
        Some(s) => {
            ferb_py::json::dumps(&rt.shape.as_ref().map_or(s.clone(), |sh| sh.value_json(&s)))
        }
        None => {
            let t = match opt(m, "result") {
                Value::String(s) => s,
                _ => String::new(),
            };
            match &rt.shape {
                Some(sh) => sh.answer_text(&unfenced(&t)),
                None => t,
            }
        }
    };
    let fits = rt
        .output_schema
        .as_ref()
        .is_none_or(|schema| rt.forms.check_final(&text, schema).is_ok());
    if run.lock().repaired {
        return Some(if fits { "fixed" } else { "failed" });
    }
    if fits {
        None
    } else {
        Some("asked")
    }
}

/// RUN-478: the run's edited history was refused and went again unedited; FERB stops editing it. Recorded as the
/// relay's compaction events are (a `model.compacted` span, `by` FERB), and journaled with its owner-facing line.
pub fn history_refused_event() -> Value {
    json!({"by": "ferb", "stopped": "history_refused", "said": tally::HISTORY_REFUSED_LINE})
}

impl ClaudeRun {
    /// RUN-477: the relay's count of model requests no result frame reported: one record for the rest of the run.
    fn unreported(&self) -> Vec<Map<String, Value>> {
        let mut t = std::mem::take(&mut self.lock().unreported);
        if let Some(more) = self.rt.proxy.take_usage(&self.id) {
            t.add(&more);
        }
        let mut s = std::mem::take(&mut self.lock().unreported_steps);
        if let Some(more) = self.rt.proxy.take_steps(&self.id) {
            s.add(more);
        }
        if t.is_empty() {
            return Vec::new();
        }
        let model = match self.rt.model.as_deref() {
            Some(m) if !m.is_empty() => m.to_string(),
            _ if !t.model.is_empty() => t.model.clone(),
            _ => "claude".to_string(),
        };
        let Ok(usage) = crate::usage::from_anthropic(
            &model,
            &t.as_anthropic(),
            "subscription",
            None,
            &(self.rt.host.today)(),
        ) else {
            return Vec::new();
        };
        let mut data = usage.as_dict();
        data.insert("requests".into(), json!(t.requests));
        s.insert_into(&mut data);
        data.insert("recorded_at_end".into(), json!(true));
        vec![data]
    }
}

impl RunControl for ClaudeRun {
    fn steer<'a>(
        &'a self,
        message: &'a str,
    ) -> ferb_core::interfaces::BoxFuture<'a, Result<(), RuntimeError>> {
        Box::pin(ClaudeRun::steer(self, message))
    }

    fn cancel(&self) -> ferb_core::interfaces::BoxFuture<'_, ()> {
        Box::pin(ClaudeRun::cancel(self))
    }

    fn unreported_usage(&self) -> Vec<Map<String, Value>> {
        self.unreported()
    }

    fn context_tokens(&self) -> Option<i64> {
        self.rt.proxy.context_tokens(&self.id)
    }
}

impl crate::run::Adapter for ClaudeRuntime {
    fn name(&self) -> &str {
        "claude"
    }

    fn start<'a>(
        &'a self,
        task: &'a Task,
        request: &'a ModelRequest,
        run_token: &'a str,
    ) -> ferb_core::interfaces::BoxFuture<'a, Result<Started, RuntimeError>> {
        Box::pin(start(self, task, request, run_token))
    }

    /// ORCH-781: a Claude Code started ahead for the front door's next message (only a call that takes spares, with a
    /// run token). No model call.
    fn prepare(&self, with_token: bool, trigger: &str) {
        if with_token {
            spare::refill(self, crate::ready::trigger::known(trigger));
        }
    }
}
