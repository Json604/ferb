//! A result's Undo and Put it back (DMN-627, APP-1192): `results.undos`, `results.undo`, `results.put_back` and the
//! `result.undo` event, on a reminder, a schedule, a memory, the files a request moved and a file it made. Each call
//! changes something only from the state that allows it; a press on a card that is out of date answers the state now.
//! Temporary folders only; the Bin is a stand-in.

mod a_support;

use std::os::unix::fs::MetadataExt;
use std::sync::{Arc, Mutex};

use a_support::{Daemon, Raw, Seq};
use ferb_clock::clock::FakeClock;
use ferb_daemon::areas_a::schedules;
use ferb_daemon::areas_a::undo::FileUndo;
use ferb_orchestrator::undo::{on_disk, Made, Moved};
use ferb_store::Db;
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

/// One undo's state now, as `results.undos` says it.
async fn stands(d: &Daemon, id: &str) -> Value {
    call(d, "results.undos", json!({"ids": [id]})).await["result"]["undos"][0].clone()
}

/// The `result.undo` events told so far, then forgotten.
fn told(d: &Daemon) -> Vec<Value> {
    let mut all = d.published.lock().unwrap();
    let out = all
        .iter()
        .filter(|e| e["topic"] == "result.undo")
        .map(|e| e["data"].clone())
        .collect();
    all.clear();
    out
}

async fn reminder(d: &Daemon, in_s: i64, what: &'static str) -> String {
    d.on(move |st| {
        Box::pin(async move {
            let at = ferb_clock::py::plus_us(&st.now(), in_s * 1_000_000).unwrap();
            st.timers()
                .add("reminder", &at, what, None, None, false, None, "", None)
                .unwrap()
                .id
        })
    })
    .await
}

async fn timer_state(d: &Daemon, id: &str) -> String {
    let id = id.to_owned();
    d.on(move |st| Box::pin(async move { st.timers().get(&id).unwrap().unwrap().state }))
        .await
}

/// A schedule's state and its booked timer's.
async fn schedule_state(d: &Daemon, sid: &str) -> (String, Option<String>) {
    let sid = sid.to_owned();
    d.on(move |st| {
        Box::pin(async move {
            let s = st.schedules().get(&sid).unwrap().unwrap();
            let timer = s
                .timer_id
                .as_ref()
                .map(|t| st.timers().get(t).unwrap().unwrap().state);
            (s.state, timer)
        })
    })
    .await
}

/// A memory he stated in the chat; its id.
async fn save(d: &Daemon, key: &'static str, content: &'static str) -> String {
    d.on(move |st| {
        Box::pin(async move {
            let entry = st
                .journal("chat.message", json!({"text": content}), None)
                .unwrap();
            st.memory
                .save(
                    "preference",
                    "owner",
                    key,
                    content,
                    "owner_stated",
                    &[("journal".into(), entry.id)],
                    1.0,
                    &[],
                    "",
                    Some(true),
                )
                .unwrap()
                .item
                .id
        })
    })
    .await
}

async fn memory_status(d: &Daemon, mid: &str) -> String {
    let mid = mid.to_owned();
    d.on(move |st| Box::pin(async move { st.memory.get(&mid).unwrap().unwrap().status }))
        .await
}

