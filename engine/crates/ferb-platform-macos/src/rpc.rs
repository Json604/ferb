//! The Mac's parts of FERB's local RPC server, put in place: who is on a connection (the kernel's pid and audit
//! token) and whether that process is FERB.app (the Security framework).

use std::path::Path;

use ferb_rpc::app_peer::{mode_of_this_process, AppPeers, Mode};
use ferb_rpc::link_peer::LinkPeers;
use ferb_rpc::Server;

use crate::security::SecurityFramework;

/// The check the daemon installs: this process's mode, the real Security framework.
pub fn system(ferb_home: &Path) -> AppPeers<SecurityFramework> {
    AppPeers::new(mode_of_this_process(ferb_home), SecurityFramework)
}

/// Gives `server` the Mac's peer lookup, FERB.app check and native-host check (A6: the host's own signature inside
/// FERB.app), for a daemon whose data is in `ferb_home`.
pub fn attach(server: &Server, ferb_home: &Path) {
    server.set_peer_lookup(crate::peer::facts);
    server.set_is_app(system(ferb_home).into_check());
    let mode = mode_of_this_process(ferb_home);
    if mode == Mode::Checkout {
        // a checkout's own native host is cargo's build, signed ad hoc under a name with a hash: as before, its parent
        // and origin decide (a development install only; FERB.app's daemon is never in this mode)
        return;
    }
    server.set_is_native_host(LinkPeers::native_host(mode, SecurityFramework).into_check());
}

/// The requirement FERB.app must meet on every XPC message (DMN-624), for a daemon in `mode`: a checkout's daemon the
/// notch's identifiers (as its socket check); otherwise FERB.app's identifier and this daemon's own Developer ID team,
/// or without a team FERB.app's own designated requirement.
pub fn app_requirement(mode: &Mode) -> Option<String> {
    let app = match mode {
        Mode::Checkout => return Some(ferb_rpc::app_peer::DEV_REQUIREMENT.to_owned()),
        Mode::Bundled(app) => Some(app.clone()),
        Mode::Installed => {
            ferb_rpc::app_peer::installed_app(&ferb_rpc::app_peer::default_candidates())
        }
    };
    let team = crate::security::own_team();
    let designated = app.as_deref().and_then(crate::security::designated_text);
    crate::xpc::app_requirement(team.as_deref(), designated.as_deref())
}

/// Starts FERB.app's XPC listener when launchd gave this daemon its name (DMN-624): each peer held to FERB.app's
/// requirement on every message, its bytes served by `server` as FERB.app's. `refused` is told a peer that failed the
/// requirement (its pid), `ended` a listener that stopped (why). What was found decides the cutover
/// (`ferb_rpc::transport::cutover`).
pub fn listen_for_app(
    server: &Server,
    runtime: tokio::runtime::Handle,
    ferb_home: &Path,
    refused: impl Fn(Option<i32>) + Send + Sync + 'static,
    ended: impl Fn(String) + Send + Sync + 'static,
) -> ferb_rpc::transport::XpcName {
    use ferb_rpc::transport::XpcName;
    if !crate::xpc::name_declared(crate::xpc::APP_SERVICE) {
        return XpcName::NotDeclared;
    }
    let Some(requirement) = app_requirement(&mode_of_this_process(ferb_home)) else {
        return XpcName::Failed("FERB.app's signature couldn't be read".into());
    };
    let serving = server.clone();
    let hooks = crate::xpc::Hooks {
        serve: Box::new(move |stream, pid| {
            serving.serve(&runtime, stream, ferb_rpc::Vouched::App { pid });
        }),
        refused: Box::new(refused),
        ended: Box::new(ended),
    };
    match crate::xpc::listen(crate::xpc::APP_SERVICE, &requirement, hooks) {
        Ok(_) => XpcName::Listening,
        Err(why) => XpcName::Failed(why),
    }
}

/// The phone link helper's check (stage 3, PHN-441): this process's mode, the real Security framework, the helper's own
/// designated requirement inside FERB.app.
pub fn link_system(ferb_home: &Path) -> LinkPeers<SecurityFramework> {
    LinkPeers::new(mode_of_this_process(ferb_home), SecurityFramework)
}

/// Starts the secrets helper's XPC listener when launchd gave this daemon its name (DMN-624): each helper held to the
/// helper's requirement on every message (`secrets_xpc::helper_requirement`, from this daemon's own team or its
/// FERB.app's seal). `refused` is told a refused message (the sender's pid and why), `ended` a listener that stopped
/// (why), after which the helper is run by its stdin again. The channel is what the daemon's helpers are given
/// (`identity::SignedHelper::with_channel`); none: they run by their stdin (`ferb_rpc::transport::secrets_by_stdin`).
pub fn listen_for_secrets(
    ferb_home: &Path,
    refused: impl Fn(Option<i32>, crate::secrets_xpc::Refused) + Send + Sync + 'static,
    ended: impl Fn(String) + Send + Sync + 'static,
) -> (
    ferb_rpc::transport::XpcName,
    Option<std::sync::Arc<crate::secrets_xpc::Channel>>,
) {
    use ferb_rpc::transport::XpcName;
    if !crate::xpc::name_declared(crate::secrets_xpc::SECRETS_SERVICE) {
        return (XpcName::NotDeclared, None);
    }
    let Mode::Bundled(app) = mode_of_this_process(ferb_home) else {
        return (
            XpcName::Failed("this daemon doesn't run from FERB.app".into()),
            None,
        );
    };
    let team = crate::security::own_team();
    let Some(requirement) = crate::secrets_xpc::helper_requirement(team.as_deref(), &app) else {
        return (
            XpcName::Failed("the secrets helper's signature couldn't be read".into()),
            None,
        );
    };
    match crate::secrets_xpc::Channel::listen(
        crate::secrets_xpc::SECRETS_SERVICE,
        &requirement,
        refused,
        ended,
    ) {
        Ok(channel) => (XpcName::Listening, Some(channel)),
        Err(why) => (XpcName::Failed(why), None),
    }
}
