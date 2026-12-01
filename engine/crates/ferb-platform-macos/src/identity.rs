//! The Mac's part of FERB's identity storage: the launcher of the pinned, signed secret helper
//! (`ferb-secrets`, which keeps values in the login Keychain), and where Chrome keeps its profiles. The
//! protocol, the refusals' meaning and the owner-secrets rules are `ferb-identity`'s; this is
//! `ferb/identity/helper.py:29-47` only.
//!
//! - The helper is `<home>/bin/ferb-secrets`, and before every use `/usr/bin/codesign --verify
//!   --strict -R=<pin>` must accept it, where the pin is the requirement text setup wrote to
//!   `<home>/bin/ferb-secrets.requirement` (`ferb/device/install.py:849-923`: a certificate, or
//!   the exact code hash). No pin, no file or a refused signature means no run; there is no
//!   unsigned fallback and no other way to choose the program (`helper.py:29-38`).
//! - A value travels only on the child's stdin and stdout pipes: never in argv, never in the
//!   environment. stderr is discarded. The child gets a scrubbed environment (see [`PASSED_ENV`]).
//! - The program that runs is held to the pin too, not only the file that was checked. Fixed
//!   against Python (ENG-6, `helper.py:29-43`): Python checks the file with `codesign`, then starts
//!   it by its path, so a file swapped in between ran and was handed the request. macOS cannot
//!   start a program from an open file (it has no `fexecve`), so checking an open file and then
//!   running it is not possible; what it can do is check the program the kernel loaded. The helper
//!   is started suspended (`POSIX_SPAWN_START_SUSPENDED`): its program is loaded and its code
//!   signature attached, but it runs no instruction. Its running code is then checked against the
//!   pin by the Security framework (`SecCodeCheckValidity` on the child's pid, which reads the
//!   kernel's record of the loaded code and is "secure against attempts to modify the file system
//!   source"). Only then is it resumed and given the request; otherwise it is killed, unread and
//!   unrun, and the call is refused as a refused signature is. The pid cannot name another process
//!   meanwhile: this process is its parent and has not reaped it.
//! - Which helper and which pin (security audit 2026-11-29, A2): a daemon or `ferb` program inside FERB.app runs the
//!   helper inside that same FERB.app (`Contents/Helpers/ferb-secrets`), held to a pin made from this program's own
//!   signature: the helper's identifier, FERB's Developer ID team this program is signed by, and the Info.plist mark
//!   only the helper that checks its caller carries (an ad-hoc build: the helper's code hash as FERB.app's own
//!   signature seals it). Nothing in FERB's home is read for it: before, the program and its pin were both files in
//!   `~/.ferb/bin`, which any program running as the owner could swap together. Only a daemon run from a checkout's
//!   build folder still runs `<home>/bin/ferb-secrets` with setup's pin file.
//! - The request goes on one end of a socket pair, not a pipe: the helper asks the kernel who is on the other end
//!   and answers only FERB's own signed programs (A1, `engine/runtime/identity/secret_helper.swift`).
//! - Over XPC (DMN-624, T-1356): a daemon that launchd gave the secrets helper's Mach service, and that runs FERB.app's
//!   own helper, starts it with `--xpc` and puts only a one-time nonce on its stdin; the request and the reply go over
//!   XPC, every message held to the helper's signature on the daemon's side and to the daemon's on the helper's, and
//!   only the process the daemon started may claim its request (`secrets_xpc`). Every other run (`ferb`'s `present`,
//!   a checkout's daemon, a Mac whose service still runs an older definition, a listener that ended) is the stdin path
//!   above, unchanged ([`SignedHelper::over_xpc`]).

use std::{
    ffi::{CString, OsString},
    fs,
    io::{self, Read, Write},
    os::{
        fd::{AsRawFd, FromRawFd, OwnedFd},
        unix::ffi::OsStrExt,
    },
    path::{Path, PathBuf},
    process::{Command, Stdio},
    ptr,
    sync::Arc,
};

