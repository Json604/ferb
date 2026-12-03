import AppKit
import AVFoundation
import CryptoKit
import Foundation
import NotchCore
import Security
import ServiceManagement
@preconcurrency import Speech
import UserNotifications

/// Runs FERB.app's own `ferb` command for setup (L34 C): the background service (`setup --service [--update]`) and
/// FERB's Codex sign-in (`setup --codex-login`). One at a time; output arrives line by line.
@MainActor
protocol SetupCommandRunning: AnyObject {
    var isRunning: Bool { get }
    func run(_ arguments: [String], line: @escaping (String) -> Void, done: @escaping (Int32) -> Void) -> Bool
    func cancel()
}

/// FERB.app's own permissions: Notifications, and Microphone with Speech Recognition (dictation).
@MainActor
protocol AppPermissionsProviding: AnyObject {
    func notifications() async -> GrantStatus
    func requestNotifications() async -> GrantStatus
    func microphone() -> GrantStatus
    func requestMicrophone() async -> GrantStatus
    /// Which pane to open while the microphone row is off: "microphone" or "speech_recognition".
    var microphoneDeniedPane: String { get }
    /// Location (SENSE-420, the ninth permission): FERB.app holds it and tells the daemon the city.
    func location() -> GrantStatus
    func requestLocation() async -> GrantStatus
}

@MainActor
protocol SystemOpening: AnyObject {
    func open(_ url: URL)
    func reveal(_ path: String)
}

@MainActor
protocol APIKeyStoring {
    func store(provider: APIProvider, key: String) async -> Bool
    /// The provider's Keychain item deleted; true when none is left.
    func remove(provider: APIProvider) async -> Bool
}

@MainActor
protocol DaemonServicing: AnyObject {
    func restart() async -> Bool
    /// Starts the service if it isn't running; a running one (even one still starting) is left alone.
    func start() async -> Bool
}

/// FERB's background service as macOS knows it. The Rust build registers it itself (SMAppService, DMN-593) and in no
/// other way; it is listed under Login Items → Allow in the Background, where the owner can switch it off. The Python
/// build's is a user LaunchAgent that `ferb setup --service` writes and loads (DMN-513), and any SMAppService
/// registration a 2026-11 build left is unregistered once before its setup.
@MainActor
protocol BackgroundServiceManaging: AnyObject {
    /// An SMAppService registration of FERB's plist, as macOS lists it, unless launchd runs FERB's LaunchAgent under
    /// the label (APP-683).
    var registration: ServiceStatus { get }
    /// macOS's status for FERB.app's own registration, as reported (DMN-593).
    var status: ServiceStatus { get }
    /// FERB.app's bundled definition registered (already registered counts as done); the owner's Login Items switch
    /// throws AppServicePlan.DeniedByUser, anything else its error.
    func register() throws
    /// That registration removed, waited for; nothing when macOS lists none.
    func unregister() async throws
    /// The owner switched FERB's service off in Login Items: launchd lists com.ferb.daemon as disabled, or FERB.app's
    /// own registration waits for the owner's OK.
    func switchedOff() async -> Bool
    func openLoginItems()
    /// launchd can't start FERB's job (`LaunchctlPlan.spawnFailure` of `launchctl print`): its words, nil otherwise.
    func spawnFailure() -> String?
}

/// SMAppService.agent for Contents/Library/LaunchAgents/com.ferb.daemon.plist (the Rust build registers it, DMN-593;
/// the Python build unregisters a 2026-11 build's) and launchd's list of switched-off services.
@MainActor
final class LaunchAgentService: BackgroundServiceManaging {
    private let service = SMAppService.agent(plistName: ServicePlan.plistName)
    private let launchAgent = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/LaunchAgents/\(ServicePlan.plistName)").path
    /// This app registers the service itself (InAppService.thisApp).
    private let inApp: Bool

    init(inApp: Bool = InAppService.thisApp) { self.inApp = inApp }

    var status: ServiceStatus {
        switch service.status {
        case .enabled: return .enabled
        case .requiresApproval: return .requiresApproval
        case .notFound: return .notFound
        case .notRegistered: return .notRegistered
        @unknown default: return .notRegistered
        }
    }

    func register() throws {
        do {
            try service.register()
        } catch let error as NSError where error.code == kSMErrorAlreadyRegistered {
            return
        } catch let error as NSError where error.code == kSMErrorLaunchDeniedByUser {
            throw AppServicePlan.DeniedByUser()
        }
    }

