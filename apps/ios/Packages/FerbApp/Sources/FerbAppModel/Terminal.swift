import FerbCore
import FerbMobile
import Foundation
import Observation

/// What draws the terminal (the xterm.js page): the model writes the Mac's bytes to it and tells it how to fit.
@MainActor
public protocol TermDisplay: AnyObject {
    /// Clear the terminal (xterm's reset): `attached` and `reset` come before a replay.
    func clear()
    /// Raw bytes as base64, written as a Uint8Array (never as text).
    func write(base64: String)
    /// The replay is complete: to the bottom, and fit now.
    func replayed()
    func scrollToBottom()
    /// Mac Width shows the Mac's whole screen, its columns and its rows (scrolling over it): a program that places its
    /// lines by row number, as Claude Code does, then draws them where the Mac does (the owner's gap, 2026-12-03). nil
    /// fits the phone.
    func fixedSize(_ size: TermSize?)
}

/// A terminal's size in cells.
public struct TermSize: Equatable, Sendable {
    public let cols: Int
    public let rows: Int
    public init(cols: Int, rows: Int) {
        self.cols = cols
        self.rows = rows
    }
    /// Mac Width's size for [s]: the Mac's columns and rows; nil in the other fits (the phone's own).
    init?(fixedFor s: TermSession) {
        guard s.fit == .mac else { return nil }
        self.init(cols: Int(s.cols), rows: Int(s.rows))
    }
}

/// The New terminal sheet (the owner's experiment's NewTerminalBottomSheet): a folder on the Mac, chosen by going into
/// folders from the Mac's places (the Files listing, folders only, a page at a time; a key place asks for Face ID /
/// Touch ID, PHN-121), and an optional command, empty by default. The same as Android's (PHN-416).
public struct NewTerminal: Equatable, Sendable {
    /// One folder inside the one shown.
    public struct Choice: Equatable, Sendable {
        public let name: String
        public let path: String
        /// One of the Mac's key places: going into it asks for a fresh proof (PHN-121).
        public let locked: Bool
        public init(name: String, path: String, locked: Bool = false) {
            self.name = name
            self.path = path
            self.locked = locked
        }
    }

    /// The folder the terminal starts in: the Mac's path as its listing gives it, or the place asked for while it is read.
    public var folder: String
    /// The folder as the sheet names it: the Mac's home is `~` (`~/Desktop/FERB`, …).
    public var shown: String
    public var parent: String?
    public var folders: [Choice] = []
    /// The folder is one of the Mac's key places (its listing asked for the proof): its next page asks again.
    public var locked = false
    /// More folders: the listing's next page.
    public var next: String?
    public var loading = true
    /// Why the folder couldn't be read (said in the folder's box, with Try again).
    public var problem: Note?
    /// Why the terminal didn't start (said right above Start, where the finger was: the redesign's
    /// phonemore.terminal.new).
    public var startProblem: Note?
    /// What is typed into the shell once it starts; empty: a plain terminal.
    public var command = ""
    public var starting = false

    public init(folder: String, shown: String? = nil, parent: String? = nil, folders: [Choice] = [], locked: Bool = false,
                next: String? = nil, loading: Bool = true, problem: Note? = nil, command: String = "", starting: Bool = false) {
        self.folder = folder
        self.shown = shown ?? folder
        self.parent = parent
        self.folders = folders
        self.locked = locked
        self.next = next
        self.loading = loading
        self.problem = problem
        self.command = command
        self.starting = starting
    }

    /// The places the sheet starts from (the Files tab's three and the Mac's home).
    public static let places = ["~", "~/Desktop", "~/Documents", "~/Downloads"]
    /// The commands one tap fills in (the owner's: claude, codex, agy; empty stays a plain terminal).
    public static let commands = ["claude", "codex", "agy"]
}

