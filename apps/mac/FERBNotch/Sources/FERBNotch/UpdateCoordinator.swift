import AppKit
import NotchCore

/// How a quiet check began: Sparkle's probing check started, an update session already running answers instead, or
/// there is no updater to ask.
enum QuietCheck: Equatable {
    case started, alreadyRunning, unavailable
}

/// What drives Sparkle (SparkleUpdater), so the coordinator is testable without it.
@MainActor
protocol UpdaterDriving: AnyObject {
    var automaticallyDownloadsUpdates: Bool { get set }
    /// Check for Updates…: no window and no alert; the answer comes back as found / notFound / aborted, then
    /// checkFinished (APP-946).
    func checkQuietly() -> QuietCheck
    /// Sparkle's update window for the update FERB offered: the owner's Install.
    func installOffered()
}

/// FERB's automatic updates (L34 Phase G). Sparkle finds, downloads and verifies an update; this decides when it may
/// install: only once FERB's daemon says nothing runs that a restart would cut (`update.prepare`), which also stops the
/// daemon, so nothing runs from FERB.app while Sparkle replaces it. The new app's quiet service update starts it again.
@MainActor
final class UpdateCoordinator: ObservableObject {
    enum Status: Equatable {
        case quiet
        /// The owner's Check for Updates… is running (the button says so and waits).
        case checking
        /// It couldn't reach FERB's release list; the reason is in the last result beneath.
        case checkFailed
        case upToDate
        case available(String)
        /// The switch to the Developer ID (APP-903): never installed in the background, whatever the switch says.
        case asking(String)
        case waiting(version: String, work: [String])
        case installing(String)
        case failed(String)
        /// Sparkle is downloading the update the owner chose: bytes so far and the whole (0 until Sparkle knows it).
        case downloading(version: String, received: UInt64, total: UInt64)
        /// Downloaded and checked, waiting for the owner's Install and Restart (Sparkle's own window offers it too).
        case downloaded(String)

        var line: String? {
            switch self {
            case .quiet: return nil
            case .checking: return UpdatePlan.checkingLine
            case .checkFailed: return UpdatePlan.checkFailedLine
            case .upToDate: return "FERB is up to date."
            case .available(let version): return "Update available: FERB \(version)"
            case .asking(let version): return UpdatePlan.askLine(version: version)
            case .waiting(let version, let work): return UpdatePlan.waitingLine(version: version, work: work)
            case .installing(let version): return "Installing FERB \(version)…"
            case .failed: return UpdatePlan.installFailedLine        // the reason is in the last result beneath
            case .downloading(let version, _, _): return "Downloading FERB \(version)"
            case .downloaded(let version): return "FERB \(version) is downloaded and checked"
            }
        }
    }

    @Published private(set) var status: Status = .quiet
    /// The last check, download or install result (APP-658); kept in `defaults` when given (FERB.app's own).
    @Published private(set) var lastResult: UpdateResult?
    private let defaults: UserDefaults?
    var now: () -> Date = Date.init
    /// Settings → General → Install updates automatically (Sparkle keeps it; default on from the build's Info.plist).
    @Published var automatic: Bool { didSet { driver?.automaticallyDownloadsUpdates = automatic } }

    let rpc: DaemonRPCTransport
    weak var driver: UpdaterDriving?
    /// Starts FERB's background service again when an update it stopped for didn't install (plan C's DaemonService).
    var restartDaemon: @MainActor () -> Void = { Task { _ = await DaemonService().restart() } }
    /// Between asks while a task runs, and how long the daemon gets to close its socket.
    var retryInterval: Duration = .seconds(60)
    var exitWait: Duration = .seconds(60)
    /// An update the owner chose to install didn't install (APP-947): FERB says so once in the chat, since Sparkle's
    /// window it was watching closes without an alert.
    var onInstallFailed: @MainActor (_ line: String) -> Void = { _ in }
    /// The owner's answer when they quit while a task runs and an update waits: true is Quit and Install.
    var confirmQuit: @MainActor (_ version: String, _ work: [String]) -> Bool = { version, work in
        UpdateCoordinator.askBeforeQuitting(version: version, work: work)
    }

