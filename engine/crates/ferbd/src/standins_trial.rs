//! Test-only (feature `stand-ins`): the real-model A/B trials' daemon (engine/trials/). A build without the feature
//! has none of this code. `FERBD_STAND_INS`' keys read here:
//!
//! - `switches`: FERB.app's switches set for this daemon ([`crate::compose::Switches`]): `tool_core` (ORCH-756),
//!   `check_middle_path` (ORCH-757), `fresh_run` (ORCH-760), `fresh_at` (the fresh run's size in place of the owner's
//!   threshold), `note_tokens` (the hand-off note's size in place of the owner's 1,500), `compact_at` (a worker run's
//!   own compaction, the runtime's, in place of the net, RUN-485) and `rewriting: false` (RUN-470's request rewriting
//!   kept off with the fresh run off: "the AI's own compaction only"). Absent keys keep FERB.app's answer, except the
//!   tool core, which a test daemon has on unless it says `false` (ORCH-756).
//! - `programs`: `{"codex": <path>, "claude": <path>}`, FERB.app's own pinned programs (each checked: Codex's
//!   `--version` must be the pinned 0.166.0, Claude Code's the pinned version, as FERB.app's daemon checks them).
//! - `upstreams`: where the model programs' requests go, ONLY a local address (127.0.0.1 or localhost; anything else
//!   stops the daemon at start): `claude` (the Claude relay's upstream in place of `https://api.anthropic.com`),
//!   `codex` `{"base_url", "chatgpt_base_url", "ca_file", "refresh_url"}` (Codex's provider and account addresses, the
//!   relay's throwaway CA, the refresh address pointed at the relay, which refuses it) and `proxy` (a refuse-all proxy
//!   every other connection of both programs is sent to, `NO_PROXY` the loopback).
//! - `front`: a `by_role` script file (src/standins_chat.rs) whose `orchestrator` calls answer the front door's first
//!   calls (the scripted hand-off both arms get); every later call of any role, worker and checker included, is the
//!   real runtime's.
//!
//! The Claude sign-in: `FERB_TRIAL_CLAUDE_TOKEN` in this program's environment (an access token the trials' runner
//! read from the Keychain item of FERB's Claude home, never its refresh token) is taken out of the environment at
//! start, so no program FERB starts inherits it, and given only to Claude Code runs as `CLAUDE_CODE_OAUTH_TOKEN`
//! (ferb_runtimes::trial). It is never printed, logged or written.

use std::path::{Path, PathBuf};
use std::sync::Arc;

use ferb_core::errors::FerbError;
use ferb_daemon::areas_b::runtimes::Programs;
use ferb_identity::Secret;
use ferb_orchestrator::ports::BoxFuture;
use serde_json::{Map, Value};

use crate::compose::supervisor::Reads;
use crate::compose::Switches;
use crate::standins_chat::{Script, ScriptReads};

/// The environment variable the trials' runner puts the Claude access token in.
pub const TOKEN_VAR: &str = "FERB_TRIAL_CLAUDE_TOKEN";

/// What the stand-ins' trial keys asked for.
#[derive(Default)]
pub struct Trial {
    pub switches: Switches,
    pub programs: Option<(PathBuf, PathBuf)>,
    pub claude_upstream: Option<String>,
    pub endpoints: Option<Arc<ferb_runtimes::trial::Trial>>,
    pub front: Option<Arc<Script>>,
}

/// `http(s)://127.0.0.1…` or `http(s)://localhost…`: the only upstreams a trial daemon takes.
pub fn local(url: &str) -> bool {
    let Some(rest) = url
        .strip_prefix("http://")
        .or_else(|| url.strip_prefix("https://"))
    else {
        return false;
    };
    let host = rest.split(['/', '?', '#']).next().unwrap_or_default();
    let host = host.rsplit_once('@').map_or(host, |(_, h)| h);
    let name = match host.rsplit_once(':') {
        Some((h, port)) if port.chars().all(|c| c.is_ascii_digit()) => h,
        _ => host,
    };
    name == "127.0.0.1" || name == "localhost"
}

fn text(v: &Value, k: &str) -> Option<String> {
    v.get(k).and_then(Value::as_str).map(str::to_string)
}

