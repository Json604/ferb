//! The terminal sessions' hook in the owner's `~/.zshrc` (kb HAND-730): FERB.app's Settings switch adds it (`ferb setup
//! terminal-sessions on`) and removes it (`off`); `ferb uninstall` removes it too.
//!
//! The block goes at the very top of the file (the experiment's trap 1: placed lower, slow initializers like conda or
//! compinit would run twice), with the owner's tested guards: only an interactive shell on a terminal, never inside a
//! session (`FERB_SESSION_ID`) or its plain fallback (`FERB_PTY_BYPASS`), never VS Code's environment probe or a
//! `zsh -c`, never a dumb terminal, and only while FERB's program is there (`-x`, the experiment's own code: a moved or
//! deleted FERB.app leaves every shell as it was). It execs `ferb pty-wrap`, which holds the tab's session (its own PTY
//! and the tab's shell) and gives the tab a plain shell at once when FERB's service can't be reached as the tab opens.
//!
//! Removing takes out exactly the lines from the block's first marker to its last and nothing else: a file the hook
//! was added to and then removed from is byte for byte what it was. A link (a dotfiles manager's) is written through,
//! never replaced; the file keeps its permissions.

use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};

pub const START: &str = "# >>> ferb-terminal-sessions >>>";
pub const END: &str = "# <<< ferb-terminal-sessions <<<";

/// A path inside zsh's double quotes.
fn quoted(path: &Path) -> String {
    let mut out = String::new();
    for c in path.to_string_lossy().chars() {
        if matches!(c, '\\' | '"' | '$' | '`') {
            out.push('\\');
        }
        out.push(c);
    }
    out
}

/// The block for FERB's program at `program`.
pub fn block(program: &Path) -> String {
    let p = quoted(program);
    format!(
        "{START}\nif [[ -o interactive && -t 0 && -t 1 && -z \"$FERB_SESSION_ID\" && -z \"$FERB_PTY_BYPASS\" && -z \"$VSCODE_RESOLVING_ENVIRONMENT\" && -z \"$ZSH_EXECUTION_STRING\" && \"$TERM\" != \"dumb\" && -x \"{p}\" ]]; then\n  exec \"{p}\" pty-wrap\nfi\n{END}\n"
    )
}

/// Each line with its own ending, as (start, end) byte offsets.
fn lines(text: &[u8]) -> Vec<(usize, usize)> {
    let mut out = Vec::new();
    let mut at = 0;
    while at < text.len() {
        let end = text[at..]
            .iter()
            .position(|b| *b == b'\n')
            .map_or(text.len(), |i| at + i + 1);
        out.push((at, end));
        at = end;
    }
    out
}

fn is(line: &[u8], marker: &str) -> bool {
    let mut l = line;
    if l.last() == Some(&b'\n') {
        l = &l[..l.len() - 1];
    }
    if l.last() == Some(&b'\r') {
        l = &l[..l.len() - 1];
    }
    l == marker.as_bytes()
}

/// The text without FERB's block, or None when it has none. A start with no end after it is left alone (an edit of
/// the owner's: nothing of his is taken).
fn without(text: &[u8]) -> Result<Option<Vec<u8>>, String> {
    let ls = lines(text);
    let Some(first) = ls.iter().position(|(a, b)| is(&text[*a..*b], START)) else {
        return Ok(None);
    };
    let Some(last) = ls[first..]
        .iter()
        .position(|(a, b)| is(&text[*a..*b], END))
        .map(|i| first + i)
    else {
        return Err(format!(
            "FERB's block in your .zshrc has no closing line ({END}); edit it by hand"
        ));
    };
    let mut out = text[..ls[first].0].to_vec();
    out.extend_from_slice(&text[ls[last].1..]);
    Ok(Some(out))
}

/// Whether the hook is in the file now.
pub fn installed(zshrc: &Path) -> bool {
    std::fs::read(zshrc)
        .ok()
        .is_some_and(|t| lines(&t).iter().any(|(a, b)| is(&t[*a..*b], START)))
}

