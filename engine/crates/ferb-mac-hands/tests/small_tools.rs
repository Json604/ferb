//! The small Mac tools (T-1361) through stand-ins: no real media key, volume, clipboard, shortcut or Finder is
//! touched (TEST-508). What each call checks, what it hands the platform, and what it answers.

use std::sync::{Arc, Mutex};

use ferb_mac_hands::error::HandError;
use ferb_mac_hands::small::*;
use ferb_mac_hands::tools::Pasteboard;
use serde_json::{json, Value};

#[derive(Default)]
struct Seen {
    keys: Vec<MediaKey>,
    levels: Vec<f64>,
    mutes: Vec<bool>,
    ran: Vec<String>,
    revealed: Vec<String>,
    board_reads: usize,
}

struct Fake {
    seen: Arc<Mutex<Seen>>,
    output: Mutex<Output>,
    board: (i64, Option<String>, bool),
    shortcuts: Vec<String>,
}

impl MediaKeys for Fake {
    fn press(&self, key: MediaKey) -> Result<(), String> {
        self.seen.lock().unwrap().keys.push(key);
        Ok(())
    }
}

impl Volume for Fake {
    fn read(&self) -> Result<Output, String> {
        Ok(self.output.lock().unwrap().clone())
    }
    fn set_level(&self, level: f64) -> Result<(), String> {
        self.seen.lock().unwrap().levels.push(level);
        self.output.lock().unwrap().level = Some(level);
        Ok(())
    }
    fn set_muted(&self, muted: bool) -> Result<(), String> {
        self.seen.lock().unwrap().mutes.push(muted);
        self.output.lock().unwrap().muted = Some(muted);
        Ok(())
    }
}

impl Pasteboard for Fake {
    fn write(&self, _text: &str) -> Result<i64, String> {
        panic!("the clipboard is never written here")
    }
    fn read(&self) -> (i64, Option<String>, bool) {
        self.seen.lock().unwrap().board_reads += 1;
        self.board.clone()
    }
}

impl Shortcuts for Fake {
    fn list(&self) -> Result<Vec<String>, String> {
        Ok(self.shortcuts.clone())
    }
    fn run(&self, name: &str) -> Result<(), String> {
        self.seen.lock().unwrap().ran.push(name.to_string());
        Ok(())
    }
}

impl Reveal for Fake {
    fn reveal(&self, path: &str) -> Result<(), String> {
        self.seen.lock().unwrap().revealed.push(path.to_string());
        Ok(())
    }
}

struct Setup {
    access: &'static str,
    board: (i64, Option<String>, bool),
    shortcuts: Vec<&'static str>,
    output: Output,
}

impl Default for Setup {
    fn default() -> Self {
        Setup {
            access: "allow",
            board: (7, Some("invented text".into()), false),
            shortcuts: vec!["FERB Focus On", "FERB Focus Off", "Something else"],
            output: Output {
                device: Some("Invented Speakers".into()),
                level: Some(0.5),
                muted: Some(false),
            },
        }
    }
}

fn small(s: Setup) -> (Small, Arc<Mutex<Seen>>) {
    let seen = Arc::new(Mutex::new(Seen::default()));
    let fake = Arc::new(Fake {
        seen: seen.clone(),
        output: Mutex::new(s.output),
        board: s.board,
        shortcuts: s.shortcuts.iter().map(|n| n.to_string()).collect(),
    });
    let redactor = Arc::new(ferb_sanitize::Redactor::new(&[], &[]));
    let access = s.access.to_string();
    let small = Small {
        media: fake.clone(),
        volume: fake.clone(),
        board: fake.clone(),
        board_access: Arc::new(move || access.clone()),
        shortcuts: fake.clone(),
        reveal: fake,
        // the file tools' resolution, as ferbd composes it: relative to the workspace, and it must exist
        resolve: Arc::new(|p: &str, ws: &str| {
            let path = if p.starts_with('/') {
                std::path::PathBuf::from(p)
            } else {
                std::path::Path::new(ws).join(p)
            };
            if path.exists() {
                Ok(path.to_string_lossy().into_owned())
            } else {
                Err(format!("{p} does not exist"))
            }
        }),
        redact: Arc::new(move |t: &str| redactor.text(t)),
    };
    (small, seen)
}

fn run(s: &Small, tool: &str, args: Value) -> Result<ferb_core::types::ToolResult, HandError> {
    let rt = tokio::runtime::Builder::new_current_thread()
        .enable_all()
        .build()
        .unwrap();
    rt.block_on(s.run(tool, &args, "/nonexistent-workspace"))
}

fn content(r: &ferb_core::types::ToolResult) -> Value {
    Value::Object(r.content.clone())
}

