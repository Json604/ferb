import AppKit
import FerbKit
import SwiftUI

// What FERB gives back, as the thing itself (APP-1192, the owner's redesign lab: re.thing.*; carried from
// ~/Desktop/ferb-ui-redesign/Sources/ExhibitsRThings/Kit+RThings.swift). Every result is drawn from one anatomy so they
// read as one family: at the left a small visual that IS the thing (a date, a time, a page, a face, an amount, a
// count), then a title and one or two lines, then one or two verbs at the right. Things that must be seen whole to be
// useful (a letter's first lines, a table, a list, pictures) keep the same head and show themselves under it. Where the
// lab draws a stand-in (a drawn page, a stand-in photograph) the app draws the file's own picture when it has one.

// MARK: - Figures

/// The digits and letters that are a thing's visual. Rounded, so a date or an amount reads as an object.
enum Figure {
    /// A date's day of the month, a count: as large as the 46-point block allows.
    static let large = Font.system(size: 22, weight: .semibold, design: .rounded)
    /// A time, an amount, an initial.
    static let medium = Font.system(size: Ink.title.size, weight: .semibold, design: .rounded)
    /// A timer's digits inside its ring.
    static let small = Font.system(size: Ink.note.size, weight: .semibold, design: .rounded)
}

/// The visual's slot: 46 points square, so every row's text starts on one line.
enum ThingSlot {
    static let side: CGFloat = 46
}

// MARK: - Visuals

/// A day on the calendar: the weekday over the date, as Calendar's own icon has it.
struct DateBlock: View {
    var day: String
    var date: String

    init(_ day: String, _ date: String) {
        self.day = day
        self.date = date
    }

    var body: some View {
        VStack(spacing: 0) {
            Text(day).ink(.micro, color: Lamp.red)
            Text(date).font(Figure.large).foregroundStyle(Tone.text).monospacedDigit()
        }
        .frame(width: ThingSlot.side, height: ThingSlot.side)
        .background(Tone.fill2, in: Radius.shape(Radius.inner))
        .accessibilityHidden(true)
    }
}

/// A time of day: when a reminder goes off. The day sits above it in words.
struct TimeBlock: View {
    var day: String
    var time: String

    init(_ day: String, _ time: String) {
        self.day = day
        self.time = time
    }

    var body: some View {
        VStack(spacing: 1) {
            Text(day).ink(.micro, .faint).lineLimit(1).minimumScaleFactor(0.7)
            Text(time).font(Figure.medium).foregroundStyle(Tone.text).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 2)
        .frame(width: ThingSlot.side, height: ThingSlot.side)
        .background(Tone.fill2, in: Radius.shape(Radius.inner))
        .accessibilityHidden(true)
    }
}

/// Something that repeats: its time, and the week under it with the days it runs lit. Without the days (FERB's record
/// doesn't say them) the week isn't drawn: no invented days.
struct RepeatBlock: View {
    var time: String
    /// Monday first.
    var days: [Bool]?

    init(_ time: String, days: [Bool]? = nil) {
        self.time = time
        self.days = days
    }

    var body: some View {
        VStack(spacing: 5) {
            Text(time).font(Figure.medium).foregroundStyle(Tone.text).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.7).padding(.horizontal, 3)
            if let days, days.count == 7 {
                HStack(spacing: 2) {
                    ForEach(Array(days.enumerated()), id: \.offset) { _, on in
                        Circle().fill(on ? Tone.text : Tone.fill3).frame(width: 3.5, height: 3.5)
                    }
                }
            }
        }
        .frame(width: ThingSlot.side, height: ThingSlot.side)
        .background(Tone.fill2, in: Radius.shape(Radius.inner))
        .accessibilityLabel("Repeats")
    }
}

/// A timer: the time left in its ring, in the timer's orange. The one place on a result where digits count down.
struct TimerBlock: View {
    var left: String
    var fraction: Double
    var done: Bool
    /// A timer that has just rung fills its ring as it glides to the chat's foot (cards.timer, AV-G16).
    var filling = false
    /// AV-G13 (cards.timer "Cancelled"): an empty grey ring with a cross.
    var cancelled = false

