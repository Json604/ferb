import FerbAppModel
import FerbCore
import FerbDesign
import FerbMobile
import SwiftUI
import XCTest
@testable import FerbAppUI

// Terminal on the iPhone (HAND-730, PHN-857, T-1367): the live typing's prefix diff against the owner's experiment,
// the banner rule, opening with the phone's own unlock and attaching again when the grant ends, typing, the fit, New
// terminal, and the list drawn from the app as the design's golden.

// ---- the experiment's Kotlin, as the oracle ----------------------------------------------------------------------

/// The owner's LiveTerminalInputView.kt line for line (remote-session, android/…/ui/LiveTerminalInputView.kt), on UTF-16
/// units as Kotlin's String is: the field's text, `syncedSuffix`, and everything it sent. `resetBuffer` sets the field
/// with `internalChange` on, so it never runs `afterTextChanged` again.
private struct KotlinLiveInput {
    static let sentinel = Array("\u{200B}\u{200B}\u{200B}\u{200B}".utf16)
    var field = KotlinLiveInput.sentinel
    var syncedSuffix: [UInt16] = []
    var sent = SentLog()

    /// The keyboard set the field to `text`.
    mutating func ime(_ text: String) {
        field = Array(text.utf16)
        afterTextChanged()
    }

    private mutating func afterTextChanged() {
        let full = field
        if !full.starts(with: Self.sentinel) {
            let sentinelRemaining = full.prefix { $0 == 0x200B }.count
            let sentinelDeleted = max(Self.sentinel.count - sentinelRemaining, 0)
            let totalBackspaces = syncedSuffix.count + max(sentinelDeleted, 1)
            let leftover = Array(full.drop { $0 == 0x200B })
            sent.keys(String(repeating: "\u{7F}", count: totalBackspaces))
            if !leftover.isEmpty { handleSuffixSubmissionOrDiff([], leftover) } else { resetBuffer() }
            return
        }
        handleSuffixSubmissionOrDiff(syncedSuffix, Array(full.dropFirst(Self.sentinel.count)))
    }

    private mutating func handleSuffixSubmissionOrDiff(_ prev: [UInt16], _ current: [UInt16]) {
        if let newlineIdx = current.firstIndex(of: 0x0A) {
            let deltaLen = current.count - prev.count
            var trimmed = current[...]
            while trimmed.last == 0x0A { trimmed = trimmed.dropLast() }
            if deltaLen > 2 && trimmed.contains(0x0A) {
                if !prev.isEmpty { sent.keys(String(repeating: "\u{7F}", count: prev.count)) }
                sent.paste(String(decoding: current, as: UTF16.self))
                resetBuffer()
                return
            }
            applyDiff(prev, Array(current[..<newlineIdx]))
            sent.keys("\r")
            resetBuffer()
            return
        }
        applyDiff(prev, current)
        syncedSuffix = current
        if syncedSuffix.count > 240 && syncedSuffix.last == 0x20 { resetBuffer() }
    }

    private mutating func applyDiff(_ prev: [UInt16], _ next: [UInt16]) {
        if prev == next { return }
        let common = Self.commonPrefixWith(prev, next)
        let toDelete = prev.count - common
        if toDelete > 0 { sent.keys(String(repeating: "\u{7F}", count: toDelete)) }
        let toAdd = Array(next[common...])
        if !toAdd.isEmpty { sent.keys(String(decoding: toAdd, as: UTF16.self)) }
    }

    /// Kotlin's CharSequence.commonPrefixWith: never ends inside a surrogate pair.
    private static func commonPrefixWith(_ a: [UInt16], _ b: [UInt16]) -> Int {
        let n = min(a.count, b.count)
        var i = 0
        while i < n && a[i] == b[i] { i += 1 }
        func pairAt(_ s: [UInt16], _ k: Int) -> Bool { k >= 0 && k + 1 < s.count && UTF16.isLeadSurrogate(s[k]) && UTF16.isTrailSurrogate(s[k + 1]) }
        if pairAt(a, i - 1) || pairAt(b, i - 1) { i -= 1 }
        return i
    }

    private mutating func resetBuffer() {
        syncedSuffix = []
        field = Self.sentinel
    }

    var fieldText: String { String(decoding: field, as: UTF16.self) }
}

/// What reached the terminal, keys that follow each other joined (the bytes and their order are what count).
private struct SentLog: Equatable {
    var list: [LiveInput.Send] = []
    mutating func keys(_ k: String) {
        guard !k.isEmpty else { return }
        if case .keys(let b)? = list.last { list[list.count - 1] = .keys(b + k) } else { list.append(.keys(k)) }
    }
    mutating func paste(_ p: String) { list.append(.paste(p)) }
    mutating func add(_ s: [LiveInput.Send]) {
        for x in s {
            switch x {
            case .keys(let k): keys(k)
            case .paste(let p): paste(p)
            }
        }
    }
}

/// The port and the oracle side by side: every keyboard change goes to both.
private struct Both {
    var port = LiveInput()
    var portField = LiveInput.sentinel
    var portSent = SentLog()
    var kotlin = KotlinLiveInput()

    /// The keyboard set the field to `text` (both fields are the same before, checked by `same`).
    mutating func ime(_ text: String) {
        let c = port.changed(text)
        portSent.add(c.sends)
        portField = c.field ?? text
        kotlin.ime(text)
    }

    mutating func type(_ s: String) { ime(portField + s) }

    /// Backspace: the field's last character (a grapheme) goes.
    mutating func backspace() { ime(String(portField.dropLast())) }

    /// An autocorrection or a suggestion: the field's tail `old` becomes `new`.
    mutating func replaceTail(_ old: String, _ new: String) {
        XCTAssertTrue(portField.hasSuffix(old))
        ime(String(portField.dropLast(old.count)) + new)
    }

    func same(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(portSent, kotlin.sent, "what reached the terminal", file: file, line: line)
        XCTAssertEqual(portField.unicodeScalars.map(\.value), kotlin.fieldText.unicodeScalars.map(\.value), "the field", file: file, line: line)
    }
}

private let S = LiveInput.sentinel
private let DEL = "\u{7F}"