use ferb_identity::{
    helper::{Helper, Launcher},
    owner_secrets::{OwnerSecrets, Places},
    py, Error, Result,
};
use zeroize::Zeroizing;

use crate::security::{own_team, running_code_satisfies, SecurityFramework};
use ferb_rpc::app_peer::{mode_of_this_process, Mode, Security};

/// `helper.py:34`. An absolute path: `PATH` is never searched for the verifier.
const CODESIGN: &str = "/usr/bin/codesign";
/// Where setup writes the pin, beside the helper (`helper.py:32`).
const PIN_FILE: &str = "ferb-secrets.requirement";
const UNAVAILABLE: &str = "the signed secret helper is unavailable; owner setup is required";
/// Why a helper that isn't the pinned code is refused (fix 8's alert hears it from the failure hook).
pub const NOT_PINNED: &str = ferb_identity::helper::HELPER_NOT_PINNED;
/// Where the helper is inside FERB.app.
pub const BUNDLED_HELPER: &str = "Contents/Helpers/ferb-secrets";
/// The helper's signing identifier.
pub const HELPER_ID: &str = "com.ferb.secrets";
/// The Info.plist key only the helper that checks its caller has (A1); its designated requirement names it too, so an
/// older signed helper is trusted by no item it re-saved.
pub const CALLER_CHECKED: &str = "FERBCallerChecked";

/// The only environment the helper and `codesign` get: where the login keychain is found and
/// what Foundation reads at start. Python's `subprocess.run` hands the daemon's whole environment
/// on (`helper.py:42`); nothing FERB needs from the helper depends on the rest, and a provider
/// key in the daemon's environment has no business in a child (decision: GATE-630).
pub const PASSED_ENV: [&str; 5] = [
    "HOME",
    "USER",
    "LOGNAME",
    "TMPDIR",
    "__CF_USER_TEXT_ENCODING",
];

/// The Mac's [`Launcher`]: `codesign` against the pin, then the helper as a child process.
#[derive(Clone, Debug, Default)]
pub struct SignedHelper {
    /// The FERB.app this program runs from, whose own helper it runs (A2); `None`: a checkout's, from FERB's home.
    bundle: Option<PathBuf>,
    /// The daemon's XPC end for the helper (DMN-624); `None`: the helper is run by its stdin.
    channel: Option<Arc<crate::secrets_xpc::Channel>>,
}

impl SignedHelper {
    /// The helper this program runs: its own FERB.app's when it runs from one, else the one in `home`.
    pub fn for_this_process(home: &Path) -> SignedHelper {
        match mode_of_this_process(home) {
            Mode::Bundled(app) => SignedHelper::bundled(app),
            _ => SignedHelper::default(),
        }
    }

    /// The helper reaches this daemon over `channel` (DMN-624) while it serves, when this is FERB.app's own helper.
    pub fn with_channel(
        mut self,
        channel: Option<Arc<crate::secrets_xpc::Channel>>,
    ) -> SignedHelper {
        self.channel = channel;
        self
    }

    /// Which way a run goes (DMN-624): over XPC only for FERB.app's own helper (it finds the daemon's signature beside
    /// it) with a channel whose listener still runs; else by its stdin.
    pub fn over_xpc(&self) -> Option<&Arc<crate::secrets_xpc::Channel>> {
        self.bundle.as_ref()?;
        self.channel.as_ref().filter(|c| c.serving())
    }

    /// The helper inside the FERB.app at `app`, pinned by this program's own signature (tests name their own bundle).
    pub fn bundled(app: impl Into<PathBuf>) -> SignedHelper {
        SignedHelper {
            bundle: Some(app.into()),
            channel: None,
        }
    }

