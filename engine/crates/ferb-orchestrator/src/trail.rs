//! A request's trail (APP-1192, not Python's): where its recorded tool calls went and what they were, read from the
//! `tool.call` spans FERB's gateway wrote. Facts only: a call's own kind and the kinds the gateway measured (never the
//! worker's declaration), the page's address and name as the browser gave them, the owner's Yes, the tool's error.
//! Nothing here reads a page's text or an answer to decide anything.
//!
//! decision: ORCH-808

use std::collections::BTreeSet;

use ferb_store::Db;
use serde_json::{json, Map, Value};

use crate::cards::{self, Recorded};
use crate::sql::Result;

/// The browser tool families (`progress::BROWSERS`).
const BROWSER: [&str; 2] = ["browser.", "ferb_browser."];
/// Kinds that change something outside the Mac: where one ran is where FERB acted.
pub const ACTED: [&str; 7] = [
    "submit",
    "send",
    "post",
    "reply",
    "pay",
    "mailbox_send",
    "call",
];
/// The most of a tool's error a trail row carries.
const ERROR_CHARS: usize = 240;

/// One finished browser call that was on a web page.
#[derive(Debug, Clone, PartialEq)]
pub struct Visit {
    /// The span's task: the step's own task for a planned request.
    pub task_id: String,
    pub host: String,
    /// The page's address and name after the call, as the browser gave them ("" when the call's result had none).
    pub url: String,
    pub title: String,
    pub tool: String,
    /// Its own kind and the gateway's measured kinds.
    pub kinds: BTreeSet<String>,
    /// The owner said Yes to this call.
    pub approved: bool,
    pub error: Option<String>,
}

fn words(v: Option<&Value>) -> String {
    match v {
        Some(Value::String(s)) => s.clone(),
        _ => String::new(),
    }
}

/// The host of an http or https address, lowercased; "" for anything else.
pub fn web_host(url: &str) -> String {
    let lower = url.trim().to_ascii_lowercase();
    if !(lower.starts_with("http://") || lower.starts_with("https://")) {
        return String::new();
    }
    ferb_py::url::hostname(url.trim())
        .ok()
        .flatten()
        .unwrap_or_default()
        .to_ascii_lowercase()
}

fn object(v: Option<&Value>) -> Map<String, Value> {
    match v {
        Some(Value::Object(m)) => m.clone(),
        _ => Map::new(),
    }
}

/// The visit a recorded call was, if it was a browser call on a web page. The page is the one the call ended on: its
/// result's address, else (a call that opens a page) the address asked for, else the address of the tab it acted in
/// as the gateway recorded it before the call (`target.page`, `facts.page_url`), else the tab's host alone
/// (`target.site`, which for a browser tool is a host).
fn visit_of(db: &Db, r: &Recorded) -> Result<Option<Visit>> {
    let tool = r.tool();
    if !BROWSER.iter().any(|f| tool.starts_with(f)) {
        return Ok(None);
    }
    let kinds = r.structural();
    let args = object(r.input.get("args"));
    let facts = object(r.input.get("facts"));
    let target = r.target();
    let opens = kinds.contains("navigate") || kinds.contains("open_tab");
    let after = words(r.output.get("url"));
    let ended_on = !web_host(&after).is_empty();
    let url = [
        after,
        if opens {
            words(args.get("url"))
        } else {
            String::new()
        },
        words(target.get("page")),
        words(facts.get("page_url")),
    ]
    .into_iter()
    .find(|u| !web_host(u).is_empty())
    .unwrap_or_default();
    let mut host = web_host(&url);
    if host.is_empty() {
        let site = words(target.get("site")).trim().to_ascii_lowercase();
        if site.contains('.') && !site.contains('/') && !site.contains(' ') {
            host = site;
        }
    }
    if host.is_empty() {
        return Ok(None);
    }
    let title = if ended_on {
        words(r.output.get("title")).trim().to_string()
    } else {
        String::new()
    };
    let asked = matches!(r.input.get("confirmations"), Some(Value::Array(a)) if !a.is_empty());
    let approved = asked && cards::approved(db, &r.input)?;
    Ok(Some(Visit {
        task_id: r.task_id.clone(),
        host,
        url,
        title,
        tool,
        kinds,
        approved,
        error: r.error.clone(),
    }))
}

/// Every finished browser call of a request's tree that was on a web page, in order.
pub fn visits(db: &Db, tree_id: &str) -> Result<Vec<Visit>> {
    let mut out = Vec::new();
    for r in cards::recorded(db, tree_id)? {
        if let Some(v) = visit_of(db, &r)? {
            out.push(v);
        }
    }
    Ok(out)
}

/// The hosts the visits reached, in the order first reached, each once.
pub fn hosts(visits: &[Visit]) -> Vec<String> {
    let mut out: Vec<String> = Vec::new();
    for v in visits {
        if !out.contains(&v.host) {
            out.push(v.host.clone());
        }
    }
    out
}

/// A site's page as FERB last read it with a name: (host, address, name), for each host that had one.
pub fn pages(visits: &[Visit]) -> Vec<(String, String, String)> {
    hosts(visits)
        .into_iter()
        .filter_map(|host| {
            visits
                .iter()
                .rev()
                .find(|v| v.host == host && !v.title.is_empty())
                .map(|v| (host.clone(), v.url.clone(), v.title.clone()))
        })
        .collect()
}

