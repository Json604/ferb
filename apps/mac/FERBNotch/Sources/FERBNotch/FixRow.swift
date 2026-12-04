import AppKit
import FerbKit
import NotchCore
import os
import SwiftUI

// APP-1165: where FERB says something failed or is blocked, the fix is a button beside it. One row draws a fix's
// buttons wherever one shows (an answer, a later answer, the line above the composer, keep-awake's lines), and one
// performer does what each kind says.

/// What pressing one of a fix's buttons has done so far, under one answer or line (live state only).
struct FixPress: Equatable {
    /// `switched`: another service took the role; the line said in the buttons' place (re.notch.trouble, "Switched").
    enum Phase: Equatable { case working, sent, failed(String), switched(String) }
    let button: String
    var phase: Phase
    var isSwitched: Bool { if case .switched = phase { return true } else { return false } }
}

/// The fix beside the amber line above the composer, shown only while that line says `words`.
struct PromptFix: Equatable {
    let words: String
    let buttons: [FixButton]
    /// What Send Again sends.
    var message: FixMessage?
}

/// The acts a fix's buttons reach outside the chat. Application wires FERB's window and Settings → AI, the coordinator
/// its Restart FERB; tests record them.
@MainActor
struct FixActions {
    var openURL: (URL) -> Void = { NSWorkspace.shared.open($0) }
    var openSettings: ((SettingsTab, SettingsInside?) -> Void)?
    /// Settings → AI's sign-in for a service (Claude's `runtimes.sign_in`, ChatGPT's own sign-in), its page shown.
    var signIn: ((String) -> Void)?
    /// Settings → AI at a provider's key: its page when a key is saved, else Add a provider.
    var addKey: ((String) -> Void)?
    var restart: (() -> Void)?
    /// The offered update, installed as the menu's Install does.
    var installUpdate: (() -> Void)?
}

/// The words a fix's buttons say while and after they act (their labels are FERB's own, from the engine).
enum FixWords {
    static let sent = "Sent"
    static let notSent = "Not sent"
    static let notSwitched = "Couldn’t switch"
    static let notPaired = "Didn’t pair"
    static let notOpened = "Couldn’t open"
    static let stillStopped = "Still stopped"

    /// The service a Use button names ("Use Codex": Codex).
    static func service(_ button: FixButton) -> String {
        button.label.hasPrefix("Use ") ? String(button.label.dropFirst(4)) : button.label
    }
    static func switching(to service: String) -> String { "Switching to \(service)…" }
    static func switched(to service: String) -> String { "FERB uses \(service) now. Send your request again to retry it." }

    static func working(_ act: FixButton.Act) -> String {
        switch act {
        case .resend, .send: return "Sending"
        case .useRuntime: return "Switching"
        case .openExtension(_, _, let pair): return pair ? "Pairing" : "Opening"
        case .restart: return "Restarting"
        case .liftStop: return "Lifting"
        case .installUpdate: return "Installing"
        case .temporaryChat: return "Trying"
        case .openPane, .openSettings, .signIn, .addKey, .showTasks: return "Opening"
        }
    }

    /// Mac-local buttons, in FERB's words (Title Case; "…" when it opens a window).
    static let tryAgain = Fix.tryAgain
    static let sendAgain = "Send Again"
    static let showTasks = "Show Tasks"
    static let restart = "Restart FERB"
    static let liftStop = "Lift Stop"
    static let openLoginItems = "Open Login Items…"
}

/// The buttons of one fix, in the kit's style: each shows it is working the moment it is pressed, the others wait,
/// and once one sent the message again only it stays, saying so.
struct FixButtons: View {
    let buttons: [FixButton]
    let key: String
    var message: FixMessage?
    @ObservedObject var model: NotchModel
    /// Whether the row takes the width it is given (under an answer), or only its buttons' (beside a line).
    var fills = true

    var body: some View {
        let shown = model.shownFix(buttons, key: key)
        if case .switched(let words)? = model.fixPresses[key]?.phase {
            HStack(spacing: Space.s) {
                Text(words).ink(.note, .dim).fixedSize(horizontal: false, vertical: true).transition(.opacity)
                if fills { Spacer(minLength: 0) }
            }
        } else if !shown.isEmpty {
            HStack(spacing: Space.s) {
                // the fix first and filled, the rest beside it (re.notch.trouble "Couldn’t", re.window.request)
                ForEach(shown) { button in
                    // RS-G40: results, cards and the notch say the lab's "Try again"; the engine's one label for
                    // it is "Try Again", which Settings' own rows keep
                    ActionButton(button.id == "retry" ? "Try again" : button.label, phase: model.fixPhase(button, key: key),
                                 rank: button.id == shown.first?.id ? .primary : .regular, compact: true) {
                        model.perform(button, key: key, message: message)
                    }
                    .disabled(model.fixBusy(key) && model.fixPresses[key]?.button != button.id)
                }
                if fills { Spacer(minLength: 0) }
            }
        }
    }
}

