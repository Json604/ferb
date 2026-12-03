#if DEBUG && targetEnvironment(simulator)
import FerbAppModel
import FerbCore
import FerbDesign
import FerbMobile
import SwiftUI

// A Debug simulator started with `-FERBUITestTerminal YES` shows only Terminal over a stand-in Mac (T-1367): the real
// page (xterm.js in the web view, the hidden field, the quick keys) attached to an invented session whose replay splits
// UTF-8 sequences between frames and draws the symbols Claude Code uses, and which echoes what is typed like a shell
// line (DEL rubs out, CR starts a new prompt). What reached the "Mac" is written in a line at the top for the UI test.
// Never in a Release build or on a phone.

@MainActor
@Observable
final class StandInMac: TerminalApi {
    /// Every key that reached the stand-in, as a readable line (control characters as ^X, DEL as ⌫).
    private(set) var received = ""
    private var events: TermEvents?
    private var fit: TermFit = .auto
    private var size: (UInt16, UInt16) = (53, 40)

    private func session() -> TermSession {
        TermSession(id: "demo", title: "claude · garden-app", cwd: "/Users/someone/Projects/garden-app", shortCwd: "~/Projects/garden-app",
                    command: "claude", kind: "claude", startedBy: "phone", app: nil, tty: "/dev/ttys012", cols: size.0, rows: size.1,
                    fit: fit, macAttached: false, phones: 1, alternateScreen: false, bracketedPaste: true, createdMs: 0, activeMs: 0)
    }

    private var list: TermList {
        TermList(sessions: [session()], unwrapped: [TermUnwrapped(tty: "ttys002", pid: 4242, command: "claude --resume", kind: "claude",
                                                                    cwd: "/Users/someone/Desktop/FERB", shortCwd: "~/Desktop/FERB", app: "VS Code")],
                 hookInstalled: true)
    }

    final class Stream: TermStream, @unchecked Sendable { func close() {} }

    func openTerminal(signer: Signer) async -> Outcome<TermList> { .ok(list) }
    func terminalList() async -> Outcome<TermList> { .ok(list) }
    func watchTerminals(_ events: TermListEvents) async -> Outcome<TermStream> {
        events.list(list)
        return .ok(Stream())
    }
    func createTerminal(cwd: String?, command: String?, cols: UInt16, rows: UInt16) async -> Outcome<TermSession> { .ok(session()) }
    func attachTerminal(id: String, cols: UInt16, rows: UInt16, _ events: TermEvents) async -> Outcome<TermStream> {
        size = (cols, rows)
        self.events = events
        events.attached(session())
        // the replay, cut so that UTF-8 sequences (box drawing, ⏵, an emoji) are split between frames
        let replay = Array(Self.screen.utf8)
        var i = 0
        var step = 7
        while i < replay.count {
            let end = min(i + step, replay.count)
            events.output(base64: Data(replay[i..<end]).base64EncodedString(), replay: true)
            i = end
            step = step == 7 ? 5 : 7
        }
        events.replayed()
        return .ok(Stream())
    }
    func terminalInput(id: String, text: String) {
        for u in text.unicodeScalars {
            switch u.value {
            case 0x7F: received += "⌫"
            case 0x0D: received += "⏎"
            case 0..<0x20: received += "^" + String(UnicodeScalar(u.value + 0x40)!)
            default: received.unicodeScalars.append(u)
            }
        }
        echo(text)
    }
    func terminalPaste(id: String, text: String, submit: Bool) {
        received += "[paste:\(text)\(submit ? "⏎" : "")]"
        echo(text + (submit ? "\r" : ""))
    }
    func terminalResize(id: String, cols: UInt16, rows: UInt16) { size = (cols, rows) }
    func terminalFit(id: String, fit: TermFit) async -> Outcome<TermSession> {
        self.fit = fit
        return .ok(session())
    }
    func closeTerminal(id: String) async -> Outcome<Bool> { .ok(true) }
    func leaveTerminal() async {}

    /// What a shell's line editor shows for these keys.
    private func echo(_ text: String) {
        var out = ""
        for u in text.unicodeScalars {
            switch u.value {
            case 0x7F: out += "\u{8} \u{8}"
            case 0x0D: out += "\r\n\u{1b}[32m❯\u{1b}[0m "
            case 0x1B: out += "^["
            case 0..<0x20 where u.value != 0x0A: out += "^" + String(UnicodeScalar(u.value + 0x40)!)
            default: out.unicodeScalars.append(u)
            }
        }
        events?.output(base64: Data(out.utf8).base64EncodedString(), replay: false)
    }

    static let screen = "\u{1b}[38;5;173m╭──────────────────────────────────────────╮\r\n"
        + "│\u{1b}[0m ✻ Welcome to the garden-app session      \u{1b}[38;5;173m│\r\n"
        + "╰──────────────────────────────────────────╯\u{1b}[0m\r\n\r\n"
        + "> add a watering reminder to the plan 🌱\r\n\r\n"
        + "\u{1b}[37m⏺\u{1b}[0m I'll add the reminder to plan.md.\r\n"
        + "  ⎿  Updated plan.md with \u{1b}[1m3\u{1b}[0m additions\r\n\r\n"
        + "  ⏵⏵ auto mode on (shift+tab to cycle)  ⠋ ⣾\r\n\r\n"
        + "\u{1b}[32m❯\u{1b}[0m "
}

/// Signs anything: the stand-in Mac checks nothing.
private final class StandInSigner: Signer, @unchecked Sendable {
    func sign(payload: String) -> String? { "stand-in" }
}

struct TerminalCheckPage: View {
    @State private var mac = StandInMac()
    @State private var model: TerminalModel?

    var body: some View {
        GeometryReader { geo in
            let insets = PhoneInsets(top: geo.safeAreaInsets.top, bottom: geo.safeAreaInsets.bottom,
                                     left: geo.safeAreaInsets.leading, right: geo.safeAreaInsets.trailing)
            ZStack(alignment: .top) {
                Color.black.ignoresSafeArea()
                if let model { TerminalScreensFor(t: model, insets: insets, onClose: {}) }
                Text(mac.received.isEmpty ? "-" : mac.received)
                    .font(.system(size: 9, design: .monospaced)).foregroundStyle(.green)
                    .lineLimit(1)
                    .accessibilityIdentifier("terminal-received")
                    .padding(.top, 2)
            }
        }
        .task {
            let m = TerminalModel(api: mac, withWindow: { await $0() }, signer: { StandInSigner() },
                                  folders: { _, _, _ in .failed(.NotFound(detail: "No folders on the stand-in Mac.", linkCode: nil)) },
                                  say: { _ in })
            model = m
            if await m.open(), !UserDefaults.standard.bool(forKey: "FERBUITestTerminalList") { m.show("demo") }
        }
    }
}
#endif
