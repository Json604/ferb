//! What FERB offers to do about a line that says something is blocked or failed (APP-1165, the owner's rule of
//! 2026-12-03: "if possible soliution should be shown or presented directly"): one structured `fix` beside the line's
//! words, made by code from facts code has, never from a model's words. A client draws it as one button (two when it
//! also offers Try again); FERB.app does it, a phone does what is safe from a phone and asks the Mac to open the rest
//! (`setup.open_place`, PHN-117). Pure data: this is a client contract (ENG-8): fields are added, never renamed.
//!
//! A fix never answers a confirmation, never lifts a stop by itself and never changes what a gateway question asks: it
//! is an offer the owner presses.

use serde::{Deserialize, Serialize};
use serde_json::{Map, Value};

/// What a fix's button does. A client that doesn't know a kind draws nothing for it.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum FixKind {
    /// Send the request again (`chat.send` with the message's own words, as a typed one).
    Retry,
    /// Open a System Settings pane on the Mac (`pane`, one of [`PANES`]; `url` is where it opens).
    OpenPane,
    /// Sign FERB in to an AI service again (`runtime`: Claude through `runtimes.sign_in`, Codex through FERB.app's
    /// ChatGPT sign-in).
    SignIn,
    /// Use another signed-in service for the role that failed (`runtimes.use`), then send the request again: one
    /// button per `choices` (ORCH-315: never by itself).
    UseRuntimeAndContinue,
    /// Enter an API key for a provider (`runtime`), in Settings → AI.
    AddKey,
    /// Open FERB's own Settings at a tab (and page).
    OpenFerbSettings,
    /// Open a browser profile at FERB's extension (`setup.browser_open`), or pair it (`pair`, `setup.browser_pair`).
    OpenExtension,
    /// Restart FERB's background service (FERB.app's Restart FERB).
    RestartFerb,
    /// Unlock the phone towards the Mac (a phone's own).
    Unlock,
    /// Pair this phone again (a phone's own).
    PairAgain,
    /// Offer the choices instead of "Could you ask again?": each sends its words as the owner's next message.
    Choose,
}

impl FixKind {
    pub fn as_str(self) -> &'static str {
        match self {
            FixKind::Retry => "retry",
            FixKind::OpenPane => "open_pane",
            FixKind::SignIn => "sign_in",
            FixKind::UseRuntimeAndContinue => "use_runtime_and_continue",
            FixKind::AddKey => "add_key",
            FixKind::OpenFerbSettings => "open_ferb_settings",
            FixKind::OpenExtension => "open_extension",
            FixKind::RestartFerb => "restart_ferb",
            FixKind::Unlock => "unlock",
            FixKind::PairAgain => "pair_again",
            FixKind::Choose => "choose",
        }
    }
}

fn no(b: &bool) -> bool {
    !*b
}

/// One fix: its kind, the button's words and what the kind needs. Absent members are left out of the JSON.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Fix {
    pub kind: FixKind,
    /// The button's words (FERB's own, the same on every client). For `use_runtime_and_continue` and `choose`, the
    /// first choice's; each choice's are in `labels`.
    pub label: String,
    /// Also offer Try again (send the request again) beside the fix, for after it is done.
    #[serde(default, skip_serializing_if = "no")]
    pub retry: bool,
    /// open_pane: which pane ([`PANES`]).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub pane: Option<String>,
    /// open_pane: where it opens (a `x-apple.systempreferences:` address code made from `pane`).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub url: Option<String>,
    /// open_pane `automation`: the app it is for (its bundle id), when known.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub app: Option<String>,
    /// sign_in, add_key: the service; use_runtime_and_continue: the one that failed.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub runtime: Option<String>,
    /// use_runtime_and_continue: the role that failed (`orchestrator`, `worker`, `checker`).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub role: Option<String>,
    /// use_runtime_and_continue: the other signed-in services; choose: the words each choice sends.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub choices: Vec<String>,
    /// Each choice's button words, in the order of `choices`.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub labels: Vec<String>,
    /// open_ferb_settings: FERB's Settings tab (`ai`, `permissions`, `browsers`, …) and the page in it.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub tab: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub page: Option<String>,
    /// open_extension: the browser and its profile folder.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub browser: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub folder: Option<String>,
    /// open_extension: the profile needs pairing (`setup.browser_pair`) rather than opening.
    #[serde(default, skip_serializing_if = "no")]
    pub pair: bool,
}

