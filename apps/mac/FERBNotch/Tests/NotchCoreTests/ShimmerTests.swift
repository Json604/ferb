import AppKit
import ObjectiveC
import SwiftUI
import XCTest
@testable import FERBNotch
@testable import FerbKit
@testable import NotchCore

/// A running task's live line sweeps (owner 2026-12-03: "the grey/black color moving the words like it happens in most
/// of the chat steps"): a light band crosses its grey words once every 1.8 s, moved by the render server through a Core
/// Animation mask, so it lays out and redraws nothing while it runs or while the chat scrolls (the spinner's lesson,
/// 2026-12-03). Plain words under Reduce Motion, out of view and once the work ends. The windows here are never ordered
/// front.
@MainActor
final class ShimmerTests: XCTestCase {
    private func host<V: View>(_ view: V, size: CGSize) -> (NSHostingView<AnyView>, NSWindow) {
        let host = NSHostingView(rootView: AnyView(view.environment(\.colorScheme, .dark)))
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless,
                              backing: .buffered, defer: true)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        return (host, window)
    }

    private func sweeps(in view: NSView) -> [ShimmerView] {
        ((view as? ShimmerView).map { [$0] } ?? []) + view.subviews.flatMap(sweeps(in:))
    }

    /// Pixels with ink (alpha over a quarter), as positions.
    private func inked(_ view: NSView) throws -> Set<Int> {
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        var out = Set<Int>()
        for y in 0..<rep.pixelsHigh {
            for x in 0..<rep.pixelsWide where (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.25 {
                out.insert(y * rep.pixelsWide + x)
            }
        }
        return out
    }

    final class Box: ObservableObject {
        @Published var live = true
        @Published var paused = false
    }

    struct Holder: View {
        @ObservedObject var box: Box
        var body: some View {
            ShimmerText("Reading the opening hours on three sites", live: box.live, paused: box.paused)
                .frame(width: 300, height: 30, alignment: .leading)
        }
    }

    // decision: APP-1169, APP-800
    func testItSweepsOnTheRenderServerAndStopsOutOfViewHiddenOrDone() throws {
        let box = Box()
        let (host, window) = host(Holder(box: box), size: CGSize(width: 300, height: 30))
        let sweep = try XCTUnwrap(sweeps(in: host).first, "a live line's band is a layer of its own")
        XCTAssertTrue(sweep.isSweeping, "a live line in a window sweeps")
        box.paused = true
        host.layoutSubtreeIfNeeded()
        XCTAssertFalse(sweep.isSweeping, "out of view: no sweep")
        box.paused = false
        host.layoutSubtreeIfNeeded()
        XCTAssertTrue(sweep.isSweeping, "back in view: sweeping again")
        sweep.isHidden = true
        XCTAssertFalse(sweep.isSweeping, "hidden: no sweep")
        sweep.isHidden = false
        XCTAssertTrue(sweep.isSweeping)
        box.live = false
        host.layoutSubtreeIfNeeded()
        XCTAssertTrue(sweeps(in: host).isEmpty, "the work ended: plain words, no band")
        withExtendedLifetime(window) {}
    }

    // decision: APP-718
    func testUnderReduceMotionTheWordsStayPlain() {
        let (host, window) = host(ShimmerText("Checking the result").environment(\.forcedReduceMotion, true),
                                  size: CGSize(width: 300, height: 30))
        XCTAssertTrue(sweeps(in: host).isEmpty, "no band under Reduce Motion")
        withExtendedLifetime(window) {}
    }

    /// The light words lie exactly on the grey ones: the same text, laid out the same, whole or cut short.
    func testTheLightWordsLieOnTheLinesOwnWords() throws {
        for (words, width) in [("Checking the result", 300.0), ("Reading the opening hours on three sites", 300.0),
                               ("Reading the opening hours on three sites and comparing them", 150.0),
                               ("Part 2 of 3 · Reading the opening hours on three sites and comparing them all", 180.0)] {
            let size = CGSize(width: width, height: 20)
            let (plain, w1) = host(Text(words).ink(.caption, color: Shimmer.highlight).lineLimit(1).truncationMode(.tail)
                                    .frame(width: width, height: 20, alignment: .leading), size: size)
            let (live, w2) = host(ShimmerText(words, color: .clear).frame(width: width, height: 20, alignment: .leading),
                                  size: size)
            let sweep = try XCTUnwrap(sweeps(in: live).first)
            sweep.freeze(at: 0.5)
            sweep.layer?.mask = nil                            // the whole of the light words, unmasked
            let reference = try inked(plain), light = try inked(live)
            XCTAssertGreaterThan(reference.count, 100, "\(words): the reference drew")
            let overlap = Double(reference.intersection(light).count) / Double(max(1, reference.union(light).count))
            XCTAssertGreaterThan(overlap, 0.97, "\(words): the light words lie on the line's own (overlap \(overlap))")
            withExtendedLifetime([w1, w2]) {}
        }
    }

    /// A still picture (a golden, a capture of a line at rest) shows plain words: the band rests before the line.
    func testAStillPictureOfALiveLineIsItsPlainWords() throws {
        let words = "Reading the opening hours on three sites"
        let (plain, w1) = host(Text(words).ink(.caption, .dim).lineLimit(1).frame(width: 300, height: 20, alignment: .leading),
                               size: CGSize(width: 300, height: 20))
        let (live, w2) = host(ShimmerText(words).frame(width: 300, height: 20, alignment: .leading),
                              size: CGSize(width: 300, height: 20))
        XCTAssertFalse(sweeps(in: live).isEmpty)
        XCTAssertEqual(try inked(live), try inked(plain), "a still frame of a live line is its plain words")
        withExtendedLifetime([w1, w2]) {}
    }

    /// While a running task's live lines sweep on screen, the chat lays nothing out: no row, no line, for as long as it
    /// runs; and scrolling a long day with them lays out the same rows as without them (those coming into view), plus
    /// each line's light words once, when it is built.
    // decision: APP-1169, APP-800, APP-806
    func testARunningLinesSweepLaysOutNoRowsWhileItRunsOrScrolls() async throws {
        var rows: [Bool: Int] = [:]
        for shimmer in [false, true] {
            let (model, host, window, scroll) = try await runningDay(shimmer: shimmer)
            let clip = scroll.contentView
            var steps = 0
            var built = Set<ObjectIdentifier>()
            let counted = try await Self.layouts(excluding: host) {
                while steps < 200, clip.bounds.minY > 0.5 {
                    clip.scroll(to: CGPoint(x: 0, y: max(0, clip.bounds.minY - 60)))
                    scroll.reflectScrolledClipView(clip)
                    await settle(host)
                    steps += 1
                    sweeps(in: host).forEach { built.insert(ObjectIdentifier($0)) }
                }
            }
            rows[shimmer] = counted.rows
            XCTAssertGreaterThan(steps, 100, "a day long enough to scroll")
            XCTAssertLessThan(counted.rows, steps, "rows are laid out as they come into view (\(counted.rows) in \(steps))")
            if shimmer {
                XCTAssertGreaterThan(built.count, 5, "running lines came into view as the day scrolled")
                // placed once at no size, then at the line's: never again while the chat scrolls
                XCTAssertLessThanOrEqual(counted.words, 2 * built.count,
                                         "each line's light words are laid out when built (\(counted.words) for \(built.count))")
                // back down to a line that sweeps, then let it run
                while !sweeps(in: host).contains(where: { $0.isSweeping && Self.inView($0, clip) }), clip.bounds.maxY < (scroll.documentView?.frame.height ?? 0) {
                    clip.scroll(to: CGPoint(x: 0, y: clip.bounds.minY + 60))
                    scroll.reflectScrolledClipView(clip)
                    await settle(host)
                }
                XCTAssertTrue(sweeps(in: host).contains { $0.isSweeping && Self.inView($0, clip) }, "a running line sweeps in view")
                let idle = try await Self.layouts(excluding: host) {
                    for _ in 0..<20 {
                        try await Task.sleep(nanoseconds: 25_000_000)
                        await settle(host)
                    }
                }
                XCTAssertEqual(idle.rows + idle.words, 0, "half a second of sweeping laid nothing out")
            } else {
                XCTAssertTrue(built.isEmpty, "no band with the sweep off")
            }
            withExtendedLifetime([window, model] as [AnyObject]) {}
        }
        let off = rows[false] ?? 0, on = rows[true] ?? 0
        print("SHIMMER row layouts while scrolling: without \(off), with \(on)")
        // a row with a line lays out as it comes into view, as any row; what is left is noise of a few layouts
        XCTAssertLessThanOrEqual(on, off + off / 20, "the sweep adds no row layouts while scrolling (\(on) against \(off))")
    }

    private static func inView(_ view: NSView, _ clip: NSClipView) -> Bool {
        view.convert(view.bounds, to: clip).intersects(clip.bounds)
    }

    /// Prints a scroll step's cost on the long day with running lines sweeping in view against the same day without the
    /// sweep (FERB_SCALE_BENCH=1; wall-clock, so never part of the suite).
    func testBenchmarkScrollingWithRunningLines() async throws {
        guard ProcessInfo.processInfo.environment["FERB_SCALE_BENCH"] == "1" else { throw XCTSkip("benchmark: FERB_SCALE_BENCH=1") }
        var results: [String] = []
        for round in 0..<6 {
            let shimmer = round % 2 == 1
            let (model, host, window, scroll) = try await runningDay(shimmer: shimmer)
            let clip = scroll.contentView
            var times: [Double] = []
            while times.count < 200, clip.bounds.minY > 0.5 {
                let t = Date()
                clip.scroll(to: CGPoint(x: 0, y: max(0, clip.bounds.minY - 60)))
                scroll.reflectScrolledClipView(clip)
                await settle(host)
                times.append(Date().timeIntervalSince(t) * 1000)
            }
            let sorted = times.sorted()
            results.append(String(format: "SHIMMERBENCH shimmer=%@ steps=%d median=%.2fms mean=%.2fms p95=%.2fms worst=%.1fms",
                                  shimmer ? "on " : "off", times.count, sorted[sorted.count / 2],
                                  times.reduce(0, +) / Double(times.count), sorted[Int(Double(sorted.count) * 0.95)],
                                  sorted.last ?? 0))
            withExtendedLifetime([window, model] as [AnyObject]) {}
        }
        results.forEach { print($0) }
    }

    /// Three stills of the sweep and one at rest, for the owner's look (FERB_SHIMMER_PICTURES names a folder; never part
    /// of the suite).
    func testPicturesOfTheSweep() throws {
        guard let folder = ProcessInfo.processInfo.environment["FERB_SHIMMER_PICTURES"] else { throw XCTSkip("pictures: FERB_SHIMMER_PICTURES") }
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let line = HStack(spacing: 6) {
            ShimmerText("Reading the opening hours on three sites")
            Spinner(size: 9, color: Tone.textDim, paused: true)
        }
        .padding(.horizontal, 14).frame(width: 320, height: 36, alignment: .leading).background(Tone.ink1)
        for (n, phase) in [(1, 0.25), (2, 0.5), (3, 0.75), (0, -1.0)] {
            let (host, window) = host(line, size: CGSize(width: 320, height: 36))
            if phase >= 0 { try XCTUnwrap(sweeps(in: host).first).freeze(at: phase) }
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            let name = n == 0 ? "mac-at-rest.png" : "mac-\(n).png"
            try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: folder).appendingPathComponent(name))
            withExtendedLifetime(window) {}
        }
    }

    // MARK: - Helpers

    /// Turns carrying a running task's line: every 5th of the day's turns, so lines come into view all the way up.
    static let runningLines = 60

    /// The scroll probe's long day (300 entries), every 5th turn with its task's line showing, opened in History at its
    /// newest entry; the sweep on or off for the whole chat.
    private func runningDay(shimmer: Bool) async throws -> (NotchModel, NSHostingView<AnyView>, NSWindow, NSScrollView) {
        let model = NotchModel(rpc: ScriptedRPC(), preferences: scratchDefaults("ShimmerDay"))
        var archive = try TranscriptScrollProbeTests.archive(day: TranscriptScrollProbeTests.day)
        var marked = 0
        for i in archive.turns.indices where i % 5 == 3 && marked < Self.runningLines {
            archive.turns[i].liveLine = LiveProgress(text: "Reading the opening hours on site \(i)", startedAt: Date(), task: true)
            archive.turns[i].status = "working"                      // a live line is a running request's
            marked += 1
        }
        model.conversation = archive
        let host = NSHostingView(rootView: AnyView(ChatBodyView(model: model, animates: false)
            .environment(\.selectableTextGeneration, model.textRenderGeneration)
            .environment(\.liveShimmer, shimmer)))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 440, height: 520),
                              styleMask: .borderless, backing: .buffered, defer: true)
        window.contentView = host                                     // never ordered front or captured
        await settle(host)
        model.selectDay(TranscriptScrollProbeTests.day, focus: false)
        await settle(host)
        let scroll = try XCTUnwrap(scrollView(in: host), "the transcript's scroll view")
        return (model, host, window, scroll)
    }

    /// Layout passes of the chat's row hosts (all but `root`) and of the sweeps' light words while `body` runs.
    static func layouts(excluding root: NSView, during body: () async throws -> Void) async throws -> (rows: Int, words: Int) {
        final class Count { var rows = 0; var words = 0 }
        let count = Count()
        typealias Layout = @convention(c) (AnyObject, Selector) -> Void
        let selector = #selector(NSView.layout)
        var restore: [(Method, IMP)] = []
        for cls in [NSHostingView<AnyView>.self, NSHostingView<ShimmerWords>.self] as [AnyClass] {
            // both classes may answer with the one `layout` they inherit: it is wrapped once, or every layout would be
            // counted twice and the second wrapper, restored over the first, left in place
            guard let method = class_getInstanceMethod(cls, selector), !restore.contains(where: { $0.0 == method })
            else { continue }
            let original = method_getImplementation(method)
            let call = unsafeBitCast(original, to: Layout.self)
            let counting: @convention(block) (AnyObject) -> Void = { view in
                if view is NSHostingView<ShimmerWords> { count.words += 1 } else if view !== root { count.rows += 1 }
                call(view, selector)
            }
            method_setImplementation(method, imp_implementationWithBlock(counting))
            restore.append((method, original))
        }
        defer { restore.reversed().forEach { method_setImplementation($0.0, $0.1) } }
        try await body()
        return (count.rows, count.words)
    }

    private func settle(_ host: NSView) async {
        for _ in 0..<2 {
            host.layoutSubtreeIfNeeded()
            await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
        }
        host.layoutSubtreeIfNeeded()
    }

    private func scrollView(in view: NSView) -> NSScrollView? {
        var found: [NSScrollView] = []
        func walk(_ v: NSView) {
            if let s = v as? NSScrollView { found.append(s) }
            v.subviews.forEach(walk)
        }
        walk(view)
        return found.max { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }
    }
}