@MainActor
final class LiveInputTests: XCTestCase {
    /// Every key reaches the terminal as it is typed (PHN-857), exactly as the experiment sent it.
    // decision: PHN-857
    func testEachKeyGoesAtOnceAsTheExperimentSentIt() {
        var b = Both()
        for c in "ls -la /tmp" { b.type(String(c)) }
        b.same()
        XCTAssertEqual(b.portSent.list, [.keys("ls -la /tmp")])
        XCTAssertEqual(b.port.synced, "ls -la /tmp")
    }

    /// The keyboard's autocorrection fixes the word in the terminal's own line: "phoen" → "phone " is two DELs, then
    /// "ne " (the experiment's own example), and a suggestion tapped completes the word.
    // decision: PHN-857
    func testAnAutocorrectionFixesTheWordInTheTerminal() {
        var b = Both()
        for c in "phoen" { b.type(String(c)) }
        b.replaceTail("phoen", "phone ")
        b.same()
        XCTAssertEqual(b.portSent.list, [.keys("phoen" + DEL + DEL + "ne ")])

        var s = Both()
        for c in "cla" { s.type(String(c)) }
        s.replaceTail("cla", "claude ")
        s.same()
        XCTAssertEqual(s.portSent.list, [.keys("claude ")])
    }

    /// Backspace on an empty field is a DEL into the terminal's line, for ever: the sentinel comes back each time.
    // decision: PHN-857
    func testBackspaceIntoTheSentinelDeletesInTheTerminalForEver() {
        var b = Both()
        for _ in 0..<3 {
            b.backspace()
            XCTAssertEqual(b.portField, S)
        }
        b.same()
        XCTAssertEqual(b.portSent.list, [.keys(DEL + DEL + DEL)])
        // typed, then deleted
        var t = Both()
        for c in "abc" { t.type(String(c)) }
        t.backspace()
        t.same()
        XCTAssertEqual(t.portSent.list, [.keys("abc" + DEL)])
        XCTAssertEqual(t.port.synced, "ab")
        // a word deleted with part of the sentinel: the word, and one DEL for each zero-width space it took
        var w = Both()
        for c in "abc" { w.type(String(c)) }
        w.ime("\u{200B}\u{200B}")
        w.same()
        XCTAssertEqual(w.portSent.list, [.keys("abc" + String(repeating: DEL, count: 5))])
        XCTAssertEqual(w.portField, S)
    }

    /// Enter is CR, with the last correction first; the field starts again.
    // decision: PHN-857
    func testEnterSendsCarriageReturnAndStartsAFreshWord() {
        var b = Both()
        for c in "git status" { b.type(String(c)) }
        b.type("\n")
        b.same()
        XCTAssertEqual(b.portSent.list, [.keys("git status\r")])
        XCTAssertEqual(b.portField, S)

        var c = Both()
        for ch in "teh" { c.type(String(ch)) }
        c.ime(S + "the\n")
        c.same()
        XCTAssertEqual(c.portSent.list, [.keys("teh" + DEL + DEL + "he\r")])
    }

    /// Several lines at once are one paste (the Mac brackets it when the program asks); a line with one newline is a
    /// line and Enter.
    // decision: PHN-857
    func testSeveralLinesAreOnePasteAndOneLineIsTyped() {
        var b = Both()
        for c in "ab" { b.type(String(c)) }
        b.ime(S + "ab" + "line one\nline two\n")
        b.same()
        XCTAssertEqual(b.portSent.list, [.keys("ab" + DEL + DEL), .paste("abline one\nline two\n")])
        XCTAssertEqual(b.portField, S)

        var l = Both()
        l.ime(S + "echo hi\n")
        l.same()
        XCTAssertEqual(l.portSent.list, [.keys("echo hi\r")])
    }

    /// Past 240 characters the field starts again at the next space (the experiment's bound); typing goes on.
    // decision: PHN-857
    func testALongLineStartsTheFieldAgainAtASpace() {
        var b = Both()
        for _ in 0..<241 { b.type("a") }
        XCTAssertEqual(b.port.synced.count, 241)
        b.type(" ")
        XCTAssertEqual(b.portField, S)
        b.type("b")
        b.same()
        XCTAssertEqual(b.portSent.list, [.keys(String(repeating: "a", count: 241) + " b")])
    }

    /// Dictation's words land at once.
    // decision: PHN-857
    func testDictatedWordsGoAtOnce() {
        var b = Both()
        b.ime(S + "hello world")
        b.type(" again")
        b.same()
        XCTAssertEqual(b.portSent.list, [.keys("hello world again")])
    }

    /// Fixed against the experiment (named): an emoji is one character to the terminal's line editor, so deleting it is
    /// one DEL. Kotlin counted UTF-16 units and sent two, deleting a character more.
    // decision: PHN-857
    func testAnEmojiIsOneDelNotTwo() {
        var b = Both()
        b.type("a")
        b.type("😀")
        b.backspace()
        XCTAssertEqual(b.portSent.list, [.keys("a😀" + DEL)])
        XCTAssertEqual(b.kotlin.sent.list, [.keys("a😀" + DEL + DEL)], "the experiment's two")
        XCTAssertEqual(b.port.synced, "a")
    }

    /// Fixed against the experiment (named): when the keyboard replaces the sentinel itself with text (not a Backspace
    /// into it), its zero-width spaces were never in the terminal, so they cost no DEL, and the field gets its whole
    /// sentinel back. Kotlin deleted four characters more, and then four more on every later key.
    // decision: PHN-857
    func testAReplacedSentinelDeletesNothingMore() {
        var b = Both()
        for c in "phoen" { b.type(String(c)) }
        b.ime("phone ")
        XCTAssertEqual(b.portSent.list, [.keys("phoen" + String(repeating: DEL, count: 5) + "phone ")])
        XCTAssertEqual(b.portField, S + "phone ")
        XCTAssertEqual(b.kotlin.sent.list, [.keys("phoen" + String(repeating: DEL, count: 9) + "phone ")], "the experiment's nine")
        XCTAssertEqual(b.kotlin.fieldText, "phone ", "the experiment's field lost its sentinel")
        // the next key: only itself
        b.ime(b.portField + "x")
        XCTAssertEqual(b.portSent.list, [.keys("phoen" + String(repeating: DEL, count: 5) + "phone x")])
    }

