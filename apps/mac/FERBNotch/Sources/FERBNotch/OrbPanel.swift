import AppKit
import SwiftUI
import NotchCore
import FerbKit

/// The orb's window: a transparent canvas centred on the orb, above the menu bar on every Space. It never takes a
/// click (the drag card is its own small window above it), never becomes key and never activates FERB, so the owner's
/// focus stays where it was (AGENTS.md rule 10).
final class OrbPanel: NSPanel, OrbSurface {
    static let canvas = CGSize(width: 600, height: 220)
    /// The most the bubble beside the guide takes; it is sized to its words.
    static let bubbleWidth: CGFloat = 250
    static let orbLevel = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
    /// As PanelCoordinator's overlay windows: every Space, beside full-screen apps, never in the window cycle.
    static let overlayBehavior: NSWindow.CollectionBehavior = [
        .canJoinAllSpaces, .canJoinAllApplications, .stationary,
        .ignoresCycle, .fullScreenAuxiliary, .fullScreenDisallowsTiling
    ]

    let state = OrbViewState()
    private let card = OrbCardPanel()
    private lazy var demo = DragDemoPanel(image: Self.mark)

    /// FERB's mark as the faded copy that shows the drag (APP-639): the guide's own face, not the app's icon.
    @MainActor static let mark: NSImage = {
        let renderer = ImageRenderer(content: FerbMark(size: OrbController.size.width, mood: .ready))
        renderer.scale = 2
        return renderer.nsImage ?? NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
    }()
    private var center = CGPoint.zero
    var onDropAccepted: (() -> Void)? {
        get { card.cardView.onDropAccepted }
        set { card.cardView.onDropAccepted = newValue }
    }

    init() {
        super.init(contentRect: CGRect(origin: .zero, size: Self.canvas), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: true)
        title = "FERB guide"
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        canBecomeVisibleWithoutLogin = false
        level = Self.orbLevel
        collectionBehavior = Self.overlayBehavior
        animationBehavior = .none
        ignoresMouseEvents = true
        let hosting = NSHostingView(rootView: OrbCanvas(state: state))
        hosting.sizingOptions = []
        contentView = hosting
        card.cardView.showFace(state)
        card.cardView.onDragBegan = { [weak self] in self?.demo.stop() }
    }

    /// Always click-through: setting false still sets true, through AppKit's own setter.
    override var ignoresMouseEvents: Bool {
        get { super.ignoresMouseEvents }
        set { super.ignoresMouseEvents = true }
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    func place(center: CGPoint) {
        self.center = center
        setFrameOrigin(CGPoint(x: center.x - Self.canvas.width / 2, y: center.y - Self.canvas.height / 2))
        placeLogo()
        if state.instruction != nil { updateBubbleSide() }
    }

    func setAppearance(scale: CGFloat, opacity: CGFloat) {
        state.scale = scale
        state.opacity = opacity
        card.alphaValue = opacity
        placeLogo()
    }

    func setInstruction(_ line: IntroLine?) {
        state.instruction = line
        if line != nil { updateBubbleSide() }
    }

    func demonstrateDrag(to point: CGPoint?) {
        guard let point, state.holding else { demo.stop(); return }
        demo.run(from: center, to: point)
    }

    func setDragItem(_ url: URL?) { setDragItems(url.map { [$0] } ?? []) }

    func setDragItems(_ urls: [URL]) {
        let url = urls.first
        if url == nil { demo.stop() }
        card.cardView.urls = urls
        state.holding = url != nil
        card.ignoresMouseEvents = url == nil
    }

    func setWaiting(_ waiting: Bool) { state.waiting = waiting }

    func show() {
        orderFrontRegardless()
        showCard()
    }

    func hide() {
        demo.stop()
        hideCard()
        orderOut(nil)
    }

    private func placeLogo() {
        let width = OrbCardPanel.size.width * state.scale
        let height = OrbCardPanel.size.height * state.scale
        card.setFrame(CGRect(x: center.x - width / 2, y: center.y - height / 2,
                             width: width, height: height), display: true)
    }

    private func showCard() {
        if card.parent == nil { addChildWindow(card, ordered: .above) }
        card.orderFrontRegardless()
    }

    private func hideCard() {
        if card.parent != nil { removeChildWindow(card) }
        card.orderOut(nil)
    }

    /// The bubble sits toward the nearer edge of the orb's screen (away from the window the orb points at, which is
    /// usually nearer the middle), unless only the other side has room.
    private func updateBubbleSide() {
        let screens = NSScreen.screens.map(\.visibleFrame)
        guard let screen = screens.first(where: { $0.contains(center) }) ?? screens.first else { return }
        let reach = OrbController.size.width / 2 + 12 + Self.bubbleWidth
        let leftFits = center.x - reach >= screen.minX
        let rightFits = center.x + reach <= screen.maxX
        let left = center.x < screen.midX ? (leftFits || !rightFits) : (!rightFits && leftFits)
        if state.bubbleOnLeft != left { state.bubbleOnLeft = left }
    }
}

/// The small window holding the draggable FERB icon: the only part of the orb that takes the mouse. It never becomes
/// key and never activates FERB.
final class OrbCardPanel: NSPanel {
    static let size = OrbController.size
    let cardView = DragCardView(frame: CGRect(origin: .zero, size: OrbCardPanel.size))

