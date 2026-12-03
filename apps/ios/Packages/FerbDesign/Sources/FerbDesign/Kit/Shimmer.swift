import SwiftUI
#if canImport(UIKit)
import QuartzCore
import UIKit
#endif

// Not from the lab: the live line's sweep (owner 2026-12-03: "the grey/black color moving the words like it happens in
// most of the chat steps"), FERB.app's FerbKit/Shimmer.swift at the phone's size; Android's is Motion.kt `Shimmer`.

/// A lighter band (on FERB's dark surface) or a darker one (on paper) that sweeps across a live line's words, left to
/// right, once every `period` seconds while the work runs.
///
/// The words are drawn twice: by SwiftUI in their own colour (what lays out, what VoiceOver reads) and again in the
/// band's colour inside a layer of their own, and only that layer's mask, a Core Animation gradient, moves, on the
/// render server: a sweeping line costs the main thread nothing per frame and lays nothing out. Plain words under Reduce
/// Motion, in a still picture (`stillMotion`), out of a window and once the work ends.
public enum Shimmer {
    /// One sweep, in seconds: the band crosses the whole line in this time (FERB.app's and Android's number).
    public static let period: Double = 1.8
    /// The band's width, in the line's font sizes.
    public static let bandEms: CGFloat = 6

    /// The band's colour over words in `base`: white over light words on FERB's dark surface, black over dark words on
    /// paper.
    public static func highlight(over base: Color) -> Color {
        #if canImport(UIKit)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(base).getRed(&r, green: &g, blue: &b, alpha: &a)
        return 0.2126 * r + 0.7152 * g + 0.0722 * b > 0.4 ? .white : .black
        #else
        return .white
        #endif
    }

    /// Where the band's centre is, in points from the line's leading edge, at `phase` (0 to 1) of a sweep across a line
    /// `width` wide: from fully before the words to fully past them.
    public static func centre(phase: CGFloat, width: CGFloat, band: CGFloat) -> CGFloat {
        -band / 2 + phase * (width + band)
    }
}

/// A live line's words: plain text in `color`, the band sweeping across while `live`.
public struct ShimmerText: View {
    var words: String
    var role: PhoneInk
    var color: Color
    var lines: Int?
    var live: Bool
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.stillMotion) private var still

    public init(_ words: String, _ role: PhoneInk = .note, color: Color = PhoneTone.onFerbDim, lines: Int? = 1, live: Bool = true) {
        self.words = words
        self.role = role
        self.color = color
        self.lines = lines
        self.live = live
    }

    public var body: some View {
        Text(words).phone(role, color).lineLimit(lines)
            // always the same overlay, so the words keep their identity when the work ends and the band goes
            .overlay(alignment: .topLeading) {
                #if canImport(UIKit)
                if live && !reduce && still == nil {
                    ShimmerSweep(words: ShimmerWords(words: words, role: role, color: Shimmer.highlight(over: color), lines: lines),
                                 band: role.size * Shimmer.bandEms)
                        .accessibilityHidden(true)
                        .allowsHitTesting(false)
                }
                #endif
            }
    }
}

/// The words again in the band's colour, laid out exactly as the line's own (same text, font and line limit, proposed
/// the line's own size).
struct ShimmerWords: View, Equatable {
    let words: String
    let role: PhoneInk
    let color: Color
    let lines: Int?

    var body: some View {
        Text(words).phone(role, color).lineLimit(lines)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

#if canImport(UIKit)
private struct ShimmerSweep: UIViewRepresentable {
    let words: ShimmerWords
    let band: CGFloat

    func makeUIView(context: Context) -> ShimmerView { ShimmerView(words: words) }

    func updateUIView(_ view: ShimmerView, context: Context) { view.set(words: words, band: band) }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: ShimmerView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: .zero)
    }
}

/// The band's words in a layer whose mask is the band: a gradient, clear to white to clear, moved across by the render
/// server once every `Shimmer.period`. At rest the band stands before the words, so a still frame shows plain words.
final class ShimmerView: UIView {
    private let host: UIHostingController<ShimmerWords>
    private let band = CAGradientLayer()
    private var words: ShimmerWords
    private var bandWidth: CGFloat = 84
    private var laidWidth: CGFloat = -1
    private static let key = "sweep"

    init(words: ShimmerWords) {
        self.words = words
        host = UIHostingController(rootView: words)
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        host.sizingOptions = []                               // its size is the line's; it never asks for one
        host.safeAreaRegions = []
        host.view.backgroundColor = .clear
        host.view.isAccessibilityElement = false
        host.view.accessibilityElementsHidden = true
        addSubview(host.view)
        band.startPoint = CGPoint(x: 0, y: 0.5)
        band.endPoint = CGPoint(x: 1, y: 0.5)
        band.colors = [UIColor.clear.cgColor, UIColor.white.cgColor, UIColor.clear.cgColor]
        band.locations = [0, 0.5, 1]
        layer.mask = band
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Whether the band moves now (tests read it).
    var isSweeping: Bool { band.animation(forKey: Self.key) != nil }

    func set(words: ShimmerWords, band width: CGFloat) {
        if self.words != words {
            self.words = words
            host.rootView = words
        }
        if bandWidth != width {
            bandWidth = width
            laidWidth = -1
            setNeedsLayout()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        host.view.frame = bounds
        guard laidWidth != bounds.width || band.bounds.height != bounds.height else { return }
        laidWidth = bounds.width
        Self.quietly {
            band.bounds = CGRect(x: 0, y: 0, width: bandWidth, height: bounds.height)
            band.position = CGPoint(x: Shimmer.centre(phase: 0, width: bounds.width, band: bandWidth), y: bounds.midY)
        }
        sweep(restart: true)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        sweep(restart: false)
    }

    override var isHidden: Bool {
        didSet { sweep(restart: false) }
    }

    /// Sweeping while it is in a window and shown; at rest (plain words) otherwise. A new width restarts it on the
    /// same clock, so every line in view sweeps together.
    private func sweep(restart: Bool) {
        let shown = window != nil && !isHidden && bounds.width > 0
        host.view.isHidden = !shown
        if shown {
            guard restart || !isSweeping else { return }
            let move = CABasicAnimation(keyPath: "position.x")
            move.fromValue = Shimmer.centre(phase: 0, width: bounds.width, band: bandWidth)
            move.toValue = Shimmer.centre(phase: 1, width: bounds.width, band: bandWidth)
            move.duration = Shimmer.period
            move.repeatCount = .infinity
            move.isRemovedOnCompletion = false               // a trip to the background and back keeps it
            let now = CACurrentMediaTime()
            move.beginTime = band.convertTime(now - now.truncatingRemainder(dividingBy: Shimmer.period), from: nil)
            band.add(move, forKey: Self.key)
        } else if isSweeping {
            band.removeAnimation(forKey: Self.key)
        }
    }

    /// Puts the band at `phase` of a sweep and leaves it there (pictures of the sweep, tests).
    func freeze(at phase: CGFloat) {
        band.removeAnimation(forKey: Self.key)
        host.view.isHidden = false
        Self.quietly {
            band.position = CGPoint(x: Shimmer.centre(phase: phase, width: bounds.width, band: bandWidth), y: bounds.midY)
        }
    }

    private static func quietly(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }
}
#endif
