//! Who is on a connection, asked again (security audit 2026-11-29): a FERB.app-only call, and every call of a phone
//! link session, is answered only while the process the platform names on the connection is the one it named when the
//! connection was accepted (A4); a native host is admitted only when its own signature is FERB's (A6). The platform's
//! facts are stand-ins here (a scripted lookup); the Mac's real ones are tested in `ferb-platform-macos/tests/rpc.rs`.

mod common;

use std::collections::VecDeque;
use std::sync::{Arc, Mutex};

use common::{new_server, ok, with_native, Raw};
use ferb_rpc::server::{PeerFacts, LINK_CHANGED_HANDS, NOT_FERB_HOST};
use ferb_rpc::wire::{self, Params};
use ferb_rpc::{AuditToken, Server, Session, SocketRoles, Vouched};
use serde_json::json;

const APP: AuditToken = [1; 32];
const OTHER: AuditToken = [2; 32];

/// A lookup that answers the scripted tokens in order, then the last one again.
fn scripted(server: &Server, tokens: Vec<Option<AuditToken>>) {
    let left = Arc::new(Mutex::new(VecDeque::from(tokens)));
    server.set_peer_lookup(move |_| {
        let mut left = left.lock().unwrap();
        let token = if left.len() > 1 {
            left.pop_front().unwrap()
        } else {
            left.front().copied().flatten()
        };
        PeerFacts { pid: None, token }
    });
}

/// The accept reads APP; the first FERB.app-only call still sees APP and is answered; then the platform names another
/// process on the connection (it sent last, or the process turned into another program) and the next call is refused,
/// though the token it names passes the FERB.app check itself. Before, the verdict of the first call was kept for the
/// connection.
// decision: DMN-622
#[tokio::test]
async fn a_ferb_app_only_call_is_answered_only_while_the_accepted_process_is_on_the_connection() {
    let dir = tempfile::tempdir().unwrap();
    let (server, _) = new_server(dir.path());
    scripted(&server, vec![Some(APP), Some(APP), Some(OTHER)]);
    let asked: Arc<Mutex<Vec<Option<AuditToken>>>> = Arc::default();
    {
        let asked = asked.clone();
        server.set_is_app(move |token| {
            asked.lock().unwrap().push(token);
            true
        });
    }
    server.register_unary("tasks.preview", |_s: Session, _p: Params| async {
        ok(json!({}))
    });
    server.start().await.unwrap();
    let mut cli = Raw::cli(server.path()).await;
    assert!(cli.call("tasks.preview", json!({})).await.is_ok());
    assert_eq!(
        cli.call("tasks.preview", json!({})).await.unwrap_err(),
        (
            wire::APP_ONLY_REFUSED,
            "tasks.preview is for FERB.app only".to_owned()
        )
    );
    // the check itself was asked only with the accepted process's token
    assert_eq!(*asked.lock().unwrap(), vec![Some(APP)]);
    server.close().await;
}

/// The phone link's helper is checked at its hello and again on every call: a call that comes from another process
/// gets the refusal and the connection ends.
// decision: PHN-441
// decision: DMN-622
#[tokio::test]
async fn a_link_session_ends_when_another_process_speaks_on_it() {
    let dir = tempfile::tempdir().unwrap();
    let (server, _) = new_server(dir.path());
    // accept, hello, the first call: the helper; the second call: someone else
    scripted(&server, vec![Some(APP), Some(APP), Some(APP), Some(OTHER)]);
    server.set_is_link(|token| token == Some(APP));
    server.register_unary("link.devices", |_s: Session, _p: Params| async {
        ok(json!({}))
    });
    server.start().await.unwrap();
    let mut link = Raw::hello(server.path(), json!({"role": "link"})).await;
    assert!(link.call("link.devices", json!({})).await.is_ok());
    assert_eq!(
        link.call("link.devices", json!({})).await.unwrap_err(),
        (wire::UNAUTHORIZED, LINK_CHANGED_HANDS.to_owned())
    );
    server.close().await;
}

