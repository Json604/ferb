import AppKit
import SwiftUI
import NotchCore
import FerbKit

/// FERB's intro lines in the notch: setting `introLine` swells the notch out of the camera housing to show the line
/// (the same native surface and spring as the plan preview, NotchPresentation), clearing it shrinks it back. The chat
/// stays closed throughout.
extension NotchModel {
    /// The surface's height for a line (nil: no line): the line as the view lays it out, the camera's band included
    /// when the notch is docked; never taller than the screen leaves (a long list then scrolls, setup.overflow).
    func introSurfaceHeight(_ line: IntroLine?) -> CGFloat? {
        guard let line else { return nil }
        let cameraSpace = isNotchDocked ? cutoutHeight : 0
        return min(availableSurfaceSize.height,
                   IntroNarrationView.height(line, width: bodyWidth, inset: IntroNarrationView.surfaceInset,
                                             interactive: onIntroAction != nil, cameraSpace: cameraSpace))
    }

    /// The line's height without the camera's band, measured from the view itself at `width`, so the notch fits the
    /// rendered line exactly with no empty footer (APP-616), wrapped choices and the strip's own insets included.
    func introContentHeight(_ line: IntroLine, width: CGFloat? = nil, inset: EdgeInsets? = nil) -> CGFloat {
        let inset = inset ?? IntroNarrationView.surfaceInset
        return IntroNarrationView.height(line, width: width ?? bodyWidth, inset: inset, interactive: onIntroAction != nil,
                                         cameraSpace: 0)
    }

    /// The owner did something on the intro line (the intro controller acts on it).
    func introAction(_ action: IntroAction) { onIntroAction?(action) }

    /// What the line's buttons call while the tour runs; nil: the line is only read.
    var introActions: ((IntroAction) -> Void)? {
        guard onIntroAction != nil else { return nil }
        return { [weak self] action in
            self?.onInteraction?()
            self?.introAction(action)
        }
    }

    func introLineChanged(from old: IntroLine?) {
        guard introLine != old else { return }
        if introLine == nil { endYield(.introCompanion); endYield(.activeAppUnderTourLine) }
        if let introLine { introDisplayLine = introLine }
        // In the open chat the line is a strip above the composer: the body's height follows it.
        if expanded { onBackgroundChange?(true); return }
        // A new line of the same size doesn't restart the spring; its text updates in place.
        guard !expanded, introSurfaceBefore.visible != surfaceVisible || introSurfaceBefore.size != surfaceSize
        else { return }
        onBackgroundChange?(true)
    }

    /// What the closed notch's surface shows. The live intro line wins while it is set; then a live plan preview;
    /// then the orb's homecoming swell; then whichever surface is still closing.
    var compactContent: NotchCompactContent? {
        guard !bodyVisible else { return nil }
        if let introLine { return .intro(introLine) }
        if showsDropWell { return .dropWell }          // a drag under way: the place to drop it (re.given.drop)
        if compactPlanText != nil, let text = compactPlanDisplayText {
            return compactReminderCard.map { .reminder(card: $0, text: text) } ?? .plan(text)
        }
        if introPulsing { return .pulse }
        if let introDisplayLine { return .intro(introDisplayLine) }
        return compactPlanDisplayText.map { text in
            compactReminderCard.map { .reminder(card: $0, text: text) } ?? .plan(text)
        }
    }

    var introPulseSize: CGSize { CGSize(width: handleWidth + 40, height: cutoutHeight + 10) }

    /// The notch swells once and shrinks back, as it takes the orb back (Task 8 calls it on the orb's home arrival).
    /// Nothing happens while the chat is open or a line is showing.
    func pulseIntro(seconds: Double = 0.3) {
        guard !expanded, introLine == nil else { return }
        introDisplayLine = nil
        introPulseTask?.cancel()
        setIntroPulse(true)
        introPulseTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.setIntroPulse(false)
        }
    }

    private func setIntroPulse(_ on: Bool) {
        let wasVisible = surfaceVisible, before = surfaceSize
        introPulsing = on
        if !expanded && (wasVisible != surfaceVisible || before != surfaceSize) { onBackgroundChange?(true) }
    }
}

/// What the owner did on an intro line.
enum IntroAction: Equatable {
    case choose(String)
    case enter(String)
    case skipTour
}

enum NotchCompactContent: Equatable {
    case intro(IntroLine)
    case plan(String)
    case reminder(card: ResultCard, text: String)
    case pulse
    case dropWell
}

