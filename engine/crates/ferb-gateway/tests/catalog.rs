//! The tool catalog against the frozen `engine/fixtures/catalog/tools.json` (ENG-3): which tools each of the 23 grants
//! is offered, in registry order, and the exact bytes of every listing as `json.dumps` writes it.
//!
//! The Rust engine's own tools (`catalog::additions`, each with its decision) are the one named difference: each
//! listing is Python's byte for byte with them taken out, and each addition is listed right after the tool it follows
//! wherever that tool is listed. The deliberate changes to Python's tools (`catalog::changes`, each with its decision;
//! HAND-551 mac.act's element actions) are the other: taken out of a listing before its bytes are compared, applied to
//! a recorded row. The tools the Rust engine removed (`catalog::removals`, each with its decision; HAND-726
//! recovery.snapshot) are the third: never listed, and put back at their place as their frozen rows before a listing's
//! bytes are compared.

use std::collections::BTreeSet;
use std::sync::Arc;

use ferb_core::interfaces::BoxFuture;
use ferb_core::types::{ActionSpec, ToolContext};
use ferb_gateway::catalog::{self, Live, SavedSecret};
use ferb_gateway::listing::tools_for;
use ferb_gateway::tool::{Args, Registry, Tool, ToolError, ToolOutput};
use ferb_rpc::auth::{Identity, RunGrant};
use serde_json::Value;
use sha2::{Digest, Sha256};

/// A tool of the frozen catalog, by name only (nothing here runs it).
struct Frozen(String);

impl Tool for Frozen {
    fn name(&self) -> &str {
        &self.0
    }
    fn describe(&self, _args: &Args) -> ActionSpec {
        ActionSpec::new("read")
    }
    fn run<'a>(
        &'a self,
        _args: &'a Args,
        _ctx: &'a ToolContext,
    ) -> BoxFuture<'a, Result<ToolOutput, ToolError>> {
        Box::pin(async { Err(ToolError::failed("NotImplementedError", "")) })
    }
}

fn registry() -> Registry {
    let mut r = Registry::new();
    for e in &catalog::catalog().entries {
        r.add(Arc::new(Frozen(e.name.clone()))).unwrap();
    }
    r
}

fn set(v: &Value) -> BTreeSet<String> {
    v.as_array()
        .unwrap()
        .iter()
        .map(|s| s.as_str().unwrap().to_string())
        .collect()
}

