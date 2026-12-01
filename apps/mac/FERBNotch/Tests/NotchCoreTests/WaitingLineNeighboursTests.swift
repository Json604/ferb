import AppKit
import SwiftUI
import XCTest
@testable import FERBNotch
@testable import NotchCore

/// A turn FERB is working out (APP-1156: the typing dots alone, even when an older daemon still sends its waiting
/// words) beside everything that can sit near it: the way back to the latest message (APP-1148), an alert's toast
/// (APP-1152), "Answered below" and a reply quote (APP-580, APP-1146), a connection line, the longest lookup line in the
/// narrowest chat, two turns waiting at once, a hand-off's ack with its plain answer (ORCH-772) and a reply that
/// streamed before a lookup, a question card and the work row. Each is drawn from the real chat body (the notch, and the
/// window where it differs) into FERB_CLASH_SHOTS when that names a folder.
@MainActor
final class WaitingLineNeighboursTests: XCTestCase {
    private let probe = TranscriptScrollProbeTests()

    private func makeModel() -> NotchModel {
        NotchModel(rpc: ScriptedRPC(), preferences: scratchDefaults("WaitingLineNeighbours"))
    }

    /// A message FERB acknowledged and is working out, with `line` (seconds ago) as its live line when given.
    @discardableResult
    private func waiting(_ request: String, _ line: String?, since: TimeInterval = 2, planning: Bool = true,
                         in model: NotchModel) -> UUID {
        let id = UUID()
        model.conversation.begin(id: id, request: request, sources: [])
        model.conversation.acknowledge(id: id, text: "", message: request)
        if let line {
            model.conversation.showProgress(id: id, text: line, startedAt: Date().addingTimeInterval(-since),
                                            planning: planning)
        }
        return id
    }

    /// A turn FERB answered.
    @discardableResult
    private func answered(_ request: String, _ answer: String, entry: String? = nil, in model: NotchModel) -> UUID {
        let id = UUID()
        model.conversation.begin(id: id, request: request, sources: [], date: Date().addingTimeInterval(-60))
        let index = model.conversation.turns.count - 1
        model.conversation.turns[index].status = "done"
        model.conversation.turns[index].answer = answer
        model.conversation.turns[index].answerEntryID = entry
        return id
    }

    private func turn(_ id: UUID, _ model: NotchModel) -> ConversationTurn {
        model.conversation.turns.first { $0.id == id }!
    }

    // decision: APP-1156, APP-1148
    func testTheWayBackToTheLatestFloatsOverTheChatNotTheDots() async throws {
        for inWindow in [false, true] {
            let model = makeModel()
            model.conversation = try TranscriptScrollProbeTests.archive(day: Date(), entries: 40)
            let id = waiting("And which of them open on Sunday?", "Weighing…", in: model)
            let (host, window) = drawn(model, inWindow: inWindow)
            try await settle(host)
            let scroll = try XCTUnwrap(probe.scrollView(in: host))
            let clip = scroll.contentView
            // just up from the end: the line is near the chat's foot, where the arrow floats
            clip.scroll(to: CGPoint(x: 0, y: max(0, clip.bounds.minY - 70)))
            scroll.reflectScrolledClipView(clip)
            try await settle(host)
            XCTAssertNotNil(control(in: host), "scrolled up while FERB waits: the way back shows")
            try shot(host, "clash-1-pill-\(inWindow ? "window" : "notch").png")
            XCTAssertTrue(turn(id, model).showsTyping)
            XCTAssertNil(turn(id, model).shownLiveLine, "the dots alone")
            withExtendedLifetime(window) {}
        }
    }