    init(_ left: String, fraction: Double, done: Bool = false, filling: Bool = false, cancelled: Bool = false) {
        self.left = left
        self.fraction = fraction
        self.done = done
        self.filling = filling
        self.cancelled = cancelled
    }

    var body: some View {
        ZStack {
            if cancelled {
                ProgressRing(0, tint: Tone.textFaint, line: 3)
                Image(systemName: "xmark").font(.system(size: Ink.label.size, weight: .semibold)).foregroundStyle(Tone.textFaint)
            } else {
                ProgressRing(done ? (filling ? 0 : 1) : fraction, tint: Lamp.orange, line: 3)
                Text(done ? "Done" : left).font(Figure.small).monospacedDigit().foregroundStyle(Lamp.orange)
                    .contentTransition(.numericText(countsDown: true))
            }
        }
        .frame(width: ThingSlot.side, height: ThingSlot.side)
        .animation(Motion.quick, value: left)
    }
}

/// A person: their initial on a round face, as Contacts draws someone without a photo.
struct FaceBlock: View {
    var initial: String
    init(_ initial: String) { self.initial = initial }

    var body: some View {
        Text(initial).font(Figure.medium).foregroundStyle(Tone.text)
            .frame(width: ThingSlot.side, height: ThingSlot.side)
            .background(Tone.fill3, in: Circle())
            .accessibilityHidden(true)
    }
}

/// Two or more people: their faces overlapping, as Messages draws a group.
struct FacesBlock: View {
    var initials: [String]
    init(_ initials: [String]) { self.initials = initials }

    /// Two smaller faces on the slot's diagonal, apart, so neither needs a ring to be told from the other.
    var body: some View {
        ZStack(alignment: .topLeading) {
            face(initials.first ?? "?")
            face(initials.dropFirst().first ?? "?").offset(x: ThingSlot.side - 26, y: ThingSlot.side - 26)
        }
        .frame(width: ThingSlot.side, height: ThingSlot.side, alignment: .topLeading)
        .accessibilityHidden(true)
    }

    private func face(_ initial: String) -> some View {
        Text(initial).ink(.label).frame(width: 26, height: 26).background(Tone.fill3, in: Circle())
    }
}

/// Money: the amount itself, as large as a time. Wider amounts widen the block; its height never changes.
struct AmountBlock: View {
    var amount: String
    init(_ amount: String) { self.amount = amount }

    var body: some View {
        Text(amount).font(Figure.medium).foregroundStyle(Tone.text).monospacedDigit()
            .lineLimit(1).fixedSize()
            .padding(.horizontal, Space.s + 2)
            .frame(minWidth: ThingSlot.side, minHeight: ThingSlot.side)
            .background(Tone.fill2, in: Radius.shape(Radius.inner))
    }
}

/// "Amount not read" where the amount would be (re.thing.paid): the payee, the card and "you approved" stay.
struct AmountNotRead: View {
    var body: some View {
        Text("Amount not read").ink(.caption, .dim).multilineTextAlignment(.center)
            .frame(width: ThingSlot.side, height: ThingSlot.side).background(Tone.fill2, in: Radius.shape(Radius.inner))
    }
}

/// A number of things, with what they are over it.
struct CountBlock: View {
    var count: String
    var unit: String

    init(_ count: String, _ unit: String) {
        self.count = count
        self.unit = unit
    }

    var body: some View {
        VStack(spacing: 0) {
            Text(unit).ink(.micro, .faint)
            Text(count).font(Figure.large).foregroundStyle(Tone.text).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(width: ThingSlot.side, height: ThingSlot.side)
        .background(Tone.fill2, in: Radius.shape(Radius.inner))
        .accessibilityHidden(true)
    }
}

/// A picture at the visual's size: the picture itself (its file on this Mac), cropped square.
struct PictureBlock: View {
    var path: String
    var video: Bool