impl Fix {
    fn new(kind: FixKind, label: impl Into<String>) -> Fix {
        Fix {
            kind,
            label: label.into(),
            retry: false,
            pane: None,
            url: None,
            app: None,
            runtime: None,
            role: None,
            choices: Vec::new(),
            labels: Vec::new(),
            tab: None,
            page: None,
            browser: None,
            folder: None,
            pair: false,
        }
    }

    /// The same fix, also offering Try again.
    pub fn and_retry(mut self) -> Fix {
        if self.kind != FixKind::Retry {
            self.retry = true;
        }
        self
    }

    /// As JSON, for a frame, an event or an entry's body.
    pub fn to_value(&self) -> Value {
        serde_json::to_value(self).unwrap_or(Value::Null)
    }

    /// A fix read back from JSON (None when it isn't one this build knows).
    pub fn read(v: &Value) -> Option<Fix> {
        serde_json::from_value(v.clone()).ok()
    }
}

/// The words of Try again, the button every client draws for [`FixKind::Retry`] and beside a fix with `retry`.
pub const TRY_AGAIN: &str = "Try Again";

/// Send the request again.
pub fn retry() -> Fix {
    Fix::new(FixKind::Retry, TRY_AGAIN)
}

/// The System Settings panes a fix opens: FERB's id, the pane's own name (the button's words) and its address.
/// The privacy rows are `ferb-mac-hands` permissions' PANES (the same ids, the same addresses).
pub const PANES: [(&str, &str, &str); 14] = [
    (
        "accessibility",
        "Accessibility",
        "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility",
    ),
    (
        "screen_recording",
        "Screen Recording",
        "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_ScreenCapture",
    ),
    (
        "input_monitoring",
        "Input Monitoring",
        "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_ListenEvent",
    ),
    (
        "full_disk_access",
        "Full Disk Access",
        "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles",
    ),
    (
        "automation",
        "Automation",
        "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Automation",
    ),
    (
        "microphone",
        "Microphone",
        "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Microphone",
    ),
    (
        "speech_recognition",
        "Speech Recognition",
        "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_SpeechRecognition",
    ),
    (
        "clipboard",
        "Paste from Other Apps",
        "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Pasteboard",
    ),
    (
        "camera",
        "Camera",
        "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Camera",
    ),
    (
        "location",
        "Location Services",
        "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_LocationServices",
    ),
    (
        "login_items",
        "Login Items",
        "x-apple.systempreferences:com.apple.LoginItems-Settings.extension",
    ),
    (
        "notifications",
        "Notifications",
        "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=com.ferb.FERB",
    ),
    (
        "lock_screen",
        "Lock Screen",
        "x-apple.systempreferences:com.apple.Lock-Screen-Settings.extension",
    ),
    (
        "dictation",
        "Dictation",
        "x-apple.systempreferences:com.apple.Keyboard-Settings.extension",
    ),
];

/// A pane's address (None for an id FERB doesn't know: nothing else is ever opened).
pub fn pane_url(pane: &str) -> Option<&'static str> {
    PANES.iter().find(|p| p.0 == pane).map(|p| p.2)
}

/// A pane's own name.
pub fn pane_name(pane: &str) -> Option<&'static str> {
    PANES.iter().find(|p| p.0 == pane).map(|p| p.1)
}

