import AppKit
import SwiftUI
import XCTest
import FerbKit
@testable import FERBNotch
@testable import NotchCore

/// A request in parts as the owner found it on 2026-12-05 (its shape with invented words): FERB's acknowledgement gone
/// once the parts came ("where did the ack res go??? it just vanished right after this plan came - IT SHOULDNT"), no
/// live picture on a working part ("didnt i had a per row live preview for tasks in multi step things???"), no line
/// between the parts ("i liked hte line separtation between rows for multi step"); then the redesign's ticks and inset
/// lines in their place ("these ticks and lines are not good. trace back the original we had before redesign"): the
/// parts as the card drew them before the redesign (d9a2103d), each its grey name over what it says, no mark, a line
/// across the card above each, the small amber-ringed picture at a working part's right. Drawn at work, with a
/// stand-in frame in each working part's picture, ended, a part that couldn't and a part that asks. The real views over
/// the real model with invented data, drawn off screen into the folder FERB_REDESIGN_SHOTS names. Nothing is compared
/// here: the Mac keeps no pixel goldens.
@MainActor
final class RequestPartsShotsTests: XCTestCase {
    private var folder: URL?

    override func setUp() async throws {
        guard let dir = ProcessInfo.processInfo.environment["FERB_REDESIGN_SHOTS"], !dir.isEmpty else {
            throw XCTSkip("FERB_REDESIGN_SHOTS")
        }
        folder = URL(fileURLWithPath: dir)
        try FileManager.default.createDirectory(at: URL(fileURLWithPath: dir), withIntermediateDirectories: true)
    }

    static let ask = """
        do a mac storage audit, take my last played song and make a lyrics doc of it, is the new library fine that \
        harsh, check my course dashboard for due work and set reminders
        """
    static let ack = """
        Auditing your Mac storage, checking your music and the course dashboard, researching the library fine, and \
        preparing the lyrics document and reminders.
        """
    static let stated = ["Here's the plan; I'm starting now. Reply to change anything:", "- Audit the Mac's storage",
                         "- Find the last played song and write its lyrics into a document",
                         "- Research the library's new fine", "- Read the course dashboard for this week's due work",
                         "- Set a reminder for each due date"]
    static let parts: [(label: String, state: String, text: String)] = [
        ("Mac storage audit", "working", "Your Mac has 212 GB free; the largest folder is Movies (88 GB)."),
        ("Lyrics document", "working", "The lyrics are in “Lyrics.pages” on your Desktop."),
        ("Library fine research", "working", "The new fine is 50 cents a day, capped at $10 a book."),
        ("Weekly due work", "working", "Two items are due this week: Quiz 4 on Thursday and Essay 2 on Sunday."),
        ("Due-date reminders", "waiting", "Two reminders are set: Thursday 9 am and Sunday 9 am.")]

    private func model(_ name: String, rpc: any DaemonRPCTransport = ScriptedRPC()) -> NotchModel {
        let model = NotchModel(rpc: rpc, preferences: scratchDefaults("ferb-request-parts-\(name)"))
        model.onPresentationChange = { _ in }
        model.onBackgroundChange = { _ in }
        model.isNotchDocked = true
        model.hasHardwareNotch = true
        model.handleWidth = 185
        model.cutoutHeight = 32
        model.availableSurfaceSize = CGSize(width: 1400, height: 1400)
        model.preferredTranscriptHeight = 620
        return model
    }