/// The fix beside an answer (a turn's or a later one's), whatever its status.
struct FixRow: View {
    let fix: Fix
    let turn: ConversationTurn
    @ObservedObject var model: NotchModel

    var body: some View {
        let message = turn.resendable()
        FixButtons(buttons: fix.buttons(resends: message != nil), key: NotchModel.fixKey(turn), message: message,
                   model: model)
            .padding(.top, 2)
    }
}

/// The fix beside the amber line above the composer, while the line says its words.
struct PromptFixRow: View {
    @ObservedObject var model: NotchModel

    var body: some View {
        if let fix = model.promptFix, fix.words == model.promptError {
            FixButtons(buttons: fix.buttons, key: "prompt|" + fix.words, message: fix.message, model: model, fills: false)
                .fixedSize()
        }
    }
}

@MainActor
extension NotchModel {
    private static let fixLog = Logger(subsystem: "com.ferb.FERB", category: "fix")

    /// The key of the answer a fix is under: its turn and its words (a later answer shares its turn's id).
    static func fixKey(_ turn: ConversationTurn) -> String { "\(turn.id.uuidString)|\(turn.answer.hashValue)" }

    /// The buttons that show now: those this Mac can do; once one sent the message again, only that one.
    func shownFix(_ buttons: [FixButton], key: String) -> [FixButton] {
        let doable = buttons.filter {
            ($0.act != .restart || fixActions.restart != nil) && ($0.act != .installUpdate || fixActions.installUpdate != nil)
        }
        guard let press = fixPresses[key], press.phase == .sent || press.isSwitched else { return doable }
        return doable.filter { $0.id == press.button }
    }

    func fixPhase(_ button: FixButton, key: String) -> ActionPhase {
        guard let press = fixPresses[key], press.button == button.id else { return .idle }
        switch press.phase {
        case .working:
            if case .useRuntime = button.act { return .working(FixWords.switching(to: FixWords.service(button))) }
            return .working(FixWords.working(button.act))
        case .sent: return .done(FixWords.sent)
        case .failed(let words): return .failed(words)
        case .switched(let words): return .done(words)
        }
    }

    /// One of that line's buttons is under way: the others wait for it.
    func fixBusy(_ key: String) -> Bool { fixPresses[key]?.phase == .working }

    /// Every fix's one performer. The press shows at once; a press while one is under way, or after the message went
    /// again, does nothing. A fix never answers a question, and lifts a stop only on this press.
    func perform(_ button: FixButton, key: String, message: FixMessage?) {
        if let press = fixPresses[key], press.phase == .working || press.phase == .sent || press.isSwitched { return }
        let pressed = FixPress(button: button.id, phase: .working)
        fixPresses[key] = pressed
        Task { @MainActor [weak self] in
            guard let self else { return }
            switch await self.act(button.act, message: message) {
            case .sent:
                self.fixPresses[key] = FixPress(button: button.id, phase: .sent)
            case .switched:
                self.fixPresses[key] = FixPress(button: button.id, phase: .switched(FixWords.switched(to: FixWords.service(button))))
            case .done:
                try? await Task.sleep(for: .seconds(1))
                if self.fixPresses[key] == pressed { self.fixPresses[key] = nil }
            case .failed(let words):
                let failed = FixPress(button: button.id, phase: .failed(words))
                self.fixPresses[key] = failed
                try? await Task.sleep(for: .seconds(4))
                if self.fixPresses[key] == failed { self.fixPresses[key] = nil }
            }
        }
    }

    enum FixResult: Equatable { case sent, done, failed(String), switched }

