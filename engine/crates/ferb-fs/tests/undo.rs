//! The owner's Undo of what a task did to his files (HAND-735; not Python's): moved files go back all or none and can
//! be moved again, a made file goes to the Bin and comes back, and what can't be taken back whole is said, never
//! tried. Temporary folders only; the Bin is a folder of the test.

use std::fs;
use std::path::Path;
use std::sync::{Arc, Mutex};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use chrono::{DateTime, FixedOffset};
use ferb_core::interfaces::{BoxFuture, Clock, IdSource};
use ferb_fs::files::{FsEnv, TrashLocator};
use ferb_fs::undo::{self, Made, Moved, Stand};
use ferb_fs::{recovery, sys};

fn now() -> f64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap()
        .as_secs_f64()
}

/// A folder tree in a temporary place, with macOS's own name for it (`/private/var/…`).
fn tree() -> (tempfile::TempDir, String) {
    let dir = tempfile::tempdir().unwrap();
    let root = fs::canonicalize(dir.path())
        .unwrap()
        .to_string_lossy()
        .into_owned();
    (dir, root)
}

/// Three files a task moved out of Downloads into two folders, as its `fs.move` calls would have left them.
fn tidied(root: &str) -> Vec<Moved> {
    for folder in ["Downloads", "Pictures", "Papers"] {
        fs::create_dir(format!("{root}/{folder}")).unwrap();
    }
    let moves = [
        ("Downloads/menu.png", "Pictures/menu.png"),
        ("Downloads/lease.pdf", "Papers/lease.pdf"),
        ("Downloads/shot.png", "Pictures/shot.png"),
    ];
    moves
        .iter()
        .map(|(from, to)| {
            fs::write(format!("{root}/{to}"), from.as_bytes()).unwrap();
            Moved {
                from: format!("{root}/{from}"),
                to: format!("{root}/{to}"),
                at: now() + 1.0,
            }
        })
        .collect()
}

fn there(path: &str) -> bool {
    Path::new(path).exists()
}

// decision: HAND-735
#[test]
fn moved_files_go_back_and_can_be_moved_again() {
    let (_dir, root) = tree();
    let moves = tidied(&root);
    assert_eq!(undo::stand(&moves), Stand::Can);
    undo::back(&moves, None).unwrap();
    for m in &moves {
        assert!(there(&m.from) && !there(&m.to), "{}", m.from);
    }
    assert_eq!(undo::stand(&moves), Stand::Undone);
    // a second Undo changes nothing and says so
    assert!(undo::back(&moves, None)
        .unwrap_err()
        .ends_with("nothing was moved"));
    undo::again(&moves, None).unwrap();
    for m in &moves {
        assert!(there(&m.to) && !there(&m.from), "{}", m.to);
    }
    assert_eq!(undo::stand(&moves), Stand::Can);
    assert_eq!(undo::stand(&[]), Stand::Changed(0));
}

// decision: HAND-735
#[test]
fn a_file_changed_moved_or_whose_place_is_taken_stops_the_whole_undo() {
    let (_dir, root) = tree();
    let moves = tidied(&root);
    // the owner wrote into one after the move: its time is later than the move's
    let later = SystemTime::now() + Duration::from_secs(60);
    let f = fs::File::options().append(true).open(&moves[0].to).unwrap();
    f.set_modified(later).unwrap();
    assert_eq!(undo::stand(&moves), Stand::Changed(1));
    // he renamed another away, and something new sits where the third was
    fs::rename(&moves[1].to, format!("{root}/Papers/lease-signed.pdf")).unwrap();
    fs::write(&moves[2].from, b"new").unwrap();
    assert_eq!(undo::stand(&moves), Stand::Changed(3));
    assert!(undo::back(&moves, None).is_err());
    // nothing was moved, nothing replaced
    assert!(there(&moves[0].to) && there(&moves[2].to));
    assert_eq!(fs::read(&moves[2].from).unwrap(), b"new");
}

