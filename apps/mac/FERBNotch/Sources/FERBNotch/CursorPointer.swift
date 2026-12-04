import SwiftUI
import FerbKit

/// The macOS-cursor-proportioned arrow, drawn with its tip at the view's top-left corner.
struct CursorArrow: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        var p = Path()
        p.move(to: CGPoint(x: 0, y: 0))
        p.addLine(to: CGPoint(x: 0, y: h * 0.86))
        p.addLine(to: CGPoint(x: w * 0.27, y: h * 0.66))
        p.addLine(to: CGPoint(x: w * 0.47, y: h))
        p.addLine(to: CGPoint(x: w * 0.65, y: h * 0.92))
        p.addLine(to: CGPoint(x: w * 0.46, y: h * 0.59))
        p.addLine(to: CGPoint(x: w * 0.82, y: h * 0.59))
        p.closeSubpath()
        return p
    }
}

/// FERB's pointer (cards.pointer; the lab's FerbPointer): FERB's working amber with a thin dark edge, so it reads on
/// white pages and dark apps alike, never a hue of its own; the task's short name in an amber capsule under it, so two
/// at once are told apart by words.
struct CursorPointerView: View {
    var label: String?

    var body: some View {
        ZStack(alignment: .topLeading) {
            CursorArrow()
                .fill(Lamp.amber)
                .overlay(CursorArrow().stroke(Tone.ink0, lineWidth: 1.2))
                .frame(width: 17, height: 24)
                .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
            if let label, !label.isEmpty {
                Text(label).ink(.caption, color: Tone.ink0).lineLimit(1)
                    .padding(.horizontal, Space.s).frame(minHeight: 18)
                    .background(Lamp.amber, in: Capsule())
                    .fixedSize()
                    .offset(x: 14, y: 28)
            }
        }
        .frame(width: 17, height: 24, alignment: .topLeading)
    }
}

/// A click: a soft amber ring where the pointer pressed (cards.pointer, Clicking).
struct CursorClickRing: View {
    var body: some View {
        ZStack {
            Circle().fill(Lamp.amber.opacity(0.18))
            Circle().stroke(Lamp.amber.opacity(0.7), lineWidth: 2)
        }
        .frame(width: 34, height: 34)
    }
}