/// A6: a native host that names FERB's extension, from the owner's account, is still refused when its own code
/// signature isn't FERB's native host's, and the refusal is told as the other refusals are (HAND-406).
// decision: HAND-725
#[tokio::test]
async fn a_native_host_not_signed_as_ferb_s_is_refused_and_told() {
    let dir = tempfile::tempdir().unwrap();
    let (server, _) = new_server(dir.path());
    with_native(&server);
    scripted(&server, vec![Some(OTHER)]);
    server.set_is_native_host(|token| token == Some(APP));
    let refused: Arc<Mutex<Vec<String>>> = Arc::default();
    {
        let refused = refused.clone();
        server.on_native_refused(move |why, _origin| refused.lock().unwrap().push(why.to_owned()));
    }
    server.start().await.unwrap();
    let origin = format!("chrome-extension://{}/", common::EXTENSION);
    let answer = Raw::connect(server.path())
        .await
        .call(
            "auth.hello",
            json!({"role": "native_host", "origin": origin}),
        )
        .await;
    assert_eq!(
        answer.unwrap_err(),
        (wire::UNAUTHORIZED, NOT_FERB_HOST.to_owned())
    );
    assert_eq!(*refused.lock().unwrap(), vec![NOT_FERB_HOST.to_owned()]);
    server.close().await;
}

/// The same host signed as FERB's is admitted (the extension's channel opens: the stand-in echoes).
// decision: HAND-725
#[tokio::test]
async fn a_native_host_signed_as_ferb_s_is_admitted() {
    let dir = tempfile::tempdir().unwrap();
    let (server, _) = new_server(dir.path());
    with_native(&server);
    scripted(&server, vec![Some(APP)]);
    server.set_is_native_host(|token| token == Some(APP));
    server.start().await.unwrap();
    let origin = format!("chrome-extension://{}/", common::EXTENSION);
    let answer = Raw::connect(server.path())
        .await
        .call(
            "auth.hello",
            json!({"role": "native_host", "origin": origin}),
        )
        .await;
    assert!(answer.is_ok(), "{answer:?}");
    server.close().await;
}

/// A7: the calls that act with the owner's authority (a memory he stated, lifting a stop, a setting, a running
/// command) are refused to a program that isn't FERB.app, and each refusal is told to the daemon (fix 8). Before, any
/// program running as the owner was answered.
// decision: GATE-633
#[tokio::test]
async fn the_owner_s_authority_calls_are_refused_to_other_programs_and_told() {
    let dir = tempfile::tempdir().unwrap();
    let (server, _) = new_server(dir.path());
    server.set_is_app(|_| false);
    let told: Arc<Mutex<Vec<String>>> = Arc::default();
    {
        let told = told.clone();
        server.on_app_only_refused(move |method| told.lock().unwrap().push(method.to_owned()));
    }
    server.start().await.unwrap();
    let mut cli = Raw::cli(server.path()).await;
    for method in ferb_rpc::auth::OWNER_AUTHORITY_APP_ONLY {
        let refused = cli.call(method, json!({})).await.unwrap_err();
        assert_eq!(refused.0, wire::APP_ONLY_REFUSED, "{method}");
    }
    assert_eq!(
        *told.lock().unwrap(),
        ferb_rpc::auth::OWNER_AUTHORITY_APP_ONLY.to_vec()
    );
    server.close().await;
}