/// The switches a config names (`switches`).
pub fn switches(config: &Value) -> Switches {
    let s = &config["switches"];
    Switches {
        tool_core: s.get("tool_core").and_then(Value::as_bool),
        check_middle_path: s.get("check_middle_path").and_then(Value::as_bool),
        fresh_run: s.get("fresh_run").and_then(Value::as_bool),
        fresh_at: s.get("fresh_at").and_then(Value::as_i64),
        note_tokens: s
            .get("note_tokens")
            .and_then(Value::as_u64)
            .map(|n| n as usize),
        compact_at: s.get("compact_at").and_then(Value::as_i64),
        rewriting: s.get("rewriting").and_then(Value::as_bool),
    }
}

/// The trial keys of a stand-ins config and the token taken from `token` (the environment's, at start). An upstream
/// that isn't local, or a program or script that can't be read, is an error: the daemon doesn't start.
pub fn parse(config: &Value, token: Option<Secret>) -> Result<Trial, String> {
    let mut trial = Trial {
        switches: switches(config),
        ..Trial::default()
    };
    if let Some(p) = config.get("programs").filter(|p| p.is_object()) {
        let (Some(codex), Some(claude)) = (text(p, "codex"), text(p, "claude")) else {
            return Err("`programs` names both `codex` and `claude`".into());
        };
        trial.programs = Some((PathBuf::from(codex), PathBuf::from(claude)));
    }
    let up = &config["upstreams"];
    let mut endpoints = ferb_runtimes::trial::Trial::default();
    let mut any = false;
    if let Some(c) = text(up, "claude") {
        if !local(&c) {
            return Err("`upstreams.claude` is not a local address".into());
        }
        trial.claude_upstream = Some(c);
    }
    if let Some(cx) = up.get("codex").filter(|c| c.is_object()) {
        for k in ["base_url", "chatgpt_base_url", "refresh_url"] {
            if let Some(u) = text(cx, k) {
                if !local(&u) {
                    return Err(format!("`upstreams.codex.{k}` is not a local address"));
                }
            }
        }
        endpoints.codex_base_url = text(cx, "base_url");
        endpoints.chatgpt_base_url = text(cx, "chatgpt_base_url");
        if let Some(ca) = text(cx, "ca_file") {
            endpoints
                .env
                .insert("CODEX_CA_CERTIFICATE".into(), ca.clone());
        }
        if let Some(r) = text(cx, "refresh_url") {
            endpoints
                .env
                .insert("CODEX_REFRESH_TOKEN_URL_OVERRIDE".into(), r);
        }
        any = true;
    }
    if let Some(proxy) = text(up, "proxy") {
        if !local(&proxy) {
            return Err("`upstreams.proxy` is not a local address".into());
        }
        for k in [
            "HTTPS_PROXY",
            "HTTP_PROXY",
            "ALL_PROXY",
            "https_proxy",
            "http_proxy",
            "all_proxy",
        ] {
            endpoints.env.insert(k.into(), proxy.clone());
        }
        for k in ["NO_PROXY", "no_proxy"] {
            endpoints.env.insert(k.into(), "127.0.0.1,localhost".into());
        }
        any = true;
    }
    if let Some(t) = token.filter(|t| !t.is_empty()) {
        endpoints.claude_token = Some(Arc::new(t));
        any = true;
    }
    if any {
        trial.endpoints = Some(Arc::new(endpoints));
    }
    if let Some(path) = text(config, "front") {
        let script =
            Script::load(&path).ok_or_else(|| "`front` is not a readable script".to_string())?;
        trial.front = Some(script);
    }
    Ok(trial)
}

/// FERB.app's pinned programs, version-checked as FERB.app's daemon checks its own (`compose::runtimes`).
pub struct TrialPrograms {
    pub home: PathBuf,
    pub codex: PathBuf,
    pub claude: PathBuf,
}