    /// The sticky Ctrl (the experiment's sendRawKey): a single letter becomes its control character, either case; any
    /// other single character goes as it is and uses the Ctrl; more than one character leaves it armed.
    // decision: PHN-857
    func testTheStickyCtrl() {
        XCTAssertEqual(TermCtrl.apply("c").text, "\u{03}")
        XCTAssertEqual(TermCtrl.apply("C").text, "\u{03}")
        XCTAssertEqual(TermCtrl.apply("z").text, "\u{1A}")
        XCTAssertEqual(TermCtrl.apply("/").text, "/")
        XCTAssertTrue(TermCtrl.apply("/").used)
        XCTAssertEqual(TermCtrl.apply("ab").text, "ab")
        XCTAssertFalse(TermCtrl.apply("ab").used)
    }

    /// The strip is the experiment's, in its order, and a control key starts a fresh word (Escape sequences, Enter,
    /// Tab, Ctrl+C, Ctrl+D) while / and @ don't.
    // decision: PHN-857
    func testTheQuickKeysAreTheExperiments() {
        XCTAssertEqual(TermKey.strip.map(\.label), ["⌨", "Esc", "⇧Tab", "Tab", "Ctrl+C", "↑", "↓", "←", "→", "Ctrl+O", "Ctrl", "Paste", "/", "@",
                                                   "F2", "Ctrl+D", "Draft"])
        XCTAssertEqual(TermKey.strip.map(\.label), TerminalSample.keys.map(\.label), "the design draws the same strip")
        for bytes in ["\u{1b}", "\u{1b}[Z", "\t", "\u{03}", "\u{1b}[A", "\u{1b}OQ", "\u{04}", "\r"] { XCTAssertTrue(TermKey.freshWord(bytes), bytes) }
        for bytes in ["/", "@", "\u{0f}"] { XCTAssertFalse(TermKey.freshWord(bytes), bytes) }
    }

    /// Only the base64 alphabet reaches the page's script (a frame can't become code).
    // decision: PHN-857
    func testOnlyBase64ReachesThePage() {
        XCTAssertTrue(TerminalPageController.isBase64("4pWt4pSA4pSA4pWuCg=="))
        XCTAssertFalse(TerminalPageController.isBase64("AAAA');alert(1);//"))
        XCTAssertFalse(TerminalPageController.isBase64("AA\nAA"))
    }

    /// The owner's report (2026-12-03): in Claude Code he tapped in the middle of the line he was typing, then pressed
    /// Backspace, and the phone and the Mac disagreed. The hidden field never keeps a caret of its own: one moved into the
    /// middle goes back to the end, where the Mac's cursor is, so each Backspace is one DEL there and typing goes there
    /// too. A selection over the tail (the keyboard's own select-and-delete) is kept and goes as DELs; one reaching into
    /// the zero-width spaces is put back at the end.
    // decision: PHN-857, PHN-861
    func testACaretMovedIntoTheLineNeverDriftsFromTheMacs() {
        let field = LiveInputField()
        var sent = ""
        field.onSend = { s in if case .keys(let k) = s { sent += k } }
        let n = (LiveInput.sentinel as NSString).length
        func moveCaret(_ r: NSRange) {
            field.selectedRange = r
            field.textViewDidChangeSelection(field)
        }
        field.insertText("hello world")
        XCTAssertEqual(sent, "hello world", "typing reaches the Mac")
        moveCaret(NSRange(location: n + 5, length: 0))
        XCTAssertEqual(field.selectedRange, NSRange(location: n + 11, length: 0), "the caret is back at the end")
        field.deleteBackward()
        field.deleteBackward()
        field.deleteBackward()
        field.insertText("XY")
        XCTAssertEqual(sent, "hello world\u{7F}\u{7F}\u{7F}XY")
        // a selection over the tail ("woXY"), deleted
        sent = ""
        moveCaret(NSRange(location: n + 6, length: 4))
        XCTAssertEqual(field.selectedRange, NSRange(location: n + 6, length: 4))
        field.deleteBackward()
        XCTAssertEqual(sent, String(repeating: "\u{7F}", count: 4))
        // a selection reaching into the zero-width spaces: back to the end, one Backspace is one DEL
        sent = ""
        moveCaret(NSRange(location: 0, length: n + 6))
        XCTAssertEqual(field.selectedRange, NSRange(location: n + 6, length: 0))
        field.deleteBackward()
        XCTAssertEqual(sent, "\u{7F}")
    }
}

// ---- the model -----------------------------------------------------------------------------------------------------

/// The library's terminal calls as a test has them (no library): what each call says, what it was asked.
@MainActor
final class FakeTerminal: TerminalApi {
    final class Stream: TermStream, @unchecked Sendable {
        var closed = false
        func close() { closed = true }
    }

    var list = TermList(sessions: [], unwrapped: [], hookInstalled: true)
    var calls: [String] = []
    /// What each open says, in turn (then the list).
    var openScript: [Outcome<TermList>] = []
    /// What each attach says, in turn (then a stream).
    var attachScript: [FerbError] = []
    var watchEvents: TermListEvents?
    var attachEvents: TermEvents?
    var watchStreams: [Stream] = []
    var attachStreams: [Stream] = []
    var inputs: [String] = []
    var pastes: [(String, Bool)] = []
    var resizes: [String] = []
    var fitAnswer: ((TermFit) -> Outcome<TermSession>)?
    var created: (cwd: String?, command: String?)?
    var left = 0

