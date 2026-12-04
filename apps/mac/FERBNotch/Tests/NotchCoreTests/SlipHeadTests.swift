import AppKit
import SwiftUI
import XCTest
@testable import FERBNotch
import FerbKit

/// The top of a request's card. Owner 2026-12-04: "remove this green tick from phone and mac app both" (APP-1185), then,
/// of the bold task name above it, "ofc remove it" (APP-1187), and, shown how a request looked before the redesign, "yeah
/// its good" (APP-1188): a card has no row at its top (no name, no state words); its colour says where it stands (amber
/// while it waits for him, red when it failed, blue while paused) and how far it got is a line at its bottom.
@MainActor
final class SlipHeadTests: XCTestCase {
    private func height(_ view: some View) -> CGFloat {
        let host = NSHostingView(rootView: view.frame(width: 360).environment(\.colorScheme, .dark))
        host.frame = CGRect(origin: .zero, size: host.fittingSize)
        host.layoutSubtreeIfNeeded()
        return host.fittingSize.height
    }

    // decision: APP-1187, APP-1188, APP-1185
    func testACardIsItsContentWithNothingAtItsTop() {
        let words = "I’m checking the Mac’s ADB setup."
        let bare = VStack(alignment: .leading, spacing: Space.s) { Text(words) }.card(.none)
        for tint: CardTint in [.none, .asks, .failed, .paused] {
            let card = SlipCard(title: "Pair phone with ADB", tint: tint) { Text(words) } foot: { EmptyView() }
            XCTAssertEqual(height(card), height(bare), accuracy: 0.5, "no row at the top: \(tint)")
        }
    }

    // decision: APP-1188
    func testHowFarItGotIsALineAtTheBottom() {
        let words = "Comparing three places near the office"
        let working = SlipCard(title: "A table for Thursday", progress: "1 of 4 done · 1 running · 2 waiting") {
            Text(words)
        } foot: { EmptyView() }
        let bare = SlipCard(title: "A table for Thursday") { Text(words) } foot: { EmptyView() }
        XCTAssertGreaterThan(height(working), height(bare) + 8, "the progress line is drawn")
    }

    // decision: APP-1188
    func testTheCardsColourSaysWhereItStands() {
        let model = NotchModel(rpc: ScriptedRPC(), preferences: scratchDefaults("SlipHead"))
        XCTAssertEqual(model.slipTint(.asks), .asks, "amber while it waits for him")
        XCTAssertEqual(model.slipTint(.word("Waiting for you", amber: false)), .asks)
        XCTAssertEqual(model.slipTint(.failed), .failed)
        XCTAssertEqual(model.slipTint(.blue("Paused")), .paused)
        XCTAssertEqual(model.slipTint(.done), .none)
        XCTAssertEqual(model.slipTint(.track([.running], words: "1 of 2")), .none)
    }
}
