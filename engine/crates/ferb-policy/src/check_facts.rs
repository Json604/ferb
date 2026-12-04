//! GATE-640: what a confirmation is, as facts beside its words: its topic, whether its Yes is hard to undo, which
//! answer deletes for good, the exact thing (a payment, a send, the items to delete, a command) and what a pressed
//! Yes is doing. Built by code from the rules that asked and the same values the card's words are built from, never
//! from the words themselves and never by judging intent (rules 3 and 4). Display only: no answer is keyed by it.

use serde_json::{json, Map, Value};

use crate::confirm::{
    Need, Values, ALWAYS_ACCOUNT_SECURITY, ALWAYS_PAY, BROWSER_PAGE, BULK, FOREGROUND,
    LOCKED_SCREEN, OUTSIDE_LIST, PAIR, SINK_DESTINATION, SINK_SENT, TERMINAL_APP, TERMINAL_INPUT,
    TLS_OFF,
};
use crate::wording::{ai_amount, Card};

/// The topics, hardest first: a question made of several rules takes the first of these any of its rules has.
pub const TOPICS: [&str; 13] = [
    "money",
    "deletion",
    "account_security",
    "sending",
    "terminal",
    "certificates",
    "publish",
    "files",
    "browser_page",
    "pair",
    "link",
    "locked",
    "screen",
];

/// The topics whose Yes changes nothing that can't be taken back: FERB uses the screen in front, or does it once the
/// Mac is unlocked. Every other topic is hard to undo (rule 5's list), so a client never lets Return answer it.
pub const NOT_HARD: [&str; 2] = ["locked", "screen"];

/// One rule's topic.
pub fn topic_of(n: &Need) -> &'static str {
    let rule = n.rule.as_str();
    let v = &n.values;
    match rule {
        ALWAYS_PAY => "money",
        "floor:delete_permanent" => "deletion",
        BULK if v.get("what") == Some("delete") => "deletion",
        ALWAYS_ACCOUNT_SECURITY => "account_security",
        "floor:new_recipient" | BULK | SINK_SENT | "sink:outside_value" | OUTSIDE_LIST => "sending",
        crate::named::NOT_NAMED => "sending",
        TERMINAL_INPUT | TERMINAL_APP => "terminal",
        TLS_OFF => "certificates",
        FOREGROUND => "screen",
        LOCKED_SCREEN => "locked",
        BROWSER_PAGE => "browser_page",
        PAIR => "pair",
        "sink:private_url" | SINK_DESTINATION => "link",
        r if r.starts_with("project:") => "publish",
        r if r.starts_with("escape:") => match v.get("lift") {
            Some("admin") => "terminal",
            Some("service") => "certificates",
            _ => "files",
        },
        _ => "other",
    }
}

fn put(m: &mut Map<String, Value>, k: &str, v: &str) {
    if !v.is_empty() {
        m.insert(k.into(), json!(v));
    }
}

fn lines(text: &str) -> Vec<String> {
    text.split('\n')
        .map(str::trim)
        .filter(|l| !l.is_empty())
        .map(str::to_string)
        .collect()
}

fn payment(v: &Values) -> Map<String, Value> {
    let mut t = Map::new();
    t.insert("kind".into(), json!("payment"));
    let stated = ai_amount(v);
    put(
        &mut t,
        "amount",
        if stated.is_empty() {
            v.opt("amount")
        } else {
            &stated
        },
    );
    put(&mut t, "was", v.opt("approved"));
    put(
        &mut t,
        "payee",
        if v.has("merchant") {
            v.opt("merchant")
        } else {
            v.opt("recipients")
        },
    );
    put(&mut t, "site", v.opt("site"));
    put(&mut t, "card", v.opt("account"));
    put(&mut t, "bank", v.opt("bank"));
    t
}

