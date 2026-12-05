//! A request's page and its slip's opened trail read FERB's own records (APP-1192): `tasks.list {task_id, trail}`'s
//! steps with the site each used, the line its worker reported and the picture FERB's evidence still holds, its
//! sites with the calls made on each, and the row's cards, fix and who stopped it. Invented requests on a temporary
//! store through the real ChatRpc.

mod common;
mod support_control;

use std::sync::Arc;

use ferb_clock::schedules::Rule;
use ferb_gateway::questions::{Approval, Approvals, Asker, ResolveError};
use ferb_orchestrator::models::{Plan, Step};
use ferb_orchestrator::ports::BoxFuture;
use ferb_rpc::auth::RunGrant;
use ferb_supervisor::flow::card_facts::{
    file_kind, folder_words, moves_card, used_memory, week, with_week,
};
use ferb_supervisor::flow::chat_rpc::{ChatDeps, ChatGateway, ChatRpc};
use serde_json::{json, Map, Value};

struct Fresh(std::sync::Mutex<Approvals>);

impl ChatGateway for Fresh {
    fn pending(&self) -> Vec<Approval> {
        let all = self.0.lock().unwrap();
        all.pending().into_iter().cloned().collect()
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
    rpc_asking(w, Approvals::new(|| "ap-a00000000001".to_string()))
}

/// The RPC with these questions open at the gateway.
fn rpc_asking(w: &support_control::World, open: Approvals) -> Arc<ChatRpc> {
    ChatRpc::new(ChatDeps {
        supervisor: w.sup.clone(),
        gateway: Arc::new(Fresh(std::sync::Mutex::new(open))),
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

/// A root task that ended with `status` and its recorded outcome.
fn ended(db: &ferb_store::Db, id: &str, status: &str, outcome: Value) {
    let at = "2026-12-04T09:06:00+00:00";
    let c = db.conn();
    c.execute(
        "INSERT INTO tasks (id, tree_id, parent_id, request_id, goal, identity, role, scopes_json, status, \
         outcome_json, created_at, updated_at) VALUES (?1, ?1, NULL, ?2, 'Book a table for Thursday', 'owner', 'worker', \
         '[]', ?3, ?4, ?5, ?5)",
        rusqlite::params![id, format!("r-{id}"), status, outcome.to_string(), at],
    )
    .unwrap();
    c.execute(
        "INSERT INTO task_results (task_id, at, status, goal, answer, shown) VALUES (?, ?, ?, 'Book a table for Thursday', \
         'Booked.', 1)",
        rusqlite::params![id, at, status],
    )
    .unwrap();
}

fn call(
    db: &ferb_store::Db,
    n: usize,
    task: &str,
    input: Value,
    output: Value,
    error: Option<&str>,
) {
    db.conn()
        .execute(
            "INSERT INTO spans (id, task_id, kind, started_at, ended_at, input_json, output_json, error) \
             VALUES (?, ?, 'tool.call', ?, ?, ?, ?, ?)",
            rusqlite::params![
                format!("{task}-{n}"),
                task,
                format!("2026-12-04T09:0{n}:00+00:00"),
                format!("2026-12-04T09:0{n}:01+00:00"),
                input.to_string(),
                output.to_string(),
                error
            ],
        )
        .unwrap();
}

fn read(site: &str, title: &str) -> (Value, Value) {
    (
        json!({"tool": "browser.snapshot", "kind": "read", "args": {"tab": "t1"}, "target": {"site": site}}),
        json!({"tab": "t1", "url": format!("https://{site}/"), "title": title}),
    )
}

// decision: ORCH-808
#[test]
fn one_request_s_trail_is_its_steps_with_their_sites_and_its_sites_with_their_calls() {
    let w = support_control::world("plain_reply");
    let inner = w.sup.inner();
    let (mut find, mut book, mut tell) = (
        Step::new("s1", "do"),
        Step::new("s2", "do"),
        Step::new("s3", "do"),
    );
    find.label = "Look for places near the office".into();
    book.label = "Book a quiet table".into();
    tell.label = "Tell Sam".into();
    inner
        .plans(|p| p.create("tk", &Plan::of(vec![find, book, tell]), &json!({}), None))
        .unwrap();
    inner
        .plans(|p| {
            p.finish(
                "tk",
                "s1",
                &json!({"status": "done", "summary": "Eleven places within ten minutes’ walk\nand more"}),
            )
        })
        .unwrap();
    inner
        .plans(|p| {
            p.finish(
                "tk",
                "s2",
                &json!({"status": "failed", "summary": "The page refused a card from outside the UK"}),
            )
        })
        .unwrap();
    {
        let db = w.db.lock().unwrap();
        ended(
            &db,
            "tk",
            "failed",
            json!({"fix": {"kind": "retry", "label": "Try again", "retry": true},
                   "cards": [{"type": "link", "host": "tablemap.example", "line": "Sites contacted: 2 sites"}]}),
        );
        let (i, o) = read("tablemap.example", "Tables near you · TableMap");
        call(&db, 1, "tk.step.s1", i, o, None);
        let (i, o) = read("lanternkitchen.example", "Book a table · Lantern Kitchen");
        call(&db, 2, "tk.step.s2", i, o, None);
        call(
            &db,
            3,
            "tk.step.s2",
            json!({"tool": "browser.act", "kind": "click", "fact_kinds": ["submit"],
                   "target": {"site": "lanternkitchen.example", "page": "https://lanternkitchen.example/book"}}),
            json!({}),
            Some("Cards from outside the UK are not accepted."),
        );
        db.conn()
            .execute(
                "INSERT INTO evidence (id, task_id, kind, mime, path, data_json, origin, captured_at) VALUES \
                 ('ev-1', 'tk.step.s1', 'snapshot', 'image/jpeg', '2026-12-04/ev-1.jpg', '{}', 'ferb', \
                  '2026-12-04T09:01:00+00:00'), \
                 ('ev-0', 'tk.step.s1', 'snapshot', NULL, NULL, '{}', 'ferb', '2026-12-04T09:01:30+00:00')",
                [],
            )
            .unwrap();
    }
    let rpc = rpc(&w);
    let one = rpc
        .tasks_list(json!({"task_id": "tk", "trail": true}).as_object().unwrap())
        .unwrap();
    let row = &one["tasks"][0];
    assert_eq!(
        row["trail"],
        json!([
            {"id": "s1", "title": "Look for places near the office", "state": "done", "site": "tablemap.example",
             "sites": ["tablemap.example"], "took": "Eleven places within ten minutes’ walk", "seen": "ev-1"},
            {"id": "s2", "title": "Book a quiet table", "state": "failed", "site": "lanternkitchen.example",
             "sites": ["lanternkitchen.example"], "line": "The page refused a card from outside the UK"},
            {"id": "s3", "title": "Tell Sam", "state": "waiting"},
        ])
    );
    assert_eq!(
        row["trail_sites"],
        json!([
            {"site": "tablemap.example", "title": "Tables near you · TableMap", "chosen": false,
             "took": "Eleven places within ten minutes’ walk",
             "steps": [{"title": "Read the page", "state": "done"}]},
            {"site": "lanternkitchen.example", "title": "Book a table · Lantern Kitchen", "chosen": false,
             "steps": [{"title": "Read the page", "state": "done"},
                       {"title": "Submitted it", "state": "failed",
                        "line": "Cards from outside the UK are not accepted."}]},
        ])
    );
    assert_eq!(
        row["sites_so_far"],
        json!(["tablemap.example", "lanternkitchen.example"])
    );
    // decision: ORCH-811 — the page's row has the result's cards and the failed request's fix as the chat got them
    assert_eq!(row["fix"]["kind"], "retry");
    assert_eq!(row["cards"][0]["host"], "tablemap.example");
    // without `trail` the row stays light, and a page of the list never carries one
    let plain = rpc
        .tasks_list(json!({"task_id": "tk"}).as_object().unwrap())
        .unwrap();
    assert!(!plain["tasks"][0].as_object().unwrap().contains_key("trail"));
    let page = rpc
        .tasks_list(json!({"trail": true}).as_object().unwrap())
        .unwrap();
    let first = page["tasks"][0].as_object().unwrap();
    assert!(!first.contains_key("trail") && !first.contains_key("cards"));
}

// decision: ORCH-811, ORCH-829
#[test]
fn a_stopped_request_s_row_says_who_stopped_it_and_a_request_with_no_plan_is_one_trail_row() {
    let w = support_control::world("plain_reply");
    {
        let db = w.db.lock().unwrap();
        // as FERB records each end: the stop's words are the outcome's summary; FERB's own stop reads failed
        ended(
            &db,
            "st",
            "cancelled",
            json!({"summary": "stopped by you", "stop_reason": ""}),
        );
        ended(
            &db,
            "fs",
            "failed",
            json!({"summary": "FERB was stopped", "stop_reason": ""}),
        );
        // a request in parts that he stopped, one FERB's stop ended, and one that ended on his No
        ended(
            &db,
            "sp",
            "cancelled",
            json!({"summary": "Stopped, as you asked.", "stop_reason": ""}),
        );
        ended(
            &db,
            "fp",
            "failed",
            json!({"summary": "I couldn't finish that: FERB was stopped", "stop_reason": ""}),
        );
        ended(
            &db,
            "no",
            "cancelled",
            json!({"summary": "You said no, so I didn't do it.", "stop_reason": ""}),
        );
        let (i, o) = read("tablemap.example", "Tables near you · TableMap");
        call(&db, 1, "st.worker", i, o, None);
    }
    let rpc = rpc(&w);
    let row = |id: &str| {
        rpc.tasks_list(json!({"task_id": id, "trail": true}).as_object().unwrap())
            .unwrap()["tasks"][0]
            .clone()
    };
    let mine = row("st");
    assert_eq!(mine["stopped"]["by"], "you");
    assert_eq!(
        mine["trail"],
        json!([{"id": "worker", "title": mine["name"], "state": "stopped", "site": "tablemap.example",
                "sites": ["tablemap.example"]}])
    );
    assert_eq!(
        mine["stopped"],
        json!({"by": "you", "why": "stopped by you"})
    );
    let ferb = json!({"by": "ferb", "why": "FERB was stopped"});
    assert_eq!(row("fs")["stopped"], ferb);
    // FERB's stop reads failed, and its trail still ends stopped
    assert_eq!(row("fs")["trail"][0]["state"], "stopped");
    assert_eq!(row("sp")["stopped"]["by"], "you");
    assert_eq!(row("fp")["stopped"], ferb);
    assert!(row("no").get("stopped").is_none());
}

// decision: ORCH-809
#[test]
fn a_site_is_told_only_for_a_running_request() {
    let w = support_control::world("plain_reply");
    let inner = w.sup.inner();
    // no request runs: nothing is journaled or told
    let args = json!({"url": "https://tablemap.example/near"});
    inner.site_reached(
        "gone.step.s1",
        "browser.navigate",
        args.as_object().unwrap(),
        None,
    );
    let db = w.db.lock().unwrap();
    let n: i64 = db
        .conn()
        .query_row(
            "SELECT COUNT(*) FROM journal WHERE kind = 'task.site'",
            [],
            |r| r.get(0),
        )
        .unwrap();
    assert_eq!(n, 0);
}

// decision: ORCH-813
#[test]
fn one_day_of_history_is_the_requests_whose_chat_began_that_day() {
    let w = support_control::world("plain_reply");
    {
        let db = w.db.lock().unwrap();
        for id in ["a", "b", "c"] {
            ended(&db, id, "done", json!({}));
        }
        let c = db.conn();
        c.execute(
            "INSERT INTO chat_streams (conversation_id, epoch, last_seq, last_pos, low_pos) VALUES ('c', 'e', 9, 9, 0)",
            [],
        )
        .unwrap();
        // b was asked first on the 2nd, then a; c began on the 1st and was answered on the 2nd; a's deleted entry on
        // the 1st doesn't count
        for (n, (task, day, kind, deleted)) in [
            ("c", "2026-12-01", "message", 0),
            ("a", "2026-12-01", "message", 1),
            ("b", "2026-12-02", "message", 0),
            ("a", "2026-12-02", "message", 0),
            ("c", "2026-12-02", "answer", 0),
            ("b", "2026-12-02", "answer", 0),
        ]
        .into_iter()
        .enumerate()
        {
            c.execute(
                "INSERT INTO chat_entries (id, conversation_id, pos, seq, rev, kind, state, open, request_id, task_id, \
                 created_at, updated_at, day, body_json, deleted) VALUES (?1, 'c', ?2, ?2, 1, ?3, 'sent', 0, ?4, ?5, \
                 '2026-12-02T09:00:00+00:00', '2026-12-02T09:00:00+00:00', ?6, '{}', ?7)",
                rusqlite::params![format!("e{n}"), n as i64 + 1, kind, format!("r-{task}"), task, day, deleted],
            )
            .unwrap();
        }
    }
    let rpc = rpc(&w);
    let ids = |day: &str| -> Vec<String> {
        rpc.tasks_list(json!({"day": day, "cards": true}).as_object().unwrap())
            .unwrap()["tasks"]
            .as_array()
            .unwrap()
            .iter()
            .map(|r| r["task_id"].as_str().unwrap().to_string())
            .collect()
    };
    assert_eq!(ids("2026-12-02"), ["b", "a"]);
    assert_eq!(ids("2026-12-01"), ["c"]);
    assert!(ids("2026-11-30").is_empty());
    assert!(rpc
        .tasks_list(json!({"day": "yesterday"}).as_object().unwrap())
        .is_err());
}

// What a result's cards say from FERB's own records (ORCH-812): pure functions on invented data.

// decision: ORCH-828, ORCH-829
#[test]
fn a_day_s_rows_say_how_each_request_stands() {
    // a recorded request the owner stopped part-way (FERB keeps it for its chat), and three invented ones
    let name = "stop_by_task_stop";
    let stopped = "id-000021";
    let mut w = support_control::world(name);
    let _ = support_control::run(&mut w, name);
    let day = "2025-12-02";
    {
        let db = w.db.lock().unwrap();
        ended(&db, "f", "failed", json!({"fix": {"kind": "retry"}}));
        ended(&db, "q", "running", json!({}));
        ended(&db, "d", "done", json!({}));
        let c = db.conn();
        c.execute(
            "INSERT INTO chat_streams (conversation_id, epoch, last_seq, last_pos, low_pos) VALUES ('c', 'e', 9, 9, 0)",
            [],
        )
        .unwrap();
        for (n, task) in [stopped, "f", "q", "d"].into_iter().enumerate() {
            c.execute(
                "INSERT INTO chat_entries (id, conversation_id, pos, seq, rev, kind, state, open, request_id, task_id, \
                 created_at, updated_at, day, body_json, deleted) VALUES (?1, 'c', ?2, ?2, 1, 'message', 'sent', 0, ?3, \
                 ?4, '2025-12-02T09:00:00+00:00', '2025-12-02T09:00:00+00:00', ?5, '{}', 0)",
                rusqlite::params![format!("e{n}"), n as i64 + 1, format!("r-{task}"), task, day],
            )
            .unwrap();
        }
    }
    // FERB is waiting on him for one of them; the question's first line is what the row says
    let mut open = Approvals::new(|| "ap-a00000000001".to_string());
    open.question(
        &Asker {
            capability: "payment.pay",
            task_id: "q.worker",
            request_id: "r-q",
        },
        "Pay Northgrid $84.20?\nThe page shows this amount.",
        &[],
        None,
    );
    let rpc = rpc_asking(&w, open);
    let listed = rpc
        .tasks_list(json!({"day": day, "cards": true}).as_object().unwrap())
        .unwrap();
    let rows = listed["tasks"].as_array().unwrap().clone();
    assert_eq!(rows.len(), 4, "{rows:?}");
    let row = |id: &str| {
        rows.iter()
            .find(|r| r["task_id"] == id)
            .unwrap_or_else(|| panic!("{id} in {rows:?}"))
            .clone()
    };
    let has = |id: &str| -> Vec<&str> {
        ["fix", "stopped", "can_carry_on", "paused", "asks"]
            .into_iter()
            .filter(|k| row(id).get(*k).is_some())
            .collect()
    };
    // stopped by him and still kept: who stopped it, and that it can be carried on
    assert_eq!(has(stopped), ["stopped", "can_carry_on"]);
    // the recorded stop is read as his (ORCH-829): its outcome has the stop's words as its summary
    assert_eq!(
        row(stopped)["stopped"],
        json!({"by": "you", "why": "stopped by you"})
    );
    assert_eq!(row(stopped)["can_carry_on"], true);
    // failed: its own fix, and nothing to carry on
    assert_eq!(has("f"), ["fix"]);
    assert_eq!(row("f")["fix"], json!({"kind": "retry"}));
    // waiting on him: the open question, by the id that answers it
    assert_eq!(has("q"), ["asks"]);
    assert_eq!(
        row("q")["asks"],
        json!({"approval_id": "ap-a00000000001", "summary": "Pay Northgrid $84.20?"})
    );
    // done: none of them
    assert_eq!(has("d"), Vec::<&str>::new());
    // the request's own page says the same
    let page = rpc
        .tasks_list(json!({"task_id": "q"}).as_object().unwrap())
        .unwrap()["tasks"][0]
        .clone();
    assert_eq!(page["asks"], row("q")["asks"]);
    // the plain list (the Tasks page) is as it was: no question is looked up for it
    let plain = rpc
        .tasks_list(json!({"cards": true}).as_object().unwrap())
        .unwrap();
    assert!(plain["tasks"]
        .as_array()
        .unwrap()
        .iter()
        .all(|r| r.get("asks").is_none() && r.get("stopped").is_none()));
}

fn mv(from: &str, to: &str) -> (String, String) {
    (from.to_string(), to.to_string())
}

// decision: ORCH-812
#[test]
fn the_files_a_task_moved_are_one_card_by_folder() {
    let moves = [
        mv(
            "/Users/sam/Downloads/IMG_2041.jpeg",
            "/Users/sam/Downloads/Pictures/IMG_2041.jpeg",
        ),
        mv(
            "/Users/sam/Downloads/Lease.pdf",
            "/Users/sam/Downloads/Papers/Lease.pdf",
        ),
        mv(
            "/Users/sam/Downloads/Scan 3.png",
            "/Users/sam/Downloads/Pictures/Scan 3.png",
        ),
        // moved on: counted once, where it ended
        mv(
            "/Users/sam/Downloads/Papers/Lease.pdf",
            "/Users/sam/Downloads/Leases/Lease.pdf",
        ),
        // a rename in place is not a move
        mv("/Users/sam/Downloads/a.txt", "/Users/sam/Downloads/b.txt"),
    ];
    assert_eq!(
        moves_card(&moves).unwrap(),
        json!({"type": "moves", "count": 3, "from": "Downloads", "from_path": "/Users/sam/Downloads",
               "folders": [
                   {"name": "Pictures", "path": "/Users/sam/Downloads/Pictures", "count": 2,
                    "names": ["IMG_2041.jpeg", "Scan 3.png"]},
                   {"name": "Leases", "path": "/Users/sam/Downloads/Leases", "count": 1, "names": ["Lease.pdf"]}]})
    );
    assert!(moves_card(&moves[..1]).is_none(), "one file is no batch");
    let two = [
        mv("/Users/sam/Desktop/a.png", "/Users/sam/Pictures/a.png"),
        mv("/Users/sam/Downloads/b.png", "/Users/sam/Pictures/b.png"),
    ];
    let card = moves_card(&two).unwrap();
    assert!(card.get("from").is_none(), "they came from two folders");
    assert_eq!(card["folders"][0]["count"], 2);
}

fn rule(repeat: &str, weekday: Option<i64>) -> Rule {
    Rule {
        repeat: repeat.to_string(),
        at: "08:00".to_string(),
        weekday,
        every_minutes: None,
        tz: "Europe/London".to_string(),
        when_active: false,
    }
}

// decision: ORCH-812
#[test]
fn a_repeat_by_the_day_says_its_week_and_any_other_none() {
    assert_eq!(
        week(&rule("weekdays", None)).unwrap(),
        (
            vec![true, true, true, true, true, false, false],
            "08:00".to_string()
        )
    );
    assert_eq!(week(&rule("daily", None)).unwrap().0, vec![true; 7]);
    assert_eq!(
        week(&rule("weekly", Some(3))).unwrap().0,
        vec![false, false, false, true, false, false, false]
    );
    assert!(week(&rule("weekly", None)).is_none());
    assert!(week(&rule("every", None)).is_none());
    assert!(week(&rule("none", None)).is_none());
    let card = with_week(
        json!({"type": "event", "kind": "schedule"}),
        Some(&rule("weekdays", None)),
    );
    assert_eq!(card["at"], "08:00");
    assert_eq!(
        with_week(json!({"type": "event"}), Some(&rule("every", None))),
        json!({"type": "event"})
    );
}

// decision: ORCH-812
#[test]
fn a_file_s_kind_is_its_name_s_and_its_folder_is_said_from_home() {
    assert_eq!(file_kind("Lantern menu.PNG", false), "picture");
    assert_eq!(file_kind("walk.mov", false), "video");
    assert_eq!(file_kind("Lease summary.pdf", false), "document");
    assert_eq!(file_kind("Lease", true), "folder");
    assert_eq!(
        folder_words("/Users/sam/Documents/Lease", "/Users/sam"),
        "Documents › Lease"
    );
    assert_eq!(folder_words("/Users/sam", "/Users/sam"), "");
    assert_eq!(
        folder_words("/Users/samuel/Notes", "/Users/sam"),
        "Users › samuel › Notes"
    );
    assert_eq!(
        folder_words("/Volumes/Backup/Old", "/Users/sam"),
        "Volumes › Backup › Old"
    );
}

fn memory(db: &ferb_store::Db, id: &str, content: &str, origin: &str, status: &str, ended: bool) {
    let at = "2026-11-12T09:00:00+00:00";
    db.conn()
        .execute(
            "INSERT INTO memory_items (id, kind, subject, key, content, origin, status, confidence, observed_at, \
             valid_from, valid_to, supersedes, created_at) VALUES (?1, 'fact', 'owner', ?1, ?2, ?3, ?4, 1.0, ?5, ?5, ?6, \
             NULL, ?5)",
            rusqlite::params![id, content, origin, status, at, ended.then_some(at)],
        )
        .unwrap();
}

fn shown(db: &ferb_store::Db, n: usize, task: &str, reference: &str) {
    db.conn()
        .execute(
            "INSERT INTO spans (id, task_id, kind, started_at, ended_at, input_json, output_json, error) \
             VALUES (?, ?, 'context.exposure', ?, ?, ?, '{}', NULL)",
            rusqlite::params![
                format!("{task}-x{n}"),
                task,
                format!("2026-12-04T09:0{n}:00+00:00"),
                format!("2026-12-04T09:0{n}:00+00:00"),
                json!({"source_refs": [], "reference": reference}).to_string(),
            ],
        )
        .unwrap();
}

// decision: ORCH-831
#[test]
fn the_memories_a_request_relied_on_are_the_ones_it_named_among_those_ferb_gave_it() {
    let w = support_control::world("plain_reply");
    let db = w.db.lock().unwrap();
    ended(&db, "tm", "done", json!({}));
    memory(
        &db,
        "m-office",
        "the office is on Curtain Road",
        "owner_stated",
        "active",
        false,
    );
    memory(
        &db,
        "m-quiet",
        "likes a quiet table",
        "inferred",
        "active",
        false,
    );
    memory(
        &db,
        "m-gone",
        "an old address",
        "owner_stated",
        "retracted",
        false,
    );
    memory(
        &db,
        "m-was",
        "worked at the old place",
        "owner_stated",
        "active",
        true,
    );
    memory(
        &db,
        "m-else",
        "another request's",
        "owner_stated",
        "active",
        false,
    );
    // what FERB's code showed the request's runs because it matched, in order; the same one twice counts once
    shown(&db, 1, "tm", "memory.read item_id=m-office");
    shown(&db, 2, "tm", "chat.history");
    shown(&db, 3, "tm.step.s1", "memory.read item_id=m-gone");
    shown(&db, 4, "tm.step.s1", "memory.read item_id=m-was");
    shown(&db, 5, "tm.step.s1", "memory.read item_id=m-office");
    shown(&db, 6, "tm.step.s1", "memory.learned item_id=m-quiet");
    shown(&db, 7, "tmx", "memory.read item_id=m-else");
    // and what a worker opened itself
    call(
        &db,
        8,
        "tm.step.s1",
        json!({"tool": "memory.read", "kind": "read", "args": {"item_id": "m-quiet"}}),
        json!({}),
        None,
    );
    // the worker named five: one FERB never gave it, one shown to another request, one no longer kept
    let followed: Vec<String> = [
        "m-quiet",
        "m-invented",
        "m-else",
        "m-office",
        "m-gone",
        "m-quiet",
    ]
    .iter()
    .map(|s| s.to_string())
    .collect();
    assert_eq!(
        used_memory(&db, "tm", &followed),
        vec![
            (
                "m-quiet".to_string(),
                "likes a quiet table".to_string(),
                "inferred".to_string(),
                "2026-11-12T09:00:00+00:00".to_string()
            ),
            (
                "m-office".to_string(),
                "the office is on Curtain Road".to_string(),
                "owner_stated".to_string(),
                "2026-11-12T09:00:00+00:00".to_string()
            ),
        ]
    );
    // shown but not relied on: nothing to say
    assert!(used_memory(&db, "tm", &[]).is_empty());
    assert!(used_memory(&db, "t-none", &followed).is_empty());
}

// decision: ORCH-822
#[test]
fn what_only_the_worker_can_say_becomes_cards_marked_the_worker_s() {
    let zone = ferb_clock::zone::Zone::utc();
    let when = |t: &str| ferb_supervisor::flow::card_facts::local_time(&zone, t);
    let thing = |kind: &str, more: Value| {
        let mut t = json!({"kind": kind, "title": "", "detail": "", "foot": "", "when": "", "end": "", "who": "",
                           "amount": "", "url": "", "path": "", "items": [], "pick": ""});
        for (k, v) in more.as_object().unwrap() {
            t[k] = v.clone();
        }
        t
    };
    let mut cards = vec![
        json!({"type": "file", "path": "/FX/home/Pictures/lantern.png", "name": "lantern.png"}),
    ];
    let reached = vec!["lanternkitchen.example".to_string()];
    let made = ferb_orchestrator::things::cards(
        &[
            thing(
                "booking",
                json!({"title": "Lantern Kitchen", "when": "2026-12-10T20:00", "detail": "table for four",
                "foot": "Under Sam", "who": "14 Mill Lane", "url": "https://lanternkitchen.example/booking/41"}),
            ),
            // a page on a site the task never reached is not kept; a day alone is no time
            thing(
                "booking",
                json!({"title": "Harbour Rooms", "when": "2026-12-11",
                "url": "https://elsewhere.example/confirm"}),
            ),
            thing(
                "event",
                json!({"title": "Supplier call", "when": "2026-12-12T11:00:00+05:30",
                "end": "2026-12-12T11:30:00+05:30", "who": "Work"}),
            ),
            thing(
                "call",
                json!({"who": "Lantern Kitchen", "title": "Table moved to 8:30", "detail": "They had it free."}),
            ),
            thing(
                "refund",
                json!({"title": "Northwind Air", "amount": "£84.00", "detail": "To your card in 3 to 5 days",
                "foot": "The flight was cancelled"}),
            ),
            thing(
                "pick",
                json!({"title": "Standing desks", "pick": "Arc Desk", "detail": "The only one under budget."}),
            ),
            thing(
                "list",
                json!({"title": "To pack", "items": ["Passport", "", "Charger"]}),
            ),
            thing(
                "caption",
                json!({"path": "/FX/home/Pictures/lantern.png", "title": "The menu board",
                "detail": "Tonight's set menu on the wall."}),
            ),
            // nothing the card could show, and a kind FERB keeps to its own records: no card
            thing("booking", json!({})),
            thing(
                "paid",
                json!({"title": "Northwind Air", "amount": "£84.00"}),
            ),
        ],
        &mut cards,
        &reached,
        &when,
    );
    // the first six things only (MOST), each marked the worker's
    assert_eq!(made.len(), 6, "{made:?}");
    assert!(made.iter().all(|c| c["by"] == "worker"));
    assert_eq!(
        made[0],
        json!({"type": "booking", "place": "Lantern Kitchen", "when": "2026-12-10T20:00:00+00:00",
               "detail": "table for four", "foot": "Under Sam", "address": "14 Mill Lane",
               "url": "https://lanternkitchen.example/booking/41", "site": "lanternkitchen.example", "by": "worker"})
    );
    assert_eq!(
        made[1],
        json!({"type": "booking", "place": "Harbour Rooms", "by": "worker"})
    );
    assert_eq!(made[2]["kind"], "calendar");
    assert_eq!(made[2]["when"], "2026-12-12T11:00:00+05:30");
    assert_eq!(made[2]["calendar"], "Work");
    assert!(made[2].get("id").is_none() && made[2].get("undo").is_none());
    assert_eq!(
        made[3],
        json!({"type": "call", "recipient": "Lantern Kitchen", "outcome": "Table moved to 8:30",
                               "said": "They had it free.", "by": "worker"})
    );
    assert_eq!(made[4]["type"], "refund");
    assert_eq!(made[4]["reason"], "The flight was cancelled");
    assert_eq!(
        made[5],
        json!({"type": "comparison", "title": "Standing desks", "pick": "Arc Desk",
                               "reason": "The only one under budget.", "by": "worker"})
    );
    // past the six: the list and the caption were not read
    assert!(cards[0].get("title").is_none());
    let mut cards = vec![
        json!({"type": "file", "path": "/FX/home/Pictures/lantern.png", "name": "lantern.png"}),
        json!({"type": "send", "kind": "call", "recipient": "Lantern Kitchen", "app": "FaceTime"}),
    ];
    let made = ferb_orchestrator::things::cards(
        &[
            thing(
                "list",
                json!({"title": "To pack", "items": ["Passport", "", "Charger"]}),
            ),
            thing(
                "caption",
                json!({"path": "/FX/home/Pictures/lantern.png", "title": "The menu board",
                "detail": "Tonight's set menu on the wall."}),
            ),
            thing(
                "caption",
                json!({"path": "/FX/home/Pictures/other.png", "title": "Not a file of this result"}),
            ),
            // a call FERB's own records show: what was said joins that card
            thing(
                "call",
                json!({"who": "lantern kitchen", "title": "Table moved to 8:30"}),
            ),
            // a call with no one named is no card
            thing("call", json!({"title": "No answer"})),
        ],
        &mut cards,
        &reached,
        &when,
    );
    assert_eq!(
        made,
        vec![
            json!({"type": "list", "title": "To pack", "items": ["Passport", "Charger"], "by": "worker"})
        ]
    );
    assert_eq!(cards[0]["title"], "The menu board");
    assert_eq!(cards[0]["detail"], "Tonight's set menu on the wall.");
    // the words on FERB's file card are the worker's, and the card says so
    assert_eq!(cards[0]["by"], "worker");
    assert_eq!(
        cards[1],
        json!({"type": "send", "kind": "call", "recipient": "Lantern Kitchen", "app": "FaceTime",
                               "outcome": "Table moved to 8:30"})
    );
    assert_eq!(cards.len(), 2);
}

// A moves card and a made file's card say they can be taken back (ORCH-825): pure functions on invented data and a
// temporary folder.
// decision: ORCH-825
#[test]
fn a_moves_card_and_a_made_file_s_card_say_they_can_be_taken_back() {
    use std::os::unix::fs::MetadataExt;

    use ferb_orchestrator::undo::Made;
    use ferb_supervisor::flow::card_facts::{made_undo, moves_undo};

    // the card counts a move FERB can't read back with its time: no Undo, since it would not be whole
    let mut card = json!({"type": "moves", "count": 3});
    moves_undo(&mut card, "t-1", 2);
    assert!(card.get("undo").is_none());
    moves_undo(&mut card, "t-1", 3);
    assert_eq!(card["undo"], json!({"id": "u-files-t-1", "state": "can"}));

    let dir = tempfile::tempdir().unwrap();
    let home = std::fs::canonicalize(dir.path())
        .unwrap()
        .to_string_lossy()
        .into_owned();
    let path = format!("{home}/notes.md");
    std::fs::write(&path, "written").unwrap();
    let meta = std::fs::metadata(&path).unwrap();
    let made = vec![(
        "sp-9".to_string(),
        Made {
            path: path.clone(),
            device: meta.dev() as i64,
            inode: meta.ino(),
            mtime_ns: meta.mtime() * 1_000_000_000 + meta.mtime_nsec(),
        },
    )];
    let mut file = json!({"type": "file", "path": "~/notes.md"});
    made_undo(&mut file, &home, &made);
    assert_eq!(file["undo"], json!({"id": "u-made-sp-9", "state": "can"}));
    // a file this request didn't make, and the made one once it was written into again
    let mut other = json!({"type": "file", "path": "~/other.md"});
    made_undo(&mut other, &home, &made);
    assert!(other.get("undo").is_none());
    std::fs::write(&path, "written again, by him, and longer").unwrap();
    let mut file = json!({"type": "file", "path": "~/notes.md"});
    made_undo(&mut file, &home, &made);
    assert!(file.get("undo").is_none());
}
