//! Terminal sessions on the phone (kb HAND-730, PHN-857; T-1366's protocol.md): ferb-mobile's `terminal` as the apps
//! call it. Opening Terminal is signed with the phone's own unlock (`open_terminal`, give it the strong signer, as for
//! `show_secret`); a session's bytes reach the app as base64 for xterm.js (`TerminalSink::output`) and are held nowhere
//! else. Typing (`terminal_input`, `terminal_paste`, `terminal_resize`) only queues and returns: safe on the UI thread.

use std::panic::{AssertUnwindSafe, catch_unwind};
use std::sync::{Arc, Mutex};

use crate::callbacks::{Signer, SignerAdapter};
use crate::error::{FerbError, guard};
use crate::mobile::Mobile;
use crate::records::{Conv, TerminalFit, TerminalList, TerminalSession};

/// Where the Terminal list goes (`Mobile.watch_terminals`), on the link's thread: post and return.
#[uniffi::export(foreign)]
pub trait TerminalListSink: Send + Sync {
    fn list(&self, list: TerminalList);
    /// The watch stopped: `code` none when the app closed it; `fresh_unlock_required` when the grant ended (open
    /// Terminal again); else the link's code.
    fn ended(&self, code: Option<String>, message: Option<String>);
}

/// Where one session's terminal goes (`Mobile.attach_terminal`), in order, on the link's thread: post and return.
#[uniffi::export(foreign)]
pub trait TerminalSink: Send + Sync {
    /// First: clear the terminal (xterm `reset()`); the replay follows.
    fn attached(&self, session: TerminalSession);
    /// Bytes for xterm.js as base64: decode to a `Uint8Array` and write it (never as text). `replay`: part of the
    /// replay after `attached` or `reset`.
    fn output(&self, data_b64: String, replay: bool);
    /// The replay is complete (scroll to the bottom, fit).
    fn replayed(&self);
    /// The phone fell behind: clear the terminal; a fresh replay follows.
    fn reset(&self);
    /// The session's facts moved (size, fit, program, folder, modes, who is attached).
    fn changed(&self, session: TerminalSession);
    /// Last: the session ended (`by`: "mac", "phone", "shell" or "ferb"). Back to the list.
    fn exited(&self, code: Option<i32>, by: String);
    /// Typing queued for this session was refused or lost; the rest of its queue was dropped. `code`: the link's
    /// (`fresh_unlock_required`: open Terminal again; `not_found`: the session ended), else the library's.
    fn input_failed(&self, code: String, message: String);
    /// The stream stopped: `code` none when the app closed it, else why (`fresh_unlock_required`, `link_closed`, …).
    fn ended(&self, code: Option<String>, message: Option<String>);
}

/// A terminal stream under way (`watch_terminals`, `attach_terminal`). `close` ends it (idempotent); so does dropping
/// it.
#[derive(uniffi::Object)]
pub struct TerminalStream {
    handle: Mutex<Option<Box<dyn ferb_mobile::transport::WatchHandle>>>,
}

#[uniffi::export]
impl TerminalStream {
    pub fn close(&self) {
        let h = self.handle.lock().unwrap_or_else(|p| p.into_inner()).take();
        if let Some(h) = h {
            h.close();
        }
    }
}

impl Drop for TerminalStream {
    fn drop(&mut self) {
        self.close();
    }
}

fn stream(h: Box<dyn ferb_mobile::transport::WatchHandle>) -> Arc<TerminalStream> {
    Arc::new(TerminalStream {
        handle: Mutex::new(Some(h)),
    })
}

fn split(f: Option<ferb_mobile::LinkFailure>) -> (Option<String>, Option<String>) {
    match f {
        Some(f) => (Some(f.code), Some(f.message)),
        None => (None, None),
    }
}

struct ListAdapter(Arc<dyn TerminalListSink>);

impl ferb_mobile::TerminalListSink for ListAdapter {
    fn list(&self, list: ferb_mobile::TerminalList) {
        let _ = catch_unwind(AssertUnwindSafe(|| self.0.list(list.conv())));
    }
    fn ended(&self, failure: Option<ferb_mobile::LinkFailure>) {
        let (code, message) = split(failure);
        let _ = catch_unwind(AssertUnwindSafe(|| self.0.ended(code, message)));
    }
}

struct SessionAdapter(Arc<dyn TerminalSink>);