/// After the move to XPC (DMN-624) FERB.app's calls come only over XPC, whose every message the system held to
/// FERB.app's signature: answered there with no lookup, and refused on the socket even to a peer the socket check
/// would pass (and told, as another program's are). A Mac that kept the socket answers there as before.
// decision: DMN-624
#[tokio::test]
async fn after_the_move_ferb_app_s_calls_are_answered_only_over_xpc() {
    let dir = tempfile::tempdir().unwrap();
    let (server, _) = new_server(dir.path());
    scripted(&server, vec![Some(APP)]);
    server.set_is_app(|token| token == Some(APP));
    server.register_unary("tasks.preview", |s: Session, _p: Params| async move {
        ok(json!({"pid": s.pid}))
    });
    let told: Arc<Mutex<Vec<String>>> = Arc::default();
    {
        let told = told.clone();
        server.on_app_only_refused(move |method| told.lock().unwrap().push(method.to_owned()));
    }
    server.start().await.unwrap();
    let runtime = tokio::runtime::Handle::current();

    // a Mac that kept the socket: DMN-622's check answers FERB.app there
    let mut socket = Raw::cli(server.path()).await;
    assert!(socket.call("tasks.preview", json!({})).await.is_ok());

    server.set_socket_roles(SocketRoles {
        app_only: false,
        link: true,
    });
    let mut socket = Raw::cli(server.path()).await;
    assert_eq!(
        socket.call("tasks.preview", json!({})).await.unwrap_err(),
        (
            wire::APP_ONLY_REFUSED,
            "tasks.preview is for FERB.app only".to_owned()
        )
    );
    assert_eq!(*told.lock().unwrap(), vec!["tasks.preview".to_owned()]);

    let (served, ours) = std::os::unix::net::UnixStream::pair().unwrap();
    server.serve(&runtime, served, Vouched::App { pid: Some(4242) });
    let mut xpc = Raw::from_std(ours);
    xpc.call("auth.hello", json!({"role": "cli"}))
        .await
        .unwrap();
    assert_eq!(
        xpc.call("tasks.preview", json!({})).await.unwrap(),
        common::object(json!({"pid": 4242}))
    );
    server.close().await;
}

/// The link helper's handed channel (DMN-624): every connection it asks for is the helper's (roles link and phone),
/// with no lookup of who is on it; once the daemon hands channels the socket takes the link's roles from nobody, even a
/// peer the old check would pass. A FERB.app connection over XPC is never the link.
// decision: DMN-624
#[tokio::test]
async fn the_link_helper_s_connections_come_only_through_its_handed_channel() {
    let dir = tempfile::tempdir().unwrap();
    let (server, _) = new_server(dir.path());
    scripted(&server, vec![Some(APP)]);
    server.set_is_link(|token| token == Some(APP));
    server.register_unary("link.devices", |_s: Session, _p: Params| async {
        ok(json!({}))
    });
    server.set_socket_roles(SocketRoles {
        app_only: true,
        link: false,
    });
    server.start().await.unwrap();
    let runtime = tokio::runtime::Handle::current();

    let mut socket = Raw::connect(server.path()).await;
    assert!(socket
        .call("auth.hello", json!({"role": "link"}))
        .await
        .is_err());

    let (handout, theirs) = ferb_rpc::link_channel::Handout::new().unwrap();
    let channel = std::os::unix::net::UnixStream::from(theirs);
    {
        let server = server.clone();
        let runtime = runtime.clone();
        std::thread::spawn(move || handout.run(&server, &runtime));
    }
    for _ in 0..2 {
        let channel = channel.try_clone().unwrap();
        let stream = tokio::task::spawn_blocking(move || ferb_rpc::link_channel::request(&channel))
            .await
            .unwrap()
            .unwrap();
        let mut link = Raw::from_std(stream);
        link.call("auth.hello", json!({"role": "link"}))
            .await
            .unwrap();
        assert!(link.call("link.devices", json!({})).await.is_ok());
    }

    let (served, ours) = std::os::unix::net::UnixStream::pair().unwrap();
    server.serve(&runtime, served, Vouched::App { pid: None });
    let mut app = Raw::from_std(ours);
    assert!(app
        .call("auth.hello", json!({"role": "link"}))
        .await
        .is_err());
    server.close().await;
}
