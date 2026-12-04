//! `sites.icon {host}` (APP-1183, FERB.app's own; the phones may use it later): a site's own icon for History's and
//! Today's rows, fetched once by code and kept in the store (`site_icons`, migration 0072), never through a model.
//!
//! Only for a host a task's result names (a link's host, a send's or a payment's site: ferb-store
//! `site_icons::named_by_a_result`). The fetch: `https://host/` (redirects followed only to https, at most
//! [`REDIRECTS`]), the icon the page declares (the best size for 64 px; SVG left out, as ImageIO can't draw it), else
//! `/favicon.ico`; no cookies, no referrer; a page read up to [`PAGE_BYTES`], an icon up to [`ICON_BYTES`], the whole
//! fetch within [`FETCH_TIME`]; a name that resolves to this Mac or the local network is never connected to. The icon
//! is drawn down to at most [`EDGE`] px a side as PNG (ImageIO, src/native.rs). A site that answered without a usable
//! icon is kept as missing and asked again after [`RETRY_AFTER_DAYS`]; a network failure is not kept (asked again after
//! [`OFFLINE_WAIT`]).

use std::collections::HashMap;
use std::net::IpAddr;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use base64::Engine;
use ferb_core::interfaces::BoxFuture;
use ferb_rpc::{HandlerError, Params, Server, Session};
use serde_json::{json, Map, Value};

use super::{ferb_error, ok, Deps};
use crate::basics::lock;

/// The icon's largest side, in pixels.
pub const EDGE: u32 = 64;
/// Most of a page read to find its declared icon.
pub const PAGE_BYTES: usize = 256 * 1024;
/// Most of an icon file read.
pub const ICON_BYTES: usize = 512 * 1024;
/// The whole fetch of one site's icon.
pub const FETCH_TIME: Duration = Duration::from_secs(8);
/// Each connection's own wait.
pub const CONNECT_TIME: Duration = Duration::from_secs(4);
/// Redirects followed for one address.
pub const REDIRECTS: usize = 3;
/// Declared icons tried before /favicon.ico.
pub const TRIED: usize = 2;
/// A site that had no usable icon is asked again after this many days.
pub const RETRY_AFTER_DAYS: i64 = 7;
/// A site the network didn't reach is asked again after this long (kept in memory only).
pub const OFFLINE_WAIT: Duration = Duration::from_secs(600);
/// Icons fetched at once.
pub const AT_ONCE: usize = 4;

/// One answer of an HTTPS GET: its status, its `Location`, its body (at most the cap asked, `cut` when there was
/// more) and the address it answered for.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Got {
    pub status: u16,
    pub location: Option<String>,
    pub body: Vec<u8>,
    pub cut: bool,
}

/// Why a GET got no answer.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum NetError {
    /// The network didn't take it (no connection, no name, a timeout): nothing is kept.
    Offline(String),
    /// FERB won't fetch it (not https, a local address, not a site's name): the site counts as having no icon.
    Refused(String),
}

/// The HTTPS GET the fetch uses ([`Reqwest`] is the real one; a test's stand-in answers from memory).
pub trait IconHttp: Send + Sync {
    fn get<'a>(&'a self, url: &'a str, cap: usize) -> BoxFuture<'a, Result<Got, NetError>>;
}

/// Draws an icon's bytes as a PNG of at most [`EDGE`] px a side; None for bytes that aren't a picture it can draw.
pub type Draw = Arc<dyn Fn(&[u8]) -> Option<Vec<u8>> + Send + Sync>;

/// A host as FERB keeps it: lower case, no trailing dot; None for anything that isn't a site's name (an address, a
/// port, a path, one label, a character outside letters, digits, `-` and `.`).
pub fn host_of(given: &str) -> Option<String> {
    let h = given.trim().trim_end_matches('.').to_ascii_lowercase();
    if h.is_empty() || h.len() > 253 || !h.contains('.') || h.parse::<IpAddr>().is_ok() {
        return None;
    }
    let ok = h.split('.').all(|label| {
        !label.is_empty()
            && label.len() <= 63
            && !label.starts_with('-')
            && !label.ends_with('-')
            && label.chars().all(|c| c.is_ascii_alphanumeric() || c == '-')
    });
    // a name of digits alone (1.2.3.4-like) is never a site's
    let numeric = h.split('.').all(|l| l.chars().all(|c| c.is_ascii_digit()));
    (ok && !numeric).then_some(h)
}

