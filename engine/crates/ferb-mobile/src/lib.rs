//! ferb-mobile: the phone's core, shared by the Android and iPhone apps (stage 3, slice S7; kb T-1207). README.md
//! describes the public API and its threading model.
//!
//! - `fold`: stored chat entries -> the transcript FERB.app shows (the Mac's fold is the golden).
//! - `entries`: what was fetched of a conversation, order-independent.
//! - `live`: the watch's live frames over the transcript, never stored.
//! - `store`: the SQLCipher store (PHN-448), kept until Forget this Mac (PHN-408).
//! - `transport`: how the core reaches the Mac (a trait; the real link plugs in through `door`).
//! - `device`: the phone's own record for FERB (T-1214) and finding the Mac's files (recent, search).
//! - `rich`, `shown`: FERB's words and answers laid out as FERB.app draws them (Markdown, the sites row, cards).
//! - `thing`: the thing a finished request came to (the redesign's `ThingFace`), by the Mac's own rule.
//! - `notify`: what a phone notification says, in FERB.app's words (a task's end, a question).
//! - `reply`: quoting a message of the chat when sending one (APP-1146).
//! - `temporary`: the temporary chat, read from the Mac and held in memory only, never the store.
//! - `terminal`: terminal sessions on the Mac (HAND-730): opening Terminal with the phone's unlock, the list, a
//!   session's live terminal, typing in order; memory only.
//! - `activity`: what runs and waits, for the Live Activity and Live Update, with the lock screen's rules.
//! - `api`: `Mobile`, the object the apps use: sync, watch, outbox (PHN-401), answers, stop, older pages.

pub mod activity;
pub mod api;
pub mod device;
pub mod door;
pub mod entries;
pub mod entry;
pub mod fold;
pub mod live;
pub mod notify;
pub mod question;
pub mod remote;
pub mod reply;
/// One request read whole: its parts, cards, trail and sites (PHN-873).
pub mod request;
pub mod review;
pub mod rich;
pub mod shown;
pub mod status;
pub mod store;
pub mod temporary;
pub mod terminal;
pub mod thing;
pub mod time;
pub mod transport;

pub use api::{
    Answer, Cancelled, Change, Clock, Config, ConversationInfo, Env, ErrorCode, Ids, LinkPath,
    LinkState, Listener, Mobile, MobileError, OlderState, OutboxItem, Signer, Spawner,
    ThreadSpawner, TranscriptView,
};
pub use device::{
    DeviceReport, Fix, FoundFile, FoundFiles, GivenThing, LinkPage, Picture, Place, RecentFiles,
};
pub use reply::ReplyQuote;
pub use temporary::TemporaryChat;
pub use terminal::{
    Fit, TerminalList, TerminalListSink, TerminalSession, TerminalSink, UnwrappedTerminal,
};
pub use transport::{LinkFailure, Transport, WatchHandle, WatchSink};
