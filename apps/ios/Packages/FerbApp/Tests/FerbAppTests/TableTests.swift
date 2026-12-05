#if canImport(UIKit)
import FerbDesign
import FerbMobile
import SwiftUI
import UIKit
import XCTest
@testable import FerbAppModel

/// A Markdown table in FERB's words draws as a table (kb PHN-901; Android's TableTest): the library's cells, header and
/// `:---:` alignment reach the design; goldens of his table, a wide one and a short one, at night and noon.
@MainActor
final class TableTests: XCTestCase {
    /// The owner's table (his phone's picture, 2026-12-05).
    static let his = "Comparison with FERB:\n\n" +
        "| Use case | Better fit |\n|---|---|\n" +
        "| Proactive morning briefs and periodic monitoring of connected business accounts | Claude Duet |\n" +
        "| WhatsApp | FERB for your own chats on this Mac |\n" +
        "| Booking, forms and anything that needs your **logged-in** browser | FERB, in your own apps |\n" +
        "| Questions where both are comparable | Either |\n"
    static let wide = "The three plans side by side:\n\n" +
        "| Plan | Monthly price | Storage included | What sharing allows |\n|:---|---:|:---:|---|\n" +
        "| Individual | $9.99 | 100 GB | Only you, on every device |\n" +
        "| Family | $16.99 | 2 TB | Up to five people, each with private folders |\n" +
        "| Professional | $29.99 | 5 TB | Unlimited collaborators with `admin` controls ([details](https://example.com/plans)) |\n"
    static let short = "This weekend:\n\n| Day | High |\n|---|---:|\n| Saturday | 14° |\n| Sunday | 11° |\n"

    private func table(_ md: String) -> (header: [[FerbDesign.RichRun]], rows: [[[FerbDesign.RichRun]]], align: [CellAlign]) {
        for b in Present.rich(md) { if case let .table(h, r, a) = b { return (h, r, a) } }
        XCTFail("no table in \(md)")
        return ([], [], [])
    }
    private func text(_ runs: [FerbDesign.RichRun]) -> String { runs.map(\.text).joined() }

    // decision: PHN-901
    func testTheLibraryHandsOverCellsHeaderAndAlignment() {
        let his = table(Self.his)
        XCTAssertEqual(his.header.map(text), ["Use case", "Better fit"])
        XCTAssertEqual(his.rows.count, 4)
        XCTAssertEqual(text(his.rows[1][0]), "WhatsApp")
        XCTAssertTrue(his.rows[2][0].contains { $0.bold && $0.text == "logged-in" })
        XCTAssertEqual(his.align, [.leading, .leading])
        let wide = table(Self.wide)
        XCTAssertEqual(wide.align, [.leading, .trailing, .center, .leading])
        XCTAssertTrue(wide.rows[2][3].contains { $0.code && $0.text == "admin" })
        XCTAssertTrue(wide.rows[2][3].contains { $0.link == "https://example.com/plans" })
    }

    /// His table fits the bubble (its columns wrap); the wide one keeps the bubble's width: neither runs past it.
    // decision: PHN-901
    func testATableNeverRunsPastTheBubble() {
        for md in [Self.his, Self.wide, Self.short] {
            let bubble = FerbRichBubble { RichBlocksView(Present.rich(md), look: .onBlack, key: "t") }.stillMotion()
            let size = AppSnapshot.render(bubble.frame(width: 402).fixedSize(horizontal: false, vertical: true), size: nil).size
            XCTAssertLessThanOrEqual(size.width, 402.5, md)
        }
    }

    private func shot(_ ask: String, _ md: String, _ name: String, hour: Double) {
        let page = PhoneScreen(moment: .lab(hour), glide: false) {
            VStack(alignment: .leading, spacing: 10) {
                OwnerBubble(ask)
                FerbRichBubble { RichBlocksView(Present.rich(md), look: .onBlack, key: name) }
            }
            .padding(.horizontal, 16).padding(.top, 24).frame(maxHeight: .infinity, alignment: .top)
        }
        .frame(width: 402, height: 620)
        .environment(\.chatViewport, 700)
        .stillMotion()
        AppSnapshot.assert(page, size: CGSize(width: 402, height: 620), path: "app/tables/\(name).png")
        if let dir = ProcessInfo.processInfo.environment["FERB_TABLE_SHOTS"], !dir.isEmpty {
            let url = URL(fileURLWithPath: dir).appendingPathComponent("iphone-\(name).png")
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let content = page.environment(\.colorScheme, .light)
            let renderer = ImageRenderer(content: AnyView(content))
            renderer.proposedSize = ProposedViewSize(width: 402, height: 620)
            renderer.scale = 2
            try? renderer.uiImage?.pngData()?.write(to: url)
        }
    }

    // decision: PHN-901
    func testGoldenTables() {
        for (hour, when) in [(22.5, "night"), (12.5, "noon")] {
            shot("Claude Duet or FERB?", Self.his, "table-his-\(when)", hour: hour)
            shot("Compare the storage plans", Self.wide, "table-wide-\(when)", hour: hour)
            shot("Weekend weather?", Self.short, "table-short-\(when)", hour: hour)
        }
    }
}
#endif
