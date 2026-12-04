//! Real tools through the one `Tool` trait, as worked examples that it fits: FERB's file tools (ferb-fs) and the
//! timer tools (ferb-clock). Neither crate is changed: each adapter reads its arguments into the crate's own types and
//! calls its functions; what the gateway reads off a capability (`file_paths`, `locks`, `real_path`,
//! `recovery_reason`) comes from the same crate's `declared` functions.

use std::sync::Arc;

use ferb_core::interfaces::{BoxFuture, Clock};
use ferb_core::types::{ActionSpec, ToolContext, ToolResult};
use serde_json::Value;

use crate::tool::{Args, Tool, ToolError, ToolOutput};

/// Every JSON number in `v`, as pointers: a value a tool's own code put there.
pub fn numbers(v: &Value, at: &str, out: &mut Vec<String>) {
    match v {
        Value::Number(_) => out.push(at.to_string()),
        Value::Array(a) => a
            .iter()
            .enumerate()
            .for_each(|(i, x)| numbers(x, &format!("{at}/{i}"), out)),
        Value::Object(m) => m.iter().for_each(|(k, x)| {
            let k = k.replace('~', "~0").replace('/', "~1");
            numbers(x, &format!("{at}/{k}"), out)
        }),
        _ => {}
    }
}

// ---------------------------------------------------------------------------------------------------------------
// ferb-clock: time.set_timer and time.remind_at
// ---------------------------------------------------------------------------------------------------------------

/// The timer store, shared (`ferb_clock::tools::TimerBook`).
pub type Book = Arc<dyn ferb_clock::tools::TimerBook + Send + Sync>;

/// `time.set_timer` or `time.remind_at`.
pub struct TimeTool {
    pub name: &'static str,
    pub book: Option<Book>,
    pub clock: Arc<dyn Clock>,
    pub zone: ferb_clock::zone::Zone,
}

impl Tool for TimeTool {
    fn name(&self) -> &str {
        self.name
    }

    fn describe(&self, args: &Args) -> ActionSpec {
        ferb_clock::tools::describe(self.name, &Value::Object(args.clone()))
    }

    fn run<'a>(
        &'a self,
        args: &'a Args,
        ctx: &'a ToolContext,
    ) -> BoxFuture<'a, Result<ToolOutput, ToolError>> {
        Box::pin(async move {
            let now = self.clock.now();
            let book = self
                .book
                .as_ref()
                .map(|b| b.as_ref() as &dyn ferb_clock::tools::TimerBook);
            let a = Value::Object(args.clone());
            let r: ToolResult = match self.name {
                ferb_clock::tools::REMIND_AT => {
                    ferb_clock::tools::remind_at(book, &a, &now, &self.zone, ctx)
                }
                _ => ferb_clock::tools::set_timer(book, &a, &now, &self.zone, ctx),
            };
            Ok(r.into())
        })
    }
}

// ---------------------------------------------------------------------------------------------------------------
// ferb-fs: the file tools, and S1's recovery copies on the store (Mac-side)
// ---------------------------------------------------------------------------------------------------------------

#[cfg(all(feature = "store", target_os = "macos"))]
pub mod fs {
    use std::sync::{Arc, Mutex};

    use ferb_core::interfaces::{BoxFuture, Clock, IdSource};
    use ferb_core::types::{ActionSpec, ToolContext};
    use ferb_fs::files::{self, declared, FsEnv, Raised};
    use ferb_store::Db;
    use serde::de::DeserializeOwned;
    use serde_json::Value;

    use super::numbers;
    use crate::seams::Recovery;
    use crate::tool::{Args, RealPath, Tool, ToolError, ToolOutput};

    /// One of `fs.list`, `fs.read`, `fs.write`, `fs.edit`, `fs.copy`, `fs.move`, `fs.trash`, `fs.delete` (HAND-733).
    pub struct FsTool {
        pub info: files::ToolInfo,
        pub env: FsEnv,
    }