/// The notch speaking during the tour (the redesign's TourSurface and TourBody, T-1369): one line grown out of the
/// notch's own black, top to bottom the line with its spinner or tick after the last word, its detail, the real reason
/// in the failure's colour, the keys of a control, one interactive checklist, a field, and the choices: at most one
/// primary, quiet for Back, Cancel, Later and Not now, ↗ only on what opens something outside FERB. Skip tour sits in
/// the right ear from the permissions beat on (APP-638, APP-685). In the open chat the same line is a quieter strip
/// above the composer (`chatInset`).
struct IntroNarrationView: View {
    /// The band beside the camera when the notch isn't docked: room for Skip tour.
    static let headerHeight: CGFloat = Metric.control
    /// The notch's surface: the line below the camera's band, 32 from the sides, 24 to the foot.
    static let surfaceInset = EdgeInsets(top: Space.s, leading: Space.xxl, bottom: Space.xl, trailing: Space.xxl)
    /// The strip above the composer in the open chat.
    static let chatInset = EdgeInsets(top: Space.m, leading: Space.m, bottom: Space.m, trailing: Space.m)

    let line: IntroLine
    let cameraSpace: CGFloat
    /// Nil: the line is only read (no choices are offered).
    var act: ((IntroAction) -> Void)? = nil
    /// The notch's surface pads the line like the plan preview; the strip in the open chat is tighter.
    var inset = Self.surfaceInset
    /// The field's text (NotchModel.introTyped): emptied when the line changes, when the field goes and on submit.
    var typed: Binding<String> = .constant("")
    /// From the permissions beat to the end, the header offers Skip tour (APP-685); the strip in the open chat never
    /// does (setup.try, APP-1192).
    var canSkip = false
    /// Where the tour is: the dots in the header's left ear (setup.track); nil or a one-beat tour draws none.
    var track: IntroTrack? = nil
    /// What FERB hears while the talk keys are held: the level beside "Listening" (setup.control).
    var voice: ListeningSignal? = nil
    @State private var hoveredRow: String?

