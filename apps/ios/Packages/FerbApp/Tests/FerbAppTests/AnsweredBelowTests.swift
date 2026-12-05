#if canImport(UIKit)
@testable import FerbAppModel
import FerbCore
import FerbDesign
import FerbMobile
import SwiftUI
import XCTest
@testable import FerbAppUI

/// An answer that came after a later message (APP-580): it goes below, quoting his message, and where it would have been
/// the chat says "Answered below" in one quiet grey line under his words, as before the redesign and as FERB.app does;
/// never a request's slip holding only that line (the owner, 2026-12-05; Android: AnsweredBelowShotsTest). With
/// `FERB_LAB_SHOTS` set it also writes the chat as the phone draws it.
@MainActor
final class AnsweredBelowTests: XCTestCase {
    private var pos = 10

    private func entry(_ id: String, _ kind: String, _ request: String, _ body: [String: Any], task: String? = nil,
                       answers: String? = nil, below: Bool = false) -> [String: Any] {
        pos += 1
        return ["id": id, "conversation_id": "C1", "pos": pos, "seq": pos, "rev": 1, "kind": kind, "state": "done", "open": false,
                "request_id": request, "task_id": task ?? NSNull(), "approval_id": NSNull(), "ref": NSNull(),
                "answers": answers ?? NSNull(), "placement": kind == "answer" ? (below ? "below" : "inline") : NSNull(), "origin": NSNull(),
                "client_id": "phone-1", "submission_id": NSNull(), "journal_id": NSNull(), "created_at": "2026-01-02T09:00:00+00:00",
                "updated_at": "2026-01-02T09:00:00+00:00", "day": "2026-01-02", "body": body, "deleted": false]
    }

    private func said(_ id: String, _ request: String, _ text: String, task: String? = nil) -> [String: Any] {
        entry(id, "message", request, ["text": text, "attachments": [String](), "hidden": [String]()], task: task)
    }

    private func answer(_ id: String, _ request: String, _ of: String, _ text: String, task: String? = nil, below: Bool = false) -> [String: Any] {
        entry(id, "answer", request, ["from": task == nil ? "chat" : "task", "text": text, "status": "done", "verified": false,
                                      "artifacts": [String](), "note": NSNull(), "lines": [String](), "cards": [[String: Any]]()],
              task: task, answers: of, below: below)
    }

    /// The owner's chat of 2026-12-05 in invented words: his answer to FERB's question, answered after a later message.
    private func view(task: Bool) throws -> TranscriptView {
        let t1: String? = task ? "t-1" : nil
        var entries = [said("m0", "r0", "is the second example in that talk true too?"),
                       answer("a0", "r0", "m0", "Which example do you mean: the one shown in the talk, or a different one?"),
                       said("m1", "r1", "yes that one", task: t1)]
        if task {
            entries.append(entry("p1", "plan", "r1", ["text": "I'll look into it.", "plan_line": "I'll look into it.", "lines": [String](),
                                                      "name": "Check the example"], task: t1))
        }
        entries += [said("m2", "r2", "don't open the book. just search"),
                    answer("a2", "r2", "m2", "Got it."),
                    answer("a1", "r1", "m1", "**Mostly, yes.** The example in the talk is real, but it is told more neatly than it happened.\n\n"
                           + "- The first part matches what was written at the time.\n- The ending was added later.\n\n"
                           + "So it is fair as a story, but not word for word.", task: t1, below: true)]
        return try FixtureMac.transcript(FixtureMac(FixtureConversation(file: "invented", scenario: "answered-below", conversation: "C1", entries: entries)))
    }

    private func shown(_ v: TranscriptView) -> [ChatRow] { Requests.group(ChatModel.rows(v), Requests.of(v)) }

    /// A task whose answer went below is no slip: "Answered below" stays one line under his words.
    // decision: APP-580
    func testATaskAnsweredBelowIsOneLineUnderHisWordsNotASlip() throws {
        let rows = shown(try view(task: true))
        write("answered-below--task", rows)
        XCTAssertFalse(rows.contains { $0.key == "m1:slip" })
        let keys = rows.map(\.key)
        let below = try XCTUnwrap(keys.firstIndex(of: "m1:below"))
        XCTAssertGreaterThan(below, try XCTUnwrap(keys.firstIndex(of: "m1")))
        XCTAssertLessThan(below, try XCTUnwrap(keys.firstIndex(of: "m2")))
        // the answer below quotes his words
        XCTAssertTrue(rows.contains { if case .line(let k, let t, _, _) = $0 { return k.hasSuffix(":quote") && t == "↩ yes that one" } else { return false } })
    }

    // decision: APP-580
    func testAReplyAnsweredBelowIsOneLineUnderHisWords() throws {
        let rows = shown(try view(task: false))
        write("answered-below--reply", rows)
        XCTAssertTrue(rows.contains { if case .line(let k, let t, _, _) = $0 { return k == "m1:below" && t == "Answered below" } else { return false } })
    }

    private func write(_ name: String, _ rows: [ChatRow]) {
        guard let folder = ProcessInfo.processInfo.environment["FERB_LAB_SHOTS"].map({ URL(fileURLWithPath: $0) }) else { return }
        let rig = Rig()
        defer { rig.tearDown() }
        let m = rig.model()
        let content = PhoneScreen(moment: .lab(21.5), glide: false) {
            RequestSamples.chat {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, r in ChatRowView(model: m, row: r, today: 0, olderLoading: false) }
            } foot: { PhoneComposer(placeholder: L.s("chat_placeholder")) }
        }
            .frame(width: PhoneInsets.labSize.width, height: PhoneInsets.labSize.height).stillMotion()
            .environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: AnyView(content))
        renderer.proposedSize = ProposedViewSize(PhoneInsets.labSize)
        renderer.scale = 2
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = renderer.uiImage?.pngData() { try? data.write(to: folder.appendingPathComponent(name + ".png")) }
    }
}
#endif
