//! ORCH-781 (owner, 2026-12-01: "let me measure myself"): the front door's ready programs written to FERB's own store,
//! read by tools/ferb-dash's "Ready programs" view. Never content: runtime, ids, trigger, model and effort, process
//! numbers, timings and token counts.
//!
//! - `runtime.ready`: one span per program started ahead (input: runtime, id, trigger, model, effort, pid), finished
//!   when it ends (output: why, age_ms, samples).
//! - `runtime.ready.sample`: under it, one span a minute while it waits: its process tree's resident size and
//!   physical footprint, and the CPU seconds it used since the last sample.
//! - `model.usage` (`warm_up: true`, role `front_door_warm_up`): under it, Codex's warm-up turn (the trial): its
//!   timing and tokens, the same token names as a message's usage record. It hangs under no `model.turn`, so it never
//!   counts as one of the owner's messages.
//!
//! A message's own record (ready program taken or not, why, its age and trigger) is in its turn's timing
//! (`timing.call.ready_program`, ferb-worker).

use std::collections::HashMap;
use std::sync::{Arc, Mutex};
use std::time::Duration;

use ferb_runtimes::ready::{ReadyLog, Started};
use ferb_sanitize::redact::Redactor;
use serde_json::{json, Value};

use crate::basics::SharedDb;

/// How often a waiting program is sampled (the owner's "each minute" in T-1363's brief).
pub const SAMPLE_EVERY: Duration = Duration::from_secs(60);

/// One reading of a program's process tree.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Reading {
    pub resident_bytes: i64,
    pub footprint_bytes: i64,
    pub cpu_s: f64,
    pub processes: usize,
}

/// Reads a process tree (the daemon: libproc; tests: a fake).
pub trait Sampler: Send + Sync {
    fn read(&self, pid: u32) -> Option<Reading>;
}

/// The Mac's: the program and every process under it, by libproc (resources.rs's readings).
pub struct MacSampler(pub crate::resources::MacReadings);

impl Sampler for MacSampler {
    fn read(&self, pid: u32) -> Option<Reading> {
        use crate::resources::Readings;
        let root = self.0.process(pid as i32)?;
        let mut out = Reading {
            resident_bytes: self.0.resident(pid as i32).unwrap_or(0),
            footprint_bytes: root.footprint,
            cpu_s: root.cpu_s,
            processes: 1,
        };
        let mut todo = self.0.children(pid as i32);
        let mut seen = std::collections::HashSet::new();
        while let Some(p) = todo.pop() {
            if !seen.insert(p) {
                continue;
            }
            if let Some(proc_) = self.0.process(p) {
                out.resident_bytes += self.0.resident(p).unwrap_or(0);
                out.footprint_bytes += proc_.footprint;
                out.cpu_s += proc_.cpu_s;
                out.processes += 1;
                todo.extend(self.0.children(p));
            }
        }
        Some(out)
    }
}

struct Open {
    span: ferb_store::spans::Span,
    sampling: Option<tokio::task::JoinHandle<()>>,
    samples: Arc<Mutex<u64>>,
}

/// The ready programs' spans in the daemon's store.
pub struct ReadySpans {
    db: SharedDb,
    redactor: Arc<Redactor>,
    clock: Arc<dyn ferb_core::interfaces::Clock>,
    ids: Arc<dyn ferb_core::interfaces::IdSource>,
    sampler: Option<Arc<dyn Sampler>>,
    every: Duration,
    open: Mutex<HashMap<String, Open>>,
}

impl ReadySpans {
    pub fn new(
        db: SharedDb,
        redactor: Arc<Redactor>,
        clock: Arc<dyn ferb_core::interfaces::Clock>,
        ids: Arc<dyn ferb_core::interfaces::IdSource>,
        sampler: Option<Arc<dyn Sampler>>,
        every: Duration,
    ) -> Arc<ReadySpans> {
        Arc::new(ReadySpans {
            db,
            redactor,
            clock,
            ids,
            sampler,
            every,
            open: Mutex::new(HashMap::new()),
        })
    }

