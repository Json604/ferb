//! `mac.paste_files` (HAND-736): an app is handed files without its file window. The files go on the Mac's clipboard
//! as file URLs, the app pastes them (its Paste menu item pressed through Accessibility, which works on an app behind
//! the owner's; else ⌘V sent to its process), and the clipboard gets back exactly what it held before, every type of
//! every item, on success, on failure and when the call is dropped part-way.
//!
//! The logic is portable; the clipboard is behind [`FileBoard`] (`native::pasteboard` holds the real one) and the
//! delivery is the driver's own mac.act key route, so every check a key gets (a terminal, a password field, FERB's own
//! apps, the owner's exclusions) holds here too. The files are read the way any read is: the gateway checks each one
//! the call names against the protection lists (protected folders ask, FERB's own data never), and the run checks the
//! real file after links are followed. Pasting sends nothing: pressing Send is the worker's next act, under its own
//! rules.
//!
//! Facts only: which route took the paste, what the clipboard holds now; never what the files are for.

use std::sync::Arc;

use ferb_core::types::{ToolContext, ToolResult};
use serde_json::{json, Value};
use zeroize::Zeroizing;

use crate::error::{HandError, Result};
use crate::input::off;
use crate::tools::MacTools;

/// The model's description (catalog_additions.json `mac.paste_files`).
pub const D_PASTE_FILES: &str = "Hand an app files without its file window (an Open or attach dialog), in the \
background: FERB puts the files on the clipboard, the app pastes them (its Paste menu item through Accessibility, \
else ⌘V sent to the app), and the clipboard gets back what it held before. Paste where the app takes files: a chat's \
message box, a mail's body, a document. Take a new snapshot to see what the app made of them (an attachment, a \
preview); pasting sends nothing, so a Send is your next act. paths are absolute, ~/… or relative to FERB's workspace.";

/// How long the app gets to read the clipboard after the paste was delivered, before the owner's clipboard goes back
/// (a technical wait: a menu press is answered at once, a key posted to a process is read on the app's next turn).
pub const PASTE_SETTLE_S: f64 = 1.0;

/// One clipboard, borrowed by one paste at a time: held from reading what it holds until it is put back. Not a gateway
/// lock: the gateway's lock kinds are Python's (`locks.py` KIND_ORDER) and none is the clipboard.
static BORROW: tokio::sync::Mutex<()> = tokio::sync::Mutex::const_new(());

/// What the tool declares to the gateway (its `catalog_additions.json` row's facts), for the composition's tests.
pub fn facts() -> Value {
    json!({"risk": 2, "reversible": false, "on_screen": true, "describe_in_thread": true, "target_args": ["app"],
           "locks": "<method>", "file_paths": "<method>"})
}

/// macOS's clipboard reads that never make it ask (SENSE-404), as `small::READABLE`.
pub use crate::small::READABLE;

/// What the call refuses when macOS would ask before FERB reads the clipboard to keep it (SENSE-404).
pub const CANT_KEEP: &str = "FERB can't keep what's on the clipboard to put it back: macOS would ask the owner \
first, and FERB never makes it ask, so nothing was pasted. The owner allows it once in FERB.app → Settings → \
Permissions → Clipboard.";

/// What follows a paste the app took (the result's `next`).
pub const NEXT_PASTED: &str =
    "take a new snapshot to see what the app made of the files (an attachment or a \
preview); sending them is a separate act";

/// What follows a paste the app didn't take.
pub const NEXT_NOT_PASTED: &str = "focus the place that takes files (mac_act focus or press on the message box or \
drop area) and paste again; or look for the app's own Attach, Insert or Share item with mac_menu, or open the file \
in the app with mac_open";

/// The clipboard as it was: each item's types and bytes, in order. Nothing of an item an app marked private or
/// temporary (a password manager's copy) is read: `private` says it was there.
#[derive(Default)]
pub struct Saved {
    pub items: Vec<Vec<(String, Zeroizing<Vec<u8>>)>>,
    pub private: bool,
    /// The change count when it was read.
    pub count: i64,
}

impl std::fmt::Debug for Saved {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        // the bytes are the owner's: never printed
        f.debug_struct("Saved")
            .field("items", &self.items.len())
            .field("private", &self.private)
            .field("count", &self.count)
            .finish()
    }
}

