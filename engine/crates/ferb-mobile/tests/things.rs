//! APP-1192's phone data (e3): the thing a request came to by the Mac's own rule (PHN-869), what the owner answered a
//! question in its own button words (PHN-871), and what the Live Activity / Live Update may show, through the lock
//! screen's rules (PHN-872).

use ferb_mobile::activity;
use ferb_mobile::api::{OlderState, TranscriptView};
use ferb_mobile::entries::EntrySet;
use ferb_mobile::entry::ChatEntry;
use ferb_mobile::fold::model::ResultCard;
use ferb_mobile::live::LiveState;
use ferb_mobile::question;
use ferb_mobile::status::PhoneStatus;
use ferb_mobile::thing;
use serde_json::{json, Value};

fn kind(cards: Value) -> String {
    let cards: Vec<ResultCard> = cards
        .as_array()
        .unwrap()
        .iter()
        .filter_map(ResultCard::read)
        .collect();
    thing::of(&cards).kind
}

/// The same cases as the Mac's own rule (ferb-supervisor tests/history_search.rs
/// `a_result_s_cards_come_to_one_thing`), so a request is the same thing on every screen.
// decision: PHN-869, APP-1183
// decision: PHN-889
#[test]
fn a_turn_s_cards_come_to_the_thing_the_mac_s_list_says() {
    assert_eq!(kind(json!([])), "brief");
    // ORCH-827: a booking the worker declared is the request's booking, with its time when it gave one, and before a
    // send
    let booked = |cards: Value| {
        let cards: Vec<ResultCard> = cards
            .as_array()
            .unwrap()
            .iter()
            .filter_map(ResultCard::read)
            .collect();
        let t = thing::of(&cards);
        (t.kind, t.at)
    };
    assert_eq!(
        booked(json!([{"type": "send", "recipient": "Maya"},
                      {"type": "booking", "by": "worker", "place": "Lantern Kitchen",
                       "when": "2026-12-10T20:00:00+00:00"}])),
        (
            "booking".to_string(),
            Some("2026-12-10T20:00:00+00:00".to_string())
        )
    );
    assert_eq!(
        booked(json!([{"type": "booking", "by": "worker", "place": "Lantern Kitchen"}])),
        ("booking".to_string(), Some(String::new()))
    );
    assert_eq!(
        booked(json!([{"type": "booking", "by": "worker"}])).0,
        "booking"
    );
    assert_eq!(
        kind(json!([{"type": "note", "item_id": "1", "text": "x"}])),
        "brief"
    );
    assert_eq!(
        kind(json!([{"type": "send", "recipient": "Maya"}])),
        "letter"
    );
    assert_eq!(
        kind(json!([{"type": "event", "what": "Dinner", "when": "Fri 19:30", "kind": "booking"}])),
        "booking"
    );
    assert_eq!(
        kind(json!([{"type": "event", "what": "Call", "when": "16:00", "kind": "reminder"}])),
        "reminder"
    );
    assert_eq!(
        kind(json!([{"type": "reminder", "due": "09:00"}])),
        "reminder"
    );
    assert_eq!(
        kind(json!([{"type": "file", "path": "/tmp/a/Lease.PDF", "name": "Lease.PDF"}])),
        "document"
    );
    let doc =
        thing::of(&[ResultCard::read(&json!({"type": "file", "path": "/x/Lease.PDF"})).unwrap()]);
    assert_eq!(doc.doc_type.as_deref(), Some("PDF"));
    let pic =
        thing::of(&[ResultCard::read(&json!({"type": "file", "path": "/x/shot.png"})).unwrap()]);
    assert_eq!(
        (pic.kind.as_str(), pic.path.as_deref()),
        ("picture", Some("/x/shot.png"))
    );
    // a payment outranks the send and link that came with it
    let paid = thing::of(
        &[
            json!({"type": "send", "recipient": "x"}),
            json!({"type": "payment", "amount": "$5"}),
        ]
        .iter()
        .filter_map(ResultCard::read)
        .collect::<Vec<_>>(),
    );
    assert_eq!(
        (paid.kind.as_str(), paid.amount.as_deref()),
        ("receipt", Some("$5"))
    );
    // the Mac's row field reads the same, and a row without one (an older Mac) has none
    let read = thing::read(&json!({"kind": "booking", "at": "2026-01-01T19:30:00+00:00"})).unwrap();
    assert_eq!(read.at.as_deref(), Some("2026-01-01T19:30:00+00:00"));
    assert!(thing::read(&Value::Null).is_none());
}

