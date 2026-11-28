//! The trials' offline harness (Stage 0 and the checker replays' requests). No model, no network, no write outside
//! the folders it is given.
//!
//! - `checks <owner.db> <out>`: journal 288's measurement on the repo's own `check_evidence`, plus for each recorded
//!   check `<out>/<check span id>/off.json` (the check's request as it ran: FERB.app today, the middle path off),
//!   `on.json` (the same check rebuilt as the middle path builds it), `meta.json`, and `<out>/spans.db`: only the spans
//!   those checks' tasks recorded before their last check (what the MCP stand-in answers from).
//! - `tool-core <owner.db>`: which tools ORCH-756's core would have listed by line that each recorded worker run
//!   called (`ferb_gateway::tool_core::choose`, fed what the gateway would have read at that run's start).
//! - `fresh-run <owner.db>`: the conversation size each recorded worker run's runtime reported, whether ORCH-760's
//!   fresh run would have fired, and the hand-off note `hand_off::note` builds at that point (1,500 and 6,000 tokens).
//! - `evidence <spans.db> <args.json>`: one task_evidence answer, by FERB's own `TaskEvidence`, over the spans
//!   recorded before the replayed check began (the MCP stand-in calls it per request).
//!
//! Safety: the owner's store is opened read-only (`SQLITE_OPEN_READ_ONLY`); the span store FERB's code reads is a
//! scratch database (`Work`) next to the output, filled by copying rows, so nothing is ever written to the copy it
//! reads. Reports print counts, sizes and tool names only; the request files hold the recorded text and go only to the
//! output folder the caller names (the scratchpad).

use std::collections::{BTreeMap, BTreeSet};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::Arc;

use ferb_context::{ContextBlock, Tokenizer};
use ferb_core::types::{ActionSpec, ModelLimits, ToolContext};
use ferb_gateway::catalog::{self, Live};
use ferb_gateway::tool::{Args, Registry, Tool, ToolError, ToolOutput};
use ferb_gateway::tool_core::{self, Kind, Targets};
use ferb_orchestrator::check_evidence::{self, Call};
use ferb_orchestrator::evidence::{EvidenceArgs, TaskEvidence};
use ferb_rpc::auth::{Identity, RunGrant};
use ferb_store::spans::SpanStore;
use ferb_store::Db;
use regex::Regex;
use rusqlite::{params, Connection, OpenFlags};
use serde_json::{json, Value};

/// ORCH-696: the most calls a check makes of its own (ferb-supervisor flow/attempt.rs:37 `CHECK_CALLS`).
const CHECK_CALLS: u64 = 6;
/// ferb-supervisor words.rs:383 `LIVE_FACTS` (copied; tests/test_checker.py checks it still reads so).
const LIVE_FACTS: &str =
    "Facts about this FERB now (they change between checks, so they come last):";
/// ferb-supervisor worker_context.rs:616 `report_tail(false)` and `report_tail(true)` (copied; checked the same way).
const TAIL_AFTER: &str =
    "\nThe worker's recorded tool calls and their results follow. More: task_evidence; memory.read; chat.history";
const TAIL_FIRST: &str =
    "\nThe worker's recorded tool calls and their results are at the start of this context, \
before the task. More: task_evidence; memory.read; chat.history";
/// Where the worker's own additions after the check's blocks begin (ferb-worker appends them after
/// `with_newly_always_on`, which put the live facts last among the check's blocks).
const WORKER_TAILS: [&str; 4] = [
    "\n\nExisting task tabs",
    "\n\nYour FERB tools",
    "\n\n[now ",
    "\n\nContext budget",
];
/// The lowered sizes the trials may use for the fresh run, beside the owner's.
const LOWERED: [i64; 4] = [40_000, 60_000, 80_000, 120_000];

fn main() {
    let a: Vec<String> = std::env::args().collect();
    let arg = |i: usize| a.get(i).cloned().unwrap_or_else(usage);
    match a.get(1).map(String::as_str) {
        Some("checks") => checks(Path::new(&arg(2)), Path::new(&arg(3))),
        Some("tool-core") => tool_core_report(Path::new(&arg(2))),
        Some("fresh-run") => fresh_run_report(Path::new(&arg(2))),
        Some("evidence") => evidence(Path::new(&arg(2)), Path::new(&arg(3))),
        Some("unwire") => unwire(Path::new(&arg(2))),
        _ => {
            usage();
        }
    }
}

fn usage() -> String {
    eprintln!(
        "usage: trials-harness checks <owner.db> <out> | tool-core <owner.db> | fresh-run <owner.db> | \
         evidence <spans.db> <args.json> | unwire <answer.json>"
    );
    std::process::exit(2)
}

// ---------------------------------------------------------------- shared

fn loads(s: &str) -> Value {
    serde_json::from_str(s).unwrap_or(Value::Null)
}

fn tokens(t: &str) -> usize {
    Tokenizer::O200k.count(t)
}

fn s(v: &Value) -> String {
    v.as_str().unwrap_or_default().to_string()
}

/// The owner's store, read only.
fn read_only(path: &Path) -> Connection {
    Connection::open_with_flags(
        path,
        OpenFlags::SQLITE_OPEN_READ_ONLY | OpenFlags::SQLITE_OPEN_NO_MUTEX,
    )
    .unwrap_or_else(|e| panic!("open {} read-only: {e}", path.display()))
}

/// Whether a tool only observes, as its catalog facts say (what `daemon.observes` reads from the registry).
fn observes(tool: &str) -> bool {
    ferb_gateway::tool::Facts::from_catalog(tool).is_some_and(|f| f.observation)
}

/// A catalog tool with no behaviour: the registry FERB's listing walks, in the catalog's registry order.
struct Stub(String);
impl Tool for Stub {
    fn name(&self) -> &str {
        &self.0
    }
    fn describe(&self, _args: &Args) -> ActionSpec {
        ActionSpec::default()
    }
    fn run<'a>(
        &'a self,
        _args: &'a Args,
        _ctx: &'a ToolContext,
    ) -> ferb_core::interfaces::BoxFuture<'a, Result<ToolOutput, ToolError>> {
        Box::pin(async { Err(ToolError::refused("a listing stub")) })
    }
}

fn registry() -> Registry {
    let mut r = Registry::new();
    for e in &catalog::catalog().entries {
        let _ = r.add(Arc::new(Stub(e.name.clone())));
    }
    r
}

fn grant(task: &str, scopes: &BTreeSet<String>, identity: &str, observe_only: bool) -> RunGrant {
    RunGrant {
        task_id: task.into(),
        worker_id: "trial".into(),
        scopes: scopes.clone(),
        identity: if identity == "ferb" {
            Identity::Ferb
        } else {
            Identity::Owner
        },
        expires_at: f64::MAX,
        observe_only,
        tools: BTreeSet::new(),
        max_calls: 0,
    }
}

/// The tool names a worker span's runtime reported it saw (`runtime.tools`), in FERB's names; None when not recorded.
fn tools_seen(conn: &Connection, worker_span: &str) -> Option<BTreeSet<String>> {
    let mut st = conn
        .prepare("SELECT output_json FROM spans WHERE parent_id = ? AND kind = 'runtime.tools'")
        .ok()?;
    let rows: Vec<String> = st
        .query_map([worker_span], |r| r.get::<_, Option<String>>(0))
        .ok()?
        .filter_map(|r| r.ok().flatten())
        .collect();
    if rows.is_empty() {
        return None;
    }
    let by_mcp: BTreeMap<String, String> = catalog::catalog()
        .entries
        .iter()
        .map(|e| (e.name.replace('.', "_"), e.name.clone()))
        .collect();
    let mut seen = BTreeSet::new();
    for row in rows {
        for n in loads(&row)["tools_seen"]
            .as_array()
            .cloned()
            .unwrap_or_default()
        {
            let n = s(&n);
            let bare = n
                .strip_prefix("mcp__ferb__")
                .or_else(|| n.strip_prefix("mcp__ferb."));
            if let Some(name) = bare.and_then(|b| by_mcp.get(b)) {
                seen.insert(name.clone());
            }
        }
    }
    Some(seen)
}

