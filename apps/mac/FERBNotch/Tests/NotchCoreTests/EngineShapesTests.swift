import XCTest
@testable import FERBNotch
@testable import NotchCore

/// The engine's shapes as e1 and e2 send them (contract e1 §2, §10, §10b; e2 §1), read through the model's own paths:
/// what the views draw comes from these and nothing else.
@MainActor
final class EngineShapesTests: XCTestCase {
    private func model(_ name: String) -> NotchModel {
        let model = NotchModel(rpc: ScriptedRPC(), preferences: scratchDefaults("ferb-engine-shapes-\(name)"))
        model.onPresentationChange = { _ in }
        model.onBackgroundChange = { _ in }
        return model
    }

    /// A request FERB is working on, bound to its task.
    private func working(_ model: NotchModel, task: String, requestID: String) -> UUID {
        var archive = ConversationArchive()
        let id = UUID()
        archive.begin(id: id, request: "Find a table for four on Thursday at 8.", sources: [], date: Date().addingTimeInterval(-60))
        archive.bind(id: id, taskID: task)
        archive.turns[archive.turns.count - 1].requestID = requestID
        archive.showPlan(id: id, text: "", details: ["task_id": task, "name": "A table for Thursday"])
        model.savedConversation = archive
        model.runningTasks[task] = "A table for Thursday"
        return id
    }

    /// e1 §2: `task.site` comes on the bus once per host as the task reaches it (rust 0c7259cd made it really come);
    /// the slip's sites follow in the order reached, each once, and a value that isn't a host is left out.
    // decision: APP-1192
    func testSitesComeIntoTheSlipAsTheTaskReachesThem() throws {
        let m = model("sites")
        let id = working(m, task: "T1", requestID: "r-1")
        for host in ["tablemap.example", "cityeats.example", "tablemap.example", "not a host"] {
            m.receiveBusEvent(["topic": "task.site", "data": ["task_id": "T1", "host": host, "step": "s1", "part": NSNull()]])
        }
        let turn = try XCTUnwrap(m.conversation.turns.first { $0.id == id })
        XCTAssertEqual(m.slipSites(turn), ["tablemap.example", "cityeats.example"])
    }

    /// e1 §2: FERB.app that wasn't listening (opened, reconnected, events lost) reads each running task's sites so far
    /// from its row, by task, and the events that follow add to them.
    // decision: APP-1192
    func testALateReaderReadsTheSitesSoFarThenTheEventsAddToThem() async throws {
        let rpc = ScriptedRPC()
        rpc.replies["tasks.list"] = ["tasks": [["task_id": "T3", "status": "running",
                                                "sites_so_far": ["tablemap.example", "lanternkitchen.example"]]]]
        let m = NotchModel(rpc: rpc, preferences: scratchDefaults("ferb-engine-shapes-late"))
        m.onPresentationChange = { _ in }
        m.onBackgroundChange = { _ in }
        let id = working(m, task: "T3", requestID: "r-3")
        m.receiveBusEvent(["topic": "task.site", "data": ["task_id": "T3", "host": "cityeats.example", "step": NSNull(),
                                                          "part": NSNull()]])
        m.catchUpSites()
        for _ in 0..<200 where m.liveSites["T3"]?.count != 3 { await Task.yield() }
        let turn = try XCTUnwrap(m.conversation.turns.first { $0.id == id })
        XCTAssertEqual(m.slipSites(turn), ["tablemap.example", "lanternkitchen.example", "cityeats.example"])
        m.catchUpSites()                                                   // asked once per task while connected
        XCTAssertEqual(rpc.calls.filter { $0.0 == "tasks.list" }.count, 1)
    }

    /// e2 §3.3 (GATE-642): a typed question's hint, a hidden question's boxes (only when the task named them), the field
    /// the page asked for again, and a send's `to` as one string; each absent leaves the question as it was.
    // decision: APP-1192
    func testTheQuestionFactsAreReadAsTheEngineSendsThem() throws {
        let typed = try XCTUnwrap(DaemonApproval(["approval_id": "q1", "kind": "owner_question", "reason": "Anything else?",
                                                  "hint": "Allergies, a high chair, a quiet corner"]))
        XCTAssertEqual(typed.hint, "Allergies, a high chair, a quiet corner")
        let boxes = try XCTUnwrap(DaemonApproval(["approval_id": "q2", "kind": "owner_secret", "reason": "The code",
                                                  "code_length": 6, "again": ["what": "secret"]]))
        XCTAssertEqual(boxes.codeLength, 6)
        XCTAssertEqual(boxes.askedAgainLine, "The page asked for your secret again.")
        let refused = try XCTUnwrap(DaemonApproval(["approval_id": "q3", "kind": "owner_login_code", "reason": "The code",
                                                    "again": ["what": "login code", "refused": "That code has expired."]]))
        XCTAssertNil(refused.codeLength)
        XCTAssertEqual(refused.askedAgainLine, "That code has expired.")
        let plain = try XCTUnwrap(DaemonApproval(["approval_id": "q4", "kind": "owner_secret", "reason": "Password"]))
        XCTAssertNil(plain.codeLength)
        XCTAssertNil(plain.askedAgainLine)
        // a send carries no subject or first lines (code hasn't read the draft): no letter; its `to` is a string
        XCTAssertNil(ExactThing(["kind": "send", "verb": "send", "to": "Sam Reed <sam@example.com>"]))
        let letter = try XCTUnwrap(ExactThing(["kind": "send", "verb": "send", "to": "Sam Reed <sam@example.com>",
                                               "subject": "Thursday"]))
        guard case let .email(name, address, _, _, _, _, _) = letter else { return XCTFail("a letter") }
        XCTAssertEqual(name, "Sam Reed")
        XCTAssertEqual(address, "sam@example.com")
    }

