//! What a paired phone may ask FERB's daemon to do (kb PHN-111, PHN-112). The owner's rule: the phone is his full
//! remote. The engine's own table decides it: every method of `ferb_rpc::auth::METHODS` has one row in
//! `ferb_rpc::classes` (kb PHN-465), whose class decides what the Mac checks before the call goes on, never whether a
//! feature exists:
//!
//!   plain      the phone unlocked towards the Mac within the unlock window (`link.unlock`).
//!   private    the same window; it shows the owner's data, and the audit names it so.
//!   sensitive  an unlock proof signed for this exact call and a fresh one-time challenge (`link.challenge`).
//!   never      would break something if a phone called it; the row says what.
//!
//! The daemon makes each class's check (the unlock window, a proof for the exact call: ferb-daemon's phone gate). The
//! bridge reads the same table to refuse what is not a phone's at all before anything reaches the Mac, to name the
//! class in its audit, to know the streams, and to send a sensitive call's parameters on the sealed path. Since S4
//! (kb T-1204) there is no table of the link's own: the lab's (`role.rs` at ferb-phone-link@57b3f34) is gone, and the
//! one authority is the engine's, which `engine/fixtures/phone/classes.json` holds as data (tests/classes.rs).
//!
//! What stays here are facts the engine's table does not hold: which methods answer with a picture and which ask for
//! an older chat page (the public relays carry neither, kb PHN-444), and FERB's question kinds the bridge names.
//! Structure only: method names, never a judgment of content.

use crate::errors::{self, LinkError, LinkResult};
pub use ferb_rpc::classes::Class;
use ferb_rpc::classes::{self, PhoneMethod};
use serde_json::Value;

/// The method's row in the engine's table, when the engine has such a method for a phone at all.
pub fn row(method: &str) -> Option<&'static PhoneMethod> {
    classes::phone_method(method)
}

/// The class of a method the engine knows; `None` for one it does not (a newer or older build's, a misspelling).
pub fn class(method: &str) -> Option<Class> {
    row(method).map(|r| r.class)
}

/// The daemon answers it as a stream.
pub fn is_stream(method: &str) -> bool {
    row(method).is_some_and(|r| r.stream)
}

/// It opens a prompt or a window on the Mac's screen (kb PHN-117, PHN-120).
pub fn on_mac_screen(method: &str) -> bool {
    row(method).is_some_and(|r| r.on_mac_screen)
}

/// Why a phone may not call it (a `never` row's reason).
pub fn why(method: &str) -> &'static str {
    row(method).map_or("", |r| r.why)
}

/// FERB's own consequential checks (the gateway's OWN_CHECKS): a Yes to one needs the phone's proof.
pub const OWN_CHECKS: &[&str] = &[
    "ferb.confirm",
    "ferb.retry",
    "conversation.approve",
    "memory.forget",
    "downloads.delete",
    "browsing.choose",
];
/// Hidden inputs (the gateway's SECRET_KINDS): answered only through the sealed path (kb PHN-109, PHN-110): chat.answer
/// with the phone's unlock proof; the value is never logged, stored or echoed by the bridge.
pub const SECRET_KINDS: &[&str] = &["owner_login_code", "owner_admin_password", "owner_secret"];

/// Methods whose answer is a picture (a screenshot of FERB's work, a question's picture, a remembered image, a site's
/// icon): never on the public relays (kb PHN-444, ORCH-807; PHN-870). Structure only: what the method returns, never
/// what it shows.
pub const PICTURES: &[&str] = &[
    "insomnia.camera",
    "phone.thing_picture",
    // ORCH-807: none of FERB's shown pictures on the shared relay
    "pictures.get",
    "questions.picture",
    "seen.image",
    "sites.icon",
    "tasks.preview",
];
/// Fields of an answer that hold a picture's bytes beside its words (ORCH-807: no picture on the shared relay at
/// all): on the public relays the bridge sends the answer with each of them null ([`without_pictures`]), so the words
/// still arrive and the bytes never do. Structure only: which field of which method, never what it shows.
pub const PICTURE_FIELDS: &[(&str, &[&str])] = &[("given.link", &["picture"])];

