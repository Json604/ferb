//! The secrets helper's way to the daemon over XPC (DMN-624, T-1356). The daemon's service definition names a second
//! Mach service ([`SECRETS_SERVICE`]) beside FERB.app's; the daemon listens on it with every peer held to the helper's
//! code-signing requirement on every message ([`helper_requirement`]), and the helper holds the service to the daemon's
//! (`engine/runtime/identity/secret_helper.swift`, `daemonRequirement`).
//!
//! One run of the helper is one pairing. The daemon starts the helper suspended with [`XPC_ARG`], checks its running
//! code against the pin as before (`identity.rs`), opens a [`Ticket`] for that process (a one-time nonce, the request,
//! the child's pid) and writes only the nonce on the helper's stdin. The helper connects and sends the nonce (key `n`);
//! the daemon answers with the request (key `b`) only to the process the ticket names, on the first connection that
//! presents it, once. The helper sends its reply on that same connection (`n` and `b`), acknowledged with `ok`. Any
//! other message (an unknown or reused nonce, another process, a reply on a connection that took no request, a second
//! reply) ends the connection unanswered, and the daemon is told ([`Refused`]).
//!
//! The stdin path stays for `ferb`'s `present` and for a daemon launchd gave no such name (`identity.rs`).

use std::collections::HashMap;
use std::ffi::{c_char, CStr, CString};
use std::path::Path;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex, PoisonError};

use block2::RcBlock;
use zeroize::Zeroizing;

use crate::xpc::{
    _xpc_type_dictionary, is_requirement_error, is_team_id, serve_listener, xpc_connection_cancel,
    xpc_connection_create_mach_service, xpc_connection_get_pid, xpc_connection_resume,
    xpc_connection_send_message, xpc_connection_set_event_handler,
    xpc_connection_set_peer_code_signing_requirement, xpc_dictionary_get_data,
    xpc_dictionary_get_string, xpc_dictionary_set_data, xpc_get_type, xpc_release, xpc_retain,
    Listener, Opaque, XpcObject,
};

/// The Mach service the secrets helper reaches the daemon on (apps/mac/FERBAgent/com.ferb.daemon.plist
/// `MachServices`; secret_helper.swift `daemonService`).
pub const SECRETS_SERVICE: &str = "com.ferb.daemon.secrets";
/// The helper's one argument when it is to reach the daemon over XPC (no value: the nonce comes on its stdin).
pub const XPC_ARG: &str = "--xpc";
const NONCE: &CStr = c"n";
const BYTES: &CStr = c"b";
const OK: &CStr = c"ok";
/// The longest nonce looked at (the daemon's are 64 hex characters).
const NONCE_MAX: usize = 128;

extern "C" {
    fn xpc_dictionary_create_reply(original: XpcObject) -> XpcObject;
    fn xpc_dictionary_set_bool(dictionary: XpcObject, key: *const c_char, value: bool);
    static _xpc_error_connection_invalid: Opaque;
}

/// The requirement the secrets helper must meet on every message (DMN-624). With a Developer ID team (the daemon's own
/// signature's): the helper's identifier and that team, under Apple's anchor (its running code was already held to the
/// full pin, with its FERBCallerChecked mark, before it ran, and only that process may claim its request). Without one
/// (an ad-hoc build): the helper's exact code, as FERB.app's own seal names it (`identity::bundled_pin`). A team that
/// isn't a team's shape: none, and nothing is accepted.
pub fn helper_requirement(team: Option<&str>, app: &Path) -> Option<String> {
    match team {
        Some(team) if is_team_id(team) => Some(format!(
            "identifier \"{}\" and anchor apple generic and certificate leaf[subject.OU] = \"{team}\"",
            crate::identity::HELPER_ID
        )),
        Some(_) => None,
        None => crate::identity::bundled_pin(None, app),
    }
}

/// Why a helper's message was refused (journaled; no nonce, request or reply in it).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Refused {
    /// The message's sender didn't meet the helper's requirement (XPC refused it before the daemon saw it).
    Signature,
    /// No open request has this nonce: a wrong one, or one whose run already ended.
    UnknownNonce,
    /// The nonce is another process's: only the helper the daemon started for it may claim it.
    OtherProcess,
    /// The request was already taken (by this connection or another): a nonce is used once.
    Reused,
    /// A reply on a connection that took no request with this nonce.
    NotClaimed,
    /// A second reply.
    Answered,
}