/// An answered question keeps what he answered in its own button words; a typed answer is his words; nothing for an
/// open one, an expired one, a hidden input or a review.
// decision: PHN-871
#[test]
fn an_answered_question_says_what_he_answered_in_its_own_words() {
    let body = |answer: Value| {
        json!({"kind": "owner_question", "capability": "ferb.confirm", "title": "Check before FERB goes on",
               "summary": "Change the meeting?", "reason": "r", "options": ["Yes", "No"],
               "labels": ["Change it once", "Don't"], "secret": false, "answer": answer})
    };
    let yes = body(json!({"choice": "Yes", "how": "option", "said": null, "state": "granted"}));
    let shown = question::shown(&yes);
    assert_eq!(
        question::answered("answered", &yes),
        shown.buttons.first().cloned()
    );
    let no = body(json!({"choice": "No", "how": "option", "said": null, "state": "denied"}));
    assert_eq!(
        question::answered("declined", &no),
        shown.buttons.get(1).cloned()
    );
    let typed = body(
        json!({"choice": null, "how": "words", "said": "the Downloads folder", "state": "granted"}),
    );
    assert_eq!(
        question::answered("answered", &typed).as_deref(),
        Some("the Downloads folder")
    );
    assert_eq!(question::answered("open", &yes), None);
    assert_eq!(question::answered("expired", &yes), None);
    let mut secret = typed.clone();
    secret["secret"] = json!(true);
    secret["kind"] = json!("owner_login_code");
    assert_eq!(question::answered("answered", &secret), None);
    // a choice the options don't hold is said as itself
    let other = body(json!({"choice": "Later", "how": "option", "said": null, "state": "granted"}));
    assert_eq!(
        question::answered("answered", &other).as_deref(),
        Some("Later")
    );
}

fn status(questions: Value, running: Value) -> PhoneStatus {
    PhoneStatus::read(
        &json!({"locked": false, "words": true, "approvals": questions, "running": running}),
    )
}

fn question_row(id: &str, capability: &str, kind: &str, needs: Value) -> Value {
    json!({"approval_id": id, "kind": kind, "capability": capability, "task_id": "tk-1",
           "reason": "Keep the window seat?", "options": ["Yes", "No"], "phone": needs,
           "summary": "Keep the window seat?", "title": "Check"})
}

/// The lock screen's rules (PHN-422, PHN-126): a routine question's words and buttons; FERB's own checks wordless with
/// the switch on; a hidden input and held words never worded; the fingerprint's question has no buttons.
// decision: PHN-872, PHN-422
#[test]
fn the_lock_screen_shows_only_what_its_rules_allow() {
    let routine =
        json!({"can_answer": true, "needs_unlock": false, "hidden": false, "fingerprint": false});
    let proof =
        json!({"can_answer": true, "needs_unlock": true, "hidden": false, "fingerprint": true});
    let s = status(
        json!([
            question_row("a-1", "browser.submit", "owner_question", routine.clone()),
            question_row("a-2", "ferb.confirm", "owner_question", routine.clone()),
            question_row("a-3", "browser.submit", "owner_question", proof),
            question_row(
                "a-4",
                "secret.input",
                "owner_login_code",
                json!({"can_answer": true, "needs_unlock": true, "hidden": true, "fingerprint": false})
            ),
        ]),
        json!([]),
    );
    let a = activity::shown(&s, None, true);
    let by = |id: &str| a.asks.iter().find(|q| q.approval_id == id).unwrap().clone();
    let plain = by("a-1");
    assert!(
        plain.routine && plain.words.is_some() && !plain.answers.is_empty(),
        "{plain:?}"
    );
    let check = by("a-2");
    assert!(
        check.words.is_none() && check.answers.is_empty(),
        "{check:?}"
    );
    let fingerprint = by("a-3");
    assert!(
        !fingerprint.routine && fingerprint.needs_fingerprint && fingerprint.answers.is_empty()
    );
    let hidden = by("a-4");
    assert!(hidden.words.is_none() && !hidden.routine);
    // the switch off: FERB's own check is worded as any other
    let open = activity::shown(&s, None, false);
    assert!(open
        .asks
        .iter()
        .find(|q| q.approval_id == "a-2")
        .unwrap()
        .words
        .is_some());
    // words the Mac held back are never shown
    let held = PhoneStatus::read(&json!({"locked": true, "words": false,
        "approvals": [question_row("a-1", "browser.submit", "owner_question", routine)], "running": []}));
    for q in activity::shown(&held, None, false).asks {
        assert!(q.words.is_none() && q.answers.is_empty(), "{q:?}");
    }
}

