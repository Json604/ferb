#if canImport(UIKit)
import SwiftUI
import UIKit
import XCTest
@testable import FerbDesign

/// A Markdown table draws as a table (kb PHN-901; Android's TableFitTest): its columns fill the bubble when they fit,
/// wrap when only their words fit, else keep their widths and scroll; a row is as tall as its tallest cell.
@MainActor
final class TableTests: XCTestCase {
    // decision: PHN-901
    func testColumnsFillWrapOrScroll() {
        let short = TableFit.widths(natural: [80, 60], least: [60, 30], available: 300, floor: 48, cap: 200)
        XCTAssertFalse(short.scrolls)
        XCTAssertEqual(short.widths.reduce(0, +), 300, accuracy: 0.01)
        XCTAssertGreaterThan(short.widths[0], short.widths[1])
        // the owner's table: both columns far wider than the bubble on one line, their words narrow
        let his = TableFit.widths(natural: [620, 300], least: [95, 90], available: 290, floor: 48, cap: 200)
        XCTAssertFalse(his.scrolls)
        XCTAssertEqual(his.widths.reduce(0, +), 290, accuracy: 0.01)
        XCTAssertTrue(his.widths.allSatisfy { $0 >= 90 })
        let wide = TableFit.widths(natural: [300, 120, 140, 400], least: [105, 80, 85, 115], available: 290, floor: 48, cap: 200)
        XCTAssertTrue(wide.scrolls)
        XCTAssertEqual(wide.widths, [200, 120, 140, 200])
        XCTAssertEqual(TableFit.leastWidth(natural: [300, 120, 140, 400], least: [105, 80, 85, 115], floor: 48, cap: 200), 385)
    }

    // decision: PHN-901
    func testARowIsAsTallAsItsTallestCell() {
        // two columns; the first row's right cell is three times as tall as its left one
        let red = Color(red: 1, green: 0, blue: 0), blue = Color(red: 0, green: 0, blue: 1), green = Color(red: 0, green: 1, blue: 0)
        let cells: [(Color, CGFloat)] = [(red, 10), (blue, 30), (green, 10), (green, 10)]
        let view = TableLayout(columns: 2, fit: true, least: [60, 60]) {
            ForEach(Array(cells.enumerated()), id: \.offset) { _, c in
                Rectangle().fill(c.0).frame(width: 50, height: c.1).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        let image = Snapshot.render(view.frame(width: 120), size: CGSize(width: 120, height: 60)).cgImage!
        let px = Snapshot.pixels(image)
        func at(_ x: Int, _ y: Int) -> (UInt8, UInt8, UInt8, UInt8) {
            let i = (y * px.width + x) * 4
            return (px.bytes[i], px.bytes[i + 1], px.bytes[i + 2], px.bytes[i + 3])
        }
        XCTAssertEqual(at(5, 15).3, 0, "under the short cell, its row's room is empty")
        XCTAssertEqual(at(65, 15).2, 255, "the tall cell in the same row")
        XCTAssertEqual(at(5, 28).1, 0, "the next row starts only under the tall cell")
        XCTAssertEqual(at(5, 32).1, 255, "the next row's left cell, under the tall one")
        XCTAssertEqual(at(65, 32).1, 255, "the next row's right cell starts with it")
    }
}
#endif
