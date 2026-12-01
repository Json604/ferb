//! The runtime factory (`ferb/runtimes/catalog.py` RuntimeDeps, `areas/runtimes.py` `_make_runtime`): FERB's
//! runtime table's adapters (Codex, Claude through the `claude` program, the three APIs) built for one call, with
//! the daemon's tool bridge, redactor and keys, and the glue from those adapters to ferb-worker's `ModelRuntime`.
//!
//! The MCP tool bridge a model program starts is this program again (`ferbd mcp`), as Python re-enters its host
//! through `sys.executable -I -m ferb.cli.mcp` ([`mcp_shim_command`]).

use std::collections::BTreeMap;
use std::path::{Path, PathBuf};
use std::sync::Arc;

use ferb_core::errors::FerbError;
use ferb_core::interfaces::BoxFuture;
use ferb_daemon::areas_b::runtimes::{Build, Built, Factory, Programs};
use ferb_gateway::gateway::Gateway;
use ferb_identity::Secret;
use ferb_runtimes::error::RuntimeError;
use ferb_runtimes::forms::Refusals;
use ferb_sanitize::redact::Redactor;
use serde_json::Value;

/// How a model program starts FERB's tool bridge: this program by its real path (main.c's `sys.executable`), `mcp`
/// (`mcp_shim_command`). Inside FERB.app that is the agent, whose `mcp` mode crate::host allows.
pub fn mcp_shim_command() -> Vec<String> {
    let exe = crate::host::real_exe().unwrap_or_else(|| PathBuf::from("ferbd"));
    vec![exe.to_string_lossy().into_owned(), "mcp".into()]
}

// ---------------------------------------------------------------------------------------------------------------
// the programs FERB runs for its runtimes
// ---------------------------------------------------------------------------------------------------------------

/// codex_exec.py `CODEX_VERSION`: the pinned Codex.
pub const CODEX_VERSION: &str = "0.166.0";

/// The pinned Claude Code inside a node folder (FERB.app's `Contents/Resources`): npm's platform package for this
/// Mac, as engine/packaging/package-lock.json pins it (scripts/build-app-rust.sh copies the same folder).
pub fn claude_bin(machine: &str) -> PathBuf {
    let package = match machine {
        "x86_64" => "claude-code-darwin-x64",
        _ => "claude-code-darwin-arm64",
    };
    PathBuf::from(format!("node/node_modules/@anthropic-ai/{package}/claude"))
}

/// What `claude --version` printed is the pinned Claude Code (`2.1.310 (Claude Code)`).
pub fn claude_version_ok(printed: &str) -> bool {
    printed.split_whitespace().next() == Some(ferb_runtimes::claude::transport::CLAUDE_CODE_VERSION)
}

/// The start-time check of the bundled Claude Code, once per process: `binary --version` in an empty environment
/// (it prints and writes nothing) must be the pinned version. The answer is kept for the daemon's life.
pub(crate) fn checked_claude(binary: &Path) -> Result<PathBuf, String> {
    static CHECKED: std::sync::OnceLock<Result<PathBuf, String>> = std::sync::OnceLock::new();
    CHECKED
        .get_or_init(|| {
            let out = std::process::Command::new(binary)
                .arg("--version")
                .env_clear()
                .env("PATH", crate::host::FIXED_PATH)
                .stdin(std::process::Stdio::null())
                .stderr(std::process::Stdio::null())
                .output()
                .map_err(|e| format!("FERB's pinned Claude Code didn't run: {e}"))?;
            let printed = String::from_utf8_lossy(&out.stdout).trim().to_string();
            if !out.status.success() || !claude_version_ok(&printed) {
                return Err(format!(
                    "Claude Code {printed} is not the pinned {}: download FERB again",
                    ferb_runtimes::claude::transport::CLAUDE_CODE_VERSION
                ));
            }
            Ok(binary.to_path_buf())
        })
        .clone()
}

