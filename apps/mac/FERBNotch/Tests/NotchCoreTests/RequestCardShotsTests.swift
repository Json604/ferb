import AppKit
import SwiftUI
import XCTest
import FerbKit
@testable import FERBNotch
@testable import NotchCore

/// The request card ("slip") in the cases the owner found wrong on 2026-12-05: a card whose only words are FERB's
/// acknowledgement (it drew an empty box), a finished request with a long answer followed by another request (it stays
/// whole; no fold to its outcome), a stopped request with no answer, and a request answered below. The real views over
/// the real model with invented data, drawn off screen into the folder FERB_REDESIGN_SHOTS names. Nothing is compared
/// here: the Mac keeps no pixel goldens.
@MainActor
final class RequestCardShotsTests: XCTestCase {
    private var folder: URL?

    override func setUp() async throws {
        guard let dir = ProcessInfo.processInfo.environment["FERB_REDESIGN_SHOTS"], !dir.isEmpty else {
            throw XCTSkip("FERB_REDESIGN_SHOTS")
        }
        folder = URL(fileURLWithPath: dir)
        try FileManager.default.createDirectory(at: URL(fileURLWithPath: dir), withIntermediateDirectories: true)
    }

    static let ask = "Find out what the new library hours are and whether the reading room needs a booking."
    static let ack = "I’m checking the library’s own pages for the new hours and the reading room’s booking rules."
    static let long = """
        The new hours start on Monday:

        - **Weekdays:** 8 am to 9 pm
        - **Saturday:** 10 am to 6 pm
        - **Sunday:** closed

        The reading room needs a booking from Monday too. You book a seat on the library’s site, up to a week ahead, \
        and a booking holds for 15 minutes after its start.
        """
    /// An answer taller than the chat area (APP-725's measure).
    static let veryLong = (1...4).map { branch in
        """
        ## Branch \(branch)

        - **Weekdays:** 8 am to 9 pm
        - **Saturday:** 10 am to 6 pm
        - **Sunday:** closed
        - **Reading room:** booked on the library’s site, up to a week ahead; a booking holds for 15 minutes.
        - **Lockers:** free with a library card, emptied every evening at closing.
        """
    }.joined(separator: "\n\n")

    private func model(_ name: String) -> NotchModel {
        let model = NotchModel(rpc: ScriptedRPC(), preferences: scratchDefaults("ferb-request-card-\(name)"))
        model.onPresentationChange = { _ in }
        model.onBackgroundChange = { _ in }
        model.isNotchDocked = true
        model.hasHardwareNotch = true
        model.handleWidth = 185
        model.cutoutHeight = 32
        model.availableSurfaceSize = CGSize(width: 1400, height: 1400)
        model.preferredTranscriptHeight = 620                 // tall enough to show each case whole
        return model
    }

    /// A request FERB went and did with one ask: its acknowledgement and code's line under it, no parts, no steps.
    @discardableResult
    private func request(_ archive: inout ConversationArchive, _ asked: String, task: String, name: String,
                         ack: String? = nil, minutes: Double) -> UUID {
        let id = UUID(), ack = ack ?? Self.ack
        archive.begin(id: id, request: asked, sources: [], date: Date().addingTimeInterval(-minutes * 60))
        archive.bind(id: id, taskID: task)
        archive.showPlan(id: id, text: ack, details: ["task_id": task, "name": name, "plan_line": ack,
                                                      "lines": ["Working in Safari"]])
        return id
    }

    private func plain(_ archive: inout ConversationArchive, _ asked: String, _ answer: String, minutes: Double) {
        let id = UUID()
        archive.begin(id: id, request: asked, sources: [], date: Date().addingTimeInterval(-minutes * 60))
        archive.finish(id: id, answer: answer, status: "done", artifacts: [])
    }

    private func sites(_ archive: inout ConversationArchive, _ id: UUID, _ hosts: [String]) {
        guard let index = archive.turns.firstIndex(where: { $0.id == id }) else { return }
        archive.turns[index].cards = hosts.compactMap { ResultCard(["type": "link", "host": $0]) }
    }

