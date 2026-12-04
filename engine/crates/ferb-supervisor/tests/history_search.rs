//! History's search (APP-1182) and the finished tiles' things and sites (APP-1183): `tasks.search` and the opt-in
//! params of `tasks.list` on the real ChatRpc over a temporary store, and the shared search path with a redactor of the
//! test's own.

mod common;
mod support_control;

use std::sync::Arc;
use std::time::{Duration, Instant};

use ferb_gateway::questions::{Approval, Approvals, ResolveError};
use ferb_orchestrator::ports::BoxFuture;
use ferb_rpc::auth::RunGrant;
use ferb_supervisor::flow::chat_rpc::{ChatDeps, ChatGateway, ChatRpc};
use ferb_supervisor::flow::history;
use serde_json::{json, Map, Value};

struct Fresh(std::sync::Mutex<Approvals>);

impl ChatGateway for Fresh {
    fn pending(&self) -> Vec<Approval> {
        Vec::new()
    }
    fn approval(&self, id: &str) -> Option<Approval> {
        self.0.lock().unwrap().get(id).cloned()
    }
    fn resolve(
        &self,
        id: &str,
        granted: bool,
        choice: Option<usize>,
        text: Option<&str>,
        _hidden: &[String],
    ) -> Result<Approval, ResolveError> {
        self.0
            .lock()
            .unwrap()
            .resolve(id, granted, choice, text)
            .cloned()
    }
    fn tools_for(&self, _grant: &RunGrant) -> Vec<Value> {
        Vec::new()
    }
    fn call<'a>(
        &'a self,
        _grant: &'a RunGrant,
        _name: &'a str,
        _arguments: &'a Map<String, Value>,
    ) -> BoxFuture<'a, Result<Value, String>> {
        Box::pin(async { Err("RuntimeError".to_string()) })
    }
    fn stopped(&self) -> bool {
        false
    }
}

fn rpc(w: &support_control::World) -> Arc<ChatRpc> {
    ChatRpc::new(ChatDeps {
        supervisor: w.sup.clone(),
        gateway: Arc::new(Fresh(std::sync::Mutex::new(Approvals::new(|| {
            "ap-a00000000001".to_string()
        })))),
        persona: None,
        prepare_persona: Arc::new(|| {}),
        notices: Some(Arc::new(Vec::new)),
        conversations: Arc::new(Vec::new),
        sensing_paused: Arc::new(|| false),
        shutting_down: Arc::new(|| false),
        question_answered: Arc::new(|_ap| String::new()),
        ask_input_monitoring: Arc::new(|| {}),
        click_through: None,
        query_vector: None,
    })
}

/// A root task that ended, its result's answer and its cards.
fn ended(db: &ferb_store::Db, id: &str, at: &str, goal: &str, answer: &str, cards: Value) {
    let c = db.conn();
    c.execute(
        "INSERT INTO tasks (id, tree_id, parent_id, request_id, goal, identity, role, scopes_json, status, \
         outcome_json, created_at, updated_at) VALUES (?1, ?1, NULL, ?2, ?3, 'owner', 'worker', '[]', 'done', '{}', ?4, ?4)",
        rusqlite::params![id, format!("r-{id}"), goal, at],
    )
    .unwrap();
    c.execute(
        "INSERT INTO task_results (task_id, at, status, goal, answer, shown) VALUES (?, ?, 'done', ?, ?, 1)",
        rusqlite::params![id, at, goal, answer],
    )
    .unwrap();
    c.execute(
        "INSERT INTO task_result_cards (task_id, cards_json) VALUES (?, ?)",
        rusqlite::params![id, cards.to_string()],
    )
    .unwrap();
}

fn ids(rows: &Value) -> Vec<String> {
    rows.as_array()
        .unwrap()
        .iter()
        .map(|r| r["task_id"].as_str().unwrap().to_string())
        .collect()
}