/// `binary --version` names the pinned Codex.
pub async fn check_codex(binary: &Path) -> Result<(), FerbError> {
    let out = tokio::process::Command::new(binary)
        .arg("--version")
        .stdin(std::process::Stdio::null())
        .stderr(std::process::Stdio::null())
        .output()
        .await
        .map_err(|e| FerbError::Unsupported(format!("Codex didn't run: {e}")))?;
    let text = String::from_utf8_lossy(&out.stdout).into_owned();
    if text.split_whitespace().last() != Some(CODEX_VERSION) {
        return Err(FerbError::Unsupported(format!(
            "Codex {} is not the pinned {CODEX_VERSION}; rerun spike 1's tests before changing the pin",
            text.trim()
        )));
    }
    Ok(())
}

/// The Mac's programs for the runtimes (the pinned Codex, the pinned Claude Code).
pub struct MacPrograms {
    pub home: PathBuf,
    pub app_bundle: Option<PathBuf>,
}

fn machine() -> &'static str {
    if cfg!(target_arch = "x86_64") {
        "x86_64"
    } else {
        "arm64"
    }
}

impl Programs for MacPrograms {
    /// RUN-492: the user's own agy, where its installer puts it (the daemon's own HOME).
    fn agy_binary(&self) -> Option<PathBuf> {
        let environ: std::collections::BTreeMap<String, String> = std::env::vars().collect();
        ferb_runtimes::agy::find_binary(&environ)
    }
    fn codex_binary(&self) -> Result<PathBuf, FerbError> {
        // FERB.app carries its own node folder; a checkout's Codex is in FERB's home
        let repo = self
            .app_bundle
            .as_ref()
            .map(|a| a.join("Contents/Resources"));
        ferb_runtimes::codex::codex_binary(&self.home, repo.as_deref(), machine())
    }

    /// The pinned Claude Code (ENG-2: driven directly, no Python SDK). FERB.app's Rust build carries npm's platform
    /// package, locked in engine/packaging/package-lock.json and copied as Codex's is ([`claude_bin`]). The first time a
    /// daemon resolves it, its `--version` must name ferb-runtimes' CLAUDE_CODE_VERSION, or every Claude run is refused
    /// for the daemon's life ([`checked_claude`]).
    fn claude_cli(&self) -> Result<PathBuf, FerbError> {
        let found = self
            .app_bundle
            .as_ref()
            .map(|a| a.join("Contents/Resources").join(claude_bin(machine())))
            .filter(|p| p.is_file());
        let Some(found) = found else {
            return Err(FerbError::Unsupported(
                "FERB's pinned Claude Code isn't part of this build".into(),
            ));
        };
        checked_claude(&found).map_err(FerbError::Unsupported)
    }

    fn bundled_catalog(&self) {
        if let Ok(binary) = self.codex_binary() {
            let environ: BTreeMap<String, String> = std::env::vars().collect();
            let _ = ferb_runtimes::codex::bundled_catalog(&self.home, &binary, &environ);
        }
    }

    fn prepare_codex<'a>(&'a self, binary: &'a Path) -> BoxFuture<'a, Result<(), FerbError>> {
        Box::pin(async move {
            self.check_codex_version(binary).await?;
            let home = self.home.clone();
            let _ = tokio::task::spawn_blocking(move || {
                ferb_runtimes::codex::write_locked_catalog(&home)
            })
            .await;
            Ok(())
        })
    }

    fn check_codex_version<'a>(&'a self, binary: &'a Path) -> BoxFuture<'a, Result<(), FerbError>> {
        Box::pin(check_codex(binary))
    }

    fn claude_pin_status(&self) -> String {
        match self.claude_cli() {
            Ok(p) => format!("Claude Code at {}", p.display()),
            Err(e) => format!("problem: {e}"),
        }
    }
}

// ---------------------------------------------------------------------------------------------------------------
// the answer forms (schema_shape.py, ported in ferb-context) as the adapters ask for them
// ---------------------------------------------------------------------------------------------------------------

