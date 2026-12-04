import FerbAppModel
import FerbCore
import FerbDesign
import FerbMobile
import XCTest

/// APP-1165 on the iPhone (Android's the same): where FERB says something stopped it and there is a way on, a button
/// does it. An answer's `fix` is drawn as its buttons, a toast carries its words' own fix, and each button does only
/// its own work, one at a time.
@MainActor
final class FixTests: XCTestCase {
    private var rig: Rig!
    private var phone: FakePhone { rig.phone }
    private var prompts: FakePrompts { rig.prompts }

    override func setUp() async throws {
        rig = Rig()
        rig.session.unlocked()
        phone.view = emptyView()
    }
    override func tearDown() async throws { rig.tearDown() }

    private func fix(_ kind: String, _ label: String = "Open Settings…", retry: Bool = false, pane: String? = nil,
                     role: String? = nil, choices: [String] = [], labels: [String] = [], tab: String? = nil,
                     browser: String? = nil, folder: String? = nil, pair: Bool = false) -> Fix {
        Fix(kind: kind, label: label, retry: retry, pane: pane, app: nil, runtime: nil, role: role, choices: choices, labels: labels,
            tab: tab, page: nil, browser: browser, folder: folder, pair: pair)
    }

    private let quote = ReplyQuote(entryId: "e-0", kind: "answer", byOwner: false, excerpt: "Trains to Pune")

    /// His turn (or FERB's own, `words` nil) that ended failed, with FERB's fix under the answer.
    private func failed(_ entry: String, words: String?, files: [String] = [], quote: ReplyQuote? = nil, fix: Fix?) -> Item {
        .turn(turn: TurnItem(entry: entry, at: 0, legacy: false, clientId: nil, requestId: "r-\(entry)", taskId: "t-\(entry)",
                             from: words == nil ? "ferb" : "owner", taskName: nil, status: "failed", statusInferred: false, notice: nil,
                             mergedInto: nil, question: nil, answeredBelow: false,
                             answer: AnswerView(text: "Claude isn't signed in for FERB.", displayText: nil, status: "failed",
                                                verified: false, artifacts: [], note: nil, lines: nil, cards: nil, runtimeSwitch: nil,
                                                fix: fix),
                             card: nil, checklist: nil, firstReply: nil, parts: [], goal: nil,
                             words: words.map { OwnerWords(text: $0, files: files, hidden: [], sealed: [], hiddenNotice: nil) },
                             replyTo: quote))
    }

    /// The answer rows' fixes, by row.
    private func fixes(_ vm: AppModel) -> [(String, FixShown)] {
        vm.rows.compactMap { if case .answer(let key, let ui) = $0, let f = ui.fix { return (key, f) } else { return nil } }
    }

    // ---- what each fix draws -----------------------------------------------------------------------------------------

