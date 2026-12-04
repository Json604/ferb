//! The engine's foundation, ported from the Python daemon: shared types, ids, errors, timing, call facts and the
//! typed interfaces (ferb/core), FERB's locations (ferb/paths.py), config.toml (ferb/config.py) and the event bus
//! (ferb/bus.py). Checked against fixtures the Python code wrote (engine/fixtures/core, ENG-3).
//!
//! `paths` and `config` are the daemon's own files (owner-only modes, the account database) and exist on Unix
//! only; everything else builds for any target.

pub mod bus;
pub mod call_facts;
pub mod chat_entry;
#[cfg(unix)]
pub mod config;
pub mod device;
pub mod errors;
/// What FERB offers to do about a blocked or failed line (APP-1165).
pub mod fix;
pub mod given;
pub mod ids;
pub mod interfaces;
#[cfg(unix)]
pub mod paths;
pub mod power;
/// Terminal sessions' PTYs (HAND-730): the seam the Mac's side implements.
#[cfg(unix)]
pub mod pty;
/// A temporary chat's reserved names (ORCH-699).
pub mod temporary;
pub mod timing;
pub mod types;
pub mod when;

/// Origins (ferb/core/origin.py), ported in `ferb-sanitize`.
pub use ferb_sanitize::origin;
