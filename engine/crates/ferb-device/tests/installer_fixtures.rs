//! Replays engine/fixtures/device/installer.json: every tests/test_install.py scenario, step by step, with the same
//! commands in the same order, the same answers, the same files changed and the same results and errors.
// decision: DMN-513, DMN-514, DMN-515, DMN-516, DMN-517, DMN-536, DMN-589, DMN-590, DMN-18, DMN-19, DMN-20, DMN-14

mod support;

use std::path::{Path, PathBuf};

use ferb_device::install::{CodexPin, InstallError, Installer, Programs, RustPrograms, Sources};
use serde_json::{json, Value};
use support::*;

fn s(v: &Value) -> String {
    subst(v.as_str().expect("a string"))
}

fn opt_path(v: &Value) -> Option<PathBuf> {
    v.as_str().map(PathBuf::from)
}

struct World {
    script: Shared,
    clock: Stepped,
    root: PathBuf,
    user_home: PathBuf,
    codex: CodexPin,
}

impl World {
    fn installer(&self, cfg: &Value) -> Installer {
        let mut inst = Installer::new(
            PathBuf::from(s(&cfg["home"])),
            PathBuf::from(s(&cfg["launch_agents"])),
            Box::new(ScriptRunner(self.script.clone(), "cmd")),
            Box::new(self.clock.clone()),
            self.user_home.clone(),
            self.codex.clone(),
            Sources {
                repo_root: self.root.join("src/repo"),
                helper_source: PathBuf::from("$REPO/ferb/identity/secret_helper.swift"),
                extension: self.root.join("src/extension"),
            },
        );
        inst.label = s(&cfg["label"]);
        inst.uid = UID;
        inst.native_hosts_dirs = cfg["native_hosts_dirs"]
            .as_array()
            .unwrap()
            .iter()
            .map(|d| PathBuf::from(s(d)))
            .collect();
        inst.extension_ids = cfg["extension_ids"]
            .as_array()
            .unwrap()
            .iter()
            .map(s)
            .collect();
        inst.bundle = opt_path(&cfg["bundle"]);
        inst.cli_dir = opt_path(&cfg["cli_dir"]);
        inst.app_service = cfg["app_service"].as_bool();
        if cfg["fetch_model"] == "ok" {
            self.set_fetch(&mut inst, false);
        }
        inst
    }

    fn set_fetch(&self, inst: &mut Installer, fail: bool) {
        let script = self.script.clone();
        inst.fetch_model = Some(Box::new(move |root: &Path| {
            let ev = script
                .borrow_mut()
                .next("fetch", &root.display().to_string());
            assert_eq!(ev["root"], json!(root.to_string_lossy()));
            if fail {
                Err(("OSError".into(), "network unreachable".into()))
            } else {
                Ok(())
            }
        }));
    }
}

fn path_json(p: Option<PathBuf>) -> Value {
    p.map(|p| json!(p.to_string_lossy())).unwrap_or(Value::Null)
}

fn err_json(e: &InstallError) -> Value {
    json!({"type": e.type_name(), "message": e.to_string()})
}

/// One step: the operation on the installer, its answer as Python's `jsonable` writes it.
fn run_op(
    world: &World,
    inst: &mut Option<Installer>,
    op: &str,
    args: &Value,
) -> Result<Value, InstallError> {
    if op == "configure" {
        *inst = Some(world.installer(args));
        return Ok(Value::Null);
    }
    let i = inst.as_mut().expect("configured");
    let work = |fail: bool, script: Shared| {
        move || -> Result<(), InstallError> {
            script.borrow_mut().next("work", "while_stopped work");
            if fail {
                Err(InstallError::Other {
                    type_name: "RuntimeError".into(),
                    message: "disk I/O error".into(),
                })
            } else {
                Ok(())
            }
        }
    };
    Ok(match op {
        "install" => {
            let update_only = args["update_only"].as_bool().unwrap();
            match args["work"].as_str() {
                Some(w) => {
                    let mut f = work(w == "fail", world.script.clone());
                    i.install(update_only, Some(&mut f))?
                }
                None => i.install(update_only, None)?,
            }
            Value::Null
        }
        "while_stopped" => {
            let mut f = work(args["work"] == "fail", world.script.clone());
            i.while_stopped(&mut f)?;
            Value::Null
        }
        "set_fetch_model" => {
            world.set_fetch(i, args["fetch_model"] == "fail");
            Value::Null
        }
        "set_app_service" => {
            i.app_service = args["app_service"].as_bool();
            Value::Null
        }
        "uninstall" => json!(i.uninstall(args["purge"].as_bool().unwrap())?),
        "restore_definition" => json!(i.restore_definition()?),
        "restart" => {
            i.restart()?;
            Value::Null
        }
        "load" => {
            i.load()?;
            Value::Null
        }
        "unload" => {
            i.unload()?;
            Value::Null
        }
        "exiting" => json!(i.exiting()),
        "disabled" => json!(i.disabled()),
        "running" => json!(i.running()?),
        "in_app" => json!(i.in_app()),
        "installed" => json!(i.installed()),
        "active_program" => json!(i.active_program()),
        "recorded" => Value::Object(i.recorded()),
        "plist_bytes" => json!({"hex": hex::encode(i.plist_bytes()?)}),
        "daemon_command" => json!(i.daemon_command()),
        "python_command" => json!(i.python_command()),
        "grant_target" => path_json(i.grant_target()),
        "granted_binary" => path_json(i.granted_binary()),
        "cli_status" => json!(i.cli_status()),
        "definition_current" => json!(i.definition_current()?),
        "signer" => json!(i.signer()),
        "own_requirement" => json!(i.own_requirement()?),
        "install_secret_helper" => {
            i.install_secret_helper()?;
            Value::Null
        }
        "ensure_codex" => {
            i.ensure_codex()?;
            Value::Null
        }
        "write_native_host" => {
            json!(i
                .write_native_host()?
                .iter()
                .map(|p| p.to_string_lossy().into_owned())
                .collect::<Vec<_>>())
        }
        "link_cli" => {
            i.link_cli()?;
            Value::Null
        }
        "check_purge_target" => {
            i.check_purge_target()?;
            Value::Null
        }
        "granted" => Value::Null,
        other => panic!("unknown op {other}"),
    })
}