fn entry(id: &str, pos: i64, kind: &str, request: &str, task: &str, body: Value) -> ChatEntry {
    ChatEntry::read(&json!({
        "id": id, "conversation_id": "S1", "pos": pos, "seq": pos, "rev": 1, "kind": kind,
        "state": if kind == "message" { "working" } else { "done" }, "open": kind == "message",
        // the message is bound to its task once the plan comes (the projector's `plan`)
        "request_id": request, "task_id": task,
        "client_id": "phone-1", "answers": Value::Null, "placement": Value::Null,
        "created_at": "2026-01-02T09:00:00+00:00", "updated_at": "2026-01-02T09:00:00+00:00",
        "day": "2026-01-02", "body": body, "deleted": false,
    }))
    .unwrap()
}

/// A running task the chat follows shows its live line in code's words and its checklist's count, frame by frame, as
/// the chat draws them (engine/fixtures/progress-lines); a task the chat doesn't hold has neither.
// decision: PHN-872, APP-1159
// decision: PHN-884
#[test]
fn a_running_task_shows_its_count_and_live_line_as_the_chat_does() {
    let p = std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("../../fixtures/progress-lines/lines.json");
    let fixture: Value = serde_json::from_str(&std::fs::read_to_string(p).unwrap()).unwrap();
    for case in fixture["cases"].as_array().unwrap() {
        let name = case["name"].as_str().unwrap();
        let request = case["request_id"].as_str().unwrap();
        let task = case["task_id"].as_str().unwrap();
        let mut plan = case["plan"].clone();
        if let Some(c) = plan.get_mut("checklist") {
            c["task_id"] = json!(task);
        }
        let mut set = EntrySet::new();
        let mut live = LiveState::new();
        for e in [
            entry(
                "m",
                10,
                "message",
                request,
                task,
                json!({"text": "do it", "attachments": [], "hidden": []}),
            ),
            entry("p", 11, "plan", request, task, plan),
        ] {
            set.apply(e.clone());
            live.entry(&e);
        }
        let s = status(
            json!([]),
            json!([{"task_id": task, "name": "Its name", "goal": "g"},
                                          {"task_id": "tk-other", "name": "Other", "goal": "g"}]),
        );
        for (i, step) in case["steps"].as_array().unwrap().iter().enumerate() {
            if step["answer"].is_string() {
                break;
            }
            live.frame(Some(request), &step["frame"]);
            let t = set.transcript(0);
            let view = TranscriptView {
                conversation: "S1".into(),
                live: live.view(&t),
                items: t.items,
                questions: t.questions,
                outbox: Vec::new(),
                older: OlderState::Complete,
            };
            let a = activity::shown(&s, Some(&view), true);
            let ours = &a.running[0];
            assert_eq!(ours.name, "Its name");
            if let Some(line) = step["line"].as_str() {
                assert_eq!(
                    ours.line.as_deref(),
                    Some(line),
                    "{name} step {i}: the live line"
                );
            }
            if let Some(done) = step["done"].as_u64() {
                assert_eq!(ours.done, Some(done as u32), "{name} step {i}: its count");
                assert_eq!(
                    ours.total,
                    Some(case["plan"]["checklist"]["steps"].as_array().unwrap().len() as u32)
                );
            }
            let other = &a.running[1];
            assert!(other.line.is_none() && other.done.is_none() && other.sites.is_empty());
        }
        // PHN-873, PHN-884: the sites it reaches come live (`task.site`, ORCH-809), each once, in the order said, as
        // the Mac's watch sends them: from the bus, with no request id (chat_log.rs `feed`); a restart of the watch
        // keeps them, another task's go to it
        for (n, host) in ["desks.example", "shop.example", "desks.example"]
            .iter()
            .enumerate()
        {
            let said = live.frame(
                None,
                &json!({"type": "event", "topic": "task.site",
                        "data": {"task_id": task, "host": host, "step": "s1", "part": null}}),
            );
            assert_eq!(said, n < 2, "a site already said changes nothing");
            if n == 0 {
                live.reset();
            }
        }
        live.frame(
            None,
            &json!({"type": "event", "topic": "task.site",
                    "data": {"task_id": "another-task", "host": "elsewhere.example"}}),
        );
        let t = set.transcript(0);
        let views = live.view(&t);
        let want = vec!["desks.example".to_string(), "shop.example".to_string()];
        assert_eq!(
            views.iter().find(|v| !v.sites.is_empty()).unwrap().sites,
            want
        );
        let view = TranscriptView {
            conversation: "S1".into(),
            live: views,
            items: t.items,
            questions: t.questions,
            outbox: Vec::new(),
            older: OlderState::Complete,
        };
        assert_eq!(
            activity::shown(&s, Some(&view), true).running[0].sites,
            want,
            "{name}"
        );
    }
}

