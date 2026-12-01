//! Which way FERB.app reaches this daemon, and so what the daemon's Unix socket still answers (DMN-624, T-1356).
//!
//! FERB.app reaches the daemon over XPC when launchd gave the daemon its XPC name: the service's definition (FERB.app's
//! bundled `com.ferb.daemon.plist`) declares it, and launchd runs the definition it was registered with. A service an
//! older FERB registered keeps that older definition across an update (launchd keeps a registered job's definition;
//! seen 2026-11-14 with its environment) until FERB.app registers it again, which it does only when that asks the
//! owner for nothing (FERB.app's `XPCCutover`). A Mac where FERB.app didn't, or where the listener couldn't start,
//! keeps the socket for FERB.app's calls with DMN-622's check, and the daemon records why.
//!
//! Everything here is a pure decision on facts the platform read.

use crate::server::SocketRoles;

/// What the daemon found of its XPC name at start.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum XpcName {
    /// launchd gave the daemon the name and its listener runs.
    Listening,
    /// The definition launchd runs declares no such name: a service registered by a FERB from before T-1356 and kept,
    /// or a daemon launchd didn't start (a checkout's, a test's).
    NotDeclared,
    /// The name is declared but the listener didn't start or ended (why, in XPC's words).
    Failed(String),
}

/// What the socket answers, and why FERB.app's calls stay on it when they do.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Cutover {
    pub roles: SocketRoles,
    /// `None` when FERB.app's calls moved to XPC; else why the socket was kept for them (journaled once,
    /// `daemon.socket_kept`).
    pub kept: Option<String>,
}

/// Why the socket was kept when the definition has no XPC name.
pub const KEPT_REGISTRATION: &str =
    "the background service still runs the definition an older FERB registered";

/// The decision. `link_handed`: the daemon starts the phone link's helper with a handed channel (the real daemon
/// always; a test may not), so the socket never takes the link's roles.
pub fn cutover(name: &XpcName, link_handed: bool) -> Cutover {
    let kept = match name {
        XpcName::Listening => None,
        XpcName::NotDeclared => Some(KEPT_REGISTRATION.to_owned()),
        XpcName::Failed(why) => Some(format!("FERB's XPC listener didn't run ({why})")),
    };
    Cutover {
        roles: SocketRoles {
            app_only: kept.is_some(),
            link: !link_handed,
        },
        kept,
    }
}

/// How FERB's secrets helper reaches the daemon (DMN-624), by the same rule: over XPC when launchd gave the daemon the
/// helper's name and its listener runs (`None`); else by the helper's stdin, as before, and why. `ferb`'s `present`
/// always goes by stdin.
pub fn secrets_by_stdin(name: &XpcName) -> Option<String> {
    match name {
        XpcName::Listening => None,
        XpcName::NotDeclared => Some(KEPT_REGISTRATION.to_owned()),
        XpcName::Failed(why) => Some(format!(
            "the secrets helper's XPC listener didn't run ({why})"
        )),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    // decision: DMN-624
    #[test]
    fn the_cutover_table() {
        let moved = cutover(&XpcName::Listening, true);
        assert_eq!(
            moved,
            Cutover {
                roles: SocketRoles {
                    app_only: false,
                    link: false
                },
                kept: None
            }
        );
        let kept = cutover(&XpcName::NotDeclared, true);
        assert!(kept.roles.app_only && !kept.roles.link);
        assert_eq!(kept.kept.as_deref(), Some(KEPT_REGISTRATION));
        let failed = cutover(&XpcName::Failed("Connection invalid".into()), true);
        assert!(failed.roles.app_only);
        assert_eq!(
            failed.kept.as_deref(),
            Some("FERB's XPC listener didn't run (Connection invalid)")
        );
        // a daemon that hands its link helper no channel keeps the link's roles on the socket
        assert!(cutover(&XpcName::Listening, false).roles.link);
        assert!(cutover(&XpcName::NotDeclared, false).roles.link);
    }

    // decision: DMN-624
    #[test]
    fn the_secrets_helper_goes_over_xpc_only_when_its_listener_runs() {
        assert_eq!(secrets_by_stdin(&XpcName::Listening), None);
        assert_eq!(
            secrets_by_stdin(&XpcName::NotDeclared).as_deref(),
            Some(KEPT_REGISTRATION)
        );
        assert_eq!(
            secrets_by_stdin(&XpcName::Failed("Connection invalid".into())).as_deref(),
            Some("the secrets helper's XPC listener didn't run (Connection invalid)")
        );
    }
}
