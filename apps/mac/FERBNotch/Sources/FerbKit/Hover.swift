import AppKit
import OSLog
import SwiftUI

// APP-753, APP-756: the one hover source for everything in the chat a click opens or reveals. FERB's notch and sticky
// window are non-activating panels and FERB is almost never the active app, so SwiftUI's `.onHover` (whose tracking
// follows the active app) never fires there. This is AppKit tracking that is always active, the way FERB's handle
// and resize edges track the pointer: entering and leaving drive the hover colour (`HoverLook`), and an openable
// thing shows the pointing hand, set again on every move and put back to the arrow when the pointer leaves, the view
// goes away or its window stops being visible, so the hand is never left behind.

/// macOS lets only the active app set the cursor; FERB is almost never active. SkyLight's per-connection
/// "SetsCursorInBackground" lets FERB's own windows set it while another app is in front (the cursor still follows the
/// window under the pointer). Resolved defensively, once, like FERB's other SkyLight calls (APP-563): without it the
/// hand shows only while FERB is active.
public enum BackgroundCursor {
    @MainActor private static var tried = false
    @MainActor public private(set) static var enabled = false

    @MainActor public static func enable() {
        guard !tried else { return }
        tried = true
        typealias MainConnection = @convention(c) () -> Int32
        typealias SetProperty = @convention(c) (Int32, Int32, CFString, CFTypeRef) -> Int32
        guard let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight", RTLD_NOW),
              let main = dlsym(library, "SLSMainConnectionID"),
              let set = dlsym(library, "SLSSetConnectionProperty") else { return }
        let connection = unsafeBitCast(main, to: MainConnection.self)()
        enabled = unsafeBitCast(set, to: SetProperty.self)(connection, connection, "SetsCursorInBackground" as CFString,
                                                           kCFBooleanTrue) == 0
        HoverSourceView.log.info("background cursor \(enabled ? "on" : "unavailable", privacy: .public)")
    }
}

/// Tells a hover source that its window stopped being visible (ordered out when the notch folds or yields, closed,
/// fully covered): AppKit may never send the pointer's exit then, so the hover is put to rest here (APP-757). One
/// watch for the AppKit hover source and for inline links (MessageTextView).
@MainActor
public final class WindowHiddenWatch {
    nonisolated(unsafe) private var token: NSObjectProtocol?

    /// Watches `window` (nil: nothing) instead of the window watched before.
    public init() {}

    public func watch(_ window: NSWindow?, onHidden: @escaping () -> Void) {
        if let token { NotificationCenter.default.removeObserver(token) }
        token = nil
        guard let window else { return }
        token = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification,
                                                       object: window, queue: .main) { [weak window] _ in
            MainActor.assumeIsolated {
                guard let window else { return }
                if !window.occlusionState.contains(.visible) || !window.isVisible { onHidden() }
            }
        }
    }

    deinit { if let token { NotificationCenter.default.removeObserver(token) } }
}

/// The tracking view: invisible, never takes a click (hit-testing passes through to the card below it).
public final class HoverSourceView: NSView {
    public static let log = Logger(subsystem: "com.ferb.FERB", category: "hover")
    public var onChange: ((Bool) -> Void)?
    /// Shows the pointing hand while the pointer is over it (anything a click opens or reveals).
    public var pointing = false
    /// A short name for the log line (never content): "file", "site", "more", "link", "reminder" …
    public var label = ""
    public private(set) var hovered = false
    /// The cursor this view last asked AppKit for (tests read it; AppKit owns the real one).
    public private(set) var cursorAsked: NSCursor?
    private var area: NSTrackingArea?
    private let hiddenWatch = WindowHiddenWatch()

    override public func hitTest(_ point: NSPoint) -> NSView? { nil }
    override public var acceptsFirstResponder: Bool { false }

    /// APP-780: whether the pointer is over this view now: inside its visible part, with its own window the topmost one
    /// at the pointer (another window or a popover over it means not). Pure, for the test.
    public static func pointerInside(_ point: CGPoint, shown: CGRect, topWindow: Int, ownWindow: Int) -> Bool {
        topWindow == ownWindow && !shown.isEmpty && shown.contains(point)
    }

