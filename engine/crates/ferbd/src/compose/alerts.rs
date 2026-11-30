//! Fix 8 of the security audit (2026-11-29; the owner's idea, approved): when something security-relevant changes on
//! its own, FERB tells the owner on the Mac and the phones, through the notice path every client shows (an `alert`
//! notice: shown for a while, never kept in the chat, APP-1106). Each is a `security.alert` bus event `{kind, facts}`
//! (or the phone area's `phone.removed`) turned into one line here:
//!
//! - `phone_added`, `phone_removed`: who is paired changed (ferb-daemon `phone`);
//! - `phone_refused`: a paired-phone row FERB didn't seal (A3);
//! - `helper_refused`: the secrets helper's signature isn't the pinned one, so it never ran (A2);
//!   `helper_refused_ferb`: the helper didn't recognise FERB's own daemon (A1; an install problem);
//! - `native_host_refused`: a program that isn't FERB's signed native host spoke as the extension's (A6);
//! - `app_only_refused`: another program asked for one of FERB.app's own calls that act with the owner's authority
//!   (A4, A7), told once an hour per call;
//! - `config_changed`: config.toml's values changed by something other than FERB (DMN-623, T-1355), told once per
//!   change with the keys, never the values.
//!
//! The words are FERB's own, about FERB, plain (the owner's wording rules); they wait for his OK (listed in the
//! journal entry of the change).

use std::sync::{Arc, OnceLock};

use serde_json::{json, Map, Value};

use crate::basics::Events;

/// The bus topic (ferb-daemon `phone::seal::ALERT_TOPIC`).
pub const TOPIC: &str = ferb_daemon::phone::seal::ALERT_TOPIC;

/// The daemon's events, for the alerts raised where no handle reaches (the secrets helper's failure hook).
static EVENTS: OnceLock<Arc<Events>> = OnceLock::new();

/// Puts the daemon's events in place (its start); the first daemon of a process keeps them.
pub fn install(events: &Arc<Events>) {
    let _ = EVENTS.set(events.clone());
}

/// One alert of `kind` with its facts, on `events` (or the installed ones when `None`).
pub fn raise(events: Option<&Events>, kind: &str, mut facts: Map<String, Value>) {
    facts.insert("kind".into(), json!(kind));
    match events {
        Some(e) => e.publish(TOPIC, facts),
        None => {
            if let Some(e) = EVENTS.get() {
                e.publish(TOPIC, facts);
            }
        }
    }
}

/// What another program tried, for the FERB.app-only calls whose refusal the owner is told of; `None`: not told.
pub fn refused_what(method: &str) -> Option<&'static str> {
    Some(match method {
        "chat.send" => "send FERB a message",
        "chat.answer" | "chat.approve" | "chat.correct" => "answer one of FERB's questions",
        "memory.add" => "add something to FERB's memory",
        "stop.lift" => "let FERB work again after you stopped it",
        "settings.set" => "change FERB's settings",
        "ps.attach" | "ps.send" => "use a command FERB is running",
        "keys.store" | "keys.delete" => "change FERB's API keys",
        "secrets.delete" => "delete one of your saved secrets",
        "secrets.show" => "read one of your saved secrets",
        "account.save" | "account.clear" => "change FERB's account sign-in",
        "phone.pair_start" | "phone.pair_decide" | "phone.remove" | "phone.enable"
        | "phone.relay_set" => "change your paired phones",
        "data.delete" => "delete FERB's stored data",
        _ => return None,
    })
}

