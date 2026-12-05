import AppKit
import OSLog
import SwiftUI
import NotchCore
import FerbKit

// The AppKit hover source itself (HoverSourceView, HoverArea, BackgroundCursor, WindowHiddenWatch) is the design
// kit's (FerbKit/Hover.swift), so the kit's controls hover the same way in FERB's panels and window.

/// The shared hover look (APP-753, `HoverLook`) on the AppKit hover source: the card's fill brightens under the
/// pointer, a link's text lifts towards white (the caller reads `hovered`), and an openable thing shows the pointing
/// hand (APP-756); only colour and cursor change, nothing opens (APP-1222). Reduce Motion changes it at once.
struct CardHover: ViewModifier {
    var link = false
    var cornerRadius: CGFloat = 9
    var capsule = false
    /// Draws the fill; off when the content draws its own from `hovered`.
    var drawsFill = true
    var label = "card"
    let hovered: Binding<Bool>
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .background {
                if drawsFill {
                    if capsule { Capsule().fill(.white.opacity(HoverLook.fill(hovered: hovered.wrappedValue))) }
                    else {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .fill(.white.opacity(HoverLook.fill(hovered: hovered.wrappedValue)))
                    }
                }
            }
            .overlay {
                HoverArea(pointing: link, label: label) { inside in
                    withAnimation(HoverLook.duration(reduceMotion: reduceMotion).map { .easeOut(duration: $0) }) {
                        hovered.wrappedValue = inside
                    }
                }
            }
    }
}

extension View {
    /// The hover colour and, for something a click opens or reveals (`link`), the pointing hand.
    func cardHover(_ hovered: Binding<Bool>, link: Bool = false, cornerRadius: CGFloat = 9, capsule: Bool = false,
                   drawsFill: Bool = true, label: String = "card") -> some View {
        modifier(CardHover(link: link, cornerRadius: cornerRadius, capsule: capsule, drawsFill: drawsFill, label: label,
                           hovered: hovered))
    }

    /// Only the pointing hand (APP-756), for something a click opens that has no hover colour of its own.
    func pointingHand(_ label: String) -> some View {
        overlay { HoverArea(pointing: true, label: label) { _ in } }
    }
}

extension NSColor {
    /// A link's colour under the pointer (`HoverLook.linkLift`).
    func hoverLifted(_ hovered: Bool) -> NSColor {
        let lift = HoverLook.linkLift(hovered: hovered)
        return lift > 0 ? (blended(withFraction: lift, of: .white) ?? self) : self
    }
}
