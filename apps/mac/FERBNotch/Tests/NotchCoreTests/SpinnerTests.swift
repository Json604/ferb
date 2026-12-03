import AppKit
import SwiftUI
import XCTest
@testable import FerbKit

/// FERB's one spinner (PHN-851) turns in a Core Animation layer, on the render server: a running task's spinners cost
/// the main thread nothing per frame while the owner scrolls (2026-12-03: drawn by SwiftUI at 30 frames a second they
/// were 0.2 to 0.3 ms of every scroll step). Its look, its pause out of view (APP-800) and its still dot under Reduce
/// Motion (APP-718) are as before.
@MainActor
final class SpinnerTests: XCTestCase {
    private func host<V: View>(_ view: V, size: CGFloat) -> (NSHostingView<AnyView>, NSWindow) {
        let host = NSHostingView(rootView: AnyView(view.environment(\.colorScheme, .dark)))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: size, height: size), styleMask: .borderless,
                              backing: .buffered, defer: true)
        window.contentView = host                                     // never ordered front or captured
        host.layoutSubtreeIfNeeded()
        return (host, window)
    }

    private func arcs(in view: NSView) -> [SpinnerArcView] {
        ((view as? SpinnerArcView).map { [$0] } ?? []) + view.subviews.flatMap(arcs(in:))
    }

    /// Pixels drawn (alpha over a half), as a set of positions.
    private func drawn(_ view: NSView) throws -> Set<Int> {
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        var out = Set<Int>()
        for y in 0..<rep.pixelsHigh {
            for x in 0..<rep.pixelsWide where (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.5 {
                out.insert(y * rep.pixelsWide + x)
            }
        }
        return out
    }

    final class Box: ObservableObject {
        @Published var paused = false
        @Published var hidden = false
    }

    struct Holder: View {
        @ObservedObject var box: Box
        var body: some View {
            Spinner(size: 24, color: .white, paused: box.paused).opacity(1).frame(width: 40, height: 40)
        }
    }

    // decision: APP-800, APP-718
    func testItTurnsInItsOwnLayerAndStopsWhenPausedOrHidden() throws {
        let box = Box()
        let (host, window) = host(Holder(box: box), size: 40)
        let arc = try XCTUnwrap(arcs(in: host).first, "the spinner's arc is a layer of its own")
        XCTAssertTrue(arc.isTurning, "a spinner in a window turns")
        box.paused = true
        host.layoutSubtreeIfNeeded()
        XCTAssertFalse(arc.isTurning, "paused out of view: no turning")
        box.paused = false
        host.layoutSubtreeIfNeeded()
        XCTAssertTrue(arc.isTurning, "back in view: turning again")
        arc.isHidden = true
        XCTAssertFalse(arc.isTurning, "hidden: no turning")
        arc.isHidden = false
        XCTAssertTrue(arc.isTurning)
        arc.removeFromSuperview()
        XCTAssertFalse(arc.isTurning, "out of the window: no turning")
        withExtendedLifetime(window) {}
    }

    // decision: APP-718
    func testUnderReduceMotionItIsAStillDot() {
        let (host, window) = host(Spinner(size: 24, color: .white).environment(\.forcedReduceMotion, true), size: 40)
        XCTAssertTrue(arcs(in: host).isEmpty, "no turning arc under Reduce Motion")
        withExtendedLifetime(window) {}
    }

    /// The same 70% of a circle with round ends as the spinner SwiftUI drew, in the same place (PHN-851).
    func testItDrawsTheSameArc() throws {
        let size: CGFloat = 48
        let (layered, w1) = host(Spinner(size: size, color: .white, paused: true), size: size)
        let reference = Circle().trim(from: 0, to: 0.7)
            .stroke(Color.white, style: StrokeStyle(lineWidth: max(1.4, size * 0.14), lineCap: .round))
            .padding(max(0.7, size * 0.07))
            .frame(width: size, height: size)
        let (drawnBySwiftUI, w2) = host(reference, size: size)
        let new = try drawn(layered), old = try drawn(drawnBySwiftUI)
        XCTAssertGreaterThan(old.count, 100, "the reference arc drew")
        let overlap = Double(new.intersection(old).count) / Double(new.union(old).count)
        XCTAssertGreaterThan(overlap, 0.9, "the same arc (\(new.count) pixels against \(old.count), overlap \(overlap))")
        withExtendedLifetime([w1, w2]) {}
    }
}
