import AppKit
import SwiftUI
import NotchCore
import FerbKit

/// What the orb's canvas shows; OrbPanel sets it, OrbController drives OrbPanel.
@MainActor
final class OrbViewState: ObservableObject {
    @Published var scale: CGFloat = 1
    @Published var opacity: CGFloat = 0
    @Published var instruction: IntroLine?
    @Published var waiting = false
    @Published var holding = false
    @Published var bubbleOnLeft = false
}

/// The guide's canvas around its mark: the soft lift under the mark (it never reads as a stray Dock icon beside a white
/// window), an amber glow while it waits for the owner, and its bubble on the side with room. The mark itself is drawn
/// by the small window above (OrbCardPanel), the only part that takes the mouse.
struct OrbCanvas: View {
    @ObservedObject var state: OrbViewState

    var body: some View {
        let side = OrbController.size.width * state.scale
        ZStack {
            // the lift: a shape exactly under the mark, only its shadow showing past the mark's edges
            RoundedRectangle(cornerRadius: side * 0.23, style: .continuous)
                .fill(Tone.ink0)
                .frame(width: side, height: side)
                .shadow(color: .black.opacity(0.45), radius: 14, y: 6)
                .shadow(color: Lamp.amber.opacity(state.waiting ? 0.22 : 0), radius: 18)
                .animation(Motion.enter, value: state.waiting)
            if let line = state.instruction {
                InstructionBubble(line: line)
                    .frame(width: OrbPanel.bubbleWidth, alignment: state.bubbleOnLeft ? .trailing : .leading)
                    .offset(x: (state.bubbleOnLeft ? -1 : 1) * (OrbController.size.width / 2 + Space.m + OrbPanel.bubbleWidth / 2))
                    .transition(.opacity)
            }
        }
        .opacity(Double(state.opacity))
        .frame(width: OrbPanel.canvas.width, height: OrbPanel.canvas.height)
        .animation(Motion.quick, value: state.instruction)
        // past the middle of the screen the bubble glides to the other side instead of flipping in one frame
        .animation(Motion.move, value: state.bubbleOnLeft)
        .environment(\.colorScheme, .dark)
    }
}

/// What the guide says beside a window: FERB's floating surface sized to its words (no outline), the instruction and
/// its reason line, with a tick when something lands (Added, Switched on, a grant macOS confirmed).
struct InstructionBubble: View {
    let line: IntroLine

    var body: some View {
        HStack(spacing: Space.s) {
            if let path = line.iconPath {
                Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                    .resizable().frame(width: 26, height: 26).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if line.done { Tick(size: 11, color: Lamp.green).transition(.swap) }
                    Text(IntroNarrationView.shown(line.text)).ink(.strong)
                }
                if let detail = line.detail, !detail.isEmpty {
                    Text(IntroNarrationView.shown(detail)).ink(.note, .dim).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, Space.s + 2)
        .fixedSize(horizontal: false, vertical: true)       // as wide as its words, wrapping within the canvas's room
        .background(Tone.floating, in: Radius.shape(Radius.surface))
        .shadow(color: .black.opacity(0.4), radius: 14, y: 6)
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .combine)
    }
}

/// The guide's face: FERB's mark itself, its dot breathing while it waits for the owner (APP-603: the logo flies).
struct GuideFace: View {
    @ObservedObject var state: OrbViewState

    var body: some View {
        // as big as its window, which grows from the notch as it drips off and shrinks as it melts back
        GeometryReader { geo in
            FerbMark(size: max(1, min(geo.size.width, geo.size.height)), mood: .ready, breathing: state.waiting)
                .frame(width: geo.size.width, height: geo.size.height)
        }
        .accessibilityHidden(true)
    }
}

/// The FERB icon the orb holds, to drag into a System Settings list: a drag source for the agent app's bundle URL
/// (the file URL a privacy list accepts). A faint fill makes the whole card grabbable, not only the icon's opaque
/// pixels (the window server passes clicks on clear pixels through). A click alone does nothing.
final class DragCardView: NSView, NSDraggingSource {
    /// The owner started dragging the logo (the drag demonstration stops).
    var onDragBegan: (() -> Void)?
    var onDropAccepted: (() -> Void)?
    /// What one drag carries: the agent app, and for Full Disk Access also FERB.app, so both of macOS's "FERB" rows
    /// land in the list at once (APP-646). The first one's icon shows.
    var urls: [URL] = [] {
        didSet { window?.invalidateCursorRects(for: self) }
    }
    var url: URL? {
        get { urls.first }
        set { urls = newValue.map { [$0] } ?? [] }
    }
    /// What shows: the guide's face (FERB's mark), drawn by SwiftUI; the drag itself carries the apps' own icons.
    private var face: NSView?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.backgroundColor = NSColor.clear.cgColor
        autoresizingMask = [.width, .height]
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("FERB, drag into the list")
    }

    /// Shows the guide's face, following `state` (its breathing dot while it waits).
    func showFace(_ state: OrbViewState) {
        face?.removeFromSuperview()
        let hosting = NSHostingView(rootView: GuideFace(state: state))
        hosting.frame = bounds
        hosting.autoresizingMask = [.width, .height]
        addSubview(hosting)
        face = hosting
    }

    required init?(coder: NSCoder) { nil }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }
    override func resetCursorRects() {
        if url != nil { addCursorRect(bounds, cursor: .openHand) }
    }
    override func mouseDown(with event: NSEvent) {}

    override func mouseDragged(with event: NSEvent) {
        guard !urls.isEmpty else { return }
        onDragBegan?()
        let items = urls.enumerated().map { index, url -> NSDraggingItem in
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            let offset = CGFloat(index) * 6                       // a second icon peeks out behind the first
            item.setDraggingFrame(bounds.offsetBy(dx: offset, dy: -offset),
                                  contents: NSWorkspace.shared.icon(forFile: url.path))
            return item
        }
        beginDraggingSession(with: items, event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        if !operation.isEmpty { onDropAccepted?() }
    }

    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        [.copy, .link, .generic]
    }
}
