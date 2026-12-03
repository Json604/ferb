import Foundation
import os

/// APP-1165: the fix FERB offers beside a line that says something failed or is blocked (ferb-core `fix.rs`): what its
/// button does (`kind`), the button's words (`label`, FERB's own, the same on every client) and what that kind needs.
/// Read as the engine's projector reads it (`fix_of`): an object whose `kind` and `label` are strings; any other member
/// only when it has its type. Saved with the turn (APP-801: a fix that can't be read is left out, not the turn).
public struct Fix: Codable, Equatable {
    public var kind: String
    public var label: String
    /// Try Again is offered beside it too (absent: no).
    public var retry: Bool?
    /// open_pane: the pane's id ("screen_recording", "login_items"…) and its address (`x-apple.systempreferences:`).
    public var pane: String?
    public var url: String?
    /// open_pane for Automation: the app's bundle id, when known.
    public var app: String?
    /// sign_in, add_key: the service; use_runtime_and_continue: the one that failed.
    public var runtime: String?
    /// use_runtime_and_continue: the role that failed (orchestrator, worker, checker).
    public var role: String?
    /// use_runtime_and_continue: the services to switch to; choose: the words each choice sends.
    public var choices: [String]?
    /// Each choice's button words, in the order of `choices`.
    public var labels: [String]?
    /// open_ferb_settings: the Settings tab (`Fix.settingsTabs`) and a page one step in.
    public var tab: String?
    public var page: String?
    /// open_extension: the browser profile, and whether to pair it (else its Web Store page opens in it).
    public var browser: String?
    public var folder: String?
    public var pair: Bool?

    public init(kind: String, label: String, retry: Bool? = nil, pane: String? = nil, url: String? = nil,
                app: String? = nil, runtime: String? = nil, role: String? = nil, choices: [String]? = nil,
                labels: [String]? = nil, tab: String? = nil, page: String? = nil, browser: String? = nil,
                folder: String? = nil, pair: Bool? = nil) {
        self.kind = kind
        self.label = label
        self.retry = retry
        self.pane = pane
        self.url = url
        self.app = app
        self.runtime = runtime
        self.role = role
        self.choices = choices
        self.labels = labels
        self.tab = tab
        self.page = page
        self.browser = browser
        self.folder = folder
        self.pair = pair
    }

    /// A frame's, outcome's or entry's `fix`; nil unless its `kind` and `label` are strings.
    public init?(_ value: Any?) {
        guard let object = value as? [String: Any], let kind = object["kind"] as? String,
              let label = object["label"] as? String else { return nil }
        self.init(kind: kind, label: label, retry: object["retry"] as? Bool, pane: object["pane"] as? String,
                  url: object["url"] as? String, app: object["app"] as? String, runtime: object["runtime"] as? String,
                  role: object["role"] as? String, choices: object["choices"] as? [String],
                  labels: object["labels"] as? [String], tab: object["tab"] as? String, page: object["page"] as? String,
                  browser: object["browser"] as? String, folder: object["folder"] as? String, pair: object["pair"] as? Bool)
    }

    /// The tabs of FERB.app's Settings a fix may open (ferb-core `SETTINGS_TABS`).
    public static let settingsTabs = ["in_place", "general", "notch", "sound", "ai", "browsers", "permissions", "phone",
                                      "data", "about"]

    /// The kinds every client knows; a phone's own (unlock, pair_again) draw nothing on the Mac.
    public static let kinds = ["retry", "open_pane", "sign_in", "use_runtime_and_continue", "add_key",
                               "open_ferb_settings", "open_extension", "restart_ferb", "unlock", "pair_again", "choose"]

    /// The engine's words for Try Again (`fix.rs`), drawn beside a fix whose `retry` is true.
    public static let tryAgain = "Try Again"

    /// A System Settings address FERB opens: only the `x-apple.systempreferences:` scheme, never another app's or a
    /// web address.
    public static func settingsAddress(_ text: String?) -> URL? {
        guard let text, let url = URL(string: text), url.scheme?.lowercased() == "x-apple.systempreferences" else {
            return nil
        }
        return url
    }
}

/// FERB's words for an error put on screen (APP-1165, ORCH-789): the daemon's own, as it said them (its refusal, FERB
/// not running or cut off, a service that isn't FERB's), else `otherwise`. Any other error's text (macOS's, a file's,
/// an answer FERB.app couldn't read) goes to the log, never on screen.
public enum ErrorWords {
    /// A call FERB didn't answer the way it should have.
    public static let noAnswer = "FERB didn’t answer. Try again in a moment."

    public static func shown(_ error: Error, otherwise: String) -> String {
        if let rpc = error as? DaemonRPCError {
            switch rpc {
            case .unavailable, .disconnected, .notFERBService, .remote: return rpc.errorDescription ?? otherwise
            case .invalidResponse, .pathTooLong, .internalFault: break
            }
        }
        log.error("\(otherwise, privacy: .public) \(String(describing: error), privacy: .public)")
        return otherwise
    }

    private static let log = Logger(subsystem: "com.ferb.FERB", category: "error")
}