#[test]
fn every_listing_is_python_s_byte_for_byte() {
    let raw = catalog::catalog().raw();
    let r = registry();
    let listings = raw["listings"].as_object().unwrap();
    assert_eq!(listings.len(), 23);
    for (label, l) in listings {
        let g = &l["grant"];
        let grant = RunGrant {
            task_id: "t".into(),
            worker_id: "w".into(),
            scopes: set(&g["scopes"]),
            identity: if g["identity"] == "owner" {
                Identity::Owner
            } else {
                Identity::Ferb
            },
            expires_at: 1e9,
            observe_only: g["observe_only"].as_bool().unwrap(),
            tools: set(&g["tools"]),
            max_calls: g["max_calls"].as_u64().unwrap(),
        };
        let all = tools_for(&r, &grant, &Live::default());
        // decision: DMN-595: about.diagnostics follows about.read in every listing that holds it, unless the grant
        // names its tools without it
        let all_names: Vec<&str> = all.iter().map(|t| t["name"].as_str().unwrap()).collect();
        // ORCH-663: one offered only by name (task.trace) is listed only where the grant names it
        for a in catalog::additions() {
            let only_named = r.get(&a.name).unwrap().facts().named_only;
            let named = (grant.tools.is_empty() && !only_named) || grant.tools.contains(&a.name);
            // HAND-623: project.publish pushes with the owner's login, so only an owner grant is offered it
            let who = if grant.identity == Identity::Owner {
                "owner"
            } else {
                "ferb"
            };
            let as_whom = r.get(&a.name).unwrap().identities().contains(who);
            // an observing grant (the checker's) is offered no tool that acts, nor one that only FERB's own work
            // does (MEM-448: memory.import fills FERB's memory)
            let tool = r.get(&a.name).unwrap();
            let observing = grant.observe_only
                && (ferb_gateway::listing::acts(tool.as_ref()) || !tool.facts().observation);
            // MEM-448: memory.import follows browser.downloads, where the grant reads the browser its downloads come from
            let scoped = tool.scopes().is_subset(&grant.scopes);
            let want =
                all_names.contains(&a.after.as_str()) && named && as_whom && !observing && scoped;
            match all_names.iter().position(|n| *n == a.name) {
                Some(i) => {
                    assert!(want, "{label}: {} listed", a.name);
                    assert_eq!(all_names[i - 1], a.after, "{label}");
                }
                None => assert!(!want, "{label}: {} not listed", a.name),
            }
        }
        let listed: Vec<Value> = all
            .into_iter()
            .filter(|t| !catalog::is_addition(t["name"].as_str().unwrap()))
            .collect();
        let recorded: Vec<&str> = l["names"]
            .as_array()
            .unwrap()
            .iter()
            .map(|n| n.as_str().unwrap())
            .collect();
        // decision: HAND-726: a removed tool is never listed; Python's listing is today's with its frozen row put back
        assert!(
            listed
                .iter()
                .all(|t| !catalog::is_removed(t["name"].as_str().unwrap())),
            "{label}"
        );
        let listed = catalog::with_removed(&listed, &recorded);
        let names: Vec<&str> = listed.iter().map(|t| t["name"].as_str().unwrap()).collect();
        assert_eq!(names, recorded, "{label}");
        // decision: HAND-551: the listing with the deliberate changes taken out is Python's
        let text = catalog::revert_changes(&ferb_py::json::dumps(&Value::Array(listed)));
        assert_eq!(
            text.len() as u64,
            l["json_default_len"].as_u64().unwrap(),
            "{label}"
        );
        assert_eq!(
            hex::encode(Sha256::digest(text.as_bytes())),
            l["json_default_sha256"].as_str().unwrap(),
            "{label}"
        );
    }
}

#[test]
fn every_tool_row_is_python_s() {
    let raw = catalog::catalog().raw();
    let r = registry();
    for t in raw["tools"].as_array().unwrap() {
        let name = t["name"].as_str().unwrap();
        // decision: HAND-726: a removed tool has no entry left to compare
        if catalog::is_removed(name) {
            assert!(r.get(name).is_none() && catalog::catalog().entry(name).is_none());
            continue;
        }
        let tool = r.get(name).unwrap();
        let schema = ferb_gateway::listing::listed_schema(tool.as_ref());
        // key order is contract: compare the bytes json.dumps writes; the deliberate changes (HAND-551) applied to
        // the recorded row
        assert_eq!(
            ferb_py::json::dumps(&schema),
            catalog::apply_changes_for(name, &ferb_py::json::dumps(&t["input_schema"])),
            "{name}"
        );
        let forms = &t["input_schema_forms"];
        let text = catalog::revert_changes(&ferb_py::json::dumps(&schema));
        assert_eq!(
            hex::encode(Sha256::digest(text.as_bytes())),
            forms["default_sha256"].as_str().unwrap(),
            "{name}"
        );
        assert_eq!(
            tool.description(&Live::default()),
            catalog::apply_changes_for(name, t["description"].as_str().unwrap())
        );
        assert_eq!(
            ferb_gateway::listing::acts(tool.as_ref()),
            t["acts"].as_bool().unwrap(),
            "{name}"
        );
    }
}