    /// The pin this program holds its FERB.app's helper to; `None` when it can't be made (refused, as no pin is).
    fn bundled_pin(&self, app: &Path) -> Option<String> {
        bundled_pin(own_team().as_deref(), app)
    }
}

/// The pin of the helper inside `app` for a program signed by `team` (A2): its identifier, the team, and the mark only
/// the helper that checks its caller has; with no team (an ad-hoc build), its exact code as `app`'s signature seals
/// it.
pub fn bundled_pin(team: Option<&str>, app: &Path) -> Option<String> {
    match team {
        Some(team) if !team.is_empty() && team.chars().all(|c| c.is_ascii_alphanumeric()) => Some(format!(
            "identifier \"{HELPER_ID}\" and anchor apple generic and certificate leaf[subject.OU] = \"{team}\" and \
             info[{CALLER_CHECKED}] = \"1\""
        )),
        Some(_) => None,
        None => sealed_cdhash(app, "Helpers/ferb-secrets").map(|hash| format!("cdhash H\"{hash}\"")),
    }
}

/// The code hash `app`'s own signature seals for `nested` (its CodeResources' `files2`), lowercase hex.
pub fn sealed_cdhash(app: &Path, nested: &str) -> Option<String> {
    let seal = plist::Value::from_file(app.join("Contents/_CodeSignature/CodeResources")).ok()?;
    let data = seal
        .as_dictionary()?
        .get("files2")?
        .as_dictionary()?
        .get(nested)?
        .as_dictionary()?
        .get("cdhash")?
        .as_data()?;
    Some(data.iter().map(|b| format!("{b:02x}")).collect())
}

/// The helper of the FERB home `home`, verified and run as the Mac does: this program's own FERB.app's helper when it
/// runs from one.
pub fn helper(home: impl Into<PathBuf>) -> Helper {
    helper_over(home, None)
}

/// [`helper`], reaching the daemon over `channel` when the daemon listens for it (DMN-624; `SignedHelper::over_xpc`).
pub fn helper_over(
    home: impl Into<PathBuf>,
    channel: Option<Arc<crate::secrets_xpc::Channel>>,
) -> Helper {
    let home = home.into();
    let launcher = SignedHelper::for_this_process(&home).with_channel(channel);
    Helper::new(home, Arc::new(launcher))
}

/// The store Python's `OwnerSecrets(home)` is: values through the signed helper of `home`.
pub fn owner_secrets(home: &Path, places: Arc<dyn Places>) -> OwnerSecrets {
    OwnerSecrets::with_keychain(home, Arc::new(helper(home)), places)
}

/// `seed.py:9`: `~/Library/Application Support/Google/Chrome`.
pub fn chrome_data() -> PathBuf {
    std::env::home_dir()
        .unwrap_or_default()
        .join("Library/Application Support/Google/Chrome")
}

impl Launcher for SignedHelper {
    /// `helper.py:29-38`: the helper's path, only once `codesign` accepted it against the pin.
    fn verified(&self, home: &Path) -> Result<PathBuf> {
        let (binary, pin) = match &self.bundle {
            Some(app) => {
                let binary = app.join(BUNDLED_HELPER);
                if !binary.is_file() {
                    return Err(Error::Refused(UNAVAILABLE.into()));
                }
                let pin = self
                    .bundled_pin(app)
                    .ok_or_else(|| Error::Refused(NOT_PINNED.into()))?;
                (binary, pin)
            }
            None => {
                let binary = home.join("bin").join("ferb-secrets");
                let requirement = home.join("bin").join(PIN_FILE);
                if !binary.is_file() || !requirement.is_file() {
                    return Err(Error::Refused(UNAVAILABLE.into()));
                }
                (binary, fs::read_to_string(&requirement)?)
            }
        };
        let mut check = Command::new(CODESIGN);
        check
            .args(codesign_args(&pin, &binary))
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null());
        scrub_env(&mut check);
        if !check.status()?.success() {
            return Err(Error::Refused(NOT_PINNED.into()));
        }
        Ok(binary)
    }

    /// The helper `verified` accepted, held to the same pin once it is loaded and before it runs
    /// (see the module's notes). A program that is not the pinned code is killed before it runs
    /// and the answer is `Error::Refused`, carried in the `io::Error` (`ferb_identity::Error`'s
    /// `From<io::Error>` gives it back as the refusal).
    fn run(&self, program: &Path, body: &[u8]) -> io::Result<(bool, Zeroizing<Vec<u8>>)> {
        let pin = match &self.bundle {
            Some(app) => self.bundled_pin(app).ok_or_else(|| refused(NOT_PINNED))?,
            // the pin as it is now, read beside the program, as `verified` read it
            None => program
                .parent()
                .map(|bin| bin.join(PIN_FILE))
                .and_then(|file| fs::read_to_string(file).ok())
                .ok_or_else(|| refused(UNAVAILABLE))?,
        };
        match self.over_xpc() {
            Some(channel) => run_over_xpc(program, &pin, body, channel),
            None => run(program, &pin, body),
        }
    }
}