impl ferb_mobile::TerminalSink for SessionAdapter {
    fn attached(&self, session: ferb_mobile::TerminalSession) {
        let _ = catch_unwind(AssertUnwindSafe(|| self.0.attached(session.conv())));
    }
    fn output(&self, data_b64: &str, replay: bool) {
        let _ = catch_unwind(AssertUnwindSafe(|| {
            self.0.output(data_b64.to_string(), replay)
        }));
    }
    fn replayed(&self) {
        let _ = catch_unwind(AssertUnwindSafe(|| self.0.replayed()));
    }
    fn reset(&self) {
        let _ = catch_unwind(AssertUnwindSafe(|| self.0.reset()));
    }
    fn changed(&self, session: ferb_mobile::TerminalSession) {
        let _ = catch_unwind(AssertUnwindSafe(|| self.0.changed(session.conv())));
    }
    fn exited(&self, code: Option<i32>, by: &str) {
        let _ = catch_unwind(AssertUnwindSafe(|| self.0.exited(code, by.to_string())));
    }
    fn input_failed(&self, failure: ferb_mobile::MobileError) {
        let code = failure
            .link_code
            .clone()
            .unwrap_or_else(|| failure.code.as_str().to_string());
        let _ = catch_unwind(AssertUnwindSafe(|| {
            self.0.input_failed(code, failure.message)
        }));
    }
    fn ended(&self, failure: Option<ferb_mobile::LinkFailure>) {
        let (code, message) = split(failure);
        let _ = catch_unwind(AssertUnwindSafe(|| self.0.ended(code, message)));
    }
}

#[uniffi::export]
impl Mobile {
    /// Opens Terminal (`pty.open`): signed by `signer` after the phone's own prompt (give the fingerprint key's, as for
    /// `show_secret`). The list, and this phone's grant for the other terminal calls. Network and the prompt.
    pub fn open_terminal(&self, signer: Arc<dyn Signer>) -> Result<TerminalList, FerbError> {
        guard(|| {
            let signer: Arc<dyn ferb_mobile::Signer> = Arc::new(SignerAdapter(signer));
            Ok(self.core()?.open_terminal(signer)?.conv())
        })
    }

    /// The Terminal list now (`pty.list`). Network.
    pub fn terminal_list(&self) -> Result<TerminalList, FerbError> {
        guard(|| Ok(self.core()?.terminal_list()?.conv()))
    }

    /// The list at once and whenever it moves (`pty.watch`), to `sink` until the stream is closed.
    pub fn watch_terminals(
        &self,
        sink: Arc<dyn TerminalListSink>,
    ) -> Result<Arc<TerminalStream>, FerbError> {
        guard(|| {
            let h = self.core()?.watch_terminals(Arc::new(ListAdapter(sink)))?;
            Ok(stream(h))
        })
    }

    /// A new session on the Mac in `cwd` (a folder from `files`; the Mac's home when none), with `command` typed into
    /// its shell once it starts (`pty.create`). Network.
    pub fn create_terminal(
        &self,
        cwd: Option<String>,
        command: Option<String>,
        cols: u16,
        rows: u16,
    ) -> Result<TerminalSession, FerbError> {
        guard(|| {
            Ok(self
                .core()?
                .create_terminal(cwd.as_deref(), command.as_deref(), cols, rows)?
                .conv())
        })
    }

    /// One session's terminal at the phone's size (`pty.attach`), to `sink` until the stream is closed; `sink` also
    /// hears this session's typing failures.
    pub fn attach_terminal(
        &self,
        id: String,
        cols: u16,
        rows: u16,
        sink: Arc<dyn TerminalSink>,
    ) -> Result<Arc<TerminalStream>, FerbError> {
        guard(|| {
            let h =
                self.core()?
                    .attach_terminal(&id, cols, rows, Arc::new(SessionAdapter(sink)))?;
            Ok(stream(h))
        })
    }

    /// Keys typed into a session (text and control characters): queued in order and sent at once or with the next
    /// call. Returns at once (safe on the UI thread).
    pub fn terminal_input(&self, id: String, text: String) -> Result<(), FerbError> {
        guard(|| Ok(self.core()?.terminal_input(&id, &text)?))
    }

    /// A paste (bracketed when the program asked for it; Enter 28 ms after it when `submit`), queued in its place.
    /// Returns at once.
    pub fn terminal_paste(&self, id: String, text: String, submit: bool) -> Result<(), FerbError> {
        guard(|| Ok(self.core()?.terminal_paste(&id, &text, submit)?))
    }

    /// The phone's terminal size (FitAddon's cols and rows), queued in order; only the latest goes. Returns at once.
    pub fn terminal_resize(&self, id: String, cols: u16, rows: u16) -> Result<(), FerbError> {
        guard(|| Ok(self.core()?.terminal_resize(&id, cols, rows)?))
    }

    /// The fit: Auto Fit, Fit Phone or Mac Width (`pty.resize {policy}`). Network.
    pub fn terminal_fit(&self, id: String, fit: TerminalFit) -> Result<TerminalSession, FerbError> {
        guard(|| Ok(self.core()?.terminal_fit(&id, fit.conv())?.conv()))
    }

    /// Ends a session (`pty.close`): its programs are hung up; a Mac tab's closes. Network.
    pub fn close_terminal(&self, id: String) -> Result<bool, FerbError> {
        guard(|| Ok(self.core()?.close_terminal(&id)?))
    }

    /// The phone left Terminal (`pty.leave`): its grant ends, so opening it again asks the unlock again. Network.
    pub fn leave_terminal(&self) -> Result<(), FerbError> {
        guard(|| Ok(self.core()?.leave_terminal()?))
    }
}
