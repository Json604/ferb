//! History's search index (migration 0072, APP-1182): written marks, newest-first batches under a time budget, his
//! words as a word's start, what ended only, a deleted task's copy gone; and the sites' icons kept (APP-1183).

use std::time::{Duration, Instant};

use ferb_store::{site_icons, task_search as ts, Db};
use tempfile::TempDir;

fn store(tmp: &TempDir) -> Db {
    let db = Db::open(tmp.path().join("ferb.db")).unwrap();
    db.migrate().unwrap();
    db
}

fn task(db: &Db, id: &str, parent: Option<&str>, status: &str, created: &str) {
    db.conn()
        .execute(
            "INSERT INTO tasks (id, tree_id, parent_id, request_id, goal, identity, role, scopes_json, status, \
             outcome_json, created_at, updated_at) VALUES (?, ?, ?, ?, 'a goal', 'owner', 'worker', '[]', ?, '{}', ?, ?)",
            rusqlite::params![id, parent.unwrap_or(id), parent, format!("r-{id}"), status, created, created],
        )
        .unwrap();
}

fn dirty(db: &Db) -> Vec<String> {
    let mut v = ts::pending(db.conn(), 100).unwrap();
    v.sort();
    v
}

fn later() -> Instant {
    Instant::now() + Duration::from_secs(5)
}

// decision: APP-1182
#[test]
fn every_write_that_changes_what_a_request_shows_marks_it() {
    let tmp = TempDir::new().unwrap();
    let db = store(&tmp);
    task(&db, "a", None, "running", "2026-12-01T10:00:00+00:00");
    task(
        &db,
        "a.step",
        Some("a"),
        "running",
        "2026-12-01T10:00:01+00:00",
    );
    assert_eq!(dirty(&db), ["a"], "a root task is marked, never a step");
    ts::put(db.conn(), "a", "2026-12-01T10:00:00+00:00", "words").unwrap();
    assert!(dirty(&db).is_empty());
    db.conn()
        .execute("UPDATE tasks SET status = 'done' WHERE id = 'a'", [])
        .unwrap();
    assert_eq!(dirty(&db), ["a"]);
    ts::put(db.conn(), "a", "2026-12-01T10:00:00+00:00", "words").unwrap();
    db.conn()
        .execute(
            "INSERT INTO task_results (task_id, at, status, goal, answer, shown) VALUES ('a', 'x', 'done', 'g', 'an answer', 0)",
            [],
        )
        .unwrap();
    assert_eq!(dirty(&db), ["a"], "its result");
    ts::put(db.conn(), "a", "2026-12-01T10:00:00+00:00", "words").unwrap();
    db.conn()
        .execute(
            "INSERT INTO task_result_names (task_id, name) VALUES ('a', 'A name')",
            [],
        )
        .unwrap();
    assert_eq!(dirty(&db), ["a"], "its name");
    // a write's own conflict clause, which SQLite imposes on its triggers' statements, never turns a mark already
    // there into a refused write
    let verbs = [
        "INSERT OR ROLLBACK",
        "INSERT OR ABORT",
        "INSERT OR FAIL",
        "INSERT OR REPLACE",
        "INSERT",
    ];
    for (n, verb) in verbs.into_iter().enumerate() {
        let id = format!("v{n}");
        db.conn()
            .execute("INSERT INTO task_search_dirty (task) VALUES (?)", [&id])
            .unwrap();
        db.conn()
            .execute(
                &format!(
                    "{verb} INTO tasks (id, tree_id, parent_id, request_id, goal, identity, role, scopes_json, \
                     status, outcome_json, created_at, updated_at) VALUES (?1, ?1, NULL, 'r', 'g', 'owner', \
                     'worker', '[]', 'done', '{{}}', 'x', 'x')"
                ),
                [&id],
            )
            .unwrap_or_else(|e| panic!("{verb}: {e}"));
        db.conn()
            .execute(
                &format!(
                    "{verb} INTO task_results (task_id, at, status, goal, answer, shown) \
                     VALUES (?, 'y', 'done', 'g', 'b', 0)"
                ),
                [&id],
            )
            .unwrap_or_else(|e| panic!("{verb}: {e}"));
    }
}

// decision: APP-1182
#[test]
fn the_tasks_ferb_had_before_the_index_are_all_marked_once() {
    let tmp = TempDir::new().unwrap();
    let db = Db::open(tmp.path().join("ferb.db")).unwrap();
    // a store at 0071 with tasks in it, then 0072
    let all = ferb_store::Migration::embedded();
    let before: Vec<_> = all
        .iter()
        .filter(|m| !m.name.starts_with("0072"))
        .cloned()
        .collect();
    db.migrate_files(&before).unwrap();
    task(&db, "old", None, "done", "2026-11-01T10:00:00+00:00");
    task(
        &db,
        "old.step",
        Some("old"),
        "done",
        "2026-11-01T10:00:01+00:00",
    );
    db.migrate().unwrap();
    assert_eq!(dirty(&db), ["old"]);
}