    // decision: APP-1165
    func testEachKindIsItsOwnButtonsAndAKindThisAppDoesNotKnowIsNothing() {
        let again = Resend("Book the 9am train", replyTo: quote)
        let tryAgain = L.s("try_again")
        // Try again sends his words again; FERB's own turn has none to send
        XCTAssertEqual(FixShown.of(fix("retry", "Try Again"), resend: again)?.buttons, [FixButton(tryAgain, .resend(again))])
        XCTAssertNil(FixShown.of(fix("retry", "Try Again"), resend: nil))
        // one button per service in the engine's words: the role that failed (none named: the library leaves the roles
        // out and the Mac takes every role), then his words again
        let use = FixShown.of(fix("use_runtime_and_continue", "Use Codex", role: "worker", choices: ["codex", "claude"],
                                  labels: ["Use Codex", "Use Claude"]), resend: again)
        XCTAssertEqual(use?.buttons, [FixButton("Use Codex", .useRuntime("codex", roles: ["worker"], then: again)),
                                      FixButton("Use Claude", .useRuntime("claude", roles: ["worker"], then: again))])
        XCTAssertEqual(use?.onMac, false)
        XCTAssertEqual(FixShown.of(fix("use_runtime_and_continue", "Use Codex", choices: ["codex"], labels: ["Use Codex"]), resend: nil)?.buttons,
                       [FixButton("Use Codex", .useRuntime("codex", roles: [], then: nil))])
        // a choice sends its words as his next message: its own words on its button, else the words it sends
        XCTAssertEqual(FixShown.of(fix("choose", "Pick one", choices: ["Use the work laptop", "Skip it"], labels: ["Work laptop"]),
                                   resend: again)?.buttons,
                       [FixButton("Work laptop", .send("Use the work laptop")), FixButton("Skip it", .send("Skip it"))])
        // places on the Mac, with Try again beside when the fix says so
        let pane = FixShown.of(fix("open_pane", "Allow Screen Recording…", retry: true, pane: "screen_recording"), resend: again)
        XCTAssertEqual(pane?.buttons, [FixButton("Allow Screen Recording…", .openPlace(pane: "screen_recording", tab: nil, page: nil)),
                                       FixButton(tryAgain, .resend(again))])
        XCTAssertEqual(pane?.onMac, true)
        XCTAssertEqual(FixShown.of(fix("open_ferb_settings", "Open Browsers…", tab: "browsers"), resend: nil)?.buttons,
                       [FixButton("Open Browsers…", .openPlace(pane: nil, tab: "browsers", page: nil))])
        for kind in ["sign_in", "add_key"] {
            XCTAssertEqual(FixShown.of(fix(kind, "Sign In to Claude"), resend: nil)?.buttons,
                           [FixButton("Sign In to Claude", .openPlace(pane: nil, tab: "ai", page: nil))], kind)
        }
        XCTAssertEqual(FixShown.of(fix("open_extension", "Pair Chrome", browser: "chrome", folder: "Default", pair: true), resend: nil)?.buttons,
                       [FixButton("Pair Chrome", .openBrowser(browser: "chrome", folder: "Default", pair: true))])
        // FERB restarts only on the Mac: words, no button
        let restart = FixShown.of(fix("restart_ferb", "Restart FERB"), resend: again)
        XCTAssertEqual(restart?.buttons, [])
        XCTAssertEqual(restart?.line, L.s("fix_restart_on_mac"))
        XCTAssertEqual(FixShown.of(fix("unlock", "Unlock"), resend: nil)?.buttons, [FixButton("Unlock", .unlock)])
        XCTAssertEqual(FixShown.of(fix("pair_again", "Pair Again"), resend: nil)?.buttons, [FixButton("Pair Again", .pairAgain)])
        // never a guess: a kind this build doesn't know, a fix without words, a place without a name
        XCTAssertNil(FixShown.of(fix("teleport", "Go"), resend: again))
        XCTAssertNil(FixShown.of(fix("open_pane", "", pane: "camera"), resend: again))
        XCTAssertNil(FixShown.of(fix("open_pane", "Allow Camera…"), resend: nil))
        XCTAssertNil(FixShown.of(nil, resend: again))
    }

    /// His failed turn's Try again sends his words and their quote again, the way a typed message goes; FERB's own turn
    /// and a message that carried files offer none (the phone sends only its own uploads).
    // decision: APP-1165, APP-1146, PHN-127
    func testAFailedTurnsTryAgainSendsHisWordsAndTheirQuoteAgain() async {
        phone.view = TranscriptView(conversation: "c1", items: [
            failed("e1", words: "Book the 9am train", quote: quote, fix: fix("retry", "Try Again")),
            failed("e2", words: nil, fix: fix("retry", "Try Again")),
            failed("e3", words: "Send these to Ajay", files: ["/Users/someone/Desktop/a.pdf"], fix: fix("retry", "Try Again")),
            failed("e4", words: nil, fix: fix("open_pane", "Allow Screen Recording…", retry: true, pane: "screen_recording")),
        ], questions: [], live: [], outbox: [], older: .complete)
        let vm = rig.model()
        vm.fixDoneSeconds = 0.05
        await vm.refresh()?.value
        let shown = fixes(vm)
        XCTAssertEqual(shown.map { $0.1.buttons.count }, [1, 1], "his turn's Try again; FERB's own turn: its place only")
        guard let (key, f) = shown.first else { return XCTFail("no fix drawn") }
        XCTAssertEqual(f.buttons.map(\.words), [L.s("try_again")])
        await vm.fix(f.buttons[0], at: key, index: 0).value
        XCTAssertEqual(phone.sentWith.map(\.0), ["Book the 9am train"])
        XCTAssertEqual(phone.sentQuotes, [quote])
        XCTAssertNil(vm.ui.fixing[key], "at rest again")
    }

