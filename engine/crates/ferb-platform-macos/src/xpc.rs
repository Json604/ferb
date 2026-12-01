//! FERB.app's way to the daemon over XPC (DMN-624, T-1356). The daemon's service definition names a Mach service
//! ([`APP_SERVICE`]); the daemon listens on it and the system holds every peer to FERB.app's code-signing requirement
//! on every message (`xpc_connection_set_peer_code_signing_requirement`, macOS 12; FERB's minimum is 14.2). A message
//! from anything else never reaches the daemon: the connection gets `XPC_ERROR_PEER_CODE_SIGNING_REQUIREMENT` and ends.
//!
//! The bytes are the RPC's own: each XPC message carries a piece of the same newline-delimited JSON-RPC stream the
//! socket carries (key [`BYTES`]). Each peer connection is bridged to one end of a socket pair, and the other end is
//! served by `ferb_rpc::Server::serve` as `Vouched::App`, so hello, roles, frames, streams and handlers are the
//! socket's, byte for byte.
//!
//! Whether launchd gave the daemon the name ([`name_declared`]) is what decides the cutover
//! (`ferb_rpc::transport::cutover`): a service registered by an older FERB and kept has no such name.

use std::ffi::{c_char, c_int, c_void, CStr, CString};
use std::io::{Read, Write};
use std::os::unix::net::UnixStream;
use std::sync::Arc;

use block2::RcBlock;

/// The Mach service FERB.app's calls come in on (apps/mac/FERBAgent/com.ferb.daemon.plist `MachServices`; FERB.app's
/// DaemonRPC asks for the same name).
pub const APP_SERVICE: &str = "com.ferb.daemon.rpc";
/// The key of the one data value each message carries: a piece of the RPC's byte stream.
pub const BYTES: &str = "b";
/// FERB.app's bundle id.
pub const APP_ID: &str = ferb_rpc::app_peer::APP_ID;

pub(crate) type XpcObject = *mut c_void;

#[repr(C)]
pub(crate) struct Opaque {
    _private: [u8; 0],
}

const LISTENER: u64 = 1; // XPC_CONNECTION_MACH_SERVICE_LISTENER
const ERROR_DESCRIPTION: &CStr = c"XPCErrorDescription"; // XPC_ERROR_KEY_DESCRIPTION

extern "C" {
    pub(crate) static _xpc_type_connection: Opaque;
    pub(crate) static _xpc_type_dictionary: Opaque;
    pub(crate) static _xpc_type_error: Opaque;
    pub(crate) fn xpc_connection_create_mach_service(
        name: *const c_char,
        queue: *mut c_void,
        flags: u64,
    ) -> XpcObject;
    pub(crate) fn xpc_connection_set_event_handler(
        connection: XpcObject,
        handler: &block2::Block<dyn Fn(XpcObject)>,
    );
    pub(crate) fn xpc_connection_set_peer_code_signing_requirement(
        connection: XpcObject,
        requirement: *const c_char,
    ) -> c_int;
    pub(crate) fn xpc_connection_resume(connection: XpcObject);
    pub(crate) fn xpc_connection_cancel(connection: XpcObject);
    pub(crate) fn xpc_connection_send_message(connection: XpcObject, message: XpcObject);
    pub(crate) fn xpc_connection_get_pid(connection: XpcObject) -> libc::pid_t;
    pub(crate) fn xpc_get_type(object: XpcObject) -> *const Opaque;
    pub(crate) fn xpc_dictionary_create(
        keys: *const *const c_char,
        values: *const XpcObject,
        count: usize,
    ) -> XpcObject;
    pub(crate) fn xpc_dictionary_set_data(
        dictionary: XpcObject,
        key: *const c_char,
        bytes: *const c_void,
        length: usize,
    );
    pub(crate) fn xpc_dictionary_get_data(
        dictionary: XpcObject,
        key: *const c_char,
        length: *mut usize,
    ) -> *const c_void;
    pub(crate) fn xpc_dictionary_get_string(
        dictionary: XpcObject,
        key: *const c_char,
    ) -> *const c_char;
    pub(crate) fn xpc_retain(object: XpcObject) -> XpcObject;
    pub(crate) fn xpc_release(object: XpcObject);

    pub(crate) static bootstrap_port: libc::mach_port_t;
    pub(crate) fn bootstrap_look_up(
        bp: libc::mach_port_t,
        name: *const c_char,
        port: *mut libc::mach_port_t,
    ) -> libc::kern_return_t;
    pub(crate) static mach_task_self_: libc::mach_port_t;
    pub(crate) fn mach_port_deallocate(
        task: libc::mach_port_t,
        name: libc::mach_port_t,
    ) -> libc::kern_return_t;
}