    init() {
        super.init(contentRect: CGRect(origin: .zero, size: Self.size), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: true)
        title = "FERB logo"
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        canBecomeVisibleWithoutLogin = false
        level = OrbPanel.orbLevel
        collectionBehavior = OrbPanel.overlayBehavior
        animationBehavior = .none
        contentView = cardView
        ignoresMouseEvents = true
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// The way to drag the logo, shown before the owner does it (APP-639): a faded copy glides from the logo beside System
/// Settings into its list, fades, and starts over every few seconds until the owner drags the logo, the drop is
/// accepted or the dock ends. Click-through and never key, like the guide.
final class DragDemoPanel: NSPanel {
    private var from = CGPoint.zero
    private var to = CGPoint.zero
    private var timer: Timer?
    /// The glide itself, a frame at a time along its arc.
    private var glide: Timer?

    init(image: NSImage) {
        super.init(contentRect: CGRect(origin: .zero, size: OrbCardPanel.size), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: true)
        title = "FERB drag guide"
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        level = OrbPanel.orbLevel
        collectionBehavior = OrbPanel.overlayBehavior
        animationBehavior = .none
        ignoresMouseEvents = true
        let view = NSImageView(image: image)
        view.imageScaling = .scaleProportionallyUpOrDown
        contentView = view
    }

    /// Always click-through: setting false still sets true, through AppKit's own setter.
    override var ignoresMouseEvents: Bool {
        get { super.ignoresMouseEvents }
        set { super.ignoresMouseEvents = true }
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func run(from: CGPoint, to: CGPoint) {
        self.from = from
        self.to = to
        guard timer == nil else { return }               // a moved Settings window only changes where it goes
        pass()
        timer = Timer.scheduledTimer(withTimeInterval: 3.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pass() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        glide?.invalidate()
        glide = nil
        orderOut(nil)
    }

    /// Where the mark is `p` (0…1, eased) of the way: on a smoothstep arc that rises 30 pt at its middle (setup.guide).
    static func point(from: CGPoint, to: CGPoint, progress raw: Double) -> CGPoint {
        let t = min(max(raw, 0), 1)
        let p = t * t * (3 - 2 * t)
        return CGPoint(x: from.x + (to.x - from.x) * p, y: from.y + (to.y - from.y) * p + sin(p * .pi) * 30)
    }

    private func frame(at point: CGPoint) -> CGRect {
        CGRect(x: point.x - OrbCardPanel.size.width / 2, y: point.y - OrbCardPanel.size.height / 2,
               width: OrbCardPanel.size.width, height: OrbCardPanel.size.height)
    }

    /// One pass: fades in 0.25 s to 0.7, glides 1.3 s on its arc into the list, fades 0.45 s (setup.guide).
    private func pass() {
        glide?.invalidate()
        glide = nil
        setFrame(frame(at: from), display: false)
        alphaValue = 0
        orderFrontRegardless()
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.25
            animator().alphaValue = 0.7
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.timer != nil else { return }
                let start = CACurrentMediaTime()
                self.glide = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        let raw = (CACurrentMediaTime() - start) / 1.3
                        self.setFrame(self.frame(at: Self.point(from: self.from, to: self.to, progress: raw)), display: true)
                        guard raw >= 1 else { return }
                        self.glide?.invalidate()
                        self.glide = nil
                        NSAnimationContext.runAnimationGroup { context in
                            context.duration = 0.45
                            self.animator().alphaValue = 0
                        }
                    }
                }
            }
        })
    }
}
