import SwiftUI

// The season over Home's sky (the redesign's re.phone.home · Seasons; Kit+RPhoneGaps.swift `RSeasonLayer`; PHN-416, the
// glass lab's 809e699): a few leaves, petals or fireflies, drawn simply, that keep to the empty band between the greeting
// and the shelves and fade before its edges, so they never land on words or a control. They go as a chat starts (Home
// is gone then). With Reduce Motion, and in a picture, they stand still. Which season, and when, is SeasonLayer's rule
// (autumn and spring by day and night; a summer or monsoon night has fireflies; winter has none).

/// What the band draws.
public enum SeasonBandKind: Sendable {
    case autumn, spring, fireflies

    /// The season's drawing at a moment, or nil (SeasonLayer.hasLayer's rule).
    public static func of(_ season: Season, night: Bool) -> SeasonBandKind? {
        switch season {
        case .autumn: return .autumn
        case .spring: return .spring
        case .summer, .monsoon: return night ? .fireflies : nil
        case .winter: return nil
        }
    }
}

public struct SeasonBand: View {
    let kind: SeasonBandKind

    public init(_ kind: SeasonBandKind) { self.kind = kind }

    public var body: some View {
        MotionClock { t in
            Canvas { canvas, size in draw(canvas, size, t.truncatingRemainder(dividingBy: 10_000)) }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func draw(_ canvas: GraphicsContext, _ size: CGSize, _ t: Double) {
        let height = size.height
        guard height > 30 else { return }
        var seed: UInt64 = kind == .autumn ? 3 : (kind == .spring ? 5 : 9)
        func next() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double((seed >> 33) % 10_000) / 10_000 }
        let count = kind == .fireflies ? 6 : 7
        for index in 0..<count {
            let baseX = 0.08 + 0.84 * (Double(index) + next() * 0.8) / Double(count)
            let phase = next(), speed = 0.035 + 0.03 * next(), depth = 0.7 + 0.5 * next(), swing = 2.9 + 1.4 * next()
            let tone = Int(next() * 4)
            var progress = (phase + t * speed).truncatingRemainder(dividingBy: 1)
            if kind == .fireflies { progress = 0.5 + 0.38 * sin(t * 0.21 + phase * 6.3) }
            let fade = min(1, progress / 0.18, (1 - progress) / 0.18)
            let x = baseX * size.width + sin(t * 2 * .pi / swing + phase * 6.3) * (kind == .fireflies ? 18 : 30) * depth
            let y = progress * height
            var c = canvas
            c.opacity = max(0, fade) * (kind == .fireflies ? 0.6 + 0.4 * sin(t * 1.3 + phase * 9) : 0.9)
            c.translateBy(x: x, y: y)
            switch kind {
            case .autumn:
                c.rotate(by: .degrees(sin(t * 2 * .pi / swing + phase * 4) * 50 + phase * 180))
                leaf(c, length: 22 * depth, tone: tone)
            case .spring:
                c.rotate(by: .degrees(sin(t * 2 * .pi / swing + phase * 4) * 70 + phase * 120))
                petal(c, length: 13 * depth)
            case .fireflies:
                let r = 3 * depth
                c.fill(Path(ellipseIn: CGRect(x: -r * 4, y: -r * 4, width: r * 8, height: r * 8)),
                       with: .radialGradient(Gradient(colors: [Color(hex: 0xFFE58A).opacity(0.55), .clear]), center: .zero, startRadius: 0, endRadius: r * 4))
                c.fill(Path(ellipseIn: CGRect(x: -r / 2, y: -r / 2, width: r, height: r)), with: .color(Color(hex: 0xFFF3C4)))
            }
        }
    }

    private func leaf(_ c: GraphicsContext, length: CGFloat, tone: Int) {
        let tones: [(UInt32, UInt32)] = [(0xE39A3F, 0x8E4A1E), (0xEDC155, 0x9C6E22), (0xCF5E31, 0x7A2A14), (0xD9A04A, 0x7E4B20)]
        let (fill, vein) = tones[tone % tones.count]
        var shape = Path()
        shape.move(to: CGPoint(x: 0, y: -length / 2))
        shape.addQuadCurve(to: CGPoint(x: 0, y: length / 2), control: CGPoint(x: length * 0.48, y: -length * 0.05))
        shape.addQuadCurve(to: CGPoint(x: 0, y: -length / 2), control: CGPoint(x: -length * 0.48, y: -length * 0.05))
        c.fill(shape, with: .color(Color(hex: fill)))
        var line = Path()
        line.move(to: CGPoint(x: 0, y: -length * 0.42))
        line.addLine(to: CGPoint(x: 0, y: length * 0.62))
        c.stroke(line, with: .color(Color(hex: vein).opacity(0.8)), lineWidth: 1)
    }

    private func petal(_ c: GraphicsContext, length: CGFloat) {
        var shape = Path()
        shape.move(to: CGPoint(x: 0, y: length / 2))
        shape.addQuadCurve(to: CGPoint(x: -length * 0.08, y: -length / 2), control: CGPoint(x: -length * 0.62, y: 0))
        shape.addQuadCurve(to: CGPoint(x: length * 0.08, y: -length / 2), control: CGPoint(x: 0, y: -length * 0.32))
        shape.addQuadCurve(to: CGPoint(x: 0, y: length / 2), control: CGPoint(x: length * 0.62, y: 0))
        c.fill(shape, with: .linearGradient(Gradient(colors: [Color(hex: 0xFFF1F4), Color(hex: 0xF2A9BC)]),
                                            startPoint: CGPoint(x: 0, y: length / 2), endPoint: CGPoint(x: 0, y: -length / 2)))
    }
}
