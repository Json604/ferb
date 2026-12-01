// FERB's signed secret transport: one stdin JSON request, one stdout JSON response. Never log input or errors.
//
// Security audit 2026-11-29, A1 (the owner: "AGREE TO ALL"): the helper answers only FERB's own signed programs. Its
// stdin is one end of a socket pair the caller made; the kernel names the process on the other end (LOCAL_PEERTOKEN)
// and keeps the program that process ran when it used the socket (LOCAL_PEERUUID). The caller is answered only while
// it still runs that program (an exec since doesn't count as the caller) and its running code meets FERB's signature:
// FERB's Developer ID team and the daemon's identifier for every operation, the `ferb` program's for
// `present` alone. Items are saved by delete-then-add (T-1071), each marked as this helper's; an item an older helper
// made is saved again the first time it is read, and `migrate` does that for all of FERB's items, so an older signed
// helper (which checks no caller) is no longer trusted by any of them. Signed with a designated requirement that
// names this helper's embedded Info.plist (FERBCallerChecked), which no older helper has (scripts/signing.sh).
//
// DMN-624 (T-1356): started with `--xpc`, the helper reaches FERB's daemon over XPC instead. Its stdin then carries only
// the run's one-time nonce; it connects to the daemon's Mach service with the daemon held to the daemon's signature on
// every message (`daemonRequirement`), presents the nonce, gets the request and sends its reply on that connection. The
// daemon holds every message to this helper's signature and gives the request only to the process it started for it
// (ferb-platform-macos secrets_xpc.rs). Without `--xpc` (`ferb`'s `present`, a daemon launchd gave no such name) the
// stdin path above is unchanged.
import Foundation
import Security
import CryptoKit
import Darwin
import XPC

let services = ["ferb", "ferb.owner-secrets"]
let marker = Data("ferb:caller-checked".utf8)

enum Caller { case daemon, toolbox }