// decision: APP-1182
#[test]
fn a_search_answers_newest_first_in_batches_with_its_best_matches_first() {
    let w = support_control::world("plain_reply");
    {
        let db = w.db.lock().unwrap();
        for n in 0..7 {
            ended(
                &db,
                &format!("lease-{n}"),
                &format!("2026-12-0{}T09:00:00+00:00", n + 1),
                &format!("Compare the lease offers, round {n}"),
                "Two offers compared",
                json!([]),
            );
        }
        ended(
            &db,
            "other",
            "2026-12-08T09:00:00+00:00",
            "Book a plumber",
            "Booked",
            json!([]),
        );
    }
    let rpc = rpc(&w);
    let rt = tokio::runtime::Builder::new_multi_thread()
        .worker_threads(2)
        .enable_all()
        .build()
        .unwrap();
    let call = |p: Value| {
        rt.block_on(rpc.tasks_search(p.as_object().unwrap()))
            .map(Value::Object)
    };
    let first = call(json!({"text": "lease", "limit": 3})).unwrap();
    assert_eq!(ids(&first["rows"]), ["lease-6", "lease-5", "lease-4"]);
    assert_eq!(first["more"], true);
    assert_eq!(first["total"], 7);
    let best = ids(&first["best"]);
    assert!(!best.is_empty() && best.len() <= 10);
    assert!(best.iter().all(|id| id.starts_with("lease-")), "{best:?}");
    // the next batch goes on from the cursor, with no best matches or count of its own
    let next = call(json!({"text": "lease", "limit": 3, "cursor": first["cursor"]})).unwrap();
    assert_eq!(ids(&next["rows"]), ["lease-3", "lease-2", "lease-1"]);
    assert!(next.get("best").is_none() && next.get("total").is_none());
    let last = call(json!({"text": "lease", "limit": 3, "cursor": next["cursor"]})).unwrap();
    assert_eq!(ids(&last["rows"]), ["lease-0"]);
    assert_eq!(last["more"], false);
    // a row is tasks.list's, with its sites and thing
    let row = first["rows"][0].as_object().unwrap();
    for k in [
        "task_id",
        "goal",
        "name",
        "status",
        "created_at",
        "answer",
        "sites",
        "thing",
    ] {
        assert!(row.contains_key(k), "{k}");
    }
    // fewer than two letters or digits: refused, never a search of everything
    for text in ["l", " ", "!!"] {
        assert!(call(json!({"text": text})).is_err(), "{text:?}");
    }
    assert!(call(json!({"text": "lease", "limit": 0})).is_err());
}

// decision: APP-1182
#[test]
fn only_what_ferb_shows_redacted_is_searched() {
    let tmp = tempfile::tempdir().unwrap();
    let db = ferb_store::Db::open(tmp.path().join("ferb.db")).unwrap();
    db.migrate().unwrap();
    ended(
        &db,
        "a",
        "2026-12-01T09:00:00+00:00",
        "Log in with hunter2 and download the statement",
        "Downloaded",
        json!([]),
    );
    let redact = |t: &str| t.replace("hunter2", "[a password]");
    let later = || Instant::now() + Duration::from_secs(5);
    let found = history::search(&db, &redact, "hunter2", None, 50, None, later()).unwrap();
    assert!(found.rows.is_empty() && found.best.is_empty(), "{found:?}");
    let found = history::search(&db, &redact, "statement", None, 50, None, later()).unwrap();
    assert_eq!(found.rows, ["a"]);
    // a running request isn't History's yet; a later write marks it and the next search finds it ended
    db.conn()
        .execute(
            "INSERT INTO tasks (id, tree_id, parent_id, request_id, goal, identity, role, scopes_json, status, \
             outcome_json, created_at, updated_at) VALUES ('b', 'b', NULL, 'r-b', 'Find the statement', 'owner', \
             'worker', '[]', 'running', '{}', '2026-12-02T09:00:00+00:00', '2026-12-02T09:00:00+00:00')",
            [],
        )
        .unwrap();
    assert_eq!(
        history::search(&db, &redact, "statement", None, 50, None, later())
            .unwrap()
            .rows,
        ["a"]
    );
    db.conn()
        .execute("UPDATE tasks SET status = 'done' WHERE id = 'b'", [])
        .unwrap();
    assert_eq!(
        history::search(&db, &redact, "statement", None, 50, None, later())
            .unwrap()
            .rows,
        ["b", "a"]
    );
}