    /// APP-780: AppKit reports entering and leaving only when the pointer moves. A view that moved, scrolled or was rebuilt
    /// under a still pointer (the newest answer, as the chat follows it to the bottom) is matched to where the pointer
    /// really is, so its colour and the hand are right without a wiggle.
    public func syncToPointer() {
        guard let window, window.isVisible, !isHiddenOrHasHiddenAncestor else { return }
        let screen = NSEvent.mouseLocation
        let point = convert(window.convertPoint(fromScreen: screen), from: nil)
        let shown = bounds.intersection(visibleRect)
        // The window server is asked which window is topmost at the pointer only when the pointer is over this view's
        // visible part (nowhere else can it be inside): every hover source in a scrolled list syncs on each step, as
        // its tracking area follows the visible rect, and one round trip each per frame was the scroll's to pay.
        let over = !shown.isEmpty && shown.contains(point)
        let inside = over && Self.pointerInside(point, shown: shown,
                                                topWindow: NSWindow.windowNumber(at: screen, belowWindowWithWindowNumber: 0),
                                                ownWindow: window.windowNumber)
        if inside != hovered { set(inside) }
    }

    override public func updateTrackingAreas() {
        super.updateTrackingAreas()
        defer { syncToPointer() }
        if let area { removeTrackingArea(area) }
        // only an openable thing asks for cursor updates: a plain card under a link must never put the arrow back
        var options: NSTrackingArea.Options = [.activeAlways, .mouseEnteredAndExited, .mouseMoved, .inVisibleRect]
        if pointing { options.insert(.cursorUpdate) }
        let made = NSTrackingArea(rect: .zero, options: options, owner: self, userInfo: nil)
        addTrackingArea(made)
        area = made
        logArea()
    }

    override public func layout() {
        super.layout()
        logArea()
        syncToPointer()
    }

    /// Where it shows on screen, for a live check of the hover (numbers only, debug level; nothing when hidden).
    private func logArea() {
        guard let window, !label.isEmpty else { return }
        let visible = bounds.intersection(visibleRect)
        guard !visible.isEmpty else { return }
        let shown = window.convertToScreen(convert(visible, to: nil))
        Self.log.debug("hover area \(self.label, privacy: .public) \(Int(shown.minX)) \(Int(shown.minY)) \(Int(shown.width)) \(Int(shown.height))")
    }

    override public func mouseEntered(with event: NSEvent) { set(true) }
    override public func mouseMoved(with event: NSEvent) {
        if !hovered { set(true) }
        if pointing { show(.pointingHand) }               // the window server may have put the arrow back
    }
    override public func mouseExited(with event: NSEvent) { set(false) }
    override public func cursorUpdate(with event: NSEvent) {
        if pointing && hovered { show(.pointingHand) }     // a plain card leaves the cursor to what is under it
    }

    override public func resetCursorRects() {
        super.resetCursorRects()
        if pointing { addCursorRect(bounds, cursor: .pointingHand) }   // AppKit's own, while the window is key
    }

    override public func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow !== window { set(false) }
        hiddenWatch.watch(newWindow) { [weak self] in self?.set(false) }
    }

    override public func viewDidHide() {
        super.viewDidHide()
        set(false)
    }

    private func show(_ cursor: NSCursor) {
        BackgroundCursor.enable()
        cursor.set()
        cursorAsked = cursor
    }

    /// The hover changed: tell the card, set or put back the cursor, and say so in the log (state only).
    public func set(_ inside: Bool) {
        guard inside != hovered else { return }
        hovered = inside
        if pointing { show(inside ? .pointingHand : .arrow) }
        Self.log.info("hover \(inside ? "on" : "off", privacy: .public) \(self.label, privacy: .public) pointing=\(self.pointing, privacy: .public)")
        onChange?(inside)
    }
}

public struct HoverArea: NSViewRepresentable {
    public let pointing: Bool
    public let label: String
    public let onChange: (Bool) -> Void

    public init(pointing: Bool, label: String, onChange: @escaping (Bool) -> Void) {
        self.pointing = pointing
        self.label = label
        self.onChange = onChange
    }

    public func makeNSView(context: Context) -> HoverSourceView { HoverSourceView() }
    public func updateNSView(_ view: HoverSourceView, context: Context) {
        view.onChange = onChange
        view.label = label
        if view.pointing != pointing {
            view.pointing = pointing
            view.updateTrackingAreas()
            view.window?.invalidateCursorRects(for: view)
        }
    }
}

public extension View {
    /// Hover that works in FERB's non-activating panels as in its window (the AppKit hover source above): `onChange`
    /// hears the pointer arrive and leave, and with `pointing` the hand shows over it (APP-753, APP-756, APP-779).
    /// Clicks pass through to what is under it. The kit uses this wherever the lab used SwiftUI's `onHover`.
    func ferbHover(pointing: Bool = false, label: String = "control", _ onChange: @escaping (Bool) -> Void) -> some View {
        overlay { HoverArea(pointing: pointing, label: label, onChange: onChange) }
    }
}
