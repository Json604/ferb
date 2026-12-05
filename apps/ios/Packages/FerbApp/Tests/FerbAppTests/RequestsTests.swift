#if canImport(UIKit)
import FerbAppModel
import FerbCore
import FerbDesign
import FerbMobile
import XCTest

/// A request is one slip (the owner's redesign, kb APP-1161, T-1369; Android: model/Requests.kt): a turn of his that
/// became a task gathers its rows into one slip right under his words, in the fold's order; FERB's questions leave the
/// scroll (they are answered on the composer); a plain question with a plain answer keeps FERB's bubble; where the
/// request stands comes from its live state and its turn's status.
@MainActor
final class RequestsTests: XCTestCase {
    private var pos = 10

    private func entry(_ id: String, _ kind: String, _ request: String, _ body: [String: Any], task: String? = nil, state: String = "done",
                       answers: String? = nil) -> [String: Any] {
        pos += 1
        return ["id": id, "conversation_id": "C1", "pos": pos, "seq": pos, "rev": 1, "kind": kind, "state": state, "open": kind == "question",
                "request_id": request, "task_id": task ?? NSNull(), "approval_id": body["approval_id"] ?? NSNull(), "ref": NSNull(),
                "answers": answers ?? NSNull(), "placement": kind == "answer" ? "inline" : NSNull(), "origin": NSNull(), "client_id": "phone-1",
                "submission_id": NSNull(), "journal_id": NSNull(), "created_at": "2026-01-02T09:00:00+00:00", "updated_at": "2026-01-02T09:00:00+00:00",
                "day": "2026-01-02", "body": body, "deleted": false]
    }

    private func message(_ id: String, _ request: String, _ text: String, task: String? = "t-1") -> [String: Any] {
        entry(id, "message", request, ["text": text, "attachments": [String](), "hidden": [String]()], task: task)
    }

    private func answer(_ id: String, _ request: String, _ of: String, _ text: String, task: String? = "t-1", status: String = "done") -> [String: Any] {
        entry(id, "answer", request, ["from": task == nil ? "chat" : "task", "text": text, "status": status, "verified": true,
                                      "artifacts": [String](), "note": NSNull(), "lines": [String](), "cards": [[String: Any]]()],
              task: task, answers: of)
    }

    private func view(_ entries: [[String: Any]]) throws -> TranscriptView {
        try FixtureMac.transcript(FixtureMac(FixtureConversation(file: "invented", scenario: "requests", conversation: "C1", entries: entries)))
    }

    private func slips(_ rows: [ChatRow]) -> [SlipRow] {
        rows.compactMap { if case .slip(_, let s) = $0 { return s } else { return nil } }
    }

    /// A request that became a task: his words, then one slip holding FERB's answer; nothing of it is left loose.
    // decision: APP-1161
    func testATaskIsOneSlipUnderHisWords() throws {
        let v = try view([message("m1", "r1", "book a table"),
                          entry("p1", "plan", "r1", ["text": "On it.", "plan_line": "On it.", "lines": [String](), "name": "Noodle bar table"], task: "t-1"),
                          answer("a1", "r1", "m1", "Booked for 8 PM.")])
        let requests = Requests.of(v)
        XCTAssertEqual(requests.count, 1)
        let rows = Requests.group(ChatModel.rows(v), requests)
        let slip = try XCTUnwrap(slips(rows).first)
        XCTAssertEqual(slips(rows).count, 1)
        XCTAssertEqual(slip.request.taskId, "t-1")
        XCTAssertEqual(slip.state, .done)
        // his words stay his own row, right above the slip
        let mine = try XCTUnwrap(rows.firstIndex { if case .owner = $0 { return true } else { return false } })
        guard case .slip = rows[mine + 1] else { return XCTFail("the slip is right under his words") }
        // FERB's answer is inside the slip, not a row of its own
        XCTAssertTrue(slip.outcome.contains { if case .answer = $0 { return true } else { return false } })
        XCTAssertFalse(rows.contains { if case .answer = $0 { return true } else { return false } })
    }

    /// A plain question with a plain answer (no task) keeps FERB's bubble: no slip.
    // decision: APP-1161
    func testAPlainAnswerIsNoSlip() throws {
        let v = try view([message("m1", "r1", "what is 2 + 2", task: nil), answer("a1", "r1", "m1", "4.", task: nil)])
        let rows = Requests.group(ChatModel.rows(v), Requests.of(v))
        XCTAssertTrue(slips(rows).isEmpty)
        XCTAssertEqual(rows.map(\.key), ChatModel.rows(v).map(\.key))
    }

    /// A request in parts: the slip carries the card, and its count is the parts done (PHN-856: as the Mac counts).
    // decision: APP-1161, PHN-856
    func testARequestInPartsCountsThePartsDone() throws {
        let card: [String: Any] = ["request_id": "r1", "task_id": "t-1", "total": 2, "done": 2, "line": "2 of 2 done", "lines": [String](),
                                   "rows": [["part": "a", "label": "Find the rules", "state": "done", "step": "s1", "text": "Found them."],
                                            ["part": "b", "label": "Check the sites", "state": "done", "step": "s2", "text": "Checked."]]]
        let v = try view([message("m1", "r1", "two parts"),
                          entry("p1", "plan", "r1", ["text": "Two parts.", "plan_line": "Two parts.", "lines": [String](), "card": card], task: "t-1"),
                          answer("a1", "r1", "m1", "1. Found.\n2. Checked.")])
        let slip = try XCTUnwrap(slips(Requests.group(ChatModel.rows(v), Requests.of(v))).first)
        XCTAssertNotNil(slip.task, "the parts are the slip's body")
        XCTAssertEqual(slip.total, 2)
        XCTAssertEqual(slip.done, 2)
        XCTAssertEqual(slip.state, .done)
    }

