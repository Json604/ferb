//! Pictures FERB shows the owner (ORCH-806, ORCH-807; the tool is `owner.show_image`, ORCH-821): on a question or in
//! a reply, for his eyes only.
//!
//! Owner-only by construction, as the payment picture (GATE-579): the bytes live in this process's memory only, by
//! id. They never go into a model call, a tool result, a span, the journal, a log or the database; only the owner's
//! own apps read them (`pictures.get`). A question's pictures go when the question is answered, set aside or closed
//! or its task ends; a reply's stay until the daemon stops (nothing survives a restart). No count limit (ORCH-807).
//!
//! ORCH-832: that is the one-time picture, the default. One the owner asked or implied to keep (the agent's `keep`, its
//! reading of his words) or kept with Keep (`pictures.keep`) is also stored on the Mac by the gateway
//! (ferb-store `kept_pictures`: a file of its own, never the database's text) and goes with its turn or chat. Its
//! facts say `kept`.

use std::collections::HashMap;

use serde_json::{json, Map, Value};

/// The tool's name.
pub const SHOW: &str = "owner.show_image";

/// One picture a tool's run hands the gateway (`ToolOutput::shown`). `Debug` leaves the bytes out.
#[derive(Clone, Default, PartialEq)]
pub struct ShownPicture {
    pub bytes: Vec<u8>,
    /// `image/jpeg` or `image/png`.
    pub mime: String,
    /// What the owner's apps are told of it: `from`, `name`, `path`, `site`, `app`, `caption`, `w`, `h`.
    pub facts: Map<String, Value>,
    /// On the asker's next question (true) or in its reply (false).
    pub on_question: bool,
    /// ORCH-832: the agent read the owner's words as asking or implying to keep it: stored, not one-time.
    pub keep: bool,
}

impl std::fmt::Debug for ShownPicture {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "ShownPicture({} bytes, {})", self.bytes.len(), self.mime)
    }
}

struct Held {
    bytes: Vec<u8>,
    mime: String,
    facts: Map<String, Value>,
    /// Who showed it: its task, that task's tree, its request, and whether it was the front door (a quick grant).
    by: By,
    /// The question it is on, once asked.
    question: Option<String>,
    /// Waiting for its asker's next question.
    waits: bool,
    /// ORCH-832: stored on the Mac too (not one-time).
    kept: bool,
}

/// What the gateway needs of a held picture to keep it (ORCH-832).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct HeldPicture {
    pub bytes: Vec<u8>,
    pub mime: String,
    pub request: String,
    pub task: String,
    pub question: Option<String>,
    pub kept: bool,
}

/// Who showed a picture.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct By {
    pub task: String,
    pub tree: String,
    pub request: String,
    /// The front door's own grant: its question is asked by the turn, for the request.
    pub front: bool,
}

/// Every picture held, in the order shown.
#[derive(Default)]
pub struct Shown {
    held: Vec<(String, Held)>,
    by_id: HashMap<String, usize>,
}

impl std::fmt::Debug for Shown {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "Shown({} held)", self.held.len())
    }
}

impl Shown {
    fn reindex(&mut self) {
        self.by_id = self
            .held
            .iter()
            .enumerate()
            .map(|(i, (id, _))| (id.clone(), i))
            .collect();
    }

    fn facts_of(id: &str, h: &Held) -> Value {
        let mut m = Map::new();
        m.insert("id".into(), json!(id));
        m.extend(h.facts.clone());
        // decision: ORCH-832 — a field added (ENG-8): one-time (false) or kept
        m.insert("kept".into(), json!(h.kept));
        Value::Object(m)
    }

    /// Hold `picture`, shown by `by`, under the new id `id`.
    pub fn hold(&mut self, id: &str, by: &By, picture: ShownPicture) -> Value {
        let held = Held {
            bytes: picture.bytes,
            mime: picture.mime,
            facts: picture.facts,
            by: by.clone(),
            question: None,
            waits: picture.on_question,
            kept: picture.keep,
        };
        let facts = Self::facts_of(id, &held);
        self.held.push((id.to_string(), held));
        self.reindex();
        facts
    }

