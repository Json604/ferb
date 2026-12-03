import Darwin
import Foundation
import Security
import XPC

/// FERB.app's way to its daemon over XPC (DMN-624, T-1356). The daemon's service definition declares the Mach service
/// `serviceName`; the daemon holds FERB.app to FERB.app's code signature on every message, and FERB.app holds the
/// service to the daemon's (`daemonRequirement`) on every message: a service that isn't FERB's never gets a byte past
/// the first refusal, and FERB.app tells the owner (`DaemonRPCError.notFERBService`).
///
/// The bytes are the socket's: each XPC message carries a piece of the same newline-delimited JSON-RPC stream (key
/// "b"), bridged to one end of a socket pair, so `UnixRPCConnection` reads and writes it exactly as it does the socket.
public enum DaemonXPC {
    /// The Mach service (apps/mac/FERBAgent/com.ferb.daemon.plist `MachServices`, ferb-platform-macos xpc.rs).
    public static let serviceName = "com.ferb.daemon.rpc"
    /// The daemon's identifier (apps/mac/FERBAgent/Info.plist).
    public static let daemonID = "com.ferb.daemon"

    /// The requirement the service must meet on every message: the daemon's identifier and FERB.app's own Developer ID
    /// team under Apple's anchor; without a team (a developer's build), the agent app's own designated requirement;
    /// neither: none (FERB.app then uses the socket, as a development build always did).
    public static func daemonRequirement(team: String?, designated: String?) -> String? {
        if let team, team.count == 10, team.allSatisfy({ $0.isASCII && ($0.isUppercase || $0.isNumber) }) {
            return "identifier \"\(daemonID)\" and anchor apple generic and certificate leaf[subject.OU] = \"\(team)\""
        }
        guard let designated = designated?.trimmingCharacters(in: .whitespaces), !designated.isEmpty else { return nil }
        let prefix = "designated => "
        return designated.hasPrefix(prefix) ? String(designated.dropFirst(prefix.count)) : designated
    }

    /// Which way a connection goes: over XPC when launchd has the service's name (the running definition declares it)
    /// and FERB.app knows what to hold it to; else the socket (a Mac that kept it, DMN-624; a development build).
    public static func usesXPC(nameDeclared: Bool, requirement: String?) -> Bool {
        nameDeclared && requirement != nil
    }

    /// Whether launchd has `name` in this session (the daemon's running definition declares it).
    public static func nameDeclared(_ name: String = serviceName) -> Bool {
        // <servers/bootstrap.h> isn't in Swift's Darwin module: libSystem's own function, looked up by name
        typealias LookUp = @convention(c) (mach_port_t, UnsafePointer<CChar>, UnsafeMutablePointer<mach_port_t>)
            -> kern_return_t
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "bootstrap_look_up") else { return false }
        let lookUp = unsafeBitCast(symbol, to: LookUp.self)
        var bootstrap: mach_port_t = 0
        guard task_get_special_port(mach_task_self_, TASK_BOOTSTRAP_PORT, &bootstrap) == KERN_SUCCESS else {
            return false
        }
        defer { mach_port_deallocate(mach_task_self_, bootstrap) }
        var port: mach_port_t = 0
        let status = name.withCString { lookUp(bootstrap, $0, &port) }
        if status == KERN_SUCCESS && port != 0 { mach_port_deallocate(mach_task_self_, port) }
        return status == KERN_SUCCESS
    }

    /// This app's own Developer ID team, as its signature carries it; nil for any other signature.
    public static func ownTeam() -> String? {
        var me: SecCode?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(me, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info)
                == errSecSuccess, let facts = info as? [String: Any] else { return nil }
        let team = facts[kSecCodeInfoTeamIdentifier as String] as? String
        return team?.isEmpty == false ? team : nil
    }

    /// The designated requirement of the code at `url` as text (`codesign -d -r-`'s words).
    public static func designatedRequirement(of url: URL) -> String? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { return nil }
        var requirement: SecRequirement?
        guard SecCodeCopyDesignatedRequirement(code, [], &requirement) == errSecSuccess, let requirement else { return nil }
        var text: CFString?
        guard SecRequirementCopyString(requirement, [], &text) == errSecSuccess, let text else { return nil }
        return text as String
    }

    /// One connection's byte stream over XPC: `descriptor` reads and writes it like a socket's. `refused` turns true
    /// when a message came from a service that didn't meet the requirement (the stream then ends).
    public final class Pipe: @unchecked Sendable {
        public let descriptor: Int32
        private let lock = NSLock()
        private var refusedFlag = false
        public var refused: Bool { lock.lock(); defer { lock.unlock() }; return refusedFlag }

        fileprivate init(descriptor: Int32) { self.descriptor = descriptor }
        fileprivate func markRefused() { lock.lock(); refusedFlag = true; lock.unlock() }

        /// A new connection to `name`, the service held to `requirement` on every message.
        public static func open(name: String = serviceName, requirement: String) throws -> Pipe {
            try bridge(xpc_connection_create_mach_service(name, nil, 0), requirement: requirement)
        }

        /// `connection` (not yet resumed) held to `requirement` and bridged to a socket pair (tests give an anonymous
        /// listener's).
        static func bridge(_ connection: xpc_connection_t, requirement: String) throws -> Pipe {
            var pair: [Int32] = [-1, -1]
            guard socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0 else { throw DaemonRPCError.unavailable }
            let (local, pump) = (pair[0], pair[1])
            for fd in pair {
                var on: Int32 = 1
                setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
                _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
            }
            let pipe = Pipe(descriptor: local)
            guard xpc_connection_set_peer_code_signing_requirement(connection, requirement) == 0 else {
                xpc_connection_cancel(connection)
                Darwin.close(local); Darwin.close(pump)
                throw DaemonRPCError.unavailable
            }
            xpc_connection_set_event_handler(connection) { event in
                if xpc_get_type(event) == XPC_TYPE_DICTIONARY {
                    var length = 0
                    if let data = xpc_dictionary_get_data(event, "b", &length), length > 0,
                       Pipe.writeAll(pump, data, length) { return }
                } else if #available(macOS 15.0, *), event === XPC_ERROR_PEER_CODE_SIGNING_REQUIREMENT {
                    // macOS 14 names no such error: the message is still refused and the connection ends, unnamed
                    pipe.markRefused()
                }
                Darwin.shutdown(pump, SHUT_RDWR)        // the stream ends; the reader sees it
            }
            xpc_connection_resume(connection)
            let sender = Thread {
                var bytes = [UInt8](repeating: 0, count: 64 * 1024)
                while true {
                    let count = Darwin.recv(pump, &bytes, bytes.count, 0)
                    if count < 0 && errno == EINTR { continue }
                    guard count > 0 else { break }
                    let message = xpc_dictionary_create(nil, nil, 0)
                    bytes.withUnsafeBytes { xpc_dictionary_set_data(message, "b", $0.baseAddress!, count) }
                    xpc_connection_send_message(connection, message)
                }
                xpc_connection_cancel(connection)
                Darwin.close(pump)
            }
            sender.name = "ferb-xpc-pipe"
            sender.start()
            return pipe
        }

        private static func writeAll(_ fd: Int32, _ data: UnsafeRawPointer, _ length: Int) -> Bool {
            var offset = 0
            while offset < length {
                let count = Darwin.send(fd, data.advanced(by: offset), length - offset, 0)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { return false }
                offset += count
            }
            return true
        }
    }
}

