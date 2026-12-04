//! ORCH-808: a request's trail is read from the tool calls FERB's gateway recorded: which sites, each page's own name,
//! what each call was in code's words, the owner's Yes, the tool's error. Invented hosts and pages on a real store.

#![cfg(feature = "store")]

mod common;

use common::real_tempdir;
use ferb_orchestrator::trail;
use ferb_store::Db;
use serde_json::{json, Value};

struct World {
    _dir: tempfile::TempDir,
    db: Db,
    n: usize,
}

fn world() -> World {
    let (dir, real) = real_tempdir();
    let db = Db::open(real.join("ferb.db")).unwrap();
    db.migrate().unwrap();
    World {
        _dir: dir,
        db,
        n: 0,
    }
}

impl World {
    /// A finished tool call of `task`: (input, output, error).
    fn call(&mut self, task: &str, input: Value, output: Value, error: Option<&str>) {
        self.n += 1;
        self.db
            .conn()
            .execute(
                "INSERT INTO spans (id, task_id, kind, started_at, ended_at, input_json, output_json, error) \
                 VALUES (?, ?, 'tool.call', ?, ?, ?, ?, ?)",
                rusqlite::params![
                    format!("s{}", self.n),
                    task,
                    format!("2026-01-01T09:00:{:02}+00:00", self.n),
                    format!("2026-01-01T09:00:{:02}+00:00", self.n),
                    ferb_py::json::dumps(&input),
                    ferb_py::json::dumps(&output),
                    error
                ],
            )
            .unwrap();
    }

    fn yes(&self, id: &str) {
        self.db
            .conn()
            .execute(
                "INSERT INTO confirmations (id, tree_id, rule, key, granted, at) VALUES (?, 't1', 'floor:submit', 'k', 1, \
                 '2026-01-01T09:00:00+00:00')",
                [id],
            )
            .unwrap();
    }
}

/// A booking across two sites: a search site that was only read, and the place's own site where FERB submitted a
/// form the owner approved, then a page that refused.
fn booked(w: &mut World) {
    let find = "t1.step.s1";
    let book = "t1.step.s2";
    w.call(
        find,
        json!({"tool": "browser.open", "kind": "open_tab", "args": {"url": "https://tablemap.example/near"},
               "target": {"site": "tablemap.example"}}),
        json!({"tab": "t1", "url": "https://tablemap.example/near?q=office"}),
        None,
    );
    w.call(
        find,
        json!({"tool": "browser.snapshot", "kind": "read", "args": {"tab": "t1"}, "target": {"site": "tablemap.example"}}),
        json!({"tab": "t1", "url": "https://tablemap.example/near?q=office", "title": "Tables near you · TableMap"}),
        None,
    );
    w.call(
        find,
        json!({"tool": "browser.read", "kind": "read", "args": {"tab": "t1"}, "target": {"site": "tablemap.example"}}),
        json!({"tab": "t1", "text": "Eleven places"}),
        None,
    );
    w.call(
        book,
        json!({"tool": "browser.navigate", "kind": "navigate", "args": {"tab": "t1", "url": "https://lanternkitchen.example/book"},
               "target": {"site": "lanternkitchen.example"}}),
        json!({"tab": "t1", "url": "https://lanternkitchen.example/book"}),
        None,
    );
    w.call(
        book,
        json!({"tool": "browser.snapshot", "kind": "read", "args": {"tab": "t1"}, "target": {"site": "lanternkitchen.example"}}),
        json!({"tab": "t1", "url": "https://lanternkitchen.example/book", "title": "Book a table · Lantern Kitchen"}),
        None,
    );
    w.call(
        book,
        json!({"tool": "browser.act", "kind": "fill_form", "args": {"tab": "t1", "action": "type"},
               "target": {"site": "lanternkitchen.example", "page": "https://lanternkitchen.example/book"},
               "facts": {"page_url": "https://lanternkitchen.example/book"}}),
        json!({"ok": true}),
        None,
    );
    w.yes("c1");
    w.call(
        book,
        json!({"tool": "browser.act", "kind": "click", "fact_kinds": ["submit"], "declared": "pay", "confirmations": ["c1"],
               "args": {"tab": "t1", "action": "click"},
               "target": {"site": "lanternkitchen.example", "page": "https://lanternkitchen.example/book"},
               "facts": {"page_url": "https://lanternkitchen.example/book", "submits_form": true}}),
        json!({"ok": true}),
        None,
    );
    w.call(
        book,
        json!({"tool": "browser.snapshot", "kind": "read", "args": {"tab": "t1"}, "target": {"site": "lanternkitchen.example"}}),
        json!({}),
        Some("No tables available at this time. Try 9:15 PM.\nmore"),
    );
    // not a page: a Mac app's call and a file read are no visit
    w.call(
        book,
        json!({"tool": "mac.act", "kind": "mac_input", "target": {"site": "com.example.notes"}}),
        json!({}),
        None,
    );
    // a call the boundary refused is no record of a visit
    w.call(
        book,
        json!({"tool": "browser.navigate", "kind": "navigate", "boundary_refused": true,
               "args": {"url": "https://refused.example/"}, "target": {"site": "refused.example"}}),
        json!({}),
        Some("refused"),
    );
}