/// Open one of [`PANES`] (None for an unknown id). A permission's pane says what it allows; the others say where
/// they open.
pub fn open_pane(pane: &str) -> Option<Fix> {
    let (url, name) = (pane_url(pane)?, pane_name(pane)?);
    let label = match pane {
        "login_items" => "Open Login Items…".to_string(),
        "notifications" => "Turn On Notifications…".to_string(),
        "lock_screen" => "Open Lock Screen Settings…".to_string(),
        "dictation" => "Open Dictation Settings…".to_string(),
        _ => format!("Allow {name}…"),
    };
    let mut fix = Fix::new(FixKind::OpenPane, label);
    fix.pane = Some(pane.to_string());
    fix.url = Some(url.to_string());
    Some(fix)
}

/// How the owner knows each AI service on a button (ferb-worker's `label`, capitalised where it starts a phrase).
pub fn service_name(runtime: &str) -> String {
    match runtime {
        "codex" => "Codex",
        "claude" => "Claude",
        "anthropic" => "the Anthropic API",
        "openai" => "the OpenAI API",
        "google" => "the Google API",
        "agy" => "Antigravity",
        other => other,
    }
    .to_string()
}

/// A provider whose key FERB keeps, by its name on a button.
fn key_name(runtime: &str) -> Option<&'static str> {
    match runtime {
        "anthropic" => Some("Anthropic"),
        "openai" => Some("OpenAI"),
        "google" => Some("Google"),
        _ => None,
    }
}

/// Sign in to `runtime` again (Claude, or ChatGPT for Codex); a key-based provider gets [`add_key`]; any other
/// service is chosen in Settings → AI.
pub fn sign_in(runtime: &str) -> Fix {
    let label = match runtime {
        "claude" => "Sign In to Claude",
        "codex" => "Sign In to ChatGPT",
        _ if key_name(runtime).is_some() => return add_key(runtime, true),
        _ => return open_ferb_settings("ai", None),
    };
    let mut fix = Fix::new(FixKind::SignIn, label);
    fix.runtime = Some(runtime.to_string());
    fix
}

/// Enter a key for `runtime` in Settings → AI: `refused` when the saved one was refused (Replace), else none is
/// saved (Add).
pub fn add_key(runtime: &str, refused: bool) -> Fix {
    let name = key_name(runtime)
        .map(str::to_string)
        .unwrap_or_else(|| service_name(runtime));
    let label = if refused {
        format!("Replace {name} Key…")
    } else {
        format!("Add {name} Key…")
    };
    let mut fix = Fix::new(FixKind::AddKey, label);
    fix.runtime = Some(runtime.to_string());
    fix.tab = Some("ai".into());
    fix
}

/// Use another signed-in service for `role` (one button per choice), then send the request again. None without
/// choices.
pub fn use_runtime_and_continue(runtime: &str, role: &str, choices: &[String]) -> Option<Fix> {
    let labels: Vec<String> = choices
        .iter()
        .map(|c| format!("Use {}", service_name(c)))
        .collect();
    let mut fix = Fix::new(FixKind::UseRuntimeAndContinue, labels.first()?.clone());
    fix.runtime = Some(runtime.to_string());
    fix.role = Some(role.to_string());
    fix.choices = choices.to_vec();
    fix.labels = labels;
    Some(fix)
}

/// The tabs of FERB.app's Settings a fix may open (FERB.app's `SettingsTab`).
pub const SETTINGS_TABS: [&str; 10] = [
    "in_place",
    "general",
    "notch",
    "sound",
    "ai",
    "browsers",
    "permissions",
    "phone",
    "data",
    "about",
];

