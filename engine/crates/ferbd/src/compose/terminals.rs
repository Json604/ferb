//! Terminal sessions on the phone (kb HAND-730, PHN-857) in this program: the area (crate::pty) on the daemon's clock
//! and journal, its `pty.*` calls on the server, the phone area's lock and removal ending a phone's terminal grant, and
//! two loops for the daemon's life: the wrap socket Mac tabs connect to (`ferb pty-wrap`) and the look at each session's
//! foreground program while a phone watches.

use std::sync::Arc;

use ferb_core::interfaces::Clock;
use ferb_rpc::Server;
use serde_json::Value;

use crate::basics::Journal;
use crate::pty::{self, Area, Shell};

/// Builds the area and registers its calls; `phones` ends a phone's grant when it locks or is removed.
pub fn build(
    server: &Server,
    home: &std::path::Path,
    user_home: &std::path::Path,
    clock: Arc<dyn Clock>,
    journal: Arc<Journal>,
    phones: &ferb_daemon::phone::Phones,
    shell: Option<Shell>,
) -> Area {
    let note: pty::Note = Arc::new(move |kind: &str, data: Value| journal.note(kind, data));
    let area = Area::new(pty::real_parts(home, user_home, clock, note, shell));
    pty::rpc::register(server, &area);
    let a = area.clone();
    phones.set_on_lock(Arc::new(move |device: &str| a.phone_locked(device)));
    area
}

/// The area's loops, under the guard: the wrap socket (bound afresh each start) and the inspector.
pub fn start(d: &Arc<super::Daemon>) {
    let a = d.terminals.clone();
    d.spawn_loop("terminal_sessions", move |_| {
        let a = a.clone();
        async move {
            let listener =
                pty::wrap::bind(a.socket()).map_err(|e| format!("the wrap socket: {e}"))?;
            pty::wrap::serve(a, listener).await
        }
    });
    let a = d.terminals.clone();
    d.spawn_loop("terminal_inspector", move |_| a.clone().inspect());
}
