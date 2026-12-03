import SwiftUI

// The owner's redesign (kb APP-1161, T-1369): the phone's one set of numbers, carried from his lab
// ~/Desktop/ferb-ui-redesign (Sources/FerbKit/Phone.swift, Theme.swift, Motion.swift, Progress.swift; tokens.json, whose
// copy is apps/android/design/src/test/resources/lab/redesign-tokens.json). Eight type sizes where the app had
// eighteen, four radii, one spacing scale, and the colours that mean something. The names are the lab's and Android's
// (Kit.kt), so both phones read one table (PHN-416, PHN-801); RedesignTokensTests holds these to the lab's numbers.

// MARK: Type

/// Phone.swift `PhoneInk`: the phone's type, the system face at eight sizes, and the status words (the lab's
/// `statusFont`, PHN-660's size), which the lab keeps apart from the eight ("PhoneInk has no 13").
public enum PhoneInk: CaseIterable, Sendable {
    /// 40 medium: the greeting.
    case greeting
    /// 28 semibold: a page's or a sheet's title.
    case title
    /// 20 semibold: a card's headline, a question.
    case heading
    /// 16 regular: what is said; a row's detail when it matters.
    case body
    /// 16 semibold: a row's title, a button.
    case strong
    /// 14 regular: secondary lines.
    case note
    /// 14 semibold: section labels on the sky, small buttons.
    case label
    /// 12 medium: status words, times.
    case caption
    /// 13 medium: the status words beside or under something, on their small dark capsule.
    case status

    public var size: CGFloat {
        switch self {
        case .greeting: return 40
        case .title: return 28
        case .heading: return 20
        case .body, .strong: return 16
        case .note, .label: return 14
        case .caption: return 12
        case .status: return 13
        }
    }

    public var weight: Font.Weight {
        switch self {
        case .greeting, .caption, .status: return .medium
        case .title, .heading, .strong, .label: return .semibold
        case .body, .note: return .regular
        }
    }

    public var font: Font { .system(size: size, weight: weight) }
    /// Only large type is tightened: -0.8 from 28, -0.3 from 20 (Phone.swift PhoneInk.tracking).
    public var tracking: CGFloat { PhoneType.tracking(size) }
}

public extension View {
    /// A role of the phone's type in a colour (the lab's `Text.phone`).
    func phone(_ role: PhoneInk, _ color: Color = PhoneTone.onPaper) -> some View {
        font(role.font).tracking(role.tracking).foregroundStyle(color)
    }
}

// MARK: Shape

/// Phone.swift `PhoneRadius`: four radii, each the one outside it less the gap between them. All corners continuous.
public enum PhoneRadius {
    /// A sheet (inset 8 from the screen, whose own corner is about 47).
    public static let sheet: CGFloat = 38
    /// A card on the sky.
    public static let card: CGFloat = 28
    /// A bubble, a box inside a card (28 less 8).
    public static let inner: CGFloat = 20
    /// A chip, a thumbnail, a code box.
    public static let chip: CGFloat = 12
    /// A bubble's tail corner.
    public static let tail: CGFloat = 6

    public static func shape(_ radius: CGFloat) -> RoundedRectangle { RoundedRectangle(cornerRadius: radius, style: .continuous) }
}

// MARK: Colour

/// Phone.swift `PhoneTone`: the phone's two surfaces and their inks. What FERB shows sits on FERB's dark surface; what
/// belongs to the owner, and every sheet, is white (PHN-734).
public enum PhoneTone {
    /// FERB's surface.
    public static let ferb = Color(hex: 0x000000)
    /// FERB's surface over a dark sky, lifted one step so it never melts into the night.
    public static let ferbLifted = Color(hex: 0x1A1917)
    public static let onFerb = Color.white
    public static let onFerbDim = Color(hex: 0xA3A19D)
    /// A quiet surface on FERB's black: a chip, the + button, a quiet verb.
    public static let ferbFill = Color(hex: 0x2C2C2E)
    /// The owner's surface, and every sheet.
    public static let paper = Color.white
    public static let onPaper = Color.black
    public static let onPaperDim = Color(hex: 0x666666)
    public static let onPaperFaint = Color(hex: 0x8E8E8E)
    public static let paperFill = Color(hex: 0xF2F2F2)
    public static let paperLine = Color(hex: 0xE8E8E8)
    /// Amber as the Mac has it, so "wants you" is one colour on every device.
    public static let amber = Lamp.amber
    public static let amberOnPaper = Color(hex: 0xB06A00)
    /// Red on white paper: words, and the ink of a button that stops or deletes. Deep, so it reads as a warning.
    public static let red = Color(hex: 0xC4291D)
    /// Red's and blue's words on FERB's dark surface.
    public static let redOnFerb = Color(hex: 0xFFA69E)
    public static let blueOnFerb = Color(hex: 0x9CC7FF)
    /// A sheet's grabber; a row's chevron on white.
    public static let grabber = Color(hex: 0xD1D1D1)
    public static let chevron = Color(hex: 0xBDBDBD)
    /// The switch's track when off (Phone.swift PhoneSwitch).
    public static let switchOff = Color(hex: 0xE0E0E0)
    /// A line between rows on FERB's surface.
    public static let ferbLine = Color.white.opacity(0.1)
}

/// Theme.swift `Lamp`'s two the phone adds to Theme.swift's amber, green and red: failure words on a red card, and the
/// timer's orange (APP-763: orange only for timers).
public enum Lamps {
    public static let redSoft = Color(hex: 0xFFA69E)
    public static let orange = Color(hex: 0xFA8A3C)
}