    init(_ path: String, video: Bool = false) {
        self.path = path
        self.video = video
    }

    var body: some View {
        FileThumbnail(path: path, size: ThingSlot.side)
            .frame(width: ThingSlot.side, height: ThingSlot.side)
            .overlay { if video { PlayMark(size: 18) } }
            .clipShape(Radius.shape(Radius.inner))
    }
}

/// The round mark that says a picture plays.
struct PlayMark: View {
    var size: CGFloat = 36
    var body: some View {
        Image(systemName: "play.fill").font(.system(size: size * 0.38)).foregroundStyle(.white)
            .offset(x: size * 0.04)
            .frame(width: size, height: size)
            .background(.black.opacity(0.45), in: Circle())
            .accessibilityHidden(true)
    }
}

/// The first page of a document, drawn small: a white sheet with its heading and lines, or a grid for a sheet. With a
/// file, the file's own first page (Quick Look's thumbnail) once it is made, in the same sheet.
struct Paper: View {
    enum Kind { case text, sheet }
    var kind: Kind
    var label: String?
    var width: CGFloat
    var path: String?

    init(_ kind: Kind = .text, label: String? = nil, width: CGFloat = 34, path: String? = nil) {
        self.kind = kind
        self.label = label
        self.width = width
        self.path = path
    }

    var body: some View {
        let height = width * 1.32
        RoundedRectangle(cornerRadius: width * 0.12, style: .continuous).fill(Tone.text)
            .frame(width: width, height: height)
            .overlay(alignment: .top) {
                Group {
                    switch kind {
                    case .text: textPage
                    case .sheet: sheetPage
                    }
                }
                .padding(.horizontal, width * 0.15)
                .padding(.top, width * 0.17)
            }
            .overlay(alignment: .bottom) {
                if let label {
                    Text(label).font(.system(size: max(6, width * 0.2), weight: .heavy)).foregroundStyle(.black.opacity(0.55))
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .padding(.bottom, width * 0.1)
                }
            }
            .overlay {
                if let path { PageThumbnail(path: path, size: CGSize(width: width, height: height)) }
            }
            .clipShape(RoundedRectangle(cornerRadius: width * 0.12, style: .continuous))
            .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
            .accessibilityHidden(true)
    }