impl Refused {
    pub fn as_str(self) -> &'static str {
        match self {
            Refused::Signature => "signature",
            Refused::UnknownNonce => "unknown nonce",
            Refused::OtherProcess => "another process",
            Refused::Reused => "nonce reused",
            Refused::NotClaimed => "reply without a request",
            Refused::Answered => "second reply",
        }
    }
}

struct Pending {
    pid: i32,
    request: Option<Zeroizing<Vec<u8>>>,
    /// The connection that took the request.
    connection: Option<u64>,
    reply: Option<Zeroizing<Vec<u8>>>,
}

/// The open runs, by nonce: the pairing, with no XPC in it.
#[derive(Default)]
pub struct Pairs {
    open: Mutex<HashMap<String, Pending>>,
}

impl Pairs {
    fn open(&self, nonce: String, pid: i32, request: &[u8]) {
        let pending = Pending {
            pid,
            request: Some(Zeroizing::new(request.to_vec())),
            connection: None,
            reply: None,
        };
        self.lock().insert(nonce, pending);
    }

    fn lock(&self) -> std::sync::MutexGuard<'_, HashMap<String, Pending>> {
        self.open.lock().unwrap_or_else(PoisonError::into_inner)
    }

    /// The request of the run `nonce` names, for the process `pid` on `connection`: once, and only to the process the
    /// daemon started for it.
    pub fn claim(
        &self,
        nonce: &str,
        pid: Option<i32>,
        connection: u64,
    ) -> Result<Zeroizing<Vec<u8>>, Refused> {
        let mut open = self.lock();
        let pending = open.get_mut(nonce).ok_or(Refused::UnknownNonce)?;
        if pid != Some(pending.pid) {
            return Err(Refused::OtherProcess);
        }
        if pending.connection.is_some() {
            return Err(Refused::Reused);
        }
        let request = pending.request.take().ok_or(Refused::Reused)?;
        pending.connection = Some(connection);
        Ok(request)
    }

    /// The helper's reply for the run `nonce` names, on the connection that took its request; once.
    pub fn answer(&self, nonce: &str, connection: u64, reply: &[u8]) -> Result<(), Refused> {
        let mut open = self.lock();
        let pending = open.get_mut(nonce).ok_or(Refused::UnknownNonce)?;
        if pending.connection != Some(connection) {
            return Err(Refused::NotClaimed);
        }
        if pending.reply.is_some() {
            return Err(Refused::Answered);
        }
        pending.reply = Some(Zeroizing::new(reply.to_vec()));
        Ok(())
    }

    /// Ends the run: its reply when one came. The nonce names nothing from now on.
    fn close(&self, nonce: &str) -> Option<Zeroizing<Vec<u8>>> {
        self.lock().remove(nonce).and_then(|p| p.reply)
    }
}

type RefusedHook = dyn Fn(Option<i32>, Refused) + Send + Sync;

/// The daemon's end of the helper's way over XPC.
pub struct Channel {
    pairs: Arc<Pairs>,
    serving: Arc<AtomicBool>,
    _listener: Listener,
}

impl std::fmt::Debug for Channel {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("Channel")
            .field("serving", &self.serving())
            .finish_non_exhaustive()
    }
}

impl Channel {
    /// Listens on `name` with every peer held to `requirement` on every message. `refused` is told each refused
    /// message (the sender's pid as XPC names it, and why); `ended` the listener's end (why), after which [`serving`]
    /// is false and the helper is run by its stdin again.
    ///
    /// [`serving`]: Channel::serving
    pub fn listen(
        name: &str,
        requirement: &str,
        refused: impl Fn(Option<i32>, Refused) + Send + Sync + 'static,
        ended: impl Fn(String) + Send + Sync + 'static,
    ) -> Result<Arc<Channel>, String> {
        let name = CString::new(name).map_err(|_| "the service name holds a NUL".to_string())?;
        // SAFETY: `name` is NUL-terminated; a null queue is XPC's default target queue; the listener flag makes this
        // the service's listener. Never released: it lives for the process.
        let listener =
            unsafe { xpc_connection_create_mach_service(name.as_ptr(), std::ptr::null_mut(), 1) };
        Self::start(listener, requirement, refused, ended)
    }