/// The Mac's general clipboard, for a paste of files.
pub trait FileBoard: Send + Sync {
    /// Reads what it holds now, every type of every item (none of a private or temporary item's).
    fn save(&self) -> std::result::Result<Saved, String>;
    /// Replaces what it holds with these files as file URLs; the new change count.
    fn put_files(&self, paths: &[String]) -> std::result::Result<i64, String>;
    /// Replaces what it holds with `saved` (emptied when `saved` holds nothing or only a private item); the new
    /// change count.
    fn put_back(&self, saved: &Saved) -> std::result::Result<i64, String>;
    /// The change count now (reading it never makes macOS ask).
    fn change_count(&self) -> i64;
}

/// A path as the file tools resolve it: (the call's path, FERB's workspace) → the real path, or why not.
pub type ResolveFn = crate::small::ResolveFn;

/// What mac.paste_files runs on beside the driver.
pub struct PasteParts {
    pub board: Arc<dyn FileBoard>,
    /// The clipboard's access state, read without making macOS ask (SENSE-404).
    pub access: Arc<dyn Fn() -> String + Send + Sync>,
    pub resolve: ResolveFn,
    /// FERB's own clipboard writes (change count, task), so perception never reads them as the owner's copy.
    pub on_write: Option<Arc<dyn Fn(i64, &str) + Send + Sync>>,
}

/// What became of the owner's clipboard.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Back {
    /// It holds what it held before.
    PutBack,
    /// It held an item an app marked private or temporary, which FERB never read: it is empty now.
    Emptied,
    /// Something else wrote it after FERB's files went on it: left as that wrote it.
    LeftAsChanged,
    /// Nothing was written (FERB's write failed before changing it).
    Untouched,
    /// The put-back failed: why.
    Failed(String),
}

impl Back {
    pub fn fact(&self) -> String {
        match self {
            Back::PutBack => "put back as it was".into(),
            Back::Emptied => "emptied: it held an item an app marked private (a password manager's copy), which FERB \
                              doesn't read or put back"
                .into(),
            Back::LeftAsChanged => "left as it is: something else changed it during the paste".into(),
            Back::Untouched => "unchanged".into(),
            Back::Failed(why) => format!("FERB couldn't put back what it held before: {why}"),
        }
    }
}

/// The owner's clipboard, put back once: by [`Restore::finish`], else when dropped (an error part-way, a stopped call).
pub struct Restore {
    board: Arc<dyn FileBoard>,
    saved: Option<Saved>,
    /// The change count after FERB's own write; None until it is on.
    ours: Option<i64>,
    on_write: Option<Arc<dyn Fn(i64, &str) + Send + Sync>>,
    task: String,
    back: Option<Back>,
}

impl Restore {
    pub fn new(
        board: Arc<dyn FileBoard>,
        saved: Saved,
        on_write: Option<Arc<dyn Fn(i64, &str) + Send + Sync>>,
        task: &str,
    ) -> Restore {
        Restore {
            board,
            saved: Some(saved),
            ours: None,
            on_write,
            task: task.to_string(),
            back: None,
        }
    }

    /// FERB's files are on the clipboard at this change count.
    pub fn wrote(&mut self, count: i64) {
        self.ours = Some(count);
        if let Some(mark) = &self.on_write {
            mark(count, &self.task);
        }
    }

    /// Blocking: the clipboard back as it was, unless something else wrote it since FERB's write.
    pub fn finish(&mut self) -> Back {
        let Some(saved) = self.saved.take() else {
            return self.back.clone().unwrap_or(Back::Untouched);
        };
        let now = self.board.change_count();
        let back = match self.ours {
            Some(ours) if now != ours => Back::LeftAsChanged,
            // FERB's write failed: put back only if the clipboard changed at all (a write that cleared it part-way)
            None if now == saved.count => Back::Untouched,
            _ => match self.board.put_back(&saved) {
                Ok(count) => {
                    if let Some(mark) = &self.on_write {
                        mark(count, &self.task);
                    }
                    if saved.private {
                        Back::Emptied
                    } else {
                        Back::PutBack
                    }
                }
                Err(why) => Back::Failed(why),
            },
        };
        self.back = Some(back.clone());
        back
    }
}

impl Drop for Restore {
    fn drop(&mut self) {
        if self.saved.is_some() {
            self.finish();
        }
    }
}