    private var textPage: some View {
        let unit = width / 34
        return VStack(alignment: .leading, spacing: 2.2 * unit) {
            Capsule().fill(.black.opacity(0.72)).frame(width: width * 0.48, height: 2.4 * unit)
            ForEach(Array([1.0, 0.92, 1.0, 0.64, 0.96, 0.8].enumerated()), id: \.offset) { _, share in
                Capsule().fill(.black.opacity(0.2)).frame(width: width * 0.7 * share, height: 1.4 * unit)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var sheetPage: some View {
        let unit = width / 34
        return VStack(spacing: 1.4 * unit) {
            ForEach(0..<6, id: \.self) { row in
                HStack(spacing: 1.4 * unit) {
                    ForEach(0..<3, id: \.self) { _ in
                        Rectangle().fill(.black.opacity(row == 0 ? 0.55 : 0.14)).frame(height: 2.2 * unit)
                    }
                }
            }
        }
    }
}

/// A document's own first page, over the drawn one only once Quick Look has made it (a file that is gone, or a kind
/// Quick Look can't draw, keeps the drawn page).
private struct PageThumbnail: View {
    let path: String
    let size: CGSize
    @State private var ready = false

    var body: some View {
        FileThumbnail(path: path, size: size, onReady: { ready = true })
            .opacity(ready ? 1 : 0)
    }
}

/// A file's visual: its first page, standing in the slot.
struct PageBlock: View {
    var kind: Paper.Kind
    var label: String?
    var path: String?

    init(_ kind: Paper.Kind = .text, label: String? = nil, path: String? = nil) {
        self.kind = kind
        self.label = label
        self.path = path
    }

    var body: some View {
        Paper(kind, label: label, width: 32, path: path).frame(width: ThingSlot.side, height: ThingSlot.side)
    }
}

/// Several files: their first pages fanned one behind another.
struct PagesBlock: View {
    var label: String? = "PDF"
    var paths: [String] = []

    var body: some View {
        ZStack {
            Paper(width: 28, path: paths.dropFirst(2).first).offset(x: 7, y: -3).opacity(0.55)
            Paper(width: 28, path: paths.dropFirst().first).offset(x: 3.5, y: -1.5).opacity(0.8)
            Paper(label: label, width: 28, path: paths.first)
        }
        .offset(x: -3)
        .frame(width: ThingSlot.side, height: ThingSlot.side)
    }
}

// MARK: - Undo

/// Where a reversible result stands. Undo replaces "Are you sure?" for anything FERB can take back whole.
enum UndoPhase: Equatable {
    /// Undo is on offer, at the end of the verbs.
    case can
    /// Pressed: the button is its own progress.
    case undoing
    /// Taken back. The words say what happened ("Removed"); Put it back is offered in Undo's place.
    case undone(String)
    case puttingBack
    /// Undo can no longer work whole. The verb goes; one faint line says why.
    case gone(String)

    var isUndone: Bool {
        switch self {
        case .undone, .puttingBack: return true
        default: return false
        }
    }
}

/// Undo, in the verb row. It turns into its own progress, then into Put it back, in the same place.
struct UndoVerb: View {
    var phase: UndoPhase
    var undo: () -> Void = {}
    var putBack: () -> Void = {}

    var body: some View {
        ZStack(alignment: .trailing) {
            switch phase {
            case .can:
                Button("Undo", action: undo).buttonStyle(.ferb(.quiet, compact: true)).transition(.swap)
            case .undoing:
                ActionButton("Undo", phase: .working("Undoing"), rank: .quiet, compact: true).transition(.swap)
                    .allowsHitTesting(false)
            case .undone(let words):
                HStack(spacing: Space.s) {
                    Text(words).ink(.caption, .dim)
                    Button("Put it back", action: putBack).buttonStyle(.ferb(.regular, compact: true))
                }
                .fixedSize()
                .transition(.swap)
            case .puttingBack:
                ActionButton("Put it back", phase: .working("Putting it back"), compact: true).transition(.swap)
                    .allowsHitTesting(false)
            case .gone:
                EmptyView()
            }
        }
        .animation(Motion.quick, value: phase)
    }
}

// MARK: - The row

/// One thing FERB gave back: its visual, its title, a line or two, and its verbs. Reversible things pass an undo phase:
/// while undone the thing dims and its other verbs step aside; once undo is gone a faint line says why.
struct ThingRow<Visual: View, Verbs: View>: View {
    var title: String
    var line: String?
    var foot: String?
    var undo: UndoPhase?
    var onUndo: () -> Void = {}
    var onPutBack: () -> Void = {}
    /// A file's name and place on one line each, cut in the middle (a name is not words to wrap).
    var oneLine = false
    @ViewBuilder var visual: Visual
    @ViewBuilder var verbs: Verbs

    init(_ title: String, line: String? = nil, foot: String? = nil, undo: UndoPhase? = nil,
         onUndo: @escaping () -> Void = {}, onPutBack: @escaping () -> Void = {}, oneLine: Bool = false,
         @ViewBuilder visual: () -> Visual, @ViewBuilder verbs: () -> Verbs = { EmptyView() }) {
        self.title = title
        self.line = line
        self.foot = foot
        self.undo = undo
        self.onUndo = onUndo
        self.onPutBack = onPutBack
        self.oneLine = oneLine
        self.visual = visual()
        self.verbs = verbs()
    }

    private var undone: Bool { undo?.isUndone ?? false }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.m) {
                HStack(spacing: Space.m) {
                    visual
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title).ink(.strong).strikethrough(undone, color: Tone.textDim)
                            .lineLimit(oneLine ? 1 : nil).truncationMode(.middle).fixedSize(horizontal: false, vertical: true)
                        if let line {
                            Text(line).ink(.note, .dim).lineLimit(oneLine ? 1 : nil).truncationMode(.middle)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if let foot { Text(foot).ink(.caption, .faint).fixedSize(horizontal: false, vertical: true) }
                    }
                    .layoutPriority(1)
                }
                .layoutPriority(1)
                .opacity(undone ? 0.45 : 1)
                Spacer(minLength: Space.s)
                HStack(spacing: 6) {
                    if !undone { verbs.transition(.opacity) }
                    if let undo { UndoVerb(phase: undo, undo: onUndo, putBack: onPutBack) }
                }
                .fixedSize()
            }
            if case .gone(let why) = undo {
                Text(why).ink(.caption, .faint).fixedSize(horizontal: false, vertical: true).transition(.arrive)
            }
        }
        .animation(Motion.move, value: undo)
        .accessibilityElement(children: .contain)
    }
}