/// What `setup.open_place` asks FERB.app to open (its bus event's data), from a phone's names: one of [`PANES`]
/// (`pane`, with its address), else a tab of FERB's Settings (`tab`, `page`). Only names FERB knows; never an
/// address. Err: the words the phone is told.
pub fn place(pane: &str, tab: &str, page: &str) -> Result<Map<String, Value>, &'static str> {
    let mut m = Map::new();
    if !pane.is_empty() {
        let url = pane_url(pane).ok_or("FERB doesn't know that settings pane")?;
        m.insert("place".into(), "pane".into());
        m.insert("pane".into(), pane.into());
        m.insert("url".into(), url.into());
    } else if SETTINGS_TABS.contains(&tab) {
        m.insert("place".into(), "settings".into());
        m.insert("tab".into(), tab.into());
        if !page.is_empty() {
            m.insert("page".into(), page.into());
        }
    } else {
        return Err("Name a System Settings pane or a tab of FERB's Settings");
    }
    Ok(m)
}

/// FERB's own Settings at `tab` (and `page`).
pub fn open_ferb_settings(tab: &str, page: Option<&str>) -> Fix {
    let label = match tab {
        "permissions" => "Open Permissions…",
        "browsers" => "Open Browsers…",
        "phone" => "Open Phone Settings…",
        _ => "Open Settings…",
    };
    let mut fix = Fix::new(FixKind::OpenFerbSettings, label);
    fix.tab = Some(tab.to_string());
    fix.page = page.map(str::to_string);
    fix
}

/// A browser's name on a button (`chrome` → Chrome).
pub fn browser_name(browser: &str) -> String {
    match browser {
        "chrome" => "Chrome".into(),
        "chromium" => "Chromium".into(),
        "brave" => "Brave".into(),
        "edge" => "Edge".into(),
        "arc" => "Arc".into(),
        "vivaldi" => "Vivaldi".into(),
        "opera" => "Opera".into(),
        "helium" => "Helium".into(),
        other => {
            let mut c = other.chars();
            c.next()
                .map(|f| f.to_uppercase().collect::<String>() + c.as_str())
                .unwrap_or_default()
        }
    }
}

/// Open the profile `browser`/`folder` at FERB's extension (`pair`: pair it instead).
pub fn open_extension(browser: &str, folder: &str, pair: bool) -> Fix {
    let name = browser_name(browser);
    let label = if pair {
        format!("Pair {name}")
    } else {
        format!("Open {name}")
    };
    let mut fix = Fix::new(FixKind::OpenExtension, label);
    fix.browser = Some(browser.to_string());
    fix.folder = Some(folder.to_string());
    fix.pair = pair;
    fix
}

/// Restart FERB's background service.
pub fn restart_ferb() -> Fix {
    Fix::new(FixKind::RestartFerb, "Restart FERB")
}

/// Unlock the phone towards the Mac.
pub fn unlock() -> Fix {
    Fix::new(FixKind::Unlock, "Unlock")
}

/// Pair this phone again.
pub fn pair_again() -> Fix {
    Fix::new(FixKind::PairAgain, "Pair Again")
}

/// Offer `choices` (each the words it sends, and its button). None without choices.
pub fn choose(choices: &[String]) -> Option<Fix> {
    let mut fix = Fix::new(FixKind::Choose, choices.first()?.clone());
    fix.choices = choices.to_vec();
    fix.labels = choices.to_vec();
    Some(fix)
}

/// The words of Ask Again: the parts of his message nothing took, sent again as his next message.
pub const ASK_AGAIN: &str = "Ask Again";

/// Ask Again for the parts of his message nothing took (ORCH-797's line): one choice sending them, each without the
/// quotes FERB put around his words, a line each.
pub fn ask_again(parts: &[String]) -> Fix {
    let words: Vec<&str> = parts
        .iter()
        .map(|p| {
            p.trim()
                .trim_matches(|c| matches!(c, '“' | '”' | '"'))
                .trim()
        })
        .filter(|p| !p.is_empty())
        .collect();
    let mut fix = Fix::new(FixKind::Choose, ASK_AGAIN);
    fix.choices = vec![words.join("\n")];
    fix.labels = vec![ASK_AGAIN.to_string()];
    fix
}

