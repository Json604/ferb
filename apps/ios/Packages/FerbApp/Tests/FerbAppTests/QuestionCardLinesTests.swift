#if canImport(UIKit)
import FerbAppModel
import FerbMobile
import Foundation
import XCTest
@testable import FerbAppUI

/// engine/fixtures/question-cards (kb PHN-855): every kind of question FERB.app draws, with the lines its card shows at
/// the end of the chat. A question reaches the phone as it does live: its entry as the store keeps it (only `stored`)
/// and the Mac's status (the approval, the running tasks). FERB.app's, Android's and ferb-mobile's tests read the same
/// file, so a line the Mac shows and a phone leaves out fails.
enum QuestionCards {
    static let root: [String: Any] = {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent() // FerbApp
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent() // repo
            .appendingPathComponent("engine/fixtures/question-cards/cards.json")
        return (try? JSONSerialization.jsonObject(with: Data(contentsOf: url))) as? [String: Any] ?? [:]
    }()

    static var cases: [[String: Any]] { root["cases"] as? [[String: Any]] ?? [] }

    static func named(_ name: String) -> [String: Any] { cases.first { $0["name"] as? String == name } ?? [:] }

    static func expected(_ c: [String: Any]) -> [[String]] { c["lines"] as? [[String]] ?? [] }

    private static func json(_ v: Any) -> String {
        String(data: try! JSONSerialization.data(withJSONObject: v, options: [.sortedKeys]), encoding: .utf8)!
    }

    /// The question as the phone's chat holds it: the transcript's entry merged with the Mac's status, with its title.
    static func question(_ c: [String: Any]) -> Question {
        let approval = c["approval"] as? [String: Any] ?? [:]
        let id = approval["approval_id"] as? String ?? ""
        let kind = approval["kind"] as? String ?? ""
        let secret = Question.secretKinds.contains(kind)
        // the entry as the store keeps it (ferb-core QuestionBody): the approval's stored fields, whether it is hidden
        var body: [String: Any] = ["secret": secret, "answer": NSNull()]
        for k in root["stored"] as? [String] ?? [] { if let v = approval[k] { body[k] = v } }
        let taskId = approval["task_id"] as? String
        let item = QuestionItem(entry: "e-\(id)", approvalId: id, requestId: "r-1", taskId: taskId, state: "open", open: true,
                                bodyJson: json(body), shown: "end_of_chat", row: nil)
        let own = Question.ownChecks.contains(approval["capability"] as? String ?? "")
        let asked = StatusQuestion(approvalId: id, kind: kind, capability: approval["capability"] as? String, taskId: taskId,
                                   reason: approval["reason"] as? String ?? "", options: approval["options"] as? [String] ?? [], held: false,
                                   needs: QuestionNeeds(canAnswer: true, needsUnlock: secret || own, hidden: secret, fingerprint: false,
                                                        challenge: secret || own ? "ch-1" : nil, problem: nil, untilBack: false),
                                   words: questionShown(bodyJson: json(approval)))
        let running = (c["running"] as? [[String: Any]] ?? []).map {
            StatusTask(taskId: $0["task_id"] as? String ?? "", name: $0["name"] as? String ?? "", goal: $0["goal"] as? String ?? "",
                       startedAt: nil, held: false)
        }
        let status = PhoneStatus(locked: false, words: true, stopped: false, questions: [asked], running: running, results: [], screenUse: nil)
        return Questions.withContext(Questions.merged(Questions.open([item]), status), status, [])[0]
    }
}

final class QuestionCardLinesTests: XCTestCase {
    // decision: PHN-855, PHN-739
    func testEveryKindOfQuestionHasTheMacsLinesInTheMacsOrder() {
        XCTAssertGreaterThanOrEqual(QuestionCards.cases.count, 12)
        for c in QuestionCards.cases {
            let q = QuestionCards.question(c)
            XCTAssertEqual(q.lines.map { [$0.role, $0.text] }, QuestionCards.expected(c), c["name"] as? String ?? "?")
        }
    }

    /// The box lays out every line: each of them is in exactly one of its parts, in order.
    // decision: PHN-855
    @MainActor
    func testTheBoxLaysOutEveryLine() {
        for c in QuestionCards.cases {
            let lines = QuestionCards.question(c).lines
            let head = lines.prefix { QuestionCard.headRoles.contains($0.role) }
            let laid = head.map(\.text) + QuestionCard.parts(Array(lines.dropFirst(head.count))).flatMap { part -> [String] in
                switch part {
                case .line(let l): return [l.text]
                case .options(let labels): return labels
                case .buttons(let decline, let send): return [decline, send].compactMap { $0 }
                }
            }
            XCTAssertEqual(laid, lines.map(\.text), c["name"] as? String ?? "?")
        }
    }
}
#endif
