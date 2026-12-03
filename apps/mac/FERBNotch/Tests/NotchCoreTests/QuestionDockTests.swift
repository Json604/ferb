import AppKit
import Combine
import SwiftUI
import XCTest
@testable import FERBNotch
@testable import NotchCore

/// Questions answered where the owner types (APP-1161): the keys that answer the question on the composer are fixed by
/// its structure, never its words. Return never answers a hard-to-undo question; Esc always gives the safe answer.
final class QuestionDockKeysTests: XCTestCase {
    private func question(_ fields: [String: Any]) -> DaemonApproval {
        DaemonApproval(["approval_id": "q", "kind": "owner_question", "reason": "?"].merging(fields) { _, new in new })!
    }

    // decision: APP-1161
    func testReturnNeverAnswersAGatewayCheckAndEscGivesItsNo() {
        for capability in ["ferb.confirm", "ferb.retry"] {
            let check = question(["capability": capability, "options": ["Yes", "No"], "labels": ["Pay $5", "Don't pay"],
                                  "corrects": true])
            XCTAssertTrue(QuestionDock.hard(check), capability)
            XCTAssertNil(QuestionDock.returnAnswer(check), "\(capability): Return never pays, sends, runs or deletes")
            XCTAssertNil(QuestionDock.key(check, index: 0))
            XCTAssertEqual(QuestionDock.key(check, index: 1), "esc")
            XCTAssertEqual(QuestionDock.safeIndex(check), 1)
        }
        // a routine check offers the 30-minute answer; still never Return, and Esc is the gateway's own No
        let routine = question(["capability": "ferb.confirm", "options": ["Yes", "No", "Yes, and don't ask for 30 min"],
                                "corrects": true])
        XCTAssertNil(QuestionDock.returnAnswer(routine))
        XCTAssertNil(QuestionDock.digitAnswer(routine, digit: 1))
        XCTAssertEqual(QuestionDock.safeIndex(routine), 1)
        XCTAssertEqual(QuestionDock.key(routine, index: 1), "esc")
        XCTAssertNil(QuestionDock.key(routine, index: 2))
    }

    // decision: APP-1161
    func testARoutineQuestionTakesReturnForItsFirstAnswerAndDigitsFromThree() {
        let task = question(["capability": "owner.ask", "from_task": true, "options": ["Hold it", "Find another place"]])
        XCTAssertFalse(QuestionDock.hard(task))
        XCTAssertEqual(QuestionDock.returnAnswer(task), 0)
        XCTAssertEqual(QuestionDock.key(task, index: 0), "↩")
        // neither of a task's own two choices is a No: Esc answers none of them (it closes, as without a question)
        XCTAssertNil(QuestionDock.key(task, index: 1))
        XCTAssertNil(QuestionDock.safeIndex(task))
        let checkIn = question(["capability": "plan.ask", "options": ["Yes", "No"], "options_only": true])
        XCTAssertEqual(QuestionDock.returnAnswer(checkIn), 0)
        // FERB's own two-answer question (a check-in) declines with its second
        XCTAssertEqual(QuestionDock.safeIndex(checkIn), 1)
        XCTAssertEqual(QuestionDock.key(checkIn, index: 1), "esc")
        let three = question(["capability": "owner.ask", "from_task": true, "options": ["Small", "Medium", "Large"]])
        XCTAssertNil(QuestionDock.returnAnswer(three), "with three or more, a digit picks")
        XCTAssertEqual(QuestionDock.digitAnswer(three, digit: 2), 1)
        XCTAssertNil(QuestionDock.digitAnswer(three, digit: 4))
        XCTAssertEqual((0..<3).map { QuestionDock.key(three, index: $0) }, ["1", "2", "3"])
        XCTAssertNil(QuestionDock.safeIndex(three), "no single safe answer among a task's own choices")
    }

    // decision: APP-1161, APP-581
    func testAHiddenInputNeverAnswersByKeyAndItsWordsNeverComeFromTheComposer() {
        let secret = question(["kind": "owner_login_code", "capability": "browser.login_code", "options": [String]()])
        XCTAssertTrue(QuestionDock.hard(secret))
        XCTAssertNil(QuestionDock.returnAnswer(secret))
        XCTAssertFalse(QuestionDock.takesWords(secret), "a secret is typed only in its sealed field")
        XCTAssertNil(QuestionDock.hint(secret))
        XCTAssertTrue(QuestionDock.escapeDeclines(secret), "Esc is its decline, never a Yes")
        let offer = question(["capability": "runtime.switch", "options": ["Use Codex"],
                              "runtime_switch": ["runtime": "claude", "choices": ["codex"]]])
        XCTAssertTrue(QuestionDock.hard(offer))
        XCTAssertFalse(QuestionDock.takesWords(offer))
    }

