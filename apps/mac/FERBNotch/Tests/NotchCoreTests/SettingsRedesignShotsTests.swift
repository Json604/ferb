import AppKit
import SwiftUI
import XCTest
@testable import FERBNotch
@testable import NotchCore
import FerbKit

/// Settings in the redesign (T-1369, APP-1161: Settings as tabs) drawn off screen for the owner to compare with his lab,
/// state by state: FERB's window at the lab's size (1020 × 760) over the window glass's ink (no blur off screen), each
/// tab and page from FERB's own models fed invented replies. Written only when FERB_REDESIGN_SHOTS names a folder, as
/// `<lab screen id>--<state>.png`; the test itself checks that every state draws at the window's size.
@MainActor
final class SettingsRedesignShotsTests: XCTestCase {
    /// One window's collaborators, faked, with every reply Settings reads.
    @MainActor
    final class World {
        let rig = SetupRig()
        var rpc: ScriptedRPC { rig.rpc }
        lazy var setup: SetupModel = rig.model()
        lazy var store = FERBWindowStore(rpc: rpc, defaults: defaults)
        let defaults: UserDefaults
        var actions: FERBAppActions
        lazy var models = SettingsModels(store: store, actions: actions)
        var account: AccountSession?
        /// Settings ran FERB's check this session (the Data tab does, for the clean-up's flag); off: the page at rest.
        var checksHealth = true

        init(_ test: XCTestCase) {
            defaults = test.scratchDefaults("SettingsShots")
            actions = FERBAppActions(feedback: SoundFeedback(defaults: defaults), cursor: CursorController(makePanels: false))
            rpc.replies = Self.replies
            rig.app.notificationStatus = .granted
            rig.app.microphoneStatus = .granted
            rig.app.locationStatus = .granted
        }

        /// A QR-shaped matrix: the three finder squares and a fixed scatter between them (invented, not a code).
        static let qr: [String] = (0..<25).map { y in
            String((0..<25).map { x -> Character in
                func finder(_ fx: Int, _ fy: Int) -> Bool? {
                    let dx = x - fx, dy = y - fy
                    guard (0..<7).contains(dx), (0..<7).contains(dy) else { return nil }
                    let ring = max(abs(dx - 3), abs(dy - 3))
                    return ring == 3 || ring <= 1
                }
                if let on = finder(0, 0) ?? finder(18, 0) ?? finder(0, 18) { return on ? "1" : "0" }
                if (x < 8 && y < 8) || (x > 16 && y < 8) || (x < 8 && y > 16) { return "0" }
                return (x * 7 + y * 13 + x * y) % 5 < 2 ? "1" : "0"
            })
        }

