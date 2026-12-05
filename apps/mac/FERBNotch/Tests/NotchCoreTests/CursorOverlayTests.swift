import XCTest
@testable import FERBNotch
@testable import NotchCore

@MainActor
final class CursorOverlayTests: XCTestCase {
    // decision: APP-588
    func testTheOverlayPanelNeverTakesTheMouseOrFocus() {
        let panel = CursorPanel(screenFrame: CGRect(x: 0, y: 0, width: 800, height: 600))
        XCTAssertTrue(panel.ignoresMouseEvents)
        XCTAssertFalse(panel.canBecomeKey)
        XCTAssertFalse(panel.canBecomeMain)
        XCTAssertTrue(panel.collectionBehavior.contains(.canJoinAllSpaces))
        XCTAssertFalse(panel.hidesOnDeactivate)
        XCTAssertEqual(panel.level.rawValue, NSWindow.Level.statusBar.rawValue - 1)
        XCTAssertTrue(panel.collectionBehavior.isSuperset(of: [.fullScreenAuxiliary, .stationary, .ignoresCycle]))
    }

    /// D31 fix round 4 (U1): the overlay's click-through is AppKit's own property, read through NSWindow's own getter,
    /// so the window server is told and a click on the drawn arrow passes through; setting false can't turn it off;
    /// and Accessibility's hit test passes through it too.
    // decision: APP-588
    func testTheOverlayIsClickThroughByAppKitsOwnPropertyAndHiddenFromAccessibility() {
        let panel = CursorPanel(screenFrame: CGRect(x: 0, y: 0, width: 800, height: 600))
        XCTAssertTrue(appKitIgnoresMouseEvents(panel))
        panel.ignoresMouseEvents = false
        XCTAssertTrue(appKitIgnoresMouseEvents(panel))
        XCTAssertFalse(panel.isAccessibilityElement())
        XCTAssertTrue(panel.isAccessibilityHidden())
    }