/// The site's name an `https` address names (None for any other address).
pub fn host_of_url(url: &str) -> Option<String> {
    let parsed = reqwest::Url::parse(url.trim()).ok()?;
    if parsed.scheme() != "https" {
        return None;
    }
    parsed.host_str().and_then(host_of)
}

/// An address on the internet: never this Mac, the local network, a link-local, shared or reserved range.
pub fn is_public(ip: IpAddr) -> bool {
    match ip {
        IpAddr::V4(v) => {
            let o = v.octets();
            !(v.is_loopback()
                || v.is_private()
                || v.is_link_local()
                || v.is_unspecified()
                || v.is_broadcast()
                || v.is_multicast()
                || v.is_documentation()
                || o[0] == 0
                || (o[0] == 100 && (64..128).contains(&o[1]))
                || (o[0] == 192 && o[1] == 0 && o[2] == 0)
                || (o[0] == 198 && (18..20).contains(&o[1]))
                || o[0] >= 240)
        }
        IpAddr::V6(v) => {
            if let Some(v4) = v.to_ipv4_mapped() {
                return is_public(IpAddr::V4(v4));
            }
            let s = v.segments();
            !(v.is_loopback()
                || v.is_unspecified()
                || v.is_multicast()
                || (s[0] & 0xfe00) == 0xfc00
                || (s[0] & 0xffc0) == 0xfe80
                || (s[0] == 0x2001 && s[1] == 0x0db8)
                || (s[0] == 0x64 && s[1] == 0xff9b))
        }
    }
}

/// One icon a page declares.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Declared {
    pub href: String,
    /// Its largest declared side, when it says.
    pub size: Option<u32>,
    pub touch: bool,
}

pub(crate) fn attributes(tag: &str) -> HashMap<String, String> {
    let mut out = HashMap::new();
    let b = tag.as_bytes();
    let mut i = 0;
    while i < b.len() {
        while i < b.len() && (b[i].is_ascii_whitespace() || b[i] == b'/') {
            i += 1;
        }
        let start = i;
        while i < b.len() && !b[i].is_ascii_whitespace() && b[i] != b'=' && b[i] != b'/' {
            i += 1;
        }
        let name = tag[start..i].to_ascii_lowercase();
        while i < b.len() && b[i].is_ascii_whitespace() {
            i += 1;
        }
        let mut value = String::new();
        if i < b.len() && b[i] == b'=' {
            i += 1;
            while i < b.len() && b[i].is_ascii_whitespace() {
                i += 1;
            }
            if i < b.len() && (b[i] == b'"' || b[i] == b'\'') {
                let q = b[i];
                i += 1;
                let s = i;
                while i < b.len() && b[i] != q {
                    i += 1;
                }
                value = tag[s..i].to_string();
                i += 1;
            } else {
                let s = i;
                while i < b.len() && !b[i].is_ascii_whitespace() {
                    i += 1;
                }
                value = tag[s..i].to_string();
            }
        }
        if !name.is_empty() {
            out.entry(name).or_insert(value);
        }
        if start == i {
            i += 1;
        }
    }
    out
}

