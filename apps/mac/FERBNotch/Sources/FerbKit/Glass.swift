import SwiftUI

// What FERB's things are made of: black frosted glass with no outlines (APP-551), and light laid on it.

// MARK: Surfaces

public extension View {
    /// A surface on glass: one fill, one continuous corner, no outline.
    func surface(_ fill: Color = Tone.fill2, radius: CGFloat = Radius.surface) -> some View {
        background(fill, in: Radius.shape(radius))
    }

    /// A card whose whole colour says its state (APP-621).
    /// Only the colour fades when the state changes; what is in the card takes its new size at once, so a card in a
    /// list whose rows take their final height at once never draws over the next one (APP-813).
    func card(_ tint: CardTint = .none, padding: CGFloat = Space.m) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                Radius.shape(Radius.surface).fill(tint.fill).animation(Motion.enter, value: tint)
            }
    }

    /// The pointing hand over anything that can be clicked (APP-779), from the AppKit hover source so it shows in
    /// FERB's non-activating panels too (APP-756).
    func pointingHand(_ on: Bool = true) -> some View {
        ferbHover(pointing: on, label: "control") { _ in }
    }
}

/// A line between things of one kind. Never an outline.
public struct Hairline: View {
    public init() {}
    public var body: some View {
        Rectangle().fill(Tone.hairline).frame(height: 1)
    }
}

// MARK: The frost

/// Black frosted glass: the blurred desktop under FERB's ink. Heavier at the top edge and easing toward the
/// content (APP-785), never clear.
public struct Frost: View {
    /// How much of FERB's ink lies over the frost at the top and at the bottom.
    public var top: Double
    public var bottom: Double
    /// A pure black band this tall at the top, dissolving downward (APP-551). Zero for none.
    public var band: CGFloat

    @Environment(\.accessibilityReduceTransparency) private var systemSolid
    @Environment(\.forcedReduceTransparency) private var forcedSolid

    public init(top: Double = 0.78, bottom: Double = 0.58, band: CGFloat = 0) {
        self.top = top
        self.bottom = bottom
        self.band = band
    }

    /// With Reduce Transparency the glass is solid ink: nothing of the desktop shows through, the black band and
    /// the ink's gradient stay, so every fill laid on it keeps its contrast.
    private var solid: Bool { forcedSolid ?? systemSolid }

    public var body: some View {
        if solid {
            Rectangle().fill(Tone.ink1)
                .overlay(LinearGradient(colors: [.black, .black.opacity(0)], startPoint: .top, endPoint: .center))
                .environment(\.colorScheme, .dark)
        } else {
            glass
        }
    }

    private var glass: some View {
        GeometryReader { geo in
            let h = max(geo.size.height, 1)
            let edge = min(band / h, 0.9)
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                Rectangle().fill(.regularMaterial)
                    .mask(LinearGradient(colors: [.black, .black.opacity(0.25)], startPoint: .top, endPoint: .bottom))
                LinearGradient(stops: [.init(color: .black, location: 0),
                                       .init(color: .black, location: edge),
                                       .init(color: Tone.ink1.opacity(top), location: min(edge + 46 / h, 0.98)),
                                       .init(color: Tone.ink1.opacity(bottom), location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
        }
        .environment(\.colorScheme, .dark)
    }
}

private struct ForcedSolidKey: EnvironmentKey { static let defaultValue: Bool? = nil }
public extension EnvironmentValues {
    /// Overrides the system's Reduce Transparency for a subtree (a picture, a test). Nil follows the system.
    var forcedReduceTransparency: Bool? {
        get { self[ForcedSolidKey.self] }
        set { self[ForcedSolidKey.self] = newValue }
    }
}

// MARK: The notch

/// The shape everything on the Mac grows out of: flush with the screen's top edge, flared where it leaves it as
/// the camera housing is, round at its lower corners.
public struct NotchShape: Shape {
    public var shoulder: CGFloat
    public var bottom: CGFloat

    public init(shoulder: CGFloat = 8, bottom: CGFloat = 22) {
        self.shoulder = shoulder
        self.bottom = bottom
    }

    public var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(shoulder, bottom) }
        set { shoulder = newValue.first; bottom = newValue.second }
    }

    public func path(in rect: CGRect) -> Path {
        let s = min(shoulder, rect.width / 4, rect.height / 2)
        let r = min(bottom, (rect.width - 2 * s) / 2, rect.height - s)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.minX + s, y: rect.minY + s), control: CGPoint(x: rect.minX + s, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + s, y: rect.maxY - r))
        path.addQuadCurve(to: CGPoint(x: rect.minX + s + r, y: rect.maxY), control: CGPoint(x: rect.minX + s, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - s - r, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX - s, y: rect.maxY - r), control: CGPoint(x: rect.maxX - s, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - s, y: rect.minY + s))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY), control: CGPoint(x: rect.maxX - s, y: rect.minY))
        path.closeSubpath()
        return path
    }
}

// MARK: The mark

