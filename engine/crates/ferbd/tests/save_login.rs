//! GATE-629 (owner 2026-11-29: "yes build it"): the owner asks FERB in chat to save a login, and the front door's
//! `chat.save_login` opens FERB's hidden input. Through the composed `ferbd daemon` with the test stand-ins (tests/life,
//! TEST-512): the scripted front door makes the call through the socket as the tool bridge does; the hidden input is
//! the gateway's, answered with `chat.answer` as FERB.app sends a hidden value; the owner's line comes as a notice.
//! The test daemon's Keychain refuses everything (no helper), so the save itself ends refused: what this checks is the
//! path and that the typed value reaches no model, span, journal row, chat entry, notice or file. Temp folders only; no
//! model, no Keychain.

#[path = "../../ferb-supervisor/tests/support_entries/mod.rs"]
mod entry_rules;
mod life;
mod support;

use life::*;
use serde_json::{json, Value};

/// An invented value the owner types into the hidden input.
const TYPED: &str = "invented-typed-6402";

/// The front door's run: the save call, then nothing said (code writes the line).
fn front(calls: &[Value]) -> Value {
    let mut events: Vec<Value> = calls
        .iter()
        .map(|args| json!({"kind": "front_call", "name": "chat.save_login", "arguments": args}))
        .collect();
    events.push(json!({"kind": "usage", "data": {"input_tokens": 10, "output_tokens": 5}}));
    events.push(json!({"kind": "final", "data": {"text": ""}}));
    json!({"events": events})
}

/// Every file under `dir`, as bytes.
fn every_file(dir: &std::path::Path, out: &mut Vec<(String, Vec<u8>)>) {
    let Ok(read) = std::fs::read_dir(dir) else {
        return;
    };
    for e in read {
        let p = e.unwrap().path();
        if p.is_dir() {
            every_file(&p, out);
        } else if let Ok(bytes) = std::fs::read(&p) {
            out.push((p.display().to_string(), bytes));
        }
    }
}

// decision: GATE-629
#[test]
fn a_login_saved_from_chat_opens_the_hidden_input_and_the_value_reaches_nothing_else() {
    let tmp = support::root();
    let model = Model::default()
        .planner(front(&[
            json!({"destination": "github.example", "name": "test"}),
        ]))
        .script("front_door", json!(true));
    let life = Life::start(tmp.path(), "01", model);
    let mut turn = life.send("save my github.example password for me, its key name is test");
    life.wait("the hidden input opened", 30, |l| {
        !l.open_questions().is_empty()
    });
    turn.end();
    let asked = life.open_questions()[0].clone();
    assert_eq!(asked["kind"], "owner_secret", "{asked}");
    assert_eq!(asked["capability"], "secret.save", "{asked}");
    assert!(
        asked["reason"].as_str().unwrap_or_default().starts_with(
            "Destination: https://github.example. Type the password or secret to save for it here"
        ),
        "{asked}"
    );
    // no worker started: the turn's reply is code's line
    assert!(life.tasks().is_empty(), "{:?}", life.tasks());
    assert_eq!(life.calls_of("worker:default"), 0);
    let replies = turn.frames("reply");
    let said = replies
        .last()
        .map(|r| r["text"].to_string())
        .unwrap_or_default();
    assert!(
        said.contains("Type your password for github.example in the private box below."),
        "{said}"
    );
    // the owner types it, as FERB.app sends a hidden value
    let answered = life.call(
        "chat.answer",
        json!({"approval_id": asked["approval_id"], "text": TYPED}),
    );
    assert!(answered.get("error").is_none(), "{answered}");
    life.wait("the save ended", 30, |l| {
        !l.journal("login.save").is_empty()
    });
    life.settle();
    assert_eq!(
        life.journal("login.save"),
        vec![
            json!({"request_id": life.journal("login.save")[0]["request_id"],
                    "place": "https://github.example", "state": "refused"})
        ]
    );
    // the test daemon has no Keychain: the owner is told it wasn't saved, in the chat
    life.wait("the owner's line", 30, |l| {
        l.chat()
            .iter()
            .any(|e| said_of(e).contains("Your password for github.example wasn't saved"))
    });
    assert!(life.open_questions().is_empty(), "the question closed");
    // the typed value is nowhere: no file of the run (store, journal, traces, the scripted model's record of every
    // call it was given), no chat entry, no notice
    let mut files = Vec::new();
    every_file(&life.run.home, &mut files);
    every_file(tmp.path(), &mut files);
    for (path, bytes) in &files {
        assert!(
            !bytes.windows(TYPED.len()).any(|w| w == TYPED.as_bytes()),
            "{path} holds the typed value"
        );
    }
    let chat = serde_json::to_string(&life.chat()).unwrap();
    assert!(!chat.contains(TYPED));
}

/// The text of a chat entry as the owner reads it, whatever its kind.
fn said_of(e: &Value) -> String {
    e.to_string()
}