    func openTerminal(signer: Signer) async -> Outcome<TermList> {
        guard let sig = signer.sign(payload: "pty.open") else { return .failed(.NotSigned(detail: "Nothing was sent.", linkCode: nil)) }
        calls.append("open:\(sig)")
        return openScript.isEmpty ? .ok(list) : openScript.removeFirst()
    }
    func terminalList() async -> Outcome<TermList> { calls.append("list"); return .ok(list) }
    func watchTerminals(_ events: TermListEvents) async -> Outcome<TermStream> {
        calls.append("watch")
        watchEvents = events
        let s = Stream()
        watchStreams.append(s)
        return .ok(s)
    }
    func createTerminal(cwd: String?, command: String?, cols: UInt16, rows: UInt16) async -> Outcome<TermSession> {
        calls.append("create:\(cwd ?? "-"):\(command ?? "-"):\(cols)x\(rows)")
        created = (cwd, command)
        let s = termSession("new1", title: command.map { "\($0) · Desktop" } ?? "Desktop (zsh)", by: "phone")
        list.sessions.append(s)
        return .ok(s)
    }
    func attachTerminal(id: String, cols: UInt16, rows: UInt16, _ events: TermEvents) async -> Outcome<TermStream> {
        calls.append("attach:\(id):\(cols)x\(rows)")
        if !attachScript.isEmpty { return .failed(attachScript.removeFirst()) }
        attachEvents = events
        let s = Stream()
        attachStreams.append(s)
        return .ok(s)
    }
    func terminalInput(id: String, text: String) { inputs.append(text) }
    func terminalPaste(id: String, text: String, submit: Bool) { pastes.append((text, submit)) }
    func terminalResize(id: String, cols: UInt16, rows: UInt16) { resizes.append("\(id):\(cols)x\(rows)") }
    func terminalFit(id: String, fit: TermFit) async -> Outcome<TermSession> {
        calls.append("fit:\(id):\(fit.rawValue)")
        if let fitAnswer { return fitAnswer(fit) }
        var s = list.sessions.first { $0.id == id } ?? termSession(id)
        s.fit = fit
        return .ok(s)
    }
    func closeTerminal(id: String) async -> Outcome<Bool> {
        calls.append("close:\(id)")
        list.sessions.removeAll { $0.id == id }
        return .ok(true)
    }
    func leaveTerminal() async {
        calls.append("leave")
        left += 1
    }
}

func termSession(_ id: String, title: String = "claude · FERB", short: String = "~/Desktop/FERB", app: String? = "VS Code", by: String = "mac",
             cols: UInt16 = 120, rows: UInt16 = 40, fit: TermFit = .auto) -> TermSession {
    TermSession(id: id, title: title, cwd: "/Users/someone/" + short.dropFirst(2), shortCwd: short, command: "claude", kind: "claude",
                startedBy: by, app: app, tty: "/dev/ttys0\(id.count)", cols: cols, rows: rows, fit: fit, macAttached: app != nil,
                phones: 0, alternateScreen: false, bracketedPaste: true, createdMs: 1_764_652_800_000, activeMs: 1_764_652_812_345)
}

func termUnwrapped(_ tty: String, _ command: String = "zsh", _ short: String = "~", _ app: String = "Terminal") -> TermUnwrapped {
    TermUnwrapped(tty: tty, pid: 4242, command: command, kind: "shell", cwd: "/Users/someone", shortCwd: short, app: app)
}

/// What the page was told, in order.
@MainActor
final class FakeDisplay: TermDisplay {
    var log: [String] = []
    func clear() { log.append("clear") }
    func write(base64: String) { log.append("write:\(base64)") }
    func replayed() { log.append("replayed") }
    func scrollToBottom() { log.append("bottom") }
    func fixedSize(_ size: TermSize?) { log.append("fixed:\(size.map { "\($0.cols)x\($0.rows)" } ?? "fit")") }
}

@MainActor
final class TerminalModelTests: XCTestCase {
    private var rig: Rig!
    private var fake: FakeTerminal!
    /// The app's model lives as long as the test (as the app's does): the terminal reaches it weakly.
    private var app: AppModel?
    private var prompts: FakePrompts { rig.prompts }

    override func setUp() async throws {
        rig = Rig()
        fake = FakeTerminal()
        rig.session.unlocked()
    }

    override func tearDown() async throws {
        app = nil
        rig.tearDown()
    }

    private func opened() async -> (AppModel, TerminalModel) {
        let vm = rig.model(terminal: fake)
        app = vm
        await vm.openTerminal().value
        return (vm, vm.terminal!)
    }

    /// Opening Terminal asks this phone's own Face ID / Touch ID and makes the Mac's signed `pty.open` with the strong
    /// key, as a saved secret is shown (PHN-857, GATE-634); the list shows full screen and is watched.
    // decision: PHN-857, HAND-730, GATE-634, PHN-129
    func testOpeningAsksThePhonesOwnPromptAndSignsWithTheStrongKey() async {
        fake.list.sessions = [termSession("s1")]
        let (vm, t) = await opened()
        XCTAssertEqual(prompts.whys, [.terminal])
        XCTAssertEqual(prompts.signers.map(\.kind), [.strong])
        XCTAssertEqual(fake.calls.first, "open:sig-strong")
        XCTAssertEqual(vm.sheet, .terminal)
        XCTAssertEqual(t.screen, .list)
        XCTAssertEqual(t.list?.sessions.map(\.id), ["s1"])
        await eventually("watched") { self.fake.calls.contains("watch") }
        XCTAssertEqual(Why.terminal.subtitleKey, "prompt_terminal_subtitle")
        XCTAssertTrue(L.has("prompt_terminal_subtitle"))
        // closing gives the grant back
        vm.closeTerminal()
        XCTAssertNil(vm.sheet)
        XCTAssertEqual(t.screen, .closed)
        await eventually("left") { self.fake.left == 1 }
        XCTAssertTrue(fake.watchStreams.allSatisfy(\.closed))
    }

    /// He cancelled the prompt: nothing is asked of the Mac and nothing opens.
    // decision: PHN-857
    func testACancelledPromptOpensNothing() async {
        prompts.cancel = true
        let (vm, t) = await opened()
        XCTAssertFalse(fake.calls.contains { $0.hasPrefix("open") })
        XCTAssertNil(vm.sheet)
        XCTAssertEqual(t.screen, .closed)
        XCTAssertNil(vm.ui.note)
    }

    /// A Mac whose FERB has no terminals (`mac_link_older`): said, and Terminal's row goes until the link connects again.
    // decision: PHN-857, PHN-313
    func testAnOlderMacHidesTerminal() async {
        fake.openScript = [.failed(.Refused(detail: "Unknown method.", linkCode: "mac_link_older"))]
        let vm = rig.model(terminal: fake)
        app = vm
        XCTAssertTrue(vm.terminalShown)
        await vm.openTerminal().value
        XCTAssertFalse(vm.terminalShown)
        XCTAssertEqual(vm.ui.note?.key, "err_mac_older")
        XCTAssertNil(vm.sheet)
        // the link drops and comes back (FERB on the Mac may have been updated): the row is back
        rig.phone.link = FakePhone.status(.waiting)
        await settle()
        rig.phone.link = FakePhone.status()
        await eventually("the row is back") { vm.terminalShown }
    }

