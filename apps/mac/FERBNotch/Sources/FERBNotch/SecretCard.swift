import AppKit
import LocalAuthentication
import SwiftUI
import NotchCore
import FerbKit

/// Where a saved secret's card is (owner 2026-11-29: "yes touchid/passowrd sound good ... theres a circling line
/// depicting the timer to show it expires"): kept back until Touch ID or the Mac's password, then shown for 30 s
/// inside a ring that drains, with Copy and Hide, then kept back again. The value lives only in this card's memory
/// while it shows: FERB's model never sees it, and nothing stores it.
enum SecretCardPhase: Equatable {
    case locked
    /// macOS is asking for Touch ID or the password: Show waits with its spinner (cards.secret).
    case waiting
    case shown(value: String, until: Date)
    case failed(String)
}

/// A saved secret, as the owner asked to see it ("give me my WiFi password"): its name, where it is kept, and Show.
struct SecretCardView: View {
    /// How long a shown value stays before it is kept back again.
    static let showFor: TimeInterval = 30

    let name: String
    /// The site or app a login is saved for; nil for a secret saved under the owner's own name.
    let place: String?
    let phase: SecretCardPhase
    var copied = false
    var onShow: () -> Void = {}
    var onCopy: () -> Void = {}
    var onHide: () -> Void = {}

    var body: some View {
        CardSurface {
            if case .shown(let value, let until) = phase {
                TimelineView(.periodic(from: Date(), by: 1)) { context in
                    card(shown: value, left: until.timeIntervalSince(context.date))
                }
            } else {
                card(shown: nil, left: 0)
            }
        }
        .animation(Motion.move, value: phase)
        .accessibilityElement(children: .contain)
    }

    private var meta: some View {
        HStack(spacing: 5) {
            Image(systemName: "key.fill").font(.system(size: 10, weight: .semibold))
            Text("Saved secret").font(.system(size: Ink.caption.size, weight: .medium))
        }
        .foregroundStyle(Tone.textFaint)
    }

    private var keptLine: String {
        place.map { "For \($0) · in your Mac’s Keychain" } ?? "In your Mac’s Keychain"
    }

