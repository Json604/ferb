import AppKit
import SwiftUI
import NotchCore
import FerbKit

// The redesign's notch pieces that only the notch needs (T-1369, APP-1161): the lab's Kit+RNotch and Kit+RAsk parts
// (~/Desktop/ferb-ui-redesign, Sources/ExhibitsRNotch, Sources/ExhibitsRAsk), built from the kit's tokens, with their
// actions wired and their hover on the AppKit hover source (`ferbHover`), since SwiftUI's onHover never fires in
// FERB's non-activating panels.

// MARK: - The dock's answers

/// FERB's button face with a quiet key hint after its words, drawable full width with words that wrap (three or more
/// choices). The kit's `FerbButtonStyle` keeps one line; a choice here may be a sentence.
struct DockButtonStyle: ButtonStyle {
    var rank: ButtonRank
    var wide = false
    /// Lit as under the pointer: the answer the owner's voice names (re.ask.voice "Heard a choice").
    var lit = false

    func makeBody(configuration: Configuration) -> some View {
        Face(rank: rank, wide: wide, pressed: configuration.isPressed, lit: lit) { configuration.label }
    }

    struct Face<Label: View>: View {
        let rank: ButtonRank
        let wide: Bool
        let pressed: Bool
        var lit = false
        @ViewBuilder var label: Label
        @State private var hover = false
        private var hovered: Bool { hover || lit }
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            label
                .font(Ink.label.font)
                .foregroundStyle(ink)
                .padding(.horizontal, Space.m)
                .padding(.vertical, wide ? 6 : 0)
                .frame(maxWidth: wide ? .infinity : nil, alignment: .leading)
                .frame(minHeight: Metric.control)
                .background(fill, in: Radius.shape(Radius.control))
                .contentShape(Radius.shape(Radius.control))
                .opacity(enabled ? 1 : 0.4)
                .sinks(pressed)
                .animation(Motion.hover, value: hovered)
                .ferbHover(pointing: enabled, label: "answer") { hover = $0 && enabled }
        }

        private var ink: Color {
            switch rank {
            case .primary: return Tone.ink0
            case .regular: return Tone.text
            case .quiet: return hovered ? Tone.text : Tone.textDim
            case .destructive: return hovered ? .white : Lamp.redSoft
            }
        }

        private var fill: Color {
            switch rank {
            case .primary: return hovered ? .white : Tone.text.opacity(0.92)
            case .regular: return hovered ? Tone.fill3 : Tone.fill1
            case .quiet: return hovered ? Tone.fill1 : .clear
            case .destructive: return hovered ? Lamp.red.opacity(0.85) : Lamp.red.opacity(0.18)
            }
        }
    }
}

/// One answer on the dock: its words, the key that answers it (only while FERB's panel has the keyboard: a hint is true
/// only then), and its own progress once pressed (the spinner after the words, APP-718).
struct DockAnswerButton: View {
    let title: String
    var rank: ButtonRank = .regular
    var key: String?
    var sending = false
    /// The words it becomes while it goes ("Holding", "Paying"; re.ask.*, the lab's AskButton `.working`): its own
    /// progress in its place. Nil keeps its words with the spinner after them.
    var progress: String? = nil
    var wide = false
    var lit = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if sending, let progress {
                    Text(progress).lineLimit(1).transition(.swap)
                    Spinner(size: 10, color: rank == .primary ? Tone.ink0 : Tone.text)
                        .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                        .transition(.swap)
                } else {
                    label
                }
            }
            .animation(Motion.quick, value: sending)
        }
        .buttonStyle(DockButtonStyle(rank: rank, wide: wide, lit: lit))
        .allowsHitTesting(!sending)
        .accessibilityLabel(sending ? (progress ?? title) : title)
        .accessibilityHint(key.map { "Key: " + ($0 == "↩" ? "Return" : $0) } ?? "")
    }

    @ViewBuilder private var label: some View {
                Text(title).lineLimit(wide ? nil : 1).fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
                if wide { Spacer(minLength: Space.s) }
                if sending {
                    Spinner(size: 10, color: rank == .primary ? Tone.ink0 : Tone.text)
                        .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                        .transition(.swap)
                } else if let key {
                    KeyHint(key, onIvory: rank == .primary).transition(.opacity)
                }
    }
}

/// Which waiting question is on the composer, with arrows to look at the others without answering (re.ask.queue).
struct QueueStepper: View {
    let at: Int
    let of: Int
    let step: (Int) -> Void

    var body: some View {
        HStack(spacing: Space.xxs) {
            arrow("chevron.left", "Previous question", enabled: at > 1) { step(-1) }
            Text("\(at) of \(of)").ink(.caption, .dim).monospacedDigit().contentTransition(.numericText())
            arrow("chevron.right", "Next question", enabled: at < of) { step(1) }
        }
        .animation(Motion.quick, value: at)
    }