    /// A switch of service is signed after the phone's prompt, then his request goes again; FERB's own turn only
    /// switches; a refusal is said and nothing is sent.
    // decision: APP-1165, PHN-112
    func testASwitchOfServiceIsSignedThenSendsHisRequestAgain() async {
        let vm = rig.model()
        let use = FixButton("Use Codex", .useRuntime("codex", roles: ["worker"], then: Resend("Book the 9am train")))
        await vm.fix(use, at: "e1:answer", index: 0).value
        XCTAssertEqual(phone.calls.filter { $0.hasPrefix("use-runtime") || $0.hasPrefix("send") },
                       ["use-runtime:codex:worker", "send:Book the 9am train"])
        XCTAssertEqual(prompts.whys.last, .setting)
        XCTAssertEqual(phone.signed.count, 1)
        await vm.fix(FixButton("Use Claude", .useRuntime("claude", roles: ["worker"], then: nil)), at: "e2:answer", index: 0).value
        XCTAssertEqual(phone.calls.filter { $0.hasPrefix("send") }.count, 1, "the switch alone")
        phone.fixRefusal = .Refused(detail: "Codex isn't signed in on your Mac.", linkCode: nil)
        await vm.fix(use, at: "e1:answer", index: 0).value
        XCTAssertEqual(phone.calls.filter { $0.hasPrefix("send") }.count, 1, "refused: his words not sent")
        XCTAssertEqual(vm.ui.note?.key, "err_mac_said")
        // the prompt closed: nothing signed, nothing said
        vm.note(nil)
        let signed = phone.signed.count
        prompts.cancel = true
        await vm.fix(use, at: "e1:answer", index: 0).value
        XCTAssertEqual(phone.signed.count, signed)
        XCTAssertNil(vm.ui.note)
    }

    /// The pressed button says it is at work and the others wait (a tap meanwhile says FERB is still on it); a place
    /// opened on the Mac says done a moment, then rests.
    // decision: APP-1165, PHN-655, PHN-656
    func testThePressedButtonWorksAloneAndAPlaceOnTheMacSaysDoneAMoment() async {
        let vm = rig.model()
        vm.fixDoneSeconds = 0.3
        let gate = Latch()
        phone.fixGate = gate
        let place = "e1:answer"
        let open = FixButton("Allow Screen Recording…", .openPlace(pane: "screen_recording", tab: nil, page: nil))
        let again = FixButton(L.s("try_again"), .resend(Resend("Record my screen")))
        let pressed = vm.fix(open, at: place, index: 0)
        await eventually("at work") { vm.fixPhase(place, 0, open) == .working(open.words) }
        XCTAssertEqual(vm.fixPhase(place, 1, again), .idle)
        await vm.fix(again, at: place, index: 1).value
        XCTAssertEqual(vm.ui.note?.key, "still_working")
        XCTAssertFalse(phone.calls.contains { $0.hasPrefix("send") }, "nothing else fired")
        gate.release()
        await eventually("done a moment") { vm.fixPhase(place, 0, open) == .done(open.words) }
        await pressed.value
        XCTAssertEqual(vm.fixPhase(place, 0, open), .idle)
        XCTAssertEqual(phone.calls.filter { $0.hasPrefix("open-place") }, ["open-place:screen_recording:-:-"])
        XCTAssertEqual(prompts.whys.last, .openPlace)
        XCTAssertEqual(phone.signed.count, 1)
    }