fn subst_value(v: &Value) -> Value {
    match v {
        Value::String(t) => json!(subst(t)),
        Value::Array(a) => Value::Array(a.iter().map(subst_value).collect()),
        Value::Object(m) => {
            Value::Object(m.iter().map(|(k, x)| (k.clone(), subst_value(x))).collect())
        }
        other => other.clone(),
    }
}

// decision: APP-1161
/// APP-1161 (owner, 2026-12-03; a named difference from Python): FERB.app's Advanced settings are under Settings → About
/// now, so a checkout that finds FERB.app's service registered says to turn it off in Settings → About → Advanced →
/// Uninstall FERB…, where Python said Settings → Advanced → Uninstall FERB…. Every other byte is compared as recorded.
fn advanced_moved(fx: Value) -> Value {
    let text = fx.to_string().replace(
        "(Settings → Advanced → Uninstall FERB…)",
        "(Settings → About → Advanced → Uninstall FERB…)",
    );
    serde_json::from_str(&text).unwrap()
}

#[test]
fn every_installer_scenario_matches_python() {
    let fx = advanced_moved(fixture("installer.json"));
    let codex = CodexPin {
        version: fx["constants"]["codex_version"].as_str().unwrap().into(),
        native_bin: PathBuf::from(fx["constants"]["native_bin"].as_str().unwrap()),
    };
    let mut steps = 0;
    let mut events = 0;
    for sc in fx["scenarios"].as_array().unwrap() {
        let name = sc["name"].as_str().unwrap();
        let root = PathBuf::from(sc["root"].as_str().unwrap());
        materialize(&root, &sc["initial"]);
        let world = World {
            script: Shared::default(),
            clock: Stepped::default(),
            root: root.clone(),
            user_home: PathBuf::from(sc["user_home"].as_str().unwrap()),
            codex: codex.clone(),
        };
        world.script.borrow_mut().root = root.clone();
        let mut inst: Option<Installer> = None;
        for (n, step) in sc["steps"].as_array().unwrap().iter().enumerate() {
            let op = step["op"].as_str().unwrap();
            let context = format!("{name} step {n} ({op})");
            apply(&root, &step["edits"], &[]);
            {
                let mut sc = world.script.borrow_mut();
                sc.events = step["events"].as_array().unwrap().iter().cloned().collect();
                sc.context = context.clone();
            }
            let before = snap(&root);
            let got = run_op(&world, &mut inst, op, &step["args"]);
            match (&got, step.get("error")) {
                (Ok(v), None) => assert_eq!(*v, subst_value(&step["result"]), "{context}: result"),
                (Err(e), Some(want)) => {
                    assert_eq!(err_json(e), subst_value(want), "{context}: error")
                }
                (Ok(v), Some(want)) => panic!("{context}: Python raised {want}, Rust answered {v}"),
                (Err(e), None) => panic!(
                    "{context}: Rust raised {e} ({}), Python answered {}",
                    e.type_name(),
                    step["result"]
                ),
            }
            let left = world.script.borrow().events.len();
            assert_eq!(
                left,
                0,
                "{context}: Rust made {left} fewer calls than Python: {:?}",
                world.script.borrow().events
            );
            if let (Some(notes), Some(i)) = (step.get("notes"), inst.as_ref()) {
                if op != "configure" {
                    assert_eq!(json!(i.notes), subst_value(notes), "{context}: notes");
                }
            }
            assert_eq!(
                *world.clock.0.borrow(),
                step["clock"].as_f64().unwrap(),
                "{context}: clock"
            );
            let after = snap(&root);
            // DMN-623 (T-1355; a named difference from Python): FERB's copy of what it last wrote to config.toml
            let mut made = changes(&before, &after);
            made.retain(|k, _| !k.ends_with(ferb_core::config::WRITTEN_FILE));
            assert_eq!(made, expected_changes(&step["changes"]), "{context}: files");
            steps += 1;
            events += step["events"].as_array().unwrap().len();
        }
        let _ = std::fs::remove_dir_all(&root);
    }
    assert_eq!((steps, events), (210, 1594));
}

