import XCTest
@testable import NotchCore
@testable import FERBNotch

/// RUN-497: when the owner starts typing in FERB's chat, FERB.app tells the daemon (`runtimes.prepare`) so the front
/// door's runtime is ready before the message (ORCH-764's spare): once as the composer goes from empty to text, at most
/// once every 30 s, never for more typing or for clearing it.
@MainActor
final class TypingWordTests: XCTestCase {
    // decision: RUN-497, ORCH-781
    func testTheFirstLetterTellsTheDaemonOnceAndMoreTypingDoesNot() async throws {
        let rpc = ScriptedRPC()
        let model = NotchModel(rpc: rpc, preferences: scratchDefaults("TypingWord"))
        let start = Date()
        func type(_ text: String, at seconds: TimeInterval) {
            let before = model.session.draft
            model.session.draft = text
            model.ownerTyped(from: before, at: start.addingTimeInterval(seconds))
        }
        func told() async -> Int {
            for _ in 0..<50 { await Task.yield() }
            try? await Task.sleep(nanoseconds: 50_000_000)
            return rpc.calls.filter { $0.0 == "runtimes.prepare" }.count
        }
        type("w", at: 0)
        var count = await told()
        XCTAssertEqual(count, 1, "the first letter")
        type("wh", at: 1)
        type("what", at: 2)
        count = await told()
        XCTAssertEqual(count, 1, "more typing says nothing")
        type("", at: 3)
        type("a", at: 10)
        count = await told()
        XCTAssertEqual(count, 1, "cleared and typed again within 30 s: nothing")
        type("", at: 20)
        type(" ", at: 40)
        count = await told()
        XCTAssertEqual(count, 1, "a space alone isn't typing")
        type(" a", at: 41)
        count = await told()
        XCTAssertEqual(count, 2, "past 30 s, the next start tells it again")
        XCTAssertEqual(rpc.calls.last { $0.0 == "runtimes.prepare" }?.1["trigger"] as? String, "typing")
    }

    // decision: ORCH-781 — the owner opening FERB readies the front door too, named "opened"; typing and opening share
    // one 30 s limit
    func testOpeningFERBTellsTheDaemonOnceWithTypingWithinThirtySeconds() async throws {
        let rpc = ScriptedRPC()
        let model = NotchModel(rpc: rpc, preferences: scratchDefaults("OpenedWord"))
        func told() async -> [String] {
            for _ in 0..<50 { await Task.yield() }
            try? await Task.sleep(nanoseconds: 50_000_000)
            return rpc.calls.filter { $0.0 == "runtimes.prepare" }.compactMap { $0.1["trigger"] as? String }
        }
        model.ownerOpened()
        var said = await told()
        XCTAssertEqual(said, ["opened"])
        let before = model.session.draft
        model.session.draft = "hi"
        model.ownerTyped(from: before)
        said = await told()
        XCTAssertEqual(said, ["opened"], "typing right after opening says nothing more")
    }
}