    /// A profile that didn't pair: the Mac's own words in the toast, and no tick.
    // decision: APP-1165, PHN-302
    func testABrowserThatDidNotPairSaysTheMacsWords() async {
        let vm = rig.model()
        vm.fixDoneSeconds = 0.05
        phone.browserWhy = "Chrome didn't answer."
        let pair = FixButton("Pair Chrome", .openBrowser(browser: "chrome", folder: "Default", pair: true))
        await vm.fix(pair, at: "e1:answer", index: 0).value
        XCTAssertEqual(phone.calls.filter { $0.hasPrefix("browser") }, ["browser:chrome:Default:true"])
        XCTAssertEqual(prompts.whys.last, .browser)
        XCTAssertEqual(vm.ui.note, Note("err_mac_said", "Chrome didn't answer."))
        XCTAssertNil(vm.ui.fixing["e1:answer"])
    }

    // ---- the toast's button ------------------------------------------------------------------------------------------

    /// A toast offers its words' own fix (one table) and runs it; a call's own Try again only after the library's own
    /// failure, never over the words' own fix or after the Mac's No.
    // decision: APP-1165, PHN-752, PHN-408
    func testAToastOffersItsWordsOwnFixAndRunsIt() async {
        XCTAssertEqual(Note("err_offline").action, .redial)
        XCTAssertEqual(Note("err_needs_unlock").action, .unlock)
        XCTAssertEqual(Note("needs_pairing_again").action, .pairAgain)
        XCTAssertEqual(Note("needs_fingerprint_update").action, .scan)
        XCTAssertEqual(Note("err_needs_better_path").action, .ownRelay)
        XCTAssertEqual(Note("voice_denied").action, .appSettings)
        XCTAssertEqual(Note("notify_denied").action, .notificationSettings)
        XCTAssertNil(Note("err_mac_said", "Not now.").action)
        XCTAssertEqual(Note("err_failed").orAgain(.settings).action, .again(.settings))
        XCTAssertEqual(Note("err_offline").orAgain(.settings).action, .redial)
        XCTAssertNil(Note("err_mac_said", "Not now.").orAgain(.settings).action)
        let vm = rig.model()
        vm.act(on: Note("err_needs_better_path"))
        XCTAssertEqual(vm.sheet, .ownRelay)
        vm.act(on: Note("needs_pairing_again"))
        XCTAssertEqual(vm.sheet, .forget, "Forget this Mac asks first")
        vm.show(nil)
        vm.note(Note("err_offline"))
        vm.act(on: Note("err_offline"))
        XCTAssertNil(vm.ui.note, "the toast goes")
        XCTAssertTrue(phone.calls.contains("retry-link"))
    }

    /// A toast without a button goes by itself; one with a button stays until he presses it, closes it, or what it is
    /// about ends: the Mac reached again, its unlock window open, the fingerprint updated, a way other than the shared
    /// relay. Try again and the others end only by his press or ×.
    // decision: APP-1171, APP-1165
    func testAToastWithAButtonStaysUntilWhatItIsAboutEnds() {
        XCTAssertTrue(Note("stop_all_done").lapses, "no button: it goes by itself")
        XCTAssertFalse(Note("err_offline").lapses)
        XCTAssertFalse(Note("err_failed").orAgain(.settings).lapses)
        var away = UiState()
        away.link = FakePhone.status(.connecting)
        var back = UiState()
        back.link = FakePhone.status(.online)
        XCTAssertFalse(NoteAction.redial.resolved(away))
        XCTAssertTrue(NoteAction.redial.resolved(back), "the Mac is reached again")
        var shared = UiState()
        shared.link = FakePhone.status(.online, path: .publicRelay)
        XCTAssertFalse(NoteAction.ownRelay.resolved(shared))
        XCTAssertTrue(NoteAction.ownRelay.resolved(back))
        var locked = UiState()
        locked.status = PhoneStatus(locked: true, words: false, stopped: false, questions: [], running: [], results: [], screenUse: nil)
        var open = UiState()
        open.status = phoneStatus()
        XCTAssertFalse(NoteAction.unlock.resolved(locked))
        XCTAssertTrue(NoteAction.unlock.resolved(open))
        var changed = UiState()
        changed.keys = KeyHealth(device: .ok, lock: .ok, strong: .gone, strongOnMac: true)
        var updated = UiState()
        updated.keys = KeyHealth(device: .ok, lock: .ok, strong: .ok)
        XCTAssertFalse(NoteAction.scan.resolved(changed))
        XCTAssertTrue(NoteAction.scan.resolved(updated))
        XCTAssertFalse(NoteAction.again(.settings).resolved(back), "Try again ends only by his press or ×")
        XCTAssertFalse(NoteAction.pairAgain.resolved(back))
    }

