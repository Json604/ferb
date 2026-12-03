import XCTest
@testable import FERBNotch
@testable import NotchCore

/// The owner, 2026-12-04 ("not only, BUT also. so its in both places"): a problem In place finds is also said once in
/// the chat, with In place's own button; fixed, it leaves by itself; put away, it stays away until it comes back.
@MainActor
final class InPlaceAlertsTests: XCTestCase {
    private func rig(screen: String, setupDone: Bool = true) -> (SetupRig, InPlaceAlerts, NotchModel, SetupModel, [String]) {
        let rig = SetupRig()
        rig.rpc.replies["setup.permissions"] = SetupReplies.permissions(accessibility: "granted", screen: screen,
                                                                        fda: "granted", setupDone: setupDone)
        rig.app.notificationStatus = .granted
        rig.app.microphoneStatus = .granted
        rig.app.locationStatus = .granted
        let setup = rig.model()
        var actions = FERBAppActions(feedback: SoundFeedback(defaults: scratchDefaults("InPlaceAlerts")),
                                     cursor: CursorController(makePanels: false))
        actions.setup = setup
        let store = FERBWindowStore(rpc: rig.rpc)
        let models = SettingsModels(store: store, actions: actions)
        let notch = NotchModel(rpc: ScriptedRPC(), preferences: scratchDefaults("InPlaceAlerts-notch"))
        let alerts = InPlaceAlerts(store: store, actions: actions, models: models, notch: notch, open: { _, _ in })
        return (rig, alerts, notch, setup, [])
    }

    // decision: APP-1173, APP-1165
    func testAProblemIsSaidOnceWithItsButtonAndLeavesWhenFixed() async {
        let (rig, alerts, notch, setup, _) = rig(screen: "denied")
        await setup.refreshPermissions()
        alerts.recompute()
        XCTAssertEqual(notch.alerts.map(\.id), ["inplace-permission:screen_recording"])
        XCTAssertEqual(notch.alertFixes["inplace-permission:screen_recording"]?.label, "Allow")
        XCTAssertTrue(OwnerAlerts.needsOwner(notch.alerts[0]))      // it waits for him, never leaves by itself
        alerts.recompute()
        XCTAssertEqual(notch.alerts.count, 1)                       // once, not again on every look

        rig.rpc.replies["setup.permissions"] = SetupReplies.permissions(accessibility: "granted", screen: "granted",
                                                                        fda: "granted", setupDone: true)
        await setup.refreshPermissions()
        alerts.recompute()
        XCTAssertTrue(notch.alerts.isEmpty)
        XCTAssertNil(notch.alertFixes["inplace-permission:screen_recording"])
    }

    // decision: APP-1173
    func testPutAwayItStaysAwayUntilItComesBack() async {
        let (rig, alerts, notch, setup, _) = rig(screen: "denied")
        await setup.refreshPermissions()
        alerts.recompute()
        notch.dismissAlert("inplace-permission:screen_recording")
        alerts.recompute()
        XCTAssertTrue(notch.alerts.isEmpty)

        rig.rpc.replies["setup.permissions"] = SetupReplies.permissions(accessibility: "granted", screen: "granted",
                                                                        fda: "granted", setupDone: true)
        await setup.refreshPermissions()
        alerts.recompute()
        rig.rpc.replies["setup.permissions"] = SetupReplies.permissions(accessibility: "granted", screen: "denied",
                                                                        fda: "granted", setupDone: true)
        await setup.refreshPermissions()
        alerts.recompute()
        XCTAssertEqual(notch.alerts.map(\.id), ["inplace-permission:screen_recording"])
    }

    // decision: APP-1173, APP-508
    func testAMacStillInSetupGetsNoAlerts() async {
        let (_, alerts, notch, setup, _) = rig(screen: "denied", setupDone: false)
        await setup.refreshPermissions()
        alerts.recompute()
        XCTAssertTrue(notch.alerts.isEmpty)
    }
}
