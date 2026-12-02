import FerbAppModel
import FerbDesign
import SwiftUI
import UIKit

// Terminal on the iPhone (HAND-730, PHN-857, T-1367): the list (the sessions, the banner of terminals opened before
// the hook, New terminal) and one session's terminal, over everything, from the Mac tab's Terminal row. The words are
// the catalog's; the look is FerbDesign's Terminal.swift (the same on Android, PHN-416).

/// Terminal's sheet: the list, a session's terminal, and New terminal over the list.
struct TerminalScreens: View {
    @Bindable var model: AppModel
    let insets: PhoneInsets

    var body: some View {
        if let t = model.terminal {
            TerminalScreensFor(t: t, insets: insets, onClose: { model.closeTerminal() })
                // opened over the page, it rises and fades in, and fades out (kb PHN-623)
                .presenceFade()
        }
    }
}

struct TerminalScreensFor: View {
    @Bindable var t: TerminalModel
    let insets: PhoneInsets
    let onClose: () -> Void
    /// The session Close asks about.
    @State private var closing: String?

    var body: some View {
        ZStack {
            // the list and a session's terminal come in as the app's other screens do (kb PHN-623)
            MotionSwitch(t.screen == .closed ? TerminalModel.Screen.list : t.screen, kind: .screen) { screen in
                switch screen {
                case .terminal(let id):
                    TerminalSessionView(t: t, id: id, insets: insets, closing: $closing)
                default:
                    TerminalListPage(title: L.s("terminal_title"), rows: (t.list?.sessions ?? []).map(Self.row), banner: banner,
                                     empty: L.s("terminal_empty"), note: t.list?.hookInstalled == false ? L.s("terminal_hook_off") : nil,
                                     newTitle: L.s("terminal_new"), notice: t.notice?.text, insets: insets,
                                     onClose: onClose,
                                     onRow: { i in if let s = t.list?.sessions[safe: i] { t.show(s.id) } },
                                     onMore: { i in closing = t.list?.sessions[safe: i]?.id },
                                     onNew: { t.startNew() },
                                     onDismissBanner: { t.dismissBanner() })
                }
            }
            MotionSwitch(t.newTerminal == nil ? nil : 1, kind: .sheet) { _ in NewTerminalView(t: t, insets: insets) }
        }
        .confirmationDialog(L.s("terminal_close_title"), isPresented: Binding(get: { closing != nil }, set: { if !$0 { closing = nil } }),
                            titleVisibility: .visible, presenting: closing) { id in
            Button(L.s("terminal_close"), role: .destructive) { t.closeSession(id) }
            Button(L.s("cancel"), role: .cancel) {}
        } message: { _ in
            Text(L.s("terminal_close_text"))
        }
    }

    /// The banner only when some terminal opened before the hook is still there and not put away (HAND-730).
    private var banner: TerminalBanner? {
        let shown = t.banner
        if shown.isEmpty { return nil }
        return TerminalBanner(title: L.s("terminal_banner_title"), text: L.s("terminal_banner_text"), rows: shown.map(Self.unwrapped))
    }

    static func row(_ s: TermSession) -> TerminalRowData {
        TerminalRowData(title: s.title, detail: "\(s.shortCwd) · \(s.app ?? L.s("terminal_from_phone"))", value: "\(s.cols)×\(s.rows)")
    }

    static func unwrapped(_ u: TermUnwrapped) -> (tty: String, line: String) {
        (u.tty, "\(u.command) · \(u.shortCwd) (\(u.app))")
    }
}

/// New terminal: a folder on the Mac and an optional command.
private struct NewTerminalView: View {
    @Bindable var t: TerminalModel
    let insets: PhoneInsets
    @FocusState private var typing: Bool

    var body: some View {
        if let n = t.newTerminal {
            let places = NewTerminal.places
            NewTerminalSheet(title: L.s("terminal_new"), folderLabel: L.s("terminal_folder"),
                             places: places.map(Self.placeName), place: places.firstIndex(of: n.folder),
                             folder: n.folder, upTitle: L.s("terminal_up"), canGoUp: n.parent != nil,
                             folders: n.folders.map(\.name),
                             status: n.loading ? L.s("terminal_folders_loading")
                                 : (n.problem?.text ?? (n.folders.isEmpty ? L.s("terminal_no_folders") : nil)),
                             commandLabel: L.s("terminal_command"), commands: NewTerminal.commands, command: n.command,
                             startTitle: L.s(n.starting ? "terminal_starting" : "terminal_start"), starting: n.starting,
                             problem: nil, insets: insets,
                             onClose: { t.cancelNew() },
                             onPlace: { i in t.goTo(places[i]) },
                             onUp: { if let p = n.parent { t.goTo(p) } },
                             onFolder: { i in if let f = n.folders[safe: i] { t.goTo(f.path) } },
                             onCommand: { i in t.chooseCommand(NewTerminal.commands[i]) },
                             onStart: {
                                 typing = false
                                 t.create(estimate: Self.estimate(insets))
                             }) {
                TextField(L.s("terminal_command_hint"), text: Binding(get: { t.newTerminal?.command ?? "" }, set: { t.setCommand($0) }))
                    .font(.system(size: 15, design: .monospaced))
                    .foregroundStyle(Ink.black)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .focused($typing)
                    .onSubmit { t.create(estimate: Self.estimate(insets)) }
            }
        }
    }

    static func placeName(_ path: String) -> String {
        path == "~" ? L.s("terminal_home") : (path as NSString).lastPathComponent
    }

