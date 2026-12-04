//! `given.link {url}` (APP-1196, FERB.app's own; a phone by class): what the page at an address the owner pasted says
//! of itself, before he sends: its title, its own short description and its own picture. Read by the daemon, never by
//! FERB.app, with no model call: one GET of the page as the site icons are fetched (https only, internet addresses
//! only, no cookies, no saved login, no referrer, redirects checked one by one), then at most one picture.
//!
//! A one-time link is not used up: an address that carries something shaped like a token (a long run of mixed letters
//! and digits, a long hex run, anything FERB's redactor would hide) is never fetched (`why: "one_time"`). The shape
//! is a structural fact of the address; no word in it is read.

use std::sync::Arc;
use std::time::Duration;

use base64::Engine;
use ferb_rpc::{HandlerError, Params, Server, Session};
use serde_json::{json, Map, Value};

use super::sites::{self, IconHttp, Icons, NetError};
use super::{ferb_error, ok, Deps};

/// The most of a page read for its title and description (bytes).
pub const PAGE_BYTES: usize = 512 * 1024;
/// The most a page's own picture may weigh (bytes).
pub const PICTURE_BYTES: usize = 4 * 1024 * 1024;
/// The longest edge of the picture handed back (pixels).
pub const PICTURE_EDGE: u32 = 640;
/// The whole read's time.
pub const READ_TIME: Duration = Duration::from_secs(8);
/// The most characters of a title and of a description.
pub const TITLE_CHARS: usize = 200;
pub const SUMMARY_CHARS: usize = 240;
/// A run of letters and digits this long, holding both, is shaped like a token.
pub const TOKEN_RUN: usize = 16;
/// A run of hex digits this long (dashes aside), holding both letters and digits, is shaped like a token.
pub const HEX_RUN: usize = 24;

/// Bytes as a JPEG of at most [`PICTURE_EDGE`]; None when they aren't a picture.
pub type Draw = Arc<dyn Fn(&[u8]) -> Option<Vec<u8>> + Send + Sync>;

pub fn draw_native(bytes: &[u8]) -> Option<Vec<u8>> {
    crate::native::picture(bytes, PICTURE_EDGE)
        .ok()
        .map(|(jpeg, _)| jpeg)
}

fn mixed(run: &str) -> bool {
    run.bytes().any(|b| b.is_ascii_digit()) && run.bytes().any(|b| b.is_ascii_alphabetic())
}

/// Whether an address carries something shaped like a token, in its path or its query (never its site's name).
pub fn token_shaped(url: &reqwest::Url) -> bool {
    let query = url.query().unwrap_or("");
    let pieces = url
        .path()
        .split('/')
        .chain(query.split(['&', '=', ';']))
        .chain(url.fragment().into_iter());
    for piece in pieces {
        // a run of letters and digits with no break
        if piece
            .split(|c: char| !c.is_ascii_alphanumeric())
            .any(|run| run.len() >= TOKEN_RUN && mixed(run))
        {
            return true;
        }
        // a hex run written with dashes (a UUID)
        let hex: String = piece.chars().filter(|c| *c != '-').collect();
        if hex
            .split(|c: char| !c.is_ascii_hexdigit())
            .any(|run| run.len() >= HEX_RUN && mixed(run))
        {
            return true;
        }
    }
    false
}

fn entities(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    let mut rest = text;
    while let Some(at) = rest.find('&') {
        out.push_str(&rest[..at]);
        rest = &rest[at..];
        let end = rest.find(';').filter(|e| *e <= 10);
        let named = end.map(|e| &rest[1..e]);
        let one = match named {
            Some("amp") => Some('&'),
            Some("lt") => Some('<'),
            Some("gt") => Some('>'),
            Some("quot") => Some('"'),
            Some("apos") => Some('\''),
            Some("nbsp") => Some(' '),
            Some(n) if n.starts_with("#x") || n.starts_with("#X") => {
                u32::from_str_radix(&n[2..], 16)
                    .ok()
                    .and_then(char::from_u32)
            }
            Some(n) if n.starts_with('#') => n[1..].parse().ok().and_then(char::from_u32),
            _ => None,
        };
        match (one, end) {
            (Some(c), Some(e)) => {
                out.push(c);
                rest = &rest[e + 1..];
            }
            _ => {
                out.push('&');
                rest = &rest[1..];
            }
        }
    }
    out.push_str(rest);
    out
}