/// Where the file's bytes live: a link is written through to its target.
fn target(zshrc: &Path) -> PathBuf {
    match std::fs::symlink_metadata(zshrc) {
        Ok(m) if m.file_type().is_symlink() => {
            std::fs::canonicalize(zshrc).unwrap_or_else(|_| zshrc.to_path_buf())
        }
        _ => zshrc.to_path_buf(),
    }
}

/// Writes the file whole through a temporary file beside it, keeping its permissions (a new file: 0644).
fn write(zshrc: &Path, bytes: &[u8]) -> Result<(), String> {
    let path = target(zshrc);
    let dir = path
        .parent()
        .ok_or_else(|| format!("{} has no folder", path.display()))?;
    let mode = std::fs::metadata(&path)
        .map(|m| m.permissions().mode() & 0o7777)
        .unwrap_or(0o644);
    let name = path
        .file_name()
        .map(|n| n.to_string_lossy().into_owned())
        .unwrap_or_else(|| ".zshrc".into());
    let tmp = dir.join(format!(".{name}.ferb-{}", std::process::id()));
    let done = (|| -> std::io::Result<()> {
        std::fs::write(&tmp, bytes)?;
        std::fs::set_permissions(&tmp, std::fs::Permissions::from_mode(mode))?;
        std::fs::rename(&tmp, &path)
    })();
    if let Err(e) = done {
        let _ = std::fs::remove_file(&tmp);
        return Err(format!("couldn't write {}: {e}", path.display()));
    }
    Ok(())
}

fn read(zshrc: &Path) -> Result<Vec<u8>, String> {
    match std::fs::read(zshrc) {
        Ok(t) => Ok(t),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(Vec::new()),
        Err(e) => Err(format!("couldn't read {}: {e}", zshrc.display())),
    }
}

/// Puts the hook at the top of the file (an older block anywhere is replaced). True when the file changed.
pub fn install(zshrc: &Path, program: &Path) -> Result<bool, String> {
    let existed = zshrc.exists();
    let text = read(zshrc)?;
    let rest = without(&text)?.unwrap_or_else(|| text.clone());
    let mut out = block(program).into_bytes();
    out.extend_from_slice(&rest);
    if existed && out == text {
        return Ok(false);
    }
    write(zshrc, &out)?;
    Ok(true)
}

