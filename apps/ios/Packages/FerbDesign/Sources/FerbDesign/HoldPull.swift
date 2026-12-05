import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// Pull past the top and hold (the owner, 2026-12-04: "i dont want the earlier message button to be always there, it
// should be like a scroll down and hold for 1-2 seconds to go back. the animation like in chatgpt app to open new chat
// and in whatsapp too"). At the top of a list he keeps pulling down: the list comes down with his finger (the scroll
// view's own give at its edge) and a round mark comes out of the space it leaves, with what it does under it. Pulled
// far enough, a ring fills around it while he holds; full, the mark turns solid with a light tick, and letting go then
// does it. Let go earlier, or eased back up, and the list springs back and nothing happens. Android's HoldPull.kt is the
// same.
//
// Found on any scroll (the owner, 2026-12-04: "make the earlier message scroll and hold even more sensitive so its easily
// discoverable on any scroll", PHN-867): a short pull already brings the mark out and starts the hold (the hold starts at
// `HoldPull.reach`), and a fling that reaches today's top bounces past it (the scroll view's own bounce; Android makes
// the same peek, where it only stretches): the mark comes out with it as it springs back. A bounce never fills the ring
// and never opens anything: only a held pull does.

public enum HoldPull {
    /// How long he holds once pulled far enough (the owner, 2026-12-04: "change the earlier message timer to 0.8
    /// seconds", PHN-866).
    public static let hold: TimeInterval = 0.8
    /// How far the list comes down before the hold starts (PHN-867: a short pull; 72 before).
    public static let reach: CGFloat = 36
    /// Eased back to under this share of `reach`, the hold starts over.
    public static let letGo: CGFloat = 0.85
    /// The mark's circle.
    static let mark: CGFloat = 34
    /// The room between the mark's foot and the first row under it.
    static let gap: CGFloat = 10

    /// Where the mark's foot is, in points from the list's top, with the list `shown` past its top and its first row
    /// resting `firstRow` from the list's top: `gap` above that row where it is now, so the mark rides out of the space
    /// the list leaves and never covers a row.
    public static func markFoot(firstRow: CGFloat, shown: CGFloat) -> CGFloat { firstRow + shown - gap }

    /// The ring drawn for a hold `progress`: under Reduce Motion it fills in quarters, never sweeping.
    public static func drawn(_ progress: Double, reduce: Bool) -> Double {
        let p = min(1, max(0, progress))
        return reduce ? (p * 4).rounded(.down) / 4 : p
    }
}

/// Where a pull and its hold stand: the list's scroll view tells it (`dragged`, `settled`, `released`), the mark reads
/// it, and a full hold let go calls `onOpen`.
@MainActor @Observable
public final class HoldPullState {
    /// How far past its top the list is, in points.
    public private(set) var shown: CGFloat = 0
    /// Where the list's first row rests, in points from the list's top (told while pulled; nil: not known yet).
    public private(set) var firstRow: CGFloat?
    /// When the ring began to fill (nil: it isn't filling).
    public private(set) var armedAt: Date?
    /// The ring is full: letting go now does it.
    public private(set) var full = false
    /// How long the hold takes (`HoldPull.hold`).
    public let hold: TimeInterval
    /// Waits that long (the clock's own; a test's is its own).
    @ObservationIgnored private let wait: (TimeInterval) async -> Void
    /// Off (the earlier days, a temporary chat): nothing fills, and a hold under way stops.
    @ObservationIgnored public var enabled = false {
        didSet { if !enabled { disarm(); settled(0) } }
    }
    @ObservationIgnored public var onOpen: () -> Void = {}
    @ObservationIgnored private var timer: Task<Void, Never>?

    public init(hold: TimeInterval = HoldPull.hold,
                wait: @escaping (TimeInterval) async -> Void = { try? await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }) {
        self.hold = hold
        self.wait = wait
    }

    /// His finger on the list, `pull` points past its top; its first row rests `firstRow` points from the list's top.
    public func dragged(_ pull: CGFloat, firstRow: CGFloat? = nil) {
        guard enabled else { return settled(0) }
        let p = max(0, pull)
        if let firstRow, firstRow != self.firstRow { self.firstRow = firstRow }
        if p != shown { shown = p }
        if p >= HoldPull.reach {
            if armedAt == nil && !full { arm() }
        } else if p < HoldPull.reach * HoldPull.letGo {
            disarm()
        }
    }

    /// The list moving by itself (springing back after a pull, or a fling's bounce at the top): the mark goes with it,
    /// nothing fills and nothing opens.
    public func settled(_ pull: CGFloat) {
        let p = enabled ? max(0, pull) : 0
        if p != shown { shown = p }
    }

    /// His finger lifted: a full ring does it; anything less, nothing.
    public func released() {
        let open = full
        disarm()
        if open { onOpen() }
    }

    private func arm() {
        armedAt = Date()
        let hold = hold, wait = wait
        timer = Task { [weak self] in
            await wait(hold)
            guard !Task.isCancelled, let self, self.armedAt != nil else { return }
            self.full = true
        }
    }

    private func disarm() {
        timer?.cancel()
        timer = nil
        if armedAt != nil { armedAt = nil }
        if full { full = false }
    }
}

