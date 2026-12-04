import XCTest
@testable import NotchCore

/// FERB's alerts are shown above the composer for a while and never kept in the chat (owner, 2026-11-21).
final class OwnerAlertsTests: XCTestCase {
    // decision: APP-1105
    // decision: APP-1106
    func testAnAlertIsNamedByItsIdOrMarkedByTheDaemon() {
        for id in ["alert:insomnia-warning-w1", "insomnia-ended-x", "insomnia-end-x", "set-aside-ferb.db", "window-shown-t-s",
                   "refused-sp", "phone-unused-p-d", "screen-until-back-S-why", "update-0.28.1", "update-ask-0.29",
                   "update-failed-1", "restart-after-tasks-t1-1", "phone-pair-r1", "screen-back-S-1"] {
            XCTAssertTrue(OwnerAlerts.isAlert(id: id), id)
        }
        for id in ["memory-always-on-1", "loop-s1-abc", "reminder:t1", "learned:2026-11-21", "guesses:g1", "conversation:c1"] {
            XCTAssertFalse(OwnerAlerts.isAlert(id: id), id)
        }
        XCTAssertTrue(OwnerAlerts.isAlert(row: ["id": "x-1", "alert": true]))
        XCTAssertFalse(OwnerAlerts.isAlert(row: ["id": "x-1", "text": "t"]))
    }

    // decision: APP-1107
    func testAlertsAreShownOnceRewordedInPlaceAndLeaveWhenPutAwayElsewhere() {
        var alerts: [OwnerAlert] = []
        XCTAssertTrue(OwnerAlerts.show(OwnerAlert(id: "alert:a", text: "Your Mac is getting hot.", fromDaemon: true), in: &alerts))
        XCTAssertFalse(OwnerAlerts.show(OwnerAlert(id: "alert:a", text: "Your Mac is getting hot.", fromDaemon: true), in: &alerts))
        XCTAssertTrue(OwnerAlerts.show(OwnerAlert(id: "update-0.28.1", text: "Updated to 0.28.1", fromDaemon: false), in: &alerts))
        XCTAssertFalse(OwnerAlerts.show(OwnerAlert(id: "alert:b", text: "", fromDaemon: true), in: &alerts))
        XCTAssertEqual(alerts.map(\.id), ["alert:a", "update-0.28.1"])
        // the daemon's status no longer lists it (a phone put it away): it leaves; FERB.app's own stays
        XCTAssertTrue(OwnerAlerts.settle(daemon: [], in: &alerts))
        XCTAssertEqual(alerts.map(\.id), ["update-0.28.1"])
        XCTAssertFalse(OwnerAlerts.settle(daemon: [], in: &alerts))
    }

    // decision: APP-1105
    // decision: APP-1107
    func testAlertsSavedInTheChatEarlierAreKeptButNotDrawnAndNewOnesAreNotSaved() throws {
        let json = """
        {"turns": [], "replies": [], "notices": [
          {"id": "insomnia-warning-w1", "entryID": "6F9619FF-8B86-D011-B42D-00C04FC964F1", "createdAt": 100,
           "text": "Your Mac is getting hot.", "quotes": []},
          {"id": "memory-always-on-1", "entryID": "6F9619FF-8B86-D011-B42D-00C04FC964F2", "createdAt": 200,
           "text": "Now always on: tea", "quotes": []}
        ]}
        """
        var archive = try JSONDecoder().decode(ConversationArchive.self, from: Data(json.utf8))
        XCTAssertEqual(archive.notices.count, 2)                                   // nothing deleted
        XCTAssertEqual(archive.shownNotices.map(\.id), ["memory-always-on-1"])
        let drawn = archive.transcript().compactMap { entry -> String? in
            if case let .notice(n) = entry { return n.id }
            return nil
        }
        XCTAssertEqual(drawn, ["memory-always-on-1"])
        XCTAssertFalse(archive.addNotice(id: "alert:set-aside-ferb.db", text: "FERB couldn't read its database."))
        XCTAssertFalse(archive.addNotice(id: "update-0.28.1", text: "Updated to 0.28.1", tag: "FERB"))
        XCTAssertTrue(archive.addNotice(id: "notice-1", text: "Something FERB noticed"))
    }

    // decision: APP-1152
    func testTheToastIsTheNewestAndOnlyAnAlertWithAButtonOrAnUpdateAskWaitsForTheOwner() {
        let plain = OwnerAlert(id: "alert:a", text: "a", fromDaemon: true)
        let ask = OwnerAlert(id: "update-ask-0.29", text: "b", fromDaemon: false)
        let pair = OwnerAlert(id: "phone-pair-r", text: "c", fromDaemon: false,
                              card: ResultCard(["type": "page", "page": "phone"]))
        XCTAssertFalse(OwnerAlerts.needsOwner(plain))
        XCTAssertTrue(OwnerAlerts.needsOwner(ask))
        XCTAssertTrue(OwnerAlerts.needsOwner(pair))
        XCTAssertEqual(OwnerAlerts.toast([plain, ask, pair])?.id, "phone-pair-r")
        XCTAssertNil(OwnerAlerts.toast([]))
        XCTAssertEqual(OwnerAlerts.toastSeconds, 6)
    }

    /// The lab's alerts for an update FERB couldn't install and for a program that isn't FERB carry no button, so they
    /// leave by themselves (APP-1192, cards.toast.kinds); a problem In place found keeps its button and waits. The lamp
    /// says the kind: red for what FERB couldn't do, blue for news about FERB, amber for the rest.
    // decision: APP-1192, APP-1152
    func testOnlyAnAlertWithAFixWaitsAndTheLampSaysTheKind() {
        let failed = OwnerAlert(id: UpdatePlan.installFailedID + "1764750000", text: "The update didn't install.", fromDaemon: false)
        let notFERB = OwnerAlert(id: XPCCutover.notFERBAlertID, text: XPCCutover.notFERBNotice, fromDaemon: false)
        let inPlace = OwnerAlert(id: "inplace-extension", text: "Chrome's extension is off.", fromDaemon: false)
        let updated = OwnerAlert(id: "update-0.29.0", text: "Updated to 0.29.0", fromDaemon: false)
        XCTAssertFalse(OwnerAlerts.needsOwner(failed))
        XCTAssertFalse(OwnerAlerts.needsOwner(notFERB))
        XCTAssertTrue(OwnerAlerts.needsOwner(inPlace))
        XCTAssertFalse(OwnerAlerts.needsOwner(updated))
        XCTAssertEqual(OwnerAlerts.kind(failed), .couldnt)
        XCTAssertEqual(OwnerAlerts.kind(notFERB), .couldnt)
        XCTAssertEqual(OwnerAlerts.kind(updated), .news)
        XCTAssertEqual(OwnerAlerts.kind(OwnerAlert(id: "xpc-kept-socket", text: "k", fromDaemon: false)), .news)
        XCTAssertEqual(OwnerAlerts.kind(OwnerAlert(id: "restart-after-tasks-screen-1", text: "r", fromDaemon: false)), .news)
        XCTAssertEqual(OwnerAlerts.kind(OwnerAlert(id: "update-ask-0.29", text: "a", fromDaemon: false)), .warning)
        XCTAssertEqual(OwnerAlerts.kind(OwnerAlert(id: "alert:hot", text: "h", fromDaemon: true)), .warning)
    }
}
