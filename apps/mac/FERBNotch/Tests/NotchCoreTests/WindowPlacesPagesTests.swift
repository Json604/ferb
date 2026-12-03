import AppKit
import SwiftUI
import XCTest
@testable import FERBNotch
@testable import NotchCore
import FerbKit

/// The window's four places (T-1369, the redesign's Today, History, Week ahead and Memory): what each shows from what
/// FERB said, and that each action is the existing call it always was.
@MainActor
final class WindowPlacesPagesTests: XCTestCase {
    static func iso(_ date: Date) -> String {
        let format = ISO8601DateFormatter()
        format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return format.string(from: date)
    }

    static func task(_ id: String, _ status: String, name: String, answer: String = "", asked: Date, ended: Date? = nil,
                     steps: (Int, Int)? = nil, verdict: String? = nil) -> [String: Any] {
        var row: [String: Any] = ["task_id": id, "status": status, "name": name, "goal": name + ", please.",
                                  "answer": answer, "created_at": iso(asked)]
        if let ended { row["updated_at"] = iso(ended) }
        if let steps { row["steps"] = ["done": steps.0, "total": steps.1] }
        if let verdict { row["verdict"] = verdict }
        return row
    }

    static func rows(_ values: [[String: Any]]) -> [TaskHistoryRow] { values.compactMap(TaskHistoryRow.init) }

    // decision: APP-1161
    func testTodayReadsWhatNeedsYouWhatRunsAndWhatCameBack() throws {
        let calendar = Calendar.current
        let now = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
        let tasks = Self.rows([
            Self.task("t-run", "running", name: "Compare three boiler quotes", asked: now.addingTimeInterval(-600), steps: (1, 4)),
            Self.task("t-ask", "needs_user", name: "Pay the electricity bill", asked: now.addingTimeInterval(-300)),
            Self.task("t-wait", "needs_user", name: "Reply to Sam", asked: now.addingTimeInterval(-200)),
            Self.task("t-lease", "done", name: "The lease, in short", answer: "## Summary\nA sign outside needs the landlord’s OK",
                      asked: now.addingTimeInterval(-7200), ended: now.addingTimeInterval(-3600)),
            Self.task("t-brief", "done", name: "Morning brief", answer: "Decide today: sign the lease by 5",
                      asked: now.addingTimeInterval(-14400), ended: now.addingTimeInterval(-14000)),
            Self.task("t-old", "done", name: "Yesterday's brief", asked: now.addingTimeInterval(-90000),
                      ended: now.addingTimeInterval(-89000)),
        ])
        let question = try XCTUnwrap(DaemonApproval(["approval_id": "q1", "task_id": "t-ask", "capability": "ferb.confirm",
                                                     "summary": "Pay $84.20 to Northgrid Energy?", "options": ["Yes", "No"]]))
        let reminders = [ReminderRow(["id": "r1", "kind": "reminder", "at": Self.iso(now.addingTimeInterval(6 * 3600)),
                                      "message": "Call Maya", "name": "Call Maya"])!]
        let facts = TodayFacts.make(tasks: tasks, live: ["t-run": ("working", "Reading the quote on heatright.example")],
                                    questions: [question], reminders: reminders, now: now)
        XCTAssertEqual(facts.running.map(\.id), ["t-run", "t-wait"],
                       "what runs, and what waits for him with no question here yet; the one he is asked about is under Needs you")
        XCTAssertEqual(facts.running.first?.line, "Reading the quote on heatright.example", "the notch's live line")
        XCTAssertEqual(facts.running.first?.steps, RunningRequest.Steps(done: 1, total: 4))
        XCTAssertTrue(facts.running[1].waiting)
        XCTAssertEqual(facts.cameBack.map(\.id), ["t-lease", "t-brief"], "what ended today, newest first; yesterday's isn't")
        XCTAssertEqual(facts.next?.title, "Call Maya")
        XCTAssertFalse(facts.quiet)

        var quiet = TodayFacts.make(tasks: [], now: now)
        XCTAssertTrue(quiet.quiet, "nothing needs him, runs or came back: the quiet day")
        quiet.stopped = true
        XCTAssertFalse(quiet.quiet, "a stopped FERB says so on Today")
        let done = TodayFacts.make(tasks: tasks.filter { $0.status == "done" }, now: now)
        XCTAssertTrue(done.running.isEmpty && done.questions.isEmpty && done.cameBack.count == 2)
        XCTAssertNotEqual(done.subtitle, facts.subtitle, "the day's sentence follows what it holds")

        XCTAssertEqual(PlaceRequest.firstLine("## Summary\n- **Paid** `$84`"), "Summary")
        XCTAssertEqual(tasks.first { $0.id == "t-lease" }.map { PlaceRequest.endLine($0).words }, "Summary")
    }

