//! FERB's phone link: the connection between FERB on the owner's Mac and the phone app, over iroh.
//! CONTRACT.md of the phone lab (ferb-phone-link@57b3f34) is the description both sides follow; this crate is both
//! sides (README.md: what changed in the port).
//!
//! Phone side, built for Android and iOS as well as the Mac (kb ENG-5):
//! - `client`: the phone side (dial with backoff, calls, bulk); `ffi`: the app's door, explicit client handles.
//! - `net`, `relaytest`: the endpoint, the relay policy, the tier of a connection, the own-relay test.
//! - `wire`, `errors`, `limits`, `role`, `pairing`, `qr`, `diag`: the protocol both sides share.
//!
//! Mac side, built only on macOS: `bridge` (pairing through the daemon, the daemon's phones, tiers, limits, the daemon
//! as role `phone`), `daemon` (the daemon's socket, as roles `link` and `phone`), `store` and `secrets` (the state and
//! the keys FERB's daemon hands over), and the `ferb-link` program FERB's daemon starts (`src/bin`). Since S4 (kb
//! T-1204) the helper has no socket of its own: the owner reaches it only through FERB's daemon.

/// The feature level inside link version 2: raised whenever a build learns something the other side could ask for
/// (a method, an event, a form of the pairing code). Each side says its own in the hello and the welcome, so a
/// refusal can name the side that is behind. A side that says none is level 0.
/// 1: levels themselves, the short pairing code. 2: each side says which kinds of address it offers for a
/// direct connection and how often it tried (`link.note {net}`, `link.status`). 3: the phone forgets itself
/// (`link.forget`), the unlock signed before the link was up (`link.unlock_statement`), and presence that keeps the
/// Mac's window open while the app is unlocked and in front (`link.present {active}`), PHN-646..649. 4: the
/// planner's question that waits is in `chat.status` (`kind` "clarify", answered by a message), PHN-761..763. 5: insomnia
/// mode (T-1274): the `insomnia.*` calls, its state in `chat.status`, and `link.get` of the Mac's camera
/// (`what: "camera"`), APP-980..APP-984. 6: the app's lock switch kept on the Mac (`phone.lock_off`, `phone.lock_on`;
/// `phone.list` says `lock_off`), and chat and tasks without the unlock for a phone whose lock is off, PHN-846. 7: terminal
/// sessions (HAND-730, PHN-857): the `pty.*` calls, `pty.open` signed with the phone's own unlock, on every path.
pub const LEVEL: u32 = 7;
/// The level from which an app knows the planner's question in `chat.status`; an older app is never sent one (it
/// would take it for a gateway question and answer it with `chat.answer`).
pub const LEVEL_CLARIFY: u32 = 4;

/// What an app at `level` may be sent of the daemon's `chat.status`: the planner's question only from
/// [`LEVEL_CLARIFY`] on.
pub fn status_for_level(status: &mut serde_json::Value, level: u32) {
    if level >= LEVEL_CLARIFY {
        return;
    }
    if let Some(aps) = status
        .get_mut("approvals")
        .and_then(serde_json::Value::as_array_mut)
    {
        aps.retain(|a| a["kind"] != "clarify");
    }
}
/// Link version 2: hidden answers through the sealed path, relays with their own certificate. A version 1 app is
/// told to update.
pub const VERSION: u32 = 2;
pub const MIN_VERSION: u32 = 2;

/// Which build this is (the commit it was built from, set by the build scripts), for the owner to read.
pub fn build() -> &'static str {
    option_env!("FERB_LINK_BUILD").unwrap_or("dev")
}

pub mod client;
pub mod diag;
pub mod errors;
pub mod ffi;
pub mod limits;
pub mod net;
pub mod pairing;
pub mod qr;
pub mod relaytest;
pub mod role;
pub mod wire;

#[cfg(target_os = "macos")]
pub mod bridge;
#[cfg(target_os = "macos")]
pub mod daemon;
#[cfg(target_os = "macos")]
pub mod secrets;
#[cfg(target_os = "macos")]
pub mod store;