    /// An SMAppService registration only (APP-683): SMAppService also reports FERB's own LaunchAgent job as enabled,
    /// and unregistering that boots the running daemon out.
    var registration: ServiceStatus {
        let reported = status
        guard reported.listed else { return reported }
        let printed = Self.launchdJob()
        let agentNamesLabel = (try? Data(contentsOf: URL(fileURLWithPath: launchAgent))).flatMap {
            try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any]
        }?["Label"] as? String == LaunchctlPlan.label
        return ServiceStatus.retired(reported: reported, loaded: printed != nil,
                                     loadedFrom: printed.flatMap(LaunchctlPlan.loadedPath), launchAgent: launchAgent,
                                     launchAgentExists: agentNamesLabel)
    }

    /// `launchctl print gui/<uid>/com.ferb.daemon` (it only reads launchd's state); nil when launchd has no such job.
    private static func launchdJob() -> String? {
        let launchctl = Process()
        launchctl.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        launchctl.arguments = ["print", "gui/\(getuid())/\(LaunchctlPlan.label)"]
        let pipe = Pipe()
        launchctl.standardOutput = pipe
        launchctl.standardError = FileHandle.nullDevice
        do { try launchctl.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        launchctl.waitUntilExit()
        return launchctl.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
    }

    func unregister() async throws {
        guard registration.listed else { return }
        try await service.unregister()
    }

    func spawnFailure() -> String? { Self.launchdJob().flatMap(LaunchctlPlan.spawnFailure) }

    /// `launchctl print-disabled gui/<uid>` only reads launchd's state.
    func switchedOff() async -> Bool {
        if inApp && service.status == .requiresApproval { return true }
        let output: String = await Task.detached {
            let launchctl = Process()
            launchctl.executableURL = URL(fileURLWithPath: "/bin/launchctl")
            launchctl.arguments = ["print-disabled", "gui/\(getuid())"]
            let pipe = Pipe()
            launchctl.standardOutput = pipe
            launchctl.standardError = FileHandle.nullDevice
            do { try launchctl.run() } catch { return "" }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            launchctl.waitUntilExit()
            return String(decoding: data, as: UTF8.self)
        }.value
        return LaunchctlPlan.disabled(output)
    }

    func openLoginItems() { SMAppService.openSystemSettingsLoginItems() }
}

extension BackgroundServiceManaging {
    /// Uninstall's first step: FERB's registration unregistered from macOS, waited for and checked (`ferb uninstall`
    /// then removes the rest). Nil when macOS lists none, else why not (`ferb
    /// uninstall` then doesn't run: macOS would keep starting FERB).
    func unregisterForUninstall() async -> String? {
        do { try await unregister() } catch {
            // MAC-22 (APP-1165): macOS's own words go to the log, never on screen
            NSLog("FERB uninstall: unregistering the background service failed: %@", String(describing: error))
            return "macOS didn't turn off FERB's background service, so nothing was uninstalled. Try again, or turn " +
                "FERB off in System Settings → General → Login Items first."
        }
        if !registration.listed { return nil }
        return "macOS still lists FERB's background service as on, so nothing was uninstalled. Try again, or turn " +
            "FERB off in System Settings → General → Login Items first."
    }
}

/// Who signed this FERB.app (T-27), read from its own signature as Security reports it: the Developer ID team, else
/// the SHA-1 of its signing certificate (FERB's self-made release certificate), else ad-hoc. The same words as the
/// setup record's `signer` (ferb/device/install.py `Installer.signer`).
enum OwnSignature {
    static func signer(of bundle: URL = Bundle.main.bundleURL) -> String {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(bundle as CFURL, [], &code) == errSecSuccess, let code else { return "adhoc" }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let facts = info as? [String: Any] else { return "adhoc" }
        let team = facts[kSecCodeInfoTeamIdentifier as String] as? String
        let leaf = (facts[kSecCodeInfoCertificates as String] as? [SecCertificate])?.first.map { certificate in
            Insecure.SHA1.hash(data: SecCertificateCopyData(certificate) as Data)
                .map { String(format: "%02x", $0) }.joined()
        }
        return Signer.words(team: team, leafSHA1: leaf)
    }
}

enum AppBundle {
    /// Only an app bundle has a notification center (a `swift run` build has none).
    static var isApp: Bool { Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil }
}

/// Whether this FERB.app registers its own background service (AppServicePlan.registersInApp, DMN-593), read from
/// what the bundle holds: a packaged FERB.app (its `ferb` program and the agent app) with no Python inside is the Rust
/// build, whoever signed it. Read once.
enum InAppService {
    static let thisApp: Bool = holds(Bundle.main.bundleURL.resolvingSymlinksInPath())

    static func holds(_ bundle: URL) -> Bool {
        let files = FileManager.default
        let packaged = bundle.pathExtension == "app"
            && files.isExecutableFile(atPath: bundle.appendingPathComponent("Contents/Resources/bin/ferb").path)
            && files.isExecutableFile(atPath: bundle.appendingPathComponent(
                "Contents/Helpers/FERB.app/Contents/MacOS/FERB").path)
        let python = files.fileExists(atPath: bundle.appendingPathComponent("Contents/Resources/python").path)
        return AppServicePlan.registersInApp(packaged: packaged, holdsPython: python)
    }
}