    // decision: APP-1161
    func testTheQuestionWaitsAsOneLineWhileTheOwnerTypesAndOpensWhenHisDraftIsSent() {
        var dock = DockState()
        dock.update(["a"], draftEmpty: false)
        XCTAssertEqual(dock.current, "a")
        XCTAssertEqual(dock.mode, .line, "it never takes the field from words being typed")
        dock.openOverDraft()
        XCTAssertEqual(dock.mode, .overDraft)
        dock.update(["a", "b"], draftEmpty: false)
        XCTAssertEqual(dock.current, "a", "the question on the composer stays while it waits")
        dock.draftEmptied()
        XCTAssertEqual(dock.mode, .open)
        XCTAssertEqual(dock.position(in: ["a", "b"])?.at, 1)
        XCTAssertEqual(dock.position(in: ["a", "b"])?.of, 2)
        dock.show("b", among: ["a", "b"], draftEmpty: true)
        XCTAssertEqual(dock.current, "b")
        dock.update(["a"], draftEmpty: true)
        XCTAssertEqual(dock.current, "a", "answered elsewhere: the next takes its place")
        XCTAssertNil(dock.position(in: ["a"]))
        dock.update([], draftEmpty: true)
        XCTAssertNil(dock.current)
    }
}

/// The dock in the model: what Return, a digit, Esc and the composer's words do while a question is on the composer.
@MainActor
final class QuestionDockModelTests: XCTestCase {
    private func makeModel(_ rpc: ScriptedRPC) -> NotchModel {
        let model = NotchModel(rpc: rpc, preferences: scratchDefaults("ferb-question-dock"))
        model.onPresentationChange = { _ in }
        model.onBackgroundChange = { _ in }
        model.expand()
        return model
    }

    private func ask(_ model: NotchModel, _ fields: [String: Any]) {
        model.receiveBusEvent(["topic": "approval.requested", "data": fields])
    }

