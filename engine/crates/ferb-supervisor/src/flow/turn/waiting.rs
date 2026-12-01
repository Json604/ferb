//! ORCH-765 (superseded by APP-1156: the rotating words no longer go out; the lookups' lines below still do): the words
//! a chat turn showed from the ack until FERB's first words. While FERB works out its answer (the
//! front door's run, or the planner's when the front door fell back to it, ORCH-740) the turn's stream carries a
//! `progress {planning: true, text, started_at}` frame at once and then one every 2.5 s, cycling
//! [`crate::words::WAITING_LINES`] in order: the same frame a lookup's line and a hand-off's planning line already are,
//! so no client needs a new event (an older one draws each word as its live line). One start time for every frame, the
//! turn's, so the app's seconds count on.
//!
//! A lookup shows its own line ([`crate::words::LOOKUP_LINES`], ORCH-766) while it runs and the words pause; when the
//! last one ends the next word shows at once and the next is due 2.5 s later. The first reply or plan text frame ends
//! the words for the run (what follows is FERB's own words, a lookup's line still shows as before); a run that starts
//! again (a newer message joined it, or the front door fell back to the planner) shows them again from where they were.
//! The words run only while the turn thinks: the turn's end, a hand-off's planning line (ORCH-747, ORCH-748, written
//! after the turn answered) and a failure each come after them.

use std::sync::{Arc, Mutex};

use ferb_clock::clock::ZonedClock;
use ferb_clock::py::Time;
use serde_json::{json, Value};
use tokio::sync::Notify;

use crate::flow::{Emit, Inner};
use crate::words::{WAITING_LINES, WAITING_LINE_S};

/// ORCH-766: a lookup's line from its start event's data: its own words (`words::LOOKUP_LINES`), else (a lookup not in
/// the table) the line `progress::describe` gives a read, redacted, as before.
pub(crate) fn lookup_text(inner: &Inner, name: &str, data: &Value) -> String {
    if let Some(line) = crate::words::lookup_line(name) {
        return line.to_string();
    }
    let args = data
        .get("arguments")
        .and_then(Value::as_object)
        .cloned()
        .unwrap_or_default();
    inner.redact_text(&ferb_orchestrator::progress::describe(
        inner.deps.policy.as_ref(),
        name,
        &args,
        "read",
        None,
        None,
    ))
}

/// One chat turn's waiting words while it thinks (`Turn::waiting`).
pub struct Waiting {
    emit: Emit,
    /// The turn's start (ISO), on every frame.
    started_at: String,
    /// The injected clock (a test moves it).
    clock: Arc<dyn ZonedClock>,
    state: Mutex<State>,
    /// A lookup ended and its next word showed: the word after it is due 2.5 s from then.
    again: Notify,
}

#[derive(Default)]
struct State {
    /// Lookups running now: their line shows, the words wait.
    lookups: usize,
    /// FERB's own words started this run: no more waiting words.
    said: bool,
    /// When the next word is due (2.5 s after the last tick).
    due: Option<Time>,
}

impl Waiting {
    pub fn new(emit: Emit, started_at: String, clock: Arc<dyn ZonedClock>) -> Arc<Waiting> {
        Arc::new(Waiting {
            emit,
            started_at,
            clock,
            state: Mutex::new(State::default()),
            again: Notify::new(),
        })
    }

    fn frame(&self, text: &str) -> Value {
        json!({"type": "progress", "text": text, "planning": true, "started_at": self.started_at})
    }

    /// A tick at `now`: the next is due 2.5 s later, and the next word goes unless a lookup's line shows or FERB's own
    /// words started. The frame is sent while the state is held (a channel send, no other code: ENG-24), so a word
    /// never follows the first text frame a callback let through.
    fn tick(&self, state: &mut State, now: Time) {
        let us = (WAITING_LINE_S * 1_000_000.0) as i64;
        state.due = Some(ferb_clock::py::plus_us(&now, us).unwrap_or(now));
        // decision: APP-1156 (owner, 2026-12-01) — no rotating waiting words: the turn shows the typing dots alone while
        // FERB works out its reply; a lookup's own line (what FERB is reading) still shows while it runs
        let _ = (state, WAITING_LINES.len());
    }

    /// The words, the first at once, then one each time one is due. Never ends: the turn's thinking it is raced
    /// against ends it.
    pub async fn run(&self) {
        let start = self.clock.now();
        self.tick(&mut self.state.lock().unwrap(), start);
        loop {
            let due = self.state.lock().unwrap().due.unwrap_or(start);
            tokio::select! {
                _ = self.clock.sleep_until(due) => {
                    let now = self.clock.now();
                    let mut state = self.state.lock().unwrap();
                    // a lookup's end may have moved the next word later while this slept
                    if state.due.is_none_or(|d| now >= d) {
                        self.tick(&mut state, now);
                    }
                }
                _ = self.again.notified() => {}
            }
        }
    }

    /// A lookup started: its line shows (always, as before ORCH-765) and the words wait.
    pub fn lookup(&self, text: &str) {
        let mut state = self.state.lock().unwrap();
        state.lookups += 1;
        let _ = self.emit.send(self.frame(text));
    }

    /// A lookup ended: when none is left running, the next word at once and the one after it 2.5 s from now.
    pub fn looked(&self) {
        let now = self.clock.now();
        let mut state = self.state.lock().unwrap();
        state.lookups = state.lookups.saturating_sub(1);
        if state.lookups > 0 || state.said {
            return;
        }
        self.tick(&mut state, now);
        drop(state);
        self.again.notify_one();
    }

    /// FERB's first text frame of this run is about to be sent: no more words.
    pub fn said(&self) {
        self.state.lock().unwrap().said = true;
    }

    /// The turn thinks again (a newer message restarted it, or the front door fell back to the planner): the words
    /// go on from where they were, and a lookup of the run left behind no longer holds them.
    pub fn restart(&self) {
        let mut state = self.state.lock().unwrap();
        state.said = false;
        state.lookups = 0;
    }
}