    /// The card as cards.secret draws it: the name and where it is kept, with the ring at the top right while it
    /// shows; then the value in a dark well with Copy and Hide, or Show (waiting for Touch ID, or Show again after a
    /// failure said in red).
    private func card(shown value: String?, left: TimeInterval) -> some View {
        let seconds = max(0, Int(left.rounded(.up)))
        return VStack(alignment: .leading, spacing: Space.s) {
            HStack(alignment: .top, spacing: Space.m) {
                VStack(alignment: .leading, spacing: Space.xxs) {
                    meta
                    Text(verbatim: name).ink(.strong).fixedSize(horizontal: false, vertical: true)
                    Text(keptLine).ink(.caption, .faint)
                }
                Spacer(minLength: Space.s)
                if value != nil {
                    ZStack {
                        ProgressRing(max(0, min(1, left / Self.showFor)), tint: Tone.text, line: 3)
                        Text(verbatim: "\(seconds)")
                            .font(.system(size: Ink.label.size, weight: .semibold)).monospacedDigit()
                            .foregroundStyle(Tone.text)
                            .contentTransition(.numericText(countsDown: true))
                            .animation(Motion.quick, value: seconds)
                    }
                    .frame(width: 40, height: 40)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Hides in \(seconds) seconds")
                }
            }
            if let value {
                Text(verbatim: value)
                    .font(.system(size: Ink.heading.size, weight: .medium, design: .monospaced)).foregroundStyle(Tone.text)
                    .textSelection(.disabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Space.s).padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.black.opacity(0.28), in: Radius.shape(Radius.inner))
                    .accessibilityLabel("\(name): \(value)")
                    .transition(.arrive)
                HStack(spacing: Space.s) {
                    ActionButton("Copy", phase: copied ? .done("Copied") : .idle, rank: .regular, compact: true,
                                 action: onCopy)
                    Button("Hide", action: onHide).buttonStyle(.ferb(.quiet, compact: true))
                }
            } else {
                if case .failed(let why) = phase {
                    Text("Couldn’t show it: \(why)").ink(.note, color: Lamp.redSoft)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 6) {
                    if phase == .waiting {
                        ActionButton("Show", phase: .working("Waiting for Touch ID"), rank: .regular, compact: true) {}
                    } else {
                        Button(action: onShow) {
                            Label(phase == .locked ? "Show" : "Show again", systemImage: "touchid")
                        }
                        .buttonStyle(.ferb(.regular, compact: true))
                        .accessibilityLabel("Show \(name) after Touch ID or your password")
                    }
                    Spacer()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// GATE-634: a saved secret's card in the chat, live. Show asks Touch ID or the Mac's password (macOS's own prompt),
/// then FERB.app's own call reads that one entry (`secrets.show`, app_only) and the card shows it for 30 s; the value
/// is held only here and dropped when it hides (Hide, the ring's end, the card leaving the screen).
struct SecretCardLive: View {
    let card: ResultCard
    @ObservedObject var model: NotchModel
    @State private var phase: SecretCardPhase = .locked
    @State private var copied = false
    @State private var ending: Task<Void, Never>?

    var body: some View {
        SecretCardView(name: card.name ?? "Secret", place: card.shownPlace, phase: phase, copied: copied,
                       onShow: show, onCopy: copy, onHide: hide)
            .onDisappear(perform: hide)
    }

    private func show() {
        guard let place = card.place, let name = card.name else { return }
        phase = .waiting
        Task { @MainActor in
            if let why = await OwnerPresence.check(reason: "show your \(name)") {
                phase = .failed(why)
                return
            }
            switch await model.showSecret(place: place, name: name) {
            case .success(let value):
                copied = false
                phase = .shown(value: value, until: Date().addingTimeInterval(SecretCardView.showFor))
                ending?.cancel()
                ending = Task { @MainActor in
                    try? await Task.sleep(for: .seconds(SecretCardView.showFor))
                    if !Task.isCancelled { hide() }
                }
            case .failure(let why):
                phase = .failed(why.message)
            }
        }
    }

    private func copy() {
        guard case .shown(let value, _) = phase else { return }
        SecretClipboard.copy(value)
        copied = true
        // "Copied" with its tick for a moment, then Copy again (cards.secret)
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.6))
            copied = false
        }
    }

    private func hide() {
        ending?.cancel()
        ending = nil
        copied = false
        if case .shown = phase { phase = .locked }
    }
}

/// Touch ID or the Mac's password before a saved secret shows: macOS's own prompt ("“FERB” is trying to …"). nil when
/// the owner passed it, else why not in his words.
enum OwnerPresence {
    /// macOS's own reason (a lockout, a failed check) stays in the log (APP-1165).
    static let notChecked = "macOS couldn’t check it’s you. Try again."

    @MainActor
    static func check(reason: String) async -> String? {
        let context = LAContext()
        do {
            return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) ? nil
                : "Touch ID was cancelled."
        } catch let error as LAError {
            switch error.code {
            case .userCancel, .appCancel, .systemCancel: return "Touch ID was cancelled."
            case .passcodeNotSet: return "this Mac has no login password to check."
            default:
                NSLog("FERB secret: LocalAuthentication refused: %@", String(describing: error))   // the log only
                return notChecked
            }
        } catch {
            NSLog("FERB secret: LocalAuthentication failed: %@", String(describing: error))
            return notChecked
        }
    }
}

/// A shown secret copied: kept out of clipboard-history apps (nspasteboard.org's concealed and transient types) and
/// taken off the clipboard after 30 s if it is still the one there.
enum SecretClipboard {
    static let clearAfter: TimeInterval = 30

    @MainActor
    static func copy(_ value: String) {
        let board = NSPasteboard.general
        board.clearContents()
        board.declareTypes([.string, NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"),
                            NSPasteboard.PasteboardType("org.nspasteboard.TransientType")], owner: nil)
        board.setString(value, forType: .string)
        board.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        board.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        let mark = board.changeCount
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(clearAfter))
            if NSPasteboard.general.changeCount == mark { NSPasteboard.general.clearContents() }
        }
    }
}
