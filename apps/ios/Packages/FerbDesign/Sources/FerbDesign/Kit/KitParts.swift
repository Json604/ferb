import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// The redesign's phone parts (kb APP-1161, T-1369), carried from ~/Desktop/ferb-ui-redesign: FerbKit's Phone.swift and
// the phone pieces of Controls.swift and Progress.swift, and the parts its phone exhibits share (Kit+Phone.swift,
// Kit+RPhone.swift, Kit+RPhoneGaps.swift: VerbPill, StatusCapsule, PhoneLiveLine, PhoneTrack, ShelfCard, ...). Built
// only from Tokens.swift. Every one draws still in a picture (`stillMotion()`, Reduce Motion), as the app's other
// moving pieces do (MotionClock).

// MARK: Spinner, tick, dots

/// Progress.swift `Spinner`: FERB's one spinner, 70 % of a circle with round ends, one turn in 0.9 s (PHN-851). With
/// Reduce Motion it is a still dot (APP-718); in a picture it stands at the still moment.
public struct Spin: View {
    var size: CGFloat
    var color: Color
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.stillMotion) private var still

    public init(size: CGFloat = 12, color: Color = PhoneTone.onFerbDim) {
        self.size = size
        self.color = color
    }

    public var body: some View {
        if reduce && still == nil {
            Circle().fill(color.opacity(0.8)).frame(width: size * 0.45, height: size * 0.45).frame(width: size, height: size)
                .accessibilityLabel(Text("Working"))
        } else {
            MotionClock { t in
                Circle()
                    .trim(from: 0, to: KitMotion.spinnerArc)
                    .stroke(color, style: StrokeStyle(lineWidth: max(1.4, size * 0.14), lineCap: .round))
                    .rotationEffect(.degrees(t.truncatingRemainder(dividingBy: KitMotion.spinnerTurn) / KitMotion.spinnerTurn * 360))
                    .padding(max(0.7, size * 0.07))
            }
            .frame(width: size, height: size)
            .accessibilityLabel(Text("Working"))
        }
    }
}

private struct TickShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + rect.width * 0.14, y: rect.minY + rect.height * 0.54))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.40, y: rect.minY + rect.height * 0.80))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.88, y: rect.minY + rect.height * 0.22))
        return path
    }
}

/// Progress.swift `Tick`: a tick that is drawn, not shown: the stroke runs from its start to its end as the thing
/// completes. Whole at once with Reduce Motion and in a picture.
public struct Tick: View {
    var size: CGFloat
    var color: Color
    @State private var drawn = false
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.stillMotion) private var still

    public init(size: CGFloat = 12, color: Color = .white) {
        self.size = size
        self.color = color
    }

    public var body: some View {
        TickShape()
            .trim(from: 0, to: drawn || reduce || still != nil ? 1 : 0)
            .stroke(color, style: StrokeStyle(lineWidth: max(1.5, size * 0.15), lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
            .onAppear { withAnimation(FerbMotion.enter.animation.delay(0.04)) { drawn = true } }
            .accessibilityLabel(Text("Done"))
    }
}

/// Progress.swift `TypingDots` in FERB's bubble (Kit+RPhone.swift `PhoneTyping`): three dots where FERB's reply will be,
/// the moment a message is sent. The only thing shown while FERB works out a reply (APP-1156).
public struct PhoneTyping: View {
    @Environment(\.ferbSurface) private var surface
    public init() {}
    public var body: some View {
        MotionClock { t in
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { index in
                    let wave = 0.5 + 0.5 * sin((t * 1000 / 1100 - Double(index) * 0.16) * 2 * .pi)
                    Circle().fill(PhoneTone.onFerbDim)
                        .frame(width: 5, height: 5)
                        .opacity(0.35 + 0.65 * wave)
                        .offset(y: -1.5 * wave)
                }
            }
            .frame(height: 12)
        }
        .padding(.horizontal, 16).frame(height: 42)
        .background(surface, in: UnevenRoundedRectangle(topLeadingRadius: PhoneRadius.inner, bottomLeadingRadius: PhoneRadius.tail,
                                                        bottomTrailingRadius: PhoneRadius.inner, topTrailingRadius: PhoneRadius.inner, style: .continuous))
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("FERB is replying"))
    }
}

// MARK: Progress without a clock

/// Kit+RPhone.swift `PhoneLiveLine`: what FERB is doing right now, in code's words, with the spinner after them. New
/// words rise in; it moves only when the work does (APP-1145, APP-1156).
public struct PhoneLiveLine: View {
    var words: String
    var working: Bool
    var color: Color
    var lines: Int?

