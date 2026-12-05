//! ORCH-721 (ORCH-719 step 1): each role's fixed part, what every one of its model calls carries before any work,
//! stays under a ceiling. The fixed part is FERB's own instructions for the role (its prompt files with the effect
//! help, no live facts, profile or catalogs: those are measured by `ferb stats`) plus the tool descriptions the role is
//! offered, as `json.dumps` writes the listing the real program gives a run of the role's grant (the frozen catalog's
//! grants, engine/fixtures/catalog/tools.json): since ORCH-756 a worker's and the checker's run get their core in
//! full (at most 25 and 10 tools, the owner's numbers in ORCH-719) and every other tool by name and line.
//!
//! The ceilings are guards set at the sizes measured plus about 5%, not the owner's numbers: growing a role's fixed
//! part past one is a deliberate change made in the same commit as the code that grows it.

mod support;

use ferb_context::prompts::PromptRoot;
use ferb_supervisor::prompts::{system, SystemInputs};
use serde_json::{json, Value};
use support::*;

/// (role, its prompt file, live facts in its instructions, the catalog grant it is listed with, ceiling in chars).
/// Measured 2026-11-25: planner 35,620 + 6 tools 10,096 = 45,716; worker 14,773 + 81 tools 115,979 = 130,752; checker
/// 17,436 + 39 tools 41,151 = 58,587. Measured 2026-11-28 with ORCH-756's core: worker 14,773 + 82 tools 59,741 =
/// 74,514 (o200k tokens of the tools: 14,955, every tool in full 29,758); checker 17,436 + 40 tools 19,622 = 37,058
/// (4,874, in full 10,866); the planner's lookups name their tools and stay whole. Measured 2026-11-28 (ORCH-762): the
/// task architect, the planner's lookups with architect.md, 19,874 + 6 tools 10,096 = 29,970. Measured 2026-12-02 (the
/// prompts restructured as one set, journal 344): planner 36,056 + 10,096 = 46,152; architect (its own text with three
/// changes) 19,698 + 10,096 = 29,794, its ceiling that plus about 5%; worker 15,532 + 60,675 = 76,207; checker 18,317 +
/// 19,847 = 38,164. Measured 2026-12-05 (PRM-408: interaction.md's 375 characters on the marks FERB's code writes,
/// in every role's shared prefix): worker 16,953 + 88 tools 61,841 = 78,794; checker 19,402 + 41 tools 19,944 =
/// 39,346; their ceilings that plus about 5% (the planner 47,010, the architect 31,159 and the front door 59,782 stay
/// under theirs). Measured 2026-12-05 (HAND-736: worker.md's background-routes bullet and mac.paste_files' line):
/// worker 17,578 + 89 tools 62,316 = 79,894, under its ceiling.
const ROLES: [(&str, &str, bool, &str, usize); 4] = [
    ("planner", "supervisor.md", false, "planner_lookups", 48_000),
    (
        "architect",
        "architect.md",
        false,
        "planner_lookups",
        31_300,
    ),
    (
        "worker",
        "worker.md",
        true,
        "worker_owner_all_scopes",
        82_700,
    ),
    (
        "checker",
        "verifier.md",
        true,
        "checker_owner_all_scopes",
        41_300,
    ),
];

/// The front door's ceiling (ORCH-754): its size measured on 2026-11-28 plus about 5%, a guard like the others.
/// Measured: concierge.md with the shared rules 8,376 + 15 tools (the nine lookups and the six front tools) 31,090 =
/// 39,466. Measured 2026-11-29 (PRM-391, GATE-629): concierge.md 3,710 -> 4,628 chars, its instructions 8,933 -> 9,851,
/// and chat.save_login 1,014 more of tools (16, 32,104) = 41,955; the capabilities list stays out (it is read with
/// about.read section=capabilities). Measured 2026-11-30 (GATE-634: chat.save_secret, chat.show_secret, concierge.md's
/// line for them): 45,018; the ceiling that plus about 5%.
// ORCH-776, ORCH-777 (2026-11-30): its seven quick tools and the descriptions of the fields it may leave out.
// 2026-12-02 (journal 344): 13,787 + 18 tools 38,107 = 51,894 (concierge.md's routing list, the owner rules it had
// lost and the fixes after the owner's replay; the front tools' added lines); the ceiling that plus about 5%.
// ORCH-788, PRM-401 (journal 348): 15,315 + 18 tools 39,556 = 54,871 (the planner's rules it still lacked; each front
// field's form and rule where it acts); the ceiling that plus about 5%. Round 2 (journal 348): 15,895 + 18 tools 40,704
// = 56,599 (a repeating reminder, a secret for a service, folders, what code or the worker settles, dates as said;
// set_reminder's repeat fields, the secrets' and folders' descriptions); the ceiling that plus about 5%. Journal 352:
// 16,729 + 18 tools 41,636 = 58,365 (chat.ask named, a name the worker finds, a time with no day, a reminder's end, a
// moment FERB can't see; set_reminder's until, a schedule's times as said, an edit's one run); the ceiling that plus
// about 5%
const FRONT_DOOR_CEILING: usize = 61_300;