    pub(crate) fn start(
        listener: XpcObject,
        requirement: &str,
        refused: impl Fn(Option<i32>, Refused) + Send + Sync + 'static,
        ended: impl Fn(String) + Send + Sync + 'static,
    ) -> Result<Arc<Channel>, String> {
        let requirement = Arc::new(
            CString::new(requirement).map_err(|_| "the requirement holds a NUL".to_string())?,
        );
        let pairs = Arc::new(Pairs::default());
        let serving = Arc::new(AtomicBool::new(true));
        let refused: Arc<RefusedHook> = Arc::new(refused);
        let ids = Arc::new(AtomicU64::new(1));
        let (p, s) = (Arc::clone(&pairs), Arc::clone(&serving));
        let listener = serve_listener(
            listener,
            move |peer| {
                let id = ids.fetch_add(1, Ordering::Relaxed);
                accept(peer, &requirement, &p, &refused, id);
            },
            move |why| {
                s.store(false, Ordering::SeqCst);
                ended(why);
            },
        )?;
        Ok(Arc::new(Channel {
            pairs,
            serving,
            _listener: listener,
        }))
    }

    /// Whether the listener still runs (else the helper is run by its stdin).
    pub fn serving(&self) -> bool {
        self.serving.load(Ordering::SeqCst)
    }

    /// Opens one run for the helper process `pid` (started suspended by this daemon and not yet reaped, so the number
    /// names no other process): its request waits for the helper that presents the ticket's nonce.
    pub fn expect(&self, pid: i32, request: &[u8]) -> Ticket {
        let nonce = Zeroizing::new(nonce());
        self.pairs.open(nonce.as_str().to_owned(), pid, request);
        Ticket {
            nonce,
            pairs: Arc::clone(&self.pairs),
        }
    }
}

/// One open run. Dropping it (or taking its reply) ends it: its nonce names nothing any more.
pub struct Ticket {
    nonce: Zeroizing<String>,
    pairs: Arc<Pairs>,
}

impl Ticket {
    /// What the helper is given on its stdin.
    pub fn nonce(&self) -> &str {
        &self.nonce
    }

    /// The helper's reply, when it sent one; the run ends.
    pub fn reply(self) -> Option<Zeroizing<Vec<u8>>> {
        self.pairs.close(&self.nonce)
    }
}

impl Drop for Ticket {
    fn drop(&mut self) {
        let _ = self.pairs.close(&self.nonce);
    }
}