/// The bundled `ferb` command, run from FERB.app's own Python. Quitting FERB stops it; `ferb setup` finishes
/// reinstalling the background service first (`_finish_install`). Setup never waits for an answer here (stdin is empty).
@MainActor
final class SetupCommand: SetupCommandRunning {
    private let launcher: URL
    private var process: Process?
    private var decoder = ConsoleDecoder()
    private var splitter = LineSplitter()
    private var outputEnded = false
    private var exitStatus: Int32?
    private var onLine: ((String) -> Void)?
    private var onDone: ((Int32) -> Void)?

    init(launcher: URL) { self.launcher = launcher }

    var isRunning: Bool { process != nil }

    func run(_ arguments: [String], line: @escaping (String) -> Void, done: @escaping (Int32) -> Void) -> Bool {
        guard process == nil else { return false }
        signal(SIGPIPE, SIG_IGN)
        decoder = ConsoleDecoder()
        splitter = LineSplitter()
        outputEnded = false
        exitStatus = nil
        onLine = line
        onDone = done
        let child = Process()
        child.executableURL = launcher
        child.arguments = arguments
        var environment = ProcessInfo.processInfo.environment
        environment["PYTHONUNBUFFERED"] = "1"
        // `setup --service` and `--cleanup` move to a session of their own, so FERB quitting can't cut a bootout and
        // bootstrap in half (ferb/cli own_session, DMN-537); a quit still reaches them as cancel's SIGTERM.
        environment["FERB_OWN_SESSION"] = "1"
        child.environment = environment
        let pipe = Pipe()
        child.standardOutput = pipe
        child.standardError = pipe
        child.standardInput = FileHandle.nullDevice
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil }
            DispatchQueue.main.async { self?.receive(data) }
        }
        child.terminationHandler = { [weak self] finished in
            let status = finished.terminationStatus
            DispatchQueue.main.async {
                self?.exitStatus = status
                self?.finishIfDone()
            }
        }
        do {
            try child.run()
        } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            onLine = nil
            onDone = nil
            return false
        }
        process = child
        return true
    }

    func cancel() {
        if let process, process.isRunning { process.terminate() }
    }

    private func receive(_ data: Data) {
        if data.isEmpty {
            outputEnded = true
            finishIfDone()
            return
        }
        for text in splitter.append(decoder.append(data)) { onLine?(text) }
    }

    private func finishIfDone() {
        guard outputEnded, let status = exitStatus, process != nil else { return }
        if let rest = splitter.finish() { onLine?(rest) }
        process = nil
        let done = onDone
        onLine = nil
        onDone = nil
        done?(status)
    }
}

/// FERB.app's own grants, read and requested by FERB.app itself.
@MainActor
final class SystemAppPermissions: AppPermissionsProviding {
    private var center: UNUserNotificationCenter? { AppBundle.isApp ? UNUserNotificationCenter.current() : nil }

    func notifications() async -> GrantStatus {
        guard let center else { return .unknown }
        return Self.grant(await center.notificationSettings().authorizationStatus)
    }

    func requestNotifications() async -> GrantStatus {
        guard let center else { return .unknown }
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
        return await notifications()
    }

    func microphone() -> GrantStatus {
        GrantStatus.both(Self.grant(AVCaptureDevice.authorizationStatus(for: .audio)),
                         Self.grant(SFSpeechRecognizer.authorizationStatus()))
    }

    var microphoneDeniedPane: String {
        Self.grant(AVCaptureDevice.authorizationStatus(for: .audio)) == .denied ? "microphone" : "speech_recognition"
    }

    func location() -> GrantStatus { AppBundle.isApp ? SystemLocationSource.shared.status : .unknown }

    func requestLocation() async -> GrantStatus {
        guard AppBundle.isApp else { return .unknown }
        return await SystemLocationSource.shared.requestAuthorization()
    }

    func requestMicrophone() async -> GrantStatus {
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            _ = await AVCaptureDevice.requestAccess(for: .audio)
        }
        if SFSpeechRecognizer.authorizationStatus() == .notDetermined {
            _ = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
            }
        }
        return microphone()
    }

    static func grant(_ status: UNAuthorizationStatus) -> GrantStatus {
        switch status {
        case .authorized, .provisional: return .granted
        case .denied: return .denied
        case .notDetermined: return .notDetermined
        @unknown default: return .unknown
        }
    }

    static func grant(_ status: AVAuthorizationStatus) -> GrantStatus {
        switch status {
        case .authorized: return .granted
        case .denied, .restricted: return .denied
        case .notDetermined: return .notDetermined
        @unknown default: return .unknown
        }
    }

    static func grant(_ status: SFSpeechRecognizerAuthorizationStatus) -> GrantStatus {
        switch status {
        case .authorized: return .granted
        case .denied, .restricted: return .denied
        case .notDetermined: return .notDetermined
        @unknown default: return .unknown
        }
    }
}

