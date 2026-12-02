import FerbCore
import FerbMobile
import Foundation

// Terminal sessions on the phone (HAND-730, PHN-857): the phone library's terminal calls as the app owns them
// (T-1366's protocol, section 6: open_terminal … leave_terminal), so the model is tested with a fake and the
// screenshots draw invented sessions. The library's own records and callbacks are mapped onto these by one adapter,
// TerminalLibrary.swift (LibraryPhone); the names differ from the library's (TerminalSession, TerminalSink, …) so both
// can be imported together, as LiveScreen is named apart from the library's LiveView.

/// How a session's size follows its screens (`pty.resize`'s policy): Auto Fit (whoever types or resizes last; wire
/// "latest"), Fit Phone, Mac Width.
public enum TermFit: String, Equatable, Sendable, CaseIterable {
    case auto = "latest", phone, mac

    /// The pill's next fit, as the owner's experiment cycles it (Auto Fit → Fit Phone → Mac Width → Auto Fit).
    public var next: TermFit {
        switch self {
        case .auto: .phone
        case .phone: .mac
        case .mac: .auto
        }
    }
}

/// One live session (the protocol's Session): a Mac tab FERB wrapped, or one a phone started. Ended ones are never
/// listed.
public struct TermSession: Equatable, Sendable, Identifiable {
    public var id: String
    /// "claude · FERB" for an agent, "FERB (zsh)" otherwise (the Mac's words).
    public var title: String
    public var cwd: String
    public var shortCwd: String
    /// The foreground program's command line.
    public var command: String
    /// claude, codex, agy, opencode, grok, aider, shell or tool.
    public var kind: String
    /// "mac" (a Mac tab) or "phone".
    public var startedBy: String
    /// The Mac app a Mac tab lives in (VS Code, Terminal, …); nil for a phone's.
    public var app: String?
    public var tty: String
    public var cols: UInt16
    public var rows: UInt16
    public var fit: TermFit
    public var macAttached: Bool
    public var phones: UInt32
    /// A full-screen program (swipes are arrow keys there).
    public var alternateScreen: Bool
    public var bracketedPaste: Bool
    public var createdMs: Int64
    public var activeMs: Int64

    public init(id: String, title: String, cwd: String, shortCwd: String, command: String, kind: String, startedBy: String,
                app: String?, tty: String, cols: UInt16, rows: UInt16, fit: TermFit, macAttached: Bool, phones: UInt32,
                alternateScreen: Bool, bracketedPaste: Bool, createdMs: Int64, activeMs: Int64) {
        self.id = id
        self.title = title
        self.cwd = cwd
        self.shortCwd = shortCwd
        self.command = command
        self.kind = kind
        self.startedBy = startedBy
        self.app = app
        self.tty = tty
        self.cols = cols
        self.rows = rows
        self.fit = fit
        self.macAttached = macAttached
        self.phones = phones
        self.alternateScreen = alternateScreen
        self.bracketedPaste = bracketedPaste
        self.createdMs = createdMs
        self.activeMs = activeMs
    }
}

/// A terminal the owner opened on the Mac before the hook was on: it can't be reached until it is reopened.
public struct TermUnwrapped: Equatable, Sendable {
    public var tty: String
    public var pid: UInt32
    public var command: String
    public var kind: String
    public var cwd: String
    public var shortCwd: String
    public var app: String

    public init(tty: String, pid: UInt32, command: String, kind: String, cwd: String, shortCwd: String, app: String) {
        self.tty = tty
        self.pid = pid
        self.command = command
        self.kind = kind
        self.cwd = cwd
        self.shortCwd = shortCwd
        self.app = app
    }
}

/// The Terminal list (`pty.list`, `pty.watch`'s frames): the live sessions, the unwrapped terminals, and whether the
/// Mac's ~/.zshrc hook is on.
public struct TermList: Equatable, Sendable {
    public var sessions: [TermSession]
    public var unwrapped: [TermUnwrapped]
    public var hookInstalled: Bool

    public init(sessions: [TermSession], unwrapped: [TermUnwrapped], hookInstalled: Bool) {
        self.sessions = sessions
        self.unwrapped = unwrapped
        self.hookInstalled = hookInstalled
    }
}

/// `pty.watch`'s answers, on the link's thread: post and return.
public protocol TermListEvents: AnyObject, Sendable {
    func list(_ list: TermList)
    /// The stream stopped: nil code when the app closed it; `fresh_unlock_required` when the grant ended.
    func ended(code: String?, message: String?)
}

/// `pty.attach`'s answers, on the link's thread, in order: post and return.
public protocol TermEvents: AnyObject, Sendable {
    /// First: clear the terminal; the replay follows.
    func attached(_ session: TermSession)
    /// Raw bytes as standard base64 (written to xterm.js as a Uint8Array, never as text: a UTF-8 sequence may be split
    /// between two frames).
    func output(base64: String, replay: Bool)
    /// The replay is complete: to the bottom, fit now.
    func replayed()
    /// The phone fell behind: clear the terminal; a fresh replay follows.
    func reset()
    func changed(_ session: TermSession)
    /// Last: the session ended (`by`: mac, phone, shell or ferb). Back to the list.
    func exited(code: Int?, by: String)
    /// A queued input, paste or resize was refused or lost; the rest of that session's queue was dropped.
    func inputFailed(code: String, message: String)
    /// The stream stopped (the link dropped, the grant ended, or the app closed it: nil code).
    func ended(code: String?, message: String?)
}

