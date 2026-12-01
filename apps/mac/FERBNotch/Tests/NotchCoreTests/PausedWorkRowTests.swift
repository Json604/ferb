import XCTest
@testable import FERBNotch
@testable import NotchCore

/// The owner paused his only task and the row under the chat still turned its spinner and counted "1 active task ·
/// 10:22" (owner, 2026-11-12: "this paused task shoudl also relfect in these line, loader adn time"). Since APP-1156
/// the row shows no time at all.
@MainActor
final class PausedWorkRowTests: XCTestCase {
    // decision: APP-901, APP-1156
    func testTheRowsWordsCountPausedTasksApartWithNoTime() {
        func words(_ active: Int, _ paused: Int, _ kept: Int) -> String {
            WorkRowWords(active: active, paused: paused, kept: kept).text
        }
        XCTAssertEqual(words(1, 0, 0), "1 active task")
        XCTAssertEqual(words(0, 1, 0), "1 paused task")
        XCTAssertEqual(words(0, 2, 0), "2 paused tasks")
        XCTAssertEqual(words(1, 1, 0), "1 active task · 1 paused")
        XCTAssertEqual(words(2, 1, 1), "2 active tasks · 1 paused · 1 kept going")
        XCTAssertEqual(words(0, 1, 1), "1 paused task · 1 kept going")
        XCTAssertEqual(words(0, 0, 2), "2 kept going")
    }

    // decision: APP-901
    func testAPausedTaskHasNoSpinnerUntilItCarriesOn() {
        let model = NotchModel(rpc: PausedTasksRPC(paused: []), preferences: scratchDefaults())
        model.receiveBusEvent(["topic": "task.created", "data": ["task_id": "read", "goal": "Read the page"]])
        model.receiveBusEvent(["topic": "task.created", "data": ["task_id": "sort", "goal": "Sort the photos"]])
        XCTAssertEqual(model.workRowText, "2 active tasks")

        // Mixed: the paused one is counted apart.
        model.receiveBusEvent(["topic": "task.paused", "data": ["task_id": "read"]])
        XCTAssertEqual(model.taskItems.first { $0.id == "read" }?.status, "paused")
        XCTAssertEqual(model.activeTaskCount, 1)
        XCTAssertEqual(model.pausedTaskCount, 1)
        XCTAssertTrue(model.hasRunningWork)
        XCTAssertEqual(model.workRowWords, WorkRowWords(active: 1, paused: 1, kept: 0))

        // All paused: the row stays, with no spinner; the picture stays too.
        model.receiveBusEvent(["topic": "task.paused", "data": ["task_id": "sort"]])
        XCTAssertFalse(model.hasRunningWork)
        XCTAssertTrue(model.showsWorkRow)
        XCTAssertEqual(model.workRowText, "2 paused tasks")
        XCTAssertTrue(model.taskItems.allSatisfy { $0.isUnderway && $0.isOngoing })

        // A question of its own still reads as waiting for you.
        model.receiveBusEvent(["topic": "approval.requested", "data": ["approval_id": "q", "task_id": "read",
                                                                       "reason": "Resume?"]])
        XCTAssertEqual(model.taskItems.first { $0.id == "read" }?.status, "needs_user")
        model.receiveBusEvent(["topic": "approval.resolved", "data": ["approval_id": "q"]])

        // Carrying on counts it again; an ended task is no longer paused.
        model.receiveBusEvent(["topic": "task.resumed", "data": ["task_id": "sort"]])
        XCTAssertEqual(model.workRowText, "1 active task · 1 paused")
        model.receiveBusEvent(["topic": "task.result", "data": ["task_id": "read", "status": "cancelled",
                                                                "answer": "Stopped, as you asked."]])
        XCTAssertFalse(model.pausedTasks.contains("read"))
        XCTAssertEqual(model.workRowText, "1 active task")
        XCTAssertEqual(model.makeTaskList(.saved).rows, model.taskItems)
    }

    // decision: APP-901
    func testAReconnectReadsWhichTasksArePausedFromTheirRecordedStatus() async {
        let model = NotchModel(rpc: PausedTasksRPC(paused: ["read"]), preferences: scratchDefaults())
        model.runningTasks = ["read": "Read the page", "sort": "Sort the photos"]
        await model.refreshPausedTasks()
        XCTAssertEqual(model.pausedTasks, ["read"])
        XCTAssertEqual(model.workRowText, "1 active task · 1 paused")
    }
}

/// tasks.list as the daemon answers it: each root task with its recorded status.
private final class PausedTasksRPC: DaemonRPCTransport {
    let paused: Set<String>
    init(paused: Set<String>) { self.paused = paused }
    func call(_ method: String, params: [String: Any]) async throws -> [String: Any] {
        guard method == "tasks.list" else { return [:] }
        return ["tasks": ["read", "sort", "older"].map { id in
            ["task_id": id, "status": paused.contains(id) ? "paused" : id == "older" ? "done" : "running"]
        }, "more": false]
    }
    func stream(_ method: String, params: [String: Any]) -> AsyncThrowingStream<[String: Any], Error> {
        AsyncThrowingStream { _ in }
    }
}
