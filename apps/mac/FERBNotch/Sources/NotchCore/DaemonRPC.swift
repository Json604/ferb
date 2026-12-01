import Foundation
import Darwin
import os

/// Owner-authenticated local transport. Request bodies (including secrets) are never logged or persisted.
public protocol DaemonRPCTransport {
    func call(_ method: String, params: [String: Any]) async throws -> [String: Any]
    /// A call whose reply may take longer than the usual 10 s (L35: a long task's report), waiting up to `seconds`.
    func call(_ method: String, params: [String: Any], wait seconds: Int) async throws -> [String: Any]
    func stream(_ method: String, params: [String: Any]) -> AsyncThrowingStream<[String: Any], Error>
}

extension DaemonRPCTransport {
    public func call(_ method: String, params: [String: Any], wait seconds: Int) async throws -> [String: Any] {
        try await call(method, params: params)
    }
}

public final class DaemonRPC: DaemonRPCTransport, @unchecked Sendable {
    /// What the daemon's XPC service must meet on every message (DMN-624): read once from this app's own signature (its
    /// Developer ID team) or its agent app's designated requirement; nil outside a packaged FERB.app (a development
    /// build, the tests, the playground), which then always uses the socket.
    public static let xpcRequirement: String? = {
        let bundle = Bundle.main.bundleURL
        guard bundle.pathExtension == "app" else { return nil }
        return DaemonXPC.daemonRequirement(
            team: DaemonXPC.ownTeam(),
            designated: DaemonXPC.designatedRequirement(of: bundle.appendingPathComponent("Contents/Helpers/FERB.app")))
    }()

    public let socketPath: String
    /// FERB's own socket in the account's home: only a connection meant for it may go over XPC instead (DMN-624), never
    /// one a test or the playground points elsewhere.
    public static let homeSocket = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ferb/run/ferb.sock").path
    public init(socketPath: String = DaemonRPC.homeSocket) {
        self.socketPath = socketPath
    }

    public func call(_ method: String, params: [String: Any] = [:]) async throws -> [String: Any] {
        try await call(method, params: params, wait: UnixRPCConnection.replyWait)
    }

    /// One connection per call. A caller's cancellation (a preview loop stopped) closes the call's connection at once:
    /// the daemon ends the call (a capture nobody waits for, DMN-403) and the thread blocked on its reply is freed,
    /// instead of both lasting up to the reply wait. A call slower than `slowCall` is logged by phase (queued, connect
    /// and hello, reply), with its method only, never its parameters (journal 66: an answer stayed out over 15 s and
    /// nothing recorded where).
    public func call(_ method: String, params: [String: Any], wait seconds: Int) async throws -> [String: Any] {
        let cancellation = StreamCancellation()
        let asked = DispatchTime.now()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async { [socketPath] in
                    let started = DispatchTime.now()
                    var connected = started
                    defer {
                        RPCTimings.note(method, asked: asked, started: started, connected: connected, ended: .now())
                    }
                    do {
                        let connection = try UnixRPCConnection(path: socketPath, wait: seconds)
                        defer { connection.close() }
                        connected = .now()
                        cancellation.attach(connection)
                        continuation.resume(returning: try connection.call(method, params: params))
                    } catch { continuation.resume(throwing: error) }
                }
            }
        } onCancel: {
            cancellation.cancel()
        }
    }

    public func stream(_ method: String, params: [String: Any] = [:]) -> AsyncThrowingStream<[String: Any], Error> {
        let cancellation = StreamCancellation()
        return AsyncThrowingStream { continuation in
            continuation.onTermination = { _ in cancellation.cancel() }
            DispatchQueue.global(qos: .utility).async { [socketPath] in
                do {
                    let connection = try UnixRPCConnection(path: socketPath)
                    defer { connection.close() }
                    cancellation.attach(connection)
                    try connection.stream(method, params: params) { continuation.yield($0) }
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
        }
    }
}

/// A call's time in its phases (`call`): logged only past `slowCall`, by method name.
enum RPCTimings {
    static let slowCall: Double = 3
    private static let log = Logger(subsystem: "com.ferb.FERB", category: "rpc")

    static func seconds(_ from: DispatchTime, _ to: DispatchTime) -> Double {
        Double(to.uptimeNanoseconds &- from.uptimeNanoseconds) / 1_000_000_000
    }

    static func note(_ method: String, asked: DispatchTime, started: DispatchTime, connected: DispatchTime,
                     ended: DispatchTime) {
        let total = seconds(asked, ended)
        guard total >= slowCall else { return }
        let queued = seconds(asked, started), hello = seconds(started, connected), reply = seconds(connected, ended)
        log.notice("slow call \(method, privacy: .public): \(total, format: .fixed(precision: 2)) s (queued \(queued, format: .fixed(precision: 2)) s, connect and hello \(hello, format: .fixed(precision: 2)) s, reply \(reply, format: .fixed(precision: 2)) s)")
    }
}

private final class StreamCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var connection: UnixRPCConnection?
    private var cancelled = false
    func attach(_ connection: UnixRPCConnection) {
        lock.lock(); defer { lock.unlock() }
        self.connection = connection
        if cancelled { connection.interrupt() }
    }
    func cancel() {
        lock.lock(); defer { lock.unlock() }
        cancelled = true
        connection?.interrupt()
    }
}