    /// The strip in the open chat: the same line at the chat's sizes.
    private var strip: Bool { inset == Self.chatInset }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !strip {
                HStack(spacing: Space.s) {
                    if let track, track.shown {
                        TrackDots(track: track).padding(.leading, Space.xl + Space.xs)
                    }
                    Spacer(minLength: 0)
                    skip.padding(.trailing, Space.l)
                }
                .frame(height: max(cameraSpace, Self.headerHeight))
            }
            // a new line rises in while the old one fades (setup.play); a line whose rows or marks change updates in place
            ZStack(alignment: .topLeading) {
                TourColumn(spacing: strip ? Space.s : Space.m) {
                    words
                    if let keys = line.keys { TourKeys(keys: keys, voice: voice) }
                    if !line.checklist.isEmpty {
                        TourChecklistRows(rows: line.checklist, hovered: $hoveredRow, act: act)
                            .layoutValue(key: TourFlexible.self, value: true)
                        TourChecklistNote(rows: line.checklist, hovered: hoveredRow, hint: hint)
                            .layoutValue(key: TourSpaceBefore.self, value: Space.s)
                    }
                    if let act, let entry = line.entry {
                        TourFieldRow(entry: entry, typed: typed) { submit(act) }
                    }
                    if let act, !line.choices.isEmpty {
                        TourChoices(choices: line.choices, stacked: line.stacked, compact: strip, act: act)
                    }
                }
                .padding(inset)
                .id(said)
                .transition(.asymmetric(insertion: .modifier(active: Arrives(shown: false, rise: 8, blur: 4),
                                                             identity: Arrives(shown: true)),
                                        removal: .opacity.animation(Motion.exit)))
            }
            .animation(Motion.enter, value: said)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .contain)
    }

    /// What the line says: a different one is a new line, which arrives; the rest changes in place.
    private var said: String { [line.text, line.detail ?? "", line.reason ?? ""].joined(separator: "\n") }

    /// The line, its detail and the reason, each in its own size and colour.
    private var words: some View {
        VStack(alignment: .leading, spacing: Space.xs + Space.xxs) {
            TourHeadline(text: Self.shown(line.text), working: line.since != nil, done: line.done, strip: strip)
            if let detail = line.detail, !detail.isEmpty {
                Text(Self.shown(detail)).ink(strip ? .note : .body, .dim).lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let reason = line.reason, !reason.isEmpty {
                Text(Self.shown(reason)).ink(strip ? .note : .body, color: Lamp.redSoft).lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var skip: some View {
        if canSkip, let act {
            Button("Skip tour") { act(.skipTour) }
                .buttonStyle(.ferb(.quiet, compact: true))
                .fixedSize()
                .transition(.opacity)
        }
    }

    private var hint: String {
        Self.shown(line.checklistHint
            ?? "Hover over a permission to see why it's needed. Permissions that don't need a restart can be set up together.")
    }

    /// A typed entry goes to the controller and leaves the field at once (an API key is never kept here).
    private func submit(_ act: (IntroAction) -> Void) {
        let text = typed.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)
        typed.wrappedValue = ""
        guard !text.isEmpty else { return }
        act(.enter(text))
    }

    /// The app shows typographic apostrophes (APP-555) whoever wrote the words: the tour's own, the account's and
    /// macOS's reasons alike.
    static func shown(_ text: String) -> String { text.replacingOccurrences(of: "'", with: "’") }
}

// MARK: - Measuring

extension IntroNarrationView {
    private struct Measure: Hashable {
        let line: IntroLine
        let width: CGFloat
        let inset: [CGFloat]
        let interactive: Bool
        let cameraSpace: CGFloat
        let canSkip: Bool
    }

    @MainActor private static var measured: [Measure: CGFloat] = [:]
    /// One hosting view does all the measuring, its root swapped per line (making one is the costly part).
    @MainActor private static let ruler = NSHostingView(rootView: AnyView(EmptyView()))

    /// The height the view lays out at `width`: measured from the view itself, once per line and width.
    @MainActor static func height(_ line: IntroLine, width: CGFloat, inset: EdgeInsets, interactive: Bool,
                                  cameraSpace: CGFloat, canSkip: Bool = false) -> CGFloat {
        var shape = line
        if shape.since != nil { shape.since = .distantPast }        // when a wait began doesn't change its size
        let key = Measure(line: shape, width: width, inset: [inset.top, inset.leading, inset.bottom, inset.trailing],
                          interactive: interactive, cameraSpace: cameraSpace, canSkip: canSkip)
        if let height = measured[key] { return height }
        let view = IntroNarrationView(line: shape, cameraSpace: cameraSpace, act: interactive ? { _ in } : nil,
                                      inset: inset, canSkip: canSkip)
            .frame(width: max(1, width))
        ruler.rootView = AnyView(view)
        let height = ceil(ruler.fittingSize.height)
        ruler.rootView = AnyView(EmptyView())
        if measured.count > 200 { measured.removeAll() }
        measured[key] = height
        return height
    }
}

// MARK: - The line

/// The line itself: 17 pt in the notch, 13 pt in the strip, with the spinner (FERB is doing what it says) or the tick
/// (it is confirmed) right after its last word, on whichever line that word lands.
struct TourHeadline: View {
    let text: String
    let working: Bool
    let done: Bool
    let strip: Bool

    var body: some View {
        let role: Ink = strip ? .strong : .title
        AfterLastLine(text: text, size: role.size, weight: strip ? .medium : .semibold, tracking: role.tracking,
                      gap: strip ? 6 : Space.s, reserve: working || done ? 22 : 0) {
            Text(text).ink(role).fixedSize(horizontal: false, vertical: true)
            if working {
                Spinner(size: strip ? 10 : 12, color: Tone.textDim).transition(.swap)
            } else if done {
                Tick(size: strip ? 11 : 13, color: Lamp.green).transition(.swap)
            }
        }
        .animation(Motion.quick, value: working)
        .animation(Motion.settle, value: done)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(text)
        .accessibilityValue(working ? "Working" : done ? "Done" : "")
    }
}

/// The tour's beats as a short track of dots in the notch's left ear (setup.track): behind you dim, where you are a
/// small ivory bar, ahead faint. No numbers, nothing to press; a dot names its beat on hover.
struct TrackDots: View {
    let track: IntroTrack

    var body: some View {
        HStack(spacing: 4) {
            ForEach(track.plan, id: \.self) { beat in
                Capsule()
                    .fill(beat == track.at ? Tone.text : (beat < track.at ? Tone.textFaint : Tone.fill3))
                    .frame(width: beat == track.at ? 12 : 4, height: 4)
                    .help(IntroCopy.beatName(beat))
            }
        }
        .animation(Motion.move, value: track.at)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Tour: \(IntroCopy.beatName(track.at))")
    }
}

/// The keys a control is taught with, as the keyboard shows them; lit in the owner's blue once FERB saw them used,
/// with the level FERB hears and "Listening" while the talk keys are held.
struct TourKeys: View {
    let keys: IntroKeys
    var voice: ListeningSignal? = nil

    var body: some View {
        HStack(spacing: Space.s) {
            HStack(spacing: Space.xs) {
                ForEach(Array(keys.caps.enumerated()), id: \.offset) { _, cap in
                    Text(cap).ink(.label)
                        .padding(.horizontal, Space.s)
                        .frame(minWidth: 30, minHeight: 26)
                        .background(keys.lit ? Lamp.blue : Tone.fill2, in: Radius.shape(Radius.chip))
                        .animation(Motion.quick, value: keys.lit)
                }
            }
            if let note = keys.note, !keys.listening { Text(note).ink(.note, .faint) }
            if keys.listening {
                Group {
                    if let voice { TourVoiceLevel(signal: voice) } else { TourVoiceBars(level: 0) }
                }
                .transition(.swap)
                Text("Listening").ink(.note, color: Lamp.amber).transition(.swap)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The owner's voice as FERB hears it while the talk keys are held: five amber bars that follow the level.
struct TourVoiceLevel: View {
    @ObservedObject var signal: ListeningSignal
    var body: some View { TourVoiceBars(level: min(1, max(0, signal.signal.now.level))) }
}

struct TourVoiceBars: View {
    let level: Double
    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<5, id: \.self) { index in
                let shape = [0.45, 0.8, 1, 0.7, 0.4][index]
                Capsule().fill(Lamp.amber).frame(width: 2.5, height: 4 + 12 * level * shape)
            }
        }
        .frame(height: 16)
        .animation(Motion.quick, value: level)
        .accessibilityHidden(true)
    }
}

// MARK: - The checklist

/// One interactive checklist (APP-613): each row clickable on its own, grouped as the line groups them, saying why it
/// is needed the moment the pointer is over it (the AppKit hover source: SwiftUI's hover never fires in FERB's
/// panels). Only a system-confirmed grant ticks a row (APP-510). When the screen leaves too little room, the rows
/// scroll inside the notch with their foot fading out, while the line and the choices stay (setup.overflow).
struct TourChecklistRows: View {
    let rows: [IntroChecklistItem]
    @Binding var hovered: String?
    let act: ((IntroAction) -> Void)?

    var body: some View {
        ViewThatFits(in: .vertical) {
            list
            ScrollView(showsIndicators: true) { list.padding(.bottom, Space.m) }
                .scrollBounceBehavior(.basedOnSize)
                .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.82),
                                             .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
        }
    }

    private var groups: [(name: String?, rows: [IntroChecklistItem])] {
        var order: [String?] = []
        var by: [String: [IntroChecklistItem]] = [:]
        for row in rows {
            let key = row.group ?? ""
            if by[key] == nil { order.append(row.group) }
            by[key, default: []].append(row)
        }
        return order.map { ($0, by[$0 ?? ""] ?? []) }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
                VStack(alignment: .leading, spacing: 0) {
                    if let name = group.name {
                        Overline(IntroNarrationView.shown(name)).padding(.leading, Space.s).padding(.bottom, Space.xs)
                    }
                    ForEach(group.rows) { row in
                        TourRow(row: row, hovered: hovered == row.id, act: act)
                            .ferbHover(pointing: act != nil && row.actionID != nil, label: "checklist row") { inside in
                                if inside { hovered = row.id } else if hovered == row.id { hovered = nil }
                            }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Under the list: why the row under the pointer (or the one FERB is on) is needed, or the hint. It is as tall as its
/// longest reason, so pointing at another row never moves anything.
struct TourChecklistNote: View {
    let rows: [IntroChecklistItem]
    let hovered: String?
    let hint: String

    private var current: String {
        let row = rows.first { $0.id == hovered }
            ?? rows.first { $0.active || $0.mark == .working || $0.mark == .asks }
        return row.map { IntroNarrationView.shown($0.detail) } ?? hint
    }

    var body: some View {
        let shown = current
        let all = rows.map { IntroNarrationView.shown($0.detail) } + [hint]
        VStack(alignment: .leading, spacing: Space.s) {
            Hairline()
            ZStack(alignment: .topLeading) {
                ForEach(Array(Set(all)).sorted(), id: \.self) { text in
                    Text(text).ink(.note, .dim).lineSpacing(1.5)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .opacity(text == shown ? 1 : 0)
                        .accessibilityHidden(text != shown)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 34, alignment: .topLeading)
            .accessibilityIdentifier("permission-description")
        }
    }
}

struct TourRow: View {
    let row: IntroChecklistItem
    let hovered: Bool
    let act: ((IntroAction) -> Void)?

    var body: some View {
        let mark = row.mark
        Button {
            if let id = row.actionID { act?(.choose(id)) }
        } label: {
            HStack(spacing: Space.s) {
                TourRowGlyph(mark: mark).frame(width: 14)
                Text(IntroNarrationView.shown(row.title)).ink(.strong, mark == .done ? .dim : .primary)
                    .lineLimit(1).truncationMode(.tail).layoutPriority(1)
                // HAND-424: the account beside the name, shortened in the middle; it shares the room with a long name
                // (both shorten) so profiles with one name stay apart, and is left out when the name already is it
                if !row.secondary.isEmpty, !row.title.contains(row.secondary) {
                    Text(row.secondary).ink(.caption, .faint)
                        .lineLimit(1).truncationMode(.middle).layoutPriority(1)
                        .help(row.secondary)
                }
                Spacer(minLength: Space.s)
                // always whole on one line: a long name or account shortens instead (a friend's 13 profiles, owner
                // 2026-11-09: the status wrapped and one was pushed out)
                Text(IntroNarrationView.shown(row.status ?? (row.complete ? "Allowed" : "Required")))
                    .ink(.caption, color: statusColour(mark))
                    .lineLimit(1).fixedSize().layoutPriority(2)
                    .contentTransition(.opacity)
            }
            .padding(.horizontal, Space.s)
            .frame(height: 30)
            .background(hovered ? Tone.fill2 : (mark == .working || mark == .asks ? Tone.fill0 : .clear),
                        in: Radius.shape(Radius.inner))
            .contentShape(Rectangle())
        }
        .buttonStyle(SinkOnly())
        .disabled(row.actionID == nil || act == nil)
        .animation(Motion.hover, value: hovered)
        .animation(Motion.quick, value: row)
        .accessibilityHint(IntroNarrationView.shown(row.detail))
    }

    private func statusColour(_ mark: IntroRowMark) -> Color {
        switch mark {
        case .done: return Lamp.green
        case .asks: return Lamp.amber
        case .failed: return Lamp.redSoft
        case .working: return Tone.textDim
        case .off: return Tone.textFaint
        }
    }
}

/// A row's mark: an empty ring, a spinner while FERB works on it, an amber dot while it waits for the owner, the
/// green tick once the system confirms it, a red cross when it can't be done from here.
struct TourRowGlyph: View {
    let mark: IntroRowMark

    var body: some View {
        ZStack {
            switch mark {
            case .off:
                Circle().strokeBorder(Tone.textFaint.opacity(0.7), lineWidth: 1.3).frame(width: 11, height: 11)
                    .transition(.swap)
            case .working: Spinner(size: 11, color: Lamp.amber).transition(.swap)
            case .asks: Circle().fill(Lamp.amber).frame(width: 7, height: 7).transition(.swap)
            case .done: Tick(size: 12, color: Lamp.green).transition(.swap)
            case .failed:
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Lamp.red)
                    .transition(.swap)
            }
        }
        .frame(width: 14, height: 14)
        .animation(Motion.settle, value: mark)
        .accessibilityHidden(true)
    }
}

// MARK: - The field and the choices

/// One field (an API key, a code, an address) with its OK; a problem with what was typed is said under it, in the
/// failure's colour, before FERB tries it. A secure field never shows what was typed.
struct TourFieldRow: View {
    let entry: IntroEntry
    let typed: Binding<String>
    let submit: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: Space.s) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Group {
                    if entry.secure { SecureField(IntroNarrationView.shown(entry.placeholder), text: typed) }
                    else { TextField(IntroNarrationView.shown(entry.placeholder), text: typed) }
                }
                .textFieldStyle(.plain)
                .font(.system(size: Ink.body.size))
                .foregroundStyle(Tone.text)
                .padding(.horizontal, Space.s)
                .frame(height: Metric.control)
                .background(FerbField.fill, in: Radius.shape(FerbField.corner))
                .overlay(Radius.shape(FerbField.corner)
                    .strokeBorder(Lamp.red.opacity(entry.problem == nil ? 0 : 0.8), lineWidth: 1.5))
                .onSubmit(submit)
                .onDisappear { typed.wrappedValue = "" }
                if let problem = entry.problem {
                    Text(IntroNarrationView.shown(problem)).ink(.caption, color: Lamp.redSoft)
                        .fixedSize(horizontal: false, vertical: true)
                        .transition(.arrive)
                }
            }
            Button("OK", action: submit)
                .buttonStyle(.ferb(.primary))
                .disabled(typed.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .animation(Motion.enter, value: entry.problem)
    }
}

/// The choices: the sign-in providers side by side, then the rest. Short ones share a row (falling back to one per row
/// when they don't fit); long equal ones (the suggestions, the profiles) stack, one per row.
struct TourChoices: View {
    let choices: [IntroChoice]
    let stacked: Bool
    let compact: Bool
    let act: (IntroAction) -> Void

    var body: some View {
        let providers = choices.filter { $0.provider != nil }
        let rest = choices.filter { $0.provider == nil }
        VStack(alignment: .leading, spacing: Space.s) {
            if !providers.isEmpty {
                HStack(spacing: Space.s) {
                    ForEach(providers, id: \.id) { choice in
                        TourProviderButton(choice: choice) { act(.choose(choice.id)) }
                    }
                }
            }
            if stacked {
                ForEach(rest, id: \.id) { TourChoiceButton(choice: $0, wide: true, compact: false, act: act) }
            } else if !rest.isEmpty {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Space.s) {
                        ForEach(rest, id: \.id) { TourChoiceButton(choice: $0, wide: false, compact: compact, act: act) }
                    }
                    VStack(alignment: .leading, spacing: Space.s) {
                        ForEach(rest, id: \.id) { TourChoiceButton(choice: $0, wide: false, compact: compact, act: act) }
                    }
                }
            }
        }
        .padding(.top, compact ? Space.xxs : 0)
    }
}

struct TourChoiceButton: View {
    let choice: IntroChoice
    let wide: Bool
    let compact: Bool
    let act: (IntroAction) -> Void

    private var rank: ButtonRank {
        switch choice.rank {
        case .primary: return .primary
        case .regular: return .regular
        case .quiet: return .quiet
        case .destructive: return .destructive
        }
    }

    var body: some View {
        let title = IntroNarrationView.shown(choice.title)
        switch choice.phase {
        case .working(let words):
            ActionButton(title, phase: .working(IntroNarrationView.shown(words)), rank: rank, compact: compact)
                .fixedSize()
        case .done(let words):
            ActionButton(title, phase: .done(IntroNarrationView.shown(words)), rank: rank, compact: compact) {
                act(.choose(choice.id))
            }
            .fixedSize()
        case .idle:
            Button { act(.choose(choice.id)) } label: {
                HStack(spacing: 5) {
                    Text(title).lineLimit(wide ? 3 : 1).multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: wide)
                    if wide { Spacer(minLength: 0) }
                    if choice.leaves {
                        Image(systemName: "arrow.up.right").font(.system(size: 9, weight: .bold)).opacity(0.7)
                            .accessibilityHidden(true)
                    }
                }
                .padding(.vertical, wide ? Space.s : 0)
                .frame(minHeight: wide ? 34 : nil)
            }
            .buttonStyle(.ferb(rank, compact: compact, wide: wide))
            .fixedSize(horizontal: !wide, vertical: false)
        }
    }
}

/// Continue with Google or Apple (APP-1140): the provider's own mark before the words, as other apps have it, on the
/// one surface with two solid buttons side by side. Pressed, it says what happens next ("Opening your browser").
struct TourProviderButton: View {
    let choice: IntroChoice
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.s) {
                switch choice.phase {
                case .working(let words):
                    Text(IntroNarrationView.shown(words))
                    Spinner(size: 10, color: Tone.ink0)
                default:
                    Group {
                        switch choice.provider {
                        case .apple?:
                            Image(systemName: "apple.logo").resizable().scaledToFit().foregroundStyle(Tone.ink0)
                        default:
                            GoogleG(size: 14)
                        }
                    }
                    .frame(width: 14, height: 14)
                    .accessibilityHidden(true)
                    Text(IntroNarrationView.shown(choice.title))
                }
            }
            .frame(maxWidth: .infinity, minHeight: 34)
            .animation(Motion.quick, value: choice.phase)
        }
        .buttonStyle(.ferb(.primary, wide: true))
        .allowsHitTesting({ if case .working = choice.phase { return false }; return true }())
    }
}

