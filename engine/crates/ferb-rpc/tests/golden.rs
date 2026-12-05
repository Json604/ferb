//! ENG-3: the Rust server answers every recorded situation with the bytes the Python server wrote
//! (`engine/fixtures/rpc/frames.json`), and its tables are Python's (`table.json`). Both files are written by
//! `engine/fixtures/rpc/make.py`, which plays the same scenarios against `ferb.daemon.server.Server`.

mod common;

use std::collections::BTreeMap;
use std::path::PathBuf;
use std::time::Duration;

use common::{new_server, with_native, Raw};
use ferb_rpc::auth::{GrantSpec, Identity, Role, METHODS};
use ferb_rpc::{peer, server, wire, RunTokens, Server};
use serde_json::Value;

fn fixture(name: &str) -> Value {
    let path = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("../../fixtures/rpc")
        .join(name);
    serde_json::from_slice(
        &std::fs::read(&path).unwrap_or_else(|e| panic!("{}: {e}", path.display())),
    )
    .unwrap()
}

fn names(value: &Value) -> Vec<String> {
    value
        .as_array()
        .unwrap()
        .iter()
        .map(|v| v.as_str().unwrap().to_owned())
        .collect()
}

// decision: DMN-23
// decision: DMN-33
// decision: ENG-10
// decision: ENG-14
// decision: GATE-602
// decision: STORE-423
// decision: GATE-612
// decision: GATE-633
// decision: DMN-598
// decision: PHN-441
// decision: GATE-615
// decision: PHN-581
// decision: MEM-442
// decision: MEM-460
// decision: APP-1138
// decision: RUN-497
// decision: GATE-634
// decision: HAND-730
// decision: APP-1182
// decision: APP-1183
// decision: ORCH-821
// decision: GATE-646
#[test]
fn the_method_table_is_python_s_plus_the_stage_2_additions() {
    use ferb_rpc::auth::{
        ACCOUNT_ADDITIONS, DATA_ADDITIONS, DEVICE_ADDITIONS, GIVEN_ADDITIONS, HISTORY_ADDITIONS,
        IDENTIFIER_ADDITIONS, INSOMNIA_ADDITIONS, LINK_ADDITIONS, MEMORY_IMPORT_ADDITIONS,
        OPEN_PLACE_ADDITIONS, OWNER_APP_ONLY, OWNER_AUTHORITY_APP_ONLY, PHONE_ACCOUNT,
        PHONE_ADDITIONS, PHONE_FILES, PHONE_LINK_ADDITIONS, PHONE_LOCK, PHONE_OWN, PHONE_PTY,
        PHONE_SESSION, PROJECT_ADDITIONS, RUNTIME_ADDITIONS, SCREEN_USE_ADDITIONS,
        SECRET_SHOW_ADDITIONS, SHOWN_ADDITIONS, STAGE2_ADDITIONS, TEMPORARY_ADDITIONS,
        UNDO_ADDITIONS, UNINSTALL_ADDITIONS,
    };
    let table = fixture("table.json");
    let added = |name: &str| {
        STAGE2_ADDITIONS.contains(&name)
            || IDENTIFIER_ADDITIONS.contains(&name)
            || DATA_ADDITIONS.contains(&name)
            || UNINSTALL_ADDITIONS.contains(&name)
            || OPEN_PLACE_ADDITIONS.contains(&name)
            || PROJECT_ADDITIONS.contains(&name)
            || DEVICE_ADDITIONS.contains(&name)
            || PHONE_ADDITIONS.contains(&name)
            || PHONE_LINK_ADDITIONS.contains(&name)
            || PHONE_SESSION.contains(&name)
            || PHONE_FILES.contains(&name)
            || PHONE_OWN.contains(&name)
            || PHONE_ACCOUNT.contains(&name)
            || PHONE_LOCK.contains(&name)
            || PHONE_PTY.contains(&name)
            || LINK_ADDITIONS.contains(&name)
            || SCREEN_USE_ADDITIONS.contains(&name)
            || INSOMNIA_ADDITIONS.contains(&name)
            || MEMORY_IMPORT_ADDITIONS.contains(&name)
            || TEMPORARY_ADDITIONS.contains(&name)
            || ACCOUNT_ADDITIONS.contains(&name)
            || RUNTIME_ADDITIONS.contains(&name)
            || HISTORY_ADDITIONS.contains(&name)
            || SECRET_SHOW_ADDITIONS.contains(&name)
            || SHOWN_ADDITIONS.contains(&name)
            || GIVEN_ADDITIONS.contains(&name)
            || UNDO_ADDITIONS.contains(&name)
    };
    for role in Role::ALL {
        let ours: Vec<String> = METHODS
            .iter()
            .filter(|m| m.roles.contains(&role) && !added(m.name))
            .map(|m| m.name.to_owned())
            .collect();
        assert_eq!(
            ours,
            names(&table["roles"][role.as_str()]),
            "{}",
            role.as_str()
        );
    }
    assert_eq!(table["roles"].as_object().unwrap().len(), Role::ALL.len());
    // GATE-612 and the audit's A7 (the named differences): the owner's words and answers, and the calls that act with
    // his authority, are app_only here, cli in Python's table
    let app_only: Vec<String> = METHODS
        .iter()
        .filter(|m| {
            m.app_only
                && !added(m.name)
                && !OWNER_APP_ONLY.contains(&m.name)
                && !OWNER_AUTHORITY_APP_ONLY.contains(&m.name)
        })
        .map(|m| m.name.to_owned())
        .collect();
    assert_eq!(app_only, names(&table["app_only"]));
    for name in OWNER_APP_ONLY.iter().chain(&OWNER_AUTHORITY_APP_ONLY) {
        let name = *name;
        assert!(
            METHODS.iter().any(|m| m.name == name && m.app_only),
            "{name}"
        );
        assert!(
            !names(&table["app_only"]).contains(&name.to_string()),
            "{name}"
        );
        assert!(
            names(&table["roles"]["cli"]).contains(&name.to_string()),
            "{name}"
        );
    }
    // the stage-2 additions: each in the table once, FERB.app's own, for the app's role only (stage 3 adds the phone's)
    for name in STAGE2_ADDITIONS
        .iter()
        .chain(&IDENTIFIER_ADDITIONS)
        .chain(&DATA_ADDITIONS)
        .chain(&UNINSTALL_ADDITIONS)
        .chain(&OPEN_PLACE_ADDITIONS)
        .chain(&PROJECT_ADDITIONS)
        .chain(&DEVICE_ADDITIONS)
        .chain(&PHONE_ADDITIONS)
        .chain(&PHONE_LINK_ADDITIONS)
        .chain(&SCREEN_USE_ADDITIONS)
        .chain(&INSOMNIA_ADDITIONS)
        .chain(&TEMPORARY_ADDITIONS)
        .chain(&ACCOUNT_ADDITIONS)
        .chain(&RUNTIME_ADDITIONS)
        .chain(&HISTORY_ADDITIONS)
        .chain(&SECRET_SHOW_ADDITIONS)
        .chain(&SHOWN_ADDITIONS)
        .chain(&GIVEN_ADDITIONS)
        .chain(&UNDO_ADDITIONS)
    {
        let name = *name;
        let rows: Vec<_> = METHODS.iter().filter(|m| m.name == name).collect();
        assert_eq!(rows.len(), 1, "{name}");
        assert_eq!(rows[0].roles, &[Role::Cli], "{name}");
        assert!(rows[0].app_only, "{name}");
        assert!(
            !names(&table["roles"]["cli"]).contains(&name.to_string()),
            "{name} is not Python's"
        );
    }
    // stage 3 (T-1202): a phone session's own calls belong to no role; the link helper's to its own role only
    for name in PHONE_SESSION
        .iter()
        .chain(&PHONE_FILES)
        .chain(&PHONE_OWN)
        .chain(&PHONE_ACCOUNT)
        .chain(&PHONE_LOCK)
        // HAND-730: the phone's terminal sessions, never a local program's (FERB's AI never reaches them)
        .chain(&PHONE_PTY)
    {
        let row = METHODS.iter().find(|m| m.name == *name).unwrap();
        assert!(row.roles.is_empty() && !row.app_only, "{name}");
    }
    for name in LINK_ADDITIONS {
        let row = METHODS.iter().find(|m| m.name == name).unwrap();
        assert_eq!(row.roles, &[Role::Link], "{name}");
        assert!(!row.app_only, "{name}");
    }
    // the numbers the port was told to expect, and the six of stage 2 (then 8: insomnia mode, T-1274; the last 3:
    // the owner's word on an imported memory and what the Memory page shows of it, MEM-442, not FERB.app's alone;
    // then 4 with his two switches, MEM-459; then 6: the review of an import and its answers, MEM-460; the last 2:
    // the temporary chat, ORCH-699; the last 3: FERB.app's sign-in to the owner's FERB account, APP-1138; then 8:
    // the review answered at once and the day's first open, MEM-486, MEM-488; and 5 more FERB.app's alone: the calls that
    // act with the owner's authority, the security audit's A7; and 1: the owner started typing, RUN-497; and 1: the
    // owner's own look at a saved secret, GATE-634; and 1: a phone's fix opening a place on the Mac, APP-1165; and 2:
    // History's search and the sites' icons, APP-1182, APP-1183; and 2: a picture FERB showed and a pasted address's
    // page, ORCH-821, APP-1198)
    let count = |role| METHODS.iter().filter(|m| m.roles.contains(&role)).count();
    assert_eq!(
        (
            count(Role::Cli),
            count(Role::McpShim),
            count(Role::NativeHost),
            METHODS.iter().filter(|m| m.app_only).count()
        ),
        (
            // and 3: a result's Undo, Put it back and their state (DMN-627); and 1: Keep on a shown picture (ORCH-832)
            106 + 6 + 2 + 7 + 1 + 2 + 1 + 5 + 7 + 1 + 2 + 8 + 8 + 2 + 3 + 1 + 1 + 1 + 2 + 2 + 3 + 1,
            3,
            0,
            20 + 6
                + 2
                + 7
                + 4
                + 1
                + 2
                + 1
                + 5
                + 7
                + 1
                + 2
                + 8
                + 2
                + 3
                + 5
                + 1
                + 1
                + 1
                + 2
                + 2
                + 3
                + 1
        )
    );
    let mut sorted: Vec<&str> = METHODS.iter().map(|m| m.name).collect();
    sorted.sort();
    assert_eq!(sorted, METHODS.iter().map(|m| m.name).collect::<Vec<_>>());
}