/// What FERB.app does about its background service's registration after an update (DMN-624). A service an older FERB
/// registered keeps the definition it was registered with across an update (launchd keeps a registered job's
/// definition; its environment was seen kept, 2026-11-14), so it has no XPC name until it is registered again. FERB.app
/// registers it again only when that asks the owner for nothing: macOS lists it on (an agent registered again is on at
/// once; the owner's approval is only ever asked for one he switched off). Otherwise that Mac keeps the socket for
/// FERB.app's calls, with DMN-622's check, and FERB says so.
public enum XPCCutover {
    public enum Reason: Equatable {
        /// Registering it again would ask the owner to allow FERB in Login Items (it isn't on now).
        case wouldAskApproval
        /// It was registered again for this build and launchd still runs the older definition.
        case stillOlder
    }

    public enum Step: Equatable {
        /// Nothing to do: the running definition has the XPC name, or this build has none, or it registers afresh
        /// anyway (a build without a Team ID, AppServicePlan.registersAfresh).
        case nothing
        /// Unregister and register once, for this build.
        case registerAgain
        /// The socket stays for FERB.app's calls on this Mac.
        case keepSocket(Reason)
    }

    public static func step(bundleDeclares: Bool, jobDeclares: Bool, registersAfresh: Bool, status: ServiceStatus,
                            triedForThisBuild: Bool) -> Step {
        if jobDeclares || !bundleDeclares || registersAfresh { return .nothing }
        guard status == .enabled else { return .keepSocket(.wouldAskApproval) }
        return triedForThisBuild ? .keepSocket(.stillOlder) : .registerAgain
    }

    /// Whether FERB.app's bundled definition (Contents/Library/LaunchAgents/com.ferb.daemon.plist) declares the name.
    public static func bundleDeclares(definition: Data?) -> Bool {
        guard let definition,
              let plist = try? PropertyListSerialization.propertyList(from: definition, format: nil) as? [String: Any],
              let services = plist["MachServices"] as? [String: Any] else { return false }
        return services[DaemonXPC.serviceName] != nil
    }

    /// The owner's notice on a Mac that kept the socket (shown once per build).
    public static let keptNotice = "FERB kept its earlier connection to its background service on this Mac, so you "
        + "don't have to allow FERB in Login Items again. Everything works as before."
    /// The owner's notice when the service FERB.app reached isn't FERB's own.
    public static let notFERBNotice = "The background service FERB reached on this Mac isn't FERB's own, so FERB "
        + "didn't send it anything. Installing FERB again fixes this."
    /// Its alert in the chat, which offers FERB's download (APP-1165).
    public static let notFERBAlertID = "xpc-not-ferb"
}