    public init(_ words: String, working: Bool = true, color: Color = PhoneTone.onFerbDim, lines: Int? = 1) {
        self.words = words
        self.working = working
        self.color = color
        self.lines = lines
    }

    public var body: some View {
        HStack(spacing: 8) {
            // the band sweeps across the words while the work runs (Shimmer)
            ShimmerText(words, .note, color: color, lines: lines, live: working)
                .id(words)
                .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 6)), removal: .opacity.combined(with: .offset(y: -6))))
            // no spinner after the words: the sweep shows they're live (the owner, 2026-12-04, APP-1186)
        }
        .animation(FerbMotion.enter.animation, value: words)
        .accessibilityElement(children: .combine)
    }
}

/// Kit+RPhone.swift `PhoneTrack`: a step track at the phone's size: done steps in the ink, the running one amber, the
/// rest faint.
public struct PhoneTrack: View {
    var step: Int
    var of: Int
    var ink: Color
    var running: Color
    var faint: Color

    /// `step` is the running step (1-based); `step - 1` are done.
    public init(step: Int, of: Int, ink: Color = .white, running: Color = PhoneTone.amber, faint: Color = .white.opacity(0.2)) {
        self.step = step
        self.of = of
        self.ink = ink
        self.running = running
        self.faint = faint
    }

    public var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<max(of, 0), id: \.self) { index in
                Capsule().fill(index < step - 1 ? ink.opacity(0.8) : (index == step - 1 ? running : faint)).frame(height: 4)
            }
        }
        .animation(KitMotion.progress, value: step)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Step \(step) of \(of)"))
    }
}

/// Phone.swift `PhoneSkeleton`: a placeholder in the shape of what is coming, on the sky or on paper.
public struct PhoneSkeleton: View {
    var width: CGFloat?
    var height: CGFloat
    var onPaper: Bool
    @State private var low = false
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.stillMotion) private var still

    public init(width: CGFloat? = nil, height: CGFloat = 14, onPaper: Bool = false) {
        self.width = width
        self.height = height
        self.onPaper = onPaper
    }

    public var body: some View {
        PhoneRadius.shape(min(height / 2, PhoneRadius.inner)).fill(onPaper ? PhoneTone.paperFill : Color.white.opacity(0.2))
            .frame(width: width, height: height)
            .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
            .opacity(low && !reduce && still == nil ? 0.5 : 1)
            .animation(.easeInOut(duration: KitMotion.skeletonSeconds).repeatForever(autoreverses: true), value: low)
            .onAppear { if still == nil { low = true } }
            .accessibilityHidden(true)
    }
}

// MARK: Buttons

/// Phone.swift `PillLook`: `red` stops or deletes on white paper (red words on a pale red wash, never a solid red block);
/// `redOnFerb` is the same on FERB's dark surface; `onColour` is the second button on a tinted card.
public enum PillLook: Sendable { case black, white, grey, plain, red, redOnFerb, onColour }

/// Phone.swift `PhonePill`: the phone's button. It sinks under the finger (PHN-623), and while its work is under way it
/// says so in its own words with the spinner after them: it never just goes dead.
public struct PhonePill: View {
    let title: String
    var symbol: String?
    var look: PillLook
    var phase: ActionPhase
    var height: CGFloat
    var fill: Bool
    var action: (() -> Void)?

    public init(_ title: String, symbol: String? = nil, look: PillLook = .black, phase: ActionPhase = .idle,
                height: CGFloat = PhoneMetric.pill, fill: Bool = true, action: (() -> Void)? = nil) {
        self.title = title
        self.symbol = symbol
        self.look = look
        self.phase = phase
        self.height = height
        self.fill = fill
        self.action = action
    }

    var ink: Color {
        switch look {
        case .black, .onColour: return .white
        case .white, .grey, .plain: return .black
        case .red: return PhoneTone.red
        case .redOnFerb: return PhoneTone.redOnFerb
        }
    }

    var ground: Color {
        switch look {
        case .black: return .black
        case .white: return .white
        case .grey: return PhoneTone.paperFill
        case .plain: return .clear
        case .red: return PhoneTone.red.opacity(0.10)
        case .redOnFerb: return Lamp.red.opacity(0.20)
        case .onColour: return .white.opacity(0.14)
        }
    }