    private(set) var pendingVersion: String?
    /// The version Sparkle last found: what a download is of.
    private(set) var foundVersion: String?
    /// Sparkle's answer for a downloaded update, used once: Install and Restart in Settings, or Sparkle's own window.
    private var readyReply: ((Bool) -> Void)?
    private var pendingInstall: (() -> Void)?
    /// FERB's daemon stopped for this update (or wasn't running).
    private(set) var prepared = false
    private var installTask: Task<Void, Never>?
    /// The owner pressed Install (Sparkle's window is theirs) and nothing has installed or failed yet.
    private(set) var ownerInstalling = false

    init(rpc: DaemonRPCTransport, driver: UpdaterDriving? = nil, defaults: UserDefaults? = nil) {
        self.rpc = rpc
        self.driver = driver
        self.defaults = defaults
        automatic = driver?.automaticallyDownloadsUpdates ?? true
        lastResult = UpdateResult(defaults?.object(forKey: UpdateResult.key))
    }

    /// Kept until the next result replaces it, and written to the system log as well.
    private func record(_ text: String, failed: Bool) {
        let result = UpdateResult(at: now(), failed: failed, text: text)
        lastResult = result
        defaults?.set(result.stored, forKey: UpdateResult.key)
        NSLog("FERB update: %@", text)
    }

    func attach(_ driver: UpdaterDriving) {
        self.driver = driver
        automatic = driver.automaticallyDownloadsUpdates
    }

    /// Sparkle downloaded an update and will install it when FERB.app quits.
    var installArmed: Bool { pendingInstall != nil }

    /// `asksFirst`: Sparkle's major upgrade (the appcast's minimumAutoupdateVersion, REL-423): the switch to the
    /// Developer ID, after which macOS asks for every permission again, so FERB asks before it even with automatic
    /// updates on (APP-903); Sparkle never installs a major upgrade in the background either.
    /// The owner's own check always offers what it found, even with automatic updates on (APP-946).
    func found(version: String, asksFirst: Bool = false, changes: [String] = []) {
        record("Found FERB \(version).", failed: false)
        lastVersion = version
        keep(changes: changes, for: version)
        foundVersion = version
        guard pendingInstall == nil, !prepared else { return }
        let asked = status == .checking
        status = asksFirst ? .asking(version) : automatic && !asked ? .quiet : .available(version)
    }

    /// The release's "what changed" lines, kept until FERB runs that version (cards.update, What changed).
    private func keep(changes: [String], for version: String) {
        guard let defaults, !changes.isEmpty else { return }
        var kept = defaults.dictionary(forKey: UpdatePlan.changesKey) as? [String: [String]] ?? [:]
        kept = kept.filter { $0.key == version }        // only the newest found version's lines are kept
        kept[version] = changes
        defaults.set(kept, forKey: UpdatePlan.changesKey)
    }

    /// The version FERB offers for the owner's click (the menu's entry, Settings' button), and whether it asks first.
    var offer: (version: String, asks: Bool)? {
        switch status {
        case .available(let version): return (version, false)
        case .asking(let version): return (version, true)
        default: return nil
        }
    }

    /// Settings' one update button: Install (Update Now for the signer switch) for an offer, a disabled "Checking…"
    /// while the owner's check runs, otherwise Check for Updates….
    enum Button: Equatable {
        case install(title: String)
        case checking
        case check

        var title: String {
            switch self {
            case .install(let title): return title
            case .checking: return "Checking…"
            case .check: return "Check for Updates…"
            }
        }
    }

    var button: Button {
        if let offer { return .install(title: offer.asks ? "Update Now" : "Install") }
        return status == .checking ? .checking : .check
    }

    func notFound() {
        record("FERB was up to date.", failed: false)
        guard pendingInstall == nil, !prepared else { return }
        status = .upToDate
    }