fn refused(message: &str) -> io::Error {
    io::Error::other(Error::Refused(message.into()))
}

/// `codesign`'s arguments (`helper.py:34`): the pin as one argument, never through a shell.
fn codesign_args(pin: &str, binary: &Path) -> Vec<OsString> {
    vec![
        "--verify".into(),
        "--strict".into(),
        format!("-R={}", py::strip(pin)).into(),
        binary.as_os_str().to_owned(),
    ]
}

fn scrub_env(command: &mut Command) {
    command.env_clear();
    for name in PASSED_ENV {
        if let Some(value) = std::env::var_os(name) {
            command.env(name, value);
        }
    }
}

/// `helper.py:41-47`: run the helper with the request on its stdin; whether it failed (any exit
/// but 0, a signal included) and what it wrote on stdout. No argument, private pipes, stderr
/// discarded, only the three standard descriptors inherited (Python's `close_fds=True`). The
/// request is written only once the started program is known to be the pinned code.
fn run(binary: &Path, pin: &str, body: &[u8]) -> io::Result<(bool, Zeroizing<Vec<u8>>)> {
    let requirement = SecurityFramework
        .requirement(py::strip(pin))
        .ok_or_else(|| refused(NOT_PINNED))?;
    let mut child = Suspended::spawn(binary)?;
    if !running_code_satisfies(child.pid, &requirement) {
        return Err(refused(NOT_PINNED)); // `child` is killed and reaped as it drops, never resumed
    }
    // The whole request is on the socket, and this end shut for writing, before the helper runs a single instruction:
    // the helper asks the kernel who is on the other end of its stdin first thing, and the kernel names the program that
    // last sent on it (GATE-630). Resumed first and written after, the helper found no peer and refused FERB itself (the
    // owner's Developer ID build, 2026-11-29). The socket's send buffer is made to hold the whole request.
    let stdin = child.stdin.take().expect("stdin is a socket");
    let room = libc::c_int::try_from(body.len() + 4096).unwrap_or(libc::c_int::MAX);
    // SAFETY: an open socket and a c_int option value of the size passed.
    unsafe {
        libc::setsockopt(
            stdin.as_raw_fd(),
            libc::SOL_SOCKET,
            libc::SO_SNDBUF,
            (&raw const room).cast(),
            std::mem::size_of::<libc::c_int>() as libc::socklen_t,
        );
    }
    let mut writer = fs::File::from(stdin);
    // A helper that exits without reading closes the socket: as in Python's `communicate`, that is not an error of its
    // own; the exit code says it.
    let _ = writer.write_all(body);
    // SAFETY: an open socket; SHUT_WR only ends this end's sending.
    unsafe { libc::shutdown(writer.as_raw_fd(), libc::SHUT_WR) };
    child.resume()?;
    let mut stdout = fs::File::from(child.stdout.take().expect("stdout is piped"));
    let reply = read_all(&mut stdout);
    // this end stays open until the helper is done: a closed peer has no token to name
    drop(writer);
    let status = child.wait()?;
    Ok((!status, reply?))
}