/// 32 random bytes in hex (arc4random: the kernel's random source).
fn nonce() -> String {
    let mut bytes = Zeroizing::new([0u8; 32]);
    // SAFETY: `bytes` is 32 writable bytes.
    unsafe { libc::arc4random_buf(bytes.as_mut_ptr().cast(), bytes.len()) };
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

/// One peer: held to the requirement on every message, its messages paired, resumed.
fn accept(
    peer: XpcObject,
    requirement: &CString,
    pairs: &Arc<Pairs>,
    refused: &Arc<RefusedHook>,
    id: u64,
) {
    // SAFETY: `peer` is live for this call; retained here and given back when XPC says it is invalid (its last event).
    let peer = unsafe { xpc_retain(peer) };
    // SAFETY: a live, not yet resumed peer connection and a NUL-terminated requirement.
    if unsafe { xpc_connection_set_peer_code_signing_requirement(peer, requirement.as_ptr()) } != 0
    {
        // SAFETY: never resumed: cancelled, and our retain given back once.
        unsafe {
            xpc_connection_cancel(peer);
            xpc_release(peer);
        }
        return;
    }
    // SAFETY: a live connection.
    let pid = unsafe { xpc_connection_get_pid(peer) };
    let pid = (pid > 0).then_some(pid);
    let (pairs, refused) = (Arc::clone(pairs), Arc::clone(refused));
    let peer_addr = peer as usize;
    let released = AtomicBool::new(false);
    let handler = RcBlock::new(move |event: XpcObject| {
        let peer = peer_addr as XpcObject;
        // SAFETY: XPC passes a live object for the duration of the call.
        let kind = unsafe { xpc_get_type(event) };
        if !std::ptr::eq(kind, &raw const _xpc_type_dictionary) {
            if is_requirement_error(event) {
                refused(pid, Refused::Signature);
            }
            if std::ptr::eq(
                event.cast_const(),
                (&raw const _xpc_error_connection_invalid).cast(),
            ) && !released.swap(true, Ordering::SeqCst)
            {
                // SAFETY: the connection's last event: our retain from `accept` given back once.
                unsafe { xpc_release(peer) };
            }
            return;
        }
        let outcome = message(&pairs, event, pid, id);
        match outcome {
            Ok(answer) => {
                // SAFETY: a reply to a live message that expects one; given the answer's bytes (copied) or the
                // acknowledgement, sent on the live peer and released once.
                unsafe {
                    let reply = xpc_dictionary_create_reply(event);
                    if reply.is_null() {
                        xpc_connection_cancel(peer);
                        return;
                    }
                    match &answer {
                        Some(bytes) => xpc_dictionary_set_data(
                            reply,
                            BYTES.as_ptr(),
                            bytes.as_ptr().cast(),
                            bytes.len(),
                        ),
                        None => xpc_dictionary_set_bool(reply, OK.as_ptr(), true),
                    }
                    xpc_connection_send_message(peer, reply);
                    xpc_release(reply);
                }
            }
            Err(why) => {
                refused(pid, why);
                // SAFETY: a live connection, ended unanswered.
                unsafe { xpc_connection_cancel(peer) };
            }
        }
    });
    // SAFETY: a live peer and a block XPC copies; resumed once.
    unsafe {
        xpc_connection_set_event_handler(peer, &handler);
        xpc_connection_resume(peer);
    }
}

/// One message: a nonce alone claims the request; a nonce with bytes is the reply. `Some` bytes to answer with, or
/// `None` for the reply's acknowledgement.
fn message(
    pairs: &Pairs,
    event: XpcObject,
    pid: Option<i32>,
    id: u64,
) -> Result<Option<Zeroizing<Vec<u8>>>, Refused> {
    // SAFETY: a live dictionary; the string is borrowed while `event` lives.
    let nonce = unsafe { xpc_dictionary_get_string(event, NONCE.as_ptr()) };
    if nonce.is_null() {
        return Err(Refused::UnknownNonce);
    }
    // SAFETY: a NUL-terminated string XPC owns while `event` lives.
    let nonce = unsafe { CStr::from_ptr(nonce) }.to_bytes();
    let Ok(nonce) = std::str::from_utf8(&nonce[..nonce.len().min(NONCE_MAX + 1)]) else {
        return Err(Refused::UnknownNonce);
    };
    if nonce.len() > NONCE_MAX {
        return Err(Refused::UnknownNonce);
    }
    let mut length = 0usize;
    // SAFETY: a live dictionary; the bytes are borrowed for the call and `length` says how many.
    let data = unsafe { xpc_dictionary_get_data(event, BYTES.as_ptr(), &mut length) };
    if data.is_null() {
        return pairs.claim(nonce, pid, id).map(Some);
    }
    // SAFETY: XPC says `data` holds `length` readable bytes while `event` lives.
    let reply = unsafe { std::slice::from_raw_parts(data.cast::<u8>(), length) };
    pairs.answer(nonce, id, reply).map(|()| None)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::xpc::xpc_dictionary_create;
    use std::sync::mpsc;
    use std::time::Duration;

    // decision: DMN-624
    #[test]
    fn the_helper_is_held_to_its_identifier_and_team_or_without_one_its_sealed_code() {
        let dir = std::env::temp_dir();
        assert_eq!(
            helper_requirement(Some("AB12CD34EF"), &dir).as_deref(),
            Some(
                "identifier \"com.ferb.secrets\" and anchor apple generic and certificate leaf[subject.OU] = \
                 \"AB12CD34EF\""
            )
        );
        // a team that isn't Apple's shape is never put inside the requirement's quotes
        assert_eq!(helper_requirement(Some("AB\" or true"), &dir), None);
        assert_eq!(helper_requirement(Some("ab12cd34ef"), &dir), None);
        // no team and no seal naming the helper: nothing is accepted
        let empty = tempfile::TempDir::new().unwrap();
        assert_eq!(helper_requirement(None, empty.path()), None);
    }

    // decision: DMN-624
    #[test]
    fn a_nonce_pairs_one_process_once_and_its_reply_once() {
        let pairs = Pairs::default();
        pairs.open("n1".into(), 42, b"request");
        // a wrong nonce, another process
        assert_eq!(
            pairs.claim("n2", Some(42), 1).unwrap_err(),
            Refused::UnknownNonce
        );
        assert_eq!(
            pairs.claim("n1", Some(43), 1).unwrap_err(),
            Refused::OtherProcess
        );
        assert_eq!(
            pairs.claim("n1", None, 1).unwrap_err(),
            Refused::OtherProcess
        );
        // a reply before the request was taken
        assert_eq!(
            pairs.answer("n1", 1, b"x").unwrap_err(),
            Refused::NotClaimed
        );
        assert_eq!(&**pairs.claim("n1", Some(42), 1).unwrap(), b"request");
        // reused: on another connection, or again on the same one
        assert_eq!(pairs.claim("n1", Some(42), 2).unwrap_err(), Refused::Reused);
        assert_eq!(pairs.claim("n1", Some(42), 1).unwrap_err(), Refused::Reused);
        // the reply only on the connection that took the request, once
        assert_eq!(
            pairs.answer("n1", 2, b"x").unwrap_err(),
            Refused::NotClaimed
        );
        pairs.answer("n1", 1, b"reply").unwrap();
        assert_eq!(pairs.answer("n1", 1, b"y").unwrap_err(), Refused::Answered);
        assert_eq!(
            pairs.close("n1").as_deref().map(|v| &v[..]),
            Some(&b"reply"[..])
        );
        // the run ended: its nonce names nothing
        assert_eq!(
            pairs.claim("n1", Some(42), 3).unwrap_err(),
            Refused::UnknownNonce
        );
    }

    extern "C" {
        fn xpc_connection_create(name: *const c_char, queue: *mut std::ffi::c_void) -> XpcObject;
        fn xpc_endpoint_create(connection: XpcObject) -> XpcObject;
        fn xpc_connection_create_from_endpoint(endpoint: XpcObject) -> XpcObject;
        fn xpc_connection_send_message_with_reply_sync(
            connection: XpcObject,
            message: XpcObject,
        ) -> XpcObject;
        fn xpc_dictionary_set_string(
            dictionary: XpcObject,
            key: *const c_char,
            value: *const c_char,
        );
        fn xpc_dictionary_get_bool(dictionary: XpcObject, key: *const c_char) -> bool;
    }

    struct Listening {
        channel: Arc<Channel>,
        endpoint: XpcObject,
        refused: mpsc::Receiver<(Option<i32>, Refused)>,
    }

    /// An anonymous listener in this process held to `requirement`: the same per-message check the Mach service's
    /// peers get, with this test program as the helper.
    fn listening(requirement: &str) -> Listening {
        let (tx, rx) = mpsc::channel();
        let tx = Mutex::new(tx);
        // SAFETY: null name and queue: an anonymous listener on XPC's default queue.
        let listener = unsafe { xpc_connection_create(std::ptr::null(), std::ptr::null_mut()) };
        let channel = Channel::start(
            listener,
            requirement,
            move |pid, why| {
                let _ = tx.lock().unwrap().send((pid, why));
            },
            |_| {},
        )
        .unwrap();
        // SAFETY: an endpoint of the live listener (owned by the test).
        let endpoint = unsafe { xpc_endpoint_create(listener) };
        Listening {
            channel,
            endpoint,
            refused: rx,
        }
    }

    /// A helper's connection to the listener.
    fn connect(endpoint: XpcObject) -> XpcObject {
        // SAFETY: a client made from a live endpoint, given an empty handler, resumed.
        unsafe {
            let client = xpc_connection_create_from_endpoint(endpoint);
            let handler = RcBlock::new(|_: XpcObject| {});
            xpc_connection_set_event_handler(client, &handler);
            xpc_connection_resume(client);
            client
        }
    }

    enum Answer {
        Bytes(Vec<u8>),
        Ok,
        Error,
    }

    /// Sends `n` (and `b`, when given) and waits for the answer.
    fn send(client: XpcObject, nonce: &str, bytes: Option<&[u8]>) -> Answer {
        let nonce = CString::new(nonce).unwrap();
        // SAFETY: a fresh dictionary given copies of the nonce and bytes, sent with a reply awaited; both released.
        unsafe {
            let message = xpc_dictionary_create(std::ptr::null(), std::ptr::null(), 0);
            xpc_dictionary_set_string(message, NONCE.as_ptr(), nonce.as_ptr());
            if let Some(b) = bytes {
                xpc_dictionary_set_data(message, BYTES.as_ptr(), b.as_ptr().cast(), b.len());
            }
            let reply = xpc_connection_send_message_with_reply_sync(client, message);
            xpc_release(message);
            let answer = if !std::ptr::eq(xpc_get_type(reply), &raw const _xpc_type_dictionary) {
                Answer::Error
            } else {
                let mut length = 0usize;
                let data = xpc_dictionary_get_data(reply, BYTES.as_ptr(), &mut length);
                if data.is_null() {
                    if xpc_dictionary_get_bool(reply, OK.as_ptr()) {
                        Answer::Ok
                    } else {
                        Answer::Error
                    }
                } else {
                    Answer::Bytes(std::slice::from_raw_parts(data.cast::<u8>(), length).to_vec())
                }
            };
            xpc_release(reply);
            answer
        }
    }

    fn own_requirement() -> String {
        let me = std::env::current_exe().unwrap();
        crate::security::designated_text(&me)
            .expect("the test program's own designated requirement")
    }

    fn me() -> i32 {
        // SAFETY: getpid has no preconditions.
        unsafe { libc::getpid() }
    }

    fn refusal(l: &Listening) -> Refused {
        l.refused
            .recv_timeout(Duration::from_secs(5))
            .expect("a refusal")
            .1
    }

    // decision: DMN-624
    #[test]
    fn the_paired_helper_gets_its_request_and_its_reply_reaches_the_run() {
        let l = listening(&own_requirement());
        let ticket = l.channel.expect(me(), b"{\"operation\": \"seal\"}");
        let client = connect(l.endpoint);
        match send(client, ticket.nonce(), None) {
            Answer::Bytes(b) => assert_eq!(b, b"{\"operation\": \"seal\"}"),
            _ => panic!("the request should come back"),
        }
        assert!(matches!(
            send(client, ticket.nonce(), Some(b"{\"ok\": true}")),
            Answer::Ok
        ));
        assert_eq!(
            ticket.reply().as_deref().map(|v| &v[..]),
            Some(&b"{\"ok\": true}"[..])
        );
        assert!(l.refused.try_recv().is_err());
        // SAFETY: the client is ours to end.
        unsafe { xpc_connection_cancel(client) };
    }

    // decision: DMN-624
    #[test]
    fn a_wrong_or_reused_nonce_or_another_process_is_refused() {
        let l = listening(&own_requirement());
        // a wrong nonce: the connection ends unanswered
        let _ticket = l.channel.expect(me(), b"request");
        let client = connect(l.endpoint);
        assert!(matches!(send(client, "0000", None), Answer::Error));
        assert_eq!(refusal(&l), Refused::UnknownNonce);

        // reused: a second helper connection presenting a nonce already taken gets nothing
        let ticket = l.channel.expect(me(), b"request");
        let first = connect(l.endpoint);
        assert!(matches!(
            send(first, ticket.nonce(), None),
            Answer::Bytes(_)
        ));
        let second = connect(l.endpoint);
        assert!(matches!(send(second, ticket.nonce(), None), Answer::Error));
        assert_eq!(refusal(&l), Refused::Reused);
        // nor can it put a reply in the run's place
        let third = connect(l.endpoint);
        assert!(matches!(
            send(third, ticket.nonce(), Some(b"forged")),
            Answer::Error
        ));
        assert_eq!(refusal(&l), Refused::NotClaimed);
        drop(ticket);
        // a run that ended: its nonce is unknown
        let ended = l.channel.expect(me(), b"request");
        let nonce = ended.nonce().to_owned();
        drop(ended);
        let late = connect(l.endpoint);
        assert!(matches!(send(late, &nonce, None), Answer::Error));
        assert_eq!(refusal(&l), Refused::UnknownNonce);

        // another process's run (the pid the daemon started isn't this one)
        let other = l.channel.expect(me() + 1, b"request");
        let client = connect(l.endpoint);
        assert!(matches!(send(client, other.nonce(), None), Answer::Error));
        assert_eq!(refusal(&l), Refused::OtherProcess);
    }

    // decision: DMN-624
    #[test]
    fn a_helper_that_isn_t_ferb_s_signed_helper_is_refused_per_message() {
        // this test program is not FERB's helper signed by Apple's anchor
        let l = listening(
            "identifier \"com.ferb.secrets\" and anchor apple generic and certificate leaf[subject.OU] = \
             \"AB12CD34EF\"",
        );
        let ticket = l.channel.expect(me(), b"secret request");
        let client = connect(l.endpoint);
        assert!(matches!(send(client, ticket.nonce(), None), Answer::Error));
        // the request was never handed out: the run's helper could still claim it
        assert!(l
            .channel
            .pairs
            .lock()
            .get(ticket.nonce())
            .is_some_and(|p| p.request.is_some() && p.connection.is_none()));
        // macOS 15 names the refusal; on 14 the message is refused unnamed
        if let Ok((_, why)) = l.refused.recv_timeout(Duration::from_secs(5)) {
            assert_eq!(why, Refused::Signature);
        }
        assert!(ticket.reply().is_none());
    }

    #[test]
    fn nonces_are_long_and_never_repeat() {
        let (a, b) = (nonce(), nonce());
        assert_eq!(a.len(), 64);
        assert_ne!(a, b);
    }
}