/// The mark of a hold pull (the ChatGPT and WhatsApp references): a circle with an up arrow in the sky's ink, coming out
/// of the space the list leaves as it comes down and growing to full size from its foot; `text` under it. Its foot rides
/// `HoldPull.gap` above the list's first row where that row is now (`HoldPull.markFoot`; where the row rests is
/// `HoldPullState.firstRow`, else `rest` from the list's top), so the mark never covers a row and a short chat at the
/// foot of the screen has it just above its rows. Pulled far enough the ring fills while he holds; full, the circle is
/// solid, with a light tick. Hidden from VoiceOver: it has the way as a row.
public struct HoldPullMark: View {
    let state: HoldPullState
    let text: String
    let holding: String
    let letGo: String
    let rest: CGFloat
    @Environment(\.skyInk) private var ink
    @Environment(\.accessibilityReduceMotion) private var reduce

    public init(_ state: HoldPullState, text: String, holding: String? = nil, letGo: String? = nil, rest: CGFloat) {
        self.state = state; self.text = text; self.holding = holding ?? text; self.letGo = letGo ?? text; self.rest = rest
    }

    /// The words where the pull stands (the owner, 2026-12-05: "earlier -> hold -> leave"): `letGo` once full, `holding`
    /// while the ring fills, else `pulling` (Android: HoldPull.words).
    public static func words(full: Bool, filling: Bool, pulling: String, holding: String, letGo: String) -> String {
        full ? letGo : filling ? holding : pulling
    }

    public var body: some View {
        let f = min(1, state.shown / HoldPull.reach)
        Color.clear.frame(height: 0)
            .overlay(alignment: .bottom) {
                VStack(spacing: 6) {
                    ZStack {
                        if state.full {
                            Circle().fill(ink.low)
                        } else {
                            Circle().stroke(ink.low.opacity(0.32), lineWidth: 2.5)
                            TimelineView(.animation(minimumInterval: reduce ? HoldPull.hold / 8 : nil, paused: state.armedAt == nil)) { ctx in
                                let p = state.armedAt.map { ctx.date.timeIntervalSince($0) / state.hold } ?? 0
                                Circle().trim(from: 0, to: HoldPull.drawn(p, reduce: reduce))
                                    .stroke(ink.low, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                                    .rotationEffect(.degrees(-90))
                            }
                        }
                        Image(systemName: "arrow.up").font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(state.full ? (ink.low == .white ? Color.black : Color.white) : ink.low)
                    }
                    .frame(width: HoldPull.mark, height: HoldPull.mark)
                    Text(Self.words(full: state.full, filling: state.armedAt != nil, pulling: text, holding: holding, letGo: letGo)).font(PhoneInk.label.font).foregroundStyle(ink.low).lineLimit(1).fixedSize()
                }
                .fixedSize()
                .scaleEffect(reduce ? 1 : 0.6 + 0.4 * f, anchor: .bottom)
                .opacity(f)
            }
            // its foot just above the first row where it is now, in the space the list leaves
            .offset(y: HoldPull.markFoot(firstRow: state.firstRow ?? rest, shown: state.shown))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .clipped()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .sensoryFeedback(.impact(weight: .light), trigger: state.full) { old, new in !old && new }
    }
}

#if canImport(UIKit)
/// Put at the top of a scroll view's content (its first row): finds the scroll view it is in and tells `state` how far
/// past its top it is and where the first row rests, whether his finger is on it, and when it lifts. Only a change past
/// the top is told: scrolling through the list tells nothing.
struct HoldPullProbe: UIViewRepresentable {
    let state: HoldPullState

    func makeUIView(context: Context) -> ProbeView {
        let v = ProbeView()
        v.state = state
        v.isUserInteractionEnabled = false
        return v
    }

    func updateUIView(_ v: ProbeView, context: Context) { v.state = state }

    final class ProbeView: UIView {
        weak var state: HoldPullState?
        private weak var scroll: UIScrollView?
        private var watch: NSKeyValueObservation?
        private var last: CGFloat = 0

        // in a window: the scroll view it is in; out of one, nothing held (a gesture's target is never left behind)
        override func didMoveToWindow() {
            super.didMoveToWindow()
            detach()
            guard window != nil else { return }
            var v = superview
            while let s = v, !(s is UIScrollView) { v = s.superview }
            guard let found = v as? UIScrollView else { return }
            scroll = found
            found.panGestureRecognizer.addTarget(self, action: #selector(panned(_:)))
            watch = found.observe(\.contentOffset, options: [.new]) { [weak self] s, _ in
                MainActor.assumeIsolated { self?.moved(s) }
            }
        }

        private func detach() {
            watch?.invalidate()
            watch = nil
            scroll?.panGestureRecognizer.removeTarget(self, action: #selector(panned(_:)))
            scroll = nil
        }

        /// How far past its top the scroll view is (its own give at the edge), never below 0.
        private static func pull(_ s: UIScrollView) -> CGFloat { max(0, -(s.contentOffset.y + s.adjustedContentInset.top)) }

        private func moved(_ s: UIScrollView) {
            let p = Self.pull(s)
            guard p != last else { return }
            last = p
            // where the first row is in the scroll view's frame now, less the pull: where it rests
            let firstRow = convert(CGPoint.zero, to: s).y - s.contentOffset.y - p
            if s.isTracking { state?.dragged(p, firstRow: firstRow) } else { state?.settled(p) }
        }

        @objc private func panned(_ g: UIPanGestureRecognizer) {
            switch g.state {
            case .ended, .cancelled, .failed: state?.released()
            default: break
            }
        }
    }
}
#endif

public extension View {
    /// The list side of a hold pull: put on a scroll view's content, inside its padding (iPhone only; elsewhere nothing).
    func holdPull(_ state: HoldPullState) -> some View {
        #if canImport(UIKit)
        background(alignment: .top) { HoldPullProbe(state: state).frame(width: 0, height: 0).accessibilityHidden(true) }
        #else
        self
        #endif
    }
}