// decision: ORCH-808
#[test]
fn a_link_card_carries_the_page_s_own_name_and_address_where_ferb_read_one() {
    let mut w = world();
    booked(&mut w);
    let visits = trail::visits(&w.db, "t1").unwrap();
    assert_eq!(
        trail::hosts(&visits),
        vec!["tablemap.example", "lanternkitchen.example"]
    );
    let sites = vec![
        "lanternkitchen.example".to_string(),
        "onlyconnected.example".to_string(),
        "tablemap.example".to_string(),
    ];
    let cards = trail::links(&sites, "Sites contacted: 3 sites", &visits);
    assert_eq!(
        cards,
        vec![
            json!({"type": "link", "host": "lanternkitchen.example", "line": "Sites contacted: 3 sites",
                   "title": "Book a table · Lantern Kitchen", "url": "https://lanternkitchen.example/book"}),
            // a host FERB only connected to has no page to name: the card is as before
            json!({"type": "link", "host": "onlyconnected.example", "line": "Sites contacted: 3 sites"}),
            json!({"type": "link", "host": "tablemap.example", "line": "Sites contacted: 3 sites",
                   "title": "Tables near you · TableMap", "url": "https://tablemap.example/near?q=office"}),
        ]
    );
}

// decision: ORCH-808
#[test]
fn the_sites_of_a_trail_say_each_call_in_code_s_words_the_owner_s_yes_and_where_it_failed() {
    let mut w = world();
    booked(&mut w);
    let visits = trail::visits(&w.db, "t1").unwrap();
    let done = |task: &str| task == "t1.step.s1" || task == "t1.step.s2";
    assert_eq!(
        trail::sites(&visits, &done),
        vec![
            json!({"site": "tablemap.example", "title": "Tables near you · TableMap", "chosen": false,
                   "steps": [{"title": "Opened a page", "state": "done"},
                             {"title": "Read the page", "state": "done"}]}),
            json!({"site": "lanternkitchen.example", "title": "Book a table · Lantern Kitchen", "chosen": true,
                   "steps": [{"title": "Opened a page", "state": "done"},
                             {"title": "Read the page", "state": "done"},
                             {"title": "Filled in a form", "state": "done"},
                             // the measured kind (a submit), never the worker's declaration (pay)
                             {"title": "Submitted it", "state": "done", "line": "You approved this", "approved": true},
                             {"title": "Read the page", "state": "failed",
                              "line": "No tables available at this time. Try 9:15 PM."}]}),
        ]
    );
    // the step that acted didn't end done: no site is marked chosen
    let only_first = |task: &str| task == "t1.step.s1";
    assert!(trail::sites(&visits, &only_first)
        .iter()
        .all(|s| s["chosen"] == json!(false)));
    assert_eq!(
        trail::step_sites(&visits, "t1.step.s2", false),
        vec!["lanternkitchen.example"]
    );
    assert_eq!(
        trail::step_sites(&visits, "t1", true),
        vec!["lanternkitchen.example", "tablemap.example"]
    );
}