    /// What one button does; the reason for a failure goes to the log, never on screen.
    func act(_ act: FixButton.Act, message: FixMessage?) async -> FixResult {
        switch act {
        case .resend:
            guard let message else { return .failed(FixWords.notSent) }
            return await sendAgainNow(message) ? .sent : .failed(FixWords.notSent)
        case .useRuntime(let runtime, let role):
            // ORCH-315: the role that failed uses this service from its next call; then the message goes again
            var params: [String: Any] = ["runtime": runtime]
            if let role { params["roles"] = [role] }
            do {
                let reply = try await rpc.call("runtimes.use", params: params)
                if reply["usable"] as? Bool == false {
                    Self.fixLog.error("runtimes.use \(runtime, privacy: .public): not usable: \(reply["fix"] as? String ?? "", privacy: .public)")
                    return .failed(FixWords.notSwitched)
                }
            } catch {
                Self.fixLog.error("runtimes.use \(runtime, privacy: .public): \(String(describing: error), privacy: .public)")
                return .failed(FixWords.notSwitched)
            }
            // the request comes back to the composer for the owner to send again; nothing goes by itself
            // (re.notch.trouble, "Switched"; ORCH-315: it never switches, or sends, by itself)
            if let message, session.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                session.draft = message.text
            }
            return .switched
        case .send(let words):
            return await sendAgainNow(FixMessage(text: words)) ? .sent : .failed(FixWords.notSent)
        case .openPane(let url, let pane):
            guard Fix.settingsAddress(url.absoluteString) != nil else { return .failed(FixWords.notOpened) }
            // FERB.app's own Location permission, never asked yet: macOS's own question, as setup asks it (the pane
            // lists FERB only once it asked)
            if pane == "location", let device = deviceLocation, device.source.status == .notDetermined {
                _ = await device.source.requestAuthorization()
                return .done
            }
            fixActions.openURL(url)
            return .done
        case .openSettings(let tab, let page):
            openSettings(tab: SettingsTab(fixName: tab) ?? .inPlace, page: page.flatMap(SettingsInside.named))
            return .done
        case .signIn(let runtime):
            if let signIn = fixActions.signIn { signIn(runtime) } else { openSettings(tab: .ai, page: .provider(runtime)) }
            return .done
        case .addKey(let runtime):
            if let addKey = fixActions.addKey { addKey(runtime) } else { openSettings(tab: .ai, page: .provider(runtime)) }
            return .done
        case .openExtension(let browser, let folder, let pair):
            let method = pair ? "setup.browser_pair" : "setup.browser_open"
            do {
                let reply = try await rpc.call(method, params: ["browser": browser, "folder": folder], wait: pair ? 90 : 10)
                if pair, reply["paired"] as? Bool != true {
                    Self.fixLog.error("\(method, privacy: .public): \(reply["why"] as? String ?? "", privacy: .public)")
                    return .failed(FixWords.notPaired)
                }
                return .done
            } catch {
                Self.fixLog.error("\(method, privacy: .public): \(String(describing: error), privacy: .public)")
                return .failed(pair ? FixWords.notPaired : FixWords.notOpened)
            }
        case .restart:
            guard let restart = fixActions.restart else { return .failed(FixWords.notOpened) }
            restart()
            try? await Task.sleep(for: .seconds(2))
            return .done
        case .showTasks:
            if !showingTasks { toggleTasks() }
            return .done
        case .installUpdate:
            guard let install = fixActions.installUpdate else { return .failed(FixWords.notOpened) }
            install()
            // pressed, the alert it came on goes (APP-1165: a toast with a button stays only until he acts); a try that
            // fails again says so in a new one
            for alert in alerts where alert.id.hasPrefix(UpdatePlan.installFailedID) { dismissAlert(alert.id) }
            return .done
        case .temporaryChat:
            toggleTemporaryChat()
            return .done
        case .liftStop:
            do {
                _ = try await rpc.call("stop.lift", params: [:])
                daemonStopped = false
                return .done
            } catch {
                Self.fixLog.error("stop.lift: \(String(describing: error), privacy: .public)")
                return .failed(FixWords.stillStopped)
            }
        }
    }

    /// The message sent again; true once its turn started.
    private func sendAgainNow(_ message: FixMessage) async -> Bool {
        await withCheckedContinuation { done in sendAgain(message) { done.resume(returning: $0 != nil) } }
    }

    private func openSettings(tab: SettingsTab, page: SettingsInside?) {
        if let open = fixActions.openSettings { open(tab, page) } else { onSettings?() }
    }

    /// `setup.open_place` (PHN-859): a phone's fix asks this Mac to open a System Settings pane (only by its
    /// `x-apple.systempreferences:` address) or a tab of FERB's Settings.
    func openPlace(_ data: [String: Any]) {
        switch data["place"] as? String {
        case "pane":
            if let url = Fix.settingsAddress(data["url"] as? String) { fixActions.openURL(url) }
        case "settings":
            guard let name = data["tab"] as? String, let tab = SettingsTab(fixName: name) else { return }
            openSettings(tab: tab, page: (data["page"] as? String).flatMap(SettingsInside.named))
        default:
            break
        }
    }

    /// The amber line above the composer with its fix (APP-1165): FERB's words, and buttons that do what they say.
    func showProblem(_ words: String, _ buttons: [FixButton], message: FixMessage? = nil) {
        promptFix = buttons.isEmpty ? nil : PromptFix(words: words, buttons: buttons, message: message)
        promptError = words
    }

    /// An error put in FERB's own words for the amber line: the daemon's own (a refusal, "FERB isn't running"), else
    /// `otherwise`; the raw text goes to the log only (ORCH-789). FERB not running comes with Restart FERB.
    func showProblem(_ error: Error, otherwise: String) {
        let (words, buttons) = Self.problem(error, otherwise: otherwise)
        showProblem(words, buttons)
    }

    static func problem(_ error: Error, otherwise: String) -> (String, [FixButton]) {
        if case DaemonRPCError.unavailable? = error as? DaemonRPCError {
            return (FixWords.notRunning, [FixButton(id: "restart", label: FixWords.restart, act: .restart)])
        }
        return (ErrorWords.shown(error, otherwise: otherwise), [])
    }
}

