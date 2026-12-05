import AppKit
import SwiftUI
import XCTest
@testable import FERBNotch
@testable import NotchCore
import FerbKit

/// What a request's card (slip) holds when it has little to say. The owner, 2026-12-05: "the acknowledgement texxt is not
/// showing at all, its just blank box", "what is this status unavaiblae and the empty adb installed???" (a stopped
/// request drew an empty card).
@MainActor
final class SlipBodyTests: XCTestCase {
    private func model(_ name: String) -> NotchModel {
        NotchModel(rpc: ScriptedRPC(), preferences: scratchDefaults("slip-body-\(name)"))
    }

    private func height(_ view: some View) -> CGFloat {
        let host = NSHostingView(rootView: view.frame(width: 360).environment(\.colorScheme, .dark))
        host.frame = CGRect(origin: .zero, size: host.fittingSize)
        host.layoutSubtreeIfNeeded()
        return host.fittingSize.height
    }

    private func turn(status: String?, answer: String = "") -> ConversationTurn {
        var archive = ConversationArchive()
        let id = UUID()
        archive.begin(id: id, request: "Tidy my Downloads folder.", sources: [])
        archive.bind(id: id, taskID: "T1")
        let ack = "I’ll sort your Downloads into folders by type."
        archive.showPlan(id: id, text: ack, details: ["task_id": "T1", "name": "Tidy Downloads", "plan_line": ack])
        if let status { archive.finish(id: id, answer: answer, status: status, artifacts: []) }
        return archive.turns[0]
    }

    /// A card whose only words are FERB's acknowledgement shows them: while it works and once it stopped with no answer.
    // decision: APP-1210
    func testACardWithOnlyItsAcknowledgementIsNeverEmpty() {
        let empty = SlipCard(title: "") { EmptyView() } foot: { EmptyView() }
        for status in [nil, "stopped", "cancelled"] {
            let model = model("ack-\(status ?? "working")")
            if status == nil { model.runningTasks["T1"] = "Tidy Downloads" }
            let slip = RequestSlip(turn: turn(status: status), answeredBelow: false, model: model)
            XCTAssertGreaterThan(height(slip), height(empty) + 12, "the acknowledgement is drawn (\(status ?? "working"))")
        }
    }

    /// The card's foot counts the sites the request reached, from the hosts its facts carry. Code's "Sites contacted:
    /// 2 sites" line is a count, not a host (the 2026-12-03 case, its shape with invented hosts: "3 sites" over an
    /// answer that reached 2).
    func testTheFootCountsOnlyTheSitesReached() throws {
        func entry(_ id: String, _ kind: String, _ pos: Int, task: String? = nil, placement: String? = nil,
                   answers: String? = nil, body: [String: Any]) -> [String: Any] {
            var row: [String: Any] = ["id": id, "kind": kind, "pos": pos, "seq": pos, "rev": 1, "state": "done",
                                      "request_id": "rA", "created_at": "2026-12-03T10:0\(pos):00Z", "body": body]
            if let task { row["task_id"] = task }
            if let placement { row["placement"] = placement }
            if let answers { row["answers"] = answers }
            return row
        }
        let ack = "I’m checking the library’s own pages."
        let archive = EntryFold.archive(json: [
            entry("mA", "message", 1, task: "TA", body: ["text": "Find the library’s new hours."]),
            entry("pA", "plan", 2, task: "TA", body: ["text": ack, "plan_line": ack, "name": "The library hours"]),
            entry("aA", "answer", 3, task: "TA", placement: "inline", answers: "mA",
                  body: ["text": "The new hours start on Monday.", "status": "done_unverified", "part": "answer",
                         "lines": ["Sites contacted: 2 sites"],
                         "cards": [["type": "link", "host": "citylibrary.example"],
                                   ["type": "link", "host": "events.example"]]]),
        ])
        let turn = try XCTUnwrap(archive.turns.first { $0.requestID == "rA" })
        XCTAssertEqual(model("sites").slipSites(turn), ["citylibrary.example", "events.example"])
    }
}
