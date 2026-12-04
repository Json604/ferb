import AppKit
import SwiftUI
import XCTest
import FerbKit
@testable import FERBNotch
@testable import NotchCore

/// The request card, its parts, the sites at its foot, the work row and its panels, the Tasks page and memory in the
/// chat as FERB.app draws them (APP-1192), for the owner to compare with the lab's pictures (re.request, re.sites,
/// re.notch.parts, re.notch.partlines, re.notch.slip, re.notch.watch, notch.progress.tasks, re.memory.*). The real views
/// over the real model with invented data, drawn off screen into the folder FERB_REDESIGN_SHOTS names. Nothing is
/// compared here: the Mac keeps no pixel goldens.
@MainActor
final class RequestLabShotsTests: XCTestCase {
    private var folder: URL?

    override func setUp() async throws {
        guard let dir = ProcessInfo.processInfo.environment["FERB_REDESIGN_SHOTS"], !dir.isEmpty else {
            throw XCTSkip("FERB_REDESIGN_SHOTS")
        }
        folder = URL(fileURLWithPath: dir)
        try FileManager.default.createDirectory(at: URL(fileURLWithPath: dir), withIntermediateDirectories: true)
    }

    static let table = "Find a table for four on Thursday at 8, near the office, and book it."
    static let week = "Get the week ready: Monday’s brief, pay the electricity bill, move the supplier call to Tuesday, and tell Sam about the venue."
    static let places = ["tablemap.example", "cityeats.example", "reviews.example", "lanternkitchen.example"]
    static let weekSites = ["northgrid.example", "lanternkitchen.example"]
    static let tableSteps = ["Find places near the office", "Compare three places near the office", "Check Thursday at 8", "Book it"]

    private func model(_ name: String) -> NotchModel {
        let model = NotchModel(rpc: ScriptedRPC(), preferences: scratchDefaults("ferb-request-\(name)"))
        model.onPresentationChange = { _ in }
        model.onBackgroundChange = { _ in }
        model.isNotchDocked = true
        model.hasHardwareNotch = true
        model.handleWidth = 185
        model.cutoutHeight = 32
        model.availableSurfaceSize = CGSize(width: 1400, height: 900)
        return model
    }

    private func links(_ hosts: [String]) -> [ResultCard] { hosts.compactMap { ResultCard(["type": "link", "host": $0]) } }

    /// A request FERB went and did: its single ask's checklist or its parts' card.
    @discardableResult
    private func task(_ archive: inout ConversationArchive, _ asked: String, task: String, name: String,
                      checklist: [String]? = nil, states: [String: [String: Any]] = [:],
                      parts: [(String, String, String?)]? = nil, partSteps: [String: [String: Any]] = [:],
                      plan: Int = 0, finished: Bool = false, headline: String? = nil, minutes: Double = 2) -> UUID {
        let id = UUID()
        archive.begin(id: id, request: asked, sources: [], date: Date().addingTimeInterval(-minutes * 60))
        archive.bind(id: id, taskID: task)
        var details: [String: Any] = ["task_id": task, "name": name, "plan_line": "I’ll do this in a few steps.",
                                      "lines": [String]()]
        if let checklist {
            details["checklist"] = [
                "steps": checklist.enumerated().map { ["id": "s\($0.offset)", "label": $0.element,
                                                       "step_task_id": task + ".s\($0.offset)"] },
                "states": states.mapValues { var state = $0; state["seq"] = "2026-12-03T09:41:00.000000Z"; return state }]
        }
        if let parts {
            var card: [String: Any] = [
                "request_id": "r-" + task, "done": parts.filter { $0.1 == "done" }.count, "total": parts.count,
                "rows": parts.enumerated().map { index, part -> [String: Any] in
                    var row: [String: Any] = ["part": "p\(index)", "label": part.0, "state": part.1,
                                              "step": "s\(index)", "step_task_id": task + ".s\(index)",
                                              "seq": "2026-12-03T09:41:0\(index).000000Z"]
                    if let text = part.2 { row["text"] = text }
                    return row
                },
                "steps": Dictionary(uniqueKeysWithValues: parts.enumerated().map { index, part in
                    var state: [String: Any] = partSteps["s\(index)"] ?? [
                        "status": part.1 == "working" ? "running" : (part.1 == "waiting" ? "waiting" : part.1)]
                    state["seq"] = "2026-12-03T09:41:0\(index).000000Z"
                    return ("s\(index)", state)
                }),
                "plan": (0..<max(plan, 0)).map { ["id": "s\($0)", "label": "Step \($0 + 1)", "step_task_id": task + ".s\($0)"] }]
            if finished { card["line"] = "\(parts.count) of \(parts.count) done" }
            if let headline { card["headline"] = headline }
            details["card"] = card
        }
        archive.showPlan(id: id, text: "I’ll do this in a few steps.", details: details)
        return id
    }

