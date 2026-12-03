// FERB.app's design kit (T-1369, APP-1161): the owner's redesign lab's FerbKit (~/Desktop/ferb-ui-redesign,
// Sources/FerbKit), carried in as the app's one source of colours, type, shape, space, motion, glass and controls.
//
// What differs from the lab's copy, and why:
// - Hover comes from the AppKit hover source (Hover.swift, moved here from FERB.app), not SwiftUI's `onHover`, which
//   never fires in FERB's non-activating panels (APP-753, APP-756).
// - Four names that FERB's NotchCore already uses are renamed here so both modules can be imported together:
//   ResultCard → ThingCard, StepState → StepMark, VoiceLevel → VoiceBars, MenuBarMark → MenuBarGlyph.
// - The phone's parts (the lab's Phone.swift) are not carried: the phones have their own apps.
// - The pieces the lab drew only as pictures take their action here: SettingsTabs (`onChoose`), BackLink (`action`).
// - Spinner turns at 30 frames a second and can pause while out of view, as FERB's row spinner did (APP-800); a Tick
//   can be simply there (`drawsIn: false`, a row scrolled into view); `.card` fades only its colour, never its content's
//   size (FERB's list rows take their final height at once, APP-813).
// - Voice: VoiceFrame, VoiceSignal, VoiceMeter, VoiceSilk, VoiceDrop and the sample voice (VOICE.md); the lab's other
//   voice shapes are not carried.
// Everything else is the lab's, line for line; a change to the look is made in the lab first.

import SwiftUI

// FERB's look in numbers. Nothing in the kit or the lab uses a colour, a size, a radius or a gap that is not
// named here: the drift between neighbouring pieces (twelve radii, sizes in half points, three ambers) is what
// this file exists to end.

// MARK: Colour

public extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: opacity)
    }
}

/// The neutrals, from the FERB Glass lab: one grey ramp built in OKLCH at the hue of the logo's dot, so every
/// grey leans very slightly warm instead of dead or blue-black.
public enum Tone {
    public static let ink0 = Color(hex: 0x080706)
    public static let ink1 = Color(hex: 0x110F0D)
    public static let ink2 = Color(hex: 0x1B1916)
    public static let ink3 = Color(hex: 0x272521)
    public static let ink4 = Color(hex: 0x383531)
    public static let line = Color(hex: 0x45423E)

    /// FERB's own voice on glass. 16.7:1 on ink1.
    public static let text = Color(hex: 0xF4EFE7)
    /// Secondary text. 10.2:1 on ink1.
    public static let textDim = Color(hex: 0xC1BDB7)
    /// Notes, times: the faintest text allowed. 6.2:1 on ink1.
    public static let textFaint = Color(hex: 0x95928B)

    // On glass a surface is light laid on the frost, at four fixed strengths. Never a gradient, never an outline.
    /// A quiet surface: a hovered quiet control.
    public static let fill0 = Color(hex: 0xF4EFE7, opacity: 0.05)
    /// A resting surface: a control, a field, a chip.
    public static let fill1 = Color(hex: 0xF4EFE7, opacity: 0.08)
    /// FERB's bubble, a card.
    public static let fill2 = Color(hex: 0xF4EFE7, opacity: 0.10)
    /// Hovered: one clear step up from wherever it rested.
    public static let fill3 = Color(hex: 0xF4EFE7, opacity: 0.17)
    /// A line between things of one kind.
    public static let hairline = Color(hex: 0xF4EFE7, opacity: 0.08)
    /// A control floating over the chat (the jump pill, the alert toast): solid, so words under it never show.
    public static let floating = Color(hex: 0x2B2927)
}

/// The colours that mean something. There are five and each has one job (APP-564, APP-586, APP-621, APP-763).
/// They are tuned to one perceived lightness so none shouts over another, and so the amber on the pill, in the
/// menu bar and on a card is the same amber.
public enum Lamp {
    /// FERB is working, or asks the owner. oklch(0.80 0.14 72)
    public static let amber = Color(hex: 0xF5AE4B)
    /// Done. oklch(0.80 0.16 152)
    public static let green = Color(hex: 0x60DB89)
    /// Couldn't do it. oklch(0.70 0.17 27)
    public static let red = Color(hex: 0xF66D62)
    /// Failure words on a red card: lighter, so they read as text. oklch(0.80 0.10 22)
    public static let redSoft = Color(hex: 0xFFA69E)
    /// Timers only. Clearly more orange than amber, so the two never look like one colour slightly off.
    /// oklch(0.74 0.17 50)
    public static let orange = Color(hex: 0xFA8A3C)
    /// The owner's own colour: their message, a paused or updated row, a switch that is on. The Mac's accent.
    public static let blue = Color.accentColor
}

/// What a whole card says by its colour (APP-621: one continuous fill, no stripe, no icon).
public enum CardTint: Equatable {
    case none, asks, failed, paused