    fn spans<T>(&self, f: impl FnOnce(&ferb_store::spans::SpanStore<'_>) -> T) -> T {
        let db = crate::basics::lock(&self.db);
        let r = self.redactor.clone();
        let s = ferb_store::spans::SpanStore::new(
            &db,
            Box::new(ferb_gateway::gateway::StoreTime(self.clock.clone())),
            Box::new(ferb_gateway::gateway::StoreIds(self.ids.clone())),
            Box::new(move |v: &Value| r.value(v)),
            Box::new(|kind: &str| ferb_policy::rules::REVERSIBLE.contains(&kind)),
        );
        f(&s)
    }

    /// One finished span at once (a sample, a warm-up).
    fn record(&self, kind: &str, input: &Value, parent: Option<&str>, output: &Value) {
        self.spans(|s| {
            if let Ok(mut span) = s.start(kind, input, None, parent, None) {
                let _ = s.finish(
                    &mut span,
                    ferb_store::spans::Finish {
                        output: Some(output),
                        error: None,
                        cost_usd: None,
                        origin: None,
                        summary: None,
                    },
                );
            }
        });
    }

    fn parent_of(&self, id: &str) -> Option<String> {
        crate::basics::lock(&self.open)
            .get(id)
            .map(|o| o.span.id.clone())
    }

    /// Samples the program `pid` every [`SAMPLE_EVERY`] while its span is open.
    fn sample(self: &Arc<Self>, runtime: &str, id: &str, pid: u32) {
        let Some(sampler) = self.sampler.clone() else {
            return;
        };
        let Ok(handle) = tokio::runtime::Handle::try_current() else {
            return;
        };
        let (me, runtime, id) = (Arc::downgrade(self), runtime.to_string(), id.to_string());
        let samples = {
            let open = crate::basics::lock(&self.open);
            let Some(o) = open.get(&id) else { return };
            o.samples.clone()
        };
        let every = self.every;
        let key = id.clone();
        let task = handle.spawn(async move {
            let mut last_cpu: Option<f64> = None;
            loop {
                tokio::time::sleep(every).await;
                let Some(me) = me.upgrade() else { return };
                let Some(parent) = me.parent_of(&id) else {
                    return;
                };
                let Some(r) = sampler.read(pid) else {
                    return;
                };
                let used = last_cpu.map(|l| (r.cpu_s - l).max(0.0));
                last_cpu = Some(r.cpu_s);
                *crate::basics::lock(&samples) += 1;
                me.record(
                    "runtime.ready.sample",
                    &json!({"runtime": runtime, "id": id}),
                    Some(&parent),
                    &json!({"resident_bytes": r.resident_bytes, "footprint_bytes": r.footprint_bytes,
                        "cpu_s_total": (r.cpu_s * 1000.0).round() / 1000.0,
                        "cpu_s": used.map(|u| (u * 1000.0).round() / 1000.0),
                        "processes": r.processes}),
                );
            }
        });
        if let Some(o) = crate::basics::lock(&self.open).get_mut(&key) {
            if let Some(old) = o.sampling.replace(task) {
                old.abort();
            }
        }
    }
}

/// The [`ReadyLog`] over [`ReadySpans`] (its own handle so sampling tasks can hold it weakly).
pub struct Log(pub Arc<ReadySpans>);

impl ReadyLog for Log {
    fn started(&self, p: &Started) {
        let input = json!({"runtime": p.runtime, "id": p.id, "trigger": p.trigger, "model": p.model,
            "effort": p.effort, "pid": p.pid});
        let span = self
            .0
            .spans(|s| s.start("runtime.ready", &input, None, None, None));
        let Ok(span) = span else { return };
        crate::basics::lock(&self.0.open).insert(
            p.id.clone(),
            Open {
                span,
                sampling: None,
                samples: Arc::default(),
            },
        );
        if let Some(pid) = p.pid {
            self.0.sample(&p.runtime, &p.id, pid);
        }
    }

    fn running(&self, runtime: &str, id: &str, pid: u32) {
        self.0.sample(runtime, id, pid);
    }

    fn ended(&self, _runtime: &str, id: &str, why: &str, age_ms: i64) {
        let Some(mut open) = crate::basics::lock(&self.0.open).remove(id) else {
            return;
        };
        if let Some(t) = open.sampling.take() {
            t.abort();
        }
        let samples = *crate::basics::lock(&open.samples);
        let output = json!({"why": why, "age_ms": age_ms, "samples": samples});
        self.0.spans(|s| {
            let _ = s.finish(
                &mut open.span,
                ferb_store::spans::Finish {
                    output: Some(&output),
                    error: None,
                    cost_usd: None,
                    origin: None,
                    summary: None,
                },
            );
        });
    }

    fn warm_up(&self, runtime: &str, id: &str, facts: Value) {
        let parent = self.0.parent_of(id);
        let mut output = facts;
        output["warm_up"] = json!(true);
        output["ready_id"] = json!(id);
        if let Some(Value::Object(u)) = output.get("usage").cloned() {
            for (k, v) in u {
                output[k.as_str()] = v;
            }
        }
        self.0.record(
            "model.usage",
            &json!({"runtime": runtime, "role": "front_door_warm_up", "warm_up": true}),
            parent.as_deref(),
            &output,
        );
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use ferb_core::when::DateTime;

    struct At;
    impl ferb_core::interfaces::Clock for At {
        fn now(&self) -> DateTime {
            ferb_core::when::parse("2026-12-01T10:00:00+00:00").unwrap()
        }
        fn monotonic(&self) -> f64 {
            0.0
        }
        fn sleep_until(&self, _t: DateTime) -> ferb_core::interfaces::BoxFuture<'_, ()> {
            Box::pin(async {})
        }
    }