/// The code-signing requirement FERB.app must meet on every message (DMN-624). With a Developer ID team (the daemon's
/// own signature's): FERB.app's identifier and that team, under Apple's anchor. Without one (a developer's ad-hoc or
/// self-certified build): FERB.app's own designated requirement as its signature states it (for an ad-hoc build, its
/// exact code hash). Neither: none, and nothing is accepted (fails closed).
pub fn app_requirement(team: Option<&str>, designated: Option<&str>) -> Option<String> {
    if let Some(team) = team.filter(|t| is_team_id(t)) {
        return Some(format!(
            "identifier \"{APP_ID}\" and anchor apple generic and certificate leaf[subject.OU] = \"{team}\""
        ));
    }
    designated
        .map(str::trim)
        .filter(|d| !d.is_empty())
        .map(|d| d.strip_prefix("designated => ").unwrap_or(d).to_owned())
}

/// A Developer ID team id as Apple writes it: ten capital letters and digits (it goes into a requirement's quotes).
pub(crate) fn is_team_id(team: &str) -> bool {
    team.len() == 10
        && team
            .bytes()
            .all(|b| b.is_ascii_uppercase() || b.is_ascii_digit())
}

/// Whether launchd has `name` in this process's bootstrap namespace: the daemon's service definition declares it
/// (the job's `MachServices`). A service registered by a FERB from before T-1356 and kept doesn't.
pub fn name_declared(name: &str) -> bool {
    let Ok(name) = CString::new(name) else {
        return false;
    };
    let mut port: libc::mach_port_t = 0;
    // SAFETY: `bootstrap_port` is libSystem's global for this process's bootstrap port, read once; `name` is a
    // NUL-terminated string and `port` a valid place for one port name.
    let status = unsafe { bootstrap_look_up(bootstrap_port, name.as_ptr(), &mut port) };
    if status == 0 && port != 0 {
        // SAFETY: the lookup gave this task one send right named `port`; it is released once.
        unsafe { mach_port_deallocate(mach_task_self_, port) };
    }
    status == 0
}

/// What the listener tells the daemon.
pub struct Hooks {
    /// A peer that met the requirement connected: serve this end of its byte stream as FERB.app's (its pid).
    pub serve: Box<dyn Fn(UnixStream, Option<i32>) + Send + Sync>,
    /// A peer's message didn't meet FERB.app's requirement (its pid): the connection ended unanswered.
    pub refused: Box<dyn Fn(Option<i32>) + Send + Sync>,
    /// The listener itself ended (launchd took the name away, or it never was ours): why.
    pub ended: Box<dyn Fn(String) + Send + Sync>,
}

/// A running listener. Dropping it doesn't stop it: the daemon's listener lives as long as the daemon.
pub struct Listener {
    _connection: usize,
}

/// Starts listening on `name` with every peer held to `requirement` on every message. Fails when the requirement or
/// the name can't be used.
pub fn listen(name: &str, requirement: &str, hooks: Hooks) -> Result<Listener, String> {
    let name_c = CString::new(name).map_err(|_| "the service name holds a NUL".to_string())?;
    // SAFETY: `name_c` is NUL-terminated; a null queue is XPC's default target queue; the listener flag makes this
    // the service's listener. The result is an owned connection (never released: it lives for the process).
    let listener = unsafe {
        xpc_connection_create_mach_service(name_c.as_ptr(), std::ptr::null_mut(), LISTENER)
    };
    start(listener, requirement, hooks)
}

/// Runs `listener` (a Mach service's, or an anonymous one in tests) with every peer held to `requirement`.
fn start(listener: XpcObject, requirement: &str, hooks: Hooks) -> Result<Listener, String> {
    if listener.is_null() {
        return Err("XPC gave no listener".into());
    }
    let requirement =
        Arc::new(CString::new(requirement).map_err(|_| "the requirement holds a NUL".to_string())?);
    let hooks = Arc::new(hooks);
    let ending = Arc::clone(&hooks);
    serve_listener(
        listener,
        move |peer| accept(peer, &requirement, &hooks),
        move |why| (ending.ended)(why),
    )
}