/// The icons a page's `<link rel=…icon…>` tags declare, in the page's order: `icon`, `shortcut icon`,
/// `apple-touch-icon(-precomposed)`; SVG ones left out.
pub fn declared(html: &str) -> Vec<Declared> {
    let lower = html.to_ascii_lowercase();
    let mut out = Vec::new();
    let mut from = 0;
    while let Some(at) = lower[from..].find("<link") {
        let start = from + at + 5;
        let Some(end) = lower[start..].find('>') else {
            break;
        };
        let tag = &html[start..start + end];
        from = start + end;
        let a = attributes(tag);
        let rel = a
            .get("rel")
            .map(|r| r.to_ascii_lowercase())
            .unwrap_or_default();
        let tokens: Vec<&str> = rel.split_ascii_whitespace().collect();
        let touch = tokens
            .iter()
            .any(|t| *t == "apple-touch-icon" || *t == "apple-touch-icon-precomposed");
        if !touch && !tokens.contains(&"icon") {
            continue;
        }
        let href = a
            .get("href")
            .map(|h| h.trim().replace("&amp;", "&"))
            .unwrap_or_default();
        let kind = a
            .get("type")
            .map(|t| t.to_ascii_lowercase())
            .unwrap_or_default();
        let path = href
            .split(['?', '#'])
            .next()
            .unwrap_or("")
            .to_ascii_lowercase();
        if href.is_empty() || kind.contains("svg") || path.ends_with(".svg") {
            continue;
        }
        let size = a.get("sizes").and_then(|s| {
            s.split_ascii_whitespace()
                .filter_map(|wh| {
                    wh.to_ascii_lowercase()
                        .split('x')
                        .next()?
                        .parse::<u32>()
                        .ok()
                })
                .max()
        });
        out.push(Declared { href, size, touch });
    }
    out
}

/// The declared icons best for [`EDGE`] first: the smallest at least that big, then the largest of the smaller ones
/// (a touch icon without a size counts as 180, another as 32).
pub fn best_first(mut icons: Vec<Declared>) -> Vec<Declared> {
    let size = |d: &Declared| d.size.unwrap_or(if d.touch { 180 } else { 32 });
    icons.sort_by_key(|d| {
        let s = size(d);
        if s >= EDGE {
            (0, s as i64)
        } else {
            (1, -(s as i64))
        }
    });
    icons
}

/// What the fetch came to.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Fetched {
    /// The icon as a PNG of at most EDGE px.
    Icon(Vec<u8>),
    /// The site answered without an icon FERB could use (kept, asked again later).
    Missing(String),
    /// The network didn't reach it (not kept).
    Offline(String),
}

/// One GET, following https redirects; the body and the address it came from.
pub(crate) async fn follow(
    http: &dyn IconHttp,
    url: &str,
    cap: usize,
) -> Result<(Got, reqwest::Url), NetError> {
    let mut at =
        reqwest::Url::parse(url).map_err(|_| NetError::Refused("not an address".into()))?;
    for _ in 0..=REDIRECTS {
        if at.scheme() != "https" {
            return Err(NetError::Refused("not https".into()));
        }
        let got = http.get(at.as_str(), cap).await?;
        match (got.status, &got.location) {
            (301 | 302 | 303 | 307 | 308, Some(next)) => {
                at = at
                    .join(next)
                    .map_err(|_| NetError::Refused("a redirect to nowhere".into()))?;
            }
            _ => return Ok((got, at)),
        }
    }
    Err(NetError::Refused("too many redirects".into()))
}

/// The bytes of a `data:image/…;base64,` icon.
fn data_icon(href: &str) -> Option<Vec<u8>> {
    let rest = href.strip_prefix("data:image/")?;
    let (_, b64) = rest.split_once(";base64,")?;
    base64::engine::general_purpose::STANDARD
        .decode(b64.trim())
        .ok()
        .filter(|b| b.len() <= ICON_BYTES)
}

