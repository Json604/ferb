import SwiftUI

/// A saved secret's card as the phone draws it (FERB.app's SecretCardView; Android design SecretCard): kept back, shown,
/// or why it couldn't (kb GATE-634).
public enum SecretPhase: Equatable, Sendable {
    case kept
    /// Show was pressed: the phone's own prompt is up (the redesign's phonechat.secret, "Asking for Face ID").
    case asking
    /// Shown until `until`: the value lives only in the card's memory while it shows.
    case shown(value: String, until: Date)
    case failed(String)
}

/// How long a shown value stays before it is kept back again (FERB.app's `SecretCardView.showFor`).
public let secretShowFor: TimeInterval = 30

/// A saved secret the owner asked to see (owner 2026-11-29: shown after the phone's own lock, with "a circling line
/// depicting the timer to show it expires"), as the redesign's phonechat.secret draws it (PhoneSecretCard): FERB's dark
/// card with "Saved secret", the name and where it is kept; Show is the white pill with the phone's own symbol, which
/// says "Asking for Face ID" with the spinner while the prompt is up and "Try again" after a failure in red; shown, the
/// value rises in beside a ring that drains smoothly with seconds that roll down, Copy (white, "Copied" with its tick
/// in place) and Hide. `now`: the phone's clock (a test's own for screenshots).
public struct SecretCardView: View {
    let name: String
    let place: String?
    let phase: SecretPhase
    let now: Date
    var copied: Bool
    var bio: String
    var bioSymbol: String
    var onShow: () -> Void
    var onCopy: () -> Void
    var onHide: () -> Void

    public init(name: String, place: String?, phase: SecretPhase, now: Date, copied: Bool = false, bio: String = "Face ID",
                bioSymbol: String = "faceid", onShow: @escaping () -> Void = {}, onCopy: @escaping () -> Void = {},
                onHide: @escaping () -> Void = {}) {
        self.name = name
        self.place = place
        self.phase = phase
        self.now = now
        self.copied = copied
        self.bio = bio
        self.bioSymbol = bioSymbol
        self.onShow = onShow
        self.onCopy = onCopy
        self.onHide = onHide
    }

    public var body: some View {
        FerbCard {
            HStack(spacing: 6) {
                Image(systemName: "key.fill").font(.system(size: 12, weight: .semibold))
                Text("Saved secret")
            }
            .font(PhoneInk.caption.font)
            .foregroundStyle(PhoneTone.onFerbDim)
            Text(name).phone(.heading, .white)
            switch phase {
            case .kept, .asking, .failed:
                Text(place.map { "For \($0) · in your Mac’s Keychain" } ?? "In your Mac’s Keychain").phone(.note, PhoneTone.onFerbDim)
                if case .failed(let why) = phase {
                    Text("Couldn’t show it: \(why)").phone(.note, Lamps.redSoft).fixedSize(horizontal: false, vertical: true)
                        .transition(.arrive)
                }
                PhonePill(failed ? "Try again" : "Show", symbol: bioSymbol, look: .white,
                          phase: phase == .asking ? .working("Asking for \(bio)") : .idle, height: 44, action: onShow)
            case .shown(let value, let until):
                let left = max(0, until.timeIntervalSince(now))
                let seconds = Int(left.rounded(.up))
                HStack(spacing: 14) {
                    Text(value).font(.system(size: 20, weight: .medium, design: .monospaced)).foregroundStyle(.white)
                        .lineLimit(1).minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                    ZStack {
                        ZStack {
                            Circle().stroke(Color.white.opacity(0.2), lineWidth: 3.5)
                            Circle().trim(from: 0, to: min(max(left / secretShowFor, 0), 1))
                                .stroke(Color.white, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                        }
                        .padding(3.5 / 2)
                        Text("\(seconds)").font(.system(size: 15, weight: .semibold)).monospacedDigit().foregroundStyle(.white)
                            .contentTransition(.numericText(countsDown: true))
                            .animation(KitMotion.quick, value: seconds)
                    }
                    .frame(width: 48, height: 48)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Hides in \(seconds) seconds")
                }
                .transition(.arrive)
                HStack(spacing: 8) {
                    PhonePill("Copy", symbol: "doc.on.doc", look: .white, phase: copied ? .done("Copied") : .idle, height: 44, action: onCopy)
                    PhonePill("Hide", look: .grey, height: 44, action: onHide).fixedSize()
                }
            }
        }
        .animation(KitMotion.move, value: phaseKey)
    }

    private var failed: Bool {
        if case .failed = phase { return true }
        return false
    }

    /// The phase without the clock, so the card moves only when its state changes.
    private var phaseKey: Int {
        switch phase {
        case .kept: 0
        case .asking: 1
        case .shown: 2
        case .failed: 3
        }
    }
}