// ---------------------------------------------------------------------------------------------------------------
// the factory
// ---------------------------------------------------------------------------------------------------------------

/// The gateway in-process, as the API loop's tool bridge (`ferb/runtimes/api.py` `GatewayBridge`).
pub struct GatewayBridge {
    pub gateway: Arc<Gateway>,
    pub tokens: Arc<ferb_rpc::RunTokens>,
    pub tools: crate::compose::tools::Parts,
}

impl ferb_runtimes::api::Bridge for GatewayBridge {
    fn tools(&self, run_token: &str) -> Vec<Value> {
        match self.tokens.validate(run_token) {
            Ok(grant) => crate::compose::rpc::tools_for(&self.gateway, &self.tools, &grant),
            Err(_) => Vec::new(),
        }
    }

    fn call<'a>(
        &'a self,
        run_token: &'a str,
        name: &'a str,
        arguments: &'a Value,
    ) -> BoxFuture<'a, Result<Value, FerbError>> {
        Box::pin(async move {
            let grant = self
                .tokens
                .validate(run_token)
                .map_err(|e| FerbError::Ferb(e.to_string()))?;
            let args = arguments.as_object().cloned().unwrap_or_default();
            let call = self.tools.call(
                self.gateway.clone(),
                grant,
                name.to_string(),
                args,
                // the model's tool bridge waits on its own run: no RPC caller can leave it
                crate::off::off("call.caller_left", Arc::new(|| false)),
            );
            match call.await {
                Ok(reply) => Ok(reply.to_json()),
                Err(e) => Err(FerbError::Ferb(format!("{e:?}"))),
            }
        })
    }
}

/// `RuntimeDeps`'s factories: an adapter for one [`Build`].
pub struct RealFactory {
    pub redactor: Arc<Redactor>,
    pub bridge: Arc<GatewayBridge>,
    pub keys: Arc<dyn Fn(String) -> BoxFuture<'static, Option<Secret>> + Send + Sync>,
    pub refusals: Arc<Refusals>,
    pub claude_cli: Option<PathBuf>,
    pub proxy: Option<Arc<dyn ferb_runtimes::claude::ToolProxy>>,
    /// ORCH-760's switch as the supervisor reads it (`Reads::fresh_run`): on, no request of any run is rewritten
    /// (RUN-486).
    pub fresh_run: bool,
    /// A trial daemon's endpoints and sign-in for every Codex and Claude run (ferb_runtimes::trial; only the
    /// stand-ins build gives one): None in FERB.app.
    pub trial: Option<Arc<ferb_runtimes::trial::Trial>>,
    /// A test daemon's switches (the net's size, RUN-470's rewriting kept off); FERB.app's are all None.
    pub switches: super::Switches,
    /// The Codex runs' once-per-daemon state, shared by every build (Python's module globals): the pinned version
    /// checked once per binary, the locked catalog, and the app-servers started ahead (RUN-494).
    pub codex_caches: Arc<ferb_runtimes::codex::Caches>,
}

/// What a Codex run of this daemon is lent: real programs, the temporary folder, the environment as it is now, and
/// the daemon's one [`ferb_runtimes::codex::Caches`].
// decision: RUN-494 — the version is checked once per binary per daemon, not once per build
pub fn codex_host(caches: &Arc<ferb_runtimes::codex::Caches>) -> ferb_runtimes::codex::Host {
    let mut host = ferb_runtimes::codex::Host::system();
    host.caches = caches.clone();
    host
}

impl RealFactory {
    fn net(&self, b: &Build) -> Option<i64> {
        net_with(b, &self.switches)
    }

    fn rewriting(&self) -> Option<ferb_runtimes::compact::Policy> {
        rewriting_with(self.fresh_run, &self.switches)
    }
}