    private func settle(_ rpc: ScriptedRPC, _ method: String) async {
        let deadline = Date().addingTimeInterval(2)
        while !rpc.calls.contains(where: { $0.0 == method }), Date() < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    // decision: APP-1161
    func testReturnOnAnEmptyFieldAnswersARoutineQuestionAndNothingElse() async throws {
        let rpc = ScriptedRPC()
        let model = makeModel(rpc)
        ask(model, ["approval_id": "q-hold", "kind": "owner_question", "capability": "owner.ask", "from_task": true,
                    "reason": "Hold the table at 8:30?", "options": ["Hold it", "Find another place"], "task_id": "t-1"])
        XCTAssertEqual(model.dockedQuestion?.id, "q-hold")
        XCTAssertEqual(model.dockKey(try XCTUnwrap(model.dockedQuestion), index: 0), "↩")
        model.composerReturn()
        await settle(rpc, "chat.approve")
        let approve = try XCTUnwrap(rpc.calls.first { $0.0 == "chat.approve" })
        XCTAssertEqual(approve.1["approval_id"] as? String, "q-hold")
        XCTAssertEqual(approve.1["choice"] as? Int, 1)
        model.disconnectDaemon()
    }

    // decision: APP-1161
    func testReturnNeverPaysAndEscRefusesThePayment() async throws {
        let rpc = ScriptedRPC()
        let model = makeModel(rpc)
        ask(model, ["approval_id": "q-pay", "kind": "owner_question", "capability": "ferb.confirm", "corrects": true,
                    "reason": "FERB: pay", "summary": "Pay $84.20 to Northgrid Energy?", "options": ["Yes", "No"],
                    "labels": ["Pay $84.20", "Don't pay"], "task_id": "t-2"])
        let question = try XCTUnwrap(model.dockedQuestion)
        XCTAssertNil(model.dockKey(question, index: 0), "no ↩ on Pay")
        model.composerReturn()
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertFalse(rpc.calls.contains { $0.0 == "chat.approve" }, "a Return meant for another window never pays")
        XCTAssertTrue(model.dockEscape())
        await settle(rpc, "chat.approve")
        let refused = try XCTUnwrap(rpc.calls.first { $0.0 == "chat.approve" })
        XCTAssertEqual(refused.1["choice"] as? Int, 2, "Esc gives the safe answer, the gateway's No")
        model.disconnectDaemon()
    }

    // decision: APP-1161, GATE-510
    func testWordsTypedUnderACheckGoToItsTaskAsACorrectionNeverAYes() async throws {
        let rpc = ScriptedRPC()
        let model = makeModel(rpc)
        ask(model, ["approval_id": "q-send", "kind": "owner_question", "capability": "ferb.confirm", "corrects": true,
                    "reason": "FERB: send", "summary": "Send this to Sam?", "options": ["Yes", "No"], "task_id": "t-3"])
        model.session.draft = "Somewhere quieter, not Lantern Kitchen"
        XCTAssertTrue(model.dockTakesWords)
        model.composerReturn()
        await settle(rpc, "chat.correct")
        let correct = try XCTUnwrap(rpc.calls.first { $0.0 == "chat.correct" })
        XCTAssertEqual(correct.1["text"] as? String, "Somewhere quieter, not Lantern Kitchen")
        XCTAssertFalse(rpc.calls.contains { $0.0 == "chat.approve" || $0.0 == "chat.send" })
        XCTAssertEqual(model.session.draft, "")
        model.disconnectDaemon()
    }

    // decision: APP-1161
    func testAQuestionThatCameWhileTheOwnerTypedLeavesHisReturnToHisMessage() async throws {
        let rpc = ScriptedRPC()
        let model = makeModel(rpc)
        model.session.draft = "Also find a florist near Maya’s"
        ask(model, ["approval_id": "q-later", "kind": "owner_question", "capability": "ferb.confirm", "corrects": true,
                    "reason": "FERB: open", "summary": "Open docs.example?", "options": ["Yes", "No"], "task_id": "t-4"])
        XCTAssertEqual(model.dockState.mode, .line)
        XCTAssertFalse(model.dockTakesWords, "his words stay his message")
        model.composerReturn()
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertEqual(model.conversation.turns.last?.request, "Also find a florist near Maya’s", "sent as his message")
        XCTAssertFalse(rpc.calls.contains { $0.0 == "chat.correct" || $0.0 == "chat.answer" })
        XCTAssertEqual(model.session.draft, "")
        XCTAssertEqual(model.dockState.mode, .open, "sent: the question has the composer")
        model.disconnectDaemon()
    }

    // decision: APP-1161
    func testADigitPicksOneOfThreeOnlyWithAnEmptyField() async throws {
        let rpc = ScriptedRPC()
        let model = makeModel(rpc)
        ask(model, ["approval_id": "q-size", "kind": "owner_question", "capability": "owner.ask", "from_task": true,
                    "reason": "Which size?", "options": ["Small", "Medium", "Large"], "task_id": "t-5"])
        model.session.draft = "2"
        XCTAssertFalse(model.composerDigit(2), "a digit typed into words is a digit")
        model.session.draft = ""
        XCTAssertTrue(model.composerDigit(3))
        await settle(rpc, "chat.approve")
        XCTAssertEqual(rpc.calls.first { $0.0 == "chat.approve" }?.1["choice"] as? Int, 3)
        model.disconnectDaemon()
    }

    // decision: APP-1161
    func testSeveralQuestionsTakeTurnsAndTheArrowsLookAheadWithoutAnswering() {
        let rpc = ScriptedRPC()
        let model = makeModel(rpc)
        for id in ["q-1", "q-2", "q-3"] {
            ask(model, ["approval_id": id, "kind": "owner_question", "capability": "owner.ask", "from_task": true,
                        "reason": id, "options": ["Yes", "No"]])
        }
        XCTAssertEqual(model.dockedQuestion?.id, "q-1")
        XCTAssertEqual(model.dockPosition?.at, 1)
        XCTAssertEqual(model.dockPosition?.of, 3)
        model.stepDock(1)
        XCTAssertEqual(model.dockedQuestion?.id, "q-2")
        model.stepDock(-1)
        XCTAssertEqual(model.dockedQuestion?.id, "q-1")
        XCTAssertFalse(rpc.calls.contains { $0.0 == "chat.approve" })
        model.receiveBusEvent(["topic": "approval.resolved", "data": ["approval_id": "q-1"]])
        XCTAssertEqual(model.dockedQuestion?.id, "q-2")
        XCTAssertEqual(model.dockPosition?.of, 2)
        model.disconnectDaemon()
    }

    // decision: APP-1161, APP-581
    func testTasksAnswerRequestBringsTheQuestionToTheComposer() {
        let model = makeModel(ScriptedRPC())
        for id in ["q-a", "q-b"] {
            ask(model, ["approval_id": id, "kind": "owner_question", "capability": "owner.ask", "from_task": true,
                        "reason": id, "options": ["Yes", "No"]])
        }
        model.focusQuestion("q-b")
        XCTAssertEqual(model.dockedQuestion?.id, "q-b")
        XCTAssertEqual(model.questionFocus?.id, "q-b")
        model.disconnectDaemon()
    }

    /// A question docking on the composer, or leaving it, never rebuilds the composer's field: the owner's caret, his
    /// keyboard and an input method's unfinished word stay where they were (re.ask.draft: "his caret, his words and his
    /// Return stay his").
    // decision: APP-1161
    func testTheComposersFieldIsTheSameViewWhileAQuestionDocksAndLeaves() async throws {
        let model = makeModel(ScriptedRPC())
        model.session.draft = "Book the train for"
        let host = NSHostingView(rootView: AnyView(ChatBodyView(model: model, animates: false)
            .environment(\.selectableTextGeneration, model.textRenderGeneration)))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 440, height: 520),
                              styleMask: .borderless, backing: .buffered, defer: true)
        window.contentView = host                                     // never ordered front or captured
        func field() async throws -> ChatTextView {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(30))
            host.layoutSubtreeIfNeeded()
            func find(_ view: NSView) -> ChatTextView? {
                (view as? ChatTextView) ?? view.subviews.lazy.compactMap(find).first
            }
            return try XCTUnwrap(find(host), "the composer's field")
        }
        let before = try await field()
        ask(model, ["approval_id": "q-route", "kind": "owner_question", "capability": "owner.ask", "from_task": true,
                    "reason": "Which station?", "options": ["King's Cross", "Euston"]])
        XCTAssertNotNil(model.dockedQuestion)
        let docked = try await field()
        XCTAssertTrue(docked === before, "the same field under the docked question")
        model.resolveApproval("q-route")
        XCTAssertNil(model.dockedQuestion)
        let after = try await field()
        XCTAssertTrue(after === before, "the same field once the question has gone")
        XCTAssertEqual(model.session.draft, "Book the train for")
        withExtendedLifetime(window) {}
    }

    /// A docked question's band growing or settling (an answer's spinner, a choice that wraps) moves only the
    /// transcript's foot: the chat around it and every row in it aren't drawn again for it, as a change of the model
    /// they all observe would (2026-12-03: the band's height was the model's, and each change redrew the whole chat).
    // decision: APP-1161, APP-806
    func testTheBandsHeightMovesTheTranscriptAndRedrawsNothingElse() async throws {
        let model = makeModel(ScriptedRPC())
        model.conversation = try TranscriptScrollProbeTests.archive(day: Date(), entries: 8)
        model.availableSurfaceSize = CGSize(width: 1400, height: 450)  // a screen the chat fills: the band takes its rows' room
        let host = NSHostingView(rootView: AnyView(ChatBodyView(model: model, animates: false)
            .environment(\.selectableTextGeneration, model.textRenderGeneration)))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 440, height: 520),
                              styleMask: .borderless, backing: .buffered, defer: true)
        window.contentView = host                                     // never ordered front or captured
        func settle() async {
            for _ in 0..<3 {
                host.layoutSubtreeIfNeeded()
                await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
            }
        }
        ask(model, ["approval_id": "q-seat", "kind": "owner_question", "capability": "owner.ask", "from_task": true,
                    "reason": "Window or aisle?", "options": ["Window", "Aisle"]])
        await settle()
        XCTAssertNotNil(model.dockedQuestion)
        XCTAssertTrue(model.showsTranscript, "the chat shows its transcript")
        var announced = 0
        let watch = model.objectWillChange.sink { _ in announced += 1 }
        let transcript = ChatWork.transcript, composer = ChatWork.composer
        func list() -> NSScrollView? {
            func walk(_ view: NSView) -> [NSScrollView] {
                ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(walk)
            }
            return walk(host).max { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }
        }
        let before = model.chatTranscriptHeight
        XCTAssertEqual(try XCTUnwrap(list()).frame.height, before, accuracy: 0.5)
        model.dockBandHeight += 40
        await settle()
        watch.cancel()
        XCTAssertEqual(announced, 0, "the model every chat view observes announced nothing")
        XCTAssertEqual(ChatWork.composer - composer, 0, "the chat's body wasn't drawn again")
        XCTAssertGreaterThan(ChatWork.transcript - transcript, 0, "the transcript took in the band's new height")
        XCTAssertEqual(model.chatTranscriptHeight, before - 40, accuracy: 0.5, "a chat as tall as it can be gives the band room")
        XCTAssertEqual(try XCTUnwrap(list()).frame.height, before - 40, accuracy: 0.5, "the transcript's frame followed")
        withExtendedLifetime(window) {}
    }
}

