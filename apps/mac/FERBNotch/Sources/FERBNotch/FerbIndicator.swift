import AppKit
import Combine
import SwiftUI
import FerbKit

enum FERBScreenEdge: String { case top, right, bottom, left }

/// The movable, compact FERB handle lives on the chosen display edge while the conversation panel is closed.
final class FerbIndicatorPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// What makes the closed, docked handle take a press (owner, 2026-11-04, APP-705). Docked and closed, the handle
/// draws nothing, and the window server passes a press on a fully transparent pixel through to the window below, so
/// the camera housing could only be reached by hovering it open first. This fill covers the housing alone at an alpha
/// no one can see (the housing has no pixels; its rounded lower corners sit over the menu bar), so a press there
/// reaches the handle whatever the hover setting, while the strip below and the rest of the menu bar stay
/// click-through. It is never a hit target itself: the press goes to the handle's own click and drag path.
private final class HandlePressShape: NSView {
    /// Any alpha above zero counts as a hit for the window server (probed on macOS 27.2: 0 passed through, 0.002
    /// hit); 0.01 stays clear of rounding to zero in an 8-bit backing.
    static let alpha: CGFloat = 0.01
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override var isOpaque: Bool { false }
    override init(frame: NSRect) {
        super.init(frame: frame)
        layerContentsRedrawPolicy = .duringViewResize
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// The housing's outline: square along the screen's top edge, its two lower corners rounded like the camera's.
    override func draw(_ dirtyRect: NSRect) {
        let r = min(10, bounds.height / 2, bounds.width / 2)
        let path = NSBezierPath()
        path.move(to: CGPoint(x: bounds.minX, y: bounds.maxY))
        path.line(to: CGPoint(x: bounds.maxX, y: bounds.maxY))
        path.appendArc(from: CGPoint(x: bounds.maxX, y: bounds.minY), to: CGPoint(x: bounds.midX, y: bounds.minY), radius: r)
        path.appendArc(from: CGPoint(x: bounds.minX, y: bounds.minY), to: CGPoint(x: bounds.minX, y: bounds.maxY), radius: r)
        path.close()
        NSColor.black.withAlphaComponent(Self.alpha).setFill()
        path.fill()
    }
}

/// The camera housing's topmost point row, in a window of its own that reaches one point above the screen's top edge
/// (NotchDocking.edgeRow, APP-710; owner, 2026-11-04: "it should work at all notch area"). It draws the same invisible
/// fill as the housing and hands every press, drag and pointer move to the handle, closed or inside the open surface,
/// so the topmost row opens or drags FERB exactly as the rest of the housing does.
final class NotchEdgeRowView: NSView {
    weak var handle: FerbIndicatorControl?
    private var tracking: NSTrackingArea?
    override var isOpaque: Bool { false }
    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(false)
        registerForDraggedTypes(FileDropSession.dragTypes)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // A file drag over the top row is a drag over the handle (FileDropSession).
    private var drops: FileDropSession? { handle?.drops }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        drops?.entered(.edgeRow, sender.draggingPasteboard) ?? []
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        drops?.updated(.edgeRow, sender.draggingPasteboard) ?? []
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { drops?.exited(.edgeRow) }
    override func draggingEnded(_ sender: NSDraggingInfo) { drops?.exited(.edgeRow) }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { drops?.drop(sender.draggingPasteboard) ?? false }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(HandlePressShape.alpha).setFill()
        bounds.fill()
    }

    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseEnteredAndExited, .mouseMoved, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
        super.updateTrackingAreas()
    }

    override func mouseEntered(with event: NSEvent) { handle?.onPointerChanged?() }
    override func mouseExited(with event: NSEvent) { handle?.onPointerChanged?() }
    override func mouseMoved(with event: NSEvent) { handle?.onPointerChanged?() }
    // The handle reads the global pointer, never the event's window position, so the press works from this window.
    override func mouseDown(with event: NSEvent) { handle?.mouseDown(with: event) }
    override func mouseDragged(with event: NSEvent) { handle?.mouseDragged(with: event) }
    override func mouseUp(with event: NSEvent) { handle?.mouseUp(with: event) }
}

final class FerbIndicatorControl: NSView {
    var onDragBegan: ((CGPoint) -> Void)?
    var onDragged: ((CGPoint) -> Void)?
    var onDragEnded: ((CGPoint) -> Void)?
    var onClick: (() -> Void)?
    var onPointerChanged: (() -> Void)?
    private var pointerTracking: NSTrackingArea?
    private var dragBeganAt: CGPoint?
    private var isDragging = false
    private let model: NotchModel
    private var observation: AnyCancellable?
    private var isResting = false
    /// Under the pointer it brightens one step; under a press it sinks (notch.pill, APP-779).
    private var isHovered = false { didSet { if oldValue != isHovered { refreshAppearance() } } }
    private var isPressed = false { didSet { if oldValue != isPressed { refreshAppearance() } } }
    private var breathing = false
    var isDocked = false { didSet { if oldValue != isDocked { refreshAppearance() } } }
    var isAttached = false { didSet { if oldValue != isAttached { refreshAppearance() } } }
    private let logo = NSImageView(frame: CGRect(x: 5, y: 4, width: 22, height: 22))
    private let statusDot = NSView(frame: CGRect(x: 45, y: 12, width: 6, height: 6))
    private let homeLine = NSView()
    private let pressShape = HandlePressShape()