/// The files the protection lists check (rule 10): each path the call names, as a read.
pub fn file_paths(args: &Value) -> Vec<(String, &'static str)> {
    args.get("paths")
        .and_then(Value::as_array)
        .into_iter()
        .flatten()
        .filter_map(Value::as_str)
        .map(|p| (p.to_string(), "read"))
        .collect()
}

fn failed(v: Value) -> ToolResult {
    ToolResult {
        content: v.as_object().cloned().unwrap_or_default(),
        is_error: true,
        ..Default::default()
    }
}

/// An error that leaves the paste's outcome unknown, with what became of the clipboard said.
fn with_clipboard(e: HandError, back: &Back) -> HandError {
    let tail = format!("; the clipboard: {}", back.fact());
    match e {
        HandError::StaleRef(m) => HandError::StaleRef(format!("{m}{tail}")),
        HandError::PointerInterrupted(m) => HandError::PointerInterrupted(format!("{m}{tail}")),
        HandError::Other(m) => HandError::Other(format!("{m}{tail}")),
        other => other,
    }
}

/// The ⌘V that pastes, as mac.act would send it.
fn paste_key(app: &str, mechanism: &str) -> ferb_core::types::ComputerAction {
    crate::tools::action_of(
        &json!({"app": app, "action": "key", "text": "cmd+v", "mechanism": mechanism}),
    )
}

impl MacTools {
    /// mac.paste_files: the files checked, the clipboard kept, the files pasted, the clipboard put back.
    pub(crate) async fn paste_files(&self, args: &Value, ctx: &ToolContext) -> Result<ToolResult> {
        let Some(parts) = self.paste.clone() else {
            return Err(HandError::Refused(
                "FERB can't paste files here: this FERB has no clipboard of the Mac's".into(),
            ));
        };
        let app = args.get("app").and_then(Value::as_str).unwrap_or("");
        let given: Vec<String> = args
            .get("paths")
            .and_then(Value::as_array)
            .into_iter()
            .flatten()
            .filter_map(Value::as_str)
            .map(str::to_string)
            .collect();
        if given.is_empty() {
            return Err(HandError::Refused("paths names no file".into()));
        }
        // each file as the file tools find it (~, the workspace, links followed; it must be there), then the real
        // file through the protection lists, as any read
        let mut paths: Vec<String> = Vec::new();
        for raw in &given {
            if raw.trim().is_empty() {
                return Err(HandError::Refused("a path is empty".into()));
            }
            let real = (parts.resolve)(raw, &ctx.workspace).map_err(HandError::Refused)?;
            if let Some(check) = &ctx.path_closed {
                if let Some(why) = (check.0)(std::path::Path::new(&real), "read") {
                    return Err(HandError::Refused(why));
                }
            }
            if !paths.contains(&real) {
                paths.push(real);
            }
        }
        let d = self.driver.clone();
        let name = app.to_string();
        let a = off(move || d.app(&name)).await?;
        let d = self.driver.clone();
        let bundle = a.bundle_id.clone();
        if off(move || d.browser_now(&bundle)).await {
            return Ok(failed(json!({
                "error": format!("{} is a web browser: for a web page, attach files with browser_act action upload on \
                                  the page's file field or drop area (in the background); nothing was pasted", a.name),
                "pasted": false,
            })));
        }
        if ferb_sanitize::parity::casefold(&a.bundle_id) == crate::small::FINDER {
            return Ok(failed(json!({
                "error": "Finder pastes files as copies into the folder it shows: copy them with fs_copy instead; \
                          nothing was pasted",
                "pasted": false,
            })));
        }
        // SENSE-404: the access state first (reading it never makes macOS ask); the contents only when allowed
        let access = parts.access.clone();
        let state = off(move || access()).await;
        if !READABLE.contains(&state.as_str()) {
            return Ok(failed(
                json!({"error": CANT_KEEP, "access": state, "pasted": false}),
            ));
        }
        let _borrow = BORROW.lock().await;
        let board = parts.board.clone();
        let saved = match off(move || board.save()).await {
            Ok(s) => s,
            Err(why) => {
                return Ok(failed(json!({
                    "error": format!("FERB couldn't read what the clipboard holds to put it back ({why}), so it \
                                      didn't replace it; nothing was pasted"),
                    "pasted": false,
                })))
            }
        };
        let mut restore = Restore::new(
            parts.board.clone(),
            saved,
            parts.on_write.clone(),
            &ctx.task_id,
        );
        let (board, p) = (parts.board.clone(), paths.clone());
        match off(move || board.put_files(&p)).await {
            Ok(count) => restore.wrote(count),
            Err(why) => {
                let back = off(move || restore.finish()).await;
                return Ok(failed(json!({
                    "error": format!("the clipboard didn't take the files ({why}); nothing was pasted"),
                    "pasted": false,
                    "clipboard": back.fact(),
                })));
            }
        }
        let delivered = self.deliver_paste(&a, ctx).await;
        // the app reads the clipboard as it handles the paste: give it that moment before the owner's goes back
        if matches!(&delivered, Ok((true, ..)) | Err(_)) {
            self.driver.time.sleep(PASTE_SETTLE_S).await;
        }
        let back = off(move || restore.finish()).await;
        let (took, route, detail, tried) = match delivered {
            Ok(r) => r,
            Err(HandError::Refused(m)) => {
                return Ok(failed(json!({
                    "error": format!("{m}; nothing was pasted"),
                    "pasted": false,
                    "clipboard": back.fact(),
                })))
            }
            // outcome unknown (the app didn't answer, the owner took over): the gateway's own handling, with what
            // became of the clipboard said
            Err(e) => return Err(with_clipboard(e, &back)),
        };
        let files: Vec<Value> = paths.iter().map(|p| json!(p)).collect();
        let mut out = json!({
            "pasted": took,
            "app": a.name,
            "files": files,
            "detail": detail,
            "tried": tried,
            "clipboard": back.fact(),
            "next": if took { NEXT_PASTED } else { NEXT_NOT_PASTED },
        });
        if let Some(r) = route {
            out["route"] = json!(r);
        }
        Ok(ToolResult {
            content: out.as_object().cloned().unwrap_or_default(),
            is_error: !took,
            ..Default::default()
        })
    }