/// An account fact no model can change (ORCH-315, RUN-474: `usage_limit`, `signed_out`, `model_not_in_plan`) for
/// `role` on `runtime`: another signed-in service when there is one; else sign in again (a refused sign-in or key),
/// or FERB's AI settings (a limit, a plan without FERB's model), with Try again for after.
pub fn account(runtime: &str, problem: &str, role: &str, choices: &[String]) -> Fix {
    if let Some(other) = use_runtime_and_continue(runtime, role, choices) {
        return other;
    }
    match problem {
        "signed_out" => sign_in(runtime).and_retry(),
        _ => {
            let mut other = open_ferb_settings("ai", None).and_retry();
            other.label = "Choose Another AI…".into();
            other
        }
    }
}

/// The AI service itself failed (a fault on its side, a dropped connection, a stall): Try again, and another
/// signed-in service when there is one.
pub fn service(runtime: &str, role: &str, choices: &[String]) -> Fix {
    match use_runtime_and_continue(runtime, role, choices) {
        Some(other) => other.and_retry(),
        None => retry(),
    }
}

/// The structural facts a tool's result names a blocker by (its `code`), as the fix that lifts it: Automation off
/// for an app, Full Disk Access missing, a browser profile's extension unpaired or off. None for anything else. A
/// fact's words are never read.
pub fn from_tool_result(content: &Map<String, Value>) -> Option<Fix> {
    let text = |k: &str| content.get(k).and_then(Value::as_str).unwrap_or("");
    match text("code") {
        "needs_permission" => {
            let pane = match text("permission") {
                "Automation" => "automation",
                "Full Disk Access" => "full_disk_access",
                "Accessibility" => "accessibility",
                "Screen Recording" => "screen_recording",
                "Input Monitoring" => "input_monitoring",
                _ => return None,
            };
            let mut fix = open_pane(pane)?;
            let app = text("bundle_id");
            if pane == "automation" && !app.is_empty() {
                fix.app = Some(app.to_string());
            }
            Some(fix)
        }
        EXTENSION_UNPAIRED | EXTENSION_OFF => {
            let (browser, folder) = (text("browser"), text("folder"));
            if browser.is_empty() {
                return None;
            }
            Some(open_extension(
                browser,
                folder,
                text("code") == EXTENSION_UNPAIRED,
            ))
        }
        _ => None,
    }
}