    public var body: some View {
        ZStack {
            switch phase {
            case .idle:
                HStack(spacing: 8) {
                    if let symbol { Image(systemName: symbol).font(.system(size: 15, weight: .semibold)) }
                    Text(title)
                }
                .transition(.opacity)
            case .working(let words):
                HStack(spacing: 8) { Text(words); Spin(size: 14, color: ink) }.transition(.opacity)
            case .done(let words):
                HStack(spacing: 7) { Tick(size: 14, color: ink); Text(words) }.transition(.opacity)
            case .failed(let words):
                Text(words).transition(.opacity)
            }
        }
        .font(.system(size: height < PhoneMetric.hitTarget ? 14 : 16, weight: .semibold))   // the lab's: under 44 high, 14
        .foregroundStyle(ink)
        .lineLimit(1)
        .fixedSize(horizontal: !fill, vertical: false)
        .padding(.horizontal, 20)
        .frame(maxWidth: fill ? .infinity : nil, minHeight: height)
        .background(ground, in: Capsule())
        .animation(KitMotion.quick, value: phase)
        .contentShape(Capsule())
        .pressable(phase == .idle || isFailed ? action : nil)
        .accessibilityElement(children: .combine)
    }

    private var isFailed: Bool { if case .failed = phase { return true } else { return false } }
}

/// Kit+RPhone.swift `VerbLook`.
public enum VerbLook: Sendable {
    /// White on FERB's dark: the thing's main verb.
    case main
    /// FERB's quiet grey on its dark: a second verb.
    case quiet
    /// Black on white paper: the main verb on a sheet.
    case black
    /// A light wash with white ink: the second answer on a tinted card.
    case wash
    /// Light grey on white: a second verb on a sheet.
    case grey
}

/// Kit+RPhone.swift `VerbPill`: the phone's verb, a capsule 44 points tall that sinks under the finger and, while its
/// work is under way, says so in its own words with the spinner after them.
public struct VerbPill: View {
    let title: String
    var symbol: String?
    var look: VerbLook
    var phase: ActionPhase
    var grows: Bool
    var action: (() -> Void)?

    public init(_ title: String, symbol: String? = nil, look: VerbLook = .quiet, phase: ActionPhase = .idle, grows: Bool = false,
                action: (() -> Void)? = nil) {
        self.title = title
        self.symbol = symbol
        self.look = look
        self.phase = phase
        self.grows = grows
        self.action = action
    }

    private var ink: Color {
        switch look {
        case .black, .quiet, .wash: return .white
        case .main, .grey: return .black
        }
    }

    private var ground: Color {
        switch look {
        case .main: return .white
        case .quiet: return PhoneTone.ferbFill
        case .black: return .black
        case .wash: return .white.opacity(0.14)
        case .grey: return PhoneTone.paperFill
        }
    }

    public var body: some View {
        ZStack {
            switch phase {
            case .idle:
                HStack(spacing: 6) {
                    if let symbol { Image(systemName: symbol).font(.system(size: 14, weight: .semibold)) }
                    Text(title)
                }
                .transition(.opacity)
            case .working(let words):
                HStack(spacing: 8) { Text(words); Spin(size: 13, color: ink) }.transition(.opacity)
            case .done(let words):
                HStack(spacing: 6) { Tick(size: 13, color: ink); Text(words) }.transition(.opacity)
            case .failed(let words):
                Text(words).transition(.opacity)
            }
        }
        .font(PhoneInk.label.font)
        .foregroundStyle(ink)
        .lineLimit(1)
        .padding(.horizontal, 18)
        .frame(maxWidth: grows ? .infinity : nil, minHeight: PhoneMetric.verb)
        .background(ground, in: Capsule())
        .fixedSize(horizontal: !grows, vertical: false)
        .animation(KitMotion.quick, value: phase)
        .contentShape(Capsule())
        .pressable(phase == .idle ? action : nil)
        .accessibilityElement(children: .combine)
    }
}

/// Kit+RPhone.swift `StopButton`: Stop, as a round button: a square in FERB's quiet grey, 44 points.
public struct StopButton: View {
    var label: String
    var action: (() -> Void)?
    public init(label: String = "Stop", action: (() -> Void)? = nil) { self.label = label; self.action = action }
    public var body: some View {
        Image(systemName: "stop.fill").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
            .frame(width: PhoneMetric.hitTarget, height: PhoneMetric.hitTarget).background(PhoneTone.ferbFill, in: Circle())
            .pressable(action, label: label)
    }
}

// MARK: Status words

