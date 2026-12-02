//! The environment a terminal session's shell starts with: the owner's, never FERB's (HAND-730). FERB's service runs
//! with its own rebuilt environment (crate::host, ENG-7: a fixed PATH, FERB_HOME, launchd's job name), and its model
//! tools add FERB's proxy and sandbox per command (ferb-shell); none of that reaches a session.
//!
//! - **A Mac tab** gets the tab's own environment, as `ferb pty-wrap` has it from the shell that ran the hook (what
//!   that shell would have had without FERB; it never leaves the tab), less what would break the inner shell (the
//!   experiment's trap 2: VS Code's `ZDOTDIR` and `VSCODE_INJECTION`, its environment probe's
//!   `VSCODE_RESOLVING_ENVIRONMENT`) and every `FERB_*` variable.
//! - **A phone's** session gets what a terminal app's login shell starts from: the account's home, name and shell, the
//!   system's PATH (the login shell's `/etc/zprofile` builds the rest), the account's temporary folder, the language,
//!   the ssh agent launchd gives the login session; nothing else of the service's.
//!
//! Both get the session's own markers: `TERM=xterm-256color`, `COLORTERM=truecolor` (the experiment's), and
//! `FERB_SESSION_ID`, which keeps the hook from wrapping the inner shell again.

use std::ffi::{OsStr, OsString};
use std::os::unix::ffi::OsStrExt;

/// The session's own marker: the hook never wraps a shell that has it.
pub const SESSION_ID: &str = "FERB_SESSION_ID";
/// What `ferb pty-wrap` sets on the plain shell it falls back to (FERB unreachable, already a session).
pub const BYPASS: &str = "FERB_PTY_BYPASS";

/// Left out of a tab's environment: the experiment's trap 2 (VS Code's shell integration and its probe).
const DROPPED: [&str; 3] = [
    "ZDOTDIR",
    "VSCODE_INJECTION",
    "VSCODE_RESOLVING_ENVIRONMENT",
];

/// The system's PATH, as launchd and `login` give a terminal's login shell before `/etc/zprofile` (path_helper).
pub const SYSTEM_PATH: &str = "/usr/bin:/bin:/usr/sbin:/sbin";

fn pair(k: &str, v: &str) -> (OsString, OsString) {
    (OsString::from(k), OsString::from(v))
}

fn kept(name: &OsStr) -> bool {
    let b = name.as_bytes();
    !b.is_empty()
        && !b.starts_with(b"FERB_")
        && !DROPPED.iter().any(|d| d.as_bytes() == b)
        && !matches!(b, b"TERM" | b"COLORTERM")
}

fn markers(out: &mut Vec<(OsString, OsString)>, id: &str) {
    if !out.iter().any(|(k, _)| k == "LANG") {
        out.push(pair("LANG", "en_US.UTF-8"));
    }
    out.push(pair("TERM", "xterm-256color"));
    out.push(pair("COLORTERM", "truecolor"));
    out.push(pair(SESSION_ID, id));
}

/// A Mac tab's session: the tab's environment, less what would break the inner shell or is FERB's, with the markers.
pub fn for_tab(tab: Vec<(OsString, OsString)>, id: &str) -> Vec<(OsString, OsString)> {
    let mut out: Vec<(OsString, OsString)> = Vec::with_capacity(tab.len() + 4);
    for (k, v) in tab {
        if kept(&k) && !out.iter().any(|(seen, _)| *seen == k) {
            out.push((k, v));
        }
    }
    markers(&mut out, id);
    out
}

/// What a terminal app's login shell starts from on this Mac (a phone's session's base).
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Login {
    pub home: OsString,
    pub user: OsString,
    pub shell: OsString,
    /// The account's own temporary folder (`confstr(_CS_DARWIN_USER_TEMP_DIR)`).
    pub tmpdir: Option<OsString>,
    /// LANG, LC_*, TZ and `__CF_USER_TEXT_ENCODING`, as launchd gave the service.
    pub locale: Vec<(OsString, OsString)>,
    /// launchd's ssh agent for the login session (`launchctl getenv SSH_AUTH_SOCK`).
    pub ssh_auth_sock: Option<OsString>,
}

/// A phone's session: the login base with the markers.
pub fn for_phone(login: &Login, id: &str) -> Vec<(OsString, OsString)> {
    let mut out = vec![
        (OsString::from("HOME"), login.home.clone()),
        (OsString::from("USER"), login.user.clone()),
        (OsString::from("LOGNAME"), login.user.clone()),
        (OsString::from("SHELL"), login.shell.clone()),
        pair("PATH", SYSTEM_PATH),
    ];
    if let Some(t) = &login.tmpdir {
        out.push((OsString::from("TMPDIR"), t.clone()));
    }
    if let Some(s) = &login.ssh_auth_sock {
        out.push((OsString::from("SSH_AUTH_SOCK"), s.clone()));
    }
    for (k, v) in &login.locale {
        if kept(k) && !out.iter().any(|(seen, _)| seen == k) {
            out.push((k.clone(), v.clone()));
        }
    }
    markers(&mut out, id);
    out
}

