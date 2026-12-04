//! FERB.app's Memory page reads where a memory came from and the last request that had it in hand (MEM-492):
//! `memory.list {said: true}` adds `said` (the owner's chat message it was kept from, with the kept words when they
//! are his) and `used` (the newest listed request whose result's `used_memory` card names it). Temporary folders
//! only; no model.

mod a_support;

use a_support::{Daemon, Raw, Seq};
use ferb_clock::clock::FakeClock;
use ferb_daemon::areas_a::{memory_import, remember};
use serde_json::{json, Value};

async fn call(d: &Daemon, method: &str, params: Value) -> Value {
    let mut raw = Raw::connect(d.server.path()).await;
    raw.send(r#"{"jsonrpc": "2.0", "id": 1, "method": "auth.hello", "params": {"role": "cli"}}"#)
        .await;
    raw.recv().await;
    raw.send(&json!({"jsonrpc": "2.0", "id": 2, "method": method, "params": params}).to_string())
        .await;
    serde_json::from_str(&raw.recv().await).unwrap()
}

fn request(
    id: &str,
    request: &str,
    goal: &str,
    at: &str,
    cards: Value,
) -> Vec<(String, Vec<Value>)> {
    vec![
        (
            "INSERT INTO tasks (id, tree_id, parent_id, request_id, goal, identity, role, scopes_json, status, \
             created_at, updated_at) VALUES (?1, ?1, NULL, ?2, ?3, 'owner', 'worker', '[]', 'done', ?4, ?4)"
                .to_string(),
            vec![json!(id), json!(request), json!(goal), json!(at)],
        ),
        (
            "INSERT INTO task_results (task_id, at, status, goal, answer, shown) VALUES (?1, ?2, 'done', ?3, 'Done.', 1)"
                .to_string(),
            vec![json!(id), json!(at), json!(goal)],
        ),
        (
            "INSERT INTO task_result_cards (task_id, cards_json) VALUES (?1, ?2)".to_string(),
            vec![json!(id), json!(cards.to_string())],
        ),
    ]
}

// decision: MEM-492
#[tokio::test]
async fn the_memory_page_reads_what_he_said_and_the_last_request_that_had_the_memory() {
    let tmp = tempfile::tempdir().unwrap();
    let d = Daemon::start(tmp.path(), "01", "id", FakeClock::new(None), Seq::new("id")).await;
    let words = "Good, but keep morning briefs short, with decisions first.";
    let (at, saved): (String, Vec<Value>) = d
        .on(move |st| {
            Box::pin(async move {
                let entry = st
                    .journal(
                        "chat.message",
                        json!({"session_id": "s1", "request_id": "r1", "text": words}),
                        None,
                    )
                    .unwrap();
                let items = [json!({"kind": "preference", "subject": "owner", "key": "briefs", "login_origin": "",
                    "replaces": [], "content": "keep morning briefs short, with decisions first",
                    "quote": "keep morning briefs short, with decisions first"})];
                let saved = remember::remember(&st, &items, words, &entry.id, &[], &[], "")
                    .await
                    .unwrap();
                (entry.at, saved)
            })
        })
        .await;
    let id = saved[0]["card"]["item_id"].as_str().unwrap().to_string();
    let card = |ids: &[&str]| {
        json!([{"type": "link", "host": "brief.example"},
               {"type": "used_memory", "items": ids.iter().map(|i| json!({"id": i})).collect::<Vec<_>>()}])
    };
    let mut rows = request(
        "t1",
        "r-t1",
        "Monday’s brief",
        "2026-12-01T09:00:00+00:00",
        card(&[&id]),
    );
    rows.extend(request(
        "t2",
        "r-t2",
        "Friday’s brief",
        "2026-12-04T09:00:00+00:00",
        card(&["m-other", &id]),
    ));
    // a temporary chat's request is never named, and neither is a result without the card
    rows.extend(request(
        "t3",
        "temporary-r3",
        "A private question",
        "2026-12-05T09:00:00+00:00",
        card(&[&id]),
    ));
    rows.extend(request(
        "t4",
        "r-t4",
        "Something else",
        "2026-12-06T09:00:00+00:00",
        json!([{"type": "link", "host": "used_memory.example"}]),
    ));
    d.sql(rows).await;

    let listed = call(&d, "memory.list", json!({"said": true})).await;
    let row = listed["result"]["items"]
        .as_array()
        .unwrap()
        .iter()
        .find(|r| r["id"] == id.as_str())
        .unwrap_or_else(|| panic!("{listed}"));
    // `kept` is the memory as FERB keeps it (the whole clause of his message the save took), found in his words
    assert_eq!(
        row["content"],
        "but keep morning briefs short, with decisions first"
    );
    assert_eq!(
        row["said"],
        json!({"text": words, "kept": "but keep morning briefs short, with decisions first", "at": at}),
        "{row}"
    );
    assert_eq!(
        row["used"],
        json!({"task_id": "t2", "name": "Friday’s brief", "at": "2026-12-04T09:00:00+00:00"}),
        "{row}"
    );

    // without `said` the reply is as it was
    let plain = call(&d, "memory.list", json!({})).await;
    let row = plain["result"]["items"]
        .as_array()
        .unwrap()
        .iter()
        .find(|r| r["id"] == id.as_str())
        .unwrap();
    assert!(
        row.get("said").is_none() && row.get("used").is_none(),
        "{row}"
    );
    d.close().await;
}

// decision: MEM-493
#[tokio::test]
async fn an_imported_line_says_when_it_came_in_and_the_review_which_assistant_it_is_all_from() {
    // MEM-478: the import is paused in the shipped program; its own tests drive it as if resumed
    memory_import::unpause_for_tests();
    let tmp = tempfile::tempdir().unwrap();
    let d = Daemon::start(tmp.path(), "01", "id", FakeClock::new(None), Seq::new("id")).await;
    let (item, day): (String, String) = d
        .on(|st| {
            Box::pin(async move {
                let said = ferb_clock::py::plus_us(&st.now(), -45 * 86_400_000_000).unwrap();
                let day = ferb_clock::py::iso(&said)[..10].to_owned();
                let entry = st
                    .journal(
                        ferb_learning::import_job::SOURCE_KIND,
                        json!({"run": "r1"}),
                        None,
                    )
                    .unwrap();
                let item = st
                    .memory
                    .save(
                        "fact",
                        "owner",
                        "recurring_rent",
                        "The owner pays rent every month",
                        "inferred",
                        &[("journal".into(), entry.id)],
                        0.6,
                        &[],
                        "imported from ChatGPT",
                        Some(false),
                    )
                    .unwrap()
                    .item;
                let row = json!({"you": "You pay rent every month", "offer": "Offer to help with recurring_rent",
                    "said": day, "first_said": day, "days": 1, "sources": ["chatgpt"], "ended": false, "until": "",
                    "review_on": "", "use": "repeat", "holds_up": false, "from": ["c1", "c2", "c3"]});
                st.store
                    .exec(
                        "INSERT INTO memory_import_lines (id, item_id, kind, subject, key, data_json, created_at, \
                         updated_at) VALUES ('l1', ?, 'fact', 'owner', 'recurring_rent', ?, ?, ?)",
                        ferb_learning::sql![
                            item.id,
                            row.to_string(),
                            "2025-12-20T08:00:00+00:00",
                            "2025-12-20T08:00:00+00:00"
                        ],
                    )
                    .unwrap();
                memory_import::ask_offers(&st);
                (item.id, day)
            })
        })
        .await;
    let lines = call(&d, "memory.import.lines", json!({})).await;
    let row = &lines["result"]["lines"][0];
    assert_eq!(row["item_id"], json!(item), "{lines}");
    assert_eq!(row["brought_at"], "2025-12-20T08:00:00+00:00");
    assert_eq!(row["said_at"], json!(day));
    let review = call(&d, "memory.review", json!({})).await;
    let review = &review["result"];
    assert_eq!(review["source"], "chatgpt", "{review}");
    assert_eq!(review["all"][0]["label"], "Keep 1");
    assert_eq!(review["all"][1]["label"], "Keep none");
    assert_eq!(review["parts"][0]["groups"][0]["items"][0]["chats"], 3);
}
