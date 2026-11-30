import AppKit
import LocalAuthentication
import SwiftUI
import NotchCore

/// Where a saved secret's card is (owner 2026-11-29: "yes touchid/passowrd sound good ... theres a circling line
/// depicting the timer to show it expires"): kept back until Touch ID or the Mac's password, then shown for 30 s
/// inside a ring that drains, with Copy and Hide, then kept back again. The value lives only in this card's memory
/// while it shows: FERB's model never sees it, and nothing stores it.
enum SecretCardPhase: Equatable {
    case locked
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
                    shown(value: value, left: until.timeIntervalSince(context.date))
                }
            } else {
                kept
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var meta: some View {
        Label("Saved secret", systemImage: "key.fill")
            .font(.system(size: 10, weight: .semibold)).foregroundStyle(Palette.secondary)
    }

    private var title: some View {
        Text(verbatim: name)
            .font(.system(size: 13.5, weight: .semibold)).foregroundStyle(Palette.ink)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var keptLine: String {
        place.map { "For \($0) · in your Mac's Keychain" } ?? "In your Mac's Keychain"
    }

    /// Kept back: the name, where it is kept, Show (or why it couldn't show).
    private var kept: some View {
        VStack(alignment: .leading, spacing: 6) {
            meta
            title
            Text(keptLine).font(.system(size: 10.5, weight: .medium)).foregroundStyle(Palette.secondary)
            if case .failed(let why) = phase {
                Text("Couldn't show it: \(why)")
                    .font(.system(size: 11)).foregroundStyle(Palette.amber)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button(action: onShow) { Label("Show", systemImage: "touchid") }
                .buttonStyle(FerbButtonStyle(quiet: true))
                .accessibilityLabel("Show \(name) after Touch ID or your password")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Shown: the value, Copy and Hide, and the ring with the seconds left.
    private func shown(value: String, left: TimeInterval) -> some View {
        let seconds = max(0, Int(left.rounded(.up)))
        return HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                meta
                title
                Text(verbatim: value)
                    .font(.system(size: 15, weight: .medium, design: .monospaced)).foregroundStyle(Palette.ink)
                    .textSelection(.disabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("\(name): \(value)")
                HStack(spacing: 8) {
                    Button(action: onCopy) { Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc") }
                        .buttonStyle(FerbButtonStyle(quiet: true))
                    Button("Hide", action: onHide).buttonStyle(FerbButtonStyle(quiet: true))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            ZStack {
                SecretRing(fraction: max(0, min(1, left / Self.showFor)))
                Text(verbatim: "\(seconds)")
                    .font(.system(size: 15, weight: .semibold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(Palette.ink)
            }
            .frame(width: 48, height: 48)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Hides in \(seconds) seconds")
        }
    }
}

/// The shown value's ring: a faint track and a white line from the top, clockwise, draining to empty as the 30 s run
/// out (the timer's ring without its orange, so it never reads as a timer). Reduce Motion: no animated drain.
struct SecretRing: View {
    let fraction: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.12), lineWidth: 3.5)
            Circle()
                .trim(from: 0, to: fraction)
                .stroke(.white.opacity(0.85), style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(reduceMotion ? nil : .linear(duration: 1), value: fraction)
        }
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
            default: return error.localizedDescription
            }
        } catch {
            return error.localizedDescription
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