    fn typed<T: DeserializeOwned>(args: &Args) -> Option<T> {
        serde_json::from_value(Value::Object(args.clone())).ok()
    }

    /// fs.delete's items as given.
    fn paths(args: &Args) -> Vec<String> {
        args.get("paths")
            .and_then(Value::as_array)
            .map(|a| {
                a.iter()
                    .filter_map(Value::as_str)
                    .map(str::to_string)
                    .collect()
            })
            .unwrap_or_default()
    }

    fn path(args: &Args) -> String {
        args.get("path")
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_string()
    }

    impl FsTool {
        pub fn new(info: files::ToolInfo, env: FsEnv) -> FsTool {
            FsTool { info, env }
        }

        fn spec(&self, args: &Args) -> Result<ActionSpec, files::Fail> {
            let home = &self.env.home;
            match self.info.name {
                "fs.list" => declared::list_describe(&typed(args).ok_or_else(bad)?, home),
                "fs.read" => declared::read_describe(&typed(args).ok_or_else(bad)?, home),
                "fs.write" => declared::write_describe(&typed(args).ok_or_else(bad)?, home),
                "fs.edit" => declared::edit_describe(&typed(args).ok_or_else(bad)?, home),
                "fs.copy" => declared::copy_describe(&typed(args).ok_or_else(bad)?, home),
                "fs.move" => declared::move_describe(&typed(args).ok_or_else(bad)?, home),
                "fs.delete" => declared::delete_describe(&typed(args).ok_or_else(bad)?, home),
                _ => declared::trash_describe(&typed(args).ok_or_else(bad)?, home),
            }
        }
    }

    fn bad() -> files::Fail {
        files::Fail::Raised("arguments the gateway didn't validate".into())
    }

    impl Tool for FsTool {
        fn name(&self) -> &str {
            self.info.name
        }

        fn precheck(&self, args: &Args) -> Option<String> {
            // HAND-733: a Trash folder itself is refused before the owner is asked
            if self.info.name != files::FS_DELETE.name {
                return None;
            }
            files::delete_precheck(&typed(args)?)
        }

        /// A path Python can't expand (`~nobody`) raises out of `describe`; here the call is described with the path
        /// as given and the tool itself then refuses it.
        fn describe(&self, args: &Args) -> ActionSpec {
            self.spec(args).unwrap_or_else(|_| {
                if self.info.name == files::FS_DELETE.name {
                    // HAND-733: still a permanent delete, so the gateway still asks before the tool refuses it
                    let mut s = ActionSpec::new("delete_permanent");
                    s.target.path = paths(args).into_iter().next();
                    return s;
                }
                let mut s = ActionSpec::new(if self.info.reversible {
                    "read"
                } else {
                    "write_file"
                });
                s.target.path = Some(path(args));
                s
            })
        }

        fn file_paths(&self, args: &Args) -> Option<Vec<(String, String)>> {
            let own = |v: Vec<(String, &'static str)>| {
                v.into_iter().map(|(p, a)| (p, a.to_string())).collect()
            };
            Some(match self.info.name {
                "fs.copy" => own(declared::copy_file_paths(&typed(args)?)),
                "fs.move" => own(declared::move_file_paths(&typed(args)?)),
                "fs.delete" => own(declared::delete_file_paths(&typed(args)?)),
                _ => own(declared::file_paths(&path(args), &self.info)),
            })
        }

        fn locks(&self, args: &Args) -> Vec<String> {
            let home = &self.env.home;
            let dest = args.get("destination").and_then(Value::as_str);
            match (self.info.name, dest) {
                ("fs.delete", _) => typed(args)
                    .and_then(|a| declared::delete_locks(&a, home).ok())
                    .unwrap_or_default(),
                ("fs.copy" | "fs.move", Some(d)) => {
                    declared::two_locks(&path(args), d, home).unwrap_or_default()
                }
                _ => declared::locks(&path(args), home).unwrap_or_default(),
            }
        }

