//! `results.undos`, `results.undo`, `results.put_back` and the `result.undo` event (APP-1192; not Python's): the
//! owner takes back, whole, what a result's card shows FERB did, and can put it back.
//!
//! One state function says where each undo stands, from the stores and the disk: a reminder or timer (pending: can;
//! cancelled with its time ahead: undone; gone off: gone), a schedule, a memory, the files a request moved and a file
//! it made. The calls change something only from the state that allows it; a press on a card that is out of date
//! answers the state now and changes nothing. Nothing here judges anything: every answer is a stored state, a
//! file's identity or its time.
//!
//! Never offered (no id is ever made for them): a send, a reply, a post, a call, a payment, a booking, a calendar
//! event, a changed schedule's change, an overwritten or edited file (its copy is in Settings → Data).
//!
//! decision: DMN-626

use std::rc::Rc;

use ferb_orchestrator::undo::{self as u, Made, Moved, Stand, What};
use ferb_rpc::server::{HandlerError, HandlerResult};
use ferb_rpc::wire::Params;
use ferb_store::Db;
use serde_json::{json, Value};

use super::{ok, Handler, State};
use crate::shared::{object, refusal};

/// The owner's Undo on his files, made where FERB's file tools and protection lists live (the composed daemon).
/// Each call is the owner's own act: only the rules that are never lifted close a path to it.
pub trait FileUndo: Send + Sync {
    /// Every moved item back where it was, or none.
    fn back(&self, moves: &[Moved]) -> Result<(), String>;
    /// Every item moved again to where the task had put it, or none.
    fn again(&self, moves: &[Moved]) -> Result<(), String>;
    /// The made file to the Bin, with a recovery record so it can be put back.
    fn bin(&self, made: &Made, task_id: &str, db: &Db) -> Result<(), String>;
    /// The made file is in the Bin where `bin` put it.
    fn binned(&self, made: &Made, db: &Db) -> bool;
    /// The made file back from the Bin.
    fn unbin(&self, made: &Made, db: &Db) -> Result<(), String>;
}

/// The journal's rows about one undo, newest decides: taken back (and can be put back), taken back for good
/// (something beside it went that FERB can't restore), put back.
const UNDONE: &str = "result.undone";
const UNDONE_FOR_GOOD: &str = "result.undone_for_good";
const PUT_BACK: &str = "result.put_back";

fn err(e: impl std::fmt::Display) -> HandlerError {
    super::store_error(e)
}

fn last(st: &State, id: &str) -> Result<Option<String>, HandlerError> {
    st.journal
        .latest_kind(&[UNDONE, UNDONE_FOR_GOOD, PUT_BACK], "id", id)
        .map_err(super::learning_error)
}

/// Where one undo stands now: `{id, state, words?, why?}`.
pub fn state(st: &State, id: &str) -> Result<Value, HandlerError> {
    let can = || u::said(id, "can", None, None);
    let undone = |words: &str| u::said(id, "undone", Some(words), None);
    let gone = |why: Option<&str>| u::said(id, "gone", None, why);
    let Some(what) = What::of(id) else {
        return Ok(gone(None));
    };
    Ok(match what {
        What::Timer(tid) => {
            let timers = st.timers_plain();
            match timers.get(&tid).map_err(err)? {
                Some(t) if t.kind == "reminder" || t.kind == "timer" => match t.state.as_str() {
                    "pending" | "claimed" => can(),
                    "cancelled" if t.fire_at > st.now() => undone(u::REMOVED),
                    // one that repeats goes on after its first run: nothing here says "gone off" about it
                    "delivered" if timers.rule_of(&tid).map_err(err)?.is_none() => {
                        gone(Some(u::GONE_OFF))
                    }
                    _ => gone(None),
                },
                _ => gone(None),
            }
        }
        What::Schedule(sid) => match st.schedules().get(&sid).map_err(err)? {
            Some(s) if s.state == "active" || s.state == "paused" => can(),
            Some(s) if s.state == "cancelled" && super::schedules::next_for(st, &s)?.is_some() => {
                undone(u::REMOVED)
            }
            _ => gone(None),
        },
        What::Memory(mid) => match st.memory.get(&mid).map_err(super::learning_error)? {
            Some(it) if it.status == "active" && it.valid_to.is_none() => can(),
            Some(it) if it.status == "retracted" => match last(st, id)?.as_deref() {
                Some(UNDONE)
                    if st
                        .memory
                        .can_unretract(&mid)
                        .map_err(super::learning_error)? =>
                {
                    undone(u::NOT_KEPT)
                }
                // its Undo also cleared a sign-in name FERB can't fill in again: said, with no way back offered
                Some(UNDONE_FOR_GOOD) => gone(Some(u::NOT_KEPT)),
                _ => gone(None),
            },
            _ => gone(None),
        },
        What::Files(task) => {
            let moves = u::moves(st.db(), &task).map_err(err)?;
            match (st.file_undo.is_some(), u::stand(&moves)) {
                (false, _) | (true, Stand::Changed(0)) => gone(None),
                (true, Stand::Can) => can(),
                (true, Stand::Undone) => undone(u::MOVED_BACK),
                (true, Stand::Changed(n)) => gone(Some(&u::changed_since(n))),
            }
        }
        What::Made(span) => match (&st.file_undo, u::made(st.db(), &span).map_err(err)?) {
            (Some(_), Some((made, _))) if u::untouched(&made) => can(),
            (Some(files), Some((made, _))) if files.binned(&made, st.db()) => undone(u::REMOVED),
            _ => gone(None),
        },
    })
}