fn send(v: &Values, bulk: bool) -> Map<String, Value> {
    let mut t = Map::new();
    t.insert("kind".into(), json!("send"));
    let calls = v.get("verb") == Some("calls") || v.get("what") == Some("call");
    t.insert("verb".into(), json!(if calls { "call" } else { "send" }));
    // who it goes to, one per line of the card's words (a list: the Mac's letter reads one)
    let to = lines(if bulk {
        v.opt("sample")
    } else {
        v.opt("recipients")
    });
    if !to.is_empty() {
        t.insert("to".into(), json!(to));
    }
    put(&mut t, "place", v.opt("place"));
    put(&mut t, "from", v.opt("account"));
    if bulk {
        put(&mut t, "count", v.opt("count"));
    }
    t
}

fn delete(v: &Values, card: &Card) -> Map<String, Value> {
    let mut t = Map::new();
    t.insert("kind".into(), json!("delete"));
    let paths = lines(if v.has("path") {
        v.opt("path")
    } else {
        &card.exact
    });
    t.insert("count".into(), json!(paths.len()));
    for k in ["items", "files", "folders"] {
        put(&mut t, k, v.opt(k));
    }
    put(
        &mut t,
        "size",
        if v.has("size") {
            v.opt("size")
        } else {
            v.opt("bytes")
        },
    );
    put(&mut t, "place", v.opt("place"));
    t.insert("paths".into(), json!(paths));
    t
}

fn command(v: &Values, card: &Card, admin: bool) -> Map<String, Value> {
    let mut t = Map::new();
    t.insert("kind".into(), json!("command"));
    put(&mut t, "command", &card.exact);
    put(&mut t, "app", v.opt("app"));
    put(&mut t, "window", v.opt("window"));
    put(&mut t, "tab", v.opt("label"));
    t.insert(
        "as".into(),
        json!(if admin { "administrator" } else { "you" }),
    );
    t
}

/// What a pressed Yes is doing, in code's words (the redesign's "Paying", "Sending", "Running"); "" when FERB has
/// none for the topic.
fn doing(topic: &str, calls: bool) -> &'static str {
    match topic {
        "money" => "Paying",
        "deletion" => "Deleting",
        "sending" if calls => "Calling",
        "sending" => "Sending",
        "terminal" => "Running",
        "publish" => "Publishing",
        "link" => "Opening",
        _ => "",
    }
}

