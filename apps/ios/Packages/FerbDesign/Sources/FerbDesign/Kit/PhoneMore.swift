import SwiftUI

// The redesign's phone pages' own pieces (kb APP-1192, T-1373), carried from ~/Desktop/ferb-ui-redesign
// Sources/ExhibitsPhoneMore/Kit+PhoneMore.swift as the lab draws them: rows on white with hairlines inset to the words,
// the step track on white whose working piece breathes, the calm loader on white, a problem said where it happened,
// and the filled folder. Every one draws still in a picture (`stillMotion()`) and with Reduce Motion.

/// Kit+PhoneMore.swift `PaperList`: rows on a white card, a hairline between each two, inset to where the words start.
public struct PaperList<Content: View>: View {
    var inset: CGFloat
    var content: Content

    public init(inset: CGFloat = 40, @ViewBuilder content: () -> Content) {
        self.inset = inset
        self.content = content()
    }

    public var body: some View {
        _VariadicView.Tree(PaperRoot(inset: inset)) { content }
            .padding(.horizontal, 16)
            .padding(.vertical, 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(PhoneTone.paper, in: PhoneRadius.shape(PhoneRadius.card))
    }

    private struct PaperRoot: _VariadicView_MultiViewRoot {
        let inset: CGFloat
        func body(children: _VariadicView.Children) -> some View {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(children.enumerated()), id: \.element.id) { index, child in
                    if index > 0 { PaperHairline().padding(.leading, inset) }
                    child
                }
            }
        }
    }
}

/// Kit+PhoneMore.swift `PaperLine`: a line between rows on white.
public struct PaperHairline: View {
    public init() {}
    public var body: some View { Rectangle().fill(PhoneTone.paperLine).frame(height: 1) }
}

/// Kit+PhoneMore.swift `PaperStepTrack`: the count as a shape, on white: one piece per step. Done pieces are black, the
/// working one amber and breathing (0.45 ↔ 1; still with Reduce Motion, and at 0.45 in a picture as the lab's), a failed one red, the rest wait
/// in grey.
public struct PaperStepTrack: View {
    var states: [StepState]
    var onFerb: Bool
    @State private var low = false
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.stillMotion) private var still

    public init(states: [StepState], onFerb: Bool = false) {
        self.states = states
        self.onFerb = onFerb
    }

    /// The track of a task `done` steps into `total`: the done ones, the one under way, the rest waiting; when it
    /// stopped, the rest skipped.
    public static func states(done: Int, total: Int, stopped: Bool = false) -> [StepState] {
        (0..<max(total, 0)).map { i in i < done ? .done : (i == done && !stopped ? .running : (stopped ? .skipped : .waiting)) }
    }

    public var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(states.enumerated()), id: \.offset) { _, state in
                Capsule().fill(color(state)).frame(height: 4)
                    .opacity(state == .running && (low || still != nil) && !reduce ? 0.45 : 1)
            }
        }
        .animation(KitMotion.progress, value: states)
        .animation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true), value: low)
        .onAppear { if still == nil { low = true } }
        .accessibilityHidden(true)
    }

    private func color(_ state: StepState) -> Color {
        switch state {
        case .done: return onFerb ? .white.opacity(0.85) : PhoneTone.onPaper
        case .running, .asks: return PhoneTone.amber
        case .failed: return PhoneTone.red
        case .waiting, .skipped: return onFerb ? .white.opacity(0.18) : Color(hex: 0xE0E0E0)
        }
    }
}

