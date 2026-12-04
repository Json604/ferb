import AppKit
import XCTest
@testable import FERBNotch
@testable import NotchCore

/// APP-1165: the fix beside a line that says something failed or is blocked: read as the engine writes it, kept with
/// the turn where the projector keeps it, drawn as buttons this Mac can do, and done by one performer.
final class FixTests: XCTestCase {
    private let screen = "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_ScreenCapture"

    // MARK: Reading

    // decision: APP-1165
    func testAFixIsReadOnlyWithAKindAndALabelAndEachMemberOnlyWithItsType() {
        XCTAssertNil(Fix(nil))
        XCTAssertNil(Fix("retry"))
        XCTAssertNil(Fix(["kind": "retry"]))
        XCTAssertNil(Fix(["label": "Try Again"]))
        XCTAssertNil(Fix(["kind": 3, "label": "Try Again"]))
        let read = Fix(["kind": "open_pane", "label": "Allow Screen Recording…", "retry": "yes", "pane": "screen_recording",
                        "url": screen, "choices": "codex", "pair": "no", "newer": ["member": true]])
        XCTAssertEqual(read, Fix(kind: "open_pane", label: "Allow Screen Recording…", pane: "screen_recording", url: screen))
    }

    // decision: APP-1165
    func testEachKindDrawsTheButtonsThisMacCanDo() {
        let retry = Fix(kind: "retry", label: "Try Again")
        XCTAssertEqual(retry.buttons().map(\.act), [.resend])
        XCTAssertEqual(retry.buttons(resends: false), [], "no message of his own to send again: no Try Again")

        let use = Fix(kind: "use_runtime_and_continue", label: "Use Claude", runtime: "codex", role: "worker",
                      choices: ["claude", "api_anthropic", ""], labels: ["Use Claude"])
        XCTAssertEqual(use.buttons().map(\.act), [.useRuntime("claude", role: "worker"),
                                                  .useRuntime("api_anthropic", role: "worker")])
        XCTAssertEqual(use.buttons().map(\.label), ["Use Claude", "Use " + RuntimeSwitch.label("api_anthropic")])
        XCTAssertEqual(use.buttons(resends: false).count, 2, "a switch without a message only switches")

        let choose = Fix(kind: "choose", label: "Ask Again", choices: ["Ask me again", "  "], labels: ["Ask Again"])
        XCTAssertEqual(choose.buttons(), [FixButton(id: "choose:0", label: "Ask Again", act: .send("Ask me again"))])

        // a place FERB opens only by System Settings' own address
        XCTAssertEqual(Fix(kind: "open_pane", label: "Allow Screen Recording…", url: "https://example.com").buttons(), [])
        XCTAssertEqual(Fix(kind: "open_pane", label: "Allow Screen Recording…", url: "file:///Applications").buttons(), [])
        let pane = Fix(kind: "open_pane", label: "Allow Screen Recording…", retry: true, pane: "screen_recording", url: screen)
        XCTAssertEqual(pane.buttons().map(\.act), [.openPane(URL(string: screen)!, pane: "screen_recording"), .resend])
        XCTAssertEqual(pane.buttons().last?.label, Fix.tryAgain)
        XCTAssertEqual(pane.buttons(resends: false).count, 1)

        XCTAssertEqual(Fix(kind: "open_ferb_settings", label: "Open Settings…", tab: "nowhere").buttons(), [])
        XCTAssertEqual(Fix(kind: "open_ferb_settings", label: "Open Browsers…", tab: "browsers", page: "").buttons().map(\.act),
                       [.openSettings(tab: "browsers", page: nil)])
        XCTAssertEqual(Fix(kind: "sign_in", label: "Sign In to Claude").buttons(), [])
        XCTAssertEqual(Fix(kind: "sign_in", label: "Sign In to Claude", runtime: "claude").buttons().map(\.act), [.signIn("claude")])
        XCTAssertEqual(Fix(kind: "add_key", label: "Add OpenAI Key…", runtime: "api_openai").buttons().map(\.act),
                       [.addKey("api_openai")])
        XCTAssertEqual(Fix(kind: "open_extension", label: "Pair Chrome", browser: "chrome", folder: "Default", pair: true)
                        .buttons().map(\.act), [.openExtension(browser: "chrome", folder: "Default", pair: true)])
        XCTAssertEqual(Fix(kind: "open_extension", label: "Open Chrome", browser: "chrome").buttons(), [])
        XCTAssertEqual(Fix(kind: "restart_ferb", label: "Restart FERB").buttons().map(\.act), [.restart])
        // a phone's own kinds, and one this build doesn't know (not even its Try Again)
        XCTAssertEqual(Fix(kind: "unlock", label: "Unlock").buttons(), [])
        XCTAssertEqual(Fix(kind: "pair_again", label: "Pair Again").buttons(), [])
        XCTAssertEqual(Fix(kind: "teleport", label: "Go", retry: true).buttons(), [])
    }

