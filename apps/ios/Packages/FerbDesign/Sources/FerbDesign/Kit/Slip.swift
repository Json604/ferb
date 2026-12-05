import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// A request is one object (the owner's redesign, kb APP-1161; ~/Desktop/ferb-ui-redesign re.phone.request,
// re.phone.parts; Kit+RPhone.swift PhoneSlip, Kit+RPhoneGaps.swift PhonePartsList; Android's components/Request.kt): one
// slip on FERB's dark surface per request with no row at its top (APP-1187, APP-1188; its colour says where it stands,
// how far it got is a line at its bottom), its body the live line while it works, its parts each with its
// glyph and line, and what it came to when it ends; FERB's sites at its foot. No live picture on it: every running task's
// is in the work row under the chat (APP-1180). A waiting slip stays dark: the amber is on the composer, where the
// question is answered.

/// Where a request stands (FerbKit Rethought.swift `SlipState`).
public enum SlipState: Equatable, Sendable {
    /// At work: `done` steps of `total` done now (PHN-856's count), `line` in code's words.
    case working(done: Int, total: Int, line: String?)
    /// Waiting for the owner; the words name what it waits for. The answer is given on the composer.
    case asks(String?)
    /// Set down where it is, its work kept, until the owner says how to go on (ORCH-308).
    case paused(String?)
    case done
    /// Done, and its result changed afterwards (the "Updated" row; the line stays in sight, APP-719).
    case updated(String?)
    case failed(String?)
    /// Stopped by the owner (ORCH-613): his decision, never a failure, so neutral and never red.
    case stopped(String?)
    /// Ended without finishing and without anyone stopping it (FERB quit, the Mac restarted).
    case unfinished(String?)

    public var isWorking: Bool { if case .working = self { return true } else { return false } }
}

/// The slip's words, from the app's strings.
public struct SlipWords: Sendable {
    public var waiting: String
    public var paused: String
    public var updated: String
    public var failed: String
    public var stopped: String
    public var unfinished: String
    /// "%1$d of %2$d" (the count of steps done).
    public var count: @Sendable (Int, Int) -> String
    /// "%1$d of %2$d done" (a request in parts where some didn't run to the end).
    public var partsDone: @Sendable (Int, Int) -> String
    public var more: String
    public var less: String

    public init(waiting: String = "Waiting for you", paused: String = "Paused", updated: String = "Updated",
                failed: String = "Couldn’t finish", stopped: String = "Stopped", unfinished: String = "Not finished",
                count: @escaping @Sendable (Int, Int) -> String = { "\($0) of \($1)" },
                partsDone: @escaping @Sendable (Int, Int) -> String = { "\($0) of \($1) done" },
                more: String = "Show more", less: String = "Show less") {
        self.waiting = waiting
        self.paused = paused
        self.updated = updated
        self.failed = failed
        self.stopped = stopped
        self.unfinished = unfinished
        self.count = count
        self.partsDone = partsDone
        self.more = more
        self.less = less
    }
}

private struct InSlipKey: EnvironmentKey { static let defaultValue = false }
public extension EnvironmentValues {
    /// True inside a slip: FERB's words and things there sit straight on the slip, with no bubble of their own.
    var inSlip: Bool {
        get { self[InSlipKey.self] }
        set { self[InSlipKey.self] = newValue }
    }
}

public extension PhoneTrack {
    /// The track by steps done (PHN-856): the next one runs (amber) while `running`.
    init(done: Int, total: Int, running: Bool = true) {
        self.init(step: done + 1, of: total, running: running ? PhoneTone.amber : .white.opacity(0.2))
    }
}

// MARK: Parts

/// A step's state as its glyph shows it (Progress.swift `StepState`).
public enum StepState: Sendable { case waiting, running, done, failed, asks, skipped }

