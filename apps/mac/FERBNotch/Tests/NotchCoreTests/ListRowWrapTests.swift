import SwiftUI
import XCTest
@testable import FerbKit

/// A row shows its whole words (owner, 2026-12-04): a long line wraps and the row grows; a short one keeps 52 points.
@MainActor
final class ListRowWrapTests: XCTestCase {
    private func height(_ note: String) -> CGFloat {
        let view = NSHostingView(rootView: ListRow("Turn FERB off until I open it again", note) { EmptyView() }
            .frame(width: 320))
        return view.fittingSize.height
    }

    // decision: APP-1174
    func testALongLineMakesTheRowTallerInsteadOfBeingCut() {
        let short = height("Your setup stays saved.")
        let long = height("FERB stops completely, including its background work, until you open FERB.app again from "
                          + "Applications or Spotlight, and nothing it was doing goes on meanwhile.")
        XCTAssertEqual(short, 52, accuracy: 1)
        XCTAssertGreaterThan(long, short + 10)
    }
}
