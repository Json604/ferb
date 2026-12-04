import XCTest
@testable import FERBNotch
@testable import NotchCore

/// A message sent while FERB can't be reached (the owner's redesign lab, re.notch.trouble "Offline, a message waits";
/// APP-1192): it stays dim with “Sends when FERB is back”, goes once the connection returns, once and in order, and if
/// it still can't go then it is said under it with Try again; nothing is sent twice or dropped silently.
@MainActor
final class OfflineSendTests: XCTestCase {
    /// A daemon that is down (its socket refuses) until `down` is false; then `chat.send` acks each message.
    final class DownRPC: DaemonRPCTransport, @unchecked Sendable {
        private let lock = NSLock()
        private var _down = true
        private var recorded: [(String, [String: Any])] = []
        var down: Bool { get { lock.withLock { _down } } set { lock.withLock { _down = newValue } } }
        var sends: [[String: Any]] { lock.withLock { recorded.filter { $0.0 == "chat.send" }.map(\.1) } }

        func call(_ method: String, params: [String: Any]) async throws -> [String: Any] {
            lock.withLock { recorded.append((method, params)) }
            if down { throw DaemonRPCError.unavailable }
            switch method {
            case "chat.attach": return ["session_id": "S1", "capabilities": ["input_paths"]]
            default: return ["ok": true]
            }
        }

        func stream(_ method: String, params: [String: Any]) -> AsyncThrowingStream<[String: Any], Error> {
            lock.withLock { recorded.append((method, params)) }
            let down = self.down
            return AsyncThrowingStream { continuation in
                if down {
                    continuation.finish(throwing: DaemonRPCError.unavailable)
                } else {
                    continuation.yield(["type": "ack", "request_id": "r-\(UUID().uuidString)", "text": "On it."])
                    continuation.finish()
                }
            }
        }
    }

    /// Lets the model's tasks run until `condition` holds (no real time: TEST-508).
    private func until(_ what: String, _ condition: () -> Bool) async throws {
        for _ in 0..<20_000 {
            if condition() { return }
            await Task.yield()
        }
        XCTFail("never happened: \(what)")
    }

    private func send(_ model: NotchModel, _ words: String) -> UUID? {
        model.session.draft = words
        model.startWork()
        return model.conversation.turns.last?.id
    }

    // decision: APP-1192, APP-577
    func testAMessageSentWhileFERBIsDownWaitsAndGoesOnceInOrderWhenItIsBack() async throws {
        let rpc = DownRPC()
        let model = NotchModel(rpc: rpc, preferences: scratchDefaults())
        model.reconnectWait = { _ in await Task.yield() }
        model.daemonLink.failed(unreachable: true)
        model.daemonLink.failed(unreachable: true)
        model.expand()

        let first = try XCTUnwrap(send(model, "Find a table for Thursday."))
        try await until("the first waits") { model.waitingTurns == [first] }
        XCTAssertTrue(model.sendingTurns.contains(first), "a waiting message stays dim")
        XCTAssertNil(model.unsentTurns[first], "it isn't said to have failed while it waits")
        let second = try XCTUnwrap(send(model, "And remind me to call Maya at 5."))
        try await until("the second waits behind it") { model.waitingTurns == [first, second] }
        XCTAssertEqual(rpc.sends.count, 0, "nothing reached a daemon that is down")

        // FERB is back: each goes once, the first first.
        rpc.down = false
        model.daemonLink.succeeded()
        try await until("both went") { model.waitingTurns.isEmpty && rpc.sends.count >= 2 }
        for _ in 0..<500 { await Task.yield() }       // nothing more goes after them
        XCTAssertEqual(rpc.sends.map { $0["text"] as? String },
                       ["Find a table for Thursday.", "And remind me to call Maya at 5."], "sent once each, in order")
        XCTAssertTrue(model.unsentTurns.isEmpty)
    }

    // decision: APP-1192
    func testAMessageThatStillCantGoWhenFERBIsBackFallsToTryAgain() async throws {
        let rpc = DownRPC()
        let model = NotchModel(rpc: rpc, preferences: scratchDefaults())
        model.reconnectWait = { _ in await Task.yield() }
        model.daemonLink.failed(unreachable: true)
        model.daemonLink.failed(unreachable: true)
        model.expand()
        let id = try XCTUnwrap(send(model, "Collect this week’s invoices."))
        try await until("it waits") { model.waitingTurns == [id] }
        // The link reads as back, but the daemon still refuses: one more try, then the line with Try again.
        model.daemonLink.succeeded()
        try await until("it is said under the message") { model.unsentTurns[id] != nil }
        XCTAssertTrue(model.waitingTurns.isEmpty)
        XCTAssertFalse(model.sendingTurns.contains(id))
        XCTAssertEqual(model.unsentTurns[id], FixWords.submitNotSent)
    }
}
