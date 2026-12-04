import AppKit
import SwiftUI
import XCTest
import FerbKit
@testable import FERBNotch
@testable import NotchCore

/// Owner 2026-12-01 (APP-1156): "we have to remove hte claude code style words adn the timing, that mkaes it feel way
/// slower - we are just gonna not show that." While FERB works out its reply the turn shows only the typing dots: a
/// waiting line that still comes (an older daemon's waiting words, a lookup's line) is not drawn under them, and no live
/// line shows a seconds count. Under a hand-off's ack its planning line (ORCH-747) shows, its words only; a connection
/// line is drawn as before, without its time. With FERB_WAITING_SHOTS naming a folder each state is drawn there as a PNG
/// for the owner's review (never his screen).
@MainActor
final class WaitingLineTests: XCTestCase {
    private func makeModel() -> NotchModel {
        NotchModel(rpc: ScriptedRPC(), preferences: scratchDefaults("WaitingLine"))
    }

    private func begin(_ request: String, in model: NotchModel) -> UUID {
        model.session.draft = request
        let id = model.session.beginWork()!
        model.conversation.begin(id: id, request: request, sources: [])
        model.session.draft = ""            // sent: the composer is empty again
        return id
    }

    private static func iso(_ date: Date) -> String {
        date.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    }

    private func event(_ type: String, _ fields: [String: Any] = [:]) -> [String: Any] {
        var e: [String: Any] = ["type": type, "request_id": "req-w", "at": Self.iso(Date())]
        e.merge(fields) { $1 }
        return e
    }

    private func line(_ text: String, since start: Date) -> [String: Any] {
        event("progress", ["text": text, "planning": true, "started_at": Self.iso(start)])
    }

    private func turn(_ model: NotchModel) -> ConversationTurn { model.conversation.turns[0] }

    // decision: APP-1156
    func testTheDotsAloneWhileFerbWorksOutItsReplyEvenWhenAWaitingLineComes() {
        let model = makeModel()
        let id = begin("can you store a password for me?", in: model)
        let start = Date()
        model.receiveChatEvent(event("ack", ["message": "can you store a password for me?"]), localID: id)
        XCTAssertTrue(turn(model).showsTyping, "the dots from the acknowledgement")
        XCTAssertNil(turn(model).shownLiveLine)

        // what an older daemon still sends: its waiting words, then a lookup's line
        model.receiveChatEvent(line("Thinking…", since: start), localID: id)
        XCTAssertTrue(turn(model).showsTyping, "the dots stay")
        XCTAssertNil(turn(model).shownLiveLine, "no words under the dots")
        model.receiveChatEvent(line("Checking FERB’s settings…", since: start), localID: id)
        XCTAssertNil(turn(model).shownLiveLine, "nor a lookup's line")

        // FERB's first words end the line it sent while waiting: it never shows under them
        model.receiveChatEvent(event("reply_delta", ["text": "Yes. FERB can save passwords"]), localID: id)
        XCTAssertFalse(turn(model).showsTyping)
        XCTAssertNil(turn(model).liveLine, "the reply streams: the waiting line is over")
        XCTAssertNil(turn(model).shownLiveLine)
        XCTAssertTrue(turn(model).showsDraftLine, "the draft says it is one")
    }

    // decision: APP-1156, ORCH-747
    func testUnderAHandOffsAckThePlanningLineShowsAndAConnectionLineStaysAsItWas() {
        let model = makeModel()
        let id = begin("can you store a password for me?", in: model)
        let start = Date()
        model.receiveChatEvent(event("ack"), localID: id)
        model.receiveChatEvent(event("plan_delta", ["text": "I’ll open FERB’s secure password box."]), localID: id)
        model.receiveChatEvent(event("plan_end", ["accepted": true, "text": "I’ll open FERB’s secure password box."]),
                               localID: id)
        model.receiveChatEvent(line("Choosing tools…", since: start), localID: id)
        XCTAssertFalse(turn(model).showsTyping, "the ack shows, no dots")
        XCTAssertEqual(turn(model).shownLiveLine?.text, "Choosing tools…", "the planning line under the ack")

        // a connection line shows under the dots too, and the reply's words leave it as before
        let other = makeModel()
        let o = begin("hello", in: other)
        other.receiveChatEvent(event("ack"), localID: o)
        other.receiveChatEvent(event("progress", ["text": "Reconnected", "connection": "back",
                                                  "started_at": Self.iso(start)]), localID: o)
        XCTAssertTrue(other.conversation.turns[0].showsTyping)
        XCTAssertEqual(other.conversation.turns[0].shownLiveLine?.text, "Reconnected")
        other.receiveChatEvent(event("reply_delta", ["text": "Hi"]), localID: o)
        XCTAssertEqual(other.conversation.turns[0].shownLiveLine?.text, "Reconnected")
    }