    /// The phone's terminal size before the page has measured itself (12-point text in the page's padding); the
    /// terminal's own fit corrects it when it attaches (Auto Fit).
    static func estimate(_ insets: PhoneInsets) -> (cols: UInt16, rows: UInt16) {
        let screen = UIScreen.main.bounds.size
        let cols = Int((screen.width - 14) / 7.23)
        let rows = Int((screen.height - insets.top - insets.bottom - 56 - 48 - 10) / 14.2)
        return (UInt16(clamping: max(cols, 24)), UInt16(clamping: max(rows, 10)))
    }
}

/// Whether the hidden field has the keyboard (the ⌨ key shows it).
@MainActor
@Observable
private final class KeyboardState {
    var up = false
}

/// Holds the page made once for the view's life: SwiftUI makes a view's @State initial value again at every init of
/// the view and keeps only the first, so the web view itself is made only when first asked for.
@MainActor
private final class PageHolder {
    lazy var page = TerminalPageController()
}

/// One session's terminal: the page, the quick keys, the Draft box.
private struct TerminalSessionView: View {
    @Bindable var t: TerminalModel
    let id: String
    let insets: PhoneInsets
    @Binding var closing: String?
    @State private var holder = PageHolder()
    @State private var keyboard = KeyboardState()
    @State private var draft = ""
    @State private var more = false
    @FocusState private var drafting: Bool

    private var page: TerminalPageController { holder.page }

    var body: some View {
        let s = t.session
        let size = s.map { "\($0.cols)×\($0.rows)" } ?? ""
        let place = s?.shortCwd ?? ""
        TerminalPage(title: s?.title ?? "", detail: t.connected ? [place, size].filter { !$0.isEmpty }.joined(separator: " · ") : L.s("terminal_reconnecting"),
                     connected: t.connected, fit: Self.fitWords(s?.fit ?? .auto), keys: keys, notice: t.notice?.text, insets: insets,
                     showsDraft: t.draftOpen,
                     onBack: { t.back() }, onFit: { t.cycleFit() },
                     onSmaller: { page.adjustFontSize(-1) }, onBigger: { page.adjustFontSize(1) },
                     onMore: { more = true }, onKey: key) {
            TerminalWebView(controller: page)
        } draft: {
            TerminalDraft(empty: draft.isEmpty, onSend: sendDraft) {
                TextField(L.s("terminal_draft_hint"), text: $draft, axis: .vertical)
                    .lineLimit(1...5)
                    .font(.system(size: 15))
                    .foregroundStyle(Ink.white)
                    .textInputAutocapitalization(.never)
                    .focused($drafting)
            }
        }
        .confirmationDialog("", isPresented: $more, titleVisibility: .hidden) {
            Button(L.s("terminal_scroll_end")) { t.scrollToBottom() }
            Button(L.s("terminal_close"), role: .destructive) { closing = id }
            Button(L.s("cancel"), role: .cancel) {}
        }
        .onAppear(perform: connect)
        .onDisappear {
            page.host.field.hideKeyboard()
            if t.display === page { t.display = nil }
            t.displayGone()
        }
        .onChange(of: t.draftOpen) { _, open in drafting = open }
    }

    private var keys: [KeyCap] {
        TermKey.strip.map { k in
            let on: Bool = switch k.action {
            case .keyboard: keyboard.up
            case .ctrl: t.ctrlArmed
            case .draft: t.draftOpen
            default: false
            }
            return KeyCap(k.label, symbol: k.action == .keyboard ? "keyboard" : nil, on: on, danger: k.danger)
        }
    }

    private func connect() {
        let page = self.page
        let t = self.t
        t.display = page
        page.onReady = { cols, rows in t.fitted(cols: cols, rows: rows) }
        page.onResize = { cols, rows in t.fitted(cols: cols, rows: rows) }
        // a swipe on a full-screen program is an arrow key
        page.onInput = { bytes in t.type(bytes) }
        // a tap on the terminal brings the keyboard, unless the Draft box is open (the experiment's)
        page.onTap = { [weak page] in if !t.draftOpen { page?.host.field.showKeyboard() } }
        let field = page.host.field
        field.onKeyboard = { [keyboard] up in keyboard.up = up }
        field.onSend = { send in
            switch send {
            case .keys(let k): t.type(k)
            case .paste(let p): t.paste(p)
            }
        }
        field.onHardwareKey = { bytes in t.type(bytes) }
        // shown again after it went: the page measures itself again, which attaches
        page.fitNow()
    }

    private func key(_ i: Int) {
        guard let k = TermKey.strip[safe: i] else { return }
        let field = page.host.field
        switch k.action {
        case .keyboard:
            if t.draftOpen { t.setDraft(false) }
            if field.isFirstResponder { field.hideKeyboard() } else { field.showKeyboard() }
        case .send(let bytes):
            if TermKey.freshWord(bytes) { field.freshWord() }
            t.type(bytes)
        case .ctrl:
            t.toggleCtrl()
        case .paste:
            guard let text = UIPasteboard.general.string, !text.isEmpty else { return }
            if t.draftOpen { draft += text } else { t.paste(text) }
        case .draft:
            if !t.draftOpen { field.hideKeyboard() }
            t.setDraft(!t.draftOpen)
        }
    }

    private func sendDraft() {
        let text = draft
        draft = ""
        t.sendDraft(text)
    }

    static func fitWords(_ f: TermFit) -> String {
        switch f {
        case .auto: L.s("terminal_fit_auto")
        case .phone: L.s("terminal_fit_phone")
        case .mac: L.s("terminal_fit_mac")
        }
    }
}

private extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