// decision: DMN-510
// decision: DMN-403
#[test]
fn the_constants_are_python_s() {
    let table = fixture("table.json");
    assert_eq!(table["max_message"], wire::MAX_MESSAGE);
    let codes: BTreeMap<&str, i64> = BTreeMap::from([
        ("PARSE_ERROR", wire::PARSE_ERROR),
        ("INVALID_REQUEST", wire::INVALID_REQUEST),
        ("METHOD_NOT_FOUND", wire::METHOD_NOT_FOUND),
        ("INTERNAL", wire::INTERNAL),
        ("UNAUTHORIZED", wire::UNAUTHORIZED),
        ("TOO_LARGE", wire::TOO_LARGE),
        ("UNSUPPORTED", wire::UNSUPPORTED),
        ("FAILED", wire::FAILED),
        ("APP_ONLY_REFUSED", wire::APP_ONLY_REFUSED),
    ]);
    assert_eq!(serde_json::to_value(&codes).unwrap(), table["codes"]);
    assert_eq!(table["client_wait_s"], server::CLIENT_WAIT_S);
    let waits: BTreeMap<&str, f64> = server::LONG_WAITS.iter().copied().collect();
    assert_eq!(waits.len(), server::LONG_WAITS.len());
    assert_eq!(serde_json::to_value(&waits).unwrap(), table["long_waits"]);
    assert_eq!(server::CANCEL_WHEN_LEFT, names(&table["cancel_when_left"]));
    assert_eq!(
        server::ANSWERED_WHILE_STARTING,
        names(&table["answered_while_starting"])
    );
    assert_eq!(
        table["journal_kinds"]["INTERNAL_ERROR"],
        server::INTERNAL_ERROR
    );
    assert_eq!(table["journal_kinds"]["SLOW_CALL"], server::SLOW_CALL);
    assert_eq!(
        table["dev_requirement"],
        ferb_rpc::app_peer::DEV_REQUIREMENT
    );
    assert_eq!(table["app_id"], ferb_rpc::app_peer::APP_ID);
}