/// DMN-624: the helper started with `--xpc`, held to the pin before it runs as on the stdin path; its stdin carries only
/// the run's nonce, and the request and reply go over XPC to the process this daemon started (`secrets_xpc`). When no
/// reply came over XPC (the helper couldn't reach the daemon, or was refused), what it wrote on stdout (its error, never a
/// value: it writes a value only over XPC) is the reply, as a failure.
fn run_over_xpc(
    binary: &Path,
    pin: &str,
    body: &[u8],
    channel: &crate::secrets_xpc::Channel,
) -> io::Result<(bool, Zeroizing<Vec<u8>>)> {
    let requirement = SecurityFramework
        .requirement(py::strip(pin))
        .ok_or_else(|| refused(NOT_PINNED))?;
    let mut child = Suspended::spawn_with(binary, &[crate::secrets_xpc::XPC_ARG])?;
    if !running_code_satisfies(child.pid, &requirement) {
        return Err(refused(NOT_PINNED)); // killed and reaped as it drops, never resumed, its request never opened
    }
    let ticket = channel.expect(child.pid, body);
    let stdin = child.stdin.take().expect("stdin is a socket");
    let mut writer = fs::File::from(stdin);
    let _ = writer.write_all(ticket.nonce().as_bytes());
    drop(writer); // the helper reads its stdin to its end
    child.resume()?;
    let mut stdout = fs::File::from(child.stdout.take().expect("stdout is piped"));
    let printed = read_all(&mut stdout);
    let ok = child.wait()?;
    match ticket.reply() {
        Some(reply) => Ok((!ok, reply)),
        None => Ok((true, printed?)),
    }
}

/// A child started suspended: it has run no instruction until `resume`. Killed and reaped if it is
/// dropped before `wait`.
struct Suspended {
    pid: libc::pid_t,
    stdin: Option<OwnedFd>,
    stdout: Option<OwnedFd>,
    reaped: bool,
}

/// A connected socket pair (the helper's stdin, A1: the helper asks the kernel who is on this end), both
/// close-on-exec; this end never raises SIGPIPE when the helper has gone.
fn socket_pair() -> io::Result<(OwnedFd, OwnedFd)> {
    let mut fds = [0; 2];
    // SAFETY: `fds` is a valid place for two descriptors.
    if unsafe { libc::socketpair(libc::AF_UNIX, libc::SOCK_STREAM, 0, fds.as_mut_ptr()) } != 0 {
        return Err(io::Error::last_os_error());
    }
    // SAFETY: `socketpair` succeeded, so both are open descriptors this code alone owns.
    let (ours, theirs) = unsafe { (OwnedFd::from_raw_fd(fds[0]), OwnedFd::from_raw_fd(fds[1])) };
    for fd in [&ours, &theirs] {
        // SAFETY: an open descriptor; F_SETFD only sets its close-on-exec flag.
        if unsafe { libc::fcntl(fd.as_raw_fd(), libc::F_SETFD, libc::FD_CLOEXEC) } != 0 {
            return Err(io::Error::last_os_error());
        }
    }
    let on: libc::c_int = 1;
    // SAFETY: an open socket and a c_int option value of the size passed.
    unsafe {
        libc::setsockopt(
            ours.as_raw_fd(),
            libc::SOL_SOCKET,
            libc::SO_NOSIGPIPE,
            (&raw const on).cast(),
            std::mem::size_of::<libc::c_int>() as libc::socklen_t,
        )
    };
    Ok((theirs, ours))
}