/// A site's icon: its page's declared icons (best first, at most [`TRIED`]), else `/favicon.ico`; each drawn by
/// `draw`. Within no time limit of its own: the caller's.
// decision: APP-1183
pub async fn fetch(host: &str, http: &dyn IconHttp, draw: &Draw) -> Fetched {
    let page = format!("https://{host}/");
    let mut why = String::from("no icon");
    let mut tried: Vec<String> = Vec::new();
    match follow(http, &page, PAGE_BYTES).await {
        Err(NetError::Offline(e)) => return Fetched::Offline(e),
        Err(NetError::Refused(e)) => return Fetched::Missing(e),
        Ok((got, at)) if (200..300).contains(&got.status) => {
            let html = String::from_utf8_lossy(&got.body);
            for icon in best_first(declared(&html)).into_iter().take(TRIED) {
                if let Some(bytes) = data_icon(&icon.href) {
                    if let Some(png) = draw(&bytes) {
                        return Fetched::Icon(png);
                    }
                    continue;
                }
                let Ok(url) = at.join(&icon.href) else {
                    continue;
                };
                tried.push(url.to_string());
                match follow(http, url.as_str(), ICON_BYTES).await {
                    Ok((got, _)) if (200..300).contains(&got.status) && !got.cut => {
                        if let Some(png) = draw(&got.body) {
                            return Fetched::Icon(png);
                        }
                        why = "an icon FERB can't draw".into();
                    }
                    Ok((got, _)) if got.cut => why = "an icon too large".into(),
                    Ok((got, _)) => why = format!("the icon answered {}", got.status),
                    Err(NetError::Offline(e)) => return Fetched::Offline(e),
                    Err(NetError::Refused(e)) => why = e,
                }
            }
        }
        Ok((got, _)) => why = format!("the page answered {}", got.status),
    }
    let fallback = format!("https://{host}/favicon.ico");
    if tried.contains(&fallback) {
        return Fetched::Missing(why);
    }
    match follow(http, &fallback, ICON_BYTES).await {
        Ok((got, _)) if (200..300).contains(&got.status) && !got.cut => match draw(&got.body) {
            Some(png) => Fetched::Icon(png),
            None => Fetched::Missing("an icon FERB can't draw".into()),
        },
        Ok((got, _)) if got.cut => Fetched::Missing("an icon too large".into()),
        Ok((got, _)) => Fetched::Missing(format!("{why}; /favicon.ico answered {}", got.status)),
        Err(NetError::Offline(e)) => Fetched::Offline(e),
        Err(NetError::Refused(e)) => Fetched::Missing(e),
    }
}

/// The real GET: reqwest (rustls), redirects not followed (the fetch checks each), no cookies, no referrer, a name
/// resolved here and connected to only when every address it has is on the internet.
pub struct Reqwest;

impl IconHttp for Reqwest {
    fn get<'a>(&'a self, url: &'a str, cap: usize) -> BoxFuture<'a, Result<Got, NetError>> {
        Box::pin(async move {
            let parsed =
                reqwest::Url::parse(url).map_err(|_| NetError::Refused("not an address".into()))?;
            if parsed.scheme() != "https" || parsed.port().is_some_and(|p| p != 443) {
                return Err(NetError::Refused("not https".into()));
            }
            let host = parsed
                .host_str()
                .and_then(host_of)
                .ok_or_else(|| NetError::Refused("not a site's name".into()))?;
            let addrs: Vec<std::net::SocketAddr> =
                tokio::time::timeout(CONNECT_TIME, tokio::net::lookup_host((host.as_str(), 443)))
                    .await
                    .map_err(|_| NetError::Offline("the name took too long".into()))?
                    .map_err(|e| NetError::Offline(e.to_string()))?
                    .collect();
            if addrs.is_empty() {
                return Err(NetError::Offline("the name has no address".into()));
            }
            if !addrs.iter().all(|a| is_public(a.ip())) {
                return Err(NetError::Refused("a local address".into()));
            }
            let client = reqwest::Client::builder()
                .connect_timeout(CONNECT_TIME)
                .read_timeout(CONNECT_TIME)
                .redirect(reqwest::redirect::Policy::none())
                .https_only(true)
                .resolve_to_addrs(&host, &addrs)
                .user_agent("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko)")
                .build()
                .map_err(|e| NetError::Offline(e.to_string()))?;
            let mut resp = client
                .get(parsed)
                .header("Accept", "text/html,image/*;q=0.9,*/*;q=0.5")
                .send()
                .await
                .map_err(|e| NetError::Offline(e.to_string()))?;
            let status = resp.status().as_u16();
            let location = resp
                .headers()
                .get("location")
                .and_then(|v| v.to_str().ok())
                .map(str::to_string);
            let mut body = Vec::new();
            let mut cut = false;
            if !(300..400).contains(&status) {
                while let Some(chunk) = resp
                    .chunk()
                    .await
                    .map_err(|e| NetError::Offline(e.to_string()))?
                {
                    if body.len() + chunk.len() > cap {
                        body.extend_from_slice(&chunk[..cap - body.len()]);
                        cut = true;
                        break;
                    }
                    body.extend_from_slice(&chunk);
                }
            }
            Ok(Got {
                status,
                location,
                body,
                cut,
            })
        })
    }
}

