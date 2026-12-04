//! APP-1197: what the owner gave with a message, as facts beside its words (`given` on the `ack` frame and in the
//! message entry's body): each file (what it is, its size), each paste and each web address in his own words (where
//! it is in the stored text). Structure only: a file's kind is its extension's, a paste is what the composer's own
//! brackets held, an address is an `http(s)://` run. Nothing here reads a file's content or judges his words.

use serde_json::{json, Map, Value};

/// What a file is, from its name (its extension) or its being a folder: `folder`, `picture`, `video`, `audio`,
/// `document`. The table `phone.things` reads by (ferb-daemon phone/find.rs), with sound added.
pub fn is_of(name: &str, dir: bool) -> &'static str {
    if dir {
        return "folder";
    }
    match ext_of(name).as_str() {
        "jpg" | "jpeg" | "png" | "heic" | "heif" | "gif" | "webp" | "tif" | "tiff" | "bmp" => {
            "picture"
        }
        "mov" | "mp4" | "m4v" | "avi" | "mkv" | "webm" => "video",
        "mp3" | "m4a" | "wav" | "aac" | "aif" | "aiff" | "flac" | "ogg" | "opus" | "caf" => "audio",
        _ => "document",
    }
}

/// A name's extension, lower case, without the dot; "" when it has none (a leading dot is not one).
pub fn ext_of(name: &str) -> String {
    match name.rsplit_once('.') {
        Some((stem, ext)) if !stem.is_empty() && !ext.is_empty() && !ext.contains('/') => {
            ext.to_ascii_lowercase()
        }
        _ => String::new(),
    }
}

fn name_of(path: &str) -> &str {
    path.trim_end_matches('/')
        .rsplit('/')
        .next()
        .unwrap_or(path)
}

/// One file's facts as the file system gives them now: its metadata only, never its content. A folder's `children`
/// is how many entries it holds directly. A path that isn't absolute is not looked at.
pub fn file(path: &str) -> Value {
    let name = name_of(path);
    let mut m = Map::new();
    m.insert("kind".into(), json!("file"));
    m.insert("path".into(), json!(path));
    m.insert("name".into(), json!(name));
    let meta = path
        .starts_with('/')
        .then(|| std::fs::metadata(path))
        .and_then(Result::ok);
    let dir = meta.as_ref().is_some_and(std::fs::Metadata::is_dir);
    m.insert("is".into(), json!(is_of(name, dir)));
    m.insert(
        "ext".into(),
        json!(if dir { String::new() } else { ext_of(name) }),
    );
    match meta {
        Some(_) if dir => {
            if let Ok(entries) = std::fs::read_dir(path) {
                m.insert("children".into(), json!(entries.count()));
            }
        }
        Some(meta) => {
            m.insert("size".into(), json!(meta.len()));
        }
        None if path.starts_with('/') => {
            m.insert("gone".into(), json!(true));
        }
        None => {}
    }
    Value::Object(m)
}

/// A byte offset of `text` as a UTF-16 offset (what the Mac's and the phones' text views count in).
pub fn utf16(text: &str, byte: usize) -> usize {
    let mut at = byte.min(text.len());
    while !text.is_char_boundary(at) {
        at -= 1;
    }
    text[..at].encode_utf16().count()
}

/// The site an `http(s)://` address names: its host, lower case, without sign-in words or a port. None when it has
/// no dot (not a site's name).
pub fn site_of(url: &str) -> Option<String> {
    let rest = url.split_once("://")?.1;
    let authority = rest.split(['/', '?', '#']).next().unwrap_or("");
    let host = authority.rsplit('@').next().unwrap_or("");
    let host = match host.rsplit_once(':') {
        Some((h, port)) if !port.is_empty() && port.bytes().all(|b| b.is_ascii_digit()) => h,
        _ => host,
    };
    let host = host.trim_end_matches('.').to_lowercase();
    (host.contains('.') && !host.starts_with('.') && !host.contains(char::is_whitespace))
        .then_some(host)
}

/// The web addresses standing in `text` outside its pastes: (start, end, address), byte offsets, in order. An address
/// starts at `http://` or `https://` not joined to a word before it, runs to the next white space or quote, and
/// leaves out the sentence's own closing marks.
pub fn links(text: &str, pastes: &[(usize, usize)]) -> Vec<(usize, usize, String)> {
    let lower = text.to_ascii_lowercase();
    let mut out = Vec::new();
    let mut from = 0;
    while let Some(i) = lower[from..].find("http") {
        let start = from + i;
        let rest = &lower[start..];
        let scheme = if rest.starts_with("https://") {
            8
        } else if rest.starts_with("http://") {
            7
        } else {
            from = start + 4;
            continue;
        };
        let joined = text[..start]
            .chars()
            .next_back()
            .is_some_and(char::is_alphanumeric);
        let run = text[start..]
            .find(|c: char| {
                c.is_whitespace() || matches!(c, '"' | '<' | '>' | '\u{201c}' | '\u{201d}')
            })
            .unwrap_or(text.len() - start);
        let mut end = start + run;
        // the sentence's own marks after it, and a bracket that closes one opened before the address
        while end > start + scheme {
            let last = text[start..end].chars().next_back().unwrap_or(' ');
            let closes = |open: char, close: char| {
                last == close
                    && text[start..end].matches(close).count()
                        > text[start..end].matches(open).count()
            };
            if matches!(last, '.' | ',' | ';' | ':' | '!' | '?' | '\'' | '\u{2019}')
                || closes('(', ')')
                || closes('[', ']')
                || closes('{', '}')
            {
                end -= last.len_utf8();
            } else {
                break;
            }
        }
        from = start + run.max(scheme);
        let inside = pastes.iter().any(|(a, b)| start < *b && end > *a);
        if joined || inside || end <= start + scheme {
            continue;
        }
        out.push((start, end, text[start..end].to_string()));
    }
    out
}