// decision: DMN-595
#[test]
fn the_rust_additions_are_listed_as_written() {
    let r = registry();
    assert_eq!(
        catalog::catalog().entries.len(),
        catalog::catalog().raw()["tools"].as_array().unwrap().len() + catalog::additions().len()
            - catalog::removals().len()
    );
    let a = catalog::additions();
    assert_eq!(
        a.iter()
            .map(|a| (a.decision.as_str(), a.name.as_str()))
            .collect::<Vec<_>>(),
        [
            ("DMN-595", "about.diagnostics"),
            ("ORCH-663", "task.trace"),
            ("HAND-623", "project.publish"),
            ("HAND-642", "project.fetch"),
            ("SENSE-422", "device.facts"),
            ("MEM-448", "memory.import"),
            ("ORCH-736", "chat.ask"),
            ("ORCH-736", "chat.control_task"),
            ("ORCH-736", "chat.dispatch_task"),
            ("ORCH-736", "chat.remember"),
            ("GATE-629", "chat.save_login"),
            ("GATE-634", "chat.save_secret"),
            ("ORCH-736", "chat.schedule"),
            ("ORCH-736", "chat.set_reminder"),
            ("GATE-634", "chat.show_secret"),
            ("ORCH-756", "tools.find"),
            // decision: ORCH-776 (T-1361), HAND-727, HAND-728: the small Mac tools
            ("ORCH-776", "mac.clipboard_read"),
            ("ORCH-776", "mac.media"),
            ("ORCH-776", "mac.volume"),
            ("HAND-727", "mac.focus"),
            ("HAND-728", "mac.reveal"),
            // decision: HAND-733: delete for good, after fs.trash
            ("HAND-733", "fs.delete"),
            // decision: ORCH-821: one image for the owner's eyes, after owner.ask
            ("ORCH-821", "owner.show_image"),
            // decision: HAND-736: files handed to an app by a paste, after mac.reveal
            ("HAND-736", "mac.paste_files")
        ]
    );
    for a in a {
        let tool = r.get(&a.name).unwrap();
        let schema = ferb_gateway::listing::listed_schema(tool.as_ref());
        assert_eq!(
            ferb_py::json::dumps(&schema),
            ferb_py::json::dumps(&a.row["input_schema"]),
            "{}",
            a.name
        );
        assert_eq!(
            tool.description(&Live::default()),
            a.row["description"].as_str().unwrap()
        );
        assert_eq!(
            ferb_gateway::listing::acts(tool.as_ref()),
            a.row["acts"].as_bool().unwrap()
        );
        let f = tool.facts();
        // the read-only additions observe; project.publish (HAND-623) acts and can't be undone; memory.import
        // (MEM-448) neither acts on the world nor only observes: it fills FERB's own memory, reversibly, as
        // time.remind_at sets FERB's own timer; so do the front door's six (ORCH-736): each hands a part of the
        // chat turn's answer to the supervisor, which applies it as today's answer form
        let acting = a.row["acts"].as_bool().unwrap();
        // owner.show_image (ORCH-821) too: it shows the owner something of FERB's own, changing nothing outside
        let internal = a.name == "memory.import"
            || a.name.starts_with("chat.")
            || a.name == ferb_gateway::shown::SHOW;
        assert!(
            (f.observation != acting || internal) && f.reversible != acting && !f.generic_input,
            "{}",
            a.name
        );
        assert_eq!(
            f.origin.as_deref(),
            a.row["facts"]["origin"].as_str(),
            "{}",
            a.name
        );
        assert_eq!(
            tool.scopes(),
            a.row["scopes"]
                .as_array()
                .unwrap()
                .iter()
                .map(|v| v.as_str().unwrap().to_string())
                .collect(),
            "{}",
            a.name
        );
    }
}

/// ORCH-663 (the owner, 2026-11-16): task.trace is the planner's: offered and admitted only to a grant that names it
/// (the planner's lookups); a worker's grant (every scope, no tool named) and the check's (observe-only) get neither.
// decision: ORCH-663
#[test]
fn the_trace_tool_is_offered_and_admitted_only_to_a_grant_naming_it() {
    let r = registry();
    let tool = r.get("task.trace").unwrap();
    assert!(tool.facts().named_only && tool.facts().observation);
    let grant = |tools: &[&str], observe_only: bool| RunGrant {
        task_id: "t".into(),
        worker_id: "w".into(),
        scopes: ["task:read", "trail:read", "fs:read", "browser:read"]
            .iter()
            .map(|s| s.to_string())
            .collect(),
        identity: Identity::Owner,
        expires_at: 1e9,
        observe_only,
        tools: tools.iter().map(|s| s.to_string()).collect(),
        max_calls: 0,
    };
    let planner = grant(&ferb_orchestrator::lookups::PLANNER_TOOLS, true);
    let worker = grant(&[], false);
    let checker = grant(&[], true);
    let names = |g: &RunGrant| -> Vec<String> {
        tools_for(&r, g, &Live::default())
            .iter()
            .map(|t| t["name"].as_str().unwrap().to_string())
            .collect()
    };
    assert!(names(&planner).contains(&"task.trace".to_string()));
    for g in [&worker, &checker] {
        let listed = names(g);
        assert!(!listed.contains(&"task.trace".to_string()), "{listed:?}");
        assert!(
            listed.contains(&"task.evidence".to_string()),
            "its equivalent stays"
        );
        assert!(
            ferb_gateway::admit::admit(g, Some(tool.as_ref()), "task.trace", false, true, 0)
                .is_err()
        );
    }
    assert!(ferb_gateway::admit::admit(
        &planner,
        Some(tool.as_ref()),
        "task.trace",
        false,
        true,
        0
    )
    .is_ok());
}