public enum DaemonRPCError: LocalizedError {
    /// `remote`: FERB's own words and its error code (server.py: -32004 a refusal, -32005 a FERB.app-only method called
    /// by another program, -32001 not allowed, -32601 no such method), so the app decides by the code (step 8e).
    /// `notFERBService`: the service FERB.app reached over XPC isn't FERB's own signed daemon (DMN-624).
    case unavailable, disconnected, invalidResponse, pathTooLong, internalFault, remote(String, code: Int = -32004),
         notFERBService
    public var errorDescription: String? {
        switch self {
        case .unavailable: return "FERB isn't running. Choose Restart FERB in FERB's menu bar."
        case .disconnected: return "Connection to FERB was interrupted. Tasks already started keep running."
        case .invalidResponse: return "FERB returned an invalid response."
        case .pathTooLong: return "The FERB socket path is too long."
        case .internalFault: return "FERB hit an internal error."
        case .remote(let message, _): return message
        case .notFERBService: return XPCCutover.notFERBNotice
        }
    }

    /// The daemon's error code of a remote refusal.
    public var code: Int? {
        if case .remote(_, let code) = self { return code }
        return nil
    }
}

private final class UnixRPCConnection: @unchecked Sendable {
    private var descriptor: Int32
    private var nextID = 0
    private var buffered = RPCLineBuffer()
    private let lock = NSLock()

    /// How long a reply is waited for (seconds): the daemon's `CLIENT_WAIT_S` (server.py).
    static let replyWait = 10

