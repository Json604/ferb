#if canImport(UIKit)
import FerbCore
import FerbDesign
import FerbMobile
import SwiftUI
import XCTest
@testable import FerbAppModel
@testable import FerbAppUI

/// The Tasks tab as FERB.app's Tasks list (the owner, 2026-12-05: "why not like mac???"): each task its name, its state
/// in its colour and Inspect, Stop task while it is still going, Answer request while a question waits; Inspect opens
/// the details in place and nothing on a row opens the chat or another day. Pictures go to FERB_TASKS_SHOTS
/// (TEST_RUNNER_FERB_TASKS_SHOTS through xcodebuild) when it is set; nothing is compared. Android: TaskListTest.kt.
@MainActor
final class TaskListTests: XCTestCase {
    private var rig: Rig!

    override func setUp() async throws { rig = Rig() }
    override func tearDown() async throws { rig?.tearDown() }

    private let work = Work(
        waiting: [WorkItem(kind: .asking, title: "Pay the electricity bill", detail: "Asks before paying $84.20 to Northgrid Energy",
                           approvalId: "ap-9", taskId: "t-pay", status: "needs_user")],
        running: [WorkItem(kind: .running, title: "Compare standing desks", detail: "Comparing price and delivery", taskId: "t-desk", status: "working"),
                  WorkItem(kind: .running, title: "Order printer ink", detail: "waiting for your Mac to wake", taskId: "t-ink", paused: true, status: "paused")],
        earlier: [WorkItem(kind: .done, title: "Back up the thesis folder", detail: "Copied to the external drive", taskId: "t-backup", status: "done"),
                  WorkItem(kind: .failed, title: "Download the October invoice", detail: "The site asked for a code sent by text, and none arrived.",
                           taskId: "t-invoice", status: "failed",
                           answer: "The site asked for a code sent by text, and none arrived.\nAsk again when your phone can get texts."),
                  WorkItem(kind: .done, title: "Clean up Downloads", detail: "Stopped", taskId: "t-clean", status: "stopped")])

    // decision: PHN-900
    func testTheListIsTheMacsRunningFirstInItsWords() {
        let lines = TaskList.lines(work)
        XCTAssertEqual(lines.map(\.key), ["t-pay", "t-desk", "t-ink", "t-backup", "t-invoice", "t-clean"])
        XCTAssertEqual(lines.map(\.words), ["Needs your answer", "Comparing price and delivery", "Paused: waiting for your Mac to wake", "Done",
                                            "Couldn’t finish: The site asked for a code sent by text, and none arrived.", "Stopped by you"])
        XCTAssertEqual(lines.map(\.tone), [.asks, .running, .paused, .done, .failed, .other])
        XCTAssertEqual(lines.map(\.tint), [.asking, .none, .updated, .none, .failed, .none])
        // Stop task only while it is still going, Answer request only where a question waits
        XCTAssertEqual(lines.map(\.ongoing), [true, true, true, false, false, false])
        XCTAssertEqual(lines.map(\.question), ["ap-9", nil, nil, nil, nil, nil])
        XCTAssertEqual(TaskList.counts(lines), TaskList.Counts(active: 2, paused: 1, kept: 0))
        // the app's catalog has every word the list says
        for key in ["tl_active", "tl_paused", "tl_kept", "tl_inspect", "tl_hide", "tl_answer", "tl_task", "tl_no_task_yet", "tl_sending",
                    "tl_needs_answer", "tl_working", "tl_done", "tl_gaps", "tl_failed", "tl_failed_why", "tl_stopped_by_you", "tl_stopped",
                    "tl_not_finished", "tl_paused_why", "tl_kept_going", "tl_unknown"] { XCTAssertTrue(L.has(key), key) }
        XCTAssertEqual(TaskWords.app.failedWhy("no code"), "Couldn’t finish: no code")
    }