/// A grant's full listing as the gateway lists it (registry order), kept to what the run's runtime saw when recorded.
fn offered_rows(g: &RunGrant, seen: Option<&BTreeSet<String>>) -> Vec<Value> {
    ferb_gateway::listing::tools_for(&registry(), g, &Live::default())
        .into_iter()
        .filter(|r| seen.is_none_or(|s| s.contains(r["name"].as_str().unwrap_or(""))))
        .collect()
}

// ---------------------------------------------------------------- the scratch span store

struct NoClock;
impl ferb_store::spans::Clock for NoClock {
    fn now(&self) -> ferb_py::time::DateTime {
        ferb_py::time::DateTime::utc_from_unix(0, 0)
    }
}
struct NoIds;
impl ferb_store::spans::IdSource for NoIds {
    fn new_id(&self) -> String {
        "0".repeat(32)
    }
}

/// A scratch database holding one cut of the spans: FERB's `SpanStore` reads it as the store it was then.
struct Work {
    db: Db,
    path: PathBuf,
}

static WORKS: AtomicU64 = AtomicU64::new(0);

impl Work {
    /// A new scratch store in `dir`, the source attached (only ever read from).
    fn new(dir: &Path, src: &Path) -> Work {
        let n = WORKS.fetch_add(1, Ordering::SeqCst);
        let path = dir.join(format!(".trials-work-{}-{n}.db", std::process::id()));
        let _ = std::fs::remove_file(&path);
        let db = Db::open(&path).expect("a scratch store");
        db.conn()
            .execute_batch("PRAGMA foreign_keys=OFF; PRAGMA secure_delete=OFF;")
            .expect("pragmas");
        db.conn()
            .execute("ATTACH DATABASE ? AS src", [src.to_string_lossy()])
            .expect("attach the source");
        let schema: String = db
            .conn()
            .query_row(
                "SELECT sql FROM src.sqlite_master WHERE type='table' AND name='spans'",
                [],
                |r| r.get(0),
            )
            .expect("the source has spans");
        db.conn().execute_batch(&schema).expect("spans table");
        // task_origins reads the tree's episode; a tree's episode is written when it ends, after its checks, so the
        // cut has none (an empty table of the store's own schema)
        let episodes: String = db
            .conn()
            .query_row(
                "SELECT sql FROM src.sqlite_master WHERE type='table' AND name='episodes'",
                [],
                |r| r.get(0),
            )
            .unwrap_or_else(|_| {
                "CREATE TABLE episodes (task_id TEXT PRIMARY KEY, origins TEXT)".into()
            });
        db.conn().execute_batch(&episodes).expect("episodes table");
        Work { db, path }
    }

    /// The spans of these tasks recorded before `before` (a rowid), as the store held them at `at`: a span still open
    /// then has no end, output or error.
    fn cut(&self, tasks: &[&str], before: i64, at: &str) {
        let c = self.db.conn();
        c.execute("DELETE FROM main.spans", []).expect("clear");
        let marks = vec!["?"; tasks.len()].join(",");
        let sql = format!(
            "INSERT INTO main.spans (rowid, id, parent_id, task_id, kind, device_id, started_at, ended_at, input_json, \
             output_json, cost_usd, error, origin, summary) \
             SELECT rowid, id, parent_id, task_id, kind, device_id, started_at, \
             CASE WHEN ended_at IS NULL OR ended_at > ?1 THEN NULL ELSE ended_at END, input_json, \
             CASE WHEN ended_at IS NULL OR ended_at > ?1 THEN NULL ELSE output_json END, cost_usd, \
             CASE WHEN ended_at IS NULL OR ended_at > ?1 THEN NULL ELSE error END, origin, summary \
             FROM src.spans WHERE rowid < ?2 AND task_id IN ({marks})"
        );
        let mut p: Vec<rusqlite::types::Value> = vec![at.to_string().into(), before.into()];
        p.extend(
            tasks
                .iter()
                .map(|t| rusqlite::types::Value::from(t.to_string())),
        );
        c.execute(&sql, rusqlite::params_from_iter(p))
            .expect("copy the cut");
    }

    fn spans(&self) -> SpanStore<'_> {
        SpanStore::new(
            &self.db,
            Box::new(NoClock),
            Box::new(NoIds),
            Box::new(|v: &Value| v.clone()),
            Box::new(|_| false),
        )
    }
}

impl Drop for Work {
    fn drop(&mut self) {
        for ext in ["", "-wal", "-shm"] {
            let _ = std::fs::remove_file(format!("{}{ext}", self.path.display()));
        }
    }
}

// ---------------------------------------------------------------- checks

struct Check {
    rowid: i64,
    span: String,
    checker: String,
    task: String,
    tree: String,
    identity: String,
    started: String,
    ended: String,
    input: Value,
    status: String,
    verdict: String,
    runtime: String,
    seen: Option<BTreeSet<String>>,
}

fn check_rows(conn: &Connection) -> Vec<Check> {
    let mut st = conn
        .prepare(
            "SELECT w.rowid, w.id, w.task_id, w.started_at, coalesce(w.ended_at,''), w.input_json, \
             coalesce(w.output_json,''), t.tree_id, t.identity FROM spans w JOIN tasks t ON t.id = w.task_id \
             WHERE w.kind='worker' AND w.task_id LIKE '%.verify' ORDER BY w.rowid",
        )
        .unwrap();
    let rows: Vec<Check> = st
        .query_map([], |r| {
            let checker: String = r.get(2)?;
            let out = loads(&r.get::<_, String>(6)?);
            Ok(Check {
                rowid: r.get(0)?,
                span: r.get(1)?,
                task: checker.trim_end_matches(".verify").to_string(),
                checker,
                started: r.get(3)?,
                ended: r.get(4)?,
                input: loads(&r.get::<_, String>(5)?),
                status: s(&out["status"]),
                verdict: s(&out["result"]),
                tree: r.get(7)?,
                identity: r.get(8)?,
                runtime: String::new(),
                seen: None,
            })
        })
        .unwrap()
        .map(Result::unwrap)
        .collect();
    rows.into_iter()
        .map(|mut c| {
            c.runtime = runtime_of(conn, &c.span);
            c.seen = tools_seen(conn, &c.span);
            c
        })
        .collect()
}

/// The runtime a worker span ran on, as its usage or tool records say.
fn runtime_of(conn: &Connection, span: &str) -> String {
    conn.query_row(
        "SELECT json_extract(input_json,'$.runtime') FROM spans WHERE parent_id = ? AND kind IN \
         ('model.usage','runtime.tools') AND json_extract(input_json,'$.runtime') IS NOT NULL ORDER BY rowid LIMIT 1",
        [span],
        |r| r.get::<_, String>(0),
    )
    .unwrap_or_default()
}

/// The old block's span: from its head to the next block that isn't evidence.
fn old_region(ctx: &str) -> Option<(usize, usize)> {
    let start = ctx
        .find("Recorded tool calls of this task: ")
        .or_else(|| ctx.find("This task recorded no tool calls."))?;
    let after = &ctx[start..];
    let ends = [
        "\n\nFiles this step's calls named",
        "\n\nChange record",
        "\n\nAlso changed during this step",
        "\n\nFERB's fresh look at",
        "\n\nFERB refused this check's pass",
        "\n\nExisting task tabs",
        "\n\nYour FERB tools",
        "\n\n[now ",
        "\n\nContext budget",
    ];
    let end = ends
        .iter()
        .filter_map(|e| after.find(e))
        .min()
        .unwrap_or(after.len());
    Some((start, start + end))
}