// decision: APP-1182, APP-1183
#[test]
fn tasks_list_adds_tiles_only_when_asked_and_opens_one_request_however_old() {
    let w = support_control::world("plain_reply");
    {
        let db = w.db.lock().unwrap();
        ended(
            &db,
            "old",
            "2025-01-01T09:00:00+00:00",
            "Pay the council tax",
            "Paid",
            json!([{"type": "payment", "amount": "£120", "merchant": "Council", "site": "pay.council.gov.uk"},
                   {"type": "link", "host": "Pay.Council.gov.uk"}, {"type": "link", "host": "github.com"}]),
        );
    }
    let rpc = rpc(&w);
    let plain = rpc.tasks_list(&Map::new()).unwrap();
    let row = plain["tasks"][0].as_object().unwrap();
    assert!(
        !row.contains_key("sites") && !row.contains_key("thing"),
        "absent: Python's bytes"
    );
    let tiles = rpc
        .tasks_list(json!({"cards": true}).as_object().unwrap())
        .unwrap();
    let row = tiles["tasks"][0].as_object().unwrap();
    assert_eq!(row["sites"], json!(["pay.council.gov.uk", "github.com"]));
    assert_eq!(row["thing"], json!({"kind": "receipt", "amount": "£120"}));
    let one = rpc
        .tasks_list(
            json!({"task_id": "old", "cards": true})
                .as_object()
                .unwrap(),
        )
        .unwrap();
    assert_eq!(ids(&one["tasks"]), ["old"]);
    assert_eq!(one["more"], false);
    assert_eq!(one["tasks"][0]["thing"]["kind"], "receipt");
    let none = rpc
        .tasks_list(json!({"task_id": "gone"}).as_object().unwrap())
        .unwrap();
    assert_eq!(none["tasks"], json!([]));
}

// decision: APP-1190, ORCH-535
#[test]
fn one_request_read_by_its_id_carries_his_words_and_each_part_in_full() {
    let w = support_control::world("plain_reply");
    let whole = "The movie is Mrs. Chatterjee vs Norway (2023).\n\nIt is inspired by a real case from 2011, and the long answer goes on.";
    {
        let db = w.db.lock().unwrap();
        ended(&db, "parts", "2026-11-30T07:15:00+00:00", "Research the system and identify the movie the owner may mean",
              "Research: The movie is Mrs. Chatterjee vs Norway (2023).\nMovie: It is the 2023 film.\n2 of 2 done", json!([]));
        let outcome = json!({"card": {"rows": [
            {"label": "Research", "state": "done", "text": whole, "verified": false, "note": "the 2011 dates"},
            {"label": "Movie", "state": "done", "text": "It is the 2023 film.", "verified": true}]}});
        let c = db.conn();
        c.execute(
            "UPDATE tasks SET outcome_json = ? WHERE id = 'parts'",
            [outcome.to_string()],
        )
        .unwrap();
        c.execute(
            "INSERT INTO chat_entries (id, conversation_id, pos, seq, rev, kind, state, open, request_id, task_id, \
             created_at, updated_at, day, body_json) VALUES ('e1', 'c', 1, 1, 1, 'message', 'sent', 0, 'r-parts', 'parts', \
             '2026-11-30T07:15:00+00:00', '2026-11-30T07:15:00+00:00', '2026-11-30', ?)",
            [json!({"text": "is norwegian cps that harsh??? i think there's a movie"}).to_string()],
        )
        .unwrap();
    }
    let rpc = rpc(&w);
    let one = rpc
        .tasks_list(json!({"task_id": "parts"}).as_object().unwrap())
        .unwrap();
    let row = &one["tasks"][0];
    assert_eq!(
        row["asked"], "is norwegian cps that harsh??? i think there's a movie",
        "his words, not the goal"
    );
    assert_eq!(
        row["parts"][0]["text"], whole,
        "the whole part, not its first line"
    );
    assert_eq!(row["parts"][0]["note"], "the 2011 dates");
    assert_eq!(row["parts"][1]["label"], "Movie");
    assert!(
        row["answer"].as_str().unwrap().contains("2 of 2 done"),
        "the saved index stays the planner's"
    );
    let page = rpc.tasks_list(&Map::new()).unwrap();
    assert!(
        !page["tasks"][0].as_object().unwrap().contains_key("parts"),
        "a page of the list stays light"
    );
}