/// Runs `listener`: each new peer connection to `on_peer` (live for the call; not yet resumed), the listener's own end
/// to `ended` (why). The secrets helper's listener (`secrets_xpc`) shares it.
pub(crate) fn serve_listener(
    listener: XpcObject,
    on_peer: impl Fn(XpcObject) + Send + Sync + 'static,
    ended: impl Fn(String) + Send + Sync + 'static,
) -> Result<Listener, String> {
    if listener.is_null() {
        return Err("XPC gave no listener".into());
    }
    let handler = RcBlock::new(move |event: XpcObject| {
        // SAFETY: XPC passes a live object for the duration of the call.
        let kind = unsafe { xpc_get_type(event) };
        if std::ptr::eq(kind, &raw const _xpc_type_connection) {
            on_peer(event);
        } else if std::ptr::eq(kind, &raw const _xpc_type_error) {
            ended(describe(event));
        }
    });
    // SAFETY: a live listener and a block XPC copies; resumed once.
    unsafe {
        xpc_connection_set_event_handler(listener, &handler);
        xpc_connection_resume(listener);
    }
    Ok(Listener {
        _connection: listener as usize,
    })
}

/// Whether `event` is XPC's peer-requirement error. That error object exists from macOS 15 (FERB runs from 14.2): it is
/// found by name at run time, never linked, so the daemon still loads on 14, where a refused message ends the
/// connection with no error of its own (the refusal then goes unrecorded; the message is still never delivered).
pub(crate) fn is_requirement_error(event: XpcObject) -> bool {
    static ERROR: std::sync::OnceLock<usize> = std::sync::OnceLock::new();
    let error = *ERROR.get_or_init(|| {
        // SAFETY: dlsym with RTLD_DEFAULT and a NUL-terminated name only reads the loaded images' symbol tables.
        unsafe {
            libc::dlsym(
                libc::RTLD_DEFAULT,
                c"_xpc_error_peer_code_signing_requirement".as_ptr(),
            ) as usize
        }
    });
    error != 0 && event as usize == error
}

/// An XPC error's description (no secret is ever in one).
pub(crate) fn describe(error: XpcObject) -> String {
    // SAFETY: `error` is a live XPC dictionary (an error); the returned string is borrowed for the call.
    let text = unsafe { xpc_dictionary_get_string(error, ERROR_DESCRIPTION.as_ptr()) };
    if text.is_null() {
        return "an XPC error".into();
    }
    // SAFETY: a NUL-terminated string XPC owns while `error` lives.
    unsafe { CStr::from_ptr(text) }
        .to_string_lossy()
        .into_owned()
}

/// One peer: held to the requirement, bridged to a socket pair, resumed.
fn accept(peer: XpcObject, requirement: &CString, hooks: &Arc<Hooks>) {
    // SAFETY: `peer` is live for this call; retained here and released by the pump thread when it ends.
    let peer = unsafe { xpc_retain(peer) };
    // SAFETY: a live, not yet resumed peer connection and a NUL-terminated requirement.
    let set =
        unsafe { xpc_connection_set_peer_code_signing_requirement(peer, requirement.as_ptr()) };
    let pair = UnixStream::pair();
    let (Ok((served, pump)), 0) = (pair, set) else {
        // SAFETY: the peer is cancelled and our retain given back; it was never resumed.
        unsafe {
            xpc_connection_cancel(peer);
            xpc_release(peer);
        }
        return;
    };
    // SAFETY: a live connection.
    let pid = unsafe { xpc_connection_get_pid(peer) };
    let pid = (pid > 0).then_some(pid);
    let Ok(inbound) = pump.try_clone() else {
        // SAFETY: as above.
        unsafe {
            xpc_connection_cancel(peer);
            xpc_release(peer);
        }
        return;
    };
    let inbound = Arc::new(std::sync::Mutex::new(inbound));
    let refused_hooks = Arc::clone(hooks);
    let handler = RcBlock::new(move |event: XpcObject| {
        // SAFETY: XPC passes a live object for the duration of the call.
        let kind = unsafe { xpc_get_type(event) };
        let mut inbound = inbound
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        if std::ptr::eq(kind, &raw const _xpc_type_dictionary) {
            let mut length = 0usize;
            // SAFETY: a live dictionary; the bytes are borrowed for the call and `length` says how many.
            let data = unsafe { xpc_dictionary_get_data(event, c"b".as_ptr(), &mut length) };
            if !data.is_null() && length > 0 {
                // SAFETY: XPC says `data` holds `length` readable bytes while `event` lives.
                let bytes = unsafe { std::slice::from_raw_parts(data.cast::<u8>(), length) };
                if inbound.write_all(bytes).is_ok() {
                    return;
                }
            }
            // a message without bytes isn't FERB.app's protocol: the connection ends
            let _ = inbound.shutdown(std::net::Shutdown::Both);
        } else {
            if is_requirement_error(event) {
                (refused_hooks.refused)(pid);
            }
            // any error: the connection is over; the server sees the end of its stream
            let _ = inbound.shutdown(std::net::Shutdown::Both);
        }
    });
    // SAFETY: a live peer and a block XPC copies; resumed once.
    unsafe {
        xpc_connection_set_event_handler(peer, &handler);
        xpc_connection_resume(peer);
    }
    (hooks.serve)(served, pid);
    let peer_addr = peer as usize;
    let spawned = std::thread::Builder::new()
        .name("ferb-xpc-peer".into())
        .spawn(move || outbound(peer_addr as XpcObject, pump));
    if spawned.is_err() {
        // SAFETY: the peer is ours to end; our retain is given back once.
        unsafe {
            xpc_connection_cancel(peer);
            xpc_release(peer);
        }
    }
}