/// Progress.swift `StepGlyph` at the phone's size and inks: one small shape that turns from waiting, to working, to done,
/// in place.
public struct PhoneStepGlyph: View {
    let state: StepState
    var size: CGFloat
    public init(_ state: StepState, size: CGFloat = 13) { self.state = state; self.size = size }
    public var body: some View {
        ZStack {
            switch state {
            case .waiting: Circle().strokeBorder(PhoneTone.onFerbDim.opacity(0.7), lineWidth: 1.3).padding(size * 0.14)
            case .running: Spin(size: size, color: PhoneTone.amber)
            case .done: Tick(size: size, color: PhoneTone.onFerbDim)
            case .failed: Image(systemName: "xmark").font(.system(size: size * 0.72, weight: .bold)).foregroundStyle(PhoneTone.redOnFerb)
            case .asks: Circle().fill(PhoneTone.amber).padding(size * 0.22)
            case .skipped: Capsule().fill(PhoneTone.onFerbDim.opacity(0.7)).frame(width: size * 0.6, height: 1.5)
            }
        }
        .frame(width: size, height: size)
        .animation(KitMotion.quick, value: state)
    }
}

/// A part's state as its glyph and line show it (Kit+RPhoneGaps.swift `PhonePart.State`).
public enum PartState: Sendable { case waiting, running, asks, done, failed, stopped, wontRun, paused }

/// A part's state from what its row shows now (`PlanPart.display`, FERB.app's RowDisplay) and its mark.
public func partState(_ p: PlanPart) -> PartState {
    switch p.display {
    case "failed": return .failed
    case "wontRun": return .wontRun
    case "stopped", "notFinished": return .stopped
    case "paused": return .paused
    case "needsYou": return .asks
    default:
        switch p.kind {
        case .done: return .done
        case .asking: return .asks
        case .failed: return .failed
        case .running: return .running
        case .waiting: return .waiting
        }
    }
}

/// A part's glyph, 14 across (PhonePartsList.glyph).
struct PartGlyph: View {
    let state: PartState
    var body: some View {
        Group {
            switch state {
            case .waiting: PhoneStepGlyph(.waiting)
            case .running: Spin(size: 13, color: PhoneTone.amber)
            case .asks: PhoneStepGlyph(.asks)
            case .done: Tick(size: 12, color: PhoneTone.onFerbDim)
            case .failed: PhoneStepGlyph(.failed)
            case .stopped, .wontRun: PhoneStepGlyph(.skipped)
            case .paused: Image(systemName: "pause.fill").font(.system(size: 9, weight: .bold)).foregroundStyle(PhoneTone.blueOnFerb)
            }
        }
        .frame(width: 14, height: 14)
    }
}

/// The parts inside a slip, as the phone's card of a request in parts drew them before the redesign (PartsCard in
/// Parity.swift at d9a2103d, PHN-737; the owner, 2026-12-05: "these ticks and lines are not good. trace back the
/// original we had before redesign, it was really clean"): no box or fill behind any part and no buttons. A part that
/// runs or waits is one line: a thin grey spinner or a small hollow circle, its name, its state words in the quieter ink
/// (each cut with "…"), its own round picture at the far right; the steps a waiting part waits on that no part answers
/// are compact lines under its name (APP-895). A part that ended, asks or failed is its name as a small grey heading
/// with what it says under it (PHN-733), a long answer folded to three lines with Show more (APP-725, APP-1147). A thin
/// line between every two parts (APP-1225). `cooled`: the slip is paused, and the parts not held or done dim. With many
/// parts the ones done fold into one line at the top (`doneFold`), so the parts still moving stay in sight.
public struct PhonePartsList: View {
    let parts: [PlanPart]
    var cooled = false
    #if canImport(UIKit)
    var watching: [Bool] = []
    var pictures: [UIImage?] = []
    var subWatching: [[Bool]] = []
    var subPictures: [[UIImage?]] = []
    #endif
    var onPicture: ((Int) -> Void)?
    var onPart: ((Int) -> Void)?
    var onSubPicture: ((Int, Int) -> Void)?
    var more = "Show more", less = "Show less"
    var doneFold: ((Int, String) -> String)?

    #if canImport(UIKit)
    public init(parts: [PlanPart], cooled: Bool = false, watching: [Bool] = [], pictures: [UIImage?] = [], subWatching: [[Bool]] = [],
                subPictures: [[UIImage?]] = [], onPicture: ((Int) -> Void)? = nil, onPart: ((Int) -> Void)? = nil,
                onSubPicture: ((Int, Int) -> Void)? = nil, more: String = "Show more", less: String = "Show less",
                doneFold: ((Int, String) -> String)? = nil) {
        self.parts = parts
        self.cooled = cooled
        self.watching = watching
        self.pictures = pictures
        self.subWatching = subWatching
        self.subPictures = subPictures
        self.onPicture = onPicture
        self.onPart = onPart
        self.onSubPicture = onSubPicture
        self.more = more
        self.less = less
        self.doneFold = doneFold
    }
    #endif