#[test]
fn descriptions_that_read_live_facts_are_composed_as_python_does() {
    let raw = catalog::catalog().raw();
    let live = Live {
        secrets: vec![SavedSecret {
            key: "ferb/example/password".into(),
            account_hint: "ferb@example.test".into(),
            allowed_origins: vec![
                "https://accounts.example.test".into(),
                "https://example.test".into(),
            ],
        }],
        downloads_total_bytes: None,
    };
    let want = raw["dynamic_descriptions"]["with_one_invented_secret"]
        .as_object()
        .unwrap();
    for (name, text) in want {
        assert_eq!(
            catalog::description(name, &live).unwrap(),
            text.as_str().unwrap()
        );
    }
    let five = catalog::description(
        "browser.downloads",
        &Live {
            downloads_total_bytes: Some(5_500_000_000),
            ..Live::default()
        },
    )
    .unwrap();
    assert!(five.contains("passes 5.5 GB"), "{five}");
}

// decision: HAND-551
// decision: GATE-621
// decision: MEM-441
// decision: HAND-676
// decision: HAND-681
// decision: HAND-724
// decision: ORCH-753
// decision: HAND-734
// decision: GATE-642
// decision: HAND-736
#[test]
fn the_deliberate_changes_are_the_only_ones() {
    let raw = catalog::catalog().raw();
    let c = catalog::changes();
    assert_eq!(
        c.iter()
            .map(|c| (c.decision.as_str(), c.tool.as_str(), c.part.as_str()))
            .collect::<Vec<_>>(),
        [
            ("HAND-551", "mac.act", "input_schema"),
            ("HAND-551", "mac.act", "description"),
            ("HAND-551", "mac.act", "validation"),
            ("GATE-621", "browser.act", "input_schema"),
            ("GATE-621", "ferb_browser.act", "input_schema"),
            ("GATE-621", "mac.act", "input_schema"),
            ("MEM-441", "memory.learned", "description"),
            ("HAND-676", "mac.snapshot", "description"),
            ("HAND-681", "mac.snapshot", "description"),
            ("HAND-681", "mac.snapshot", "input_schema"),
            ("HAND-724", "browser.close", "input_schema"),
            ("HAND-724", "ferb_browser.close", "input_schema"),
            ("HAND-724", "browser.close", "description"),
            ("HAND-724", "ferb_browser.close", "description"),
            ("ORCH-753", "browser.snapshot", "input_schema"),
            ("ORCH-753", "browser.snapshot", "description"),
            ("ORCH-753", "ferb_browser.snapshot", "input_schema"),
            ("ORCH-753", "ferb_browser.snapshot", "description"),
            ("ORCH-753", "mac.snapshot", "input_schema"),
            ("ORCH-753", "mac.snapshot", "description"),
            ("HAND-734", "mac.apps", "description"),
            ("HAND-734", "mac.apps", "input_schema"),
            ("GATE-642", "owner.ask", "input_schema"),
            ("HAND-736", "mac.act", "description"),
        ]
    );
    for c in c.iter().filter(|c| c.part != "validation") {
        let t = raw["tools"]
            .as_array()
            .unwrap()
            .iter()
            .find(|t| t["name"] == c.tool.as_str())
            .unwrap();
        let recorded = match c.part.as_str() {
            "description" => t["description"].as_str().unwrap().to_string(),
            _ => ferb_py::json::dumps(&t["input_schema"]),
        };
        // the old text is Python's, once; the new one is what the catalog serves now
        assert_eq!(recorded.matches(c.old.as_str()).count(), 1, "{}", c.part);
        let e = catalog::catalog().entry(&c.tool).unwrap();
        // a schema as listed: a change may sit next to what the gateway adds (HAND-734's installed before why)
        let now = match c.part.as_str() {
            "description" => e.description.clone(),
            _ => ferb_py::json::dumps(&ferb_gateway::listing::listed_schema(
                registry().get(&c.tool).unwrap().as_ref(),
            )),
        };
        assert!(now.contains(c.new.as_str()), "{}", c.part);
        // taken out again, Python's text (the recorded schema also holds what the gateway adds: compared as listed in
        // every_tool_row_is_python_s)
        if c.part == "description" {
            assert_eq!(catalog::revert_changes(&now), recorded);
        }
    }
    // HAND-724: browser.close takes the worker's owner_asked, false unless said
    for tool in ["browser.close", "ferb_browser.close"] {
        let e = catalog::catalog().entry(tool).unwrap();
        assert_eq!(
            e.schema["properties"]["owner_asked"],
            serde_json::json!({"default": false, "description": "true only when the owner's own words ask FERB to close \
                this tab although FERB didn't open it (it's his); FERB never closes his tabs otherwise.",
                "title": "Owner Asked", "type": "boolean"}),
            "{tool}"
        );
        assert_eq!(e.schema["required"], serde_json::json!(["tab"]), "{tool}");
    }
    // mac.act names its element actions: menu and perform with name
    let e = catalog::catalog().entry("mac.act").unwrap();
    assert_eq!(
        e.schema["properties"]["action"]["enum"],
        serde_json::json!([
            "press",
            "set_value",
            "focus",
            "click",
            "type",
            "key",
            "edit",
            "scroll",
            "select",
            "cancel",
            "menu",
            "perform"
        ])
    );
    assert_eq!(e.schema["properties"]["name"]["title"], "Name");
    assert!(e.description.contains("not by a right-click at a point"));
}