/// The `given` list of a message: its files (as [`file`] made them, in the order attached), then its pastes and the
/// addresses in his own words by where they stand. `text` is the message as stored; `pastes` its byte ranges
/// (ferb-sanitize `mark_with_pastes`); the items' `start` and `end` are UTF-16 offsets into `text`, end exclusive.
pub fn given(text: &str, pastes: &[(usize, usize)], files: Vec<Value>) -> Vec<Value> {
    let mut placed: Vec<(usize, Value)> = Vec::new();
    for (a, b) in pastes {
        let (a, b) = ((*a).min(text.len()), (*b).min(text.len()));
        if a >= b || !text.is_char_boundary(a) || !text.is_char_boundary(b) {
            continue;
        }
        let lines = text[a..b].matches('\n').count() + 1;
        placed.push((
            a,
            json!({"kind": "paste", "start": utf16(text, a), "end": utf16(text, b), "lines": lines}),
        ));
    }
    for (a, b, url) in links(text, pastes) {
        let mut m = Map::new();
        m.insert("kind".into(), json!("link"));
        m.insert("start".into(), json!(utf16(text, a)));
        m.insert("end".into(), json!(utf16(text, b)));
        if let Some(site) = site_of(&url) {
            m.insert("site".into(), json!(site));
        }
        m.insert("url".into(), json!(url));
        placed.push((a, Value::Object(m)));
    }
    placed.sort_by_key(|(a, _)| *a);
    files
        .into_iter()
        .chain(placed.into_iter().map(|(_, v)| v))
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    // decision: APP-1197
    #[test]
    fn a_message_s_pastes_and_addresses_are_ranges_of_its_text_in_utf16() {
        let text = "caf\u{e9} \u{1f600} see https://Lanternkitchen.example/menus/autumn?x=1). and\npasted https://in.paste.example/x here";
        let paste = (text.find("pasted").unwrap(), text.len());
        let g = given(text, &[paste], vec![]);
        assert_eq!(g.len(), 2, "{g:?}");
        // "café 😀 see " is 4 + 1 + 2 + 1 + 4 = 12 UTF-16 units; the closing bracket and the full stop are not the address's
        assert_eq!(
            g[0],
            json!({"kind": "link", "start": 12, "end": 59, "site": "lanternkitchen.example",
                   "url": "https://Lanternkitchen.example/menus/autumn?x=1"})
        );
        assert_eq!(g[1]["kind"], "paste");
        assert_eq!(g[1]["lines"], 1);
        assert_eq!(g[1]["end"], text.encode_utf16().count());
        // an address inside a paste is the paste's, never a link of his words
        assert!(g.iter().all(|i| i["url"] != "https://in.paste.example/x"));
    }

    // decision: APP-1197
    #[test]
    fn an_address_keeps_its_own_brackets_and_a_word_joined_to_http_is_not_one() {
        let l = links(
            "(https://w.example/a_(b)) xhttps://no.example https://",
            &[],
        );
        assert_eq!(l.len(), 1, "{l:?}");
        assert_eq!(l[0].2, "https://w.example/a_(b)");
        assert_eq!(
            site_of("https://sam:pw@Docs.Example.com:8443/x"),
            Some("docs.example.com".into())
        );
        assert_eq!(site_of("http://localhost/x"), None);
    }

    // decision: APP-1197
    #[test]
    fn a_file_is_its_kind_and_size_a_folder_its_count_and_a_missing_one_says_so() {
        let dir = std::env::temp_dir().join(format!("ferb-given-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(dir.join("Invoices")).unwrap();
        std::fs::write(dir.join("Invoices/a.pdf"), b"12345").unwrap();
        std::fs::write(dir.join("Invoices/b.pdf"), b"1").unwrap();
        std::fs::write(dir.join("site visit.MOV"), b"1234567").unwrap();
        let p = |n: &str| dir.join(n).to_str().unwrap().to_string();
        assert_eq!(
            file(&p("site visit.MOV")),
            json!({"kind": "file", "path": p("site visit.MOV"), "name": "site visit.MOV", "is": "video",
                   "ext": "mov", "size": 7})
        );
        let folder = file(&p("Invoices"));
        assert_eq!(
            (&folder["is"], &folder["children"], &folder["ext"]),
            (&json!("folder"), &json!(2), &json!(""))
        );
        assert!(folder.get("size").is_none());
        let gone = file(&p("lease.pdf"));
        assert_eq!(
            (&gone["is"], &gone["gone"]),
            (&json!("document"), &json!(true))
        );
        assert_eq!(is_of("voice memo.m4a", false), "audio");
        assert_eq!(ext_of(".zshrc"), "");
        let _ = std::fs::remove_dir_all(&dir);
    }
}