/// `cards::links` with each site's page (its name and address) where FERB read one: a link card's `title` and `url`.
pub fn links(sites: &[String], line: &str, visits: &[Visit]) -> Vec<Value> {
    let pages = pages(visits);
    cards::links(sites, line)
        .into_iter()
        .map(|mut card| {
            let host = words(card.get("host")).to_ascii_lowercase();
            if let Some((_, url, title)) = pages.iter().find(|(h, _, _)| *h == host) {
                card["title"] = json!(title);
                card["url"] = json!(url);
            }
            card
        })
        .collect()
}

/// Code's words for what a call on a page was, from its kinds alone; `None` for one the trail doesn't tell (a wait, a
/// dialog, a tab's own housekeeping).
pub fn said(v: &Visit) -> Option<&'static str> {
    let has = |k: &str| v.kinds.contains(k);
    let verb = v.tool.rsplit('.').next().unwrap_or("");
    Some(if has("pay") {
        "Paid"
    } else if has("send") || has("mailbox_send") {
        "Sent it"
    } else if has("reply") {
        "Replied"
    } else if has("post") {
        "Posted it"
    } else if has("call") {
        "Started a call"
    } else if has("submit") {
        "Submitted it"
    } else if has("fill_secret") {
        "Used a saved sign-in"
    } else if has("fill_form") || has("draft") {
        "Filled in a form"
    } else if has("click") {
        "Clicked"
    } else if has("search") {
        "Searched"
    } else if has("navigate") || has("open_tab") {
        "Opened a page"
    } else if verb == "screenshot" {
        "Looked at the page"
    } else if verb == "downloads" {
        "Downloaded a file"
    } else if has("read") && matches!(verb, "read" | "snapshot" | "find" | "html" | "pdf") {
        "Read the page"
    } else {
        return None;
    })
}

/// The owner's Yes on a trail row.
pub const APPROVED: &str = "You approved this";

fn error_line(error: &str) -> String {
    let first = error.lines().next().unwrap_or("").trim();
    let mut out: String = first.chars().take(ERROR_CHARS).collect();
    if first.chars().count() > ERROR_CHARS {
        out.push('…');
    }
    out
}

/// One row per site, in the order reached: its page's name, the calls made on it in code's words (repeats of the same
/// row folded), and `chosen` on the one site where FERB acted in a step that ended done (`done` says which step tasks
/// did), when there is exactly one.
pub fn sites(visits: &[Visit], done: &dyn Fn(&str) -> bool) -> Vec<Value> {
    let pages = pages(visits);
    let acted: Vec<String> = hosts(
        &visits
            .iter()
            .filter(|v| {
                v.error.is_none() && done(&v.task_id) && ACTED.iter().any(|k| v.kinds.contains(*k))
            })
            .cloned()
            .collect::<Vec<_>>(),
    );
    hosts(visits)
        .into_iter()
        .map(|host| {
            let mut steps: Vec<Value> = Vec::new();
            for v in visits.iter().filter(|v| v.host == host) {
                let Some(title) = said(v) else { continue };
                let mut row = Map::new();
                row.insert("title".into(), json!(title));
                match &v.error {
                    Some(e) => {
                        row.insert("state".into(), json!("failed"));
                        let line = error_line(e);
                        if !line.is_empty() {
                            row.insert("line".into(), json!(line));
                        }
                    }
                    None => {
                        row.insert("state".into(), json!("done"));
                        if v.approved {
                            row.insert("line".into(), json!(APPROVED));
                            row.insert("approved".into(), json!(true));
                        } else if title == "Opened a page" && !v.title.is_empty() {
                            row.insert("line".into(), json!(v.title));
                        }
                    }
                }
                let row = Value::Object(row);
                if steps.last() != Some(&row) {
                    steps.push(row);
                }
            }
            let mut site = Map::new();
            site.insert("site".into(), json!(host));
            if let Some((_, _, title)) = pages.iter().find(|(h, _, _)| *h == host) {
                site.insert("title".into(), json!(title));
            }
            site.insert("chosen".into(), json!(acted.len() == 1 && acted[0] == host));
            site.insert("steps".into(), Value::Array(steps));
            Value::Object(site)
        })
        .collect()
}

/// The hosts one step's calls reached, most calls first (ties in the order reached): `task` is the step's own task id,
/// or the tree's for a request without a plan (then every call counts).
pub fn step_sites(visits: &[Visit], task: &str, whole_tree: bool) -> Vec<String> {
    let under = format!("{task}.");
    let mine: Vec<&Visit> = visits
        .iter()
        .filter(|v| whole_tree || v.task_id == task || v.task_id.starts_with(&under))
        .collect();
    let mut counted: Vec<(String, usize)> = Vec::new();
    for v in mine {
        match counted.iter_mut().find(|(h, _)| *h == v.host) {
            Some(slot) => slot.1 += 1,
            None => counted.push((v.host.clone(), 1)),
        }
    }
    let mut order: Vec<(usize, String, usize)> = counted
        .into_iter()
        .enumerate()
        .map(|(i, (h, n))| (i, h, n))
        .collect();
    order.sort_by(|a, b| b.2.cmp(&a.2).then(a.0.cmp(&b.0)));
    order.into_iter().map(|(_, h, _)| h).collect()
}