    /// No phone library with terminals: no row at all.
    // decision: PHN-857
    func testWithoutTheLibrarysTerminalsThereIsNoRow() {
        let vm = rig.model()
        XCTAssertNil(vm.terminal)
        XCTAssertFalse(vm.terminalShown)
    }

    /// The banner (HAND-730: "we'll detect if any and only then send this alert"): nothing when no terminal was opened
    /// before the hook; the ones there when there are; × puts them away while they stay; one opened later shows again.
    // decision: HAND-730
    func testTheBannerShowsOnlyWhenTerminalsOpenedBeforeTheHookAreThere() async {
        let (_, t) = await opened()
        XCTAssertTrue(t.banner.isEmpty, "none: no banner")
        await eventually("watched") { self.fake.watchEvents != nil }
        fake.watchEvents?.list(TermList(sessions: [], unwrapped: [termUnwrapped("ttys002", "claude --resume", "~/Desktop/FERB", "VS Code"), termUnwrapped("ttys005")],
                                        hookInstalled: true))
        await eventually("two") { t.banner.count == 2 }
        t.dismissBanner()
        XCTAssertTrue(t.banner.isEmpty)
        // the same two again: still put away
        fake.watchEvents?.list(TermList(sessions: [], unwrapped: [termUnwrapped("ttys002"), termUnwrapped("ttys005")], hookInstalled: true))
        await settle()
        XCTAssertTrue(t.banner.isEmpty)
        // one opened since: only it
        fake.watchEvents?.list(TermList(sessions: [], unwrapped: [termUnwrapped("ttys002"), termUnwrapped("ttys005"), termUnwrapped("ttys009")], hookInstalled: true))
        await eventually("the new one") { t.banner.map(\.tty) == ["ttys009"] }
        // ttys002 reopened (gone), later a terminal on the same tty again: it shows
        fake.watchEvents?.list(TermList(sessions: [], unwrapped: [termUnwrapped("ttys005")], hookInstalled: true))
        await settle()
        fake.watchEvents?.list(TermList(sessions: [], unwrapped: [termUnwrapped("ttys005"), termUnwrapped("ttys002")], hookInstalled: true))
        await eventually("back") { t.banner.map(\.tty) == ["ttys002"] }
        // the rule itself
        XCTAssertEqual(TerminalModel.banner([], dismissed: []).count, 0)
        XCTAssertEqual(TerminalModel.banner([termUnwrapped("a")], dismissed: ["a"]).count, 0)
        XCTAssertEqual(TerminalModel.banner([termUnwrapped("a"), termUnwrapped("b")], dismissed: ["a"]).map(\.tty), ["b"])
    }

    /// A session's terminal: attached once the page measured itself, cleared first, the replay written as bytes, then
    /// live output; typing goes as typed (with the sticky Ctrl); a paste and the Draft box go as pastes (the Draft's with
    /// Enter after it, on the Mac's side); the page's size changes are resizes.
    // decision: PHN-857, HAND-730
    func testASessionAttachesAndTypesAsTyped() async {
        fake.list.sessions = [termSession("s1")]
        let (_, t) = await opened()
        let display = FakeDisplay()
        t.display = display
        t.show("s1")
        XCTAssertFalse(fake.calls.contains { $0.hasPrefix("attach") }, "not before the page measured itself")
        t.fitted(cols: 53, rows: 38)
        await eventually("attached") { self.fake.calls.contains("attach:s1:53x38") }
        fake.attachEvents?.attached(termSession("s1"))
        fake.attachEvents?.output(base64: "4pWt4pSA", replay: true)
        fake.attachEvents?.output(base64: "4pSA4pWu", replay: true)
        fake.attachEvents?.replayed()
        fake.attachEvents?.output(base64: "JCA=", replay: false)
        await eventually("written") { display.log.count >= 5 }
        XCTAssertEqual(display.log, ["clear", "write:4pWt4pSA", "write:4pSA4pWu", "replayed", "write:JCA="])
        XCTAssertTrue(t.connected)

        t.type("ls")
        t.toggleCtrl()
        t.type("c")
        XCTAssertFalse(t.ctrlArmed)
        t.paste("one\ntwo")
        t.sendDraft("fix the test")
        t.sendDraft("")
        XCTAssertEqual(fake.inputs, ["ls", "\u{03}", "\r"])
        XCTAssertEqual(fake.pastes.map(\.0), ["one\ntwo", "fix the test"])
        XCTAssertEqual(fake.pastes.map(\.1), [false, true])
        t.fitted(cols: 53, rows: 20)
        XCTAssertEqual(fake.resizes, ["s1:53x20"])
        // the session ended (its Mac tab closed): back to the list
        fake.attachEvents?.exited(code: 0, by: "mac")
        await eventually("the list") { t.screen == .list }
    }

    /// The grant ended (`fresh_unlock_required`: the phone locked, idle, 12 hours): Terminal says it is locked and, on his
    /// press, the phone's own prompt and `pty.open` again, then the list watched and the same terminal attached again;
    /// the replay brings the screen back.
    // decision: PHN-857, APP-1192
    func testWhenTheGrantEndsTerminalOpensAgainAndAttachesTheSameSession() async {
        fake.list.sessions = [termSession("s1")]
        let (_, t) = await opened()
        let display = FakeDisplay()
        t.display = display
        t.show("s1")
        t.fitted(cols: 53, rows: 38)
        await eventually("attached") { self.fake.attachEvents != nil }
        fake.attachEvents?.attached(termSession("s1"))
        await eventually("on") { t.connected }
        let first = fake.attachEvents
        first?.ended(code: "fresh_unlock_required", message: "Open Terminal again.")
        // the page says Terminal is locked and waits for his press (phonemore.terminal.way · Locked again)
        await eventually("locked again") { t.lockedAgain }
        XCTAssertEqual(prompts.whys, [.terminal], "nothing asked before his press")
        t.unlockAgain()
        await eventually("asked again") { self.prompts.whys == [.terminal, .terminal] }
        await eventually("opened again") { self.fake.calls.filter { $0.hasPrefix("open:") }.count == 2 }
        await eventually("attached again") { self.fake.calls.filter { $0 == "attach:s1:53x38" }.count == 2 }
        XCTAssertNotIdentical(fake.attachEvents, first)
        fake.attachEvents?.attached(termSession("s1"))
        await eventually("on again") { t.connected }
        XCTAssertEqual(t.screen, .terminal("s1"))
        // a refused key (the grant ended under it) does the same
        fake.attachEvents?.inputFailed(code: "fresh_unlock_required", message: "Open Terminal again.")
        await eventually("locked again") { t.lockedAgain }
        t.unlockAgain()
        await eventually("a third time") { self.fake.calls.filter { $0 == "attach:s1:53x38" }.count == 3 }
        XCTAssertEqual(prompts.whys.count, 3)
    }