#[test]
fn the_rust_build_differs_only_in_the_programs_it_names() {
    // decision: DMN-14
    let dir = tempfile::tempdir().unwrap();
    let home = dir.path().join(".ferb");
    let bundle = dir.path().join("FERB.app");
    let make = |programs: Programs| {
        let mut i = Installer::new(
            home.clone(),
            dir.path().join("LaunchAgents"),
            Box::new(ferb_device::install::SystemRunner),
            Box::new(Stepped::default()),
            dir.path().to_path_buf(),
            CodexPin {
                version: "0".into(),
                native_bin: "x".into(),
            },
            Sources {
                repo_root: "/r".into(),
                helper_source: "/h".into(),
                extension: "/e".into(),
            },
        );
        i.programs = programs;
        i
    };
    let rust = Programs::Rust(ferb_device::install::RustPrograms {
        bundle_daemon: "Contents/Helpers/FERB.app/Contents/MacOS/FERB".into(),
        bundle_native_host: "Contents/Helpers/ferb-native-host".into(),
        checkout_daemon: "/build/ferbd".into(),
        checkout_native_host: "/build/ferb-native-host".into(),
        daemon_args: vec![],
    });
    let py = make(Programs::Python);
    let rs = make(rust.clone());
    let (mut a, mut b) = (py.plist().unwrap(), rs.plist().unwrap());
    assert_eq!(
        b.remove("ProgramArguments").unwrap(),
        ferb_device::plistlib::Value::strings(["/build/ferbd"])
    );
    a.remove("ProgramArguments");
    assert_eq!(a, b);
    assert_eq!(rs.native_host_exec(), "/build/ferb-native-host");
    assert!(py
        .native_host_exec()
        .ends_with(" -P -m ferb.native_host.main"));
    // FERB.app: the nested app's executable, run with no arguments
    std::fs::create_dir_all(bundle.join("Contents")).unwrap();
    let info = ferb_device::plistlib::dumps(&ferb_device::plistlib::Value::Dict(
        [(
            "CFBundleVersion".to_string(),
            ferb_device::plistlib::Value::string("7"),
        )]
        .into_iter()
        .collect(),
    ))
    .unwrap();
    std::fs::write(bundle.join("Contents/Info.plist"), info).unwrap();
    let mut app = make(rust);
    app.bundle = Some(bundle.clone());
    assert_eq!(
        app.daemon_command(),
        vec![bundle
            .join("Contents/Helpers/FERB.app/Contents/MacOS/FERB")
            .to_string_lossy()
            .into_owned()]
    );
    // a checkout's Rust install isn't defined: it says so and changes nothing
    let mut checkout = make(Programs::Rust(ferb_device::install::RustPrograms {
        bundle_daemon: "d".into(),
        bundle_native_host: "n".into(),
        checkout_daemon: "/build/ferbd".into(),
        checkout_native_host: "/build/ferb-native-host".into(),
        daemon_args: vec![],
    }));
    assert!(checkout.install(false, None).is_err());
    assert!(!home.exists());
}

/// Answers every command as a Mac with nothing loaded would, records each, and makes the file a build writes. Never
/// runs anything.
struct Recording {
    seen: std::rc::Rc<std::cell::RefCell<Vec<Vec<String>>>>,
    loaded: std::rc::Rc<std::cell::RefCell<bool>>,
}

impl ferb_device::install::Runner for Recording {
    fn run(&mut self, argv: &[String]) -> ferb_device::install::Output {
        self.seen.borrow_mut().push(argv.to_vec());
        let a: Vec<&str> = argv.iter().map(String::as_str).collect();
        let ok = |stdout: &str| ferb_device::install::Output {
            code: 0,
            stdout: stdout.into(),
            stderr: String::new(),
        };
        match a.as_slice() {
            ["launchctl", "print", ..] if !*self.loaded.borrow() => ferb_device::install::Output {
                code: 113,
                stdout: String::new(),
                stderr: "Could not find service".into(),
            },
            ["launchctl", "bootstrap", ..] => {
                *self.loaded.borrow_mut() = true;
                ok("")
            }
            ["launchctl", "bootout", ..] => {
                *self.loaded.borrow_mut() = false;
                ok("")
            }
            ["xcrun", "swiftc", "-O", "-o", out, ..] => {
                std::fs::write(out, b"invented helper").unwrap();
                ok("")
            }
            ["/usr/bin/codesign", "-d", "-r-", ..] => ok(
                "designated => identifier \"com.ferb.secrets\" and certificate leaf = H\"0123456789abcdef0123456789abcdef01234567\"",
            ),
            _ => ok(""),
        }
    }
}

