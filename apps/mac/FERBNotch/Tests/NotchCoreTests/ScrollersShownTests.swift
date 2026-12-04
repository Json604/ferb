import XCTest

/// Every list that scrolls shows its scroller (owner, 2026-12-04): no scroll view in FERB.app's sources hides it.
final class ScrollersShownTests: XCTestCase {
    // decision: APP-1175
    func testNoScrollViewHidesItsScroller() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources")
        let hidden = ["showsIndicators: false", "scrollIndicators(.hidden", "scrollIndicators(.never",
                      "hasVerticalScroller = false"]
        var found: [String] = []
        let walker = FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)
        while let file = walker?.nextObject() as? URL {
            guard file.pathExtension == "swift", !file.path.contains("/Playground/") else { continue }
            let text = try String(contentsOf: file, encoding: .utf8)
            for mark in hidden where text.contains(mark) { found.append("\(file.lastPathComponent): \(mark)") }
        }
        XCTAssertEqual(found, [])
    }
}
