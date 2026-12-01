//! The adapters' common shape and the `ferb_core` contract on top of it.
//!
//! Python's `AgentRuntime` (ferb/core/interfaces.py) hands back a `RunHandle` whose `state` holds the live process,
//! and `events(run)` is an async generator the caller pulls. In Rust a run owns a child process, its readers and
//! pending tool waits, which a JSON `state` can't hold, so an adapter's `start` returns [`Started`]: the handle (its
//! `state` keeps only facts such as `start_steps`), the pulled [`EventStream`], and a [`RunControl`] for steering
//! and cancel that works while the stream is being read.
//!
//! [`CoreRuntime`] implements `ferb_core::interfaces::AgentRuntime` over any [`Adapter`]: it keeps each run's stream
//! and control by run id and pumps the stream into the channel `events` returns. That channel carries events only,
//! so what Python's generator would have raised arrives as an `error` event with `raised` set to the class name
//! (a difference the core trait's shape forces; see the crate's journal entry).

use std::collections::HashMap;
use std::sync::{Arc, Mutex};

use ferb_core::errors::FerbError;
use ferb_core::interfaces::{AgentRuntime, BoxFuture};
use ferb_core::types::{ModelRequest, RunHandle, RuntimeEvent, RuntimeEventKind, Task};
use serde_json::{Map, Value};
use tokio::sync::mpsc;

use crate::error::RuntimeError;
use crate::gen::EventStream;

/// Steering and cancel for one live run.
pub trait RunControl: Send + Sync {
    /// Python `continue_`: same-run input accepted, or `Unsupported` when the run can't take it.
    fn steer<'a>(&'a self, message: &'a str) -> BoxFuture<'a, Result<(), RuntimeError>>;
    /// Ends the run: its process killed and reaped, its readers stopped, its files removed.
    fn cancel(&self) -> BoxFuture<'_, ()>;
    /// RUN-477: usage the provider reported for this run that no `usage` event carried (a run cancelled, stopped or
    /// failed before its runtime reported it), one record per model call or per run as the runtime counts it, each
    /// marked `recorded_at_end`; taken once.
    fn unreported_usage(&self) -> Vec<Map<String, Value>> {
        Vec::new()
    }
    /// ORCH-760 (ORCH-719 item 4): the size of the run's conversation as its runtime last reported it, in tokens:
    /// the newest model request's whole prompt (cached, uncached and newly cached), None before any report. Codex
    /// from its token usage, Claude Code from FERB's relay per request, FERB's API loop from its own usage.
    fn context_tokens(&self) -> Option<i64> {
        None
    }
}

pub struct Started {
    pub handle: RunHandle,
    pub events: EventStream,
    pub control: Arc<dyn RunControl>,
}

/// One runtime adapter, as the orchestrator builds it for one call.
pub trait Adapter: Send + Sync {
    fn name(&self) -> &str;
    fn start<'a>(
        &'a self,
        task: &'a Task,
        request: &'a ModelRequest,
        run_token: &'a str,
    ) -> BoxFuture<'a, Result<Started, RuntimeError>>;
    /// RUN-494, ORCH-781: the runtime may get ready for a call like this one before it comes (`with_token`: the call
    /// will be given a run token; `trigger`: what asked, [`crate::ready::trigger`]). Codex, agy and Claude Code start
    /// their program ahead ([`crate::codex::spare`], [`crate::agy::spare`], [`crate::claude::spare`]); every other
    /// runtime does nothing. It never makes a model call, but for Codex's warm-up trial ([`crate::ready::WARM_UP_KEY`]).
    fn prepare(&self, _with_token: bool, _trigger: &str) {}
}

/// A runtime event from kind and data.
pub fn event(kind: RuntimeEventKind, data: Value) -> RuntimeEvent {
    let data = match data {
        Value::Object(m) => m,
        _ => Map::new(),
    };
    RuntimeEvent { kind, data }
}

/// RUN-480 (kb/plans/front-door.md, step 4): FERB's capability name for a tool name as a runtime sent it, mapped back
/// through the run's own `tool_names` with the adapters' `mcp_name`; None when it names none of them.
pub fn capability(tool_names: &[String], sent: &str) -> Option<String> {
    tool_names
        .iter()
        .find(|n| crate::codex::mcp_name(n) == sent)
        .cloned()
}