/// A request page says why a paused request waits ("" when he paused it), who stopped a stopped one, its fix.
// decision: PHN-873
#[test]
fn a_request_page_says_why_it_waits_who_stopped_it_and_its_fix() {
    use ferb_mobile::request::RequestPage;
    let row = |r: &Value| ferb_mobile::remote::TaskRow {
        task_id: r["task_id"].as_str().unwrap().into(),
        name: String::new(),
        goal: String::new(),
        status: String::new(),
        created_at: None,
        updated_at: None,
        answer: String::new(),
        steps_done: None,
        steps_total: None,
        sites: Vec::new(),
        thing: None,
        line: None,
    };
    let paused = json!({"task_id": "t", "paused": {"why": "Which size do you want?"},
                        "trail": [{"id": "s1", "title": "Pick", "state": "asks"}]});
    let p = RequestPage::read(&paused, row(&paused));
    assert_eq!(p.paused_why.as_deref(), Some("Which size do you want?"));
    assert_eq!(p.trail[0].state, "asks");
    let he_paused = json!({"task_id": "t", "paused": {"why": ""}});
    assert_eq!(
        RequestPage::read(&he_paused, row(&he_paused))
            .paused_why
            .as_deref(),
        Some("")
    );
    // ORCH-829: the engine's own values: he stopped it (status cancelled), or FERB's global stop ended it (status
    // failed, its trail ending stopped); a request that ended another way has no `stopped`
    let stopped = json!({"task_id": "t", "status": "cancelled", "stopped": {"by": "you", "why": "stopped by you"},
                         "fix": {"kind": "retry", "label": "Try again"}});
    let p = RequestPage::read(&stopped, row(&stopped));
    assert_eq!(
        p.stopped.as_ref().map(|s| (s.by.as_str(), s.why.as_str())),
        Some(("you", "stopped by you"))
    );
    assert_eq!(p.fix.as_ref().unwrap().label, "Try again");
    assert_eq!((p.paused_why, p.can_carry_on), (None, false));
    let ferb_stopped = json!({"task_id": "t", "status": "failed",
                              "stopped": {"by": "ferb", "why": "FERB was stopped"},
                              "trail": [{"id": "s1", "title": "Pay", "state": "stopped"}]});
    let p = RequestPage::read(&ferb_stopped, row(&ferb_stopped));
    assert_eq!(
        p.stopped.as_ref().map(|s| (s.by.as_str(), s.why.as_str())),
        Some(("ferb", "FERB was stopped"))
    );
    assert_eq!(p.trail[0].state, "stopped");
    let said_no = json!({"task_id": "t", "status": "cancelled"});
    assert!(RequestPage::read(&said_no, row(&said_no)).stopped.is_none());
}

/// The plan's own "Picking up …" sentence (ORCH-820) comes to the turn as FERB.app's fold has it.
// decision: PHN-875
#[test]
fn a_plan_that_carries_a_request_on_says_what_it_picks_up() {
    let mut set = EntrySet::new();
    for e in [
        entry(
            "m",
            10,
            "message",
            "r-1",
            "t-1",
            json!({"text": "Carry on", "attachments": [], "hidden": []}),
        ),
        entry(
            "p",
            11,
            "plan",
            "r-1",
            "t-1",
            json!({"text": "Going on with the venue notes.", "picking_up": "Picking up “Venue notes” from 27 Nov."}),
        ),
    ] {
        set.apply(e);
    }
    let t = set.transcript(0);
    let turn = t
        .items
        .iter()
        .find_map(|i| match i {
            ferb_mobile::fold::Item::Turn(x) => Some(x),
            _ => None,
        })
        .unwrap();
    assert_eq!(
        turn.picking_up.as_deref(),
        Some("Picking up “Venue notes” from 27 Nov.")
    );
}