/// A browser tool's `code` when a profile's FERB extension is connected but unpaired (pairing fixes it).
pub const EXTENSION_UNPAIRED: &str = "extension_unpaired";
/// A browser tool's `code` when a profile's FERB extension didn't connect even with its window open (it may be off).
pub const EXTENSION_OFF: &str = "extension_off";

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    // decision: APP-1165
    #[test]
    fn a_fix_is_its_kind_and_words_with_only_what_it_needs() {
        assert_eq!(
            retry().to_value(),
            json!({"kind": "retry", "label": "Try Again"})
        );
        assert_eq!(
            open_pane("screen_recording")
                .unwrap()
                .and_retry()
                .to_value(),
            json!({"kind": "open_pane", "label": "Allow Screen Recording…", "retry": true,
                   "pane": "screen_recording",
                   "url": "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_ScreenCapture"})
        );
        assert!(open_pane("anything else").is_none());
        let back = Fix::read(&open_pane("login_items").unwrap().to_value()).unwrap();
        assert_eq!(back.label, "Open Login Items…");
        assert!(Fix::read(&json!({"kind": "launch_rockets", "label": "x"})).is_none());
    }

    // decision: APP-1166, ORCH-315
    #[test]
    fn an_account_problem_offers_another_service_else_how_to_sign_in_again() {
        let other = account("codex", "usage_limit", "worker", &["claude".into()]);
        assert_eq!(other.kind, FixKind::UseRuntimeAndContinue);
        assert_eq!(other.labels, vec!["Use Claude"]);
        assert!(!other.retry);
        assert_eq!(
            account("claude", "signed_out", "worker", &[]).label,
            "Sign In to Claude"
        );
        assert!(account("claude", "signed_out", "worker", &[]).retry);
        assert_eq!(
            account("codex", "signed_out", "orchestrator", &[]).label,
            "Sign In to ChatGPT"
        );
        let key = account("anthropic", "signed_out", "worker", &[]);
        assert_eq!(
            (key.kind, key.label.as_str()),
            (FixKind::AddKey, "Replace Anthropic Key…")
        );
        let limit = account("codex", "usage_limit", "worker", &[]);
        assert_eq!(
            (limit.kind, limit.tab.as_deref(), limit.retry),
            (FixKind::OpenFerbSettings, Some("ai"), true)
        );
        let service_down = service(
            "codex",
            "orchestrator",
            &["claude".into(), "anthropic".into()],
        );
        assert_eq!(
            service_down.labels,
            vec!["Use Claude", "Use the Anthropic API"]
        );
        assert!(service_down.retry);
        assert_eq!(service("codex", "orchestrator", &[]), retry());
    }

    // decision: APP-1166
    #[test]
    fn a_tools_blocker_is_read_from_its_code_never_its_words() {
        let automation = json!({"code": "needs_permission", "permission": "Automation", "status": "denied",
                                "bundle_id": "com.apple.Notes", "detail": "anything"});
        let fix = from_tool_result(automation.as_object().unwrap()).unwrap();
        assert_eq!(
            (fix.pane.as_deref(), fix.app.as_deref()),
            (Some("automation"), Some("com.apple.Notes"))
        );
        let disk =
            json!({"code": "needs_permission", "permission": "Full Disk Access", "error": "x"});
        assert_eq!(
            from_tool_result(disk.as_object().unwrap()).unwrap().label,
            "Allow Full Disk Access…"
        );
        let paired = json!({"code": EXTENSION_UNPAIRED, "browser": "chrome", "folder": "Default"});
        let fix = from_tool_result(paired.as_object().unwrap()).unwrap();
        assert_eq!((fix.label.as_str(), fix.pair), ("Pair Chrome", true));
        let off = json!({"code": EXTENSION_OFF, "browser": "brave", "folder": "Profile 1"});
        assert_eq!(
            from_tool_result(off.as_object().unwrap()).unwrap().label,
            "Open Brave"
        );
        let words = json!({"error": "needs_permission Automation", "detail": "Full Disk Access"});
        assert!(from_tool_result(words.as_object().unwrap()).is_none());
    }

    // decision: APP-1165, PHN-117, PHN-859
    #[test]
    fn a_phone_names_a_place_and_never_gives_an_address() {
        let pane = place("login_items", "", "").unwrap();
        assert_eq!(
            Value::Object(pane),
            json!({"place": "pane", "pane": "login_items",
                   "url": "x-apple.systempreferences:com.apple.LoginItems-Settings.extension"})
        );
        let tab = place("", "ai", "").unwrap();
        assert_eq!(
            Value::Object(tab),
            json!({"place": "settings", "tab": "ai"})
        );
        assert!(place("x-apple.systempreferences:com.apple.anything", "", "").is_err());
        assert!(place("https://example.com", "", "").is_err());
        assert!(place("", "secrets", "").is_err());
        assert!(place("", "", "").is_err());
    }

    // decision: APP-1166, ORCH-797
    #[test]
    fn ask_again_sends_the_parts_nothing_took_without_their_quotes() {
        let fix = ask_again(&["“call mom”".to_string(), "book the table".to_string()]);
        assert_eq!(fix.kind, FixKind::Choose);
        assert_eq!(fix.choices, vec!["call mom\nbook the table"]);
        assert_eq!(fix.labels, vec!["Ask Again"]);
    }
}
