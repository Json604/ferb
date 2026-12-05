import AppKit
import Combine
import FerbKit
import NotchCore
import UserNotifications

@main
@MainActor
struct FERBNotchApp {
    static func main() {
        #if FERB_PLAYGROUND
        // The intro playground (PLAYGROUND.md): debug builds only, and only under its own bundle id
        if PlaygroundMode.requested { PlaygroundMode.run() }
        #endif
        // A hearing mode (L26) runs and exits here, before NSApplication, the delegate or any window
        if let code = Hearing.run(CommandLine.arguments) { exit(code) }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private var coordinator: PanelCoordinator?
    private let appSetup = AppSetupController()
    private var ferbWindow: FERBWindowController?
    /// Says In place's problems in the chat too (owner, 2026-12-04).
    private var inPlaceAlerts: InPlaceAlerts?
    private let dock = DockPresence()
    private var loginItems: LoginItemController?
    private var updates: UpdateCoordinator?
    private var sparkle: SparkleUpdater?
    private var updateOffer: AnyCancellable?
    private var taskWatch: AnyCancellable?
    private let poster = NotificationPoster(center: AppBundle.isApp ? UserNotificationCenter() as NotificationCenterPosting : nil)
    private let clicks = NotificationClicks()
    /// Insomnia mode's cover windows (APP-980), the controller's surface; the packaged FERB.app only.
    private var cover: InsomniaCoverWindows?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // APP-1110: opening FERB.app ends a turn-off from Settings, before anything reads or starts the service
        if appSetup.isPackaged { DaemonService.turnBackOn() }
        dock.start()
        if AppBundle.isApp {          // APP-601: the owner approved this copy; its nested code shouldn't be stopped later
            let bundle = Bundle.main.bundleURL
            Task.detached(priority: .utility) { OwnQuarantine.clear(bundle: bundle) }
            // APP-936: what earlier runs received for the composer goes once it is a week old (a task still running
            // across this restart keeps its file); run before anything can paste or drop one now
            ReceivedFiles().sweep()
        }
        clicks.poster = poster
        if AppBundle.isApp { UNUserNotificationCenter.current().delegate = clicks }    // before launching finishes
        let menu = NSMenu()
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        // Command-Q closes the FERB window when it's in front (APP-654); Quit in the menu-bar menu always quits.
        let quit = NSMenuItem(title: "Quit \(AppName.current)", action: #selector(quitKey(_:)), keyEquivalent: "q")
        quit.target = self
        appMenu.addItem(quit)
        appMenuItem.submenu = appMenu
        menu.addItem(appMenuItem)
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        for (title, selector, key) in [("Undo", "undo:", "z"), ("Redo", "redo:", "Z"),
                                        ("Cut", "cut:", "x"), ("Copy", "copy:", "c"),
                                        ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a")] {
            edit.addItem(withTitle: title, action: Selector(selector), keyEquivalent: key)
        }
        editItem.submenu = edit
        menu.addItem(editItem)
        // Command-W and Command-M act on the window in front (FERB's window, the setup window), as in any Mac app.
        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowItem.submenu = windowMenu
        menu.addItem(windowItem)
        NSApp.mainMenu = menu
        coordinator = PanelCoordinator()
        coordinator?.poster = poster
        // SENSE-420: FERB.app holds Location and tells the daemon the city; the exact spot only on a task's Yes
        if let model = coordinator?.model, AppBundle.isApp {
            model.deviceLocation = DeviceLocationReporter(rpc: model.rpc, source: SystemLocationSource.shared)
        }
        // FERB's one sound engine: the everyday sounds, the intro's tour and the banners' sound decision share it.
        let sound = FerbSoundEngine()
        coordinator?.model.feedback.player = sound
        poster.sounds = coordinator?.model.feedback
        appSetup.makeTourParts = { [sound] in (OrbController(sound: sound), sound) }
        if appSetup.isPackaged {
            coordinator?.onSetUp = { [appSetup] in appSetup.replayIntro() }   // Set Up FERB…: the intro again
            coordinator?.onRepair = { [appSetup] in appSetup.repairService() }   // Restart found no service
        }
        if let coordinator {
            var actions = FERBAppActions(feedback: coordinator.model.feedback, cursor: coordinator.cursor)
            actions.setHoverEnabled = { [weak model = coordinator.model] enabled in model?.setHoverEnabled(enabled) }
            actions.hotKeys = coordinator.hotKeys
            actions.turnDeleted = { [weak model = coordinator.model] request in model?.removeTurns(requestIDs: [request]) }
            actions.freshConversation = { [weak model = coordinator.model] in await model?.startFreshConversation() }
            // Settings → Phone: the link's helper is reached only through the daemon (S4, T-1204; kb PHN-441)
            actions.phoneLink = coordinator.model.rpc
            // APP-1110: Settings' Turn FERB off; the next launch starts everything as usual (turnBackOn, then setup)
            actions.runningTasks = { [weak model = coordinator.model] in
                guard let model else { return [] }
                return model.runningTasks.keys.sorted().map { model.runningTasks[$0] ?? "" }
            }
            if appSetup.isPackaged {
                // a failure is said on the row's own line (settings.general, Couldn’t turn off)
                actions.turnOff = {
                    if await DaemonService().turnOff() { NSApp.terminate(nil); return true }
                    return false
                }
            }
            let loginItems = LoginItemController.installed(available: appSetup.isPackaged)
            self.loginItems = loginItems
            actions.loginItems = loginItems
            // Uninstall unregisters macOS's login item first; `ferb uninstall` then removes the fallback file
            // DMN-598: before that, the service (Full Disk Access) removes FERB's files from the browsers' folders
            actions.removeBrowserFiles = { [appSetup] in await appSetup.removeBrowserFilesForUninstall() }
            // APP-986: the root helper for a closed Mac on battery, registered when the owner turns the mode on here
            let powerHelper = AppBundle.isApp ? PowerHelper(registrar: PowerHelperService()) { [rpc = coordinator.model.rpc] params in
                _ = try? await rpc.call("insomnia.report", params: params)
            } : nil
            coordinator.model.powerHelper = powerHelper
            actions.beforeUninstall = { [loginItems, appSetup, powerHelper] in
                loginItems.removeForUninstall()
                // insomnia mode's root helper first (APP-986), then the background service, each waited for and checked
                if let refused = await powerHelper?.unregisterForUninstall() { return refused }
                return await appSetup.unregisterService()  // macOS stops listing FERB's background service
            }
            appSetup.onSettled = { [loginItems, weak coordinator] in
                loginItems.applyDefaultAfterSetup()
                coordinator?.model.noteUpdate()               // "Updated to <version>", once per new build
            }
            let updates = UpdateCoordinator(rpc: coordinator.model.rpc, defaults: .standard)
            if appSetup.isPackaged, let sparkle = SparkleUpdater(coordinator: updates) {
                updates.attach(sparkle)
                sparkle.start()
                self.sparkle = sparkle
                actions.updates = updates
            }
            self.updates = updates
            coordinator.onInstallUpdate = { [updates] in updates.install() }
            coordinator.model.fixActions.installUpdate = { [updates] in updates.install() }   // MAC-12's Try Again
            // APP-980: the warning, then the mode; the cover only in the packaged app (its camera needs the bundle's
            // usage description)
            coordinator.onKeepWorking = { [weak model = coordinator.model] in
                if let model { InsomniaDialog.run(model, helper: powerHelper) }
            }
            if AppBundle.isApp {
                let cover = InsomniaCoverWindows(controller: coordinator.model.insomnia, rpc: coordinator.model.rpc,
                                                 access: coordinator.model.previewAccess)
                coordinator.model.insomnia.surface = cover
                self.cover = cover
            }
            // APP-947: Sparkle's window the owner was watching closes without an alert; FERB says it in the chat
            updates.onInstallFailed = { [weak model = coordinator.model] line in
                model?.noteFromSetup(id: UpdatePlan.installFailedID + "\(Int(Date().timeIntervalSince1970))", text: line)
            }
            updateOffer = updates.$status.sink { [weak coordinator, weak updates] status in
                guard let coordinator else { return }
                if case .asking(let version) = status {          // the Developer ID switch asks first (APP-903)
                    coordinator.model.noteUpdateAsk(version: version)
                }
                if case .waiting(let version, let work) = status {
                    // why the update waits, said in the notch too (cards.update, Waits for a task)
                    coordinator.model.noteUpdateWaiting(version: version, work: work)
                }
                // the menu always has the way to install: an offer, an update waiting for a task, one that failed
                // (setup.updates.states); `updates.status` isn't set yet while its sink runs, so the status is read here
                let install: (version: String, asks: Bool)? = {
                    switch status {
                    case .available(let version): return (version, false)
                    case .asking(let version): return (version, true)
                    case .waiting(let version, _): return (version, false)
                    case .failed: return updates?.lastVersion.map { ($0, false) }
                    default: return nil
                    }
                }()
                (coordinator.updateOffer, coordinator.updateAsks) = (install?.version, install?.asks ?? false)
            }
            if appSetup.isPackaged {
                let setup = appSetup.model
                // APP-921: a restart a running task deferred is said once in the chat and made when no task runs
                setup.tell = { [weak model = coordinator.model] id, line in model?.noteFromSetup(id: id, text: line) }
                // a temporary chat's task is running work too (APP-1125): a restart waits for it
                taskWatch = coordinator.model.$runningTasks.map { !$0.isEmpty }
                    .combineLatest(coordinator.model.$connectionStatus.map { $0 == "Connected to FERB" })
                    .removeDuplicates { $0 == $1 }
                    .sink { [setup] running, connected in
                        guard connected else { return }
                        Task { @MainActor in await setup.tasksChanged(running: running) }
                    }
                actions.setup = setup
                actions.replayIntro = { [appSetup] in appSetup.replayIntro() }
                actions.account = appSetup.account
                actions.runFerb = { [setup] arguments, line, done in setup.runner.run(arguments, line: line, done: done) }
            }
            actions.notch = coordinator.model                 // the window's sidebar foot says what FERB is doing
            let store = FERBWindowStore(rpc: coordinator.model.rpc, defaults: .standard)
            SiteIcons.shared.loader = FERBWindowStore.siteIcon(coordinator.model.rpc)   // APP-1183: the sites' own icons
            // a pasted link's page, read by the daemon through FERB's proxy (re.given.paste; e2 §2.2 `given.link`)
            let linkRPC = coordinator.model.rpc
            GivenLinkPages.shared.reader = { url in try? await linkRPC.call("given.link", params: ["url": url]) }
            // a picture FERB showed him, by id (e2 §1 `pictures.get`)
            ShownPictures.shared.fetch = { id in try? await linkRPC.call("pictures.get", params: ["id": id]) }
            // ORCH-832: his Keep on a one-time picture (a refusal: FERB no longer has it)
            ShownPictures.shared.keepCall = { id in await ShownPictures.keep(id, rpc: linkRPC) }
            store.memoryReview = coordinator.model.memoryReview          // MEM-460: one review, chat and Memory page
            store.carryOnRequest = { [weak model = coordinator.model] task, words in model?.carryOn(taskID: task, words: words) }
            let settingsModels = SettingsModels(store: store, actions: actions)
            let window = FERBWindowController(store: store, actions: actions, settingsModels: settingsModels)
            coordinator.hasWindow = true                      // plan D's menu shows Open FERB Window
            coordinator.onOpenWindow = { [window] in window.show(.today) }
            coordinator.onOpenSettings = { [window] in window.show(.settings) }
            coordinator.model.onOpenMemory = { [window] source in window.showMemory(importedFrom: source) }
            coordinator.model.onOpenPhone = { [window] in window.show(.phone) }
            coordinator.model.onOpenWeek = { [window] in window.show(FERBSection.week) }
            // APP-1165: a fix's buttons open Settings at a tab, and sign in or take a key as Settings → AI does
            coordinator.model.fixActions.wire(window: window, setup: appSetup.isPackaged ? appSetup.model : nil)
            ferbWindow = window
            // owner, 2026-12-04: what In place finds is also said once in the chat, with its fix
            let inPlace = InPlaceAlerts(store: store, actions: actions, models: settingsModels, notch: coordinator.model,
                                        open: { [window] tab, inside in window.show(tab, inside: inside) })
            inPlace.start()
            inPlaceAlerts = inPlace
        }
        appSetup.notch = coordinator?.model
        appSetup.introControls = coordinator?.introControls
        coordinator?.start()
        AppWindowPresentation.start()            // from launch: a window that blocks FERB is never hidden (APP-948)
        appSetup.startAtLaunch()                // packaged FERB.app only: the intro or a quiet update
    }

    @objc func quitKey(_ sender: Any?) {
        if ferbWindow?.closeOnQuitKey(keyWindow: NSApp.keyWindow) == true { return }
        NSApp.terminate(sender)
    }

    /// The app menu says what Command-Q does now.
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(quitKey(_:)) {
            let closes = ferbWindow?.window.map { $0 === NSApp.keyWindow && $0.isVisible } ?? false
            menuItem.title = closes ? "Close \(AppName.current) Window" : "Quit \(AppName.current)"
        }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        coordinator?.showFromMenu()
        return true
    }
    /// An update Sparkle will install on quit installs only with nothing running, or after the owner's Quit and
    /// Install (UpdateCoordinator.beforeQuit).
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        PermissionRelaunchWatcher.noteQuit()        // System Settings' Quit & Reopen: FERB comes back (APP-689)
        guard let updates, updates.installArmed, !updates.prepared else { return .terminateNow }
        updates.beforeQuit { allow in NSApp.reply(toApplicationShouldTerminate: allow) }
        return .terminateLater
    }
    func applicationWillTerminate(_ notification: Notification) {
        PermissionRelaunchWatcher.startIfNoted(poll: appSetup.model.grantPoll, reads: appSetup.model.serviceStartAfter)
        appSetup.stop()
        coordinator?.model.keepUnsavedHistory()   // chat entries not written yet wait in the outbox (APP-805)
        coordinator?.tearDown()
    }
}
