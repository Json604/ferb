import FerbAppModel
import FerbCore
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
    /// Close was pressed: the Mac is closing it (the red button says so until it is gone).
    @State private var closingBusy = false

    /// The session's More menu is open (its own, as Android's `menu`).
    @State private var more: Bool

    /// `asking`: Close's question already up for that session; `menuOpen`: the session's menu open (the pictures).
    init(t: TerminalModel, insets: PhoneInsets, onClose: @escaping () -> Void, asking: String? = nil, menuOpen: Bool = false) {
        self.t = t
        self.insets = insets
        self.onClose = onClose
        _closing = State(initialValue: asking)
        _more = State(initialValue: menuOpen)
    }

    var body: some View {
        ZStack {
            // the list and a session's terminal come in as the app's other screens do (kb PHN-623)
            MotionSwitch(t.screen == .closed ? TerminalModel.Screen.list : t.screen, kind: .screen) { screen in
                switch screen {
                case .terminal(let id):
                    TerminalSessionView(t: t, id: id, insets: insets, closing: $closing, more: $more)
                default:
                    TerminalListPage(title: L.s("terminal_title"), rows: (t.list?.sessions ?? []).map(Self.row), banner: banner,
                                     empty: L.s("terminal_empty"), note: t.list?.hookInstalled == false ? L.s("terminal_hook_off") : nil,
                                     waiting: t.reconnecting ? L.s("terminal_reconnecting") : (t.list == nil ? L.s("terminal_opening") : nil),
                                     newTitle: L.s("terminal_new"), notice: t.notice?.text, opening: t.list == nil && !t.reconnecting,
                                     insets: insets, spoken: Self.spoken,
                                     onClose: onClose,
                                     onRow: { i in if let s = t.list?.sessions[safe: i] { t.show(s.id) } },
                                     onMore: { i in closing = t.list?.sessions[safe: i]?.id },
                                     onNew: { t.startNew() },
                                     onDismissBanner: { t.dismissBanner() },
                                     onNotice: { t.clearNotice() })
                }
            }
            MotionSwitch(t.newTerminal == nil ? nil : 1, kind: .sheet) { _ in NewTerminalView(t: t, insets: insets) }
            // Close asks first (what runs in it stops): the shared question (Confirm, APP-1168), its Close in red words on a
            // pale red wash that says it is at work until the Mac closed it (the redesign's phonemore.terminal.list; PHN-416)
            MotionSwitch(closing, kind: .sheet) { id in
                let cancel = { if !closingBusy { closing = nil } }
                // red "Close terminal" with its ✕, saying "Closing" while the Mac closes it (phonemore.terminal.list)
                Confirm(title: L.s("terminal_close_title"), text: L.s("terminal_close_text"), act: L.s("terminal_close"), insets: insets,
                        busy: closingBusy, working: L.s("terminal_closing"), symbol: "xmark", close: cancel) {
                    closingBusy = true
                    Task {
                        await t.closeSession(id).value
                        closingBusy = false
                        closing = nil
                    }
                }
                .sensoryFeedback(.warning, trigger: id)
            }
            // the lock came back (five idle minutes, the phone locked): the terminal's dark place says so, with the
            // unlock as the one white pill ("Unlocking" while the phone's own prompt is up) and Close Terminal under it
            // (the redesign's phonemore.terminal.way · Locked again; the same page as Android's)
            if t.lockedAgain && t.screen != .closed {
                TerminalLockedPage(insets: insets, unlocking: t.opening, onUnlock: { t.unlockAgain() }, onClose: onClose).transition(.opacity)
            }
        }
        .animation(KitMotion.quick, value: t.lockedAgain && t.screen != .closed)
    }

    /// What a screen reader says for the marks without words: the catalog's, under Android's names (PHN-416).
    static var spoken: TerminalSpoken {
        TerminalSpoken(back: L.s("terminal_back"), more: L.s("terminal_more"), smaller: L.s("terminal_smaller"),
                       larger: L.s("terminal_larger"), send: L.s("terminal_send"))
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
                             places: places.map(Self.placeName), place: places.firstIndex(of: n.shown),
                             folder: n.shown, upTitle: L.s("terminal_up"), canGoUp: n.parent != nil,
                             folders: n.folders.map(\.name),
                             locked: Set(n.folders.indices.filter { n.folders[$0].locked }),
                             moreTitle: L.s("terminal_more_folders"), canMore: n.next != nil && !n.loading,
                             status: n.loading ? L.s("terminal_folders_loading")
                                 : (n.problem?.text ?? (n.folders.isEmpty ? L.s("terminal_no_folders") : nil)),
                             statusWorking: n.loading, statusProblem: !n.loading && n.problem != nil, retryTitle: L.s("try_again"),
                             onRetry: { t.goTo(n.folder, locked: n.locked) },
                             commandLabel: L.s("terminal_command"), commands: NewTerminal.commands, command: n.command,
                             startTitle: L.s(n.starting ? "terminal_starting" : "terminal_start"), starting: n.starting,
                             problem: n.startProblem?.text, insets: insets,
                             onClose: { t.cancelNew() },
                             onPlace: { i in t.goTo(places[i]) },
                             onUp: { if let p = n.parent { t.goTo(p) } },
                             onFolder: { i in if let f = n.folders[safe: i] { t.goTo(f.path, locked: f.locked) } },
                             onMoreFolders: { t.moreFolders() },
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
    @Binding var more: Bool
    @State private var holder = PageHolder()
    @State private var keyboard = KeyboardState()
    @State private var draft = ""
    @FocusState private var drafting: Bool

    private var page: TerminalPageController { holder.page }

    var body: some View {
        let s = t.session
        TerminalPage(title: s?.title ?? "", place: s?.shortCwd ?? "", size: s.map { "\($0.cols)×\($0.rows)" } ?? "",
                     status: t.reconnecting ? L.s("terminal_reconnecting") : nil,
                     connected: t.connected, fit: Self.fitWords(s?.fit ?? .auto), fitting: t.fitting, keys: keys, notice: t.notice?.text,
                     lost: t.inputLost ? L.s("terminal_input_lost") : nil, insets: insets,
                     showsDraft: t.draftOpen, menu: TerminalMenu(scrollEnd: L.s("terminal_scroll_end"), close: L.s("terminal_close")),
                     menuOpen: more, spoken: TerminalScreensFor.spoken,
                     onBack: {
                         more = false
                         t.back()
                     },
                     onFit: { t.cycleFit() },
                     onSmaller: { page.adjustFontSize(-1) }, onBigger: { page.adjustFontSize(1) },
                     onMore: { more.toggle() }, onKey: key,
                     onScrollEnd: {
                         more = false
                         t.scrollToBottom()
                     },
                     onCloseTerminal: {
                         more = false
                         closing = id
                     },
                     onNotice: { t.clearNotice() }) {
            TerminalWebView(controller: page)
        } draft: {
            TerminalDraft(empty: draft.isEmpty, sendLabel: L.s("terminal_send"), onSend: sendDraft) {
                TextField(L.s("terminal_draft_hint"), text: $draft, axis: .vertical)
                    .lineLimit(1...5)
                    .font(.system(size: 15))
                    .foregroundStyle(Ink.white)
                    .textInputAutocapitalization(.never)
                    .focused($drafting)
            }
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
            // the keyboard key is a symbol: a screen reader says the catalog's word (terminal_keyboard), as Android's
            let label = k.action == .keyboard ? L.s("terminal_keyboard") : k.label
            return KeyCap(label, symbol: k.action == .keyboard ? "keyboard" : nil, on: on, danger: k.danger)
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


/// Terminal locked again (the redesign's phonemore.terminal.way, Locked again): the terminal's dark page with its title
/// and ×, the lock, what happened, the unlock as the one white pill with the phone's own mark ("Unlocking" while the
/// phone's prompt is up) and Close Terminal on colour under it.
struct TerminalLockedPage: View {
    let insets: PhoneInsets
    var bio: Biometry = .current
    var unlocking = false
    var onUnlock: () -> Void = {}
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            DarkHead(L.s("terminal_title"), onClose: onClose)
            Spacer()
            VStack(spacing: 10) {
                Image(systemName: "lock.fill").font(.system(size: 26, weight: .medium)).foregroundStyle(.white.opacity(0.7)).padding(.bottom, 6)
                Text(L.s("terminal_locked_title")).phone(.heading, .white).accessibilityAddTraits(.isHeader)
                Text(L.bio("terminal_locked_text")).phone(.body, .white.opacity(0.65)).fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 36)
            Spacer()
            VStack(spacing: 8) {
                // "Unlocking" while the phone's own prompt is up
                PhonePill(L.bio("terminal_unlock"), symbol: bioSymbol(bio), look: .white,
                          phase: unlocking ? .working(L.s("terminal_unlocking")) : .idle, height: 50, action: unlocking ? nil : onUnlock)
                    .accessibilityIdentifier("terminal-unlock")
                PhonePill(L.s("terminal_leave"), look: .onColour, height: 48, action: onClose)
            }
            .padding(.horizontal, 20).padding(.bottom, 12)
        }
        .padding(.top, insets.top).padding(.bottom, insets.bottom)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
        .ignoresSafeArea()
        .accessibilityIdentifier("terminal-locked")
    }
}
