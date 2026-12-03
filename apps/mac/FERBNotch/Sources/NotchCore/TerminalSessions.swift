import Combine
import Foundation

/// Settings → Phone → "Terminal sessions on your phone" (HAND-730, T-1367): FERB.app's switch for the guarded hook at
/// the top of ~/.zshrc that lets the phone reach the terminals the owner opens on this Mac. The hook is added, removed
/// and read only by FERB's own command (T-1366: `ferb setup terminal-sessions on|off|status`, ferbd `pty/setup_cmd.rs`:
/// one JSON line, `{"installed", "changed"?, "zshrc"}`, or `{"error"}` with exit status 1), run by FERB.app's bundled
/// `ferb` the way its other setup steps are (`FERBAppActions.runFerb`); this model never reads or writes ~/.zshrc. It
/// shows what the command last said; turning the switch runs the command and shows what it answered.
@MainActor
public final class TerminalSessionsModel: ObservableObject {
    /// FERB.app's runner: each output line, then the exit status; false when another setup step is under way.
    public typealias Runner = (_ arguments: [String], _ line: @escaping (String) -> Void, _ done: @escaping (Int32) -> Void) -> Bool

    /// Whether the hook is in ~/.zshrc, as the command last said (nil: not read yet, or it couldn't say).
    @Published public private(set) var installed: Bool?
    /// The file the command named (`zshrc`).
    @Published public private(set) var zshrc: String?
    /// A command is under way.
    @Published public private(set) var busy = false
    /// Why the last command didn't do it: its own last line, or the runner's refusal.
    @Published public private(set) var problem: String?
    /// The command that didn't do it (`on`, `off`, `status`), for Try Again (MAC-28, APP-1165).
    @Published public private(set) var failed: String?

    private let run: Runner?

    public init(run: Runner?) {
        self.run = run
    }

    /// A development build sets nothing up: there is no runner and the page says so.
    public var available: Bool { run != nil }

    /// The command's arguments (T-1366's protocol section 7).
    public static func arguments(_ action: String) -> [String] { ["setup", "terminal-sessions", action] }

    /// Reads the switch's state (`status`).
    public func load() {
        perform("status") { _ in }
    }

    /// The switch: `on` adds the hook, `off` removes exactly it.
    public func set(_ on: Bool) {
        perform(on ? "on" : "off") { [weak self] reply in
            // a reply that doesn't say whether it is in: read it
            if reply?["installed"] as? Bool == nil { self?.perform("status") { _ in } }
        }
    }

    /// The command that didn't do it, run again.
    public func tryAgain() {
        switch failed {
        case "on"?: set(true)
        case "off"?: set(false)
        case "status"?: load()
        default: break
        }
    }

    private func perform(_ action: String, then: @escaping ([String: Any]?) -> Void) {
        guard let run else { return }
        guard !busy else { return }
        busy = true
        problem = nil
        failed = nil
        var lines: [String] = []
        let started = run(Self.arguments(action), { line in lines.append(line) }) { [weak self] status in
            guard let self else { return }
            self.busy = false
            let reply = FerbJSON.last(lines)
            if status == 0, let reply {
                if let on = reply["installed"] as? Bool { self.installed = on }
                if let path = reply["zshrc"] as? String, !path.isEmpty { self.zshrc = path }
                then(reply)
            } else if status == 0 {
                then(nil)
            } else {
                // the command's own words: its `{"error": …}` line (exit 1), else its last plain line
                self.problem = (reply?["error"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? Self.lastWords(lines)
                    ?? TerminalSessionsWords.failed
                self.failed = action
            }
        }
        if !started {
            busy = false
            problem = TerminalSessionsWords.alreadyRunning
            failed = action
        }
    }

    /// The command's own last line that isn't its JSON.
    private static func lastWords(_ lines: [String]) -> String? {
        lines.reversed().map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty && !$0.hasPrefix("{") }
    }
}

/// The switch's words (shown to the owner before they land).
public enum TerminalSessionsWords {
    public static let title = "Terminal sessions on your phone"
    public static let explain = "Use the terminals you open on this Mac from your phone, in FERB's Terminal. FERB adds a few lines at "
        + "the top of ~/.zshrc so each new terminal starts through FERB; turning this off removes them. If FERB isn't running, "
        + "terminals open as usual. Terminals already open join once you open them again."
    public static let changing = "Changing…"
    public static let failed = "That didn't work. Try again in a moment."
    public static let alreadyRunning = "FERB is already running a setup step; try again when it finishes."
    public static let onlyInTheApp = "This is set in the installed FERB.app."
}
