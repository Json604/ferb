import XCTest
@testable import FerbDesign

/// The pull and hold at the top of today's chat that opens the earlier days (the owner, 2026-12-04: "scroll down and
/// hold for 1-2 seconds to go back"; Android's ChatListTest pulls the real list, the UI test a real scroll view): held
/// until the ring fills and let go, it opens once; let go early, eased back, pulled too short or switched off, nothing.
/// The hold's time is the test's own clock (TEST-508).
@MainActor
final class HoldPullTests: XCTestCase {
    /// The hold's clock: a wait ends only when the test says its time has passed.
    private final class Clock {
        private var waiting: [CheckedContinuation<Void, Never>] = []
        func wait() async { await withCheckedContinuation { waiting.append($0) } }
        var pending: Int { waiting.count }
        func pass() {
            let w = waiting
            waiting = []
            w.forEach { $0.resume() }
        }
    }

    private let clock = Clock()

    // a hold let go or eased back leaves its wait behind: it ends here, and finds itself cancelled
    override func tearDown() async throws { clock.pass() }

    private func pulled(_ opened: @escaping () -> Void) -> HoldPullState {
        let s = HoldPullState(wait: { [clock] _ in await clock.wait() })
        s.enabled = true
        s.onOpen = opened
        return s
    }

    /// The hold's whole time passes (the waiting task is running and has run on).
    private func holdPasses() async {
        for _ in 0..<50 where clock.pending == 0 { await Task.yield() }
        clock.pass()
        for _ in 0..<50 { await Task.yield() }
    }

    /// Owner 2026-12-04: "change the earlier message timer to 0.8 seconds".
    // decision: PHN-866
    func testTheHoldIsEightTenthsOfASecond() {
        XCTAssertEqual(HoldPull.hold, 0.8)
    }

    // decision: PHN-698, PHN-865
    func testHeldUntilTheRingFillsAndLetGoItOpensOnce() async {
        var opened = 0
        let s = pulled { opened += 1 }
        s.dragged(HoldPull.reach + 10, firstRow: 16)
        XCTAssertNotNil(s.armedAt, "pulled far enough: the ring fills")
        XCTAssertEqual(s.firstRow, 16)
        await holdPasses()
        XCTAssertTrue(s.full)
        XCTAssertEqual(opened, 0, "nothing while the finger is down")
        s.released()
        XCTAssertEqual(opened, 1)
        XCTAssertFalse(s.full)
        XCTAssertNil(s.armedAt)
    }

    // decision: PHN-698, PHN-865
    func testLetGoEarlyEasedBackOrTooShortItOpensNothing() async {
        var opened = 0
        let s = pulled { opened += 1 }
        s.dragged(HoldPull.reach + 10)
        s.released()
        await holdPasses()
        XCTAssertFalse(s.full, "let go before the ring filled: its time passing later fills nothing")
        XCTAssertEqual(opened, 0)
        // pulled, eased back before the ring filled, pulled again: easing back started it over
        s.dragged(HoldPull.reach + 10)
        s.dragged(HoldPull.reach * HoldPull.letGo - 1)
        XCTAssertNil(s.armedAt)
        await holdPasses()
        XCTAssertFalse(s.full, "the eased-back hold's time passing fills nothing")
        s.dragged(HoldPull.reach + 10)
        s.released()
        XCTAssertEqual(opened, 0)
        // never pulled far enough
        s.dragged(HoldPull.reach - 10)
        XCTAssertNil(s.armedAt)
        await holdPasses()
        s.released()
        XCTAssertEqual(opened, 0)
    }

    // decision: PHN-698, PHN-865
    func testSwitchedOffNothingFillsAndAHoldUnderWayStops() async {
        var opened = 0
        let s = pulled { opened += 1 }
        s.dragged(HoldPull.reach + 10)
        s.enabled = false
        XCTAssertNil(s.armedAt)
        XCTAssertEqual(s.shown, 0)
        await holdPasses()
        s.dragged(HoldPull.reach + 10)
        XCTAssertNil(s.armedAt)
        s.released()
        XCTAssertEqual(opened, 0)
    }

    // decision: PHN-698, PHN-865
    func testUnderReduceMotionTheRingFillsInQuarters() {
        XCTAssertEqual(HoldPull.drawn(0.6, reduce: false), 0.6)
        XCTAssertEqual(HoldPull.drawn(0.6, reduce: true), 0.5)
        XCTAssertEqual(HoldPull.drawn(0.2, reduce: true), 0)
        XCTAssertEqual(HoldPull.drawn(1.3, reduce: true), 1)
    }
}