/// The process's executable UUID and pid version (xnu's proc_uniqidentifierinfo, PROC_PIDUNIQIDENTIFIERINFO = 17).
struct Identity {
    var uuid: (UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
               UInt8, UInt8) = (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
    var uniqueID: UInt64 = 0
    var parentUniqueID: UInt64 = 0
    var pidVersion: Int32 = 0
    var reserved2: UInt32 = 0
    var reserved3: UInt64 = 0
    var reserved4: UInt64 = 0
}

func bytes<T>(_ value: T) -> [UInt8] {
    var v = value
    return withUnsafeBytes(of: &v) { Array($0) }
}

func peerToken() -> audit_token_t? {
    var token = audit_token_t()
    var size = socklen_t(MemoryLayout<audit_token_t>.size)
    guard getsockopt(0, 0, 0x006, &token, &size) == 0, Int(size) == MemoryLayout<audit_token_t>.size else { return nil }
    return token
}

/// FERB's own Developer ID team, as this helper's signature carries it; nil for any other signature (a development
/// build: ad hoc, or a checkout's local certificate).
func ownAnchor() -> String? {
    var me: SecCode?
    guard SecCodeCopySelf([], &me) == errSecSuccess, let me else { return nil }
    var info: CFDictionary?
    guard SecCodeCopySigningInformation(unsafeBitCast(me, to: SecStaticCode.self),
                                        SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
          let dict = info as? [String: Any] else { return nil }
    guard let team = dict[kSecCodeInfoTeamIdentifier as String] as? String, !team.isEmpty else { return nil }
    return "anchor apple generic and certificate leaf[subject.OU] = \"\(team)\""
}

/// Who is on the other end of stdin, when it is one of FERB's own programs as it connected; nil for anyone else.
/// Which of `caller`'s checks refused, for the refusal FERB journals (no secret, no path): diagnosing a refusal on
/// the owner's Mac needs it.
var refusedAt = "caller"

func caller() -> Caller? {
    guard let before = peerToken() else { refusedAt = "caller:token"; return nil }
    var used = [UInt8](repeating: 0, count: 16)
    var size = socklen_t(16)
    guard getsockopt(0, 0, 0x004, &used, &size) == 0, size == 16 else { refusedAt = "caller:peer-uuid"; return nil }
    let words = bytes(before.val)
    let word = { (i: Int) in words[i * 4..<i * 4 + 4].withUnsafeBytes { $0.loadUnaligned(as: Int32.self) } }
    var now = Identity()
    let read = proc_pidinfo(word(5), 17, 0, &now, Int32(MemoryLayout<Identity>.size))
    let who = word(5) == getppid() ? "parent" : (word(5) == getpid() ? "self" : "other")
    guard read == Int32(MemoryLayout<Identity>.size) else { refusedAt = "caller:pidinfo:\(who)"; return nil }
    guard now.pidVersion == word(7) else { refusedAt = "caller:pidversion:\(who)"; return nil }
    guard bytes(now.uuid) == used else { refusedAt = "caller:uuid:\(who)"; return nil }
    guard let after = peerToken(), bytes(after.val) == words else { refusedAt = "caller:after:\(who)"; return nil }
    var token = before
    let audit = Data(bytes: &token, count: MemoryLayout<audit_token_t>.size)
    var code: SecCode?
    guard SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributeAudit: audit] as CFDictionary, [], &code)
            == errSecSuccess, let code else { refusedAt = "caller:guest"; return nil }
    let strict = SecCSFlags(rawValue: 1 << 4)  // kSecCSStrictValidate
    if let anchor = ownAnchor() {
        for (who, id) in [(Caller.daemon, "com.ferb.daemon"), (Caller.toolbox, "ferb")] {
            var requirement: SecRequirement?
            guard SecRequirementCreateWithString("identifier \"\(id)\" and \(anchor)" as CFString, [], &requirement)
                    == errSecSuccess, let requirement else { continue }
            if SecCodeCheckValidity(code, strict, requirement) == errSecSuccess { return who }
        }
        refusedAt = "caller:identity"
        return nil
    }
    // A development build's helper has no team to hold a caller to: a validly signed caller named as FERB's daemon
    // (FERB.app's, or a checkout's cargo build), or as the toolbox.
    guard SecCodeCheckValidity(code, strict, nil) == errSecSuccess else { return nil }
    var info: CFDictionary?
    guard SecCodeCopySigningInformation(unsafeBitCast(code, to: SecStaticCode.self), [], &info) == errSecSuccess,
          let id = (info as? [String: Any])?[kSecCodeInfoIdentifier as String] as? String else { return nil }
    if id == "com.ferb.daemon" || id.hasPrefix("ferbd") { return .daemon }
    return id == "ferb" ? .toolbox : nil
}

/// Saves `value` as a fresh item of this helper's: any item there before is deleted first, so no ACL made by someone
/// else stays on it (T-1071).
func save(_ service: String, _ account: String, _ value: Data) throws {
    let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account]
    let deleted = SecItemDelete(query as CFDictionary)
    guard deleted == errSecSuccess || deleted == errSecItemNotFound else {
        throw NSError(domain: "keychain", code: Int(deleted))
    }
    var add = query
    add[kSecValueData as String] = value
    add[kSecAttrGeneric as String] = marker
    var status = SecItemAdd(add as CFDictionary, nil)
    if status != errSecSuccess { status = SecItemAdd(add as CFDictionary, nil) }   // once more: the value is only here
    guard status == errSecSuccess else { throw NSError(domain: "keychain", code: Int(status)) }
}

/// Every item of FERB's services an older helper made, saved again as this helper's. An item this helper can't read
/// without a prompt is left as it is (never a prompt here); how many were saved and how many are left.
func migrate() -> [String: Any] {
    SecKeychainSetUserInteractionAllowed(false)  // this process makes one request: no prompt for anything from here
    var saved = 0, left = 0
    for service in services {
        let all: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                  kSecMatchLimit as String: kSecMatchLimitAll, kSecReturnAttributes as String: true]
        var found: CFTypeRef?
        guard SecItemCopyMatching(all as CFDictionary, &found) == errSecSuccess,
              let items = found as? [[String: Any]] else { continue }
        for item in items where (item[kSecAttrGeneric as String] as? Data) != marker {
            guard let account = item[kSecAttrAccount as String] as? String else { left += 1; continue }
            let one: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                      kSecAttrAccount as String: account, kSecReturnData as String: true,
                                      kSecMatchLimit as String: kSecMatchLimitOne,
                                      kSecUseAuthenticationUI as String: kSecUseAuthenticationUIFail]
            var data: CFTypeRef?
            guard SecItemCopyMatching(one as CFDictionary, &data) == errSecSuccess, let value = data as? Data,
                  (try? save(service, account, value)) != nil else { left += 1; continue }
            saved += 1
        }
    }
    return ["migrated": saved, "left": left]
}