/// Terminal sessions on the phone (HAND-730, PHN-857; T-1366's protocol): the Terminal list (the sessions, the banner
/// of terminals opened before the hook, New terminal) and one session's terminal. Opening Terminal asks this phone's
/// own Face ID / Touch ID and makes the Mac's signed `pty.open`, as a saved secret is shown (GATE-634); every other
/// call rides the grant that gives. When the Mac says the grant ended (`fresh_unlock_required`: the phone locked, idle,
/// 12 hours), Terminal is opened again (the prompt and `pty.open`) and what was shown is watched and attached again.
/// The Mac's bytes go only to the display; nothing of a session is kept or logged. (The twin of Android's.)
@MainActor
@Observable
public final class TerminalModel {
    public enum Screen: Hashable, Sendable {
        case closed
        case list
        case terminal(String)
    }

    public private(set) var screen: Screen = .closed
    /// The list as the Mac last said it (nil before Terminal opened).
    public private(set) var list: TermList?
    /// The session shown, as the Mac last said it.
    public private(set) var session: TermSession?
    /// The shown session's stream is attached.
    public private(set) var connected = false
    /// A stream dropped with the link: the list and the terminal come again once it is back (the pages say so, as
    /// Android's `reconnecting`).
    public private(set) var reconnecting = false
    /// The prompt and `pty.open` are under way.
    public private(set) var opening = false
    /// The grant ended (`fresh_unlock_required`): the page says Terminal is locked and waits for his press of the unlock
    /// (the redesign's phonemore.terminal.way · Locked again, one page for both phones); `unlockAgain` asks.
    public private(set) var lockedAgain = false
    @ObservationIgnored private var afterUnlock: (@MainActor () -> Void)?
    /// A change of the fit is on its way to the Mac: the fit's words go grey until it answers (phonemore.terminal.session).
    public private(set) var fitting = false
    /// The paired Mac's FERB has no terminals (`mac_link_older`): Terminal is hidden until the link connects again.
    public private(set) var unsupported = false
    /// The banner's ×: the unwrapped terminals put away, by tty (kept only while they are still there).
    public private(set) var dismissed: Set<String> = []
    public private(set) var ctrlArmed = false
    public private(set) var draftOpen = false
    public private(set) var newTerminal: NewTerminal?
    /// A line over the Terminal screens (they cover the tabs, so the app's own note can't show there).
    public private(set) var notice: Note?
    /// What he typed may not have reached the Mac: the line above the keys with its amber dot stays until a key typed
    /// after it is answered by the Mac's screen (phonemore.terminal.session).
    public private(set) var inputLost = false
    @ObservationIgnored private var typedSinceLost = false

    /// The unwrapped terminals the banner lists; the banner shows only when this is not empty (HAND-730).
    public var banner: [TermUnwrapped] { Self.banner(list?.unwrapped ?? [], dismissed: dismissed) }

    /// The banner rule (HAND-730: "we'll detect if any and only then send this alert"): every unwrapped terminal not put
    /// away; empty draws nothing.
    public nonisolated static func banner(_ unwrapped: [TermUnwrapped], dismissed: Set<String>) -> [TermUnwrapped] {
        unwrapped.filter { !dismissed.contains($0.tty) }
    }

    @ObservationIgnored private let api: TerminalApi
    /// The Mac's unlock window around `pty.open` (Unlocker.run: a window that closed is unlocked and the call made once
    /// more).
    @ObservationIgnored private let withWindow: @MainActor (@MainActor () async -> Outcome<TermList>) async -> Outcome<TermList>
    /// The signer for `pty.open` (AppModel.freshSigner: the Face ID / Touch ID key where the phone has one); nil when he
    /// cancelled or no key can sign (the app said why).
    @ObservationIgnored private let signer: @MainActor () async -> Signer?
    /// The Files listing of one folder on the Mac (the New terminal sheet's folders): its path, whether it is a key
    /// place (asked with a fresh proof), and the page after which to go on (nil: the first).
    @ObservationIgnored private let folders: @MainActor (String, Bool, String?) async -> Outcome<Folder>
    /// The Mac's home (learnt from the sheet's first listing), so a folder is shown from `~`.
    @ObservationIgnored private var home: String?
    /// Where the last new terminal started: the next sheet starts there.
    @ObservationIgnored private var lastFolder: (path: String, locked: Bool)?
    /// A line for the app's own note (before the Terminal screens show).
    @ObservationIgnored private let say: @MainActor (Note) -> Void
    /// Terminal closed by itself (the unlock was cancelled, the Mac is older): the app's sheet goes.
    @ObservationIgnored public var onClosed: (@MainActor () -> Void)?
    @ObservationIgnored public weak var display: TermDisplay?

