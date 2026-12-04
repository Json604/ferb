import SwiftUI

// MARK: - Silk: the voice as light in glass

/// The voice as sheets of light. Three thin sheets lie on one line, all centred: a body that swells with the low
/// of the voice, the tone of the vowel across it, and a fine edge for s, sh and t. Where they overlap they burn
/// white; at their rims the light splits into colour, as it does at the edge of glass.
///
/// The centre is where the voice starts. Every sound is born in the middle and travels outward to both ends,
/// thinning as it goes, so the middle is always the tallest and the two halves always mirror each other. In
/// silence the sheets lie flat and still, a sliver of light.
public struct VoiceSilk: View {
    public enum Tint: String, CaseIterable, Identifiable, Sendable {
        /// White, with a soft split of colour at the rims.
        case pearl = "Pearl"
        /// The full split: red, green and blue sheets that burn white where they meet.
        case prism = "Prism"
        /// FERB's ivory alone.
        case ivory = "Ivory"
        public var id: String { rawValue }
    }

    public enum Anchor: Sendable {
        /// The sheets lie about the middle of their box.
        case centre
        /// The sheets lie on the bottom edge of their box and only rise from it: for behind the words in a field.
        case bottom
        /// The same from the top edge, hanging down.
        case top
    }

    public var signal: VoiceSignal
    public var height: CGFloat
    public var tint: Tint
    public var anchor: Anchor
    @Calm private var calm

    public init(_ signal: VoiceSignal, height: CGFloat = 40, tint: Tint = .pearl, anchor: Anchor = .centre) {
        self.signal = signal
        self.height = height
        self.tint = tint
        self.anchor = anchor
    }