// decision: HAND-735
#[test]
fn a_move_the_lists_close_moves_nothing_at_all() {
    let (_dir, root) = tree();
    let moves = tidied(&root);
    // the lists close writing the second file's old place (as FERB's own folders are closed to everyone)
    let shut = moves[1].from.clone();
    let closed = move |path: &str, access: &str| {
        (path == shut && access == "write").then(|| format!("{path} is closed"))
    };
    let err = undo::back(&moves, Some(&closed)).unwrap_err();
    assert!(
        err.contains("is closed") && err.ends_with("nothing was moved"),
        "{err}"
    );
    // the one already moved back was moved again to where it had been: all or none
    for m in &moves {
        assert!(there(&m.to) && !there(&m.from), "{}", m.to);
    }
    assert_eq!(undo::stand(&moves), Stand::Can);
}

struct Bin(String);

impl TrashLocator for Bin {
    fn trash_url(&self, _near: &str, create: bool) -> Option<String> {
        if create && !Path::new(&self.0).exists() {
            fs::create_dir(&self.0).unwrap();
        }
        Some(self.0.clone())
    }
}

struct At;

impl Clock for At {
    fn now(&self) -> DateTime<FixedOffset> {
        DateTime::parse_from_rfc3339("2026-03-04T05:06:07+00:00").unwrap()
    }
    fn monotonic(&self) -> f64 {
        0.0
    }
    fn sleep_until(&self, _: DateTime<FixedOffset>) -> BoxFuture<'_, ()> {
        Box::pin(async {})
    }
}

struct Ids(Mutex<u32>);

impl IdSource for Ids {
    fn new_id(&self) -> String {
        let mut n = self.0.lock().unwrap();
        *n += 1;
        format!("rec-{:06}", *n)
    }
}

// decision: HAND-735
#[test]
fn a_made_file_goes_to_the_bin_and_comes_back_and_a_changed_one_is_left() {
    let (_dir, root) = tree();
    fs::create_dir(format!("{root}/home")).unwrap();
    let path = format!("{root}/home/notes.md");
    fs::write(&path, b"what FERB wrote").unwrap();
    let st = sys::lstat(&path).unwrap();
    let made = Made {
        path: path.clone(),
        device: st.dev,
        inode: st.ino,
        mtime_ns: st.mtime_ns() as i64,
    };
    assert!(undo::untouched(&made));
    let env = FsEnv {
        home: format!("{root}/home"),
        trash: Arc::new(Bin(format!("{root}/home/.Trash"))),
        full_disk_access: Arc::new(|| false),
    };
    let db_path = format!("{root}/ferb.db");
    ferb_store::Db::open(&db_path).unwrap().migrate().unwrap();
    let db = rusqlite::Connection::open(&db_path).unwrap();
    assert!(recovery::binned(&db, made.device, made.inode)
        .unwrap()
        .is_none());

    let t = undo::bin(&made, None, &env).unwrap();
    assert!(!there(&path));
    let record = recovery::record_trash(
        t.where_.as_deref().unwrap_or(&path),
        t.trashed_to.as_deref(),
        t.device,
        t.inode,
        "trash",
        Some("task-1"),
        &db,
        &At,
        &Ids(Mutex::new(0)),
    )
    .unwrap();
    let kept = recovery::binned(&db, made.device, made.inode)
        .unwrap()
        .expect("its Bin record, while it lies there");
    assert_eq!(kept.id, record);
    assert!(!undo::untouched(&made));

    recovery::restore(&kept.id, &db, &format!("{root}/recovery"), None, &env.home).unwrap();
    assert_eq!(fs::read(&path).unwrap(), b"what FERB wrote");
    // the same file, as it was written: Undo is offered again; its Bin record is gone
    assert!(undo::untouched(&made));
    assert!(recovery::binned(&db, made.device, made.inode)
        .unwrap()
        .is_none());

    // the owner writes into it: FERB leaves it alone
    fs::write(&path, b"his own words now").unwrap();
    assert!(!undo::untouched(&made));
    assert!(undo::bin(&made, None, &env)
        .unwrap_err()
        .ends_with("nothing was moved"));
    assert!(there(&path));
}