func perform(_ request: [String: Any], _ who: Caller) throws -> [String: Any] {
    let operation = request["operation"] as? String ?? ""
    guard who == .daemon || operation == "present" else { throw NSError(domain: "caller", code: 1) }
    if operation == "seal" {
        guard let encoded = request["key"] as? String, let key = Data(base64Encoded: encoded), key.count == 32,
              let value = request["value"] as? String, let command = request["command"] as? String,
              let origin = request["origin"] as? String else { throw NSError(domain: "input", code: 1) }
        let box = try AES.GCM.seal(Data(value.utf8), using: SymmetricKey(data: key),
                                   authenticating: Data("\(command)|\(origin)".utf8))
        return ["nonce": box.nonce.withUnsafeBytes { Data($0).base64EncodedString() },
                "ct": (box.ciphertext + box.tag).base64EncodedString()]
    }
    if operation == "migrate" { return migrate() }
    guard let service = request["service"] as? String, services.contains(service),
          let account = request["account"] as? String else { throw NSError(domain: "input", code: 2) }
    var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                               kSecAttrService as String: service, kSecAttrAccount as String: account]
    if operation == "store", let value = request["value"] as? String {
        try save(service, account, Data(value.utf8))
        return ["ok": true]
    }
    if operation == "delete" {                  // the owner's Delete in FERB.app (APP-2): never read first
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw NSError(domain: "keychain", code: Int(status))
        }
        return ["deleted": status == errSecSuccess]
    }
    guard operation == "lookup" || operation == "present" else { throw NSError(domain: "input", code: 3) }
    query[kSecReturnData as String] = operation == "lookup"
    query[kSecReturnAttributes as String] = operation == "lookup"
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    var result: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &result)
    if operation == "present" { return ["present": status == errSecSuccess] }
    guard status == errSecSuccess, let item = result as? [String: Any], let data = item[kSecValueData as String] as? Data,
          let value = String(data: data, encoding: .utf8) else { throw NSError(domain: "keychain", code: Int(status)) }
    if (item[kSecAttrGeneric as String] as? Data) != marker {
        try? save(service, account, data)       // an older helper's item: from now on this helper's alone
    }
    return ["value": value]
}

// Only stdin, stdout and stderr: anything else FERB's daemon left open is closed before this helper does anything
// (its spawn can't close them for it: POSIX_SPAWN_CLOEXEC_DEFAULT leaves stdin's socket without a peer token).
for fd in 3..<max(3, Int32(getdtablesize())) { close(fd) }

/// The daemon's Mach service for this helper (apps/mac/FERBAgent/com.ferb.daemon.plist `MachServices`).
let daemonService = "com.ferb.daemon.secrets"