    /// Settings → Check for Updates…: a quiet check whose answer is Settings' line (APP-946). Nothing while one runs or
    /// while an update is already on its way in.
    func check() {
        guard status != .checking, pendingInstall == nil, !prepared else { return }
        guard let driver else { status = .checkFailed; return }
        status = .checking
        switch driver.checkQuietly() {
        case .started, .alreadyRunning: break           // the answer comes through found / notFound / aborted
        case .unavailable:
            record("Failed: FERB's updater didn't start.", failed: true)
            status = .checkFailed
        }
    }

    /// The version the last update session was about (found, downloaded, failed), for the menu's install entry.
    private(set) var lastVersion: String?

    /// The menu's "Install FERB <v>" (setup.updates.states): an offer, an update waiting for a task, or one that
    /// couldn't install.
    var menuInstall: (version: String, asks: Bool)? {
        if let offer { return offer }
        switch status {
        case .waiting(let version, _): return (version, false)
        case .failed: return lastVersion.map { ($0, false) }
        default: return nil
        }
    }

    /// Settings' Install or Update Now, or the menu's entry: for the offered update, Sparkle's window (APP-906); for one
    /// waiting for a task, installed now (the owner's choice cuts the task, as Quit and Install does); for one that
    /// couldn't install, offered once more.
    func install() {
        if case .waiting = status {
            installNow()
            return
        }
        guard offer != nil || menuInstall != nil, let driver else { return }
        ownerInstalling = true
        driver.installOffered()
    }

    /// An update waiting for a running task, installed now: FERB's daemon stops even with work running.
    func installNow() {
        guard case .waiting(let version, _) = status, pendingInstall != nil else { return }
        installTask?.cancel()
        installTask = Task { [weak self] in
            guard let self, await self.prepare(evenIfBusy: true) == .ready, let install = self.pendingInstall else { return }
            self.status = .installing(version)
            self.pendingInstall = nil
            install()
        }
    }

    // MARK: The download the owner chose, in Settings' row (settings.general: Downloading, Ready to install)

    /// Sparkle started downloading the update the owner chose to install.
    func downloadStarted() {
        status = .downloading(version: foundVersion ?? offer?.version ?? "", received: 0, total: 0)
    }

    /// How big the download is, once Sparkle knows.
    func downloadExpected(_ total: UInt64) {
        guard case .downloading(let version, let received, _) = status else { return }
        status = .downloading(version: version, received: received, total: total)
    }

    func downloadReceived(_ length: UInt64) {
        guard case .downloading(let version, let received, let total) = status else { return }
        status = .downloading(version: version, received: received + length, total: total)
    }

    /// Downloaded and checked: `reply(true)` installs and restarts, `reply(false)` leaves it for later. Sparkle's own
    /// window holds the same choice; whichever answers first is the answer.
    func downloaded(reply: @escaping (Bool) -> Void) {
        let version: String
        if case .downloading(let shown, _, _) = status { version = shown } else { version = foundVersion ?? "" }
        readyReply = reply
        status = .downloaded(version)
    }

    /// Settings' Install and Restart for a downloaded update.
    func installDownloaded() {
        guard let reply = readyReply else { return }
        readyReply = nil
        if case .downloaded(let version) = status { status = .installing(version) }
        reply(true)
    }

    /// The end of every Sparkle update session: a check that gave no other answer stops saying "Checking".
    func checkFinished() {
        if status == .checking { status = .quiet }
        if case .downloading = status { status = .quiet }
        if case .downloaded = status, readyReply == nil { status = .quiet }
        if pendingInstall == nil, !prepared { ownerInstalling = false }
    }

    /// Sparkle is ready to install `version`; `install` replaces FERB.app and relaunches it.
    @discardableResult
    func readyToInstall(version: String, install: @escaping () -> Void) -> Task<Void, Never> {
        record("FERB \(version) is downloaded and checked.", failed: false)
        readyReply = nil
        ownerInstalling = false
        lastVersion = version
        pendingVersion = version
        pendingInstall = install
        installTask?.cancel()
        let job = Task { [weak self] in
            if let self { await self.installWhenIdle() }
        }
        installTask = job
        return job
    }