    /// An alert's toast takes room of its own at the chat's end (owner 2026-11-30, "go with your rec" on "move the line
    /// up so a 6-second alert never hides it"): at the end the chat rises by the toast's height, the waiting line above
    /// it, and comes back down as it goes; scrolled up, nothing in view moves. In the notch and in the window.
    // decision: APP-1152, APP-1156
    func testAnAlertToastAtTheFootWhileFerbWaits() async throws {
        for inWindow in [false, true] {
            let model = makeModel()
            model.conversation = try TranscriptScrollProbeTests.archive(day: Date(), entries: 12)
            let id = waiting("And which of them open on Sunday?", "Weighing…", in: model)
            let (host, window) = drawn(model, inWindow: inWindow)
            try await settle(host)
            let scroll = try XCTUnwrap(probe.scrollView(in: host))
            let clip = scroll.contentView
            func place() throws -> (top: CGFloat, height: CGFloat, end: Bool) {
                let height = try XCTUnwrap(scroll.documentView).frame.height
                return (clip.bounds.minY, height, clip.bounds.maxY >= height - 1)
            }
            let before = try place()
            XCTAssertTrue(before.end, "the chat opens at its end")
            try shot(host, "clash-2-before-toast-\(inWindow ? "window" : "notch").png")

            model.showOwnAlert(id: "update-0.28.1", text: "Updated to 0.28.1")
            try await settle(host)
            let shown = try place()
            let room = shown.height - before.height
            XCTAssertGreaterThan(room, 30, "the end keeps the toast's height")
            XCTAssertEqual(shown.top - before.top, room, accuracy: 1, "at the end the chat rises by it")
            XCTAssertTrue(shown.end, "and stays at its end")
            XCTAssertTrue(turn(id, model).showsTyping, "the dots, above the toast")
            try shot(host, "clash-2-toast-\(inWindow ? "window" : "notch").png")

            model.dismissAlert("update-0.28.1")
            try await settle(host)
            let gone = try place()
            XCTAssertEqual(gone.height, before.height, accuracy: 1, "the room goes with the toast")
            XCTAssertEqual(gone.top, before.top, accuracy: 1, "the chat comes back down")
            XCTAssertTrue(gone.end)

            // scrolled up: the toast comes and goes, the rows in view stay where they are
            clip.scroll(to: CGPoint(x: 0, y: max(0, clip.bounds.minY - 120)))
            scroll.reflectScrolledClipView(clip)
            try await settle(host)
            let up = clip.bounds.minY
            model.showOwnAlert(id: "update-0.28.2", text: "Updated to 0.28.2")
            try await settle(host)
            XCTAssertEqual(clip.bounds.minY, up, accuracy: 0.5, "scrolled up, nothing in view moves")
            model.dismissAlert("update-0.28.2")
            try await settle(host)
            XCTAssertEqual(clip.bounds.minY, up, accuracy: 0.5)
            withExtendedLifetime(window) {}
        }
    }

    // decision: APP-1156, APP-580, APP-1146
    func testAfterAnsweredBelowAndUnderAQuotedMessage() async throws {
        let model = makeModel()
        answered("which iPhone should I get?", "Go for an iPhone 7, ideally 128 GB.", entry: "a0", in: model)
        let early = answered("is it waterproof?", "Splash-resistant (IP67), not for swimming.", in: model)
        let id = waiting("what about the 7 Plus?", "Pondering…", since: 4, in: model)
        let index = model.conversation.turns.firstIndex { $0.id == id }!
        model.conversation.turns[index].replyTo = ReplyQuote(entryID: "a0", kind: "answer", who: "ferb",
                                                             excerpt: "Go for an iPhone 7, ideally 128 GB.")
        // the earlier message's answer came after the later one was sent: it shows at the bottom (APP-580)
        model.conversation.replies = [ConversationReply(id: UUID(), turnID: early, createdAt: Date(), afterTurnID: id,
                                                        part: .answer)]
        XCTAssertTrue(model.visibleEntries.contains { if case .turn(let t, true) = $0 { return t.id == early }; return false },
                      "the earlier turn reads Answered below")
        let (host, window) = drawn(model, inWindow: false)
        try await settle(host)
        try shot(host, "clash-3-answered-below-and-quote.png")
        withExtendedLifetime(window) {}
    }

    // decision: APP-1156
    func testAConnectionLineTakesTheOneLiveLine() async throws {
        let model = makeModel()
        let id = waiting("can you store a password for me?", "Weighing…", in: model)
        model.conversation.showProgress(id: id, text: "Lost the connection to the service I think with (Codex); "
                                        + "it's retrying, and I'll answer when it's back.",
                                        startedAt: Date().addingTimeInterval(-6))
        XCTAssertEqual(turn(id, model).shownLiveLine?.planning, false, "a connection line shows under the dots")
        let (host, window) = drawn(model, inWindow: false)
        try await settle(host)
        try shot(host, "clash-4-connection-under-dots.png")

        let handOff = makeModel()
        let h = waiting("compare three laptops under $1000", nil, in: handOff)
        handOff.conversation.streamPlan(id: h, delta: "I’ll compare three laptops and save a table to your Desktop.")
        handOff.conversation.showProgress(id: h, text: "Reconnected to the service I think with (Codex).",
                                          startedAt: Date().addingTimeInterval(-3))
        let (handHost, handWindow) = drawn(handOff, inWindow: false)
        try await settle(handHost)
        try shot(handHost, "clash-4-connection-under-ack.png")
        withExtendedLifetime((window, handWindow)) {}
    }