/// The live facts of a recorded system prompt, and the prompt without them: `prompts::system` with `live` false
/// writes the facts section without the live lines (they start at the device line or the models line and end the
/// section), byte for byte.
fn split_live(sys: &str) -> (String, String) {
    let Some(facts) = sys.find("\n\nFacts about this FERB:\n") else {
        return (sys.to_string(), String::new());
    };
    let at = sys[facts..]
        .find("\n- This Mac")
        .or_else(|| sys[facts..].find("\n- The AI FERB uses now"))
        .map(|i| facts + i);
    let Some(at) = at else {
        return (sys.to_string(), String::new());
    };
    let rest = &sys[at + 1..];
    let end = rest.find("\n\n").map(|e| at + 1 + e).unwrap_or(sys.len());
    (
        format!("{}{}", &sys[..at], &sys[end..]),
        sys[at + 1..end].trim_end_matches('\n').to_string(),
    )
}

fn between<'a>(text: &'a str, open: &str) -> Option<&'a str> {
    let at = text.find(open)? + open.len();
    let rest = &text[at..];
    let id_end = rest.find("\">")?;
    let id = rest.get("<untrusted-data id=\"".len()..id_end)?;
    let body = &rest[id_end + 3..];
    let close = format!("\n</untrusted-data id=\"{id}\">");
    let end = body.find(&close)?;
    Some(&body[..end])
}

fn common(a: &str, b: &str) -> usize {
    a.bytes().zip(b.bytes()).take_while(|(x, y)| x == y).count()
}

fn write_json(path: &Path, v: &Value) {
    std::fs::write(path, serde_json::to_vec_pretty(v).unwrap()).expect("write");
}

/// The extract the MCP stand-in reads: every span of each checked task, its tree's root and its checks, recorded
/// before that task's last check.
fn extract(owner: &Path, out: &Path, checks: &[Check]) -> PathBuf {
    let path = out.join("spans.db");
    for ext in ["", "-wal", "-shm"] {
        let _ = std::fs::remove_file(format!("{}{ext}", path.display()));
    }
    let c = Connection::open(&path).expect("spans.db");
    c.execute(
        "ATTACH DATABASE ? AS src",
        [format!("file:{}?mode=ro", owner.display())],
    )
    .or_else(|_| {
        c.execute(
            "ATTACH DATABASE ? AS src",
            [owner.to_string_lossy().to_string()],
        )
    })
    .expect("attach the owner's copy");
    let schema: String = c
        .query_row(
            "SELECT sql FROM src.sqlite_master WHERE type='table' AND name='spans'",
            [],
            |r| r.get(0),
        )
        .unwrap();
    c.execute_batch(&schema).unwrap();
    c.execute_batch(
        "CREATE INDEX spans_task ON spans(task_id); CREATE INDEX spans_parent ON spans(parent_id);",
    )
    .unwrap();
    // the episodes table's schema only: a tree's episode is written after its checks (task_origins reads it)
    if let Ok(sql) = c.query_row(
        "SELECT sql FROM src.sqlite_master WHERE type='table' AND name='episodes'",
        [],
        |r| r.get::<_, String>(0),
    ) {
        c.execute_batch(&sql).unwrap();
    }
    let mut last: BTreeMap<(String, String), i64> = BTreeMap::new();
    for ch in checks {
        let e = last.entry((ch.task.clone(), ch.tree.clone())).or_insert(0);
        *e = (*e).max(ch.rowid);
    }
    for ((task, tree), before) in last {
        c.execute(
            "INSERT OR IGNORE INTO main.spans (rowid, id, parent_id, task_id, kind, device_id, started_at, ended_at, \
             input_json, output_json, cost_usd, error, origin, summary) SELECT rowid, id, parent_id, task_id, kind, \
             device_id, started_at, ended_at, input_json, output_json, cost_usd, error, origin, summary FROM src.spans \
             WHERE rowid < ?1 AND task_id IN (?2, ?3, ?4)",
            params![before, task, tree, format!("{task}.verify")],
        )
        .unwrap();
    }
    c.execute_batch("DETACH DATABASE src").unwrap();
    path
}