#[test]
fn a_checkout_installs_the_rust_programs_it_built() {
    // decision: DMN-14
    let dir = tempfile::tempdir().unwrap();
    let home = dir.path().join(".ferb");
    let built = dir.path().join("target/release");
    std::fs::create_dir_all(&built).unwrap();
    std::fs::create_dir_all(dir.path().join("extension")).unwrap();
    std::fs::write(
        dir.path().join("extension/manifest.json"),
        r#"{"name": "FERB", "version": "0.0.1"}"#,
    )
    .unwrap();
    std::fs::write(dir.path().join("extension/background.js"), "// invented\n").unwrap();
    let seen = std::rc::Rc::new(std::cell::RefCell::new(Vec::new()));
    let make = || {
        let mut i = Installer::new(
            home.clone(),
            dir.path().join("LaunchAgents"),
            Box::new(Recording {
                seen: seen.clone(),
                loaded: Default::default(),
            }),
            Box::new(Stepped::default()),
            dir.path().to_path_buf(),
            CodexPin {
                version: "0".into(),
                native_bin: "x".into(),
            },
            Sources {
                repo_root: dir.path().to_path_buf(),
                helper_source: dir.path().join("secret_helper.swift"),
                extension: dir.path().join("extension"),
            },
        );
        i.uid = UID;
        i.native_hosts_dirs = vec![dir.path().join("NativeMessagingHosts")];
        i.programs = Programs::Rust(RustPrograms::ferbd(&built));
        i
    };
    // not built yet: refused before anything changes
    assert!(make().install(false, None).is_err());
    assert!(!home.exists() && seen.borrow().is_empty());
    for bin in ["ferbd", "ferb-native-host"] {
        std::fs::write(built.join(bin), b"#!/bin/sh\n").unwrap();
    }
    // no role uses Codex: nothing is fetched for it
    std::fs::create_dir_all(&home).unwrap();
    std::fs::write(
        home.join("config.toml"),
        "[runtimes]\norchestrator = \"claude\"\nworker = \"claude\"\n",
    )
    .unwrap();
    {
        use std::os::unix::fs::PermissionsExt;
        std::fs::set_permissions(&home, std::fs::Permissions::from_mode(0o700)).unwrap();
        std::fs::set_permissions(
            home.join("config.toml"),
            std::fs::Permissions::from_mode(0o600),
        )
        .unwrap();
    }
    let mut i = make();
    i.install(false, None).unwrap();
    let plist = i.plist().unwrap();
    assert_eq!(
        plist["ProgramArguments"],
        ferb_device::plistlib::Value::strings([
            built.join("ferbd").to_string_lossy().into_owned(),
            "daemon".to_string()
        ])
    );
    let written = std::fs::read(i.plist_path()).unwrap();
    assert_eq!(
        written,
        i.plist_bytes().unwrap(),
        "the LaunchAgent as it is defined"
    );
    assert_eq!(
        i.native_host_exec(),
        built.join("ferb-native-host").to_string_lossy()
    );
    assert!(
        home.join("bin/ferb-secrets").is_file(),
        "the helper built from the checkout"
    );
    let cmds: Vec<String> = seen.borrow().iter().map(|a| a.join(" ")).collect();
    assert!(cmds.iter().any(|c| c.starts_with("xcrun swiftc")));
    assert!(cmds
        .iter()
        .any(|c| c.starts_with("launchctl bootstrap gui/4321 ")));
    assert!(
        !cmds
            .iter()
            .any(|c| c.starts_with("uv ") || c.contains("python")),
        "no venv is staged for the Rust build: {cmds:?}"
    );
    // an update of a loaded service: unloaded, then loaded again
    seen.borrow_mut().clear();
    let mut again = make();
    let mut work_ran = false;
    let mut work = || -> Result<(), ferb_device::install::InstallError> {
        work_ran = true;
        Ok(())
    };
    again.install(true, Some(&mut work)).unwrap();
    assert!(work_ran);
}

/// The Mac a Rust FERB.app is installed on, as the runner answers: launchd (FERB's label loaded from the LaunchAgent
/// an older build left, until it is booted out), the process that ran it gone at once, and FERB.app signed with a
/// Developer ID whose seal pins the secrets helper by its code hash. Records every command; never runs anything.
struct RustApp {
    seen: std::rc::Rc<std::cell::RefCell<Vec<Vec<String>>>>,
    loaded_from: std::rc::Rc<std::cell::RefCell<Option<String>>>,
    kickstart: i32,
}

const HELPER_CDHASH: &str = "00112233445566778899aabbccddeeff00112233";

