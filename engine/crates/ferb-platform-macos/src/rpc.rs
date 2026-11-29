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

/// The phone link helper's check (stage 3, PHN-441): this process's mode, the real Security framework, the helper's own
/// designated requirement inside FERB.app.
pub fn link_system(ferb_home: &Path) -> LinkPeers<SecurityFramework> {
    LinkPeers::new(mode_of_this_process(ferb_home), SecurityFramework)
}