    /// The temporary chat's failed toggle: Try again makes the same call once more (never the opposite one); out of
    /// reach, the link's own Try again.
    // decision: APP-1165, ORCH-715
    func testAFailedTemporaryToggleTriesTheSameCallAgain() async {
        let vm = rig.model()
        phone.temporaryRefusal = .Internal(detail: "FERB's phone library failed inside.", linkCode: nil)
        await vm.toggleTemporary().value
        XCTAssertEqual(vm.ui.note?.key, "temporary_start_failed")
        XCTAssertEqual(vm.ui.note?.action, .again(.temporary(true)))
        vm.act(on: vm.ui.note!)
        await eventually("on") { vm.temporary != nil }
        XCTAssertEqual(phone.calls.filter { $0.hasPrefix("temporary-set") }, ["temporary-set:true", "temporary-set:true"])
        phone.temporaryRefusal = .Offline(detail: "no", linkCode: nil)
        await vm.toggleTemporary().value
        XCTAssertEqual(vm.ui.note?.action, .redial)
    }

    /// The library's own failure and a pairing code with no words are plain words: never the raw text or a bare code.
    // decision: ORCH-789, APP-1165
    func testTheLibrarysOwnFailuresArePlainWords() {
        let raw = "FERB's phone library failed inside: decode error at line 3"
        let n = AppModel.errorNote(.Internal(detail: raw, linkCode: nil))
        XCTAssertEqual(n.key, "err_failed")
        XCTAssertFalse(n.text.contains("decode"))
        XCTAssertEqual(AppModel.errorNote(.BadReply(detail: raw, linkCode: "bad_reply")).key, "err_failed")
        XCTAssertEqual(AppModel.errorNote(.Refused(detail: "Not now.", linkCode: nil)), Note("err_mac_said", "Not now."))
        XCTAssertEqual(AppModel.pairNote("account_mismatch", "").key, "err_failed")
        XCTAssertEqual(AppModel.pairNote("something_new", "raw words").key, "err_failed")
    }

    /// Stop everything's toast: with the Mac in reach it says only that FERB is stopped, beside Let FERB work again, which
    /// lifts the stop signed and only on his press, and goes once the stop is lifted; out of reach it keeps the Mac's
    /// words and goes by itself.
    // decision: APP-1165, APP-1171, PHN-112
    func testStoppingEverythingOffersLetFerbWorkAgainWhereThePhoneCanLiftIt() async {
        phone.status = phoneStatus(stopped: true)
        let vm = rig.model()
        await vm.stopEverything().value
        let n = try? XCTUnwrap(vm.ui.note)
        XCTAssertEqual(n?.key, "stop_all_stopped")
        XCTAssertEqual(n?.action, .liftStop)
        XCTAssertEqual(n?.action?.labelKey, "mac_lift_stop")
        XCTAssertEqual(n?.lapses, false, "it stays until he presses it")
        XCTAssertFalse(phone.calls.contains("lift-stop"), "never by itself")
        XCTAssertFalse(NoteAction.liftStop.resolved(vm.ui), "the stop is on")
        if let n { vm.act(on: n) }
        XCTAssertNil(vm.ui.note, "the toast goes")
        await eventually("lifted") { phone.calls.contains("lift-stop") && vm.ui.status?.stopped == false }
        XCTAssertEqual(prompts.whys.last, .yes)
        XCTAssertEqual(phone.signed.count, 1)
        XCTAssertTrue(NoteAction.liftStop.resolved(vm.ui), "lifted: what it was about has ended")
        phone.link = FakePhone.status(.waiting)
        await eventually("out of reach") { vm.ui.link?.phase == .waiting }
        await vm.stopEverything().value
        XCTAssertEqual(vm.ui.note, Note("stop_all_done"), "out of reach: the Mac's words, nothing to press")
        XCTAssertEqual(vm.ui.note?.lapses, true)
    }

