//! The owner's Undo of what a task did to his files (APP-1192; not Python's): files a task moved go back where they
//! were, all of them or none, and a file a task made goes to the Bin, from where it can be put back. Only what can be
//! taken back whole is offered: [`stand`] and [`untouched`] say so from the disk, never from a guess.
//!
//! Each move is the move tool's own: the two folders opened first, the protection lists asked about the item as macOS
//! opened its folder (`files::check_in`), then an exclusive rename that replaces nothing (`files::move_excl`).
//!
//! decision: HAND-735

use std::collections::BTreeSet;

use crate::files::{self, AccessCheck, Check, Fail, FsEnv, Trashed};
use crate::pypath as pp;
use crate::sys::{self, At};

/// One file or folder a task moved: where it was, where it is now, and when the move ended (seconds since 1970).
#[derive(Clone, Debug, PartialEq)]
pub struct Moved {
    pub from: String,
    pub to: String,
    pub at: f64,
}

/// Where a set of moves stands on the disk.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Stand {
    /// Every item is where the task left it, unchanged since, and its old place is free: all can go back.
    Can,
    /// Every item is back where it was and the place the task gave it is free: all can be moved again.
    Undone,
    /// This many can go neither way as a whole (changed, moved or removed since, or their place is taken).
    Changed(usize),
}

/// A file's times are compared with the move's recorded end; this much room covers a clock's rounding.
const ROOM_S: f64 = 1.0;

/// `at` can be moved to `to`: it is there, `to` is free (or is freed by a move of the same set), `to`'s folder is
/// there, and, with `since`, a file was not written after it.
fn goes(at: &str, to: &str, since: Option<f64>, freed: &BTreeSet<String>) -> bool {
    let Ok(st) = sys::lstat(at) else {
        return false;
    };
    if pp::lexists(to) && !freed.contains(to) {
        return false;
    }
    if !pp::is_dir(&pp::parent(to)) {
        return false;
    }
    match since {
        Some(t) if !st.is_dir() => st.mtime_sec as f64 + st.mtime_nsec as f64 / 1e9 <= t + ROOM_S,
        _ => true,
    }
}

/// How many of the moves can't be taken back (newest first, as [`back`] goes).
fn not_back(moves: &[Moved]) -> usize {
    let mut freed = BTreeSet::new();
    let mut n = 0;
    for m in moves.iter().rev() {
        if goes(&m.to, &m.from, Some(m.at), &freed) {
            freed.insert(m.to.clone());
        } else {
            n += 1;
        }
    }
    n
}

/// How many of the moves can't be made again (oldest first, as [`again`] goes).
fn not_again(moves: &[Moved]) -> usize {
    let mut freed = BTreeSet::new();
    let mut n = 0;
    for m in moves {
        if goes(&m.from, &m.to, None, &freed) {
            freed.insert(m.from.clone());
        } else {
            n += 1;
        }
    }
    n
}

/// Where the moves stand now. No moves: nothing to take back (`Changed(0)`).
pub fn stand(moves: &[Moved]) -> Stand {
    if moves.is_empty() {
        return Stand::Changed(0);
    }
    let back = not_back(moves);
    if back == 0 {
        return Stand::Can;
    }
    let again = not_again(moves);
    if again == 0 {
        return Stand::Undone;
    }
    Stand::Changed(back.min(again))
}

fn said(e: Fail) -> String {
    match e {
        Fail::Refused(m) | Fail::Raised(m) => m,
        Fail::Os(e) => e.strerror_or_str(),
        Fail::Decode(_) => "the name isn't readable text".into(),
    }
}