// decision: APP-1183, ORCH-827
#[test]
fn a_result_s_cards_come_to_one_thing() {
    let thing = |cards: Value| history::thing(cards.as_array().unwrap())["kind"].clone();
    assert_eq!(thing(json!([])), "brief");
    assert_eq!(
        thing(json!([{"type": "note", "item_id": "1", "text": "x"}])),
        "brief"
    );
    assert_eq!(
        thing(json!([{"type": "send", "recipient": "Maya"}])),
        "letter"
    );
    assert_eq!(
        thing(json!([{"type": "event", "what": "Dinner", "when": "Fri 19:30", "kind": "booking"}])),
        "booking"
    );
    assert_eq!(
        thing(json!([{"type": "event", "what": "Call", "when": "16:00", "kind": "reminder"}])),
        "reminder"
    );
    assert_eq!(
        thing(json!([{"type": "reminder", "due": "09:00"}])),
        "reminder"
    );
    assert_eq!(
        thing(json!([{"type": "file", "path": "/tmp/a/Lease.PDF", "name": "Lease.PDF"}])),
        "document"
    );
    let doc = history::thing(&[json!({"type": "file", "path": "/x/Lease.PDF"})]);
    assert_eq!(doc["type"], "PDF");
    assert_eq!(
        thing(json!([{"type": "file", "path": "/x/shot.png"}])),
        "picture"
    );
    // ORCH-827: a booking the worker declared is the request's booking, with its time when it gave one;
    // a calendar event it made is a booked day too
    let booked = history::thing(&[
        json!({"type": "link", "host": "tablemap.example"}),
        json!({"type": "booking", "by": "worker", "place": "Lantern Kitchen", "when": "2026-12-10T20:00:00+00:00"}),
    ]);
    assert_eq!(
        booked,
        json!({"kind": "booking", "at": "2026-12-10T20:00:00+00:00"})
    );
    assert_eq!(
        history::thing(&[json!({"type": "booking", "by": "worker", "place": "Lantern Kitchen"})]),
        json!({"kind": "booking", "at": ""})
    );
    assert_eq!(
        thing(
            json!([{"type": "event", "kind": "calendar", "by": "worker", "what": "Dentist", "when": "2026-12-11T09:00:00+00:00"}])
        ),
        "booking"
    );
    // a payment outranks the send and link that came with it
    assert_eq!(
        thing(json!([{"type": "send", "recipient": "x"}, {"type": "payment", "amount": "$5"}])),
        "receipt"
    );
    let sites = history::sites(
        json!([{"type": "link", "host": "a.com"}, {"type": "send", "site": "mail.google.com"},
               {"type": "link", "host": "A.com"}, {"type": "file", "path": "/x"}])
        .as_array()
        .unwrap(),
    );
    assert_eq!(sites, ["a.com", "mail.google.com"]);
}