impl Programs for TrialPrograms {
    fn codex_binary(&self) -> Result<PathBuf, FerbError> {
        self.codex
            .is_file()
            .then(|| self.codex.clone())
            .ok_or_else(|| FerbError::Unsupported("the trial's Codex isn't there".into()))
    }
    fn claude_cli(&self) -> Result<PathBuf, FerbError> {
        if !self.claude.is_file() {
            return Err(FerbError::Unsupported(
                "the trial's Claude Code isn't there".into(),
            ));
        }
        crate::compose::runtimes::checked_claude(&self.claude).map_err(FerbError::Unsupported)
    }
    fn bundled_catalog(&self) {
        let environ: std::collections::BTreeMap<String, String> = std::env::vars().collect();
        let _ = ferb_runtimes::codex::bundled_catalog(&self.home, &self.codex, &environ);
    }
    fn prepare_codex<'a>(
        &'a self,
        binary: &'a Path,
    ) -> ferb_rpc::BoxFuture<'a, Result<(), FerbError>> {
        Box::pin(async move {
            crate::compose::runtimes::check_codex(binary).await?;
            let home = self.home.clone();
            let _ = tokio::task::spawn_blocking(move || {
                ferb_runtimes::codex::write_locked_catalog(&home)
            })
            .await;
            Ok(())
        })
    }
    fn check_codex_version<'a>(
        &'a self,
        binary: &'a Path,
    ) -> ferb_rpc::BoxFuture<'a, Result<(), FerbError>> {
        Box::pin(crate::compose::runtimes::check_codex(binary))
    }
    fn claude_pin_status(&self) -> String {
        match self.claude_cli() {
            Ok(p) => format!("Claude Code at {}", p.display()),
            Err(e) => format!("problem: {e}"),
        }
    }
}

/// The real reads, with the front door's own calls answered by the trial's script while it has some (the scripted
/// hand-off); every other read and every other call is the real daemon's.
pub struct FrontReads {
    pub real: Arc<dyn Reads>,
    pub front: Arc<Script>,
}