/// The owner's line for an alert and its notice's ident (posted once): `now_s` (seconds) keeps two alike apart, and a
/// refused call is told once an hour. `None` for anything that isn't one.
pub fn line(topic: &str, data: &Map<String, Value>, now_s: u64) -> Option<(String, String)> {
    let s = |k: &str| data.get(k).and_then(Value::as_str).unwrap_or("");
    let name = if s("name").is_empty() {
        "Phone"
    } else {
        s("name")
    };
    let kind = match topic {
        "phone.removed" => "phone_removed",
        TOPIC => s("kind"),
        _ => return None,
    };
    let text = match kind {
        "phone_added" => format!(
            "A phone was paired with FERB: \u{201c}{name}\u{201d}. If you didn't pair it, remove it in Settings \
             \u{2192} Phone."
        ),
        "phone_removed" => format!("The phone \u{201c}{name}\u{201d} is no longer paired with FERB."),
        "phone_refused" => format!(
            "FERB found a phone, \u{201c}{name}\u{201d}, in its list that it didn't pair, and won't let it connect. \
             Something on this Mac may have changed FERB's files. If it's your phone, pair it again in Settings \
             \u{2192} Phone."
        ),
        "helper_refused" => "FERB didn't use its secrets helper because the helper isn't signed as FERB's. Your \
                             saved keys and passwords stay locked; installing FERB again fixes this."
            .to_owned(),
        "helper_refused_ferb" => "FERB's secrets helper didn't recognise FERB itself, so FERB couldn't reach your \
                                  saved keys and passwords. Installing FERB again fixes this."
            .to_owned(),
        "native_host_refused" => "A program that isn't FERB's browser helper tried to connect to FERB as your \
                                  browser extension. FERB refused it."
            .to_owned(),
        "app_only_refused" => format!(
            "A program on this Mac that isn't FERB.app tried to {}. FERB refused it.",
            refused_what(s("method"))?
        ),
        "config_changed" => {
            let keys: Vec<&str> = data
                .get("keys")
                .and_then(Value::as_array)
                .map(|a| a.iter().filter_map(Value::as_str).collect())
                .unwrap_or_default();
            if keys.is_empty() {
                return None;
            }
            let shown = if keys.len() > 5 {
                format!("{} and {} more", keys[..5].join(", "), keys.len() - 5)
            } else {
                keys.join(", ")
            };
            format!(
                "FERB's settings file was changed by something other than FERB ({shown}). If that wasn't you, check \
                 those settings."
            )
        }
        _ => return None,
    };
    // a refused call and a helper that can't be used repeat on every try: told once an hour (the helper's every minute
    // while it refused FERB itself, 2026-11-29); the rest are one event each
    let when = if matches!(
        kind,
        "app_only_refused" | "helper_refused" | "helper_refused_ferb"
    ) {
        now_s / 3600
    } else {
        now_s
    };
    let about = format!("{}{}", s("phone"), s("method"));
    Some((format!("security-{kind}-{about}-{when}"), text))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn data(v: Value) -> Map<String, Value> {
        v.as_object().cloned().unwrap()
    }

    // decision: DMN-623
    #[test]
    fn each_alert_has_one_line_and_a_refused_call_is_told_once_an_hour() {
        let kinds = [
            "phone_added",
            "phone_refused",
            "helper_refused",
            "helper_refused_ferb",
            "native_host_refused",
        ];
        for kind in kinds {
            assert!(
                line(TOPIC, &data(json!({"kind": kind, "phone": "e1"})), 1).is_some(),
                "{kind}"
            );
        }
        assert!(line("phone.removed", &data(json!({"phone": "e1"})), 1).is_some());
        let refused = |at: u64| {
            line(
                TOPIC,
                &data(json!({"kind": "app_only_refused", "method": "settings.set"})),
                at,
            )
            .unwrap()
            .0
        };
        assert_eq!(refused(7200), refused(7300), "the same hour: one notice");
        let helper = |at: u64| {
            line(
                TOPIC,
                json!({"kind": "helper_refused_ferb"}).as_object().unwrap(),
                at,
            )
            .unwrap()
            .0
        };
        assert_eq!(
            helper(7200),
            helper(7260),
            "a helper refusing every minute: one notice an hour"
        );
        assert_ne!(refused(7200), refused(10800));
        // a call that isn't one of the owner's, an unknown kind, another topic: nothing
        let none = [
            (
                TOPIC,
                json!({"kind": "app_only_refused", "method": "tasks.preview"}),
            ),
            (TOPIC, json!({"kind": "other"})),
            ("phone.unused", json!({})),
        ];
        for (topic, facts) in none {
            assert!(line(topic, &data(facts), 1).is_none());
        }
    }
}
