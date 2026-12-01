import AppKit
import SwiftUI
import XCTest
@testable import FERBNotch
@testable import NotchCore

/// Owner 2026-12-01 (APP-1159, "A and B"): "theres no live update for thigns, rihgt??? … if i dont see ht elive preview box
/// i really dont knwo wtf is happenign". A: every running task says what it does now under its plan, in code's words
/// from its tool calls (APP-718's line), a one-part task included; B: a plan of two or more steps shows them countable
/// (APP-894's checklist). engine/fixtures/progress-lines holds what the turn shows after each frame; ferb-mobile's,
/// Android's and the iPhone's tests read the same file, so a live line the Mac shows and a phone drops fails there.
/// Here through FERB.app's own pipeline (`receiveChatEvent`, the bus's `task.progress`). With FERB_PROGRESS_SHOTS
/// naming a folder, the open notch is drawn there as PNGs for the owner's review (never his screen).
@MainActor
final class TaskLineFixtureTests: XCTestCase {
    static func fixture() throws -> [String: Any] {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let data = try Data(contentsOf: repo.appendingPathComponent("engine/fixtures/progress-lines/lines.json"))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    static func cases() throws -> [[String: Any]] { try XCTUnwrap(fixture()["cases"] as? [[String: Any]]) }

    private func makeModel(_ name: String) -> NotchModel {
        NotchModel(rpc: ScriptedRPC(), preferences: scratchDefaults("TaskLine-" + name))
    }

    /// The owner's message, its ack and the case's plan event, as the stream carries them.
    private func start(_ c: [String: Any], in model: NotchModel, request text: String = "do it") -> UUID {
        model.session.draft = text
        let id = model.session.beginWork()!
        model.conversation.begin(id: id, request: text, sources: [])
        model.session.draft = ""
        let request = c["request_id"] as? String ?? ""
        model.receiveChatEvent(["type": "ack", "request_id": request, "text": "", "message": text], localID: id)
        var plan = c["plan"] as? [String: Any] ?? [:]
        plan["type"] = "plan"
        plan["request_id"] = request
        plan["task_id"] = c["task_id"]
        model.receiveChatEvent(plan, localID: id)
        return id
    }

    /// One fixture step: a frame on the turn's stream, or the task's answer.
    private func apply(_ step: [String: Any], _ c: [String: Any], to id: UUID, in model: NotchModel) {
        let request = c["request_id"] as? String ?? ""
        if let answer = step["answer"] as? String {
            model.receiveChatEvent(["type": "outcome", "request_id": request, "task_id": c["task_id"] ?? "",
                                    "status": "done", "answer": answer], localID: id)
        } else {
            var frame = step["frame"] as? [String: Any] ?? [:]
            frame["request_id"] = request
            model.receiveChatEvent(frame, localID: id)
        }
    }

    private func turn(_ id: UUID, _ model: NotchModel) -> ConversationTurn {
        model.conversation.turns.first { $0.id == id }!
    }

    // decision: APP-1159, PHN-856
    func testEveryLiveLineTheFixtureNamesAfterEachFrame() throws {
        let cases = try Self.cases()
        XCTAssertGreaterThanOrEqual(cases.count, 3)
        for c in cases {
            let name = c["name"] as? String ?? "?"
            let model = makeModel(name)
            let id = start(c, in: model)
            for (i, step) in (c["steps"] as? [[String: Any]] ?? []).enumerated() {
                apply(step, c, to: id, in: model)
                let shown = turn(id, model)
                XCTAssertEqual(shown.shownLiveLine?.text, step["line"] as? String, "\(name) step \(i): the turn's live line")
                guard let want = step["checklist"] as? [[Any]] else { continue }
                let checklist = try XCTUnwrap(shown.checklist, "\(name): a two-step plan shows its checklist")
                let lines = StepChecklistView.lines(checklist, live: true, model: model)
                XCTAssertEqual(lines.map { [$0.step.label, $0.kind.rawValue, $0.words ?? "∅"] },
                               want.map { [$0[0] as? String ?? "", $0[1] as? String ?? "", $0[2] as? String ?? "∅"] },
                               "\(name) step \(i): the checklist's lines")
                XCTAssertEqual(lines.filter { $0.kind == .done }.count, step["done"] as? Int, "\(name) step \(i): its count")
            }
        }
    }

    /// The bus's `task.progress` (the only copy for a turn whose stream ended, or another device's turn) draws the same
    /// line; a card's row keeps its own line and the turn draws none. Nothing of it is saved.
    // decision: APP-1159
    func testTheBusLineIsTheSameAndNothingLiveIsSaved() throws {
        let c = try XCTUnwrap(Self.cases().first { $0["name"] as? String == "one_part" })
        let model = makeModel("bus")
        let id = start(c, in: model)
        XCTAssertNil(turn(id, model).shownLiveLine, "nothing said yet: no line")
        model.receiveBusEvent(["topic": "task.progress", "data": ["task_id": "tk-cpu", "step_task_id": "tk-cpu.worker",
                                                                  "text": "starting a command",
                                                                  "started_at": "2026-01-02T09:00:01+00:00"]])
        XCTAssertEqual(turn(id, model).shownLiveLine?.text, "Starting a command")
        XCTAssertTrue(turn(id, model).shownLiveLine?.task == true)
        let saved = try JSONDecoder().decode(ConversationArchive.self,
            from: XCTUnwrap(model.preferences.data(forKey: "FERBConversationArchive")))
        XCTAssertNil(saved.turns.first?.liveLine, "live state is never saved")
        // another task's line never lands here
        model.receiveBusEvent(["topic": "task.progress", "data": ["task_id": "tk-other", "text": "reading notes.md"]])
        XCTAssertEqual(turn(id, model).shownLiveLine?.text, "Starting a command")
    }

    /// The open notch after each state, for the owner (FERB_PROGRESS_SHOTS): the one-part task's line as it changes,
    /// and the two-step plan's checklist.
    // decision: APP-1159
    func testDrawTheStatesForLooking() async throws {
        guard let folder = ProcessInfo.processInfo.environment["FERB_PROGRESS_SHOTS"], !folder.isEmpty else {
            throw XCTSkip("FERB_PROGRESS_SHOTS")
        }
        let probe = TranscriptScrollProbeTests()
        for (name, text, upto) in [("one_part", "run a CPU stress test for a minute", [0, 1, 4, 6]),
                                   ("two_steps", "download this month's statement from the portal", [1, 4])] {
            var c = try XCTUnwrap(Self.cases().first { $0["name"] as? String == name })
            if ProcessInfo.processInfo.environment["FERB_PROGRESS_BEFORE"] != nil, var plan = c["plan"] as? [String: Any] {
                plan["checklist"] = nil             // before APP-1159 a two-step plan came with no checklist
                c["plan"] = plan
            }
            let model = makeModel("shot-" + name)
            let id = start(c, in: model, request: text)
            let (host, window) = WaitingLineTests.host(model: model)
            let steps = c["steps"] as? [[String: Any]] ?? []
            var done = 0
            for last in upto {
                while done <= last { apply(steps[done], c, to: id, in: model); done += 1 }
                for _ in 0..<4 { await probe.settle(host) }
                try await Task.sleep(nanoseconds: 350_000_000)
                await probe.settle(host)
                let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: rep)
                try XCTUnwrap(rep.representation(using: .png, properties: [:]))
                    .write(to: URL(fileURLWithPath: folder).appendingPathComponent("mac-\(name)-\(last).png"))
            }
            withExtendedLifetime(window) {}
        }
    }
}
