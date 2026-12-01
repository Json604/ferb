import XCTest
import XPC
import Security
@testable import FERBNotch
@testable import NotchCore

/// DMN-624 (owner, 2026-11-30): FERB.app reaches the daemon over XPC with each side's code signature checked on every
/// message; after the update FERB.app's calls go only that way, unless registering the service again would make the
/// owner approve FERB again: then that Mac keeps the socket and FERB says so.
@MainActor
final class XPCCutoverTests: XCTestCase {
    // decision: DMN-624
    func testTheServiceIsHeldToTheDaemonsIdentifierAndFERBsTeamOrItsOwnDesignatedRequirement() {
        XCTAssertEqual(DaemonXPC.daemonRequirement(team: "8N7RNGH974", designated: "cdhash H\"00\""),
                       "identifier \"com.ferb.daemon\" and anchor apple generic and certificate leaf[subject.OU] = "
                        + "\"8N7RNGH974\"")
        XCTAssertEqual(DaemonXPC.daemonRequirement(team: nil, designated: "designated => cdhash H\"ab\""),
                       "cdhash H\"ab\"")
        XCTAssertEqual(DaemonXPC.daemonRequirement(team: "x\" or true", designated: nil), nil)
        XCTAssertNil(DaemonXPC.daemonRequirement(team: nil, designated: " "))
        // a development build (no requirement) and a Mac whose definition has no XPC name use the socket
        XCTAssertFalse(DaemonXPC.usesXPC(nameDeclared: true, requirement: nil))
        XCTAssertFalse(DaemonXPC.usesXPC(nameDeclared: false, requirement: "cdhash H\"ab\""))
        XCTAssertTrue(DaemonXPC.usesXPC(nameDeclared: true, requirement: "cdhash H\"ab\""))
    }

    /// An anonymous XPC listener in this process that echoes each message's bytes, and a client connection to it.
    private func echo() -> (listener: xpc_connection_t, client: xpc_connection_t) {
        let listener = xpc_connection_create(nil, nil)
        xpc_connection_set_event_handler(listener) { peer in
            guard xpc_get_type(peer) == XPC_TYPE_CONNECTION else { return }
            xpc_connection_set_event_handler(peer) { message in
                guard xpc_get_type(message) == XPC_TYPE_DICTIONARY else { return }
                var length = 0
                guard let data = xpc_dictionary_get_data(message, "b", &length) else { return }
                let reply = xpc_dictionary_create(nil, nil, 0)
                xpc_dictionary_set_data(reply, "b", data, length)
                xpc_connection_send_message(peer, reply)
            }
            xpc_connection_resume(peer)
        }
        xpc_connection_resume(listener)
        return (listener, xpc_connection_create_from_endpoint(xpc_endpoint_create(listener)))
    }

    private func ownRequirement() throws -> String {
        var me: SecCode?
        XCTAssertEqual(SecCodeCopySelf([], &me), errSecSuccess)
        var requirement: SecRequirement?
        var staticCode: SecStaticCode?
        XCTAssertEqual(SecCodeCopyStaticCode(try XCTUnwrap(me), [], &staticCode), errSecSuccess)
        XCTAssertEqual(SecCodeCopyDesignatedRequirement(try XCTUnwrap(staticCode), [], &requirement), errSecSuccess)
        var text: CFString?
        XCTAssertEqual(SecRequirementCopyString(try XCTUnwrap(requirement), [], &text), errSecSuccess)
        return try XCTUnwrap(text) as String
    }

