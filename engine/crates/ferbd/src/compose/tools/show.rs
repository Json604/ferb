//! `owner.show_image` (ORCH-806, ORCH-807, ORCH-821): one image for the owner's eyes, in a reply or on the asker's
//! next question. The tool only fetches and draws; the gateway holds what it returns in `ToolOutput::shown`, in
//! memory, and tells his apps. Nothing of the picture is in the tool's result, so none of it reaches a model, a span,
//! the journal or a log.
//!
//! Sources: an image file on this Mac (read as fs.look reads it: the protection lists by the gateway, and again on the
//! file really opened); a task tab or a Mac app's window, pictured as the payment question's picture is (the owner's
//! view, GATE-579); an image on the web (https only, internet addresses only, no cookies or referrer, as the site
//! icons are fetched).

use std::sync::Arc;

use ferb_core::types::{ActionSpec, ToolContext, ToolResult};
use ferb_gateway::shown::{ShownPicture, SHOW};
use ferb_gateway::tool::{Args, Tool, ToolError, ToolOutput};
use serde_json::{json, Map, Value};

use super::Parts;
use crate::areas_c::sites::{self, IconHttp};

/// The longest edge of a shown picture (pixels): enough for a full-width look on a Retina display.
pub const MAX_EDGE: u32 = 2048;
/// The most a web image may weigh before it is drawn down (bytes).
pub const WEB_BYTES: usize = 12 * 1024 * 1024;
const SOURCES: [&str; 4] = ["path", "tab", "app", "url"];
const ONE_SOURCE: &str =
    "give exactly one of path (an image file), tab (a task tab), app (a Mac app's window) or url (an https image)";

/// Bytes as a picture of at most [`MAX_EDGE`]: (JPEG, width, height); None when they aren't a picture.
pub type Draw = Arc<dyn Fn(&[u8]) -> Option<(Vec<u8>, i64, i64)> + Send + Sync>;

fn draw_native(bytes: &[u8]) -> Option<(Vec<u8>, i64, i64)> {
    let (jpeg, facts) = crate::native::picture(bytes, MAX_EDGE).ok()?;
    Some((
        jpeg,
        facts.get("width").and_then(Value::as_i64).unwrap_or(0),
        facts.get("height").and_then(Value::as_i64).unwrap_or(0),
    ))
}

pub struct ShowImage {
    parts: super::WeakParts,
    env: ferb_fs::files::FsEnv,
    http: Arc<dyn IconHttp>,
    draw: Draw,
}

/// The tool for this daemon: the real fetch and ImageIO; a test daemon reaches no site.
pub fn tool(p: &Parts, env: ferb_fs::files::FsEnv) -> Arc<dyn Tool> {
    let http: Arc<dyn IconHttp> = if p.native() {
        Arc::new(sites::Reqwest)
    } else {
        Arc::new(sites::NoNetwork)
    };
    Arc::new(ShowImage {
        parts: p.downgrade(),
        env,
        http,
        draw: Arc::new(draw_native),
    })
}

fn text<'a>(args: &'a Args, key: &str) -> Option<&'a str> {
    args.get(key)
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty())
}

fn given(args: &Args) -> Vec<&'static str> {
    SOURCES
        .into_iter()
        .filter(|k| text(args, k).is_some())
        .collect()
}

fn failed(why: impl Into<String>) -> ToolOutput {
    ToolOutput::from(ToolResult {
        content: crate::basics::object(json!({"error": why.into(), "shown": false})),
        is_error: true,
        ..ToolResult::default()
    })
}

impl ShowImage {
    /// A tab's or a window's picture through the tool that owns that surface (its `pay_picture`: the owner's view).
    async fn surface(&self, tool: &str, args: Args, task: &str) -> Option<Vec<u8>> {
        let gateway = self.parts.upgrade()?.gateway()?;
        let found = gateway.registry().get(tool).cloned()?;
        let shot = tokio::time::timeout(
            std::time::Duration::from_secs_f64(ferb_gateway::pay_picture::PICTURE_LIMIT_S),
            found.pay_picture(&args, task),
        )
        .await
        .ok()??;
        (!shot.is_empty()).then_some(shot)
    }

    async fn web(&self, url: &str) -> Result<Vec<u8>, String> {
        match sites::follow(self.http.as_ref(), url, WEB_BYTES).await {
            Ok((got, _)) if got.status == 200 && !got.cut && !got.body.is_empty() => Ok(got.body),
            Ok((got, _)) if got.cut => Err("that image is too large for FERB to show".into()),
            Ok((got, _)) => Err(format!("the site answered {} for that image", got.status)),
            Err(sites::NetError::Refused(why)) => {
                Err(format!("FERB doesn't fetch that address ({why})"))
            }
            Err(sites::NetError::Offline(_)) => Err("FERB couldn't reach that site".into()),
        }
    }
}

impl Tool for ShowImage {
    fn name(&self) -> &str {
        SHOW
    }

