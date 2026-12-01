//! The channel the daemon hands the phone link's helper when it starts it (DMN-624, T-1356). Instead of connecting to
//! the daemon's socket by its path (where any program of the owner's can connect, and the helper was told apart only by
//! its code signature as the kernel names the socket's last user, DMN-622), the helper inherits one end of a socket
//! pair. Each byte it writes there asks for one connection; the daemon answers with one end of a new socket pair
//! (SCM_RIGHTS) and serves the other end as the helper's (`Vouched::Link`). Only the process the daemon started holds
//! the channel, so every connection that comes through it is the helper's, with no lookup of who is on it.
//!
//! The helper answers each connection it received with one byte, and only then does the daemon close its own copy of
//! the end it sent. macOS's collector of descriptors in flight (`unp_gc`, run when a Unix socket closes while any
//! descriptor is in flight) may count a socket unreachable when every reference to it is in a message that sits in no
//! socket's queue, as while the receiver has taken the message off the queue and not yet installed the descriptor; it
//! then flushes that socket and the helper reads the end of input at once. A copy the sender still holds keeps it
//! reachable until the helper has it (measured 2026-12-01 in the test below: 150 to 190 of 2000 hand-overs lost under
//! socket churn when the daemon closed its copy before the byte, none after it).
//!
//! The daemon's side is [`Handout`]; the helper's side is [`request`] (ferb-link's `Daemon`).

use std::io::{self, Read, Write};
use std::mem::{size_of, MaybeUninit};
use std::os::fd::{AsRawFd, FromRawFd, OwnedFd, RawFd};
use std::os::unix::net::UnixStream;

use crate::server::{Server, Vouched};

/// The argument the helper is started with, naming the descriptor it inherited (`--channel 3`).
pub const ARG: &str = "--channel";
/// The descriptor the channel is placed at in the helper (after stdin, stdout and stderr).
pub const CHILD_FD: RawFd = 3;
/// The byte that asks for one connection.
const ASK: u8 = b'c';
/// The byte that says the connection arrived: the daemon may close its copy of the end it handed over.
const GOT: u8 = b'g';

/// The daemon's end of one helper's channel: answers each ask with a fresh connection served by the server.
pub struct Handout {
    ours: UnixStream,
}

impl Handout {
    /// A new channel: the daemon's end and the end the helper inherits. Both are close-on-exec, as every descriptor of
    /// the daemon's is: only the child's own `dup2` onto [`CHILD_FD`] gives it to the helper, never to another program
    /// started meanwhile.
    pub fn new() -> io::Result<(Handout, OwnedFd)> {
        let (ours, theirs) = UnixStream::pair()?;
        Ok((Handout { ours }, OwnedFd::from(theirs)))
    }

    /// Answers asks until the helper closes its end (it exited) or a hand-over fails. Blocking: run it on a thread of
    /// its own. Each connection is served on `runtime`.
    pub fn run(mut self, server: &Server, runtime: &tokio::runtime::Handle) {
        while let Some(served) = self.hand_one() {
            server.serve(runtime, served, Vouched::Link);
        }
    }

    /// Waits for one ask, hands one end of a new pair over and returns the end to serve. `None`: the channel ends (the
    /// helper's end closed, it sent something else, or a hand-over failed).
    fn hand_one(&mut self) -> Option<UnixStream> {
        if self.byte()? != ASK {
            return None;
        }
        let (served, handed) = UnixStream::pair().ok()?;
        send_fd(&self.ours, handed.as_raw_fd()).ok()?;
        // kept open until the helper has its copy: the module's note on descriptors in flight
        if self.byte()? != GOT {
            return None;
        }
        drop(handed);
        Some(served)
    }

    /// The helper's next byte; `None` when its end closed or the read failed.
    fn byte(&mut self) -> Option<u8> {
        let mut byte = [0u8; 1];
        loop {
            match self.ours.read(&mut byte) {
                Ok(1) => return Some(byte[0]),
                Ok(_) => return None,
                Err(e) if e.kind() == io::ErrorKind::Interrupted => continue,
                Err(_) => return None,
            }
        }
    }
}

/// The helper's side: asks the daemon for one connection on the inherited `channel` and returns it, once it told the
/// daemon the connection arrived. Callers keep one ask at a time on a channel (the answer carries no name).
pub fn request(channel: &UnixStream) -> io::Result<UnixStream> {
    let mut writer = channel;
    writer.write_all(&[ASK])?;
    let fd = recv_fd(channel)?;
    // SAFETY: `recv_fd` returns a descriptor the kernel just made in this process for the received right; nothing else
    // owns it.
    let stream = UnixStream::from(unsafe { OwnedFd::from_raw_fd(fd) });
    writer.write_all(&[GOT])?;
    Ok(stream)
}

/// The control-message buffer for one descriptor, aligned for `cmsghdr`.
#[repr(C)]
union Control {
    header: libc::cmsghdr,
    bytes: [u8; 64],
}

