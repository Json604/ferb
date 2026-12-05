import AppKit
import SwiftUI
import XCTest
@testable import FERBNotch
@testable import NotchCore

/// The notch chat's Tasks page and History as FERB.app draws them, with the same invented data in every version
/// (fixlab item tasks-history). Written only when FERB_TH_SHOTS names a folder; nothing is compared.
@MainActor
final class TasksHistoryShotsTests: XCTestCase {
    private var folder: URL?

    override func setUp() async throws {
        guard let dir = ProcessInfo.processInfo.environment["FERB_TH_SHOTS"], !dir.isEmpty else {
            throw XCTSkip("FERB_TH_SHOTS")
        }
        folder = URL(fileURLWithPath: dir)
        try FileManager.default.createDirectory(at: URL(fileURLWithPath: dir), withIntermediateDirectories: true)
    }

    func model(_ name: String) -> NotchModel {
        let model = NotchModel(rpc: ScriptedRPC(), preferences: scratchDefaults("ferb-th-\(name)"))
        model.onPresentationChange = { _ in }
        model.onBackgroundChange = { _ in }
        model.isNotchDocked = true
        model.hasHardwareNotch = true
        model.handleWidth = 185
        model.cutoutHeight = 32
        model.availableSurfaceSize = CGSize(width: 1400, height: 900)
        return model
    }

    func day(_ back: Int, hour: Int) -> Date {
        let start = Calendar.current.date(byAdding: .day, value: -back, to: Calendar.current.startOfDay(for: Date()))!
        return Calendar.current.date(byAdding: .hour, value: hour, to: start)!
    }

    @discardableResult
    func turn(_ archive: inout ConversationArchive, _ asked: String, task: String, at date: Date,
              answer: String? = nil, status: String = "done", artifacts: [URL] = []) -> UUID {
        let id = UUID()
        archive.begin(id: id, request: asked, sources: [], date: date)
        archive.bind(id: id, taskID: task)
        if let answer { archive.finish(id: id, answer: answer, status: status, artifacts: artifacts) }
        return id
    }

    // MARK: Tasks

    // decision: APP-1213
    func testTasksPage() throws {
        let empty = model("tasks-empty")
        empty.toggleTasks()
        try open(empty, "tasks--no-tasks-yet")

        let tasks = model("tasks")
        var archive = ConversationArchive()
        let now = Date()
        turn(&archive, "Book the Thursday train to Leeds", task: "A1", at: now.addingTimeInterval(-60))
        turn(&archive, "Compare three studio monitors under $400", task: "A2", at: now.addingTimeInterval(-300))
        turn(&archive, "Update Maya’s deck with the new numbers", task: "A3", at: now.addingTimeInterval(-600))
        turn(&archive, "Find a plumber for Saturday morning", task: "A4", at: now.addingTimeInterval(-1800),
             answer: "Booked Riverside Plumbing for Saturday at 9 AM; $70 for the visit. The confirmation is in your inbox.",
             artifacts: [URL(fileURLWithPath: "/Users/someone/Documents/Plumber booking.pdf")])
        turn(&archive, "Read my important mails and write a summary", task: "A5", at: now.addingTimeInterval(-2400),
             answer: "The summary is on your Desktop; the second inbox needed a sign-in.", status: "done_with_gaps")
        turn(&archive, "Collect this week’s invoices", task: "A6", at: now.addingTimeInterval(-3000),
             answer: "The mail account needs to be reconnected.", status: "failed")
        turn(&archive, "Tidy the Downloads folder", task: "A7", at: now.addingTimeInterval(-3600),
             answer: "Moved 40 files into folders by kind; the list of what moved is on your Desktop.",
             artifacts: [URL(fileURLWithPath: "/Users/someone/Desktop/What moved.txt")])
        tasks.savedConversation = archive
        tasks.runningTasks = ["A1": "Book the Thursday train to Leeds", "A2": "Compare three studio monitors under $400",
                              "A3": "Update Maya’s deck with the new numbers"]
        tasks.taskActivities["A2"] = [TaskActivity(title: "Reading reviews on soundguide.example", symbol: "globe")]
        tasks.receiveBusEvent(["topic": "task.paused", "data": ["task_id": "A3", "why": "you’re using Keynote"]])
        tasks.receiveBusEvent(["topic": "approval.requested", "data": [
            "approval_id": "q-train", "kind": "owner_question", "capability": "owner.ask", "from_task": true,
            "task_id": "A1", "title": "Your task has a question", "reason": "Which train?", "options": ["9:10", "10:40"]]])
        tasks.toggleTasks()
        try open(tasks, "tasks--list")
        if let item = tasks.taskItems.first(where: { $0.backendID == "A7" }) { tasks.inspectTask(item) }
        try open(tasks, "tasks--details-open")
    }