    init(model: NotchModel) {
        self.model = model
        super.init(frame: CGRect(x: 0, y: 0, width: 58, height: 30))
        wantsLayer = true
        layer?.cornerRadius = 15
        layer?.borderWidth = 0
        pressShape.isHidden = true
        addSubview(pressShape)
        if let url = Bundle.module.url(forResource: "ferb-mark", withExtension: "svg"),
           let image = NSImage(contentsOf: url) {
            logo.image = image
        }
        logo.imageScaling = .scaleProportionallyUpOrDown
        logo.wantsLayer = true
        logo.layer?.cornerRadius = 5
        logo.layer?.masksToBounds = true
        addSubview(logo)
        homeLine.wantsLayer = true
        homeLine.layer?.cornerRadius = 2
        // the resting line: FERB's ivory at 78 % with a soft shadow, never the system's window colour (notch.closed)
        homeLine.layer?.backgroundColor = NSColor(Tone.text).withAlphaComponent(0.78).cgColor
        homeLine.layer?.shadowColor = NSColor.black.cgColor
        homeLine.layer?.shadowOpacity = 0.45
        homeLine.layer?.shadowRadius = 2
        homeLine.layer?.shadowOffset = .zero
        homeLine.alphaValue = 0
        addSubview(homeLine)
        statusDot.wantsLayer = true
        statusDot.layer?.cornerRadius = 3
        statusDot.layer?.shadowOffset = .zero
        addSubview(statusDot)
        observation = model.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.refreshAppearance() }
        }
        refreshAppearance()
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("Open FERB")
        setAccessibilityHelp("Drag FERB to another edge of the screen")
        registerForDraggedTypes(FileDropSession.dragTypes)
    }

    // Files and folders dragged onto the handle or pill (owner, 2026-11-05, D17/D18): FileDropSession decides, springs
    // the chat open and attaches. The window server routes the drag here through the same per-pixel hit test as a
    // press: the housing's alpha-0.01 fill when docked, the pill or its resting line otherwise.
    var drops: FileDropSession { model.drops }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        drops.entered(.handle, sender.draggingPasteboard)
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        drops.updated(.handle, sender.draggingPasteboard)
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { drops.exited(.handle) }
    override func draggingEnded(_ sender: NSDraggingInfo) { drops.exited(.handle) }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { drops.drop(sender.draggingPasteboard) }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setMagneticFusion(_ progress: CGFloat) {
        // Content sinks into the same join as the actual black capsule.
        logo.alphaValue = 1 - progress
        statusDot.alphaValue = 1 - progress
    }

    func setResting(_ resting: Bool, animated: Bool) {
        let animated = animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        guard isResting != resting else { refreshAppearance(); return }
        isResting = resting
        refreshAppearance()
        let changes = {
            (animated ? self.logo.animator() : self.logo).alphaValue = resting ? 0 : 1
            (animated ? self.statusDot.animator() : self.statusDot).alphaValue = resting ? 0 : 1
            (animated ? self.homeLine.animator() : self.homeLine).alphaValue = resting ? 1 : 0
        }
        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.34
                context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.2, 1)
                changes()
            }
        } else {
            changes()
        }
        setAccessibilityLabel("Open FERB")
    }

    override func updateTrackingAreas() {
        if let pointerTracking { removeTrackingArea(pointerTracking) }
        let area = NSTrackingArea(rect: .zero,
                                  options: [.activeAlways, .mouseEnteredAndExited, .mouseMoved, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        pointerTracking = area
        super.updateTrackingAreas()
    }

    // The camera control is a non-key window, then gets reparented into the
    // open chat. Native tracking follows both without relying solely on global
    // mouseMoved delivery (which excludes events delivered to FERB itself).
    override func mouseEntered(with event: NSEvent) { isHovered = true; onPointerChanged?() }
    override func mouseExited(with event: NSEvent) { isHovered = false; isPressed = false; onPointerChanged?() }
    override func mouseMoved(with event: NSEvent) { onPointerChanged?() }

    override func layout() {
        super.layout()
        layoutIndicatorContent()
    }

    private func layoutIndicatorContent() {
        logo.frame = CGRect(x: isResting ? (bounds.width - 22) / 2 : 5, y: 4, width: 22, height: 22)
        statusDot.frame = CGRect(x: bounds.width - 13, y: 12, width: 6, height: 6)
        // Fill to the physical screen edge; only the inward corners are rounded.
        homeLine.frame = bounds
        pressShape.frame = NotchDocking.pressShape(in: bounds)
        homeLine.layer?.cornerRadius = 2.5
        switch model.indicatorEdge {
        case "left": homeLine.layer?.maskedCorners = [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
        case "right": homeLine.layer?.maskedCorners = [.layerMinXMinYCorner, .layerMinXMaxYCorner]
        case "top": homeLine.layer?.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        default: homeLine.layer?.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }

    override func accessibilityPerformPress() -> Bool {
        onClick?()
        return true
    }

    private func refreshAppearance() {
        let glow = model.showsTraceGlow
        logo.isHidden = isDocked
        statusDot.isHidden = isDocked
        homeLine.isHidden = isDocked
        // Inside the open surface the surface takes the press; on its own and docked, only the housing does.
        pressShape.isHidden = !(isDocked && !isAttached)
        setAccessibilityHelp(isDocked ? "Drag below the notch to detach FERB" : "Drag FERB to another edge or onto the Mac notch")
        layoutIndicatorContent()
        // The idle bar has no material capsule, outline, shadow, or status tint. Docked there is no capsule either, and
        // the pill's corner radius would clip the housing's press fill at its square top corners (APP-710).
        layer?.cornerRadius = (isResting || isDocked) ? 0 : 15
        layer?.borderWidth = 0
        let pill = !(isResting || isAttached || isDocked)
        layer?.backgroundColor = pill ? NSColor(isHovered || isPressed || isDragging ? Tone.ink3 : .black).cgColor : nil
        layer?.borderColor = (glow ? NSColor(Lamp.amber) : NSColor.white.withAlphaComponent(0.18)).cgColor
        // held, it lifts off the screen (notch.shell.docking, "Dragging")
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = pill && isDragging ? 0.45 : 0
        layer?.shadowRadius = 10
        layer?.shadowOffset = CGSize(width: 0, height: -6)
        layer?.masksToBounds = false
        // a press sinks what it shows (the kit's sinks, 0.94), about its centre
        let scale: CGFloat = pill && isPressed && !isDragging ? 0.94 : 1
        var sink = CATransform3DMakeTranslation(bounds.midX, bounds.midY, 0)
        sink = CATransform3DScale(sink, scale, scale, 1)
        sink = CATransform3DTranslate(sink, -bounds.midX, -bounds.midY, 0)
        layer?.sublayerTransform = sink
        // FERB's lamps (notch.pill, Mood.lamp): amber working or asking, green done, red couldn't, faint paused, the
        // ink when ready; lit with its glow, breathing while it works
        let (color, mood) = Self.lamp(model)
        statusDot.layer?.backgroundColor = NSColor(color).cgColor
        statusDot.layer?.shadowColor = NSColor(color).cgColor
        statusDot.layer?.shadowOpacity = mood == .ready || mood == .paused ? 0 : 0.7
        statusDot.layer?.shadowRadius = 4
        let breathe = mood == .working && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if breathe != breathing {
            breathing = breathe
            if breathe {
                let pulse = CABasicAnimation(keyPath: "opacity")
                pulse.fromValue = 1
                pulse.toValue = 0.72
                pulse.duration = 0.9
                pulse.autoreverses = true
                pulse.repeatCount = .infinity
                pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                statusDot.layer?.add(pulse, forKey: "breathing")
            } else {
                statusDot.layer?.removeAnimation(forKey: "breathing")
            }
        }
    }

    /// The pill's lamp and the state it says.
    static func lamp(_ model: NotchModel) -> (Color, Mood) {
        if model.daemonPaused { return (Mood.paused.lamp, .paused) }
        switch model.indicatorPhase {
        case .working: return (Lamp.amber, .working)
        case .attention: return (Lamp.amber, .asks)
        case .result:
            return model.session.result?.status == "failed" ? (Lamp.red, .failed) : (Lamp.green, .done)
        case .ready, .draft, .listening, .stopped: return (Tone.text, .ready)
        }
    }

    // Window-local event positions may have been queued before this moving window's
    // latest frame. Sample the global pointer instead of adding a newer window origin.
    var pointerLocation: () -> CGPoint = { NSEvent.mouseLocation }
    private func screenPoint(_ event: NSEvent) -> CGPoint { pointerLocation() }

    override func mouseDown(with event: NSEvent) {
        isPressed = true
        let point = screenPoint(event)
        dragBeganAt = point
        isDragging = false
        onDragBegan?(point)
    }

    override func mouseDragged(with event: NSEvent) {
        guard dragBeganAt != nil else { return }
        let point = screenPoint(event)
        if let start = dragBeganAt, hypot(point.x - start.x, point.y - start.y) >= 3 { isDragging = true }
        if isDragging { onDragged?(point); refreshAppearance() }
    }

    func cancelPointerCapture() {
        dragBeganAt = nil
        isDragging = false
        isPressed = false
    }

    override func mouseUp(with event: NSEvent) {
        guard dragBeganAt != nil else { return }
        let point = screenPoint(event)
        if isDragging { onDragEnded?(point) } else { onClick?() }
        dragBeganAt = nil
        isDragging = false
        isPressed = false
        refreshAppearance()
    }
}