    /// Refused again right after opening again: Terminal closes with why, never asking again and again.
    // decision: PHN-857
    func testRefusedAgainAfterOpeningAgainClosesTerminal() async {
        fake.list.sessions = [termSession("s1")]
        let (vm, t) = await opened()
        t.show("s1")
        let refused = FerbError.NeedsUnlock(detail: "Open Terminal again.", linkCode: "fresh_unlock_required")
        fake.attachScript = [refused, refused]
        t.fitted(cols: 53, rows: 38)
        await eventually("locked again") { t.lockedAgain }
        t.unlockAgain()
        await eventually("closed") { t.screen == .closed }
        XCTAssertEqual(prompts.whys, [.terminal, .terminal], "asked once more, not again and again")
        XCTAssertNil(vm.sheet)
        XCTAssertEqual(vm.ui.note?.key, "err_needs_unlock")
    }

    /// He cancelled the prompt that opens it again: Terminal closes.
    // decision: PHN-857
    func testCancellingTheUnlockAgainClosesTerminal() async {
        fake.list.sessions = [termSession("s1")]
        let (vm, t) = await opened()
        await eventually("watched") { self.fake.watchEvents != nil }
        prompts.cancel = true
        fake.watchEvents?.ended(code: "fresh_unlock_required", message: nil)
        await eventually("locked again") { t.lockedAgain }
        t.unlockAgain()
        await eventually("closed") { t.screen == .closed }
        XCTAssertNil(vm.sheet)
        await eventually("left") { self.fake.left == 1 }
    }

    /// The link dropped under a terminal: when it is back the terminal is attached again (the replay brings the screen
    /// back); a lost key is said; the page says it is reconnecting meanwhile.
    // decision: PHN-857, PHN-416
    func testTheTerminalAttachesAgainWhenTheLinkIsBack() async {
        fake.list.sessions = [termSession("s1")]
        let (_, t) = await opened()
        t.show("s1")
        t.fitted(cols: 53, rows: 38)
        await eventually("attached") { self.fake.attachEvents != nil }
        fake.attachEvents?.attached(termSession("s1"))
        await eventually("on") { t.connected }
        fake.attachEvents?.inputFailed(code: "offline", message: "The link dropped.")
        // what he typed may not have reached the Mac: the line above the keys, not a note that goes (phonemore.terminal.session)
        await eventually("said") { t.inputLost }
        XCTAssertNil(t.notice)
        fake.attachEvents?.ended(code: "offline", message: "The link dropped.")
        await eventually("off") { !t.connected }
        XCTAssertTrue(t.reconnecting, "the page says it is reconnecting, as Android's (PHN-416)")
        rig.phone.link = FakePhone.status(.waiting)
        await settle()
        XCTAssertEqual(fake.calls.filter { $0.hasPrefix("attach") }.count, 1)
        rig.phone.link = FakePhone.status()
        await eventually("attached again") { self.fake.calls.filter { $0 == "attach:s1:53x38" }.count == 2 }
        XCTAssertEqual(prompts.whys, [.terminal], "the grant held: nothing asked")
        fake.attachEvents?.attached(termSession("s1"))
        await eventually("drawn again") { t.connected && !t.reconnecting }
        // the replay alone is not his keys reaching the Mac: the line stays until a key typed after it is answered
        fake.attachEvents?.output(base64: "JCA=", replay: true)
        await settle()
        XCTAssertTrue(t.inputLost)
        t.type("l")
        fake.attachEvents?.output(base64: "bA==", replay: false)
        await eventually("the keys reach the Mac again") { !t.inputLost }
    }

    /// FERB on the Mac restarted under a Mac tab's terminal (HAND-731): the stream just ends with the link (no
    /// `exited`); back online the grant is gone, so Terminal opens again (the prompt), and the tab, which holds its own
    /// session, is attached again by the same id once the list shows it (about 5 s after FERB is back). The terminal
    /// stays on screen meanwhile, never the list.
    // decision: HAND-731, PHN-857
    func testAMacTabsSessionIsAttachedAgainAfterFERBRestarts() async {
        fake.list.sessions = [termSession("s1")]
        let (_, t) = await opened()
        t.show("s1")
        t.fitted(cols: 53, rows: 38)
        await eventually("attached") { self.fake.attachEvents != nil }
        fake.attachEvents?.attached(termSession("s1"))
        await eventually("on") { t.connected }
        // FERB stops: both streams end with the link
        await eventually("watched") { self.fake.watchEvents != nil }
        fake.attachEvents?.ended(code: "link_closed", message: "The link closed.")
        fake.watchEvents?.ended(code: "link_closed", message: nil)
        rig.phone.link = FakePhone.status(.waiting)
        await settle()
        // FERB is back: its grants ended with it, and the tab hasn't rejoined yet
        fake.attachScript = [.NeedsUnlock(detail: "Open Terminal again.", linkCode: "fresh_unlock_required"),
                             .Refused(detail: "No such session.", linkCode: "not_found")]
        fake.list.sessions = []
        rig.phone.link = FakePhone.status()
        await eventually("locked again") { t.lockedAgain }
        t.unlockAgain()
        await eventually("asked again") { self.prompts.whys == [.terminal, .terminal] }
        await eventually("tried again") { self.fake.calls.filter { $0 == "attach:s1:53x38" }.count == 3 }
        await settle()
        XCTAssertEqual(t.screen, .terminal("s1"), "the terminal waits for it, never the list")
        XCTAssertFalse(t.connected)
        // the tab rejoins with the same id: attached again
        fake.watchEvents?.list(TermList(sessions: [termSession("s1")], unwrapped: [], hookInstalled: true))
        await eventually("attached again") { self.fake.calls.filter { $0 == "attach:s1:53x38" }.count == 4 }
        fake.attachEvents?.attached(termSession("s1"))
        await eventually("on again") { t.connected }
        XCTAssertEqual(t.screen, .terminal("s1"))
    }