/// What the daemon must meet on every message (DMN-624): FERB's daemon identifier and this helper's own Developer ID
/// team; without a team (a development build), the designated requirement of the daemon beside this helper inside
/// FERB.app (Contents/Helpers/FERB.app) as its signature states it. Nil: nothing to hold it to, so no connection.
func daemonRequirement() -> String? {
    if let anchor = ownAnchor() { return "identifier \"com.ferb.daemon\" and \(anchor)" }
    var me: SecCode?
    var mine: SecStaticCode?
    var path: CFURL?
    guard SecCodeCopySelf([], &me) == errSecSuccess, let me,
          SecCodeCopyStaticCode(me, [], &mine) == errSecSuccess, let mine,
          SecCodeCopyPath(mine, [], &path) == errSecSuccess, let path else { return nil }
    let daemon = (path as URL).deletingLastPathComponent().appendingPathComponent("FERB.app")
    var code: SecStaticCode?
    var requirement: SecRequirement?
    var text: CFString?
    guard SecStaticCodeCreateWithPath(daemon as CFURL, [], &code) == errSecSuccess, let code,
          SecCodeCopyDesignatedRequirement(code, [], &requirement) == errSecSuccess, let requirement,
          SecRequirementCopyString(requirement, [], &text) == errSecSuccess, let text else { return nil }
    let designated = (text as String).trimmingCharacters(in: .whitespaces)
    let prefix = "designated => "
    let held = designated.hasPrefix(prefix) ? String(designated.dropFirst(prefix.count)) : designated
    return held.isEmpty ? nil : held
}

/// One request over XPC from FERB's daemon (DMN-624): the nonce from stdin, the request for it, the reply on the same
/// connection. A value is only ever sent over XPC; stdout gets only a failure, naming the step (`at`).
func overXPC() -> Never {
    func fail(_ at: String) -> Never {
        FileHandle.standardOutput.write(Data("{\"error\":\"secret operation failed\",\"at\":\"\(at)\"}".utf8))
        exit(1)
    }
    let given = FileHandle.standardInput.readDataToEndOfFile()
    guard !given.isEmpty, given.count <= 128, let nonce = String(data: given, encoding: .utf8) else { fail("xpc:nonce") }
    guard let requirement = daemonRequirement() else { fail("xpc:requirement") }
    let connection = xpc_connection_create_mach_service(daemonService, nil, 0)
    guard xpc_connection_set_peer_code_signing_requirement(connection, requirement) == 0 else {
        fail("xpc:requirement")
    }
    xpc_connection_set_event_handler(connection) { _ in }
    xpc_connection_resume(connection)
    func send(_ bytes: Data?) -> xpc_object_t {
        let message = xpc_dictionary_create(nil, nil, 0)
        xpc_dictionary_set_string(message, "n", nonce)
        if let bytes {
            bytes.withUnsafeBytes { xpc_dictionary_set_data(message, "b", $0.baseAddress!, bytes.count) }
        }
        return xpc_connection_send_message_with_reply_sync(connection, message)
    }
    let asked = send(nil)
    var length = 0
    guard xpc_get_type(asked) == XPC_TYPE_DICTIONARY, let raw = xpc_dictionary_get_data(asked, "b", &length),
          length > 0 else { fail("xpc:request") }
    let input = Data(bytes: raw, count: length)
    var output: Data
    var failed = false
    do {
        guard let request = try JSONSerialization.jsonObject(with: input) as? [String: Any] else {
            throw NSError(domain: "input", code: 0)
        }
        output = try JSONSerialization.data(withJSONObject: try perform(request, .daemon))
    } catch {
        output = Data("{\"error\":\"secret operation failed\"}".utf8)
        failed = true
    }
    let acknowledged = send(output)
    guard xpc_get_type(acknowledged) == XPC_TYPE_DICTIONARY, xpc_dictionary_get_bool(acknowledged, "ok") else {
        fail("xpc:reply")
    }
    exit(failed ? 1 : 0)
}

if CommandLine.arguments.count == 2 && CommandLine.arguments[1] == "--xpc" { overXPC() }

do {
    guard let who = caller() else {
        FileHandle.standardOutput.write(Data("{\"error\":\"secret operation failed\",\"refused\":\"caller\",\"at\":\"\(refusedAt)\"}".utf8))
        exit(1)
    }
    let input = FileHandle.standardInput.readDataToEndOfFile()
    guard let request = try JSONSerialization.jsonObject(with: input) as? [String: Any] else {
        throw NSError(domain: "input", code: 0)
    }
    let output = try perform(request, who)
    FileHandle.standardOutput.write(try JSONSerialization.data(withJSONObject: output))
} catch {
    FileHandle.standardOutput.write(Data("{\"error\":\"secret operation failed\"}".utf8))
    exit(1)
}