    fn describe(&self, args: &Args) -> ActionSpec {
        if let Some(url) = text(args, "url") {
            // an address FERB fetches: the same destination checks as opening it
            let mut s = ActionSpec::new("open_tab");
            s.target.site = sites::host_of_url(url);
            return s;
        }
        let mut s = ActionSpec::new("read");
        if let Some(path) = text(args, "path") {
            s.target.path = ferb_fs::files::describe_path(path, &self.env.home).ok();
        }
        s
    }

    fn precheck(&self, args: &Args) -> Option<String> {
        (given(args).len() != 1).then(|| ONE_SOURCE.to_string())
    }

    fn file_paths(&self, args: &Args) -> Option<Vec<(String, String)>> {
        Some(
            text(args, "path")
                .map(|p| vec![(p.to_string(), "read".to_string())])
                .unwrap_or_default(),
        )
    }

    fn run<'a>(
        &'a self,
        args: &'a Args,
        ctx: &'a ToolContext,
    ) -> ferb_core::interfaces::BoxFuture<'a, Result<ToolOutput, ToolError>> {
        Box::pin(async move {
            let source = match given(args).as_slice() {
                [one] => *one,
                _ => return Ok(failed(ONE_SOURCE)),
            };
            let mut facts = Map::new();
            let drawn = match source {
                "path" => {
                    let path = text(args, "path").unwrap_or_default().to_string();
                    let a = ferb_fs::look::Args { path, page: 1 };
                    let (env, c) = (self.env.clone(), ctx.clone());
                    let looked = tokio::task::spawn_blocking(move || {
                        ferb_fs::look::fs_look(&a, &c, &env, &crate::native::MacRenderer)
                    })
                    .await
                    .map_err(|e| ToolError::failed("RuntimeError", e.to_string()))?;
                    let r = match looked {
                        Ok(r) => r,
                        Err(_) => return Ok(failed("FERB couldn't read that file")),
                    };
                    let Some(jpeg) = r.image.filter(|_| !r.is_error) else {
                        let why = r.content.get("error").and_then(Value::as_str);
                        return Ok(failed(
                            why.unwrap_or("that file isn't a picture FERB can show"),
                        ));
                    };
                    facts.insert("from".into(), json!("file"));
                    for (k, to) in [("name", "name"), ("path", "path")] {
                        if let Some(v) = r.content.get(k) {
                            facts.insert(to.into(), v.clone());
                        }
                    }
                    let side = |k: &str| r.content.get(k).and_then(Value::as_i64).unwrap_or(0);
                    Some((jpeg, side("width"), side("height")))
                }
                "url" => {
                    let url = text(args, "url").unwrap_or_default();
                    let bytes = match self.web(url).await {
                        Ok(b) => b,
                        Err(why) => return Ok(failed(why)),
                    };
                    facts.insert("from".into(), json!("web"));
                    if let Some(host) = sites::host_of_url(url) {
                        facts.insert("site".into(), json!(host));
                    }
                    // the address itself, so the owner's app can open it (it passed the link rule to get here)
                    facts.insert("url".into(), json!(url));
                    (self.draw)(&bytes)
                }
                "tab" => {
                    let mut a = Args::new();
                    a.insert("tab".into(), json!(text(args, "tab")));
                    let shot = self.surface("browser.screenshot", a, &ctx.task_id).await;
                    facts.insert("from".into(), json!("page"));
                    shot.and_then(|b| (self.draw)(&b))
                }
                _ => {
                    let mut a = Args::new();
                    a.insert("app".into(), json!(text(args, "app")));
                    if let Some(w) = text(args, "window") {
                        a.insert("window".into(), json!(w));
                    }
                    let shot = self.surface("mac.screenshot", a, &ctx.task_id).await;
                    facts.insert("from".into(), json!("window"));
                    facts.insert("app".into(), json!(text(args, "app")));
                    shot.and_then(|b| (self.draw)(&b))
                }
            };
            let Some((jpeg, w, h)) = drawn else {
                return Ok(failed(match source {
                    "tab" => "FERB couldn't take that tab's picture",
                    "app" => "FERB couldn't take that window's picture",
                    _ => "that isn't a picture FERB can show",
                }));
            };
            if let Some(caption) = text(args, "caption") {
                facts.insert("caption".into(), json!(caption));
            }
            if w > 0 && h > 0 {
                facts.insert("w".into(), json!(w));
                facts.insert("h".into(), json!(h));
            }
            let on_question = text(args, "with") == Some("question");
            let said = if on_question {
                "it will be on the next question you ask the owner"
            } else {
                "it is in your reply to the owner"
            };
            let mut out = ToolOutput::from(ToolResult {
                content: crate::basics::object(json!({"shown": true, "where": said})),
                ..ToolResult::default()
            });
            out.shown.push(ShownPicture {
                bytes: jpeg,
                mime: "image/jpeg".into(),
                facts,
                on_question,
                // decision: ORCH-832 — the agent's reading of his words: kept with its chat, else one-time
                keep: args.get("keep").and_then(Value::as_bool).unwrap_or(false),
            });
            Ok(out)
        })
    }
}