impl ferb_device::install::Runner for RustApp {
    fn run(&mut self, argv: &[String]) -> ferb_device::install::Output {
        self.seen.borrow_mut().push(argv.to_vec());
        let a: Vec<&str> = argv.iter().map(String::as_str).collect();
        let out = |code: i32, stdout: &str, stderr: &str| ferb_device::install::Output {
            code,
            stdout: stdout.into(),
            stderr: stderr.into(),
        };
        match a.as_slice() {
            ["launchctl", "print", ..] => match self.loaded_from.borrow().as_ref() {
                Some(path) => out(0, &format!("\tpath = {path}\n\tpid = 4242\n"), ""),
                None => out(113, "", "Could not find service"),
            },
            ["launchctl", "bootout", ..] => {
                *self.loaded_from.borrow_mut() = None;
                out(0, "", "")
            }
            ["launchctl", "kickstart", ..] => out(self.kickstart, "", "Could not find service"),
            ["/bin/kill", "-0", ..] => out(1, "", "No such process"),
            ["/usr/bin/codesign", "-dv", "--verbose=4", ..] => {
                out(0, "", &format!("CDHash={HELPER_CDHASH}\n"))
            }
            ["/usr/bin/codesign", "-d", "-r-", ..] => out(
                0,
                &format!("designated => cdhash H\"{HELPER_CDHASH}\"\n"),
                "",
            ),
            ["/usr/bin/codesign", "-dv", _] => out(0, "", "TeamIdentifier=TEAM123456\n"),
            _ => out(0, "", ""),
        }
    }
}

#[test]
fn a_rust_ferb_app_install_never_writes_or_loads_the_launch_agent() {
    // decision: DMN-593, DMN-594
    use std::os::unix::fs::PermissionsExt;
    let dir = tempfile::tempdir().unwrap();
    let home = dir.path().join(".ferb");
    let agents = dir.path().join("LaunchAgents");
    let app = dir.path().join("Applications/FERB.app");
    for part in [
        ferb_device::install::BUNDLE_AGENT,
        ferb_device::install::BUNDLE_RUST_NATIVE_HOST,
        ferb_device::install::BUNDLE_SECRET_HELPER,
    ] {
        let p = app.join(part);
        std::fs::create_dir_all(p.parent().unwrap()).unwrap();
        std::fs::write(&p, b"invented program").unwrap();
    }
    std::fs::write(
        app.join("Contents/Info.plist"),
        "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<plist version=\"1.0\"><dict>\
         <key>CFBundleVersion</key><string>202611140000</string></dict></plist>\n",
    )
    .unwrap();
    std::fs::create_dir_all(app.join("Contents/_CodeSignature")).unwrap();
    std::fs::write(
        app.join("Contents/_CodeSignature/CodeResources"),
        "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<plist version=\"1.0\"><dict><key>files2</key><dict>\
         <key>Helpers/ferb-secrets</key><dict><key>cdhash</key><data>ABEiM0RVZneImaq7zN3u/wARIjM=</data>\
         </dict></dict></dict></plist>\n",
    )
    .unwrap();
    std::fs::create_dir_all(dir.path().join("extension")).unwrap();
    std::fs::write(
        dir.path().join("extension/manifest.json"),
        r#"{"name": "FERB", "version": "0.0.1"}"#,
    )
    .unwrap();
    std::fs::write(dir.path().join("extension/background.js"), "// invented\n").unwrap();
    // no role uses Codex: nothing is linked for it
    std::fs::create_dir_all(&home).unwrap();
    std::fs::write(
        home.join("config.toml"),
        "[runtimes]\norchestrator = \"claude\"\nworker = \"claude\"\n",
    )
    .unwrap();
    std::fs::set_permissions(&home, std::fs::Permissions::from_mode(0o700)).unwrap();
    std::fs::set_permissions(
        home.join("config.toml"),
        std::fs::Permissions::from_mode(0o600),
    )
    .unwrap();
    // the LaunchAgent an older build left, loaded under FERB's label
    std::fs::create_dir_all(&agents).unwrap();
    let plist = agents.join("com.ferb.daemon.plist");
    std::fs::write(
        &plist,
        "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<plist version=\"1.0\"><dict>\
         <key>Label</key><string>com.ferb.daemon</string></dict></plist>\n",
    )
    .unwrap();
    let seen = std::rc::Rc::new(std::cell::RefCell::new(Vec::new()));
    let loaded_from = std::rc::Rc::new(std::cell::RefCell::new(Some(
        plist.to_string_lossy().into_owned(),
    )));
    let make = |kickstart: i32| {
        let mut i = Installer::new(
            home.clone(),
            agents.clone(),
            Box::new(RustApp {
                seen: seen.clone(),
                loaded_from: loaded_from.clone(),
                kickstart,
            }),
            Box::new(Stepped::default()),
            dir.path().to_path_buf(),
            CodexPin {
                version: "0".into(),
                native_bin: "x".into(),
            },
            Sources {
                repo_root: dir.path().to_path_buf(),
                helper_source: dir.path().join("secret_helper.swift"),
                extension: dir.path().join("extension"),
            },
        );
        i.uid = UID;
        i.bundle = Some(app.clone());
        i.programs = Programs::Rust(RustPrograms::ferbd(Path::new("/unused")));
        i
    };
    // `setup --service` from FERB.app, even without --app-service: FERB.app's own registration
    for flag in [Some(false), None, Some(true)] {
        let mut i = make(0);
        i.app_service = flag;
        assert!(i.in_app(), "{flag:?}");
    }
    let mut i = make(0);
    i.app_service = Some(false);
    i.install(false, None).unwrap();
    assert!(!plist.exists(), "the LaunchAgent found is retired");
    let record: Value =
        serde_json::from_str(&std::fs::read_to_string(home.join("service.json")).unwrap()).unwrap();
    assert_eq!(record["service"], "app");
    assert_eq!(record["signer"], "team:TEAM123456");
    assert!(record.get("definition").is_none(), "{record}");
    let cmds: Vec<String> = seen.borrow().iter().map(|a| a.join(" ")).collect();
    assert!(
        cmds.iter()
            .any(|c| c.starts_with("launchctl bootout gui/4321/")),
        "{cmds:?}"
    );
    assert!(
        !cmds.iter().any(|c| c.contains("bootstrap")),
        "nothing is loaded: {cmds:?}"
    );
    // an update, and a daemon start: still nothing written or loaded
    seen.borrow_mut().clear();
    let mut work_ran = false;
    let mut work = || -> Result<(), ferb_device::install::InstallError> {
        work_ran = true;
        Ok(())
    };
    make(0).install(true, Some(&mut work)).unwrap();
    assert!(work_ran);
    assert!(!make(0).restore_definition().unwrap());
    assert!(!plist.exists());
    // a restart launchd can't do is FERB.app's to repair (it registers again), never a plist loaded
    let err = make(113).restart().unwrap_err();
    assert!(err.to_string().contains("Could not find service"), "{err}");
    let cmds: Vec<String> = seen.borrow().iter().map(|a| a.join(" ")).collect();
    assert!(
        !cmds.iter().any(|c| c.contains("bootstrap")),
        "nothing is loaded: {cmds:?}"
    );
    assert!(!plist.exists() && !agents.join(".com.ferb.daemon.plist.new").exists());
}

