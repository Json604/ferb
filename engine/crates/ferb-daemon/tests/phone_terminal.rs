//! Terminal sessions on the phone (kb HAND-730, PHN-857) at the daemon's phone gate, through a real ferb-rpc server as
//! the phone link's helper reaches it: opening Terminal needs the phone's own unlock exactly as a saved secret's look
//! does (`secrets.show`: the sensitive class, the fingerprint-only key where the phone has one); the other terminal
//! calls pass the gate without the unlock window (they ride the grant the terminal area checks, ferbd's tests); a
//! phone's lock and its removal tell the terminal area; and the audit names each opening, never a keystroke.

mod phone_support;

use std::sync::{Arc, Mutex};

use ferb_rpc::phone_gate as code;
use phone_support::*;
use serde_json::json;

const P1: &str = "endpoint-one";
const P2: &str = "endpoint-two";

/// Opening Terminal is signed like a saved secret's look: no proof, a PIN's, a replayed one or one for another call
/// is refused the same way for both; the fingerprint's goes through.
// decision: PHN-857
#[tokio::test]
async fn opening_terminal_needs_the_fingerprint_as_a_saved_secret_s_look_does() {
    let w = world(None).await;
    let keys = Keys::new(1);
    pair(&w, P1, &keys, true, true).await;
    let mut a = Conn::phone(&w, P1, "a").await;
    for (method, params) in [
        ("pty.open", json!({})),
        ("secrets.show", json!({"place": "p", "name": "n"})),
    ] {
        assert_eq!(
            a.call(method, params.clone(), None).await.unwrap_err().0,
            code::UNLOCK_REQUIRED,
            "{method}"
        );
        // the PIN's key where the phone registered a fingerprint-only one
        let c = a.challenge().await;
        let pin = call_proof(&keys.lock, &c, method, &params);
        let (n, why) = a.call(method, params.clone(), Some(pin)).await.unwrap_err();
        assert_eq!(n, code::UNLOCK_INVALID, "{method}");
        assert!(why.contains("fingerprint"), "{method}: {why}");
        // signed for another call
        let c = a.challenge().await;
        let other = call_proof(&keys.strong, &c, "pty.list", &params);
        assert_eq!(
            a.call(method, params.clone(), Some(other))
                .await
                .unwrap_err()
                .0,
            code::UNLOCK_INVALID,
            "{method}"
        );
        // the fingerprint, once
        let c = a.challenge().await;
        let good = call_proof(&keys.strong, &c, method, &params);
        a.call(method, params.clone(), Some(good.clone()))
            .await
            .unwrap();
        assert_eq!(
            a.call(method, params.clone(), Some(good))
                .await
                .unwrap_err()
                .0,
            code::UNLOCK_INVALID,
            "{method}: a proof is one use"
        );
    }
    let audit = audit_text(&w);
    assert!(
        audit.contains(&format!("{P1} pty.open sensitive ok")),
        "{audit}"
    );
}

/// The rest of the terminal's calls pass the gate while the app's unlock window is closed (the terminal area itself
/// refuses them without the grant a signed pty.open gave), and none of them, typing included, is a row of the audit.
// decision: PHN-857
#[tokio::test]
async fn the_terminal_s_calls_pass_the_gate_without_the_window_and_typing_is_never_audited() {
    let w = world(None).await;
    let keys = Keys::new(1);
    pair(&w, P1, &keys, true, true).await;
    let mut a = Conn::phone(&w, P1, "a").await;
    a.ok("phone.lock", json!({})).await;
    // a method of the window is refused while locked; the terminal's are not the gate's to refuse
    assert_eq!(
        a.call("tasks.list", json!({}), None).await.unwrap_err().0,
        code::LOCKED
    );
    for (method, params) in [
        ("pty.list", json!({})),
        ("pty.create", json!({"cwd": "~"})),
        ("pty.input", json!({"id": "abc", "data": "aGk="})),
        ("pty.resize", json!({"id": "abc", "cols": 57, "rows": 42})),
        ("pty.close", json!({"id": "abc"})),
        ("pty.leave", json!({})),
    ] {
        a.call(method, params, None)
            .await
            .unwrap_or_else(|e| panic!("{method}: {e:?}"));
    }
    let reached: Vec<String> = w
        .calls
        .lock()
        .unwrap()
        .iter()
        .map(|(m, _)| m.clone())
        .filter(|m| m.starts_with("pty."))
        .collect();
    assert_eq!(
        reached,
        [
            "pty.list",
            "pty.create",
            "pty.input",
            "pty.resize",
            "pty.close",
            "pty.leave"
        ]
    );
    let audit = audit_text(&w);
    assert!(!audit.contains("pty."), "{audit}");
}

/// A phone that locks its app, or is removed, is told to the terminal area (its grant and streams end there); another
/// phone's lock is that phone's alone.
// decision: PHN-857
#[tokio::test]
async fn a_phone_s_lock_and_removal_end_what_rides_its_unlock() {
    let w = world(None).await;
    let told: Arc<Mutex<Vec<String>>> = Arc::default();
    {
        let t = told.clone();
        w.phones.set_on_lock(Arc::new(move |d: &str| {
            t.lock().unwrap().push(d.to_string())
        }));
    }
    let (k1, k2) = (Keys::new(1), Keys::new(2));
    pair(&w, P1, &k1, true, true).await;
    pair(&w, P2, &k2, true, true).await;
    let mut a = Conn::phone(&w, P1, "a").await;
    a.ok("phone.lock", json!({})).await;
    assert_eq!(*told.lock().unwrap(), [P1]);
    let mut b = Conn::phone(&w, P2, "b").await;
    b.unlock(&k2).await;
    b.signed_call(&k2.strong, "phone.remove", json!({"id": P1}))
        .await
        .unwrap();
    assert_eq!(*told.lock().unwrap(), [P1, P1]);
}
