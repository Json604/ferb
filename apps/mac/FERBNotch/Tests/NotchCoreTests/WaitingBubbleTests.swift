import AppKit
import SwiftUI
import XCTest
@testable import FERBNotch
@testable import NotchCore

/// Owner 2026-11-29: "option C is good to me too, words are good too." From the acknowledgement until FERB's first
/// words the turn shows one bubble in the transcript's style: the typing dots, the engine's live words (ORCH-765: the
/// waiting words every 2.5 s, a lookup's line) and a faint count of seconds; the same bubble under a hand-off's ack
/// while its task is planned (ORCH-747). The line ends when FERB's own words start streaming (the leftover line). With
/// FERB_WAITING_SHOTS naming a folder each state is drawn there as a PNG for the owner's review (never his screen).
@MainActor
final class WaitingBubbleTests: XCTestCase {
    private func makeModel() -> NotchModel {
        NotchModel(rpc: ScriptedRPC(), preferences: scratchDefaults("WaitingBubble"))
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

    // decision: APP-1149, ORCH-765
    func testTheWordsShowWithTheDotsUntilFerbsFirstWords() {
        let model = makeModel()
        let id = begin("can you store a password for me?", in: model)
        let start = Date()
        model.receiveChatEvent(event("ack", ["message": "can you store a password for me?"]), localID: id)
        XCTAssertTrue(turn(model).showsTyping, "the dots from the acknowledgement")
        XCTAssertNil(turn(model).waitingLine, "no words yet: the dots alone, as before")

        model.receiveChatEvent(line("Thinking…", since: start), localID: id)
        XCTAssertTrue(turn(model).showsTyping)
        XCTAssertEqual(turn(model).waitingLine?.text, "Thinking…", "the words beside the dots")
        model.receiveChatEvent(line("Checking FERB’s settings…", since: start), localID: id)
        XCTAssertEqual(turn(model).waitingLine?.text, "Checking FERB’s settings…", "a lookup's line in their place")
        XCTAssertEqual(turn(model).waitingLine?.startedAt.timeIntervalSince1970 ?? 0, start.timeIntervalSince1970,
                       accuracy: 0.01, "one start time: the seconds count on")

        // the leftover line: FERB's first words end it
        model.receiveChatEvent(event("reply_delta", ["text": ""]), localID: id)
        XCTAssertNotNil(turn(model).liveLine, "an empty piece is no words")
        model.receiveChatEvent(event("reply_delta", ["text": "Yes. FERB can save passwords"]), localID: id)
        XCTAssertNil(turn(model).liveLine, "the reply streams: the waiting line is over")
        XCTAssertFalse(turn(model).showsTyping)
    }

    // decision: APP-1149, ORCH-747
    func testUnderAHandOffsAckThePlanningLineShowsInTheBubbleAndAConnectionLineStaysAsItWas() {
        let model = makeModel()
        let id = begin("can you store a password for me?", in: model)
        let start = Date()
        model.receiveChatEvent(event("ack"), localID: id)
        model.receiveChatEvent(line("Thinking…", since: start), localID: id)
        model.receiveChatEvent(event("plan_delta", ["text": "I’ll open FERB’s secure password box."]), localID: id)
        XCTAssertNil(turn(model).liveLine, "the ack streams: the waiting line is over")
        model.receiveChatEvent(event("plan_end", ["accepted": true, "text": "I’ll open FERB’s secure password box."]),
                               localID: id)
        model.receiveChatEvent(line("Planning steps…", since: start), localID: id)
        XCTAssertFalse(turn(model).showsTyping, "the ack shows")
        XCTAssertEqual(turn(model).liveLine?.planning, true, "the planning line, drawn in the bubble under it")

        // a connection line is not FERB's waiting words: the reply's words leave it as before
        let other = makeModel()
        let o = begin("hello", in: other)
        other.receiveChatEvent(event("ack"), localID: o)
        other.receiveChatEvent(event("progress", ["text": "Reconnected", "connection": "back",
                                                  "started_at": Self.iso(start)]), localID: o)
        XCTAssertNil(other.conversation.turns[0].waitingLine)
        other.receiveChatEvent(event("reply_delta", ["text": "Hi"]), localID: o)
        XCTAssertEqual(other.conversation.turns[0].liveLine?.text, "Reconnected")
    }

    // MARK: - Drawn offscreen

    /// The bubble alone: with words it is wider than the dots alone and as tall as a one-line bubble; under Reduce
    /// Motion the words change without the fade.
    // decision: APP-1149
    func testTheBubbleDrawsTheDotsTheWordsAndTheSeconds() {
        func size(_ view: some View) -> CGSize {
            let host = NSHostingView(rootView: view.environment(\.colorScheme, .dark))
            host.frame = CGRect(origin: .zero, size: host.fittingSize)
            host.layoutSubtreeIfNeeded()
            return host.fittingSize
        }
        let dots = size(WaitingBubble(line: nil))
        let words = size(WaitingBubble(line: LiveProgress(text: "Weighing…", startedAt: Date(), planning: true)))
        let longer = size(WaitingBubble(line: LiveProgress(text: "Checking FERB’s settings…", startedAt: Date(),
                                                            planning: true)))
        XCTAssertGreaterThan(words.width, dots.width + 40, "the words and seconds beside the dots")
        XCTAssertGreaterThan(longer.width, words.width, "the bubble fits its words")
        XCTAssertLessThan(abs(words.height - longer.height), 1, "one line")
        XCTAssertLessThan(words.height, 40, "a one-line bubble")
        XCTAssertNotNil(WaitingBubble.wordChange(reduceMotion: false), "a word fades into the next")
        XCTAssertNil(WaitingBubble.wordChange(reduceMotion: true), "under Reduce Motion it changes without the fade")
    }

    /// The open notch's chat in each state of a turn, for the owner's review: sent (0 s), the words changing, a
    /// lookup, the reply writing, and a hand-off's planning line.
    // decision: APP-1149
    func testTheChatDrawsEachStateOfTheWait() async throws {
        let model = makeModel()
        let probe = TranscriptScrollProbeTests()
        let id = begin("can you store a password for me?", in: model)
        model.receiveChatEvent(event("ack", ["message": "can you store a password for me?"]), localID: id)
        let (host, window) = Self.host(model: model)
        func state(_ name: String, _ change: () -> Void) async throws {
            change()
            for _ in 0..<4 { await probe.settle(host) }
            try await Task.sleep(nanoseconds: 350_000_000)          // the words' 0.25 s fade
            await probe.settle(host)
            try shot(host, name)
        }
        let now = Date()
        try await state("mac-1-sent-0s.png") { model.receiveChatEvent(line("Thinking…", since: now), localID: id) }
        try await state("mac-2-rotating-2s.png") {
            model.receiveChatEvent(line("Weighing…", since: now.addingTimeInterval(-2.5)), localID: id)
        }
        try await state("mac-3-rotating-5s.png") {
            model.receiveChatEvent(line("Figuring…", since: now.addingTimeInterval(-5)), localID: id)
        }
        try await state("mac-4-lookup-9s.png") {
            model.receiveChatEvent(line("Checking FERB’s settings…", since: now.addingTimeInterval(-9)), localID: id)
        }
        try await state("mac-5-rotating-again-11s.png") {
            model.receiveChatEvent(line("Pondering…", since: now.addingTimeInterval(-11)), localID: id)
        }
        XCTAssertTrue(turn(model).showsTyping)
        try await state("mac-6-writing-14s.png") {
            model.receiveChatEvent(event("reply_delta", ["text": "Yes. FERB can save passwords"]), localID: id)
        }
        XCTAssertNil(turn(model).liveLine, "no leftover line under the reply")

        let handOff = makeModel()
        let h = begin("can you store a password for me?", in: handOff)
        handOff.receiveChatEvent(event("ack", ["message": "can you store a password for me?"]), localID: h)
        let (handHost, handWindow) = Self.host(model: handOff)
        let ack = "I’ll open FERB’s secure password box so you can save it."
        handOff.receiveChatEvent(event("plan_delta", ["text": ack]), localID: h)
        handOff.receiveChatEvent(event("plan_end", ["accepted": true, "text": ack]), localID: h)
        handOff.receiveChatEvent(line("Planning steps…", since: now.addingTimeInterval(-9)), localID: h)
        for _ in 0..<4 { await probe.settle(handHost) }
        try await Task.sleep(nanoseconds: 350_000_000)
        await probe.settle(handHost)
        try shot(handHost, "mac-7-handoff-planning.png")
        XCTAssertFalse(handOff.conversation.turns[0].showsTyping)
        XCTAssertEqual(handOff.conversation.turns[0].waitingLine?.text, "Planning steps…")
        withExtendedLifetime((window, handWindow)) {}
    }

    /// The open notch over black (where the panel's own glass backdrop stands), in a window never ordered front.
    private static func host(model: NotchModel) -> (NSView, NSWindow) {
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
