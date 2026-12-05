import AppKit
import SwiftUI
import XCTest
@testable import FERBNotch
@testable import NotchCore
import FerbKit

/// The window's four places in every state the redesign's lab draws (re.window.today, .request, .history, .week,
/// .memory, window.memory.import, .sidebar, .frame), drawn off screen at the lab's window size (1020 × 760) over the
/// window's ink, from invented records through the real store and the notch's own model. Written only when
/// FERB_REDESIGN_SHOTS names a folder, named as the lab's pictures are; the test itself checks that each draws.
@MainActor
final class WindowPlacesShotsTests: XCTestCase {
    // MARK: The world

    struct World {
        let rpc: ScriptedRPC
        let store: FERBWindowStore
        let notch: NotchModel
        let selection: FERBWindowSelection
    }

    private func at(_ hour: Int, _ minute: Int, daysAgo: Int = 0) -> Date {
        let day = Calendar.current.date(byAdding: .day, value: -daysAgo, to: Date())!
        return Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
    }

    private func iso(_ date: Date) -> String { WindowPlacesPagesTests.iso(date) }

    private func task(_ id: String, _ status: String, _ name: String, goal: String? = nil, answer: String = "",
                      asked: Date, ended: Date? = nil, steps: (Int, Int)? = nil, verdict: String? = nil) -> [String: Any] {
        var row = WindowPlacesPagesTests.task(id, status, name: name, answer: answer, asked: asked, ended: ended,
                                              steps: steps, verdict: verdict)
        if let goal { row["goal"] = goal }
        return row
    }

    /// A row as `tasks.list {cards: true}` sends it (APP-1183): the thing it came to and the sites it used.
    private func tile(_ row: [String: Any], _ thing: [String: Any], _ sites: [String] = []) -> [String: Any] {
        var row = row
        row["thing"] = thing
        row["sites"] = sites
        return row
    }