    /// DMN-624: over XPC, every message held to the daemon's signature, when the daemon's running definition declares
    /// the XPC name and the daemon is up (its socket answers: an XPC message to a stopped job would have launchd start
    /// it, and FERB's own stops keep it stopped, DMN-619); else the socket, as before (a Mac that kept it).
    init(path: String, wait: Int = replyWait) throws {
        if path == DaemonRPC.homeSocket,
           DaemonXPC.usesXPC(nameDeclared: DaemonXPC.nameDeclared(), requirement: DaemonRPC.xpcRequirement),
           let requirement = DaemonRPC.xpcRequirement, Self.listening(path) {
            let pipe = try DaemonXPC.Pipe.open(requirement: requirement)
            descriptor = pipe.descriptor
            do {
                Self.limit(descriptor, wait: wait)
                _ = try call("auth.hello", params: ["role": "cli"])
            } catch {
                Darwin.close(descriptor); descriptor = -1
                throw pipe.refused ? DaemonRPCError.notFERBService : error
            }
            return
        }
        guard path.utf8CString.count <= MemoryLayout.size(ofValue: sockaddr_un().sun_path) else {
            throw DaemonRPCError.pathTooLong
        }
        descriptor = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw DaemonRPCError.unavailable }
        do {
            Self.limit(descriptor, wait: wait)
            guard Self.connect(descriptor, path) else { throw DaemonRPCError.unavailable }
            _ = try call("auth.hello", params: ["role": "cli"])
        } catch { Darwin.close(descriptor); descriptor = -1; throw error }
    }

    private static func limit(_ descriptor: Int32, wait: Int) {
        var noSignal: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
        var timeout = timeval(tv_sec: wait, tv_usec: 0)
        setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(descriptor, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    }

    /// The daemon is up: its socket takes a connection (closed at once, nothing sent).
    private static func listening(_ path: String) -> Bool {
        let probe = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard probe >= 0 else { return false }
        defer { Darwin.close(probe) }
        var noSignal: Int32 = 1
        setsockopt(probe, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
        return connect(probe, path)
    }

    private static func connect(_ descriptor: Int32, _ path: String) -> Bool {
        var address = sockaddr_un()
            address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8CString).map { UInt8(bitPattern: $0) }
        guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { return false }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        return result == 0
    }

    func close() {
        lock.lock(); defer { lock.unlock() }
        if descriptor >= 0 { Darwin.close(descriptor); descriptor = -1 }
    }
    func interrupt() {
        lock.lock(); defer { lock.unlock() }
        if descriptor >= 0 { Darwin.shutdown(descriptor, SHUT_RDWR) }
    }
    func call(_ method: String, params: [String: Any]) throws -> [String: Any] {
        let id = try send(method, params: params)
        while true {
            let response = try read()
            guard response["id"] as? Int == id else { continue }
            return try result(response)
        }
    }
    func stream(_ method: String, params: [String: Any], receive: ([String: Any]) -> Void) throws {
        var timeout = timeval(tv_sec: 0, tv_usec: 0)
        setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        let id = try send(method, params: params)
        while true {
            let response = try read()
            if response["method"] as? String == method + ".event", let event = response["params"] as? [String: Any] {
                receive(event)
            } else if response["id"] as? Int == id {
                _ = try result(response)
                return
            }
        }
    }
    private func send(_ method: String, params: [String: Any]) throws -> Int {
        nextID += 1
        let bytes = try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": nextID, "method": method, "params": params]) + Data([10])
        try bytes.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let count = Darwin.send(descriptor, buffer.baseAddress!.advanced(by: offset), buffer.count - offset, 0)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { throw DaemonRPCError.disconnected }
                offset += count
            }
        }
        return nextID
    }
    private func read() throws -> [String: Any] {
        while true {
            if let line = buffered.nextLine() {
                let value = try JSONSerialization.jsonObject(with: line)
                guard let object = value as? [String: Any] else { throw DaemonRPCError.invalidResponse }
                return object
            }
            var bytes = [UInt8](repeating: 0, count: 8192)
            let count = Darwin.recv(descriptor, &bytes, bytes.count, 0)
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { throw DaemonRPCError.disconnected }
            buffered.append(Data(bytes.prefix(count)))
        }
    }
    private func result(_ response: [String: Any]) throws -> [String: Any] {
        if let error = response["error"] as? [String: Any] {
            // -32603: a fault inside FERB, whose message is only an exception's type name; every other error is
            // FERB's own words (a refusal, -32004, says why)
            if error["code"] as? Int == -32603 { throw DaemonRPCError.internalFault }
            throw DaemonRPCError.remote(error["message"] as? String ?? "FERB could not complete this request.",
                                        code: (error["code"] as? NSNumber)?.intValue ?? -32004)
        }
        guard let result = response["result"] as? [String: Any] else { throw DaemonRPCError.invalidResponse }
        return result
    }
}

/// Newline framing without rescanning an incomplete response after each socket read.
/// Offsets are relative to startIndex because Data may retain nonzero slice indices.
struct RPCLineBuffer {
    private var bytes = Data()
    private(set) var searchOffset = 0

    mutating func append(_ fragment: Data) {
        bytes.append(fragment)
    }

    mutating func nextLine() -> Data? {
        let searchStart = bytes.index(bytes.startIndex, offsetBy: searchOffset)
        guard let newline = bytes[searchStart...].firstIndex(of: 10) else {
            searchOffset = bytes.count
            return nil
        }
        let line = Data(bytes[..<newline])
        bytes.removeSubrange(..<bytes.index(after: newline))
        searchOffset = 0
        return line
    }
}