/// Arrivals as a peek from the closed notch (APP-1161, superseding APP-720's opening by itself): a question or a result
/// comes out of the housing; the chat opens only when the owner opens it.
@MainActor
final class NotchPeekTests: XCTestCase {
    private func makeModel(_ rpc: ScriptedRPC = ScriptedRPC()) -> NotchModel {
        let model = NotchModel(rpc: rpc, preferences: scratchDefaults("ferb-notch-peek"))
        model.onPresentationChange = { _ in }
        model.onBackgroundChange = { _ in }
        return model
    }

    /// APP-798 with the redesign's peek: a press in another FERB window (dragging Settings by its title bar) while a
    /// question peeks changes no presentation, so nothing reorders FERB's windows during the press; the peek stays.
    // decision: APP-798, APP-1161
    func testAPressInAnotherFERBWindowLeavesAPeekAndReordersNothing() {
        let model = makeModel()
        var changes = 0
        model.onPresentationChange = { _ in changes += 1 }
        model.receiveBusEvent(["topic": "approval.requested", "data": [
            "approval_id": "q-hold", "kind": "owner_question", "capability": "owner.ask", "from_task": true,
            "reason": "Hold the table at 8:30?", "options": ["Hold it", "Find another place"]]])
        XCTAssertTrue(model.peekShows)
        changes = 0
        model.pressedInAnotherFERBWindow()
        XCTAssertEqual(changes, 0, "no presentation change during the press")
        XCTAssertTrue(model.peekShows, "the peek stays until he hovers or opens it")
        model.disconnectDaemon()
    }