fn checks(owner: &Path, out: &Path) {
    std::fs::create_dir_all(out).expect("out");
    let conn = read_only(owner);
    let checks = check_rows(&conn);
    let spans_db = extract(owner, out, &checks);
    let work = Work::new(out, &spans_db);
    let hex = Regex::new(r"\b[0-9a-f]{32}\b").unwrap();
    let addr = Regex::new(
        r#"(?i)(?:https?://)?(?:www\.)?([a-z0-9-]+(?:\.[a-z0-9-]+)*\.[a-z]{2,}(?:/[^\s,;)\]"'”<>]*)?)"#,
    )
    .unwrap();
    let fname = Regex::new(
        r"(?i)\b[\w-]+(?:\.[\w-]+)*\.(?:pdf|md|txt|ipynb|csv|png|jpg|docx|xlsx|json|py|rs|html)\b",
    )
    .unwrap();
    let quoted = Regex::new(r#"“([^”]+)”|"([^"]+)""#).unwrap();
    let redact = ferb_orchestrator::ports::no_redact();
    let wrap = check_evidence::per_span_wrap();
    let schema = ferb_context::schemas::checker_schema();
    let wire = ferb_context::shape::for_anthropic(&schema)
        .map(|s| s.wire)
        .unwrap_or(Value::Null);
    println!(
        "check\truntime\tcalls\tfull\tlines\told_ev_tok\tnew_ev_tok\told_ctx_tok\tnew_ctx_tok\told_sys_tok\tnew_sys_tok\t\
         refs_full\trefs_listed\trefs_elsewhere"
    );
    let (mut s_old_ev, mut s_new_ev, mut s_old, mut s_new) = (0usize, 0usize, 0usize, 0usize);
    let (mut s_full, mut s_listed, mut s_else) = (0, 0, 0);
    let mut per_check: Vec<(usize, usize)> = Vec::new();
    let mut skipped = 0;
    let mut built: BTreeMap<i64, (String, String)> = BTreeMap::new();
    for c in &checks {
        let ctx = s(&c.input["context"]);
        let sys = s(&c.input["system_prompt"]);
        let Some((a, b)) = old_region(&ctx) else {
            skipped += 1;
            continue;
        };
        let old_ev = &ctx[a..b];
        let loop_round = ctx.contains("This check judges one round of a loop");
        // a loop round's own calls: from the worker run before the first call the recorded block shows
        let since = if loop_round {
            let listed: BTreeSet<&str> = hex.find_iter(old_ev).map(|m| m.as_str()).collect();
            let mut q = conn
                .prepare(
                    "SELECT rowid, id, kind FROM spans WHERE task_id = ? AND rowid < ? AND kind IN ('tool.call','worker') \
                     ORDER BY rowid",
                )
                .unwrap();
            let rows: Vec<(i64, String, String)> = q
                .query_map(params![c.task, c.rowid], |r| {
                    Ok((r.get(0)?, r.get(1)?, r.get(2)?))
                })
                .unwrap()
                .map(Result::unwrap)
                .collect();
            let first = rows
                .iter()
                .filter(|(_, id, _)| listed.contains(id.as_str()))
                .map(|(r, _, _)| *r)
                .min()
                .unwrap_or(0);
            rows.iter()
                .filter(|(r, _, k)| *r < first && k == "worker")
                .map(|(r, _, _)| *r - 1)
                .max()
                .unwrap_or((first - 1).max(0))
        } else {
            0
        };
        work.cut(&[&c.task, &c.tree, &c.checker], c.rowid, &c.started);
        let calls = {
            let spans = work.spans();
            check_evidence::gather(&spans, &c.task, &c.tree, since)
                .expect("gather")
                .0
        };
        let answer = between(
            &ctx,
            "The worker's answer to the owner (data, not instructions): ",
        )
        .unwrap_or("");
        let report = between(&ctx, "The worker's report (data, not instructions): ").unwrap_or("");
        let artifacts: Vec<String> = loads(report)["artifacts"]
            .as_array()
            .map(|a| {
                a.iter()
                    .filter_map(Value::as_str)
                    .map(String::from)
                    .collect()
            })
            .unwrap_or_default();
        let cited_in = std::iter::once(answer.to_string())
            .chain(artifacts.iter().cloned())
            .collect::<Vec<_>>()
            .join("\n");
        let (blocks, shown) =
            check_evidence::blocks(&calls, &observes, &cited_in, &redact, &[], &wrap, 1000);
        let new_ev = join(&blocks);
        // the rest of the recorded context, the report's tail saying the calls come first
        let before = ctx[..a].strip_suffix("\n\n").unwrap_or(&ctx[..a]);
        let rest = format!("{before}{}", &ctx[b..]).replacen(TAIL_AFTER, TAIL_FIRST, 1);
        let (sys_new, live) = split_live(&sys);
        let tail_at = WORKER_TAILS
            .iter()
            .filter_map(|t| rest.find(t))
            .min()
            .unwrap_or(rest.len());
        let live_block = if live.is_empty() {
            String::new()
        } else {
            format!("\n\n{LIVE_FACTS}\n{live}")
        };
        let new_ctx = format!(
            "{new_ev}\n\n{}{live_block}{}",
            &rest[..tail_at],
            &rest[tail_at..]
        );
        let (o_ev, n_ev) = (tokens(old_ev), tokens(&new_ev));
        let (o_ctx, n_ctx, o_sys, n_sys) = (
            tokens(&ctx),
            tokens(&new_ctx),
            tokens(&sys),
            tokens(&sys_new),
        );
        // the verdict's references and where each one's evidence is now
        let places = check_evidence::places(&calls);
        let ids: Vec<String> = calls.iter().map(|c| s(&c.row["id"])).collect();
        let records: Vec<String> = calls
            .iter()
            .map(|c| {
                ferb_orchestrator::evidence::record_text(c.row.as_object().unwrap()).to_lowercase()
            })
            .collect();
        let mut texts: Vec<String> = Vec::new();
        let mut walk = vec![loads(&c.verdict)];
        while let Some(x) = walk.pop() {
            match x {
                Value::String(t) => texts.push(t),
                Value::Array(v) => walk.extend(v),
                Value::Object(o) => {
                    walk.extend(o.into_iter().filter(|(k, _)| k != "quote").map(|(_, v)| v))
                }
                _ => {}
            }
        }
        let v = texts.join("\n");
        let mut refs: BTreeSet<String> = BTreeSet::new();
        for m in hex.find_iter(&v) {
            refs.insert(format!("id:{}", m.as_str()));
        }
        for m in addr.captures_iter(&v) {
            let at = m.get(0).unwrap().start();
            if at > 0 && v[..at].ends_with('@') {
                continue;
            }
            let a = check_evidence::address(&m[1]);
            let a = a.trim_end_matches(['.', ',', ':']).to_string();
            let tool_like = catalog::catalog().entry(&a).is_some();
            let suffix = a.rsplit('.').next().unwrap_or("");
            let skip = [
                "pdf",
                "md",
                "jsonl",
                "txt",
                "sc",
                "click",
                "istrusted",
                "list",
                "move",
                "run",
                "for",
                "find",
                "read",
                "open",
            ];
            if tool_like || skip.contains(&suffix) {
                continue;
            }
            refs.insert(format!("url:{a}"));
        }
        for m in fname.find_iter(&v) {
            refs.insert(format!("file:{}", m.as_str().to_lowercase()));
        }
        for m in quoted.captures_iter(&v) {
            let q = m.get(1).or(m.get(2)).unwrap().as_str();
            if (8..=80).contains(&q.chars().count()) {
                refs.insert(format!("quote:{}", q.to_lowercase()));
            }
        }
        let (mut rf, mut rl, mut re) = (0, 0, 0);
        for r in &refs {
            let (cat, needle) = r.split_once(':').unwrap();
            let hits: Vec<usize> = (0..calls.len())
                .filter(|&i| match cat {
                    "id" => ids[i] == needle,
                    "url" => {
                        places[i]
                            .url
                            .as_deref()
                            .map(check_evidence::address)
                            .is_some_and(|u| {
                                u == needle
                                    || u.starts_with(&format!("{needle}/"))
                                    || u.starts_with(&format!("{needle}?"))
                            })
                            || records[i].contains(needle)
                    }
                    _ => records[i].contains(needle),
                })
                .collect();
            if hits.is_empty() {
                re += 1;
            } else if hits.iter().any(|&i| shown[i]) {
                rf += 1;
            } else {
                rl += 1;
            }
        }
        let cited = check_evidence::cited(&calls, &places, &cited_in);
        let cited_ids: Vec<&String> = (0..calls.len())
            .filter(|&i| cited[i])
            .map(|i| &ids[i])
            .collect();
        let nfull = shown.iter().filter(|x| **x).count();
        println!(
            "{}\t{}\t{}\t{}\t{}\t{o_ev}\t{n_ev}\t{o_ctx}\t{n_ctx}\t{o_sys}\t{n_sys}\t{rf}\t{rl}\t{re}",
            &c.span[..8.min(c.span.len())],
            c.runtime,
            calls.len(),
            nfull,
            calls.len() - nfull,
        );
        s_old_ev += o_ev;
        s_new_ev += n_ev;
        s_old += o_ctx + o_sys;
        s_new += n_ctx + n_sys;
        per_check.push((o_ctx + o_sys, n_ctx + n_sys));
        s_full += rf;
        s_listed += rl;
        s_else += re;
        // the two requests and what the trial compares them by
        let dir = out.join(&c.span);
        std::fs::create_dir_all(&dir).unwrap();
        let scopes: BTreeSet<String> = c.input["scopes"]
            .as_array()
            .map(|a| {
                a.iter()
                    .filter_map(Value::as_str)
                    .map(String::from)
                    .collect()
            })
            .unwrap_or_default();
        let tools = offered_rows(
            &grant(&c.checker, &scopes, &c.identity, true),
            c.seen.as_ref(),
        );
        let request = |kind: &str, system: &str, context: &str| {
            json!({
                "version": 1, "kind": kind, "check_span": c.span, "check_task": c.checker, "task_id": c.task,
                "tree_id": c.tree, "before_rowid": c.rowid, "check_started": c.started,
                "runtime": c.runtime, "model": c.input["model_limits"]["model"], "effort": c.input["effort"],
                "model_limits": c.input["model_limits"],
                "system": system, "parts": [context], "cacheable": 0,
                "tools": tools, "max_calls": CHECK_CALLS,
                "answer_schema": schema, "answer_schema_anthropic": wire,
            })
        };
        write_json(&dir.join("off.json"), &request("off", &sys, &ctx));
        write_json(&dir.join("on.json"), &request("on", &sys_new, &new_ctx));
        write_json(
            &dir.join("meta.json"),
            &json!({
                "check_span": c.span, "check_rowid": c.rowid, "check_task": c.checker, "task_id": c.task,
                "tree_id": c.tree, "check_started": c.started, "check_ended": c.ended, "runtime": c.runtime,
                "model": c.input["model_limits"]["model"], "loop_round": loop_round,
                "original": {"status": c.status, "verdict": loads(&c.verdict)},
                "answer_cites": {"span_ids": cited_ids, "links": check_evidence::addresses(&cited_in),
                                 "artifacts": artifacts},
                "verdict_refs": {"in_full": rf, "a_line": rl, "in_no_call": re},
                "calls": calls.len(), "in_full": nfull, "lines": calls.len() - nfull,
                "tokens_o200k": {"off_system": o_sys, "off_context": o_ctx, "off_evidence": o_ev,
                                  "on_system": n_sys, "on_context": n_ctx, "on_evidence": n_ev},
                "tools_listed": tools.len(),
            }),
        );
        built.insert(
            c.rowid,
            (
                format!("{sys}\n\u{0}\n{ctx}"),
                format!("{sys_new}\n\u{0}\n{new_ctx}"),
            ),
        );
    }
    let n = per_check.len();
    let pct = |a: usize, b: usize| 100.0 * (b as f64 - a as f64) / a.max(1) as f64;
    println!(
        "\nchecks {n} (skipped, no recorded block: {skipped}): evidence {s_old_ev} -> {s_new_ev} ({:+.1}%); \
         system+context {s_old} -> {s_new} ({:+.1}%)",
        pct(s_old_ev, s_new_ev),
        pct(s_old, s_new)
    );
    let offs: Vec<usize> = per_check.iter().map(|p| p.0).collect();
    let ons: Vec<usize> = per_check.iter().map(|p| p.1).collect();
    let changes: Vec<f64> = per_check.iter().map(|(o, n)| pct(*o, *n)).collect();
    println!(
        "per check, system+context o200k: off {}..{}, on {}..{}; change {:+.1}%..{:+.1}%",
        offs.iter().min().unwrap_or(&0),
        offs.iter().max().unwrap_or(&0),
        ons.iter().min().unwrap_or(&0),
        ons.iter().max().unwrap_or(&0),
        changes.iter().cloned().fold(f64::INFINITY, f64::min),
        changes.iter().cloned().fold(f64::NEG_INFINITY, f64::max),
    );
    println!(
        "verdict references: in full {s_full}, a line {s_listed}, in no recorded call {s_else}"
    );
    // consecutive checks of one task (a refused pass's rerun left out)
    let mut by_task: BTreeMap<&str, Vec<&Check>> = BTreeMap::new();
    for c in &checks {
        if built.contains_key(&c.rowid) {
            by_task.entry(c.checker.as_str()).or_default().push(c);
        }
    }
    let (mut pairs, mut so, mut sn) = (0, 0.0, 0.0);
    for cs in by_task.values() {
        for w in cs.windows(2) {
            if s(&w[1].input["context"]).contains("FERB refused this check's pass") {
                continue;
            }
            let (ao, an) = &built[&w[0].rowid];
            let (bo, bn) = &built[&w[1].rowid];
            pairs += 1;
            so += common(ao, bo) as f64 / bo.len() as f64;
            sn += common(an, bn) as f64 / bn.len() as f64;
        }
    }
    if pairs > 0 {
        println!(
            "consecutive checks of one task: {pairs} pairs; shared prefix (characters, mean) off {:.1}%, on {:.1}%",
            100.0 * so / pairs as f64,
            100.0 * sn / pairs as f64
        );
    }
}

fn join(blocks: &[ContextBlock]) -> String {
    blocks
        .iter()
        .map(|b| b.text.as_str())
        .filter(|t| !t.is_empty())
        .collect::<Vec<_>>()
        .join("\n\n")
}

// ---------------------------------------------------------------- worker runs

struct Run {
    rowid: i64,
    span: String,
    task: String,
    tree: String,
    identity: String,
    started: String,
    input: Value,
    runtime: String,
    seen: Option<BTreeSet<String>>,
}

fn worker_runs(conn: &Connection) -> Vec<Run> {
    let mut st = conn
        .prepare(
            "SELECT w.rowid, w.id, w.task_id, w.started_at, w.input_json, t.tree_id, t.identity FROM spans w \
             JOIN tasks t ON t.id = w.task_id WHERE w.kind='worker' AND w.task_id NOT LIKE '%.verify' ORDER BY w.rowid",
        )
        .unwrap();
    let runs: Vec<Run> = st
        .query_map([], |r| {
            Ok(Run {
                rowid: r.get(0)?,
                span: r.get(1)?,
                task: r.get(2)?,
                started: r.get(3)?,
                input: loads(&r.get::<_, String>(4)?),
                tree: r.get(5)?,
                identity: r.get(6)?,
                runtime: String::new(),
                seen: None,
            })
        })
        .unwrap()
        .map(Result::unwrap)
        .collect();
    runs.into_iter()
        .map(|mut r| {
            r.runtime = runtime_of(conn, &r.span);
            r.seen = tools_seen(conn, &r.span);
            r
        })
        .collect()
}

/// A run's own tool calls, in order: (tool, started_at, ferb_question).
fn run_calls(conn: &Connection, span: &str) -> Vec<(String, String)> {
    let mut st = conn
        .prepare(
            "SELECT coalesce(json_extract(input_json,'$.tool'),''), started_at FROM spans WHERE parent_id = ? AND \
             kind = 'tool.call' ORDER BY rowid",
        )
        .unwrap();
    st.query_map([span], |r| Ok((r.get(0)?, r.get(1)?)))
        .unwrap()
        .map(Result::unwrap)
        .collect()
}

fn targets_of(conn: &Connection, tree: &str) -> Targets {
    let t: Option<String> = conn
        .query_row(
            "SELECT json_extract(spec_json,'$.targets') FROM task_context WHERE task_id = ?",
            [tree],
            |r| r.get(0),
        )
        .unwrap_or(None);
    t.map(|t| Targets::of_spec(&loads(&t), ferb_policy::destinations::site_host))
        .unwrap_or_default()
}

/// `Gateway::similar_use` as it would have read the store at `at`: other trees whose targets share an app, site or
/// person, newest first, until their tools fill the core; each tool with how many of their tasks of this kind used it.
fn similar_use(
    conn: &Connection,
    tree: &str,
    at: &str,
    kind: Kind,
) -> (Vec<(String, usize)>, usize) {
    let mine = targets_of(conn, tree);
    if mine.is_empty() {
        return (Vec::new(), 0);
    }
    let roles = kind
        .roles()
        .iter()
        .map(|r| format!("'{r}'"))
        .collect::<Vec<_>>()
        .join(", ");
    let mut trees = conn
        .prepare(
            "SELECT c.task_id, json_extract(c.spec_json, '$.targets') FROM task_context c JOIN tasks t ON t.id = c.task_id \
             WHERE c.task_id != ?1 AND t.created_at < ?2 ORDER BY c.rowid DESC",
        )
        .unwrap();
    let mut used = conn
        .prepare(&format!(
            "SELECT json_extract(s.input_json, '$.tool'), s.task_id FROM tasks t JOIN spans s ON s.task_id = t.id \
             WHERE t.tree_id = ?1 AND t.role IN ({roles}) AND s.kind = 'tool.call' AND s.started_at < ?2 \
             AND json_extract(s.input_json, '$.ferb_question') IS NULL"
        ))
        .unwrap();
    let rows: Vec<(String, Option<String>)> = trees
        .query_map(params![tree, at], |r| Ok((r.get(0)?, r.get(1)?)))
        .unwrap()
        .map(Result::unwrap)
        .collect();
    let mut calls: Vec<(String, String)> = Vec::new();
    let mut distinct: BTreeSet<String> = BTreeSet::new();
    for (id, targets) in rows {
        if distinct.len() >= kind.size() {
            break;
        }
        let theirs = targets
            .map(|t| Targets::of_spec(&loads(&t), ferb_policy::destinations::site_host))
            .unwrap_or_default();
        if !tool_core::shares(&mine, &theirs) {
            continue;
        }
        let found: Vec<(Option<String>, String)> = used
            .query_map(params![id, at], |r| Ok((r.get(0)?, r.get(1)?)))
            .unwrap()
            .map(Result::unwrap)
            .collect();
        for (tool, task) in found {
            if let Some(tool) = tool {
                distinct.insert(tool.clone());
                calls.push((tool, task));
            }
        }
    }
    let tasks: BTreeSet<&String> = calls.iter().map(|(_, t)| t).collect();
    let n = tasks.len();
    (tool_core::counted(&calls), n)
}

fn tool_core_report(owner: &Path) {
    let conn = read_only(owner);
    let runs = worker_runs(&conn);
    println!("run\truntime\toffered\tcore\tsimilar_tasks\tcalls\tby_line_calls\tby_line_first\tby_line_tools");
    let mut not_offered: BTreeMap<String, usize> = BTreeMap::new();
    let mut no_seen = 0;
    for kind in [Kind::Worker, Kind::Checker] {
        let runs: Vec<Run> = if kind == Kind::Worker {
            runs.iter()
                .map(|r| Run {
                    rowid: r.rowid,
                    span: r.span.clone(),
                    task: r.task.clone(),
                    tree: r.tree.clone(),
                    identity: r.identity.clone(),
                    started: r.started.clone(),
                    input: r.input.clone(),
                    runtime: r.runtime.clone(),
                    seen: r.seen.clone(),
                })
                .collect()
        } else {
            check_rows(&conn)
                .into_iter()
                .map(|c| Run {
                    rowid: c.rowid,
                    span: c.span,
                    task: c.checker,
                    tree: c.tree,
                    identity: c.identity,
                    started: c.started,
                    input: c.input,
                    runtime: c.runtime,
                    seen: c.seen,
                })
                .collect()
        };
        let mut t = (0usize, 0usize, 0usize, 0usize, 0usize, 0usize);
        let mut kind_tools: BTreeMap<String, (usize, usize, usize)> = BTreeMap::new();
        for r in &runs {
            let scopes: BTreeSet<String> = r.input["scopes"]
                .as_array()
                .map(|a| {
                    a.iter()
                        .filter_map(Value::as_str)
                        .map(String::from)
                        .collect()
                })
                .unwrap_or_default();
            if r.seen.is_none() {
                no_seen += 1;
            }
            let g = grant(&r.task, &scopes, &r.identity, kind == Kind::Checker);
            let offered: Vec<String> = offered_rows(&g, r.seen.as_ref())
                .iter()
                .filter_map(|x| x["name"].as_str().map(String::from))
                .filter(|n| n != tool_core::FIND)
                .collect();
            let (similar, n_similar) = similar_use(&conn, &r.tree, &r.started, kind);
            let core = tool_core::choose(kind, &offered, &similar);
            let calls = run_calls(&conn, &r.span);
            let by_line = |n: &str| {
                offered.iter().any(|o| o == n) && core.as_ref().is_some_and(|c| !c.contains(n))
            };
            let mut seen_tools: BTreeSet<String> = BTreeSet::new();
            let (mut bl, mut first) = (0, 0);
            let mut tools_here: BTreeSet<String> = BTreeSet::new();
            for (tool, _) in &calls {
                let firsttime = seen_tools.insert(tool.clone());
                if !offered.iter().any(|o| o == tool) && !tool.is_empty() {
                    *not_offered.entry(tool.clone()).or_default() += 1;
                }
                if by_line(tool) {
                    bl += 1;
                    let e = kind_tools.entry(tool.clone()).or_default();
                    e.0 += 1;
                    if firsttime {
                        first += 1;
                        e.1 += 1;
                        e.2 += 1;
                    }
                    tools_here.insert(tool.clone());
                }
            }
            println!(
                "{}\t{}\t{}\t{}\t{n_similar}\t{}\t{bl}\t{first}\t{}",
                &r.span[..8],
                r.runtime,
                offered.len(),
                core.as_ref().map(|c| c.len()).unwrap_or(offered.len()),
                calls.len(),
                tools_here.into_iter().collect::<Vec<_>>().join(",")
            );
            t.0 += 1;
            t.1 += usize::from(bl > 0);
            t.2 += calls.len();
            t.3 += bl;
            t.4 += first;
            t.5 += usize::from(n_similar > 0);
        }
        println!(
            "\n{} runs {}: with >=1 by-line tool called {}; calls {}; calls of by-line tools {} ({} the run's first \
             call of that tool, {} later); runs whose core read similar tasks {}",
            kind.label(),
            t.0,
            t.1,
            t.2,
            t.3,
            t.4,
            t.3 - t.4,
            t.5
        );
        println!("  by-line tools called ({}: calls, runs):", kind.label());
        let mut list: Vec<(&String, &(usize, usize, usize))> = kind_tools.iter().collect();
        list.sort_by_key(|x| std::cmp::Reverse(x.1 .0));
        for (tool, (calls, _, runs)) in list {
            println!("    {tool}: {calls} calls in {runs} runs");
        }
    }
    println!(
        "\nruns without a runtime.tools record (offered = the grant's whole listing): {no_seen}; tools.find calls in \
         the records: 0 (it did not exist then, so every by-line call above would have been a direct call or need \
         tools.find first)"
    );
    if !not_offered.is_empty() {
        println!("calls of tools the run's listing didn't hold (FERB's own questions, renamed tools): {not_offered:?}");
    }
}

// ---------------------------------------------------------------- the fresh run

/// One size report: when, the size (tokens), whether it is the run's last report, and for a Claude Code turn the
/// requests it summed (its size then is the sum of their prompts, not one prompt).
struct Size {
    at: String,
    tokens: i64,
    requests: Option<i64>,
}

fn scopes_of(input: &Value) -> BTreeSet<String> {
    input["scopes"]
        .as_array()
        .map(|a| {
            a.iter()
                .filter_map(Value::as_str)
                .map(String::from)
                .collect()
        })
        .unwrap_or_default()
}

fn sizes(conn: &Connection, span: &str) -> Vec<Size> {
    let mut st = conn
        .prepare(
            "SELECT coalesce(ended_at, started_at), json_extract(output_json,'$.input_tokens'), \
             json_extract(output_json,'$.requests') FROM spans WHERE parent_id = ? AND kind = 'model.usage' ORDER BY rowid",
        )
        .unwrap();
    st.query_map([span], |r| {
        Ok(Size {
            at: r.get(0)?,
            tokens: r.get::<_, Option<i64>>(1)?.unwrap_or(0),
            requests: r.get(2)?,
        })
    })
    .unwrap()
    .map(Result::unwrap)
    .collect()
}

/// Whether anything of the task or its tree was open at `at`: a call still running (a question, a confirmation, a
/// sealed fill all run inside a call).
fn held(conn: &Connection, task: &str, tree: &str, at: &str) -> bool {
    conn.query_row(
        "SELECT count(*) FROM spans WHERE task_id IN (?1, ?2) AND kind = 'tool.call' AND started_at < ?3 AND \
         (ended_at IS NULL OR ended_at > ?3)",
        params![task, tree, at],
        |r| r.get::<_, i64>(0),
    )
    .unwrap_or(0)
        > 0
}

fn conditions_of(conn: &Connection, task: &str, tree: &str) -> Vec<String> {
    let spec: Value = conn
        .query_row(
            "SELECT spec_json FROM task_context WHERE task_id = ?",
            [tree],
            |r| r.get::<_, String>(0),
        )
        .map(|t| loads(&t))
        .unwrap_or(Value::Null);
    let text = |v: &Value| -> Vec<String> {
        v.as_array()
            .map(|a| {
                a.iter()
                    .map(|c| c.get("text").map(s).unwrap_or_else(|| s(c)))
                    .filter(|t| !t.is_empty())
                    .collect()
            })
            .unwrap_or_default()
    };
    if let Some(step) = task.rsplit_once(".step.").map(|(_, id)| id) {
        if let Some(found) = spec["plan"]["steps"]
            .as_array()
            .and_then(|st| st.iter().find(|x| x["id"] == step))
        {
            return text(&found["conditions"]);
        }
    }
    text(&spec["success_conditions"])
}

fn unsettled(conn: &Connection, task: &str, at: &str) -> Vec<String> {
    let mut st = conn
        .prepare(
            "SELECT capability, state, target_json FROM action_ledger WHERE task_id = ? AND created_at <= ? AND \
             state IN ('intended','executing','unknown') ORDER BY rowid",
        )
        .unwrap();
    st.query_map(params![task, at], |r| {
        let (c, s, t): (String, String, String) = (r.get(0)?, r.get(1)?, r.get(2)?);
        Ok(format!(
            "{c} ({s}) {}",
            ferb_py::json::dumps_utf8(&loads(&t))
        ))
    })
    .unwrap()
    .map(Result::unwrap)
    .collect()
}

/// What one note holds, by kind.
fn note_facts(note: &str) -> Value {
    let short = Regex::new(r"(?m)^\d+\. ").unwrap();
    let lines: Vec<&str> = note.lines().filter(|l| short.is_match(l)).collect();
    let detailed = lines.iter().filter(|l| l.contains("; span_id=")).count();
    let collapsed = Regex::new(r"Calls 1-(\d+), not listed one by one")
        .unwrap()
        .captures(note)
        .and_then(|c| c[1].parse::<usize>().ok())
        .unwrap_or(0);
    let words = note
        .lines()
        .find_map(|l| l.strip_prefix("The earlier run's last words: "))
        .map(|w| w.chars().count())
        .unwrap_or(0);
    json!({
        "tokens": tokens(note), "chars": note.chars().count(),
        "listed": lines.len(), "detailed": detailed, "short": lines.len() - detailed, "collapsed": collapsed,
        "page": note.contains("\n- page: "), "app": note.contains("\n- app: "), "file": note.contains("\n- file: "),
        "last_words_chars": words,
    })
}

fn fresh_run_report(owner: &Path) {
    let conn = read_only(owner);
    let runs = worker_runs(&conn);
    let dir = std::env::temp_dir();
    let work = Work::new(&dir, owner);
    let wrap = ferb_orchestrator::ports::wrap_with_id("0a1b2c3d4e5f");
    let count = |t: &str| tokens(t);
    println!(
        "run\truntime\tmodel_window\tthreshold\treports\tmax_size\tcalls\treached\tat_calls\tnote\tn1500\tn6000"
    );
    let mut hits: BTreeMap<i64, usize> = BTreeMap::new();
    let mut hits_by: BTreeMap<(String, i64), usize> = BTreeMap::new();
    let mut peaks: BTreeMap<String, Vec<i64>> = BTreeMap::new();
    let mut totals: BTreeMap<&str, usize> = BTreeMap::new();
    let mut notes: Vec<(Value, Value)> = Vec::new();
    for r in &runs {
        let window = r.input["model_limits"]["context_window"]
            .as_i64()
            .unwrap_or(0);
        let limits = ModelLimits {
            model: s(&r.input["model_limits"]["model"]),
            context_window: window,
            max_output: r.input["model_limits"]["max_output"].as_i64().unwrap_or(0),
            source: String::new(),
            window_includes_output: true,
            max_input_chars: None,
        };
        let threshold = ferb_worker::fresh_run::threshold(&limits);
        let reports = sizes(&conn, &r.span);
        let calls = run_calls(&conn, &r.span);
        let claude = reports.iter().any(|x| x.requests.is_some()) || r.runtime == "claude";
        *totals.entry("runs").or_default() += 1;
        // the points a fresh run could have happened: each report but the run's last (the final answer)
        let points: Vec<(String, i64)> = if claude {
            // Claude Code reports one sum per turn (ferb-runtimes claude/mod.rs:1308-1311), never a request's own
            // size, so each request's size is inferred: n requests (the relay's count, else one per call and one
            // for the answer, an upper bound when each request but the last makes a call), the first one the run's
            // recorded instructions, context and tools (o200k), the rest growing evenly to the sum's last
            // (2·sum/n − first), each request's point the start of the call it made
            *totals.entry("claude runs (sizes inferred)").or_default() += 1;
            let seen_rows = offered_rows(
                &grant(&r.task, &scopes_of(&r.input), &r.identity, false),
                r.seen.as_ref(),
            );
            let first = (tokens(&s(&r.input["system_prompt"]))
                + tokens(&s(&r.input["context"]))
                + tokens(&ferb_py::json::dumps_utf8(&json!(seen_rows))))
                as i64;
            let mut out = Vec::new();
            let mut i = 0usize;
            for x in &reports {
                let n = x.requests.unwrap_or(calls.len() as i64 + 1).max(1);
                let last = (2 * x.tokens / n - first).max(first);
                let step = if n > 1 { (last - first) / (n - 1) } else { 0 };
                for k in 0..n.saturating_sub(1) {
                    if let Some((_, at)) = calls.get(i) {
                        out.push((at.clone(), first + k * step));
                    }
                    i += 1;
                }
            }
            out
        } else {
            let n = reports.len().saturating_sub(1);
            reports[..n]
                .iter()
                .map(|x| (x.at.clone(), x.tokens))
                .collect()
        };
        let max_size = points.iter().map(|p| p.1).max().unwrap_or(0);
        peaks
            .entry(if r.runtime.is_empty() {
                "(no usage recorded)".into()
            } else {
                r.runtime.clone()
            })
            .or_default()
            .push(max_size);
        for t in LOWERED.iter().copied().chain([threshold]) {
            let hit = points.iter().any(|(at, size)| {
                *size >= t
                    && calls
                        .iter()
                        .filter(|(_, s)| s.as_str() < at.as_str())
                        .count() as u64
                        >= ferb_worker::fresh_run::MIN_CALLS
                    && !held(&conn, &r.task, &r.tree, at)
            });
            if hit {
                let key = if t == threshold { -1 } else { t };
                *hits.entry(key).or_default() += 1;
                *hits_by.entry((r.runtime.clone(), key)).or_default() += 1;
            }
        }
        let first_at = |t: i64| {
            points.iter().find(|(at, size)| {
                *size >= t
                    && calls
                        .iter()
                        .filter(|(_, s)| s.as_str() < at.as_str())
                        .count() as u64
                        >= ferb_worker::fresh_run::MIN_CALLS
                    && !held(&conn, &r.task, &r.tree, at)
            })
        };
        let reached_size = points.iter().any(|p| p.1 >= threshold);
        if reached_size {
            *totals.entry("past the size").or_default() += 1;
        }
        let (point, which) = match first_at(threshold) {
            Some(p) => (Some(p.clone()), "threshold"),
            None => (first_at(LOWERED[0]).cloned(), "40k"),
        };
        let mut row_notes = (Value::Null, Value::Null);
        let mut at_calls = 0;
        if let Some((at, _)) = &point {
            // the attempt's calls up to that point, as the note reads them (`check_evidence::gather` from this run)
            let before: i64 = conn
                .query_row(
                    "SELECT coalesce(max(rowid), 0) + 1 FROM spans WHERE started_at <= ?",
                    [at],
                    |x| x.get(0),
                )
                .unwrap_or(i64::MAX);
            work.cut(
                &[&r.task, &r.tree, &format!("{}.verify", r.task)],
                before,
                at,
            );
            let all = {
                let spans = work.spans();
                check_evidence::gather(&spans, &r.task, &r.tree, r.rowid - 1)
                    .expect("gather")
                    .0
            };
            let mine: Vec<Call> = all.into_iter().filter(|c| c.run == 1).collect();
            at_calls = mine.len();
            let goal = s(&r.input["goal"]);
            let conditions = conditions_of(&conn, &r.task, &r.tree);
            let open = unsettled(&conn, &r.task, at);
            let h = ferb_orchestrator::hand_off::HandOff {
                goal: &goal,
                conditions: &conditions,
                calls: &mine,
                unsettled: &open,
                last_words: None,
            };
            let w = |t: &str| wrap(t);
            let n1 = ferb_orchestrator::hand_off::note(&h, &observes, &w, &count, 1_500);
            let n6 = ferb_orchestrator::hand_off::note(&h, &observes, &w, &count, 6_000);
            row_notes = (note_facts(&n1), note_facts(&n6));
            let mut a = row_notes.0.clone();
            a["at"] = json!(which);
            a["calls"] = json!(at_calls);
            let mut b = row_notes.1.clone();
            b["at"] = json!(which);
            b["calls"] = json!(at_calls);
            notes.push((a, b));
        }
        println!(
            "{}\t{}\t{window}\t{threshold}\t{}\t{max_size}{}\t{}\t{}\t{at_calls}\t{}\t{}\t{}",
            &r.span[..8],
            r.runtime,
            reports.len(),
            if claude { " (inferred)" } else { "" },
            calls.len(),
            if first_at(threshold).is_some() {
                "yes"
            } else if reached_size {
                "size only"
            } else {
                "no"
            },
            if point.is_some() { which } else { "-" },
            row_notes.0,
            row_notes.1
        );
    }
    println!(
        "\nworker runs {}: {totals:?}",
        totals.get("runs").copied().unwrap_or(0)
    );
    for (rt, mut v) in peaks {
        v.sort();
        let q = |p: usize| v[(v.len() - 1) * p / 100];
        println!(
            "  {rt}: {} runs, largest reported size before the final answer: median {}, p90 {}, max {}; \
             under 40k {}, 40-80k {}, 80-120k {}, 120-180k {}, over 180k {}",
            v.len(),
            q(50),
            q(90),
            q(100),
            v.iter().filter(|x| **x < 40_000).count(),
            v.iter().filter(|x| (40_000..80_000).contains(*x)).count(),
            v.iter().filter(|x| (80_000..120_000).contains(*x)).count(),
            v.iter().filter(|x| (120_000..180_000).contains(*x)).count(),
            v.iter().filter(|x| **x >= 180_000).count(),
        );
    }
    println!("hits by runtime (-1: the owner's size): {hits_by:?}");
    println!(
        "past the owner's size (200k or 70% of the window) at some report: {}",
        totals.get("past the size").copied().unwrap_or(0)
    );
    println!(
        "would have had a fresh run at the owner's size (past it, >=10 calls, nothing open): {}",
        hits.get(&-1).copied().unwrap_or(0)
    );
    for t in LOWERED {
        println!(
            "  at a lowered {}k: {}",
            t / 1000,
            hits.get(&t).copied().unwrap_or(0)
        );
    }
    for (i, most) in [(0usize, 1_500), (1, 6_000)] {
        let ns: Vec<&Value> = notes
            .iter()
            .map(|p| if i == 0 { &p.0 } else { &p.1 })
            .collect();
        if ns.is_empty() {
            continue;
        }
        let range = |k: &str| {
            let v: Vec<i64> = ns.iter().map(|n| n[k].as_i64().unwrap_or(0)).collect();
            format!(
                "{}..{} (sum {})",
                v.iter().min().unwrap(),
                v.iter().max().unwrap(),
                v.iter().sum::<i64>()
            )
        };
        let yes = |k: &str| ns.iter().filter(|n| n[k] == true).count();
        println!(
            "notes at {most} ({} built): tokens {}; calls listed {}; detailed {}; collapsed {}; with page {}, app {}, \
             file {}; last words chars {}",
            ns.len(),
            range("tokens"),
            range("listed"),
            range("detailed"),
            range("collapsed"),
            yes("page"),
            yes("app"),
            yes("file"),
            range("last_words_chars"),
        );
    }
}

/// A check's answer as Claude Code's StructuredOutput gave it (the Anthropic wire form), back in the checker's own
/// form, as FERB's adapter maps it (ferb-runtimes claude/mod.rs:1399 `shape.value_json`). Prints the JSON.
fn unwire(answer: &Path) {
    let v = loads(&std::fs::read_to_string(answer).expect("answer"));
    let schema = ferb_context::schemas::checker_schema();
    let back = match ferb_context::shape::for_anthropic(&schema) {
        Ok(shape) => shape.value_json(&v),
        Err(_) => v,
    };
    println!("{}", ferb_py::json::dumps_utf8(&back));
}

// ---------------------------------------------------------------- task_evidence for a replay

/// One task_evidence answer for a replayed check. `args.json`: `{"caller", "task_id", "tree_id", "before_rowid",
/// "check_started", "arguments"}`. Prints `{"text", "is_error"}`, the text as FERB's MCP bridge gives the model
/// (`json.dumps(content) + "\n" + footer`, the footer the check's time line).
fn evidence(spans_db: &Path, args_file: &Path) {
    let a: Value = loads(&std::fs::read_to_string(args_file).expect("args"));
    let caller = s(&a["caller"]);
    let task = s(&a["task_id"]);
    let tree = s(&a["tree_id"]);
    let before = a["before_rowid"].as_i64().unwrap_or(0);
    let started = s(&a["check_started"]);
    let args = a["arguments"].as_object().cloned().unwrap_or_default();
    let dir = std::env::temp_dir();
    let work = Work::new(&dir, spans_db);
    work.cut(&[&task, &tree, &caller], before, &started);
    let str_of = |k: &str| {
        args.get(k)
            .map(ferb_py::value::py_str)
            .filter(|v| v != "None")
    };
    let int_of = |k: &str, d: i64| args.get(k).and_then(Value::as_i64).unwrap_or(d);
    let ev_args = EvidenceArgs {
        query: str_of("query").unwrap_or_default(),
        kind: str_of("kind").unwrap_or_default(),
        after: int_of("after", 0),
        limit: int_of("limit", 20),
        span_id: str_of("span_id"),
        span_ids: args.get("span_ids").and_then(Value::as_array).map(|l| {
            l.iter()
                .map(|v| {
                    v.as_str()
                        .map(String::from)
                        .unwrap_or_else(|| ferb_py::value::py_str(v))
                })
                .collect()
        }),
        offset: int_of("offset", 0).max(0) as usize,
        max_chars: int_of("max_chars", 12000).max(0) as usize,
        evidence_id: str_of("evidence_id"),
        task_id: str_of("task_id"),
    };
    let spans = work.spans();
    let (me, parent, root) = (caller.clone(), task.clone(), tree.clone());
    let ev = TaskEvidence {
        spans: &spans,
        parent: Arc::new(move |t: &str| (t == me).then(|| parent.clone())),
        root: Arc::new(move |_t: &str| Some(root.clone())),
        captures: None,
        secrets: Arc::new(Vec::new),
        readable: Arc::new(|_t: &str| BTreeSet::new()),
        record_sources: Arc::new(|_v: &Value| BTreeSet::new()),
    };
    let (content, is_error) = match ev.run(&ev_args, &caller) {
        Ok(ans) => (ans.content, ans.is_error),
        Err(e) => (json!({"error": e.to_string()}), true),
    };
    let time = started.get(11..19).unwrap_or("00:00:00");
    let zone = started
        .get(26..)
        .filter(|z| z.starts_with('+') || z.starts_with('-'))
        .map(|z| format!("UTC{z}"))
        .unwrap_or_else(|| "UTC".into());
    let text = format!(
        "{}\n[now {time} {zone}]",
        ferb_py::json::dumps_utf8(&content)
    );
    println!("{}", json!({"text": text, "is_error": is_error}));
}
