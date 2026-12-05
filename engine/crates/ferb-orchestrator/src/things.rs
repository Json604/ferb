//! What only the worker can say (APP-1192; not Python's): a done report's `things` (a booking, a calendar event it
//! made, a call, a refund, its pick from a comparison, a list, a picture's caption) turned into cards by code. The
//! worker's words are shown as the worker's (`"by": "worker"`), cut to a card's length; nothing here reads them to
//! decide anything. A thing never makes a send or a payment card (those are FERB's own records only), an address is
//! kept only for a page on a site the task's recorded calls reached, and a time only when it parses.
//!
//! decision: ORCH-822

use serde_json::{json, Map, Value};

/// The most things one step's report turns into cards.
pub const MOST: usize = 6;
/// The most characters of a title, a name or a place.
const TITLE: usize = 120;
/// The most characters of a detail line.
const DETAIL: usize = 300;
/// The most items of a list.
const ITEMS: usize = 12;
/// The most characters of an amount as shown.
const AMOUNT: usize = 40;

/// One field as a card shows it: on one line, cut to `most`.
fn word(thing: &Value, key: &str, most: usize) -> String {
    let text = thing.get(key).and_then(Value::as_str).unwrap_or("");
    let line = text.split_whitespace().collect::<Vec<_>>().join(" ");
    let mut out: String = line.chars().take(most).collect();
    if line.chars().count() > most {
        out.push('…');
    }
    out
}

fn put(card: &mut Map<String, Value>, key: &str, value: String) {
    if !value.is_empty() {
        card.insert(key.into(), json!(value));
    }
}

/// The page a thing names, kept only when it is a web page on a site the task's own recorded calls reached:
/// (address, host).
fn page(thing: &Value, reached: &[String]) -> Option<(String, String)> {
    let url = thing
        .get("url")
        .and_then(Value::as_str)
        .unwrap_or("")
        .trim();
    let host = crate::trail::web_host(url);
    (!host.is_empty() && reached.contains(&host)).then(|| (url.to_string(), host))
}

/// The cards of one done report's `things` (at most `MOST`), in its order. `cards` are the result's cards so far: a
/// `caption` adds `title` and `detail` to the file card with that path and makes none. `reached`: the hosts the
/// task's recorded browser calls were on. `when`: a date-time as the worker wrote it, as an ISO time with its offset
/// (none for text that isn't one).
pub fn cards(
    things: &[Value],
    cards: &mut [Value],
    reached: &[String],
    when: &dyn Fn(&str) -> Option<String>,
) -> Vec<Value> {
    let mut out = Vec::new();
    for thing in things.iter().filter(|t| t.is_object()).take(MOST) {
        let title = word(thing, "title", TITLE);
        let detail = word(thing, "detail", DETAIL);
        let foot = word(thing, "foot", DETAIL);
        let who = word(thing, "who", TITLE);
        let at = |key: &str| {
            thing
                .get(key)
                .and_then(Value::as_str)
                .and_then(|t| when(t.trim()))
        };
        let mut card = Map::new();
        match thing.get("kind").and_then(Value::as_str).unwrap_or("") {
            "booking" if !title.is_empty() => {
                card.insert("type".into(), json!("booking"));
                card.insert("place".into(), json!(title));
                if let Some(t) = at("when") {
                    card.insert("when".into(), json!(t));
                }
                put(&mut card, "detail", detail);
                put(&mut card, "foot", foot);
                put(&mut card, "address", who);
                if let Some((url, host)) = page(thing, reached) {
                    card.insert("url".into(), json!(url));
                    card.insert("site".into(), json!(host));
                }
            }
            "event" if !title.is_empty() => {
                card.insert("type".into(), json!("event"));
                card.insert("kind".into(), json!("calendar"));
                card.insert("what".into(), json!(title));
                if let Some(t) = at("when") {
                    card.insert("when".into(), json!(t));
                }
                if let Some(t) = at("end") {
                    card.insert("end".into(), json!(t));
                }
                put(&mut card, "calendar", who);
                put(&mut card, "detail", detail);
            }
            "call" if !who.is_empty() => {
                // a call FERB's own records show (a `send` card of kind call to the same name) gains what was said;
                // otherwise the call is a card of its own
                let own = cards.iter_mut().find(|c| {
                    c.get("type").and_then(Value::as_str) == Some("send")
                        && c.get("kind").and_then(Value::as_str) == Some("call")
                        && c.get("recipient")
                            .and_then(Value::as_str)
                            .is_some_and(|r| r.to_lowercase() == who.to_lowercase())
                });
                if let Some(Value::Object(own)) = own {
                    put(own, "outcome", title);
                    put(own, "said", detail);
                    continue;
                }
                card.insert("type".into(), json!("call"));
                card.insert("recipient".into(), json!(who));
                put(&mut card, "outcome", title);
                put(&mut card, "said", detail);
            }
            "refund" => {
                let amount = word(thing, "amount", AMOUNT);
                if title.is_empty() && amount.is_empty() {
                    continue;
                }
                card.insert("type".into(), json!("refund"));
                put(&mut card, "merchant", title);
                put(&mut card, "amount", amount);
                put(&mut card, "detail", detail);
                put(&mut card, "reason", foot);
                if let Some((url, _)) = page(thing, reached) {
                    card.insert("url".into(), json!(url));
                }
            }
            "pick" => {
                let pick = word(thing, "pick", TITLE);
                if pick.is_empty() {
                    continue;
                }
                card.insert("type".into(), json!("comparison"));
                put(&mut card, "title", title);
                card.insert("pick".into(), json!(pick));
                put(&mut card, "reason", detail);
            }
            "list" => {
                let items: Vec<String> = thing
                    .get("items")
                    .and_then(Value::as_array)
                    .into_iter()
                    .flatten()
                    .map(|i| word(&json!({"i": i}), "i", TITLE))
                    .filter(|i| !i.is_empty())
                    .take(ITEMS)
                    .collect();
                if items.is_empty() {
                    continue;
                }
                card.insert("type".into(), json!("list"));
                put(&mut card, "title", title);
                card.insert("items".into(), json!(items));
            }
            "caption" => {
                let path = thing
                    .get("path")
                    .and_then(Value::as_str)
                    .unwrap_or("")
                    .trim();
                let file = cards.iter_mut().find(|c| {
                    c.get("type").and_then(Value::as_str) == Some("file")
                        && c.get("path").and_then(Value::as_str) == Some(path)
                });
                if let Some(Value::Object(file)) = file.filter(|_| !path.is_empty()) {
                    // decision: ORCH-822 — the file is FERB's fact; the words on it are the worker's, and say so
                    if !title.is_empty() || !detail.is_empty() {
                        file.insert("by".into(), json!("worker"));
                    }
                    put(file, "title", title);
                    put(file, "detail", detail);
                }
                continue;
            }
            _ => continue,
        }
        card.insert("by".into(), json!("worker"));
        out.push(Value::Object(card));
    }
    out
}