        fn real_path(&self, args: &Args, workspace: &str) -> Option<RealPath> {
            let home = &self.env.home;
            let r = match self.info.name {
                "fs.move" => declared::move_real(&typed(args)?, workspace, home),
                "fs.trash" => declared::trash_real(&typed(args)?, workspace, home),
                // HAND-733: several items, no one real file (nothing is copied, each item is locked)
                "fs.delete" => return None,
                "fs.copy" => declared::real(args.get("destination")?.as_str()?, workspace, home),
                _ => declared::real(&path(args), workspace, home),
            };
            Some(r.map(Into::into).map_err(|_| ()))
        }

        fn recovery_reason(&self, args: &Args) -> Option<Option<String>> {
            let r = match self.info.name {
                "fs.write" => declared::write_reason(&typed(args)?),
                "fs.edit" => declared::edit_reason(&typed(args)?),
                "fs.copy" => declared::copy_reason(&typed(args)?),
                "fs.move" => declared::move_reason(&typed(args)?),
                _ => return None,
            };
            Some(r.map(str::to_string))
        }

        fn run<'a>(
            &'a self,
            args: &'a Args,
            ctx: &'a ToolContext,
        ) -> BoxFuture<'a, Result<ToolOutput, ToolError>> {
            Box::pin(async move {
                // `await asyncio.to_thread(self._guarded, args, ctx)` (files.py:423): the file work (reads, copies,
                // the Trash) runs on a thread of its own, never on the runtime's
                let (name, args, ctx, env) =
                    (self.info.name, args.clone(), ctx.clone(), self.env.clone());
                let out = tokio::task::spawn_blocking(move || fs_run(name, &args, &ctx, &env))
                    .await
                    .map_err(|e| {
                        ToolError::failed(
                            "RuntimeError",
                            format!("the file tool's thread ended: {e}"),
                        )
                    })??;
                match out {
                    Ok(result) => {
                        // A file tool's numbers (sizes, offsets, its stat facts: mtime_ns, inode) are its own
                        // measurements; a file's contents reach a result only as text
                        let mut measured = Vec::new();
                        numbers(&Value::Object(result.content.clone()), "", &mut measured);
                        Ok(ToolOutput {
                            result,
                            measured,
                            shown: Vec::new(),
                        })
                    }
                    Err(Raised::Refused(m)) => Err(ToolError::refused(m)),
                    Err(Raised::Os(e)) => Err(ToolError::failed(
                        ferb_fs::usage::error_class(&e),
                        e.to_string(),
                    )),
                    Err(Raised::Error(m)) => Err(ToolError::failed("RuntimeError", m)),
                }
            })
        }
    }

    /// One file tool's run, on its own thread.
    fn fs_run(
        name: &str,
        args: &Args,
        ctx: &ToolContext,
        env: &FsEnv,
    ) -> Result<Result<ferb_core::types::ToolResult, Raised>, ToolError> {
        Ok(match name {
            "fs.list" => files::fs_list(&typed(args).ok_or_else(raised)?, ctx, env),
            "fs.read" => files::fs_read(&typed(args).ok_or_else(raised)?, ctx, env),
            "fs.write" => files::fs_write(&typed(args).ok_or_else(raised)?, ctx, env),
            "fs.edit" => files::fs_edit(&typed(args).ok_or_else(raised)?, ctx, env),
            "fs.copy" => files::fs_copy(&typed(args).ok_or_else(raised)?, ctx, env),
            "fs.move" => files::fs_move(&typed(args).ok_or_else(raised)?, ctx, env),
            "fs.delete" => files::fs_delete(&typed(args).ok_or_else(raised)?, ctx, env),
            _ => files::fs_trash(&typed(args).ok_or_else(raised)?, ctx, env),
        })
    }

    fn raised() -> ToolError {
        ToolError::failed("ValidationError", "arguments the gateway didn't validate")
    }

    /// S1 on the store (`ferb/act/fs/recovery.py`): copies before a change, the Trash record.
    pub struct FsRecovery {
        pub db: Arc<Mutex<Db>>,
        pub clock: Arc<dyn Clock>,
        pub ids: Arc<dyn IdSource>,
        /// `~/.ferb/recovery`.
        pub root: String,
    }

    /// `error_name(e)` (call_hooks.py): the exception's type, with its errno for an OSError; never its text (it can
    /// hold an absolute path).
    fn why(f: files::Fail) -> String {
        match f {
            files::Fail::Refused(_) => "PathRefused".into(),
            files::Fail::Raised(_) => "RuntimeError".into(),
            files::Fail::Os(e) if e.errno >= 0 => {
                format!("{} (errno {})", ferb_fs::usage::error_class(&e), e.errno)
            }
            files::Fail::Os(e) => ferb_fs::usage::error_class(&e).to_string(),
            files::Fail::Decode(_) => "UnicodeDecodeError".into(),
        }
    }

    impl Recovery for FsRecovery {
        fn preserve<'a>(
            &'a self,
            path: &'a str,
            reason: &'a str,
            task_id: &'a str,
        ) -> BoxFuture<'a, Result<Option<String>, String>> {
            Box::pin(async move {
                let db = self
                    .db
                    .lock()
                    .unwrap_or_else(std::sync::PoisonError::into_inner);
                ferb_fs::recovery::preserve(
                    path,
                    reason,
                    Some(task_id),
                    db.conn(),
                    self.clock.as_ref(),
                    self.ids.as_ref(),
                    &self.root,
                )
                .map_err(why)
            })
        }

        fn discard_if_unchanged<'a>(
            &'a self,
            record: &'a str,
            path: &'a str,
        ) -> BoxFuture<'a, Result<bool, String>> {
            Box::pin(async move {
                let db = self
                    .db
                    .lock()
                    .unwrap_or_else(std::sync::PoisonError::into_inner);
                ferb_fs::recovery::discard_if_unchanged(record, path, db.conn(), &self.root)
                    .map_err(why)
            })
        }

        fn mark_written<'a>(
            &'a self,
            record: &'a str,
            path: &'a str,
        ) -> BoxFuture<'a, Result<(), String>> {
            Box::pin(async move {
                let db = self
                    .db
                    .lock()
                    .unwrap_or_else(std::sync::PoisonError::into_inner);
                ferb_fs::recovery::mark_written(record, path, db.conn()).map_err(why)
            })
        }

        fn record_trash(
            &self,
            original: &str,
            trashed_to: Option<&str>,
            device: Option<i64>,
            inode: Option<i64>,
            reason: &str,
            task_id: &str,
        ) -> Result<String, String> {
            let db = self
                .db
                .lock()
                .unwrap_or_else(std::sync::PoisonError::into_inner);
            ferb_fs::recovery::record_trash(
                original,
                trashed_to,
                device,
                inode.map(|i| i as u64),
                reason,
                Some(task_id),
                db.conn(),
                self.clock.as_ref(),
                self.ids.as_ref(),
            )
            .map_err(|e| e.to_string())
        }
    }
}

