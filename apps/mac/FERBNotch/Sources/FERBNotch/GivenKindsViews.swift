import AppKit
import FerbKit
import NotchCore
import SwiftUI

// The kinds a paste or a drop of words can be (the owner's redesign lab, re.given.kinds and re.given.inuse, APP-1192;
// ~/Desktop/ferb-ui-redesign ExhibitsRGiven/Kit+RGiven.swift `MoreFace`): a place is a piece of map with its address, a
// time a date block with the time in words, a person their initial with how to reach them, a phone number and an email
// address their mark and value, a colour its swatch and value. Every face is 52 points tall, light on the glass in the
// composer and white on his blue once sent. What each says is read from the words themselves (GivenKind): FERB.app
// looks nothing up, so a place is named by its street, not by what is there, and a number or an address says what
// it is instead of whose it is.

/// One kind's face at the kit's 52 points (the lab's `MoreFace`).
struct GivenKindFace: View {
    let kind: GivenKind
    var onBlue = false
    /// The text it was read from (a seed for the map's drawing).
    var text = ""

    private var ink: Color { onBlue ? .white : Tone.text }
    private var dim: Color { onBlue ? .white.opacity(0.75) : Tone.textFaint }
    private var well: Color { onBlue ? .white.opacity(0.18) : Tone.fill2 }

    var body: some View {
        switch kind {
        case .place(let street, let rest):
            HStack(spacing: Space.s) {
                GivenMapPicture(seed: text.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) % 9973 })
                    .frame(width: 52, height: 52)
                twoLines(street, rest.isEmpty ? "Place" : rest)
            }
            .padding(.trailing, Space.m)
            .frame(maxWidth: 230, alignment: .leading)
        case .when(let date, let timed):
            let words = GivenKindWords.when(date, timed: timed)
            HStack(spacing: Space.s) {
                VStack(spacing: -1) {
                    Text(words.weekday).ink(.micro, color: onBlue ? .white.opacity(0.85) : Lamp.red)
                    Text(words.day).font(.system(size: Ink.title.size, weight: .semibold, design: .rounded)).monospacedDigit()
                        .foregroundStyle(ink)
                }
                .frame(width: 36, height: 36)
                .background(well, in: Radius.shape(Radius.chip))
                twoLines(words.line, words.detail)
            }
            .padding(.horizontal, Space.s)
            .padding(.trailing, Space.xs)
        case .person(let name, let reach):
            HStack(spacing: Space.s) {
                Circle().fill(GivenKindWords.personColour(name)).frame(width: 32, height: 32)
                    .overlay {
                        Text(String(name.prefix(1))).font(.system(size: Ink.heading.size, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white)
                    }
                twoLines(name, reach.isEmpty ? "Contact" : reach)
            }
            .padding(.horizontal, Space.s)
            .padding(.trailing, Space.xs)
            .frame(maxWidth: 230, alignment: .leading)
        case .phone(let number):
            HStack(spacing: Space.s) {
                glyph("phone.fill")
                VStack(alignment: .leading, spacing: 1) {
                    Text(number).ink(.label, color: ink).monospacedDigit().lineLimit(1)
                    Text("Phone number").ink(.caption, color: dim).lineLimit(1)
                }
            }
            .padding(.horizontal, Space.s)
            .padding(.trailing, Space.xs)
        case .email(let address):
            HStack(spacing: Space.s) {
                glyph("envelope.fill")
                twoLines(address, "Email address")
            }
            .padding(.horizontal, Space.s)
            .padding(.trailing, Space.xs)
            .frame(maxWidth: 270, alignment: .leading)
        case .colour(let rgb):
            HStack(spacing: Space.s) {
                Radius.shape(Radius.chip).fill(Color(hex: rgb)).frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(GivenKind.hex(rgb)).font(.system(size: Ink.label.size, weight: .medium, design: .monospaced))
                        .foregroundStyle(ink)
                    Text("Colour").ink(.caption, color: dim).lineLimit(1)
                }
            }
            .padding(.horizontal, Space.s)
            .padding(.trailing, Space.xs)
        }
    }

    private func twoLines(_ first: String, _ second: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(first).ink(.label, color: ink).lineLimit(1)
            Text(second).ink(.caption, color: dim).lineLimit(1)
        }
    }

    /// The kind of a thing whose words alone don't say it: a number, an address.
    private func glyph(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 12, weight: .medium)).foregroundStyle(onBlue ? .white : Tone.textDim)
            .frame(width: 32, height: 32).background(well, in: Circle())
    }
}

/// The words a kind's face says, in the Mac's own language and calendar.
enum GivenKindWords {
    struct When: Equatable {
        var weekday: String
        var day: String
        var line: String
        var detail: String
    }

    /// "THU" over "10", then "Thursday, 8 PM" and "10 December" (the year too when it isn't this one).
    static func when(_ date: Date, timed: Bool, now: Date = Date(), locale: Locale = .current,
                     calendar: Calendar = .current) -> When {
        func format(_ template: String) -> String {
            let formatter = DateFormatter()
            formatter.locale = locale
            formatter.calendar = calendar
            formatter.timeZone = calendar.timeZone
            formatter.setLocalizedDateFormatFromTemplate(template)
            return formatter.string(from: date)
        }
        let minutes = calendar.component(.minute, from: date)
        let time = timed ? format(minutes == 0 ? "j" : "jmm") : nil
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        return When(weekday: format("EEE").uppercased(with: locale), day: format("d"),
                    line: [format("EEEE"), time].compactMap { $0 }.joined(separator: ", "),
                    detail: format(sameYear ? "dMMMM" : "dMMMMy"))
    }