/// A task the chat doesn't hold shows the Mac's own live line and count (ORCH-817); held words show none.
// decision: PHN-876
#[test]
fn a_task_the_chat_doesn_t_hold_shows_the_mac_s_line_and_count() {
    let s = status(
        json!([]),
        json!([{"task_id": "tk-2", "name": "Desks", "goal": "g", "line": "Comparing price and delivery",
                "steps": {"done": 1, "total": 3}}]),
    );
    let a = activity::shown(&s, None, true);
    assert_eq!(
        a.running[0].line.as_deref(),
        Some("Comparing price and delivery")
    );
    assert_eq!((a.running[0].done, a.running[0].total), (Some(1), Some(3)));
    let held = PhoneStatus::read(&json!({"locked": false, "words": false, "approvals": [],
        "running": [{"task_id": "tk-2", "name": "", "goal": "", "line": "Comparing price and delivery"}]}));
    assert_eq!(activity::shown(&held, None, true).running[0].line, None);
}

/// The review says which one assistant its lines came from and how many chats a line rests on (MEM-493).
// decision: PHN-878
#[test]
fn the_review_says_its_assistant_and_each_line_s_chats() {
    use ferb_mobile::review::MemoryReview;
    let r = MemoryReview::read(&json!({"count": 1, "source": "chatgpt",
        "all": [{"answer": "approve", "label": "Keep 1"}, {"answer": "decline", "label": "Keep none"}],
        "some": "Keep {n}", "hint": "Untick anything that isn't right.",
        "parts": [{"part": "offers", "title": "Keep these about you?", "hint": "", "answers": [], "all": [],
                   "groups": [{"title": "", "all": [], "items": [
                       {"id": "m-1", "text": "Likes window seats", "note": "", "answers": [], "chats": 4},
                       {"id": "m-2", "text": "Lives in Pune", "note": "", "answers": []}]}]}]}));
    assert_eq!(r.source.as_deref(), Some("chatgpt"));
    let items = &r.parts[0].groups[0].items;
    assert_eq!((items[0].chats, items[1].chats), (Some(4), None));
    assert_eq!(r.approve_label(2).as_deref(), Some("Keep 1"));
    assert_eq!(MemoryReview::read(&json!({"source": ""})).source, None);
}