// decision: APP-1182
#[test]
fn newest_first_in_batches_by_when_each_was_asked_whatever_its_zone() {
    let tmp = TempDir::new().unwrap();
    let db = store(&tmp);
    // asked 09:00 UTC, 10:00 UTC (written in +05:30), 11:00 UTC; and one still running
    for (id, at) in [
        ("first", "2026-12-01T09:00:00+00:00"),
        ("second", "2026-12-01T15:30:00+05:30"),
        ("third", "2026-12-01T11:00:00+00:00"),
        ("going", "2026-12-01T12:00:00+00:00"),
    ] {
        task(
            &db,
            id,
            None,
            if id == "going" { "running" } else { "done" },
            at,
        );
        ts::put(db.conn(), id, at, &format!("Sign the lease, {id}")).unwrap();
    }
    let q = ts::phrase("lease").unwrap();
    let one = ts::newest(db.conn(), &q, None, 2, later()).unwrap();
    let ids: Vec<&str> = one.found.iter().map(|(_, t)| t.as_str()).collect();
    assert_eq!(
        ids,
        ["third", "second"],
        "newest asked first; a running one isn't History's"
    );
    assert!(one.more && !one.stopped);
    let two = ts::newest(db.conn(), &q, one.cursor, 2, later()).unwrap();
    assert_eq!(
        two.found
            .iter()
            .map(|(_, t)| t.as_str())
            .collect::<Vec<_>>(),
        ["first"]
    );
    assert!(!two.more, "the end");
    assert_eq!(ts::count(db.conn(), &q, later()).unwrap(), Some(3));
}

// decision: APP-1182
#[test]
fn his_words_are_found_at_a_word_s_start_in_any_case_and_accent() {
    let tmp = TempDir::new().unwrap();
    let db = store(&tmp);
    for (id, text) in [
        ("please", "Reply to Sam, please"),
        ("leases", "Compare the LEASES"),
        ("cafe", "Book the café for Friday"),
        ("phrase", "Sign the lease by five"),
    ] {
        task(&db, id, None, "done", "2026-12-01T09:00:00+00:00");
        ts::put(db.conn(), id, "2026-12-01T09:00:00+00:00", text).unwrap();
    }
    let found = |words: &str| -> Vec<String> {
        let mut v: Vec<String> =
            ts::newest(db.conn(), &ts::phrase(words).unwrap(), None, 50, later())
                .unwrap()
                .found
                .into_iter()
                .map(|(_, t)| t)
                .collect();
        v.sort();
        v
    };
    assert_eq!(
        found("lease"),
        ["leases", "phrase"],
        "never inside another word"
    );
    assert_eq!(found("Cafe"), ["cafe"]);
    assert_eq!(
        found("the lea"),
        ["leases", "phrase"],
        "his words in order, the last a word's start"
    );
    assert_eq!(found("lease the"), Vec::<String>::new());
    assert!(ts::phrase(" ,. ").is_none(), "no word, no search");
}

// decision: APP-1182
#[test]
fn a_batch_the_budget_ends_says_stopped_and_goes_on_from_where_it_was() {
    let tmp = TempDir::new().unwrap();
    let db = store(&tmp);
    task(&db, "a", None, "done", "2026-12-01T09:00:00+00:00");
    ts::put(db.conn(), "a", "2026-12-01T09:00:00+00:00", "lease").unwrap();
    let q = ts::phrase("lease").unwrap();
    let spent = ts::newest(db.conn(), &q, Some(42), 50, Instant::now()).unwrap();
    assert!(spent.stopped && spent.more && spent.found.is_empty());
    assert_eq!(
        spent.cursor,
        Some(42),
        "the next batch starts where this one was"
    );
    assert_eq!(ts::count(db.conn(), &q, Instant::now()).unwrap(), None);
}

// decision: APP-1182
#[test]
fn a_task_that_goes_takes_its_copy_and_a_tie_keeps_both() {
    let tmp = TempDir::new().unwrap();
    let db = store(&tmp);
    for id in ["a", "b"] {
        task(&db, id, None, "done", "2026-12-01T09:00:00+00:00");
        ts::put(db.conn(), id, "2026-12-01T09:00:00+00:00", "lease").unwrap();
    }
    let q = ts::phrase("lease").unwrap();
    assert_eq!(
        ts::count(db.conn(), &q, later()).unwrap(),
        Some(2),
        "asked in the same instant"
    );
    db.conn()
        .execute("DELETE FROM tasks WHERE id = 'a'", [])
        .unwrap();
    assert_eq!(ts::count(db.conn(), &q, later()).unwrap(), Some(1));
    let left: i64 = db
        .conn()
        .query_row("SELECT COUNT(*) FROM task_search", [], |r| r.get(0))
        .unwrap();
    assert_eq!(left, 1);
    // indexed again, a row keeps its place
    ts::put(db.conn(), "b", "2026-12-01T09:00:00+00:00", "other words").unwrap();
    assert_eq!(ts::count(db.conn(), &q, later()).unwrap(), Some(0));
}