extension FixWords {
    /// FERB's service isn't answering at all (DaemonRPCError.unavailable), beside Restart FERB.
    static let notRunning = "FERB isn’t running."
    /// MAC-8: a message whose sending broke off, beside Restart FERB or Show Tasks, and Send Again.
    static let submitNotSent = "FERB isn’t running, so your message wasn’t sent."
    static let submitUnconfirmed = "FERB didn’t confirm your message. It may have started anyway."
    /// The menu's Pause, Resume and Lift Emergency Stop, when FERB didn't take them.
    static let notPaused = "FERB didn’t pause. Try again in a moment."
    static let notResumed = "FERB didn’t resume. Try again in a moment."
    static let notLifted = "The stop wasn’t lifted. Try again in a moment."
    /// The raw errors' places on the amber line (ORCH-789): FERB's own words when the daemon gave none.
    static let notStopped = "FERB didn’t stop it. Try again in a moment."
    static let recordNotRead = "FERB couldn’t read this task’s record. Try again in a moment."
    static let memoryNotChanged = "FERB couldn’t change that memory. Try again in a moment."
    static let insomniaNotStarted = "FERB couldn’t start keeping your Mac working. Try again in a moment."
    static let insomniaNotEnded = "FERB couldn’t stop keeping your Mac working. Try again in a moment."
    static let historyNotSaved = "Conversation history couldn’t be saved."
    /// MAC-19: a task's exact location wanted, and FERB.app may not read it.
    static let locationOff = "Location Services is off for FERB, so it couldn’t tell where this Mac is."
    /// Dictation broke off for a reason macOS gave in its own words (those go to the log).
    static let dictationStopped = "Dictation stopped unexpectedly. Try again or type your request."
}

/// System Settings panes FERB.app opens for its own needs, with the engine's ids, words and addresses (ferb-core
/// `PANES`): "Allow <pane>…", or the pane's own words.
enum FixPanes {
    /// An error's userInfo key naming the pane that fixes it (FERB.app's own errors: dictation's).
    static let paneInfo = "FERBFixPane"

    static let all: [String: (label: String, address: String)] = [
        "microphone": ("Allow Microphone…", privacy + "Privacy_Microphone"),
        "speech_recognition": ("Allow Speech Recognition…", privacy + "Privacy_SpeechRecognition"),
        "location": ("Allow Location Services…", privacy + "Privacy_LocationServices"),
        "dictation": ("Open Dictation Settings…", "x-apple.systempreferences:com.apple.Keyboard-Settings.extension"),
        "login_items": ("Open Login Items…", "x-apple.systempreferences:com.apple.LoginItems-Settings.extension"),
        "notifications": ("Turn On Notifications…",
                          "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=com.ferb.FERB"),
    ]
    private static let privacy = "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?"