    /// The question on Today answers by the notch's own keys (QuestionDock): a payment's first answer has no key, so a
    /// Return meant for another window never pays; Esc is its safe answer.
    // decision: APP-1161
    func testTodaysQuestionTakesTheNotchsKeys() throws {
        let pay = try XCTUnwrap(DaemonApproval(["approval_id": "q-pay", "capability": "ferb.confirm", "options": ["Yes", "No"],
                                                "labels": ["Pay $84.20", "Don't pay"], "summary": "Pay $84.20?"]))
        XCTAssertNil(PlaceQuestion.shortcut(QuestionDock.key(pay, index: 0)), "Return never answers a hard question")
        XCTAssertEqual(PlaceQuestion.shortcut(QuestionDock.key(pay, index: 1)), .cancelAction)
        let ask = try XCTUnwrap(DaemonApproval(["approval_id": "q-ask", "capability": "owner.ask", "from_task": true,
                                                "options": ["Small", "Medium", "Large"]]))
        XCTAssertEqual(PlaceQuestion.shortcut(QuestionDock.key(ask, index: 1)),
                       KeyboardShortcut(KeyEquivalent("2"), modifiers: []))
        let checkIn = try XCTUnwrap(DaemonApproval(["approval_id": "q-in", "capability": "plan.ask", "options": ["Yes", "No"],
                                                    "options_only": true]))
        XCTAssertEqual(PlaceQuestion.shortcut(QuestionDock.key(checkIn, index: 0)), .defaultAction)
        XCTAssertNil(PlaceQuestion.shortcut(nil))
    }

    // decision: APP-1161
    func testHistoryIsWhatEndedBeforeTodayByTheDayItEnded() {
        let calendar = Calendar.current
        let now = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
        let day = 86_400.0
        let tasks = Self.rows([
            Self.task("today", "done", name: "Today's", asked: now.addingTimeInterval(-60), ended: now.addingTimeInterval(-30)),
            Self.task("running", "running", name: "Still going", asked: now.addingTimeInterval(-2 * day)),
            Self.task("y1", "done", name: "Yesterday early", asked: now.addingTimeInterval(-day - 3600), ended: now.addingTimeInterval(-day - 3000)),
            Self.task("y2", "failed", name: "Yesterday late", asked: now.addingTimeInterval(-day), ended: now.addingTimeInterval(-day + 600)),
            Self.task("old", "cancelled", name: "Last week", asked: now.addingTimeInterval(-5 * day), ended: now.addingTimeInterval(-5 * day)),
        ])
        let days = HistoryDays.group(tasks, now: now)
        XCTAssertEqual(days.map { $0.rows.map(\.id) }, [["y2", "y1"], ["old"]])
        XCTAssertEqual(PlaceRequest.endLine(tasks[3]).color, Lamp.redSoft, "what couldn't be done says so in red")
        XCTAssertEqual(PlaceRequest.endLine(tasks[4]).color, Tone.textFaint, "what he stopped says so quietly")
    }

    // decision: APP-1161, ORCH-795
    func testTheWeekIsOneListByDayThenLaterAndPaused() throws {
        let calendar = Calendar.current
        let now = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
        let hour = 3600.0
        let reminders = [
            ReminderRow(["id": "timer", "kind": "timer", "at": Self.iso(now.addingTimeInterval(402)),
                         "started": Self.iso(now.addingTimeInterval(-318)), "message": "Pasta", "name": "Pasta"])!,
            ReminderRow(["id": "maya", "kind": "reminder", "at": Self.iso(now.addingTimeInterval(6 * hour)),
                         "message": "Call Maya", "name": "Call Maya"])!,
            ReminderRow(["id": "rent", "kind": "reminder", "at": Self.iso(now.addingTimeInterval(30 * 24 * hour)),
                         "message": "Pay the rent", "name": "Pay the rent", "repeats": "on the 1st of each month"])!,
        ]
        let schedules = [
            ScheduleRow(["id": "brief", "name": "Morning brief", "rule": "every weekday at 8:00", "state": "active",
                         "next_run": Self.iso(now.addingTimeInterval(20 * hour))])!,
            ScheduleRow(["id": "plants", "name": "Water the plants", "rule": "every Sunday at 9:00", "state": "paused"])!,
        ]
        let days = WeekDays.group(schedules: schedules, reminders: reminders, now: now)
        XCTAssertEqual(days.map(\.kind), [.day, .day, .later, .paused])
        XCTAssertEqual(days[0].things.map(\.id), ["reminder timer", "reminder maya"], "today, by time")
        XCTAssertEqual(days[1].things.map(\.id), ["schedule brief"], "tomorrow")
        XCTAssertEqual(days[2].things.map(\.id), ["reminder rent"], "past the week: later")
        XCTAssertEqual(days[3].things.map(\.id), ["schedule plants"])
        XCTAssertEqual(WeekDays.next(days, now: now)?.id, "reminder maya", "a running timer has its own countdown")
        XCTAssertEqual(reminders[2].repeats, "on the 1st of each month", "a repeating reminder says how, in FERB's words")
        XCTAssertEqual(WeekRow.left(reminders[0], at: now), "6:42", "what is left of the timer, counting down")
        XCTAssertEqual(WeekRow.fraction(reminders[0], at: now), 318.0 / 720.0, accuracy: 0.001)
    }