    @discardableResult
    /// `states`: a part's own state in place of the case's (by index), with `texts` its words.
    private func request(_ archive: inout ConversationArchive, ended: Bool, states: [Int: String] = [:],
                         texts: [Int: String] = [:]) -> UUID {
        let id = UUID()
        archive.begin(id: id, request: Self.ask, sources: [], date: Date().addingTimeInterval(-3 * 60))
        archive.bind(id: id, taskID: "T9")
        func state(_ index: Int) -> String { states[index] ?? (ended ? "done" : Self.parts[index].state) }
        let card: [String: Any] = [
            "request_id": "r-T9", "done": Self.parts.indices.filter { state($0) == "done" }.count, "total": Self.parts.count,
            "rows": Self.parts.enumerated().map { index, part -> [String: Any] in
                var row: [String: Any] = ["part": "p\(index)", "label": part.label, "state": state(index),
                                          "step": "s\(index)", "step_task_id": "T9.s\(index)",
                                          "seq": "2026-12-05T18:0\(index):00.000000Z"]
                if ended { row["text"] = part.text }
                if let text = texts[index] { row["text"] = text }
                return row
            },
            "steps": Dictionary(uniqueKeysWithValues: Self.parts.indices.map { index -> (String, [String: Any]) in
                let status = ["working": "running", "asks": "needs_you"][state(index)] ?? state(index)
                var step: [String: Any] = ["status": status, "seq": "2026-12-05T18:0\(index):00.000000Z"]
                if !ended, index == 4 { step["waits_on"] = ["s3"] }
                return ("s\(index)", step)
            }),
            "line": ended ? "\(Self.parts.count) of \(Self.parts.count) done" : NSNull(),
            "plan": (0..<Self.parts.count).map { ["id": "s\($0)", "label": Self.parts[$0].label, "step_task_id": "T9.s\($0)"] }]
        archive.showPlan(id: id, text: Self.ack, details: ["task_id": "T9", "name": "Mac, song, library and course",
                                                           "plan_line": Self.ack, "lines": Self.stated, "card": card])
        if ended { archive.finish(id: id, answer: "", status: "done", artifacts: []) }
        if let index = archive.turns.firstIndex(where: { $0.id == id }) {
            archive.turns[index].cards = ["librarynews.example", "course.example", "lyrics.example"]
                .compactMap { ResultCard(["type": "link", "host": $0]) }
        }
        return id
    }

    /// A stand-in daemon with an invented frame for each of the first four parts' steps.
    static func framesRPC() -> StepFramesRPC {
        let rpc = StepFramesRPC()
        let tints: [NSColor] = [.systemBlue, .systemGreen, .systemOrange, .systemPink]
        for index in 0..<4 { rpc.frames["T9.s\(index)"] = TaskCirclesShotsTests.inventedFrame(tint: tints[index]) }
        return rpc
    }

    /// Each working part's picture given its stand-in frame, as the live loop would have by now (off screen nobody can
    /// see it, APP-407, so none is asked for).
    static func showFrames(_ model: NotchModel) {
        guard let rpc = model.rpc as? StepFramesRPC else { return }
        for index in 0..<4 {
            if let data = Data(base64Encoded: rpc.frames["T9.s\(index)"] ?? "") {
                model.preview(task: "T9", worker: "T9.s\(index)").image = NSImage(data: data)
            }
        }
    }

    // decision: APP-718, APP-1224, APP-1225, APP-1228
    func testARequestInPartsAtWorkAndEnded() throws {
        let working = model("working", rpc: Self.framesRPC())
        var archive = ConversationArchive()
        request(&archive, ended: false)
        working.savedConversation = archive
        working.runningTasks["T9"] = "Mac, song, library and course"
        working.liveSites["T9"] = ["librarynews.example", "course.example"]
        working.stepLive["T9.s0"] = LiveProgress(text: "Waiting for `du -x -d 1 ~` to finish", startedAt: Date())
        working.stepLive["T9.s1"] = LiveProgress(text: "Opening the music app", startedAt: Date())
        working.stepLive["T9.s2"] = LiveProgress(text: "Opening www.librarynews.example", startedAt: Date())
        working.stepLive["T9.s3"] = LiveProgress(text: "Reading www.course.example", startedAt: Date())
        // on screen in the open chat its parts' pictures stand for the task (APP-891): off screen nothing is, so say so
        working.rowPreview(UUID(), task: "T9", onScreen: true)
        try open(working, "parts-at-work-acknowledgement-pictures-lines") { Self.showFrames(working) }

        let ended = model("ended")
        var done = ConversationArchive()
        let id = request(&done, ended: true)
        ended.savedConversation = done
        // the foot's "5 steps" as the owner opened it (before: its list said "Not finished" for every part; now gone)
        ended.toggleExpanded(ExpansionState.key(turn: id, item: "checklist"), target: TranscriptTarget.answer(turn: id))
        try open(ended, "parts-ended-acknowledgement-lines")
    }