async fn play(scenario: &Value) {
    let name = scenario["name"].as_str().unwrap();
    let options = &scenario["server"];
    let flag = |key: &str| options[key].as_bool().unwrap_or(false);
    let dir = tempfile::tempdir().unwrap();
    let (mut server, clock) = new_server(dir.path());
    if flag("owner_uid_other") {
        let tokens = RunTokens::new(clock.clone());
        server = Server::with_owner_uid(
            server.path().to_owned(),
            tokens.into(),
            peer::current_uid() + 1,
        );
        common::register_stubs(&server);
    }
    if flag("native") {
        with_native(&server);
    }
    // A7 (the named difference): a recorded cli call of a method now FERB.app's alone (`ps.attach` in "a stream that
    // fails") was answered by Python without the check; the scenario records what the method answers, so its caller is
    // FERB.app here
    let sends_owner_call = scenario["steps"].as_array().unwrap().iter().any(|step| {
        step.get("send")
            .and_then(Value::as_str)
            .is_some_and(|text| {
                ferb_rpc::auth::OWNER_AUTHORITY_APP_ONLY
                    .iter()
                    .any(|m| text.contains(&format!("\"{m}\"")))
            })
    });
    if flag("is_app") || sends_owner_call {
        server.set_is_app(|_| true);
    }
    if flag("starting") {
        server.set_starting();
    }
    let token = match options.get("token") {
        Some(t) => {
            let spec = GrantSpec::new(Identity::Owner, t["ttl_s"].as_f64().unwrap());
            server.tokens().issue(
                t["task_id"].as_str().unwrap(),
                t["worker_id"].as_str().unwrap(),
                spec,
            )
        }
        None => String::new(),
    };
    server.start().await.unwrap();
    let mut client = Raw::connect(server.path()).await;
    for (at, step) in scenario["steps"].as_array().unwrap().iter().enumerate() {
        let here = format!("{name:?}, step {at}");
        if let Some(text) = step.get("send") {
            client
                .send(text.as_str().unwrap().replace("$TOKEN", &token).as_bytes())
                .await
                .expect(&here);
        } else if let Some(hex) = step.get("send_hex") {
            let hex = hex.as_str().unwrap();
            let bytes: Vec<u8> = (0..hex.len())
                .step_by(2)
                .map(|i| u8::from_str_radix(&hex[i..i + 2], 16).unwrap())
                .collect();
            client.send(&bytes).await.expect(&here);
        } else if let Some(padded) = step.get("send_padded") {
            let (prefix, suffix) = (
                padded["prefix"].as_str().unwrap(),
                padded["suffix"].as_str().unwrap(),
            );
            let fill =
                padded["content_len"].as_u64().unwrap() as usize - prefix.len() - suffix.len();
            // the server may stop reading a message over the cap before all of it is written
            let _ = client
                .send(format!("{prefix}{}{suffix}\n", "a".repeat(fill)).as_bytes())
                .await;
        } else if let Some(expected) = step.get("recv") {
            let line = client.line().await;
            assert_eq!(
                String::from_utf8_lossy(&line),
                expected.as_str().unwrap(),
                "{here}"
            );
        } else if step.get("eof").is_some() {
            assert!(
                client.at_end().await,
                "{here}: the connection should have ended"
            );
        } else if let Some(ms) = step.get("silent_ms") {
            assert!(
                client
                    .silent(Duration::from_millis(ms.as_u64().unwrap()))
                    .await,
                "{here}: an answer came"
            );
        } else {
            match step["op"].as_str().unwrap() {
                "revoke_all" => drop(server.tokens().revoke_all()),
                "revoke_tree" => drop(server.tokens().revoke_tree(step["tree"].as_str().unwrap())),
                "advance" => clock.advance(step["seconds"].as_f64().unwrap()),
                "set_ready" => server.set_ready(),
                "shut_wr" => {
                    use tokio::io::AsyncWriteExt;
                    client.writer.shutdown().await.expect(&here);
                }
                "close" => server.close().await,
                other => panic!("{here}: unknown op {other}"),
            }
        }
    }
    drop(client);
    server.close().await;
    assert!(
        !server.path().exists(),
        "{name:?}: close removes the socket"
    );
}

// decision: DMN-23
// decision: DMN-402
// decision: DMN-510
// decision: HAND-406
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn every_recorded_scenario_gets_python_s_bytes() {
    let frames = fixture("frames.json");
    assert_eq!(frames["stub_extension_id"], common::EXTENSION);
    let scenarios = frames["scenarios"].as_array().unwrap();
    assert!(scenarios.len() >= 40, "the fixture looks cut short");
    for scenario in scenarios {
        play(scenario).await;
    }
}