    /// Hold a picture already on the question `approval_id` (the gateway's own capture of the surface).
    pub fn hold_on(
        &mut self,
        id: &str,
        by: &By,
        approval_id: &str,
        picture: ShownPicture,
    ) -> Value {
        let facts = self.hold(id, by, picture);
        if let Some(i) = self.by_id.get(id) {
            self.held[*i].1.question = Some(approval_id.to_string());
            self.held[*i].1.waits = false;
        }
        facts
    }

    /// The pictures shown for the next question of the task `task` (or, by the front door, of the request
    /// `request`), now on `approval_id`: each one's facts, in order.
    pub fn onto_question(&mut self, task: &str, request: &str, approval_id: &str) -> Vec<Value> {
        let mut out = Vec::new();
        for (id, h) in &mut self.held {
            let asker = (!task.is_empty() && h.by.task == task)
                || (h.by.front && !request.is_empty() && h.by.request == request);
            if h.waits && asker {
                h.waits = false;
                h.question = Some(approval_id.to_string());
                out.push(Self::facts_of(id, h));
            }
        }
        out
    }

    /// The reply's picture cards of the task tree `tree` (the front door's own task for its turn), in order. Not
    /// removed: a result composed twice says the same.
    pub fn reply_cards(&self, tree: &str) -> Vec<Value> {
        self.held
            .iter()
            .filter(|(_, h)| h.by.tree == tree && h.question.is_none() && !h.waits)
            .map(|(id, h)| {
                let mut card = Map::new();
                card.insert("type".into(), json!("picture"));
                card.insert("id".into(), json!(id));
                card.extend(h.facts.clone());
                let line = h.facts.get("caption").and_then(Value::as_str).unwrap_or("");
                card.insert("line".into(), json!(line));
                card.insert("kept".into(), json!(h.kept));
                Value::Object(card)
            })
            .collect()
    }

    /// A held picture: (bytes, mime, the question it is on).
    pub fn get(&self, id: &str) -> Option<(&[u8], &str, Option<&str>)> {
        let h = &self.held[*self.by_id.get(id)?].1;
        Some((&h.bytes, &h.mime, h.question.as_deref()))
    }

    /// A held picture with who showed it, for keeping it (ORCH-832).
    pub fn held(&self, id: &str) -> Option<HeldPicture> {
        let h = &self.held[*self.by_id.get(id)?].1;
        Some(HeldPicture {
            bytes: h.bytes.clone(),
            mime: h.mime.clone(),
            request: h.by.request.clone(),
            task: h.by.task.clone(),
            question: h.question.clone(),
            kept: h.kept,
        })
    }

    /// ORCH-832: whether the picture is stored on the Mac; its facts say so from here on.
    pub fn set_kept(&mut self, id: &str, kept: bool) {
        if let Some(i) = self.by_id.get(id) {
            self.held[*i].1.kept = kept;
        }
    }

    /// The first picture on a question (the payment page's, GATE-579).
    pub fn first_on(&self, approval_id: &str) -> Option<&[u8]> {
        self.held
            .iter()
            .find(|(_, h)| h.question.as_deref() == Some(approval_id))
            .map(|(_, h)| h.bytes.as_slice())
    }

    /// A question ended (answered, set aside, closed): its pictures go.
    pub fn drop_question(&mut self, approval_id: &str) {
        self.held
            .retain(|(_, h)| h.question.as_deref() != Some(approval_id));
        self.reindex();
    }

    /// Questions that are no longer open (`open` says which are): their pictures go.
    pub fn keep_open(&mut self, open: impl Fn(&str) -> bool) {
        self.held
            .retain(|(_, h)| h.question.as_deref().is_none_or(&open));
        self.reindex();
    }