fn empty_msg(iov: &mut libc::iovec, control: &mut Control) -> libc::msghdr {
    // SAFETY: an all-zero msghdr is a valid empty header (null name, no buffers); the fields used are set below.
    let mut msg: libc::msghdr = unsafe { MaybeUninit::zeroed().assume_init() };
    msg.msg_iov = iov;
    msg.msg_iovlen = 1;
    msg.msg_control = (control as *mut Control).cast();
    msg.msg_controllen = size_of::<Control>() as _;
    msg
}

fn send_fd(socket: &UnixStream, fd: RawFd) -> io::Result<()> {
    let mut data = [ASK];
    let mut iov = libc::iovec {
        iov_base: data.as_mut_ptr().cast(),
        iov_len: data.len(),
    };
    let mut control = Control { bytes: [0; 64] };
    let mut msg = empty_msg(&mut iov, &mut control);
    // SAFETY: CMSG_SPACE only computes a size; the control buffer (64 bytes) holds CMSG_SPACE(4), so CMSG_FIRSTHDR is a
    // header inside it and CMSG_DATA has room for one descriptor; every buffer outlives the sendmsg call.
    unsafe {
        msg.msg_controllen = libc::CMSG_SPACE(size_of::<RawFd>() as u32) as _;
        let header = libc::CMSG_FIRSTHDR(&msg);
        (*header).cmsg_level = libc::SOL_SOCKET;
        (*header).cmsg_type = libc::SCM_RIGHTS;
        (*header).cmsg_len = libc::CMSG_LEN(size_of::<RawFd>() as u32) as _;
        std::ptr::write_unaligned(libc::CMSG_DATA(header).cast::<RawFd>(), fd);
        loop {
            if libc::sendmsg(socket.as_raw_fd(), &msg, 0) == 1 {
                return Ok(());
            }
            let e = io::Error::last_os_error();
            if e.kind() != io::ErrorKind::Interrupted {
                return Err(e);
            }
        }
    }
}

fn recv_fd(socket: &UnixStream) -> io::Result<RawFd> {
    let mut data = [0u8; 1];
    let mut iov = libc::iovec {
        iov_base: data.as_mut_ptr().cast(),
        iov_len: data.len(),
    };
    let mut control = Control { bytes: [0; 64] };
    let mut msg = empty_msg(&mut iov, &mut control);
    // SAFETY: the buffers are valid for the call and their lengths are given; the control header is read only when the
    // kernel filled one (CMSG_FIRSTHDR is null otherwise) whose length covers one descriptor.
    unsafe {
        let n = loop {
            let n = libc::recvmsg(socket.as_raw_fd(), &mut msg, 0);
            if n >= 0 {
                break n;
            }
            let e = io::Error::last_os_error();
            if e.kind() != io::ErrorKind::Interrupted {
                return Err(e);
            }
        };
        if n == 0 {
            return Err(io::Error::new(
                io::ErrorKind::UnexpectedEof,
                "FERB's daemon closed the channel",
            ));
        }
        let header = libc::CMSG_FIRSTHDR(&msg);
        if header.is_null()
            || (*header).cmsg_level != libc::SOL_SOCKET
            || (*header).cmsg_type != libc::SCM_RIGHTS
            || ((*header).cmsg_len as usize) < libc::CMSG_LEN(size_of::<RawFd>() as u32) as usize
        {
            return Err(io::Error::new(
                io::ErrorKind::InvalidData,
                "FERB's daemon sent no connection",
            ));
        }
        let fd = std::ptr::read_unaligned(libc::CMSG_DATA(header).cast::<RawFd>());
        // the received descriptor is this process's alone: never inherited by a program it starts
        libc::fcntl(fd, libc::F_SETFD, libc::FD_CLOEXEC);
        Ok(fd)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::atomic::{AtomicBool, Ordering};
    use std::sync::Arc;

    /// Every handed connection arrives open while Unix sockets close all the time meanwhile (each such close while a
    /// descriptor is in flight runs macOS's collector). Closing the daemon's copy before the helper's GOT lost 150 to
    /// 190 of them (they read the end of input at once).
    // decision: DMN-624
    #[test]
    fn every_handed_connection_arrives_open_while_other_sockets_close() {
        let stop = Arc::new(AtomicBool::new(false));
        let churn = {
            let stop = Arc::clone(&stop);
            std::thread::spawn(move || {
                while !stop.load(Ordering::Relaxed) {
                    drop(UnixStream::pair().unwrap());
                }
            })
        };
        let (mut handout, theirs) = Handout::new().unwrap();
        let daemon = std::thread::spawn(move || {
            while let Some(mut served) = handout.hand_one() {
                let _ = served.write_all(b"x");
            }
        });
        let channel = UnixStream::from(theirs);
        let mut lost = 0;
        for _ in 0..2000 {
            let mut stream = request(&channel).unwrap();
            let mut byte = [0u8; 1];
            if stream.read(&mut byte).unwrap() != 1 {
                lost += 1;
            }
        }
        drop(channel);
        daemon.join().unwrap();
        stop.store(true, Ordering::Relaxed);
        churn.join().unwrap();
        assert_eq!(lost, 0, "handed connections arrived closed");
    }
}