    /// The tab over the real model, from the Mac's list and the chat's live lines.
    private func tasksModel() async -> AppModel {
        func turn(_ entry: String, _ task: String, _ name: String, _ status: String) -> Item {
            .turn(turn: TurnItem(entry: entry, at: 0, legacy: false, clientId: nil, requestId: "r-\(entry)", taskId: task, from: "owner",
                                 taskName: name, status: status, statusInferred: false, notice: nil, mergedInto: nil, question: nil,
                                 answeredBelow: false, answer: nil, card: nil, checklist: nil, firstReply: nil, parts: [], goal: nil,
                                 words: OwnerWords(text: name, files: [], hidden: [], sealed: [], hiddenNotice: nil)))
        }
        func row(_ id: String, _ name: String, _ status: String, answer: String = "") -> TaskRow {
            TaskRow(taskId: id, name: name, goal: "", status: status, createdAt: nil, updatedAt: nil, answer: answer, stepsDone: nil, stepsTotal: nil,
                    sites: [], thing: nil, line: nil)
        }
        func live(_ entry: String, _ line: String, state: String = "running") -> FerbMobile.LiveView {
            FerbMobile.LiveView(entry: entry, requestId: "r-\(entry)", state: state, typing: false, streamingPlan: nil, streamingReply: nil, replyNotice: nil,
                                line: nil, activity: nil,
                                rows: [LiveRow(id: "s1", kind: "step", words: "Opened three shops", spinner: false, until: nil),
                                       LiveRow(id: "s2", kind: "step", words: line, spinner: true, until: nil)],
                                checklist: [], openQuestions: [], current: line)
        }
        let q = QuestionItem(entry: "e-ap", approvalId: "ap-9", requestId: "r-ap", taskId: "t-pay", state: "open", open: true,
                             bodyJson: #"{"kind":"owner_question","title":"Asks before paying $84.20 to Northgrid Energy","reason":"FERB: this pays. Go ahead?","options":["Yes","No"],"capability":"ferb.confirm"}"#,
                             shown: "end_of_chat", row: nil)
        rig.phone.link = FakePhone.status(.online, paired: true, path: .direct)
        rig.phone.view = TranscriptView(conversation: "c1",
                                        items: [turn("e0", "t-pay", "Pay the electricity bill", "needs_user"),
                                                turn("e1", "t-desk", "Compare standing desks", "working"),
                                                turn("e2", "t-ink", "Order printer ink", "working")],
                                        questions: [q],
                                        live: [live("e1", "Comparing price and delivery"), live("e2", "waiting for your Mac to wake", state: "paused")],
                                        outbox: [], older: .complete)
        rig.phone.status = PhoneStatus(locked: false, words: true, stopped: false, questions: [], running: [], results: [], screenUse: nil, insomnia: nil)
        rig.phone.tasks = .ok(TaskPage(tasks: [
            row("t-desk", "Compare standing desks", "working"), row("t-ink", "Order printer ink", "paused"),
            row("t-backup", "Back up the thesis folder", "done", answer: "Copied the thesis folder to the external drive."),
            row("t-invoice", "Download the October invoice", "failed",
                answer: "The site asked for a code sent by text, and none arrived.\nAsk again when your phone can get texts."),
            row("t-clean", "Clean up Downloads", "stopped"),
        ], more: false))
        let vm = rig.model()
        rig.session.unlocked()
        await eventually("main") { vm.ui.gate == .main }
        await vm.refresh()?.value
        vm.choose(.tasks)
        await eventually("the Mac's list") { vm.ui.macTasks != nil }
        await settle()
        return vm
    }

    /// `taller`: points added to the phone's height, so a page longer than the screen is drawn whole (ImageRenderer draws no
    /// scrolling view).
    private func write<V: View>(_ name: String, taller: CGFloat = 0, @ViewBuilder _ page: () -> V) {
        guard let folder = ProcessInfo.processInfo.environment["FERB_TASKS_SHOTS"].map({ URL(fileURLWithPath: $0) }) else { return }
        let content = PhoneScreen(moment: .lab(12.5), glide: false) { page() }
            .frame(width: PhoneInsets.labSize.width, height: PhoneInsets.labSize.height + taller).stillMotion()
            .environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: AnyView(content))
        renderer.proposedSize = ProposedViewSize(width: PhoneInsets.labSize.width, height: PhoneInsets.labSize.height + taller)
        renderer.scale = 2
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = renderer.uiImage?.pngData() { try? data.write(to: folder.appendingPathComponent(name + ".png")) }
    }

    // decision: PHN-900
    func testTheTabFromTheMacsListAndInspectInPlace() async {
        let vm = await tasksModel()
        let lines = TaskList.lines(vm.ui.work, words: .app)
        XCTAssertEqual(lines.map(\.key), ["t-pay", "t-desk", "t-ink", "t-backup", "t-invoice", "t-clean"])
        XCTAssertEqual(lines.first { $0.key == "t-desk" }?.item.activity, ["Opened three shops", "Comparing price and delivery"])
        XCTAssertEqual(lines.first { $0.key == "t-invoice" }?.item.answer,
                       "The site asked for a code sent by text, and none arrived.\nAsk again when your phone can get texts.")
        write("ios-tasks") { TasksView(model: vm) }
        // the details open where the task is: the tab, the day and the sheet stay as they were
        write("ios-tasks-inspected", taller: 260) { TaskListTab(model: vm, inspected: "t-invoice") }
        write("ios-tasks-inspected-running", taller: 260) { TaskListTab(model: vm, inspected: "t-desk") }
        XCTAssertEqual(vm.tab, .tasks)
        XCTAssertFalse(vm.earlier)
        XCTAssertNil(vm.sheet)
    }

    // decision: PHN-900
    func testStopTaskStopsThatTaskAndAnswerRequestGoesToTodaysQuestion() async {
        let vm = await tasksModel()
        await vm.stop("t-desk").value
        XCTAssertTrue(rig.phone.calls.contains("stop:t-desk"))
        XCTAssertEqual(vm.tab, .tasks, "stopping keeps the tab")
        vm.goToQuestion("ap-9")
        XCTAssertEqual(vm.tab, .chat)
        XCTAssertFalse(vm.earlier, "today's chat, never another day")
    }
}
#endif