    private func setCards(_ archive: inout ConversationArchive, _ id: UUID, _ cards: [ResultCard]) {
        guard let index = archive.turns.firstIndex(where: { $0.id == id }) else { return }
        archive.turns[index].cards = cards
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

    private func piece<V: View>(_ view: V, _ name: String, width: CGFloat = ChatSide.width) throws {
        try draw(view.frame(width: width).padding(Metric.chatSide), size: nil, name: name) {}
    }

    private func draw<V: View>(_ view: V, size: CGSize?, name: String, prepare: () -> Void) throws {
        let root = view.environment(\.colorScheme, .dark).background(Color.black)
        let host = NSHostingView(rootView: root)
        host.appearance = NSAppearance(named: .darkAqua)
        if size != nil { host.sizingOptions = [] }
        host.frame = CGRect(origin: .zero, size: size ?? host.fittingSize)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = .black
        window.contentView = host
        prepare()
        for _ in 0..<6 {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.04))
        }
        if size == nil { host.frame = CGRect(origin: .zero, size: host.fittingSize) }
        host.layoutSubtreeIfNeeded()
        guard host.bounds.width > 1, host.bounds.height > 1 else { return XCTFail("\(name) drew nothing") }
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds), name)
        host.cacheDisplay(in: host.bounds, to: rep)
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        try png.write(to: try XCTUnwrap(folder).appendingPathComponent(name + ".png"))
        withExtendedLifetime(window) {}
    }

    // MARK: One request, its sites

    func testOneRequestAndItsSites() throws {
        let working = model("working")
        var archive = ConversationArchive()
        task(&archive, Self.table, task: "T1", name: "A table for Thursday", checklist: Self.tableSteps,
             states: ["s0": ["status": "done"], "s1": ["status": "running"]])
        working.savedConversation = archive
        working.runningTasks["T1"] = "A table for Thursday"
        working.stepLive["T1.s1"] = LiveProgress(text: "Comparing three places near the office", startedAt: Date())
        working.liveSites["T1"] = Array(Self.places.prefix(3))
        try open(working, "re.request--working")
        try open(working, "re.sites--while-working")

        let asks = model("asks")
        var waiting = ConversationArchive()
        task(&waiting, Self.table, task: "T1", name: "A table for Thursday", checklist: Self.tableSteps,
             states: ["s0": ["status": "done"], "s1": ["status": "done"], "s2": ["status": "needs_you"]])
        asks.savedConversation = waiting
        asks.runningTasks["T1"] = "A table for Thursday"
        asks.liveSites["T1"] = Self.places
        asks.receiveBusEvent(["topic": "approval.requested", "data": [
            "approval_id": "q-hold", "kind": "owner_question", "capability": "owner.ask", "from_task": true,
            "task_id": "T1", "title": "Your task has a question", "reason": "Lantern Kitchen has 8:30, not 8.",
            "why": "The 8:00 tables are taken.", "options": ["Hold it", "Find another place"]]])
        try open(asks, "re.request--needs-you")

        let done = model("done")
        var finished = ConversationArchive()
        let turn = task(&finished, Self.table, task: "T1", name: "A table for Thursday", checklist: Self.tableSteps)
        finished.finish(id: turn, answer: "Booked: Lantern Kitchen, Thursday at 8:00 PM, a table for four under your name.",
                        status: "done", artifacts: [])
        setCards(&finished, turn, links(Self.places))
        done.savedConversation = finished
        try open(done, "re.request--done")
        try open(done, "re.sites--at-the-foot-of-a-result")
    }

    // MARK: One site; memory kept as a mark on his words (RQ-G3, RQ-G24)

    func testOneSiteAndMemoryKept() throws {
        let one = model("one-site")
        var site = ConversationArchive()
        let turn = task(&site, "When does Lantern Kitchen open on Sunday?", task: "T9", name: "Lantern Kitchen on Sunday",
                        checklist: ["Look it up"])
        site.finish(id: turn, answer: "Lantern Kitchen opens at noon on Sunday and takes bookings until 9:30 PM.",
                    status: "done", artifacts: [])
        setCards(&site, turn, [ResultCard(["type": "link", "host": "lanternkitchen.example",
                                           "title": "Lantern Kitchen · Opening hours"])!])
        one.savedConversation = site
        try open(one, "re.sites--one-site")

        for (name, before, kept, text, state) in [
            ("marked", "Good, but ", "keep morning briefs short, with decisions first.",
             "keep morning briefs short, with decisions first.", "saved"),
            ("in-ferb’s-words", "That was too long. ", "Three lines at most, and start with what I have to decide.",
             "briefs short, decisions first", "saved"),
            ("undone", "Good, but ", "keep morning briefs short, with decisions first.",
             "keep morning briefs short, with decisions first.", "retracted")] {
            let shown = model("kept-" + name)
            var chat = ConversationArchive()
            let id = UUID()
            chat.begin(id: id, request: before + kept, sources: [], date: Date().addingTimeInterval(-60))
            chat.finish(id: id, answer: "Will do.", status: "done", artifacts: [])
            setCards(&chat, id, [ResultCard(["type": "note", "item_id": "m-1", "text": text, "state": state,
                                             "kept": kept])!])
            shown.savedConversation = chat
            try open(shown, "re.memory.kept--" + name)
        }
    }

    // MARK: A request in parts

    func testARequestInParts() throws {
        let parts: [(String, String, String?)] = [
            ("Monday’s brief", "done", "Ready: three decisions, nothing else needs you"),
            ("The electricity bill", "working", nil), ("The supplier call", "working", nil),
            ("Sam, about the venue", "waiting", nil)]
        let working = model("parts-working")
        var archive = ConversationArchive()
        task(&archive, Self.week, task: "T2", name: "Get the week ready", parts: parts)
        working.savedConversation = archive
        working.runningTasks["T2"] = "Get the week ready"
        working.liveSites["T2"] = Self.weekSites
        working.stepLive["T2.s1"] = LiveProgress(text: "Opening Northgrid’s payment page", startedAt: Date())
        working.stepLive["T2.s2"] = LiveProgress(text: "Finding a time Maya can make on Tuesday", startedAt: Date())
        try open(working, "re.notch.parts--working")

        let failed = model("parts-failed")
        var couldnt = ConversationArchive()
        task(&couldnt, Self.week, task: "T2", name: "Get the week ready", parts: [
            ("Monday’s brief", "done", "Ready: three decisions, nothing else needs you"),
            ("The electricity bill", "failed", "Northgrid’s payment page didn’t load, so nothing was paid."),
            ("The supplier call", "working", nil),
            ("Sam, about the venue", "done", "Sent: Lantern Kitchen, Thursday at 8")])
        failed.savedConversation = couldnt
        failed.runningTasks["T2"] = "Get the week ready"
        failed.liveSites["T2"] = Self.weekSites
        failed.stepLive["T2.s2"] = LiveProgress(text: "Finding a time Maya can make on Tuesday", startedAt: Date())
        try open(failed, "re.notch.parts--a-part-couldn’t")

        let done = model("parts-done")
        var ended = ConversationArchive()
        let turn = task(&ended, Self.week, task: "T2", name: "Get the week ready", parts: [
            ("Monday’s brief", "done", "Monday’s brief is ready"),
            ("The electricity bill", "done", "Paid Northgrid $84.20; the receipt is in Mail"),
            ("The supplier call", "done", "Supplier call moved to Tuesday at 11; Maya accepted"),
            ("Sam, about the venue", "done", "Told Sam: Lantern Kitchen, Thursday at 8")], plan: 9, finished: true)
        ended.finish(id: turn, answer: "All four are done.", status: "done", artifacts: [])
        setCards(&ended, turn, links(Self.weekSites))
        done.savedConversation = ended
        try open(done, "re.notch.parts--all-done")

        let many = model("parts-many")
        var lots = ConversationArchive()
        task(&lots, Self.week, task: "T2", name: "Get the week ready", parts: [
            ("the brief", "done", "Ready"), ("the bill", "done", "Paid"), ("the supplier call", "done", "Moved"),
            ("Sam, about the venue", "working", nil), ("The dentist", "working", nil),
            ("The parking permit", "waiting", nil), ("Printer ink", "waiting", nil)])
        many.savedConversation = lots
        many.runningTasks["T2"] = "Get the week ready"
        many.liveSites["T2"] = Self.weekSites + ["dentistry.example"]
        many.stepLive["T2.s3"] = LiveProgress(text: "Writing to Sam", startedAt: Date())
        many.stepLive["T2.s4"] = LiveProgress(text: "Looking for a time after 3 on Wednesday", startedAt: Date())
        try open(many, "re.notch.parts--many-parts")
    }

    // MARK: Every line a part can say, where a request can stand

    func testPartLinesAndStates() throws {
        let paused = model("partlines-paused")
        var archive = ConversationArchive()
        task(&archive, Self.week, task: "T5", name: "Get the week ready", parts: [
            ("Monday’s brief", "updated", "Maya moved the review to 11:30, so it’s first now."),
            ("The electricity bill", "paused", "Paused while you check the amount. Nothing was paid."),
            ("The supplier call", "done", "Moved to Tuesday at 11; Maya accepted"),
            ("Sam, about the venue", "waiting", nil)])
        paused.savedConversation = archive
        paused.runningTasks["T5"] = "Get the week ready"
        paused.pausedTasks = ["T5"]
        paused.liveSites["T5"] = Self.weekSites
        try open(paused, "re.notch.partlines--paused-and-updated")

        let starting = model("partlines-starting")
        var start = ConversationArchive()
        task(&start, Self.week, task: "T6", name: "Get the week ready", parts: [
            ("Monday’s brief", "done", "Ready: three decisions, nothing else needs you"),
            ("The electricity bill", "working", nil), ("The supplier call", "working", nil),
            ("Sam, about the venue", "waiting", nil), ("Remind you to call Maya", "waiting", nil)],
             partSteps: ["s1": ["status": "starting"], "s3": ["status": "waiting", "waits_on": ["s1", "s2"]],
                         "s4": ["status": "waiting", "until": "2026-12-04T09:41:00Z"]])
        starting.savedConversation = start
        starting.runningTasks["T6"] = "Get the week ready"
        starting.stepLive["T6.s2"] = LiveProgress(text: "Finding a time Maya can make on Tuesday", startedAt: Date())
        try open(starting, "re.notch.partlines--starting-and-waiting")

        let ended = model("partlines-ended")
        var end = ConversationArchive()
        let turn = task(&end, Self.week, task: "T7", name: "Get the week ready", parts: [
            ("A table for Thursday", "done", "Booked: The Harbour Room, Thursday at 8:30"),
            ("The electricity bill", "failed", nil),
            ("The receipt to your accountant", "failed", nil),
            ("The supplier call", "stopped", nil)],
             partSteps: ["s2": ["status": "wont_run"]], finished: true)
        end.finish(id: turn, answer: "", status: "done", artifacts: [])
        ended.savedConversation = end
        try open(ended, "re.notch.partlines--ended")

        let pausedOne = model("slip-paused")
        var one = ConversationArchive()
        task(&one, "Pay this month’s electricity bill.", task: "T4", name: "Pay the electricity bill")
        pausedOne.savedConversation = one
        pausedOne.runningTasks["T4"] = "Pay the electricity bill"
        pausedOne.receiveBusEvent(["topic": "task.paused", "data": [
            "task_id": "T4", "why": "Paused while you check the amount: $84.20 this month, $61.30 in October. Nothing was paid."]])
        pausedOne.liveSites["T4"] = ["northgrid.example"]
        try open(pausedOne, "re.notch.slip--paused")

        for (state, status, answer) in [("stopped", "stopped", "Stopped before booking; nothing was held."),
                                        ("not-finished", "interrupted", "FERB quit before it finished. The draft so far is in Notes."),
                                        ("couldn’t", "failed", "The mail account needs to be reconnected before FERB can read the invoices. Nothing was moved.")] {
            let model = model("slip-\(state)")
            var archive = ConversationArchive()
            let turn = task(&archive, Self.table, task: "T3", name: "A table for Thursday")
            archive.finish(id: turn, answer: answer, status: status, artifacts: [])
            model.savedConversation = archive
            try open(model, state == "couldn’t" ? "re.notch.trouble--couldn’t" : "re.notch.slip--\(state)")
        }
    }

    // MARK: The Tasks page, the work row

    func testTasksAndTheWorkRow() throws {
        let empty = model("tasks-empty")
        empty.toggleTasks()
        try open(empty, "notch.progress.tasks--no-tasks-yet")

        let tasks = model("tasks")
        var archive = ConversationArchive()
        task(&archive, "Book the Thursday train", task: "A1", name: "Book the Thursday train")
        task(&archive, "Compare three studio monitors", task: "A2", name: "Compare three studio monitors")
        task(&archive, "Update Maya’s deck", task: "A3", name: "Update Maya’s deck")
        let gaps = task(&archive, "Read my imp mails and write a summary", task: "A4", name: "Read my imp mails and write a summary")
        archive.finish(id: gaps, answer: "The summary is on your Desktop; one review was found, the second needed an account.",
                       status: "done_with_gaps", artifacts: [])
        setCards(&archive, gaps, links(["reviews.example", "accounts.example", "mail.example"]))
        let failed = task(&archive, "Collect this week’s invoices", task: "A5", name: "Collect this week’s invoices")
        archive.finish(id: failed, answer: "the mail account needs to be reconnected.", status: "failed", artifacts: [])
        tasks.savedConversation = archive
        tasks.runningTasks = ["A1": "Book the Thursday train", "A2": "Compare three studio monitors", "A3": "Update Maya’s deck"]
        tasks.taskActivities["A2"] = [TaskActivity(title: "Reading reviews on soundguide.example", symbol: "globe")]
        tasks.receiveBusEvent(["topic": "task.paused", "data": ["task_id": "A3", "why": "you’re using Keynote"]])
        tasks.receiveBusEvent(["topic": "approval.requested", "data": [
            "approval_id": "q-train", "kind": "owner_question", "capability": "owner.ask", "from_task": true,
            "task_id": "A1", "title": "Your task has a question", "reason": "Which train?", "options": ["9:10", "10:40"]]])
        try open(tasks, "re.notch.watch--paused,-and-one-kept-going")
        tasks.toggleTasks()
        try open(tasks, "notch.progress.tasks--tasks")
        if let item = tasks.taskItems.first(where: { $0.id == "A4" }) { tasks.inspectTask(item) }
        try open(tasks, "notch.progress.tasks--preparing-the-record")
    }
}