/// One of FERB's own checks says what it is (GATE-640): its topic, whether its Yes is hard to undo, the answer that
/// deletes for good, the exact thing as facts, what each answer is doing once pressed, and the pictures on it
/// (ORCH-821); a model's own question and a Mac from before have none, and held words carry none.
// decision: PHN-879
#[test]
fn a_check_says_its_topic_thing_pictures_and_what_each_answer_does() {
    let routine =
        json!({"can_answer": true, "needs_unlock": true, "hidden": false, "fingerprint": false});
    let mut delete = question_row("a-1", "ferb.confirm", "owner_question", routine.clone());
    for (k, v) in [
        ("topic", json!("deletion")),
        ("hard", json!(true)),
        ("destructive", json!(0)),
        ("progress_labels", json!(["Deleting", ""])),
        (
            "thing",
            json!({"kind": "delete", "count": "3 items", "files": "2 files", "folders": "1 folder",
                   "size": "4.1 MB", "place": "Desktop", "paths": ["~/Desktop/old-draft.txt", ""]}),
        ),
        (
            "pictures",
            json!([{"id": "pic-a-1", "from": "window", "app": "Finder", "w": 1280, "h": 800},
                   {"id": "pic-2", "from": "file", "name": "plan.png", "path": "~/Desktop/plan.png",
                    "caption": "The plan"},
                   {"from": "web"}]),
        ),
    ] {
        delete[k] = v;
    }
    let mut pay = question_row("a-2", "ferb.confirm", "owner_question", routine.clone());
    pay["topic"] = json!("money");
    pay["thing"] = json!({"kind": "payment", "amount": "$18.40", "payee": "Lantern Kitchen", "card": "Everyday"});
    let mut screen = question_row("a-3", "ferb.confirm", "owner_question", routine.clone());
    screen["topic"] = json!("screen");
    screen["hard"] = json!(false);
    let plain = question_row("a-4", "browser.submit", "owner_question", routine);
    let s = status(json!([delete, pay, screen, plain]), json!([]));
    let q = &s.questions;
    assert_eq!(
        (q[0].topic.as_deref(), q[0].hard, q[0].destructive),
        (Some("deletion"), Some(true), Some(0))
    );
    assert_eq!(q[0].progress_labels, ["Deleting", ""]);
    let thing = q[0].thing.as_ref().unwrap();
    assert_eq!(
        (
            thing.kind.as_str(),
            thing.place.as_deref(),
            thing.size.as_deref()
        ),
        ("delete", Some("Desktop"), Some("4.1 MB"))
    );
    assert_eq!(thing.paths, ["~/Desktop/old-draft.txt"]);
    // a picture with no id can't be fetched: left out
    let pics = &q[0].pictures;
    assert_eq!(pics.len(), 2);
    assert_eq!(
        (
            pics[0].source.as_str(),
            pics[0].app.as_deref(),
            pics[0].width,
            pics[0].height
        ),
        ("window", Some("Finder"), Some(1280), Some(800))
    );
    assert_eq!(pics[1].caption.as_deref(), Some("The plan"));
    let money = q[1].thing.as_ref().unwrap();
    assert_eq!(
        (
            money.amount.as_deref(),
            money.card.as_deref(),
            money.bank.as_deref()
        ),
        (Some("$18.40"), Some("Everyday"), None)
    );
    assert_eq!(
        (q[2].topic.as_deref(), q[2].hard),
        (Some("screen"), Some(false))
    );
    let none = &q[3];
    assert!(
        none.topic.is_none()
            && none.hard.is_none()
            && none.thing.is_none()
            && none.pictures.is_empty()
            && none.progress_labels.is_empty()
    );
    // the lock screen: FERB's own checks stay wordless with the switch on, and nothing carries a picture
    for ask in activity::shown(&s, None, true).asks.iter().take(3) {
        assert!(ask.words.is_none() && ask.answers.is_empty(), "{ask:?}");
    }
    // held words: the gate sends only the kind, so nothing of the thing or its pictures
    let held = PhoneStatus::read(&json!({"locked": true, "words": false, "running": [],
        "approvals": [{"approval_id": "a-1", "kind": "approve", "options": [], "reason": "FERB has a question",
                       "held": true, "phone": {}}]}));
    let h = &held.questions[0];
    assert!(h.thing.is_none() && h.pictures.is_empty() && h.topic.is_none());
}

/// A question answered from a paired phone says which; one code closed because its task was stopped says so; an answer
/// at the Mac says neither (GATE-641).
// decision: PHN-880
#[test]
fn an_answered_question_says_which_phone_answered_it_and_why_it_closed() {
    let body = |answer: Value| {
        json!({"kind": "owner_question", "capability": "ferb.confirm", "reason": "Send it?",
               "options": ["Yes", "No"], "labels": [], "secret": false, "answer": answer})
    };
    let mut set = EntrySet::new();
    for (id, pos, answer) in [
        (
            "q1",
            11,
            json!({"answer": "option", "choice": "Yes", "state": "granted",
                   "from": {"device": "phone", "name": "Sam's phone", "app": "android"}}),
        ),
        (
            "q2",
            12,
            json!({"answer": "none", "state": "superseded", "why": "stopped"}),
        ),
        (
            "q3",
            13,
            json!({"answer": "option", "choice": "No", "state": "denied"}),
        ),
    ] {
        let mut e = entry(id, pos, "question", "r-1", "t-1", body(answer));
        e.state = "answered".into();
        e.open = false;
        set.apply(e);
    }
    let t = set.transcript(0);
    let by = |id: &str| t.questions.iter().find(|q| q.entry == id).unwrap().clone();
    let phone = by("q1").answered_from.unwrap();
    assert_eq!(
        (
            phone.device.as_str(),
            phone.name.as_deref(),
            phone.app.as_deref()
        ),
        ("phone", Some("Sam's phone"), Some("android"))
    );
    assert_eq!(by("q1").closed_why, None);
    assert_eq!(by("q2").closed_why.as_deref(), Some("stopped"));
    assert!(by("q2").answered_from.is_none());
    assert!(by("q3").answered_from.is_none() && by("q3").closed_why.is_none());
}