/// The variables of the service's own environment a terminal's login shell also has from launchd: the language and
/// zone.
pub fn locale_of(current: impl Iterator<Item = (OsString, OsString)>) -> Vec<(OsString, OsString)> {
    current
        .filter(|(k, _)| {
            let b = k.as_bytes();
            b == b"LANG" || b == b"TZ" || b == b"__CF_USER_TEXT_ENCODING" || b.starts_with(b"LC_")
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn env(pairs: &[(&str, &str)]) -> Vec<(OsString, OsString)> {
        pairs.iter().map(|(k, v)| pair(k, v)).collect()
    }

    fn get<'a>(e: &'a [(OsString, OsString)], k: &str) -> Option<&'a OsString> {
        e.iter().find(|(n, _)| n == k).map(|(_, v)| v)
    }

    // decision: HAND-730
    #[test]
    fn a_tab_keeps_its_own_environment_without_vs_code_s_injection_or_ferb_s() {
        let tab = env(&[
            ("PATH", "/opt/homebrew/bin:/usr/bin"),
            ("SSH_AUTH_SOCK", "/private/tmp/launchd/Listeners"),
            ("TERM_PROGRAM", "vscode"),
            ("ZDOTDIR", "/Applications/Visual Studio Code.app/zsh"),
            ("VSCODE_INJECTION", "1"),
            ("VSCODE_RESOLVING_ENVIRONMENT", "1"),
            ("FERB_HOME", "/Users/o/.ferb"),
            ("FERB_PTY_BYPASS", "1"),
            ("FERB_SESSION_ID", "old"),
            ("TERM", "vt100"),
            ("LANG", "de_DE.UTF-8"),
        ]);
        let out = for_tab(tab, "abc123");
        assert_eq!(get(&out, "PATH").unwrap(), "/opt/homebrew/bin:/usr/bin");
        assert_eq!(
            get(&out, "SSH_AUTH_SOCK").unwrap(),
            "/private/tmp/launchd/Listeners"
        );
        assert_eq!(get(&out, "TERM_PROGRAM").unwrap(), "vscode");
        assert_eq!(get(&out, "LANG").unwrap(), "de_DE.UTF-8");
        for gone in [
            "ZDOTDIR",
            "VSCODE_INJECTION",
            "VSCODE_RESOLVING_ENVIRONMENT",
            "FERB_HOME",
            "FERB_PTY_BYPASS",
        ] {
            assert_eq!(get(&out, gone), None, "{gone}");
        }
        assert_eq!(get(&out, "TERM").unwrap(), "xterm-256color");
        assert_eq!(get(&out, "COLORTERM").unwrap(), "truecolor");
        assert_eq!(get(&out, "FERB_SESSION_ID").unwrap(), "abc123");
        assert_eq!(
            out.iter().filter(|(k, _)| k == "FERB_SESSION_ID").count(),
            1
        );
    }

    // decision: HAND-730
    #[test]
    fn a_phone_s_session_starts_from_the_login_base_and_nothing_of_the_service_s() {
        let service = env(&[
            ("PATH", "/usr/bin:/bin:/usr/sbin:/sbin"),
            ("FERB_HOME", "/Users/o/.ferb"),
            ("FERB_APP_BUILD", "202612020101"),
            ("XPC_SERVICE_NAME", "com.ferb.daemon"),
            ("LANG", "en_GB.UTF-8"),
            ("LC_CTYPE", "UTF-8"),
            ("__CF_USER_TEXT_ENCODING", "0x1F5:0x0:0x0"),
            ("HTTPS_PROXY", "http://127.0.0.1:9"),
        ]);
        let login = Login {
            home: "/Users/o".into(),
            user: "o".into(),
            shell: "/bin/zsh".into(),
            tmpdir: Some("/var/folders/xy/T/".into()),
            locale: locale_of(service.into_iter()),
            ssh_auth_sock: Some("/private/tmp/launchd/Listeners".into()),
        };
        let out = for_phone(&login, "s1");
        let names: Vec<String> = out
            .iter()
            .map(|(k, _)| k.to_string_lossy().into_owned())
            .collect();
        assert_eq!(
            names,
            [
                "HOME",
                "USER",
                "LOGNAME",
                "SHELL",
                "PATH",
                "TMPDIR",
                "SSH_AUTH_SOCK",
                "LANG",
                "LC_CTYPE",
                "__CF_USER_TEXT_ENCODING",
                "TERM",
                "COLORTERM",
                "FERB_SESSION_ID"
            ]
        );
        assert_eq!(get(&out, "PATH").unwrap(), SYSTEM_PATH);
        assert_eq!(get(&out, "LANG").unwrap(), "en_GB.UTF-8");
    }
}
