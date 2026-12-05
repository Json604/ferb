#if canImport(UIKit)
import FerbCore
import FerbDesign
import FerbMobile
import SwiftUI
import XCTest
@testable import FerbAppModel
@testable import FerbAppUI

/// The work row's round pictures open, over the chat, what they show (the owner, 2026-12-05: "if clicked on preview show
/// that list here and only take to tasks if clicked on view tasks"; then "also no +N"): one running task's short view, or
/// with several the list of them all, each opening its short view. Never another tab or another day's chat.
@MainActor
final class WorkRowTapTests: XCTestCase {
    private func running(_ n: Int) -> RunningUi {
        let all = [RunTask(entry: "m1", taskId: "t-1", title: "Research automation detection", line: "Searching for extension detection", waiting: false, paused: false),
                   RunTask(entry: "m2", taskId: "t-2", title: "Compare desk prices", line: "Reading the Flexispot page", waiting: false, paused: false),
                   RunTask(entry: "mac:t-3", taskId: "t-3", title: "Renew the parking permit", line: "", waiting: true, paused: false)]
        return RunningUi(words: .of(active: n, paused: 0, kept: 0), running: true, tasks: Array(all.prefix(n)))
    }

    // decision: APP-1229
    func testOneRunningTasksPictureOpensItsShortViewInPlace() {
        let rig = Rig()
        defer { rig.tearDown() }
        let m = rig.model()
        m.workRowPicture(running(1), entry: "m1")
        XCTAssertEqual(m.sheet, .task(taskId: "t-1", worker: nil))
        XCTAssertEqual(m.tab, .chat)
        XCTAssertFalse(m.earlier, "never another day's chat")
    }

    // decision: APP-1229
    func testSeveralRunningAPictureOpensTheListAndARowItsShortView() {
        let rig = Rig()
        defer { rig.tearDown() }
        let m = rig.model()
        m.workRowPicture(running(3), entry: "m2")
        XCTAssertEqual(m.sheet, .running)
        XCTAssertEqual(m.tab, .chat)
        XCTAssertFalse(m.earlier)
        // a row of the list opens its task's short view, still over the chat
        m.showTask("t-3")
        XCTAssertEqual(m.sheet, .task(taskId: "t-3", worker: nil))
        XCTAssertEqual(m.tab, .chat)
        XCTAssertFalse(m.earlier)
    }

    /// The row with three running (no "+N") and the list its picture opens, over the chat.
    // decision: APP-1229
    func testGoldenTheRowWithoutPlusNAndTheListItOpens() {
        let r = running(3)
        let pic = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 24)).image { c in UIColor.systemBlue.setFill(); c.fill(CGRect(x: 0, y: 0, width: 40, height: 24)) }
        let tasks = r.tasks.enumerated().map { i, t in WorkTask(id: t.entry, title: t.title, line: t.line, waiting: t.waiting, picture: i < 2 ? pic : nil) }
        let size = PhoneInsets.labSize
        let row = PhoneScreen(moment: .lab(22.5), glide: false, sheet: { EmptyView() }) {
            ActiveWorkRow(words: r.words, running: true, tasks: tasks, onPicture: { _ in }, onViewTasks: {})
                .padding(.horizontal, 22).frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 120)
        }
        .frame(width: size.width, height: size.height).stillMotion()
        AppSnapshot.assert(row, size: size, path: "app/parity/work-row-no-plus.png")
        let list = PhoneScreen(moment: .lab(22.5), glide: false, sheet: {
            LongSheet("Running", onDismiss: {}) { RunningTasksList(tasks: tasks) { _ in } }
        }) {
            ActiveWorkRow(words: r.words, running: true, tasks: tasks, onPicture: { _ in }, onViewTasks: {})
                .padding(.horizontal, 22).frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 120)
        }
        .frame(width: size.width, height: size.height).stillMotion()
        AppSnapshot.assert(list, size: size, path: "app/parity/work-row-list.png")
    }
}
#endif