#[test]
fn a_checkout_still_refuses_while_ferb_apps_registration_runs() {
    // decision: DMN-516, DMN-593
    let dir = tempfile::tempdir().unwrap();
    let built = dir.path().join("target/release");
    std::fs::create_dir_all(&built).unwrap();
    for bin in ["ferbd", "ferb-native-host"] {
        std::fs::write(built.join(bin), b"#!/bin/sh\n").unwrap();
    }
    let seen = std::rc::Rc::new(std::cell::RefCell::new(Vec::new()));
    let registered = "/Applications/FERB.app/Contents/Library/LaunchAgents/com.ferb.daemon.plist";
    let mut i = Installer::new(
        dir.path().join(".ferb"),
        dir.path().join("LaunchAgents"),
        Box::new(RustApp {
            seen: seen.clone(),
            loaded_from: std::rc::Rc::new(std::cell::RefCell::new(Some(registered.into()))),
            kickstart: 0,
        }),
        Box::new(Stepped::default()),
        dir.path().to_path_buf(),
        CodexPin {
            version: "0".into(),
            native_bin: "x".into(),
        },
        Sources {
            repo_root: dir.path().to_path_buf(),
            helper_source: dir.path().join("secret_helper.swift"),
            extension: dir.path().join("extension"),
        },
    );
    i.uid = UID;
    i.programs = Programs::Rust(RustPrograms::ferbd(&built));
    assert!(!i.in_app(), "a checkout keeps its LaunchAgent");
    let err = i.install(false, None).unwrap_err();
    assert!(err.to_string().contains(registered), "{err}");
    assert!(
        !dir.path().join(".ferb").exists(),
        "refused before anything changed"
    );
    assert!(!dir
        .path()
        .join("LaunchAgents/com.ferb.daemon.plist")
        .exists());
}