    // ---- the Mac tab, the outbox ---------------------------------------------------------------------------------------

    /// Let FERB work again: lifted only on his own press, signed after the phone's prompt; the Mac's status then says so.
    // decision: APP-1165, PHN-112
    func testLetFerbWorkAgainIsSignedAndOnlyOnHisPress() async {
        phone.status = phoneStatus(stopped: true)
        let vm = rig.model()
        await vm.refresh()?.value
        XCTAssertFalse(phone.calls.contains("lift-stop"), "never by itself")
        await vm.liftStop().value
        XCTAssertTrue(phone.calls.contains("lift-stop"))
        XCTAssertEqual(prompts.whys.last, .yes)
        XCTAssertEqual(phone.signed.count, 1)
        await eventually("going on") { vm.ui.status?.stopped == false }
        prompts.cancel = true
        phone.status = phoneStatus(stopped: true)
        await vm.liftStop().value
        XCTAssertEqual(phone.signed.count, 1, "the prompt closed: nothing sent")
        XCTAssertNil(vm.ui.note)
    }

    /// A message the Mac didn't take: Try again sends it as it was (its quote kept), then the failed one goes; refused
    /// again, it stays and the toast says so.
    // decision: APP-1165, PHN-401
    func testAMessageTheMacDidNotTakeGoesAgainAsItWas() async {
        let failed = OutboxItem(id: "o9", text: "Book the 9am train", createdAt: "2026-01-02T10:00:00+00:00", state: "failed",
                                waitingFor: nil, reason: "relay refused (raw)", tried: true, attachments: [], replyTo: quote)
        phone.outbox = [failed]
        let vm = rig.model()
        await vm.retryOutbox(failed).value
        XCTAssertEqual(phone.sentWith.map(\.0), ["Book the 9am train"])
        XCTAssertEqual(phone.sentQuotes, [quote])
        XCTAssertTrue(phone.calls.contains("cancel:o9"))
        XCTAssertFalse(phone.outbox.contains { $0.id == "o9" })
        phone.outbox.append(failed)
        phone.sendWithResult = .failed(.Refused(detail: "The Mac said no.", linkCode: nil))
        await vm.retryOutbox(failed).value
        XCTAssertTrue(phone.outbox.contains { $0.id == "o9" }, "kept")
        XCTAssertEqual(vm.ui.note?.key, "err_mac_said")
    }

    /// The helper waiting for his OK: Login Items, opened on the Mac after the phone's prompt; the lid line's own fix
    /// while the helper's says nothing.
    // decision: APP-1165, APP-1162
    func testTheHelpersOkIsLoginItemsOpenedOnTheMac() async {
        let login = fix("open_pane", "Open Login Items…", pane: "login_items")
        var i = phone.insomnia
        i.helper = InsomniaHelper(state: "requires_approval", error: nil, problem: "FERB's helper is waiting for your OK.", fix: login)
        XCTAssertEqual(MacAsleep.helperFix(i)?.buttons, [FixButton("Open Login Items…", .openPlace(pane: "login_items", tab: nil, page: nil))])
        i.helper = InsomniaHelper(state: "enabled", error: nil, problem: nil, fix: login)
        XCTAssertNil(MacAsleep.helperFix(i), "nothing waits for it")
        i.lidFix = login
        XCTAssertEqual(MacAsleep.helperFix(i)?.buttons.count, 1, "the lid line's")
        let vm = rig.model()
        vm.fixDoneSeconds = 0.05
        await vm.fix(MacAsleep.helperFix(i)!.buttons[0], at: "insomnia", index: 0).value
        XCTAssertEqual(phone.calls.filter { $0.hasPrefix("open-place") }, ["open-place:login_items:-:-"])
        XCTAssertEqual(prompts.whys.last, .openPlace)
    }