    public var body: some View {
        let _ = Self.draws += 1
        let signal = signal, calm = calm
        let dim = calm ? 0.25 + 0.75 * Self.mean(signal) { $0.level } : 1
        let tint = tint, anchor = anchor
        // The light spills past the sheets, so the drawing has room around it: as much as the glow can reach (its 1.3
        // rise and its blur), and it fades to nothing before the drawing's edges, so no edge of Silk's own box ever
        // shows as a line (owner 2026-12-04: "i was talking about silk's own bounding box").
        let room = height * 1.6
        // Drawn off the main thread: the sheets and their soft light are worked out and rasterized there, so a drawing
        // on every display frame costs the main thread little (owner 2026-12-04: "the animation is lagging a LOT").
        Canvas(rendersAsynchronously: true) { context, size in
            Self.draw(&context, CGRect(origin: .zero, size: size).insetBy(dx: room, dy: room), Self.sheets(signal, calm: calm), tint, anchor)
        }
        .mask { SoftEdges(room: room) }
        .padding(-room)
        .opacity(dim)
        .frame(height: height)
        .frame(maxWidth: .infinity)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Opaque inside, clear at the drawing's outer edge: light reaching into the room around the sheets thins away over
    /// that room instead of stopping at a straight edge.
    struct SoftEdges: View {
        var room: CGFloat
        var body: some View {
            GeometryReader { proxy in
                let size = proxy.size
                let fy = size.height > 0 ? min(0.5, room / size.height) : 0
                let fx = size.width > 0 ? min(0.5, room / size.width) : 0
                LinearGradient(stops: Self.stops(fy), startPoint: .top, endPoint: .bottom)
                    .mask(LinearGradient(stops: Self.stops(fx), startPoint: .leading, endPoint: .trailing))
            }
        }
        /// Clear at both ends, eased in to opaque at `share` from each.
        static func stops(_ share: CGFloat) -> [Gradient.Stop] {
            guard share > 0 else { return [.init(color: .black, location: 0), .init(color: .black, location: 1)] }
            let ease: [(CGFloat, Double)] = [(0, 0), (0.25, 0.08), (0.5, 0.35), (0.75, 0.75), (1, 1)]
            let near = ease.map { Gradient.Stop(color: .black.opacity($0.1), location: $0.0 * share) }
            let far = ease.reversed().map { Gradient.Stop(color: .black.opacity($0.1), location: 1 - $0.0 * share) }
            return near + far
        }
    }

    /// How often Silk was drawn again (its body evaluated), in this process: the tests count it.
    @MainActor public static var draws = 0

    // MARK: The sheets

    enum Lit { case above, below, through }

    struct Sheet {
        /// The sound this sheet follows, one value per 20 ms, newest first, steadied.
        var history: [Double]
        var rest = 0.0
        /// How long a sound takes to travel from the centre to the tip, in seconds.
        var reach: Double
        /// How far toward the ends it spans, 0…1 of the half-width.
        var span: Double
        /// Ripples from the centre to the tip, how deep they cut, and how far they have run.
        var waves: Double
        var depth: Double
        var phase: Double
        var rise: Double
        var fall: Double
        var strength: Double
        /// Which rim of the sheet catches the light; the other thins to almost nothing.
        var lit = Lit.through
        /// How much of the red, green and blue passes this sheet takes: its lean, warm or cool.
        var lean: (Double, Double, Double) = (1, 1, 1)

        /// The sound that is `seconds` old.
        func heard(_ seconds: Double) -> Double {
            let place = max(0, seconds / VoiceSignal.step)
            let index = Int(place)
            guard index < history.count - 1 else { return history.last ?? 0 }
            let part = place - Double(index)
            return history[index] * (1 - part) + history[index + 1] * part
        }

        /// How tall the sheet is at `distance` from the centre (0 centre, 1 the end of the box), 0…1.
        func amp(_ distance: Double, scale: Double = 1) -> Double {
            let x = distance / span
            guard x < 1 else { return 0 }
            // One envelope for everything, tallest at the centre: the curve Siri's own wave sits under, eased to
            // nothing at the tips.
            let envelope = pow(4 / (4 + pow(2 * x, 2)), 2) * pow(1 - x * x, 1.1)
            let ripple = 1 - depth * (0.5 - 0.5 * cos(2 * .pi * waves * x - phase))
            return min(1, (rest + heard(x * reach)) * scale) * envelope * ripple
        }
    }

    /// The mean of the newest five blocks: a tenth of a second.
    static func mean(_ signal: VoiceSignal, _ pick: (VoiceFrame) -> Double) -> Double {
        let recent = signal.frames.prefix(5)
        return recent.isEmpty ? 0 : recent.reduce(0) { $0 + pick($1) } / Double(recent.count)
    }

    /// A band's last second, steadied so it travels as a smooth swell and not as steps.
    /// It also lets go slowly (over `release` seconds), so the centre sinks no faster than the sound leaves it
    /// and stays the tallest part while a word runs out to the ends.
    static func steady(_ signal: VoiceSignal, release: Double, _ pick: (VoiceFrame) -> Double) -> [Double] {
        var values = signal.frames.map { min(1, pick($0)) }
        let keep = exp(-VoiceSignal.step / release)
        var held = 0.0
        for index in values.indices.reversed() {
            held = max(values[index], held * keep)
            values[index] = held
        }
        return VoiceRibbon.smooth(VoiceRibbon.smooth(values))
    }

    static let rest = 0.05

    static func sheets(_ signal: VoiceSignal, calm: Bool) -> [Sheet] {
        // The ripples run outward only as far as there has been voice.
        let flow = calm ? 0.6 : signal.travel * 7
        let count = VoiceSignal.length
        let body = calm ? Array(repeating: 0.5, count: count) : steady(signal, release: 0.26) { 0.75 * $0.low + 0.3 * $0.level }
        let tone = calm ? Array(repeating: 0.34, count: count) : steady(signal, release: 0.2) { 1.1 * $0.mid }
        let edge = calm ? Array(repeating: 0.16, count: count) : steady(signal, release: 0.12) { 1.15 * $0.high }
        return [Sheet(history: body, rest: rest, reach: 0.5, span: 1, waves: 1.0, depth: 0.16, phase: flow,
                      rise: 0.78, fall: 0.92, strength: 0.62, lit: .below),
                Sheet(history: tone, rest: rest * 0.5, reach: 0.36, span: 0.8, waves: 1.5, depth: 0.3, phase: 1.3 * flow + 1,
                      rise: 0.95, fall: 0.55, strength: 0.5, lit: .above, lean: (0.75, 0.92, 1.15)),
                Sheet(history: edge, reach: 0.22, span: 0.56, waves: 2.5, depth: 0.42, phase: 1.9 * flow + 2,
                      rise: 0.62, fall: 0.62, strength: 0.6, lit: .through, lean: (1.15, 0.92, 0.7))]
    }

    /// Where the sheets lie and how far they may rise: the line, and the height above or below it.
    static func line(_ rect: CGRect, _ anchor: Anchor) -> (y: CGFloat, half: Double) {
        switch anchor {
        case .centre: return (rect.midY, Double(rect.height / 2))
        case .bottom: return (rect.maxY, Double(rect.height))
        case .top: return (rect.minY, Double(rect.height))
        }
    }

    /// The points along the line, from one end to the other; both halves mirror the centre.
    static let points = 72

    /// A sheet's height at each distance from the centre the path visits (index 0 the centre, `points / 2` the ends),
    /// before its scale: `amp` worked out once a drawing, for every path of the sheet (the glow, the veil, the sheet and
    /// its split each drew it again, 1,168 times a drawing).
    struct Profile {
        /// rest + the sound heard there, which the scale multiplies and caps at 1.
        var sound: [Double]
        /// The envelope and the ripple there.
        var shape: [Double]

        init(_ sheet: Sheet) {
            let half = VoiceSilk.points / 2
            sound = []; shape = []
            sound.reserveCapacity(half + 1); shape.reserveCapacity(half + 1)
            for index in 0...half {
                let x = Double(index) / Double(half) / sheet.span
                guard x < 1 else { sound.append(0); shape.append(0); continue }
                let envelope = pow(4 / (4 + pow(2 * x, 2)), 2) * pow(1 - x * x, 1.1)
                let ripple = 1 - sheet.depth * (0.5 - 0.5 * cos(2 * .pi * sheet.waves * x - sheet.phase))
                sound.append(sheet.rest + sheet.heard(x * sheet.reach))
                shape.append(envelope * ripple)
            }
        }

        /// Sheet.amp at the path's `index`-th distance from the centre.
        func amp(_ index: Int, scale: Double = 1) -> Double { min(1, sound[index] * scale) * shape[index] }
    }

    static func path(_ sheet: Sheet, _ rect: CGRect, _ anchor: Anchor, scale: Double = 1, dy: CGFloat = 0) -> Path {
        path(sheet, Profile(sheet), rect, anchor, scale: scale, dy: dy)
    }

    static func path(_ sheet: Sheet, _ profile: Profile, _ rect: CGRect, _ anchor: Anchor, scale: Double = 1,
                     dy: CGFloat = 0) -> Path {
        let count = points, half = points / 2
        let (base, size) = line(rect, anchor)
        var top: [CGPoint] = [], bottom: [CGPoint] = []
        top.reserveCapacity(count + 1); bottom.reserveCapacity(count + 1)
        for step in 0...count {
            let u = Double(step) / Double(count)
            let amp = profile.amp(abs(step - half), scale: scale)
            let x = rect.minX + CGFloat(u) * rect.width
            top.append(CGPoint(x: x, y: base - CGFloat(size * amp * sheet.rise) + dy))
            bottom.append(CGPoint(x: x, y: base + CGFloat(size * amp * sheet.fall) + dy))
        }
        var path = Path()
        path.move(to: top[0])
        for point in top.dropFirst() { path.addLine(to: point) }
        for point in bottom.reversed() { path.addLine(to: point) }
        path.closeSubpath()
        return path
    }

    // MARK: Drawing

    private static let ivory = (0.957, 0.937, 0.906)
    private static let split: [(Double, Double, Double)] = [(1.0, 0.32, 0.22), (0.25, 1.0, 0.5), (0.3, 0.45, 1.0)]
    /// The split is straight up and down, so the two halves stay mirrored: warm above, cool below.
    private static let shift: [CGFloat] = [-1, 0, 1]

    private static func pass(_ index: Int, _ tint: Tint) -> Color {
        let pure = split[index]
        let keep = tint == .prism ? 1.0 : 0.5
        return Color(red: pure.0 * keep + ivory.0 * (1 - keep), green: pure.1 * keep + ivory.1 * (1 - keep), blue: pure.2 * keep + ivory.2 * (1 - keep))
    }

    /// A sheet's light: full at the rim that catches it, thinning toward the other.
    /// `centre`: the sheet's height at the centre (Sheet.amp(0)).
    private static func shading(_ sheet: Sheet, _ centre: Double, _ rect: CGRect, _ anchor: Anchor, _ color: Color,
                                _ strength: Double) -> GraphicsContext.Shading {
        let (base, half) = line(rect, anchor)
        let reach = CGFloat(half * centre) + 1
        let stops: [Gradient.Stop]
        switch sheet.lit {
        case .above: stops = [.init(color: color.opacity(strength), location: 0), .init(color: color.opacity(strength * 0.5), location: 0.35),
                              .init(color: color.opacity(strength * 0.1), location: 1)]
        case .below: stops = [.init(color: color.opacity(strength * 0.14), location: 0), .init(color: color.opacity(strength * 0.55), location: 0.6),
                              .init(color: color.opacity(strength), location: 1)]
        case .through: stops = [.init(color: color.opacity(strength * 0.3), location: 0), .init(color: color.opacity(strength), location: 0.5),
                                .init(color: color.opacity(strength * 0.3), location: 1)]
        }
        return .linearGradient(Gradient(stops: stops), startPoint: CGPoint(x: rect.midX, y: base - reach),
                               endPoint: CGPoint(x: rect.midX, y: base + reach))
    }

    static func draw(_ context: inout GraphicsContext, _ rect: CGRect, _ sheets: [Sheet], _ tint: Tint, _ anchor: Anchor) {
        let unit = CGFloat(line(rect, anchor).half) / 20
        let white = Color(red: ivory.0, green: ivory.1, blue: ivory.2)
        // Each sheet's heights once, for all its paths.
        let profiles = sheets.map(Profile.init)
        // On an edge, only the side that rises from it is drawn.
        switch anchor {
        case .centre: break
        case .bottom: context.clip(to: Path(CGRect(x: rect.minX - 400, y: rect.minY - 400, width: rect.width + 800, height: rect.height + 400)))
        case .top: context.clip(to: Path(CGRect(x: rect.minX - 400, y: rect.minY, width: rect.width + 800, height: rect.height + 400)))
        }
        context.blendMode = .plusLighter

        // The light the sheets throw on the glass around them.
        context.drawLayer { glow in
            glow.addFilter(.blur(radius: 12 * unit))
            glow.blendMode = .plusLighter
            for (index, sheet) in sheets.enumerated() {
                let color = tint == .ivory ? white : pass([1, 2, 0][index], tint)
                glow.fill(path(sheet, profiles[index], rect, anchor, scale: 1.3), with: .color(color.opacity(0.26 * sheet.strength)))
            }
        }

        // A veil: the sheets' outer body, sheer and soft.
        context.drawLayer { veil in
            veil.addFilter(.blur(radius: 3.2 * unit))
            veil.blendMode = .plusLighter
            for (index, sheet) in sheets.enumerated() {
                veil.fill(path(sheet, profiles[index], rect, anchor, scale: 1.2), with: .color(white.opacity(0.2 * sheet.strength)))
            }
        }

        // The sheets themselves.
        context.drawLayer { silk in
            silk.addFilter(.blur(radius: 0.55 * unit))
            silk.blendMode = .plusLighter
            for (index, sheet) in sheets.enumerated() {
                let profile = profiles[index]
                let shape = path(sheet, profile, rect, anchor)
                let centre = profile.amp(0)
                if tint == .ivory {
                    silk.fill(shape, with: shading(sheet, centre, rect, anchor, white, sheet.strength * 0.8))
                } else {
                    let spread = CGFloat(0.7 + 2.2 * centre) * unit
                    let lean = [sheet.lean.0, sheet.lean.1, sheet.lean.2]
                    let weight = tint == .prism ? 0.8 : 0.6
                    for index in 0..<3 {
                        // the same sheet, moved up or down by the split
                        silk.fill(shape.offsetBy(dx: 0, dy: shift[index] * spread),
                                  with: shading(sheet, centre, rect, anchor, pass(index, tint), min(1, sheet.strength * weight * lean[index])))
                    }
                }
            }
        }

        // Where it burns white: the heart of the body, at the centre.
        if let body = sheets.first {
            var heart = body
            heart.span = 0.5
            heart.depth = 0
            context.drawLayer { core in
                core.addFilter(.blur(radius: 1.8 * unit))
                // Behind words it is gentler, so the words stay the brightest thing in the field.
                core.fill(path(heart, rect, anchor, scale: anchor == .centre ? 0.36 : 0.26), with: .color(.white.opacity(anchor == .centre ? 0.88 : 0.5)))
            }
        }
    }
}

// MARK: - The drop: glass hanging from the top of the screen, the silk inside it

/// A drop of black glass pressed against the edge it hangs from, around the camera. Its top is solid black, one
/// with the camera housing; lower down it thins to smoked glass, and the voice is the light inside it. It swells
/// a little with your voice, and the light gathers at its foot the way it does in a drop.
public struct VoiceDrop: View {
    public var signal: VoiceSignal
    public var width: CGFloat
    /// Its whole height; `tuck` of it lies above the edge and is never seen.
    public var depth: CGFloat
    public var tuck: CGFloat
    public var tint: VoiceSilk.Tint
    @Calm private var calm