// decision: ORCH-721
// decision: ORCH-754
// decision: ORCH-756
// decision: ORCH-762
// decision: GATE-629
#[test]
fn each_roles_fixed_part_stays_under_its_ceiling() {
    let catalog = fixture("catalog/tools.json");
    let prompts = PromptRoot::new(repo().join("engine/runtime")).unwrap();
    let tmp = root();
    let run = Run::start(tmp.path(), "01", json!({}));
    run.control(json!({"do": "attach_identity"}));
    let mut over = Vec::new();
    let mut measured = Vec::new();
    for (role, file, live, grant, ceiling) in ROLES {
        let instructions =
            system(&prompts, Some(file), live, &[], &SystemInputs::default()).unwrap();
        let g = &catalog["listings"][grant]["grant"];
        let listing: Value = run.control(
            json!({"do": "listing", "run": true, "worker_id": role, "identity": g["identity"],
            "scopes": g["scopes"], "observe_only": g["observe_only"], "tools": g["tools"],
            "max_calls": g["max_calls"]}),
        );
        // the grant's whole listing (every tool in full, as before ORCH-756), for the record
        let whole: Value = run.control(
            json!({"do": "listing", "identity": g["identity"], "scopes": g["scopes"],
            "observe_only": g["observe_only"], "tools": g["tools"], "max_calls": g["max_calls"]}),
        );
        let tools = listing.as_array().map_or(0, Vec::len);
        let text = ferb_py::json::dumps(&listing);
        let schema_chars = text.chars().count();
        let total = instructions.chars().count() + schema_chars;
        let o200k = ferb_context::tokens::Tokenizer::O200k;
        measured.push(format!(
            "{role}: instructions {} + {tools} tools {schema_chars} = {total}; the tools in o200k tokens: {} \
             (every tool in full: {})",
            instructions.chars().count(),
            o200k.count(&text),
            o200k.count(&ferb_py::json::dumps(&whole))
        ));
        if total > ceiling {
            over.push(format!("{role}: {total} chars, ceiling {ceiling}"));
        }
    }
    // ORCH-754: the front door's fixed part (front door step 1): the shared rules with concierge.md, and the lookups
    // with the front tools on its own grant (scopes add chat:act; it may do more than observe), as front_decide
    // and lookup_grant build them; not in the frozen catalog, so the grant is built from code's constants (the
    // planner's call limit from the catalog)
    {
        let instructions = system(
            &prompts,
            Some("concierge.md"),
            false,
            &[],
            &SystemInputs::default(),
        )
        .unwrap();
        let planner = &catalog["listings"]["planner_lookups"]["grant"];
        // the lookups as the planner's code lists them (PLANNER_TOOLS: the frozen catalog's grant predates three)
        let tools: Vec<Value> = ferb_supervisor::words::PLANNER_TOOLS
            .iter()
            .chain(ferb_supervisor::words::FRONT_TOOLS.iter())
            .map(|t| json!(t))
            .collect();
        let scopes: Vec<Value> = ferb_supervisor::words::PLANNER_SCOPES
            .iter()
            .chain(ferb_supervisor::words::FRONT_SCOPES.iter())
            .map(|t| json!(t))
            .collect();
        let listing: Value = run.control(
            json!({"do": "listing", "identity": "owner", "scopes": scopes, "observe_only": false,
            "tools": tools, "max_calls": planner["max_calls"]}),
        );
        let names: Vec<&str> = listing
            .as_array()
            .unwrap()
            .iter()
            .filter_map(|t| t["name"].as_str())
            .collect();
        for front in ferb_supervisor::words::FRONT_TOOLS {
            assert!(names.contains(&front), "{front} offered: {names:?}");
        }
        let schema_chars = ferb_py::json::dumps(&listing).chars().count();
        let total = instructions.chars().count() + schema_chars;
        measured.push(format!(
            "front door: instructions {} + {} tools {schema_chars} = {total}",
            instructions.chars().count(),
            names.len()
        ));
        if total > FRONT_DOOR_CEILING {
            over.push(format!(
                "front door: {total} chars, ceiling {FRONT_DOOR_CEILING}"
            ));
        }
    }
    eprintln!("{}", measured.join("\n"));
    assert!(
        over.is_empty(),
        "a fixed part grew past its ceiling: {over:?}\n{}",
        measured.join("\n")
    );
}
