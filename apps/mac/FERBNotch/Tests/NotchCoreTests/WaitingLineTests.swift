import AppKit
import SwiftUI
import XCTest
@testable import FERBNotch
@testable import NotchCore

/// Owner 2026-11-29 (option B): "i like these wording as a line and not in the bubble box". From the acknowledgement
/// until FERB's first words the turn shows the typing dots in their own small bubble and under them the engine's live
/// words (ORCH-765: the waiting words every 2.5 s, a lookup's line) as the grey live line with the seconds ("Weighing… ·
/// 2s"); under a hand-off's ack its planning line (ORCH-747) the same way. The line ends when FERB's own words start
/// streaming (the leftover line). With FERB_WAITING_SHOTS naming a folder each state is drawn there as a PNG for the
/// owner's review (never his screen).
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

    // decision: APP-1150, ORCH-765
    func testTheWordsShowAsALineUnderTheDotsUntilFerbsFirstWords() {
        let model = makeModel()
        let id = begin("can you store a password for me?", in: model)
        let start = Date()
        model.receiveChatEvent(event("ack", ["message": "can you store a password for me?"]), localID: id)
        XCTAssertTrue(turn(model).showsTyping, "the dots from the acknowledgement")
        XCTAssertNil(turn(model).liveLine, "no words yet: the dots alone")

        model.receiveChatEvent(line("Thinking…", since: start), localID: id)
        XCTAssertTrue(turn(model).showsTyping, "the dots stay, in their own bubble")
        XCTAssertEqual(turn(model).liveLine?.text, "Thinking…", "the words as the live line under them")
        XCTAssertEqual(turn(model).liveLine?.planning, true)
        model.receiveChatEvent(line("Checking FERB’s settings…", since: start), localID: id)
        XCTAssertEqual(turn(model).liveLine?.text, "Checking FERB’s settings…", "a lookup's line in their place")
        XCTAssertEqual(turn(model).liveLine?.startedAt.timeIntervalSince1970 ?? 0, start.timeIntervalSince1970,
                       accuracy: 0.01, "one start time: the seconds count on")

        // the leftover line: FERB's first words end it
        model.receiveChatEvent(event("reply_delta", ["text": ""]), localID: id)
        XCTAssertNotNil(turn(model).liveLine, "an empty piece is no words")
        model.receiveChatEvent(event("reply_delta", ["text": "Yes. FERB can save passwords"]), localID: id)
        XCTAssertNil(turn(model).liveLine, "the reply streams: the waiting line is over")
        XCTAssertFalse(turn(model).showsTyping)
    }

    // decision: APP-1150, ORCH-747
    func testUnderAHandOffsAckThePlanningLineShowsAndAConnectionLineStaysAsItWas() {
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
        XCTAssertFalse(turn(model).showsTyping, "the ack shows, no dots")
        XCTAssertEqual(turn(model).liveLine?.planning, true, "the planning line, drawn as the line under the ack")

        // a connection line is not FERB's waiting words: the reply's words leave it as before
        let other = makeModel()
        let o = begin("hello", in: other)
        other.receiveChatEvent(event("ack"), localID: o)
        other.receiveChatEvent(event("progress", ["text": "Reconnected", "connection": "back",
                                                  "started_at": Self.iso(start)]), localID: o)
        XCTAssertEqual(other.conversation.turns[0].liveLine?.planning, false)
        other.receiveChatEvent(event("reply_delta", ["text": "Hi"]), localID: o)
        XCTAssertEqual(other.conversation.turns[0].liveLine?.text, "Reconnected")
    }

    // MARK: - Drawn offscreen

    /// The words are a line, not a bubble: as tall as a connection line and lower than the dots' bubble, as wide as
    /// their words; a planning line's words fade into the next, without the fade under Reduce Motion, and a
    /// connection line changes as before.
    // decision: APP-1150
    func testTheWordsDrawAsTheLiveLineNotInABubble() {
        func size(_ view: some View) -> CGSize {
            let host = NSHostingView(rootView: view.environment(\.colorScheme, .dark))
            host.frame = CGRect(origin: .zero, size: host.fittingSize)
            host.layoutSubtreeIfNeeded()
            return host.fittingSize
        }
        let dots = size(TypingDots())
        let words = size(LiveLineView(progress: LiveProgress(text: "Weighing…", startedAt: Date(), planning: true)))
        let longer = size(LiveLineView(progress: LiveProgress(text: "Checking FERB’s settings…", startedAt: Date(),
                                                              planning: true)))
        let connection = size(LiveLineView(progress: LiveProgress(text: "Reconnected", startedAt: Date())))
        XCTAssertLessThan(words.height, dots.height - 4, "a line under the dots' bubble, not a bubble of its own")
        XCTAssertLessThan(abs(words.height - connection.height), 1, "the live line's look")
        XCTAssertGreaterThan(longer.width, words.width, "the line fits its words")
        XCTAssertLessThan(abs(words.height - longer.height), 1, "one line")
        XCTAssertNotNil(LiveLineView.wordChange(planning: true, reduceMotion: false), "a word fades into the next")
        XCTAssertNil(LiveLineView.wordChange(planning: true, reduceMotion: true),
                     "under Reduce Motion it changes without the fade")
        XCTAssertNil(LiveLineView.wordChange(planning: false, reduceMotion: false), "a connection line as before")
    }

    /// The open notch's chat in each state of a turn, for the owner's review: sent (0 s), the words changing, a
    /// lookup, the reply writing, and a hand-off's planning line.
    // decision: APP-1150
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
            model.receiveChatEvent(line("Weighing…", since: Date().addingTimeInterval(-2.2)), localID: id)
        }
        try await state("mac-3-rotating-5s.png") {
            model.receiveChatEvent(line("Figuring…", since: Date().addingTimeInterval(-5)), localID: id)
        }
        try await state("mac-4-lookup-9s.png") {
            model.receiveChatEvent(line("Checking FERB’s settings…", since: Date().addingTimeInterval(-9)), localID: id)
        }
        try await state("mac-5-rotating-again-11s.png") {
            model.receiveChatEvent(line("Pondering…", since: Date().addingTimeInterval(-11)), localID: id)
        }
        XCTAssertTrue(turn(model).showsTyping)
        XCTAssertEqual(turn(model).liveLine?.text, "Pondering…")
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
        handOff.receiveChatEvent(line("Planning steps…", since: Date().addingTimeInterval(-9)), localID: h)
        for _ in 0..<4 { await probe.settle(handHost) }
        try await Task.sleep(nanoseconds: 350_000_000)
        await probe.settle(handHost)
        try shot(handHost, "mac-7-handoff-planning.png")
        XCTAssertFalse(handOff.conversation.turns[0].showsTyping)
        XCTAssertEqual(handOff.conversation.turns[0].liveLine?.text, "Planning steps…")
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