    /// The paste itself: the app's menu item with ⌘V pressed through Accessibility; with no such item, ⌘V sent to the
    /// app's process (not to an app seen coming to the front on FERB's keys: its record says so). (taken, the route,
    /// the driver's words, what was tried); Err: refused or the outcome is unknown.
    async fn deliver_paste(
        &self,
        a: &crate::apps::RunningApp,
        ctx: &ToolContext,
    ) -> Result<(bool, Option<String>, String, Vec<String>)> {
        let target = format!("pid:{}", a.pid);
        let grant = ctx.terminal.as_ref();
        let d = self.driver.clone();
        let pid = a.pid;
        let parts = crate::keys::normalize("cmd+v");
        let (key, mods) = parts
            .split_last()
            .map(|(k, m)| (k.clone(), m.to_vec()))
            .unwrap_or_default();
        let item = off(move || d.ax.menu_item_for_shortcut(pid, &key, &mods)).await;
        let mut tried: Vec<String> = Vec::new();
        match item {
            Some((_, path, false)) => {
                tried.push(format!("the menu item {path}: disabled now"));
                return Ok((
                    false,
                    None,
                    format!(
                        "{path} is disabled in {}: the place that has its focus doesn't take a paste now",
                        a.name
                    ),
                    tried,
                ));
            }
            Some((_, path, true)) => {
                let r = self
                    .driver
                    .act(
                        &target,
                        &paste_key(&target, "ax"),
                        &ctx.worker_id,
                        Some(&ctx.task_id),
                        grant,
                    )
                    .await?;
                tried.push(format!(
                    "the menu item {path}, pressed through Accessibility"
                ));
                return Ok((r.ok, Some(format!("menu item {path}")), r.detail, tried));
            }
            None => tried.push("the app's menus: no item has ⌘V".into()),
        }
        if self.driver.profiles.comes_forward(&a.bundle_id) {
            tried.push(
                "⌘V to the app: not sent, because the app came to the front on FERB's keys before"
                    .into(),
            );
            return Ok((
                false,
                None,
                format!("{} has no Paste menu item FERB can press, and it comes to the front on keys sent to it", a.name),
                tried,
            ));
        }
        let r = self
            .driver
            .act(
                &target,
                &paste_key(&target, "pid"),
                &ctx.worker_id,
                Some(&ctx.task_id),
                grant,
            )
            .await?;
        tried.push("⌘V sent to the app's process".into());
        Ok((r.ok, Some("⌘V to the app".into()), r.detail, tried))
    }
}
