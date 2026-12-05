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

    private func model(_ name: String, rpc: ScriptedRPC = ScriptedRPC()) -> NotchModel {
        let model = NotchModel(rpc: rpc, preferences: scratchDefaults("ferb-request-\(name)"))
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
                      plan: Int = 0, finished: Bool = false, headline: String? = nil, minutes: Double = 2,
                      pickingUp: String? = nil) -> UUID {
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
        if let pickingUp { details["picking_up"] = pickingUp }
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

        // re.notch.trouble "Reconnecting": the working slip's line waits for FERB, nothing red (NC-G50)
        let away = model("away")
        away.savedConversation = archive
        away.runningTasks["T1"] = "A table for Thursday"
        away.stepLive["T1.s1"] = LiveProgress(text: "Comparing three places near the office", startedAt: Date())
        away.liveSites["T1"] = Array(Self.places.prefix(3))
        away.watchesConnection = true
        away.daemonLink.succeeded()
        away.daemonLink.failed(unreachable: false)
        try open(away, "re.notch.trouble--reconnecting-while-working")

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

    private func settle(_ seconds: Double = 0.3) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    private func index(_ archive: ConversationArchive, _ id: UUID) -> Int { archive.turns.firstIndex { $0.id == id }! }

    // MARK: The trail, links in an answer (RQ-G4, RQ-G5)

    func testTrailAndLinksInAnAnswer() throws {
        let rpc = ScriptedRPC()
        rpc.replies["tasks.list"] = ["tasks": [["task_id": "T1", "trail_sites": [
            ["site": "tablemap.example", "took": "Found eleven places within ten minutes of the office"],
            ["site": "cityeats.example", "took": "Three had a table for four at 8"],
            ["site": "reviews.example", "took": "Lantern Kitchen was rated best for groups"],
            ["site": "lanternkitchen.example", "title": "Book a table · Lantern Kitchen", "took": "Booked here, under your name",
             "chosen": true, "steps": [
                ["title": "Opened a page", "state": "done", "line": "Book a table · Lantern Kitchen"],
                ["title": "Filled in a form", "state": "done"],
                ["title": "Submitted it", "state": "done", "line": "You approved this", "approved": true],
                ["title": "Read the page", "state": "done"]]]]]]]
        let trail = model("trail", rpc: rpc)
        var archive = ConversationArchive()
        let turn = task(&archive, Self.table, task: "T1", name: "A table for Thursday", checklist: Self.tableSteps)
        archive.finish(id: turn, answer: "Booked: Lantern Kitchen, Thursday at 8:00 PM, a table for four under your name.",
                       status: "done", artifacts: [])
        setCards(&archive, turn, links(Self.places))
        trail.savedConversation = archive
        trail.toggleTrail(archive.turns[index(archive, turn)])
        settle()
        try open(trail, "re.sites--the-trail,-opened")
        try open(trail, "re.thing.trail--opened")
        // RS-G46: one site opened to the steps FERB's record of its calls there gives
        trail.toggleExpanded(ExpansionState.key(turn: turn, item: "trail-site-lanternkitchen.example"), target: "")
        settle()
        try open(trail, "re.thing.trail--one-site-opened")

        // RS-G47: a failed request's trail ends on the call that failed, in the site's own words, opened by itself
        let stoppedRPC = ScriptedRPC()
        stoppedRPC.replies["tasks.list"] = ["tasks": [["task_id": "T4", "trail_sites": [
            ["site": "tablemap.example", "took": "Lantern Kitchen was closest, six minutes’ walk"],
            ["site": "lanternkitchen.example", "title": "Book a table · Lantern Kitchen", "steps": [
                ["title": "Opened a page", "state": "done", "line": "Book a table · Lantern Kitchen"],
                ["title": "Filled in a form", "state": "done"],
                ["title": "Read the page", "state": "failed", "line": "No tables available at this time. Try 9:15 PM."]]]]]]]
        let stopped = model("stopped", rpc: stoppedRPC)
        var failed = ConversationArchive()
        let lost = task(&failed, "Book Lantern Kitchen for Thursday at 8.", task: "T4", name: "A table for Thursday",
                        checklist: ["Find the place", "Book the table"])
        failed.finish(id: lost, answer: "Lantern Kitchen is full at 8 on Thursday. It has a table at 9:15, or at 8 on Friday.",
                      status: "failed", artifacts: [])
        stopped.savedConversation = failed
        stopped.toggleTrail(failed.turns[index(failed, lost)])
        settle()
        try open(stopped, "re.thing.trail--where-it-stopped")

        // re.thing.trail "Many sites": the first five, then "4 more sites"
        let manyRPC = ScriptedRPC()
        manyRPC.replies["tasks.list"] = ["tasks": [["task_id": "T5", "trail_sites": [
            ["site": "arcdesk.example", "took": "Price, height range, two motors, 10-year cover", "chosen": true],
            ["site": "risertwo.example", "took": "Price, height range, one motor, 5-year cover"],
            ["site": "oakline.example", "took": "Price, height range, two motors, 15-year cover"],
            ["site": "reviews.example", "took": "Noise: the Riser Two hums at full height"],
            ["site": "deskforum.example", "took": "Owners of the Arc Desk report no wobble at standing height"],
            ["site": "shopcompare.example"], ["site": "maps.example"], ["site": "videos.example"],
            ["site": "officelife.example"]]]]]
        let many = model("many", rpc: manyRPC)
        var desks = ConversationArchive()
        let compared = task(&desks, "Compare three standing desks under $650 for me.", task: "T5",
                            name: "Three standing desks", checklist: ["Find desks", "Compare them"])
        desks.finish(id: compared, answer: "Arc Desk is the pick of the three.", status: "done", artifacts: [])
        many.savedConversation = desks
        many.toggleTrail(desks.turns[index(desks, compared)])
        settle()
        try open(many, "re.thing.trail--many-sites")

        let answer = model("in-an-answer")
        var asked = ConversationArchive()
        let found = task(&asked, Self.table, task: "T3", name: "A table for Thursday", checklist: ["Look for a table"])
        asked.finish(id: found, answer: "Three places had a table. I booked Lantern Kitchen; the other two are here if you’d rather.\n\n- https://harbourroom.example/book\n- https://oldmill.example/tables",
                     status: "done", artifacts: [])
        setCards(&asked, found, [ResultCard(["type": "link", "host": "harbourroom.example", "title": "The Harbour Room"])!,
                                 ResultCard(["type": "link", "host": "oldmill.example", "title": "Old Mill"])!])
        answer.savedConversation = asked
        try open(answer, "re.sites--in-an-answer")
    }

    // MARK: Changing it, stopping it, picking it up (RQ-G13, RQ-G14, RQ-G23)

    func testSteerStopAndPickingUp() throws {
        let steered = model("steer")
        var archive = ConversationArchive()
        task(&archive, Self.week, task: "T2", name: "Get the week ready", parts: [
            ("Monday’s brief", "done", "Ready: three decisions, nothing else needs you"),
            ("The electricity bill", "working", nil), ("The supplier call", "working", nil),
            ("Sam, about the venue", "waiting", nil)], minutes: 3)
        let change = UUID()
        archive.begin(id: change, request: "Make the supplier call Wednesday, not Tuesday.", sources: [],
                      date: Date().addingTimeInterval(-30))
        archive.turns[index(archive, change)].requestID = "r-steer"
        XCTAssertTrue(archive.steer(taskID: "T2", requestID: "r-steer", said: nil))
        steered.savedConversation = archive
        steered.runningTasks["T2"] = "Get the week ready"
        steered.liveSites["T2"] = ["northgrid.example"]
        steered.stepLive["T2.s1"] = LiveProgress(text: "Opening Northgrid’s payment page", startedAt: Date())
        steered.stepLive["T2.s2"] = LiveProgress(text: "Finding a time on Wednesday instead", startedAt: Date())
        try open(steered, "re.notch.steer--taken-in")

        let stopped = model("stopped")
        var halted = ConversationArchive()
        let week = task(&halted, Self.week, task: "T2", name: "Get the week ready", parts: [
            ("Monday’s brief", "done", "Ready: three decisions, nothing else needs you"),
            ("The electricity bill", "stopped", nil), ("The supplier call", "stopped", nil),
            ("Sam, about the venue", "stopped", nil)], finished: true)
        halted.finish(id: week, answer: "Stopped.", status: "stopped", artifacts: [])
        setCards(&halted, week, links(["northgrid.example"]))
        halted.turns[index(halted, week)].answerEntryID = "e-week"
        stopped.savedConversation = halted
        try open(stopped, "re.notch.stop--stopped")

        let picking = model("picking-up")
        var again = ConversationArchive()
        task(&again, "Carry on with the venue notes.", task: "T5", name: "Venue notes", checklist: ["Read the notes", "Write them up"],
             states: ["s0": ["status": "running"]], pickingUp: "Picking up “Venue notes” from yesterday.")
        picking.savedConversation = again
        picking.runningTasks["T5"] = "Venue notes"
        picking.stepLive["T5.s0"] = LiveProgress(text: "Reading the venue notes", startedAt: Date())
        try open(picking, "re.notch.slip--picking-up")
    }

    // MARK: A long day: every request shown, never folded (the owner, 2026-12-05)

    func testALongDay() throws {
        let day = model("long-day")
        var archive = ConversationArchive()
        // the whole day stays today when the test runs soon after midnight (their order is what counts)
        let sinceMidnight = Date().timeIntervalSince(Calendar.current.startOfDay(for: Date())) / 60
        let scale = min(1, max(sinceMidnight - 0.2, 0.05) / 310)
        let earlier: [(String, String, String)] = [
            ("Morning brief", "What’s on today?", "Three decisions today; the lease by Friday"),
            ("A table for Thursday", Self.table, "Lantern Kitchen, Thursday at 8, a table for four"),
            ("The lease", "Read the lease and tell me what to sign.", "Sign pages 3 and 7 by Friday"),
            ("A reply to Maya", "Reply to Maya that Tuesday works.", "Sent to Maya: Tuesday works"),
            ("Printer ink", "Order printer ink.", "Ordered: two black cartridges, arriving Monday"),
            ("The parking permit", "Renew the parking permit.", "Renewed until next December")]
        for (offset, item) in earlier.enumerated() {
            let id = task(&archive, item.1, task: "E\(offset)", name: item.0, checklist: ["Do it"], minutes: Double(300 - offset * 20) * scale)
            archive.finish(id: id, answer: item.2, status: "done", artifacts: [])
            if offset == 1 { setCards(&archive, id, links(Array(Self.places.prefix(3)))) }
        }
        for (offset, item) in [("Venue notes", "Write up the venue notes.", "The venue notes are in Notes"),
                               ("Sam", "Tell Sam about the venue.", "Sent to Sam: Lantern Kitchen, Thursday at 8"),
                               ("The invoices", "Collect this week’s invoices.", "The mail account needs to be reconnected before FERB can read the invoices. Nothing was moved.")].enumerated() {
            let id = task(&archive, item.1, task: "L\(offset)", name: item.0, checklist: ["Do it"], minutes: Double(40 - offset * 10) * scale)
            archive.finish(id: id, answer: item.2, status: offset == 2 ? "failed" : "done", artifacts: [])
        }
        day.savedConversation = archive
        // tall enough to show the whole day at once
        day.preferredTranscriptHeight = 1600
        day.availableSurfaceSize = CGSize(width: 1400, height: 2200)
        try open(day, "re.notch.finished--a-long-day")
        // a short day: every request in full, whatever follows it (the owner, 2026-12-05, no fold to its outcome)
        let short = model("short-day")
        var three = ConversationArchive()
        three.turns = Array(archive.turns.suffix(4))
        short.savedConversation = three
        try open(short, "re.notch.finished--short-day-in-full")
    }

    // MARK: Memory used (RQ-G25)

    // decision: APP-1218
    func testMemoryUsed() throws {
        let words = "keep morning briefs short, with decisions first"
        for (name, state) in [("used", nil), ("corrected", "corrected"), ("forgotten", "forgotten")] as [(String, String?)] {
            let used = model("used-" + name)
            var chat = ConversationArchive()
            let id = UUID()
            chat.begin(id: id, request: "Morning brief", sources: [], date: Date().addingTimeInterval(-60))
            chat.finish(id: id, answer: "Decide today: sign the lease by 5, and pick Tuesday or Wednesday for the supplier.\n\nNothing else needs you.",
                        status: "done", artifacts: [])
            chat.turns[index(chat, id)].usedMemory = [AnswerMemory(id: "m-1", words: state == "corrected"
                ? "keep morning briefs to three lines, decisions first" : words, state: state)]
            used.savedConversation = chat
            try open(used, "re.memory.used--" + name)
        }
        // ORCH-831: the memories the worker relied on, usually none or one, at most five. One: its line; more: one quiet
        // "Used N memories" line that opens them (the owner, 2026-12-05: never a big list under every answer)
        let his = AnswerMemory(id: "m-1", words: words, origin: "owner_stated")
        let noticed = AnswerMemory(id: "m-4", words: "you take calls at your desk most mornings", origin: "observed")
        let three = [his, AnswerMemory(id: "m-2", words: "Sam handles the venue", origin: "inferred"),
                     AnswerMemory(id: "m-3", words: "the supplier prefers calls before noon", origin: "third_party")]
        for (name, uses, opened) in [("one-his", [his], false), ("one-noticed", [noticed], false), ("three", three, false),
                                     ("three-opened", three, true), ("none", [], false)] as [(String, [AnswerMemory], Bool)] {
            let used = model("used-" + name)
            var chat = ConversationArchive()
            let id = UUID()
            chat.begin(id: id, request: "Morning brief", sources: [], date: Date().addingTimeInterval(-60))
            chat.finish(id: id, answer: "Decide today: sign the lease by 5, and pick Tuesday or Wednesday for the supplier.\n\nNothing else needs you.",
                        status: "done", artifacts: [])
            chat.turns[index(chat, id)].usedMemory = uses.isEmpty ? nil : uses
            used.savedConversation = chat
            if opened { used.expandedText.toggle(ExpansionState.key(turn: id, item: "memory")) }
            try open(used, "memory-line--" + name)
        }
        // a click on the cut words shows them whole
        try piece(UsedMemoryLine(use: his, model: model("used-whole"), whole: true), "memory-line--one-whole")
        let model = model("used-pieces")
        // e1 §8: a memory that isn't his own words is never said back as "you said"
        try piece(UsedMemoryLine(use: AnswerMemory(id: "m-2", words: "the office is on Curtain Road", origin: "inferred"),
                                 model: model), "re.memory.used--not-his-words")
        try piece(UsedMemoryLine(use: AnswerMemory(id: "m-1", words: words), model: model,
                                 editing: "Keep morning briefs short, with decisions first."), "re.memory.used--changing-it")
        try piece(UsedMemoryLine(use: AnswerMemory(id: "m-1", words: words), model: model, forgetting: [
            "“Keep morning briefs short, with decisions first.”", "Its earlier wording, from Tuesday",
            "Where it came from: your message on Tuesday at 8:14 AM"]), "re.memory.used--forgetting")
    }

    // MARK: History's days (NC-G16)

    func testHistoryDays() throws {
        let rpc = ScriptedRPC()
        let calendar = Calendar.current
        let days = (1...3).map { calendar.date(byAdding: .day, value: -$0, to: calendar.startOfDay(for: Date()))! }
        rpc.replies["chat.history.days"] = ["days": days.map { HistoryEntry.day($0) }]
        rpc.replies["tasks.list"] = ["tasks": [
            ["task_id": "H1", "name": "A table for Thursday", "status": "done", "answer": "Booked Lantern Kitchen.",
             "sites": ["tablemap.example", "lanternkitchen.example"]],
            ["task_id": "H2", "name": "The lease", "status": "needs_user", "answer": ""],
            ["task_id": "H3", "name": "A reply to Maya", "status": "done", "answer": "Sent."],
            ["task_id": "H4", "name": "Printer ink", "status": "failed", "answer": "The shop’s checkout didn’t load.",
             "sites": ["inkshop.example"]],
            ["task_id": "H5", "name": "The parking permit", "status": "done", "answer": "Renewed."]], "more": false]
        let history = model("history", rpc: rpc)
        history.chatStore.store = .daemon
        history.historyDays = days
        history.showingHistory = true
        for day in days { history.loadDaySummary(day) }
        settle()
        try open(history, "re.notch.days--history")
        history.showingHistory = false
        history.selectDay(days[0])
        settle()
        try open(history, "re.notch.days--a-day")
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
        // RS-G38: a thing FERB's records tie to one part (`part`, e1 7) shows under that part, the rest after the parts
        let paidPart = model("parts-done-paid")
        var paid = ended
        if let index = paid.turns.firstIndex(where: { $0.id == turn }) {
            paid.turns[index].cards = (paid.turns[index].cards ?? []) + [ResultCard([
                "type": "payment", "part": "p1", "merchant": "Northgrid", "site": "northgrid.example", "amount": "$84.20",
                "line": "Paid Northgrid $84.20"])].compactMap { $0 }
        }
        paidPart.savedConversation = paid
        try open(paidPart, "re.notch.parts--all-done-a-part's-thing")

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
