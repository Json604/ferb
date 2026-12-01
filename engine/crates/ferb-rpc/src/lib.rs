//! FERB's local RPC: the wire, admission and roles. Port of `ferb/daemon/server.py`, `auth.py` and
//! `app_peer.py` (ENG-1: the unchanged FERB.app, CLI/MCP shim and native host keep working against it).
//!
//! - `wire`: the frames, byte for byte as Python writes them, and requests refused in pydantic's words.
//! - `auth`: roles, the method table (who may call what, and what is FERB.app's alone), run tokens.
//! - `classes`: what a paired phone (`Role::Phone`, stage 3) may call: every method's class.
//!
//! Those three build for any target: they are what every client shares, a phone's included. The rest is the
//! daemon's side and needs Unix sockets (`cfg(unix)`):
//!
//! - `server`: the Unix-socket server: hello first, the owner's uid, the role's methods, the starting gate,
//!   unary and stream handlers, and what happens when a caller leaves.
//! - `app_peer`, `peer`: the FERB.app-only check (audit token -> code signature -> requirement), with the
//!   code-signature calls behind `app_peer::Security` and the peer's pid and audit token behind
//!   `Server::set_peer_lookup`. The Mac's answers to both are in `ferb-platform-macos`.
//!
//! - `link_channel` (DMN-624): the channel the daemon hands the phone link's helper at launch, through which it asks
//!   for each of its connections instead of connecting to the socket.
//! - `phone_gate`, `link_peer` (stage 3): a phone session's entry, given only to the phone link's signed helper,
//!   and the daemon's gate it asks about each call.
//!
//! The handlers themselves are other ports; they register through `Server::register_unary` and
//! `Server::register_stream`. Everything here is checked against `engine/fixtures/rpc`, written by the Python
//! build (ENG-3).

#[cfg(unix)]
pub mod app_peer;
pub mod auth;
pub mod classes;
#[cfg(unix)]
pub mod framing;
#[cfg(unix)]
pub mod link_channel;
#[cfg(unix)]
pub mod link_peer;
#[cfg(unix)]
pub mod peer;
#[cfg(unix)]
pub mod phone_gate;
#[cfg(unix)]
pub mod server;
#[cfg(unix)]
pub mod transport;
pub mod wire;

#[cfg(unix)]
pub use app_peer::{AppPeers, AuditToken, Mode, Security};
pub use auth::{
    allowed, app_only, AuthError, Clock, GrantSpec, Identity, Method, Role, RunGrant, RunTokens,
    SystemClock, METHODS,
};
#[cfg(unix)]
pub use server::{
    caller_left, caller_left_flag, ping, BoxFuture, CallerLeft, EventStream, Failure, HandlerError,
    HandlerResult, NativeChannel, NativeConnection, PeerFacts, Server, Session, SocketRoles,
    StartError, Stream, Unary, Vouched,
};
pub use wire::{Id, Params, Request};