public extension CardTint {
    /// The deep tint laid over FERB's dark surface: never a bright block (owner, 3 December). Paused and updated share
    /// the lab's cool blue (its `paused`).
    var phoneWash: Color {
        switch self {
        case .asking: return Lamp.amber.opacity(0.22)
        case .failed: return Lamp.red.opacity(0.22)
        case .updated: return Color(hex: 0x3B82F6).opacity(0.13)
        case .none: return .clear
        }
    }

    /// Secondary words on a card of this colour.
    var phoneInkDim: Color {
        switch self {
        case .asking, .failed: return .white.opacity(0.66)
        case .updated: return .white.opacity(0.5)
        case .none: return PhoneTone.onFerbDim
        }
    }

    /// The one coloured word on the card: its label, or the line that says its state.
    var phoneAccent: Color {
        switch self {
        case .asking: return PhoneTone.amber
        case .failed: return PhoneTone.redOnFerb
        case .updated: return PhoneTone.blueOnFerb
        case .none: return PhoneTone.onFerbDim
        }
    }
}

// MARK: FERB's surface for the sky behind it

/// Phone.swift `SkyTime.ferb`: FERB's black, lifted one step over a dark sky (the lab's dawn, dusk and night) so the top
/// bar, a card and the composer never melt into it. On the real sky that is the sky's own lightness at its top: the
/// lab's darkest lit sky (golden hour, #5C83B8) is OKLab L 0.60 and its brightest dark one (dawn, #27345F) 0.31; the
/// line is drawn between them (Android's Kit.kt `LIFTED_BELOW_L`).
public enum FerbSurface {
    public static let liftedBelow = 0.45
    public static func of(lightTop: Double) -> Color { lightTop < liftedBelow ? PhoneTone.ferbLifted : PhoneTone.ferb }
}

private struct FerbSurfaceKey: EnvironmentKey { static let defaultValue: Color = PhoneTone.ferb }

public extension EnvironmentValues {
    /// FERB's surface for the sky this view sits on (PhoneScreen sets it from the sky).
    var ferbSurface: Color {
        get { self[FerbSurfaceKey.self] }
        set { self[FerbSurfaceKey.self] = newValue }
    }
}

// MARK: Space and sizes

/// Theme.swift `Space`: gaps. Nothing sits at 5, 7, 9 or 25. (`Space` keeps the glass lab's five, which the shared
/// lab numbers check; these are the redesign's seven.)
public enum Spacing {
    public static let xxs: CGFloat = 2
    public static let xs: CGFloat = 4
    public static let s: CGFloat = 8
    public static let m: CGFloat = 12
    public static let l: CGFloat = 16
    public static let xl: CGFloat = 24
    public static let xxl: CGFloat = 32
    public static let all: [CGFloat] = [xxs, xs, s, m, l, xl, xxl]
}

/// Sizes the phone's pieces agree on (tokens.json `metric`, Phone.swift; Android's PhoneMetric).
public enum PhoneMetric {
    /// The smallest target a finger gets.
    public static let hitTarget: CGFloat = 44
    /// A pill's height.
    public static let pill: CGFloat = 52
    /// A verb's height (Kit+RPhone.swift VerbPill).
    public static let verb: CGFloat = 44
    /// The top bar's round buttons and the tab capsule's height.
    public static let barButton: CGFloat = 48
    /// A running task's round live picture on the phone.
    public static let previewCircle: CGFloat = 30
    /// The composer's height and its round buttons.
    public static let composer: CGFloat = 56
    public static let composerButton: CGFloat = 40
    /// The side room of a page.
    public static let side: CGFloat = 16
}

// MARK: Motion

/// The redesign's movements (DESIGN.md "Motion", Motion.swift) the shared table (FerbMotion, motion.json) doesn't have:
/// quick for a label, glyph or tick changing in place, move for a list making room or a card growing, settle for the
/// tick when something is done (the only bounce), progress for a bar or ring catching up. Enter (0.22 s ease-out), exit
/// (0.12 s linear), the sheet's panel (0.30 s, bounce 0.08) and the tab's spring are FerbMotion's. The press stays
/// PairIt's (kb PHN-620, PHN-621), as on Android.
public enum KitMotion {
    public static let quickSeconds = 0.18
    /// A small change of state in place: a label swapping, a tick appearing. (.22, 1, .36, 1), 0.18 s.
    public static var quick: Animation { .timingCurve(0.22, 1, 0.36, 1, duration: quickSeconds) }
    /// Something moving or changing size where it stands: a list making room, a card growing, Show more.
    public static var move: Animation { .spring(duration: 0.3, bounce: 0) }
    /// The notch's and a sheet's spring: 0.30 s, bounce 0.08.
    public static var panel: Animation { .spring(duration: 0.3, bounce: 0.08) }
    /// The one moment that may bounce: a tick landing when something is done.
    public static var settle: Animation { .spring(duration: 0.4, bounce: 0.3) }
    /// A value catching up: a bar, a ring, a track.
    public static var progress: Animation { .spring(duration: 0.6, bounce: 0) }
    /// One turn of the spinner (PHN-851) and how much of the circle it draws.
    public static let spinnerTurn = 0.9
    public static let spinnerArc = 0.7
    /// A skeleton's breath: 0.9 s each way, down to 50 %.
    public static let skeletonSeconds = 0.9
    /// Items arriving together are 0.04 s apart, at most six steps.
    public static func stagger(_ index: Int) -> Double { Double(min(index, 6)) * 0.04 }
}

/// What a button that starts something is doing (Controls.swift `ActionPhase`): the button itself reports it, where the
/// eye already is.
public enum ActionPhase: Equatable, Sendable {
    case idle
    /// The words say what is happening, with the spinner after them (APP-718).
    case working(String)
    /// Said for a moment, then the button rests again.
    case done(String)
    /// Stays until pressed again.
    case failed(String)
}