    // MARK: History

    /// The days' rows and a past day as FERB says them (`chat.history.days`, `tasks.list {day}`), where a version reads
    /// them; nothing in a version that doesn't.
    func historyModel(_ name: String) -> NotchModel {
        let model = model(name)
        var archive = ConversationArchive()
        turn(&archive, "What’s on my calendar tomorrow?", task: "H1", at: day(0, hour: 8),
             answer: "Two meetings: the design review at 10 and lunch with Sam at 1.")
        turn(&archive, "Remind me to call the bank at 4", task: "H2", at: day(0, hour: 9),
             answer: "Done. I’ll remind you at 4:00 PM to call the bank.")
        turn(&archive, "Find a table for four on Thursday", task: "H3", at: day(1, hour: 10),
             answer: "Booked Lantern Kitchen for Thursday at 8 PM, a table for four.")
        turn(&archive, "Compare the two lease drafts", task: "H4", at: day(1, hour: 12),
             answer: "Draft two adds a clause about signs outside; everything else matches.")
        turn(&archive, "Renew the parking permit", task: "H5", at: day(1, hour: 15),
             answer: "The council’s site was down, so nothing was paid.", status: "failed")
        turn(&archive, "Send the photos from the weekend to Maya", task: "H6", at: day(3, hour: 18),
             answer: "Sent twelve pictures to Maya as one album.")
        turn(&archive, "Morning brief", task: "H7", at: day(6, hour: 8),
             answer: "Three meetings, rain after four.")
        model.savedConversation = archive
        model.historyDays = [day(1, hour: 0), day(3, hour: 0), day(6, hour: 0)].map { Calendar.current.startOfDay(for: $0) }
        // each day's line and sites, as `chat.history.days` / `tasks.list {day}` give them (contract request NC-G16)
        model.historySummaries = [
            Calendar.current.startOfDay(for: day(1, hour: 0)):
                DaySummary(requests: 3, titles: ["A table for Thursday", "The lease drafts", "The parking permit"],
                           sites: ["lanternkitchen.example", "council.example"]),
            Calendar.current.startOfDay(for: day(3, hour: 0)):
                DaySummary(requests: 1, titles: ["Photos to Maya"], sites: ["photos.example"]),
            Calendar.current.startOfDay(for: day(6, hour: 0)): DaySummary(requests: 1, titles: ["Morning brief"], sites: [])]
        return model
    }

    // decision: APP-1214
    func testHistory() throws {
        let history = historyModel("history-open")
        history.showingHistory = true
        try open(history, "history--open")

        let past = historyModel("history-day")
        past.selectDay(day(1, hour: 0), focus: false)
        try open(past, "history--a-past-day")

        let none = model("history-none")
        none.showingHistory = true
        try open(none, "history--nothing-yet")
    }

    // MARK: Drawing

    func open(_ model: NotchModel, _ name: String) throws {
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
        window.contentView = host                                     // never ordered front
        prepare()
        for _ in 0..<8 {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds), name)
        host.cacheDisplay(in: host.bounds, to: rep)
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        try png.write(to: try XCTUnwrap(folder).appendingPathComponent(name + ".png"))
        withExtendedLifetime(window) {}
    }
}