/// No network: every GET is offline.
pub struct NoNetwork;

impl IconHttp for NoNetwork {
    fn get<'a>(&'a self, _url: &'a str, _cap: usize) -> BoxFuture<'a, Result<Got, NetError>> {
        Box::pin(async { Err(NetError::Offline("no network here".into())) })
    }
}

/// The icon fetches of one daemon: one at a time per host, [`AT_ONCE`] at most in all, and the hosts the network
/// didn't reach lately.
pub struct Icons {
    pub http: Arc<dyn IconHttp>,
    pub draw: Draw,
    hosts: Mutex<HashMap<String, Arc<tokio::sync::Mutex<()>>>>,
    offline: Mutex<HashMap<String, Instant>>,
    at_once: tokio::sync::Semaphore,
    /// APP-1196: the sites of the addresses the owner pasted in this run (`given.link`), which get an icon too.
    gave: Mutex<std::collections::HashSet<String>>,
}

impl Icons {
    pub fn new(http: Arc<dyn IconHttp>, draw: Draw) -> Icons {
        Icons {
            http,
            draw,
            hosts: Mutex::new(HashMap::new()),
            offline: Mutex::new(HashMap::new()),
            at_once: tokio::sync::Semaphore::new(AT_ONCE),
            gave: Mutex::new(std::collections::HashSet::new()),
        }
    }

    /// APP-1196: the owner pasted an address of `host`.
    pub fn owner_gave(&self, host: &str) {
        self.gave
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .insert(host.to_string());
    }

    fn gave(&self, host: &str) -> bool {
        self.gave
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .contains(host)
    }

    /// A test daemon's: no site is reached (every fetch is "offline", nothing kept).
    pub fn offline() -> Icons {
        crate::off::off(
            "sites.icons_offline",
            Icons::new(Arc::new(NoNetwork), Arc::new(|_: &[u8]| None)),
        )
    }

    /// The real fetch: reqwest, and ImageIO's drawing on the Mac.
    pub fn real() -> Icons {
        Icons::new(Arc::new(Reqwest), Arc::new(draw_png))
    }

    fn host_lock(&self, host: &str) -> Arc<tokio::sync::Mutex<()>> {
        self.hosts
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .entry(host.to_string())
            .or_default()
            .clone()
    }
}

/// ImageIO's drawing (src/native.rs) on the Mac; nothing elsewhere.
fn draw_png(bytes: &[u8]) -> Option<Vec<u8>> {
    #[cfg(target_os = "macos")]
    {
        crate::native::site_icon(bytes, EDGE)
    }
    #[cfg(not(target_os = "macos"))]
    {
        let _ = bytes;
        None
    }
}

/// Whether a missing icon kept at `at` is old enough to ask again, `now` being an ISO time.
pub fn stale(at: &str, now: &str) -> bool {
    let (a, n) = (
        ferb_store::task_search::instant_micros(at),
        ferb_store::task_search::instant_micros(now),
    );
    n - a >= RETRY_AFTER_DAYS * 86_400 * 1_000_000
}

fn answer(host: &str, png: Option<&[u8]>) -> Result<Map<String, Value>, HandlerError> {
    let icon = png.map(|p| base64::engine::general_purpose::STANDARD.encode(p));
    ok(json!({"host": host, "icon": icon}))
}

/// The icon kept for `host`, and whether it is to be asked for (nothing kept, or a missing one gone stale).
fn kept(d: &Deps, host: &str, now: &str) -> Result<(Option<Vec<u8>>, bool, bool), HandlerError> {
    let db = lock(&d.db);
    let fault = |e: ferb_store::Error| HandlerError::fault("OperationalError", e.to_string());
    let held = ferb_store::site_icons::get(db.conn(), host).map_err(fault)?;
    // APP-1196: a site the owner himself gave an address of (in a message he sent) is asked for too
    let named = ferb_store::site_icons::named_by_a_result(db.conn(), host).map_err(fault)?
        || ferb_store::site_icons::given_by_the_owner(db.conn(), host).map_err(fault)?;
    Ok(match held {
        Some(k) if k.png.is_some() => (k.png, false, named),
        Some(k) => (None, stale(&k.at, now), named),
        None => (None, true, named),
    })
}

