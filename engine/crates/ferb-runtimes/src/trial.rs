//! Where a trial daemon's model programs send their requests (the real-model A/B trials, `engine/trials/`). Only
//! ferbd's test-only `stand-ins` build gives a runtime one ([`CodexRuntime::trial`](crate::codex::CodexRuntime),
//! [`ClaudeRuntime::trial`](crate::claude::ClaudeRuntime)); FERB.app's daemon never does, so its runs keep
//! `CHATGPT_CODEX_BASE_URL`, FERB's own sign-ins and the daemon's own environment exactly as before.
//!
//! - Codex: the provider's base URL and Codex's own `chatgpt_base_url` point at the trials' counting relay.
//! - Both programs: more environment (the relay's CA, Codex's refresh address pointed at the relay, which refuses it,
//!   and a refuse-all proxy for every other connection).
//! - Claude Code: an access token in `CLAUDE_CODE_OAUTH_TOKEN` (the owner's Claude sign-in, read once at the trial's
//!   start and never written; Claude Code can't refresh it with no refresh token, and the relay refuses a refresh).

use std::collections::BTreeMap;
use std::fmt;

use ferb_identity::Secret;

/// The test-only endpoints of a trial's runs.
#[derive(Clone, Default)]
pub struct Trial {
    /// Codex's provider `base_url` (in place of `CHATGPT_CODEX_BASE_URL`).
    pub codex_base_url: Option<String>,
    /// Codex's `chatgpt_base_url` (its account reads), when given.
    pub chatgpt_base_url: Option<String>,
    /// Added to each program's environment (after FERB's own keys).
    pub env: BTreeMap<String, String>,
    /// Claude Code's `CLAUDE_CODE_OAUTH_TOKEN` (FERB blanks it otherwise).
    pub claude_token: Option<std::sync::Arc<Secret>>,
}

impl fmt::Debug for Trial {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("Trial")
            .field("codex_base_url", &self.codex_base_url)
            .field("chatgpt_base_url", &self.chatgpt_base_url)
            .field("env", &self.env.keys().collect::<Vec<_>>())
            .field("claude_token", &self.claude_token.as_ref().map(|_| "<set>"))
            .finish()
    }
}

/// The environment variable Claude Code reads an OAuth access token from.
pub const CLAUDE_TOKEN_VAR: &str = "CLAUDE_CODE_OAUTH_TOKEN";