    /// e2 §3.4: `screen.use` brackets one call; the band stays across a task's calls one after another and goes a
    /// moment after the last; "take it back" is said only while "until I'm back" holds (GATE-615).
    // decision: APP-1192
    func testTheScreenBandFollowsTheCallsAndSaysTakeItBackOnlyUnderUntilBack() async throws {
        let m = model("screen")
        m.screenLetGoHold = .zero
        m.receiveBusEvent(["topic": "screen.use", "data": ["task_id": "T4", "active": true, "app": "Notes", "tool": "mac.act",
                                                           "why": "Typing the list into the note"]])
        XCTAssertEqual(m.screenInUse, ScreenInUse(taskID: "T4", app: "Notes", why: "Typing the list into the note"))
        m.receiveBusEvent(["topic": "screen.use", "data": ["task_id": "T4", "active": false]])
        XCTAssertNotNil(m.screenInUse, "still shown right after the call")
        m.receiveBusEvent(["topic": "screen.use", "data": ["task_id": "T4", "active": true, "app": "Notes", "tool": "mac.act"]])
        for _ in 0..<20 { await Task.yield() }
        XCTAssertEqual(m.screenInUse?.taskID, "T4", "the next call keeps it up")
        XCTAssertNil(m.screenInUse?.why, "no words of its own for this call")
        m.receiveBusEvent(["topic": "screen.use", "data": ["task_id": "T4", "active": false]])
        for _ in 0..<200 where m.screenInUse != nil { await Task.yield() }
        XCTAssertNil(m.screenInUse, "gone after the last call")
        XCTAssertFalse(m.untilBackHolds)
        m.receiveBusEvent(["topic": "screen.until_back", "data": ["state": "started"]])
        XCTAssertTrue(m.untilBackHolds)
        m.receiveBusEvent(["topic": "screen.until_back", "data": ["state": "ended", "why": "owner_input"]])
        XCTAssertFalse(m.untilBackHolds)
    }

    /// e1 §10b: `task.steered` names the message that steered it and his words; the change lands in the slip it changed.
    // decision: APP-1192
    func testASteerLandsInTheSlipItChanged() throws {
        let m = model("steer")
        let lead = working(m, task: "T2", requestID: "r-lead")
        var archive = m.conversation
        let change = UUID()
        archive.begin(id: change, request: "Make it 8:30 instead.", sources: [], date: Date())
        archive.turns[archive.turns.count - 1].requestID = "r-change"
        m.savedConversation = archive
        m.receiveBusEvent(["topic": "task.steered", "data": ["task_id": "T2", "revision": 2, "goal": "A table at 8:30",
                                                             "name": "A table for Thursday", "request_id": "r-change",
                                                             "said": "Make it 8:30 instead."]])
        XCTAssertEqual(m.conversation.turns.first { $0.id == lead }?.steers, ["Make it 8:30 instead."])
        XCTAssertEqual(m.conversation.turns.first { $0.id == change }?.steeredInto, "T2")
    }

    /// e1 §10: each card the worker can declare, in its exact shape, is read (marked as the worker's) with the facts
    /// its thing draws; e2 §1's picture card needs its id.
    // decision: APP-1192
    func testTheWorkersCardsAndAShownPictureAreRead() throws {
        let cards = try XCTUnwrap(ResultCard.list([
            ["type": "booking", "by": "worker", "place": "Lantern Kitchen", "when": "2026-12-10T20:00:00+00:00",
             "detail": "table for four", "foot": "Under Sam", "address": "14 Wharf Street", "url": "https://lanternkitchen.example/b",
             "site": "lanternkitchen.example"],
            ["type": "event", "kind": "calendar", "by": "worker", "what": "Dinner at Lantern Kitchen",
             "when": "2026-12-10T20:00:00+00:00", "end": "2026-12-10T22:00:00+00:00", "calendar": "Home", "detail": "Four people"],
            ["type": "call", "by": "worker", "recipient": "Northgrid Energy", "outcome": "They moved the reading to Friday",
             "said": "Asked to move the meter reading"],
            ["type": "refund", "by": "worker", "merchant": "Northgrid Energy", "amount": "£84.00",
             "detail": "To your card in 3 to 5 days", "reason": "Charged twice", "url": "https://northgrid.example/r"],
            ["type": "comparison", "by": "worker", "title": "Three desks", "pick": "Arc Desk", "reason": "Quiet motors"],
            ["type": "list", "by": "worker", "title": "For the signing", "items": ["The lease", "Your ID"]],
            ["type": "picture", "id": "pic-1", "from": "page", "site": "lanternkitchen.example", "line": "The page"],
            ["type": "picture", "from": "page", "line": "no id"],
        ]))
        XCTAssertEqual(cards.map(\.type), ["booking", "event", "call", "refund", "comparison", "list", "picture"])
        XCTAssertTrue(cards.dropLast().allSatisfy { $0.facts.by == "worker" })
        XCTAssertEqual(cards[0].place, "Lantern Kitchen")
        XCTAssertEqual(cards[0].facts.foot, "Under Sam")
        XCTAssertEqual(cards[1].facts.end, "2026-12-10T22:00:00+00:00")
        XCTAssertEqual(cards[2].facts.outcome, "They moved the reading to Friday")
        XCTAssertEqual(cards[3].merchant, "Northgrid Energy")
        XCTAssertEqual(cards[4].facts.pickName, "Arc Desk")
        XCTAssertEqual(cards[5].facts.items, ["The lease", "Your ID"])
        XCTAssertTrue(cards[6].isPictureFile)
        XCTAssertEqual(CardLayout.files(cards).map(\.type), ["picture"])
    }
}