    // ---- notifications -----------------------------------------------------------------------------------------------

    /// A shade answer that didn't go offers the same button again where the same tap may go through (the Mac out of
    /// reach, the phone's own failure); never after the Mac's No, never for typed words.
    // decision: APP-1165, PHN-302, PHN-415
    func testAShadeAnswerThatDidNotGoOffersTheSameButtonWhereItMayGoThrough() async {
        let notifier = Notifier(api: phone, prefs: rig.prefs, session: rig.session, lockedNow: { true }, deliver: { _ in })
        phone.status = phoneStatus(asked("ap-1", needs(unlock: false)))
        phone.answerScript = [.failed(.Offline(detail: "no", linkCode: nil))]
        guard case .post(let offline)? = await notifier.answer("ap-1", choice: 0, typed: nil) else { return XCTFail("said") }
        XCTAssertEqual(offline.buttons.map(\.choice), [0])
        XCTAssertEqual(offline.buttons.map(\.label), [L.s("try_again")])
        phone.answerScript = [.failed(.Refused(detail: "That question isn't waiting.", linkCode: nil))]
        guard case .post(let refused)? = await notifier.answer("ap-1", choice: 0, typed: nil) else { return XCTFail("said") }
        XCTAssertEqual(refused.buttons, [], "the Mac's No: a second tap gets it again")
        phone.answerScript = [.failed(.Offline(detail: "no", linkCode: nil))]
        guard case .post(let typed)? = await notifier.answer("ap-1", choice: nil, typed: "after lunch") else { return XCTFail("said") }
        XCTAssertEqual(typed.buttons, [], "his typed words aren't kept: the app")
    }

    /// The cover's warning says he can lock his Mac from here: its notification has Lock my Mac, sent with no prompt;
    /// one that didn't get through says why, with Try again where the same tap may go through.
    // decision: APP-1165, APP-983, PHN-655
    func testTheCoversWarningLocksTheMacFromItsNotification() async {
        let planner = NotificationPlanner(prefs: rig.prefs)
        var i = phone.insomnia
        i.on = true
        i.warnings = [InsomniaWarning(id: "w-cover", kind: "shield_down", text: "The cover isn't showing on your Mac's screen.", at: nil),
                      InsomniaWarning(id: "w-1", kind: "battery_low", text: "Your Mac's battery is at 18%.", at: nil)]
        let status = PhoneStatus(locked: false, words: true, stopped: false, questions: [], running: [], results: [], screenUse: nil, insomnia: i)
        let posts = planner.look(status: status, view: nil, front: false, unlocked: true, lockedNow: false)
            .compactMap { if case .post(let p) = $0 { return p } else { return nil } }
        XCTAssertEqual(posts.first { $0.id == "iw:w-cover" }?.buttons.map(\.choice), [NotificationButton.lockMac])
        XCTAssertEqual(posts.first { $0.id == "iw:w-1" }?.buttons, [])
        let notifier = Notifier(api: phone, prefs: rig.prefs, session: rig.session, lockedNow: { true }, deliver: { _ in })
        let locked = await notifier.lockFromWarning("w-cover")
        XCTAssertEqual(locked, .remove(id: "iw:w-cover"))
        XCTAssertTrue(phone.calls.contains("lock-mac"))
        XCTAssertTrue(prompts.signers.isEmpty, "no prompt")
        phone.insomniaRefusal = .Offline(detail: "no", linkCode: nil)
        guard case .post(let away) = await notifier.lockFromWarning("w-cover") else { return XCTFail("said") }
        XCTAssertEqual(away.buttons.map(\.choice), [NotificationButton.lockMac])
        phone.insomniaRefusal = .Refused(detail: "The Mac said no.", linkCode: nil)
        guard case .post(let no) = await notifier.lockFromWarning("w-cover") else { return XCTFail("said") }
        XCTAssertEqual(no.buttons, [])
        // a notice's Lock my Mac that didn't get through: its Try again is Lock my Mac again, on the notice
        phone.insomniaRefusal = .Offline(detail: "no", linkCode: nil)
        guard case .post(let notice) = await notifier.insomniaAnswer("n-1", lock: true) else { return XCTFail("said") }
        XCTAssertEqual(notice.id, "in:n-1")
        XCTAssertEqual(notice.buttons.map(\.choice), [NotificationButton.lockMac])
    }