/// The facts of a confirmation made of `needs` (redacted as the card's words are), whose card is `card`.
pub fn check_facts(needs: &[Need], card: &Card) -> Map<String, Value> {
    let mut out = Map::new();
    let Some((topic, first)) = TOPICS
        .iter()
        .find_map(|t| needs.iter().find(|n| topic_of(n) == *t).map(|n| (*t, n)))
        .or_else(|| needs.first().map(|n| ("other", n)))
    else {
        return out;
    };
    out.insert("topic".into(), json!(topic));
    out.insert("hard".into(), json!(!NOT_HARD.contains(&topic)));
    let v = &first.values;
    let single = needs.iter().filter(|n| topic_of(n) == topic).count() == 1;
    let thing = match topic {
        "money" => Some(payment(v)),
        "deletion" => Some(delete(v, card)),
        // one send's facts; a question about several different sends keeps its words only
        "sending" if single && (first.rule == "floor:new_recipient" || first.rule == BULK) => {
            Some(send(v, first.rule == BULK))
        }
        "terminal" if single => Some(command(v, card, first.rule.starts_with("escape:"))),
        _ => None,
    };
    let calls = thing
        .as_ref()
        .is_some_and(|t| t.get("verb").and_then(Value::as_str) == Some("call"));
    if let Some(t) = thing {
        out.insert("thing".into(), Value::Object(t));
    }
    if topic == "deletion" {
        out.insert("destructive".into(), json!(0));
    }
    let word = doing(topic, calls);
    if !word.is_empty() {
        out.insert("progress_labels".into(), json!([word, ""]));
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    fn need(rule: &str, pairs: &[(&str, &str)]) -> Need {
        Need::new(rule, format!("[\"{rule}\"]"), Values::of(pairs))
    }

    // decision: GATE-640
    #[test]
    fn a_payment_is_its_amount_payee_site_and_card_and_the_old_total_when_it_changed() {
        let n = need(
            ALWAYS_PAY,
            &[
                ("amount", "$91.20"),
                ("approved", "$84.20"),
                ("merchant", "Northgrid Energy"),
                ("site", "northgrid.example"),
                ("account", "Everyday card"),
            ],
        );
        let f = check_facts(&[n], &Card::default());
        assert_eq!(f["topic"], "money");
        assert_eq!(f["hard"], true);
        assert_eq!(
            f["thing"],
            json!({"kind": "payment", "amount": "$91.20", "was": "$84.20", "payee": "Northgrid Energy",
                   "site": "northgrid.example", "card": "Everyday card"})
        );
        assert_eq!(f["progress_labels"], json!(["Paying", ""]));
        assert!(!f.contains_key("destructive"));
    }

    // decision: GATE-640
    #[test]
    fn deleting_for_good_lists_every_path_and_marks_the_answer_that_destroys() {
        let n = need(
            "floor:delete_permanent",
            &[
                ("items", "2 items"),
                ("files", "3 files"),
                ("folders", "1 folder"),
                ("size", "21 bytes"),
                (
                    "path",
                    "/Users/sam/Downloads/a.dmg\n/Users/sam/Downloads/Old",
                ),
            ],
        );
        let f = check_facts(&[n], &Card::default());
        assert_eq!(f["topic"], "deletion");
        assert_eq!(f["destructive"], 0);
        assert_eq!(f["thing"]["count"], 2);
        assert_eq!(
            f["thing"]["paths"],
            json!(["/Users/sam/Downloads/a.dmg", "/Users/sam/Downloads/Old"])
        );
        assert_eq!(f["thing"]["size"], "21 bytes");
    }

    // decision: GATE-640
    #[test]
    fn the_hardest_rule_names_the_topic_and_only_the_screen_and_the_lock_are_not_hard() {
        let screen = need(FOREGROUND, &[("app", "Notes")]);
        let pay = need(ALWAYS_PAY, &[("amount", "$5.00")]);
        assert_eq!(
            check_facts(&[screen.clone(), pay], &Card::default())["topic"],
            "money"
        );
        let f = check_facts(&[screen], &Card::default());
        assert_eq!(
            (f["topic"].as_str(), f["hard"].as_bool()),
            (Some("screen"), Some(false))
        );
        assert!(!f.contains_key("thing") && !f.contains_key("progress_labels"));
        let link = need("sink:private_url", &[("destination", "docs.example")]);
        let f = check_facts(&[link], &Card::default());
        assert_eq!(
            (f["topic"].as_str(), f["hard"].as_bool()),
            (Some("link"), Some(true))
        );
    }

    // decision: GATE-640
    #[test]
    fn a_terminal_command_says_the_app_it_goes_to_and_a_new_recipient_who_and_where() {
        let t = need(
            TERMINAL_INPUT,
            &[("app", "Terminal"), ("window", "zsh"), ("text", "x")],
        );
        let card = Card {
            exact: "brew upgrade".into(),
            ..Card::default()
        };
        let f = check_facts(&[t], &card);
        assert_eq!(
            f["thing"],
            json!({"kind": "command", "command": "brew upgrade", "app": "Terminal", "window": "zsh", "as": "you"})
        );
        let s = need(
            "floor:new_recipient",
            &[
                ("recipients", "Sam Okafor"),
                ("place", "Mail"),
                ("account", "me@studio.example"),
            ],
        );
        let f = check_facts(&[s], &Card::default());
        assert_eq!(
            f["thing"],
            json!({"kind": "send", "verb": "send", "to": ["Sam Okafor"], "place": "Mail", "from": "me@studio.example"})
        );
        assert_eq!(f["progress_labels"], json!(["Sending", ""]));
    }
}
