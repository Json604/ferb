import AppKit
import QuartzCore
import SwiftUI

// MARK: The live line's sweep

/// A light band that sweeps across a live line's grey words, left to right, once every `period` seconds, as chat apps
/// show a step at work (owner 2026-12-03: "the grey/black color moving the words like it happens in most of the chat
/// steps"). The same numbers on the iPhone (KitParts.swift `Shimmer`) and Android (Motion.kt `Shimmer`).
///
/// It costs the main thread nothing per frame: the words are drawn twice, once by SwiftUI in their own colour (what
/// lays out, what VoiceOver reads) and once more in the light colour inside a layer of their own, and only that layer's
/// mask, a Core Animation gradient, moves, on the render server. Nothing in the row is laid out or drawn again while it
/// sweeps; a SwiftUI animation would redraw its row on every frame (the spinner's lesson, 2026-12-03). It stops (plain
/// words) out of a window, while hidden, when its row asks (out of view), under Reduce Motion, and where a subtree turns
/// it off (`liveShimmer`).
public enum Shimmer {
    /// One sweep, in seconds: the band crosses the whole line in this time, however long the line.
    public static let period: CFTimeInterval = 1.8
    /// The band's width, in the line's font sizes: about one short word at a time.
    public static let bandEms: CGFloat = 6
    /// The light the band carries on FERB's dark glass.
    public static let highlight = Tone.text

    /// Where the band's centre is, in points from the line's leading edge, at `phase` (0 to 1) of a sweep across a line
    /// `width` wide: from fully before the words to fully past them.
    public static func centre(phase: CGFloat, width: CGFloat, band: CGFloat) -> CGFloat {
        -band / 2 + phase * (width + band)
    }
}

private struct LiveShimmerKey: EnvironmentKey { static let defaultValue = true }
public extension EnvironmentValues {
    /// Whether live lines sweep in this subtree. Off: plain grey words (a still picture, a measurement without it).
    var liveShimmer: Bool {
        get { self[LiveShimmerKey.self] }
        set { self[LiveShimmerKey.self] = newValue }
    }
}

/// A live line's words: plain text in `color`, with the band sweeping across while `live`.
public struct ShimmerText: View {
    public var words: String
    public var role: Ink
    public var color: Color
    public var lines: Int
    public var truncation: Text.TruncationMode
    public var live: Bool
    /// Stops the sweep while the line is out of view (a row scrolled away), as its spinner does (APP-800).
    public var paused: Bool
    @Calm private var calm
    @Environment(\.liveShimmer) private var enabled

    public init(_ words: String, _ role: Ink = .caption, color: Color = Tone.textDim, lines: Int = 1,
                truncation: Text.TruncationMode = .tail, live: Bool = true, paused: Bool = false) {
        self.words = words
        self.role = role
        self.color = color
        self.lines = lines
        self.truncation = truncation
        self.live = live
        self.paused = paused
    }

    public var body: some View {
        Text(words).ink(role, color: color).lineLimit(lines).truncationMode(truncation)
            // always the same overlay, so the words keep their identity when the work ends and the band goes
            .overlay(alignment: .topLeading) {
                if live && enabled && !calm {
                    ShimmerSweep(words: ShimmerWords(words: words, role: role, color: Shimmer.highlight, lines: lines,
                                                     truncation: truncation),
                                 band: role.size * Shimmer.bandEms, paused: paused)
                        .accessibilityHidden(true)
                        .allowsHitTesting(false)
                }
            }
    }
}

/// The words again in the band's light colour, laid out exactly as the line's own: the same text, font, line limit and
/// truncation, proposed the line's own size.
struct ShimmerWords: View, Equatable {
    let words: String
    let role: Ink
    let color: Color
    let lines: Int
    let truncation: Text.TruncationMode