    private func arrow(_ symbol: String, _ label: String, enabled: Bool, _ action: @escaping () -> Void) -> some View {
        Hoverable(radius: Radius.chip, rest: .clear, action: action) { _ in
            Image(systemName: symbol).font(.system(size: 8, weight: .bold))
                .foregroundStyle(enabled ? Tone.text : Tone.textFaint.opacity(0.5))
                .frame(width: 18, height: 18)
        }
        .disabled(!enabled)
        .help(label)
        .accessibilityLabel(label)
    }
}

// MARK: - The closed notch's peek

/// The closed notch saying one line: the acknowledgement or the plan (APP-1145, six seconds, APP-624), its words alone:
/// no lamp before them (the owner, 2026-12-04: "remove the dot from there", APP-1180).
/// One or two lines (re.notch.closed: a peek, not a box of text), a spinner after the words while they still come.
struct NotchSays: View {
    let words: String
    var working = false
    var lines = 2

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(words).ink(.body).lineSpacing(2).lineLimit(lines).fixedSize(horizontal: false, vertical: true)
            if working { Spinner(size: 9, color: Tone.textDim).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 } }
            Spacer(minLength: 0)
        }
    }
}

// MARK: - A request, as one slip

/// What a slip's head says at its right (the lab's SlipMark, with FERB's states).
enum SlipMark: Equatable {
    /// The steps or parts as they stand: the track and “2 of 4 done” (parts) or “2 of 4” (one ask's steps).
    case track([StepMark], words: String)
    case asks
    case done
    case failed
    case stopped
    /// Paused, or its result updated: a word in the owner's blue.
    case blue(String)
    /// Any other word in dim ink: “Not finished”, “Delivered, with parts not done” in amber.
    case word(String, amber: Bool)
    case none
}

/// One request as one object (APP-1161, the redesign's “one object per request”): its name and where it stands at its
/// head, one quiet count line under it, then its body (the live line while it works, its parts, what it came to),
/// and at its foot what FERB touched and its own Stop. The whole card's colour says its state (APP-621): red only for a
/// request that failed as a whole, blue while paused or once updated, neutral otherwise (a waiting slip stays neutral:
/// the question at the composer carries the amber, one amber surface at a time).
struct SlipCard<Content: View, Foot: View>: View {
    let title: String
    var tint: CardTint = .none
    /// While it works in steps or parts, how far it has got ("1 of 4 done · 2 running"), at its bottom as before the
    /// redesign (APP-1188); nil otherwise.
    var progress: String?
    /// A request in parts: its progress line sits under a line across the card, right under the last part, as the old
    /// card's status line did (TurnCardView at d9a2103d).
    var progressRuled = false
    @ViewBuilder let content: Content
    @ViewBuilder let foot: Foot

    var body: some View {
        // no row at its top (the owner, 2026-12-04, APP-1187, APP-1188): no task name, no state words; the card's
        // colour, the question on the composer and the progress line at its bottom say where it stands, as before the
        // redesign
        VStack(alignment: .leading, spacing: Space.s) {
            content
            if let progress {
                Text(progress).ink(.caption, .faint).monospacedDigit().lineLimit(1).truncationMode(.tail)
                    .accessibilityLabel(progress)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, progressRuled ? 7 - Space.s : 0)
                    .overlay(alignment: .top) {
                        if progressRuled { PartLine().padding(.horizontal, -Space.m).offset(y: -Space.s) }
                    }
            }
            foot
        }
        // no spring on its content: the transcript's rows take their final height at once (APP-813, APP-809), so a
        // card that grew or shrank over 0.3 s would draw over the next row meanwhile; its colour still fades (.card)
        .card(tint)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)          // still named for VoiceOver, never drawn
    }
}

/// The marks a part or a step can carry beyond the kit's `StepGlyph`, each with its glyph (as FERB's checklist always
/// drew them) and the colour of its line (re.notch.partlines).
enum PartMark: Equatable {
    case paused, updated, clock, loop, stopped, unfinished, gaps

    @ViewBuilder func glyph(size: CGFloat = 11) -> some View {
        switch self {
        case .paused: PausedGlyph(size: size)
        case .updated: symbol("arrow.triangle.2.circlepath", Lamp.blue, size)
        case .clock: symbol("clock", Tone.textDim, size)
        case .loop: Spinner(size: size, color: Lamp.amber)
        case .stopped: symbol("stop.circle", Tone.textDim, size)
        case .unfinished: symbol("circle.dashed", Tone.textDim, size)
        case .gaps: symbol("circle.lefthalf.filled", Lamp.amber, size)
        }
    }

