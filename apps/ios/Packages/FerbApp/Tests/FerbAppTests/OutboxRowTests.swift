#if canImport(UIKit)
@testable import FerbAppModel
import FerbDesign
import FerbMobile
import SwiftUI
import XCTest
@testable import FerbAppUI

/// The owner, 2026-12-05: "i dont want the sending ro any other actiivity loader boxbox under my messages". A message on
/// its way (sending, or waiting while the link only connects) is his bubble alone at full colour, pixel for pixel; the
/// phone's unlock, the Mac out of reach and a failure still say so. Android: ChatStateShotsTest
/// `a_message_on_its_way_draws_nothing_under_it_and_is_not_dimmed`.
@MainActor
final class OutboxRowTests: XCTestCase {
    private var rig: Rig!

    override func setUp() async throws { rig = Rig() }
    override func tearDown() async throws { rig.tearDown() }

    private func item(_ state: String, _ waitingFor: String? = nil) -> OutboxItem {
        OutboxItem(id: "o1", text: "Move the call to 4", createdAt: "2026-01-02T10:00:00+00:00", state: state, waitingFor: waitingFor,
                   reason: nil, tried: false, attachments: [], replyTo: nil)
    }

    private func pixels<V: View>(_ v: V) -> [UInt8] {
        let page = PhoneScreen(moment: .lab(12.5), glide: false) {
            v.padding(.horizontal, 16).padding(.top, 24).frame(maxHeight: .infinity, alignment: .top)
        }
        .frame(width: 402, height: 200)
        .stillMotion()
        return AppSnapshot.pixels(AppSnapshot.render(page, size: CGSize(width: 402, height: 200)).cgImage!).bytes
    }

    // decision: PHN-401
    func testAMessageOnItsWayDrawsNothingUnderItAndIsNotDimmed() {
        let m = rig.model()
        let bare = pixels(OwnerBubble("Move the call to 4"))
        XCTAssertTrue(pixels(OutboxRow(model: m, item: item("sending"))) == bare, "sending: his bubble alone, at full colour")
        XCTAssertTrue(pixels(OutboxRow(model: m, item: item("waiting", "link"))) == bare, "waiting while the link connects: the same")
        XCTAssertFalse(pixels(OutboxRow(model: m, item: item("waiting", "unlock"))) == bare, "the phone's unlock says it waits")
        XCTAssertFalse(pixels(OutboxRow(model: m, item: item("failed"))) == bare, "not sent says so")
        m.ui.linkLost = true
        XCTAssertFalse(pixels(OutboxRow(model: m, item: item("waiting", "link"))) == bare, "out of reach: it says it waits")
        XCTAssertTrue(pixels(OutboxRow(model: m, item: item("sending"))) == bare, "sending says nothing even then")
    }

    // decision: PHN-401
    func testAWaitingMessageSaysSoOnlyWhenTheMacIsAsleepOutOfReachOrThePhoneLocked() {
        XCTAssertFalse(MacAsleep.waitShown("sending", waitingFor: nil, asleep: false, lost: false))
        XCTAssertFalse(MacAsleep.waitShown("sending", waitingFor: nil, asleep: true, lost: true))
        XCTAssertFalse(MacAsleep.waitShown("waiting", waitingFor: "link", asleep: false, lost: false), "the link only connecting")
        XCTAssertTrue(MacAsleep.waitShown("waiting", waitingFor: "link", asleep: false, lost: true))
        XCTAssertTrue(MacAsleep.waitShown("waiting", waitingFor: "link", asleep: true, lost: false))
        XCTAssertTrue(MacAsleep.waitShown("waiting", waitingFor: "unlock", asleep: false, lost: false))
        XCTAssertFalse(MacAsleep.waitShown("failed", waitingFor: nil, asleep: true, lost: true), "failed says Not sent")
    }
}
#endif