impl Reads for FrontReads {
    fn environment<'a>(
        &'a self,
        words: &'a str,
    ) -> BoxFuture<'a, ferb_supervisor::flow::Environment> {
        self.real.environment(words)
    }
    fn live_facts(&self, last_runs: bool, owner_state: bool) -> String {
        self.real.live_facts(last_runs, owner_state)
    }
    fn system_inputs(&self, live: bool, fresh: bool) -> ferb_supervisor::prompts::SystemInputs {
        self.real.system_inputs(live, fresh)
    }
    fn availability(&self) -> String {
        self.real.availability()
    }
    fn relevant_context(&self, words: &str) -> ferb_supervisor::worker_context::Activity {
        self.real.relevant_context(words)
    }
    fn disturbance_context(&self, tree_id: &str) -> String {
        self.real.disturbance_context(tree_id)
    }
    fn checks_unacted_not_done(&self) -> bool {
        self.real.checks_unacted_not_done()
    }
    fn lean_check(&self) -> bool {
        self.real.lean_check()
    }
    fn reads_card_replies(&self) -> bool {
        self.real.reads_card_replies()
    }
    fn bounded_planner(&self) -> bool {
        self.real.bounded_planner()
    }
    fn answer_before_close(&self) -> bool {
        self.real.answer_before_close()
    }
    fn fresh_run(&self) -> bool {
        self.real.fresh_run()
    }
    // the scripted hand-off is a front door call (ORCH-749's simple hand-off)
    fn front_door(&self) -> bool {
        true
    }
    fn on_task_start<'a>(&'a self, tree_id: &'a str) -> BoxFuture<'a, ()> {
        self.real.on_task_start(tree_id)
    }
    fn on_task_finish<'a>(&'a self, tree_id: &'a str) -> BoxFuture<'a, ()> {
        self.real.on_task_finish(tree_id)
    }
    fn running_apps(&self) -> Vec<(String, String, i64)> {
        self.real.running_apps()
    }
    fn shutdown(&self) {
        self.real.shutdown()
    }
    fn worker_types(&self) -> Vec<String> {
        self.real.worker_types()
    }
    fn memory_blocks<'a>(
        &'a self,
        message: &'a str,
        focus: &'a str,
    ) -> BoxFuture<'a, Option<Vec<ferb_supervisor::history::Sourced>>> {
        self.real.memory_blocks(message, focus)
    }
    fn browsing(&self, attended: bool, request_id: &str) -> Option<Map<String, Value>> {
        self.real.browsing(attended, request_id)
    }
    fn captures_at_send(&self) -> Option<bool> {
        self.real.captures_at_send()
    }
    fn front_capture<'a>(
        &'a self,
        request_id: &'a str,
    ) -> Option<BoxFuture<'a, Result<Option<ferb_supervisor::flow::FrontCapture>, String>>> {
        self.real.front_capture(request_id)
    }
    fn memory_push<'a>(
        &'a self,
        query: &'a str,
        targets: &'a str,
    ) -> BoxFuture<'a, Vec<ferb_context::assemble::ContextBlock>> {
        self.real.memory_push(query, targets)
    }
    fn worker_limits(&self, worker_type: &str) -> Option<ferb_core::types::ModelLimits> {
        self.real.worker_limits(worker_type)
    }
    fn make_runtime(
        &self,
        role: &str,
        mode: &str,
        tool_names: &[String],
        schema: &Value,
        effort: Option<&str>,
    ) -> Result<Arc<dyn ferb_worker::ports::ModelRuntime>, ferb_worker::Error> {
        if role == "orchestrator" && self.front.has_call(role) {
            return ScriptReads(self.front.clone())
                .make_runtime(role, mode, tool_names, schema, effort);
        }
        self.real
            .make_runtime(role, mode, tool_names, schema, effort)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn only_a_local_upstream_is_taken() {
        assert!(local("http://127.0.0.1:8765"));
        assert!(local("https://127.0.0.1:9443/backend-api/codex"));
        assert!(local("http://localhost:1/x"));
        assert!(!local("https://api.anthropic.com"));
        assert!(!local("https://chatgpt.com/backend-api/codex"));
        assert!(!local("https://127.0.0.1.example.com/"));
        assert!(!local("https://user@evil.example:443/"));
        assert!(!local("ftp://127.0.0.1/"));
        for bad in [
            json!({"upstreams": {"claude": "https://api.anthropic.com"}}),
            json!({"upstreams": {"codex": {"base_url": "https://chatgpt.com/backend-api/codex"}}}),
            json!({"upstreams": {"codex": {"refresh_url": "https://auth.openai.com/oauth/token"}}}),
            json!({"upstreams": {"proxy": "http://10.0.0.1:3128"}}),
        ] {
            assert!(parse(&bad, None).is_err(), "{bad}");
        }
    }

    #[test]
    fn the_keys_become_switches_endpoints_and_a_hidden_token() {
        let t = parse(
            &json!({"switches": {"tool_core": false, "check_middle_path": true, "fresh_run": true,
                                 "fresh_at": 60000, "note_tokens": 6000, "compact_at": 75000,
                                 "rewriting": false},
                    "programs": {"codex": "/x/codex", "claude": "/x/claude"},
                    "upstreams": {"claude": "http://127.0.0.1:7001",
                                  "codex": {"base_url": "https://127.0.0.1:7002/backend-api/codex",
                                            "chatgpt_base_url": "https://127.0.0.1:7002/backend-api/",
                                            "ca_file": "/tmp/ca.pem",
                                            "refresh_url": "https://127.0.0.1:7002/oauth/token"},
                                  "proxy": "http://127.0.0.1:7003"}}),
            Some(Secret::new("invented-access-token".into())),
        )
        .unwrap();
        assert_eq!(
            t.switches,
            Switches {
                tool_core: Some(false),
                check_middle_path: Some(true),
                fresh_run: Some(true),
                fresh_at: Some(60_000),
                note_tokens: Some(6_000),
                compact_at: Some(75_000),
                rewriting: Some(false),
            }
        );
        assert_eq!(
            t.programs,
            Some((PathBuf::from("/x/codex"), PathBuf::from("/x/claude")))
        );
        assert_eq!(t.claude_upstream.as_deref(), Some("http://127.0.0.1:7001"));
        let e = t.endpoints.unwrap();
        assert_eq!(
            e.codex_base_url.as_deref(),
            Some("https://127.0.0.1:7002/backend-api/codex")
        );
        assert_eq!(e.env["CODEX_CA_CERTIFICATE"], "/tmp/ca.pem");
        assert_eq!(
            e.env["CODEX_REFRESH_TOKEN_URL_OVERRIDE"],
            "https://127.0.0.1:7002/oauth/token"
        );
        assert_eq!(e.env["HTTPS_PROXY"], "http://127.0.0.1:7003");
        assert_eq!(e.env["NO_PROXY"], "127.0.0.1,localhost");
        assert_eq!(
            e.claude_token.as_ref().unwrap().expose(),
            "invented-access-token"
        );
        // the token never shows in the endpoints' Debug
        assert!(!format!("{e:?}").contains("invented-access-token"));
        // no key: FERB.app's switches, no endpoints
        let none = parse(&json!({}), None).unwrap();
        assert_eq!(none.switches, Switches::default());
        assert!(none.endpoints.is_none() && none.programs.is_none() && none.front.is_none());
    }
}