    /// FERB's acknowledgement stays at the top of its request's slip for the request's whole life, the parts shown under
    /// it (the owner, 2026-12-05: "where did the ack res go??? it just vanished right after this plan came - IT
    /// SHOULDNT"); with the parts in the slip, the plan's own list of steps isn't said again, its other lines stay. A
    /// part that couldn't be done colours the slip red, as the card did before the redesign.
    // decision: APP-1224, APP-1188
    func testTheAcknowledgementStaysAtTheSlipsTopAndAFailedPartColoursIt() throws {
        let card: [String: Any] = ["request_id": "r1", "task_id": "t-1", "total": 2, "done": 1, "line": "1 of 2 done", "lines": [String](),
                                   "rows": [["part": "a", "label": "Find the rules", "state": "done", "step": "s1", "text": "Found them."],
                                            ["part": "b", "label": "Check the sites", "state": "failed", "step": "s2", "text": "No page."]]]
        let lines = ["Here's the plan; I'm starting now. Reply to change anything:", "- Find the rules", "- Check the sites",
                     "Working in Safari"]
        let v = try view([message("m1", "r1", "two parts"),
                          entry("p1", "plan", "r1", ["text": "Finding the rules and checking the sites.",
                                                     "plan_line": "Finding the rules and checking the sites.", "lines": lines,
                                                     "card": card], task: "t-1"),
                          answer("a1", "r1", "m1", "Found the rules; the sites didn't load.", status: "done_with_gaps")])
        let slip = try XCTUnwrap(slips(Requests.group(ChatModel.rows(v), Requests.of(v))).first)
        guard case .rich(let key, _, let copy, let tail, _)? = slip.lead else { return XCTFail("the acknowledgement leads the slip") }
        XCTAssertTrue(key.hasSuffix(":first"))
        XCTAssertEqual(copy, "Finding the rules and checking the sites.")
        XCTAssertEqual(tail, ["Working in Safari"], "the stated steps aren't said again above the parts")
        XCTAssertFalse(slip.outcome.contains { $0.key == key }, "said once, at the top")
        XCTAssertEqual(slip.task?.tint, .failed)
        XCTAssertEqual(ChatModel.withoutStatedSteps(["Working in Safari"]), ["Working in Safari"])
    }

    /// Where a request stands: asking wins, then paused, then working; an ended turn by its status, stopped by him is
    /// never "failed".
    // decision: APP-1161, ORCH-613
    func testWhereARequestStands() {
        func req(_ status: String, live: String? = nil) -> Request {
            Request(entry: "e", taskId: "t", title: "A task", status: status, live: live, planOnly: true)
        }
        XCTAssertEqual(Requests.stateOf(req("working", live: "needs_you"), line: nil, card: nil, done: 0, total: 0), .asks(nil))
        XCTAssertEqual(Requests.stateOf(req("needs_user"), line: nil, card: nil, done: 0, total: 0), .asks(nil))
        XCTAssertEqual(Requests.stateOf(req("working", live: "paused"), line: "Held", card: nil, done: 0, total: 0), .paused("Held"))
        XCTAssertEqual(Requests.stateOf(req("working", live: "working"), line: "Reading", card: nil, done: 1, total: 4),
                       .working(done: 1, total: 4, line: "Reading"))
        XCTAssertEqual(Requests.stateOf(req("done"), line: nil, card: nil, done: 0, total: 0), .done)
        XCTAssertEqual(Requests.stateOf(req("done_with_gaps"), line: nil, card: nil, done: 0, total: 0), .done)
        XCTAssertEqual(Requests.stateOf(req("failed"), line: nil, card: nil, done: 0, total: 0), .failed(nil))
        XCTAssertEqual(Requests.stateOf(req("cancelled"), line: nil, card: nil, done: 0, total: 0), .stopped(nil))
        XCTAssertEqual(Requests.stateOf(req("interrupted"), line: nil, card: nil, done: 0, total: 0), .unfinished(nil))
    }

    /// FERB's open question leaves the scroll: it is answered on the composer, and the slip says it waits for him.
    // decision: APP-1161, PHN-855
    func testAnOpenQuestionLeavesTheScroll() throws {
        var v = try view([message("m1", "r1", "pay the bill"),
                          entry("p1", "plan", "r1", ["text": "On it.", "plan_line": "On it.", "lines": [String](), "name": "Pay the bill"], task: "t-1")])
        v.questions = [QuestionItem(entry: "e-q", approvalId: "q-1", requestId: "r1", taskId: "t-1", state: "open", open: true,
                                    bodyJson: #"{"approval_id":"q-1","capability":"ferb.confirm","kind":"owner_question","reason":"Pay $84.20?","options":["Yes","No"]}"#,
                                    shown: "end_of_chat", row: nil)]
        let rows = ChatModel.rows(v)
        XCTAssertTrue(rows.contains { if case .asking = $0 { return true } else { return false } }, "the fold draws it in the chat")
        let grouped = Requests.group(rows, Requests.of(v))
        XCTAssertFalse(grouped.contains { if case .asking = $0 { return true } else { return false } }, "the question is on the composer")
    }
}
#endif