/// One button of a fix as FERB.app draws it, and what pressing it does.
public struct FixButton: Equatable, Identifiable {
    public enum Act: Equatable {
        /// The turn's own message again, the way a typed message goes.
        case resend
        /// `runtimes.use {runtime, roles: [role]}`, then the turn's message again.
        case useRuntime(String, role: String?)
        /// These words as the owner's next message.
        case send(String)
        /// A System Settings pane, by its address, and its id when known ("microphone", "location"…).
        case openPane(URL, pane: String?)
        /// FERB's window at Settings → tab (and a page one step in).
        case openSettings(tab: String, page: String?)
        /// Settings → AI's sign-in for that service.
        case signIn(String)
        /// Settings → AI at that provider's key.
        case addKey(String)
        /// `setup.browser_pair` (pair) or `setup.browser_open` for that profile.
        case openExtension(browser: String, folder: String, pair: Bool)
        /// Restart FERB, as its menu does.
        case restart
        /// FERB.app's own, never an engine's: the task list, lifting a stop (only ever on the owner's own press), and
        /// installing the update offered once more.
        case showTasks
        case liftStop
        case installUpdate
        /// The temporary chat's switch, pressed again.
        case temporaryChat
    }

    /// Unique within its fix.
    public let id: String
    public let label: String
    public let act: Act

    public init(id: String, label: String, act: Act) {
        self.id = id
        self.label = label
        self.act = act
    }

    /// Whether it sends a message (the turn's again, or a choice's words).
    public var sends: Bool {
        switch act {
        case .resend, .useRuntime, .send: return true
        default: return false
        }
    }
}

extension Fix {
    /// The buttons FERB.app draws, in order: the kind's own (one per choice for use_runtime_and_continue and choose),
    /// then Try Again when `retry` is true. None for a kind this Mac doesn't perform (a phone's unlock or pairing, a
    /// newer kind) or whose place isn't one FERB opens. `resends`: whether the turn has its own message to send again;
    /// without one, Try Again is left out and a switch of service only switches.
    public func buttons(resends: Bool = true) -> [FixButton] {
        guard Fix.kinds.contains(kind) else { return [] }
        func words(_ index: Int) -> String? {
            guard let labels, index < labels.count, !labels[index].isEmpty else { return nil }
            return labels[index]
        }
        var out: [FixButton] = []
        switch kind {
        case "retry":
            if resends { out.append(FixButton(id: "retry", label: label, act: .resend)) }
        case "use_runtime_and_continue":
            for (index, runtime) in (choices ?? []).enumerated() where !runtime.isEmpty {
                out.append(FixButton(id: "use:" + runtime, label: words(index) ?? "Use " + RuntimeSwitch.label(runtime),
                                     act: .useRuntime(runtime, role: role.flatMap { $0.isEmpty ? nil : $0 })))
            }
        case "choose":
            for (index, said) in (choices ?? []).enumerated()
            where !said.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                out.append(FixButton(id: "choose:\(index)", label: words(index) ?? label, act: .send(said)))
            }
        case "open_pane":
            if let address = Fix.settingsAddress(url) {
                out.append(FixButton(id: "pane", label: label, act: .openPane(address, pane: pane)))
            }
        case "open_ferb_settings":
            if let tab, Fix.settingsTabs.contains(tab) {
                out.append(FixButton(id: "settings", label: label,
                                     act: .openSettings(tab: tab, page: page.flatMap { $0.isEmpty ? nil : $0 })))
            }
        case "sign_in":
            if let runtime, !runtime.isEmpty { out.append(FixButton(id: "sign_in", label: label, act: .signIn(runtime))) }
        case "add_key":
            if let runtime, !runtime.isEmpty { out.append(FixButton(id: "add_key", label: label, act: .addKey(runtime))) }
        case "open_extension":
            if let browser, let folder, !browser.isEmpty, !folder.isEmpty {
                out.append(FixButton(id: "extension", label: label,
                                     act: .openExtension(browser: browser, folder: folder, pair: pair == true)))
            }
        case "restart_ferb":
            out.append(FixButton(id: "restart", label: label, act: .restart))
        default:
            break
        }
        if retry == true, kind != "retry", resends {
            out.append(FixButton(id: "retry", label: Fix.tryAgain, act: .resend))
        }
        return out
    }
}

/// The message a fix sends again (APP-1165): a turn's own words, files and quote, as the owner sent them.
public struct FixMessage: Equatable {
    public let text: String
    public let sources: [URL]
    public let replyTo: ReplyQuote?

    public init(text: String, sources: [URL] = [], replyTo: ReplyQuote? = nil) {
        self.text = text
        self.sources = sources
        self.replyTo = replyTo
    }
}

extension ConversationTurn {
    /// The turn's own message, to send again from a fix: his words, the quote they carried and its files. Nil (no Try
    /// Again; a switch of service only switches) for FERB's own turn of a task this chat didn't send, an empty message,
    /// one whose words weren't saved, and one with a file this Mac no longer holds: without it, it would be another
    /// request.
    public func resendable(fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> FixMessage? {
        guard !isRecovered, !request.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              request != ConversationArchive.unsavedPlaceholder, sources.allSatisfy(fileExists) else { return nil }
        return FixMessage(text: request, sources: sources, replyTo: replyTo)
    }

    /// The fix the chat draws beside this answer, whatever its status (APP-1165): its own; else, for an answer saved
    /// before fixes, the offer of another service a failed answer carried (ORCH-315), as the same buttons, which now
    /// send the message again once the service is switched.
    public var shownFix: Fix? {
        if let fix { return fix }
        guard status == "failed", let offer = runtimeSwitch else { return nil }
        return Fix(kind: "use_runtime_and_continue", label: "Use " + RuntimeSwitch.label(offer.choices.first ?? ""),
                   runtime: offer.runtime, role: offer.role, choices: offer.choices)
    }
}