    @ObservationIgnored private var watchStream: TermStream?
    @ObservationIgnored private var attachStream: TermStream?
    @ObservationIgnored private var watchGen = 0
    @ObservationIgnored private var attachGen = 0
    /// An attach asked and not answered yet.
    @ObservationIgnored private var attaching = false
    /// The phone's fitted size, from the display (nil before it measured).
    @ObservationIgnored public private(set) var size: (cols: UInt16, rows: UInt16)?
    /// Opened again for `fresh_unlock_required` since the last answer that rode the grant: a second refusal in a row
    /// closes Terminal instead of asking again and again.
    @ObservationIgnored private var reopened = false
    @ObservationIgnored private var linkWasOnline = true
    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    /// A Mac tab's session that wasn't there when attached again (HAND-731): FERB on the Mac restarted, and the tab,
    /// which holds its own session, rejoins with the same id about 5 s after FERB is back. The terminal waits for the
    /// list to show it again, then attaches; not back within `rejoinWindow`, the list shows.
    @ObservationIgnored private var rejoining: String?
    /// Tries since the last attach that worked, when the list already showed the session (bounded: never a loop).
    @ObservationIgnored private var rejoinTries = 0
    public static let rejoinWindow: Double = 12
    /// The wait for a rejoin (a test gives its own).
    @ObservationIgnored public var rejoinDelay: @Sendable (Double) async -> Void = { s in
        try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000))
    }

    public init(api: TerminalApi,
                withWindow: @escaping @MainActor (@MainActor () async -> Outcome<TermList>) async -> Outcome<TermList>,
                signer: @escaping @MainActor () async -> Signer?,
                folders: @escaping @MainActor (String, Bool, String?) async -> Outcome<Folder>, say: @escaping @MainActor (Note) -> Void) {
        self.api = api
        self.withWindow = withWindow
        self.signer = signer
        self.folders = folders
        self.say = say
    }

    public var showing: Bool { screen != .closed }

    // ---- opening and leaving -----------------------------------------------------------------------------------------

    /// Terminal's row: this phone's own prompt, then `pty.open`. True when the list is shown.
    public func open() async -> Bool {
        if opening { return false }
        opening = true
        defer { opening = false }
        reopened = false
        guard let r = await unlockAndOpen() else { return false }
        switch r {
        case .ok(let l):
            screen = .list
            listed(l, riding: false)
            watch()
            return true
        case .failed(let e):
            openFailed(e)
            return false
        }
    }

    /// The prompt and the signed `pty.open`; nil when he cancelled the prompt or no key could sign (said already).
    private func unlockAndOpen() async -> Outcome<TermList>? {
        guard let s = await signer() else { return nil }
        let r = await withWindow { [api] in await api.openTerminal(signer: s) }
        if case .failed(let e) = r, case .NotSigned = e { return nil }
        return r
    }

    private func openFailed(_ e: FerbError) {
        if e.linkCode == "mac_link_older" { unsupported = true }
        say(AppModel.errorNote(e))
    }

    /// The Terminal screen closed (its ×, the app locked, Terminal closing by itself): the streams end and the grant is
    /// given back (`pty.leave`).
    public func leave() {
        let was = screen != .closed || watchStream != nil || attachStream != nil
        watchGen += 1
        attachGen += 1
        watchStream?.close()
        attachStream?.close()
        watchStream = nil
        attachStream = nil
        attaching = false
        rejoining = nil
        screen = .closed
        list = nil
        session = nil
        connected = false
        reconnecting = false
        newTerminal = nil
        draftOpen = false
        ctrlArmed = false
        notice = nil
        reopened = false
        lockedAgain = false
        afterUnlock = nil
        if was { Task { [api] in await api.leaveTerminal() } }
    }

    /// Terminal can't go on (the unlock again was cancelled, or refused): it closes, and the app's sheet with it.
    private func closeItself(_ why: Note?) {
        leave()
        if let why { say(why) }
        onClosed?()
    }

    /// The grant ended (`fresh_unlock_required`): Terminal says it is locked and waits for the owner's press of the unlock
    /// (`unlockAgain`: the prompt and `pty.open` again, then `then`: watch, attach). A second refusal with nothing
    /// between closes Terminal.
    private func openAgain(then: @escaping @MainActor () -> Void) {
        guard !opening else { return }
        if reopened {
            closeItself(Note("err_needs_unlock"))
            return
        }
        reopened = true
        lockedAgain = true
        afterUnlock = then
    }

    /// The Locked again page's unlock: this phone's own prompt and `pty.open`, then what was open goes on. He cancelled
    /// the prompt: Terminal closes.
    public func unlockAgain() {
        guard lockedAgain, !opening else { return }
        opening = true
        Task {
            let r = await unlockAndOpen()
            opening = false
            guard screen != .closed else { return }
            lockedAgain = false
            let then = afterUnlock
            afterUnlock = nil
            switch r {
            case .ok(let l)?:
                listed(l, riding: false)
                then?()
            case .failed(let e)?:
                if e.linkCode == "mac_link_older" { unsupported = true }
                closeItself(AppModel.errorNote(e))
            case nil:
                closeItself(nil)
            }
        }
    }

    // ---- the list ----------------------------------------------------------------------------------------------------

    private func watch() {
        watchGen += 1
        let gen = watchGen
        watchStream?.close()
        watchStream = nil
        let events = ListEvents(self, gen)
        Task {
            let r = await api.watchTerminals(events)
            guard gen == watchGen, screen != .closed else {
                if case .ok(let s) = r { s.close() }
                return
            }
            switch r {
            case .ok(let s): watchStream = s
            case .failed(let e): streamFailed(e, attach: false)
            }
        }
    }

    fileprivate func listed(_ gen: Int, _ l: TermList) {
        guard gen == watchGen, screen != .closed else { return }
        listed(l, riding: true)
        // the Mac tab came back after FERB's restart: the same id, attached again (the replay brings its screen)
        if let id = rejoining, screen == .terminal(id), l.sessions.contains(where: { $0.id == id }) {
            rejoining = nil
            attach()
        }
    }

    /// `riding`: the list came on the grant (a watch's frame), so opening again worked: a later refusal may ask again.
    private func listed(_ l: TermList, riding: Bool) {
        list = l
        reconnecting = false
        if riding { reopened = false }
        // a terminal put away stays away only while it is still there (the experiment's intersect)
        let ttys = Set(l.unwrapped.map(\.tty))
        if !dismissed.isSubset(of: ttys) { dismissed = dismissed.intersection(ttys) }
        if case .terminal(let id) = screen, let s = l.sessions.first(where: { $0.id == id }), session == nil { session = s }
    }

    fileprivate func listEnded(_ gen: Int, code: String?) {
        guard gen == watchGen, screen != .closed else { return }
        watchStream = nil
        guard let code else { return }
        if code == "fresh_unlock_required" {
            openAgain { [weak self] in self?.resume() }
        } else {
            // the link dropped: watched again when it is back (linkOnline)
            reconnecting = true
        }
    }

    /// The banner's ×: every unwrapped terminal shown now is put away (one opened later shows the banner again).
    public func dismissBanner() {
        dismissed.formUnion((list?.unwrapped ?? []).map(\.tty))
    }

    // ---- one terminal ------------------------------------------------------------------------------------------------

    /// A session's row: its terminal (attached once the display has measured itself).
    public func show(_ id: String) {
        guard screen != .closed else { return }
        rejoining = nil
        rejoinTries = 0
        attachGen += 1
        attachStream?.close()
        attachStream = nil
        attaching = false
        screen = .terminal(id)
        session = list?.sessions.first { $0.id == id }
        connected = false
        ctrlArmed = false
        draftOpen = false
        notice = nil
        if size != nil { attach() }
    }

    /// The terminal's way back: the list (still watched).
    public func back() {
        guard case .terminal = screen else { return }
        rejoining = nil
        attachGen += 1
        attachStream?.close()
        attachStream = nil
        attaching = false
        screen = .list
        session = nil
        inputLost = false
        connected = false
        ctrlArmed = false
        draftOpen = false
    }

    /// The display measured itself (first, or its size changed: the keyboard, a font size, the phone turned).
    public func fitted(cols: Int, rows: Int) {
        guard cols > 0, rows > 0 else { return }
        let first = size == nil
        let s = (UInt16(clamping: cols), UInt16(clamping: rows))
        if let size, size.cols == s.0, size.rows == s.1, !first { return }
        size = s
        guard case .terminal(let id) = screen else { return }
        if attachStream == nil && !attaching {
            attach()
        } else if !first {
            api.terminalResize(id: id, cols: s.0, rows: s.1)
        }
    }

    /// The display went (the terminal's page closed): the next one measures again.
    public func displayGone() {
        size = nil
    }

    private func attach() {
        guard case .terminal(let id) = screen, let size else { return }
        attachGen += 1
        let gen = attachGen
        attachStream?.close()
        attachStream = nil
        attaching = true
        let events = AttachEvents(self, gen)
        Task {
            let r = await api.attachTerminal(id: id, cols: size.cols, rows: size.rows, events)
            guard gen == attachGen, screen == .terminal(id) else {
                if case .ok(let s) = r { s.close() }
                return
            }
            attaching = false
            switch r {
            case .ok(let s): attachStream = s
            case .failed(let e): streamFailed(e, attach: true)
            }
        }
    }

    /// A watch or an attach refused: the grant ended (open again), the session ended (the list), or the Mac's words.
    private func streamFailed(_ e: FerbError, attach: Bool) {
        if e.linkCode == "fresh_unlock_required" {
            openAgain { [weak self] in self?.resume() }
        } else if attach && (e.linkCode == "not_found" || e.code == "not_found") {
            gone()
        } else if e.linkCode == "mac_link_older" {
            unsupported = true
            closeItself(AppModel.errorNote(e))
        } else {
            tell(AppModel.errorNote(e))
        }
    }

    /// The shown session isn't on the Mac (`not_found`). A Mac tab's comes back after FERB restarts (HAND-731): wait for
    /// the list to show it, at most `rejoinWindow`; any other is gone: the list.
    private func gone() {
        guard case .terminal(let id) = screen else { return }
        guard session?.startedBy == "mac" else { return back() }
        attachStream?.close()
        attachStream = nil
        attaching = false
        connected = false
        if rejoining == id { return }
        rejoining = id
        let gen = attachGen
        let wait = rejoinDelay
        Task { [weak self] in
            await wait(Self.rejoinWindow)
            guard let self, self.rejoining == id, gen == self.attachGen, self.screen == .terminal(id) else { return }
            self.rejoining = nil
            self.back()
        }
        // the list already has it (it came back between the attach and its answer): another try in a moment, a few times
        if list?.sessions.contains(where: { $0.id == id }) == true, rejoinTries < 3 {
            rejoinTries += 1
            Task { [weak self] in
                await wait(1)
                guard let self, self.rejoining == id, gen == self.attachGen, self.screen == .terminal(id) else { return }
                self.rejoining = nil
                self.attach()
            }
        }
    }

    /// After Terminal opened again, or the link came back: the list watched and the terminal shown attached again.
    private func resume() {
        guard screen != .closed else { return }
        watch()
        if case .terminal = screen, size != nil { attach() }
    }

    /// The link is online (true) or not. Back online, what was open is watched and attached again (the replay brings
    /// the screen back), and a Mac that was older is asked again.
    public func linkOnline(_ online: Bool) {
        defer { linkWasOnline = online }
        guard online, !linkWasOnline else { return }
        unsupported = false
        guard screen != .closed else { return }
        if watchStream == nil { watch() }
        if case .terminal = screen, attachStream == nil, !attaching, size != nil { attach() }
    }

    fileprivate func attached(_ gen: Int, _ s: TermSession) {
        guard gen == attachGen, screen == .terminal(s.id) else { return }
        reopened = false
        rejoinTries = 0
        let fitChanged = session?.fit != s.fit || (s.fit == .mac && (session?.cols != s.cols || session?.rows != s.rows))
        session = s
        connected = true
        reconnecting = false
        display?.clear()
        if fitChanged || s.fit == .mac { display?.fixedSize(TermSize(fixedFor: s)) }
    }

    fileprivate func output(_ gen: Int, _ b64: String) {
        guard gen == attachGen else { return }
        display?.write(base64: b64)
        // the Mac's screen answered a key typed after the loss: the keys reach it again
        if inputLost && typedSinceLost { inputLost = false; typedSinceLost = false }
    }

    fileprivate func replayed(_ gen: Int) {
        guard gen == attachGen else { return }
        display?.replayed()
    }

    fileprivate func reset(_ gen: Int) {
        guard gen == attachGen else { return }
        display?.clear()
    }

    fileprivate func changed(_ gen: Int, _ s: TermSession) {
        guard gen == attachGen, screen == .terminal(s.id) else { return }
        let fitChanged = session?.fit != s.fit || (s.fit == .mac && (session?.cols != s.cols || session?.rows != s.rows))
        session = s
        if fitChanged { display?.fixedSize(TermSize(fixedFor: s)) }
    }

    /// The session ended (its Mac tab closed, a phone closed it, the shell exited, FERB stopped): back to the list.
    fileprivate func exited(_ gen: Int) {
        guard gen == attachGen else { return }
        attachStream = nil
        back()
    }

    fileprivate func inputFailed(_ gen: Int, code: String) {
        guard gen == attachGen else { return }
        switch code {
        case "fresh_unlock_required": openAgain { [weak self] in self?.resume() }
        case "not_found": gone()
        default: inputLost = true; typedSinceLost = false
        }
    }

    fileprivate func attachEnded(_ gen: Int, code: String?) {
        guard gen == attachGen else { return }
        attachStream = nil
        attaching = false
        connected = false
        guard let code else { return }
        if code == "fresh_unlock_required" {
            openAgain { [weak self] in self?.resume() }
        } else if code == "not_found" {
            gone()
        } else {
            // the link dropped: attached again when it is back (linkOnline); the replay brings the screen back
            reconnecting = true
        }
    }

    // ---- typing --------------------------------------------------------------------------------------------------------

    /// Keys from the hidden field or the strip, as typed: with Ctrl armed a single letter goes as its control character.
    public func type(_ text: String) {
        guard case .terminal(let id) = screen, !text.isEmpty else { return }
        var out = text
        if ctrlArmed {
            let (t, used) = TermCtrl.apply(text)
            if used {
                ctrlArmed = false
                out = t
            }
        }
        api.terminalInput(id: id, text: out)
        if inputLost { typedSinceLost = true }
    }

    /// Text pasted (the strip's Paste, several lines from the keyboard): one paste, bracketed when the program asks.
    public func paste(_ text: String) {
        guard case .terminal(let id) = screen, !text.isEmpty else { return }
        api.terminalPaste(id: id, text: text, submit: false)
        if inputLost { typedSinceLost = true }
        display?.scrollToBottom()
    }

    /// The Draft box's send: the message as one paste and Enter after it (28 ms later, the Mac's side, so the program
    /// sees the text before Enter); an empty box sends Enter alone.
    public func sendDraft(_ text: String) {
        guard case .terminal(let id) = screen else { return }
        if text.isEmpty {
            type("\r")
        } else {
            api.terminalPaste(id: id, text: text, submit: true)
            if inputLost { typedSinceLost = true }
        }
        display?.scrollToBottom()
    }

    public func toggleCtrl() { ctrlArmed.toggle() }

    public func setDraft(_ open: Bool) { draftOpen = open }

    /// The fit pill: Auto Fit → Fit Phone → Mac Width → Auto Fit.
    @discardableResult
    public func cycleFit() -> Task<Void, Never>? {
        guard case .terminal(let id) = screen, let s = session else { return nil }
        let next = s.fit.next
        fitting = true
        return Task {
            defer { fitting = false }
            switch await api.terminalFit(id: id, fit: next) {
            case .ok(let changed):
                guard screen == .terminal(changed.id) else { return }
                session = changed
                display?.fixedSize(TermSize(fixedFor: changed))
            case .failed(let e): streamFailed(e, attach: true)
            }
        }
    }

    /// Close: the session's shell and programs end (a Mac tab's closes its tab).
    @discardableResult
    public func closeSession(_ id: String) -> Task<Void, Never> {
        Task {
            switch await api.closeTerminal(id: id) {
            case .ok:
                if screen == .terminal(id) { back() }
                list?.sessions.removeAll { $0.id == id }
            case .failed(let e): streamFailed(e, attach: false)
            }
        }
    }

    public func scrollToBottom() { display?.scrollToBottom() }

    // ---- New terminal --------------------------------------------------------------------------------------------------

    /// New terminal: the sheet, in the folder where the last one started, else at the Mac's home (as Android's).
    @discardableResult
    public func startNew() -> Task<Void, Never>? {
        guard screen == .list else { return nil }
        let from = lastFolder ?? (path: "~", locked: false)
        newTerminal = NewTerminal(folder: from.path, shown: shown(from.path), locked: from.locked)
        return goTo(from.path, locked: from.locked)
    }

    /// Into a folder (a place, a folder's row, Up): its folders are listed; a key place asks for its proof (PHN-121).
    @discardableResult
    public func goTo(_ path: String, locked: Bool = false) -> Task<Void, Never>? {
        guard newTerminal != nil else { return nil }
        newTerminal?.folder = path
        newTerminal?.shown = shown(path)
        newTerminal?.locked = locked
        // the folder being read shows no rows of the one before (Reading the folders… in their place)
        newTerminal?.folders = []
        newTerminal?.next = nil
        newTerminal?.loading = true
        newTerminal?.problem = nil
        return Task {
            let r = await folders(path, locked, nil)
            guard newTerminal?.folder == path else { return }
            newTerminal?.loading = false
            switch r {
            case .ok(let f):
                learnHome(asked: path, real: f.path)
                newTerminal?.folder = f.path
                newTerminal?.shown = shown(f.path)
                newTerminal?.parent = f.parent
                newTerminal?.locked = f.locked
                newTerminal?.next = f.next
                newTerminal?.folders = Self.choices(f)
            case .failed(let e):
                if case .NotSigned = e {} else { newTerminal?.problem = AppModel.errorNote(e) }
            }
        }
    }

    /// More folders: the listing's next page, under the folders shown (a key place asks for its proof again).
    @discardableResult
    public func moreFolders() -> Task<Void, Never>? {
        guard let n = newTerminal, let next = n.next, !n.loading else { return nil }
        newTerminal?.loading = true
        return Task {
            let r = await folders(n.folder, n.locked, next)
            guard newTerminal?.folder == n.folder, newTerminal?.next == next else { return }
            newTerminal?.loading = false
            switch r {
            case .ok(let f):
                newTerminal?.folders += Self.choices(f)
                newTerminal?.next = f.next
            case .failed(let e):
                if case .NotSigned = e {} else { newTerminal?.problem = AppModel.errorNote(e) }
            }
        }
    }

    private static func choices(_ f: Folder) -> [NewTerminal.Choice] {
        f.entries.filter(\.dir).map { NewTerminal.Choice(name: $0.name, path: $0.path, locked: $0.locked) }
    }

    /// The Mac's home from a listing asked as `~` or `~/place` (the Mac gives real paths).
    private func learnHome(asked: String, real: String) {
        guard home == nil else { return }
        if asked == "~" {
            home = real
        } else if asked.hasPrefix("~/"), real.hasSuffix(String(asked.dropFirst())) {
            home = String(real.dropLast(asked.count - 1))
        }
    }

    /// A path as the sheet shows it: from `~` when it is in the Mac's home.
    private func shown(_ path: String) -> String {
        guard let h = home else { return path }
        if path == h { return "~" }
        if path.hasPrefix(h + "/") { return "~" + path.dropFirst(h.count) }
        return path
    }

    public func setCommand(_ text: String) { newTerminal?.command = text }

    /// A chip: its command, or empty again when it is the one filled in.
    public func chooseCommand(_ c: String) {
        guard let now = newTerminal?.command else { return }
        newTerminal?.command = now == c ? "" : c
    }

    public func cancelNew() { newTerminal = nil }

    /// Start terminal: a login shell in the folder, the command typed into it once it starts; its terminal shows.
    /// `estimate` is the phone's size before the terminal has measured itself.
    @discardableResult
    public func create(estimate: (cols: UInt16, rows: UInt16)) -> Task<Void, Never>? {
        guard var n = newTerminal, !n.starting else { return nil }
        n.starting = true
        n.startProblem = nil
        newTerminal = n
        let command = n.command.trimmingCharacters(in: .whitespacesAndNewlines)
        let s = size ?? estimate
        return Task {
            let r = await api.createTerminal(cwd: n.folder, command: command.isEmpty ? nil : command, cols: s.cols, rows: s.rows)
            newTerminal?.starting = false
            switch r {
            case .ok(let made):
                newTerminal = nil
                lastFolder = (n.folder, n.locked)
                if !(list?.sessions.contains { $0.id == made.id } ?? true) { list?.sessions.append(made) }
                show(made.id)
                if session == nil { session = made }
            case .failed(let e):
                if e.linkCode == "fresh_unlock_required" {
                    newTerminal = nil
                    openAgain { [weak self] in self?.resume() }
                } else {
                    newTerminal?.startProblem = AppModel.errorNote(e)
                }
            }
        }
    }

    // ---- the notice ----------------------------------------------------------------------------------------------------

    /// A line over the Terminal screens; it goes by itself after a few seconds.
    func tell(_ n: Note) {
        notice = n
        noticeTask?.cancel()
        noticeTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled, let self, self.notice == n else { return }
            self.notice = nil
        }
    }

    public func clearNotice() { notice = nil }

    // ---- the streams' answers, on the link's thread: posted to the main actor -----------------------------------------

    /// In order: each answer is queued on the main queue behind the one before (a later list never lands under an
    /// earlier one).
    private final class ListEvents: TermListEvents, @unchecked Sendable {
        private weak var owner: TerminalModel?
        private let gen: Int
        init(_ owner: TerminalModel, _ gen: Int) {
            self.owner = owner
            self.gen = gen
        }
        private func post(_ f: @escaping @MainActor (TerminalModel, Int) -> Void) {
            let (o, g) = (owner, gen)
            DispatchQueue.main.async { MainActor.assumeIsolated { if let o { f(o, g) } } }
        }
        func list(_ list: TermList) { post { $0.listed($1, list) } }
        func ended(code: String?, message: String?) { post { $0.listEnded($1, code: code) } }
    }

    /// In order: each answer is queued on the main queue behind the one before (the bytes reach xterm.js in order).
    private final class AttachEvents: TermEvents, @unchecked Sendable {
        private weak var owner: TerminalModel?
        private let gen: Int
        init(_ owner: TerminalModel, _ gen: Int) {
            self.owner = owner
            self.gen = gen
        }
        private func post(_ f: @escaping @MainActor (TerminalModel, Int) -> Void) {
            let (o, g) = (owner, gen)
            DispatchQueue.main.async { MainActor.assumeIsolated { if let o { f(o, g) } } }
        }
        func attached(_ session: TermSession) { post { $0.attached($1, session) } }
        func output(base64: String, replay: Bool) { post { $0.output($1, base64) } }
        func replayed() { post { $0.replayed($1) } }
        func reset() { post { $0.reset($1) } }
        func changed(_ session: TermSession) { post { $0.changed($1, session) } }
        func exited(code: Int?, by: String) { post { $0.exited($1) } }
        func inputFailed(code: String, message: String) { post { $0.inputFailed($1, code: code) } }
        func ended(code: String?, message: String?) { post { $0.attachEnded($1, code: code) } }
    }
}