/// The owner (2026-11-16): the planner may look up this Mac's facts too; its grant (observe-only) is offered and admits
/// device.facts, as a worker's is.
// decision: SENSE-422
#[test]
fn the_device_facts_are_a_planner_lookup_and_a_workers_tool() {
    let r = registry();
    let tool = r.get("device.facts").unwrap();
    let grant = |tools: &[&str], observe_only: bool| RunGrant {
        task_id: "t".into(),
        worker_id: "w".into(),
        scopes: ferb_orchestrator::lookups::PLANNER_SCOPES
            .iter()
            .map(|s| s.to_string())
            .collect(),
        identity: Identity::Owner,
        expires_at: 1e9,
        observe_only,
        tools: tools.iter().map(|s| s.to_string()).collect(),
        max_calls: 0,
    };
    for g in [
        grant(&ferb_orchestrator::lookups::PLANNER_TOOLS, true),
        grant(&[], false),
    ] {
        let listed: Vec<String> = tools_for(&r, &g, &Live::default())
            .iter()
            .map(|t| t["name"].as_str().unwrap().to_string())
            .collect();
        assert!(listed.contains(&"device.facts".to_string()), "{listed:?}");
        assert!(ferb_gateway::admit::admit(
            &g,
            Some(tool.as_ref()),
            "device.facts",
            false,
            true,
            0
        )
        .is_ok());
    }
}

