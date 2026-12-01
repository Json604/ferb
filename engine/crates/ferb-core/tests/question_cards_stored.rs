//! kb PHN-855: engine/fixtures/question-cards names what the store keeps of a question (`stored`): the phones' check
//! reads a question's entry with only those fields, as they read it live. Kept equal to QuestionBody here.

use ferb_core::chat_entry::QuestionBody;

// decision: PHN-855
#[test]
fn the_question_cards_fixture_names_what_a_question_entry_keeps() {
    let p = std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("../../fixtures/question-cards/cards.json");
    let cards: serde_json::Value =
        serde_json::from_str(&std::fs::read_to_string(p).unwrap()).unwrap();
    let mut named: Vec<String> = cards["stored"]
        .as_array()
        .unwrap()
        .iter()
        .map(|k| k.as_str().unwrap().to_owned())
        .collect();
    // besides the approval's own fields, the entry says whether it is a hidden input and keeps its answer
    named.extend(["secret".to_owned(), "answer".to_owned()]);
    named.sort();
    let body = serde_json::to_value(QuestionBody::default()).unwrap();
    let mut kept: Vec<String> = body.as_object().unwrap().keys().cloned().collect();
    kept.sort();
    assert_eq!(kept, named);
}