// ---------------------------------------------------------------------------------------------------------------
// ferb-shell: the eight shell.* tools
// ---------------------------------------------------------------------------------------------------------------

/// FERB's shell tools through the `Tool` trait: each tool's facts and `describe` are ferb-shell's own
/// (`tools::declared`, `tools::describe`, checked against the catalog there), its run is `tools::run`, and a
/// command's working folder is resolved by the file tools' path rules (ferb-fs `resolve`).
#[cfg(target_os = "macos")]
pub mod shell {
    use std::path::PathBuf;
    use std::sync::Arc;

    use ferb_core::interfaces::BoxFuture;
    use ferb_core::types::{ActionSpec, ToolContext};
    use ferb_shell::manager::{ShellError, ShellManager};
    use ferb_shell::protection::Protection;
    use ferb_shell::tools;

    use crate::tool::{Args, Facts, Tool, ToolError, ToolOutput};

    /// The fs tools' path rules for a command's working folder (`guard.working_directory` → `files.resolve`).
    pub struct FsResolver {
        /// The owner's home folder.
        pub home: String,
    }

    impl tools::ResolvePath for FsResolver {
        fn resolve(
            &self,
            path: &str,
            ctx: &ToolContext,
            must_exist: bool,
        ) -> Result<PathBuf, String> {
            ferb_fs::files::resolve(path, &ctx.workspace, &self.home, must_exist)
                .map(PathBuf::from)
                .map_err(|e| match e {
                    ferb_fs::files::Fail::Refused(m) => m,
                    other => format!("{other:?}"),
                })
        }
    }