    private func installWhenIdle() async {
        while let install = pendingInstall, !Task.isCancelled {
            let version = pendingVersion ?? ""
            switch await prepare(evenIfBusy: false) {
            case .ready:
                status = .installing(version)
                pendingInstall = nil
                install()
                return
            case .waiting(let work):
                // said again only when the work changes (the notch's line is said once per list)
                let waiting = Status.waiting(version: version, work: work)
                if status != waiting { status = waiting }
                try? await Task.sleep(for: retryInterval)
            }
        }
    }

    /// Asks FERB's daemon to stop for the update; `.ready` means it stopped (or wasn't running).
    func prepare(evenIfBusy: Bool) async -> UpdatePlan.Prepared {
        var params: [String: Any] = ["version": pendingVersion ?? ""]
        if evenIfBusy { params["even_if_busy"] = true }
        do {
            let outcome = UpdatePlan.prepared(try await rpc.call("update.prepare", params: params))
            if outcome == .ready {
                prepared = true
                await waitForDaemonExit()
            }
            return outcome
        } catch DaemonRPCError.unavailable {
            prepared = true                              // FERB isn't running: no task can be
            return .ready
        } catch {
            NSLog("FERB update: task.running failed: %@", String(describing: error))   // the reason to the log only
            return .waiting(["FERB couldn't say whether a task is running."])
        }
    }

    /// Until FERB's socket is gone (its shutdown ends by closing it), at most `exitWait`.
    private func waitForDaemonExit() async {
        let clock = ContinuousClock()
        let end = clock.now.advanced(by: exitWait)
        while clock.now < end {
            do { _ = try await rpc.call("ping", params: [:]) } catch { return }
            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    /// Sparkle gave up: an unreachable feed, a failed download, a refused signature or certificate, a failed install.
    /// Always recorded, a scheduled background check's included (APP-658); the status line changes only for an
    /// install FERB had armed or stopped for.
    /// The owner's own check that failed says so plainly (APP-946); an install the owner chose says so in the chat too.
    func aborted(_ message: String) {
        record("Failed: \(message)", failed: true)
        let stoppedFERB = prepared
        if stoppedFERB { restartDaemon() }               // stopped for nothing: start it again now
        if stoppedFERB || pendingInstall != nil || ownerInstalling {
            status = .failed(message)
        } else if status == .checking {
            status = .checkFailed
        }
        if ownerInstalling { onInstallFailed(UpdatePlan.installFailedLine) }
        ownerInstalling = false
        prepared = false
        pendingInstall = nil
        readyReply = nil
        installTask?.cancel()
    }

    /// The owner quits FERB.app while Sparkle waits to install on quit: only with nothing running, unless they choose
    /// Quit and Install. `reply(true)` lets the quit go on.
    func beforeQuit(_ reply: @escaping (Bool) -> Void) {
        guard installArmed, !prepared else { reply(true); return }
        Task {
            switch await prepare(evenIfBusy: false) {
            case .ready:
                reply(true)
            case .waiting(let work):
                if confirmQuit(pendingVersion ?? "", work) {
                    _ = await prepare(evenIfBusy: true)
                    reply(true)
                } else {
                    reply(false)
                }
            }
        }
    }

    static func askBeforeQuitting(version: String, work: [String]) -> Bool {
        let alert = NSAlert()
        alert.messageText = "FERB \(version) is ready to install"
        alert.informativeText = "FERB is still working on: " + work.joined(separator: "; ") +
            ". Quitting now stops it and installs the update; you can ask FERB to pick it up again after."
        alert.addButton(withTitle: "Keep FERB Open")
        alert.addButton(withTitle: "Quit and Install")
        return AppWindowPresentation.runModal(alert) == .alertSecondButtonReturn    // on this Space (APP-796)
    }
}