/// RUN-480: a plain-mode run's tool event, the same on every runtime: `tool` as the runtime sent it, `name` FERB's
/// capability (absent when it maps to none), `phase` "started" (arguments null until known) or "completed" (the full
/// arguments and whether the result was an error). Only a plain-mode run (a supervisor run without an answer form)
/// emits these; every other run's tool events are as recorded.
pub fn tool_phase(
    tool: Value,
    name: Option<String>,
    phase: &str,
    arguments: Value,
    error: Option<bool>,
) -> Value {
    let mut m = Map::new();
    m.insert("tool".into(), tool);
    if let Some(n) = name {
        m.insert("name".into(), Value::String(n));
    }
    m.insert("phase".into(), Value::String(phase.into()));
    m.insert("arguments".into(), arguments);
    if let Some(e) = error {
        m.insert("error".into(), Value::Bool(e));
    }
    Value::Object(m)
}

/// A started run's stream (until `events` takes it) and control.
type Live = (Option<EventStream>, Arc<dyn RunControl>);

/// `ferb_core::interfaces::AgentRuntime` over an [`Adapter`].
pub struct CoreRuntime<A: Adapter> {
    adapter: A,
    runs: Mutex<HashMap<String, Live>>,
    /// RUN-477: each cancelled run's usage no event carried, until `unreported_usage` takes it.
    left: Mutex<HashMap<String, Vec<Map<String, Value>>>>,
}

impl<A: Adapter> CoreRuntime<A> {
    pub fn new(adapter: A) -> Self {
        CoreRuntime {
            adapter,
            runs: Mutex::new(HashMap::new()),
            left: Mutex::new(HashMap::new()),
        }
    }

    fn control(&self, run: &RunHandle) -> Option<Arc<dyn RunControl>> {
        self.runs
            .lock()
            .ok()
            .and_then(|r| r.get(&run.id).map(|(_, c)| c.clone()))
    }
}

impl<A: Adapter> AgentRuntime for CoreRuntime<A> {
    fn name(&self) -> &str {
        self.adapter.name()
    }

    fn start<'a>(
        &'a self,
        task: &'a Task,
        request: &'a ModelRequest,
        run_token: &'a str,
    ) -> BoxFuture<'a, Result<RunHandle, FerbError>> {
        Box::pin(async move {
            let started = self
                .adapter
                .start(task, request, run_token)
                .await
                .map_err(|e| e.to_ferb())?;
            if let Ok(mut runs) = self.runs.lock() {
                runs.insert(
                    started.handle.id.clone(),
                    (Some(started.events), started.control),
                );
            }
            Ok(started.handle)
        })
    }

    fn events(&self, run: &RunHandle) -> mpsc::Receiver<RuntimeEvent> {
        let (tx, rx) = mpsc::channel(1);
        let stream = self
            .runs
            .lock()
            .ok()
            .and_then(|mut r| r.get_mut(&run.id).and_then(|(s, _)| s.take()));
        if let Some(mut stream) = stream {
            tokio::spawn(async move {
                while let Some(item) = stream.next().await {
                    let ev = match item {
                        Ok(ev) => ev,
                        Err(e) => event(
                            RuntimeEventKind::Error,
                            serde_json::json!({"message": e.to_string(), "raised": e.class()}),
                        ),
                    };
                    if tx.send(ev).await.is_err() {
                        stream.close().await;
                        return;
                    }
                }
            });
        }
        rx
    }

    fn continue_run<'a>(
        &'a self,
        run: &'a RunHandle,
        message: &'a str,
    ) -> BoxFuture<'a, Result<(), FerbError>> {
        Box::pin(async move {
            match self.control(run) {
                Some(c) => c.steer(message).await.map_err(|e| e.to_ferb()),
                None => Err(FerbError::Unsupported("the run has already ended".into())),
            }
        })
    }

    fn cancel<'a>(&'a self, run: &'a RunHandle) -> BoxFuture<'a, ()> {
        Box::pin(async move {
            let control = self
                .runs
                .lock()
                .ok()
                .and_then(|mut r| r.remove(&run.id).map(|(_, c)| c));
            if let Some(c) = control {
                c.cancel().await;
                let usage = c.unreported_usage();
                if !usage.is_empty() {
                    if let Ok(mut left) = self.left.lock() {
                        left.insert(run.id.clone(), usage);
                    }
                }
            }
        })
    }

    fn unreported_usage(&self, run: &RunHandle) -> Vec<Map<String, Value>> {
        self.left
            .lock()
            .ok()
            .and_then(|mut l| l.remove(&run.id))
            .unwrap_or_default()
    }
}