// MARK: - Layout

/// Marks the one part of a tour column that may give up room (the checklist's rows).
struct TourFlexible: LayoutValueKey { static let defaultValue = false }
/// The gap before a part, when it isn't the column's own.
struct TourSpaceBefore: LayoutValueKey { static let defaultValue: CGFloat? = nil }

/// The tour's column: every part at its own height, top to bottom, except that when the room given is shorter than
/// all of it, the flexible part (the checklist's rows) gives up the difference and scrolls, so the line, the
/// description and the choices always stay in view (setup.overflow). With room enough it is a plain stack.
struct TourColumn: Layout {
    var spacing: CGFloat
    /// The fewest points the flexible part keeps.
    var floor: CGFloat = 90

    private func plan(_ proposal: ProposedViewSize, _ subviews: Subviews) -> (width: CGFloat, heights: [CGFloat], gaps: [CGFloat]) {
        let width = proposal.width ?? subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        var heights = subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)).height }
        let gaps = subviews.indices.map { $0 == 0 ? 0 : (subviews[$0][TourSpaceBefore.self] ?? spacing) }
        let total = heights.reduce(0, +) + gaps.reduce(0, +)
        if let room = proposal.height, room < total, let flexible = subviews.firstIndex(where: { $0[TourFlexible.self] }) {
            let natural = heights[flexible]
            heights[flexible] = max(min(natural, floor), natural - (total - room))
        }
        return (width, heights, gaps)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let plan = plan(proposal, subviews)
        return CGSize(width: plan.width, height: plan.heights.reduce(0, +) + plan.gaps.reduce(0, +))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let plan = plan(ProposedViewSize(width: bounds.width, height: proposal.height), subviews)
        var y = bounds.minY
        for index in subviews.indices {
            y += plan.gaps[index]
            subviews[index].place(at: CGPoint(x: bounds.minX, y: y), anchor: .topLeading,
                                  proposal: ProposedViewSize(width: bounds.width, height: plan.heights[index]))
            y += plan.heights[index]
        }
    }
}