@MainActor
final class SystemOpener: SystemOpening {
    func open(_ url: URL) { NSWorkspace.shared.open(url) }
    func reveal(_ path: String) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
}

/// An API key goes from the setup window to FERB's daemon over FERB.app's signed connection (`keys.store`, APP_ONLY),
/// which stores it through FERB's signed secret helper (GATE-543: an item `security` writes trusts /usr/bin/security,
/// which any program can run to read it). Never an argument, a log or FERB's settings; the field never keeps it.
@MainActor
struct DaemonAPIKeyStore: APIKeyStoring {
    let rpc: DaemonRPCTransport

    func store(provider: APIProvider, key: String) async -> Bool {
        guard APIKeyEntry.isStorable(key) else { return false }
        let reply = try? await rpc.call("keys.store", params: ["provider": provider.rawValue, "key": key], wait: 30)
        return reply?["stored"] as? Bool == true
    }

    /// The owner's Remove key (APP-792): the daemon deletes it through the helper (an older item too).
    func remove(provider: APIProvider) async -> Bool {
        let reply = try? await rpc.call("keys.delete", params: ["provider": provider.rawValue], wait: 30)
        return reply?["removed"] as? Bool == true
    }
}

/// FERB's background service through launchd (`LaunchctlPlan`): restarted after a Screen Recording or Full Disk Access
/// grant (macOS applies those to a new process), and by the menu's Restart (Phase D). Running tasks stop. FERB.app's own
/// registration (the Rust build, DMN-593) is only kickstarted; a job launchd lacks or can't start is registered again
/// by the app (SetupModel.repairService), never loaded from a plist. The Python build's LaunchAgent (DMN-513) is loaded
/// again from its plist when launchd has no job to restart.
@MainActor
final class DaemonService: DaemonServicing {
    private let plist = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/LaunchAgents/com.ferb.daemon.plist")
    private let inApp: Bool

    init(inApp: Bool = InAppService.thisApp) { self.inApp = inApp }

    func restart() async -> Bool {
        let launchAgent = !inApp && FileManager.default.fileExists(atPath: plist.path) ? plist.path : nil
        for command in LaunchctlPlan.restart(uid: getuid(), launchAgent: launchAgent)
        where await Self.launchctl(command) == 0 { return true }
        return false
    }

    /// `launchctl kickstart` without -k: launchd starts the job only when it isn't running. Since DMN-619 launchd itself
    /// starts a daemon again after any stop FERB didn't make (a SIGTERM from macOS's "Quit & Reopen" included); this
    /// covers the rest: FERB's own stop that wasn't followed by its start, an older build's daemon.
    func start() async -> Bool {
        await Self.launchctl(LaunchctlPlan.start(uid: getuid())) == 0
    }

    /// Settings' Turn FERB off until I open it again (TurnOffPlan, APP-1110): the off file in FERB's home, then
    /// launchd's SIGTERM, waited for up to 15 s. The daemon's stop is then FERB's own (exit 0), so launchd leaves it;
    /// the phone link's helper and the browsers' relays end with it. A daemon slower than that still stops as FERB's
    /// own. False only when the off file couldn't be written (nothing was stopped).
    func turnOff() async -> Bool {
        guard let home = accountFerbHome() else { return false }
        let off = URL(fileURLWithPath: home).appendingPathComponent(TurnOffPlan.offFile)
        do { try Data().write(to: off) } catch { return false }
        guard TurnOffPlan.pid(await Self.printed()) != nil else { return true }
        _ = await Self.launchctl(TurnOffPlan.stop(uid: getuid()))
        let end = Date().addingTimeInterval(15)
        while Date() < end, TurnOffPlan.pid(await Self.printed()) != nil {
            try? await Task.sleep(for: .milliseconds(250))
        }
        return true
    }

    /// FERB.app opens: a turn-off by Settings ends here, before anything reads or starts the service (APP-1110).
    static func turnBackOn() {
        guard let home = accountFerbHome() else { return }
        try? FileManager.default.removeItem(atPath: home + "/" + TurnOffPlan.offFile)
    }

    /// `launchctl print gui/<uid>/<label>`'s words ("" when launchd has no such job).
    private static func printed() async -> String {
        await Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
            process.arguments = ["print", "gui/\(getuid())/\(LaunchctlPlan.label)"]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            do { try process.run() } catch { return "" }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return process.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : ""
        }.value
    }

    private static func launchctl(_ arguments: [String]) async -> Int32 {
        await Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
            process.arguments = arguments
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            do { try process.run() } catch { return -1 }
            process.waitUntilExit()
            return process.terminationStatus
        }.value
    }
}