/// A page's words as one line of at most `most` characters ("…" when cut); None when empty.
fn line(text: &str, most: usize) -> Option<String> {
    let squeezed = entities(text)
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ");
    if squeezed.is_empty() {
        return None;
    }
    Some(if squeezed.chars().count() > most {
        let cut: String = squeezed.chars().take(most - 1).collect();
        format!("{}…", cut.trim_end())
    } else {
        squeezed
    })
}

/// What a page says of itself in its head: (title, description, picture address).
pub fn said(html: &str) -> (Option<String>, Option<String>, Option<String>) {
    let lower = html.to_ascii_lowercase();
    let mut meta: std::collections::HashMap<String, String> = std::collections::HashMap::new();
    let mut from = 0;
    while let Some(at) = lower[from..].find("<meta") {
        let start = from + at + 5;
        let Some(end) = lower[start..].find('>') else {
            break;
        };
        let a = sites::attributes(&html[start..start + end]);
        from = start + end;
        let key = a
            .get("property")
            .or_else(|| a.get("name"))
            .map(|k| k.trim().to_ascii_lowercase());
        if let (Some(k), Some(v)) = (key, a.get("content")) {
            if !v.trim().is_empty() {
                meta.entry(k).or_insert_with(|| v.clone());
            }
        }
    }
    let titled = lower.find("<title").and_then(|at| {
        let open = at + lower[at..].find('>')? + 1;
        let close = open + lower[open..].find("</title")?;
        Some(html[open..close].to_string())
    });
    let title = meta
        .get("og:title")
        .cloned()
        .or(titled)
        .and_then(|t| line(&t, TITLE_CHARS));
    let summary = meta
        .get("og:description")
        .or_else(|| meta.get("description"))
        .and_then(|t| line(t, SUMMARY_CHARS));
    let picture = meta
        .get("og:image")
        .map(|p| entities(p.trim()))
        .filter(|p| !p.is_empty());
    (title, summary, picture)
}

fn not_read(url: &str, site: Option<&str>, why: &str) -> Map<String, Value> {
    crate::basics::object(json!({"url": url, "site": site, "read": false, "why": why}))
}

/// The read itself, over `http`: the answer as `given.link` gives it, before redaction.
pub async fn read(url: &str, http: &dyn IconHttp, draw: &Draw, hidden: bool) -> Map<String, Value> {
    let Ok(parsed) = reqwest::Url::parse(url.trim()) else {
        return not_read(url, None, "not_an_address");
    };
    let site = parsed.host_str().and_then(sites::host_of);
    let site_ref = site.as_deref();
    if parsed.scheme() != "https" {
        return not_read(url, site_ref, "not_https");
    }
    if site.is_none() {
        return not_read(url, None, "private_address");
    }
    if hidden || token_shaped(&parsed) {
        return not_read(url, site_ref, "one_time");
    }
    let (got, at) = match sites::follow(http, parsed.as_str(), PAGE_BYTES).await {
        Ok(x) => x,
        Err(NetError::Offline(_)) => return not_read(url, site_ref, "offline"),
        Err(NetError::Refused(why)) if why == "not https" => {
            return not_read(url, site_ref, "not_https")
        }
        Err(NetError::Refused(_)) => return not_read(url, site_ref, "private_address"),
    };
    match got.status {
        200..=299 => {}
        401 | 403 => return not_read(url, site_ref, "sign_in"),
        404 | 410 => return not_read(url, site_ref, "not_found"),
        _ => return not_read(url, site_ref, "failed"),
    }
    let html = String::from_utf8_lossy(&got.body);
    let head = String::from_utf8_lossy(&got.body[..got.body.len().min(4096)]).to_ascii_lowercase();
    if !["<!doctype html", "<html", "<head", "<title", "<meta"]
        .iter()
        .any(|m| head.contains(m))
    {
        return not_read(url, site_ref, "not_a_page");
    }
    let (title, summary, picture) = said(&html);
    let mut image = None;
    if let Some(src) = picture.and_then(|p| at.join(&p).ok()) {
        if let Ok((got, _)) = sites::follow(http, src.as_str(), PICTURE_BYTES).await {
            if (200..300).contains(&got.status) && !got.cut {
                image = draw(&got.body);
            }
        }
    }
    crate::basics::object(json!({
        "url": url, "site": site, "read": true, "title": title, "summary": summary,
        "picture": image.map(|j| base64::engine::general_purpose::STANDARD.encode(j)),
    }))
}

