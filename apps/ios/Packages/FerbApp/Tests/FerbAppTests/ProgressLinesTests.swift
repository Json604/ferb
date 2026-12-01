#if canImport(UIKit)
import FerbAppModel
import FerbDesign
import FerbMobile
import Foundation
import SwiftUI
import XCTest
@testable import FerbAppUI

/// engine/fixtures/progress-lines (kb APP-1159, PHN-856): what a running task's turn shows live after each frame, which
/// FERB.app's, Android's and ferb-mobile's tests read too. Through the real phone library as a phone gets it: the Mac's
/// stored message and plan, then each frame on the watch (`{type: live}`, the answer as a `change`), and the chat rows
/// drawn from it. A live line the Mac shows and the phone drops fails here.
enum ProgressLines {
    static let root: [String: Any] = {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent() // FerbApp
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent() // repo
            .appendingPathComponent("engine/fixtures/progress-lines/lines.json")
        return (try? JSONSerialization.jsonObject(with: Data(contentsOf: url))) as? [String: Any] ?? [:]
    }()

    static var cases: [[String: Any]] { root["cases"] as? [[String: Any]] ?? [] }

    static func named(_ name: String) -> [String: Any] { cases.first { $0["name"] as? String == name } ?? [:] }

    private static func entry(_ id: String, _ pos: Int, _ kind: String, _ request: String, _ body: [String: Any], task: String?,
                              answers: String? = nil) -> [String: Any] {
        ["id": id, "conversation_id": "C1", "pos": pos, "seq": pos, "rev": 1, "kind": kind, "state": "done", "open": false,
         "request_id": request, "task_id": task ?? NSNull(), "approval_id": NSNull(), "ref": NSNull(),
         "answers": answers ?? NSNull(), "placement": kind == "answer" ? "inline" : NSNull(), "origin": NSNull(), "client_id": "phone-1",
         "submission_id": NSNull(), "journal_id": NSNull(), "created_at": "2026-01-02T09:00:00+00:00", "updated_at": "2026-01-02T09:00:00+00:00",
         "day": "2026-01-02", "body": body, "deleted": false]
    }

    /// The views after each step of `c` (the first one is before any frame).
    static func views(_ c: [String: Any]) throws -> [TranscriptView] {
        let request = c["request_id"] as? String ?? ""
        let task = c["task_id"] as? String ?? ""
        var plan = c["plan"] as? [String: Any] ?? [:]
        if var checklist = plan["checklist"] as? [String: Any] { checklist["task_id"] = task; plan["checklist"] = checklist }
        let mac = FixtureMac(FixtureConversation(file: "invented", scenario: "progress", conversation: "C1", entries: [
            entry("m1", 11, "message", request, ["text": "do it", "attachments": [String](), "hidden": [String]()], task: task),
            entry("p1", 12, "plan", request, plan, task: task),
        ]))
        let steps = (c["steps"] as? [[String: Any]] ?? []).map { step -> () -> Void in
            {
                if let answer = step["answer"] as? String {
                    let a = entry("a1", 13, "answer", request, ["from": "task", "text": answer, "status": "done", "verified": true,
                                                                "artifacts": [String](), "note": NSNull(), "lines": [String](), "cards": [[String: Any]]()],
                                  task: task, answers: "m1")
                    mac.sink?.frame(frameJson: Fixtures.write(["type": "change", "entry": a]))
                } else {
                    mac.sink?.frame(frameJson: Fixtures.write(["type": "live", "request_id": request, "frame": step["frame"] ?? [:]]))
                }
            }
        }
        return Array(try FixtureMac.transcripts(mac, after: steps).dropFirst())
    }
}

@MainActor
final class ProgressLinesTests: XCTestCase {
    // decision: APP-1159, PHN-856
    func testEveryLiveLineTheMacShowsThePhoneShowsAfterEachFrame() throws {
        XCTAssertGreaterThanOrEqual(ProgressLines.cases.count, 3)
        for c in ProgressLines.cases {
            let name = c["name"] as? String ?? "?"
            let steps = c["steps"] as? [[String: Any]] ?? []
            let views = try ProgressLines.views(c)
            XCTAssertEqual(views.count, steps.count, name)
            for (i, v) in views.enumerated() {
                let rows = ChatModel.rows(v)
                let line = rows.compactMap { row -> (String, Bool)? in
                    if case .line(let key, let text, _, let live) = row, key.hasSuffix(":line") { return (text, live) }
                    return nil
                }.first
                XCTAssertEqual(line?.0, steps[i]["line"] as? String, "\(name) step \(i): the turn's live line")
                if let line { XCTAssertTrue(line.1, "\(name) step \(i): drawn as the live line") }
                guard let want = steps[i]["checklist"] as? [[Any]] else { continue }
                let task = try XCTUnwrap(rows.compactMap { row -> ChatTask? in
                    if case .task(let t) = row, t.key.hasSuffix(":checklist") { return t }
                    return nil
                }.first, "\(name) step \(i): a checklist")
                XCTAssertEqual(task.parts.map { [$0.title, $0.detail ?? "∅"] },
                               want.map { [$0[0] as? String ?? "", $0[2] as? String ?? "∅"] }, "\(name) step \(i): the checklist's lines")
                XCTAssertEqual(task.done, steps[i]["done"] as? Int, "\(name) step \(i): its count")
                XCTAssertEqual(task.total, want.count)
            }
        }
    }

    /// Goldens (Screenshots/app/parity): a one-part task's line under its plan, and a two-step plan's checklist with its
    /// count, as FERB.app draws them (TaskLineFixtureTests).
    // decision: APP-1159, PHN-856
    func testGoldenTheLiveLineAndTheTwoStepChecklist() throws {
        let rig = Rig()
        defer { rig.tearDown() }
        let m = rig.model()
        for (name, at, golden) in [("one_part", 1, "progress-one-part"), ("two_steps", 4, "progress-two-steps")] {
            let rows = ChatModel.rows(try ProgressLines.views(ProgressLines.named(name))[at])
            let v = VStack(spacing: 12) { ForEach(rows) { ChatRowView(model: m, row: $0, today: chatDayOf(m.ui), olderLoading: false) } }
            let page = PhoneScreen(moment: .lab(22.5), glide: false) {
                v.padding(.horizontal, 16).padding(.top, 24).frame(maxHeight: .infinity, alignment: .top)
            }
            .frame(width: 402, height: 520)
            .environment(\.chatViewport, 700)
            .environment(\.cardClock, Date(timeIntervalSince1970: 1_767_340_800))
            .stillMotion()
            AppSnapshot.assert(page, size: CGSize(width: 402, height: 520), path: "app/parity/\(golden).png")
        }
    }
}
#endif
