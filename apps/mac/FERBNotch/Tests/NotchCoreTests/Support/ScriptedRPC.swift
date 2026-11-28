import Foundation
import NotchCore

/// A daemon fake for the setup window and notification tests: canned replies per method, scripted failures, the events
/// a stream yields, and every call recorded with its params.
final class ScriptedRPC: DaemonRPCTransport, @unchecked Sendable {
    private let recorded = RecordedCalls()
    var calls: [(String, [String: Any])] { recorded.all }
    // Every piece of scripted state lives behind `lock`: a test changes it on its own thread while calls arrive from
    // the app's tasks (an unlocked write beside a locked read corrupted a dictionary and crashed full runs twice).
    private var _replies: [String: [String: Any]] = [:]
    private var _failures: [String: Error] = [:]
    private var _failFirst: [String: Int] = [:]
    private var _events: [String: [[String: Any]]] = [:]
    private var _queued: [String: [[String: Any]]] = [:]
    private var _waits: [String: Int] = [:]
    private var _onCall: ((String) -> Void)?
    private var _heldStreams: Set<String> = []

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    var replies: [String: [String: Any]] {
        get { locked { _replies } }
        set { locked { _replies = newValue } }
    }
    var failures: [String: Error] {
        get { locked { _failures } }
        set { locked { _failures = newValue } }
    }
    /// The first N calls of a method fail (the daemon not answering yet), then it answers; set before the run.
    var failFirst: [String: Int] {
        get { locked { _failFirst } }
        set { locked { _failFirst = newValue } }
    }
    var events: [String: [[String: Any]]] {
        get { locked { _events } }
        set { locked { _events = newValue } }
    }
    /// Replies given in order before `replies` answers (L34 E: a page, then the next; a preview, then the delete).
    var queued: [String: [[String: Any]]] {
        get { locked { _queued } }
        set { locked { _queued = newValue } }
    }
    /// The wait each caller asked for, by method (`call(_:params:wait:)`).
    var waits: [String: Int] { locked { _waits } }

    func queue(_ method: String, _ items: [[String: Any]]) { locked { _queued[method, default: []] += items } }

    func call(_ method: String, params: [String: Any], wait seconds: Int) async throws -> [String: Any] {
        locked { _waits[method] = seconds }
        return try await call(method, params: params)
    }

    /// Runs as each call arrives, before it is answered (a test changes what the daemon reads from then on).
    var onCall: ((String) -> Void)? {
        get { locked { _onCall } }
        set { locked { _onCall = newValue } }
    }

    func call(_ method: String, params: [String: Any]) async throws -> [String: Any] {
        recorded.append(method, params)
        onCall?(method)
        // Calls arrive from several tasks at once: the scripted state is read and changed under the lock.
        lock.lock()
        defer { lock.unlock() }
        if let left = _failFirst[method], left > 0 {
            _failFirst[method] = left - 1
            throw DaemonRPCError.invalidResponse
        }
        if var next = _queued[method], !next.isEmpty {
            let reply = next.removeFirst()
            _queued[method] = next
            return reply
        }
        if let failure = _failures[method] { throw failure }
        return _replies[method] ?? ["ok": true]
    }

    /// Streams that stay open after their `events` until `endStream` (a task still running).
    var heldStreams: Set<String> {
        get { locked { _heldStreams } }
        set { locked { _heldStreams = newValue } }
    }
    private var open: [String: [AsyncThrowingStream<[String: Any], Error>.Continuation]] = [:]
    private let lock = NSLock()

    func stream(_ method: String, params: [String: Any]) -> AsyncThrowingStream<[String: Any], Error> {
        recorded.append(method, params)
        let (items, held) = locked { (_events[method] ?? [], _heldStreams.contains(method)) }
        return AsyncThrowingStream { continuation in
            for item in items { continuation.yield(item) }
            if held {
                self.lock.lock()
                self.open[method, default: []].append(continuation)
                self.lock.unlock()
            } else {
                continuation.finish()
            }
        }
    }

    /// Ends every open `method` stream after yielding `events`.
    func endStream(_ method: String, with events: [[String: Any]] = []) {
        lock.lock()
        let waiting = open.removeValue(forKey: method) ?? []
        lock.unlock()
        for continuation in waiting {
            for event in events { continuation.yield(event) }
            continuation.finish()
        }
    }

    func methods() -> [String] { calls.map(\.0) }
    func params(of method: String) -> [[String: Any]] { calls.filter { $0.0 == method }.map(\.1) }
}