/// A reply's picture cards (ORCH-821) are drawn under its words, in order, as one gallery; one with no id has nothing
/// to fetch and is not drawn.
// decision: PHN-881
#[test]
fn a_reply_s_pictures_are_its_gallery() {
    let cards: Vec<ResultCard> = [
        json!({"type": "picture", "id": "pic-1", "from": "page", "site": "lanternkitchen.example",
               "url": "https://lanternkitchen.example/menus", "caption": "Tonight's menu", "w": 1024, "h": 1536,
               "line": "Tonight's menu"}),
        json!({"type": "picture", "id": "pic-2", "from": "file", "path": "~/Pictures/table.jpg", "line": ""}),
        json!({"type": "picture", "from": "web", "line": "x"}),
    ]
    .iter()
    .filter_map(ResultCard::read)
    .collect();
    assert_eq!(cards.len(), 2);
    assert_eq!(
        (
            cards[0].source.as_deref(),
            cards[0].caption.as_deref(),
            cards[0].width,
            cards[0].height
        ),
        (Some("page"), Some("Tonight's menu"), Some(1024), Some(1536))
    );
    let a = ferb_mobile::fold::AnswerView {
        text: "Here is tonight's menu and the table.".into(),
        display_text: None,
        status: None,
        verified: true,
        artifacts: Vec::new(),
        note: None,
        lines: None,
        cards: Some(cards),
        runtime_switch: None,
        fix: None,
    };
    let shown = ferb_mobile::shown::answer(&a, false, &[]);
    let ids: Vec<_> = shown
        .pictures
        .iter()
        .map(|c| c.id.clone().unwrap())
        .collect();
    assert_eq!(ids, ["pic-1", "pic-2"]);
    assert!(shown.below.is_empty());
}

/// What each thing he gave is comes with his words: files first, then each paste and address as UTF-16 offsets into
/// the words the phone shows; offsets out of bounds, or into words the phone changed, are left out (APP-1197).
// decision: PHN-882
#[test]
fn his_message_says_what_each_thing_he_gave_is() {
    let text = "Look 🍂 at this: https://lanternkitchen.example/menus/autumn";
    let start = text[..text.find("https").unwrap()].encode_utf16().count() as u64;
    let end = text.encode_utf16().count() as u64;
    let given = json!([
        {"kind": "file", "path": "/Users/sam/Desktop/lease.pdf", "name": "lease.pdf", "is": "document",
         "ext": "pdf", "size": 2202009},
        {"kind": "file", "path": "/Users/sam/Desktop/Invoices", "name": "Invoices", "is": "folder", "ext": "",
         "children": 24},
        {"kind": "file", "path": "/Users/sam/Desktop/gone.mov", "name": "gone.mov", "is": "video", "ext": "mov",
         "gone": true},
        {"kind": "paste", "start": 0, "end": 4, "lines": 1},
        {"kind": "link", "start": start, "end": end, "site": "lanternkitchen.example",
         "url": "https://lanternkitchen.example/menus/autumn"},
        {"kind": "paste", "start": 3, "end": 400, "lines": 2},
        {"kind": "place"}
    ]);
    let words_of = |text: &str| {
        let mut set = EntrySet::new();
        set.apply(entry(
            "m",
            10,
            "message",
            "r-1",
            "t-1",
            json!({"text": text, "attachments": [], "hidden": [], "given": given}),
        ));
        set.transcript(0)
            .items
            .iter()
            .find_map(|i| match i {
                ferb_mobile::fold::Item::Turn(x) => x.words.clone(),
                _ => None,
            })
            .unwrap()
    };
    let w = words_of(text);
    let kinds: Vec<_> = w.given.iter().map(|g| g.kind.as_str()).collect();
    assert_eq!(kinds, ["file", "file", "file", "paste", "link"]);
    assert_eq!(
        (
            w.given[0].file_kind.as_deref(),
            w.given[0].size,
            w.given[0].ext.as_deref()
        ),
        (Some("document"), Some(2202009), Some("pdf"))
    );
    assert_eq!(
        (w.given[1].children, w.given[1].ext.as_deref()),
        (Some(24), None)
    );
    assert!(w.given[2].gone);
    let link = &w.given[4];
    let units: Vec<u16> = w.text.encode_utf16().collect();
    let cut = String::from_utf16(&units[link.start.unwrap() as usize..link.end.unwrap() as usize])
        .unwrap();
    assert_eq!(Some(cut), link.url.clone());
    // words the phone shows changed (a terminal's paste markers taken out): only the files stay
    let marked = format!("\u{1b}[200~{text}\u{1b}[201~");
    let kinds: Vec<_> = words_of(&marked)
        .given
        .iter()
        .map(|g| g.kind.clone())
        .collect();
    assert_eq!(kinds, ["file", "file", "file"]);
}