    var body: some View {
        Text(words).ink(role, color: color).lineLimit(lines).truncationMode(truncation)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct ShimmerSweep: NSViewRepresentable {
    let words: ShimmerWords
    let band: CGFloat
    let paused: Bool

    func makeNSView(context: Context) -> ShimmerView { ShimmerView(words: words) }

    func updateNSView(_ view: ShimmerView, context: Context) {
        view.set(words: words, band: band, paused: paused)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ShimmerView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: .zero)
    }
}

/// The light words in a layer whose mask is the band: a gradient, clear to white to clear, moved across by the render
/// server once every `Shimmer.period`. At rest the band stands before the words, so a still picture shows plain words.
final class ShimmerView: NSView {
    private let host: NSHostingView<ShimmerWords>
    private let mask = CAGradientLayer()
    private var words: ShimmerWords
    private var band: CGFloat = 66
    private var paused = false
    private static let key = "sweep"

    init(words: ShimmerWords) {
        self.words = words
        host = NSHostingView(rootView: words)
        super.init(frame: .zero)
        wantsLayer = true
        host.sizingOptions = []                               // its size is the line's; it never asks for one
        host.safeAreaRegions = []                             // nor reads the window's safe area
        host.setAccessibilityElement(false)
        addSubview(host)
        mask.startPoint = CGPoint(x: 0, y: 0.5)
        mask.endPoint = CGPoint(x: 1, y: 0.5)
        mask.colors = [NSColor.clear.cgColor, NSColor.white.cgColor, NSColor.clear.cgColor]
        mask.locations = [0, 0.5, 1]
        layer?.mask = mask
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Whether the band moves now (tests read it).
    var isSweeping: Bool { mask.animation(forKey: Self.key) != nil }

    func set(words: ShimmerWords, band: CGFloat, paused: Bool) {
        if self.words != words {
            self.words = words
            host.rootView = words
        }
        if self.band != band {
            self.band = band
            needsLayout = true
        }
        if self.paused != paused {
            self.paused = paused
            sweep(restart: false)
        }
    }

    override func layout() {
        super.layout()
        host.frame = bounds
        Self.quietly {
            if layer?.mask !== mask { layer?.mask = mask }
            mask.bounds = CGRect(x: 0, y: 0, width: band, height: bounds.height)
            mask.position = CGPoint(x: Shimmer.centre(phase: 0, width: bounds.width, band: band), y: bounds.midY)
        }
        sweep(restart: true)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        sweep(restart: false)
    }

    override func viewDidHide() {
        super.viewDidHide()
        sweep(restart: false)
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        sweep(restart: false)
    }

    /// Sweeping while it can be seen; at rest (plain words) otherwise. A new width restarts it on the same clock.
    private func sweep(restart: Bool) {
        let shown = !paused && window != nil && !isHiddenOrHasHiddenAncestor && bounds.width > 0
        host.isHidden = !shown                                // nothing drawn for it while at rest
        if shown {
            guard restart || !isSweeping else { return }
            let move = CABasicAnimation(keyPath: "position.x")
            move.fromValue = Shimmer.centre(phase: 0, width: bounds.width, band: band)
            move.toValue = Shimmer.centre(phase: 1, width: bounds.width, band: band)
            move.duration = Shimmer.period
            move.repeatCount = .infinity
            move.isRemovedOnCompletion = false
            // on one clock: every line in view sweeps together, and a line that starts mid-sweep starts where the others are
            let now = CACurrentMediaTime()
            move.beginTime = mask.convertTime(now - now.truncatingRemainder(dividingBy: Shimmer.period), from: nil)
            mask.add(move, forKey: Self.key)
        } else if isSweeping {
            mask.removeAnimation(forKey: Self.key)
        }
    }

    /// Puts the band at `phase` of a sweep and leaves it there (pictures of the sweep, tests).
    func freeze(at phase: CGFloat) {
        mask.removeAnimation(forKey: Self.key)
        host.isHidden = false
        Self.quietly {
            mask.position = CGPoint(x: Shimmer.centre(phase: phase, width: bounds.width, band: band), y: bounds.midY)
        }
    }

    /// Changes to the layers without Core Animation's implicit moves.
    private static func quietly(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }
}
