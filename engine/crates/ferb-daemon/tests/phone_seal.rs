//! The security audit's A3 (2026-11-29): a paired phone is a row FERB sealed, not any row of the database. Any program
//! running as the owner can write `ferb.db`: before, a row it added (with keys it holds) was a fully paired phone; now
//! the phone gate and the device list the link's helper takes refuse it, and the owner is told (fix 8). Through the real
//! phone area and server with stand-in handlers, as the other phone tests.

mod phone_support;

use ferb_rpc::phone_gate as code;
use phone_support::*;
use serde_json::{json, Value};

/// A row put straight into the database, as another program could: real keys, so only the seal tells it apart.
fn planted(w: &World, endpoint: &str, keys: &Keys) {
    let db = w.db.lock().unwrap();
    ferb_store::phones::add(
        &db,
        &ferb_store::phones::NewPhone {
            endpoint: endpoint.into(),
            name: "Planted".into(),
            app: "FERB".into(),
            unlock_pub: Some(spki(&keys.lock)),
            device_pub: Some(spki(&keys.device)),
            strong_pub: None,
            account_id: None,
        },
        "2026-11-29T10:00:00+05:30",
        5,
    )
    .unwrap()
    .unwrap();
}

fn listed(w: &World) -> Vec<String> {
    let devices = w.phones.devices().unwrap();
    devices["devices"]
        .as_array()
        .unwrap()
        .iter()
        .map(|d| d["id"].as_str().unwrap().to_owned())
        .collect()
}

fn alerts(w: &World) -> Vec<Value> {
    w.published
        .lock()
        .unwrap()
        .iter()
        .filter(|(topic, _)| topic == "security.alert")
        .map(|(_, v)| v.clone())
        .collect()
}

/// A phone paired through FERB (the owner's Yes after the code) works; a row planted in the database is no phone: its
/// session is refused, the helper's list leaves it out, and the owner is told once.
// decision: PHN-853
// decision: DMN-623
#[tokio::test(flavor = "multi_thread")]
async fn a_row_planted_in_the_database_is_no_paired_phone_and_is_told() {
    let w = world(None).await;
    let (mine, theirs) = (Keys::new(1), Keys::new(2));
    pair(&w, "mine", &mine, false, true).await;
    planted(&w, "theirs", &theirs);
    let refused = Conn::open(
        &w,
        json!({"role": "phone", "device": "theirs", "session": "s"}),
    )
    .await
    .err()
    .unwrap();
    assert_eq!(refused.0, code::UNKNOWN_PHONE);
    assert_eq!(listed(&w), vec!["mine".to_owned()]);
    let mut c = Conn::phone(&w, "mine", "s").await;
    c.present(&mine).await;
    c.unlock(&mine).await;
    c.ok("tasks.list", json!({})).await;
    let told = alerts(&w);
    let refused: Vec<&Value> = told
        .iter()
        .filter(|a| a["kind"] == "phone_refused")
        .collect();
    assert_eq!(refused.len(), 1, "told once: {told:?}");
    assert_eq!(refused[0]["phone"], "theirs");
    assert!(told
        .iter()
        .any(|a| a["kind"] == "phone_added" && a["phone"] == "mine"));
    let journal = w.journal.lock().unwrap();
    assert!(journal
        .iter()
        .any(|(k, d)| k == "phone.row_refused" && d["phone"] == "theirs"));
}

/// A row changed in the database (its keys swapped for another's, or a removed phone made live again) loses its seal;
/// a change FERB made itself keeps it.
// decision: PHN-853
#[tokio::test(flavor = "multi_thread")]
async fn a_row_changed_outside_ferb_or_revived_is_refused() {
    let w = world(None).await;
    let (a, b, other) = (Keys::new(1), Keys::new(2), Keys::new(9));
    pair(&w, "a", &a, false, true).await;
    pair(&w, "b", &b, false, true).await;
    {
        let db = w.db.lock().unwrap();
        db.conn()
            .execute(
                "UPDATE phone_devices SET device_pub = ?, unlock_pub = ? WHERE endpoint = 'a'",
                [spki(&other.device), spki(&other.lock)],
            )
            .unwrap();
        ferb_store::phones::remove(db.conn(), "b", "mac", "2026-11-29T11:00:00+05:30").unwrap();
        db.conn()
            .execute(
                "UPDATE phone_devices SET removed_at = NULL, removed_by = NULL WHERE endpoint = 'b'",
                [],
            )
            .unwrap();
    }
    assert!(listed(&w).is_empty());
    for device in ["a", "b"] {
        let refused = Conn::open(
            &w,
            json!({"role": "phone", "device": device, "session": "s"}),
        )
        .await
        .err()
        .unwrap();
        assert_eq!(refused.0, code::UNKNOWN_PHONE, "{device}");
    }
}

/// An install from before rows were sealed (the link's item held its identity, no row key): the rows are sealed once
/// as they stand, so the owner's phone keeps working without pairing again; a key made with a new identity seals
/// nothing.
// decision: PHN-853
// decision: STORE-403
#[tokio::test(flavor = "multi_thread")]
async fn rows_from_before_the_seal_are_sealed_once_and_keep_working() {
    let w = world(None).await;
    let keys = Keys::new(3);
    planted(&w, "older", &keys);
    assert!(listed(&w).is_empty(), "unsealed until the upgrade seals it");
    w.phones.set_row_key(ROW_KEY, true);
    assert_eq!(listed(&w), vec!["older".to_owned()]);
    let mut c = Conn::phone(&w, "older", "s").await;
    c.present(&keys).await;
    assert!(w
        .journal
        .lock()
        .unwrap()
        .iter()
        .any(|(k, d)| k == "phone.rows_sealed" && d["rows"] == 1));
    // a new key (a new link identity): the old seal no longer holds
    w.phones.set_row_key([8; 32], false);
    assert!(listed(&w).is_empty());
}