/// The line with its mark (the spinner or the tick) right after the last word, on whichever line that word lands. The
/// words are laid out by SwiftUI; TextKit only finds where the last line ends, with the same font and tracking.
struct AfterLastLine: Layout {
    var text: String
    var size: CGFloat
    var weight: NSFont.Weight
    var tracking: CGFloat
    var gap: CGFloat = Space.s
    /// Room kept at the end of every line for the mark.
    var reserve: CGFloat = 22

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let words = subviews.first else { return .zero }
        let width = proposal.width ?? 10_000
        let measured = words.sizeThatFits(ProposedViewSize(width: max(0, width - reserve), height: nil))
        return CGSize(width: proposal.width ?? (measured.width + reserve), height: measured.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let words = subviews.first else { return }
        let textWidth = max(0, bounds.width - reserve)
        let measured = words.sizeThatFits(ProposedViewSize(width: textWidth, height: nil))
        words.place(at: bounds.origin, proposal: ProposedViewSize(width: textWidth, height: measured.height))
        guard subviews.count > 1 else { return }
        let mark = subviews[1]
        let markSize = mark.sizeThatFits(.unspecified)
        let (endX, lineHeight) = lastLineEnd(width: textWidth)
        let x = min(bounds.minX + endX + gap, bounds.maxX - markSize.width)
        let y = bounds.minY + measured.height - lineHeight / 2
        mark.place(at: CGPoint(x: x, y: y), anchor: .leading, proposal: .unspecified)
    }

    private func lastLineEnd(width: CGFloat) -> (CGFloat, CGFloat) {
        let font = NSFont.systemFont(ofSize: size, weight: weight)
        let storage = NSTextStorage(string: text, attributes: [.font: font, .kern: tracking])
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        layout.ensureLayout(for: container)
        var last = CGRect.zero
        layout.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: layout.numberOfGlyphs)) { _, used, _, _, _ in
            last = used
        }
        return (last.maxX, last.height > 0 ? last.height : size * 1.2)
    }
}