/// T-1003: a removal macOS refuses no longer aborts the uninstall. Each step is tried: the refused file is listed with
/// why, the other browser's manifest and FERB's data folder still go, and the Keychain items are removed
/// (`purge`). `browser_files` false (after the daemon removed them, `--skip-browser-files`): no browser folder is
/// touched at all. The old `uninstall` still raises, but only after the rest went.
// decision: DMN-598
#[test]
fn a_refused_removal_doesnt_stop_the_rest_of_the_uninstall() {
    use std::os::unix::fs::PermissionsExt;
    let dir = tempfile::tempdir().unwrap();
    let seen = std::rc::Rc::new(std::cell::RefCell::new(Vec::new()));
    let make = |home: PathBuf| {
        let mut i = Installer::new(
            home,
            dir.path().join("LaunchAgents"),
            Box::new(Recording {
                seen: seen.clone(),
                loaded: Default::default(),
            }),
            Box::new(Stepped::default()),
            dir.path().to_path_buf(),
            CodexPin {
                version: "0".into(),
                native_bin: "x".into(),
            },
            Sources {
                repo_root: dir.path().to_path_buf(),
                helper_source: dir.path().join("secret_helper.swift"),
                extension: dir.path().join("extension"),
            },
        );
        i.uid = UID;
        i.native_hosts_dirs = vec![
            dir.path().join("A/NativeMessagingHosts"),
            dir.path().join("B/NativeMessagingHosts"),
        ];
        i
    };
    let manifests: Vec<PathBuf> = ["A", "B"]
        .iter()
        .map(|b| {
            dir.path()
                .join(b)
                .join("NativeMessagingHosts")
                .join(ferb_device::install::NATIVE_HOST_MANIFEST)
        })
        .collect();
    let lay = |home: &Path| {
        std::fs::create_dir_all(home).unwrap();
        std::fs::write(home.join(ferb_device::install::MARKER), "").unwrap();
        for m in &manifests {
            std::fs::create_dir_all(m.parent().unwrap()).unwrap();
            std::fs::write(m, "{}").unwrap();
            std::fs::write(m.with_file_name("com.example.other.json"), "{}").unwrap();
        }
    };

    let home = dir.path().join("one/.ferb");
    lay(&home);
    let locked = manifests[0].parent().unwrap().to_path_buf();
    std::fs::set_permissions(&locked, std::fs::Permissions::from_mode(0o500)).unwrap();
    let done = make(home.clone()).uninstall_steps(true, true).unwrap();
    std::fs::set_permissions(&locked, std::fs::Permissions::from_mode(0o700)).unwrap();
    assert_eq!(
        done.failed,
        vec![(
            manifests[0].to_string_lossy().into_owned(),
            "[Errno 13] Permission denied".to_string()
        )]
    );
    assert!(done
        .removed
        .contains(&manifests[1].to_string_lossy().into_owned()));
    assert!(done
        .removed
        .iter()
        .any(|r| r.starts_with("Keychain items of ")));
    assert_eq!(
        done.removed.last(),
        Some(&home.to_string_lossy().into_owned())
    );
    assert!(!home.exists() && manifests[0].exists() && !manifests[1].exists());
    assert!(seen
        .borrow()
        .iter()
        .any(|a| a.iter().any(|w| w == "delete-generic-password")));
    for m in &manifests {
        assert!(
            m.with_file_name("com.example.other.json").exists(),
            "only FERB's own manifest"
        );
    }

    // after the daemon removed FERB's browser files: no browser folder is touched
    let home = dir.path().join("two/.ferb");
    lay(&home);
    let done = make(home.clone()).uninstall_steps(true, false).unwrap();
    assert!(done.failed.is_empty(), "{:?}", done.failed);
    assert!(manifests.iter().all(|m| m.exists()));
    assert!(!home.exists());

    // the Python-shaped call raises with the refused file, once everything else was tried
    let home = dir.path().join("three/.ferb");
    lay(&home);
    std::fs::set_permissions(&locked, std::fs::Permissions::from_mode(0o500)).unwrap();
    let err = make(home.clone()).uninstall(true).unwrap_err();
    std::fs::set_permissions(&locked, std::fs::Permissions::from_mode(0o700)).unwrap();
    assert!(err.to_string().contains("Permission denied"), "{err}");
    assert!(!home.exists());
}

/// launchd as FERB.app's registered service: `print` shows the daemon's pid until a `kill` stops it.
struct ServiceLaunchd {
    home: PathBuf,
    running: std::rc::Rc<std::cell::RefCell<bool>>,
    /// What the stop marker said when the kill was sent.
    marked_at_kill: std::rc::Rc<std::cell::RefCell<Option<String>>>,
}

impl ferb_device::install::Runner for ServiceLaunchd {
    fn run(&mut self, argv: &[String]) -> ferb_device::install::Output {
        let mut out = ferb_device::install::Output::default();
        match argv.get(..2).map(|a| (a[0].as_str(), a[1].as_str())) {
            Some(("launchctl", "print")) => {
                out.stdout = "gui/501/com.ferb.daemon = {\n\tstate = running\n".into();
                if *self.running.borrow() {
                    out.stdout.push_str("\tpid = 4242\n");
                }
            }
            Some(("launchctl", "kill")) => {
                *self.marked_at_kill.borrow_mut() =
                    std::fs::read_to_string(ferb_device::install::stop_marker(&self.home)).ok();
                *self.running.borrow_mut() = false;
            }
            Some(("/bin/kill", _)) => out.code = 1, // the stopped process is gone
            _ => {}
        }
        out
    }
}

