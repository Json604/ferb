import AppKit
import SwiftUI
import FerbKit

/// One glide of FERB's pointer: from where it was to the act's place along a slight arc, on a critically damped
/// spring (no overshoot), so every frame is a pure function of the time. A zero duration is a jump (Reduce Motion, a
/// first appearance, another display).
struct CursorGlide: Equatable {
    var from: CGPoint
    var to: CGPoint
    var start: Date
    var duration: TimeInterval

    /// How far the spring has settled by the end (critically damped: 1 - (1 + x)e^-x at x = 7.4 is 99.5%), then scaled
    /// so the glide ends exactly on its target.
    private static let settle = 7.4
    private static let reached = 1 - (1 + settle) * exp(-settle)

    /// About 0.38 s for a short hop up to 0.7 s across a big screen.
    static func duration(from: CGPoint, to: CGPoint) -> TimeInterval {
        let d = hypot(to.x - from.x, to.y - from.y)
        return d < 1 ? 0 : 0.38 + min(Double(d) / 2400, 0.32)
    }

    static func jump(to: CGPoint, at now: Date) -> CursorGlide {
        CursorGlide(from: to, to: to, start: now, duration: 0)
    }

    var arrival: Date { start.addingTimeInterval(duration) }

    func moving(at now: Date) -> Bool { duration > 0 && now < arrival }

    func progress(at now: Date) -> Double {
        guard duration > 0 else { return 1 }
        let t = now.timeIntervalSince(start) / duration
        if t <= 0 { return 0 }
        if t >= 1 { return 1 }
        let x = Self.settle * t
        return (1 - (1 + x) * exp(-x)) / Self.reached
    }

    /// The arc's control point: a bend of an eighth of the distance (at most 48 points), always bowing upward on
    /// screen, the way a hand carries a pointer.
    var control: CGPoint {
        let dx = to.x - from.x, dy = to.y - from.y
        let d = hypot(dx, dy)
        guard d >= 1 else { return to }
        var nx = -dy / d, ny = dx / d
        if ny > 0 { nx = -nx; ny = -ny }
        let bend = min(d / 8, 48)
        return CGPoint(x: (from.x + to.x) / 2 + nx * bend, y: (from.y + to.y) / 2 + ny * bend)
    }

    func position(at now: Date) -> CGPoint {
        point(on: CGFloat(progress(at: now)))
    }

    private func point(on t: CGFloat) -> CGPoint {
        let c = control, u = 1 - t
        return CGPoint(x: u * u * from.x + 2 * u * t * c.x + t * t * to.x,
                       y: u * u * from.y + 2 * u * t * c.y + t * t * to.y)
    }

    /// The arrow leans a little the way it travels (at most 9°), upright at rest.
    func lean(at now: Date) -> Double {
        guard moving(at: now) else { return 0 }
        let a = position(at: now), b = position(at: now.addingTimeInterval(1.0 / 120))
        let vx = Double(b.x - a.x) * 120
        return max(-9, min(9, vx / 260))
    }
}

struct PointerState {
    var target: CGPoint
    var kind: String
    /// The last act or the end of one.
    var lastSeen: Date
    /// The task's short name, carried with the pointer (cards.pointer).
    var label: String?
    var display: CGDirectDisplayID
    /// Counts the acts, so each one plays its mark again.
    var acts = 1
    /// The act ended (the daemon's "done"): the pointer rests and breathes where it acted.
    var resting = false
    /// The element's own place wasn't known: the pointer sits at the window's centre and pulses there.
    var wholeWindow = false
    var glide: CursorGlide
    /// When it first showed (its fade in) and, once the task ended or went quiet, when it began to fade out.
    var shownAt: Date
    var endedAt: Date?
}