    /// One of the eight shell tools.
    pub struct ShellTool {
        pub name: &'static str,
        pub shells: Arc<ShellManager>,
        pub protection: Arc<dyn Protection>,
        /// The egress proxy's port shell.rules names, when the proxy runs.
        pub proxy_port: Option<u16>,
        pub resolver: Arc<dyn tools::ResolvePath>,
    }

    impl ShellTool {
        /// All eight, in the registry's order, over one manager and the protection lists.
        pub fn all(
            shells: Arc<ShellManager>,
            protection: Arc<dyn Protection>,
            proxy_port: Option<u16>,
            home: &str,
        ) -> Vec<Arc<dyn Tool>> {
            let resolver: Arc<dyn tools::ResolvePath> = Arc::new(FsResolver {
                home: home.to_string(),
            });
            tools::TOOLS
                .iter()
                .map(|&name| {
                    Arc::new(ShellTool {
                        name,
                        shells: shells.clone(),
                        protection: protection.clone(),
                        proxy_port,
                        resolver: resolver.clone(),
                    }) as Arc<dyn Tool>
                })
                .collect()
        }
    }

    /// A shell failure as the tool's error: a refusal before acting, anything else Python's `RuntimeError`.
    pub fn tool_error(e: ShellError) -> ToolError {
        match e {
            ShellError::Refused(m) => ToolError::refused(m),
            other => ToolError::failed("RuntimeError", other.to_string()),
        }
    }

    impl Tool for ShellTool {
        fn name(&self) -> &str {
            self.name
        }

        fn facts(&self) -> Facts {
            let Some(d) = tools::declared(self.name) else {
                return Facts::from_catalog(self.name).unwrap_or_default();
            };
            Facts {
                risk: d.risk,
                reversible: d.reversible,
                observation: d.observation,
                origin: d.origin.map(str::to_string),
                on_screen: d.on_screen,
                probe_safe: d.probe_safe,
                ledger_key: d.ledger_key.map(str::to_string),
                method_args: d.method_args.iter().map(|s| s.to_string()).collect(),
                target_args: d.target_args.iter().map(|s| s.to_string()).collect(),
                ..Facts::default()
            }
        }

        fn describe(&self, args: &Args) -> ActionSpec {
            tools::describe(self.name, args).unwrap_or_else(|| ActionSpec::new(self.name))
        }

        fn run<'a>(
            &'a self,
            args: &'a Args,
            ctx: &'a ToolContext,
        ) -> BoxFuture<'a, Result<ToolOutput, ToolError>> {
            Box::pin(async move {
                let ran = tools::run(
                    self.name,
                    &self.shells,
                    self.protection.as_ref(),
                    self.proxy_port,
                    args,
                    ctx,
                    self.resolver.as_ref(),
                )
                .await;
                match ran {
                    Some(Ok(r)) => Ok(r.into()),
                    Some(Err(e)) => Err(tool_error(e)),
                    None => Err(ToolError::refused(format!(
                        "{} isn't a shell tool",
                        self.name
                    ))),
                }
            })
        }
    }
}
