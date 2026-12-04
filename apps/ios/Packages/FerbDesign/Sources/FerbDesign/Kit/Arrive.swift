import SwiftUI

// The lab's two transitions (FerbKit Motion.swift `arrive`, `swap`): how something new appears, and one thing replacing
// another in place. With Reduce Motion they only fade.

/// How something new appears: a short rise with a fade, and a soft blur so the old and the new never read as two things
/// overlapping (FerbKit `Arrives`).
public struct Arrives: ViewModifier {
    let shown: Bool
    var rise: CGFloat = 6
    var blur: CGFloat = 4
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(shown: Bool, rise: CGFloat = 6, blur: CGFloat = 4) {
        self.shown = shown
        self.rise = rise
        self.blur = blur
    }

    public func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : rise)
            .blur(radius: shown || reduceMotion ? 0 : blur)
    }
}

struct Swaps: ViewModifier {
    let shown: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .scaleEffect(shown || reduceMotion ? 1 : 0.86)
            .blur(radius: shown || reduceMotion ? 0 : 3)
    }
}

public extension AnyTransition {
    /// A row or card arriving in a list and leaving it.
    static var arrive: AnyTransition {
        .asymmetric(insertion: .modifier(active: Arrives(shown: false), identity: Arrives(shown: true)), removal: .opacity)
    }

    /// One thing replacing another in place (a label, a glyph): cross-fade through a little blur and scale.
    static var swap: AnyTransition {
        .modifier(active: Swaps(shown: false), identity: Swaps(shown: true))
    }
}