/// A transparent, click-through window over one display. It never takes the mouse or focus.
final class CursorPanel: NSPanel {
    init(screenFrame: CGRect) {
        super.init(contentRect: screenFrame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue - 1)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        // AppKit's own property, so the window server is told and a click passes through even on the drawn arrow;
        // hidden from Accessibility, so the system's Accessibility hit test passes through too (D31 fix round 4, U1)
        ignoresMouseEvents = true
        setAccessibilityElement(false)
        setAccessibilityHidden(true)
    }
    /// Always click-through: setting false still sets true, through AppKit's own setter.
    override var ignoresMouseEvents: Bool {
        get { super.ignoresMouseEvents }
        set { super.ignoresMouseEvents = true }
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// One pointer per acting task (the daemon names each point by its step's root task). It glides to each place FERB
/// acts on, plays the act there, then rests and breathes where it acted while the task works. It fades only when the
/// task ends, is stopped or pauses (owner 2026-12-05, of a 20-second rest: "why a timer tho??"): no clock takes it away.
@MainActor
final class CursorController: ObservableObject {
    /// The fade in and the fade out.
    static let fadeSeconds: TimeInterval = 0.35
    /// How long an act's mark plays after the pointer arrives (a caret blinks on while the act is still running).
    static let markSeconds: TimeInterval = 0.9

    @Published private(set) var pointers: [String: PointerState] = [:]
    /// Told the overlay panels' window numbers whenever one is made or they close, so the daemon's click check skips
    /// exactly them (ClickThroughReport, D31 fix round 4).
    var onPanelsChange: (([Int]) -> Void)?
    var enabled: Bool {
        didSet { if !enabled { pointers.removeAll(); stopTimer(); closePanels() } }
    }
    var reduceMotion: Bool
    private let clock: () -> Date
    private let makePanels: Bool
    private let readsReduceMotion: Bool
    private var panels: [CGDirectDisplayID: CursorPanel] = [:]
    private var timer: Timer?
    private var screenObserver: NSObjectProtocol?

    /// A global top-left point expressed in a display's own top-left space.
    nonisolated static func localPoint(target: CGPoint, displayOrigin: CGPoint) -> CGPoint {
        CGPoint(x: target.x - displayOrigin.x, y: target.y - displayOrigin.y)
    }

    /// Where the pointer's tip goes for an act on `rect`: a field's leading edge for typing (never past its middle; the
    /// daemon clips a field to the part its page shows), else the centre (a window's centre when the element's own
    /// place wasn't known).
    nonisolated static func target(kind: String, rect: CGRect, wholeWindow: Bool) -> CGPoint {
        if kind == "type", !wholeWindow { return CGPoint(x: min(rect.minX + 12, rect.midX), y: rect.midY) }
        return CGPoint(x: rect.midX, y: rect.midY)
    }

    init(clock: @escaping () -> Date = Date.init, makePanels: Bool = true, reduceMotion: Bool? = nil) {
        self.clock = clock
        self.makePanels = makePanels
        self.enabled = UserDefaults.standard.object(forKey: "cursor.enabled") as? Bool ?? true
        self.readsReduceMotion = reduceMotion == nil
        self.reduceMotion = reduceMotion ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if makePanels {
            screenObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.closePanels() }   // the next point recreates them
            }
        }
    }

    var now: Date { clock() }

    /// The pointers still on screen (not fading out).
    var shown: [String: PointerState] { pointers.filter { $0.value.endedAt == nil } }