    /// Task trees ended: what they held for a question goes, asked or not. A reply's pictures stay.
    pub fn forget(&mut self, roots: &[String]) {
        self.held.retain(|(_, h)| {
            let theirs = roots.iter().any(|r| {
                h.by.tree == *r || h.by.task == *r || h.by.task.starts_with(&format!("{r}."))
            });
            // the front door's picture waits for the question its turn asks after its own task has ended
            !(theirs && ((h.waits && !h.by.front) || h.question.is_some()))
        });
        self.reindex();
    }

    pub fn len(&self) -> usize {
        self.held.len()
    }

    pub fn is_empty(&self) -> bool {
        self.held.is_empty()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn pic(caption: &str, on_question: bool) -> ShownPicture {
        ShownPicture {
            bytes: vec![1, 2, 3],
            mime: "image/png".into(),
            facts: serde_json::from_value(json!({"from": "file", "caption": caption})).unwrap(),
            on_question,
            keep: false,
        }
    }

    // decision: ORCH-821
    #[test]
    fn a_question_s_pictures_go_with_it_and_a_reply_s_stay_until_the_daemon_stops() {
        let mut s = Shown::default();
        let by = |task: &str| By {
            task: task.into(),
            tree: "t1".into(),
            request: "r1".into(),
            front: false,
        };
        s.hold("pic-1", &by("t1.1"), pic("for the question", true));
        s.hold("pic-2", &by("t1.1"), pic("in the reply", false));
        // nothing is on a question until one is asked; the reply's card is there at once
        assert_eq!(s.reply_cards("t1").len(), 1);
        assert_eq!(s.reply_cards("t1")[0]["type"], "picture");
        assert_eq!(s.reply_cards("t1")[0]["line"], "in the reply");
        // another step's question doesn't take it; its own does
        assert!(s.onto_question("t1.2", "r1", "ap-0").is_empty());
        let on = s.onto_question("t1.1", "r1", "ap-1");
        assert_eq!(on.len(), 1);
        assert_eq!(on[0]["id"], "pic-1");
        assert_eq!(s.get("pic-1").unwrap().2, Some("ap-1"));
        // read any number of times while its question is open
        assert!(s.get("pic-1").is_some() && s.get("pic-1").is_some());
        s.drop_question("ap-1");
        assert!(s.get("pic-1").is_none());
        assert!(s.get("pic-2").is_some());
        // a tree's end takes what it held for a question it never asked, never a reply's picture
        s.hold("pic-3", &by("t1.2"), pic("never asked", true));
        s.forget(&["t1".to_string()]);
        assert!(s.get("pic-3").is_none());
        assert!(s.get("pic-2").is_some());
    }

    // decision: ORCH-832
    #[test]
    fn a_picture_is_one_time_unless_kept_and_its_facts_say_which() {
        let mut s = Shown::default();
        let by = By {
            task: "t1.1".into(),
            tree: "t1".into(),
            request: "r1".into(),
            front: false,
        };
        let once = s.hold("pic-1", &by, pic("once", false));
        assert_eq!(once["kept"], false);
        let kept = s.hold(
            "pic-2",
            &by,
            ShownPicture {
                keep: true,
                ..pic("kept", false)
            },
        );
        assert_eq!(kept["kept"], true);
        let cards = s.reply_cards("t1");
        assert_eq!(cards[0]["kept"], false);
        assert_eq!(cards[1]["kept"], true);
        s.set_kept("pic-1", true);
        assert_eq!(s.reply_cards("t1")[0]["kept"], true);
        let held = s.held("pic-1").unwrap();
        assert_eq!((held.request.as_str(), held.task.as_str()), ("r1", "t1.1"));
    }

    // decision: ORCH-821
    #[test]
    fn debug_never_shows_the_bytes() {
        let shown = format!("{:?}", pic("x", false));
        assert_eq!(shown, "ShownPicture(3 bytes, image/png)");
    }
}