    public var body: some View {
        let ink = CardInk(true)
        let states = parts.map(partState)
        let doneCount = states.filter { $0 == .done }.count
        let foldDone = doneFold != nil && parts.count > 5 && doneCount >= 2 && doneCount < parts.count
        let shown = parts.indices.filter { !(foldDone && states[$0] == .done) }
        VStack(alignment: .leading, spacing: 0) {
            if foldDone, let doneFold {
                Text(doneFold(doneCount, parts.indices.filter { states[$0] == .done }.map { parts[$0].title }.joined(separator: ", ")))
                    .type(13, .semibold, ink.secondary).lineLimit(1)
                    .padding(.vertical, 8)
            }
            ForEach(Array(shown.enumerated()), id: \.offset) { n, i in
                // a thin line between every two parts (APP-1225)
                if n > 0 || foldDone { Rectangle().fill(ink.line).frame(height: 1) }
                let p = parts[i]
                let quiet = cooled && states[i] != .paused && states[i] != .done
                Group {
                    if Self.live(p.kind) {
                        line(p, ink, index: i)
                        if !p.sub.isEmpty {
                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(Array(p.sub.enumerated()), id: \.offset) { j, s in subLine(s, ink, part: i, index: j) }
                            }
                            .padding(.leading, Self.subIndent).padding(.bottom, 4)
                        }
                    } else {
                        ended(p, ink, index: i)
                    }
                }
                .opacity(quiet ? 0.6 : 1)
            }
        }
    }

    /// The nested steps' column (FERB.app's feeder lines sit at the row's own text edge): the part's name starts after
    /// its 14-point mark and the 8 between them.
    static let subIndent: CGFloat = 14 + 8
    /// FERB.app's RowSpinner draws its 9-point circle with a 1.4 line; the card here is drawn about 1.2 times its size.
    static let spinnerWidth: CGFloat = 1.7

    private static func live(_ k: MarkKind) -> Bool { k == .running || k == .waiting }

    private func watched(_ i: Int) -> Bool {
        #if canImport(UIKit)
        return i < watching.count && watching[i]
        #else
        return false
        #endif
    }

    /// A running or waiting part: one line, its mark, its name, its state words, its picture at the far right.
    @ViewBuilder private func line(_ p: PlanPart, _ ink: CardInk, index i: Int) -> some View {
        let waiting = p.kind == .waiting
        HStack(spacing: 8) {
            Group {
                if waiting { Circle().stroke(ink.faint, lineWidth: 1.2).frame(width: 10, height: 10) }
                else { RunningArc(color: ink.secondary, width: Self.spinnerWidth).padding(1) }
            }
            .frame(width: 14, height: 14)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { label(p, ink, waiting).fixedSize(); words(p, ink).fixedSize() }
                HStack(spacing: 8) { label(p, ink, waiting); words(p, ink) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if p.kind == .running { picture(i, title: p.title) }
        }
        .padding(.vertical, 3)
        .frame(minHeight: 34)
        .contentShape(Rectangle())
        .onTapGesture { if !(p.kind == .running && watched(i)) { onPart?(i) } }
        .accessibilityElement(children: .combine)
    }

    private func label(_ p: PlanPart, _ ink: CardInk, _ waiting: Bool) -> some View {
        Text(p.title).type(15, waiting ? .regular : .semibold, waiting ? ink.secondary : ink.primary).lineLimit(1)
    }

    /// A part's state words in the quieter ink; a running part's sweep (APP-1169), with no spinner after them (APP-1186).
    @ViewBuilder private func words(_ p: PlanPart, _ ink: CardInk) -> some View {
        if let d = p.detail, !d.isEmpty { ShimmerText(d, .note, color: p.tone.color(true), lines: 1, live: p.kind == .running) }
    }

    /// The part's own live picture, as before the redesign: 24 across, a thin amber ring.
    @ViewBuilder private func picture(_ i: Int, title: String) -> some View {
        #if canImport(UIKit)
        if watched(i) {
            let image = i < pictures.count ? pictures[i] : nil
            Button { onPicture?(i) } label: { Self.round(image) }
                .buttonStyle(.plain).accessibilityLabel("Live preview of \(title)")
        }
        #endif
    }

    #if canImport(UIKit)
    private static func round(_ image: UIImage?) -> some View {
        Group { if let image { Image(uiImage: image).resizable().scaledToFill() } else { Ink.darkFill } }
            .frame(width: 24, height: 24).clipShape(Circle())
            .overlay(Circle().stroke(Ink.amber.opacity(0.65), lineWidth: 1))
    }
    #endif

    /// A step under a waiting part (FERB.app's ChecklistLineView): its small mark, its name (semibold while it runs,
    /// greyed once done) that keeps the line before its state words do, those words, and its picture while it runs.
    private func subLine(_ p: PlanPart, _ ink: CardInk, part i: Int, index j: Int) -> some View {
        HStack(spacing: 8) {
            subMark(p.kind, ink).frame(width: 14, height: 14)
            Text(p.title).type(14, p.kind == .running ? .semibold : .regular,
                               p.kind == .done ? ink.faint : p.kind == .running || p.kind == .asking ? ink.primary : ink.secondary)
                .lineLimit(1).truncationMode(.tail).layoutPriority(1)
            if let d = p.detail, !d.isEmpty {
                Text(d).type(13.5, .regular, p.kind == .asking ? ink.amberText : p.kind == .failed ? ink.red : ink.secondary)
                    .lineLimit(1).truncationMode(.tail)
            }
            Spacer(minLength: 0)
            subPicture(i, j, running: p.kind == .running, title: p.title)
        }
        .padding(.vertical, 1)
        .frame(minHeight: 26)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func subPicture(_ i: Int, _ j: Int, running: Bool, title: String) -> some View {
        #if canImport(UIKit)
        if running, i < subWatching.count, j < subWatching[i].count, subWatching[i][j] {
            let image = i < subPictures.count && j < subPictures[i].count ? subPictures[i][j] : nil
            Button { onSubPicture?(i, j) } label: { Self.round(image) }
                .buttonStyle(.plain).accessibilityLabel("Live preview of \(title)")
        }
        #endif
    }

    /// FERB.app's checklist marks at the phone's size: a check, the turning arc, a hollow circle, a question, a cross.
    @ViewBuilder private func subMark(_ k: MarkKind, _ ink: CardInk) -> some View {
        switch k {
        case .done: Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(ink.secondary)
        case .running: RunningArc(color: ink.secondary, width: Self.spinnerWidth).padding(1)
        case .waiting: Circle().stroke(ink.faint, lineWidth: 1.2).frame(width: 10, height: 10)
        case .asking: Image(systemName: "questionmark.circle.fill").font(.system(size: 10)).foregroundStyle(Ink.amber)
        case .failed: Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(ink.red)
        }
    }

    /// A part that ended, asks or failed: its name as a small grey heading (the UPDATED tag after it once updated) and
    /// what it says under it (FERB.app's CardRowView).
    private func ended(_ p: PlanPart, _ ink: CardInk, index i: Int) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(p.title).type(13, .semibold, ink.secondary).lineLimit(2)
                if p.updated {
                    Text("UPDATED").font(.system(size: 10, weight: .bold)).tracking(0.5).foregroundStyle(.white)
                        .padding(.horizontal, 5).background(ink.link, in: RoundedRectangle(cornerRadius: 4))
                }
            }
            if let d = p.detail { Text(d).type(15, .regular, p.tone == .dim ? ink.primary : p.tone.color(true)).lineSpacing(2) }
            if let rich = p.rich {
                let look = RichLook(size: 15, ink: ink.primary, dim: ink.secondary, link: ink.link, codeFill: ink.fill)
                RichBlocksView(rich, look: look, key: p.key, fold: .row, more: more, less: less, width: 290)
            }
            ForEach(Array(p.notes.enumerated()), id: \.offset) { _, n in NoteLine(note: n) }
        }
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture { onPart?(i) }
        .accessibilityElement(children: .combine)
    }
}