/// ORCH-696: a check's grant (observe-only, no tool list) with its cap admits CHECK_CALLS calls and refuses the next
/// with the check's own words (give the verdict from what it has; a condition it couldn't confirm is null); the
/// planner's lookups keep theirs. Every call counts, opened records as much as looks.
// decision: ORCH-696
#[test]
fn a_checks_calls_past_its_cap_are_refused_with_the_checks_words() {
    let r = registry();
    let grant = |tools: &[&str]| RunGrant {
        task_id: "t".into(),
        worker_id: "w".into(),
        scopes: ["task:read", "browser:read"]
            .iter()
            .map(|s| s.to_string())
            .collect(),
        identity: Identity::Owner,
        expires_at: 1e9,
        observe_only: true,
        tools: tools.iter().map(|s| s.to_string()).collect(),
        max_calls: 6,
    };
    let check = grant(&[]);
    for name in ["task.evidence", "browser.snapshot"] {
        let tool = r.get(name).unwrap();
        for made in 0..6 {
            assert!(ferb_gateway::admit::admit(
                &check,
                Some(tool.as_ref()),
                name,
                false,
                true,
                made
            )
            .is_ok());
        }
        let refused = ferb_gateway::admit::admit(&check, Some(tool.as_ref()), name, false, true, 6)
            .unwrap_err();
        assert!(refused.over_cap);
        assert_eq!(
            refused.content["error"],
            "this check has made its 6 calls: give your verdict now from what you have; a condition you couldn't \
             confirm is met: null"
        );
    }
    let planner = grant(&ferb_orchestrator::lookups::PLANNER_TOOLS);
    let tool = r.get("task.evidence").unwrap();
    let refused = ferb_gateway::admit::admit(
        &planner,
        Some(tool.as_ref()),
        "task.evidence",
        false,
        true,
        6,
    )
    .unwrap_err();
    assert!(refused.content["error"]
        .as_str()
        .unwrap()
        .starts_with("this turn has made its 6 lookups"));
}

/// ORCH-752: every tool of the catalog has exactly one line, saying what it does and when to use it, written beside
/// the catalog (tool_lines.json, its one source); none for a tool the catalog doesn't have.
// decision: ORCH-752
// decision: ORCH-756
#[test]
fn every_tool_has_one_line_saying_what_and_when() {
    let c = catalog::catalog();
    let names: BTreeSet<&str> = c.entries.iter().map(|e| e.name.as_str()).collect();
    for e in &c.entries {
        assert!(!e.line.is_empty(), "{}: no line", e.name);
        assert!(e.line.contains(". Use "), "{}: says when to use it", e.name);
        assert!(e.line.len() <= 200, "{}: a line, not a description", e.name);
    }
    for n in catalog::lines().keys() {
        assert!(names.contains(n.as_str()), "{n}: a line for no tool");
    }
    // the owner's approved samples, word for word
    assert_eq!(
        c.line("browser.pdf"),
        "Save a page, or an HTML file you wrote, as a PDF. Use when the owner wants a PDF file."
    );
    assert_eq!(
        c.line("time.remind_at"),
        "Set a reminder at a time the owner named. Use only when he asked to be reminded."
    );
}

/// ORCH-756: a worker's run with every scope gets 25 tools in full (tools.find among them) and the rest by line;
/// the checker's 10; a grant with few tools, or one naming its tools, gets them all in full and no tools.find.
// decision: ORCH-719
// decision: ORCH-756
#[test]
fn the_core_holds_the_owners_numbers() {
    use ferb_gateway::tool_core::{self, Kind, FIND};
    let r = registry();
    let catalog = catalog::catalog();
    let raw = catalog.raw();
    for (grant, size) in [
        ("worker_owner_all_scopes", tool_core::WORKER_CORE),
        ("worker_ferb_all_scopes", tool_core::WORKER_CORE),
        ("checker_owner_all_scopes", tool_core::CHECKER_CORE),
        ("checker_ferb_all_scopes", tool_core::CHECKER_CORE),
    ] {
        let g = &raw["listings"][grant]["grant"];
        let grant = RunGrant {
            task_id: "t".into(),
            worker_id: "w".into(),
            scopes: set(&g["scopes"]),
            identity: if g["identity"] == "ferb" {
                Identity::Ferb
            } else {
                Identity::Owner
            },
            expires_at: 1e9,
            observe_only: g["observe_only"].as_bool().unwrap(),
            tools: set(&g["tools"]),
            max_calls: 0,
        };
        let full = tools_for(&r, &grant, &Live::default());
        let offered: Vec<String> = full
            .iter()
            .map(|t| t["name"].as_str().unwrap().to_string())
            .filter(|n| n != FIND)
            .collect();
        let core = tool_core::choose(Kind::of(&grant).unwrap(), &offered, &[]).unwrap();
        assert_eq!(core.len(), size);
        assert!(core.contains(FIND));
        let listing = tool_core::listing(full.clone(), Some(&core));
        assert_eq!(listing.len(), full.len());
        let lean = tool_core::listed_only_schema();
        assert_eq!(
            listing.iter().filter(|t| t["input_schema"] != lean).count(),
            size
        );
        if grant.identity == Identity::Ferb {
            // FERB's own browser stands where the measured order names the owner's
            assert!(core.contains("ferb_browser.snapshot"), "{core:?}");
        }
    }
    // a grant with few tools: all in full, no tools.find
    let few = RunGrant {
        task_id: "t".into(),
        worker_id: "w".into(),
        scopes: ["fs:read".to_string()].into_iter().collect(),
        identity: Identity::Owner,
        expires_at: 1e9,
        observe_only: false,
        tools: BTreeSet::new(),
        max_calls: 0,
    };
    let full = tools_for(&r, &few, &Live::default());
    let offered: Vec<String> = full
        .iter()
        .map(|t| t["name"].as_str().unwrap().to_string())
        .filter(|n| n != FIND)
        .collect();
    assert_eq!(tool_core::choose(Kind::Worker, &offered, &[]), None);
    let listing = tool_core::listing(full.clone(), None);
    assert_eq!(listing.len(), full.len() - 1);
    assert!(listing.iter().all(|t| t["name"] != FIND));
}