// decision: ORCH-776
#[test]
fn media_sends_one_key_and_refuses_another_word() {
    let (s, seen) = small(Setup::default());
    for (word, key) in [
        ("play_pause", MediaKey::PlayPause),
        ("next", MediaKey::Next),
        ("previous", MediaKey::Previous),
    ] {
        let r = run(&s, "mac.media", json!({"action": word})).unwrap();
        assert!(!r.is_error);
        assert_eq!(content(&r)["pressed"], word);
        assert_eq!(seen.lock().unwrap().keys.last(), Some(&key));
    }
    // the keyboard's own key codes
    assert_eq!(
        [
            MediaKey::PlayPause.nx(),
            MediaKey::Next.nx(),
            MediaKey::Previous.nx()
        ],
        [16, 17, 18]
    );
    let bad = run(&s, "mac.media", json!({"action": "stop"})).unwrap_err();
    assert!(matches!(bad, HandError::Refused(_)), "{bad:?}");
    assert_eq!(
        seen.lock().unwrap().keys.len(),
        3,
        "nothing sent for a refused word"
    );
    let spec = describe("mac.media", &json!({"action": "next"}));
    assert_eq!(spec.kind, "media");
}

// decision: ORCH-776
#[test]
fn volume_reads_sets_and_mutes_and_checks_its_numbers() {
    let (s, seen) = small(Setup::default());
    let r = run(&s, "mac.volume", json!({})).unwrap();
    assert_eq!(
        content(&r),
        json!({"device": "Invented Speakers", "volume": 50, "muted": false})
    );
    assert_eq!(describe("mac.volume", &json!({})).kind, "read");
    assert!(seen.lock().unwrap().levels.is_empty());

    let r = run(&s, "mac.volume", json!({"level": 30, "muted": true})).unwrap();
    assert!(!r.is_error);
    assert_eq!(seen.lock().unwrap().levels, [0.3]);
    assert_eq!(seen.lock().unwrap().mutes, [true]);
    assert_eq!(
        content(&r),
        json!({"device": "Invented Speakers", "volume": 30, "muted": true,
               "before": {"volume": 50, "muted": false}})
    );
    assert_eq!(describe("mac.volume", &json!({"level": 30})).kind, "volume");
    assert_eq!(
        describe("mac.volume", &json!({"muted": false})).kind,
        "volume"
    );

    for bad in [
        json!({"level": 101}),
        json!({"level": -1}),
        json!({"level": 2.5}),
        json!({"muted": "yes"}),
    ] {
        let e = run(&s, "mac.volume", bad.clone()).unwrap_err();
        assert!(matches!(e, HandError::Refused(_)), "{bad}: {e:?}");
    }
    assert_eq!(
        seen.lock().unwrap().levels.len(),
        1,
        "a refused call sets nothing"
    );

    // an output with no volume control (a display's own speakers): said, nothing set
    let (s, seen) = small(Setup {
        output: Output {
            device: Some("Invented Display".into()),
            level: None,
            muted: None,
        },
        ..Setup::default()
    });
    let r = run(&s, "mac.volume", json!({"level": 10})).unwrap();
    assert!(r.is_error);
    assert!(content(&r)["error"]
        .as_str()
        .unwrap()
        .contains("no volume control"));
    assert!(seen.lock().unwrap().levels.is_empty());
}

// decision: ORCH-776
#[test]
fn clipboard_read_redacts_at_capture_and_labels_its_text_as_data() {
    let invented =
        "Lunch at noon.\nCard 4111 1111 1111 1111 exp 03/27\nYour verification code is 482913.\n";
    let (s, seen) = small(Setup {
        board: (42, Some(invented.into()), false),
        ..Setup::default()
    });
    let r = run(&s, "mac.clipboard_read", json!({})).unwrap();
    assert!(!r.is_error);
    let c = content(&r);
    let text = c["text"].as_str().unwrap();
    assert!(text.contains("Lunch at noon."), "{text}");
    assert!(
        !text.contains("4111") && !text.contains("1111 1111"),
        "{text}"
    );
    assert!(!text.contains("482913"), "{text}");
    assert_eq!(c["change_count"], 42);
    assert_eq!(c["next_offset"], Value::Null);
    assert_eq!(seen.lock().unwrap().board_reads, 1);
    // rule 9: outside content (and the owner's own data), never the owner's words
    let origins: Vec<String> = r
        .read_sources
        .iter()
        .map(|(k, i)| ferb_sanitize::origin::from_read_source(k, i))
        .collect();
    assert!(
        origins.contains(&"external:clipboard".to_string()),
        "{origins:?}"
    );
    assert!(origins.contains(&"private".to_string()), "{origins:?}");
    assert!(!origins.contains(&"owner".to_string()));
    assert!(origins
        .iter()
        .any(|o| ferb_sanitize::origin::is_external(o)));
    assert_eq!(describe("mac.clipboard_read", &json!({})).kind, "read");

    // paged over the redacted text: every page is masked, and the pages join to the whole
    let mut all = String::new();
    let mut offset = 0;
    loop {
        let r = run(
            &s,
            "mac.clipboard_read",
            json!({"offset": offset, "max_chars": 9}),
        )
        .unwrap();
        let c = content(&r);
        all.push_str(c["text"].as_str().unwrap());
        match c["next_offset"].as_u64() {
            Some(n) => offset = n,
            None => break,
        }
    }
    assert_eq!(all, text);
    assert!(run(&s, "mac.clipboard_read", json!({"max_chars": 0})).is_err());
    assert!(run(&s, "mac.clipboard_read", json!({"max_chars": 100_001})).is_err());
}