    // MARK: - Drawn offscreen

    /// The live line is its words only: one started an hour ago draws exactly as one started now (no seconds count),
    /// as tall as a connection line and lower than the dots' bubble; a planning line's words fade into the next,
    /// without the fade under Reduce Motion, and a connection line changes as before.
    // decision: APP-1156
    func testTheLiveLineDrawsNoTime() {
        func size(_ view: some View) -> CGSize {
            let host = NSHostingView(rootView: view.environment(\.colorScheme, .dark))
            host.frame = CGRect(origin: .zero, size: host.fittingSize)
            host.layoutSubtreeIfNeeded()
            return host.fittingSize
        }
        let dots = size(TypingDots())
        let now = size(LiveLineView(progress: LiveProgress(text: "Choosing tools…", startedAt: Date(), planning: true)))
        let hour = size(LiveLineView(progress: LiveProgress(text: "Choosing tools…",
                                                            startedAt: Date().addingTimeInterval(-3720), planning: true)))
        let connection = size(LiveLineView(progress: LiveProgress(text: "Reconnected",
                                                                  startedAt: Date().addingTimeInterval(-3720))))
        let connectionNow = size(LiveLineView(progress: LiveProgress(text: "Reconnected", startedAt: Date())))
        XCTAssertEqual(now, hour, "no count grows with the time")
        XCTAssertEqual(connection, connectionNow, "nor on a connection line")
        XCTAssertLessThan(now.height, dots.height - 4, "a line, not a bubble")
        XCTAssertLessThan(abs(now.height - connection.height), 1, "the live line's look")
        XCTAssertNotNil(LiveLineView.wordChange(planning: true, reduceMotion: false), "a word fades into the next")
        XCTAssertNil(LiveLineView.wordChange(planning: true, reduceMotion: true),
                     "under Reduce Motion it changes without the fade")
        XCTAssertNil(LiveLineView.wordChange(planning: false, reduceMotion: false), "a connection line as before")
    }

    /// Owner 2026-12-04: "lets remove teh spinner fromt this moving color log words - no spinner there": a live line
    /// with work under way is its swept words alone, as wide as the same words on a plain connection line.
    // decision: APP-1186
    func testTheLiveLineHasNoSpinnerAfterItsWords() {
        func width(_ progress: LiveProgress) -> CGFloat {
            let host = NSHostingView(rootView: LiveLineView(progress: progress).environment(\.colorScheme, .dark))
            host.frame = CGRect(origin: .zero, size: host.fittingSize)
            host.layoutSubtreeIfNeeded()
            return host.fittingSize.width
        }
        let plain = width(LiveProgress(text: "Reading", startedAt: Date()))
        for (planning, task) in [(true, false), (false, true)] {
            let live = width(LiveProgress(text: "Reading", startedAt: Date(), planning: planning, task: task))
            XCTAssertLessThan(abs(live - plain), 1, "the words alone, nothing after them")
        }
        // the kit's live line, which a request's step and the window's pages draw: the same
        func kitWidth(_ view: some View) -> CGFloat {
            let host = NSHostingView(rootView: view.environment(\.colorScheme, .dark))
            host.frame = CGRect(origin: .zero, size: host.fittingSize)
            host.layoutSubtreeIfNeeded()
            return host.fittingSize.width
        }
        XCTAssertLessThan(abs(kitWidth(LiveLine("Running a command")) - kitWidth(LiveLine("Running a command", working: false))), 1,
                          "a working step's line has no spinner after it")
    }

