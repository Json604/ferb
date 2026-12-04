//! The thing a finished request came to, for the phones' rows and slips (APP-1192, PHN-869): the face the redesign's
//! `ThingFace` draws (a receipt, a booked day, a letter, a page, an hour, a brief), from the request's result cards.
//!
//! The rule is the Mac's own: ferb-supervisor `flow/history.rs::thing` (APP-1183), which `tasks.list {cards: true}`
//! sends as each row's `thing` and FERB.app's History tiles draw. The phone reads that field from the Mac's list and
//! applies the same rule to a turn's cards in its own transcript, so a request shows the same thing on every screen.

use serde::Serialize;
use serde_json::Value;

use crate::fold::model::ResultCard;

/// What a request came to: `kind` is `receipt` (`amount`), `booking` (`at`), `letter`, `picture` (`path`),
/// `document` (`doc_type`), `reminder` (`at`) or `brief`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Default)]
pub struct Thing {
    pub kind: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub at: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub amount: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub path: Option<String>,
    #[serde(rename = "type", skip_serializing_if = "Option::is_none")]
    pub doc_type: Option<String>,
}

/// Picture files a thing shows as themselves (history.rs `PICTURES`).
const PICTURES: [&str; 8] = ["png", "jpg", "jpeg", "heic", "gif", "webp", "tiff", "bmp"];
/// The event kinds that are a reminder's face (an hour), not a booking's (history.rs `REMINDING`).
const REMINDING: [&str; 3] = ["reminder", "timer", "schedule"];

fn field(v: &Option<String>) -> Option<&str> {
    v.as_deref().map(str::trim).filter(|s| !s.is_empty())
}

fn thing(kind: &str) -> Thing {
    Thing {
        kind: kind.to_string(),
        ..Thing::default()
    }
}

/// history.rs `thing` over the phone's cards: a payment is its receipt, a booking or a booked event its day, a send a letter, a
/// picture file the picture itself, another file its document, a reminder, timer or schedule its hour, anything else (a
/// note, a page, links, nothing) a brief.
// decision: APP-1183, PHN-869
pub fn of(cards: &[ResultCard]) -> Thing {
    let of = |t: &str| cards.iter().find(|c| c.kind_of == t);
    if let Some(c) = of("payment") {
        return Thing {
            amount: Some(field(&c.amount).unwrap_or("").to_string()),
            ..thing("receipt")
        };
    }
    // decision: PHN-889, ORCH-827 — a booking the worker declared counts as a booked event does
    let booked = cards.iter().find(|c| match c.kind_of.as_str() {
        "booking" => true,
        "event" => field(&c.when).is_some() && !REMINDING.contains(&field(&c.kind).unwrap_or("")),
        _ => false,
    });
    if let Some(c) = booked {
        return Thing {
            at: Some(field(&c.when).unwrap_or("").to_string()),
            ..thing("booking")
        };
    }
    if of("send").is_some() {
        return thing("letter");
    }
    if let Some(c) = of("file") {
        let path = field(&c.path).unwrap_or("");
        let name = field(&c.name).unwrap_or(path);
        let ext = name
            .rsplit_once('.')
            .map(|(_, e)| e.to_lowercase())
            .filter(|e| !e.is_empty() && e.len() <= 5)
            .unwrap_or_default();
        if PICTURES.contains(&ext.as_str()) {
            return Thing {
                path: Some(path.to_string()),
                ..thing("picture")
            };
        }
        return Thing {
            doc_type: Some(ext.to_uppercase()),
            ..thing("document")
        };
    }
    let reminded = cards.iter().find(|c| match c.kind_of.as_str() {
        "reminder" => true,
        "event" => REMINDING.contains(&field(&c.kind).unwrap_or("")),
        _ => false,
    });
    if let Some(c) = reminded {
        let at = field(&c.when)
            .or_else(|| field(&c.due))
            .or_else(|| field(&c.next_run))
            .unwrap_or("");
        return Thing {
            at: Some(at.to_string()),
            ..thing("reminder")
        };
    }
    thing("brief")
}

/// The Mac's `thing` on a `tasks.list {cards: true}` row (history.rs `thing`'s JSON); None when the row has none (a
/// Mac older than APP-1183) or its kind is missing.
pub fn read(v: &Value) -> Option<Thing> {
    let kind = v["kind"].as_str().filter(|k| !k.is_empty())?;
    let text = |k: &str| v[k].as_str().map(str::to_string);
    Some(Thing {
        kind: kind.to_string(),
        at: text("at"),
        amount: text("amount"),
        path: text("path"),
        doc_type: text("type"),
    })
}