    public init(_ signal: VoiceSignal, width: CGFloat = 244, depth: CGFloat = 136, tuck: CGFloat = 18, tint: VoiceSilk.Tint = .pearl) {
        self.signal = signal
        self.width = width
        self.depth = depth
        self.tuck = tuck
        self.tint = tint
    }

    public var body: some View {
        let level = VoiceSilk.mean(signal) { $0.level }
        let swell = calm ? 0 : level
        let wide = width * (1 + 0.03 * swell), deep = depth * (1 + 0.06 * swell)
        let shape = DropShape()
        ZStack(alignment: .top) {
            shape.fill(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.4),
                                              .init(color: .black.opacity(0.84), location: 0.58),
                                              .init(color: .black.opacity(0.5), location: 1)],
                                      startPoint: .top, endPoint: .bottom))
            // The light gathers at the foot of the drop.
            Ellipse().fill(.white.opacity(0.04 + 0.14 * level))
                .frame(width: wide * 0.46, height: deep * 0.13)
                .blur(radius: deep * 0.06)
                .offset(y: deep * 0.82)
            // The glass catches the light along its lower rim. Not an outline: it is gone by the middle.
            shape.stroke(LinearGradient(stops: [.init(color: .clear, location: 0.5), .init(color: .white.opacity(0.08), location: 0.74),
                                                .init(color: .white.opacity(0.36), location: 1)],
                                        startPoint: .top, endPoint: .bottom), lineWidth: 1)
                .blur(radius: 0.4)
            VoiceSilk(signal, height: deep * 0.32, tint: tint)
                .frame(width: wide * 0.74)
                .offset(y: deep * 0.47)
        }
        .frame(width: wide, height: deep)
        .compositingGroup()
        .shadow(color: .black.opacity(0.3), radius: 16, y: 8)
        .offset(y: -tuck)
        .frame(width: width, height: depth - tuck, alignment: .top)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A pebble: rounder than a rounded rectangle, squarer than an ellipse.
public struct DropShape: Shape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        let power = 2.0 / 2.7
        var path = Path()
        for step in 0...96 {
            let angle = Double(step) / 96 * 2 * .pi
            let c = cos(angle), s = sin(angle)
            let point = CGPoint(x: rect.midX + rect.width / 2 * CGFloat((c < 0 ? -1 : 1) * pow(abs(c), power)),
                                y: rect.midY + rect.height / 2 * CGFloat((s < 0 ? -1 : 1) * pow(abs(s), power)))
            if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        return path
    }
}
