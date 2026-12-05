import SwiftUI
import FerbKit

/// FERB's pointer arrow (owner, 2026-12-05: "a modern cursor"): an arrowhead without a stem, each corner rounded, in
/// the spirit of the agent and multiplayer cursors he named. Drawn with its tip at the view's top-left corner.
struct CursorArrow: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + w * x, y: rect.minY + h * y) }
        // tip, the lower wing straight below it, the notch between the wings, the right wing; each corner rounded
        let corners: [(CGPoint, CGFloat)] = [(pt(0, 0), 1.6), (pt(0, 1), 2.4), (pt(0.4, 0.72), 1.2),
                                             (pt(1, 0.72), 2.4)]
        var p = Path()
        let last = corners[corners.count - 1].0, first = corners[0].0
        p.move(to: CGPoint(x: (last.x + first.x) / 2, y: (last.y + first.y) / 2))
        for (i, corner) in corners.enumerated() {
            p.addArc(tangent1End: corner.0, tangent2End: corners[(i + 1) % corners.count].0, radius: corner.1)
        }
        p.closeSubpath()
        return p
    }
}

/// FERB's pointer: the arrow in FERB's working amber (lighter at the tip, deeper at the wings) with a white edge and a
/// thin dark rim outside it, so it reads on white pages and dark apps alike; a soft amber glow around it (`glow` 0...1,
/// breathing while it rests); the task's short name in an amber pill trailing it, so two at once are told apart by
/// words. `press` sinks the arrow as it clicks.
struct CursorPointerView: View {
    var label: String?
    var glow: Double = 0.6
    var press: CGFloat = 1
    /// Degrees the arrow leans the way it travels; the name stays level.
    var lean: Double = 0

    static let size = CGSize(width: 18, height: 24)
    private static let light = Color(red: 1, green: 0.8, blue: 0.5)

    var body: some View {
        ZStack(alignment: .topLeading) {
            Circle()
                .fill(RadialGradient(colors: [Lamp.amber.opacity(0.32 * glow), Lamp.amber.opacity(0)],
                                     center: .center, startRadius: 2, endRadius: 22))
                .frame(width: 44, height: 44)
                .offset(x: -16, y: -11)
            ZStack {
                CursorArrow().stroke(Color.black.opacity(0.28), style: StrokeStyle(lineWidth: 3.4, lineJoin: .round))
                CursorArrow().fill(LinearGradient(colors: [Self.light, Lamp.amber, Lamp.orange],
                                                  startPoint: .topLeading, endPoint: .bottomTrailing))
                CursorArrow().stroke(Color.white, style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))
            }
            .frame(width: Self.size.width, height: Self.size.height)
            .shadow(color: Lamp.amber.opacity(0.75 * glow), radius: 5)
            .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
            .scaleEffect(press, anchor: .topLeading)
            .rotationEffect(.degrees(lean), anchor: .topLeading)
            if let label, !label.isEmpty {
                Text(label).ink(.caption, color: Tone.ink0).fontWeight(.medium).lineLimit(1)
                    .padding(.horizontal, Space.s).frame(minHeight: 19)
                    .background(Lamp.amber, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.55), lineWidth: 0.8))
                    .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
                    .fixedSize()
                    .offset(x: 15, y: 21)
            }
        }
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
    }
}

/// A click where the pointer pressed: a ring that widens and fades, with a dot that flashes at its centre
/// (`progress` 0...1 over the mark's time). Under Reduce Motion the ring keeps its size and only fades. `wide`: the
/// act's own element wasn't known, so a wider, softer pulse marks the window instead of a spot.
struct CursorRipple: View {
    var progress: Double
    var reduceMotion: Bool
    var wide = false

    var body: some View {
        let p = min(max(progress, 0), 1)
        let eased = 1 - pow(1 - p, 3)
        let reach: CGFloat = wide ? 96 : 44
        let size = reduceMotion ? reach * 0.6 : 10 + (reach - 10) * eased
        ZStack {
            Circle().fill(Lamp.amber.opacity((wide ? 0.10 : 0.16) * (1 - p)))
            Circle().stroke(Lamp.amber.opacity(0.85 * (1 - p)), lineWidth: wide ? 1.5 : 2)
            if !wide {
                Circle().fill(Lamp.amber.opacity(max(0, 0.9 - p * 2.5))).frame(width: 7, height: 7)
            }
        }
        .frame(width: size, height: size)
    }
}

/// Typing: an amber caret in the field, beside the pointer's tip (`on`: the blink's half).
struct CursorCaret: View {
    var on: Bool
    var body: some View {
        VStack(spacing: 0) {
            Capsule().fill(Lamp.amber).frame(width: 6, height: 1.6)
            Rectangle().fill(Lamp.amber).frame(width: 1.8, height: 14)
            Capsule().fill(Lamp.amber).frame(width: 6, height: 1.6)
        }
        .shadow(color: .black.opacity(0.35), radius: 1)
        .opacity(on ? 1 : 0.15)
    }
}

/// A key pressed: a small keycap that sinks once and fades (`progress` 0...1).
struct CursorKeycap: View {
    var progress: Double
    var reduceMotion: Bool
    var body: some View {
        let p = min(max(progress, 0), 1)
        let sink: CGFloat = reduceMotion ? 1 : (p < 0.25 ? 1 - 0.5 * CGFloat(p) : 0.875 + 0.5 * CGFloat(min(p - 0.25, 0.25)))
        ZStack {
            RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Tone.ink1.opacity(0.9))
            RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Lamp.amber, lineWidth: 1.4)
            RoundedRectangle(cornerRadius: 2, style: .continuous).fill(Lamp.amber.opacity(0.55))
                .frame(width: 9, height: 2.5).offset(y: 3)
        }
        .frame(width: 19, height: 16)
        .scaleEffect(sink)
        .opacity(p > 0.7 ? (1 - p) / 0.3 : 1)
    }
}

/// A scroll: two amber chevrons, the page moving under the pointer (`progress` 0...1).
struct CursorScrollHint: View {
    var progress: Double
    var reduceMotion: Bool
    var body: some View {
        let p = min(max(progress, 0), 1)
        let drift = reduceMotion ? 0 : CGFloat(sin(p * .pi * 2)) * 3
        VStack(spacing: 3) {
            Image(systemName: "chevron.compact.up")
            Image(systemName: "chevron.compact.down")
        }
        .font(.system(size: 15, weight: .heavy))
        .foregroundStyle(Lamp.amber)
        .shadow(color: .black.opacity(0.4), radius: 1)
        .offset(y: drift)
        .opacity(p > 0.6 ? (1 - p) / 0.4 : 1)
    }
}
