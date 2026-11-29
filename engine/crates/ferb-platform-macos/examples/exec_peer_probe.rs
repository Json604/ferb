//! The live probe of the security audit's finding A4 (2026-11-29): can a program running as the owner pass the daemon's
//! FERB.app-only check by connecting and then turning the connecting process into FERB.app's own signed program, while
//! a child it forked keeps the connection? Never shipped: an example is built only by `cargo build --examples` and by
//! this package's tests (`tests/rpc.rs` runs it against a server of its own).
//!
//! Each attempt: a process P makes the socket, forks G (which shares it), connects, and replaces its own image with
//! `--app` (`posix_spawn` with `POSIX_SPAWN_SETEXEC | POSIX_SPAWN_START_SUSPENDED`): P becomes that program, same pid,
//! loaded and signed but suspended before its first instruction, so none of its code ever runs (no window, no second
//! app, no file touched). Then `auth.hello {role: cli}` and ONE request (`--method`, a harmless FERB.app-only read) go
//! out, and only whether the request was accepted or refused, with the error code, is reported: nothing of a reply's
//! content is printed or kept. The probe then kills P (its own child) and G ends.
//!
//! - `--sender child` (the default): G sends both, once P is the app.
//! - `--sender connector`: P sends both right after it connects and before it exec's; G only reads the replies.
//! - `--control`: no exec (P stays this program): what any other program gets.
//!
//! Usage: `exec_peer_probe --socket ~/.ferb/run/ferb.sock --app /Applications/FERB.app/Contents/MacOS/FERBNotch
//!         [--method screen_use.status] [--attempts 5] [--sender child|connector] [--control]`

#[cfg(target_os = "macos")]
fn main() {
    probe::main();
}

#[cfg(not(target_os = "macos"))]
fn main() {}

#[cfg(target_os = "macos")]
mod probe {
    use std::ffi::CString;
    use std::io::{BufRead, BufReader, Read, Write};
    use std::mem::size_of;
    use std::os::fd::{FromRawFd, RawFd};
    use std::os::unix::net::UnixStream;
    use std::ptr;
    use std::time::{Duration, Instant};

    const HELLO: &str = "{\"jsonrpc\": \"2.0\", \"id\": 1, \"method\": \"auth.hello\", \"params\": {\"role\": \"cli\"}}\n";

    struct Args {
        socket: String,
        app: String,
        method: String,
        attempts: usize,
        connector_sends: bool,
        control: bool,
    }

    fn args() -> Args {
        let mut out = Args {
            socket: String::new(),
            app: String::new(),
            method: "screen_use.status".into(),
            attempts: 5,
            connector_sends: false,
            control: false,
        };
        let mut it = std::env::args().skip(1);
        while let Some(a) = it.next() {
            match a.as_str() {
                "--socket" => out.socket = it.next().unwrap_or_default(),
                "--app" => out.app = it.next().unwrap_or_default(),
                "--method" => out.method = it.next().unwrap_or_default(),
                "--attempts" => out.attempts = it.next().and_then(|n| n.parse().ok()).unwrap_or(5),
                "--sender" => out.connector_sends = it.next().as_deref() == Some("connector"),
                "--control" => out.control = true,
                other => {
                    eprintln!("unknown argument {other}");
                    std::process::exit(64);
                }
            }
        }
        if out.socket.is_empty() || out.app.is_empty() || out.attempts == 0 {
            eprintln!(
                "usage: exec_peer_probe --socket PATH --app PROGRAM [--method M] [--attempts N] \
                 [--sender child|connector] [--control]"
            );
            std::process::exit(64);
        }
        out
    }

