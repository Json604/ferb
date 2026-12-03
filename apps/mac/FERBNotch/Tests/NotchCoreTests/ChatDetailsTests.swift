import XCTest
import AppKit
import SwiftUI
@testable import FERBNotch
@testable import NotchCore

@MainActor
final class ChatDetailsTests: XCTestCase {
    // In both chats alike: the saved one and the temporary one (APP-1126). A fresh reply or error peeks out of the
    // closed notch without focus (APP-1161, superseding APP-571's opening); a duplicate brings nothing.
    // decision: APP-571, APP-1126, APP-1161
    func testFreshRepliesAndErrorsRevealWithoutFocusAndDuplicatesStayClosed() {
        for source in bothChats {
            for type in ["reply", "error"] {
                let (model, _, _) = chatModel(source, "FreshReplies")
                let id = model.sendFromComposer("Task")
                model.collapse()
                var focus = 0
                model.onPresentationChange = { _ in focus += 1 }
                model.receiveChatEvent(["type": type, "text": "Result"], localID: id)
                XCTAssertFalse(model.bodyVisible, "\(source) \(type)")
                XCTAssertEqual(model.peekItem?.turnID, id, "\(source) \(type): it peeks")
                XCTAssertEqual(focus, 0, "\(source) \(type)")
                model.clearPeek()
                model.receiveChatEvent(["type": type, "text": "Result"], localID: id)
                XCTAssertFalse(model.bodyVisible, "\(source) \(type)")
                XCTAssertFalse(model.peekShows, "\(source) \(type)")
                model.disconnectDaemon()
            }
        }
    }

    // decision: APP-571, APP-1161
    func testFreshExternalOutcomesOpenButHistoryAndRepeatedEventsDoNot() {
        for status in ["done", "failed"] {
            let model = NotchModel(preferences: scratchDefaults())
            let event: [String: Any] = ["task_id": "task", "status": status, "answer": "Result"]
            model.receiveOutcome(event)
            XCTAssertFalse(model.bodyVisible, "the chat opens only when the owner opens it")
            model.clearPeek()
            model.receiveOutcome(event)
            XCTAssertFalse(model.bodyVisible)
            XCTAssertFalse(model.peekShows)
            model.receiveOutcome(["task_id": "history", "status": status, "answer": "Old"], announce: false)
            XCTAssertFalse(model.bodyVisible)
            XCTAssertFalse(model.peekShows)
        }
    }

    // decision: APP-571, APP-577, APP-1161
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
            XCTAssertFalse(model.bodyVisible, "it peeks; the chat opens only when the owner opens it (APP-1161)")
            XCTAssertEqual(model.peekItem?.turnID, id)
            XCTAssertEqual(model.session.draft, "Next request")
            model.clearPeek()
            model.receiveOutcome(["task_id": "background", "status": status, "answer": "Result"])
            XCTAssertFalse(model.bodyVisible)
            XCTAssertFalse(model.peekShows)
        }
    }
}