/// What only the worker can say comes as cards marked its own (ORCH-822): a booking, a call, a refund, its pick, a
/// list, a calendar event it made, a file's caption; each is drawn under the words, and one with nothing to show is
/// not drawn.
// decision: PHN-885
#[test]
fn the_worker_s_own_things_are_cards_marked_its_word() {
    let cards: Vec<ResultCard> = [
        json!({"type": "booking", "by": "worker", "place": "Lantern Kitchen", "when": "2026-12-11T19:30:00+00:00",
               "detail": "table for four", "foot": "Under Sam", "address": "4 Mill Lane", "part": "p1"}),
        json!({"type": "event", "kind": "calendar", "by": "worker", "what": "Dentist",
               "when": "2026-12-09T09:00:00+00:00", "end": "2026-12-09T09:30:00+00:00", "calendar": "Home"}),
        json!({"type": "call", "by": "worker", "recipient": "Lantern Kitchen", "outcome": "Booked for Friday",
               "said": "They hold tables for 15 minutes"}),
        json!({"type": "send", "kind": "call", "recipient": "Ana", "outcome": "Left a message"}),
        json!({"type": "refund", "by": "worker", "merchant": "Desk Co", "amount": "£84.00",
               "detail": "To your card in 3 to 5 days", "reason": "Arrived scratched"}),
        json!({"type": "comparison", "by": "worker", "title": "Desks", "pick": "Arc Desk", "reason": "Quietest"}),
        json!({"type": "list", "by": "worker", "title": "To pack", "items": ["Charger", " ", "Passport"]}),
        json!({"type": "file", "path": "/Users/sam/Pictures/menu.jpg", "title": "Autumn menu",
               "detail": "Squash and pears"}),
        // nothing to show: not drawn
        json!({"type": "list", "by": "worker", "items": []}),
        json!({"type": "comparison", "by": "worker", "title": "Desks"}),
        json!({"type": "refund", "by": "worker", "reason": "x"}),
    ]
    .iter()
    .filter_map(ResultCard::read)
    .collect();
    let kinds: Vec<_> = cards.iter().map(|c| c.kind_of.as_str()).collect();
    assert_eq!(
        kinds,
        [
            "booking",
            "event",
            "call",
            "send",
            "refund",
            "comparison",
            "list",
            "file"
        ]
    );
    let booking = &cards[0];
    assert_eq!(
        (
            booking.by.as_deref(),
            booking.place.as_deref(),
            booking.foot.as_deref(),
            booking.part.as_deref()
        ),
        (
            Some("worker"),
            Some("Lantern Kitchen"),
            Some("Under Sam"),
            Some("p1")
        )
    );
    assert_eq!(
        (cards[1].end_time.as_deref(), cards[1].calendar.as_deref()),
        (Some("2026-12-09T09:30:00+00:00"), Some("Home"))
    );
    assert_eq!(cards[3].outcome.as_deref(), Some("Left a message"));
    assert!(cards[3].by.is_none(), "FERB's own send card is its record");
    assert_eq!(cards[5].pick.as_deref(), Some("Arc Desk"));
    assert_eq!(cards[6].list_items, ["Charger", "Passport"]);
    assert_eq!(cards[7].detail.as_deref(), Some("Squash and pears"));
    let a = ferb_mobile::fold::AnswerView {
        text: "Booked, and here is what I found.".into(),
        display_text: None,
        status: None,
        verified: true,
        artifacts: Vec::new(),
        note: None,
        lines: None,
        cards: Some(cards),
        runtime_switch: None,
        fix: None,
    };
    let shown = ferb_mobile::shown::answer(&a, false, &[]);
    let below: Vec<_> = shown.below.iter().map(|c| c.kind_of.as_str()).collect();
    assert_eq!(
        below,
        [
            "booking",
            "event",
            "call",
            "send",
            "refund",
            "comparison",
            "list"
        ]
    );
}