    /// A result's Undo is the Mac's (e3 §12a, ORCH-825), signed only where the library says (e3 §13a): a reminder's or a
    /// timer's goes at once with no prompt; a schedule's or a memory's asks Face ID first and nothing is sent when he
    /// cancels. The card then shows the Mac's words and Put it back brings it back; a press on a stale card answers where
    /// it stands now; a real failure says the Mac's sentence and the card keeps its state.
    // decision: APP-1192, PHN-112, PHN-892
    func testUndoAndPutBackAreTheMacsAndAskFirst() async {
        let vm = rig.model()
        let t = UndoTarget("u-timer-rem-1")
        XCTAssertFalse(t.signed, "the library's fact: a reminder's Undo is not signed")
        XCTAssertEqual(vm.undoState(t).state, "can", "the card's own state until the Mac answers")

        prompts.cancel = true
        await vm.undo(t).value
        XCTAssertEqual(prompts.shown, 0, "a reminder's Undo asks nothing")
        XCTAssertEqual(phone.signed.count, 0)
        XCTAssertEqual(vm.undoState(t).state, "undone", "it went at once")
        XCTAssertEqual(vm.undoState(t).words, "Removed", "the Mac's words, none of the phone's")
        await vm.undo(t, back: true).value
        XCTAssertTrue(phone.calls.contains("putBack:u-timer-rem-1"))
        XCTAssertEqual(vm.undoState(t).state, "can")
        let timer = UndoTarget("u-timer-tea-1")
        await vm.undo(timer).value
        XCTAssertEqual(vm.undoState(timer).state, "undone")
        XCTAssertEqual(prompts.shown, 0, "nor a timer's")
        prompts.cancel = false

        for id in ["u-schedule-sch-1", "u-memory-m-1"] {
            let s = UndoTarget(id)
            XCTAssertTrue(s.signed, id)
            prompts.cancel = true
            await vm.undo(s).value
            XCTAssertFalse(phone.calls.contains("undo:" + id), "\(id): the prompt closed: nothing sent")
            XCTAssertEqual(vm.undoState(s).state, "can")
            prompts.cancel = false
            let before = prompts.shown
            await vm.undo(s).value
            XCTAssertEqual(prompts.shown, before + 1, "\(id): Face ID first")
            XCTAssertEqual(prompts.whys.last, .yes)
            XCTAssertEqual(vm.undoState(s).state, "undone")
            await vm.undo(s, back: true).value
            XCTAssertEqual(prompts.shown, before + 2, "\(id): Put it back asks too")
            XCTAssertEqual(vm.undoState(s).state, "can")
        }

        let stale = UndoTarget("u-files-t1")
        phone.undoNow["u-files-t1"] = UndoState(id: "u-files-t1", state: "gone", words: nil, why: "You’ve changed 1 of these files since.")
        await vm.askUndos([stale.id])?.value
        XCTAssertEqual(vm.undoState(stale).why, "You’ve changed 1 of these files since.")
        XCTAssertNil(vm.ui.note)

        phone.undoFails = "macOS refused the move."
        await vm.undo(t).value
        XCTAssertEqual(vm.undoState(t).state, "can", "a failure keeps the state it had")
        XCTAssertEqual(vm.ui.note, AppModel.errorNote(.Refused(detail: "macOS refused the move.", linkCode: nil)))
    }
}