        static let now = ISO8601DateFormatter().string(from: Date())
        static let yesterday = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-86_400))
        static let lastMonth = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-21 * 86_400))

        static func runtime(_ name: String, model: String, signedIn: Bool = true, usable: Bool = true,
                            refused: [String: Any]? = nil) -> [String: Any] {
            var row: [String: Any] = ["name": name, "usable": usable, "signed_in": signedIn, "model": model]
            if let refused { row["refused"] = refused }
            return row
        }

        static var ai: [String: Any] {
            ["roles": ["orchestrator": "codex", "worker": "codex", "checker": "codex"],
             "runtimes": [runtime("codex", model: "gpt-5.5"), runtime("claude", model: "claude-opus-5-5"),
                          runtime("anthropic", model: "claude-opus-5-5"), runtime("agy", model: "gemini-3-pro")],
             "role_details": ["orchestrator": ["runtime": "codex", "model": "", "effort": ""],
                              "worker": ["runtime": "codex", "model": "", "effort": ""],
                              "checker": ["runtime": "codex", "model": "", "effort": ""]]]
        }

        static func permissions(screen: String = "granted", fda: String = "granted", accessibility: String = "granted",
                                input: String = "granted", restartNeeded: Bool = false, fdaBlocked: String = "") -> [String: Any] {
            SetupReplies.permissions(accessibility: accessibility, screen: screen, fda: fda, fdaBlocked: fdaBlocked,
                                     setupDone: true, screenRestartNeeded: restartNeeded, input: input)
        }

        static func profile(_ folder: String, _ name: String, email: String = "", state: String = "paired",
                            connected: Bool = true, version: String = "0.19.4", tooOld: Bool = false,
                            staleKey: Bool = false, identity: Bool = false) -> [String: Any] {
            ["folder": folder, "name": name, "email": email, "state": state, "connected": connected, "version": version,
             "too_old": tooOld, "stale_key": staleKey, "ferb_identity": identity]
        }

        static var browsers: [String: Any] {
            ["browsers": [["browser": "chrome", "label": "Chrome",
                           "profiles": [profile("Default", "Personal", email: "sam@example.com"),
                                        profile("Profile 1", "Work", email: "sam@studio.example", state: "on", connected: false),
                                        profile("Profile 2", "FERB", connected: false, identity: true)]],
                          ["browser": "arc", "label": "Arc",
                           "profiles": [profile("Default", "Default", state: "on", connected: false),
                                        profile("Profile 1", "Travel", state: "not_installed", version: "")]]],
             "unsupported": [["app": "Orion", "bundle_id": "com.kagi.orion", "message": "Orion isn't supported by FERB yet"]],
             "extension_dir": "~/Library/Application Support/FERB/extension", "problem": ""]
        }

        static let replies: [String: [String: Any]] = [
            "ping": ["ok": true],
            "runtimes.status": ai,
            "runtimes.models": ["runtime": "codex", "model": "gpt-5.5", "models": ["gpt-5.5", "gpt-5.5-pro", "gpt-5.5-mini"],
                                "levels": ["gpt-5.5": ["low", "medium", "high"]], "default_efforts": ["gpt-5.5": "medium"],
                                "effort": ""],
            "setup.permissions": permissions(),
            "setup.browsers": browsers,
            "identity.find": ["current": ["address": "ferb.for.sam@example.com", "browser": "Chrome", "profile": "Profile 2",
                                          "profile_name": "FERB", "paired": true, "owner_profile": "chrome/Default"],
                              "candidates": [[String: Any]]()],
            "phone.list": ["phones": [["id": "p1", "name": "Sam’s iPhone", "app": "ios", "paired_at": lastMonth,
                                       "last_seen": now]],
                           "max": 5, "unused_days": 30,
                           "upload_folder": ["path": "/Users/sam/Downloads", "shown": "Downloads", "default": true]],
            "phone.audit": ["rows": [["at": yesterday, "phone": "p1", "method": "settings.set", "outcome": "denied"],
                                     ["at": now, "phone": "p1", "method": "chat.approve", "outcome": "ok"],
                                     ["at": now, "phone": "p1", "method": "chat.send", "outcome": "ok"]]],
            "phone.link_status": ["relay": ["state": "shared", "connected": true],
                                  "devices": [["id": "p1", "online": true, "tier": "direct"]]],
            "screen_use.status": ["active": false],
            "settings.get": ["values": ["sense.window_titles": true, "privacy.exclude_apps": ["1Password", "Messages"],
                                        "privacy.exclude_domains": ["mybank.example.com", "health.example.org"],
                                        "sense.trail_retention_days": 30, "retention.trace_days": 90,
                                        "retention.evidence_days": 7, "retention.recovery_days": 30,
                                        "retention.resource_days": 7, "retention.operational_days": 30,
                                        "memory.local_import": true, "memory.sites_import": false]],
            "notifications.categories": ["categories": ["question": true, "reminder": true, "alert": true,
                                                        "task_finished": true, "loop": false]],
            "sense.status": ["paused": false, "watchers": ["app_focus", "browser_tabs", "files"]],
            "recovery.list": ["records": [["id": "r1", "kind": "copy", "original": "/Users/sam/Documents/Budget 2026.numbers",
                                           "reason": "overwrite", "at": now, "saved_to": "~/.ferb/recovery/r1"],
                                          ["id": "r2", "kind": "trash", "original": "/Users/sam/Downloads/Invoices 2025",
                                           "reason": "", "at": yesterday, "saved_to": "~/.Trash/Invoices 2025"]],
                              "days": 30, "total": 2],
            "secrets.saved": ["entries": [["place": "shop.example.com", "name": "Household card", "kind": "card_number"],
                                          ["place": "*", "name": "Passport number", "kind": "identifier", "shown": false],
                                          ["place": "power.example.com", "name": "Energy account", "kind": "secret",
                                           "unusable": true]]],
            "projects.list": ["projects": [["folder": "/Users/sam/Code/paperclip", "shown": "~/Code/paperclip",
                                            "destinations": ["github.com/sam/paperclip"],
                                            "sources": ["github.com/upstream/paperclip"], "gh_hosts": ["github.com"]]]],
            "about.get": ["version": ["ferb": "0.28.0"],
                          "models": ["planner": "gpt-5.5 on ChatGPT", "worker": "gpt-5.5 on ChatGPT", "checker": "gpt-5.5 on ChatGPT"],
                          "account": ["email": "ferb.for.sam@example.com", "browser": "Chrome", "profile_name": "FERB",
                                      "paired": true],
                          "permissions": ["screen_recording", "accessibility", "full_disk_access", "input_monitoring", "automation",
                                          "notifications", "microphone", "location"].map { ["id": $0, "status": "granted"] },
                          "settings": [["key": "sense.trail_retention_days", "value": 30, "where": "Settings → Data"],
                                       ["key": "retention.trace_days", "value": 90, "where": "Settings → Data"]]
                              + (1...30).map { ["key": "setting.\($0)", "value": $0, "where": "Settings"] },
                          "records": [["records": "your chats with FERB, notices and day summaries", "kept": "forever",
                                       "where": "FERB's database on this Mac"],
                                      ["records": "each task's full trace (every model and tool call)",
                                       "kept": "90 days after the task ends", "where": "FERB's database on this Mac"]],
                          "health": ["database_bytes": 432_000_000, "cpu_share_last_day": 0.031, "memory_now_bytes": 184_000_000],
                          "cost": ["basis": "API-equivalent price of the model calls FERB traced", "last_7_days_usd": 1.84,
                                   "last_30_days_usd": 6.2]],
            "doctor.check": ["selftest": [["name": "Service", "ok": true], ["name": "Browser", "ok": true],
                                          ["name": "Permissions", "ok": true]],
                             "database": ["bytes": 432_000_000, "cleanup_pending": false]],
            "memory.import.status": ["paused": false],
            "data.tables": ["groups": [["id": "conversation", "title": "Conversations and memory"],
                                       ["id": "work", "title": "What FERB did"], ["id": "model_input", "title": "What FERB reads"]],
                            "tables": [["name": "turns", "group": "conversation", "rows": 1204],
                                       ["name": "memories", "group": "conversation", "rows": 312],
                                       ["name": "tasks", "group": "work", "rows": 86],
                                       ["name": "trail", "group": "work", "rows": 48210, "internal": true]]],
            "chat.status": ["running": [[String: Any]]()],
        ]

        /// Every model read once, as the pages would read them.
        func load() async {
            await setup.refreshAI()
            await setup.refreshPermissions()
            await setup.refreshBrowsers()
            await setup.refreshIdentity()
            await store.loadSettings()
            await store.loadRestore()
            await store.loadSecrets()
            await store.loadProjects()
            await store.loadAbout()
            if checksHealth { await store.checkHealth() }
            await store.loadImportStatus()
            await models.phone.load()
            await models.readNotificationsNow()
            await models.stored.loadTables()
            await account?.load()
        }

        /// FERB's background service answers nothing setup reads.
        func silent() {
            for method in ["setup.permissions", "runtimes.status", "setup.browsers", "identity.find"] {
                rpc.failures[method] = DaemonRPCError.unavailable
            }
        }

        /// The installed FERB.app's actions, every one faked.
        func packaged() {
            actions.setup = setup
            actions.replayIntro = {}
            actions.turnOff = { true }
            actions.runFerb = { arguments, line, done in
                if arguments.contains("terminal-sessions") { line(#"{"installed": false, "zshrc": "~/.zshrc"}"#) }
                done(0)
                return true
            }
            actions.loginItems = LoginItemController(appService: ShotLoginItem(on: true), launchAgent: ShotLoginItem(on: false),
                                                     defaults: defaults, available: true)
            UpdateCoordinator(rpc: rpc, defaults: defaults).notFound()       // the last check, kept
            actions.updates = UpdateCoordinator(rpc: rpc, defaults: defaults)
            let hotKeys = HotKeyCenter(defaults: defaults, registrar: FakeHotKeys())
            hotKeys.set(KeyCombo(keyCode: 3, modifiers: KeyCombo.control | KeyCombo.command))
            actions.hotKeys = hotKeys
            actions.freshConversation = { nil }
            actions.phoneLink = rpc
            actions.appVersion = "0.28.0"
            let vault = AccountTests.AccountRPC()
            vault.stored = ["account": AccountTests.grant.account.json, "tokens": AccountTests.grant.tokens.json]
            let session = AccountSession(vault: DaemonAccountVault(rpc: vault), server: AccountTests.FakeServer(),
                                         web: nil, device: AccountDevice(id: "device-0123456789ab", version: "0.28.0"))
            account = session
            actions.account = session
        }
    }

    private func world(packaged: Bool = true, _ change: (World) -> Void = { _ in }) async -> World {
        let world = World(self)
        if packaged { world.packaged() }
        change(world)
        await world.load()
        return world
    }

    /// Draws FERB's window on `place` into `<screen>--<state>.png`, with `ask` over it when given.
    private func draw(_ world: World, _ place: WindowPlace, _ screen: String, _ state: String, ask: SettingsAsk? = nil) async throws {
        let selection = FERBWindowSelection()
        selection.place = place
        let root = FERBWindowView(store: world.store, selection: selection, actions: world.actions)
            .environment(\.settingsModels, world.models)
            .overlay { if let ask { SettingsAskOverlay(ask: ask) } }
            .environment(\.forcedReduceMotion, true)
            .defaultAppStorage(world.defaults)                  // the pages' own switches read the world's settings            // a done tick drawn at once, not drawing itself in
            .frame(width: 1020, height: 760)
            .background(Tone.ink1)
            .environment(\.colorScheme, .dark)
        let view = NSHostingView(rootView: root)
        view.frame = CGRect(x: 0, y: 0, width: 1020, height: 760)
        view.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(250))              // the pages' own first reads answer
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(view.fittingSize.width, 1020, accuracy: 1, "\(screen)--\(state)")
        guard let dir = ProcessInfo.processInfo.environment["FERB_REDESIGN_SHOTS"], !dir.isEmpty else { return }
        let folder = URL(fileURLWithPath: dir, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        let name = "\(screen)--\(state.lowercased().replacingOccurrences(of: " ", with: "-")).png"
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent(name))
    }

    // decision: APP-1161
    func testInPlaceAndGeneral() async throws {
        var w = await world()
        try await draw(w, .settings(.inPlace), "re.window.inplace", "All well")
        w = await world { $0.rpc.replies["setup.permissions"] = World.permissions(screen: "denied") }
        try await draw(w, .settings(.inPlace), "re.window.inplace", "One thing wrong")
        w = await world {
            $0.rpc.replies["setup.permissions"] = World.permissions(screen: "denied")
            var ai = World.ai
            ai["runtimes"] = [World.runtime("codex", model: "gpt-5.5",
                                            refused: ["account": "signed_out", "at": World.now, "fix": "sign in again"])]
            $0.rpc.replies["runtimes.status"] = ai
            $0.rpc.replies["setup.browsers"] = ["browsers": [["browser": "arc", "label": "Arc",
                                                              "profiles": [World.profile("Default", "Default", staleKey: true)]]]]
        }
        try await draw(w, .settings(.inPlace), "re.window.inplace", "Several")
        w = await world { $0.silent() }
        try await draw(w, .settings(.inPlace), "re.window.inplace", "FERB not answering")
        w = await world()
        try await draw(w, .settings(.general), "settings.general", "Resting")
        try await draw(w, .settings(.general, inside: .account), "settings.account", "Signed in")
        try await draw(w, .settings(.general, inside: .account), "settings.account", "Sign out asks",
                       ask: SettingsAsk(id: "a", title: AccountLines.signOutTitle, message: AccountLines.signOutMessage,
                                        confirm: "Sign Out", onCancel: {}, act: {}))
        w = await world(packaged: false)
        try await draw(w, .settings(.general), "settings.general", "Test copy of FERB")
        w = await world()
        try await draw(w, .settings(.general), "settings.general", "Turn off asks",
                       ask: SettingsAsk(id: "t", title: TurnOffPlan.question(running: 2) ?? "",
                                        message: TurnOffPlan.message(["Book a table for four", "Send the weekly report"]),
                                        confirm: TurnOffPlan.stopAndConfirm, onCancel: {}, act: {}))
    }

    // decision: APP-1161
    func testGeneralUpdatesAndLogin() async throws {
        func general(_ state: String, _ change: (World, UpdateCoordinator) async -> Void) async throws {
            let w = await world()
            await change(w, w.actions.updates!)
            try await draw(w, .settings(.general), "settings.general", state)
        }
        let sparkle = ShotUpdater()                             // the coordinator holds its driver weakly
        try await general("Checking for updates") { _, u in u.attach(sparkle); u.check() }
        try await general("Up to date") { _, u in u.notFound() }
        try await general("Check failed") { _, u in u.check() }
        try await general("Update found") { _, u in u.found(version: "0.28.1") }
        try await general("Update asks first") { _, u in u.found(version: "1.0.0", asksFirst: true) }
        try await general("Downloading") { _, u in
            u.found(version: "0.28.1"); u.downloadStarted(); u.downloadExpected(48_000_000); u.downloadReceived(21_000_000)
        }
        try await general("Ready to install") { _, u in u.found(version: "0.28.1"); u.downloadStarted(); u.downloaded { _ in } }
        try await general("Installing") { _, u in
            u.found(version: "0.28.1"); u.downloadStarted(); u.downloaded { _ in }; u.installDownloaded()
        }
        try await general("Waits for a task") { w, u in
            w.rpc.replies["update.prepare"] = ["running": [["goal": "Book a table for four"]]]
            u.retryInterval = .seconds(600)
            u.readyToInstall(version: "0.28.1") {}
            for _ in 0..<100 { if case .waiting = u.status { break }; try? await Task.sleep(for: .milliseconds(10)) }
        }
        try await general("Update failed") { w, u in
            w.rpc.replies["update.prepare"] = ["running": [["goal": "Book a table for four"]]]
            u.retryInterval = .seconds(600)
            u.readyToInstall(version: "0.28.1") {}
            for _ in 0..<100 { if case .waiting = u.status { break }; try? await Task.sleep(for: .milliseconds(10)) }
            u.restartDaemon = {}
            u.aborted("The update’s signature didn’t match.")
        }
        func login(_ state: String, app: ShotLoginItem, agent: ShotLoginItem, turnOn: Bool = false) async throws {
            let w = await world()
            w.defaults.set("macOS refused it", forKey: LoginItemController.refusalKey)
            let login = LoginItemController(appService: app, launchAgent: agent, defaults: w.defaults, available: true)
            if turnOn { login.setEnabled(true) }
            w.actions.loginItems = login
            try await draw(w, .settings(.general), "settings.general", state)
        }
        try await login("Login needs your OK", app: ShotLoginItem(on: false, approval: true), agent: ShotLoginItem(on: false))
        try await login("Login fallback", app: ShotLoginItem(on: false), agent: ShotLoginItem(on: true))
        try await login("Login failed", app: ShotLoginItem(on: false, refuses: true), agent: ShotLoginItem(on: false, refuses: true),
                        turnOn: true)
    }

    // decision: APP-1161
    func testNotchAndSound() async throws {
        let w = await world()
        try await draw(w, .settings(.notch), "settings.notch", "Resting")
        try await draw(w, .settings(.sound), "settings.sounds", "Resting")
        try await draw(w, .settings(.sound, inside: .sounds), "settings.sounds", "Individual sounds")
        let off = await world { $0.rig.app.notificationStatus = .denied }
        try await draw(off, .settings(.sound), "settings.sounds", "Notifications off in macOS")
        let silent = await world { $0.rpc.failures["notifications.categories"] = DaemonRPCError.unavailable }
        try await draw(silent, .settings(.sound), "settings.sounds", "FERB not answering")
        let quiet = await world { $0.actions.feedback.enabled = false }
        try await draw(quiet, .settings(.sound), "settings.sounds", "Sounds off")
        let window = await world { $0.defaults.set(ChatHost.window.rawValue, forKey: ChatHost.defaultsKey) }
        try await draw(window, .settings(.notch), "settings.notch", "Window mode")
        let bare = await world { $0.actions.hotKeys = HotKeyCenter(defaults: $0.defaults, registrar: FakeHotKeys()) }
        try await draw(bare, .settings(.notch), "settings.notch", "No shortcut yet")
    }

    // decision: APP-1161
    func testAI() async throws {
        var w = await world()
        try await draw(w, .settings(.ai), "settings.thinking", "Resting")
        try await draw(w, .settings(.ai, inside: .provider("codex")), "settings.thinking", "A provider, opened")
        w.rpc.replies["runtimes.models"] = ["runtime": "anthropic", "model": "claude-opus-5-5",
                                            "models": ["claude-opus-5-5", "claude-sonnet-5", "claude-haiku-5"],
                                            "levels": ["claude-opus-5-5": ["low", "medium", "high"]],
                                            "default_efforts": ["claude-opus-5-5": "high"], "effort": ""]
        try await draw(w, .settings(.ai, inside: .provider("anthropic")), "settings.thinking", "A key, opened")
        w.rpc.replies["runtimes.models"] = ["runtime": "agy", "model": "gemini-3-pro", "models": [String](), "effort": ""]
        try await draw(w, .settings(.ai, inside: .provider("agy")), "settings.thinking", "Antigravity, opened")
        w.rpc.replies["runtimes.models"] = World.replies["runtimes.models"]
        try await draw(w, .settings(.ai, inside: .addProvider), "settings.thinking", "Add a provider")
        try await draw(w, .settings(.ai, inside: .steps), "settings.thinking", "A model for each step")
        w = await world {
            var ai = World.ai
            ai["runtimes"] = [World.runtime("codex", model: "gpt-5.5",
                                            refused: ["account": "signed_out", "at": World.now, "fix": ""]),
                              World.runtime("claude", model: "claude-opus-5-5")]
            $0.rpc.replies["runtimes.status"] = ai
        }
        try await draw(w, .settings(.ai), "settings.thinking", "Sign-in ended")
        w = await world {
            $0.rpc.replies["runtimes.status"] = ["roles": [String: String](),
                                                 "runtimes": [World.runtime("codex", model: "", signedIn: false, usable: false)]]
        }
        try await draw(w, .settings(.ai), "settings.thinking", "Nothing connected yet")
        w = await world {
            var ai = World.ai
            ai["roles"] = ["orchestrator": "codex", "worker": "claude", "checker": "codex"]
            $0.rpc.replies["runtimes.status"] = ai
        }
        try await draw(w, .settings(.ai), "settings.thinking", "Two providers in use")
        w = await world { $0.silent() }
        try await draw(w, .settings(.ai), "settings.thinking", "FERB not answering")
        w = await world(packaged: false)
        try await draw(w, .settings(.ai), "settings.thinking", "Test copy of FERB")
    }

    // decision: APP-1161
    func testBrowsersAndPermissions() async throws {
        var w = await world()
        try await draw(w, .settings(.browsers), "settings.browsers", "Resting")
        try await draw(w, .settings(.browsers, inside: .browser("chrome", label: "Chrome")), "settings.browsers", "Chrome, opened")
        try await draw(w, .settings(.browsers, inside: .ownAccount), "settings.browsers", "Own account")
        w = await world { $0.rpc.replies["setup.browsers"] = ["browsers": [[String: Any]](), "unsupported": [[String: Any]]()] }
        try await draw(w, .settings(.browsers), "settings.browsers", "None found")
        w = await world { $0.rpc.replies["identity.find"] = ["current": [String: Any](), "candidates": [[String: Any]]()] }
        try await draw(w, .settings(.browsers, inside: .ownAccount), "settings.browsers", "Own account: not set")
        w = await world()
        try await draw(w, .settings(.permissions), "re.window.permissions", "All allowed")
        try await draw(w, .settings(.permissions, inside: .allowed), "re.window.permissions", "Everything, opened")
        w = await world {
            $0.rpc.replies["setup.permissions"] = World.permissions(screen: "denied")
            $0.rig.app.locationStatus = .notDetermined
            $0.rig.app.notificationStatus = .notDetermined
        }
        try await draw(w, .settings(.permissions), "re.window.permissions", "Three need you")
        w = await world { $0.rpc.replies["setup.permissions"] = World.permissions(screen: "denied", restartNeeded: true) }
        try await draw(w, .settings(.permissions), "re.window.permissions", "Needs a restart")
        w = await world {
            $0.rpc.replies["setup.permissions"] = World.permissions(fda: "denied",
                                                                    fdaBlocked: "FERB’s shell sandbox and network proxy must be working first")
        }
        try await draw(w, .settings(.permissions), "re.window.permissions", "Waiting on the sandbox")
        w = await world { $0.silent() }
        try await draw(w, .settings(.permissions), "re.window.permissions", "FERB not answering")
        try await draw(w, .settings(.browsers), "settings.browsers", "FERB not answering")
        w = await world(packaged: false)
        try await draw(w, .settings(.permissions), "re.window.permissions", "Test copy of FERB")
        try await draw(w, .settings(.browsers), "settings.browsers", "Test copy of FERB")
        w = await world {
            var browsers = World.browsers
            browsers["browsers"] = [["browser": "arc", "label": "Arc",
                                     "profiles": [World.profile("Default", "Default", state: "on", tooOld: true)]]]
            $0.rpc.replies["setup.browsers"] = browsers
        }
        try await draw(w, .settings(.browsers), "settings.browsers", "Extension too old")
    }

    // decision: APP-1161, APP-1142
    func testPhone() async throws {
        var w = await world()
        try await draw(w, .settings(.phone), "settings.phone", "Resting")
        try await draw(w, .settings(.phone, inside: .phone("p1", name: "Sam’s iPhone")), "settings.phone", "A phone, opened")
        try await draw(w, .settings(.phone, inside: .pair), "settings.phone", "Pair, opened")
        try await draw(w, .settings(.phone, inside: .terminal), "settings.phone", "Terminal sessions")
        try await draw(w, .settings(.phone, inside: .relay), "settings.phone", "Relay, opened")
        try await draw(w, .settings(.phone, inside: .activity), "settings.phone", "Recent activity")
        try await draw(w, .settings(.phone, inside: .relay), "settings.phone", "Stop using relay asks",
                       ask: SettingsAsk(id: "s", title: PhoneWords.stopRelayTitle, message: PhoneWords.stopRelayMessage,
                                        confirm: PhoneWords.stopRelayConfirm, onCancel: {}, act: {}))
        w = await world {
            $0.rpc.replies["screen_use.status"] = ["active": true, "phone_name": "Sam’s iPhone"]
        }
        try await draw(w, .settings(.phone), "settings.phone", "Until I’m back")
        w = await world {
            $0.rpc.replies["phone.link_status"] = ["relay": ["state": "own"], "own_relay": ["url": "https://relay.example.net"],
                                                   "own_relay_always": false,
                                                   "relay_handover": ["phones_waiting": 1, "closed": true],
                                                   "devices": [["id": "p1", "online": true, "tier": "own_relay"]]]
        }
        try await draw(w, .settings(.phone, inside: .relay), "settings.phone", "Relay: a phone left behind")
        w = await world { $0.actions.phoneLink = nil }
        try await draw(w, .settings(.phone), "settings.phone", "Pairing not in this version")
        w = await world {
            $0.rpc.replies["phone.pair_start"] = ["code": "ferb-pair:7Q4M-K2XD-93LP-HV6T-W8RC",
                                                  "qr": World.qr,
                                                  "seconds": 120]
        }
        await w.models.phone.startPairing()
        try await draw(w, .settings(.phone, inside: .pair), "settings.phone", "Showing the code")
        w = await world {
            var list = World.replies["phone.list"]!
            list["pairing"] = ["request_id": "q1", "phone": "p2", "name": "Sam’s Pixel", "code": "482913", "seconds_left": 48]
            $0.rpc.replies["phone.list"] = list
            $0.rpc.replies["phone.pair_start"] = ["code": "ferb-pair:7Q4M-K2XD-93LP-HV6T-W8RC", "qr": World.qr, "seconds": 120]
        }
        await w.models.phone.startPairing()                     // the code he showed stays under the question
        try await draw(w, .settings(.phone, inside: .pair), "settings.phone", "Phone asks to pair")   // the page asks
        func phones(_ state: String, _ change: @escaping (World) -> Void, at place: WindowPlace = .settings(.phone)) async throws {
            let w = await world(change)
            try await draw(w, place, "settings.phone", state)
        }
        func listed(_ phones: [[String: Any]]) -> (World) -> Void {
            { w in
                var list = World.replies["phone.list"]!
                list["phones"] = phones
                w.rpc.replies["phone.list"] = list
            }
        }
        func phone(_ id: String, _ name: String, seen: String = World.now, app: String = "ios") -> [String: Any] {
            ["id": id, "name": name, "app": app, "paired_at": World.lastMonth, "last_seen": seen]
        }
        try await phones("No phones yet", listed([]))
        let longAgo = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-41 * 86_400))
        try await phones("Not used lately", listed([phone("p1", "Sam’s iPhone"), phone("p2", "Sam’s Pixel", seen: longAgo, app: "android").merging(["unused_warning": true]) { $1 }]))
        try await phones("Phones full", listed(["Sam’s iPhone", "Sam’s Pixel", "Work iPhone", "iPad mini", "Old Pixel"].enumerated().map {
            phone("p\($0.offset + 1)", $0.element, app: $0.element.contains("Pixel") ? "android" : "ios")
        }))
        try await phones("Fingerprint changed", listed([phone("p1", "Sam’s iPhone").merging(["fingerprint": "changed"]) { $1 }]),
                         at: .settings(.phone, inside: .phone("p1", name: "Sam’s iPhone")))
        func relay(_ link: [String: Any]) -> (World) -> Void { { $0.rpc.replies["phone.link_status"] = link } }
        let own: [String: Any] = ["url": "https://relay.example.net"]
        try await phones("Relay: in use",
                         relay(["relay": ["state": "own"], "own_relay": own, "own_relay_always": false,
                                "devices": [["id": "p1", "online": true, "tier": "own_relay"]]]), at: .settings(.phone, inside: .relay))
        try await phones("Relay: always",
                         relay(["relay": ["state": "own"], "own_relay": own, "own_relay_always": true,
                                "devices": [["id": "p1", "online": true, "tier": "own_relay"]]]), at: .settings(.phone, inside: .relay))
        try await phones("Relay: can’t be reached",
                         relay(["relay": ["state": "own_fallback"], "own_relay": own,
                                "devices": [["id": "p1", "online": false]]]), at: .settings(.phone, inside: .relay))
        try await phones("Relay: not connected yet",
                         relay(["relay": ["state": "own_down"], "own_relay": own, "devices": [["id": "p1", "online": false]]]), at: .settings(.phone, inside: .relay))
    }

    /// Data › Everything FERB stores, each state from the stored-data replies (window.storeddata).
    private func storedData() async throws {
        let turns: [(Int, String, String, String)] = [
            (1204, "owner", "Find a table for four on Thursday at 8, near the office.", "2026-12-03 09:05:12"),
            (1203, "ferb", "Booked. Dishoom Shoreditch, Thursday at 8 pm, for four.", "2026-12-03 09:06:02"),
            (1202, "owner", "Renew the car insurance with the same cover as last year.", "2026-12-02 18:20:40"),
            (1201, "ferb", "The insurer’s site asked for a code sent to your phone.", "2026-12-02 18:21:05"),
            (1200, "owner", "Send the November report in Documents to Sam.", "2026-12-02 16:02:13")]
        func page(_ rows: [(Int, String, String, String)]) -> [String: Any] {
            ["table": "turns", "columns": ["at", "role", "text", "conversation"], "total": 1204, "next": 1199,
             "rows": rows.map { ["rowid": $0.0, "cells": [$0.3, $0.1, $0.2, "2291"], "action": ["do": "turn", "id": "r\($0.0)"]] }]
        }
        let row: [String: Any] = ["table": "turns", "rowid": 1204, "columns": ["at", "role", "text", "plan", "conversation"],
                                  "cells": ["2026-12-03 09:05:12", "owner", "Find a table for four on Thursday at 8, near the office",
                                            "{\"parts\":[{\"title\":\"Find places near the office\",\"state\":\"done\"}",
                                            "2291"],
                                  "cut": ["plan": 1840], "action": ["do": "turn", "id": "r1204"]]
        func stored(_ state: String, _ act: (World, StoredDataModel) async -> Void) async throws {
            let w = await world {
                $0.rpc.replies["data.rows"] = page(turns)
                $0.rpc.replies["data.row"] = row
                $0.rpc.replies["data.search"] = ["text": "Lisbon", "hits": [
                    ["table": "turns", "rowid": 1180, "column": "text", "snippet": "…a flight to Lisbon for the weekend of the 12th…"],
                    ["table": "memories", "rowid": 290, "column": "content", "snippet": "Is learning Portuguese for a move to Lisbon."],
                    ["table": "steps", "rowid": 1710, "column": "line", "snippet": "Comparing prices for Lisbon on two sites"],
                    ["table": "schedules", "rowid": 3, "column": "request", "snippet": "Check the TAP flight to Lisbon every morning…"]]]
                $0.rpc.replies["data.context"] = ["conversation": "2291", "blocks": [
                    ["text": "Find a table for four on Thursday at 8, near the office.", "origins": ["turn 1204"]],
                    ["text": "Booked. Dishoom Shoreditch, Thursday at 8 pm, for four.", "origins": ["turn 1203"]],
                    ["text": "Is vegetarian. Likes short answers first, details after.", "origins": ["memory 12", "memory 40"]]]]
            }
            await act(w, w.models.stored)
            try await draw(w, .settings(.data, inside: .everythingStored), "window.storeddata", state)
        }
        try await stored("A table") { _, m in await m.open("turns") }
        try await stored("A row") { _, m in await m.open("turns"); await m.openRow(table: "turns", rowid: 1204) }
        try await stored("Deleted") { w, m in
            await m.open("turns"); await m.openRow(table: "turns", rowid: 1204)
            w.rpc.queue("data.delete", [["confirmed": false, "request_id": "r1204", "will_delete": ["conversation_rows": 2]],
                                        ["confirmed": true, "request_id": "r1204",
                                         "deleted": ["conversation_rows": 2, "memories": [["text": "Usually books near the office"]]]]])
            await m.prepareDelete(StoredAction(["do": "turn", "id": "r1204"])!)
            w.rpc.replies["data.rows"] = page(Array(turns.dropFirst()))
            await m.confirmDelete()
        }
        try await stored("Search") { _, m in await m.search("Lisbon") }
        try await stored("Nothing found") { w, m in
            w.rpc.replies["data.search"] = ["text": "Portugal visa", "hits": [[String: Any]]()]
            await m.search("Portugal visa")
        }
        try await stored("Next turn") { _, m in await m.openContext() }
        try await stored("Internal tables shown") { _, m in m.showInternal = true; await m.open("turns") }
    }

    // decision: APP-1161, APP-2
    func testDataAndAbout() async throws {
        var w = await world()
        try await draw(w, .settings(.data), "window.data", "Resting")
        try await draw(w, .settings(.data, inside: .putBack), "window.data", "Files to put back")
        try await draw(w, .settings(.data, inside: .secrets), "window.data", "Secrets and cards")
        try await draw(w, .settings(.data, inside: .projects), "window.data", "Project folders")
        try await draw(w, .settings(.data, inside: .keeping), "window.privacy", "How long FERB keeps things")
        try await draw(w, .settings(.data, inside: .ignores), "window.privacy", "What FERB ignores")
        try await draw(w, .settings(.data, inside: .assistants), "window.privacy", "Other assistants")
        try await draw(w, .settings(.data, inside: .everythingStored), "window.storeddata", "Choose a table")
        try await draw(w, .settings(.data, inside: .cleanup), "window.data.cleanup", "Nothing waiting")
        try await storedData()
        w = await world {
            $0.rpc.replies["doctor.check"] = ["selftest": [[String: Any]](), "database": ["bytes": 1_200_000_000, "cleanup_pending": true]]
        }
        try await draw(w, .settings(.data), "window.data", "Clean-up waits")
        // ST-G45 (e2 piece 4b): the run's count lines move the count and are never shown as words
        w = await world()
        w.actions.runFerb = { arguments, line, done in
            if arguments.contains("--ok") {
                line("Stopping FERB")
                line(#"{"step": 0, "table": "activity", "done": 18402, "total": 18402}"#)
                line(#"{"step": 1, "table": "screenshots", "done": 1400, "total": 2210}"#)
                return true                                     // still running
            }
            line(#"{"steps": [{"table": "activity", "rows": 18402, "what": "old activity trail, before 1 Nov"}, "#
                 + #"{"table": "screenshots", "rows": 2210, "what": "screenshots no task needs any more"}, "#
                 + #"{"table": "resources", "rows": 27598, "what": "resource log older than a week"}], "#
                 + #""rows": 48210, "compact": true, "bytes": 1200000000, "needed": 1200000000, "free": 86000000000, "ok": "d1"}"#)
            done(0)
            return true
        }
        w.models.cleanup.preview(with: w.actions)
        let plan = try XCTUnwrap(w.models.cleanup.plan)
        w.models.cleanup.apply(plan, with: w.actions)
        XCTAssertEqual(w.models.cleanup.progress, CleanupProgress(step: 1, table: "screenshots", done: 1400, total: 2210))
        XCTAssertEqual(w.models.cleanup.lines, ["Stopping FERB"])
        try await draw(w, .settings(.data, inside: .cleanup), "window.data.cleanup", "Cleaning up")
        w = await world()
        try await draw(w, .settings(.about), "window.about", "Resting")
        try await draw(w, .settings(.about, inside: .itself), "window.about", "What FERB knows about itself")
        try await draw(w, .settings(.about, inside: .shortcuts), "window.about", "Keyboard shortcuts")
        try await draw(w, .settings(.about, inside: .everyday), "window.about", "Everyday things")
        try await draw(w, .settings(.about, inside: .acknowledgements), "window.about", "Acknowledgements")
        try await draw(w, .settings(.about, inside: .advanced), "window.advanced", "Resting")
        // ST-G58: the time FERB.app last ran Check FERB, its own fact, kept in its preferences
        w = await world {
            let start = Calendar.current.startOfDay(for: Date())
            $0.defaults.set(start.addingTimeInterval(-24 * 3600 + 18 * 3600 + 20 * 60), forKey: FERBWindowStore.lastCheckedKey)
            $0.checksHealth = false
        }
        try await draw(w, .settings(.about, inside: .advanced), "window.advanced", "Resting, checked before")
    }
}

/// macOS's login item, faked for a picture: on or off, waiting for the owner's OK, or refusing.
@MainActor
private struct ShotLoginItem: LoginItemService {
    let on: Bool
    var approval = false
    var refuses = false
    var enabled: Bool { on }
    var needsApproval: Bool { approval }
    func enable() throws { if refuses { throw LoginItemPlan.Refused() } }
    func disable() throws {}
}

/// Sparkle, faked: a check starts and never answers.
private final class ShotUpdater: UpdaterDriving {
    var automaticallyDownloadsUpdates = true
    func checkQuietly() -> QuietCheck { .started }
    func installOffered() {}
}
