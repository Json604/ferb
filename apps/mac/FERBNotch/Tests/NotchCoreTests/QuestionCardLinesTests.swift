import AppKit
import SwiftUI
import XCTest
@testable import FERBNotch
@testable import NotchCore

/// kb PHN-855 (owner 2026-12-01, the password card: "Why tf you cant keep these devices aligned???"): every kind of
/// question FERB.app draws, with the lines its card shows at the end of the chat, is in
/// engine/fixtures/question-cards/cards.json; Android's and the iPhone's tests read the same file through their own
/// path, so a line the Mac shows and a phone leaves out fails there. Here: the Mac's card is those lines, in order.
@MainActor
final class QuestionCardLinesTests: XCTestCase {
    static func cards() throws -> [String: Any] {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let data = try Data(contentsOf: repo.appendingPathComponent("engine/fixtures/question-cards/cards.json"))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    /// The card as ApprovalView draws it for `case`: the daemon's approval, and the task's title from the running
    /// tasks chat.status lists, as FERB.app keeps them.
    private func lines(_ c: [String: Any], model: NotchModel) throws -> [QuestionLine] {
        let approval = try XCTUnwrap(DaemonApproval(try XCTUnwrap(c["approval"] as? [String: Any])))
        let running = c["running"] as? [[String: Any]] ?? []
        model.runningTasks = Dictionary(running.compactMap { row in
            (row["task_id"] as? String).map { ($0, NotchModel.heading(row)) }
        }, uniquingKeysWith: { _, last in last })
        return approval.cardLines(context: model.questionContext(approval))
    }

    // decision: PHN-855, PHN-739
    func testEveryKindOfQuestionIsTheFixturesLinesInItsOrder() throws {
        let model = NotchModel(rpc: ScriptedRPC(), preferences: scratchDefaults("ferb-question-cards"))
        let cases = try XCTUnwrap(Self.cards()["cases"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(cases.count, 12)
        for c in cases {
            let name = c["name"] as? String ?? "?"
            let want = try XCTUnwrap(c["lines"] as? [[String]]).map { pair -> QuestionLine in
                QuestionLine(QuestionLine.Role(rawValue: pair[0]) ?? { XCTFail("\(name): role \(pair[0])"); return .detail }(), pair[1])
            }
            let got = try lines(c, model: model)
            XCTAssertEqual(got.map { [$0.role.rawValue, $0.text] }, want.map { [$0.role.rawValue, $0.text] }, name)
            // the view lays out every line: each line is in exactly one of its parts, in order
            let laid = CardPart.of(got).flatMap { part -> [String] in
                switch part {
                case .line(let l, _): return [l.text]
                case .options(let labels, _): return labels
                case .buttons(let decline, let send, _): return [decline, send].compactMap { $0 }
                }
            }
            XCTAssertEqual(laid, got.map(\.text), name)
        }
    }

    /// In a card row (APP-300) the row is the card: no header and no task's title, the rest as at the end of the chat.
    // decision: PHN-855
    func testInARowTheCardLeavesOutOnlyTheHeaderAndTheTasksTitle() throws {
        let model = NotchModel(rpc: ScriptedRPC(), preferences: scratchDefaults("ferb-question-cards-row"))
        for c in try XCTUnwrap(Self.cards()["cases"] as? [[String: Any]]) {
            let approval = try XCTUnwrap(DaemonApproval(try XCTUnwrap(c["approval"] as? [String: Any])))
            let end = try lines(c, model: model)
            XCTAssertEqual(approval.cardLines(context: "x", inRow: true), end.filter { $0.role != .header && $0.role != .context })
        }
    }

    /// FERB_QUESTION_SHOTS=<folder>: the private-input card at the end of the chat, drawn to `mac-question-secret.png`
    /// there to look at beside the phones' goldens (not compared: the Mac has no pixel goldens).
    func testDrawTheSecretCardForLooking() throws {
        guard let folder = ProcessInfo.processInfo.environment["FERB_QUESTION_SHOTS"], !folder.isEmpty else {
            throw XCTSkip("FERB_QUESTION_SHOTS")
        }
        let model = NotchModel(rpc: ScriptedRPC(), preferences: scratchDefaults("ferb-question-cards-shot"))
        let cases = try XCTUnwrap(Self.cards()["cases"] as? [[String: Any]])
        for name in ["secret", "sink"] {
            let c = try XCTUnwrap(cases.first { $0["name"] as? String == name })
            _ = try lines(c, model: model)
            let approval = try XCTUnwrap(DaemonApproval(try XCTUnwrap(c["approval"] as? [String: Any])))
            let size = CGSize(width: ChatSide.width + 40, height: name == "secret" ? 330 : 430)
            let root = ApprovalView(model: model, approval: approval).frame(width: ChatSide.width).padding(20)
                .frame(width: size.width, height: size.height, alignment: .topLeading)
                .background(Color.black).environment(\.colorScheme, .dark)
            let host = NSHostingView(rootView: root)
            host.appearance = NSAppearance(named: .darkAqua)
            host.frame = CGRect(origin: .zero, size: size)
            let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: true)
            window.appearance = NSAppearance(named: .darkAqua)
            window.contentView = host
            for _ in 0..<4 { host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            try XCTUnwrap(rep.representation(using: .png, properties: [:]))
                .write(to: URL(fileURLWithPath: folder).appendingPathComponent("mac-question-\(name).png"))
        }
    }
}