/// A descriptor pair from `pipe`, both close-on-exec (only the dups the spawn makes reach the
/// child).
fn pipe() -> io::Result<(OwnedFd, OwnedFd)> {
    let mut fds = [0; 2];
    // SAFETY: `fds` is a valid place for two descriptors.
    if unsafe { libc::pipe(fds.as_mut_ptr()) } != 0 {
        return Err(io::Error::last_os_error());
    }
    // SAFETY: `pipe` succeeded, so both are open descriptors this code alone owns.
    let (read, write) = unsafe { (OwnedFd::from_raw_fd(fds[0]), OwnedFd::from_raw_fd(fds[1])) };
    for fd in [&read, &write] {
        // SAFETY: an open descriptor; F_SETFD only sets its close-on-exec flag.
        if unsafe { libc::fcntl(fd.as_raw_fd(), libc::F_SETFD, libc::FD_CLOEXEC) } != 0 {
            return Err(io::Error::last_os_error());
        }
    }
    Ok((read, write))
}

/// `posix_spawn`'s answer: 0, or the error number.
fn spawned(code: libc::c_int) -> io::Result<()> {
    if code == 0 {
        Ok(())
    } else {
        Err(io::Error::from_raw_os_error(code))
    }
}

impl Suspended {
    fn spawn(binary: &Path) -> io::Result<Suspended> {
        Suspended::spawn_with(binary, &[])
    }

    /// Started with `args` after its path (never a value: those go on its stdin or over XPC).
    fn spawn_with(binary: &Path, args: &[&str]) -> io::Result<Suspended> {
        let path = CString::new(binary.as_os_str().as_bytes())?;
        let args: Vec<CString> = args
            .iter()
            .map(|a| CString::new(*a))
            .collect::<std::result::Result<_, _>>()?;
        let env: Vec<CString> = PASSED_ENV
            .iter()
            .filter_map(|name| {
                let value = std::env::var_os(name)?;
                let mut entry = format!("{name}=").into_bytes();
                entry.extend_from_slice(value.as_bytes());
                CString::new(entry).ok()
            })
            .collect();
        let mut argv: Vec<*mut libc::c_char> = vec![path.as_ptr().cast_mut()];
        argv.extend(args.iter().map(|a| a.as_ptr().cast_mut()));
        argv.push(ptr::null_mut());
        let mut envp: Vec<*mut libc::c_char> = env.iter().map(|e| e.as_ptr().cast_mut()).collect();
        envp.push(ptr::null_mut());
        let (stdin_read, stdin_write) = socket_pair()?;
        let (stdout_read, stdout_write) = pipe()?;
        let null = c"/dev/null";
        let mut actions: libc::posix_spawn_file_actions_t = ptr::null_mut();
        let mut attributes: libc::posix_spawnattr_t = ptr::null_mut();
        // SAFETY: each init gets a valid place for its object; each is destroyed below, once.
        spawned(unsafe { libc::posix_spawn_file_actions_init(&mut actions) })?;
        // SAFETY: as above.
        if let Err(e) = spawned(unsafe { libc::posix_spawnattr_init(&mut attributes) }) {
            // SAFETY: `actions` was initialised above and is destroyed once.
            unsafe { libc::posix_spawn_file_actions_destroy(&mut actions) };
            return Err(e);
        }
        let mut pid: libc::pid_t = 0;
        // SAFETY: `actions` and `attributes` are initialised; the descriptors are open and owned
        // above until after the spawn; `path`, `argv`, `envp` and `null` are NUL-terminated and
        // outlive the call, and `argv`/`envp` end in a null pointer. The signal sets are local.
        let outcome = unsafe {
            let mut no_signals: libc::sigset_t = 0;
            let mut sigpipe: libc::sigset_t = 0;
            libc::sigemptyset(&mut no_signals);
            libc::sigemptyset(&mut sigpipe);
            libc::sigaddset(&mut sigpipe, libc::SIGPIPE);
            let flags = libc::POSIX_SPAWN_START_SUSPENDED
                | libc::POSIX_SPAWN_CLOEXEC_DEFAULT
                | libc::POSIX_SPAWN_SETSIGMASK
                | libc::POSIX_SPAWN_SETSIGDEF;
            spawned(libc::posix_spawn_file_actions_adddup2(
                &mut actions,
                stdin_read.as_raw_fd(),
                0,
            ))
            .and_then(|()| {
                spawned(libc::posix_spawn_file_actions_adddup2(
                    &mut actions,
                    stdout_write.as_raw_fd(),
                    1,
                ))
            })
            .and_then(|()| {
                spawned(libc::posix_spawn_file_actions_addopen(
                    &mut actions,
                    2,
                    null.as_ptr(),
                    libc::O_WRONLY,
                    0,
                ))
            })
            // like Rust's own `Command`: the child gets no blocked signal and SIGPIPE's default
            .and_then(|()| {
                spawned(libc::posix_spawnattr_setflags(
                    &mut attributes,
                    flags as libc::c_short,
                ))
            })
            .and_then(|()| {
                spawned(libc::posix_spawnattr_setsigmask(
                    &mut attributes,
                    &no_signals,
                ))
            })
            .and_then(|()| {
                spawned(libc::posix_spawnattr_setsigdefault(
                    &mut attributes,
                    &sigpipe,
                ))
            })
            .and_then(|()| {
                spawned(libc::posix_spawn(
                    &mut pid,
                    path.as_ptr(),
                    &actions,
                    &attributes,
                    argv.as_ptr(),
                    envp.as_ptr(),
                ))
            })
        };
        // SAFETY: both were initialised above and are destroyed exactly once.
        unsafe {
            libc::posix_spawn_file_actions_destroy(&mut actions);
            libc::posix_spawnattr_destroy(&mut attributes);
        }
        outcome?;
        drop((stdin_read, stdout_write)); // the child's ends: only the child holds them now
        Ok(Suspended {
            pid,
            stdin: Some(stdin_write),
            stdout: Some(stdout_read),
            reaped: false,
        })
    }

