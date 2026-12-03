import AppKit
import NotchCore
import ServiceManagement

/// Insomnia mode's root helper as macOS knows it (APP-986): an SMAppService daemon for FERB.app's bundled
/// Contents/Library/LaunchDaemons/com.ferb.power.plist, running Contents/Helpers/ferb-power. Tests stand in their own;
/// nothing real is registered there.
@MainActor
protocol PowerHelperRegistering: AnyObject {
    var status: ServiceStatus { get }
    /// The bundle carries the helper: its plist and its program are on disk.
    var inBundle: Bool { get }
    /// The bundled definition registered (already registered counts as done).
    func register() throws
    /// That registration removed, waited for.
    func unregister() async throws
    func openLoginItems()
}

@MainActor
final class PowerHelperService: PowerHelperRegistering {
    private let service = SMAppService.daemon(plistName: PowerHelperPlan.plistName)
    private let bundle: URL

    init(bundle: URL = Bundle.main.bundleURL) { self.bundle = bundle }

    var status: ServiceStatus {
        switch service.status {
        case .enabled: return .enabled
        case .requiresApproval: return .requiresApproval
        case .notFound: return .notFound
        case .notRegistered: return .notRegistered
        @unknown default: return .notRegistered
        }
    }

    var inBundle: Bool {
        let files = FileManager.default
        return files.fileExists(atPath: bundle.appendingPathComponent("Contents/Library/LaunchDaemons/"
                                                                      + PowerHelperPlan.plistName).path)
            && files.fileExists(atPath: bundle.appendingPathComponent("Contents/Helpers/ferb-power").path)
    }

    func register() throws {
        do {
            try service.register()
        } catch let error as NSError where error.code == kSMErrorAlreadyRegistered {
            return
        }
    }

    func unregister() async throws { try await service.unregister() }

    func openLoginItems() { SMAppService.openSystemSettingsLoginItems() }
}

/// FERB.app's part with the helper: registered when insomnia mode is turned on (the Mac's warning, or any mode
/// session the daemon reports on), what the warning says about a closed lid, and Uninstall. Every attempt is logged and
/// told to the daemon (`insomnia.report {"event": "helper"}`), errors with their words; registering never blocks the
/// start.
@MainActor
final class PowerHelper {
    private let registrar: PowerHelperRegistering
    /// Sends one `insomnia.report`; the app sends it to the daemon (tests record it).
    private let report: @MainActor ([String: Any]) async -> Void
    /// Where an attempt's line goes (NSLog; tests stand in their own).
    var log: (String) -> Void = { NSLog("%@", $0) }

    /// How often macOS's status is read again while a start waits for the owner's OK (tests stand in their own).
    var pollPause: @Sendable () async -> Void = { try? await Task.sleep(for: .seconds(3)) }

    init(registrar: PowerHelperRegistering, report: @escaping @MainActor ([String: Any]) async -> Void) {
        self.registrar = registrar
        self.report = report
        // APP-1162: back from System Settings, FERB.app looks again at once while a start waits
        activation = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification,
                                                            object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { guard let self else { return }; Task { await self.appBecameActive() } }
        }
    }

    deinit {
        if let activation { NotificationCenter.default.removeObserver(activation) }
    }

    nonisolated(unsafe) private var activation: NSObjectProtocol?

    /// Registers when the bundle carries the helper and macOS doesn't list it; logs and reports what happened (the
    /// state read again after a registration). Returns what a closed lid does now.
    @discardableResult
    func attempt() async -> PowerHelperPlan.ClosedLid {
        let inBundle = registrar.inBundle
        var params: [String: Any] = ["event": "helper"]
        if !inBundle {
            params["state"] = "not_in_bundle"
            log("FERB power helper: not in this bundle, not registered")
        } else if PowerHelperPlan.registers(registrar.status, inBundle: true) {
            do {
                try registrar.register()
                params["state"] = PowerHelperPlan.reported(registrar.status)
                log("FERB power helper: registered, now \(params["state"] ?? "")")
            } catch {
                let words = PowerHelperPlan.describe(error)
                params["error"] = words                         // the journal's, never shown as the line
                // decision: APP-1162 — macOS refusing it (EPERM, denied by the user, or waiting for his switch) is a
                // wait for the owner's OK, said in plain words everywhere, never the error's
                if PowerHelperPlan.refused(error) || registrar.status == .requiresApproval {
                    params["state"] = "requires_approval"
                    log("FERB power helper: macOS refused it, waiting for the owner's OK: " + words)
                } else {
                    params["state"] = "failed"
                    log("FERB power helper: register failed: " + words)
                }
            }
        } else {
            params["state"] = PowerHelperPlan.reported(registrar.status)
        }
        await report(params)
        return PowerHelperPlan.closedLid(registrar.status, inBundle: inBundle)
    }

    /// Before the warning shows (the owner turning the mode on from the Mac).
    func prepare() async -> PowerHelperPlan.ClosedLid { await attempt() }

    func openLoginItems() { registrar.openLoginItems() }

    /// The session last tried (its `since`).
    private(set) var triedSession: String?

    /// The waiting start Login Items was opened for (its `waiting_since`).
    private(set) var openedFor: String?
    private var watching: Task<Void, Never>?

    /// Every status from the daemon: a session that is on tries once, whoever started it, while the daemon doesn't
    /// have the helper ready; macOS shows its own notice. A start waiting for the owner's OK (APP-1162) opens Login
    /// Items once, by itself, and is watched until he allows it.
    func modeChanged(_ status: InsomniaStatus) async {
        if status.waiting {
            if let since = status.waitingSince, since != openedFor {
                openedFor = since
                log("FERB power helper: a start waits for the owner's OK, Login Items opened")
                registrar.openLoginItems()
            }
            watchWhileWaiting()
        } else {
            watching?.cancel()
            watching = nil
        }
        guard PowerHelperPlan.triesForSession(status, tried: triedSession) else { return }
        triedSession = status.since
        await attempt()
    }

    /// FERB.app became active (the owner back from System Settings): while a start waits, macOS is asked again now.
    func appBecameActive() async {
        guard watching != nil else { return }
        await attempt()
    }

    /// While a start waits, macOS's status is read every few seconds; a change is tried and told to the daemon, which
    /// starts the mode once the helper is allowed. One macOS doesn't list (it refused the registration) is registered
    /// again every `retryEvery` reads, since turning FERB on in Login Items may not change that status by itself.
    private func watchWhileWaiting() {
        guard watching == nil else { return }
        let first = registrar.status
        watching = Task { [weak self] in
            var seen = first
            var reads = 0
            while !Task.isCancelled {
                guard let pause = self?.pollPause else { return }
                await pause()
                guard !Task.isCancelled, let self else { return }
                let now = self.registrar.status
                reads += 1
                if now != seen || (!now.listed && reads % Self.retryEvery == 0) {
                    seen = now
                    await self.attempt()
                }
            }
        }
    }

    static let retryEvery = 10

    /// Uninstall's step, like the background service's (APP-5): the helper unregistered, waited for and checked. Nil
    /// when macOS lists none afterwards, else why not (nothing is uninstalled then).
    func unregisterForUninstall() async -> String? {
        guard registrar.status.listed else { return nil }
        do { try await registrar.unregister() } catch {
            NSLog("FERB uninstall: unregistering the helper failed: %@", String(describing: error))   // MAC-22: the log only
            return InsomniaWords.helperNotRemoved(nil)
        }
        return registrar.status.listed ? InsomniaWords.helperNotRemoved(nil) : nil
    }
}