    /// Not right is put back with Undo (`memory.restore`); Forget reads FERB's list of what goes before its own call,
    /// and deletes only on the owner's Forget; a memory corrected in place is his words (`memory.edit`).
    // decision: MEM-2, APP-1161
    func testNotRightIsUndoneForgetAsksFirstAndAMemoryIsCorrectedInPlace() async throws {
        let rpc = ScriptedRPC()
        rpc.replies["memory.list"] = ["items": [["id": "m1", "content": "Keep morning briefs short.", "label": "Your words"]]]
        rpc.replies["memory.forget"] = ["confirmed": false, "will_delete": ["“Keep morning briefs short.”", "its 2 earlier versions"]]
        let store = FERBWindowStore(rpc: rpc)
        await store.loadMemory()
        let item = try XCTUnwrap(store.activeMemory.first)

        await store.retract(item)
        let restored = await store.restore(item)
        XCTAssertTrue(restored)
        XCTAssertEqual(rpc.params(of: "memory.restore").first?["id"] as? String, "m1")

        let preview = await store.forgetPreview(item)
        let list = try XCTUnwrap(preview)
        XCTAssertEqual(list.count, 2)
        XCTAssertNil(rpc.params(of: "memory.forget").first?["confirm"], "the first call only reads the list")
        await store.forget(item)
        XCTAssertEqual(rpc.params(of: "memory.forget").last?["confirm"] as? Bool, true)

        let unchanged = await store.edit(item, to: "  Keep morning briefs short. ")
        XCTAssertFalse(unchanged, "unchanged: nothing is sent")
        XCTAssertTrue(rpc.params(of: "memory.edit").isEmpty)
        let edited = await store.edit(item, to: "Keep morning briefs short, decisions first.")
        XCTAssertTrue(edited)
        XCTAssertEqual(rpc.params(of: "memory.edit").first?["content"] as? String, "Keep morning briefs short, decisions first.")
    }

    /// Stop on Today stops exactly that request, whether it runs, waits for him or is paused (`task.stop` with no ids
    /// would stop everything).
    // decision: APP-1161
    func testStopOnARequestStopsOnlyThatRequest() async {
        let rpc = ScriptedRPC()
        let store = FERBWindowStore(rpc: rpc)
        await store.stopRequest("t-waiting")
        XCTAssertEqual(rpc.params(of: "task.stop").first?["task_ids"] as? [String], ["t-waiting"])
        await store.stopRequest("")
        XCTAssertEqual(rpc.params(of: "task.stop").count, 1)
    }

    /// The sidebar's lamps: Today's while a question waits for him (the notch's own list), Memory's while its review
    /// waits; each goes when nothing does.
    // decision: APP-1161
    func testTheSidebarLampsFollowTheQuestionsAndTheReview() throws {
        let rpc = ScriptedRPC()
        rpc.replies["memory.review"] = ["parts": [["part": "imported", "title": "From ChatGPT", "groups": [["title": "",
            "items": [["id": "i1", "text": "Lives in Hackney, London."]]]]]], "count": 1]
        let store = FERBWindowStore(rpc: rpc)
        let notch = NotchModel(rpc: rpc, preferences: scratchDefaults("WindowLamps"))
        let selection = FERBWindowSelection()
        let host = NSHostingView(rootView: PlacesList(store: store, selection: selection, notch: notch).frame(width: 224))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 224, height: 300), styleMask: .borderless,
                              backing: .buffered, defer: true)
        window.contentView = host
        func settle() { for _ in 0..<10 { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) } }
        settle()
        XCTAssertFalse(store.placeLamps.contains(.today))
        notch.pendingApprovals = [try XCTUnwrap(DaemonApproval(["approval_id": "q1", "options": ["Yes", "No"]]))]
        settle()
        XCTAssertTrue(store.placeLamps.contains(.today))
        notch.pendingApprovals = []
        settle()
        XCTAssertFalse(store.placeLamps.contains(.today))
        if store.memoryReview.review.count > 0 {
            XCTAssertTrue(store.placeLamps.contains(.memory), "the review waits")
        }
        window.contentView = nil
    }

    // decision: APP-1161
    func testRowsCarryWhenTheyEndedAndATimersStart() {
        let row = TaskHistoryRow(["task_id": "t", "status": "done", "created_at": "2026-12-03T09:02:00+00:00",
                                  "updated_at": "2026-12-03T09:06:00.250000+00:00"])
        XCTAssertNotNil(row?.updatedAt)
        XCTAssertEqual(row.flatMap { PlaceRequest.ended($0) }, row?.updatedAt)
        let timer = ReminderRow(["id": "x", "kind": "timer", "at": "2026-12-03T09:12:00+00:00",
                                 "started": "2026-12-03T09:00:00+00:00", "message": "Pasta"])
        XCTAssertNotNil(timer?.started)
        XCTAssertNil(timer?.repeats)
    }
}