    /// The open notch's chat in each state of a turn, for the owner's review: sent, a waiting line arriving (the dots
    /// alone), a lookup, the reply writing, and a hand-off's planning line.
    // decision: APP-1156
    func testTheChatDrawsEachStateOfTheWait() async throws {
        let model = makeModel()
        let probe = TranscriptScrollProbeTests()
        let id = begin("can you store a password for me?", in: model)
        model.receiveChatEvent(event("ack", ["message": "can you store a password for me?"]), localID: id)
        let (host, window) = Self.host(model: model)
        func state(_ name: String, _ change: () -> Void) async throws {
            change()
            for _ in 0..<4 { await probe.settle(host) }
            try await Task.sleep(nanoseconds: 350_000_000)          // a fade's 0.25 s
            await probe.settle(host)
            try shot(host, name)
        }
        try await state("mac-1-sent.png") {}
        try await state("mac-2-waiting-line-came-12s.png") {
            model.receiveChatEvent(line("Weighing…", since: Date().addingTimeInterval(-12)), localID: id)
        }
        try await state("mac-3-lookup-came-14s.png") {
            model.receiveChatEvent(line("Checking FERB’s settings…", since: Date().addingTimeInterval(-14)), localID: id)
        }
        XCTAssertTrue(turn(model).showsTyping)
        XCTAssertNil(turn(model).shownLiveLine)
        try await state("mac-4-writing.png") {
            model.receiveChatEvent(event("reply_delta", ["text": "Yes. FERB can save passwords"]), localID: id)
        }
        XCTAssertNil(turn(model).shownLiveLine, "no leftover line under the reply")

        let handOff = makeModel()
        let h = begin("can you store a password for me?", in: handOff)
        handOff.receiveChatEvent(event("ack", ["message": "can you store a password for me?"]), localID: h)
        let (handHost, handWindow) = Self.host(model: handOff)
        let ack = "I’ll open FERB’s secure password box so you can save it."
        handOff.receiveChatEvent(event("plan_delta", ["text": ack]), localID: h)
        handOff.receiveChatEvent(event("plan_end", ["accepted": true, "text": ack]), localID: h)
        handOff.receiveChatEvent(line("Choosing tools…", since: Date().addingTimeInterval(-12)), localID: h)
        for _ in 0..<4 { await probe.settle(handHost) }
        try await Task.sleep(nanoseconds: 350_000_000)
        await probe.settle(handHost)
        try shot(handHost, "mac-5-handoff-planning-12s.png")
        XCTAssertFalse(handOff.conversation.turns[0].showsTyping)
        XCTAssertEqual(handOff.conversation.turns[0].shownLiveLine?.text, "Choosing tools…")
        withExtendedLifetime((window, handWindow)) {}
    }

    /// The open notch over black (where the panel's own glass backdrop stands), in a window never ordered front.
    static func host(model: NotchModel) -> (NSView, NSWindow) {
        model.expand(focus: false)
        let presentation = NotchPresentation()
        let notch = NSHostingView(rootView: NotchView(model: model, presentation: presentation))
        notch.sizingOptions = []
        let size = model.panelSize
        notch.frame = CGRect(origin: .zero, size: size)
        presentation.backdrop.frame = notch.frame
        presentation.present(size: model.surfaceSize, expanded: true, animate: false) {}
        let black = NSView(frame: CGRect(origin: .zero, size: size))
        black.wantsLayer = true
        black.layer?.backgroundColor = NSColor.black.cgColor
        black.addSubview(notch)
        let window = NSWindow(contentRect: black.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = black
        return (black, window)
    }

    private func shot(_ host: NSView, _ name: String) throws {
        guard let dir = ProcessInfo.processInfo.environment["FERB_WAITING_SHOTS"], !dir.isEmpty else { return }
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            .write(to: URL(fileURLWithPath: dir).appendingPathComponent(name))
    }
}