/// The server's replies, read from the pair and sent to the peer as messages, until either side ends.
fn outbound(peer: XpcObject, mut pump: UnixStream) {
    let mut buf = vec![0u8; 64 * 1024];
    let key = c"b";
    loop {
        let n = match pump.read(&mut buf) {
            Ok(0) => break,
            Ok(n) => n,
            Err(e) if e.kind() == std::io::ErrorKind::Interrupted => continue,
            Err(_) => break,
        };
        // SAFETY: an empty dictionary is made, given `n` bytes of `buf` (copied), sent on the live peer and
        // released once.
        unsafe {
            let message = xpc_dictionary_create(std::ptr::null(), std::ptr::null(), 0);
            if message.is_null() {
                break;
            }
            xpc_dictionary_set_data(message, key.as_ptr(), buf.as_ptr().cast(), n);
            xpc_connection_send_message(peer, message);
            xpc_release(message);
        }
    }
    // SAFETY: the peer is cancelled (its handler gets its last event) and the retain from `accept` given back.
    unsafe {
        xpc_connection_cancel(peer);
        xpc_release(peer);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    // decision: DMN-624
    #[test]
    fn a_team_build_holds_the_peer_to_ferb_app_s_identifier_and_team() {
        assert_eq!(
            app_requirement(Some("8N7RNGH974"), Some("cdhash H\"00\"")).as_deref(),
            Some(
                "identifier \"com.ferb.FERB\" and anchor apple generic and certificate leaf[subject.OU] = \
                 \"8N7RNGH974\""
            )
        );
    }

    // decision: DMN-624
    #[test]
    fn without_a_team_the_app_s_own_designated_requirement_and_without_either_nothing() {
        assert_eq!(
            app_requirement(None, Some("designated => cdhash H\"ab12\"")).as_deref(),
            Some("cdhash H\"ab12\"")
        );
        assert_eq!(
            app_requirement(
                None,
                Some("identifier \"com.ferb.FERB\" and cdhash H\"ab\"")
            )
            .as_deref(),
            Some("identifier \"com.ferb.FERB\" and cdhash H\"ab\"")
        );
        assert_eq!(app_requirement(None, None), None);
        assert_eq!(app_requirement(None, Some("  ")), None);
        // a team that isn't Apple's shape is never put inside the requirement's quotes
        assert_eq!(app_requirement(Some("X\" or true"), None), None);
        assert_eq!(
            app_requirement(Some("abc"), Some("cdhash H\"01\"")).as_deref(),
            Some("cdhash H\"01\"")
        );
    }

    #[test]
    fn a_name_launchd_never_heard_of_is_not_declared() {
        assert!(!name_declared("com.ferb.daemon.rpc.test-no-such-name"));
    }

    extern "C" {
        fn xpc_connection_create(name: *const c_char, queue: *mut c_void) -> XpcObject;
        fn xpc_endpoint_create(connection: XpcObject) -> XpcObject;
        fn xpc_connection_create_from_endpoint(endpoint: XpcObject) -> XpcObject;
    }

    use std::sync::mpsc;
    use std::time::Duration;

    enum Seen {
        Bytes(Vec<u8>),
        Error,
    }

    /// An anonymous listener in this process held to `requirement`, and a client connected to it through its
    /// endpoint: the same per-message check a Mach service's peers get, with this test program as the peer.
    fn pair(
        requirement: &str,
    ) -> (
        XpcObject,
        mpsc::Receiver<Seen>,
        mpsc::Receiver<UnixStream>,
        mpsc::Receiver<Option<i32>>,
    ) {
        let (served_tx, served_rx) = mpsc::channel();
        let (refused_tx, refused_rx) = mpsc::channel();
        let served_tx = std::sync::Mutex::new(served_tx);
        let refused_tx = std::sync::Mutex::new(refused_tx);
        // SAFETY: null name and queue: an anonymous listener on XPC's default queue.
        let listener = unsafe { xpc_connection_create(std::ptr::null(), std::ptr::null_mut()) };
        start(
            listener,
            requirement,
            Hooks {
                serve: Box::new(move |stream, _pid| {
                    let _ = served_tx.lock().unwrap().send(stream);
                }),
                refused: Box::new(move |pid| {
                    let _ = refused_tx.lock().unwrap().send(pid);
                }),
                ended: Box::new(|_| {}),
            },
        )
        .unwrap();
        // SAFETY: an endpoint of the live listener, and a client made from it (both owned by the test).
        let client = unsafe {
            let endpoint = xpc_endpoint_create(listener);
            xpc_connection_create_from_endpoint(endpoint)
        };
        let (seen_tx, seen_rx) = mpsc::channel();
        let seen_tx = std::sync::Mutex::new(seen_tx);
        let handler = RcBlock::new(move |event: XpcObject| {
            // SAFETY: a live object for the call.
            let kind = unsafe { xpc_get_type(event) };
            let seen = if std::ptr::eq(kind, &raw const _xpc_type_dictionary) {
                let mut length = 0usize;
                // SAFETY: a live dictionary; `length` bytes borrowed for the call.
                let data = unsafe { xpc_dictionary_get_data(event, c"b".as_ptr(), &mut length) };
                // SAFETY: as XPC says.
                Seen::Bytes(
                    unsafe { std::slice::from_raw_parts(data.cast::<u8>(), length) }.to_vec(),
                )
            } else {
                Seen::Error
            };
            let _ = seen_tx.lock().unwrap().send(seen);
        });
        // SAFETY: a live client and a block XPC copies.
        unsafe {
            xpc_connection_set_event_handler(client, &handler);
            xpc_connection_resume(client);
        }
        (client, seen_rx, served_rx, refused_rx)
    }

    fn send(client: XpcObject, bytes: &[u8]) {
        // SAFETY: a fresh dictionary given a copy of `bytes`, sent and released.
        unsafe {
            let message = xpc_dictionary_create(std::ptr::null(), std::ptr::null(), 0);
            xpc_dictionary_set_data(message, c"b".as_ptr(), bytes.as_ptr().cast(), bytes.len());
            xpc_connection_send_message(client, message);
            xpc_release(message);
        }
    }

    fn own_requirement() -> String {
        let me = std::env::current_exe().unwrap();
        crate::security::designated_text(&me)
            .expect("the test program's own designated requirement")
    }

    // decision: DMN-624
    #[test]
    fn a_peer_that_meets_the_requirement_gets_the_rpc_bytes_both_ways() {
        let (client, seen, served, refused) = pair(&own_requirement());
        send(
            client,
            b"{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"auth.hello\"}\n",
        );
        let mut stream = served.recv_timeout(Duration::from_secs(5)).expect("served");
        let mut got = vec![0u8; 256];
        stream
            .set_read_timeout(Some(Duration::from_secs(5)))
            .unwrap();
        let n = stream.read(&mut got).unwrap();
        assert_eq!(
            &got[..n],
            b"{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"auth.hello\"}\n"
        );
        stream.write_all(b"{\"result\":{}}\n").unwrap();
        match seen.recv_timeout(Duration::from_secs(5)).unwrap() {
            Seen::Bytes(b) => assert_eq!(b, b"{\"result\":{}}\n"),
            Seen::Error => panic!("the reply should arrive"),
        }
        assert!(refused.try_recv().is_err());
        // SAFETY: the client is ours to end.
        unsafe { xpc_connection_cancel(client) };
    }

    // decision: DMN-624
    #[test]
    fn a_peer_that_isn_t_ferb_app_never_reaches_the_server() {
        // this test program is not FERB.app signed by Apple's anchor
        let (client, seen, served, refused) = pair(
            "identifier \"com.ferb.FERB\" and anchor apple generic and certificate leaf[subject.OU] = \"8N7RNGH974\"",
        );
        send(
            client,
            b"{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"auth.hello\"}\n",
        );
        refused
            .recv_timeout(Duration::from_secs(5))
            .expect("the message is refused");
        // whatever the server end was given, nothing of the message reached it
        if let Ok(mut stream) = served.recv_timeout(Duration::from_millis(500)) {
            stream
                .set_read_timeout(Some(Duration::from_secs(5)))
                .unwrap();
            let mut got = [0u8; 64];
            assert_eq!(stream.read(&mut got).unwrap_or(0), 0);
        }
        assert!(matches!(
            seen.recv_timeout(Duration::from_secs(5)),
            Ok(Seen::Error)
        ));
    }
}