/// HAND-726 (the owner, 2026-12-01): FERB takes no disk snapshot, so the agent's recovery.snapshot is out of the
/// catalog: no entry, no line, listed to no grant; Python's catalog still holds its frozen row.
// decision: HAND-726
#[test]
fn the_snapshot_tool_is_removed() {
    let c = catalog::catalog();
    assert_eq!(
        catalog::removals()
            .iter()
            .map(|r| (r.decision, r.name))
            .collect::<Vec<_>>(),
        [("HAND-726", "recovery.snapshot")]
    );
    assert!(c.entry("recovery.snapshot").is_none());
    assert_eq!(c.line("recovery.snapshot"), "");
    assert!(catalog::is_removed("recovery_snapshot"));
    assert!(c.raw()["tools"]
        .as_array()
        .unwrap()
        .iter()
        .any(|t| t["name"] == "recovery.snapshot"));
}

/// T-1361: the small Mac tools' argument checks, as the gateway runs them from their rows (pydantic's lax mode):
/// well-formed calls pass with their defaults filled in, and each out-of-range or unknown argument is refused before
/// the tool runs.
// decision: ORCH-776
// decision: HAND-727
// decision: HAND-728
#[test]
fn the_small_mac_tools_check_their_arguments() {
    use ferb_gateway::pydantic::Model;
    use serde_json::json;
    let c = catalog::catalog();
    let check = |name: &str, args: Value| {
        let e = c.entry(name).unwrap();
        Model::of(&e.schema).validate(&args)
    };
    assert_eq!(
        Value::Object(check("mac.clipboard_read", json!({})).unwrap()),
        json!({"offset": 0, "max_chars": 12000})
    );
    assert!(check("mac.media", json!({"action": "next"})).is_ok());
    assert_eq!(
        Value::Object(check("mac.volume", json!({})).unwrap()),
        json!({"level": null, "muted": null})
    );
    assert!(check("mac.volume", json!({"level": 0, "muted": true})).is_ok());
    assert!(check("mac.volume", json!({"level": 100})).is_ok());
    assert!(check("mac.focus", json!({"on": false})).is_ok());
    assert!(check("mac.reveal", json!({"path": "~/Documents/a.txt"})).is_ok());
    for (name, bad) in [
        ("mac.clipboard_read", json!({"max_chars": 0})),
        ("mac.clipboard_read", json!({"max_chars": 100_001})),
        ("mac.clipboard_read", json!({"offset": -1})),
        ("mac.media", json!({})),
        ("mac.media", json!({"action": "stop"})),
        ("mac.volume", json!({"level": 101})),
        ("mac.volume", json!({"level": -1})),
        ("mac.volume", json!({"level": 2.5})),
        ("mac.volume", json!({"volume": 30})),
        ("mac.focus", json!({})),
        ("mac.focus", json!({"on": "maybe"})),
        ("mac.reveal", json!({"path": ""})),
        ("mac.reveal", json!({})),
    ] {
        assert!(check(name, bad.clone()).is_err(), "{name} {bad}");
    }
    // the four that act are offered `effect`; the clipboard's read observes
    let r = registry();
    for name in ["mac.media", "mac.volume", "mac.focus", "mac.reveal"] {
        let t = r.get(name).unwrap();
        assert!(ferb_gateway::listing::acts(t.as_ref()), "{name}");
        assert_eq!(
            t.scopes(),
            BTreeSet::from(["mac:act".to_string()]),
            "{name}"
        );
    }
    let read = r.get("mac.clipboard_read").unwrap();
    assert!(read.facts().observation && !ferb_gateway::listing::acts(read.as_ref()));
    assert_eq!(read.scopes(), BTreeSet::from(["mac:read".to_string()]));
    assert!(
        r.get("mac.reveal").unwrap().facts().on_screen,
        "Finder comes forward"
    );
}