    /// The pipe carries the RPC's bytes both ways over XPC to a service that meets the requirement.
    // decision: DMN-624
    func testThePipeCarriesTheBytesToAServiceThatMeetsTheRequirement() throws {
        let (listener, client) = echo()
        defer { xpc_connection_cancel(listener) }
        let pipe = try DaemonXPC.Pipe.bridge(client, requirement: try ownRequirement())
        defer { Darwin.close(pipe.descriptor) }
        var timeout = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(pipe.descriptor, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        let line = Array("{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"ping\"}\n".utf8)
        XCTAssertEqual(Darwin.send(pipe.descriptor, line, line.count, 0), line.count)
        var got = [UInt8](repeating: 0, count: 256)
        let count = Darwin.recv(pipe.descriptor, &got, got.count, 0)
        XCTAssertEqual(Array(got.prefix(max(count, 0))), line)
        XCTAssertFalse(pipe.refused)
    }

    /// A service that isn't FERB's daemon: nothing comes back, the stream ends and the pipe says it was refused.
    // decision: DMN-624
    func testAServiceThatIsntFERBsIsRefusedAndNamed() throws {
        let (listener, client) = echo()
        defer { xpc_connection_cancel(listener) }
        let requirement = try XCTUnwrap(DaemonXPC.daemonRequirement(team: "8N7RNGH974", designated: nil))
        let pipe = try DaemonXPC.Pipe.bridge(client, requirement: requirement)
        defer { Darwin.close(pipe.descriptor) }
        var timeout = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(pipe.descriptor, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        let line = Array("{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"ping\"}\n".utf8)
        _ = Darwin.send(pipe.descriptor, line, line.count, 0)
        var got = [UInt8](repeating: 0, count: 256)
        XCTAssertEqual(Darwin.recv(pipe.descriptor, &got, got.count, 0), 0)    // ended, nothing read
        if #available(macOS 15.0, *) { XCTAssertTrue(pipe.refused) }
    }

    // decision: DMN-624
    func testTheCutoverTable() {
        typealias C = XPCCutover
        // the running definition has the name, this build has none, or it registers afresh anyway: nothing to do
        XCTAssertEqual(C.step(bundleDeclares: true, jobDeclares: true, registersAfresh: false, status: .enabled,
                              triedForThisBuild: false), .nothing)
        XCTAssertEqual(C.step(bundleDeclares: false, jobDeclares: false, registersAfresh: false, status: .enabled,
                              triedForThisBuild: false), .nothing)
        XCTAssertEqual(C.step(bundleDeclares: true, jobDeclares: false, registersAfresh: true, status: .enabled,
                              triedForThisBuild: false), .nothing)
        // on in Login Items: registered again once for this build; still older after that: the socket stays
        XCTAssertEqual(C.step(bundleDeclares: true, jobDeclares: false, registersAfresh: false, status: .enabled,
                              triedForThisBuild: false), .registerAgain)
        XCTAssertEqual(C.step(bundleDeclares: true, jobDeclares: false, registersAfresh: false, status: .enabled,
                              triedForThisBuild: true), .keepSocket(.stillOlder))
        // anything but on: registering again would ask the owner, so the socket stays
        for status in [ServiceStatus.requiresApproval, .notRegistered, .notFound] {
            XCTAssertEqual(C.step(bundleDeclares: true, jobDeclares: false, registersAfresh: false, status: status,
                                  triedForThisBuild: false), .keepSocket(.wouldAskApproval), "\(status)")
        }
    }

    // decision: DMN-624
    func testTheBundledDefinitionDeclaresTheName() throws {
        let definition = try XCTUnwrap(try? Data(contentsOf: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().appendingPathComponent("../../../FERBAgent/com.ferb.daemon.plist")))
        XCTAssertTrue(XPCCutover.bundleDeclares(definition: definition))
        XCTAssertFalse(XPCCutover.bundleDeclares(definition: Data("<plist><dict/></plist>".utf8)))
        XCTAssertFalse(XPCCutover.bundleDeclares(definition: nil))
    }

    private func rig(declared: [Bool]) throws -> (SetupModel, FakeBackgroundService, UserDefaults, [String]) {
        let rig = SetupRig()
        let background = FakeBackgroundService()
        background.registration = .enabled
        background.status = .enabled
        let model = rig.model(.update, background: background)
        model.appService = true
        model.serviceStartWait = .milliseconds(50)
        model.serviceWaitPoll = .milliseconds(5)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let definition = folder.appendingPathComponent("com.ferb.daemon.plist")
        try Data("""
            <plist version="1.0"><dict><key>MachServices</key><dict><key>com.ferb.daemon.rpc</key><true/></dict>\
            </dict></plist>
            """.utf8).write(to: definition)
        model.bundledDefinition = definition
        model.thisBuild = "202612010101"
        let suite = "XPCCutoverTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        model.restartStore = defaults
        var answers = declared
        model.xpcNameDeclared = { answers.count > 1 ? answers.removeFirst() : (answers.first ?? false) }
        return (model, background, defaults, [])
    }

    /// An update over an older registration that macOS lists on: registered again once, then FERB.app's calls move.
    // decision: DMN-624
    func testAnOlderRegistrationThatIsOnIsRegisteredAgainOnceAndNothingIsSaid() async throws {
        let (model, background, defaults, _) = try rig(declared: [false, true])
        var told: [String] = []
        model.tell = { id, _ in told.append(id) }
        let why = await model.moveToXPC(background)
        XCTAssertNil(why)
        XCTAssertEqual(background.steps, ["unregister", "register"])
        XCTAssertEqual(defaults.string(forKey: SetupModel.xpcRegisteredAgainKey), "202612010101")
        XCTAssertTrue(told.isEmpty)
        // the next launch of the same build: the name is there, nothing more is done
        let again = await model.moveToXPC(background)
        XCTAssertNil(again)
        XCTAssertEqual(background.steps, ["unregister", "register"])
    }

    /// Registering again didn't bring the name: the socket stays, the owner is told once, never registered again.
    // decision: DMN-624
    func testStillTheOlderDefinitionKeepsTheSocketAndSaysSoOnce() async throws {
        let (model, background, _, _) = try rig(declared: [false, false])
        var told: [(String, String)] = []
        model.tell = { told.append(($0, $1)) }
        _ = await model.moveToXPC(background)
        _ = await model.moveToXPC(background)
        XCTAssertEqual(background.steps, ["unregister", "register"])
        XCTAssertEqual(told.map(\.0), ["xpc-kept-socket"])
        XCTAssertEqual(told.first?.1, XPCCutover.keptNotice)
    }

    /// The service isn't on (it waits for the owner in Login Items): registering it again would ask him, so it isn't
    /// touched and the socket stays.
    // decision: DMN-624
    func testAServiceThatIsntOnIsNeverRegisteredAgain() async throws {
        let (model, background, _, _) = try rig(declared: [false])
        background.status = .requiresApproval
        var told: [String] = []
        model.tell = { id, _ in told.append(id) }
        _ = await model.moveToXPC(background)
        XCTAssertTrue(background.steps.isEmpty)
        XCTAssertEqual(told, ["xpc-kept-socket"])
    }
}