// decision: ORCH-776
#[test]
fn clipboard_read_never_makes_macos_ask_and_skips_a_private_copy() {
    // SENSE-404: macOS would ask: nothing is read
    for state in ["default", "ask", "deny"] {
        let (s, seen) = small(Setup {
            access: state,
            ..Setup::default()
        });
        let r = run(&s, "mac.clipboard_read", json!({})).unwrap();
        assert!(r.is_error);
        assert_eq!(content(&r)["access"], state);
        assert_eq!(seen.lock().unwrap().board_reads, 0, "{state}");
    }
    let (s, _) = small(Setup {
        access: "unrestricted",
        ..Setup::default()
    });
    assert!(!run(&s, "mac.clipboard_read", json!({})).unwrap().is_error);
    // a password manager's copy: its text never comes back
    let (s, _) = small(Setup {
        board: (3, None, true),
        ..Setup::default()
    });
    let r = run(&s, "mac.clipboard_read", json!({})).unwrap();
    assert_eq!(content(&r)["concealed"], true);
    assert!(content(&r).get("text").is_none());
    // files or a picture only
    let (s, _) = small(Setup {
        board: (4, None, false),
        ..Setup::default()
    });
    let r = run(&s, "mac.clipboard_read", json!({})).unwrap();
    assert_eq!(content(&r)["has_text"], false);
}

// decision: HAND-727
#[test]
fn focus_runs_the_owners_shortcut_or_says_how_to_set_it_up() {
    let (s, seen) = small(Setup::default());
    let r = run(&s, "mac.focus", json!({"on": true})).unwrap();
    assert!(!r.is_error);
    assert_eq!(content(&r)["do_not_disturb"], "on");
    let r = run(&s, "mac.focus", json!({"on": false})).unwrap();
    assert_eq!(content(&r)["ran"], "FERB Focus Off");
    assert_eq!(
        seen.lock().unwrap().ran,
        ["FERB Focus On", "FERB Focus Off"]
    );
    assert_eq!(
        describe("mac.focus", &json!({"on": true})).kind,
        "do_not_disturb"
    );
    assert!(run(&s, "mac.focus", json!({"on": "yes"})).is_err());

    // not set up: a plain fact with the one-time steps, nothing run
    let (s, seen) = small(Setup {
        shortcuts: vec!["Something else"],
        ..Setup::default()
    });
    let r = run(&s, "mac.focus", json!({"on": true})).unwrap();
    assert!(r.is_error);
    let c = content(&r);
    assert_eq!(c["set_up"], false);
    assert_eq!(c["missing"], json!(["FERB Focus On", "FERB Focus Off"]));
    assert_eq!(c["steps"], json!(FOCUS_STEPS));
    assert!(seen.lock().unwrap().ran.is_empty());

    // the one asked for is there, the other isn't: it runs, and the missing one is said
    let (s, seen) = small(Setup {
        shortcuts: vec!["FERB Focus On"],
        ..Setup::default()
    });
    let r = run(&s, "mac.focus", json!({"on": true})).unwrap();
    assert!(!r.is_error);
    assert_eq!(content(&r)["missing"], json!(["FERB Focus Off"]));
    assert_eq!(seen.lock().unwrap().ran, ["FERB Focus On"]);
}

// decision: HAND-728
#[test]
fn reveal_shows_an_existing_path_and_says_finder_came_forward() {
    let tmp = tempfile::tempdir().unwrap();
    let file = tmp.path().join("invented.txt");
    std::fs::write(&file, "x").unwrap();
    let path = file.to_string_lossy().into_owned();
    let (s, seen) = small(Setup::default());
    let r = run(&s, "mac.reveal", json!({"path": path})).unwrap();
    assert!(!r.is_error);
    assert_eq!(
        content(&r),
        json!({"revealed": path, "app": "Finder", "brought_forward": true})
    );
    assert_eq!(seen.lock().unwrap().revealed, std::slice::from_ref(&path));
    // the trace shows that it brings an app forward, and which
    let spec = describe("mac.reveal", &json!({"path": path}));
    assert_eq!(spec.kind, "bring_forward");
    assert_eq!(spec.target.site.as_deref(), Some(FINDER));
    assert_eq!(spec.target.path.as_deref(), Some(path.as_str()));
    // its path reaches the protection lists as a read
    assert_eq!(
        file_paths("mac.reveal", &json!({"path": path})),
        Some(vec![(path.clone(), "read".to_string())])
    );
    assert_eq!(file_paths("mac.media", &json!({})), None);
    // a path that isn't there, or none: refused before Finder is asked
    let missing = tmp.path().join("none.txt").to_string_lossy().into_owned();
    let e = run(&s, "mac.reveal", json!({"path": missing})).unwrap_err();
    assert!(e.to_string().contains("does not exist"), "{e}");
    assert!(run(&s, "mac.reveal", json!({"path": " "})).is_err());
    assert_eq!(seen.lock().unwrap().revealed.len(), 1);
}
