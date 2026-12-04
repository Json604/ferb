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
#[test]
fn a_turn_s_cards_come_to_the_thing_the_mac_s_list_says() {
    assert_eq!(kind(json!([])), "brief");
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
        // PHN-873: the sites it reaches come live (`task.site`, ORCH-809), each once, in the order said
        for host in ["desks.example", "shop.example", "desks.example"] {
            live.frame(
                Some(request),
                &json!({"type": "event", "topic": "task.site",
                        "data": {"task_id": task, "host": host, "step": "s1", "part": null}}),
            );
        }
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
    let stopped = json!({"task_id": "t", "stopped": {"by": "you", "why": "Stopped by you."},
                         "fix": {"kind": "retry", "label": "Try again"}});
    let p = RequestPage::read(&stopped, row(&stopped));
    assert_eq!(p.stopped.as_ref().unwrap().by, "you");
    assert_eq!(p.fix.as_ref().unwrap().label, "Try again");
    assert_eq!((p.paused_why, p.can_carry_on), (None, false));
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
