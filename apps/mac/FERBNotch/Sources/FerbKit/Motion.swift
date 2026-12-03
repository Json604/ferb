import SwiftUI

/// How FERB moves. Every animation in the kit comes from this table, so the whole product has one hand.
///
/// The rules behind the numbers:
/// - Motion answers something: the owner's hand, or a change of state. Nothing moves to decorate.
/// - What enters starts fast and settles (ease-out). Nothing eases in.
/// - What the owner does many times a day is quick (under 0.2 s) or does not animate at all.
/// - What leaves goes faster than it came.
/// - Things that can be interrupted are springs, so a second press mid-way turns around instead of restarting.
public enum Motion {
    /// The lab's slow-motion control: 1 is real time, 0.2 is a fifth. Never changed by the product.
    public static var rate: Double = 1

    /// The owner's ease-out (PHN-621): quick to answer, slow to rest. cubic-bezier(0.22, 1, 0.36, 1).
    private static func out(_ seconds: Double) -> Animation {
        .timingCurve(0.22, 1, 0.36, 1, duration: seconds).speed(rate)
    }

    /// A press sinking and coming back. 0.16 s.
    public static var press: Animation { .spring(duration: 0.16, bounce: 0).speed(rate) }
    /// A hover brightening one step. 0.12 s.
    public static var hover: Animation { .easeOut(duration: 0.12).speed(rate) }
    /// A small change of state in place: a label swapping, a tick appearing, a switch. 0.18 s.
    public static var quick: Animation { out(0.18) }
    /// Something arriving: a row, a bubble, a card, a toast. 0.22 s.
    public static var enter: Animation { out(0.22) }
    /// Something leaving. Faster than it came. 0.12 s.
    public static var exit: Animation { .linear(duration: 0.12).speed(rate) }
    /// Something moving or changing size where it stands: a list making room, a card growing, Show more.
    /// The notch's own spring without the bounce, so text never wobbles.
    public static var move: Animation { .spring(duration: 0.3, bounce: 0).speed(rate) }
    /// The notch opening and closing, a sheet rising: the spring FERB already has (APP-557: 0.30 s, bounce 0.08).
    public static var panel: Animation { .spring(duration: 0.3, bounce: 0.08).speed(rate) }
    /// An arrival that should be noticed: a reminder coming out of the notch (the intro line's spring).
    public static var arrival: Animation { .spring(duration: 0.46, bounce: 0.19).speed(rate) }
    /// A value catching up: a progress bar, a ring. Smooth, never jumping.
    public static var progress: Animation { .spring(duration: 0.6, bounce: 0).speed(rate) }
    /// The one moment that may bounce: a tick landing when something is done. Rare by nature.
    public static var settle: Animation { .spring(duration: 0.4, bounce: 0.3).speed(rate) }
    /// Between items that arrive together. 0.04 s each, at most six steps.
    public static func stagger(_ index: Int) -> Double { Double(min(index, 6)) * 0.04 / rate }

    /// A length of time at the lab's rate, for scripted sequences.
    public static func seconds(_ value: Double) -> Double { value / rate }
}

/// A press that sinks: the control answers the hand before anything else happens.
public struct Sinks: ViewModifier {
    let pressed: Bool
    var depth: CGFloat = 0.97
    @Calm private var reduceMotion

    public init(pressed: Bool, depth: CGFloat = 0.97) {
        self.pressed = pressed
        self.depth = depth
    }

    public func body(content: Content) -> some View {
        content
            .scaleEffect(pressed && !reduceMotion ? depth : 1)
            .opacity(pressed && reduceMotion ? 0.7 : 1)
            .animation(Motion.press, value: pressed)
    }
}

public extension View {
    func sinks(_ pressed: Bool, depth: CGFloat = 0.97) -> some View { modifier(Sinks(pressed: pressed, depth: depth)) }
}

/// How something new appears: a short rise with a fade, and a soft blur so the old and the new never read as two
/// things overlapping. With Reduce Motion it only fades.
public struct Arrives: ViewModifier {
    let shown: Bool
    var rise: CGFloat = 6
    var blur: CGFloat = 4
    @Calm private var reduceMotion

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

public extension AnyTransition {
    /// A row or card arriving in a list and leaving it.
    static var arrive: AnyTransition {
        .asymmetric(insertion: .modifier(active: Arrives(shown: false), identity: Arrives(shown: true)),
                    removal: .opacity)
    }

    /// One thing replacing another in place (a label, a glyph): cross-fade through a little blur and scale.
    static var swap: AnyTransition {
        .modifier(active: Swaps(shown: false), identity: Swaps(shown: true))
    }
}

struct Swaps: ViewModifier {
    let shown: Bool
    @Calm private var reduceMotion

    init(shown: Bool) { self.shown = shown }

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .scaleEffect(shown || reduceMotion ? 1 : 0.86)
            .blur(radius: shown || reduceMotion ? 0 : 3)
    }
}

// MARK: Reduce Motion

private struct ForcedCalmKey: EnvironmentKey { static let defaultValue: Bool? = nil }
public extension EnvironmentValues {
    /// Overrides the system's Reduce Motion for a subtree (the lab's switch, a test). Nil follows the system.
    var forcedReduceMotion: Bool? {
        get { self[ForcedCalmKey.self] }
        set { self[ForcedCalmKey.self] = newValue }
    }
}

/// Whether movement should be left out: the system's Reduce Motion, unless a subtree overrides it.
/// Reduced motion keeps fades and colour changes, which help understanding, and drops travel, scale and bounce.
@propertyWrapper public struct Calm: DynamicProperty {
    @Environment(\.accessibilityReduceMotion) private var system
    @Environment(\.forcedReduceMotion) private var forced
    public init() {}
    public var wrappedValue: Bool { forced ?? system }
}
