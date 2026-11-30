//! DMN-623 (T-1355): FERB keeps what it last wrote to config.toml; a change by anything else is told once, with the
//! keys whose values changed; FERB's own writes, comment-only edits and an older install's first read are not.

use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::sync::Mutex;

use ferb_core::config::{changed_keys, on_outside_change, Config, WRITTEN_FILE};
use serde_json::json;

static TOLD: Mutex<Vec<(PathBuf, Vec<String>)>> = Mutex::new(Vec::new());

fn told(home: &Path) -> Vec<Vec<String>> {
    TOLD.lock()
        .unwrap()
        .iter()
        .filter(|(h, _)| h == home)
        .map(|(_, k)| k.clone())
        .collect()
}

fn home() -> tempfile::TempDir {
    on_outside_change(|home, keys| {
        TOLD.lock()
            .unwrap()
            .push((home.to_path_buf(), keys.to_vec()))
    });
    let dir = tempfile::tempdir().unwrap();
    std::fs::set_permissions(dir.path(), std::fs::Permissions::from_mode(0o700)).unwrap();
    dir
}

fn write_outside(home: &Path, text: &str) {
    let path = home.join("config.toml");
    std::fs::write(&path, text).unwrap();
    std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o600)).unwrap();
}

// decision: DMN-623
#[test]
fn a_change_by_something_else_is_told_once_with_its_keys() {
    let dir = home();
    let h = dir.path();
    Config::new(h).set("retention", "days", &json!(30)).unwrap();
    assert!(h.join(WRITTEN_FILE).exists());
    // FERB's own write, read again by another of FERB's readers: nothing to tell
    assert_eq!(
        Config::new(h).get("retention", "days").unwrap(),
        Some(json!(30))
    );
    assert!(told(h).is_empty());
    // another program changes a value and adds one
    write_outside(
        h,
        "[retention]\ndays = 1\n\n[phone]\nupload_folder = \"/tmp/x\"\n",
    );
    let cfg = Config::new(h);
    assert_eq!(cfg.get("retention", "days").unwrap(), Some(json!(1)));
    assert_eq!(
        told(h),
        vec![vec![
            "phone.upload_folder".to_string(),
            "retention.days".to_string()
        ]]
    );
    // told once: the next read of the same file says nothing
    let _ = Config::new(h).get("retention", "days").unwrap();
    assert_eq!(told(h).len(), 1);
}

// decision: DMN-623
#[test]
fn comments_and_an_older_install_are_not_told() {
    let dir = home();
    let h = dir.path();
    // an older build's config, no copy yet: the first read only records one
    write_outside(h, "[retention]\ndays = 30\n");
    let _ = Config::new(h).get("retention", "days").unwrap();
    assert!(h.join(WRITTEN_FILE).exists());
    assert!(told(h).is_empty());
    // a comment added by hand changes no value
    write_outside(h, "# mine\n[retention]\ndays = 30\n");
    let _ = Config::new(h).get("retention", "days").unwrap();
    assert!(told(h).is_empty());
}

// decision: DMN-623
#[test]
fn changed_keys_names_added_removed_and_changed_values() {
    assert_eq!(
        changed_keys("[a]\nx = 1\ny = 2\n", "[a]\nx = 1\ny = 3\n[b]\nz = true\n"),
        vec!["a.y".to_string(), "b.z".to_string()]
    );
    assert_eq!(
        changed_keys("[a]\nx = 1\n", "[a]\n"),
        vec!["a.x".to_string()]
    );
    assert!(changed_keys("[a]\nx = 1\n", "# note\n[a]\nx = 1\n").is_empty());
}
