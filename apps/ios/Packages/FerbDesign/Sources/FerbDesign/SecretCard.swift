import SwiftUI

/// A saved secret's card as the phone draws it (FERB.app's SecretCardView; Android design SecretCard): kept back, shown,
/// or why it couldn't (kb GATE-634).
public enum SecretPhase: Equatable, Sendable {
    case kept
    /// Shown until `until`: the value lives only in the card's memory while it shows.
    case shown(value: String, until: Date)
    case failed(String)
}

/// How long a shown value stays before it is kept back again (FERB.app's `SecretCardView.showFor`).
public let secretShowFor: TimeInterval = 30

/// A saved secret the owner asked to see (owner 2026-11-29: shown after the phone's own lock, with "a circling line
/// depicting the timer to show it expires"): the name, where it is kept and Show; shown, the value with Copy and Hide
/// beside a ring that drains over 30 s with the seconds left. `now`: the phone's clock (a test's own for screenshots).
public struct SecretCardView: View {
    let name: String
    let place: String?
    let phase: SecretPhase
    let now: Date
    var copied: Bool
    var onShow: () -> Void
    var onCopy: () -> Void
    var onHide: () -> Void
    @Environment(\.onFerb) private var onFerb
    private var ink: CardInk { CardInk(onFerb) }

    public init(name: String, place: String?, phase: SecretPhase, now: Date, copied: Bool = false,
                onShow: @escaping () -> Void = {}, onCopy: @escaping () -> Void = {}, onHide: @escaping () -> Void = {}) {
        self.name = name
        self.place = place
        self.phase = phase
        self.now = now
        self.copied = copied
        self.onShow = onShow
        self.onCopy = onCopy
        self.onHide = onHide
    }

    public var body: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Label { Text("Saved secret").type(13, .medium, ink.secondary) } icon: {
                    Image(systemName: "key").font(.system(size: 12)).foregroundStyle(ink.secondary)
                }
                Text(name).type(17, .semibold, ink.primary)
                switch phase {
                case .shown(let value, _):
                    Text(value).font(.system(size: 17, weight: .semibold, design: .monospaced)).foregroundStyle(ink.primary)
                    HStack(spacing: 8) {
                        Pill(title: copied ? "Copied" : "Copy", kind: .grey, symbol: copied ? "checkmark" : "doc.on.doc",
                             height: 36, fill: false, onClick: onCopy)
                        Pill(title: "Hide", kind: .grey, height: 36, fill: false, onClick: onHide)
                    }
                default:
                    Text(place.map { "For \($0) · in your Mac's Keychain" } ?? "In your Mac's Keychain").type(13.5, .regular, ink.secondary)
                    if case .failed(let why) = phase {
                        Text("Couldn't show it: \(why)").type(13.5, .regular, ink.amberText)
                    }
                    Pill(title: "Show", kind: .grey, symbol: "faceid", height: 36, fill: false, onClick: onShow)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if case .shown(_, let until) = phase {
                let left = max(0, until.timeIntervalSince(now))
                let seconds = Int(left.rounded(.up))
                ZStack {
                    Circle().stroke(ink.line, lineWidth: 3.5)
                    Circle().trim(from: 0, to: min(1, left / secretShowFor))
                        .stroke(ink.primary, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text("\(seconds)").type(15, .semibold, ink.primary)
                }
                .frame(width: 48, height: 48)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Hides in \(seconds) seconds")
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ink.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}