/// The worker-mode net (RUN-485), or a test daemon's own size for it; a supervisor run none.
pub fn net_with(b: &Build, switches: &super::Switches) -> Option<i64> {
    compact_at(b).map(|n| switches.compact_at.unwrap_or(n))
}

/// RUN-470's policy (RUN-486: none once the fresh run is on), or none when a test daemon keeps it off.
pub fn rewriting_with(
    fresh_run: bool,
    switches: &super::Switches,
) -> Option<ferb_runtimes::compact::Policy> {
    match switches.rewriting {
        Some(false) => None,
        _ => compaction(fresh_run),
    }
}

/// RUN-468: how a tool loop's earlier screens and large reads are compacted, by the owner's numbers (RUN-471), in
/// Claude Code's relay and the API loop. Codex's requests are never rewritten.
// decision: RUN-486 — FERB's request rewriting is retired with the fresh run: none once the fresh run is on
pub fn compaction(fresh_run: bool) -> Option<ferb_runtimes::compact::Policy> {
    (!fresh_run).then_some(ferb_runtimes::compact::Policy::OWNERS)
}

/// RUN-485, RUN-487: the size at which a worker-mode run's runtime compacts its own conversation, from the limits the
/// worker's fresh run reads for the same build (`catalog::limits`, as `RealReads::make_runtime` gives the worker);
/// None for a supervisor run (unchanged: Codex's out of reach, RUN-402; Claude Code's own default) or unknown
/// limits (the worker refuses such a run before it starts).
pub fn compact_at(b: &Build) -> Option<i64> {
    if b.mode == "supervisor" {
        return None;
    }
    ferb_runtimes::catalog::limits(&b.name, Some(&b.model), &b.home)
        .ok()
        .map(|l| ferb_worker::fresh_run::net(&l))
}

/// The API loop's planner answer tool (api.py `_state_format`): a chat turn's call with an answer form, the planner's
/// or the task architect's. The front door's chat turn has no form, so no tool to hold one (its job is still the
/// planner's for its effort and limit, ferb-daemon runtimes::cache::job).
pub fn answer_tool(b: &Build) -> bool {
    b.planner && !b.schema.is_null()
}