    /// Let the suspended child run (`POSIX_SPAWN_START_SUSPENDED` waits for SIGCONT).
    fn resume(&self) -> io::Result<()> {
        // SAFETY: `pid` is this process's own unreaped child.
        if unsafe { libc::kill(self.pid, libc::SIGCONT) } != 0 {
            return Err(io::Error::last_os_error());
        }
        Ok(())
    }

    /// Wait for the child to end; whether it exited with 0 (a signal is a failure).
    fn wait(&mut self) -> io::Result<bool> {
        let mut status = 0;
        loop {
            // SAFETY: `pid` is this process's own child and `status` a valid place for its status.
            if unsafe { libc::waitpid(self.pid, &mut status, 0) } == self.pid {
                self.reaped = true;
                return Ok(libc::WIFEXITED(status) && libc::WEXITSTATUS(status) == 0);
            }
            let e = io::Error::last_os_error();
            if e.kind() != io::ErrorKind::Interrupted {
                return Err(e);
            }
        }
    }
}

impl Drop for Suspended {
    fn drop(&mut self) {
        // its pipes close first, so a killed child is never left with a reader or writer here
        self.stdin.take();
        self.stdout.take();
        if !self.reaped {
            // SAFETY: `pid` is this process's own unreaped child: no other process can hold it.
            unsafe { libc::kill(self.pid, libc::SIGKILL) };
            let _ = self.wait();
        }
    }
}

