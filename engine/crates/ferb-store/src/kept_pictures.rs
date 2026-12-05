//! Kept pictures (migration 0074, ORCH-832): a picture FERB showed the owner that he asked or implied to keep, or kept
//! with its Keep. The bytes are a file of their own, `pictures/<id>` in FERB's data (the folder owner-only, 0700; the
//! file 0600), never in the database; the row holds only its id, type, size and the turn (request) and task it came
//! from. It goes with its turn ([`remove_requests`]: data.delete, the end of a temporary chat).

use std::fs;
use std::io::Write;
use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
use std::path::{Path, PathBuf};

use rusqlite::{params, params_from_iter, Connection, OptionalExtension};

use crate::{Error, Result};

/// The folder of kept pictures in FERB's data (`home`, where ferb.db is).
pub fn folder(home: &Path) -> PathBuf {
    home.join("pictures")
}

/// A picture id names a file only when it is plain: letters, digits, `-` and `_` (never a path).
fn plain_id(id: &str) -> Result<&str> {
    let ok = !id.is_empty()
        && id.len() <= 128
        && id
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || c == '-' || c == '_');
    if ok {
        Ok(id)
    } else {
        Err(Error::Value("not a picture id".into()))
    }
}

/// What a kept picture's row says of it.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Kept {
    pub id: String,
    pub request_id: String,
    pub task_id: String,
    pub approval_id: Option<String>,
    pub mime: String,
}

/// Keep `bytes` as the picture `k.id`: the file first (written whole, then moved in place), then its row. Keeping a
/// picture already kept changes nothing.
pub fn keep(conn: &Connection, home: &Path, k: &Kept, bytes: &[u8], at: &str) -> Result<()> {
    let id = plain_id(&k.id)?;
    if is_kept(conn, id)? {
        return Ok(());
    }
    let dir = folder(home);
    fs::create_dir_all(&dir)?;
    fs::set_permissions(&dir, fs::Permissions::from_mode(0o700))?;
    let tmp = dir.join(format!(".{id}.part"));
    let _ = fs::remove_file(&tmp);
    {
        let mut f = fs::OpenOptions::new()
            .write(true)
            .create_new(true)
            .mode(0o600)
            .open(&tmp)?;
        f.write_all(bytes)?;
        f.sync_all()?;
    }
    fs::rename(&tmp, dir.join(id))?;
    conn.execute(
        "INSERT OR IGNORE INTO kept_pictures (id, request_id, task_id, approval_id, mime, size, kept_at) \
         VALUES (?, ?, ?, ?, ?, ?, ?)",
        params![
            id,
            k.request_id,
            k.task_id,
            k.approval_id,
            k.mime,
            i64::try_from(bytes.len()).unwrap_or(i64::MAX),
            at
        ],
    )?;
    Ok(())
}

pub fn is_kept(conn: &Connection, id: &str) -> Result<bool> {
    Ok(conn
        .query_row("SELECT 1 FROM kept_pictures WHERE id = ?", [id], |_| Ok(()))
        .optional()?
        .is_some())
}

/// A kept picture's bytes and type; None when it isn't kept (or its file is gone).
pub fn get(conn: &Connection, home: &Path, id: &str) -> Result<Option<(Vec<u8>, String)>> {
    let Ok(id) = plain_id(id) else {
        return Ok(None);
    };
    let mime: Option<String> = conn
        .query_row("SELECT mime FROM kept_pictures WHERE id = ?", [id], |r| {
            r.get(0)
        })
        .optional()?;
    let Some(mime) = mime else {
        return Ok(None);
    };
    match fs::read(folder(home).join(id)) {
        Ok(bytes) => Ok(Some((bytes, mime))),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(None),
        Err(e) => Err(e.into()),
    }
}