/// A run its caller never cancelled (the call was dropped part way: an import the owner cancelled, a shutdown) is
/// ended here, as Python's `finally: await rt.cancel(run)` ended it; its program then goes at once, not at its next
/// event.
impl<A: Adapter> Drop for CoreRuntime<A> {
    fn drop(&mut self) {
        let left: Vec<Arc<dyn RunControl>> = match self.runs.get_mut() {
            Ok(runs) => runs.drain().map(|(_, (_, c))| c).collect(),
            Err(_) => Vec::new(),
        };
        if left.is_empty() {
            return;
        }
        if let Ok(handle) = tokio::runtime::Handle::try_current() {
            for control in left {
                handle.spawn(async move { control.cancel().await });
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::atomic::{AtomicUsize, Ordering};

    struct Control(Arc<AtomicUsize>, Mutex<Vec<Map<String, Value>>>);
    impl RunControl for Control {
        fn steer<'a>(&'a self, _m: &'a str) -> BoxFuture<'a, Result<(), RuntimeError>> {
            Box::pin(async { Err(RuntimeError::unsupported("no")) })
        }
        fn cancel(&self) -> BoxFuture<'_, ()> {
            self.0.fetch_add(1, Ordering::SeqCst);
            Box::pin(async {})
        }
        fn unreported_usage(&self) -> Vec<Map<String, Value>> {
            std::mem::take(&mut *self.1.lock().unwrap())
        }
    }

    struct Fake(Arc<AtomicUsize>);
    impl Adapter for Fake {
        fn name(&self) -> &str {
            "fake"
        }
        fn start<'a>(
            &'a self,
            task: &'a Task,
            _request: &'a ModelRequest,
            _run_token: &'a str,
        ) -> BoxFuture<'a, Result<Started, RuntimeError>> {
            Box::pin(async move {
                let at_end = serde_json::json!({"input_tokens": 1234, "recorded_at_end": true});
                Ok(Started {
                    handle: RunHandle {
                        id: format!("run-{}", task.id),
                        runtime: "fake".into(),
                        task_id: task.id.clone(),
                        state: Map::new(),
                    },
                    events: EventStream::empty(),
                    control: Arc::new(Control(
                        self.0.clone(),
                        Mutex::new(vec![at_end.as_object().cloned().unwrap()]),
                    )),
                })
            })
        }
    }

    fn task(id: &str) -> Task {
        Task {
            id: id.into(),
            parent_id: None,
            goal: "learn".into(),
            device_id: "dev".into(),
            identity: ferb_core::types::Identity::Owner,
            scopes: Default::default(),
            role: ferb_core::types::TaskRole::Verifier,
            request_id: id.into(),
            success_conditions: Vec::new(),
            deadline: None,
        }
    }

    fn request() -> ModelRequest {
        ModelRequest {
            system: "s".into(),
            parts: vec!["p".into()],
            cacheable: 0,
            images: Vec::new(),
        }
    }

    // decision: RUN-477, RUN-493 — a learning call's run (this is the runtime the daemon's learners get) hands over the usage
    // no event carried once it is cancelled, once
    #[tokio::test]
    async fn a_cancelled_run_hands_over_its_unreported_usage_once() {
        let cancels = Arc::new(AtomicUsize::new(0));
        let rt = CoreRuntime::new(Fake(cancels.clone()));
        let run = rt.start(&task("a"), &request(), "").await.unwrap();
        assert!(
            rt.unreported_usage(&run).is_empty(),
            "nothing before the cancel"
        );
        rt.cancel(&run).await;
        let left = rt.unreported_usage(&run);
        assert_eq!(left.len(), 1);
        assert_eq!(left[0]["input_tokens"], 1234);
        assert!(rt.unreported_usage(&run).is_empty(), "taken once");
        assert_eq!(cancels.load(Ordering::SeqCst), 1);
    }

    // a run its caller never cancelled (the call was dropped) is ended when the runtime goes, as Python's `finally`
    // ended it; one already cancelled is not cancelled again
    #[tokio::test]
    async fn a_run_left_open_is_cancelled_when_its_runtime_is_dropped() {
        let cancels = Arc::new(AtomicUsize::new(0));
        let rt = CoreRuntime::new(Fake(cancels.clone()));
        let done = rt.start(&task("a"), &request(), "").await.unwrap();
        rt.cancel(&done).await;
        let _open = rt.start(&task("b"), &request(), "").await.unwrap();
        drop(rt);
        for _ in 0..10 {
            tokio::task::yield_now().await;
        }
        assert_eq!(cancels.load(Ordering::SeqCst), 2);
    }
}