    /// An act is about to happen at `rect` (global top-left points) on `display`: the task's pointer glides there from
    /// where it is now (a new one fades in there).
    func point(taskID: String, kind: String, rect: CGRect, display: CGDirectDisplayID, label: String? = nil,
               wholeWindow: Bool = false) {
        guard enabled else { return }
        if readsReduceMotion { reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
        let now = clock()
        let target = Self.target(kind: kind, rect: rect, wholeWindow: wholeWindow)
        let previous = pointers[taskID]
        let glide: CursorGlide
        if let previous, previous.endedAt == nil, previous.display == display, !reduceMotion {
            let from = previous.glide.position(at: now)
            glide = CursorGlide(from: from, to: target, start: now, duration: CursorGlide.duration(from: from, to: target))
        } else {
            glide = .jump(to: target, at: now)
        }
        let returning = previous.map { $0.endedAt == nil } ?? false
        pointers[taskID] = PointerState(target: target, kind: kind, lastSeen: now, label: label ?? previous?.label,
                                        display: display, acts: (previous?.acts ?? 0) + 1, resting: false,
                                        wholeWindow: wholeWindow, glide: glide,
                                        shownAt: returning ? previous?.shownAt ?? now : now, endedAt: nil)
        if makePanels {
            showPanel(for: display)
            startTimer()
            // the timeline pauses once nothing moves: tell the view again when this glide and its mark are over
            DispatchQueue.main.asyncAfter(deadline: .now() + glide.duration + Self.markSeconds + 0.05) { [weak self] in
                self?.objectWillChange.send()
            }
        }
    }

    /// The act ended (its call returned): the pointer rests where it acted, breathing, while the task works.
    func done(taskID: String) {
        guard var state = pointers[taskID], state.endedAt == nil else { return }
        state.resting = true
        state.lastSeen = clock()
        pointers[taskID] = state
    }

    /// The task ended, was stopped or paused: its pointer fades out.
    func end(taskID: String) {
        guard var state = pointers[taskID], state.endedAt == nil else { return }
        state.endedAt = clock()
        state.glide = .jump(to: state.glide.position(at: clock()), at: clock())
        pointers[taskID] = state
        if makePanels {
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.fadeSeconds + 0.05) { [weak self] in self?.sweep() }
        }
    }

    /// Lets go of the pointers whose fade is over.
    func sweep() {
        let now = clock()
        for (id, state) in pointers {
            if let ended = state.endedAt {
                if now.timeIntervalSince(ended) >= Self.fadeSeconds { pointers[id] = nil }
            }
        }
        if pointers.isEmpty { stopTimer() }
    }

    /// Whether anything draws differently from one frame to the next at `now` (the view's timeline runs only then).
    func animating(at now: Date) -> Bool {
        pointers.values.contains { s in
            if let ended = s.endedAt { return now.timeIntervalSince(ended) < Self.fadeSeconds }
            if now.timeIntervalSince(s.shownAt) < Self.fadeSeconds { return true }
            if s.glide.moving(at: now) || now.timeIntervalSince(s.glide.arrival) < Self.markSeconds { return true }
            if s.kind == "type" && !s.resting { return true }   // the caret blinks while FERB types
            return !reduceMotion                                // the resting glow breathes
        }
    }

    private func startTimer() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sweep() }
        }
    }

    private func stopTimer() { timer?.invalidate(); timer = nil }

    private func closePanels() {
        panels.values.forEach { $0.orderOut(nil) }
        panels.removeAll()
        panelsChanged()
    }

    private func panelsChanged() {
        onPanelsChange?(panels.values.map(\.windowNumber).sorted())
    }

    /// Global points are top-left origin (display bounds); the panel takes the screen's AppKit frame and its
    /// SwiftUI content is top-left too, so a pointer lands at its target minus the display's origin.
    private func showPanel(for display: CGDirectDisplayID) {
        if let panel = panels[display] { panel.orderFrontRegardless(); return }
        guard let screen = NSScreen.screens.first(where: {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == display
        }) else { return }
        let panel = CursorPanel(screenFrame: screen.frame)
        let origin = CGDisplayBounds(display).origin
        panel.contentView = NSHostingView(rootView: CursorLayerView(controller: self, display: display, origin: origin))
        panel.setFrame(screen.frame, display: false)
        panels[display] = panel
        panelsChanged()                                  // reported before it is first on screen
        panel.orderFrontRegardless()
    }
}

/// The overlay's content on one display: the pointers drawn for the time now, refreshed every frame only while one
/// moves, plays a mark, fades or breathes (the breathing at 24 frames a second).
struct CursorLayerView: View {
    @ObservedObject var controller: CursorController
    let display: CGDirectDisplayID
    let origin: CGPoint