// decision: DMN-618, DMN-619
#[test]
fn ferbs_own_stop_names_the_daemon_it_stops_and_the_start_clears_it() {
    let dir = tempfile::tempdir().unwrap();
    let home = dir.path().join(".ferb");
    std::fs::create_dir_all(&home).unwrap();
    let running = std::rc::Rc::new(std::cell::RefCell::new(true));
    let marked = std::rc::Rc::new(std::cell::RefCell::new(None));
    let mut i = Installer::new(
        home.clone(),
        dir.path().join("LaunchAgents"),
        Box::new(ServiceLaunchd {
            home: home.clone(),
            running: running.clone(),
            marked_at_kill: marked.clone(),
        }),
        Box::new(Stepped::default()),
        dir.path().to_path_buf(),
        CodexPin {
            version: "0".into(),
            native_bin: "x".into(),
        },
        Sources {
            repo_root: "/r".into(),
            helper_source: "/h".into(),
            extension: "/e".into(),
        },
    );
    i.uid = 501;
    i.bundle = Some(dir.path().join("FERB.app"));
    i.programs = Programs::Rust(RustPrograms::ferbd(Path::new("/build")));
    assert!(i.in_app());
    let marker = ferb_device::install::stop_marker(&home);
    let mut seen = None;
    i.while_stopped(&mut || {
        seen = std::fs::read_to_string(&marker).ok();
        Ok(())
    })
    .unwrap();
    // the SIGTERM went to the daemon the marker names: it exits 0 and launchd leaves it stopped for the work
    assert_eq!(marked.borrow().as_deref(), Some("4242"));
    assert_eq!(seen.as_deref(), Some("4242"));
    // started again: the marker is gone, so any later stop of the next daemon brings it back
    assert!(!marker.exists());

    // the daemon's side: only the pid it names stops on purpose, and reading consumes it
    ferb_device::install::mark_stop(&home, 4242).unwrap();
    assert!(!ferb_device::install::stopped_on_purpose(&home, 77));
    assert!(!marker.exists());
    ferb_device::install::mark_stop(&home, 4242).unwrap();
    assert!(ferb_device::install::stopped_on_purpose(&home, 4242));
    assert!(!ferb_device::install::stopped_on_purpose(&home, 4242));
}

// decision: DMN-619
#[test]
fn a_starting_daemon_keeps_a_marker_naming_it_and_drops_any_other() {
    let dir = tempfile::tempdir().unwrap();
    let home = dir.path();
    let marker = ferb_device::install::stop_marker(home);
    ferb_device::install::mark_stop(home, 9).unwrap();
    ferb_device::install::clear_stale_stop(home, 9);
    assert!(
        marker.exists(),
        "FERB's stop may come while this daemon is still starting"
    );
    ferb_device::install::clear_stale_stop(home, 10);
    assert!(
        !marker.exists(),
        "an earlier daemon's marker never keeps this one stopped"
    );
}

/// A2 and A6 (security audit 2026-11-29): FERB.app's Rust install with the account's own FERB home leaves nothing in
/// that home for another program to swap: the manifest names the native host inside FERB.app itself (no launcher is
/// written), and the secret helper an older FERB.app copied into the home, with its pin, is removed. A checkout, another
/// home and Python's install keep the launcher as before.
// decision: GATE-631
// decision: HAND-725
#[test]
fn ferb_app_s_install_names_its_own_native_host_and_keeps_no_helper_copy() {
    let dir = tempfile::tempdir().unwrap();
    let user = dir.path().join("user");
    let home = user.join(".ferb");
    std::fs::create_dir_all(home.join("bin")).unwrap();
    for left in ["ferb-secrets", "ferb-secrets.requirement"] {
        std::fs::write(home.join("bin").join(left), b"an older FERB.app's copy").unwrap();
    }
    let make = |home: PathBuf| {
        let mut i = Installer::new(
            home,
            dir.path().join("LaunchAgents"),
            Box::new(ferb_device::install::SystemRunner),
            Box::new(Stepped::default()),
            user.clone(),
            CodexPin {
                version: "0".into(),
                native_bin: "x".into(),
            },
            Sources {
                repo_root: "/r".into(),
                helper_source: "/h".into(),
                extension: "/e".into(),
            },
        );
        i.bundle = Some(dir.path().join("FERB.app"));
        i.programs = Programs::Rust(RustPrograms::ferbd(Path::new("/build")));
        i.native_hosts_dirs = vec![dir.path().join("NativeMessagingHosts")];
        i.extension_ids = vec!["abcdefghijklmnopabcdefghijklmnop".into()];
        i
    };
    let mut app = make(home.clone());
    let direct = dir
        .path()
        .join("FERB.app/Contents/Helpers/ferb-native-host");
    assert_eq!(app.native_host_direct(), Some(direct.clone()));
    let written = app.write_native_host().unwrap();
    let manifest: Value = serde_json::from_slice(&std::fs::read(&written[0]).unwrap()).unwrap();
    assert_eq!(manifest["path"], json!(direct.to_string_lossy()));
    assert!(
        !app.native_host_launcher().exists(),
        "no launcher in FERB's home"
    );
    app.retire_copied_helper();
    assert!(!home.join("bin/ferb-secrets").exists());
    assert!(!home.join("bin/ferb-secrets.requirement").exists());

    // another home (a second FERB beside the first): the launcher that names it, as before
    let other = make(dir.path().join("elsewhere/.ferb"));
    assert_eq!(other.native_host_direct(), None);
    let mut python = make(home.clone());
    python.programs = Programs::Python;
    assert_eq!(python.native_host_direct(), None);
    let mut checkout = make(home);
    checkout.bundle = None;
    assert_eq!(checkout.native_host_direct(), None);
}