// decision: DMN-627
#[tokio::test]
async fn a_reminder_is_taken_back_and_put_back_until_its_time_has_passed() {
    let tmp = tempfile::tempdir().unwrap();
    let d = Daemon::start(tmp.path(), "01", "id", FakeClock::new(None), Seq::new("id")).await;
    let tid = reminder(&d, 3600, "Call Maya about Thursday").await;
    let id = format!("u-timer-{tid}");
    told(&d);
    assert_eq!(stands(&d, &id).await, json!({"id": id, "state": "can"}));

    let undone = json!({"id": id, "state": "undone", "words": "Removed"});
    assert_eq!(
        call(&d, "results.undo", json!({"id": id})).await["result"],
        undone
    );
    assert_eq!(timer_state(&d, &tid).await, "cancelled");
    // told once, by the timer's own change
    assert_eq!(told(&d), vec![undone.clone()]);
    // a second press changes nothing and answers the state now
    assert_eq!(
        call(&d, "results.undo", json!({"id": id})).await["result"],
        undone
    );
    assert!(told(&d).is_empty());

    let can = json!({"id": id, "state": "can"});
    assert_eq!(
        call(&d, "results.put_back", json!({"id": id})).await["result"],
        can
    );
    assert_eq!(timer_state(&d, &tid).await, "pending");
    assert_eq!(told(&d), vec![can.clone()]);
    // put back, it is no longer a cancelled one: the time it was cancelled at (DMN-626) went with that state
    let was = tid.clone();
    let cancelled_at = d
        .on(move |st| Box::pin(async move { st.timers().cancelled_at(&was).unwrap() }))
        .await;
    assert_eq!(cancelled_at, None);

    // taken back again, and its time passes: nothing to put back, and no words (the card drops the verb)
    call(&d, "results.undo", json!({"id": id})).await;
    d.clock.advance(7200.0);
    told(&d);
    let gone = json!({"id": id, "state": "gone"});
    assert_eq!(stands(&d, &id).await, gone);
    assert_eq!(
        call(&d, "results.put_back", json!({"id": id})).await["result"],
        gone
    );
    assert_eq!(timer_state(&d, &tid).await, "cancelled");

    // one that went off says so; one cancelled another way is told to its card
    let fired = reminder(&d, 60, "Stand up").await;
    d.sql(vec![(
        "UPDATE timers SET state = 'delivered' WHERE id = ?1".to_string(),
        vec![json!(fired)],
    )])
    .await;
    let fid = format!("u-timer-{fired}");
    let off = json!({"id": fid, "state": "gone", "why": "Nothing to take back: it has gone off."});
    assert_eq!(stands(&d, &fid).await, off);
    assert_eq!(
        call(&d, "results.undo", json!({"id": fid})).await["result"],
        off
    );
    let other = reminder(&d, 3600, "Water the plants").await;
    told(&d);
    call(&d, "reminders.cancel", json!({"id": other})).await;
    assert_eq!(
        told(&d),
        vec![json!({"id": format!("u-timer-{other}"), "state": "undone", "words": "Removed"})]
    );

    // ids FERB doesn't know, and a call without one
    for unknown in ["u-timer-none", "u-wish-1", "", "tm-1"] {
        assert_eq!(
            stands(&d, unknown).await,
            json!({"id": unknown, "state": "gone"})
        );
    }
    assert!(call(&d, "results.undo", json!({})).await["error"].is_object());
    assert!(call(&d, "results.undos", json!({"ids": "u-timer-1"})).await["error"].is_object());
    d.close().await;
}

// decision: DMN-627
#[tokio::test]
async fn a_schedule_is_taken_back_and_put_back_with_its_next_run_booked() {
    let tmp = tempfile::tempdir().unwrap();
    let d = Daemon::start(tmp.path(), "01", "id", FakeClock::new(None), Seq::new("id")).await;
    let sid: String = d
        .on(|st| {
            Box::pin(async move {
                let rule = ferb_clock::schedules::Rule::from_json(
                    json!({"repeat": "none", "tz": "UTC"}).as_object().unwrap(),
                );
                let first = ferb_clock::py::plus_us(&st.now(), 3_600_000_000).unwrap();
                let s = st
                    .schedules()
                    .add(
                        "Check the invented page",
                        "check it in an hour",
                        &serde_json::Map::new(),
                        &rule,
                        &first,
                        "none",
                        None,
                        "",
                    )
                    .unwrap();
                let t = schedules::book(&st, &s, &first, "", None).unwrap();
                st.schedules()
                    .set_timer(&s.id, Some(&t.id), Some(&first))
                    .unwrap();
                s.id
            })
        })
        .await;
    let id = format!("u-schedule-{sid}");
    told(&d);
    assert_eq!(stands(&d, &id).await, json!({"id": id, "state": "can"}));
    let undone = json!({"id": id, "state": "undone", "words": "Removed"});
    assert_eq!(
        call(&d, "results.undo", json!({"id": id})).await["result"],
        undone
    );
    assert_eq!(
        schedule_state(&d, &sid).await,
        ("cancelled".to_string(), Some("cancelled".to_string()))
    );
    assert_eq!(told(&d), vec![undone]);

    let can = json!({"id": id, "state": "can"});
    assert_eq!(
        call(&d, "results.put_back", json!({"id": id})).await["result"],
        can
    );
    assert_eq!(
        schedule_state(&d, &sid).await,
        ("active".to_string(), Some("pending".to_string()))
    );
    assert_eq!(told(&d), vec![can]);

    // taken back, and its one run's time passes: it has no run left, so nothing is put back
    call(&d, "results.undo", json!({"id": id})).await;
    d.clock.advance(7200.0);
    let gone = json!({"id": id, "state": "gone"});
    assert_eq!(
        call(&d, "results.put_back", json!({"id": id})).await["result"],
        gone
    );
    assert_eq!(schedule_state(&d, &sid).await.0, "cancelled");
    d.close().await;
}