/// What a status says by its mark (Phone.swift `StatusMark`).
public enum StatusMark: Sendable { case working, info, attention, done }

/// Phone.swift `PhoneStatus`: a status in the phone's chat: small words on a compact dark capsule, never white and never
/// the size of what is said (PHN-660), with the mark of its kind.
public struct StatusChip: View {
    let words: String
    var mark: StatusMark
    var amber: Bool
    @Environment(\.ferbSurface) private var surface

    public init(_ words: String, mark: StatusMark = .info, amber: Bool = false) {
        self.words = words
        self.mark = mark
        self.amber = amber
    }

    public var body: some View {
        HStack(spacing: 7) {
            Text(words).phone(.status, mark == .attention || amber ? PhoneTone.amber : PhoneTone.onFerbDim)
                .fixedSize(horizontal: false, vertical: true)
            switch mark {
            case .working: Spin(size: 11, color: PhoneTone.onFerbDim)
            case .attention: LampDot(color: PhoneTone.amber, size: 6)
            case .done: Tick(size: 11, color: Lamp.green)
            case .info: EmptyView()
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(surface, in: Capsule())
        .accessibilityElement(children: .combine)
    }
}

/// Kit+RPhone.swift `StatusCapsule`: small words on FERB's dark capsule, with at most one thing to do about them (PHN-660's
/// size and place).
public struct StatusCapsule: View {
    let words: String
    var lead: String?
    var action: String?
    var actionSymbol: String?
    var tone: Color
    var onAction: (() -> Void)?
    @Environment(\.ferbSurface) private var surface

    public init(_ words: String, lead: String? = nil, action: String? = nil, actionSymbol: String? = nil, tone: Color = PhoneTone.onFerbDim,
                onAction: (() -> Void)? = nil) {
        self.words = words
        self.lead = lead
        self.action = action
        self.actionSymbol = actionSymbol
        self.tone = tone
        self.onAction = onAction
    }

    public var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Group {
                if let lead {
                    Text(lead).foregroundColor(PhoneTone.onFerbDim) + Text(words).foregroundColor(.white)
                } else {
                    Text(words).foregroundColor(tone)
                }
            }
            .font(PhoneInk.status.font)
            .fixedSize(horizontal: false, vertical: true)
            if let action {
                HStack(spacing: 4) {
                    if let actionSymbol { Image(systemName: actionSymbol).font(.system(size: 13, weight: .semibold)) }
                    Text(action).font(PhoneInk.label.font)
                }
                .foregroundStyle(.white)
                .pressable(onAction)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(surface, in: PhoneRadius.shape(17))
    }
}

// MARK: Surfaces

/// Phone.swift `FerbCard`: what FERB shows, on FERB's dark surface (PHN-734). When it asks, the whole card takes a deep
/// amber tint; failed, a deep red; paused or updated, a faint cool blue with its words dimmed. The words stay white.
/// Docked (on the composer as one surface with it), its foot is square.
public struct FerbCard<Content: View>: View {
    var tint: CardTint
    var padding: CGFloat
    var docked: Bool
    var content: Content
    @Environment(\.ferbSurface) private var surface

    public init(_ tint: CardTint = .none, padding: CGFloat = 16, docked: Bool = false, @ViewBuilder content: () -> Content) {
        self.tint = tint
        self.padding = padding
        self.docked = docked
        self.content = content()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) { content }
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                let foot: CGFloat = docked ? 0 : PhoneRadius.card
                let shape = UnevenRoundedRectangle(topLeadingRadius: PhoneRadius.card, bottomLeadingRadius: foot,
                                                   bottomTrailingRadius: foot, topTrailingRadius: PhoneRadius.card, style: .continuous)
                ZStack {
                    shape.fill(surface)
                    if tint != .none { shape.fill(tint.phoneWash) }
                }
            }
            .animation(FerbMotion.enter.animation, value: tint)
            .environment(\.onFerb, true)
    }
}

/// Kit+RPhone.swift `ShelfCard`: FERB's dark card holding rows, with a hairline between each two (rows are given as an
/// array: no underscored API in a shipped app).
public struct ShelfCard<Row: View>: View {
    let count: Int
    let row: (Int) -> Row
    @Environment(\.ferbSurface) private var surface

