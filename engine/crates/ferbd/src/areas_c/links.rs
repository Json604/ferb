//! `given.link {url}` (GATE-646, FERB.app's own; a phone by class): what FERB shows for an address the owner pasted,
//! before and after he sends: its site, whose icon `sites.icon` then fetches from the site itself. The address itself
//! is never opened by code (GATE-645): opening it can use up a one-time link (a sign-in, a confirmation, an invite he
//! forwards) or do what a link does when opened. A worker opens it only when the task needs it, through FERB's tools.

use std::sync::Arc;

use ferb_rpc::{HandlerError, Params, Server, Session};
use serde_json::{json, Map, Value};

use super::sites::{self, Icons};
use super::{ferb_error, ok, Deps};

/// The answer for `url`: `{url, site, read: false, why}`, `why` one of `not_an_address`, `not_https`,
/// `private_address`, or `not_opened` for an ordinary address (its site is known; the page was not opened).
pub fn answer(url: &str) -> Map<String, Value> {
    let not_read = |site: Option<&str>, why: &str| {
        crate::basics::object(json!({"url": url, "site": site, "read": false, "why": why}))
    };
    let Ok(parsed) = reqwest::Url::parse(url.trim()) else {
        return not_read(None, "not_an_address");
    };
    let site = parsed.host_str().and_then(sites::host_of);
    if parsed.scheme() != "https" {
        return not_read(site.as_deref(), "not_https");
    }
    match site {
        None => not_read(None, "private_address"),
        Some(site) => not_read(Some(&site), "not_opened"),
    }
}

/// `given.link {url}`: see [`answer`]. The site becomes one `sites.icon` answers for. Nothing is fetched or stored.
// decision: GATE-646
pub async fn link_read(
    d: Deps,
    icons: Arc<Icons>,
    p: Params,
) -> Result<Map<String, Value>, HandlerError> {
    let url = match p.get("url") {
        Some(Value::String(u)) if !u.trim().is_empty() && u.len() <= 4096 => u.trim().to_string(),
        _ => return Err(ferb_error("say which address")),
    };
    let mut out = answer(&url);
    if let Some(site) = out.get("site").and_then(Value::as_str) {
        icons.owner_gave(site);
    }
    // an address may carry a secret: shown as FERB's redactor shows it
    let shown = d.redactor.text(&url);
    out.insert("url".into(), json!(shown));
    ok(Value::Object(out))
}

pub fn register(server: &Server, d: &Deps, icons: Arc<Icons>) {
    let d = d.clone();
    server.register_unary("given.link", move |_s: Session, p: Params| {
        Box::pin(link_read(d.clone(), icons.clone(), p))
            as futures_util::future::BoxFuture<'static, _>
    });
}