/// Kit+PhoneMore.swift `PaperLoader`: calm words with the spinner after them, on white.
public struct PaperLoader: View {
    let words: String
    public init(_ words: String) { self.words = words }
    public var body: some View {
        HStack(spacing: 8) {
            Text(words).phone(.note, PhoneTone.onPaperDim)
            Spin(size: 13, color: PhoneTone.onPaperDim)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Kit+PhoneMore.swift `PaperProblem`: something went wrong, said where it happened on white: red words on a faint red
/// wash, the way on beside it.
public struct PaperProblem: View {
    let words: String
    var action: String?
    var phase: ActionPhase
    var onAction: (() -> Void)?

    public init(_ words: String, action: String? = nil, phase: ActionPhase = .idle, onAction: (() -> Void)? = nil) {
        self.words = words
        self.action = action
        self.phase = phase
        self.onAction = onAction
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(words).phone(.note, PhoneTone.red).fixedSize(horizontal: false, vertical: true)
            if let action { PhonePill(action, look: .grey, phase: phase, height: 40, action: onAction).fixedSize() }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PhoneTone.red.opacity(0.07), in: PhoneRadius.shape(PhoneRadius.chip))
    }
}

/// Kit+PhoneMore.swift `PhoneFolderIcon`: a folder on white, filled and black.
public struct PhoneFolderIcon: View {
    var size: CGFloat
    public init(size: CGFloat = 26) { self.size = size }
    public var body: some View {
        Image(systemName: "folder.fill").font(.system(size: size * 0.78, weight: .regular)).foregroundStyle(PhoneTone.onPaper)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// Glass.swift `LampDot` with `breathing: true`: the lamp a running task's mark carries, breathing (0.86 scale, 0.72
/// opacity, 0.9 s each way); still with Reduce Motion and in a picture.
public struct BreathingLamp: View {
    var color: Color
    var size: CGFloat
    @State private var low = false
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.stillMotion) private var still

    public init(color: Color, size: CGFloat) {
        self.color = color
        self.size = size
    }

    public var body: some View {
        Circle().fill(color)
            .frame(width: size, height: size)
            .scaleEffect(low && !reduce ? 0.86 : 1)
            .opacity(low ? 0.72 : 1)
            .animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: low)
            .onAppear { if still == nil { low = true } }
    }
}

// MARK: The covers (FullScreen.swift: Watch live, the Mac's camera, Terminal)

/// FullScreen.swift `DarkHead`: the title of a dark page (the phone's title size, 28) and its close button.
public struct DarkHead: View {
    let title: String
    var detail: String?
    var onClose: (() -> Void)?
    public init(_ title: String, detail: String? = nil, onClose: (() -> Void)? = nil) {
        self.title = title
        self.detail = detail
        self.onClose = onClose
    }
    public var body: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).phone(.title, .white).accessibilityAddTraits(.isHeader)
                if let detail { Text(detail).phone(.note, .white.opacity(0.55)) }
            }
            Spacer()
            Image(systemName: "xmark").font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                .frame(width: 40, height: 40).background(Color.white.opacity(0.16), in: Circle())
                .contentShape(Circle())
                .pressable(onClose, label: "Close")
        }
        .padding(.horizontal, 20).padding(.top, 8)
    }
}

/// FullScreen.swift `WellWords`: words in the middle of a dark picture well (waiting, ended, locked), a calm symbol over
/// them or the spinner after them.
public struct WellWords: View {
    let words: String
    var spinner: Bool
    var symbol: String?
    public init(_ words: String, spinner: Bool = false, symbol: String? = nil) {
        self.words = words
        self.spinner = spinner
        self.symbol = symbol
    }
    public var body: some View {
        VStack(spacing: 12) {
            if let symbol { Image(systemName: symbol).font(.system(size: 26, weight: .medium)).foregroundStyle(.white.opacity(0.6)) }
            HStack(spacing: 8) {
                Text(words).phone(.body, .white.opacity(0.7)).multilineTextAlignment(.center)
                if spinner { Spin(size: 13, color: .white.opacity(0.7)) }
            }
        }
        .padding(24)
        .accessibilityElement(children: .combine)
    }
}

/// FullScreen.swift `DarkPill`: the quiet button on a dark page: white words on a white 16 % capsule, 48 high.
public struct DarkPill: View {
    let title: String
    var symbol: String?
    var phase: ActionPhase
    var action: (() -> Void)?
    public init(_ title: String, symbol: String? = nil, phase: ActionPhase = .idle, action: (() -> Void)? = nil) {
        self.title = title
        self.symbol = symbol
        self.phase = phase
        self.action = action
    }
    public var body: some View {
        HStack(spacing: 7) {
            if case .working(let words) = phase {
                Text(words).font(.system(size: 16, weight: .semibold))
                Spin(size: 13, color: .white)
            } else {
                if let symbol { Image(systemName: symbol).font(.system(size: 15, weight: .semibold)) }
                Text(title).font(.system(size: 16, weight: .semibold))
            }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, minHeight: 48)
        .background(Color.white.opacity(0.16), in: Capsule())
        .contentShape(Capsule())
        .pressable(isWorking ? nil : action, label: title)
    }
    private var isWorking: Bool { if case .working = phase { return true } else { return false } }
}

/// The well's fill on a dark page (FullScreen.swift: 0x1C1C1E).
public enum DarkWell {
    public static let fill = Color(hex: 0x1C1C1E)
}

/// Files.swift `SkyNote`: a line FERB says on the sky about the whole page, on FERB's surface so it never melts into the
/// sky: a full-width box, the amber dot leading words that want him (attention), else FERB's dim words.
public struct FerbNote: View {
    let words: String
    var attention: Bool
    @Environment(\.ferbSurface) private var surface
    public init(_ words: String, attention: Bool = false) {
        self.words = words
        self.attention = attention
    }
    public var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if attention { LampDot(color: PhoneTone.amber, size: 7).padding(.top, 6) }
            Text(words).phone(.note, attention ? PhoneTone.amber : PhoneTone.onFerbDim).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(surface, in: PhoneRadius.shape(PhoneRadius.chip + 4))
        .accessibilityElement(children: .combine)
    }
}

// MARK: Rows on paper

/// Kit+PhoneMore.swift `WrapRow`: a row of a white card: its symbol, its whole title and line (never cut), what is at
/// its end (the chevron by default). No side padding of its own: `PaperList` gives it.
public struct WrapRow<Trailing: View>: View {
    let title: String
    var detail: String?
    var symbol: String?
    var danger: Bool
    var onClick: (() -> Void)?
    var trailing: Trailing