    /// A person's circle: one of six inks, the same for the same name (the lab's `personColour`).
    static func personColour(_ name: String) -> Color {
        let inks: [UInt32] = [0x6E56CF, 0x12A594, 0xD6409F, 0x3B82F6, 0xF76B15, 0x46A758]
        let sum = name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) % 9973 }
        return Color(hex: inks[sum % inks.count])
    }
}

/// A small piece of map with a pin at its middle (the lab's `MapPicture`): the place's mark, drawn, not the place's
/// own map (FERB.app fetches no map).
struct GivenMapPicture: View {
    var seed: Int
    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(hex: 0xECE7DC)))
            let shift = CGFloat(abs(seed) % 3) * 0.08
            context.fill(Path(roundedRect: CGRect(x: w * (0.05 + shift), y: h * 0.06, width: w * 0.34, height: h * 0.3), cornerRadius: 3),
                         with: .color(Color(hex: 0xC9E0B4)))
            var water = Path()
            water.move(to: CGPoint(x: 0, y: h * 0.78))
            water.addCurve(to: CGPoint(x: w, y: h * 0.7), control1: CGPoint(x: w * 0.35, y: h * 0.66),
                           control2: CGPoint(x: w * 0.7, y: h * 0.86))
            water.addLine(to: CGPoint(x: w, y: h)); water.addLine(to: CGPoint(x: 0, y: h)); water.closeSubpath()
            context.fill(water, with: .color(Color(hex: 0xAFD0EE)))
            let road = StrokeStyle(lineWidth: max(2, w * 0.06), lineCap: .round)
            var roads = Path()
            roads.move(to: CGPoint(x: -4, y: h * 0.48)); roads.addLine(to: CGPoint(x: w + 4, y: h * 0.4))
            roads.move(to: CGPoint(x: w * (0.58 - shift), y: -4)); roads.addLine(to: CGPoint(x: w * (0.5 - shift), y: h * 0.72))
            context.stroke(roads, with: .color(.white), style: road)
            var lanes = Path()
            lanes.move(to: CGPoint(x: w * 0.2, y: h * 0.45)); lanes.addLine(to: CGPoint(x: w * 0.16, y: h * 0.72))
            lanes.move(to: CGPoint(x: w * 0.62, y: h * 0.2)); lanes.addLine(to: CGPoint(x: w + 4, y: h * 0.16))
            context.stroke(lanes, with: .color(.white.opacity(0.8)), style: StrokeStyle(lineWidth: max(1, w * 0.025), lineCap: .round))
        }
        .overlay {
            GeometryReader { geo in
                let d = max(10, geo.size.width * 0.24)
                Circle().fill(Tone.ink1).frame(width: d, height: d)
                    .overlay(Circle().fill(.white).frame(width: d * 0.38, height: d * 0.38))
                    .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
                    .position(x: geo.size.width * 0.52, y: geo.size.height * 0.44)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Words held in the composer as one of the kinds (pasted or dropped): its face on the composer's light; a click opens
/// its words above the row to read and edit, as a long paste's do; the ✕ on hover takes it away.
struct HeldKindTile: View {
    let paste: HeldPaste
    let kind: GivenKind
    @ObservedObject var model: NotchModel
    @State private var hovered = false

    var body: some View {
        Button { model.toggleShownPaste(paste.id) } label: {
            GivenKindFace(kind: kind, text: paste.text)
                .frame(width: ComposerThingRow.nameCard, height: 52, alignment: .leading)
                .background(Tone.fill2, in: Radius.shape(Radius.inner))
                .overlay {
                    if model.shownPaste == paste.id || hovered { Radius.shape(Radius.inner).fill(Tone.text.opacity(0.12)) }
                }
                .clipShape(Radius.shape(Radius.inner))
                .contentShape(Radius.shape(Radius.inner))
        }
        .buttonStyle(.plain)
        .help(paste.text)
        .accessibilityLabel(paste.text)
        .overlay(alignment: .topTrailing) {
            if hovered { GivenRemoveDisc(name: paste.text) { model.removeHeldPaste(paste.id) }.transition(.opacity) }
        }
        .onHover { hovered = $0 }
        .animation(Motion.hover, value: hovered)
        .animation(Motion.quick, value: model.shownPaste == paste.id)
    }
}

/// The kit's way to take a given thing away again (as `RemoveDisc` in GivenThings): a small ivory disc with its ✕.
struct GivenRemoveDisc: View {
    let name: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark").font(.system(size: 7, weight: .heavy)).foregroundStyle(.black)
                .frame(width: 15, height: 15).background(Tone.text, in: Circle())
                .frame(width: 24, height: 24)
        }
        .buttonStyle(.plain)
        .pointingHand("button")
        .offset(x: 9, y: -9)
        .help("Remove \(name)")
        .accessibilityLabel("Remove \(name)")
    }
}

extension GivenKind {
    /// The kind words held as a thing are drawn as. A date said relative to the day it was given ("tomorrow") reads
    /// right only on that day, so a message sent on another day draws its date as the words it was (`sentAt`).
    static func shown(_ text: String, sentAt: Date? = nil) -> GivenKind? {
        guard let kind = of(text) else { return nil }
        if case .when = kind, let sentAt, !Calendar.current.isDateInToday(sentAt) { return nil }
        return kind
    }
}