    public init(count: Int, @ViewBuilder row: @escaping (Int) -> Row) {
        self.count = count
        self.row = row
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(0..<count, id: \.self) { i in
                if i > 0 { Rectangle().fill(PhoneTone.ferbLine).frame(height: 1).padding(.vertical, 4) }
                row(i)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(surface, in: PhoneRadius.shape(PhoneRadius.card))
        .environment(\.onFerb, true)
    }
}

/// Kit+RPhone.swift `ShelfLabel`: a shelf's name on the sky, with a count when it helps.
public struct ShelfLabel: View {
    let text: String
    var trailing: String?
    @Environment(\.skyInk) private var ink

    public init(_ text: String, trailing: String? = nil) {
        self.text = text
        self.trailing = trailing
    }

    public var body: some View {
        HStack {
            Text(text).phone(.label, ink.low.opacity(ink.low == .black ? 0.62 : 0.72)).accessibilityAddTraits(.isHeader)
            Spacer()
            if let trailing { Text(trailing).phone(.label, ink.low.opacity(ink.low == .black ? 0.62 : 0.72)) }
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 2)
    }
}

/// Kit+RPhoneGaps.swift `SkyNote`: words straight on the sky, in the sky's own ink, for a page's empty and offline moments.
public struct SkyNote: View {
    let words: String
    @Environment(\.skyInk) private var ink
    public init(_ words: String) { self.words = words }
    public var body: some View {
        Text(words).phone(.body, ink.low.opacity(ink.low == .black ? 0.62 : 0.72)).multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 24)
            .frame(maxWidth: .infinity)
    }
}

/// Kit+RPhoneGaps.swift `ChatShape`: a bubble's shape while the chat comes from the Mac: yours white, FERB's dark.
public struct ChatShape: View {
    let owner: Bool
    let width: CGFloat
    let height: CGFloat
    @Environment(\.ferbSurface) private var surface
    public init(owner: Bool, width: CGFloat, height: CGFloat) { self.owner = owner; self.width = width; self.height = height }
    public var body: some View {
        PhoneRadius.shape(PhoneRadius.inner)
            .fill(owner ? Color.white.opacity(0.55) : surface.opacity(0.75))
            .frame(width: width, height: height)
            .frame(maxWidth: .infinity, alignment: owner ? .trailing : .leading)
            .accessibilityHidden(true)
    }
}

/// Kit+RPhone.swift `ExactBox`: the exact thing a question approves, in its box (GATE-513): fixed-width words on a
/// darker wash.
public struct ExactBox: View {
    let words: String
    public init(_ words: String) { self.words = words }
    public var body: some View {
        Text(words)
            .font(.system(size: 13, weight: .regular, design: .monospaced))
            .foregroundStyle(.white)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 12).padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.black.opacity(0.32), in: PhoneRadius.shape(PhoneRadius.chip))
            .textSelection(.enabled)
    }
}

// MARK: The one toast

/// The toast's kind (Kit+Phone.swift `ToastKind`): nothing for a plain note, a green tick for done, a red dot and
/// red-soft words for couldn't, the amber lamp for an alert from the Mac (with how many wait).
public enum ToastKind: Equatable, Sendable { case info, done, failed, alert(Int) }

/// Kit+Phone.swift `PhoneToast`: the phone's one toast. FERB's own notes and the Mac's alerts share it; it rises above
/// the composer where the thumb is, says one thing with a mark for its kind, may carry one action, and leaves by itself
/// or by its ×. Never saved into the chat (APP-1105).
public struct PhoneToast: View {
    let words: String
    var kind: ToastKind
    var action: String?
    var onAction: (() -> Void)?
    var countLabel: String?
    var onCount: (() -> Void)?
    var dismissLabel: String
    var onDismiss: (() -> Void)?
    var lines: Int?
    @Environment(\.ferbSurface) private var surface

    public init(_ words: String, kind: ToastKind = .info, action: String? = nil, onAction: (() -> Void)? = nil,
                countLabel: String? = nil, onCount: (() -> Void)? = nil, dismissLabel: String = "Dismiss",
                onDismiss: (() -> Void)? = nil, lines: Int? = nil) {
        self.words = words
        self.kind = kind
        self.action = action
        self.onAction = onAction
        self.countLabel = countLabel
        self.onCount = onCount
        self.dismissLabel = dismissLabel
        self.onDismiss = onDismiss
        self.lines = lines
    }

    /// A long line with an action stacks: the words get the full width and the action sits under them.
    private var stacked: Bool { action != nil && words.count > 40 }