    public init(_ title: String, detail: String? = nil, symbol: String? = nil, danger: Bool = false, onClick: (() -> Void)? = nil,
                @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.detail = detail
        self.symbol = symbol
        self.danger = danger
        self.onClick = onClick
        self.trailing = trailing()
    }

    public var body: some View {
        HStack(spacing: 14) {
            if let symbol {
                Image(systemName: symbol).font(.system(size: 17, weight: .medium))
                    .foregroundStyle(danger ? PhoneTone.red : .black).frame(width: 26)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).phone(.strong, danger ? PhoneTone.red : .black).fixedSize(horizontal: false, vertical: true)
                if let detail { Text(detail).phone(.note, PhoneTone.onPaperDim).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.vertical, 8)
        .frame(minHeight: 56)
        .contentShape(Rectangle())
        .pressable(onClick)
        .accessibilityElement(children: .combine)
    }
}

public extension WrapRow where Trailing == PaperChevron {
    init(_ title: String, detail: String? = nil, symbol: String? = nil, danger: Bool = false, onClick: (() -> Void)? = nil) {
        self.init(title, detail: detail, symbol: symbol, danger: danger, onClick: onClick) { PaperChevron() }
    }
}

/// A row's chevron on white, with an optional value before it (Kit+PhoneMore.swift `Opens`): a count in faint ink.
public struct PaperChevron: View {
    var value: String?
    public init(_ value: String? = nil) { self.value = value }
    public var body: some View {
        HStack(spacing: 8) {
            if let value { Text(value).phone(.note, PhoneTone.onPaperFaint).monospacedDigit() }
            Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(PhoneTone.chevron)
        }
    }
}

/// Kit+PhoneMore.swift `FileRow`: a file or a folder on white: its icon (the folder filled and black, a file its
/// paper with the badge of its kind), its name on up to two lines before it is cut in the middle, what it is, and what is
/// at its end.
public struct PaperFileRow<Trailing: View>: View {
    let name: String
    var detail: String?
    var folder: Bool
    var dim: Bool
    var onClick: (() -> Void)?
    var trailing: Trailing

    public init(_ name: String, detail: String? = nil, folder: Bool = false, dim: Bool = false, onClick: (() -> Void)? = nil,
                @ViewBuilder trailing: () -> Trailing) {
        self.name = name
        self.detail = detail
        self.folder = folder
        self.dim = dim
        self.onClick = onClick
        self.trailing = trailing()
    }

    public var body: some View {
        HStack(spacing: 14) {
            if folder { PhoneFolderIcon() } else { FileIcon(name: name, width: 21).frame(width: 26, height: 26) }
            VStack(alignment: .leading, spacing: 2) {
                Text(name).phone(.strong, dim ? PhoneTone.onPaperFaint : .black).lineLimit(2).truncationMode(.middle)
                if let detail { Text(detail).phone(.note, PhoneTone.onPaperDim).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 8)
            trailing
        }
        .frame(minHeight: 60)
        .contentShape(Rectangle())
        .pressable(onClick)
        .accessibilityElement(children: .combine)
    }
}

public extension PaperFileRow where Trailing == PaperChevron {
    init(_ name: String, detail: String? = nil, folder: Bool = false, dim: Bool = false, onClick: (() -> Void)? = nil) {
        self.init(name, detail: detail, folder: folder, dim: dim, onClick: onClick) { PaperChevron() }
    }
}

/// Files.swift `skeletonFile`: a file-shaped placeholder on white while the rows are on their way.
public struct FileSkeleton: View {
    var title: CGFloat
    var line: CGFloat
    public init(_ title: CGFloat, _ line: CGFloat) { self.title = title; self.line = line }
    public var body: some View {
        HStack(spacing: 14) {
            PhoneRadius.shape(4).fill(PhoneTone.paperFill).frame(width: 21, height: 26).frame(width: 26)
            VStack(alignment: .leading, spacing: 8) {
                PhoneSkeleton(width: title, height: 13, onPaper: true)
                PhoneSkeleton(width: line, height: 11, onPaper: true)
            }
            Spacer()
        }
        .frame(minHeight: 60)
        .accessibilityHidden(true)
    }
}

/// Files.swift `SkyFootnote`: a small line straight on the sky under a list ("2 more are left out…").
public struct SkyFootnote: View {
    let words: String
    @Environment(\.skyInk) private var ink
    public init(_ words: String) { self.words = words }
    public var body: some View {
        Text(words).phone(.note, ink.low.opacity(ink.low == .black ? 0.62 : 0.72)).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8).padding(.top, 2)
    }
}

/// `paperCard(padding:)`: words on a white card (an empty folder, nothing found, nothing recent yet).
public struct PaperWords: View {
    let words: String
    var role: PhoneInk
    public init(_ words: String, role: PhoneInk = .note) { self.words = words; self.role = role }
    public var body: some View {
        Text(words).phone(role, PhoneTone.onPaperDim).fixedSize(horizontal: false, vertical: true)
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(PhoneTone.paper, in: PhoneRadius.shape(PhoneRadius.card))
    }
}
