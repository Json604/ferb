//! kb PHN-855: each kind of question reads, line for line, as FERB.app's card (engine/fixtures/question-cards, which
//! FERB.app's, Android's and the iPhone's tests read too).

use ferb_mobile::fold::text::short_name;
use ferb_mobile::question::{lines, shown};
use serde_json::{Map, Value};

fn cards() -> Value {
    let p = std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("../../fixtures/question-cards/cards.json");
    serde_json::from_str(&std::fs::read_to_string(p).unwrap()).unwrap()
}

/// FERB.app's `questionContext` from the running task's row, as `question_context` reads it.
fn context(case: &Value) -> Option<String> {
    let id = case["approval"]["task_id"].as_str()?;
    let row = case["running"]
        .as_array()?
        .iter()
        .find(|r| r["task_id"] == id)?;
    let h = short_name(row["name"].as_str(), row["goal"].as_str());
    Some(if h.is_empty() {
        "Running task".into()
    } else {
        h
    })
}

fn expected(case: &Value) -> Vec<(String, String)> {
    case["lines"]
        .as_array()
        .unwrap()
        .iter()
        .map(|l| {
            (
                l[0].as_str().unwrap().to_owned(),
                l[1].as_str().unwrap().to_owned(),
            )
        })
        .collect()
}

fn got(v: &Value, context: Option<&str>) -> Vec<(String, String)> {
    lines(&shown(v), context)
        .into_iter()
        .map(|l| (l.role, l.text))
        .collect()
}

// decision: PHN-855, PHN-739
#[test]
fn every_kind_of_question_has_the_macs_lines_in_the_macs_order() {
    let c = cards();
    let cases = c["cases"].as_array().unwrap();
    assert!(cases.len() >= 12);
    for case in cases {
        let name = case["name"].as_str().unwrap();
        assert_eq!(
            got(&case["approval"], context(case).as_deref()),
            expected(case),
            "{name}"
        );
    }
}

/// What the store keeps of a question (`stored`) lacks the lines that come only with the live question (its reason,
/// why FERB asks, the field's words): a phone that drew its card from the stored entry alone left them out, which is
/// why the phones take the card's words from `chat.status` (the owner's secret card, 2026-12-01).
// decision: PHN-855
#[test]
fn the_stored_entry_alone_misses_lines_the_mac_shows() {
    let c = cards();
    let stored: Vec<&str> = c["stored"]
        .as_array()
        .unwrap()
        .iter()
        .map(|k| k.as_str().unwrap())
        .collect();
    let secret = c["cases"]
        .as_array()
        .unwrap()
        .iter()
        .find(|k| k["name"] == "secret")
        .unwrap();
    let mut body = Map::new();
    for k in &stored {
        if let Some(v) = secret["approval"].get(*k) {
            body.insert((*k).into(), v.clone());
        }
    }
    let from_store = got(&Value::Object(body), context(secret).as_deref());
    assert_ne!(from_store, expected(secret));
    assert!(!from_store.iter().any(|(r, _)| r == "why" || r == "detail"));
}
