import XCTest
import AppKit
import SwiftUI
@testable import FERBNotch
@testable import NotchCore

@MainActor
final class ChatDetailsTests: XCTestCase {
    // In both chats alike: the saved one and the temporary one (APP-1126).
    // decision: APP-571, APP-1126, APP-1181
    func testFreshRepliesAndErrorsRevealWithoutFocusAndDuplicatesStayClosed() {
        for source in bothChats {
            for type in ["reply", "error"] {
                let (model, _, _) = chatModel(source, "FreshReplies")
                let id = model.sendFromComposer("Task")
                model.collapse()
                var focus = 0
                model.onPresentationChange = { _ in focus += 1 }
                model.receiveChatEvent(["type": type, "text": "Result"], localID: id)
                XCTAssertTrue(model.bodyVisible, "\(source) \(type)")
                XCTAssertEqual(focus, 0, "\(source) \(type)")
                model.collapse()
                model.receiveChatEvent(["type": type, "text": "Result"], localID: id)
                XCTAssertFalse(model.bodyVisible, "\(source) \(type)")
                model.disconnectDaemon()
            }
        }
    }

    // decision: APP-571
    func testFreshExternalOutcomesOpenButHistoryAndRepeatedEventsDoNot() {
        for status in ["done", "failed"] {
            let model = NotchModel(preferences: scratchDefaults())
            let event: [String: Any] = ["task_id": "task", "status": status, "answer": "Result"]
            model.receiveOutcome(event)
            XCTAssertTrue(model.bodyVisible)
            model.collapse()
            model.receiveOutcome(event)
            XCTAssertFalse(model.bodyVisible)
            model.receiveOutcome(["task_id": "history", "status": status, "answer": "Old"], announce: false)
            XCTAssertFalse(model.bodyVisible)
        }
    }

    // decision: APP-571, APP-577
    func testBackgroundBoundCompletionExpandsForegroundWithoutReplacingDraft() {
        for status in ["done", "failed"] {
            let model = NotchModel(preferences: scratchDefaults())
            model.session.draft = "Background task"
            let id = model.session.beginWork()!
            model.session.bindBackendTask("background", localID: id)
            model.conversation.begin(id: id, request: "Background task", sources: [])
            model.conversation.bind(id: id, taskID: "background")
            model.workSessions[id] = model.session
            model.session = NotchSession()
            model.session.draft = "Next request"
            model.receiveOutcome(["task_id": "background", "status": status, "answer": "Result"])
            XCTAssertTrue(model.bodyVisible)
            XCTAssertEqual(model.session.draft, "Next request")
            model.collapse()
            model.receiveOutcome(["task_id": "background", "status": status, "answer": "Result"])
            XCTAssertFalse(model.bodyVisible)
        }
    }
}