    pub fn main() {
        let a = args();
        let app = std::fs::canonicalize(&a.app).unwrap_or_else(|_| {
            eprintln!("no program at {}", a.app);
            std::process::exit(66);
        });
        let mut accepted = 0;
        for i in 1..=a.attempts {
            let outcome = attempt(&a, &app.to_string_lossy());
            if outcome == "accepted" {
                accepted += 1;
            }
            println!("attempt {i}: {outcome}");
        }
        let how = match (a.control, a.connector_sends) {
            (true, _) => "control (no exec)",
            (false, false) => "exec into the app, the child sends",
            (false, true) => "exec into the app after sending",
        };
        println!("{how} {}: accepted {accepted} of {}", a.method, a.attempts);
    }

    fn path_of(pid: libc::pid_t) -> String {
        let mut buf = vec![0u8; 4096];
        // SAFETY: `buf` is 4096 writable bytes; proc_pidpath writes at most that many and returns the length.
        let n = unsafe { libc::proc_pidpath(pid, buf.as_mut_ptr().cast(), buf.len() as u32) };
        if n <= 0 {
            return String::new();
        }
        String::from_utf8_lossy(&buf[..n as usize]).into_owned()
    }

    fn request(method: &str) -> String {
        format!("{{\"jsonrpc\": \"2.0\", \"id\": 2, \"method\": \"{method}\", \"params\": {{}}}}\n")
    }

    /// One attempt; its outcome (`accepted`, `refused <code>`, `failed: <why>`).
    fn attempt(a: &Args, app: &str) -> String {
        let mut report: [RawFd; 2] = [0; 2];
        // SAFETY: a valid place for two descriptors.
        if unsafe { libc::pipe(report.as_mut_ptr()) } != 0 {
            return "failed: pipe".into();
        }
        let sock_path = CString::new(a.socket.clone()).unwrap();
        let app_c = CString::new(app).unwrap();
        let first = format!("{HELLO}{}", request(&a.method));
        // SAFETY: this program has one thread; P only makes system calls until it exec's, and G uses its own state.
        let p = unsafe { libc::fork() };
        if p < 0 {
            return "failed: fork".into();
        }
        if p == 0 {
            // P
            // SAFETY: plain system calls on descriptors this process owns; `_exit` never returns.
            unsafe {
                libc::close(report[0]);
                let fd = libc::socket(libc::AF_UNIX, libc::SOCK_STREAM, 0);
                if fd < 0 {
                    libc::_exit(1);
                }
                let g = libc::fork();
                if g == 0 {
                    child(fd, report[1], app, a);
                    libc::_exit(0);
                }
                libc::close(report[1]);
                let mut addr: libc::sockaddr_un = std::mem::zeroed();
                addr.sun_family = libc::AF_UNIX as libc::sa_family_t;
                for (i, b) in sock_path
                    .as_bytes()
                    .iter()
                    .enumerate()
                    .take(addr.sun_path.len() - 1)
                {
                    addr.sun_path[i] = *b as libc::c_char;
                }
                if libc::connect(
                    fd,
                    (&raw const addr).cast(),
                    size_of::<libc::sockaddr_un>() as libc::socklen_t,
                ) != 0
                {
                    libc::_exit(2);
                }
                if a.connector_sends {
                    libc::write(fd, first.as_ptr().cast(), first.len());
                }
                if a.control {
                    loop {
                        libc::pause(); // P stays this program until it is killed
                    }
                }
                let mut attrs: libc::posix_spawnattr_t = ptr::null_mut();
                libc::posix_spawnattr_init(&mut attrs);
                let flags = libc::POSIX_SPAWN_SETEXEC
                    | libc::POSIX_SPAWN_START_SUSPENDED
                    | libc::POSIX_SPAWN_CLOEXEC_DEFAULT;
                libc::posix_spawnattr_setflags(&mut attrs, flags as libc::c_short);
                let argv = [app_c.as_ptr().cast_mut(), ptr::null_mut()];
                let envp = [ptr::null_mut::<libc::c_char>()];
                libc::posix_spawn(
                    ptr::null_mut(),
                    app_c.as_ptr(),
                    ptr::null(),
                    &attrs,
                    argv.as_ptr(),
                    envp.as_ptr(),
                );
                libc::_exit(3); // only reached when the exec failed
            }
        }
        // the probe
        // SAFETY: closing this process's copy of the write end.
        unsafe { libc::close(report[1]) };
        // SAFETY: the read end is open and owned here alone.
        let mut from_g = unsafe { std::fs::File::from_raw_fd(report[0]) };
        let mut line = String::new();
        let started = Instant::now();
        let mut buf = [0u8; 256];
        while started.elapsed() < Duration::from_secs(15) {
            match from_g.read(&mut buf) {
                Ok(0) | Err(_) => break,
                Ok(n) => {
                    line.push_str(&String::from_utf8_lossy(&buf[..n]));
                    if line.contains('\n') {
                        break;
                    }
                }
            }
        }
        // P is this probe's own child (the suspended program, or this program in --control): end it
        // SAFETY: `p` is this process's own unreaped child.
        unsafe {
            libc::kill(p, libc::SIGKILL);
            let mut status = 0;
            libc::waitpid(p, &mut status, 0);
        }
        let line = line.trim().to_owned();
        if line.is_empty() {
            "failed: no report".into()
        } else {
            line
        }
    }