/// `given.link {url}`: `{url, site, read: true, title, summary, picture}` (each null when the page says none; `picture`
/// a JPEG in base64) or `{url, site, read: false, why}` with `why` one of `not_an_address`, `not_https`,
/// `private_address`, `one_time` (nothing was fetched), `sign_in`, `not_found`, `not_a_page`, `too_slow`, `offline`,
/// `failed`. The site becomes one `sites.icon` answers for. Nothing is stored.
// decision: APP-1196
pub async fn link_read(
    d: Deps,
    icons: Arc<Icons>,
    draw: Draw,
    p: Params,
) -> Result<Map<String, Value>, HandlerError> {
    let url = match p.get("url") {
        Some(Value::String(u)) if !u.trim().is_empty() && u.len() <= 4096 => u.trim().to_string(),
        _ => return Err(ferb_error("say which address")),
    };
    // an address FERB's redactor would hide a part of carries a secret: never fetched
    let hidden = d.redactor.text(&url) != url;
    let mut out =
        match tokio::time::timeout(READ_TIME, read(&url, icons.http.as_ref(), &draw, hidden)).await
        {
            Ok(out) => out,
            Err(_) => {
                let site = reqwest::Url::parse(&url)
                    .ok()
                    .and_then(|u| u.host_str().and_then(sites::host_of));
                not_read(&url, site.as_deref(), "too_slow")
            }
        };
    if let Some(site) = out.get("site").and_then(Value::as_str) {
        icons.owner_gave(site);
    }
    for key in ["url", "title", "summary"] {
        if let Some(Value::String(t)) = out.get(key) {
            let shown = d.redactor.text(t);
            out.insert(key.into(), json!(shown));
        }
    }
    ok(Value::Object(out))
}

pub fn register(server: &Server, d: &Deps, icons: Arc<Icons>) {
    let d = d.clone();
    let draw: Draw = Arc::new(draw_native);
    server.register_unary("given.link", move |_s: Session, p: Params| {
        Box::pin(link_read(d.clone(), icons.clone(), draw.clone(), p))
            as futures_util::future::BoxFuture<'static, _>
    });
}

#[cfg(test)]
mod tests {
    use std::collections::HashMap;
    use std::sync::Mutex;

    use ferb_core::interfaces::BoxFuture;

    use super::sites::Got;
    use super::*;

    /// Answers from memory, by address; anything else is a 404. Records each address asked.
    struct Fake {
        pages: HashMap<String, Got>,
        asked: Mutex<Vec<String>>,
    }

    impl Fake {
        fn new(pages: Vec<(&str, u16, &str)>) -> Fake {
            Fake {
                pages: pages
                    .into_iter()
                    .map(|(u, status, body)| {
                        (
                            u.to_string(),
                            Got {
                                status,
                                body: body.as_bytes().to_vec(),
                                ..Got::default()
                            },
                        )
                    })
                    .collect(),
                asked: Mutex::new(Vec::new()),
            }
        }
    }

    impl IconHttp for Fake {
        fn get<'a>(&'a self, url: &'a str, cap: usize) -> BoxFuture<'a, Result<Got, NetError>> {
            self.asked.lock().unwrap().push(url.to_string());
            let mut got = self.pages.get(url).cloned().unwrap_or(Got {
                status: 404,
                ..Got::default()
            });
            if got.body.len() > cap {
                got.body.truncate(cap);
                got.cut = true;
            }
            Box::pin(async move { Ok(got) })
        }
    }

    fn rt() -> tokio::runtime::Runtime {
        tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
            .unwrap()
    }

    fn draw() -> Draw {
        Arc::new(|b: &[u8]| b.starts_with(b"PIC").then(|| b"JPEG".to_vec()))
    }