    var body: some View {
        let now = controller.now
        let lively = controller.animating(at: now)
        let moving = controller.pointers.values.contains {
            $0.glide.moving(at: now) || now.timeIntervalSince($0.glide.arrival) < CursorController.markSeconds
                || $0.endedAt != nil || now.timeIntervalSince($0.shownAt) < CursorController.fadeSeconds
        }
        TimelineView(.animation(minimumInterval: moving ? nil : 1.0 / 24, paused: !lively)) { context in
            CursorScene(pointers: controller.pointers.filter { $0.value.display == display },
                        now: lively ? context.date : now, origin: origin, reduceMotion: controller.reduceMotion)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Every pointer at one moment: a pure drawing of the states at `now`, so the overlay, the tests and the pictures
/// draw the same frames.
struct CursorScene: View {
    let pointers: [String: PointerState]
    let now: Date
    var origin: CGPoint = .zero
    var reduceMotion = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(pointers.sorted(by: { $0.key < $1.key }), id: \.key) { _, state in
                CursorFigure(state: state, now: now, origin: origin, reduceMotion: reduceMotion)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// One task's pointer at `now`: its mark where it acts, then the arrow at its place on the glide.
struct CursorFigure: View {
    let state: PointerState
    let now: Date
    let origin: CGPoint
    let reduceMotion: Bool

    var body: some View {
        let at = CursorController.localPoint(target: state.glide.position(at: now), displayOrigin: origin)
        let spot = CursorController.localPoint(target: state.target, displayOrigin: origin)
        let since = now.timeIntervalSince(state.glide.arrival)          // < 0 while gliding
        let mark = since / CursorController.markSeconds
        let arrived = since >= 0
        ZStack(alignment: .topLeading) {
            if arrived && mark < 1 {
                if state.wholeWindow {
                    CursorRipple(progress: mark, reduceMotion: reduceMotion, wide: true)
                        .position(x: spot.x, y: spot.y)
                }
                switch state.kind {
                case "click", "drag":
                    if !state.wholeWindow {
                        CursorRipple(progress: mark, reduceMotion: reduceMotion).position(x: spot.x, y: spot.y)
                    }
                case "press":
                    CursorKeycap(progress: mark, reduceMotion: reduceMotion).position(x: spot.x - 16, y: spot.y + 2)
                case "scroll":
                    CursorScrollHint(progress: mark, reduceMotion: reduceMotion).position(x: spot.x - 16, y: spot.y + 6)
                default:
                    EmptyView()
                }
            }
            // typing: the caret shows while FERB types and blinks a moment after (on through Reduce Motion)
            if state.kind == "type", arrived, !state.resting || mark < 1 {
                CursorCaret(on: reduceMotion || Int(max(since, 0) / 0.45) % 2 == 0)
                    .position(x: spot.x - 5, y: spot.y)
            }
            CursorPointerView(label: state.label, glow: glow, press: press(mark: mark, arrived: arrived),
                              lean: reduceMotion ? 0 : state.glide.lean(at: now))
                .opacity(opacity)
                .scaleEffect(entrance, anchor: .topLeading)
                .offset(x: at.x, y: at.y)
        }
    }

    /// Bright while it works; breathing slowly (2.8 s) once the act has ended; steady under Reduce Motion.
    private var glow: Double {
        guard state.resting else { return 0.85 }
        if reduceMotion { return 0.55 }
        return 0.55 + 0.3 * sin(now.timeIntervalSince(state.lastSeen) * 2 * .pi / 2.8 - .pi / 2)
    }

    /// A click sinks the arrow a little as the ripple starts.
    private func press(mark: Double, arrived: Bool) -> CGFloat {
        guard !reduceMotion, arrived, ["click", "drag"].contains(state.kind), mark < 0.3 else { return 1 }
        return 1 - 0.12 * CGFloat(sin(mark / 0.3 * .pi))
    }

    private var opacity: Double {
        if let ended = state.endedAt { return max(0, 1 - now.timeIntervalSince(ended) / CursorController.fadeSeconds) }
        let shown = min(1, max(0, now.timeIntervalSince(state.shownAt) / CursorController.fadeSeconds))
        // Reduce Motion: each move is a jump, so the pointer fades in at its new place instead of gliding
        if reduceMotion && state.acts > 1 { return min(shown, min(1, max(0, now.timeIntervalSince(state.glide.start) / 0.2))) }
        return shown
    }

    private var entrance: CGFloat {
        guard !reduceMotion else { return 1 }
        let t = min(1, max(0, now.timeIntervalSince(state.shownAt) / CursorController.fadeSeconds))
        return 0.7 + 0.3 * CGFloat(1 - pow(1 - t, 3))
    }
}