/// `sites.icon {host}`: `{host, icon}`, `icon` the PNG in base64, or null when the site has none FERB could use or the
/// network didn't reach it now (the app keeps its lettered stand-in).
// decision: APP-1183
pub async fn sites_icon(
    d: Deps,
    icons: Arc<Icons>,
    p: Params,
) -> Result<Map<String, Value>, HandlerError> {
    let given = match p.get("host") {
        Some(Value::String(h)) => h.clone(),
        _ => return Err(ferb_error("say which site")),
    };
    let host = host_of(&given).ok_or_else(|| ferb_error("host must be a site's name"))?;
    let now = ferb_core::when::isoformat(&d.clock.now());
    let (png, ask, named) = kept(&d, &host, &now)?;
    let named = named || icons.gave(&host);
    if png.is_some() || !ask || !named {
        return answer(&host, png.as_deref());
    }
    let one = icons.host_lock(&host);
    let _held = one.lock().await;
    // another call may have fetched it meanwhile
    let (png, ask, _) = kept(&d, &host, &now)?;
    if png.is_some() || !ask {
        return answer(&host, png.as_deref());
    }
    if let Some(at) = icons
        .offline
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .get(&host)
    {
        if at.elapsed() < OFFLINE_WAIT {
            return answer(&host, None);
        }
    }
    let _slot = icons
        .at_once
        .acquire()
        .await
        .map_err(|e| HandlerError::fault("RuntimeError", e.to_string()))?;
    let fetched = tokio::time::timeout(FETCH_TIME, fetch(&host, icons.http.as_ref(), &icons.draw))
        .await
        .unwrap_or_else(|_| Fetched::Offline("the site took too long".into()));
    let at = ferb_core::when::isoformat(&d.clock.now());
    let store = |png: Option<&[u8]>, why: &str| {
        let db = lock(&d.db);
        ferb_store::site_icons::put(db.conn(), &host, png, &at, why)
            .map_err(|e| HandlerError::fault("OperationalError", e.to_string()))
    };
    match fetched {
        Fetched::Icon(png) => {
            store(Some(&png), "")?;
            answer(&host, Some(&png))
        }
        Fetched::Missing(why) => {
            store(None, &why)?;
            answer(&host, None)
        }
        Fetched::Offline(_) => {
            icons
                .offline
                .lock()
                .unwrap_or_else(|e| e.into_inner())
                .insert(host.clone(), Instant::now());
            answer(&host, None)
        }
    }
}

