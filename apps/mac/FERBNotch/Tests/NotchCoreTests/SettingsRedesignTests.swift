import XCTest
@testable import FERBNotch
@testable import NotchCore

/// Settings as tabs (T-1369, APP-1161): In place answers from FERB's own reports, each problem with the one button that
/// fixes it, and the tabs that need the owner carry a lamp; nothing is a default when FERB hasn't answered.
@MainActor
final class SettingsRedesignTests: XCTestCase {
    private func report(_ rig: SetupRig, _ store: FERBWindowStore? = nil) -> (SettingsReport, SetupModel) {
        let setup = rig.model()
        var actions = FERBAppActions(feedback: SoundFeedback(defaults: scratchDefaults("SettingsReport")),
                                     cursor: CursorController(makePanels: false))
        actions.setup = setup
        let store = store ?? FERBWindowStore(rpc: rig.rpc)
        let models = SettingsModels(store: store, actions: actions)
        return (SettingsReport(store: store, actions: actions, models: models), setup)
    }

    // decision: APP-880, APP-884, APP-1161
    func testInPlaceSaysNothingBeforeFERBAnswers() async {
        let rig = SetupRig()
        let (report, setup) = report(rig)
        XCTAssertTrue(report.loading)
        XCTAssertNil(report.aiValue)
        XCTAssertNil(report.permissionsValue)
        rig.rpc.failures["setup.permissions"] = DaemonRPCError.unavailable
        rig.rpc.failures["runtimes.status"] = DaemonRPCError.unavailable
        await setup.refreshPermissions()
        await setup.refreshAI()
        XCTAssertTrue(report.silent)
        XCTAssertFalse(report.loading)
    }

    // decision: APP-1165
    /// `fingerprint_key` says only that FERB holds a fingerprint key for the phone, which is how a healthy phone is:
    /// only the phone can tell when that key stopped working. The Mac never warns about it (owner, 2026-12-04).
    func testAPhoneWithAFingerprintKeyIsNoProblem() async {
        let rig = SetupRig()
        rig.rpc.replies["phone.list"] = ["phones": [["id": "ep1", "name": "Pixel 8", "fingerprint_key": true]],
                                         "pairing": NSNull(), "max": 5, "unused_days": 30]
        let (report, _) = report(rig)
        await report.models.phone.loadPhones()
        XCTAssertEqual(report.models.phone.phones.map(\.fingerprintKey), [true])
        XCTAssertFalse(report.problems.contains { $0.id.hasPrefix("fingerprint") })
        XCTAssertFalse(report.lamps.contains(.phone))
    }

    // decision: APP-508, APP-925, APP-613
    func testEveryMissingPermissionIsAProblemLocationIncluded() async {
        let rig = SetupRig()
        rig.rpc.replies["setup.permissions"] = SetupReplies.permissions(accessibility: "granted", screen: "denied",
                                                                        fda: "granted", setupDone: true)
        rig.app.notificationStatus = .granted
        rig.app.microphoneStatus = .granted
        rig.app.locationStatus = .granted
        let (report, setup) = report(rig)
        await setup.refreshPermissions()
        XCTAssertEqual(report.problems.map(\.id), ["permission:screen_recording"])
        XCTAssertEqual(report.problems.first?.fix, .grant("screen_recording"))
        XCTAssertEqual(report.lamps, [.inPlace, .permissions])
        XCTAssertEqual(report.permissionsValue, "Screen Recording off")

        rig.app.locationStatus = .notDetermined           // Location is required, never optional
        await setup.refreshPermissions()
        XCTAssertEqual(report.problems.map(\.id), ["permissions"])
        XCTAssertEqual(report.problems.first?.fix, .permissions)
        XCTAssertEqual(report.permissionsValue, "2 off")

        rig.app.locationStatus = .granted
        rig.rpc.replies["setup.permissions"] = SetupReplies.permissions(accessibility: "granted", screen: "granted",
                                                                        fda: "granted", setupDone: true)
        await setup.refreshPermissions()
        XCTAssertTrue(report.problems.isEmpty)
        XCTAssertEqual(report.permissionsValue, "All allowed")
        XCTAssertTrue(report.lamps.isEmpty)
    }

    // decision: APP-882, APP-1161
    func testARefusedSignInIsAProblemWithItsWayBack() async {
        let rig = SetupRig()
        rig.rpc.replies["runtimes.status"] = [
            "roles": ["orchestrator": "codex", "worker": "codex", "checker": "codex"],
            "runtimes": [["name": "codex", "usable": true, "signed_in": true, "model": "gpt-5.5",
                          "refused": ["account": "signed_out", "at": "2026-12-03T14:32:00+00:00", "fix": ""]]]]
        let (report, setup) = report(rig)
        await setup.refreshAI()
        XCTAssertEqual(report.problems.first?.fix, .signIn(runtime: "codex"))
        XCTAssertTrue(report.lamps.contains(.ai))
        rig.rpc.replies["runtimes.status"] = ["roles": [String: String](), "runtimes": [[String: Any]]()]
        await setup.refreshAI()
        XCTAssertEqual(report.problems.first?.fix, .chooseAI)
        XCTAssertEqual(report.aiValue, "Nothing yet")
    }

    func testASettingsQuestionSplitsFERBsOwnWords() {
        let (title, message) = AccountPage.split(AccountWords.signOutQuestion)
        XCTAssertEqual(title, "Sign out of FERB on this Mac?")
        XCTAssertEqual(message, "You'll need to sign in again to keep using FERB.")
        XCTAssertEqual(SettingsShortcutWell.keycaps("⌃⌘F"), ["⌃", "⌘", "F"])
        XCTAssertEqual(SettingsShortcutWell.keycaps("⌥Space"), ["⌥", "Space"])
        XCTAssertEqual(joinedWords(["ChatGPT", "Claude", "Anthropic"]), "ChatGPT, Claude and Anthropic")
        XCTAssertEqual(SettingsInside.provider("codex").value("provider"), "codex")
        XCTAssertNil(SettingsInside.provider("codex").value("phone"))
    }

    /// A question over the window never answers on Return: its act has no keyboard shortcut and Esc is Cancel.
    // decision: APP-1142
    func testTheRelaysStopAsksWithFERBsWords() {
        let ask = SettingsAsk(id: "stopRelay", title: PhoneWords.stopRelayTitle, message: PhoneWords.stopRelayMessage,
                              confirm: PhoneWords.stopRelayConfirm, onCancel: {}, act: {})
        XCTAssertEqual(ask.title, "Stop using your relay?")
        XCTAssertTrue(ask.message.contains("public relay"))
    }
}