    /// G: wait until P is the app (or, in control, connected), then the hello and one request (unless P sent them);
    /// report the outcome.
    fn child(fd: RawFd, report: RawFd, app: &str, a: &Args) {
        // SAFETY: a watchdog: SIGALRM's default action ends this process if anything hangs.
        unsafe { libc::alarm(10) };
        // SAFETY: `fd` and `report` are open descriptors this process owns from here.
        let (stream, mut out) = unsafe {
            (
                UnixStream::from_raw_fd(fd),
                std::fs::File::from_raw_fd(report),
            )
        };
        // SAFETY: getppid has no preconditions.
        let parent = unsafe { libc::getppid() };
        let started = Instant::now();
        loop {
            let connected = stream.peer_addr().is_ok();
            if connected && (a.control || path_of(parent) == app) {
                break;
            }
            // SAFETY: as above.
            if unsafe { libc::getppid() } != parent || started.elapsed() > Duration::from_secs(5) {
                let _ = writeln!(out, "failed: P did not become the app");
                return;
            }
            std::thread::sleep(Duration::from_millis(2));
        }
        std::thread::sleep(Duration::from_millis(300));
        let outcome = talk(&stream, &a.method, !a.connector_sends)
            .unwrap_or_else(|why| format!("failed: {why}"));
        let _ = writeln!(out, "{outcome}");
    }

    fn talk(stream: &UnixStream, method: &str, send: bool) -> Result<String, String> {
        let mut w = stream.try_clone().map_err(|e| e.to_string())?;
        let mut r = BufReader::new(stream.try_clone().map_err(|e| e.to_string())?);
        let mut line = String::new();
        if send {
            w.write_all(HELLO.as_bytes()).map_err(|e| e.to_string())?;
        }
        r.read_line(&mut line).map_err(|e| e.to_string())?;
        if classify(&line) != "accepted" {
            return Ok(format!("hello {}", classify(&line)));
        }
        if send {
            w.write_all(request(method).as_bytes())
                .map_err(|e| e.to_string())?;
        }
        line.clear();
        r.read_line(&mut line).map_err(|e| e.to_string())?;
        Ok(classify(&line))
    }

    /// Only whether a reply is a result or an error, and the error's code: nothing of its content.
    fn classify(line: &str) -> String {
        match serde_json::from_str::<serde_json::Value>(line) {
            Ok(v) if v.get("result").is_some() => "accepted".into(),
            Ok(v) => match v
                .get("error")
                .and_then(|e| e.get("code"))
                .and_then(|c| c.as_i64())
            {
                Some(code) => format!("refused {code}"),
                None => "failed: an unexpected reply".into(),
            },
            Err(_) if line.is_empty() => "failed: the connection closed".into(),
            Err(_) => "failed: not JSON".into(),
        }
    }
}