    /// A page of a site as a picture (the payment question's captured page), drawn once from the kit's stand-in.
    private static let pagePicture: String = {
        let view = NSHostingView(rootView: PageThumb(amount: "$84.20", large: true))
        view.frame = CGRect(origin: .zero, size: view.fittingSize)
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return "" }
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep.representation(using: .png, properties: [:])?.base64EncodedString() ?? ""
    }()

    private func world(_ name: String, tasks: [[String: Any]] = [], more: Bool = false, reminders: [[String: Any]] = [],
                       schedules: [[String: Any]] = [], memory: [[String: Any]] = [], profile: [String: Any] = [:],
                       lines: [[String: Any]] = [], notices: [[String: Any]] = [], review: [String: Any] = [:],
                       importStatus: [String: Any]? = nil, settings: [String: Any] = [:], stopped: Bool = false) async -> World {
        let rpc = ScriptedRPC()
        rpc.replies["tasks.list"] = ["tasks": tasks, "more": more]
        rpc.replies["schedules.list"] = ["schedules": schedules]
        rpc.replies["reminders.list"] = ["pending": reminders]
        rpc.replies["memory.list"] = ["items": memory]
        rpc.replies["memory.profile"] = profile
        rpc.replies["memory.import.lines"] = ["lines": lines]
        rpc.replies["memory.import.status"] = importStatus ?? ["current": NSNull(), "runs": [Any](), "paused": true]
        rpc.replies["notices.list"] = ["notices": notices]
        rpc.replies["memory.review"] = review
        // WN-G9: when he stopped everything and what it stopped (contract/requests/window.md)
        rpc.replies["ping"] = stopped ? ["stopped": true, "stopped_at": iso(at(11, 20)), "stopped_tasks": 2]
            : ["stopped": false]
        rpc.replies["settings.get"] = ["values": settings]
        rpc.replies["notifications.categories"] = ["categories": [String: Bool]()]
        rpc.replies["sense.status"] = ["paused": false, "watchers": [String]()]
        rpc.replies["questions.picture"] = ["image": Self.pagePicture]
        let store = FERBWindowStore(rpc: rpc)
        let notch = NotchModel(rpc: rpc, preferences: scratchDefaults("WindowShots-" + name))
        store.memoryReview = notch.memoryReview                     // one review for the chat and the page, as the app has
        notch.daemonLink.succeeded()
        await store.loadTasks()
        await store.loadStopState()
        await store.loadSchedules()
        await store.loadSettings()
        await store.loadMemory()
        await store.loadNotices()
        await store.memoryReview.load()
        store.answeredAt = [.today: at(11, 20), .week: Date(), .memory: Date()]
        return World(rpc: rpc, store: store, notch: notch, selection: FERBWindowSelection())
    }

    // MARK: Drawing

    /// The window as FERBWindowView lays it out (the real sidebar and its foot), with the page given.
    private struct Shell<Page: View>: View {
        let world: World
        var size = CGSize(width: 1020, height: 760)
        var hovered: FERBSection?
        @ViewBuilder var page: Page
        @State private var confirming = false

        var body: some View {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    Color.clear.frame(height: 52)
                    PlacesList(store: world.store, selection: world.selection, notch: world.notch, hovered: hovered)
                        .padding(.horizontal, Space.m)
                        .padding(.bottom, Space.l)
                    Spacer(minLength: 0)
                    SidebarFoot(notch: world.notch, store: world.store).padding(.horizontal, 18).padding(.bottom, 18)
                }
                .frame(width: 224)
                .frame(maxHeight: .infinity, alignment: .top)
                .modifier(PlaceConfirmDim(shown: confirming))
                page.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .onPreferenceChange(PlaceConfirmingKey.self) { confirming = $0 }
            }
            .frame(width: size.width, height: size.height)
            .font(Ink.body.font)
            .foregroundStyle(Tone.text)
            .background(Tone.ink1)
            .environment(\.colorScheme, .dark)
        }
    }

    private func draw<Page: View>(_ name: String, _ world: World, settle: Double = 0.25, size: CGSize = CGSize(width: 1020, height: 760),
                                  hovered: FERBSection? = nil, @ViewBuilder page: () -> Page) throws {
        // the sidebar's chosen place is the page's own
        let place: FERBSection = name.hasPrefix("re.window.history") ? .history : name.hasPrefix("re.window.week") ? .week
            : name.contains("memory") || name.hasPrefix("re.window.sidebar") ? .memory : .today
        if world.selection.section != place {
            let opened = world.selection.opened
            world.selection.section = place
            world.selection.opened = opened
        }
        let host = NSHostingView(rootView: Shell(world: world, size: size, hovered: hovered, page: page))
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        let until = Date().addingTimeInterval(settle)
        while Date() < until {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.03))
        }
        XCTAssertEqual(host.fittingSize.width, size.width, accuracy: 1, name)
        defer { window.contentView = nil }
        guard let dir = ProcessInfo.processInfo.environment["FERB_REDESIGN_SHOTS"], !dir.isEmpty else { return }
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            .write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
    }

    // MARK: Today

    private static let payment: [String: Any] = [
        "approval_id": "q-pay", "task_id": "t-bill", "kind": "owner_question", "capability": "ferb.confirm",
        "title": "Check before FERB goes on", "summary": "Pay $84.20 to Northgrid Energy?",
        "reason": "Pay $84.20 to Northgrid Energy?",
        "why": "It’s this month’s electricity bill, from Monday’s email. It’s due tomorrow.",
        "detail": "Money leaves your account. Yes covers only this payment.",
        "exact": "$84.20 → northgrid.example · from Everyday card", "options": ["Yes", "No"],
        "labels": ["Pay $84.20", "Don't pay"], "corrects": true, "picture": true,
    ]
    private static let sam: [String: Any] = [
        "approval_id": "q-sam", "task_id": "t-sam", "kind": "owner_question", "capability": "owner.ask",
        "title": "Your task has a question", "from_task": true,
        "reason": "Reply to Sam from your work address or your own?", "options": ["Work address", "My own"],
    ]

    private var cameBack: [[String: Any]] {
        [tile(task("t-lease", "done", "The lease, in short", answer: "A sign outside needs the landlord’s OK", asked: at(10, 1), ended: at(10, 5)),
              ["kind": "document", "type": "PDF"]),
         tile(task("t-report", "done", "The report to Sam", answer: "Sent with a two-line note", asked: at(9, 28), ended: at(9, 31)),
              ["kind": "letter"], ["mail.example"]),
         tile(task("t-table", "done", "A table for Thursday", answer: "Lantern Kitchen · 8:00 PM · four", asked: at(9, 2), ended: at(9, 6)),
              ["kind": "booking", "at": iso(thursday(20, 0))],
              ["tablemap.example", "cityeats.example", "reviews.example", "lanternkitchen.example"]),
         tile(task("t-brief", "done", "Morning brief", answer: "Decide today: sign the lease by 5", asked: at(7, 59), ended: at(8, 0)),
              ["kind": "brief"], ["calendar.example", "mail.example", "weather.example"])]
    }

    /// The coming Thursday at the hour given.
    private func thursday(_ hour: Int, _ minute: Int) -> Date {
        Calendar.current.nextDate(after: Date(), matching: DateComponents(hour: hour, minute: minute, weekday: 5),
                                  matchingPolicy: .nextTime)!
    }

    private func todayWorld(_ name: String, questions: [[String: Any]], running: [(String, String, String, (Int, Int))],
                            came: [[String: Any]], stopped: Bool = false) async -> World {
        let rows = running.map { task($0.0, "running", $0.1, asked: at(10, 41), steps: $0.3) }
            + (questions.contains { $0["task_id"] as? String == "t-bill" } ? [task("t-bill", "needs_user", "Pay the electricity bill", asked: at(10, 12))] : [])
        let world = await self.world(name, tasks: rows + came,
                                     reminders: [["id": "r-maya", "kind": "reminder", "at": iso(at(18, 0)),
                                                  "message": "Remind you to call Maya", "name": "a reminder to call Maya"]],
                                     stopped: stopped)
        world.notch.pendingApprovals = questions.compactMap(DaemonApproval.init)
        // the payment's page, fetched once by the question's id as the notch fetches it
        if let pay = world.notch.pendingApprovals.first(where: { $0.hasPicture }) {
            world.notch.paymentPictures.load(pay)
            let until = Date().addingTimeInterval(3)
            while world.notch.paymentPictures.images[pay.id] == nil && Date() < until {
                try? await Task.sleep(nanoseconds: 20_000_000)
            }
        }
        var titles: [String: String] = [:]
        for (id, title, line, _) in running {
            titles[id] = title
            world.notch.taskActivities[id] = [TaskActivity(title: line)]
        }
        if questions.contains(where: { $0["task_id"] as? String == "t-bill" }) { titles["t-bill"] = "Pay the electricity bill" }
        world.notch.runningTasks = titles
        world.store.placeLamps = questions.isEmpty ? [] : [.today]
        return world
    }

    private func todayFacts(_ world: World, phase: TodayFacts.Phase = .live, stopping: Bool = false) -> TodayFacts {
        var live: [String: (status: String, line: String)] = [:]
        for item in world.notch.taskItems { if let id = item.backendID { live[id] = (item.status, item.currentLine) } }
        var facts = TodayFacts.make(tasks: world.store.tasks, live: live, questions: world.notch.pendingApprovals,
                                    reminders: world.store.reminders, schedules: world.store.schedules,
                                    stopped: world.store.stopped, phase: phase, asOf: at(10, 41), now: at(11, 30))
        facts.stopping = stopping
        return facts
    }

    private func today(_ name: String, _ world: World, phase: TodayFacts.Phase = .live, stopping: Bool = false,
                       file: String? = nil) throws {
        let facts = todayFacts(world, phase: phase, stopping: stopping)
        try draw(file ?? "re.window.today--" + name, world) {
            TodayBoard(facts: facts, store: world.store, selection: world.selection, notch: world.notch)
        }
    }

    private let boiler = ("t-boiler", "Compare three boiler quotes", "Reading the quote on heatright.example", (1, 4))
    private let gift = ("t-gift", "A gift for Maya under $40", "Looking through giftly.example", (0, 3))

    // decision: APP-1161
    func testToday() async throws {
        var world = await todayWorld("busy", questions: [Self.payment, Self.sam], running: [boiler, gift], came: cameBack)
        try today("busy-day", world)
        world = await todayWorld("asks", questions: [Self.payment], running: [], came: [cameBack[3]])
        try today("something-needs-you", world)
        world.notch.sendingAnswers.insert("q-pay")
        world.notch.dockPressed["q-pay"] = 0
        try today("answering-in-place", world)
        world = await todayWorld("answered", questions: [], running: [("t-bill", "Pay the electricity bill", "Paying Northgrid Energy", (1, 2))],
                                 came: [cameBack[3]])
        try today("answered", world)
        let more = [tile(task("t-gift-done", "done", "A gift for Maya", answer: "Three ideas under $40, best first", asked: at(11, 3), ended: at(11, 40)),
                         ["kind": "brief"], ["giftly.example", "makers.example"]),
                    tile(task("t-bill-done", "done", "The electricity bill", answer: "Paid Northgrid Energy $84.20", asked: at(10, 12), ended: at(11, 12)),
                         ["kind": "receipt", "amount": "$84"], ["northgrid.example"])]
        world = await todayWorld("done", questions: [], running: [], came: more + cameBack)
        try today("everything-done", world)
        world = await self.world("quiet", schedules: [["id": "s-brief", "name": "Morning brief", "rule": "every weekday at 8:00",
                                                     "state": "active", "next_run": iso(at(8, 0, daysAgo: -1))]])
        try today("quiet-day", world)
        world = await self.world("loading")
        try today("loading", world, phase: .loading)
        world = await todayWorld("silent", questions: [Self.payment, Self.sam], running: [boiler, gift], came: cameBack)
        world.notch.daemonLink.failed(unreachable: true)
        world.notch.daemonLink.failed(unreachable: true)
        try today("ferb-not-answering", world, phase: .silent)
        world = await todayWorld("stopping", questions: [Self.payment, Self.sam], running: [boiler, gift], came: cameBack)
        try today("stopping-everything", world, stopping: true)
        world = await todayWorld("stopped", questions: [], running: [], came: cameBack, stopped: true)
        world.notch.daemonStopped = true
        try today("ferb-is-stopped", world)
    }

    /// A running task's picture on Today and on its page, with an invented frame (FERB_STILL_SHOTS names the folder).
    /// Settled by awaiting rather than by running the run loop, so the picture's own tasks (its one ask) run meanwhile.
    private func stillShot(_ name: String, _ world: World, @ViewBuilder page: () -> some View) async throws {
        let size = CGSize(width: 1020, height: 760)
        let host = NSHostingView(rootView: Shell(world: world, size: size, page: page))
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        defer { window.contentView = nil }
        for step in 0..<40 {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(30))
            if step == 20, world.notch.taskItems.allSatisfy({ world.notch.preview(for: $0).image == nil }) {
                // a live picture's loop has a frame by now (off screen nobody can see one, APP-407, so it is given)
                let data = Data(base64Encoded: TaskCirclesShotsTests.inventedFrame(tint: .systemBlue))!
                for item in world.notch.taskItems { world.notch.preview(for: item).image = NSImage(data: data) }
            }
        }
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(host.fittingSize.width, size.width, accuracy: 1, name)
        guard let dir = ProcessInfo.processInfo.environment["FERB_STILL_SHOTS"], !dir.isEmpty else { return }
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            .write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
    }

    // decision: APP-406
    func testARunningTasksPictureInTheWindow() async throws {
        let frame = ["image": TaskCirclesShotsTests.inventedFrame(tint: .systemBlue), "seq": 1, "state": "working",
                     "fresh": true, "age_ms": 0] as [String: Any]
        let world = await todayWorld("still", questions: [], running: [boiler], came: [cameBack[3]])
        world.rpc.replies["tasks.preview"] = frame
        let facts = todayFacts(world)
        try await stillShot("still-frame--today-row", world) {
            TodayBoard(facts: facts, store: world.store, selection: world.selection, notch: world.notch)
        }
        let row = tile(task("t-table", "running", "A table for Thursday", goal: tableGoal, asked: at(9, 2), steps: (2, 4)),
                       ["kind": "booking", "at": iso(thursday(20, 0))], ["tablemap.example", "lanternkitchen.example"])
        let page = await self.world("still-request", tasks: [row])
        page.rpc.replies["tasks.preview"] = frame
        page.notch.runningTasks = ["t-table": "A table for Thursday"]
        page.notch.taskActivities["t-table"] = [TaskActivity(title: "Reading reviews of Lantern Kitchen")]
        page.selection.opened = OpenedRequest(taskID: "t-table", from: .today)
        try await stillShot("still-frame--request-page", page) {
            RequestPlacePage(store: page.store, selection: page.selection, opened: OpenedRequest(taskID: "t-table", from: .today),
                             notch: page.notch)
        }
    }

    // MARK: A request opened

    private let tableGoal = "Find a table for four on Thursday at 8, near the office, and book it under my name. I always want a quiet table."

    private let tableSteps: [[String: Any]] = [
        ["id": "look", "label": "Look for places near the office", "kind": "do", "depends_on": [String](), "step_task_id": "t-table.step.look"],
        ["id": "check", "label": "Check who has a table for four at 8", "kind": "do", "depends_on": ["look"], "step_task_id": "t-table.step.check"],
        ["id": "read", "label": "Read reviews of all three", "kind": "do", "depends_on": ["check"], "step_task_id": "t-table.step.read"],
        ["id": "book", "label": "Book the best one", "kind": "do", "depends_on": ["read"], "step_task_id": "t-table.step.book"],
    ]

    private func stepState(_ status: String, _ seq: Int) -> [String: Any] {
        ["status": status, "waits_on": [String](), "attempt": 1, "seq": String(format: "2026-12-03T09:0%d:00.000001+00:00", seq)]
    }

    /// The request's card in today's chat, with its steps as the notch has them.
    private func installSteps(_ world: World, _ states: [String: String], ended: Bool) {
        var checklist = StepChecklist(["steps": tableSteps, "states": states.enumerated().reduce(into: [String: Any]()) {
            $0[$1.element.key] = stepState($1.element.value, $1.offset + 1)
        }], taskID: "t-table")!
        if ended { checklist.end(nil) }
        var turn = ConversationTurn(id: UUID(), createdAt: at(9, 2), request: tableGoal, sources: [])
        turn.backendTaskID = "t-table"
        turn.checklist = checklist
        world.notch.savedConversation.turns.append(turn)
    }

    /// The trail FERB sends with the request read by its id (contract e1 §3, WN-G1), as the lab's
    /// table for Thursday has it in each state.
    private func tableTrail(_ status: String) -> [[String: Any]] {
        var trail: [[String: Any]] = [
            ["title": "Looked for places near the office", "state": "done", "site": "tablemap.example",
             "took": "Eleven places within ten minutes’ walk"],
            ["title": "Checked who had a table for four at 8", "state": "done", "site": "cityeats.example",
             "took": "Three: Lantern Kitchen, The Harbour Room, Old Mill"]]
        switch status {
        case "running":
            trail += [["title": "Reading reviews of all three", "state": "running", "site": "reviews.example", "line": "On Lantern Kitchen now"],
                      ["title": "Book the best one", "state": "waiting"]]
        case "failed":
            trail += [["title": "Read reviews of all three", "state": "done", "site": "reviews.example",
                       "took": "Lantern Kitchen is quietest, and best for groups"],
                      ["title": "Tried to book a quiet table", "state": "failed", "site": "lanternkitchen.example",
                       "line": "The page refused a card from outside the UK"]]
        case "cancelled":
            trail += [["title": "Read reviews of all three", "state": "stopped", "site": "reviews.example"],
                      ["title": "Book the best one", "state": "waiting"]]
        default:
            trail += [["title": "Read reviews of all three", "state": "done", "site": "reviews.example",
                       "took": "Lantern Kitchen is quietest, and best for groups"],
                      ["title": "Booked a quiet table", "state": "done", "site": "lanternkitchen.example",
                       "took": "Confirmation LK-4471, under your name"]]
        }
        return trail
    }

    private func request(_ name: String, status: String, answer: String, verdict: String? = nil, steps: (Int, Int)? = nil,
                         states: [String: String] = [:], sent: Bool = true) async throws {
        var row = tile(task("t-table", status, "A table for Thursday", goal: tableGoal, answer: answer, asked: at(9, 2),
                            ended: status == "running" ? nil : (status == "cancelled" ? at(9, 4) : at(9, 6)), steps: steps, verdict: verdict),
                       ["kind": "booking", "at": iso(thursday(20, 0))], ["tablemap.example", "lanternkitchen.example"])
        if sent {
            // what FERB sends with the request read by its id (contract e1 §3, §7, §8; WN-G1..WN-G7)
            row["asked"] = tableGoal
            row["trail"] = tableTrail(status)
            var cards: [[String: Any]] = [
                ["type": "note", "item_id": "m-quiet", "text": "Always wants a quiet table when booking a restaurant.",
                 "kept": "I always want a quiet table.", "state": "saved"],
                // what it had in hand from memory: a card in `cards` (e1 §8)
                ["type": "used_memory", "items": [
                    ["id": "m-office", "words": "the office is on Curtain Road", "origin": "owner_stated",
                     "kept_at": iso(at(9, 0, daysAgo: 22))],
                    ["id": "m-name", "words": "book things under my name, not FERB’s", "origin": "owner_stated",
                     "kept_at": iso(at(9, 0, daysAgo: 63))]]]]
            if status == "done" {
                // the worker's booking (e1 §10's shape; WN-G5 draws it with the chat's thing)
                cards.append(["type": "booking", "by": "worker", "place": "Lantern Kitchen", "when": iso(thursday(20, 0)),
                              "detail": "A quiet table for four, under your name", "address": "14 Mill Lane"])
            }
            row["cards"] = cards
            if status == "failed" {
                row["fix"] = ["kind": "choose", "label": "Book The Harbour Room",
                              "choices": ["Book The Harbour Room instead", "Give me Lantern Kitchen’s number"],
                              "labels": ["Book The Harbour Room", "Call Lantern Kitchen"]]
            }
            // as the engine sends it since ORCH-829: who stopped it and the fixed why; a request that ended on his No
            // has no `stopped` (and can't be carried on)
            if status == "cancelled" && name != "ended-on-your-no" {
                row["stopped"] = ["by": "you", "why": "stopped by you"]
                row["can_carry_on"] = true
            }
        }
        let world = await self.world("request-" + name, tasks: [row])
        if status == "running" {
            world.notch.runningTasks = ["t-table": "A table for Thursday"]
            world.notch.taskActivities["t-table"] = [TaskActivity(title: "Reading reviews of Lantern Kitchen")]
        }
        if !states.isEmpty { installSteps(world, states, ended: status != "running") }
        world.selection.opened = OpenedRequest(taskID: "t-table", from: .today)
        await world.store.readRequest("t-table")
        try draw("re.window.request--" + name, world) {
            RequestPlacePage(store: world.store, selection: world.selection, opened: OpenedRequest(taskID: "t-table", from: .today),
                             notch: world.notch)
        }
    }

    // decision: APP-1161, APP-1192
    func testARequestOpened() async throws {
        let booked = "Booked **Lantern Kitchen** for Thursday 10 December, 8:00 PM: a quiet table for four, under your name.\n\nConfirmation LK-4471."
        let allDone = ["look": "done", "check": "done", "read": "done", "book": "done"]
        try await request("finished", status: "done", answer: booked, steps: (4, 4))
        try await request("your-verdict-given", status: "done", answer: booked, verdict: "pass", steps: (4, 4))
        try await request("running", status: "running", answer: "", steps: (2, 4))
        try await request("couldn’t", status: "failed",
                          answer: "Couldn’t book Lantern Kitchen: their booking page only takes cards from a UK bank, and your Visa isn’t one.")
        try await request("stopped", status: "cancelled",
                          answer: "FERB had found three places with a table for four at 8. They’re in the trail, so carrying on starts from there.")
        try await request("ended-on-your-no", status: "cancelled", answer: "Nothing was booked: you said no to the deposit.")
        // without FERB's trail: the steps the chat still holds, and a request with none
        try await request("finished-from-the-chat", status: "done", answer: booked, steps: (4, 4), states: allDone, sent: false)
        try await request("one-step", status: "done", answer: booked, sent: false)
    }

    // decision: APP-1190
    /// A request done in parts, read by its id: his own words under You asked, and each part's whole answer under What
    /// came back, never the saved index of first lines.
    func testARequestInPartsShowsEachPartInFull() async throws {
        var row = tile(task("t-parts", "done_unverified", "Lease and the movers", goal: "Compare the two lease drafts the owner may mean and find movers", answer: "Lease: Draft two adds a clause.\nMovers: Two firms are free.\n2 of 2 done\nSites contacted: 3 sites",
                            asked: at(9, 2), ended: at(9, 9)),
                       ["kind": "brief"], ["leases.example", "movers.example", "reviews.example"])
        row["asked"] = "can you compare the two lease drafts and find movers for the 12th??"
        row["parts"] = [
            ["label": "Lease drafts", "state": "done", "verified": true,
             "text": "**Draft two adds a clause on signs outside** and raises the deposit to two months.\n\n- Draft one: one month's deposit, no rule on signs.\n- Draft two: two months' deposit; signs need the landlord's written OK.\n\nEverything else, the rent, the term and the break clause, is the same in both."],
            ["label": "Movers for the 12th", "state": "done", "verified": false, "note": "Carry & Co's price on their site",
             "text": "Two firms are free on the 12th:\n\n1. **Carry & Co**: $480 for a one-bedroom, 4.8 stars from 210 reviews.\n2. **Northside Moving**: $560, 4.6 stars, and they bring boxes."]]
        let world = await self.world("request-parts", tasks: [row])
        world.selection.opened = OpenedRequest(taskID: "t-parts", from: .history)
        await world.store.readRequest("t-parts")       // what the page's own read gives (the drawing holds the main actor)
        try draw("re.window.request--in-parts", world) {
            RequestPlacePage(store: world.store, selection: world.selection, opened: OpenedRequest(taskID: "t-parts", from: .history),
                             notch: world.notch)
        }
        let full = try XCTUnwrap(world.store.opened["t-parts"])
        XCTAssertEqual(full.asked, "can you compare the two lease drafts and find movers for the 12th??")
        XCTAssertEqual(full.parts.map(\.label), ["Lease drafts", "Movers for the 12th"])
        XCTAssertNil(full.parts[0].unconfirmed)
        XCTAssertEqual(full.parts[1].unconfirmed, "Carry & Co's price on their site")
    }

    // MARK: History

    private var earlier: [[String: Any]] {
        [tile(task("h1", "done", "Renew the parking permit", answer: "Paid the council $12.00 for a year", asked: at(18, 12, daysAgo: 1), ended: at(18, 20, daysAgo: 1)),
              ["kind": "receipt", "amount": "$12"], ["council.example"]),
         tile(task("h2", "done", "Ask Sam about the venue", answer: "Sam says the upstairs room is free on Thursday", asked: at(15, 40, daysAgo: 1), ended: at(16, 2, daysAgo: 1)),
              ["kind": "letter"], ["mail.example"]),
         tile(task("h3", "done", "Morning brief", answer: "Three meetings, rain after four", asked: at(7, 59, daysAgo: 1), ended: at(8, 0, daysAgo: 1)),
              ["kind": "brief"], ["calendar.example", "mail.example", "weather.example"]),
         tile(task("h4", "done", "Compare the two lease drafts", answer: "Draft two adds a clause on signs outside", asked: at(15, 30, daysAgo: 2), ended: at(15, 44, daysAgo: 2)),
              ["kind": "document", "type": "PDF"]),
         tile(task("h5", "done", "A plumber for Saturday", answer: "Booked for 9 AM; $70 for the visit", asked: at(10, 50, daysAgo: 2), ended: at(11, 10, daysAgo: 2)),
              ["kind": "booking", "at": iso(at(9, 0, daysAgo: -3))], ["fixitnow.example", "reviews.example"]),
         tile(task("h6", "failed", "Renew the car insurance", answer: "The insurer wanted a code sent to your phone", asked: at(9, 20, daysAgo: 2), ended: at(9, 30, daysAgo: 2)),
              ["kind": "document", "type": "PDF"], ["insureco.example"]),
         tile(task("h7", "done", "Photos from the weekend to Maya", answer: "Sent twelve pictures as one album", asked: at(19, 0, daysAgo: 3), ended: at(19, 5, daysAgo: 3)),
              ["kind": "picture", "path": ""], ["photos.example"]),
         tile(task("h8", "cancelled", "Tidy the Downloads folder", answer: "Forty files had been moved", asked: at(14, 10, daysAgo: 3), ended: at(14, 30, daysAgo: 3)),
              ["kind": "document", "type": "ZIP"])]
    }

    // decision: APP-1161
    func testHistory() async throws {
        var world = await self.world("history", tasks: earlier, more: true)
        try draw("re.window.history--earlier-days", world) { HistoryBoard(store: world.store, selection: world.selection) }
        try draw("re.window.history--showing-older", world) {
            HistoryBoard(store: world.store, selection: world.selection, showingOlder: true)
        }
        world = await self.world("history-loading")
        world.store.answeredAt = [:]
        try draw("re.window.history--loading", world) { HistoryBoard(store: world.store, selection: world.selection) }

        // Search (APP-1182): while FERB looks, then what it found (the best matches, then every request with the words
        // newest first), then nothing found (the lab's Searching, Results, Nothing found)
        let lease = tile(task("h0", "done", "The lease, in short", answer: "A sign outside needs the landlord’s OK",
                              asked: at(9, 40), ended: at(9, 52)), ["kind": "document", "type": "PDF"])
        let brief = tile(task("h9", "done", "Morning brief", answer: "Decide today: sign the lease by 5", asked: at(7, 59), ended: at(8, 0)),
                         ["kind": "brief"], ["calendar.example", "mail.example"])
        let sent = tile(task("h10", "done", "Send the lease to Maya", answer: "Sent the signed copy with a short note",
                             asked: at(10, 0, daysAgo: 9), ended: at(10, 4, daysAgo: 9)), ["kind": "letter"], ["mail.example"])
        let drafts = earlier[3]
        world = await self.world("history-search", tasks: [lease] + earlier)
        world.store.historySearch = "lease"
        world.store.searching = true
        try draw("re.window.history--searching", world) { HistoryBoard(store: world.store, selection: world.selection) }
        world.store.searching = false
        world.rpc.replies["tasks.search"] = ["best": [lease, drafts], "rows": [lease, brief, drafts, sent], "total": 4,
                                             "cursor": 1, "more": false, "stopped": false]
        await world.store.searchHistory("lease")
        XCTAssertEqual(world.store.found?.rows.map(\.id), ["h0", "h9", "h4", "h10"])
        try draw("re.window.history--results", world) { HistoryBoard(store: world.store, selection: world.selection) }
        world.rpc.replies["tasks.search"] = ["best": [Any](), "rows": [Any](), "total": 0, "cursor": NSNull(), "more": false,
                                             "stopped": false]
        world.store.historySearch = "passport"
        await world.store.searchHistory("passport")
        try draw("re.window.history--nothing-found", world) { HistoryBoard(store: world.store, selection: world.selection) }
    }

    // MARK: Week ahead

    private func week(failing: Bool = false, briefPaused: Bool = false) -> (reminders: [[String: Any]], schedules: [[String: Any]]) {
        let now = Date()
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: now)!
        func on(_ day: Date, _ hour: Int, _ minute: Int) -> Date {
            Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
        }
        let later = Calendar.current.date(byAdding: .day, value: 5, to: now)!
        let rent = Calendar.current.date(byAdding: .day, value: 28, to: now)!
        let sunday = Calendar.current.nextDate(after: now, matching: DateComponents(hour: 9, weekday: 1), matchingPolicy: .nextTime)!
        let reminders: [[String: Any]] = [
            ["id": "pasta", "kind": "timer", "at": iso(now.addingTimeInterval(402)), "started": iso(now.addingTimeInterval(-318)),
             "message": "Pasta", "name": "Pasta"],
            ["id": "maya", "kind": "reminder", "at": iso(max(now.addingTimeInterval(600), on(now, 18, 0))),
             "message": "Remind you to call Maya", "name": "Remind you to call Maya"],
            ["id": "lease", "kind": "reminder", "at": iso(on(later, 16, 0)), "message": "Remind you to sign the lease, the day before it’s due",
             "name": "Remind you to sign the lease"],
            ["id": "rent", "kind": "reminder", "at": iso(on(rent, 9, 0)), "message": "Pay the rent", "name": "Pay the rent",
             "repeats": "on the 1st of each month"],
        ]
        var flight: [String: Any] = ["id": "flight", "name": "Check the Lisbon flight price", "rule": "every day at 7:30",
                                     "request": "Check the Lisbon flight price and tell me if it drops under €180.",
                                     "state": "active", "next_run": iso(on(tomorrow, 7, 30)),
                                     "until": iso(Calendar.current.date(byAdding: .day, value: 8, to: now)!)]
        if failing {
            flight["failures"] = 2
            flight["last_result"] = ["at": iso(on(now, 7, 30)), "status": "failed",
                                     "answer": "The airline’s site asks to confirm you’re a person, which FERB can’t do alone."]
            // WN-G23: the fix FERB sends with it (APP-1165's shape; contract/requests/window.md)
            flight["fix"] = ["kind": "choose", "label": "Check it yourself",
                             "choices": ["Open the Lisbon flight price page for me to check myself"]]
        }
        let schedules: [[String: Any]] = [
            flight,
            ["id": "brief", "name": "Morning brief", "rule": "every weekday at 8:00", "state": briefPaused ? "paused" : "active",
             "next_run": iso(on(tomorrow, 8, 0))],
            ["id": "plants", "name": "Water the plants", "rule": "every Sunday at 9:00", "state": "paused", "next_run": iso(sunday)],
        ]
        return (reminders, schedules)
    }

    // decision: APP-1161, ORCH-795
    func testWeekAhead() async throws {
        var plan = week()
        var world = await self.world("week", reminders: plan.reminders, schedules: plan.schedules)
        try draw("re.window.week--the-week", world) { WeekBoard(store: world.store) }
        plan = week(briefPaused: true)
        world = await self.world("week-pausing", reminders: plan.reminders, schedules: plan.schedules)
        try draw("re.window.week--pausing-one", world) {
            WeekBoard(store: world.store, answers: ["schedule brief": WeekRow.pausedWords])
        }
        plan = week(failing: true)
        world = await self.world("week-failing", reminders: plan.reminders, schedules: plan.schedules)
        try draw("re.window.week--one-keeps-failing", world) { WeekBoard(store: world.store) }
        world = await self.world("week-empty")
        try draw("re.window.week--nothing-planned", world) { WeekBoard(store: world.store) }
        world = await self.world("week-loading")
        world.store.answeredAt = [:]
        try draw("re.window.week--loading", world) { WeekBoard(store: world.store) }
    }

    // MARK: Memory

    /// Memories as `memory.list` sends them, with his message, the part kept, when he said it and the last request that
    /// had it in hand (contract e1 §8, WN-G26).
    private var memories: [[String: Any]] {
        [["id": "m-brief", "kind": "preference", "content": "Keep morning briefs short, with decisions first. Three lines at most.",
          "label": "Your words", "about": "how you like things", "in_profile": true,
          "said": ["text": "Good, but keep morning briefs short, with decisions first.",
                   "kept": "keep morning briefs short, with decisions first.", "at": iso(at(10, 0, daysAgo: 7))],
          "used": ["at": iso(at(8, 0, daysAgo: 6)), "task_id": "t-brief", "name": "the morning brief"]],
         ["id": "m-quiet", "kind": "preference", "content": "Always wants a quiet table when booking a restaurant.",
          "label": "Your words", "about": "food and places",
          "said": ["text": "Find a table for four on Thursday… I always want a quiet table.",
                   "kept": "I always want a quiet table.", "at": iso(at(9, 2))]],
         ["id": "m-office", "kind": "fact", "content": "The office is on Curtain Road, not the old place.",
          "label": "FERB's understanding", "about": "work", "in_profile": true,
          "said": ["text": "Somewhere near the office, it’s on Curtain Road, not the old place.",
                   "kept": "it’s on Curtain Road", "at": iso(at(9, 0, daysAgo: 22))],
          "used": ["at": iso(at(9, 2)), "task_id": "t-table", "name": "A table for Thursday"]],
         ["id": "m-name", "kind": "preference", "content": "Books things under the owner’s name, not FERB’s.",
          "label": "Your words", "about": "how you like things",
          "said": ["text": "Book things under my name, not FERB’s.", "kept": "Book things under my name, not FERB’s.",
                   "at": iso(at(9, 0, daysAgo: 63))],
          "used": ["at": iso(at(9, 2)), "task_id": "t-table", "name": "A table for Thursday"]]]
    }
    private let profile: [String: Any] = ["sections": [["title": "Preferences", "items": [["id": "m-brief"], ["id": "m-office"]]]],
                                          "used_tokens": 1840, "budget_tokens": 4000]
    private var notices: [[String: Any]] {
        [["id": "n1", "text": "Sam is the one who books the venue for team dinners.",
          "quotes": [["text": "I’ll sort the venue again, same as last time", "origin": "Sam’s email"]],
          "at": iso(at(9, 15, daysAgo: 1)), "shown": true],
         ["id": "n2", "text": "Maya’s birthday is on 14 December.", "quotes": [["text": "Maya’s birthday", "origin": "your calendar"]],
          "at": iso(at(18, 0, daysAgo: 3)), "shown": true]]
    }
    private let imported: [[String: Any]] = [
        ["id": "m-hackney", "kind": "fact", "content": "Lives in Hackney, London.", "label": "FERB's understanding",
         "about": "imported from ChatGPT", "can_always_on": false],
        ["id": "m-energy", "kind": "fact", "content": "Has a sister called Maya.",
         "label": "FERB's understanding", "about": "imported from ChatGPT", "can_always_on": false],
        ["id": "m-spell", "kind": "preference", "content": "Uses British spelling in anything written for work.",
         "label": "FERB's understanding", "about": "imported from ChatGPT", "can_always_on": false],
    ]
    private var importedLines: [[String: Any]] {
        [["item_id": "m-hackney", "scope": "", "offer": "", "offer_answer": "", "brought_at": iso(at(9, 0, daysAgo: 3))],
         ["item_id": "m-energy", "scope": "", "offer": "Offered to compare energy tariffs before the winter.", "offer_answer": "",
          "brought_at": iso(at(9, 0, daysAgo: 3)), "said_at": iso(at(9, 0, daysAgo: 56))],
         ["item_id": "m-spell", "scope": "Work", "scope_by": "owner", "offer": "", "offer_answer": "",
          "brought_at": iso(at(9, 0, daysAgo: 3))]]
    }

    private func memoryWorld(_ name: String, items: [[String: Any]]? = nil, review: [String: Any] = [:],
                             notices: [[String: Any]]? = nil, lines: [[String: Any]] = [],
                             importStatus: [String: Any]? = nil, settings: [String: Any] = [:]) async -> World {
        let world = await self.world(name, memory: items ?? memories, profile: profile, lines: lines,
                                     notices: notices ?? self.notices, review: review, importStatus: importStatus,
                                     settings: settings)
        world.store.placeLamps = world.store.memoryReview.review.count > 0 ? [.memory] : []
        return world
    }

    // decision: APP-1161, MEM-2, MEM-443, MEM-444
    func testMemory() async throws {
        var world = await memoryWorld("memory")
        try draw("re.window.memory--what-ferb-keeps", world) { MemoryBoard(store: world.store) }
        try draw("re.window.memory--changing-one", world) { MemoryBoard(store: world.store, opened: "m-brief") }
        let brief = try XCTUnwrap(world.store.activeMemory.first { $0.id == "m-brief" })
        try draw("re.window.memory--forget-asks-first", world) {
            MemoryBoard(store: world.store, opened: "m-brief",
                        asking: PlaceConfirmation(title: "Forget this for good?",
                                                  message: "FERB deletes: “Keep morning briefs short, with decisions first.”; its 2 earlier versions; the chat it was noticed in.",
                                                  act: "Forget") {})
        }
        world = await memoryWorld("memory-aside", items: Array(memories.dropFirst()))
        try draw("re.window.memory--not-right,-with-undo", world) {
            MemoryBoard(store: world.store, results: ["m-brief": .init(kind: .notRight, item: brief, index: 0)])
        }
        try draw("re.window.memory--forgotten", world) {
            MemoryBoard(store: world.store, results: ["m-brief": .init(kind: .forgotten, item: brief, index: 0)])
        }
        world = await memoryWorld("memory-imported", items: imported + memories, lines: importedLines)
        try draw("re.window.memory--only-in-a-project", world) {
            MemoryBoard(store: world.store, opened: "m-spell", scoping: "m-spell")
        }
        try draw("re.window.memory--an-older-offer", world) { MemoryBoard(store: world.store) }
        let review: [String: Any] = MemoryReviewTests.top.merging([
            "count": 3, "source": "chatgpt",
            "parts": [["part": "imported", "title": "Brought in from ChatGPT", "hint": "Tick what’s right; the rest are left out.",
                       "groups": [["title": "", "items": [
                           ["id": "i1", "text": "Lives in Hackney, London.", "note": "Last said 9 October", "chats": 4],
                           ["id": "i2", "text": "Has a sister called Maya.", "note": "Last said 2 September", "chats": 3],
                           ["id": "i3", "text": "Is learning Portuguese.", "note": "Last said in 2024", "chats": 1]]]],
                       "answers": [["answer": "approve", "label": "Keep"], ["answer": "decline", "label": "Leave out"]],
                       "all": [["answer": "approve", "label": "Keep all"], ["answer": "decline", "label": "Leave all out"]]]],
            // the words for the whole list as FERB sends them (contract e1 §8, WN-G28); the page says its own "Leave all out"
            "all": [["answer": "approve", "label": "Keep 3"], ["answer": "decline", "label": "Keep none"]],
            "some": "Keep {n}",
        ]) { _, b in b }
        world = await memoryWorld("memory-review", review: review)
        world.store.memoryReview.toggle("i3")
        try draw("re.window.memory--brought-in-from-chatgpt", world) { MemoryBoard(store: world.store) }
        world = await memoryWorld("memory-filter", items: imported, lines: importedLines)
        world.store.memoryFilter = "chatgpt"
        try draw("re.window.memory--only-what-came-from-chatgpt", world) { MemoryBoard(store: world.store) }
        world = await memoryWorld("memory-empty", items: [], notices: [])
        try draw("re.window.memory--empty", world) { MemoryBoard(store: world.store) }
        world = await memoryWorld("memory-loading", items: [], notices: [])
        world.store.answeredAt = [:]
        try draw("re.window.memory--loading", world) { MemoryBoard(store: world.store) }
    }

    // decision: MEM-456, MEM-459, MEM-466
    func testBringingInWhatOtherAssistantsKnow() async throws {
        let runs: [[String: Any]] = [
            ["source": "chatgpt", "name": "ChatGPT", "status": "done", "finished_at": iso(at(14, 5)), "counts": ["profile": ["new lines": 3]]],
            ["source": "claude_code", "name": "Claude Code", "status": "done", "finished_at": iso(at(10, 0, daysAgo: 1)), "counts": ["profile": ["new lines": 0]]],
        ]
        let on: [String: Any] = ["memory.local_import": true, "memory.sites_import": true]
        let ready: [String: Any] = ["current": NSNull(), "runs": runs]
        let one = [memories[0]]
        var world = await memoryWorld("import", items: one, notices: [], importStatus: ready, settings: on)
        try draw("window.memory.import--ready", world) { MemoryBoard(store: world.store) }
        world.store.importEstimate = MemoryImportEstimate(source: "claude_code", path: "",
                                                          reply: ["name": "Claude Code on this Mac", "conversations": 18, "model_calls_estimate": 30])
        try draw("window.memory.import--estimate", world) { MemoryBoard(store: world.store) }
        try draw("window.memory.import--starting", world) { MemoryBoard(store: world.store, starting: true) }
        let running: [String: Any] = ["current": ["run": "r1", "name": "Claude Code", "status": "running",
                                                  "counts": ["chunks_done": 33, "chunks_left": 7, "facts_saved": 221]],
                                      "runs": runs, "live": MemoryImportCardTests.reading]
        world = await memoryWorld("import-running", items: one, notices: [], importStatus: running, settings: on)
        try draw("window.memory.import--running", world) { MemoryBoard(store: world.store) }
        world = await memoryWorld("import-off", items: one, notices: [], importStatus: ready,
                                  settings: ["memory.local_import": true, "memory.sites_import": false])
        world.store.importSwitchSaid = "Off. FERB asks for nothing more and downloads nothing; what it learned stays here."
        world.store.importSwitchTurned = .sites
        try draw("window.memory.import--switched-off", world) { MemoryBoard(store: world.store) }
    }

    // MARK: The sidebar and the frame

    // decision: APP-1161
    func testTheSidebarAndTheFrame() async throws {
        let world = await todayWorld("frame", questions: [Self.payment, Self.sam], running: [boiler, gift], came: cameBack)
        try today("", world, file: "re.window.frame--default-size")     // the lab's default size: 1020 × 760
        let facts = todayFacts(world)
        try draw("re.window.frame--smallest-size", world, size: CGSize(width: 880, height: 620)) {   // the window's least
            TodayBoard(facts: facts, store: world.store, selection: world.selection, notch: world.notch)
        }
        try draw("re.window.frame--hover", world, hovered: .memory) {
            TodayBoard(facts: facts, store: world.store, selection: world.selection, notch: world.notch)
        }
        world.store.placeLamps = [.today]
        try draw("re.window.sidebar--a-lamp-only-when-it-needs-you", world) { MemoryBoard(store: world.store) }
        world.store.placeLamps = []
        world.notch.pendingApprovals = []
        try draw("re.window.sidebar--five-places", world) { MemoryBoard(store: world.store) }
    }
}