    /// The pane's button, by its id; nil for a pane this list doesn't hold.
    static func button(_ pane: String) -> FixButton? {
        guard let (label, address) = all[pane], let url = Fix.settingsAddress(address) else { return nil }
        return FixButton(id: "pane:" + pane, label: label, act: .openPane(url, pane: pane))
    }
}

@MainActor
extension NotchModel {
    /// Dictation's failure on the amber line (MAC-3, MAC-20): its own words with the pane that fixes it; anything
    /// else in plain words, the raw error to the log only.
    func showVoiceProblem(_ error: Error) {
        let ns = error as NSError
        guard ns.domain == "FERBVoice" else {
            Self.voiceLog.error("dictation: \(String(describing: error), privacy: .public)")
            showProblem(FixWords.dictationStopped, [])
            return
        }
        showProblem(ns.localizedDescription, (ns.userInfo[FixPanes.paneInfo] as? String).flatMap(FixPanes.button).map { [$0] } ?? [])
    }

    private static let voiceLog = Logger(subsystem: "com.ferb.FERB", category: "voice")
}

extension SettingsTab {
    /// A tab by the engine's name for it (ferb-core `SETTINGS_TABS`).
    init?(fixName: String) {
        switch fixName {
        case "in_place": self = .inPlace
        case "general": self = .general
        case "notch": self = .notch
        case "sound": self = .sound
        case "ai": self = .ai
        case "browsers": self = .browsers
        case "permissions": self = .permissions
        case "phone": self = .phone
        case "data": self = .data
        case "about": self = .about
        default: return nil
        }
    }
}

extension SettingsInside {
    /// A page one step in, by its id: a provider's ("provider:<runtime>") or one of the fixed pages.
    static func named(_ id: String) -> SettingsInside? {
        if id.hasPrefix("provider:") { return .provider(String(id.dropFirst("provider:".count))) }
        let pages: [SettingsInside] = [.account, .everythingStored, .advanced, .signIn, .sounds, .addProvider, .steps,
                                       .testResults, .ownAccount, .allowed, .pair, .terminal, .relay, .activity, .keeping,
                                       .ignores, .assistants, .putBack, .secrets, .projects, .cleanup, .itself, .shortcuts,
                                       .everyday, .settingUp, .upkeep, .acknowledgements]
        return pages.first { $0.id == id }
    }
}

extension FixActions {
    /// Application's wiring: FERB's window at a Settings tab, and, in the packaged app, Settings → AI's own sign-in and
    /// key flows (as In place's Sign In does), each with its page shown so the owner sees it go.
    mutating func wire(window: FERBWindowController, setup: SetupModel?) {
        openSettings = { [weak window] tab, page in window?.show(tab, inside: page) }
        guard let setup else { return }
        signIn = { [weak window, weak setup] runtime in
            guard let setup else { return }
            switch runtime {
            case "codex": setup.signInWithChatGPT()
            case "claude": Task { await setup.signInWithClaude() }
            default: break
            }
            window?.show(.ai, inside: .provider(runtime))
        }
        addKey = { [weak window, weak setup] runtime in
            Task { @MainActor in
                guard let setup else { return }
                if setup.ai == nil { await setup.refreshAI() }
                window?.show(.ai, inside: setup.ai?.signedIn(runtime) == true ? .provider(runtime) : .addProvider)
            }
        }
    }
}

/// Settings → General → Updates: a check or install that failed, in FERB's words (Sparkle's are in the log).
enum UpdateWords {
    static let didntFinish = "it didn’t finish"
}

/// Why listening in the panel couldn't go on (cards.voice): dictation's own sentence, or plain words for anything else
/// (the raw error to the log only), and the macOS pane that fixes it when there is one.
struct VoiceProblem: Equatable {
    let text: String
    let pane: String?

    init(_ error: Error) {
        let ns = error as NSError
        if ns.domain == "FERBVoice" {
            text = ns.localizedDescription
            pane = ns.userInfo[FixPanes.paneInfo] as? String
        } else {
            NSLog("FERB voice: dictation: %@", String(describing: error))
            text = FixWords.dictationStopped
            pane = nil
        }
    }

    /// A permission macOS holds is fixed in System Settings; anything else by listening again.
    var opensSettings: Bool { pane == "microphone" || pane == "speech_recognition" }

    var settingsAddress: URL? {
        guard let pane, let (_, address) = FixPanes.all[pane] else { return nil }
        return Fix.settingsAddress(address)
    }
}
