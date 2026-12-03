import SwiftUI

// The pages before the app (the redesign's "Phone · Getting in": phone.gates, phone.unlock, phone.pair, phone.codes,
// phone.removed, phone.signin, phone.macfirst, phone.firstrun; Kit+Phone.swift SkyHero, GatePage, PaperLine): the mark
// and the page's words straight on the sky, at the same place on every gate page so the mark never moves from one gate to
// the next (PHN-700), and one white card at the foot holding what to do.

/// The hero mark's top inside the page, shared by the launch, the lock, sign-in and every message page.
public enum GateMetric {
    public static let heroTop: CGFloat = 96
}

/// The mark and the page's words straight on the sky (Kit+Phone.swift `SkyHero`). Its position never depends on the card
/// under it, so a line arriving in the card cannot make the title jump. `launch`: the mark is the launch's target (the
/// launch's mark settles into it, PHN-631..634).
public struct SkyHero: View {
    let title: String
    var line: String?
    var mark = true
    var launch = false
    /// The mark's dot takes the colour of what FERB is doing: red when it couldn't start.
    var dot: Color?
    @Environment(\.skyInk) private var ink

    public init(_ title: String, line: String? = nil, mark: Bool = true, launch: Bool = false, dot: Color? = nil) {
        self.title = title
        self.line = line
        self.mark = mark
        self.launch = launch
        self.dot = dot
    }

    public var body: some View {
        VStack(spacing: 16) {
            if mark {
                if launch {
                    FerbMark(size: 84).launchTarget()
                } else {
                    FerbMark(size: 84).overlay {
                        if let dot { LampDot(color: dot, size: 84 / 6).position(x: 84 * (82.0 - 16) / 96, y: 84 * (85.0 - 16) / 96) }
                    }
                }
            }
            VStack(spacing: 6) {
                Text(title).phone(.title, ink.top).accessibilityAddTraits(.isHeader)
                if let line { Text(line).phone(.body, ink.top.opacity(ink.top == .black ? 0.62 : 0.72)).fixedSize(horizontal: false, vertical: true) }
            }
            .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 32)
        .padding(.top, mark ? GateMetric.heroTop : GateMetric.heroTop - 24)
    }
}

/// A page before the app (Kit+Phone.swift `GatePage`): something on the sky at the top, one white card at the foot
/// holding what to do.
public struct GatePage<Hero: View, CardContent: View>: View {
    var insets: PhoneInsets
    var hero: Hero
    var card: CardContent

    public init(insets: PhoneInsets = .lab, @ViewBuilder hero: () -> Hero, @ViewBuilder card: () -> CardContent) {
        self.insets = insets
        self.hero = hero()
        self.card = card()
    }

    public var body: some View {
        VStack(spacing: 0) {
            hero
            Spacer(minLength: 16)
            VStack(alignment: .leading, spacing: 14) { card }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(PhoneTone.paper, in: PhoneRadius.shape(PhoneRadius.card))
                .padding(.horizontal, 16)
                .padding(.bottom, insets.bottom + 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// What a line in a white card says (Kit+Phone.swift `LineKind`).
public enum PaperLineKind: Sendable { case working, info, problem, done }

/// One line in a white card that says what is happening (Kit+Phone.swift `PaperLine`): work with the spinner after its
/// words, a plain remark, a problem in red on a faint red wash (where the action was), or a result with its tick.
public struct PaperLine: View {
    let words: String
    var kind: PaperLineKind

    public init(_ words: String, _ kind: PaperLineKind = .info) {
        self.words = words
        self.kind = kind
    }

    public var body: some View {
        HStack(alignment: .center, spacing: 8) {
            if kind == .done { Tick(size: 14, color: .black) }
            Text(words)
                .font(PhoneInk.note.font.weight(kind == .info ? .regular : .medium))
                .foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
            if kind == .working { Spin(size: 13, color: PhoneTone.onPaperDim) }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, kind == .problem ? 14 : 0)
        .padding(.vertical, kind == .problem ? 12 : 0)
        .background(kind == .problem ? PhoneTone.red.opacity(0.08) : .clear, in: PhoneRadius.shape(PhoneRadius.chip))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }

    private var ink: Color {
        switch kind {
        case .problem: return PhoneTone.red
        case .working, .done: return .black
        case .info: return PhoneTone.onPaperDim
        }
    }
}

public extension View {
    /// A control that cannot be used right now: faded, and it does not take the tap (Kit+Phone.swift `unavailable`).
    func unavailable(_ on: Bool = true) -> some View {
        opacity(on ? 0.35 : 1).allowsHitTesting(!on).animation(KitMotion.quick, value: on)
    }
}

/// Something being read on paper (the redesign's loading state): its words with the spinner after them, then rows in
/// the shape of what is coming, never words standing alone.
public struct PaperLoading: View {
    let words: String
    var rows: Int

    public init(_ words: String, rows: Int = 3) {
        self.words = words
        self.rows = rows
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            PaperLine(words, .working)
            VStack(alignment: .leading, spacing: 14) {
                ForEach(0..<rows, id: \.self) { i in
                    HStack(spacing: 12) {
                        Circle().fill(PhoneTone.paperFill).frame(width: 22, height: 22)
                        VStack(alignment: .leading, spacing: 7) {
                            PhoneSkeleton(width: [190, 150, 210, 170][i % 4], height: 12, onPaper: true)
                            PhoneSkeleton(width: [120, 160, 100, 140][i % 4], height: 9, onPaper: true)
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
            .accessibilityHidden(true)
        }
    }
}