/// The pictures kept for any of `requests` (turns).
pub fn of_requests(conn: &Connection, requests: &[String]) -> Result<Vec<String>> {
    if requests.is_empty() {
        return Ok(Vec::new());
    }
    let marks = vec!["?"; requests.len()].join(",");
    let mut stmt = conn.prepare(&format!(
        "SELECT id FROM kept_pictures WHERE request_id IN ({marks}) ORDER BY id"
    ))?;
    let rows = stmt.query_map(params_from_iter(requests.iter()), |r| r.get::<_, String>(0))?;
    Ok(rows.collect::<rusqlite::Result<Vec<_>>>()?)
}

/// Remove the pictures kept for `requests`: each file, then its row (a file that can't go keeps its row). How many
/// went.
pub fn remove_requests(conn: &Connection, home: &Path, requests: &[String]) -> Result<usize> {
    let mut gone = 0;
    for id in of_requests(conn, requests)? {
        let removed = match plain_id(&id) {
            Ok(id) => match fs::remove_file(folder(home).join(id)) {
                Ok(()) => true,
                Err(e) => e.kind() == std::io::ErrorKind::NotFound,
            },
            Err(_) => true,
        };
        if removed {
            gone += conn.execute("DELETE FROM kept_pictures WHERE id = ?", [&id])?;
        }
    }
    Ok(gone)
}

/// The requests of every kept picture whose request id `test` picks (the temporary chat's own).
pub fn requests_where(conn: &Connection, test: impl Fn(&str) -> bool) -> Result<Vec<String>> {
    let mut stmt = conn.prepare("SELECT DISTINCT request_id FROM kept_pictures")?;
    let rows = stmt.query_map([], |r| r.get::<_, String>(0))?;
    Ok(rows
        .collect::<rusqlite::Result<Vec<_>>>()?
        .into_iter()
        .filter(|r| test(r))
        .collect())
}

#[cfg(test)]
mod tests {
    use super::*;

    // decision: ORCH-832
    #[test]
    fn a_kept_picture_is_an_owner_only_file_and_goes_with_its_turn() {
        let dir = tempfile::tempdir().unwrap();
        let db = crate::Db::open(dir.path().join("ferb.db")).unwrap();
        db.migrate().unwrap();
        let k = Kept {
            id: "pic-1".into(),
            request_id: "r1".into(),
            task_id: "t1".into(),
            approval_id: None,
            mime: "image/jpeg".into(),
        };
        keep(db.conn(), dir.path(), &k, b"jpeg", "2026-12-05T10:00:00").unwrap();
        keep(db.conn(), dir.path(), &k, b"jpeg", "2026-12-05T10:00:01").unwrap();
        let file = folder(dir.path()).join("pic-1");
        assert_eq!(
            fs::metadata(&file).unwrap().permissions().mode() & 0o777,
            0o600
        );
        assert_eq!(
            fs::metadata(folder(dir.path()))
                .unwrap()
                .permissions()
                .mode()
                & 0o777,
            0o700
        );
        assert_eq!(
            get(db.conn(), dir.path(), "pic-1").unwrap(),
            Some((b"jpeg".to_vec(), "image/jpeg".to_string()))
        );
        // the database holds no byte of it
        let stored: i64 = db
            .conn()
            .query_row(
                "SELECT size FROM kept_pictures WHERE id = 'pic-1'",
                [],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(stored, 4);
        assert!(get(db.conn(), dir.path(), "../ferb.db").unwrap().is_none());
        assert!(keep(
            db.conn(),
            dir.path(),
            &Kept {
                id: "../x".into(),
                ..k.clone()
            },
            b"x",
            "now"
        )
        .is_err());
        assert_eq!(
            remove_requests(db.conn(), dir.path(), &["r2".into()]).unwrap(),
            0
        );
        assert_eq!(
            remove_requests(db.conn(), dir.path(), &["r1".into()]).unwrap(),
            1
        );
        assert!(!file.exists());
        assert!(get(db.conn(), dir.path(), "pic-1").unwrap().is_none());
    }
}