/// A stream under way. Closing is idempotent.
public protocol TermStream: AnyObject, Sendable {
    func close()
}

/// The library's terminal calls (protocol section 6). The blocking ones are async (the real one runs them off the main
/// thread); input, paste and resize only queue and return at once.
@MainActor
public protocol TerminalApi: AnyObject {
    /// `pty.open`, signed by `signer` (the Face ID / Touch ID key where the phone has one): the list, and this phone's
    /// terminal grant.
    func openTerminal(signer: Signer) async -> Outcome<TermList>
    func terminalList() async -> Outcome<TermList>
    func watchTerminals(_ events: TermListEvents) async -> Outcome<TermStream>
    /// A new login shell in `cwd` (absolute, `~` or `~/…`), with `command` typed into it once it starts.
    func createTerminal(cwd: String?, command: String?, cols: UInt16, rows: UInt16) async -> Outcome<TermSession>
    func attachTerminal(id: String, cols: UInt16, rows: UInt16, _ events: TermEvents) async -> Outcome<TermStream>
    /// Typed text and control keys (UTF-8), queued.
    func terminalInput(id: String, text: String)
    /// A paste, queued: bracketed when the program asks; `submit` writes Enter 28 ms after it (the Mac's side).
    func terminalPaste(id: String, text: String, submit: Bool)
    /// The phone's fitted size, queued (only the latest is sent).
    func terminalResize(id: String, cols: UInt16, rows: UInt16)
    func terminalFit(id: String, fit: TermFit) async -> Outcome<TermSession>
    func closeTerminal(id: String) async -> Outcome<Bool>
    /// `pty.leave`: the Terminal screen closed; this phone's grant ends.
    func leaveTerminal() async
}

// ---- the quick-key strip (the owner's experiment's QuickKeysStrip, in its order) -----------------------------------

/// What a quick key does.
public enum TermKeyAction: Equatable, Sendable {
    /// ⌨: the keyboard for live typing (and the Draft box closes).
    case keyboard
    /// These bytes, as typed (a sticky Ctrl applies to a single letter).
    case send(String)
    /// The sticky Ctrl: the next single letter goes as its control character.
    case ctrl
    /// The clipboard as a paste (into the Draft box while it is open).
    case paste
    /// The Draft box: a message written first, sent as one paste and Enter.
    case draft
}

public struct TermKey: Equatable, Sendable, Identifiable {
    public var id: String { label }
    /// The key's cap as drawn; Paste and Draft are words of the catalog.
    public let label: String
    public let action: TermKeyAction
    /// Ctrl+C is drawn as the one that stops things.
    public let danger: Bool

    public init(_ label: String, _ action: TermKeyAction, danger: Bool = false) {
        self.label = label
        self.action = action
        self.danger = danger
    }

    /// The strip, as the owner tested it (MainActivity.kt QuickKeysStrip).
    public static let strip: [TermKey] = [
        TermKey("⌨", .keyboard),
        TermKey("Esc", .send("\u{1b}")),
        TermKey("⇧Tab", .send("\u{1b}[Z")),
        TermKey("Tab", .send("\t")),
        TermKey("Ctrl+C", .send("\u{03}"), danger: true),
        TermKey("↑", .send("\u{1b}[A")),
        TermKey("↓", .send("\u{1b}[B")),
        TermKey("←", .send("\u{1b}[D")),
        TermKey("→", .send("\u{1b}[C")),
        TermKey("Ctrl+O", .send("\u{0f}")),
        TermKey("Ctrl", .ctrl),
        TermKey(L.s("terminal_key_paste"), .paste),
        TermKey("/", .send("/")),
        TermKey("@", .send("@")),
        TermKey("F2", .send("\u{1b}OQ")),
        TermKey("Ctrl+D", .send("\u{04}")),
        TermKey(L.s("terminal_key_draft"), .draft),
    ]

    /// A key after which the keyboard starts a fresh word (the experiment's onSendKey: Escape sequences, Enter, Tab,
    /// Ctrl+C, Ctrl+D), so a suggestion never reaches back across it.
    public static func freshWord(_ bytes: String) -> Bool {
        bytes.hasPrefix("\u{1b}") || ["\r", "\t", "\u{03}", "\u{04}"].contains(bytes)
    }

    /// A hardware keyboard's keys the text field can't type (the experiment's onKeyDown): arrows, Escape, Shift-Tab.
    public static let hardware: [String: String] = [
        "up": "\u{1b}[A", "down": "\u{1b}[B", "right": "\u{1b}[C", "left": "\u{1b}[D", "escape": "\u{1b}", "shiftTab": "\u{1b}[Z",
    ]
}

/// The sticky Ctrl (the experiment's sendRawKey): a single letter becomes its control character (a → 0x01 … z → 0x1A);
/// any other single character goes as it is. Only a single character uses up the Ctrl.
public enum TermCtrl {
    /// What `text` sends with Ctrl armed, and whether the Ctrl is used up.
    public static func apply(_ text: String) -> (text: String, used: Bool) {
        let scalars = Array(text.unicodeScalars)
        guard scalars.count == 1 else { return (text, false) }
        let lower = String(scalars[0]).lowercased().unicodeScalars
        if lower.count == 1, let c = lower.first, c.value >= 0x61, c.value <= 0x7A {
            return (String(UnicodeScalar(c.value - 0x61 + 1)!), true)
        }
        return (text, true)
    }
}