    // MARK: Working, the card's only words its acknowledgement

    // decision: APP-1210
    func testWorkingWithOnlyTheAcknowledgement() throws {
        let working = model("ack-working")
        var archive = ConversationArchive()
        request(&archive, Self.ask, task: "T1", name: "The library hours", minutes: 1)
        working.savedConversation = archive
        working.runningTasks["T1"] = "The library hours"
        try open(working, "working-only-the-acknowledgement")
    }

    // MARK: Finished with a long answer, another request after it: whole, never folded to its outcome

    // decision: APP-1209
    func testFinishedLongAnswerThenAnotherRequest() throws {
        let day = model("long-then-another")
        var archive = ConversationArchive()
        let id = request(&archive, Self.ask, task: "T2", name: "The library hours", minutes: 6)
        archive.finish(id: id, answer: Self.long, status: "done", artifacts: [])
        sites(&archive, id, ["citylibrary.example", "events.example"])
        plain(&archive, "What’s 15% of 64?", "9.6", minutes: 2)
        day.savedConversation = archive
        try open(day, "finished-long-answer-then-another-request")
    }

    /// An answer taller than the chat area, another request after it.
    // decision: APP-1211
    func testFinishedVeryLongAnswerThenAnotherRequest() throws {
        let day = model("very-long-then-another")
        var archive = ConversationArchive()
        let id = request(&archive, Self.ask, task: "T5", name: "The library hours", minutes: 6)
        archive.finish(id: id, answer: Self.veryLong, status: "done", artifacts: [])
        sites(&archive, id, ["citylibrary.example"])
        plain(&archive, "What’s 15% of 64?", "9.6", minutes: 2)
        day.savedConversation = archive
        try open(day, "finished-very-long-answer-then-another-request")
    }

    // MARK: Stopped, with no answer

    // decision: APP-1210
    func testStoppedWithNoAnswer() throws {
        let newest = model("stopped-newest")
        var archive = ConversationArchive()
        let id = request(&archive, "Tidy my Downloads folder into folders by type.", task: "T3", name: "Tidy Downloads",
                         ack: "I’ll sort your Downloads into folders by type.", minutes: 4)
        archive.finish(id: id, answer: "", status: "stopped", artifacts: [])
        newest.savedConversation = archive
        try open(newest, "stopped-no-answer")
        let followed = model("stopped-followed")
        plain(&archive, "What’s 15% of 64?", "9.6", minutes: 2)
        followed.savedConversation = archive
        try open(followed, "stopped-no-answer-then-another-request")
    }

    // MARK: Answered below (APP-580)

    func testAnsweredBelow() throws {
        let day = model("below")
        var archive = ConversationArchive()
        let id = request(&archive, Self.ask, task: "T4", name: "The library hours", minutes: 8)
        plain(&archive, "What’s 15% of 64?", "9.6", minutes: 6)
        archive.finish(id: id, answer: Self.long, status: "done", artifacts: [])
        sites(&archive, id, ["citylibrary.example"])
        plain(&archive, "And 20% of 64?", "12.8", minutes: 1)
        day.savedConversation = archive
        try open(day, "answered-below")
    }

