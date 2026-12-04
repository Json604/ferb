import AppKit
import SwiftUI
import FerbKit

struct PointerState {
    var target: CGPoint
    var kind: String
    var lastSeen: Date
    /// The task's short name, carried under the pointer (cards.pointer).
    var label: String?
    var display: CGDirectDisplayID
    /// Counts the clicks, so each one draws its ring again.
    var clicks = 0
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

/// One pointer per task (the daemon names each point by its step's root task), gliding to each element FERB acts on
/// and fading after 1.5 s idle; the task's result ends it.
@MainActor
final class CursorController: ObservableObject {
    static let idleSeconds: TimeInterval = 1.5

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
    private var panels: [CGDirectDisplayID: CursorPanel] = [:]
    private var timer: Timer?
    private var screenObserver: NSObjectProtocol?

    /// A global top-left point expressed in a display's own top-left space.
    nonisolated static func localPoint(target: CGPoint, displayOrigin: CGPoint) -> CGPoint {
        CGPoint(x: target.x - displayOrigin.x, y: target.y - displayOrigin.y)
    }

    init(clock: @escaping () -> Date = Date.init, makePanels: Bool = true) {
        self.clock = clock
        self.makePanels = makePanels
        self.enabled = UserDefaults.standard.object(forKey: "cursor.enabled") as? Bool ?? true
        self.reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if makePanels {
            screenObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.closePanels() }   // the next point recreates them
            }
        }
    }

    func point(taskID: String, kind: String, rect: CGRect, display: CGDirectDisplayID, label: String? = nil) {
        guard enabled else { return }
        let target: CGPoint
        switch kind {
        // the field's leading edge, never past its middle (the daemon clips a field to the part its page shows)
        case "type": target = CGPoint(x: min(rect.minX + 12, rect.midX), y: rect.midY)
        default: target = CGPoint(x: rect.midX, y: rect.midY)
        }
        reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let clicks = (pointers[taskID]?.clicks ?? 0) + (kind == "click" ? 1 : 0)
        pointers[taskID] = PointerState(target: target, kind: kind, lastSeen: clock(),
                                        label: label ?? pointers[taskID]?.label, display: display, clicks: clicks)
        if makePanels { showPanel(for: display); startTimer() }
    }

    func end(taskID: String) {
        pointers[taskID] = nil
        if pointers.isEmpty { stopTimer() }
    }

    func sweep() {
        let now = clock()
        for (id, state) in pointers where now.timeIntervalSince(state.lastSeen) > Self.idleSeconds {
            pointers[id] = nil
        }
        if pointers.isEmpty { stopTimer() }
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

struct CursorLayerView: View {
    @ObservedObject var controller: CursorController
    let display: CGDirectDisplayID
    let origin: CGPoint
    private func local(_ s: PointerState) -> CGPoint { CursorController.localPoint(target: s.target, displayOrigin: origin) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(controller.pointers.sorted(by: { $0.key < $1.key }).filter { $0.value.display == display }, id: \.key) { _, state in
                // a click leaves a soft ring where it pressed; typing shows a caret in the field (cards.pointer)
                if state.kind == "click" {
                    ClickRingPulse(clicks: state.clicks, reduceMotion: controller.reduceMotion)
                        .position(x: local(state).x, y: local(state).y)
                } else if state.kind == "type" {
                    TypingCaret()
                        .position(x: local(state).x - 4, y: local(state).y)
                }
                CursorPointerView(label: state.label)
                    .position(x: local(state).x + 8.5, y: local(state).y + 12)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .animation(controller.reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 1.0),
                   value: controller.pointers.mapValues { $0.target.x + $0.target.y * 10_000 })
        .animation(.easeOut(duration: controller.reduceMotion ? 0.15 : 0.3), value: controller.pointers.count)
    }
}

/// A click's ring: it appears where the pointer pressed and fades (each click draws it again).
private struct ClickRingPulse: View {
    let clicks: Int
    let reduceMotion: Bool
    @State private var shown = false

    var body: some View {
        CursorClickRing()
            .scaleEffect(shown || reduceMotion ? 1 : 0.6)
            .opacity(shown ? 1 : 0)
            .onAppear { pulse() }
            .onChange(of: clicks) { _, _ in pulse() }
    }

    private func pulse() {
        shown = false
        withAnimation(Motion.enter) { shown = true }
        withAnimation(Motion.exit.delay(0.6)) { shown = false }
    }
}

/// The caret in a field FERB types into: amber, blinking slowly (still under Reduce Motion).
private struct TypingCaret: View {
    @State private var on = true
    var body: some View {
        RoundedRectangle(cornerRadius: 1).fill(Lamp.amber)
            .frame(width: 2, height: 16)
            .opacity(on ? 1 : 0.2)
            .onAppear {
                guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
                withAnimation(.easeInOut(duration: 0.5).repeatForever(autoreverses: true)) { on = false }
            }
    }
}