    const PAGE: &str = "<!doctype html><html><head><title>Lantern Kitchen &amp; Bar | Menus</title>\
        <meta property=\"og:title\" content=\"Autumn menu\">\
        <meta name=\"description\" content=\"  Small plates from the\n wood oven, a set menu for groups of six or more.  \">\
        <meta property=\"og:image\" content=\"/img/autumn.jpg?w=1200&amp;h=630\"></head><body>hello</body></html>";

    // decision: APP-1196
    #[test]
    fn a_page_is_read_for_its_own_title_description_and_picture() {
        let http = Fake::new(vec![
            ("https://lanternkitchen.example/menus/autumn", 200, PAGE),
            (
                "https://lanternkitchen.example/img/autumn.jpg?w=1200&h=630",
                200,
                "PIC-bytes",
            ),
        ]);
        let out = rt().block_on(read(
            "https://lanternkitchen.example/menus/autumn",
            &http,
            &draw(),
            false,
        ));
        assert_eq!(
            Value::Object(out),
            json!({"url": "https://lanternkitchen.example/menus/autumn", "site": "lanternkitchen.example",
                   "read": true, "title": "Autumn menu",
                   "summary": "Small plates from the wood oven, a set menu for groups of six or more.",
                   "picture": base64::engine::general_purpose::STANDARD.encode(b"JPEG")})
        );
        // one GET of the page, one of its picture: nothing else
        assert_eq!(http.asked.lock().unwrap().len(), 2);
    }

    // decision: APP-1196
    #[test]
    fn a_one_time_link_a_local_address_and_plain_http_are_never_fetched() {
        let http = Fake::new(vec![]);
        for (url, why) in [
            (
                "https://files.example/share/9f8e7d6c5b4a39281706f5e4",
                "one_time",
            ),
            (
                "https://app.example/reset?token=Zk3vQ9xT7mB2nL5pR8sW",
                "one_time",
            ),
            (
                "https://app.example/i/3f2504e0-4f89-11d3-9a0c-0305e82c3301",
                "one_time",
            ),
            ("http://lanternkitchen.example/menus", "not_https"),
            ("https://192.168.1.10/admin", "private_address"),
            ("https://localhost/x", "private_address"),
            ("not an address", "not_an_address"),
        ] {
            let out = rt().block_on(read(url, &http, &draw(), false));
            assert_eq!(
                (&out["read"], &out["why"]),
                (&json!(false), &json!(why)),
                "{url}"
            );
        }
        // what the redactor would hide in an address is a secret in it
        let out = rt().block_on(read(
            "https://lanternkitchen.example/menus",
            &http,
            &draw(),
            true,
        ));
        assert_eq!(out["why"], "one_time");
        assert!(http.asked.lock().unwrap().is_empty(), "nothing was fetched");
        // an ordinary address with words and short ids is read
        for url in [
            "https://news.example/2026/12/04/autumn-menus-for-groups-of-six-or-more",
            "https://video.example/watch?v=dQw4w9WgXcQ",
            "https://social.example/sam/status/1864012345678901234",
        ] {
            assert!(!token_shaped(&reqwest::Url::parse(url).unwrap()), "{url}");
        }
    }

    // decision: APP-1196
    #[test]
    fn a_page_that_cannot_be_read_says_why() {
        let http = Fake::new(vec![
            ("https://members.example/home", 403, ""),
            ("https://files.example/report.pdf", 200, "%PDF-1.7 binary"),
            (
                "https://plain.example/",
                200,
                "<html><head></head><body>no words about itself</body></html>",
            ),
        ]);
        let why = |url: &str| rt().block_on(read(url, &http, &draw(), false));
        assert_eq!(why("https://members.example/home")["why"], "sign_in");
        assert_eq!(why("https://gone.example/x")["why"], "not_found");
        assert_eq!(why("https://files.example/report.pdf")["why"], "not_a_page");
        let plain = why("https://plain.example/");
        assert_eq!(
            (
                &plain["read"],
                &plain["title"],
                &plain["summary"],
                &plain["picture"]
            ),
            (&json!(true), &Value::Null, &Value::Null, &Value::Null)
        );
    }
}
