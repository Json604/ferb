//! The owner's Undo on his files (HAND-735), wired where FERB's file tools and protection lists are: files a request
//! moved go back (or are moved again), a file it made goes to the Bin with a recovery record (or comes back from it).
//! Each is the owner's own act, as a restore from Settings → Data is: only the rules that are never lifted (FERB's
//! own state, code, service, the folders no tool may touch) close a path to it.
//!
//! decision: HAND-735

use std::path::{Path, PathBuf};
use std::sync::Arc;

use ferb_core::config::Config;
use ferb_core::interfaces::{Clock, IdSource};
use ferb_daemon::areas_a::undo::FileUndo;
use ferb_fs::undo::{Made, Moved};
use ferb_store::Db;

use super::tools::Parts;
use super::Options;
use crate::areas_c;

/// `_path_closed(name, owner=True)`: the owner is the one acting, so only the never-lifted rules close a path; the
/// refusal names the call (`name`) in FERB's words for that rule.
pub fn owner_closed(
    config: &Config,
    opts: &Options,
    home: &Path,
    name: &'static str,
) -> areas_c::Closed {
    let protection =
        super::gateway::protection(config, &opts.user_home, home, opts.app_bundle.as_deref())
            .ok()
            .map(ferb_gateway::gateway::SyncProtection);
    let protection = Arc::new(protection);
    let user_home = opts.user_home.to_string_lossy().into_owned();
    Arc::new(move |path: &str, access: &str| {
        use ferb_gateway::words as w;
        use ferb_policy::protection as pr;
        let prot = &protection.as_ref().as_ref()?.0;
        let rules = prot.fs_rules(path, access);
        let rule = rules.first()?.as_str();
        if !pr::NEVER_LIFTED.contains(&rule) {
            return None;
        }
        let short = ferb_fs::recovery::short(path, &user_home);
        Some(match rule {
            pr::FERB_STATE => w::fill(w::FS_FERB_STATE, &[("name", name), ("path", &short)]),
            pr::FERB_APP => w::fill(w::FS_FERB_APP, &[("name", name), ("path", &short)]),
            pr::FERB_SERVICE => w::fill(w::FS_FERB_SERVICE, &[("name", name), ("path", &short)]),
            _ => {
                let store = prot
                    .entry(rule)
                    .map(|e| e.shown.clone())
                    .unwrap_or_else(|| rule.to_string());
                let text = if rule.starts_with("read:") {
                    w::FS_NEVER_READ
                } else {
                    w::FS_NEVER_WRITE
                };
                w::fill(text, &[("name", name), ("path", &short), ("store", &store)])
            }
        })
    })
}

struct Files {
    closed: areas_c::Closed,
    tools: Parts,
    /// FERB's home: its recovery folder is beside the store.
    home: PathBuf,
    user_home: String,
    clock: Arc<dyn Clock>,
    ids: Arc<dyn IdSource>,
}

/// The file side of `results.undo` / `results.put_back` for the composed daemon.
pub fn file_undo(opts: &Options, tools: &Parts, config: &Config) -> Arc<dyn FileUndo> {
    Arc::new(Files {
        closed: owner_closed(config, opts, &opts.home, "results.undo"),
        tools: tools.clone(),
        home: opts.home.clone(),
        user_home: opts.user_home.to_string_lossy().into_owned(),
        clock: opts.clock.clone(),
        ids: opts.ids.clone(),
    })
}

impl FileUndo for Files {
    fn back(&self, moves: &[Moved]) -> Result<(), String> {
        let closed = |path: &str, access: &str| (self.closed)(path, access);
        ferb_fs::undo::back(moves, Some(&closed))
    }

    fn again(&self, moves: &[Moved]) -> Result<(), String> {
        let closed = |path: &str, access: &str| (self.closed)(path, access);
        ferb_fs::undo::again(moves, Some(&closed))
    }

    fn bin(&self, made: &Made, task_id: &str, db: &Db) -> Result<(), String> {
        let closed = |path: &str, access: &str| (self.closed)(path, access);
        let env = super::tools::misc::fs_env(&self.tools);
        let t = ferb_fs::undo::bin(made, Some(&closed), &env)?;
        ferb_fs::recovery::record_trash(
            t.where_.as_deref().unwrap_or(&made.path),
            t.trashed_to.as_deref(),
            t.device,
            t.inode,
            "trash",
            Some(task_id),
            db.conn(),
            &*self.clock,
            &*self.ids,
        )
        .map(|_| ())
        .map_err(|e| {
            format!(
                "{} is in the Bin, but FERB couldn't note where ({e})",
                ferb_fs::pypath::name(&made.path)
            )
        })
    }

    fn binned(&self, made: &Made, db: &Db) -> bool {
        matches!(
            ferb_fs::recovery::binned(db.conn(), made.device, made.inode),
            Ok(Some(_))
        )
    }

    fn unbin(&self, made: &Made, db: &Db) -> Result<(), String> {
        let name = ferb_fs::pypath::name(&made.path);
        let Ok(Some(record)) = ferb_fs::recovery::binned(db.conn(), made.device, made.inode) else {
            return Err(format!("{name} is no longer in the Bin; nothing was moved"));
        };
        let closed = |path: &str, access: &str| (self.closed)(path, access);
        let root = self.home.join("recovery").to_string_lossy().into_owned();
        use ferb_fs::recovery::RestoreError as E;
        match ferb_fs::recovery::restore(
            &record.id,
            db.conn(),
            &root,
            Some(&closed),
            &self.user_home,
        ) {
            Ok(_) => Ok(()),
            Err(E::NotRestorable(why) | E::Other(why)) => Err(why),
            Err(E::Os(e)) => Err(format!(
                "{name} couldn't be put back ({}); nothing was moved",
                e.strerror_or_str()
            )),
        }
    }
}
