import SwiftUI

// Not from the lab: the first run's asks (kb PHN-636; Android's PermissionsPage, one look), built from the pair page's
// pieces: the white card at the bottom over the sky, PairStep's grey circles, the black pill.

/// One thing the first run asks the phone for: its SF Symbol, its name and why FERB wants it, in a line.
public struct AskRow: Hashable, Sendable {
    public let symbol: String
    public let title: String
    public let why: String
    public init(symbol: String, title: String, why: String) {
        self.symbol = symbol
        self.title = title
        self.why = why
    }
}

/// What an ask stands at while Continue brings the system's questions (the redesign's phone.firstrun).
public enum AskState: Sendable { case pending, asking, allowed, refused }

/// What FERB will ask the phone for and why (the redesign's phone.firstrun): the title and the intro on the sky above the
/// card, so the card holds only the asks; a line each with why; Continue, which shows the asks going by (the row being
/// asked shows the spinner, then a tick when allowed or "Off" when refused), and Not now. Stateless: the app passes its
/// words.
public struct PermissionsPage: View {
    let title: String
    let intro: String
    let rows: [AskRow]
    let continueTitle: String
    let notNowTitle: String
    var insets: PhoneInsets
    var onContinue: (() -> Void)?
    var onNotNow: (() -> Void)?
    var states: [AskRow: AskState]
    var phase: ActionPhase
    var off: String

    public init(title: String, intro: String, rows: [AskRow], continueTitle: String, notNowTitle: String,
                insets: PhoneInsets = .lab, onContinue: (() -> Void)? = nil, onNotNow: (() -> Void)? = nil,
                states: [AskRow: AskState] = [:], phase: ActionPhase = .idle, off: String = "Off") {
        self.title = title
        self.intro = intro
        self.rows = rows
        self.continueTitle = continueTitle
        self.notNowTitle = notNowTitle
        self.insets = insets
        self.onContinue = onContinue
        self.onNotNow = onNotNow
        self.states = states
        self.phase = phase
        self.off = off
    }

    public var body: some View {
        GatePage(insets: insets) {
            SkyHero(title, line: intro, mark: false)
        } card: {
            VStack(spacing: 14) {
                ForEach(rows, id: \.self) { row in self.row(row, states[row] ?? .pending) }
            }
            PhonePill(continueTitle, phase: phase, action: onContinue).padding(.top, 4)
            Text(notNowTitle).phone(.strong, PhoneTone.onPaperDim).frame(maxWidth: .infinity, minHeight: PhoneMetric.hitTarget)
                .contentShape(Rectangle())
                .pressable(phase == .idle ? onNotNow : nil, label: notNowTitle)
                .unavailable(phase != .idle)
                .padding(.top, -6)
        }
    }

    private func row(_ row: AskRow, _ state: AskState) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: row.symbol).font(.system(size: 15, weight: .medium)).foregroundStyle(.black)
                .frame(width: 36, height: 36).background(PhoneTone.paperFill, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title).phone(.strong, .black)
                Text(row.why).phone(.note, PhoneTone.onPaperDim).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            ZStack {
                switch state {
                case .pending: EmptyView()
                case .asking: Spin(size: 15, color: .black)
                case .allowed: Tick(size: 16, color: .black)
                case .refused: Text(off).phone(.caption, PhoneTone.onPaperFaint)
                }
            }
            .frame(width: 28, height: 36)
            .animation(KitMotion.quick, value: state)
        }
        .accessibilityElement(children: .combine)
    }
}