/// The undo's state now, told to every client (`result.undo`).
pub fn tell(st: &State, id: &str) -> Result<Value, HandlerError> {
    let now = state(st, id)?;
    st.publish("result.undo", now.clone());
    Ok(now)
}

/// A reminder or timer changed state on its own (it went off, it was cancelled): its undo's state is told. Never
/// fails the change it follows.
pub fn timer_changed(st: &State, timer_id: &str) {
    let _ = tell(st, &What::Timer(timer_id.to_string()).id());
}

fn id_of(params: &Params, name: &str) -> Result<String, HandlerError> {
    match params.get("id") {
        Some(Value::String(id)) if !id.is_empty() => Ok(id.clone()),
        _ => Err(refusal(format!("{name} needs an undo's id"))),
    }
}

fn files(st: &State) -> Result<&dyn FileUndo, HandlerError> {
    st.file_undo
        .as_deref()
        .ok_or_else(|| refusal("FERB can't move files back here; nothing was moved"))
}

/// `results.undos {ids}`: where each stands now, in the order asked.
async fn undos(st: Rc<State>, params: Params) -> HandlerResult {
    let ids: Vec<&str> = match params.get("ids") {
        Some(Value::Array(ids)) if ids.iter().all(Value::is_string) => {
            ids.iter().filter_map(Value::as_str).collect()
        }
        _ => return Err(refusal("results.undos needs ids, a list of undo ids")),
    };
    let mut out = Vec::with_capacity(ids.len());
    for id in ids {
        out.push(state(&st, id)?);
    }
    ok(json!({"undos": out}))
}

/// `results.undo {id}`: taken back, whole, when it stands at `can`; else the state now and nothing changed.
async fn undo(st: Rc<State>, params: Params) -> HandlerResult {
    let id = id_of(&params, "results.undo")?;
    let now = state(&st, &id)?;
    if now["state"] != "can" {
        return Ok(object(now));
    }
    let mut kind = UNDONE;
    let mut told = false;
    match What::of(&id) {
        Some(What::Timer(tid)) => {
            // the timer's own change tells its undo's state (`timer_changed`)
            told = st.timers().cancel(&tid).map_err(err)?;
        }
        Some(What::Schedule(sid)) => {
            // the schedule's own cancel tells its undo's state
            super::schedules::schedule_change(&st, &sid, "cancel", "")?;
            told = true;
        }
        Some(What::Memory(mid)) => {
            st.memory
                .retract(&mid, "the owner's Undo", false)
                .map_err(super::learning_error)?;
            if super::memory::clear_login_names(&st, std::slice::from_ref(&mid)).await {
                kind = UNDONE_FOR_GOOD;
            }
        }
        Some(What::Files(task)) => {
            let moves = u::moves(st.db(), &task).map_err(err)?;
            files(&st)?.back(&moves).map_err(refusal)?;
        }
        Some(What::Made(span)) => {
            if let Some((made, task)) = u::made(st.db(), &span).map_err(err)? {
                files(&st)?.bin(&made, &task, st.db()).map_err(refusal)?;
            }
        }
        None => {}
    }
    st.journal(kind, json!({"id": id}), None)?;
    let now = if told {
        state(&st, &id)?
    } else {
        tell(&st, &id)?
    };
    Ok(object(now))
}

/// `results.put_back {id}`: there again, when it stands at `undone`; else the state now and nothing changed.
async fn put_back(st: Rc<State>, params: Params) -> HandlerResult {
    let id = id_of(&params, "results.put_back")?;
    let now = state(&st, &id)?;
    if now["state"] != "undone" {
        return Ok(object(now));
    }
    let back = match What::of(&id) {
        Some(What::Timer(tid)) => st.timers().put_back(&tid).map_err(err)?,
        Some(What::Schedule(sid)) => super::schedules::schedule_put_back(&st, &sid)?,
        Some(What::Memory(mid)) => st.memory.unretract(&mid).map_err(super::learning_error)?,
        Some(What::Files(task)) => {
            let moves = u::moves(st.db(), &task).map_err(err)?;
            files(&st)?.again(&moves).map_err(refusal)?;
            true
        }
        Some(What::Made(span)) => match u::made(st.db(), &span).map_err(err)? {
            Some((made, _)) => {
                files(&st)?.unbin(&made, st.db()).map_err(refusal)?;
                true
            }
            None => false,
        },
        None => false,
    };
    if back {
        st.journal(PUT_BACK, json!({"id": id}), None)?;
    }
    Ok(object(tell(&st, &id)?))
}

pub(crate) fn handlers() -> Vec<(&'static str, Handler)> {
    vec![
        ("results.undos", |s, p| Box::pin(undos(s, p))),
        ("results.undo", |s, p| Box::pin(undo(s, p))),
        ("results.put_back", |s, p| Box::pin(put_back(s, p))),
    ]
}