    struct Tree(Mutex<f64>);
    impl Sampler for Tree {
        fn read(&self, pid: u32) -> Option<Reading> {
            assert_eq!(pid, 4242);
            let mut cpu = crate::basics::lock(&self.0);
            *cpu += 1.5;
            Some(Reading {
                resident_bytes: 337 << 20,
                footprint_bytes: 300 << 20,
                cpu_s: *cpu,
                processes: 2,
            })
        }
    }

    type Row = (String, Option<String>, Value, Value);

    fn rows(db: &SharedDb) -> Vec<Row> {
        let db = crate::basics::lock(db);
        let mut q = db
            .conn()
            .prepare(
                "SELECT id, parent_id, kind, input_json, output_json FROM spans ORDER BY rowid",
            )
            .unwrap();
        let v = |s: Option<String>| {
            s.and_then(|s| serde_json::from_str(&s).ok())
                .unwrap_or(Value::Null)
        };
        q.query_map([], |r| {
            Ok((
                format!("{}#{}", r.get::<_, String>(2)?, r.get::<_, String>(0)?),
                r.get::<_, Option<String>>(1)?,
                v(r.get::<_, Option<String>>(3)?),
                v(r.get::<_, Option<String>>(4)?),
            ))
        })
        .unwrap()
        .map(|r| r.unwrap())
        .collect()
    }

    // decision: ORCH-781 — what the owner measures is in FERB's store: each ready program's span (what started it, its
    // model and effort, why and when it ended), its process tree sampled each minute under it (resident size,
    // footprint, CPU used since the last sample), and Codex's warm-up as a `model.usage` marked as one, under it and
    // under no message
    #[tokio::test(start_paused = true)]
    async fn ready_programs_their_samples_and_warm_ups_are_spans_in_the_store() {
        let dir = tempfile::tempdir().unwrap();
        let db = ferb_store::Db::open(dir.path().join("ferb.db")).unwrap();
        db.migrate().unwrap();
        let db: SharedDb = Arc::new(Mutex::new(db));
        let spans = ReadySpans::new(
            db.clone(),
            Arc::new(Redactor::new(&[], &[])),
            Arc::new(At),
            Arc::new(ferb_core::ids::SequentialIds::new("s")),
            Some(Arc::new(Tree(Mutex::new(10.0)))),
            Duration::from_secs(60),
        );
        let log = Log(spans);
        log.started(&Started {
            runtime: "codex".into(),
            id: "codex-1".into(),
            trigger: "typing".into(),
            pid: Some(4242),
            model: "gpt-5.6-sol".into(),
            effort: "low".into(),
        });
        log.warm_up(
            "codex",
            "codex-1",
            json!({"status": "completed", "total_ms": 900,
                "usage": {"input_tokens": 3100, "cached_input_tokens": 2900, "output_tokens": 2}}),
        );
        tokio::time::sleep(Duration::from_secs(150)).await;
        log.ended("codex", "codex-1", "taken", 150_000);
        tokio::time::sleep(Duration::from_secs(120)).await;
        let rows = rows(&db);
        let kinds: Vec<&str> = rows
            .iter()
            .map(|r| r.0.split('#').next().unwrap())
            .collect();
        assert_eq!(
            kinds,
            [
                "runtime.ready",
                "model.usage",
                "runtime.ready.sample",
                "runtime.ready.sample"
            ],
            "two samples in 150 s, none after its end"
        );
        let ready_id = rows[0].0.split('#').nth(1).unwrap().to_string();
        assert_eq!(
            rows[0].2,
            json!({"runtime": "codex", "id": "codex-1", "trigger": "typing", "model": "gpt-5.6-sol",
                "effort": "low", "pid": 4242})
        );
        assert_eq!(
            rows[0].3,
            json!({"why": "taken", "age_ms": 150_000, "samples": 2})
        );
        let warm = &rows[1];
        assert_eq!(warm.1.as_deref(), Some(ready_id.as_str()));
        assert_eq!(warm.2["warm_up"], json!(true));
        assert_eq!(warm.2["role"], json!("front_door_warm_up"));
        assert_eq!(
            (
                &warm.3["input_tokens"],
                &warm.3["cached_input_tokens"],
                &warm.3["warm_up"]
            ),
            (&json!(3100), &json!(2900), &json!(true))
        );
        assert_eq!(rows[2].1.as_deref(), Some(ready_id.as_str()));
        assert_eq!(rows[2].3["resident_bytes"], json!(337 << 20));
        assert_eq!(
            rows[2].3["cpu_s"],
            Value::Null,
            "the first sample has no earlier one"
        );
        assert_eq!(rows[3].3["cpu_s"], json!(1.5));
        assert_eq!(rows[3].3["processes"], json!(2));
    }
}