    // MARK: Kept with the turn

    // decision: APP-1165, APP-801
    func testATurnKeepsItsFixAndOneItCantReadIsLeftOutNotTheTurn() throws {
        var archive = ConversationArchive()
        let id = UUID()
        archive.begin(id: id, request: "Summarise my inbox", sources: [], date: Date(timeIntervalSince1970: 1_793_100_000))
        archive.finish(id: id, answer: "Claude isn't signed in here.", status: "failed", artifacts: [])
        archive.offerFix(id: id, Fix(kind: "sign_in", label: "Sign In to Claude", retry: true, runtime: "claude"))
        let data = try JSONEncoder().encode(archive)
        let read = try ConversationArchive.read(data)
        XCTAssertEqual(read.dropped, 0)
        XCTAssertEqual(read.archive.turns.first?.fix, archive.turns.first?.fix)

        var plain = archive                                     // without one, nothing is written for it
        plain.turns[0].fix = nil
        let written = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(plain)) as? [String: Any])
        XCTAssertNil((written["turns"] as? [[String: Any]])?.first?["fix"])

        var saved = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var turns = try XCTUnwrap(saved["turns"] as? [[String: Any]])
        turns[0]["fix"] = ["kind": 7, "label": ["Try"]]
        saved["turns"] = turns
        let bad = try ConversationArchive.read(JSONSerialization.data(withJSONObject: saved)).archive
        XCTAssertEqual(bad.turns.map(\.id), [id])
        XCTAssertNil(bad.turns[0].fix)
        XCTAssertEqual(bad.turns[0].answer, "Claude isn't signed in here.")
    }

    /// As the engine's projector: a reply sets the fix only when it has one; an outcome sets the turn's (clearing it
    /// when it has none) or gives a later answer its own; a later answer's words alone keep its fix.
    // decision: APP-1165, ENG-9
    @MainActor
    func testTheFixFollowsTheProjector() throws {
        let model = NotchModel(rpc: ScriptedRPC(), preferences: scratchDefaults("FixProjector"))
        model.session.draft = "book the table"
        let id = try XCTUnwrap(model.session.beginWork())
        model.conversation.begin(id: id, request: "book the table", sources: [])
        let signIn: [String: Any] = ["kind": "sign_in", "label": "Sign In to Claude", "runtime": "claude", "retry": true]
        model.receiveChatEvent(["type": "plan", "request_id": "R", "task_id": "T", "text": "Booking."], localID: id)
        model.receiveChatEvent(["type": "reply", "request_id": "R", "text": "Claude isn't signed in.", "status": "failed",
                                "fix": signIn], localID: id)
        XCTAssertEqual(turn(id, model).fix, Fix(signIn))
        model.receiveChatEvent(["type": "clarify", "request_id": "R", "text": "Which day?"], localID: id)
        XCTAssertEqual(turn(id, model).fix, Fix(signIn), "a reply without a fix never clears one")

        var archive = model.conversation
        archive.turns[0].answer = ""
        archive.turns[0].status = "working"
        archive.turns[0].backendTaskID = "T"
        XCTAssertTrue(archive.applyOutcome(["task_id": "T", "status": "failed", "answer": "It stopped.",
                                            "fix": ["kind": "restart_ferb", "label": "Restart FERB"]]))
        XCTAssertEqual(archive.turns[0].fix?.kind, "restart_ferb")
        archive.applyOutcome(["task_id": "T", "status": "done", "answer": ""])
        XCTAssertNil(archive.turns[0].fix, "an outcome without a fix clears the turn's")

        // the task's end after the turn's answer: a later answer with its own fix; its words again keep it
        archive.finish(id: id, answer: "Booked for 8.", status: "done", artifacts: [])
        archive.applyOutcome(["task_id": "T", "status": "failed", "answer": "The table was taken after all.",
                              "fix": ["kind": "choose", "label": "Ask Again", "choices": ["Ask again"], "labels": ["Ask Again"]]])
        let later = try XCTUnwrap(archive.replies.last?.said)
        XCTAssertEqual(later.fix?.kind, "choose")
        XCTAssertNil(archive.turns[0].fix)
        archive.answerLater(id: id, LaterAnswer(answer: later.answer, status: "failed"), wordsOnly: true)
        XCTAssertEqual(archive.replies.last?.said?.fix, later.fix)
        XCTAssertEqual(archive.turns[0].saying(later).fix, later.fix)
    }

    // decision: APP-1165, ENG-9
    func testTheEntryFoldReadsAnAnswersFixAndALaterAnswersOwn() {
        var archive = ConversationArchive()
        archive.begin(id: UUID(), request: "is my browser paired", sources: [])
        var turn = archive.turns[0]
        let fix: [String: Any] = ["kind": "open_ferb_settings", "label": "Open Browsers…", "tab": "browsers"]
        EntryFold.answer(["text": "No browser is paired.", "status": "failed", "fix": fix], on: &turn)
        XCTAssertEqual(turn.fix, Fix(fix))
        EntryFold.answer(["text": "Done.", "status": "done"], on: &turn)
        XCTAssertNil(turn.fix)
        XCTAssertEqual(EntryFold.later(["text": "Later.", "status": "failed", "fix": fix]).fix, Fix(fix))
    }

    // decision: APP-1165, ORCH-315
    func testAnAnswerSavedBeforeFixesStillOffersItsServicesAsTheSameButtons() {
        var archive = ConversationArchive()
        let id = UUID()
        archive.begin(id: id, request: "plan my week", sources: [])
        archive.offerRuntimeSwitch(id: id, RuntimeSwitch(["runtime": "codex", "role": "worker", "choices": ["claude"]]))
        XCTAssertNil(archive.turns[0].shownFix, "only a failed answer offers one")
        archive.finish(id: id, answer: "Codex hit its limit.", status: "failed", artifacts: [])
        let shown = archive.turns[0].shownFix
        XCTAssertEqual(shown?.buttons().map(\.act), [.useRuntime("claude", role: "worker")])
        let own = Fix(kind: "retry", label: "Try Again")
        archive.offerFix(id: id, own)
        XCTAssertEqual(archive.turns[0].shownFix, own, "its own fix comes first")
    }

    /// Try Again sends his words, their quote and files; never FERB's own turn, a message that wasn't saved, or one whose
    /// file this Mac no longer holds (without it, it would be another request).
    // decision: APP-1165
    func testOnlyHisOwnWholeMessageIsSentAgain() {
        var archive = ConversationArchive()
        let file = URL(fileURLWithPath: "/tmp/fix-tests/receipt.pdf")
        let own = UUID(), recovered = UUID(), empty = UUID()
        archive.begin(id: own, request: "file this receipt", sources: [file])
        archive.begin(id: recovered, request: "", sources: [], goal: "Check the build")
        archive.begin(id: empty, request: "  ", sources: [])
        let quote = ReplyQuote(entryID: "e1", kind: "answer", who: "FERB", excerpt: "Which folder?")
        archive.turns[0].replyTo = quote
        XCTAssertEqual(archive.turns[0].resendable(fileExists: { _ in true }),
                       FixMessage(text: "file this receipt", sources: [file], replyTo: quote))
        XCTAssertNil(archive.turns[0].resendable(fileExists: { _ in false }))
        XCTAssertNil(archive.turns[1].resendable(fileExists: { _ in true }))
        XCTAssertNil(archive.turns[2].resendable(fileExists: { _ in true }))
        archive.turns[0].request = ConversationArchive.unsavedPlaceholder
        XCTAssertNil(archive.turns[0].resendable(fileExists: { _ in true }))
    }

    // MARK: Keep-awake's lines

    // decision: APP-1165
    @MainActor
    func testKeepAwakesLinesCarryTheirFixToTheMenuAndTheDialog() throws {
        let login: [String: Any] = ["kind": "open_pane", "label": "Open Login Items…", "pane": "login_items",
                                    "url": "x-apple.systempreferences:com.apple.LoginItems-Settings.extension"]
        let status = try XCTUnwrap(InsomniaStatus(["on": false, "lid_fix": login,
                                                   "helper": ["state": "requires_approval", "problem": "Waiting for you.",
                                                              "fix": login]]))
        XCTAssertEqual(status.lidFix, Fix(login))
        XCTAssertEqual(status.helper?.fix, Fix(login))
        XCTAssertNil(try XCTUnwrap(InsomniaStatus(["on": false])).lidFix)

        let entries = StatusMenu.entries(state: .ready, paused: false, stopped: false, appName: "FERB", canSetUp: false,
                                         hasWindow: true, keepingAwake: false, helperProblem: "Waiting for you.",
                                         helperFix: Fix(login))
        XCTAssertTrue(entries.contains(.item("Open Login Items…", .helperFix, key: "")))
        let bare = StatusMenu.entries(state: .ready, paused: false, stopped: false, appName: "FERB", canSetUp: false,
                                      hasWindow: true, keepingAwake: false, helperProblem: "Waiting for you.",
                                      helperFix: Fix(kind: "unlock", label: "Unlock"))
        XCTAssertFalse(bare.contains { if case .item(_, .helperFix, _) = $0 { return true } else { return false } },
                       "a fix this Mac can't do draws no item")
        XCTAssertEqual(InsomniaDialog.buttons(.keepsWorking, fix: "Open Login Items…").last, "Open Login Items…")
    }

    // MARK: The performer

    // decision: APP-1165
    @MainActor
    func testTryAgainSendsTheMessageOnceAndOnlyItsButtonStays() async throws {
        let (model, _, rpc) = chatModel(.saved, "FixResend")
        let message = FixMessage(text: "check my calendar")
        let buttons = Fix(kind: "open_pane", label: "Allow Calendars…", retry: true, url: screen).buttons()
        let again = try XCTUnwrap(buttons.last)
        model.fixActions.openURL = { _ in XCTFail("the other button waits") }
        model.perform(again, key: "k", message: message)
        model.perform(again, key: "k", message: message)                  // a double press
        model.perform(buttons[0], key: "k", message: message)             // the other one, while it works
        XCTAssertEqual(model.fixPresses["k"]?.phase, .working)
        XCTAssertTrue(model.fixBusy("k"))
        await until { model.fixPresses["k"]?.phase == .sent }
        XCTAssertEqual(rpc.params(of: "chat.send").compactMap { $0["text"] as? String }, ["check my calendar"])
        XCTAssertEqual(model.shownFix(buttons, key: "k").map(\.id), [again.id], "once sent, only it stays")
        model.perform(again, key: "k", message: message)                  // pressed again once sent: nothing
        XCTAssertEqual(model.fixPresses["k"]?.phase, .sent)
        XCTAssertEqual(rpc.params(of: "chat.send").count, 1)
        model.disconnectDaemon()
    }

    // decision: APP-1165, ORCH-315
    @MainActor
    func testUseAnotherServiceSwitchesThatRoleThenHandsTheRequestBackAndStopsWhenItCant() async throws {
        let (model, _, rpc) = chatModel(.saved, "FixUse")
        rpc.replies["runtimes.use"] = ["roles": ["worker"], "usable": true]
        let use = try XCTUnwrap(Fix(kind: "use_runtime_and_continue", label: "Use Claude", runtime: "codex", role: "worker",
                                    choices: ["claude"]).buttons().first)
        model.perform(use, key: "a", message: FixMessage(text: "plan my week"))
        await until { model.fixPresses["a"]?.isSwitched == true }
        let switched = try XCTUnwrap(rpc.params(of: "runtimes.use").first)
        XCTAssertEqual(switched["runtime"] as? String, "claude")
        XCTAssertEqual(switched["roles"] as? [String], ["worker"])
        // re.notch.trouble (APP-1192): the request goes back to the composer; nothing is sent by itself
        XCTAssertTrue(rpc.params(of: "chat.send").isEmpty)
        XCTAssertEqual(model.session.draft, "plan my week")
        XCTAssertEqual(model.fixPresses["a"]?.phase, .switched(FixWords.switched(to: "Claude")))

        rpc.replies["runtimes.use"] = ["roles": ["worker"], "usable": false, "fix": "Sign in to Claude first."]
        model.perform(use, key: "b", message: FixMessage(text: "plan my week"))
        await until { model.fixPresses["b"].map { $0.phase != .working } ?? false }
        XCTAssertEqual(model.fixPresses["b"]?.phase, .failed(FixWords.notSwitched))
        XCTAssertTrue(rpc.params(of: "chat.send").isEmpty, "not usable: nothing sent")
        model.disconnectDaemon()
    }

    /// A pane opens only by System Settings' own address, from a fix here or a phone's `setup.open_place`; a tab of
    /// FERB's Settings only by a name it has.
    // decision: APP-1165, PHN-859
    @MainActor
    func testPlacesOpenOnlyWhereAFixMayGo() async throws {
        let model = NotchModel(rpc: ScriptedRPC(), preferences: scratchDefaults("FixPlaces"))
        var opened: [URL] = []
        var shown: [(SettingsTab, SettingsInside?)] = []
        model.fixActions.openURL = { opened.append($0) }
        model.fixActions.openSettings = { shown.append(($0, $1)) }
        let pane = try XCTUnwrap(Fix(kind: "open_pane", label: "Allow Screen Recording…", pane: "screen_recording",
                                     url: screen).buttons().first)
        let done = await model.act(pane.act, message: nil)
        XCTAssertEqual(done, .done)
        XCTAssertEqual(opened, [URL(string: screen)!])

        model.receiveBusEvent(["topic": "setup.open_place", "data": ["place": "pane", "pane": "screen_recording", "url": screen]])
        model.receiveBusEvent(["topic": "setup.open_place", "data": ["place": "pane", "url": "https://example.com"]])
        model.receiveBusEvent(["topic": "setup.open_place", "data": ["place": "settings", "tab": "ai", "page": "provider:claude"]])
        model.receiveBusEvent(["topic": "setup.open_place", "data": ["place": "settings", "tab": "nowhere"]])
        XCTAssertEqual(opened.count, 2)
        XCTAssertEqual(shown.map(\.0), [.ai])
        XCTAssertEqual(shown.first?.1, .provider("claude"))

        _ = await model.act(.openSettings(tab: "browsers", page: nil), message: nil)
        XCTAssertEqual(shown.last?.0, .browsers)
    }

    /// FERB not running comes with Restart FERB; any other failure is FERB's own words, the raw text left to the log.
    // decision: APP-1165, ORCH-789
    @MainActor
    func testAProblemIsFERBsWordsWithItsFix() {
        let (words, buttons) = NotchModel.problem(DaemonRPCError.unavailable, otherwise: FixWords.notStopped)
        XCTAssertEqual(words, FixWords.notRunning)
        XCTAssertEqual(buttons.map(\.act), [.restart])
        let raw = NSError(domain: "NSCocoaErrorDomain", code: 4, userInfo: [NSLocalizedDescriptionKey: "errno 2 at 0x1f"])
        XCTAssertEqual(NotchModel.problem(raw, otherwise: FixWords.notStopped).0, FixWords.notStopped)
        XCTAssertTrue(NotchModel.problem(raw, otherwise: FixWords.notStopped).1.isEmpty)
        // every other place an error is put on screen: the daemon's own words, else FERB's
        XCTAssertEqual(ErrorWords.shown(DaemonRPCError.remote("Claude isn't signed in."), otherwise: ErrorWords.noAnswer),
                       "Claude isn't signed in.")
        XCTAssertEqual(ErrorWords.shown(DaemonRPCError.invalidResponse, otherwise: ErrorWords.noAnswer), ErrorWords.noAnswer)
        XCTAssertEqual(ErrorWords.shown(raw, otherwise: ErrorWords.noAnswer), ErrorWords.noAnswer)

        let model = NotchModel(rpc: ScriptedRPC(), preferences: scratchDefaults("FixVoice"))
        model.showVoiceProblem(NSError(domain: "FERBVoice", code: 1, userInfo: [
            NSLocalizedDescriptionKey: "FERB can't use the microphone.", FixPanes.paneInfo: "microphone"]))
        XCTAssertEqual(model.promptError, "FERB can't use the microphone.")
        XCTAssertEqual(model.promptFix?.buttons.map(\.id), ["pane:microphone"])
        model.showVoiceProblem(raw)
        XCTAssertEqual(model.promptError, FixWords.dictationStopped)
        XCTAssertNil(model.promptFix)
        for (pane, _) in FixPanes.all { XCTAssertNotNil(FixPanes.button(pane), pane) }
    }

    // MARK: Helpers

    @MainActor
    private func turn(_ id: UUID, _ model: NotchModel) -> ConversationTurn {
        model.conversation.turns.first { $0.id == id }!
    }

    @MainActor
    private func until(_ done: () -> Bool, timeout: TimeInterval = 30, file: StaticString = #filePath,
                       line: UInt = #line) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !done() && Date() < deadline { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(done(), "timed out", file: file, line: line)
    }
}