    /// The colours the card had before the redesign (the owner, 2026-12-05: "those red or other color indicators as in
    /// our original??? i liked that"): red once a part couldn't be done, its words in red; amber while a part asks him,
    /// what it asks in amber.
    // decision: APP-718, APP-1188, APP-1224, APP-1225
    func testAPartThatCouldntAndAPartThatAsks() throws {
        let failed = model("failed", rpc: Self.framesRPC())
        var couldnt = ConversationArchive()
        request(&couldnt, ended: false, states: [0: "done", 2: "failed"],
                texts: [0: "Your Mac has 212 GB free; the largest folder is Movies (88 GB).",
                        2: "The library’s news page didn’t load, so nothing was read."])
        failed.savedConversation = couldnt
        failed.runningTasks["T9"] = "Mac, song, library and course"
        failed.stepLive["T9.s1"] = LiveProgress(text: "Opening the music app", startedAt: Date())
        failed.stepLive["T9.s3"] = LiveProgress(text: "Reading www.course.example", startedAt: Date())
        failed.rowPreview(UUID(), task: "T9", onScreen: true)
        try open(failed, "parts-a-part-couldnt") { Self.showFrames(failed) }

        let asks = model("asks", rpc: Self.framesRPC())
        var asking = ConversationArchive()
        request(&asking, ended: false, states: [0: "done", 1: "asks"],
                texts: [0: "Your Mac has 212 GB free; the largest folder is Movies (88 GB)."])
        asks.savedConversation = asking
        asks.runningTasks["T9"] = "Mac, song, library and course"
        asks.stepLive["T9.s2"] = LiveProgress(text: "Opening www.librarynews.example", startedAt: Date())
        asks.stepLive["T9.s3"] = LiveProgress(text: "Reading www.course.example", startedAt: Date())
        asks.rowPreview(UUID(), task: "T9", onScreen: true)
        asks.receiveBusEvent(["topic": "approval.requested", "data": [
            "approval_id": "q-song", "kind": "owner_question", "capability": "owner.ask", "from_task": true,
            "task_id": "T9", "source_task_id": "T9.s1", "title": "Your task has a question",
            "reason": "Which song: the last one played, or the one before it?", "options": ["The last one", "The one before"]]])
        try open(asks, "parts-a-part-asks") { Self.showFrames(asks) }
    }

    // MARK: Drawing

    private func open(_ model: NotchModel, _ name: String, shown: () -> Void = {}) throws {
        model.expand()
        let presentation = NotchPresentation()
        let size = CGSize(width: model.bodyWidth, height: model.cutoutHeight + model.bodyHeight)
        let canvas = CGSize(width: size.width + 16, height: size.height + 12)
        presentation.backdrop.frame = CGRect(origin: .zero, size: canvas)
        let root = NotchView(model: model, presentation: presentation).environment(\.colorScheme, .dark)
            .background(Color.black)
        let host = NSHostingView(rootView: root)
        host.appearance = NSAppearance(named: .darkAqua)
        host.sizingOptions = []
        host.frame = CGRect(origin: .zero, size: canvas)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = .black
        window.contentView = host
        presentation.present(size: size, expanded: true, animate: false) {}
        for step in 0..<12 {
            if step == 6 { shown() }
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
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

/// A stand-in daemon whose `tasks.preview` answers each step's own invented frame (by `worker`), else the task's.
final class StepFramesRPC: DaemonRPCTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var _frames: [String: String] = [:]
    var frames: [String: String] {
        get { lock.lock(); defer { lock.unlock() }; return _frames }
        set { lock.lock(); _frames = newValue; lock.unlock() }
    }

    func call(_ method: String, params: [String: Any]) async throws -> [String: Any] {
        guard method == "tasks.preview" else { return [:] }
        let key = params["worker"] as? String ?? params["task_id"] as? String ?? ""
        guard let frame = frames[key] else { return ["state": "none"] }
        return ["image": frame, "seq": 1, "state": "working", "fresh": true, "age_ms": 0]
    }

    func stream(_ method: String, params: [String: Any]) -> AsyncThrowingStream<[String: Any], Error> {
        AsyncThrowingStream { _ in }
    }
}