/// One move, as the move tool makes it: nothing is replaced, and the lists are asked about both ends.
fn one(src: &str, dst: &str, closed: AccessCheck) -> Result<(), String> {
    let name = pp::name(src);
    let failed = |why: String| format!("{name} couldn't be moved ({why})");
    let src_dir = sys::open(
        At::Cwd,
        &pp::parent(src),
        sys::O_SEARCH | sys::O_DIRECTORY | sys::O_CLOEXEC,
        0,
    )
    .map_err(|e| failed(e.strerror_or_str()))?;
    let dst_dir = sys::open(
        At::Cwd,
        &pp::parent(dst),
        sys::O_RDONLY | sys::O_DIRECTORY | sys::O_CLOEXEC,
        0,
    )
    .map_err(|e| failed(e.strerror_or_str()))?;
    let remove = closed.map(|c| move |p: &str| c(p, "remove"));
    let write = closed.map(|c| move |p: &str| c(p, "write"));
    let remove_ref: Check = remove
        .as_ref()
        .map(|c| c as &dyn Fn(&str) -> Option<String>);
    let write_ref: Check = write.as_ref().map(|c| c as &dyn Fn(&str) -> Option<String>);
    files::check_in(src_dir.raw(), &name, remove_ref).map_err(said)?;
    files::check_in(dst_dir.raw(), &pp::name(dst), write_ref).map_err(said)?;
    files::move_excl(src_dir.raw(), &name, dst_dir.raw(), &pp::name(dst)).map_err(|e| {
        if e.is(libc::EEXIST) {
            format!("{} is already there", pp::name(dst))
        } else {
            failed(e.strerror_or_str())
        }
    })
}

/// Every pair moved, or none: when one fails, the ones already made are moved back before the error is returned.
fn all(pairs: &[(&str, &str)], closed: AccessCheck) -> Result<(), String> {
    for (i, (src, dst)) in pairs.iter().enumerate() {
        if let Err(e) = one(src, dst, closed) {
            for (src, dst) in pairs[..i].iter().rev() {
                let _ = one(dst, src, closed);
            }
            return Err(format!("{e}; nothing was moved"));
        }
    }
    Ok(())
}

/// Undo: every item back where it was, newest move first. Only from [`Stand::Can`].
pub fn back(moves: &[Moved], closed: AccessCheck) -> Result<(), String> {
    if stand(moves) != Stand::Can {
        return Err("these can't all go back any more; nothing was moved".into());
    }
    let pairs: Vec<(&str, &str)> = moves
        .iter()
        .rev()
        .map(|m| (m.to.as_str(), m.from.as_str()))
        .collect();
    all(&pairs, closed)
}

/// Put it back: every item moved again to where the task had put it, oldest move first. Only from
/// [`Stand::Undone`].
pub fn again(moves: &[Moved], closed: AccessCheck) -> Result<(), String> {
    if stand(moves) != Stand::Undone {
        return Err("these can't all be moved again; nothing was moved".into());
    }
    let pairs: Vec<(&str, &str)> = moves
        .iter()
        .map(|m| (m.from.as_str(), m.to.as_str()))
        .collect();
    all(&pairs, closed)
}

/// A file a task made new, as its write recorded it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Made {
    pub path: String,
    pub device: i64,
    pub inode: u64,
    pub mtime_ns: i64,
}

/// The file is still the one the task wrote: same file, not written since.
pub fn untouched(m: &Made) -> bool {
    match sys::lstat(&m.path) {
        Ok(st) => {
            !st.is_dir()
                && st.dev == m.device
                && st.ino == m.inode
                && st.mtime_ns() as i64 == m.mtime_ns
        }
        Err(_) => false,
    }
}

/// Undo of a file a task made: to the Bin, as fs.trash moves it. Only while it is [`untouched`]. The caller records
/// the Bin's place (`recovery::record_trash`) so it can be put back.
pub fn bin(m: &Made, closed: AccessCheck, env: &FsEnv) -> Result<Trashed, String> {
    if !untouched(m) {
        return Err("that file has changed since FERB made it; nothing was moved".into());
    }
    let name = pp::name(&m.path);
    let folder = sys::open(
        At::Cwd,
        &pp::parent(&m.path),
        sys::O_SEARCH | sys::O_DIRECTORY | sys::O_CLOEXEC,
        0,
    )
    .map_err(|e| format!("{name} couldn't be moved ({})", e.strerror_or_str()))?;
    let t = files::trash_item(folder.raw(), &name, closed, files::FS_TRASH.access, env);
    match (&t.trashed_to, &t.error) {
        (Some(_), None) => Ok(t),
        (_, Some(e)) => Err(e.clone()),
        (None, None) => Err("nothing was moved".into()),
    }
}
