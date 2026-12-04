//! A memory kept from a chat says which of the owner's words it was kept from (MEM-491): the note card's `kept` is the
//! quote the save was checked against. Temporary folders only; no model.

mod a_support;

use a_support::{Daemon, Seq};
use ferb_clock::clock::FakeClock;
use ferb_daemon::areas_a::remember;
use serde_json::{json, Value};

// decision: MEM-491
#[tokio::test]
async fn a_kept_memory_s_card_carries_the_owner_s_words_it_was_kept_from() {
    let tmp = tempfile::tempdir().unwrap();
    let d = Daemon::start(tmp.path(), "01", "id", FakeClock::new(None), Seq::new("id")).await;
    let saved: Vec<Value> = d
        .on(|st| {
            Box::pin(async move {
                let items = [json!({"kind": "preference", "subject": "owner", "key": "tables", "login_origin": "", "replaces": [],
                    "content": "I always want a quiet table", "quote": "I always want a quiet table"})];
                remember::remember(
                    &st,
                    &items,
                    "Book Lantern Kitchen for Thursday. I always want a quiet table.",
                    "j1",
                    &[],
                    &[],
                    "",
                )
                .await
                .unwrap()
            })
        })
        .await;
    assert_eq!(saved.len(), 1, "{saved:?}");
    let card = &saved[0]["card"];
    assert_eq!(card["type"], "note", "{saved:?}");
    assert_eq!(card["kept"], "I always want a quiet table");
}