/// HAND-736: mac.paste_files takes an app and one or more files and nothing else; it acts (offered `effect`) in
/// mac:act right after mac.reveal, declares the files it reads, and may change the screen (the sampler watches it).
// decision: HAND-736
#[test]
fn paste_files_checks_its_arguments() {
    use ferb_gateway::pydantic::Model;
    use serde_json::json;
    let c = catalog::catalog();
    let e = c.entry("mac.paste_files").unwrap();
    let check = |args: Value| Model::of(&e.schema).validate(&args);
    assert!(check(json!({"app": "WhatsApp", "paths": ["~/Downloads/a.rtf", "b.pdf"]})).is_ok());
    for bad in [
        json!({}),
        json!({"app": "WhatsApp"}),
        json!({"app": "WhatsApp", "paths": []}),
        json!({"app": "WhatsApp", "paths": [""]}),
        json!({"app": "WhatsApp", "paths": "a.rtf"}),
        json!({"app": "WhatsApp", "paths": ["a.rtf"], "send": true}),
    ] {
        assert!(check(bad.clone()).is_err(), "{bad}");
    }
    let names: Vec<&str> = c.entries.iter().map(|e| e.name.as_str()).collect();
    let at = names.iter().position(|n| *n == "mac.reveal").unwrap();
    assert_eq!(names[at + 1], "mac.paste_files");
    let r = registry();
    let t = r.get("mac.paste_files").unwrap();
    assert!(ferb_gateway::listing::acts(t.as_ref()));
    assert!(t.facts().on_screen && !t.facts().observation);
    assert_eq!(t.scopes(), BTreeSet::from(["mac:act".to_string()]));
    assert_eq!(e.facts["file_paths"], "<method>");
    assert!(!c.line("mac.paste_files").is_empty());
}

/// HAND-733: fs.delete takes one or more exact items and nothing else; it acts (offered `effect`) in fs:write, after
/// fs.trash, and its line says it asks the owner first.
// decision: HAND-733
#[test]
fn delete_for_good_checks_its_items() {
    use ferb_gateway::pydantic::Model;
    use serde_json::json;
    let c = catalog::catalog();
    let e = c.entry("fs.delete").unwrap();
    let check = |args: Value| Model::of(&e.schema).validate(&args);
    assert!(check(json!({"paths": ["~/.Trash/a", "/tmp/b"]})).is_ok());
    for bad in [
        json!({}),
        json!({"paths": []}),
        json!({"paths": [""]}),
        json!({"paths": "~/.Trash/a"}),
        json!({"path": "~/.Trash/a"}),
    ] {
        assert!(check(bad.clone()).is_err(), "{bad}");
    }
    let names: Vec<&str> = c.entries.iter().map(|e| e.name.as_str()).collect();
    let at = names.iter().position(|n| *n == "fs.trash").unwrap();
    assert_eq!(names[at + 1], "fs.delete");
    let r = registry();
    let t = r.get("fs.delete").unwrap();
    assert!(ferb_gateway::listing::acts(t.as_ref()));
    assert_eq!(t.scopes(), BTreeSet::from(["fs:write".to_string()]));
    assert!(c.line("fs.delete").contains("asks the owner first"));
}