    /// The longest lookup line, under a reply still being written, fits on one line in the narrowest chat (the window
    /// at its minimum width, less the chat's sides); drawn there and in the notch.
    // decision: APP-1156, ORCH-766
    func testTheLongestLookupLineInTheNarrowestChat() async throws {
        let longest = LiveProgress(text: "Checking your recent activity…", startedAt: Date().addingTimeInterval(-3720),
                                   planning: true)
        let alone = NSHostingView(rootView: LiveLineView(progress: longest).fixedSize())
        let narrowest = ChatWindowFrames.minimumSize.width - (ChatWindowFrames.standardSize.width - ChatSide.width)
        XCTAssertLessThan(alone.fittingSize.width, narrowest, "one line, no cut, at \(narrowest) pt")
        for (inWindow, size) in [(false, CGSize.zero), (true, ChatWindowFrames.minimumSize)] {
            let model = makeModel()
            let id = waiting("what did I do yesterday afternoon?", nil, in: model)
            model.conversation.append(id: id, delta: "Let me look at yesterday afternoon.")
            model.conversation.showProgress(id: id, text: longest.text, startedAt: longest.startedAt, planning: true)
            XCTAssertEqual(turn(id, model).shownLiveLine?.text, longest.text)
            let (host, window) = drawn(model, inWindow: inWindow, size: size)
            try await settle(host)
            try shot(host, "clash-5-longest-\(inWindow ? "window-360" : "notch").png")
            withExtendedLifetime(window) {}
        }
    }

    // decision: APP-1156
    func testTwoTurnsWaitingAtOnce() async throws {
        let model = makeModel()
        let first = waiting("what's on my calendar tomorrow?", "Weighing…", since: 5, in: model)
        let second = waiting("and did Sam reply?", "Thinking…", since: 1, in: model)
        XCTAssertTrue(turn(first, model).showsTyping && turn(second, model).showsTyping)
        XCTAssertNil(turn(first, model).shownLiveLine ?? turn(second, model).shownLiveLine, "the dots alone, each")
        let (host, window) = drawn(model, inWindow: false)
        try await settle(host)
        try shot(host, "clash-6-two-waiting.png")
        withExtendedLifetime(window) {}
    }

    // decision: APP-1156, APP-1153, ORCH-747, ORCH-772
    func testAHandOffsAckWithItsAnswerAndAReplyThatStreamedBeforeALookup() async throws {
        // a mixed message: the plain answer, a blank line, the ack, in one bubble; the planning line under it
        let mixed = makeModel()
        let m = waiting("btw did the course site have my stats assignment? and are any due?", nil, in: mixed)
        mixed.conversation.streamPlan(id: m, delta: "Yes: the earlier check of your course site showed your stats "
                                      + "assignment there.\n\nChecking the course site for anything due.")
        mixed.conversation.showProgress(id: m, text: "Planning steps…", startedAt: Date().addingTimeInterval(-3),
                                        planning: true)
        let (mixedHost, mixedWindow) = drawn(mixed, inWindow: false)
        try await settle(mixedHost)
        try shot(mixedHost, "clash-7-handoff-with-answer.png")

        // FERB's own line streamed first ("let me look"), then a lookup's line while the reply is a draft
        let draft = makeModel()
        let d = waiting("what did I ask you yesterday?", "Thinking…", in: draft)
        draft.conversation.append(id: d, delta: "Let me look at yesterday’s chat.")
        XCTAssertNil(turn(d, draft).liveLine, "FERB's first words end the waiting words")
        let (draftHost, draftWindow) = drawn(draft, inWindow: false)
        try await settle(draftHost)
        func bubbleTop() throws -> CGFloat {
            let words = try XCTUnwrap(probe.textViews(in: draftHost).first { $0.string == "Let me look at yesterday’s chat." })
            return words.convert(words.bounds, to: draftHost).minY
        }
        XCTAssertTrue(turn(d, draft).showsDraftLine, "a draft with no live line says it is one")
        let before = try bubbleTop()
        draft.conversation.showProgress(id: d, text: "Reading earlier chats…", startedAt: Date().addingTimeInterval(-2),
                                        planning: true)
        XCTAssertTrue(turn(d, draft).isProvisional, "the reply is still a draft")
        XCTAssertFalse(turn(d, draft).showsDraftLine, "one grey line at a time: the lookup's line, not the draft's")
        try await settle(draftHost)
        XCTAssertEqual(try bubbleTop(), before, accuracy: 0.5, "the lookup's line goes under the draft, never above it")
        try shot(draftHost, "clash-7-draft-then-lookup.png")

        // the same draft, then a hand-off's ack and its planning line
        draft.conversation.streamPlan(id: d, delta: "I’ll go through yesterday’s chats.")
        draft.conversation.showProgress(id: d, text: "Planning steps…", startedAt: Date().addingTimeInterval(-2),
                                        planning: true)
        try await settle(draftHost)
        try shot(draftHost, "clash-7-draft-then-handoff.png")
        withExtendedLifetime((mixedWindow, draftWindow)) {}
    }