    public var fill: Color {
        switch self {
        case .none: return Tone.fill2
        case .asks: return Lamp.amber.opacity(0.17)
        case .failed: return Lamp.red.opacity(0.17)
        case .paused: return Lamp.blue.opacity(0.20)
        }
    }
}

/// What FERB is doing, as the dot beside "ferb." and on the pill shows it (APP-564).
public enum Mood: String, CaseIterable {
    case ready, working, asks, done, failed, listening, paused

    public var lamp: Color {
        switch self {
        case .ready, .listening: return Tone.text
        case .working: return Lamp.amber
        case .asks: return Lamp.amber
        case .done: return Lamp.green
        case .failed: return Lamp.red
        case .paused: return Tone.textFaint
        }
    }

    /// The word for it, for VoiceOver and tooltips.
    public var word: String {
        switch self {
        case .ready: return "Ready"
        case .working: return "Working"
        case .asks: return "Needs you"
        case .done: return "Done"
        case .failed: return "Couldn’t do it"
        case .listening: return "Listening"
        case .paused: return "Paused"
        }
    }
}

// MARK: Type

/// The Mac's type ramp: the system face at seven sizes. Whole points only.
public enum Ink {
    /// 24 semibold: what an arrival says (a reminder's title, a timer's name).
    case display
    /// 17 semibold: a page's title.
    case title
    /// 15 semibold: a section, a card's headline.
    case heading
    /// 13 regular: what FERB and the owner say; a setting's name.
    case body
    /// 13 medium: a row's title, a question.
    case strong
    /// 12 medium: buttons and chips.
    case label
    /// 12 regular: secondary lines under a title.
    case note
    /// 11 regular: the live line, captions, times.
    case caption
    /// 10 medium: the smallest thing allowed, a status word.
    case micro

    public var size: CGFloat {
        switch self {
        case .display: return 24
        case .title: return 17
        case .heading: return 15
        case .body, .strong: return 13
        case .label, .note: return 12
        case .caption: return 11
        case .micro: return 10
        }
    }

    public var weight: Font.Weight {
        switch self {
        case .display, .title, .heading: return .semibold
        case .strong, .label, .micro: return .medium
        case .body, .note, .caption: return .regular
        }
    }

    public var font: Font { .system(size: size, weight: weight) }
    /// Only large type is tightened.
    public var tracking: CGFloat { size >= 17 ? -0.3 : 0 }
}

public enum InkTone {
    case primary, dim, faint
    public var color: Color {
        switch self {
        case .primary: return Tone.text
        case .dim: return Tone.textDim
        case .faint: return Tone.textFaint
        }
    }
}

public extension Text {
    func ink(_ role: Ink, _ tone: InkTone = .primary) -> some View {
        font(role.font).tracking(role.tracking).foregroundStyle(tone.color)
    }

    /// A role in a colour that means something (a failure's words, an amber label).
    func ink(_ role: Ink, color: Color) -> some View {
        font(role.font).tracking(role.tracking).foregroundStyle(color)
    }

    /// A role at another weight (a number that matters, a quiet title).
    func ink(_ role: Ink, weight: Font.Weight, _ tone: InkTone = .primary) -> some View {
        font(.system(size: role.size, weight: weight)).tracking(role.tracking).foregroundStyle(tone.color)
    }

    /// A role at another weight, in a colour that means something.
    func ink(_ role: Ink, weight: Font.Weight, color: Color) -> some View {
        font(.system(size: role.size, weight: weight)).tracking(role.tracking).foregroundStyle(color)
    }
}

// MARK: Shape and space

/// A radius belongs to a role, and an inner corner is its outer corner less the gap between them, so nested
/// corners run parallel. All corners are continuous.
public enum Radius {
    /// A bubble, a card, the composer, a question: everything that stands alone in the chat column.
    public static let surface: CGFloat = 14
    /// A row or a picture inside a surface (14 less a 4 pt inset).
    public static let inner: CGFloat = 10
    /// Buttons and fields.
    public static let control: CGFloat = 9
    /// A compact button, a keycap, a tag, a small chip.
    public static let chip: CGFloat = 6
    /// The app window.
    public static let window: CGFloat = 16
    /// A group in Settings.
    public static let group: CGFloat = 12

    public static func shape(_ radius: CGFloat) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
    }
}

/// Gaps. Nothing sits at 5, 7, 9 or 25.
public enum Space {
    public static let xxs: CGFloat = 2
    public static let xs: CGFloat = 4
    public static let s: CGFloat = 8
    public static let m: CGFloat = 12
    public static let l: CGFloat = 16
    public static let xl: CGFloat = 24
    public static let xxl: CGFloat = 32
}

/// Sizes that several pieces must agree on.
public enum Metric {
    /// The chat's default width and the room at its sides (APP-816: messages are 440 less 24 a side).
    public static let chatWidth: CGFloat = 440
    public static let chatSide: CGFloat = 24
    /// A control's height on the Mac, and its compact form.
    public static let control: CGFloat = 28
    public static let controlCompact: CGFloat = 22
    /// The round live pictures of a running task (APP-900).
    public static let previewCircle: CGFloat = 27
}
