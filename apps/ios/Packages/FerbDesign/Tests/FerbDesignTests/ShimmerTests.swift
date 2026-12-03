#if canImport(UIKit)
import SwiftUI
import UIKit
import XCTest
@testable import FerbDesign

/// A running task's live line sweeps (owner 2026-12-03: "the grey/black color moving the words like it happens in most
/// of the chat steps"), with FERB.app's numbers: the band is a Core Animation mask moved by the render server over a
/// second copy of the words, so nothing is laid out or drawn again per frame. Plain words in a still picture, out of a
/// window, while hidden and once the work ends.
@MainActor
final class ShimmerTests: XCTestCase {
    private func sweeps(in view: UIView) -> [ShimmerView] {
        ((view as? ShimmerView).map { [$0] } ?? []) + view.subviews.flatMap(sweeps(in:))
    }

    private func window<V: View>(_ view: V) -> (UIWindow, UIHostingController<V>) {
        let host = UIHostingController(rootView: view)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 360, height: 80))
        window.rootViewController = host
        window.isHidden = false
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        return (window, host)
    }

    // decision: APP-1169
    func testTheSameSweepAsTheMacAndAndroid() {
        XCTAssertEqual(Shimmer.period, 1.8)
        XCTAssertEqual(Shimmer.bandEms, 6)
        XCTAssertEqual(Shimmer.centre(phase: 0, width: 300, band: 84), -42)
        XCTAssertEqual(Shimmer.centre(phase: 1, width: 300, band: 84), 342)
        // lighter over grey words on FERB's dark surface, darker over grey words on paper
        XCTAssertEqual(Shimmer.highlight(over: PhoneTone.onFerbDim), .white)
        XCTAssertEqual(Shimmer.highlight(over: PhoneTone.onPaperDim), .black)
    }

    final class Box: ObservableObject { @Published var live = true }

    struct Holder: View {
        @ObservedObject var box: Box
        var body: some View {
            ShimmerText("Reading the opening hours on three sites", live: box.live).frame(width: 320, alignment: .leading)
        }
    }

    // decision: APP-1169
    func testItSweepsInAWindowAndStopsHiddenOrDone() throws {
        let box = Box()
        let (window, host) = window(Holder(box: box))
        let sweep = try XCTUnwrap(sweeps(in: host.view).first, "a live line's band is a layer of its own")
        XCTAssertTrue(sweep.isSweeping, "a live line in a window sweeps")
        sweep.isHidden = true
        XCTAssertFalse(sweep.isSweeping, "hidden: no sweep")
        sweep.isHidden = false
        XCTAssertTrue(sweep.isSweeping)
        box.live = false
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        host.view.layoutIfNeeded()
        XCTAssertTrue(sweeps(in: host.view).isEmpty, "the work ended: plain words, no band")
        withExtendedLifetime(window) {}
    }

    /// A still picture (the screenshots, `stillMotion`) has no band and draws exactly the plain words.
    func testAStillPictureOfALiveLineIsItsPlainWords() {
        let words = "Reading the opening hours on three sites"
        let live = Snapshot.render(ShimmerText(words).padding(8).background(PhoneTone.ferb).stillMotion(), size: nil).cgImage!
        let plain = Snapshot.render(Text(words).phone(.note, PhoneTone.onFerbDim).lineLimit(1).padding(8).background(PhoneTone.ferb).stillMotion(),
                                    size: nil).cgImage!
        XCTAssertEqual(Snapshot.pixels(live).bytes, Snapshot.pixels(plain).bytes, "a still frame of a live line is its plain words")
        let (window, host) = window(ShimmerText(words).stillMotion())
        XCTAssertTrue(sweeps(in: host.view).isEmpty, "no band in a still picture")
        withExtendedLifetime(window) {}
    }

    /// Stills of the sweep for the owner's look, drawn with the same numbers (FERB_SHIMMER_PICTURES names a folder, through
    /// xcodebuild as TEST_RUNNER_FERB_SHIMMER_PICTURES; never part of the suite). ImageRenderer leaves out layers UIKit
    /// draws, so the band is laid over the light words here as the layer's mask lays it.
    func testPicturesOfTheSweep() throws {
        guard let folder = ProcessInfo.processInfo.environment["FERB_SHIMMER_PICTURES"] else { throw XCTSkip("pictures") }
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let words = "Reading the opening hours on three sites"
        for (n, phase) in [(1, 0.25), (2, 0.5), (3, 0.75)] {
            let line = HStack(spacing: 8) {
                Text(words).phone(.note, PhoneTone.onFerbDim).lineLimit(1)
                    .overlay(alignment: .topLeading) {
                        GeometryReader { geo in
                            let band = PhoneInk.note.size * Shimmer.bandEms
                            ShimmerWords(words: words, role: .note, color: Shimmer.highlight(over: PhoneTone.onFerbDim), lines: 1)
                                .mask(alignment: .topLeading) {
                                    LinearGradient(colors: [.clear, .white, .clear], startPoint: .leading, endPoint: .trailing)
                                        .frame(width: band, height: geo.size.height)
                                        .offset(x: Shimmer.centre(phase: phase, width: geo.size.width, band: band) - band / 2)
                                }
                        }
                    }
                Spin(size: 12, color: PhoneTone.onFerbDim)
            }
            .padding(16).frame(width: 360, alignment: .leading).background(PhoneTone.ferb).stillMotion()
            let renderer = ImageRenderer(content: line)
            renderer.scale = 2
            try XCTUnwrap(renderer.uiImage?.pngData()).write(to: URL(fileURLWithPath: folder).appendingPathComponent("iphone-\(n).png"))
        }
    }
}
#endif