// decision: DMN-627, MEM-495
#[tokio::test]
async fn a_memory_is_taken_back_and_put_back_and_one_retracted_elsewhere_is_gone() {
    let tmp = tempfile::tempdir().unwrap();
    let d = Daemon::start(tmp.path(), "01", "id", FakeClock::new(None), Seq::new("id")).await;
    let mid = save(&d, "table", "I always want a quiet table").await;
    let id = format!("u-memory-{mid}");
    told(&d);
    assert_eq!(stands(&d, &id).await, json!({"id": id, "state": "can"}));
    let undone = json!({"id": id, "state": "undone", "words": "Not kept"});
    assert_eq!(
        call(&d, "results.undo", json!({"id": id})).await["result"],
        undone
    );
    assert_eq!(memory_status(&d, &mid).await, "retracted");
    assert_eq!(told(&d), vec![undone]);
    let can = json!({"id": id, "state": "can"});
    assert_eq!(
        call(&d, "results.put_back", json!({"id": id})).await["result"],
        can
    );
    assert_eq!(memory_status(&d, &mid).await, "active");
    assert_eq!(told(&d), vec![can]);

    // taken back, then he says it another way: the new one holds its place, so the old one stays away
    call(&d, "results.undo", json!({"id": id})).await;
    save(&d, "table", "I want a table by the window").await;
    let gone = json!({"id": id, "state": "gone"});
    assert_eq!(stands(&d, &id).await, gone);
    assert_eq!(
        call(&d, "results.put_back", json!({"id": id})).await["result"],
        gone
    );
    assert_eq!(memory_status(&d, &mid).await, "retracted");

    // retracted another way (the Memory page's Forget): its card has nothing to offer, and is told
    let other = save(&d, "briefs", "Keep morning briefs short").await;
    let oid = format!("u-memory-{other}");
    told(&d);
    call(&d, "memory.retract", json!({"id": other})).await;
    let gone = json!({"id": oid, "state": "gone"});
    assert_eq!(told(&d), vec![gone.clone()]);
    assert_eq!(
        call(&d, "results.put_back", json!({"id": oid})).await["result"],
        gone
    );
    assert_eq!(memory_status(&d, &other).await, "retracted");
    d.close().await;
}

/// The file side as the composed daemon makes it, without its protection lists; the Bin is a name beside the file.
#[derive(Default)]
struct Disk {
    binned: Mutex<Vec<String>>,
}

impl FileUndo for Disk {
    fn back(&self, moves: &[Moved]) -> Result<(), String> {
        on_disk::back(moves, None)
    }
    fn again(&self, moves: &[Moved]) -> Result<(), String> {
        on_disk::again(moves, None)
    }
    fn bin(&self, made: &Made, _task: &str, _db: &Db) -> Result<(), String> {
        std::fs::rename(&made.path, format!("{}.binned", made.path)).map_err(|e| e.to_string())?;
        self.binned.lock().unwrap().push(made.path.clone());
        Ok(())
    }
    fn binned(&self, made: &Made, _db: &Db) -> bool {
        self.binned.lock().unwrap().contains(&made.path)
    }
    fn unbin(&self, made: &Made, _db: &Db) -> Result<(), String> {
        std::fs::rename(format!("{}.binned", made.path), &made.path).map_err(|e| e.to_string())?;
        self.binned.lock().unwrap().retain(|p| *p != made.path);
        Ok(())
    }
}

/// A finished call of task `t-1`, as the gateway records one.
fn span(id: &str, tool: &str, output: Value) -> (String, Vec<Value>) {
    (
        "INSERT INTO spans (id, task_id, kind, started_at, ended_at, input_json, output_json) VALUES (?1, 't-1', \
         'tool.call', '2100-01-01T00:00:00+00:00', '2100-01-01T00:00:01+00:00', ?2, ?3)"
            .to_string(),
        vec![json!(id), json!(json!({"tool": tool}).to_string()), json!(output.to_string())],
    )
}

