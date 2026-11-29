//! Who is on the other end of a Unix socket, as the macOS kernel says: its process and its audit token. Port of
//! `server.py:91-103` (`peer_pid`) and `app_peer.py:21-33` (`peer_token`). The uid is plain POSIX and stays in
//! `ferb_rpc::peer`.
//!
//! What the kernel says, measured on this Mac (security audit 2026-11-29, A4): `LOCAL_PEERTOKEN` is not kept from the
//! connect: it is the audit token, as it is at the moment of asking, of the process that last used the socket (the
//! connecting one, then whichever process last sent on it). So a process that connects and then replaces its own
//! program with FERB.app's (exec, same pid) reads as FERB.app from then on, though FERB.app's code never chose to
//! connect; a forked child that kept the socket talks for it. `LOCAL_PEERUUID` is kept from the use: the executable
//! UUID of the process that used the socket, as it was then (an exec in the same process doesn't change it). So
//! [`facts`] gives a token only when the process it names runs, now, the program it ran when it used the socket, and
//! the server asks again at each check, so another process speaking on the socket is seen too (`ferb_rpc::server`).

use std::mem::{size_of, MaybeUninit};
use std::os::fd::{AsRawFd, BorrowedFd};

use ferb_rpc::app_peer::AuditToken;
use ferb_rpc::server::PeerFacts;

const SOL_LOCAL: libc::c_int = 0; // <sys/un.h>
const LOCAL_PEERPID: libc::c_int = 0x002;
const LOCAL_PEERUUID: libc::c_int = 0x004; // the executable UUID of the process that used the socket, as it was then
const LOCAL_PEERTOKEN: libc::c_int = 0x006; // the peer's audit_token_t
/// `proc_pidinfo`'s flavor for a process's executable UUID and pid version (`PROC_PIDUNIQIDENTIFIERINFO` in xnu's
/// `sys/proc_info.h`; the struct below is its `proc_uniqidentifierinfo`). Not in the SDK's headers; libproc has
/// answered it since OS X 10.8 and lsof's `PROC_PIDT_BSDINFOWITHUNIQID` carries the same struct. When it can't be
/// read, no token is given (the check fails closed).
const PROC_PIDUNIQIDENTIFIERINFO: libc::c_int = 17;

#[repr(C)]
#[derive(Clone, Copy)]
struct UniqIdentifierInfo {
    uuid: [u8; 16],
    unique_id: u64,
    parent_unique_id: u64,
    pid_version: i32,
    reserved2: u32,
    reserved3: u64,
    reserved4: u64,
}

/// What `Server::set_peer_lookup` takes on the Mac: the connected process's pid and its audit token, the token only
/// when [`bound_token`] holds.
pub fn facts(socket: BorrowedFd<'_>) -> PeerFacts {
    PeerFacts {
        pid: peer_pid(&socket),
        token: bound_token(&socket),
    }
}

/// The audit token of the process that last used the socket, only while that process runs the program it ran when it
/// used it (A4): its executable UUID now (libproc) is the one the kernel kept from the use (`LOCAL_PEERUUID`), its pid
/// version is the token's, and the token is the same before and after those reads. Anything unread: `None`.
pub fn bound_token(socket: &impl AsRawFd) -> Option<AuditToken> {
    let before = peer_token(socket)?;
    let used_by = local_option::<[u8; 16]>(socket, LOCAL_PEERUUID)?;
    let (pid, version) = token_pid(&before);
    let running = identity(pid)?;
    let after = peer_token(socket)?;
    (before == after && running.pid_version == version && running.uuid == used_by).then_some(before)
}

/// `audit_token_t.val[5]` (the pid) and `val[7]` (the pid version, changed by every exec).
fn token_pid(token: &AuditToken) -> (i32, i32) {
    let word = |i: usize| i32::from_ne_bytes(token[i * 4..i * 4 + 4].try_into().unwrap_or([0; 4]));
    (word(5), word(7))
}

/// The process's executable UUID and pid version as libproc says them now.
fn identity(pid: i32) -> Option<UniqIdentifierInfo> {
    let mut info = MaybeUninit::<UniqIdentifierInfo>::zeroed();
    let size = size_of::<UniqIdentifierInfo>() as libc::c_int;
    // SAFETY: the buffer is one zeroed UniqIdentifierInfo of the size passed; the kernel writes at most `size` bytes
    // and returns how many it wrote.
    let n = unsafe {
        libc::proc_pidinfo(
            pid,
            PROC_PIDUNIQIDENTIFIERINFO,
            0,
            info.as_mut_ptr().cast(),
            size,
        )
    };
    if n != size {
        return None;
    }
    // SAFETY: the kernel filled all `size` bytes (n == size) of a zeroed buffer of plain integers.
    Some(unsafe { info.assume_init() })
}

fn local_option<T: Copy>(socket: &impl AsRawFd, option: libc::c_int) -> Option<T> {
    let mut value = MaybeUninit::<T>::zeroed();
    let mut len = size_of::<T>() as libc::socklen_t;
    // SAFETY: `value` is a writable buffer of exactly `len` bytes that outlives the call, `len` is a valid
    // in/out length, and the descriptor is open for as long as `socket` is borrowed. The kernel writes at most
    // `len` bytes.
    let status = unsafe {
        libc::getsockopt(
            socket.as_raw_fd(),
            SOL_LOCAL,
            option,
            value.as_mut_ptr().cast(),
            &mut len,
        )
    };
    if status != 0 || len as usize != size_of::<T>() {
        return None;
    }
    // SAFETY: the buffer was zero-initialised and the kernel filled all `size_of::<T>()` bytes; the `T`s used
    // here (an integer, byte arrays) are valid for every bit pattern.
    Some(unsafe { value.assume_init() })
}

/// The connected process's pid, or `None` when the socket can't say (server.py:94-103).
pub fn peer_pid(socket: &impl AsRawFd) -> Option<i32> {
    local_option::<libc::pid_t>(socket, LOCAL_PEERPID)
}

/// The connected process's audit token, or `None` when the socket can't say (app_peer.py:27-33).
pub fn peer_token(socket: &impl AsRawFd) -> Option<AuditToken> {
    local_option::<AuditToken>(socket, LOCAL_PEERTOKEN)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_socket_pair_s_peer_is_this_process() {
        let (a, _b) = std::os::unix::net::UnixStream::pair().unwrap();
        assert_eq!(peer_pid(&a), Some(std::process::id() as i32));
        let token = peer_token(&a).expect("an audit token");
        // audit_token_t.val[5] is the pid
        assert_eq!(
            u32::from_ne_bytes(token[20..24].try_into().unwrap()),
            std::process::id()
        );
    }

    #[test]
    fn a_file_is_not_a_socket_and_says_nothing() {
        let file = tempfile::tempfile().unwrap();
        assert_eq!(peer_pid(&file), None);
        assert_eq!(peer_token(&file), None);
    }
}
