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

/// The parts inside a slip (Kit+RPhoneGaps.swift `PhonePartsList`): a glyph, a title and a line each, hairlines between
/// them, no box or fill behind any part and no buttons (PHN-737). A part that ended shows its answer under its title
/// (PHN-733), a long one folded to three lines with Show more (APP-725, APP-1147); a waiting part the steps it waits on
/// that no part answers (APP-895). `cooled`: the slip is paused, and the parts not held or done dim. With many parts the
/// ones done fold into one line at the top (`doneFold`), so the parts still moving stay in sight.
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
        let states = parts.map(partState)
        let doneCount = states.filter { $0 == .done }.count
        let foldDone = doneFold != nil && parts.count > 5 && doneCount >= 2 && doneCount < parts.count
        let shown = parts.indices.filter { !(foldDone && states[$0] == .done) }
        VStack(alignment: .leading, spacing: 0) {
            if foldDone, let doneFold {
                HStack(spacing: 12) {
                    PartGlyph(state: .done)
                    Text(doneFold(doneCount, parts.indices.filter { states[$0] == .done }.map { parts[$0].title }.joined(separator: ", ")))
                        .phone(.note, PhoneTone.onFerbDim).lineLimit(1)
                }
                .padding(.vertical, 10)
            }
            ForEach(Array(shown.enumerated()), id: \.offset) { n, i in
                if n > 0 || foldDone { Rectangle().fill(PhoneTone.ferbLine).frame(height: 1).padding(.leading, 26) }
                row(parts[i], states[i], index: i)
            }
        }
    }

    private func lineColor(_ state: PartState) -> Color {
        switch state {
        case .failed: return PhoneTone.redOnFerb
        case .asks: return PhoneTone.amber
        case .paused: return PhoneTone.blueOnFerb
        default: return PhoneTone.onFerbDim
        }
    }

    @ViewBuilder private func row(_ part: PlanPart, _ state: PartState, index: Int) -> some View {
        let quiet = cooled && state != .paused && state != .done
        let ended = state == .done
        let titleColor: Color = ended || state == .waiting || state == .wontRun || state == .stopped || quiet ? PhoneTone.onFerbDim : .white
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            PartGlyph(state: state).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 2 }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(part.title).phone(ended ? .note : .strong, titleColor).lineLimit(1)
                    if part.updated { Text("Updated").phone(.caption, PhoneTone.blueOnFerb) }
                    Spacer(minLength: 0)
                    picture(index, running: state == .running, title: part.title)
                }
                if let rich = part.rich {
                    // the part's own answer (PHN-733): rich text, white, past 8 lines folded to 3 with Show more (APP-725)
                    let look = RichLook(size: 16, ink: .white, dim: PhoneTone.onFerbDim, link: PhoneTone.blueOnFerb, codeFill: PhoneTone.ferbFill)
                    RichBlocksView(rich, look: look, key: part.key, fold: .row, more: more, less: less, width: 290)
                }
                ForEach(Array(part.notes.enumerated()), id: \.offset) { _, n in NoteLine(note: n) }
                if let d = part.detail, !d.isEmpty {
                    HStack(spacing: 8) {
                        ShimmerText(d, .note, color: state == .done && part.tone == .dim ? .white : lineColor(state), lines: nil,
                                    live: state == .running)
                            .fixedSize(horizontal: false, vertical: true)
                        // the sweep shows they're live: no spinner after them (the owner, 2026-12-04, APP-1186)
                    }
                }
                if !part.sub.isEmpty && (state == .waiting || state == .running) {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(part.sub.enumerated()), id: \.offset) { j, step in nested(step, part: index, index: j) }
                    }
                    .padding(.top, 2)
                }
            }
        }
        .padding(.vertical, 10)
        .opacity(quiet ? 0.6 : 1)
        .contentShape(Rectangle())
        .onTapGesture { if !watched(index) { onPart?(index) } }
        .accessibilityElement(children: .combine)
    }

    private func watched(_ i: Int) -> Bool {
        #if canImport(UIKit)
        return i < watching.count && watching[i]
        #else
        return false
        #endif
    }

    @ViewBuilder private func picture(_ i: Int, running: Bool, title: String) -> some View {
        #if canImport(UIKit)
        if running && watched(i) {
            LiveCircle(picture: i < pictures.count ? pictures[i] : nil, size: 26)
                .pressable({ onPicture?(i) }, label: "Live preview of \(title)")
        }
        #endif
    }

    /// A step a waiting part waits on (FERB.app's feeder lines, APP-895): a smaller mark, its name (bold while it
    /// works), what it is doing, its own live picture while it works.
    private func nested(_ step: PlanPart, part: Int, index j: Int) -> some View {
        let running = step.kind == .running
        return HStack(spacing: 8) {
            Group {
                switch step.kind {
                case .running: Spin(size: 10, color: PhoneTone.amber)
                case .done: Tick(size: 9, color: PhoneTone.onFerbDim)
                case .asking: PhoneStepGlyph(.asks, size: 10)
                case .failed: PhoneStepGlyph(.failed, size: 10)
                case .waiting: PhoneStepGlyph(.waiting, size: 10)
                }
            }
            .frame(width: 12, height: 12)
            Text(step.title).phone(running ? .label : .note, step.kind == .done ? PhoneTone.onFerbDim.opacity(0.7) : (running ? .white : PhoneTone.onFerbDim))
                .lineLimit(1).layoutPriority(1)
            if let line = step.detail, !line.isEmpty {
                ShimmerText(line, .caption, color: step.kind == .asking ? PhoneTone.amber : PhoneTone.onFerbDim, live: running)
            }
            Spacer(minLength: 0)
            subPicture(part, j, running: running, title: step.title)
        }
        .frame(minHeight: 26)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func subPicture(_ i: Int, _ j: Int, running: Bool, title: String) -> some View {
        #if canImport(UIKit)
        if running, i < subWatching.count, j < subWatching[i].count, subWatching[i][j] {
            LiveCircle(picture: i < subPictures.count && j < subPictures[i].count ? subPictures[i][j] : nil, size: 22)
                .pressable({ onSubPicture?(i, j) }, label: "Live preview of \(title)")
        }
        #endif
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