// decision: DMN-627, HAND-735, ORCH-825
#[tokio::test]
async fn moved_files_and_a_made_file_are_taken_back_whole_or_not_at_all() {
    let tmp = tempfile::tempdir().unwrap();
    let root = std::fs::canonicalize(tmp.path()).unwrap();
    let at = |rel: &str| root.join(rel).to_string_lossy().into_owned();
    for folder in ["Downloads", "Pictures", "Papers"] {
        std::fs::create_dir(root.join(folder)).unwrap();
    }
    for file in ["Pictures/menu.png", "Papers/lease.pdf", "Papers/notes.md"] {
        std::fs::write(root.join(file), file).unwrap();
    }
    let disk: Arc<dyn FileUndo> = Arc::new(Disk::default());
    let d = Daemon::start_full(
        tmp.path(),
        "01",
        "id",
        FakeClock::new(None),
        Seq::new("id"),
        None,
        Some(disk),
    )
    .await;
    let meta = std::fs::metadata(root.join("Papers/notes.md")).unwrap();
    d.sql(vec![
        span(
            "sp-1",
            "fs.move",
            json!({"path": at("Pictures/menu.png"), "moved_from": at("Downloads/menu.png")}),
        ),
        span(
            "sp-2",
            "fs.move",
            json!({"path": at("Papers/lease.pdf"), "moved_from": at("Downloads/lease.pdf")}),
        ),
        span(
            "sp-3",
            "fs.write",
            json!({"path": at("Papers/notes.md"), "device": meta.dev(), "inode": meta.ino(),
                   "mtime_ns": meta.mtime() * 1_000_000_000 + meta.mtime_nsec()}),
        ),
        // an overwrite kept a copy: never an Undo of its own
        span(
            "sp-4",
            "fs.write",
            json!({"path": at("Papers/lease.pdf"), "device": 1, "inode": 2, "mtime_ns": 3, "recoverable": "rec-1"}),
        ),
    ])
    .await;
    let files = "u-files-t-1";
    assert_eq!(
        stands(&d, files).await,
        json!({"id": files, "state": "can"})
    );
    let back = json!({"id": files, "state": "undone", "words": "Moved back"});
    assert_eq!(
        call(&d, "results.undo", json!({"id": files})).await["result"],
        back
    );
    assert!(root.join("Downloads/menu.png").exists() && root.join("Downloads/lease.pdf").exists());
    assert!(!root.join("Pictures/menu.png").exists());
    let can = json!({"id": files, "state": "can"});
    assert_eq!(
        call(&d, "results.put_back", json!({"id": files})).await["result"],
        can
    );
    assert!(root.join("Pictures/menu.png").exists() && !root.join("Downloads/menu.png").exists());
    // he renames one away: they can't all go back, so none does, and the card says how many
    std::fs::rename(
        root.join("Papers/lease.pdf"),
        root.join("Papers/lease-signed.pdf"),
    )
    .unwrap();
    let changed = json!({"id": files, "state": "gone",
        "why": "You’ve changed 1 of these files since, so they can’t all go back. The list shows where each one is."});
    assert_eq!(
        call(&d, "results.undo", json!({"id": files})).await["result"],
        changed
    );
    assert!(root.join("Pictures/menu.png").exists());

    let made = "u-made-sp-3";
    assert_eq!(stands(&d, made).await, json!({"id": made, "state": "can"}));
    let removed = json!({"id": made, "state": "undone", "words": "Removed"});
    assert_eq!(
        call(&d, "results.undo", json!({"id": made})).await["result"],
        removed
    );
    assert!(!root.join("Papers/notes.md").exists());
    let there = json!({"id": made, "state": "can"});
    assert_eq!(
        call(&d, "results.put_back", json!({"id": made})).await["result"],
        there
    );
    assert!(root.join("Papers/notes.md").exists());
    // written into since: FERB leaves it; an overwritten file and a move's span never had an Undo
    std::fs::write(
        root.join("Papers/notes.md"),
        "his own words now, longer than before",
    )
    .unwrap();
    for id in [made, "u-made-sp-4", "u-made-sp-1", "u-files-t-2"] {
        let gone = json!({"id": id, "state": "gone"});
        assert_eq!(
            call(&d, "results.undo", json!({"id": id})).await["result"],
            gone
        );
    }
    assert!(root.join("Papers/notes.md").exists());
    d.close().await;
}

// decision: DMN-627
#[tokio::test]
async fn without_the_file_side_a_moved_file_has_no_undo() {
    let tmp = tempfile::tempdir().unwrap();
    let d = Daemon::start(tmp.path(), "01", "id", FakeClock::new(None), Seq::new("id")).await;
    d.sql(vec![
        span(
            "sp-1",
            "fs.move",
            json!({"path": "/tmp/x/b/one", "moved_from": "/tmp/x/a/one"}),
        ),
        span(
            "sp-2",
            "fs.move",
            json!({"path": "/tmp/x/b/two", "moved_from": "/tmp/x/a/two"}),
        ),
    ])
    .await;
    assert_eq!(
        stands(&d, "u-files-t-1").await,
        json!({"id": "u-files-t-1", "state": "gone"})
    );
    d.close().await;
}