    // decision: APP-1156
    func testAQuestionCardAndTheWorkRowBesideTheDots() async throws {
        let model = makeModel()
        model.conversation = try TranscriptScrollProbeTests.archive(day: Date(), entries: 12)
        // sent as the composer sends it, so its work shows in the work row ("1 active task")
        let request = "And which of them open on Sunday?"
        model.session.draft = request
        let id = try XCTUnwrap(model.session.beginWork())
        model.conversation.begin(id: id, request: request, sources: [])
        model.session.draft = ""
        model.receiveChatEvent(["type": "ack", "request_id": "req-n", "message": request], localID: id)
        model.receiveChatEvent(["type": "progress", "request_id": "req-n", "text": "Figuring…", "planning": true,
                                "started_at": Date().addingTimeInterval(-5)
                                    .formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))],
                               localID: id)
        let (host, window) = drawn(model, inWindow: false)
        try await settle(host)
        XCTAssertTrue(model.showsWorkRow, "the work row under the chat")
        XCTAssertTrue(turn(id, model).showsTyping)
        XCTAssertNil(turn(id, model).shownLiveLine, "the dots alone")
        try shot(host, "clash-8-work-row.png")

        model.pendingApprovals = [try XCTUnwrap(DaemonApproval([
            "approval_id": "ap-1", "capability": "ferb.confirm", "kind": "owner_question", "task_id": "t-other",
            "reason": "Go ahead?", "options": ["Yes", "No"], "summary": "Run this in Terminal?",
            "detail": "FERB types it and presses Return.", "exact": "brew upgrade --cask figma",
            "why": "To update Figma before opening the file you asked for."]))]
        try await settle(host)
        try shot(host, "clash-8-question.png")
        withExtendedLifetime(window) {}
    }

    // MARK: - Drawing

    /// The open notch over black, or the chat window (`size`, else 440 × 600), in a window never ordered front.
    private func drawn(_ model: NotchModel, inWindow: Bool, size: CGSize = .zero) -> (NSView, NSWindow) {
        let content: NSView
        let frame: CGSize
        if inWindow {
            model.chatInWindow = true
            frame = size == .zero ? ChatWindowFrames.standardSize : size
            content = NSHostingView(rootView: ChatWindowView(model: model, controls: ChatWindowControls()))
        } else {
            model.expand(focus: false)
            let presentation = NotchPresentation()
            let notch = NSHostingView(rootView: NotchView(model: model, presentation: presentation))
            notch.sizingOptions = []
            frame = model.panelSize
            notch.frame = CGRect(origin: .zero, size: frame)
            presentation.backdrop.frame = notch.frame
            presentation.present(size: model.surfaceSize, expanded: true, animate: false) {}
            let black = NSView(frame: CGRect(origin: .zero, size: frame))
            black.wantsLayer = true
            black.layer?.backgroundColor = NSColor.black.cgColor
            black.addSubview(notch)
            content = black
        }
        content.frame = CGRect(origin: .zero, size: frame)
        let window = NSWindow(contentRect: content.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = content
        return (content, window)
    }

    /// Laid out, and the fades over (an animation runs on real time).
    private func settle(_ host: NSView) async throws {
        for _ in 0..<4 { await probe.settle(host) }
        try await Task.sleep(nanoseconds: 400_000_000)
        for _ in 0..<2 { await probe.settle(host) }
    }

    /// The foot's control (APP-1148), by the mark it carries.
    private func control(in view: NSView) -> TranscriptJumpButton.Mark? {
        if let mark = view as? TranscriptJumpButton.Mark, !mark.isHiddenOrHasHiddenAncestor, mark.window != nil {
            return mark
        }
        return view.subviews.lazy.compactMap { self.control(in: $0) }.first
    }

    private func shot(_ host: NSView, _ name: String) throws {
        guard let dir = ProcessInfo.processInfo.environment["FERB_CLASH_SHOTS"], !dir.isEmpty else { return }
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            .write(to: URL(fileURLWithPath: dir).appendingPathComponent(name))
    }
}