/// Takes the hook out of the file, exactly its lines. True when the file changed (false: it had none, or there is no
/// file).
pub fn remove(zshrc: &Path) -> Result<bool, String> {
    if !zshrc.exists() {
        return Ok(false);
    }
    let text = read(zshrc)?;
    match without(&text)? {
        None => Ok(false),
        Some(out) => {
            write(zshrc, &out)?;
            Ok(true)
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const PROGRAM: &str = "/Applications/FERB.app/Contents/Resources/bin/ferb";

    // decision: HAND-730
    #[test]
    fn the_block_is_the_owner_s_tested_guard_at_the_top() {
        let b = block(Path::new(PROGRAM));
        let lines: Vec<&str> = b.lines().collect();
        assert_eq!(lines.len(), 5);
        assert_eq!(lines[0], START);
        assert_eq!(
            lines[1],
            "if [[ -o interactive && -t 0 && -t 1 && -z \"$FERB_SESSION_ID\" && -z \"$FERB_PTY_BYPASS\" && -z \"$VSCODE_RESOLVING_ENVIRONMENT\" && -z \"$ZSH_EXECUTION_STRING\" && \"$TERM\" != \"dumb\" && -x \"/Applications/FERB.app/Contents/Resources/bin/ferb\" ]]; then"
        );
        assert_eq!(
            lines[2],
            "  exec \"/Applications/FERB.app/Contents/Resources/bin/ferb\" pty-wrap"
        );
        assert_eq!(lines[3], "fi");
        assert_eq!(lines[4], END);
        assert!(b.ends_with('\n'));
        assert_eq!(quoted(Path::new("/a b/$x\"`\\")), "/a b/\\$x\\\"\\`\\\\");
    }

    // decision: HAND-730
    #[test]
    fn added_then_removed_leaves_the_file_byte_for_byte() {
        let dir = tempfile::tempdir().unwrap();
        let rc = dir.path().join(".zshrc");
        let original: &[u8] =
            b"# p10k instant prompt\r\nexport PATH=\"$HOME/.local/bin:$PATH\"\n\n\nalias ll='ls -l'\n\xff\xfe no newline at the end";
        std::fs::write(&rc, original).unwrap();
        std::fs::set_permissions(&rc, std::fs::Permissions::from_mode(0o600)).unwrap();
        assert!(!installed(&rc));
        assert!(install(&rc, Path::new(PROGRAM)).unwrap());
        let with = std::fs::read(&rc).unwrap();
        assert!(
            with.starts_with(block(Path::new(PROGRAM)).as_bytes()),
            "at the very top"
        );
        assert!(with.ends_with(original));
        assert!(installed(&rc));
        assert!(
            !install(&rc, Path::new(PROGRAM)).unwrap(),
            "already there: unchanged"
        );
        assert_eq!(
            std::fs::metadata(&rc).unwrap().permissions().mode() & 0o777,
            0o600
        );
        assert!(remove(&rc).unwrap());
        assert_eq!(std::fs::read(&rc).unwrap(), original);
        assert!(!remove(&rc).unwrap(), "nothing left to take");
        assert_eq!(std::fs::read(&rc).unwrap(), original);
    }

    // decision: HAND-730
    #[test]
    fn a_block_he_moved_is_replaced_at_the_top_and_nothing_of_his_is_taken() {
        let dir = tempfile::tempdir().unwrap();
        let rc = dir.path().join(".zshrc");
        let old = block(Path::new("/old/FERB.app/Contents/Resources/bin/ferb"));
        let mine = "export A=1\n";
        std::fs::write(&rc, format!("{mine}{old}export B=2\n")).unwrap();
        assert!(install(&rc, Path::new(PROGRAM)).unwrap());
        let text = std::fs::read_to_string(&rc).unwrap();
        assert_eq!(
            text,
            format!("{}{mine}export B=2\n", block(Path::new(PROGRAM)))
        );
        assert!(remove(&rc).unwrap());
        assert_eq!(
            std::fs::read_to_string(&rc).unwrap(),
            "export A=1\nexport B=2\n"
        );
        // a start with no end: nothing is touched
        let broken = format!("{START}\necho mine\n");
        std::fs::write(&rc, &broken).unwrap();
        assert!(remove(&rc).is_err());
        assert!(install(&rc, Path::new(PROGRAM)).is_err());
        assert_eq!(std::fs::read_to_string(&rc).unwrap(), broken);
    }

    // decision: HAND-730
    #[test]
    fn a_new_file_and_a_linked_one() {
        let dir = tempfile::tempdir().unwrap();
        let rc = dir.path().join(".zshrc");
        assert!(!remove(&rc).unwrap(), "no file: nothing to do");
        assert!(!rc.exists());
        assert!(install(&rc, Path::new(PROGRAM)).unwrap());
        assert_eq!(
            std::fs::read_to_string(&rc).unwrap(),
            block(Path::new(PROGRAM))
        );
        assert!(remove(&rc).unwrap());
        assert_eq!(std::fs::read(&rc).unwrap(), b"");
        // a dotfiles manager's link stays a link; its target gets the block
        let real = dir.path().join("dotfiles-zshrc");
        std::fs::write(&real, "export C=3\n").unwrap();
        let link = dir.path().join(".zshrc-linked");
        std::os::unix::fs::symlink(&real, &link).unwrap();
        assert!(install(&link, Path::new(PROGRAM)).unwrap());
        assert!(std::fs::symlink_metadata(&link)
            .unwrap()
            .file_type()
            .is_symlink());
        assert!(installed(&real));
        assert!(remove(&link).unwrap());
        assert_eq!(std::fs::read_to_string(&real).unwrap(), "export C=3\n");
    }
}
