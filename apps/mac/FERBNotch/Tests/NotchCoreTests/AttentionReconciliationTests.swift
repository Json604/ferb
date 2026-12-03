import XCTest
@testable import FERBNotch
@testable import NotchCore

@MainActor
final class AttentionReconciliationTests: XCTestCase {
    // A new question peeks out of the closed notch once (APP-1161, superseding APP-301's and APP-571's opening by
    // itself), without focus; polling and a relaunch never bring it again.
    // decision: APP-301, APP-571, APP-1161
    func testNewApprovalRevealsOnceWithoutRequestingFocusAcrossPollingAndRelaunch() async {
        let rpc = AttentionRPC()
        let preferences = scratchDefaults()
        let model = NotchModel(rpc: rpc, preferences: preferences)
        let approval: [String: Any] = ["approval_id": "new-question", "kind": "owner_question", "reason": "Which app?"]
        var focus = 0
        model.onPresentationChange = { _ in focus += 1 }
        model.receiveBusEvent(["topic": "approval.requested", "data": approval])
        XCTAssertFalse(model.bodyVisible, "the chat opens only when the owner opens it")
        XCTAssertEqual(model.peekItem?.approvalID, "new-question")
        XCTAssertTrue(model.attentionTraceVisible)
        XCTAssertEqual(focus, 0)
        let started = model.attentionStartedAt
        model.clearPeek()                                  // the owner opened and closed it
        rpc.status = ["approvals": [approval]]
        await model.refreshDaemonStatus()
        XCTAssertFalse(model.bodyVisible)
        XCTAssertFalse(model.peekShows, "polling never brings it again")
        XCTAssertEqual(model.attentionStartedAt, started)
        let restored = NotchModel(rpc: rpc, preferences: preferences)
        await restored.refreshDaemonStatus()
        XCTAssertFalse(restored.bodyVisible)
        XCTAssertFalse(restored.peekShows)
        XCTAssertFalse(restored.attentionTraceVisible)
    }

    // In both chats alike: the saved one and the temporary one (APP-1126). FERB's question in words peeks out of the
    // closed notch (APP-1161); the chat opens only when the owner opens it.
    // decision: APP-301, APP-1126, APP-1161
    func testNewFollowupRevealsButOrdinaryReplyStaysQuiet() {
        for source in bothChats {
            let (model, _, _) = chatModel(source, "Followup")
            let local = model.sendFromComposer("Question")
            model.collapse()
            model.receiveChatEvent(["type": "clarify", "text": "Which app?"], localID: local)
            XCTAssertFalse(model.bodyVisible, "\(source)")
            XCTAssertEqual(model.peekItem?.kind, .followUp, "\(source)")
            XCTAssertTrue(model.attentionTraceVisible, "\(source)")
            model.clearPeek()
            model.receiveChatEvent(["type": "clarify", "text": "Which app?"], localID: local)
            XCTAssertFalse(model.bodyVisible, "\(source)")
            XCTAssertNotEqual(model.peekItem?.kind, .followUp, "\(source): announced once")
            model.disconnectDaemon()
        }
    }

    // decision: APP-577
    func testMissingBackgroundTasksRecoverAllResultsWithoutChangingDraft() async {
        let rpc = AttentionRPC()
        let model = NotchModel(rpc: rpc, preferences: scratchDefaults())
        for task in ["first", "second"] {
            model.session = NotchSession()
            model.session.draft = task
            let local = model.session.beginWork()!
            model.session.bindBackendTask(task, localID: local)
            model.conversation.begin(id: local, request: task, sources: [])
            model.conversation.bind(id: local, taskID: task)
            model.workSessions[local] = model.session
            rpc.traces[task] = ["outcome": ["result": ["status": "done", "answer": task + " done"]]]
        }
        model.session.draft = "Next draft"
        await model.refreshDaemonStatus()
        XCTAssertEqual(model.activeTaskCount, 0)
        XCTAssertTrue(model.workSessions.isEmpty)
        XCTAssertEqual(model.conversation.turns.map(\.status), ["done", "done"])
        XCTAssertEqual(model.session.draft, "Next draft")
        XCTAssertEqual(Set(rpc.traceIDs), ["first", "second"])
    }
}

private final class AttentionRPC: DaemonRPCTransport {
    var status: [String: Any] = [:]
    var traces: [String: [String: Any]] = [:]
    var traceIDs: [String] = []
    func call(_ method: String, params: [String: Any]) async throws -> [String: Any] {
        if method == "chat.status" { return status }
        if method == "trace.get", let id = params["task_id"] as? String { traceIDs.append(id); return traces[id] ?? [:] }
        return [:]
    }
    func stream(_ method: String, params: [String: Any]) -> AsyncThrowingStream<[String: Any], Error> {
        AsyncThrowingStream { _ in }
    }
}