    /// A Mac tab that doesn't come back within the window (it was closed while FERB was down) leaves for the list; a
    /// phone's own session, which ends with FERB, leaves at once.
    // decision: HAND-731, PHN-857
    func testASessionThatIsGoneLeavesForTheList() async {
        fake.list.sessions = [termSession("s1"), termSession("p1", title: "Downloads (zsh)", app: nil, by: "phone")]
        let (_, t) = await opened()
        t.rejoinDelay = { _ in try? await Task.sleep(nanoseconds: 300_000_000) }
        await eventually("watched") { self.fake.watchEvents != nil }
        // the phone's own: the list at once
        fake.attachScript = [.Refused(detail: "No such session.", linkCode: "not_found")]
        t.show("p1")
        t.fitted(cols: 53, rows: 38)
        await eventually("the list") { t.screen == .list }
        // the Mac tab, no longer listed: the list after the window
        t.displayGone()
        t.show("s1")
        fake.watchEvents?.list(TermList(sessions: [], unwrapped: [], hookInstalled: true))
        await eventually("the list is empty") { t.list?.sessions.isEmpty == true }
        fake.attachScript = [.Refused(detail: "No such session.", linkCode: "not_found")]
        t.fitted(cols: 53, rows: 38)
        await eventually("tried") { self.fake.calls.contains("attach:s1:53x38") }
        XCTAssertEqual(t.screen, .terminal("s1"), "it waits first")
        await eventually("then the list") { t.screen == .list }
        XCTAssertEqual(fake.calls.filter { $0.hasPrefix("attach:s1") }.count, 1)
    }

    /// The fit pill: Auto Fit → Fit Phone → Mac Width (the page shows the Mac's columns and rows) → Auto Fit.
    // decision: PHN-857
    func testTheFitPillCyclesAndMacWidthShowsTheMacsColumns() async {
        fake.list.sessions = [termSession("s1")]
        let (_, t) = await opened()
        let display = FakeDisplay()
        t.display = display
        t.show("s1")
        t.fitted(cols: 53, rows: 38)
        await eventually("attached") { self.fake.attachEvents != nil }
        fake.attachEvents?.attached(termSession("s1"))
        await eventually("on") { t.connected }
        await t.cycleFit()?.value
        XCTAssertEqual(t.session?.fit, .phone)
        await t.cycleFit()?.value
        XCTAssertEqual(t.session?.fit, .mac)
        await t.cycleFit()?.value
        XCTAssertEqual(t.session?.fit, .auto)
        XCTAssertEqual(fake.calls.filter { $0.hasPrefix("fit:") }, ["fit:s1:phone", "fit:s1:mac", "fit:s1:latest"])
        XCTAssertEqual(display.log.filter { $0.hasPrefix("fixed:") }, ["fixed:fit", "fixed:120x40", "fixed:fit"])
        // in Mac Width the Mac's window changed: the page takes its rows as well as its columns (a page with fewer rows
        // than the Mac draws Claude Code's lines in the wrong place: the owner's gap, 2026-12-03)
        await t.cycleFit()?.value
        await t.cycleFit()?.value
        XCTAssertEqual(t.session?.fit, .mac)
        fake.attachEvents?.changed(termSession("s1", cols: 166, rows: 57, fit: .mac))
        await eventually("the Mac's new size") { display.log.last == "fixed:166x57" }
    }

    /// New terminal: the Mac's home first, folders only (no files; a key place with its lock, as on Android), into a
    /// folder, a command one tap away and empty again on a second tap; Start makes it there and shows it.
    // decision: HAND-730, PHN-416
    func testNewTerminalStartsInTheChosenFolderWithTheOptionalCommand() async {
        rig.phone.folders["~"] = Folder(path: "~", parent: nil, locked: false, entries: [
            FileEntry(name: "Desktop", path: "~/Desktop", dir: true, link: false, size: 0, modified: 0, locked: false),
            FileEntry(name: ".ssh", path: "~/.ssh", dir: true, link: false, size: 0, modified: 0, locked: true),
            FileEntry(name: "notes.txt", path: "~/notes.txt", dir: false, link: false, size: 3, modified: 0, locked: false),
        ], total: 3, cut: false, from: 0, next: nil)
        rig.phone.folders["~/Desktop"] = Folder(path: "~/Desktop", parent: "~", locked: false, entries: [
            FileEntry(name: "FERB", path: "~/Desktop/FERB", dir: true, link: false, size: 0, modified: 0, locked: false),
        ], total: 1, cut: false, from: 0, next: nil)
        let (_, t) = await opened()
        await t.startNew()?.value
        XCTAssertEqual(t.newTerminal?.folder, "~")
        XCTAssertEqual(t.newTerminal?.folders.map(\.name), ["Desktop", ".ssh"])
        XCTAssertEqual(t.newTerminal?.folders.map(\.locked), [false, true])
        XCTAssertEqual(t.newTerminal?.command, "", "empty by default: a plain terminal")
        await t.goTo("~/Desktop")?.value
        XCTAssertEqual(t.newTerminal?.parent, "~")
        XCTAssertEqual(t.newTerminal?.folders.map(\.path), ["~/Desktop/FERB"])
        t.chooseCommand("claude")
        XCTAssertEqual(t.newTerminal?.command, "claude")
        t.chooseCommand("claude")
        XCTAssertEqual(t.newTerminal?.command, "")
        t.chooseCommand("codex")
        await t.create(estimate: (cols: 53, rows: 40))?.value
        XCTAssertEqual(fake.calls.first { $0.hasPrefix("create") }, "create:~/Desktop:codex:53x40")
        XCTAssertNil(t.newTerminal)
        XCTAssertEqual(t.screen, .terminal("new1"))
        // plain: no command at all, in the folder the last one started in (as on Android)
        t.back()
        await t.startNew()?.value
        XCTAssertEqual(t.newTerminal?.folder, "~/Desktop")
        await t.create(estimate: (cols: 53, rows: 40))?.value
        XCTAssertEqual(fake.created?.command, nil)
    }