/// `answer` of `method` with every field of [`PICTURE_FIELDS`] null (as when there is no picture).
pub fn without_pictures(method: &str, answer: &mut Value) {
    let fields = PICTURE_FIELDS
        .iter()
        .find(|(m, _)| *m == method)
        .map(|(_, f)| *f)
        .unwrap_or_default();
    if let Some(m) = answer.as_object_mut() {
        for f in fields {
            if let Some(v) = m.get_mut(*f) {
                *v = Value::Null;
            }
        }
    }
}

/// A terminal's keys and sizes (HAND-730): a call per burst of typing, counted apart from the phone's other calls
/// (`Limits::terminal_calls_per_10s`) and not written to the link's audit unless refused. Every path carries them,
/// the public relay included (the owner, 2026-12-02).
pub const TERMINAL_KEYS: &[&str] = &["pty.input", "pty.resize"];

/// Pages of the chat, and the parameters that ask for an older page than the latest: on the public relays only the
/// latest page is given (kb PHN-444), at most `Limits::shared_page_max` entries.
pub const PAGES: &[(&str, &[&str])] = &[
    ("chat.entries.page", &["before_pos", "day"]),
    ("chat.history.page", &["before"]),
];

/// The class of a call, or why it cannot be made from a phone.
/// `phone_level`: the feature level the phone said in its hello (0: an app from before levels).
pub fn check(method: &str, params: &Value, phone_level: u32) -> LinkResult<Class> {
    let row = match row(method) {
        // a method only one side knows: the builds differ, and the refusal says which side is behind
        None if phone_level > crate::LEVEL => return Err(errors::mac_link_older(method)),
        None if phone_level < crate::LEVEL => return Err(errors::app_older(method)),
        None => {
            return Err(LinkError::new(
                errors::METHOD_NOT_ALLOWED,
                format!("\"{method}\" is not something FERB's phone link knows."),
            )
            .allow("Do it in FERB on the Mac; a new FERB feature may need a newer phone link"));
        }
        Some(r) if r.class == Class::Never => {
            return Err(LinkError::new(
                errors::NOT_FROM_PHONE,
                format!("\"{method}\" cannot be done from a phone: it {}.", r.why),
            )
            .allow("Do it in FERB on the Mac"));
        }
        Some(r) => r,
    };
    let Some(map) = params.as_object() else {
        return Err(LinkError::new(
            errors::BAD_REQUEST,
            "params must be an object",
        ));
    };
    if let Some(k) = map
        .keys()
        .find(|k| row.refused_params.contains(&k.as_str()))
    {
        return Err(LinkError::new(
            errors::PARAM_NOT_ALLOWED,
            format!("\"{k}\" cannot be sent with {method} from a phone."),
        ));
    }
    Ok(row.class)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Every name the bridge keeps for itself names a method the engine's table has (kb PHN-465): a renamed method
    /// can't silently drop out of the public relays' rules.
    // decision: PHN-465
    // decision: PHN-444
    #[test]
    fn the_link_s_own_lists_name_rows_of_the_engine_s_table() {
        for m in PICTURES {
            assert!(row(m).is_some(), "{m}");
        }
        for (m, _) in PAGES {
            assert!(row(m).is_some(), "{m}");
        }
        // decision: ORCH-807
        for (m, _) in PICTURE_FIELDS {
            assert!(row(m).is_some() && !PICTURES.contains(m), "{m}");
        }
        let mut answer = serde_json::json!({"title": "Autumn menu", "picture": "aW52ZW50ZWQ=", "site": "a.example"});
        without_pictures("given.link", &mut answer);
        assert_eq!(
            answer,
            serde_json::json!({"title": "Autumn menu", "picture": null, "site": "a.example"})
        );
        let mut other = serde_json::json!({"picture": "kept: another method's own field"});
        without_pictures("chat.status", &mut other);
        assert!(other["picture"].is_string());
        // decision: HAND-730
        for m in TERMINAL_KEYS {
            assert_eq!(class(m), Some(Class::Plain), "{m}");
        }
        assert!(is_stream("chat.send") && !is_stream("chat.status"));
        assert_eq!(class("no.such.method"), None);
    }
}
