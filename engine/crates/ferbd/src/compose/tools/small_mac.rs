//! The small Mac tools (T-1361; ORCH-776, HAND-727, HAND-728): `mac.clipboard_read` (after `mac.snapshot`), and
//! `mac.media`, `mac.volume`, `mac.focus`, `mac.reveal` (after `mac.clipboard`), as ferb-gateway's
//! `catalog_additions.json` lists them. Their logic is ferb-mac-hands' `small` (describe, the files named, the run);
//! here they get the Mac's own parts (`native::small`, the pasteboard) when this daemon has them, FERB's redactor and
//! the file tools' path resolution. A daemon started without the Mac's own parts (a test) refuses each before
//! anything reaches the Mac.

use std::sync::Arc;

use ferb_core::interfaces::BoxFuture;
use ferb_core::types::{ActionSpec, ToolContext};
use ferb_gateway::tool::{Args, Tool, ToolError, ToolOutput};
use ferb_mac_hands::error::HandError;
use ferb_mac_hands::small::Small;
use serde_json::Value;

use super::Parts;

/// One small Mac tool through the gateway's `Tool` trait.
pub struct SmallMacTool {
    pub name: &'static str,
    /// None: this daemon was started without the Mac's own parts.
    pub small: Option<Arc<Small>>,
}

fn hand(e: HandError) -> ToolError {
    ToolError {
        class: e.class().to_string(),
        message: e.to_string(),
        before_acting: !e.outcome_unknown(),
    }
}

/// What each refuses to do without the Mac's own parts.
fn what(name: &str) -> &'static str {
    match name {
        "mac.clipboard_read" => "read the clipboard",
        "mac.media" => "send a media key",
        "mac.volume" => "read or change the volume",
        "mac.focus" => "run the owner's shortcuts",
        _ => "show a file in Finder",
    }
}

impl Tool for SmallMacTool {
    fn name(&self) -> &str {
        self.name
    }
    fn describe(&self, args: &Args) -> ActionSpec {
        ferb_mac_hands::small::describe(self.name, &Value::Object(args.clone()))
    }
    fn file_paths(&self, args: &Args) -> Option<Vec<(String, String)>> {
        ferb_mac_hands::small::file_paths(self.name, &Value::Object(args.clone()))
    }
    fn run<'a>(
        &'a self,
        args: &'a Args,
        ctx: &'a ToolContext,
    ) -> BoxFuture<'a, Result<ToolOutput, ToolError>> {
        Box::pin(async move {
            let Some(small) = &self.small else {
                return Err(ToolError::refused(format!(
                    "this FERB was started without the Mac's own parts: it can't {}",
                    what(self.name)
                )));
            };
            small
                .run(self.name, &Value::Object(args.clone()), &ctx.workspace)
                .await
                .map(Into::into)
                .map_err(hand)
        })
    }
}

/// The small tools' parts over this daemon: the Mac's own when it has them (`native`), else none.
fn parts(p: &Parts) -> Option<Arc<Small>> {
    let native = p.mac().is_some_and(|m| m.images.native);
    if !native {
        return None;
    }
    let redactor = p.redactor();
    let home = p.user_home().to_string_lossy().into_owned();
    use ferb_mac_hands::native::small as n;
    Some(Arc::new(Small {
        media: Arc::new(n::NativeMediaKeys),
        volume: Arc::new(n::CoreAudioVolume),
        board: Arc::new(ferb_mac_hands::native::pasteboard::NativePasteboard),
        board_access: Arc::new(n::clipboard_access),
        shortcuts: Arc::new(n::ShortcutsCli),
        reveal: Arc::new(n::FinderReveal),
        // the file tools' resolution: ~ and the workspace, links followed, and the item must exist
        resolve: Arc::new(move |path: &str, workspace: &str| {
            ferb_fs::files::resolve(path, workspace, &home, true).map_err(|e| match e {
                ferb_fs::files::Fail::Refused(m) => m,
                other => format!("FERB can't read that path: {other:?}"),
            })
        }),
        redact: Arc::new(move |t: &str| redactor.text(t)),
    }))
}

/// The tool named, over this daemon's parts.
pub fn tool(p: &Parts, name: &'static str) -> Arc<dyn Tool> {
    Arc::new(SmallMacTool {
        name,
        small: parts(p),
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The model reads each tool's description from its catalog row; the words the crate holds are the same.
    // decision: ORCH-776
    #[test]
    fn the_catalog_rows_carry_the_crates_descriptions_and_facts() {
        use ferb_mac_hands::small as s;
        let c = ferb_gateway::catalog::catalog();
        for (name, words) in [
            ("mac.clipboard_read", s::D_CLIPBOARD_READ),
            ("mac.media", s::D_MEDIA),
            ("mac.volume", s::D_VOLUME),
            ("mac.focus", s::D_FOCUS),
            ("mac.reveal", s::D_REVEAL),
        ] {
            let e = c.entry(name).unwrap();
            assert_eq!(e.description, words, "{name}");
            assert_eq!(Value::Object(e.facts.clone()), s::facts(name), "{name}");
        }
    }

    /// Without the Mac's own parts each refuses before acting (nothing reached the Mac).
    // decision: ORCH-776
    #[tokio::test]
    async fn without_the_macs_parts_each_refuses_before_acting() {
        for name in s_names() {
            let t = SmallMacTool { name, small: None };
            let ctx = ToolContext {
                task_id: "t".into(),
                worker_id: "w".into(),
                request_id: "r1".into(),
                identity: ferb_core::types::Identity::Owner,
                scopes: Default::default(),
                device_id: "dev".into(),
                span_id: None,
                workspace: String::new(),
                owner_roots: vec![],
                untrusted_roots: vec![],
                intent_id: None,
                observe_only: false,
                probe: false,
                path_closed: None,
                escape: None,
                terminal: None,
                folders: vec![],
            };
            let e = match t.run(&Args::new(), &ctx).await {
                Err(e) => e,
                Ok(_) => panic!("{name} ran"),
            };
            assert!(
                e.before_acting && e.message.contains("Mac's own parts"),
                "{name}: {e:?}"
            );
        }
    }

    fn s_names() -> Vec<&'static str> {
        ferb_mac_hands::small::READ_TOOLS
            .iter()
            .chain(ferb_mac_hands::small::ACT_TOOLS.iter())
            .copied()
            .collect()
    }
}