    private func symbol(_ name: String, _ color: Color, _ size: CGFloat) -> some View {
        Image(systemName: name).font(.system(size: size * 0.9, weight: .medium)).foregroundStyle(color)
            .frame(width: size, height: size)
    }

    var lineColor: Color {
        switch self {
        case .paused, .updated: return Lamp.blue
        case .gaps: return Lamp.amber
        case .loop: return Tone.textDim
        default: return Tone.textFaint
        }
    }
}

/// A paused task's or part's mark where a running one has its spinner (APP-901): two bars in the owner's blue, the
/// colour a paused slip takes.
struct PausedGlyph: View {
    var size: CGFloat = 11
    var color: Color = Lamp.blue

    var body: some View {
        HStack(spacing: size * 0.18) {
            Capsule().fill(color).frame(width: size * 0.2, height: size * 0.62)
            Capsule().fill(color).frame(width: size * 0.2, height: size * 0.62)
        }
        .frame(width: size, height: size)
        .accessibilityLabel("Paused")
    }
}

/// The foot of a slip: the sites FERB visited (one host and “+N”, APP-700; no stand-in icons, Bundle 1), how many steps
/// with the way to see them, and the slip's own control (Stop).
struct SlipFoot<Sites: View, Trailing: View>: View {
    var steps: (words: String, open: Bool, toggle: () -> Void)?
    @ViewBuilder let sites: Sites
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: Space.s) {
            sites
            Spacer(minLength: 0)
            if let steps {
                Button(action: steps.toggle) {
                    HStack(spacing: 3) {
                        Text(steps.words).ink(.caption, .faint)
                        Image(systemName: "chevron.right").font(.system(size: 7, weight: .bold)).foregroundStyle(Tone.textFaint)
                            .rotationEffect(.degrees(steps.open ? 90 : 0))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .pointingHand()
                .accessibilityLabel(steps.words)
                .accessibilityHint(steps.open ? "Hides the steps" : "Shows the steps")
            }
            trailing
        }
        .frame(minHeight: Metric.controlCompact)
        .padding(.top, 2)
    }
}

// MARK: - Small words

/// A small status word under FERB's side of a turn, on a quiet capsule (PHN-773): never a raw engine word.
struct StatusWord: View {
    let text: String
    var color: Color = Tone.textDim
    var body: some View {
        Tag(text, color: color).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One grey line in the chat, outside any bubble, with the spinner after it while it is at work (APP-1153: one at a
/// time).
struct GreyLine: View {
    let words: String
    var working = false
    var body: some View {
        LiveLine(words, working: working, tone: .faint)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, Space.xs)
    }
}

/// Whether FERB's panel that holds the chat has the keyboard now: key hints are true only then (DESIGN.md). An object of
/// its own, observed only by the views that draw hints (the docked question's band): the panel taking or giving up the
/// keyboard never redraws the chat (2026-12-03).
@MainActor
final class PanelKeyState: ObservableObject {
    @Published private(set) var isKey = false

    func set(_ key: Bool) { if isKey != key { isKey = key } }
}

/// Keeps `state` told whether the window holding this view has the keyboard.
struct PanelIsKey: ViewModifier {
    let state: PanelKeyState

    func body(content: Content) -> some View {
        content.background(KeyWatch(state: state))
    }

    private struct KeyWatch: NSViewRepresentable {
        let state: PanelKeyState

        func makeNSView(context: Context) -> Watcher {
            let view = Watcher()
            view.changed = { [state] key in state.set(key) }
            return view
        }
        func updateNSView(_ view: Watcher, context: Context) {
            view.changed = { [state] key in state.set(key) }
        }

        final class Watcher: NSView {
            var changed: (@MainActor (Bool) -> Void)?
            private var tokens: [NSObjectProtocol] = []
            override func hitTest(_ point: NSPoint) -> NSView? { nil }
            override func viewDidMoveToWindow() {
                super.viewDidMoveToWindow()
                for token in tokens { NotificationCenter.default.removeObserver(token) }
                tokens = []
                guard let window else { return }
                for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
                    tokens.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                        MainActor.assumeIsolated { self?.report() }
                    })
                }
                DispatchQueue.main.async { [weak self] in self?.report() }
            }
            private func report() { changed?(window?.isKeyWindow ?? false) }
            deinit { for token in tokens { NotificationCenter.default.removeObserver(token) } }
        }
    }
}

extension View {
    /// Tracks whether the window holding this view has the keyboard, in `state`.
    func panelIsKey(_ state: PanelKeyState) -> some View { modifier(PanelIsKey(state: state)) }
}