/// Everything the child writes, in a buffer that is zeroed whenever it is left behind.
fn read_all(from: &mut impl Read) -> io::Result<Zeroizing<Vec<u8>>> {
    let mut out = Zeroizing::new(Vec::with_capacity(4096));
    let mut chunk = Zeroizing::new([0u8; 4096]);
    loop {
        let n = match from.read(&mut chunk[..]) {
            Ok(0) => return Ok(out),
            Ok(n) => n,
            Err(e) if e.kind() == io::ErrorKind::Interrupted => continue,
            Err(e) => return Err(e),
        };
        if out.len() + n > out.capacity() {
            let mut bigger =
                Zeroizing::new(Vec::with_capacity((out.capacity() * 2).max(out.len() + n)));
            bigger.extend_from_slice(&out);
            out = bigger; // the smaller buffer is zeroed as it drops
        }
        out.extend_from_slice(&chunk[..n]);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::Value;

    fn fixture() -> Value {
        let path = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/identity/cases.json");
        serde_json::from_slice(&fs::read(path).unwrap()).unwrap()
    }

    /// The verifier's argv is Python's (`helper.py:34`), for the pin file as setup writes it
    /// (with its newline). The fixture's first helper case starts with Python's codesign call.
    #[test]
    fn codesign_is_asked_as_python_asks_it() {
        let fixture = fixture();
        let call = &fixture["helper"][0]["calls"][0];
        let want: Vec<String> = call["argv"]
            .as_array()
            .unwrap()
            .iter()
            .map(|a| a.as_str().unwrap().to_owned())
            .collect();
        let pin = format!("{}\n", fixture["requirement"].as_str().unwrap());
        let mut got = vec![CODESIGN.to_owned()];
        got.extend(
            codesign_args(&pin, Path::new("$HOME/bin/ferb-secrets"))
                .into_iter()
                .map(|a| a.into_string().unwrap()),
        );
        assert_eq!(got, want);
        assert_eq!(call["stdout"], "null");
        assert_eq!(call["stderr"], "null");
    }

    #[test]
    fn a_reply_buffer_grows_without_losing_bytes() {
        let data: Vec<u8> = (0..20_000u32).map(|i| (i % 251) as u8).collect();
        assert_eq!(*read_all(&mut &data[..]).unwrap(), data);
    }

    extern "C" {
        fn xpc_connection_create(
            name: *const libc::c_char,
            queue: *mut std::ffi::c_void,
        ) -> crate::xpc::XpcObject;
    }

    /// The fallback rule (DMN-624): FERB.app's own helper goes over XPC while the daemon's listener serves; a
    /// checkout's helper, a helper with no channel (`ferb`'s `present`, a Mac whose service kept the older definition)
    /// and one whose listener ended go by stdin, as before.
    // decision: DMN-624
    #[test]
    fn the_helper_goes_over_xpc_only_from_ferb_app_while_the_listener_serves() {
        // SAFETY: null name and queue: an anonymous listener on XPC's default queue, owned by the test.
        let listener = unsafe { xpc_connection_create(ptr::null(), ptr::null_mut()) };
        let (ended, end) = std::sync::mpsc::channel();
        let ended = std::sync::Mutex::new(ended);
        let channel = crate::secrets_xpc::Channel::start(
            listener,
            "cdhash H\"00\"",
            |_, _| {},
            move |_| {
                let _ = ended.lock().unwrap().send(());
            },
        )
        .unwrap();
        let app = Path::new("/Applications/FERB.app");
        assert!(SignedHelper::bundled(app)
            .with_channel(Some(channel.clone()))
            .over_xpc()
            .is_some());
        assert!(SignedHelper::bundled(app).over_xpc().is_none());
        assert!(SignedHelper::default()
            .with_channel(Some(channel.clone()))
            .over_xpc()
            .is_none());
        // the listener ends: every run from then on is by stdin
        // SAFETY: the test's own listener, cancelled once.
        unsafe { crate::xpc::xpc_connection_cancel(listener) };
        end.recv_timeout(std::time::Duration::from_secs(5))
            .expect("the listener's end");
        assert!(!channel.serving());
        assert!(SignedHelper::bundled(app)
            .with_channel(Some(channel))
            .over_xpc()
            .is_none());
    }
}
