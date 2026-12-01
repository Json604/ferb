//! The channel the daemon hands the phone link's helper when it starts it (DMN-624, T-1356). Instead of connecting to
//! the daemon's socket by its path (where any program of the owner's can connect, and the helper was told apart only by
//! its code signature as the kernel names the socket's last user, DMN-622), the helper inherits one end of a socket
//! pair. Each byte it writes there asks for one connection; the daemon answers with one end of a new socket pair
//! (SCM_RIGHTS) and serves the other end as the helper's (`Vouched::Link`). Only the process the daemon started holds
//! the channel, so every connection that comes through it is the helper's, with no lookup of who is on it.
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
        let mut byte = [0u8; 1];
        loop {
            match self.ours.read(&mut byte) {
                Ok(1) if byte[0] == ASK => {}
                // the helper's end closed, or it sent something else: the channel ends
                Ok(_) => return,
                Err(e) if e.kind() == io::ErrorKind::Interrupted => continue,
                Err(_) => return,
            }
            let Ok((served, handed)) = UnixStream::pair() else {
                return;
            };
            if send_fd(&self.ours, handed.as_raw_fd()).is_err() {
                return;
            }
            drop(handed); // the helper holds its own copy now
            server.serve(runtime, served, Vouched::Link);
        }
    }
}

/// The helper's side: asks the daemon for one connection on the inherited `channel` and returns it. Callers keep one
/// ask at a time on a channel (the answer carries no name).
pub fn request(channel: &UnixStream) -> io::Result<UnixStream> {
    let mut writer = channel;
    writer.write_all(&[ASK])?;
    let fd = recv_fd(channel)?;
    // SAFETY: `recv_fd` returns a descriptor the kernel just made in this process for the received right; nothing else
    // owns it.
    Ok(UnixStream::from(unsafe { OwnedFd::from_raw_fd(fd) }))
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