    /// The Mac gives real paths: the sheet names them from ~ and a place chip is chosen by them; More folders adds the
    /// listing's next page; a key place asks for its proof (PHN-121). The same as Android's sheet (PHN-416).
    // decision: PHN-857, PHN-121, PHN-416
    func testNewTerminalShowsTheMacsPathsFromHomeAndPagesFolders() async {
        rig.phone.folders["~"] = Folder(path: "/Users/sam", parent: "/Users", locked: false, entries: [
            FileEntry(name: "Desktop", path: "/Users/sam/Desktop", dir: true, link: false, size: 0, modified: 0, locked: false),
            FileEntry(name: ".ssh", path: "/Users/sam/.ssh", dir: true, link: false, size: 0, modified: 0, locked: true),
        ], total: 2, cut: false, from: 0, next: nil)
        rig.phone.folders["~/Desktop"] = Folder(path: "/Users/sam/Desktop", parent: "/Users/sam", locked: false, entries: [
            FileEntry(name: "FERB", path: "/Users/sam/Desktop/FERB", dir: true, link: false, size: 0, modified: 0, locked: false),
        ], total: 2, cut: false, from: 0, next: "p2")
        rig.phone.morePages = [Folder(path: "/Users/sam/Desktop", parent: "/Users/sam", locked: false, entries: [
            FileEntry(name: "garden", path: "/Users/sam/Desktop/garden", dir: true, link: false, size: 0, modified: 0, locked: false),
        ], total: 2, cut: false, from: 1, next: nil)]
        let (_, t) = await opened()
        await t.startNew()?.value
        XCTAssertEqual(t.newTerminal?.shown, "~")
        await t.goTo("~/Desktop")?.value
        XCTAssertEqual(t.newTerminal?.folder, "/Users/sam/Desktop")
        XCTAssertEqual(t.newTerminal?.shown, "~/Desktop")
        XCTAssertEqual(NewTerminal.places.firstIndex(of: t.newTerminal!.shown), 1, "the Desktop chip stays chosen")
        XCTAssertEqual(t.newTerminal?.next, "p2")
        await t.moreFolders()?.value
        XCTAssertEqual(t.newTerminal?.folders.map(\.name), ["FERB", "garden"])
        XCTAssertNil(t.newTerminal?.next)
        XCTAssertTrue(rig.phone.calls.contains("files-more:/Users/sam/Desktop:p2:false"))
        // a key place: its listing carries a fresh proof
        await t.goTo("/Users/sam/.ssh", locked: true)?.value
        XCTAssertTrue(rig.phone.calls.contains("files:/Users/sam/.ssh:true"))
    }

    /// Closing a session from its row or its terminal ends it on the Mac (after the question, TerminalScreensFor); its
    /// terminal goes back to the list.
    // decision: HAND-730
    func testClosingASessionEndsIt() async {
        fake.list.sessions = [termSession("s1"), termSession("s2", title: "Downloads (zsh)")]
        let (_, t) = await opened()
        t.show("s2")
        await t.closeSession("s2").value
        XCTAssertEqual(fake.calls.last, "close:s2")
        XCTAssertEqual(t.screen, .list)
        XCTAssertEqual(t.list?.sessions.map(\.id), ["s1"])
    }

    /// The app locking closes Terminal (its grant ends there too) and gives it back.
    // decision: PHN-857, PHN-15
    func testLockingTheAppClosesTerminal() async {
        let (vm, t) = await opened()
        XCTAssertEqual(vm.sheet, .terminal)
        rig.session.lockNow()
        await eventually("closed") { t.screen == .closed && vm.sheet == nil }
        await eventually("left") { self.fake.left == 1 }
    }
}

#if canImport(UIKit)
/// The app's Terminal list from the model draws the design's golden (Android draws the same, PHN-416).
@MainActor
final class TerminalScreensTests: XCTestCase {
    // decision: HAND-730, PHN-416
    func testTheListFromTheModelIsTheDesigns() async {
        let rig = Rig()
        defer { rig.tearDown() }
        rig.session.unlocked()
        let fake = FakeTerminal()
        fake.list = TermList(sessions: [
            termSession("s1", title: "claude · FERB", short: "~/Desktop/FERB", app: "VS Code", cols: 120, rows: 40),
            termSession("s2", title: "codex · garden-app", short: "~/Projects/garden-app", app: nil, cols: 53, rows: 38),
            termSession("s3", title: "Downloads (zsh)", short: "~/Downloads", app: "Terminal", cols: 80, rows: 24),
        ], unwrapped: [termUnwrapped("ttys002", "claude --resume", "~/Desktop/FERB", "VS Code"), termUnwrapped("ttys005", "zsh", "~", "Terminal")],
           hookInstalled: true)
        let vm = rig.model(terminal: fake)
        await vm.openTerminal().value
        let t = try! XCTUnwrap(vm.terminal)
        let view = TerminalScreensFor(t: t, insets: .lab, onClose: {})
            .frame(width: PhoneInsets.labSize.width, height: PhoneInsets.labSize.height)
            .stillMotion()
        AppSnapshot.assert(view, size: PhoneInsets.labSize, path: "terminal-list", at: AppSnapshot.designGolden("terminal/list.png"), allowed: 0.002)
    }

    /// Close asks first, in FERB's own sheet over the terminal's list (Android draws the same question, PHN-416).
    // decision: HAND-730, PHN-416
    func testClosingATerminalAsksFirst() async {
        let rig = Rig()
        defer { rig.tearDown() }
        rig.session.unlocked()
        let fake = FakeTerminal()
        fake.list = TermList(sessions: [termSession("s1", title: "claude · FERB", short: "~/Desktop/FERB", app: "VS Code", cols: 120, rows: 40)],
                             unwrapped: [], hookInstalled: true)
        let vm = rig.model(terminal: fake)
        await vm.openTerminal().value
        let t = try! XCTUnwrap(vm.terminal)
        let view = TerminalScreensFor(t: t, insets: .lab, onClose: {}, asking: "s1")
            .frame(width: PhoneInsets.labSize.width, height: PhoneInsets.labSize.height)
            .stillMotion()
        AppSnapshot.assert(view, size: PhoneInsets.labSize, path: "app/terminal-close-noon.png")
        XCTAssertFalse(fake.calls.contains { $0.hasPrefix("close:") }, "nothing closes before the Yes")
    }
}
#endif