impl Factory for RealFactory {
    /// RUN-494: the daemon's stop ends every program started ahead (Codex's app-servers, agy's and Claude Code's).
    fn shutdown(&self) -> BoxFuture<'_, ()> {
        Box::pin(self.codex_caches.close_all())
    }

    /// ORCH-781: the front door moved to `keep`: the other runtimes' ready programs end.
    fn retire(&self, keep: &str) -> BoxFuture<'_, ()> {
        let keep = keep.to_string();
        Box::pin(async move { self.codex_caches.end_except(&keep).await })
    }

    fn build(&self, b: &Build) -> Result<Built, RuntimeError> {
        let r = self.redactor.clone();
        let redact: ferb_runtimes::codex::Redact = Arc::new(move |s: &str| r.text(s));
        // Codex and Claude retry inside their own programs: nothing to read back (api.py:148-149, 237 has it only for
        // the API loop)
        let none = || -> Arc<dyn Fn() -> Vec<Value> + Send + Sync> {
            crate::off::off("runtime.retried", Arc::new(Vec::new))
        };
        let output_schema = (!b.schema.is_null()).then(|| b.schema.clone());
        match b.name.as_str() {
            "codex" => {
                let binary = b.codex_binary.clone().ok_or_else(|| {
                    RuntimeError::unsupported("FERB's pinned Codex isn't installed")
                })?;
                let mode = if b.mode == "supervisor" {
                    ferb_runtimes::codex::Mode::Supervisor
                } else {
                    ferb_runtimes::codex::Mode::Worker
                };
                let mut rt = ferb_runtimes::codex::CodexRuntime::new(
                    binary,
                    mode,
                    b.home.clone(),
                    &b.model,
                    &b.tool_names,
                    codex_host(&self.codex_caches),
                );
                rt.shim_cmd = Some(mcp_shim_command());
                rt.output_schema = output_schema;
                rt.timeout_s = b.limit_s;
                rt.redact = redact;
                rt.cache_role = b.cache_role.clone();
                rt.cache_scope = b.cache_scope.clone();
                // RUN-416, fixed: the daemon's hooks for a cached turn (catalog.py:229-230 set them; this factory
                // never did, so every cached planner turn put its stable parts in the developer role unchecked)
                if let Some(h) = &b.cache_hooks {
                    rt.cache_refusal = h.refusal.clone();
                    rt.on_cache_skipped = Some(h.skipped.clone());
                    rt.on_cache_fallback = Some(h.fallback.clone());
                }
                rt.effort = b.effort.clone();
                rt.compact_at = self.net(b);
                rt.trial = self.trial.clone();
                rt.spare = ferb_daemon::areas_b::runtimes::takes_spares(b);
                // decision: ORCH-781 — the owner's warm-up trial, for the spares this call leaves
                rt.warm_up = rt.spare && b.warm_up;
                Ok(Built {
                    adapter: Arc::new(rt),
                    retried: none(),
                })
            }
            // RUN-492 (owner): the user's own agy over ACP, its built-in tools off, FERB's tools only through the bridge
            "agy" => {
                let host = codex_host(&self.codex_caches);
                let binary = ferb_runtimes::agy::find_binary(&host.environ).ok_or_else(|| {
                    RuntimeError::unsupported(
                        "agy isn't installed: install Google's Antigravity CLI and sign in with agy",
                    )
                })?;
                let mode = if b.mode == "supervisor" {
                    ferb_runtimes::codex::Mode::Supervisor
                } else {
                    ferb_runtimes::codex::Mode::Worker
                };
                let mut rt = ferb_runtimes::agy::AgyRuntime::new(
                    binary,
                    mode,
                    b.home.clone(),
                    &b.model,
                    &b.tool_names,
                    host,
                );
                rt.shim_cmd = Some(mcp_shim_command());
                rt.output_schema = output_schema;
                rt.timeout_s = b.limit_s;
                rt.redact = redact;
                rt.effort = b.effort.clone();
                // ORCH-764: agy's slow start (about 7-9 s) is what a program started ahead saves most, as the owner
                // said agy would come under the Codex spare's method
                rt.spare = ferb_daemon::areas_b::runtimes::takes_spares(b);
                Ok(Built {
                    adapter: Arc::new(rt),
                    retried: none(),
                })
            }
            "claude" => {
                let proxy = self.proxy.clone().ok_or_else(|| {
                    RuntimeError::unsupported("the Claude runtime's tool-list relay isn't running")
                })?;
                let mode = if b.mode == "supervisor" {
                    ferb_runtimes::claude::Mode::Supervisor
                } else {
                    ferb_runtimes::claude::Mode::Worker
                };
                let mut rt = ferb_runtimes::claude::ClaudeRuntime::new(
                    mode,
                    proxy,
                    b.home.clone(),
                    &b.tool_names,
                    output_schema,
                    (!b.model.is_empty()).then(|| b.model.clone()),
                    Arc::new(ferb_runtimes::forms::ContextForms),
                    self.refusals.clone(),
                    ferb_runtimes::claude::Host::system(),
                );
                rt.shim_cmd = Some(mcp_shim_command());
                rt.effort = b.effort.clone();
                rt.limit_s = b.limit_s;
                rt.cli = self.claude_cli.clone();
                rt.compaction = self.rewriting();
                rt.compact_at = self.net(b);
                rt.trial = self.trial.clone();
                // decision: ORCH-781 — the front door's Claude Code started ahead, its tool server given at the take
                rt.spare = ferb_daemon::areas_b::runtimes::takes_spares(b);
                rt.spares = self.codex_caches.claude_spares.clone();
                rt.ready = self.codex_caches.ready.clone();
                Ok(Built {
                    adapter: Arc::new(rt),
                    retried: none(),
                })
            }
            provider => {
                let model = (!b.model.is_empty()).then_some(b.model.as_str());
                let p: Arc<dyn ferb_runtimes::api::Provider> = match provider {
                    "anthropic" => {
                        Arc::new(ferb_runtimes::api::anthropic::AnthropicProvider::new(model))
                    }
                    "openai" => Arc::new(ferb_runtimes::api::openai::OpenAIProvider::new(model)),
                    "google" => Arc::new(ferb_runtimes::api::google::GoogleProvider::new(model)),
                    other => {
                        return Err(RuntimeError::unsupported(format!(
                            "no adapter for runtime {other}"
                        )))
                    }
                };
                let mut rt = ferb_runtimes::api::ApiRuntime::new(
                    p,
                    b.mode == "supervisor",
                    &b.role,
                    &b.tool_names,
                    output_schema,
                    Some(self.bridge.clone() as Arc<dyn ferb_runtimes::api::Bridge>),
                    self.keys.clone(),
                    Arc::new(ferb_runtimes::forms::ContextForms),
                    self.refusals.clone(),
                )
                .map_err(|e| RuntimeError::unsupported(e.0))?;
                rt.effort = b.effort.clone();
                rt.limit_s = b.limit_s;
                rt.planner = answer_tool(b);
                // journal 24: the daemon runs its redactor on a provider's words too (rule 7)
                rt.redact = Some(redact);
                // the API loop has no compaction of its own: past the fresh run, a provider's window refusal ends the
                // attempt as an overflow (RUN-487)
                rt.compaction = self.rewriting();
                let retried = rt.retried.clone();
                Ok(Built {
                    adapter: Arc::new(rt),
                    retried: Arc::new(move || {
                        retried.lock().map(|v| v.clone()).unwrap_or_default()
                    }),
                })
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn build(name: &str, model: &str, mode: &str) -> Build {
        Build {
            home: PathBuf::from("/tmp/ferb-home-not-read"),
            name: name.into(),
            role: "worker".into(),
            mode: mode.into(),
            tool_names: vec![],
            schema: Value::Null,
            model: model.into(),
            effort: None,
            planner: false,
            limit_s: None,
            codex_binary: None,
            cache_role: None,
            cache_scope: String::new(),
            cache_hooks: None,
            warm_up: false,
        }
    }

    // decision: RUN-485
    #[test]
    fn a_worker_runs_net_is_245k_or_90_percent_of_its_models_window_and_a_supervisor_run_has_none()
    {
        // 1M windows (Claude Code's and the API loop's Claude models)
        assert_eq!(
            compact_at(&build("claude", "opus", "worker")),
            Some(245_000)
        );
        assert_eq!(
            compact_at(&build("anthropic", "claude-opus-5-5", "worker")),
            Some(245_000)
        );
        // a 200k window: 90%
        assert_eq!(
            compact_at(&build("anthropic", "claude-haiku-4-5", "worker")),
            Some(180_000)
        );
        assert_eq!(compact_at(&build("claude", "opus", "supervisor")), None);
        // Codex: its catalog's window as FERB reads it (272,000 x 95% = 258,400), 90% of it
        let home = tempfile::tempdir().unwrap();
        let mut codex = build("codex", "gpt-6-astra", "worker");
        codex.home = home.path().to_path_buf();
        // no catalog, so no documented window: nothing set (the worker refuses such a run itself)
        assert_eq!(compact_at(&codex), None);
        std::fs::create_dir_all(home.path().join("run")).unwrap();
        std::fs::write(
            home.path().join(format!("run/codex-bundled-{CODEX_VERSION}.json")),
            r#"{"models": [{"slug": "gpt-6-astra", "context_window": 272000, "effective_context_window_percent": 95}]}"#,
        )
        .unwrap();
        assert_eq!(compact_at(&codex), Some(232_560));
        codex.mode = "supervisor".into();
        assert_eq!(compact_at(&codex), None);
    }

    // decision: RUN-486
    #[test]
    fn requests_are_rewritten_only_while_the_fresh_run_is_off() {
        assert_eq!(
            compaction(false),
            Some(ferb_runtimes::compact::Policy::OWNERS)
        );
        assert_eq!(compaction(true), None);
    }

    // A test daemon's switches (the real-model trials): the net at its own size for a worker run only, RUN-470 kept
    // off; FERB.app's (none) leave both as above.
    #[test]
    fn a_trials_switches_set_the_net_and_keep_the_rewriting_off() {
        let none = crate::compose::Switches::default();
        let trial = crate::compose::Switches {
            compact_at: Some(75_000),
            rewriting: Some(false),
            ..Default::default()
        };
        let worker = build("claude", "opus", "worker");
        assert_eq!(net_with(&worker, &none), Some(245_000));
        assert_eq!(net_with(&worker, &trial), Some(75_000));
        assert_eq!(
            net_with(&build("claude", "opus", "supervisor"), &trial),
            None
        );
        assert_eq!(
            rewriting_with(false, &none),
            Some(ferb_runtimes::compact::Policy::OWNERS)
        );
        assert_eq!(rewriting_with(false, &trial), None);
        assert_eq!(rewriting_with(true, &none), None);
    }

    // decision: RUN-490, RUN-492 — the front door's run is the planner's job, with no answer form to put in a tool
    #[test]
    fn only_a_chat_turn_with_an_answer_form_gets_the_api_loops_answer_tool() {
        let mut b = build("anthropic", "claude-opus-5-5", "supervisor");
        b.role = "orchestrator".into();
        b.planner = true;
        assert!(!answer_tool(&b), "the front door's plain run");
        b.schema = ferb_context::schemas::supervisor_schema();
        assert!(answer_tool(&b), "the planner's");
        b.schema = ferb_context::schemas::architect_schema();
        assert!(answer_tool(&b), "the task architect's");
        b.planner = false;
        assert!(!answer_tool(&b), "a one-turn call");
    }

    // decision: RUN-494, ORCH-781 — one daemon's Codex runs share one set of caches (so the version is checked once
    // per binary per daemon, as Python's module global did); a fresh `Host::system()` per build had its own
    #[test]
    fn every_codex_build_of_a_daemon_shares_its_caches() {
        let caches = Arc::new(ferb_runtimes::codex::Caches::default());
        let (one, two) = (codex_host(&caches), codex_host(&caches));
        assert!(Arc::ptr_eq(&one.caches, &two.caches));
        assert!(Arc::ptr_eq(&one.caches, &caches));
        // what each build had before
        let (a, b) = (
            ferb_runtimes::codex::Host::system(),
            ferb_runtimes::codex::Host::system(),
        );
        assert!(!Arc::ptr_eq(&a.caches, &b.caches));
    }

    #[test]
    fn the_tool_bridge_is_this_program_again() {
        let cmd = mcp_shim_command();
        assert_eq!(cmd.last().map(String::as_str), Some("mcp"));
        assert_eq!(cmd.len(), 2);
    }

    #[test]
    fn the_bundled_claude_is_npms_platform_package_at_the_pinned_version() {
        assert_eq!(
            claude_bin("arm64"),
            PathBuf::from("node/node_modules/@anthropic-ai/claude-code-darwin-arm64/claude")
        );
        assert_eq!(
            claude_bin("x86_64"),
            PathBuf::from("node/node_modules/@anthropic-ai/claude-code-darwin-x64/claude")
        );
        let pinned = ferb_runtimes::claude::transport::CLAUDE_CODE_VERSION;
        assert!(claude_version_ok(&format!("{pinned} (Claude Code)")));
        assert!(!claude_version_ok("2.1.309 (Claude Code)"));
        assert!(!claude_version_ok(""));
    }
}