    // decision: APP-1161
    func testAQuestionPeeksAndTheNotchStaysClosedUntilTheOwnerOpensIt() {
        let model = makeModel()
        let sounds = FakeSoundPlayer()
        model.feedback.player = sounds
        var arrivals = 0
        model.onAttentionArrival = { arrivals += 1 }
        model.receiveBusEvent(["topic": "approval.requested", "data": [
            "approval_id": "q-hold", "kind": "owner_question", "capability": "owner.ask", "from_task": true,
            "reason": "Hold the table at 8:30?", "options": ["Hold it", "Find another place"]]])
        XCTAssertFalse(model.expanded, "the chat doesn't open by itself")
        XCTAssertTrue(model.peekShows)
        XCTAssertEqual(model.peekItem?.approvalID, "q-hold")
        XCTAssertTrue(model.surfaceVisible)
        XCTAssertEqual(model.surfaceSize.width, NotchModel.peekWidth)
        XCTAssertEqual(sounds.played, [.needsYou], "needs you still sounds")
        XCTAssertTrue(model.attentionTraceVisible, "the camera edge still lights")
        XCTAssertEqual(arrivals, 0, "a peek leaves a hover the owner began alone")
        // the owner opens it: the question is on the composer, the peek is gone
        model.openPeek(model.peekItem)
        XCTAssertTrue(model.expanded)
        XCTAssertFalse(model.peekShows)
        XCTAssertEqual(model.dockedQuestion?.id, "q-hold")
        model.disconnectDaemon()
    }