pub fn register(server: &Server, d: &Deps, icons: Arc<Icons>) {
    let d = d.clone();
    server.register_unary("sites.icon", move |_s: Session, p: Params| {
        Box::pin(sites_icon(d.clone(), icons.clone(), p))
            as futures_util::future::BoxFuture<'static, _>
    });
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Answers from memory, by address; anything else is a 404. Records each address asked.
    struct Fake {
        pages: HashMap<String, Result<Got, NetError>>,
        asked: Mutex<Vec<String>>,
    }

    impl Fake {
        fn new(pages: Vec<(&str, Result<Got, NetError>)>) -> Fake {
            Fake {
                pages: pages.into_iter().map(|(u, g)| (u.to_string(), g)).collect(),
                asked: Mutex::new(Vec::new()),
            }
        }
        fn asked(&self) -> Vec<String> {
            self.asked.lock().unwrap().clone()
        }
    }

    impl IconHttp for Fake {
        fn get<'a>(&'a self, url: &'a str, cap: usize) -> BoxFuture<'a, Result<Got, NetError>> {
            self.asked.lock().unwrap().push(url.to_string());
            let got = self.pages.get(url).cloned().unwrap_or(Ok(Got {
                status: 404,
                ..Got::default()
            }));
            Box::pin(async move {
                got.map(|mut g| {
                    if g.body.len() > cap {
                        g.body.truncate(cap);
                        g.cut = true;
                    }
                    g
                })
            })
        }
    }

    fn ok(body: &[u8]) -> Result<Got, NetError> {
        Ok(Got {
            status: 200,
            body: body.to_vec(),
            ..Got::default()
        })
    }

    fn moved(to: &str) -> Result<Got, NetError> {
        Ok(Got {
            status: 301,
            location: Some(to.into()),
            ..Got::default()
        })
    }

    /// A 128 × 128 picture (BMP, 24-bit), what a site's large icon could be.
    fn picture() -> Vec<u8> {
        let (w, h) = (128u32, 128u32);
        let row = (w * 3).div_ceil(4) * 4;
        let size = 54 + row * h;
        let mut b = Vec::new();
        b.extend_from_slice(b"BM");
        b.extend_from_slice(&size.to_le_bytes());
        b.extend_from_slice(&[0; 4]);
        b.extend_from_slice(&54u32.to_le_bytes());
        b.extend_from_slice(&40u32.to_le_bytes());
        b.extend_from_slice(&w.to_le_bytes());
        b.extend_from_slice(&h.to_le_bytes());
        b.extend_from_slice(&1u16.to_le_bytes());
        b.extend_from_slice(&24u16.to_le_bytes());
        b.extend_from_slice(&[0; 24]);
        for y in 0..h {
            for x in 0..w {
                b.extend_from_slice(&[(x * 2) as u8, (y * 2) as u8, 200]);
            }
            b.extend(std::iter::repeat_n(0, (row - w * 3) as usize));
        }
        b
    }

    /// A test's drawing: a picture that starts as `picture()`'s is a 3-byte "PNG".
    fn draw_fake() -> Draw {
        Arc::new(|b: &[u8]| b.starts_with(b"BM").then(|| b"png".to_vec()))
    }

    fn run<T>(f: impl std::future::Future<Output = T>) -> T {
        tokio::runtime::Builder::new_current_thread()
            .build()
            .unwrap()
            .block_on(f)
    }

    // decision: APP-1183
    #[test]
    fn only_a_site_s_name_is_fetched_and_only_on_the_internet() {
        assert_eq!(host_of(" GitHub.com. ").as_deref(), Some("github.com"));
        for bad in [
            "localhost",
            "127.0.0.1",
            "10.0.0.1",
            "[::1]",
            "::1",
            "a.com:8080",
            "a.com/x",
            "-a.com",
            "1.2.3.4",
            "",
            "a b.com",
            "exämple.com",
        ] {
            assert_eq!(host_of(bad), None, "{bad}");
        }
        for (ip, public) in [
            ("8.8.8.8", true),
            ("140.82.112.3", true),
            ("127.0.0.1", false),
            ("10.1.2.3", false),
            ("172.16.0.1", false),
            ("192.168.1.1", false),
            ("169.254.169.254", false),
            ("100.64.0.1", false),
            ("0.0.0.0", false),
            ("::1", false),
            ("fe80::1", false),
            ("fd00::1", false),
            ("::ffff:192.168.0.1", false),
            ("2606:4700::1111", true),
        ] {
            assert_eq!(is_public(ip.parse().unwrap()), public, "{ip}");
        }
    }

    // decision: APP-1183
    #[test]
    fn the_icon_a_page_declares_is_read_best_size_first_svg_left_out() {
        let html = r#"<html><head>
            <link rel="stylesheet" href="/a.css">
            <LINK REL="icon" type="image/svg+xml" href="/i.svg">
            <link rel='shortcut icon' href='/favicon-16.png' sizes='16x16'>
            <link href="/i-96.png?v=2&amp;x=1" rel="icon" sizes="96x96">
            <link rel="apple-touch-icon" href="/touch.png">
            <link rel=icon href=/i-48.png sizes=48x48>
        </head>"#;
        let found = declared(html);
        assert_eq!(
            found.iter().map(|d| d.href.as_str()).collect::<Vec<_>>(),
            [
                "/favicon-16.png",
                "/i-96.png?v=2&x=1",
                "/touch.png",
                "/i-48.png"
            ]
        );
        let best: Vec<String> = best_first(found).into_iter().map(|d| d.href).collect();
        assert_eq!(
            best,
            [
                "/i-96.png?v=2&x=1",
                "/touch.png",
                "/i-48.png",
                "/favicon-16.png"
            ]
        );
    }

    // decision: APP-1183
    #[test]
    fn a_page_s_declared_icon_else_favicon_ico() {
        let draw = draw_fake();
        let http = Fake::new(vec![
            (
                "https://a.com/",
                ok(br#"<link rel="icon" href="/static/i.bmp">"#),
            ),
            ("https://a.com/static/i.bmp", ok(&picture())),
        ]);
        assert_eq!(
            run(fetch("a.com", &http, &draw)),
            Fetched::Icon(b"png".to_vec())
        );
        assert_eq!(
            http.asked(),
            ["https://a.com/", "https://a.com/static/i.bmp"]
        );

        let http = Fake::new(vec![
            ("https://b.com/", moved("https://www.b.com/")),
            ("https://www.b.com/", ok(b"<html>no icon</html>")),
            ("https://b.com/favicon.ico", ok(&picture())),
        ]);
        assert_eq!(
            run(fetch("b.com", &http, &draw)),
            Fetched::Icon(b"png".to_vec())
        );

        // nothing usable: kept as missing; the network not there: not kept
        let http = Fake::new(vec![("https://c.com/", ok(b"<html></html>"))]);
        assert!(matches!(
            run(fetch("c.com", &http, &draw)),
            Fetched::Missing(_)
        ));
        let http = Fake::new(vec![(
            "https://d.com/",
            Err(NetError::Offline("no route".into())),
        )]);
        assert!(matches!(
            run(fetch("d.com", &http, &draw)),
            Fetched::Offline(_)
        ));
    }

    // decision: APP-1183
    #[test]
    fn never_http_never_too_many_redirects_never_too_large() {
        let draw = draw_fake();
        let http = Fake::new(vec![
            ("https://e.com/", moved("http://e.com/")),
            (
                "https://e.com/favicon.ico",
                moved("http://e.com/favicon.ico"),
            ),
        ]);
        assert!(matches!(
            run(fetch("e.com", &http, &draw)),
            Fetched::Missing(_)
        ));
        assert!(!http.asked().iter().any(|u| u.starts_with("http:")));

        let http = Fake::new(vec![
            ("https://f.com/", moved("/1")),
            ("https://f.com/1", moved("/2")),
            ("https://f.com/2", moved("/3")),
            ("https://f.com/3", moved("/4")),
            ("https://f.com/4", ok(b"")),
        ]);
        let _ = run(fetch("f.com", &http, &draw));
        assert!(
            !http.asked().contains(&"https://f.com/4".to_string()),
            "at most {REDIRECTS} redirects"
        );

        let mut big = picture();
        big.resize(ICON_BYTES + 1, 0);
        let http = Fake::new(vec![("https://g.com/favicon.ico", ok(&big))]);
        assert_eq!(
            run(fetch("g.com", &http, &draw)),
            Fetched::Missing("an icon too large".into())
        );
    }

    /// ImageIO draws a large icon down to EDGE px as a PNG.
    // decision: APP-1183
    #[cfg(target_os = "macos")]
    #[test]
    fn a_large_icon_is_drawn_down_to_sixty_four_pixels_as_png() {
        let png = crate::native::site_icon(&picture(), EDGE).expect("a picture");
        assert_eq!(&png[..8], b"\x89PNG\r\n\x1a\n");
        let width = u32::from_be_bytes(png[16..20].try_into().unwrap());
        let height = u32::from_be_bytes(png[20..24].try_into().unwrap());
        assert_eq!((width, height), (EDGE, EDGE));
        assert!(crate::native::site_icon(b"<html>not a picture</html>", EDGE).is_none());
    }

    // decision: APP-1183
    #[test]
    fn a_missing_icon_is_asked_again_after_a_week() {
        assert!(!stale(
            "2026-12-01T10:00:00+00:00",
            "2026-12-07T10:00:00+00:00"
        ));
        assert!(stale(
            "2026-12-01T10:00:00+00:00",
            "2026-12-08T10:00:00+00:00"
        ));
    }
}
