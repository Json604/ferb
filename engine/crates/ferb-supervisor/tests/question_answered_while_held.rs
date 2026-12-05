//! A question answered while its asking was still held for its stream's end is stored answered (live, 2026-12-05: the
//! owner answered a location question on the Mac and his phone kept showing it as asked, Use it / Not now, and its
//! answer was refused there as "not waiting any more"). The bus copy of `approval.requested` about a request whose
//! stream is open is held for that stream's end; the answer, published before the end, found no question entry to
//! route to and was dropped, so the question entry made at the end stayed open on every client that reads the
//! entries. The answer is now held after its question and applied with it.
// decision: ENG-13, APP-580

mod common;
mod support_control;

use std::sync::Arc;

use ferb_core::chat_entry::EntryKind;
use ferb_store::chat_entries as store;
use serde_json::json;
use support_control::{world_with, World};

const REQUEST: &str = "rq-invented-where";

fn conversation(w: &World) -> String {
    let db = w.db.lock().unwrap();
    ferb_supervisor::flow::chat_log::current(db.conn()).unwrap()
}

#[test]
fn an_answer_published_before_its_held_question_is_written_closes_it() {
    let w = world_with("one_step_task", |_| {});
    let c = conversation(&w);
    let inner = Arc::clone(w.sup.inner());
    inner
        .chat_log
        .accept(
            &inner,
            &c,
            REQUEST,
            &json!({"type": "ack", "request_id": REQUEST, "message": "where am I right now",
                    "at": "2026-01-01T00:00:00.000000+00:00"}),
            &[],
            None,
            None,
            |_| Ok(()),
        )
        .unwrap()
        .unwrap_or_else(|_| panic!("accepted"));
    // the question's bus copy: its stream is open, so it is held for the end
    inner.chat_log.bus(
        &inner,
        "approval.requested",
        json!({"approval_id": "ap-where", "capability": "device.location", "kind": "owner_question",
               "reason": "Use this Mac's exact location for this task?", "options": ["Use it", "Not now"],
               "task_id": "tk-where.lookups", "request_id": REQUEST, "title": "Your task needs a decision"}),
    );
    // answered on the Mac before the stream ends
    inner.chat_log.bus(
        &inner,
        "approval.resolved",
        json!({"approval_id": "ap-where", "state": "granted", "capability": "device.location"}),
    );
    w.sup.chat_flush();
    inner.chat_log.ended(&inner, &c, REQUEST);
    w.sup.chat_flush();

    let db = w.db.lock().unwrap();
    let questions: Vec<_> = store::of_requests(db.conn(), &c, &[REQUEST])
        .unwrap()
        .into_iter()
        .filter(|e| e.kind == EntryKind::Question && e.approval_id.as_deref() == Some("ap-where"))
        .collect();
    assert_eq!(questions.len(), 1, "{questions:?}");
    assert!(
        !questions[0].open,
        "the question answered before the end is not left asked: {:?}",
        questions[0]
    );
}