/// A verb on a thing: a compact button, regular unless it is the one obvious next step.
struct Verb: View {
    var title: String
    var rank: ButtonRank
    var action: () -> Void

    init(_ title: String, _ rank: ButtonRank = .regular, action: @escaping () -> Void = {}) {
        self.title = title
        self.rank = rank
        self.action = action
    }

    var body: some View {
        Button(title, action: action).buttonStyle(.ferb(rank, compact: true))
    }
}

/// The lines under a thing that is shown whole: the first lines of a letter, a message as it was sent.
struct Inset<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) { content }
            .padding(Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Tone.fill1, in: Radius.shape(Radius.inner))
    }
}

/// An old value struck through above its new one, under a label.
struct WasNow: View {
    var label: String
    var was: String
    var now: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).ink(.caption, .faint)
            Text(was).ink(.note, .faint).strikethrough(color: Tone.textFaint).fixedSize(horizontal: false, vertical: true)
            Text(now).ink(.note).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// One schedule in the list: name, rule, and its next run or its state.
struct ScheduleLine: View {
    var name: String
    var rule: String
    var paused: Bool
    var next: String
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            VStack(alignment: .leading, spacing: 1) {
                Text(name).ink(.strong).fixedSize(horizontal: false, vertical: true)
                Text(rule).ink(.note, .dim).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: Space.s)
            Text(next).ink(.caption, paused ? .faint : .dim)
        }
        .padding(.vertical, Space.s)
    }
}

/// What was already done when a request stopped, under a hairline, so nothing is lost (re.thing.failed).
struct AlreadyDone<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Hairline().padding(.top, Space.xs)
            Text("Already done").ink(.caption, .faint)
            content
        }
    }
}

// MARK: - Things shown whole

/// A comparison as a table: what was compared across the top, what matters down the side, the one FERB would pick lit
/// by a soft column. The reason is said in a sentence under it, not with a badge.
struct Comparison: View {
    var columns: [String]
    var rows: [(String, [String])]
    var pick: Int?
    private let row: CGFloat = 28

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Color.clear.frame(height: row)
                ForEach(Array(rows.enumerated()), id: \.offset) { _, line in
                    Text(line.0).ink(.caption, .faint).lineLimit(1).frame(height: row, alignment: .leading)
                }
            }
            .frame(width: 64, alignment: .leading)
            ForEach(Array(columns.enumerated()), id: \.offset) { index, name in
                let picked = index == pick
                VStack(alignment: .leading, spacing: 0) {
                    Text(name).ink(.label, picked ? .primary : .dim).lineLimit(1).frame(height: row, alignment: .leading)
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, line in
                        Text(index < line.1.count ? line.1[index] : "").ink(.note, picked ? .primary : .dim)
                            .monospacedDigit().lineLimit(1)
                            .frame(height: row, alignment: .leading)
                    }
                }
                .padding(.horizontal, Space.s)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(picked ? Tone.fill1 : .clear, in: Radius.shape(Radius.inner - 4))
            }
        }
        .background(alignment: .top) {
            VStack(spacing: 0) {
                Color.clear.frame(height: row)
                ForEach(rows.indices, id: \.self) { _ in
                    Hairline()
                    Color.clear.frame(height: row - 1)
                }
            }
        }
    }
}