// decision: APP-1183
#[test]
fn an_icon_is_kept_per_host_and_only_a_result_s_hosts_are_named() {
    let tmp = TempDir::new().unwrap();
    let db = store(&tmp);
    let c = db.conn();
    assert!(site_icons::get(c, "github.com").unwrap().is_none());
    c.execute(
        "INSERT INTO task_result_cards (task_id, cards_json) VALUES ('t', '[{\"type\": \"link\", \"host\": \"github.com\"}]')",
        [],
    )
    .unwrap();
    assert!(site_icons::named_by_a_result(c, "github.com").unwrap());
    assert!(
        !site_icons::named_by_a_result(c, "hub.com").unwrap(),
        "a whole host, quoted"
    );
    assert!(!site_icons::named_by_a_result(c, "example.org").unwrap());
    // decision: ORCH-809 — a site a running task reached (the journal's task.site) is named before any result is
    c.execute(
        "INSERT INTO journal (id, at, kind, data_json) VALUES ('j1', '2026-12-04T09:00:00+00:00', 'task.site', \
         '{\"task_id\": \"t2\", \"host\": \"tablemap.example\"}')",
        [],
    )
    .unwrap();
    assert!(site_icons::named_by_a_result(c, "tablemap.example").unwrap());
    assert!(
        !site_icons::named_by_a_result(c, "map.example").unwrap(),
        "a whole host"
    );
    site_icons::put(
        c,
        "github.com",
        Some(b"png"),
        "2026-12-04T10:00:00+00:00",
        "",
    )
    .unwrap();
    assert_eq!(
        site_icons::get(c, "github.com")
            .unwrap()
            .unwrap()
            .png
            .as_deref(),
        Some(&b"png"[..])
    );
    site_icons::put(
        c,
        "github.com",
        None,
        "2026-12-04T11:00:00+00:00",
        "no icon",
    )
    .unwrap();
    let kept = site_icons::get(c, "github.com").unwrap().unwrap();
    assert_eq!((kept.png, kept.why.as_str()), (None, "no icon"));
}

/// Measured, not run by the gate: a store of 50,000 requests, a search's batches (`cargo test -p ferb-store --test
/// task_search -- --ignored --nocapture`).
#[test]
#[ignore]
fn fifty_thousand_requests() {
    let tmp = TempDir::new().unwrap();
    let db = store(&tmp);
    let c = db.conn();
    let words = [
        "lease",
        "plumber",
        "invoice",
        "flight",
        "brief",
        "maya",
        "sam",
        "report",
        "photos",
        "bill",
        "council",
        "insurance",
        "venue",
        "gift",
        "boiler",
        "quotes",
        "github",
        "mail",
        "calendar",
        "weather",
    ];
    c.execute_batch("BEGIN").unwrap();
    for n in 0..50_000u32 {
        let id = format!("t{n:05}");
        let at = format!(
            "2026-{:02}-{:02}T{:02}:{:02}:00+00:00",
            1 + n % 11,
            1 + n % 28,
            n % 24,
            n % 60
        );
        task(&db, &id, None, "done", &at);
        let text = format!(
            "Do the {} for {} and the {}\n{}\nDone: {} {} {} with a long answer that says what came back in some detail",
            words[(n % 20) as usize],
            words[(n / 20 % 20) as usize],
            words[(n / 400 % 20) as usize],
            id,
            words[(n / 7 % 20) as usize],
            words[(n / 13 % 20) as usize],
            words[(n / 17 % 20) as usize]
        );
        ts::put(c, &id, &at, &text).unwrap();
    }
    c.execute_batch("COMMIT").unwrap();
    for q in ["lease", "maya", "sam ins", "zzz"] {
        let phrase = ts::phrase(q).unwrap();
        let t = Instant::now();
        let first = ts::newest(
            c,
            &phrase,
            None,
            50,
            Instant::now() + Duration::from_millis(300),
        )
        .unwrap();
        let a = t.elapsed();
        let t = Instant::now();
        let total = ts::count(c, &phrase, Instant::now() + Duration::from_millis(300)).unwrap();
        let b = t.elapsed();
        let t = Instant::now();
        let ranked = ts::ranked(
            c,
            &ts::any_word(q).unwrap(),
            200,
            Instant::now() + Duration::from_millis(300),
        )
        .unwrap();
        let r = t.elapsed();
        let t = Instant::now();
        let mut cursor = first.cursor;
        for _ in 0..20 {
            cursor = ts::newest(
                c,
                &phrase,
                cursor,
                50,
                Instant::now() + Duration::from_millis(300),
            )
            .unwrap()
            .cursor;
        }
        let deep = t.elapsed() / 20;
        println!(
            "{q:>8}: first batch {} rows in {a:?} (stopped {}), total {total:?} in {b:?}, best ranked {} in {r:?}, a later batch {deep:?}",
            first.found.len(),
            first.stopped,
            ranked.len()
        );
    }
}