/// The f of FERB's logo, from ferb-mark.svg, in a square of the given size.
public struct FerbLetter: Shape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        let k = rect.width / 96
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + (x - 16) * k, y: rect.minY + (y - 16) * k) }
        var path = Path()
        path.move(to: p(49.969, 58.772))
        path.addLine(to: p(49.969, 90)); path.addLine(to: p(60.477, 90)); path.addLine(to: p(60.477, 58.772))
        path.addLine(to: p(67.729, 58.772)); path.addLine(to: p(67.729, 51.742)); path.addLine(to: p(60.477, 51.742))
        path.addLine(to: p(60.477, 49.448))
        path.addQuadCurve(to: p(61.402, 46.081), control: p(60.477, 47.08))
        path.addQuadCurve(to: p(64.473, 45.082), control: p(62.327, 45.082))
        path.addQuadCurve(to: p(68.321, 45.304), control: p(66.471, 45.082))
        path.addLine(to: p(68.321, 37.46))
        path.addQuadCurve(to: p(65.583, 37.275), control: p(66.989, 37.386))
        path.addQuadCurve(to: p(62.771, 37.164), control: p(64.177, 37.164))
        path.addQuadCurve(to: p(53.151, 40.42), control: p(56.333, 37.164))
        path.addQuadCurve(to: p(49.969, 48.782), control: p(49.969, 43.676))
        path.addLine(to: p(49.969, 51.742)); path.addLine(to: p(43.679, 51.742)); path.addLine(to: p(43.679, 58.772))
        path.closeSubpath()
        return path
    }
}

/// The f and its dot with nothing around them, cropped tight: for the menu bar, the pill, a notification.
/// `height` is the f's own height. The dot is whatever the place needs it to be.
public struct FerbGlyph<Dot: View>: View {
    public var height: CGFloat
    public var color: Color
    @ViewBuilder public var dot: Dot

    public init(height: CGFloat = 13.25, color: Color = Tone.text, @ViewBuilder dot: () -> Dot) {
        self.height = height
        self.color = color
        self.dot = dot()
    }

    public var body: some View {
        // In the logo's 96-unit tile the f runs from x 27.7 to 52.3 and y 21.2 to 74; the dot sits at (66, 69).
        let tile = height / 0.55
        ZStack(alignment: .topLeading) {
            FerbLetter().fill(color).frame(width: tile, height: tile).offset(x: -tile * 0.288, y: -tile * 0.22)
            dot.position(x: tile * (0.6875 - 0.288), y: tile * (0.72 - 0.22))
        }
        .frame(width: tile * 0.49, height: tile * 0.58, alignment: .topLeading)
    }
}

/// The app's mark: a dark rounded square, the white f, and the dot. The dot is the one part that ever changes:
/// it takes the colour of what FERB is doing.
public struct FerbMark: View {
    public var size: CGFloat
    public var mood: Mood
    /// The dot glows and breathes (the phone's launch, PHN-700). It never moves.
    public var breathing: Bool

    public init(size: CGFloat = 64, mood: Mood = .working, breathing: Bool = false) {
        self.size = size
        self.mood = mood
        self.breathing = breathing
    }

    public var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.23, style: .continuous)
                .fill(LinearGradient(colors: [Tone.ink3, Tone.ink0], startPoint: .top, endPoint: .bottom))
            FerbLetter().fill(Tone.text)
            LampDot(mood == .ready ? Lamp.amber : mood.lamp, size: size / 6, glow: true, breathing: breathing)
                .position(x: size * (82.0 - 16) / 96, y: size * (85.0 - 16) / 96)
        }
        .frame(width: size, height: size)
        .accessibilityLabel("FERB")
    }
}

/// One lamp: a dot of a meaning's colour.
public struct LampDot: View {
    public var color: Color
    public var size: CGFloat
    public var glow: Bool
    public var breathing: Bool
    @Calm private var calm
    @State private var low = false

    public init(_ color: Color, size: CGFloat = 6, glow: Bool = false, breathing: Bool = false) {
        self.color = color
        self.size = size
        self.glow = glow
        self.breathing = breathing
    }

    public var body: some View {
        Circle().fill(color)
            .frame(width: size, height: size)
            .shadow(color: glow ? color.opacity(0.7) : .clear, radius: size * 0.7)
            .scaleEffect(breathing && low && !calm ? 0.86 : 1)
            .opacity(breathing && low ? 0.72 : 1)
            .animation(breathing ? .easeInOut(duration: 0.9).repeatForever(autoreverses: true) : Motion.quick, value: low)
            .animation(Motion.enter, value: color)
            .onAppear { low = breathing }
            .onChange(of: breathing) { _, on in low = on }
    }
}

/// "ferb" and its dot, as the open notch's title. The dot carries what FERB is doing (APP-564).
public struct Wordmark: View {
    public var mood: Mood
    public var size: CGFloat

    public init(mood: Mood = .ready, size: CGFloat = 14) {
        self.mood = mood
        self.size = size
    }

    public var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: size * 0.09) {
            Text("ferb").font(.system(size: size, weight: .semibold)).foregroundStyle(Tone.text)
            LampDot(mood.lamp, size: size * 0.3, glow: mood != .ready && mood != .paused,
                    breathing: mood == .working || mood == .listening)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("FERB, \(mood.word)")
    }
}