/// A list FERB wrote: one item a line, a quiet number before each.
struct ThingList: View {
    var items: [String]
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                if index > 0 { Hairline() }
                HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                    Text("\(index + 1)").ink(.caption, .faint).monospacedDigit().frame(width: 12, alignment: .trailing)
                    Text(item).ink(.body).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 6)
            }
        }
    }
}

/// The first lines of something long, fading out where they stop, so it reads as the start of more.
struct FirstLines: View {
    var text: String
    var lines: Int = 3
    var body: some View {
        Text(text).ink(.note, .dim).lineSpacing(2).lineLimit(lines)
            .fixedSize(horizontal: false, vertical: true)
            .mask(LinearGradient(stops: [.init(color: .black, location: 0.55), .init(color: .black.opacity(0.15), location: 1)],
                                 startPoint: .top, endPoint: .bottom))
    }
}

/// Pictures FERB found: the first large, the rest small beside it, the last saying how many more. Pictures still on
/// their way keep their places as breathing shapes.
struct Gallery: View {
    var paths: [String]
    var more: Int
    /// How many have arrived; the rest are their shapes, breathing.
    var loaded: Int
    var open: (Int) -> Void = { _ in }

    var body: some View {
        let height: CGFloat = 150
        let small = (height - Space.xs) / 2
        HStack(spacing: Space.xs) {
            tile(0, height: height).frame(width: 196, height: height)
            VStack(spacing: Space.xs) {
                HStack(spacing: Space.xs) { tile(1, height: small); tile(2, height: small) }
                HStack(spacing: Space.xs) {
                    tile(3, height: small)
                    tile(4, height: small).overlay {
                        if loaded > 4 && more > 0 {
                            ZStack {
                                Color.black.opacity(0.5)
                                Text("+\(more)").font(Figure.medium).foregroundStyle(.white).monospacedDigit()
                            }
                            .allowsHitTesting(false)
                        }
                    }
                    .clipShape(Radius.shape(Radius.chip))
                }
            }
            .frame(height: height)
        }
    }

    @ViewBuilder private func tile(_ index: Int, height: CGFloat) -> some View {
        if index < loaded, index < paths.count {
            // the click is the tile's own button's: a tap put around Hoverable never got it
            Hoverable(radius: Radius.chip, rest: .clear, action: { open(index) }) { _ in
                GeometryReader { geo in
                    FileThumbnail(path: paths[index], size: geo.size).clipShape(Radius.shape(Radius.chip))
                }
            }
            .transition(.opacity)
        } else {
            Skeleton(height: height, radius: Radius.chip)
        }
    }
}

/// A picture or a video's poster, at the width of the slip.
struct BigPicture: View {
    var path: String
    var height: CGFloat = 196
    var length: String?
    var video = false

    var body: some View {
        GeometryReader { geo in
            FileThumbnail(path: path, size: CGSize(width: geo.size.width, height: height))
        }
        .frame(height: height)
        .background(Tone.fill1)
        .overlay { if video || length != nil { Color.black.opacity(0.18) } }
        .overlay { if video || length != nil { PlayMark(size: 44) } }
        .overlay(alignment: .bottomTrailing) {
            if let length {
                Text(length).ink(.caption, weight: .semibold, color: .white).monospacedDigit()
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(.black.opacity(0.55), in: Capsule()).padding(Space.s)
            }
        }
        .clipShape(Radius.shape(Radius.inner))
    }
}

/// A picture still on its way: its shape, breathing, where it will be.
struct PictureSkeleton: View {
    var height: CGFloat = 196
    var body: some View {
        Skeleton(height: height, radius: Radius.inner)
    }
}