    // decision: APP-588
    func testTheNotchGlowIsClickThroughTheSameWay() {
        let panel = NotchLightPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                    backing: .buffered, defer: false)
        XCTAssertTrue(appKitIgnoresMouseEvents(panel))
        panel.ignoresMouseEvents = false
        XCTAssertTrue(appKitIgnoresMouseEvents(panel))
        XCTAssertFalse(panel.isAccessibilityElement())
        XCTAssertTrue(panel.isAccessibilityHidden())
        XCTAssertFalse(panel.canBecomeKey)
    }

    // MARK: FERB's pointer while a task acts (owner, 2026-12-05: there the whole time, gliding to each act)

    private final class Clock {
        var now = Date(timeIntervalSinceReferenceDate: 1_000)
        func advance(_ s: TimeInterval) { now = now.addingTimeInterval(s) }
    }

    private func controller(_ clock: Clock, reduceMotion: Bool = false) -> CursorController {
        let c = CursorController(clock: { clock.now }, makePanels: false, reduceMotion: reduceMotion)
        c.enabled = true
        return c
    }

    // decision: APP-588, APP-1226
    func testThePointerGlidesToEachActAlongAnArcAndRestsThere() {
        let clock = Clock()
        let c = controller(clock)
        c.point(taskID: "t1", kind: "click", rect: CGRect(x: 90, y: 90, width: 20, height: 20), display: 1, label: "Booking")
        XCTAssertEqual(c.pointers["t1"]?.target, CGPoint(x: 100, y: 100))
        XCTAssertEqual(c.pointers["t1"]?.glide.duration, 0, "a first pointer appears at its place")
        clock.advance(2)
        c.done(taskID: "t1")
        XCTAssertEqual(c.pointers["t1"]?.resting, true)

        clock.advance(5)
        c.point(taskID: "t1", kind: "type", rect: CGRect(x: 700, y: 400, width: 200, height: 24), display: 1)
        let s = try! XCTUnwrap(c.pointers["t1"])
        XCTAssertEqual(s.target, CGPoint(x: 712, y: 412), "typing goes to the field's leading edge")
        XCTAssertEqual(s.label, "Booking", "the name stays with the task")
        XCTAssertEqual(s.acts, 2)
        XCTAssertFalse(s.resting)
        XCTAssertEqual(s.glide.from, CGPoint(x: 100, y: 100), "it leaves from where it rested")
        XCTAssertGreaterThan(s.glide.duration, 0.3)
        XCTAssertLessThanOrEqual(s.glide.duration, 0.7)
        XCTAssertEqual(s.glide.position(at: clock.now), CGPoint(x: 100, y: 100))
        let mid = s.glide.position(at: clock.now.addingTimeInterval(s.glide.duration / 2))
        // on the way, and bowed above the straight line between the two places
        XCTAssertGreaterThan(mid.x, 100); XCTAssertLessThan(mid.x, 712)
        let lineY = 100 + (mid.x - 100) * (412 - 100) / (712 - 100)
        XCTAssertLessThan(mid.y, lineY - 5)
        XCTAssertTrue(s.glide.moving(at: clock.now.addingTimeInterval(0.1)))
        let end = s.glide.position(at: s.glide.arrival)
        XCTAssertEqual(end.x, 712, accuracy: 0.001); XCTAssertEqual(end.y, 412, accuracy: 0.001)
        XCTAssertFalse(s.glide.moving(at: s.glide.arrival.addingTimeInterval(0.01)))
    }

    /// A retarget mid-glide leaves from where the pointer is then, never jumping back to where the glide began.
    // decision: APP-588
    func testANewActMidGlideLeavesFromWhereThePointerIs() {
        let clock = Clock()
        let c = controller(clock)
        c.point(taskID: "t1", kind: "click", rect: CGRect(x: 0, y: 0, width: 20, height: 20), display: 1)
        c.point(taskID: "t1", kind: "click", rect: CGRect(x: 990, y: 0, width: 20, height: 20), display: 1)
        let first = try! XCTUnwrap(c.pointers["t1"]?.glide)
        clock.advance(first.duration / 3)
        let there = first.position(at: clock.now)
        c.point(taskID: "t1", kind: "click", rect: CGRect(x: 490, y: 590, width: 20, height: 20), display: 1)
        XCTAssertEqual(c.pointers["t1"]?.glide.from, there)
    }

    /// It stays while the task works, between acts too, however long: no timer takes it away (owner 2026-12-05: "why a
    /// timer tho??"); it fades when the task ends, is stopped or pauses.
    // decision: APP-588, APP-1226
    func testItStaysWhileTheTaskWorksWithNoTimerAndFadesAtTheEnd() {
        let clock = Clock()
        let c = controller(clock)
        c.point(taskID: "t1", kind: "click", rect: CGRect(x: 0, y: 0, width: 10, height: 10), display: 1)
        clock.advance(0.3); c.done(taskID: "t1")
        clock.advance(12); c.sweep()
        XCTAssertNotNil(c.shown["t1"], "a model's turn between two acts doesn't take it away")
        c.point(taskID: "t1", kind: "press", rect: CGRect(x: 0, y: 0, width: 400, height: 300), display: 1, wholeWindow: true)
        XCTAssertEqual(c.pointers["t1"]?.target, CGPoint(x: 200, y: 150), "a key to the window: its centre")
        XCTAssertEqual(c.pointers["t1"]?.wholeWindow, true)
        clock.advance(0.2); c.done(taskID: "t1")
        clock.advance(600); c.sweep()
        XCTAssertNotNil(c.shown["t1"], "ten quiet minutes in a running task: still there")
        c.end(taskID: "t1")
        XCTAssertNil(c.shown["t1"], "the task's end: it fades")
        XCTAssertNotNil(c.pointers["t1"]?.endedAt)
        clock.advance(CursorController.fadeSeconds + 0.01); c.sweep()
        XCTAssertNil(c.pointers["t1"], "and is let go once faded")

        c.point(taskID: "t2", kind: "click", rect: CGRect(x: 0, y: 0, width: 10, height: 10), display: 1)
        c.end(taskID: "t2")
        XCTAssertNil(c.shown["t2"], "the task's end fades it at once")
        c.done(taskID: "t2")
        XCTAssertNil(c.shown["t2"], "a late done doesn't bring it back")
    }

    /// A task leaving the running list takes its pointer with it, even when its end event never reached the app.
    // decision: APP-588, APP-1226
    func testATaskNoLongerRunningTakesItsPointerAway() {
        let clock = Clock()
        let c = controller(clock)
        let model = NotchModel(preferences: scratchDefaults())
        model.cursor = c
        model.runningTasks = ["t1": "Booking a table", "t2": "Renewing the permit"]
        c.point(taskID: "t1", kind: "click", rect: CGRect(x: 0, y: 0, width: 10, height: 10), display: 1)
        c.point(taskID: "t2", kind: "click", rect: CGRect(x: 50, y: 0, width: 10, height: 10), display: 1)
        model.runningTasks = ["t2": "Renewing the permit"]
        XCTAssertNil(c.shown["t1"])
        XCTAssertNotNil(c.shown["t2"])
    }

    /// One pointer per acting task, each with its own name.
    // decision: APP-588
    func testEachActingTaskHasItsOwnNamedPointer() {
        let clock = Clock()
        let c = controller(clock)
        c.point(taskID: "t1", kind: "click", rect: CGRect(x: 0, y: 0, width: 10, height: 10), display: 1, label: "Booking a table")
        c.point(taskID: "t2", kind: "type", rect: CGRect(x: 300, y: 300, width: 100, height: 20), display: 1, label: "Renewing the permit")
        XCTAssertEqual(c.shown.count, 2)
        XCTAssertEqual(c.shown["t1"]?.label, "Booking a table")
        XCTAssertEqual(c.shown["t2"]?.label, "Renewing the permit")
        c.end(taskID: "t1")
        XCTAssertEqual(Array(c.shown.keys), ["t2"])
    }

    /// Reduce Motion: each move is a jump (the view fades it in at its new place), and the resting glow doesn't pulse.
    // decision: APP-588
    func testReduceMotionJumpsAndStopsTheBreathing() {
        let clock = Clock()
        let c = controller(clock, reduceMotion: true)
        c.point(taskID: "t1", kind: "click", rect: CGRect(x: 0, y: 0, width: 10, height: 10), display: 1)
        c.point(taskID: "t1", kind: "click", rect: CGRect(x: 600, y: 0, width: 10, height: 10), display: 1)
        XCTAssertEqual(c.pointers["t1"]?.glide.duration, 0)
        XCTAssertEqual(c.pointers["t1"]?.glide.position(at: clock.now), CGPoint(x: 605, y: 5))
        clock.advance(0.2); c.done(taskID: "t1")
        clock.advance(2)
        XCTAssertFalse(c.animating(at: clock.now), "at rest nothing redraws under Reduce Motion")
        let moving = controller(Clock())
        moving.point(taskID: "t1", kind: "click", rect: CGRect(x: 0, y: 0, width: 10, height: 10), display: 1)
        moving.done(taskID: "t1")
        XCTAssertTrue(moving.animating(at: Date(timeIntervalSinceReferenceDate: 1_005)), "it breathes at rest")
    }

    /// The daemon's facts reach the pointer: a point (with `at: "window"`), its done, the task's pause and its result.
    // decision: APP-588
    func testTheDaemonsPointFactsDriveThePointer() {
        let clock = Clock()
        let c = controller(clock)
        let model = NotchModel(rpc: ScriptedRPC(), preferences: scratchDefaults("ferb-cursor-facts"))
        model.cursor = c
        model.receiveBusEvent(["topic": "cursor.point", "data": ["task_id": "t1", "worker_id": "w1", "kind": "press",
                                                                  "rect": [0, 0, 800, 600], "display": 1, "at": "window"]])
        XCTAssertEqual(c.shown["t1"]?.target, CGPoint(x: 400, y: 300))
        XCTAssertEqual(c.shown["t1"]?.wholeWindow, true)
        model.receiveBusEvent(["topic": "cursor.point", "data": ["task_id": "t1", "worker_id": "w1", "phase": "done"]])
        XCTAssertEqual(c.shown["t1"]?.resting, true)
        model.receiveBusEvent(["topic": "task.paused", "data": ["task_id": "t1"]])
        XCTAssertNil(c.shown["t1"])
        model.receiveBusEvent(["topic": "cursor.point", "data": ["task_id": "t2", "worker_id": "w1", "kind": "click",
                                                                  "rect": [10, 10, 20, 20], "display": 1]])
        XCTAssertEqual(c.shown["t2"]?.wholeWindow, false)
        model.receiveBusEvent(["topic": "task.result", "data": ["task_id": "t2", "status": "done", "summary": "Done."]])
        XCTAssertNil(c.shown["t2"])
    }

    private func appKitIgnoresMouseEvents(_ window: NSWindow) -> Bool {
        let selector = #selector(getter: NSWindow.ignoresMouseEvents)
        typealias Getter = @convention(c) (AnyObject, Selector) -> Bool
        guard let imp = class_getMethodImplementation(NSWindow.self, selector) else { return false }
        return unsafeBitCast(imp, to: Getter.self)(window, selector)
    }
}