    public var body: some View {
        HStack(alignment: stacked ? .top : .center, spacing: 12) {
            lead.padding(.top, stacked ? 6 : 0)
            VStack(alignment: .leading, spacing: 10) {
                // white words whatever the kind: the mark says it (phonechat.toasts)
                Text(words).phone(.note, .white)
                    .lineLimit(lines)
                    .fixedSize(horizontal: false, vertical: true)
                if stacked, let action { actionPill(action) }
            }
            .padding(.vertical, stacked ? 8 : 0)
            Spacer(minLength: 4)
            if let countLabel {
                Text(countLabel).phone(.caption, .white).monospacedDigit()
                    .padding(.horizontal, 10).frame(minHeight: 28).background(PhoneTone.ferbFill, in: Capsule())
                    .pressable(onCount)
                    .accessibilityIdentifier("alert-count")
            }
            if !stacked, let action { actionPill(action) }
            Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundStyle(PhoneTone.onFerbDim)
                .frame(width: 36, height: PhoneMetric.hitTarget).contentShape(Rectangle())
                .pressable(onDismiss, label: dismissLabel)
        }
        .padding(.leading, 16)
        .padding(.trailing, 4)
        .padding(.vertical, 6)
        .frame(minHeight: PhoneMetric.composer)
        .background(surface, in: PhoneRadius.shape(PhoneRadius.inner))
        .shadow(color: .black.opacity(0.3), radius: 16, y: 6)
    }

    private func actionPill(_ action: String) -> some View {
        Text(action).phone(.label, .black)
            .padding(.horizontal, 14).frame(minHeight: 36).background(.white, in: Capsule())
            .fixedSize()
            .pressable(onAction)
    }

    @ViewBuilder private var lead: some View {
        switch kind {
        case .info: EmptyView()
        case .done: Tick(size: 15, color: Lamp.green)
        case .failed: Circle().fill(Lamp.red).frame(width: 7, height: 7)
        case .alert: LampDot(color: PhoneTone.amber, size: 8)
        }
    }
}

// MARK: Live pictures

/// Progress.swift `PreviewCircle` at the phone's size (APP-900, APP-403): a task's round live picture with its amber
/// outline and small amber dot; before the first frame a black disc with a small spinner. No revolving line.
public struct LiveCircle: View {
    #if canImport(UIKit)
    var picture: UIImage?
    #endif
    var waiting: Bool
    var size: CGFloat

    #if canImport(UIKit)
    public init(picture: UIImage?, waiting: Bool = true, size: CGFloat = PhoneMetric.previewCircle) {
        self.picture = picture
        self.waiting = waiting
        self.size = size
    }
    #endif

    /// A circle with no picture (the lab's stand-in page, the pictures and goldens).
    public init(stand size: CGFloat = PhoneMetric.previewCircle) {
        #if canImport(UIKit)
        self.picture = nil
        #endif
        self.waiting = false
        self.size = size
    }

    public var body: some View {
        ZStack {
            Circle().fill(.black)
            #if canImport(UIKit)
            if let picture {
                Image(uiImage: picture).resizable().scaledToFill().frame(width: size, height: size).clipShape(Circle())
            } else if waiting {
                Spin(size: size * 0.4, color: PhoneTone.onFerbDim)
            } else {
                MiniPage().frame(width: size, height: size).clipShape(Circle())
            }
            #else
            MiniPage().frame(width: size, height: size).clipShape(Circle())
            #endif
        }
        .frame(width: size, height: size)
        .overlay(Circle().strokeBorder(Lamp.amber, lineWidth: 1.5))
        .overlay(alignment: .bottomTrailing) {
            Circle().fill(Lamp.amber).frame(width: 6, height: 6)
                .overlay(Circle().stroke(.black, lineWidth: 1.5))
        }
    }
}

/// Progress.swift `MiniPage`: a stand-in page for a live picture, something that reads as a web page at 30 points.
public struct MiniPage: View {
    var tint: Color
    public init(tint: Color = Color(hex: 0x3D9BFF)) { self.tint = tint }
    public var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Rectangle().fill(tint).frame(height: 6)
            Rectangle().fill(.black.opacity(0.5)).frame(width: 12, height: 2)
            Rectangle().fill(.black.opacity(0.25)).frame(width: 16, height: 2)
            Rectangle().fill(.black.opacity(0.25)).frame(width: 10, height: 2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 5)
        .padding(.top, 4)
        .background(Color(hex: 0xF4F4F6))
    }
}

public extension View {
    /// FERB's dark surface for the sky behind it (black, lifted over a dark sky), behind something that is not a card.
    func ferbBackground(radius: CGFloat) -> some View { modifier(OnFerbSurface(radius: radius)) }
}