    // decision: APP-1161
    func testAPaymentIsNeverAnsweredFromThePeek() async throws {
        let rpc = ScriptedRPC()
        let model = makeModel(rpc)
        model.receiveBusEvent(["topic": "approval.requested", "data": [
            "approval_id": "q-pay", "kind": "owner_question", "capability": "ferb.confirm", "corrects": true,
            "reason": "FERB: pay", "summary": "Pay $84.20?", "options": ["Yes", "No"]]])
        let question = try XCTUnwrap(model.pendingApprovals.first)
        model.answerFromPeek(question, index: 0)
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertFalse(rpc.calls.contains { $0.0 == "chat.approve" }, "Pay is pressed only on the composer")
        XCTAssertTrue(model.expanded, "the peek's only way on is to open the chat at it")
        XCTAssertEqual(model.dockedQuestion?.id, "q-pay")
        model.disconnectDaemon()
    }

    // decision: APP-1161
    func testAnsweredElsewhereThePeekFoldsAway() {
        let model = makeModel()
        model.receiveBusEvent(["topic": "approval.requested", "data": [
            "approval_id": "q-1", "kind": "owner_question", "capability": "owner.ask", "from_task": true,
            "reason": "?", "options": ["Yes", "No"]]])
        XCTAssertTrue(model.peekShows)
        model.receiveBusEvent(["topic": "approval.resolved", "data": ["approval_id": "q-1"]])
        XCTAssertFalse(model.peekShows)
        XCTAssertFalse(model.surfaceVisible)
        model.disconnectDaemon()
    }

    // decision: APP-1161
    func testInWindowModeAQuestionStillBringsTheWindowForward() {
        let model = makeModel()
        model.chatInWindow = true
        model.receiveBusEvent(["topic": "approval.requested", "data": [
            "approval_id": "q-w", "kind": "owner_question", "capability": "owner.ask", "from_task": true,
            "reason": "?", "options": ["Yes", "No"]]])
        XCTAssertTrue(model.expanded, "the window comes forward without focus (D22)")
        XCTAssertFalse(model.peekShows)
        model.disconnectDaemon()
    }

    // An earlier request's answer, after the owner asked something else and closed the notch, peeks too: what shows
    // is the window's, never a set-aside request's own snapshot.
    // decision: APP-1161
    func testAnEarlierRequestsAnswerPeeksAfterTheOwnerAskedAgain() {
        for source in bothChats {
            let (model, _, _) = chatModel(source, "EarlierPeeks")
            model.expand(focus: false)
            let first = model.sendFromComposer("First")
            let second = model.sendFromComposer("Second")
            XCTAssertNotEqual(first, second, "\(source)")
            model.collapse()
            model.receiveChatEvent(["type": "reply", "text": "One", "status": "done"], localID: first)
            XCTAssertFalse(model.bodyVisible, "\(source)")
            XCTAssertEqual(model.peekItem, .result(first, failed: false), "\(source)")
            model.disconnectDaemon()
        }
    }

    // decision: APP-1161
    func testAQuestionComesBeforeAResultAndTheFootSaysWhatElseWaits() {
        let model = makeModel()
        let turn = UUID()
        model.peekItems = [.result(turn, failed: false), .question("q-x")]
        XCTAssertEqual(model.peekItem?.kind, .question)
        XCTAssertNotNil(model.peekMoreWords(after: .question("q-x")))
        model.clearPeek()
        XCTAssertNil(model.peekItem)
    }
}

/// A reminder arrival says how long ago it was due at the minute, never in seconds (cards.arrival.reminder, PHN-595).
final class ArrivalTimeTests: XCTestCase {
    // decision: APP-1161, APP-624
    func testTheTimeSinceDueChangesOnlyAtTheMinute() {
        let due = Date(timeIntervalSince1970: 1_800_000_000)
        let first = SinceDue.text(since: due, now: due)
        for second in [1.0, 30, 59] {
            XCTAssertEqual(SinceDue.text(since: due, now: due.addingTimeInterval(second)), first, "\(second) s")
        }
        let later = SinceDue.text(since: due, now: due.addingTimeInterval(125))
        XCTAssertNotEqual(later, first)
        XCTAssertEqual(SinceDue.text(since: due, now: due.addingTimeInterval(179)), later, "still the same minute")
        XCTAssertFalse(later.contains(where: \.isPunctuation), "no clock, no seconds")
    }
}