/// "Not done:", "Couldn't confirm:", "Updated:" and "You chose": the label in its colour, semibold, the words dim
/// (APP-977, PHN-773).
struct NoteLine: View {
    let note: PartNote
    var body: some View {
        let labelColor: Color = {
            switch note.tone {
            case .amber: return PhoneTone.amber
            case .red: return PhoneTone.redOnFerb
            case .blue: return PhoneTone.blueOnFerb
            case .dim: return PhoneTone.onFerbDim
            }
        }()
        Group {
            if let label = note.label {
                Text(label).fontWeight(.semibold).foregroundColor(labelColor) + Text(note.text).foregroundColor(PhoneTone.onFerbDim)
            } else if note.tone == .blue, note.text.hasPrefix("Updated"), let cut = note.text.firstIndex(of: ":") {
                Text(String(note.text[...cut])).fontWeight(.semibold).foregroundColor(labelColor)
                    + Text(String(note.text[note.text.index(after: cut)...])).foregroundColor(PhoneTone.onFerbDim)
            } else {
                Text(note.text).foregroundColor(note.tone == .dim ? PhoneTone.onFerbDim : labelColor)
            }
        }
        .font(PhoneInk.note.font)
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: The slip

/// One request on the phone (Kit+RPhone.swift `PhoneSlip`): FERB's dark card, radius 28, 16 inside; red-tinted when it
/// failed as a whole, cooled blue while paused or once updated, amber while it waits for him; no row at its top (APP-1187,
/// APP-1188): how far it got is a line at its bottom. No Stop on it, and one ask's live picture is in the work row under
/// the chat (APP-1180); a running part's own is on its row (PhonePartsList). `lead`: FERB's acknowledgement, at its top
/// for the request's whole life. `parts`: the request in parts, as the slip's body. `outcome`: what it came to. `foot`:
/// the sites and the lines under it.
public struct PhoneSlip<Parts: View, Outcome: View, Foot: View>: View {
    let title: String
    let state: SlipState
    var words: SlipWords
    var hasParts: Bool
    var partsNotDone: (Int, Int)?
    var parts: Parts
    var outcome: Outcome
    var foot: Foot
    var hasFoot: Bool
    /// FERB's acknowledgement, at its top for the request's whole life (the owner, 2026-12-05).
    var lead: AnyView?
    /// Its parts' colour when it has none of its own (FERB.app's surfaceTint).
    var partsTint: CardTint
    @Environment(\.ferbSurface) private var surface

    public init(_ title: String, state: SlipState, words: SlipWords = SlipWords(), hasParts: Bool = false, partsNotDone: (Int, Int)? = nil,
                hasFoot: Bool = false, lead: AnyView? = nil, partsTint: CardTint = .none, @ViewBuilder parts: () -> Parts,
                @ViewBuilder outcome: () -> Outcome, @ViewBuilder foot: () -> Foot) {
        self.title = title
        self.state = state
        self.words = words
        self.hasParts = hasParts
        self.partsNotDone = partsNotDone
        self.hasFoot = hasFoot
        self.lead = lead
        self.partsTint = partsTint
        self.parts = parts()
        self.outcome = outcome()
        self.foot = foot()
    }

    private var tint: CardTint {
        switch state {
        case .asks: return .asking          // amber while it waits for him, as before the redesign (APP-1188)
        case .failed: return .failed
        case .paused, .updated: return .updated
        // a request in parts takes its parts' colour, as its card did before the redesign: red once a part couldn't be
        // done, amber while one asks, blue while one is paused or once one was updated (the owner, 2026-12-05: "those red
        // or other color indicators as in our original??? i liked that")
        default: return partsTint
        }
    }

    public var body: some View {
        let dim = tint.phoneInkDim
        VStack(alignment: .leading, spacing: 12) {
            // no row at its top (the owner, 2026-12-04, APP-1187, APP-1188): no task name, no state words; its colour,
            // the question on the composer and the progress line at its bottom say where it stands, as before the redesign
            Group {
                if let lead { lead }
                if hasParts {
                    parts
                    outcome
                    if case .updated(let why?) = state { updatedLine(why, dim) }
                } else {
                    middle(dim)
                }
            }
            .environment(\.inSlip, true)
            .environment(\.onFerb, true)
            if let progress = Self.progress(state, words: words, partsNotDone: partsNotDone) {
                Text(progress).phone(.caption, PhoneTone.onFerbDim).monospacedDigit().lineLimit(1)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            if hasFoot {
                HStack(spacing: 8) { foot }.padding(.top, 2)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack {
                PhoneRadius.shape(PhoneRadius.card).fill(surface)
                if tint != .none { PhoneRadius.shape(PhoneRadius.card).fill(tint.phoneWash) }
            }
        }
        .animation(KitMotion.move, value: state)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)          // still named for VoiceOver, never drawn
        .accessibilityIdentifier("slip")
    }

    /// How far it got, the line at the card's bottom as before the redesign (APP-1188): "1 of 4" while it works from two
    /// steps on, "1 of 2 done" for a request in parts where some didn't run to the end; nil otherwise.
    public static func progress(_ state: SlipState, words: SlipWords, partsNotDone: (Int, Int)?) -> String? {
        switch state {
        case .working(let done, let total, _) where total >= 2: return words.count(done, total)
        case .done: return partsNotDone.map { words.partsDone($0.0, $0.1) }
        default: return nil
        }
    }

    @ViewBuilder private func middle(_ dim: Color) -> some View {
        switch state {
        case .working(_, _, let line):
            HStack(spacing: 10) {
                if let line, !line.trimmingCharacters(in: .whitespaces).isEmpty { PhoneLiveLine(line, color: dim) }
                Spacer(minLength: 0)
            }
            .frame(minHeight: 30)
            outcome
        case .paused(let why):
            (Text(words.paused + " · ").foregroundColor(CardTint.updated.phoneAccent) + Text(why ?? "").foregroundColor(dim))
                .font(PhoneInk.note.font).fixedSize(horizontal: false, vertical: true)
            outcome
        case .updated(let why):
            outcome
            if let why { updatedLine(why, dim) }
        case .stopped(let left), .unfinished(let left):
            if let left { Text(left).phone(.note, PhoneTone.onFerbDim).fixedSize(horizontal: false, vertical: true) }
            outcome
        case .asks(let waits):
            if let waits { Text(waits).phone(.note, PhoneTone.onFerbDim).fixedSize(horizontal: false, vertical: true) }
            outcome
        case .failed(let why):
            if let why { Text(why).phone(.body, .white).fixedSize(horizontal: false, vertical: true) }
            outcome
        case .done:
            outcome
        }
    }

    /// "Updated: …" in pale blue, never folded away (APP-719).
    private func updatedLine(_ why: String, _ dim: Color) -> some View {
        let text = why.hasPrefix(words.updated) ? String(why.dropFirst(words.updated.count)).trimmingCharacters(in: CharacterSet(charactersIn: ": ")) : why
        return (Text(words.updated + ": ").fontWeight(.semibold).foregroundColor(CardTint.updated.phoneAccent) + Text(text).foregroundColor(dim))
            .font(PhoneInk.note.font).fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: The question docked on the composer

/// The composer while FERB needs an answer (Kit+RPhone.swift `PhoneAskComposer`): the question docks on top of the field
/// as FERB's surface under a deep amber tint (top corners 28), its answers are the field's own buttons, and typing tells
/// FERB what to do instead. The one amber thing on the screen. Answered, the amber lets go and one line keeps what was
/// said until the field returns. `field` is the composer's row (the app's, with its hint).
public struct AskDock<Card: View, Field: View>: View {
    var answered: String?
    var answeredWords: String
    var card: Card
    var field: Field
    @Environment(\.ferbSurface) private var surface

    public init(answered: String? = nil, answeredWords: String = "You answered", @ViewBuilder card: () -> Card, @ViewBuilder field: () -> Field) {
        self.answered = answered
        self.answeredWords = answeredWords
        self.card = card()
        self.field = field()
    }

    public var body: some View {
        let top = UnevenRoundedRectangle(topLeadingRadius: PhoneRadius.card, topTrailingRadius: PhoneRadius.card, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            if let answered {
                HStack(spacing: 10) {
                    Tick(size: 13, color: Lamp.green)
                    (Text(answeredWords + "  ").foregroundColor(PhoneTone.onFerbDim) + Text(answered).foregroundColor(.white))
                        .font(PhoneInk.note.font).lineLimit(2)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 18)
                .frame(minHeight: 48)
                .background(surface, in: top)
                .overlay(alignment: .bottom) { Rectangle().fill(PhoneTone.ferbLine).frame(height: 1).padding(.horizontal, 16) }
                .transition(.opacity)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.updatesFrequently)
            } else {
                VStack(alignment: .leading, spacing: 10) { card }
                    .padding(18)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background {
                        ZStack { top.fill(surface); top.fill(CardTint.asking.phoneWash) }
                    }
                    .environment(\.onFerb, true)
                    .transition(.opacity)
            }
            field
        }
        .animation(KitMotion.move, value: answered)
    }
}

/// The question's first line (AskBody): the header in amber with the task's title beside it in the card's quieter ink,
/// and "1 of 2" at its end when several wait.
public struct AskHeader: View {
    let header: String
    var context: String?
    var count: String?
    /// A task's question's tag (D33, GATE-225), in its small capsule beside the header.
    var tag: String?
    public init(_ header: String, context: String? = nil, count: String? = nil, tag: String? = nil) {
        self.header = header; self.context = context; self.count = count; self.tag = tag
    }
    public var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(header).phone(.caption, CardTint.asking.phoneAccent).lineLimit(1).layoutPriority(1)
            if let context { Text("  ·  " + context).phone(.caption, CardTint.asking.phoneInkDim).lineLimit(1) }
            if let tag {
                Text(tag).phone(.caption, .white.opacity(0.8)).lineLimit(1).padding(.horizontal, 8).padding(.vertical, 2)
                    .background(.white.opacity(0.12), in: Capsule()).padding(.leading, 8)
            }
            Spacer(minLength: 8)
            if let count { Text(count).phone(.caption, CardTint.asking.phoneInkDim).monospacedDigit() }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The site FERB used, at a slip's foot (APP-700, APP-753; today's one site and "+N", the sites' own icons wait for
/// their engine work): the globe, the first site, "+N" in its own small box; one target.
/// The slip foot's way into the trail (re.phone.request): "How it went ›" on FERB's surface.
public struct SlipHowItWent: View {
    let words: String
    let busy: Bool
    let action: () -> Void
    public init(_ words: String = "How it went", busy: Bool = false, action: @escaping () -> Void) {
        self.words = words; self.busy = busy; self.action = action
    }
    public var body: some View {
        HStack(spacing: 4) {
            Text(words).phone(.caption, PhoneTone.onFerbDim)
            if busy { Spin(size: 10, color: PhoneTone.onFerbDim) }
            else { Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(PhoneTone.onFerbDim) }
        }
        .frame(minHeight: 32)
        .contentShape(Rectangle())
        .pressable(busy ? nil : action, label: words)
    }
}

/// One line of the trail on a white sheet (Kit+RPhone.swift `PhoneTrailRow`): the site's icon, its name, and what FERB
/// took from it, the one it chose marked "Chosen.".
public struct TrailRow: View {
    let site: String
    let took: String
    let chosen: Bool
    let chosenWord: String
    var onOpen: (() -> Void)?
    public init(site: String, took: String, chosen: Bool, chosenWord: String = "Chosen.", onOpen: (() -> Void)? = nil) {
        self.site = site; self.took = took; self.chosen = chosen; self.chosenWord = chosenWord; self.onOpen = onOpen
    }
    public var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Favicon(site, size: 28).padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
                Text(site).phone(.strong, .black).lineLimit(1)
                Group {
                    if chosen { Text(chosenWord + " ").foregroundColor(.black).fontWeight(.semibold) + Text(took).foregroundColor(PhoneTone.onPaperDim) }
                    else { Text(took).foregroundColor(PhoneTone.onPaperDim) }
                }
                .font(PhoneInk.note.font)
                .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Image(systemName: "arrow.up.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(PhoneTone.onPaperFaint)
                .frame(width: 30, height: 30)
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .pressable(onOpen)
        .accessibilityElement(children: .combine)
    }
}

public struct SlipSites: View {
    let sites: [String]
    var onOpen: ((String) -> Void)?
    var onAll: (() -> Void)?
    public init(sites: [String], onOpen: ((String) -> Void)? = nil, onAll: (() -> Void)? = nil) { self.sites = sites; self.onOpen = onOpen; self.onAll = onAll }
    @Environment(\.ferbSurface) private var surface
    public var body: some View {
        if let first = sites.first {
            // the redesign's slip foot (re.phone.request): the sites' icons, up to four, then the one site or "N sites"
            HStack(spacing: 8) {
                SiteIcons(sites, size: 18, ring: surface)
                Text(sites.count == 1 ? first : "\(sites.count) sites").phone(.caption, PhoneTone.onFerbDim).lineLimit(1)
            }
            .frame(minHeight: 32)
            .contentShape(Rectangle())
            .pressable(sites.count > 1 ? onAll : onOpen.map { f in { f(first) } },
                       label: sites.count > 1 ? "Show all \(sites.count) visited sites" : "Open \(first)")
        }
    }
}