    /// The same as the engine's entries make it (the owner's case of 2026-12-03, its shape with invented words): one
    /// request with a task and its acknowledgement, a plain question asked while it ran and answered at once, then the
    /// request's answer placed below it (APP-580), then three more plain questions: a day long enough for "N earlier
    /// today", drawn with that line opened.
    func testAnsweredBelowFromTheEntries() throws {
        let day = model("below-entries")
        let midnight = Calendar.current.startOfDay(for: Date())
        let minutes = max(1, Date().timeIntervalSince(midnight) / 60 - 1)
        var pos = 0
        func at(_ step: Int) -> String {
            ISO8601DateFormatter().string(from: midnight.addingTimeInterval(Double(step) / 40 * minutes * 60))
        }
        func entry(_ id: String, _ kind: String, request: String, task: String? = nil, placement: String? = nil,
                   answers: String? = nil, body: [String: Any]) -> [String: Any] {
            pos += 1
            var row: [String: Any] = ["id": id, "kind": kind, "pos": pos, "seq": pos, "rev": 1, "state": "done",
                                      "request_id": request, "created_at": at(pos), "body": body]
            if let task { row["task_id"] = task }
            if let placement { row["placement"] = placement }
            if let answers { row["answers"] = answers }
            return row
        }
        var rows: [[String: Any]] = []
        for (n, (asked, said)) in [("What’s 15% of 64?", "9.6"), ("And 20%?", "12.8")].enumerated() {
            rows.append(entry("m\(n)", "message", request: "r\(n)", body: ["text": asked]))
            rows.append(entry("a\(n)", "answer", request: "r\(n)", placement: "inline", answers: "m\(n)",
                              body: ["text": said, "status": "done", "part": "answer"]))
        }
        rows.append(entry("mA", "message", request: "rA", task: "TA", body: ["text": Self.ask]))
        rows.append(entry("pA", "plan", request: "rA", task: "TA",
                          body: ["text": Self.ack, "plan_line": Self.ack, "lines": ["Working in Safari"],
                                 "name": "The library hours", "goal": Self.ask]))
        rows.append(entry("mB", "message", request: "rB", body: ["text": "What’s 30% of 64?"]))
        rows.append(entry("aB", "answer", request: "rB", placement: "inline", answers: "mB",
                          body: ["text": "19.2", "status": "done", "part": "answer"]))
        rows.append(entry("aA", "answer", request: "rA", task: "TA", placement: "below", answers: "mA",
                          body: ["text": Self.long, "status": "done_unverified", "part": "answer",
                                 "lines": ["Sites contacted: 2 sites"],
                                 "cards": [["type": "link", "host": "citylibrary.example"],
                                           ["type": "link", "host": "events.example"]]]))
        for (n, (asked, said)) in [("What’s 40% of 64?", "25.6"), ("And 50%?", "32"), ("And 60%?", "38.4")].enumerated() {
            rows.append(entry("m\(n + 5)", "message", request: "r\(n + 5)", body: ["text": asked]))
            rows.append(entry("a\(n + 5)", "answer", request: "r\(n + 5)", placement: "inline", answers: "m\(n + 5)",
                              body: ["text": said, "status": "done", "part": "answer"]))
        }
        day.savedConversation = EntryFold.archive(json: rows)
        day.preferredTranscriptHeight = 1400
        day.availableSurfaceSize = CGSize(width: 1400, height: 2000)
        day.expandedText.toggle(NotchModel.earlierTodayFold)
        try open(day, "answered-below-from-the-entries")
    }

    // MARK: Drawing

    private func open(_ model: NotchModel, _ name: String) throws {
        model.expand()
        let presentation = NotchPresentation()
        let size = CGSize(width: model.bodyWidth, height: model.cutoutHeight + model.bodyHeight)
        let canvas = CGSize(width: size.width + 16, height: size.height + 12)
        presentation.backdrop.frame = CGRect(origin: .zero, size: canvas)
        try draw(NotchView(model: model, presentation: presentation), size: canvas, name: name) {
            presentation.present(size: size, expanded: true, animate: false) {}
        }
    }

    private func draw<V: View>(_ view: V, size: CGSize, name: String, prepare: () -> Void) throws {
        let root = view.environment(\.colorScheme, .dark).background(Color.black)
        let host = NSHostingView(rootView: root)
        host.appearance = NSAppearance(named: .darkAqua)
        host.sizingOptions = []
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = .black
        window.contentView = host
        prepare()
        for _ in 0..<6 {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.04))
        }
        host.layoutSubtreeIfNeeded()
        guard host.bounds.width > 1, host.bounds.height > 1 else { return XCTFail("\(name) drew nothing") }
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds), name)
        host.cacheDisplay(in: host.bounds, to: rep)
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        try png.write(to: try XCTUnwrap(folder).appendingPathComponent(name + ".png"))
        withExtendedLifetime(window) {}
    }
}
