//! A stand-in for a program that runs FERB's real secret helper (`engine/runtime/identity/secret_helper.swift`) in this
//! crate's tests of the helper's caller check (security audit 2026-11-29, A1): copied and signed ad hoc under the
//! identifier a test chooses, it is the process the helper finds on the other end of its stdin. Never shipped: an
//! example is built only by `cargo test` / `cargo build --examples`. Only the helper's `seal` operation is ever asked,
//! which touches no Keychain.
//!
//! Usage: `helper_caller <helper> <out file> [<program to become>] < request`: makes a socket pair, starts the helper
//! suspended with one end as its stdin and `<out file>` as its stdout, writes the request on the other end. With no
//! program it lets the helper run, waits for it and exits with its code. With one, it forks a child that lets the
//! helper run a moment later, and itself turns into that program (exec, suspended) first: the helper then finds a
//! process that no longer runs the program that wrote to it.

#[cfg(target_os = "macos")]
fn main() {
    use std::ffi::CString;
    use std::io::Read;
    use std::os::fd::AsRawFd;
    use std::ptr;

    let args: Vec<String> = std::env::args().collect();
    let helper = CString::new(args[1].clone()).unwrap();
    let out = std::fs::File::create(&args[2]).unwrap();
    let become_program = args.get(3).map(|p| CString::new(p.clone()).unwrap());
    let mut request = Vec::new();
    std::io::stdin().read_to_end(&mut request).unwrap();
    let mut pair = [0; 2];
    // SAFETY: plain system calls on descriptors this process owns; every pointer passed lives across its call.
    unsafe {
        assert_eq!(
            libc::socketpair(libc::AF_UNIX, libc::SOCK_STREAM, 0, pair.as_mut_ptr()),
            0
        );
        let mut actions: libc::posix_spawn_file_actions_t = ptr::null_mut();
        libc::posix_spawn_file_actions_init(&mut actions);
        libc::posix_spawn_file_actions_adddup2(&mut actions, pair[1], 0);
        libc::posix_spawn_file_actions_adddup2(&mut actions, out.as_raw_fd(), 1);
        let mut attrs: libc::posix_spawnattr_t = ptr::null_mut();
        libc::posix_spawnattr_init(&mut attrs);
        libc::posix_spawnattr_setflags(
            &mut attrs,
            (libc::POSIX_SPAWN_START_SUSPENDED | libc::POSIX_SPAWN_CLOEXEC_DEFAULT)
                as libc::c_short,
        );
        let argv = [helper.as_ptr().cast_mut(), ptr::null_mut()];
        let envp = [ptr::null_mut::<libc::c_char>()];
        let mut pid: libc::pid_t = 0;
        assert_eq!(
            libc::posix_spawn(
                &mut pid,
                helper.as_ptr(),
                &actions,
                &attrs,
                argv.as_ptr(),
                envp.as_ptr()
            ),
            0
        );
        libc::close(pair[1]);
        libc::write(pair[0], request.as_ptr().cast(), request.len());
        libc::shutdown(pair[0], libc::SHUT_WR);
        match become_program {
            None => {
                libc::kill(pid, libc::SIGCONT);
                let mut status = 0;
                libc::waitpid(pid, &mut status, 0);
                std::process::exit(if libc::WIFEXITED(status) {
                    libc::WEXITSTATUS(status)
                } else {
                    99
                });
            }
            Some(program) => {
                if libc::fork() == 0 {
                    libc::usleep(300_000);
                    libc::kill(pid, libc::SIGCONT);
                    libc::_exit(0);
                }
                let mut attrs: libc::posix_spawnattr_t = ptr::null_mut();
                libc::posix_spawnattr_init(&mut attrs);
                libc::posix_spawnattr_setflags(
                    &mut attrs,
                    (libc::POSIX_SPAWN_SETEXEC | libc::POSIX_SPAWN_START_SUSPENDED)
                        as libc::c_short,
                );
                let argv = [program.as_ptr().cast_mut(), ptr::null_mut()];
                libc::posix_spawn(
                    ptr::null_mut(),
                    program.as_ptr(),
                    ptr::null(),
                    &attrs,
                    argv.as_ptr(),
                    envp.as_ptr(),
                );
                libc::_exit(98);
            }
        }
    }
}

#[cfg(not(target_os = "macos"))]
fn main() {}
