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

    func makeBody(configuration: Configuration) -> some View {
        Face(rank: rank, wide: wide, pressed: configuration.isPressed) { configuration.label }
    }

    struct Face<Label: View>: View {
        let rank: ButtonRank
        let wide: Bool
        let pressed: Bool
        @ViewBuilder var label: Label
        @State private var hovered = false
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
                .ferbHover(pointing: enabled, label: "answer") { hovered = $0 && enabled }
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
    var wide = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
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
            .animation(Motion.quick, value: sending)
        }
        .buttonStyle(DockButtonStyle(rank: rank, wide: wide))
        .allowsHitTesting(!sending)
        .accessibilityLabel(title)
        .accessibilityHint(key.map { "Key: " + ($0 == "↩" ? "Return" : $0) } ?? "")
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

/// What a peek's head says at its right.
enum PeekMark: Equatable {
    case asks, done, failed
    case word(String)
}

/// The head of a peek: which request this is, and where it stands.
struct PeekHead: View {
    let title: String
    let mark: PeekMark

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            Text(title).ink(.caption, .faint).lineLimit(1)
            Spacer(minLength: Space.s)
            ZStack(alignment: .trailing) {
                switch mark {
                case .asks: Text("Needs you").ink(.caption, weight: .medium, color: Lamp.amber).transition(.swap)
                case .done: Tick(size: 11, color: Lamp.green, drawsIn: false).transition(.swap)
                case .failed: Text("Couldn’t finish").ink(.caption, weight: .medium, color: Lamp.redSoft).transition(.swap)
                case .word(let words): Text(words).ink(.caption, .dim).transition(.swap)
                }
            }
        }
        .animation(Motion.quick, value: mark)
    }
}

/// The foot of a peek when more than one thing waits: how many more, in words, and the way to see them all.
struct PeekMore: View {
    let words: String
    let open: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Hairline()
            HStack(spacing: Space.s) {
                Text(words).ink(.caption, .faint).lineLimit(1)
                Spacer(minLength: Space.s)
                Button("Open FERB", action: open).buttonStyle(.ferb(.quiet, compact: true))
            }
        }
        .padding(.top, 2)
    }
}

/// The closed notch saying one line: the acknowledgement or the plan (APP-1145, six seconds, APP-624). The amber lamp
/// heads it, breathing, so the line reads as FERB at work and never as frozen text.
struct NotchSays: View {
    let words: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            LampDot(Lamp.amber, size: 6, glow: true, breathing: true)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 1.5 }
            Text(words).ink(.body).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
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
    let mark: SlipMark
    var tint: CardTint = .none
    var counts: String?
    @ViewBuilder let content: Content
    @ViewBuilder let foot: Foot

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                Text(title).ink(.strong).lineLimit(1)
                Spacer(minLength: Space.s)
                ZStack(alignment: .trailing) { head }
            }
            if let counts {
                Text(counts).ink(.caption, .faint).monospacedDigit().lineLimit(1).padding(.top, -Space.xs)
                    .accessibilityLabel(counts)
            }
            content
            foot
        }
        // no spring on its content: the transcript's rows take their final height at once (APP-813, APP-809), so a
        // card that grew or shrank over 0.3 s would draw over the next row meanwhile; its colour still fades (.card)
        .card(tint)
    }

    @ViewBuilder private var head: some View {
        switch mark {
        case .track(let states, let words):
            HStack(spacing: Space.s) {
                StepTrack(states).frame(width: min(CGFloat(states.count) * 14, 84))
                Text(words).ink(.caption, .dim).monospacedDigit().contentTransition(.numericText()).fixedSize()
            }
            .transition(.swap)
        case .asks: Text("Waiting for you").ink(.caption, weight: .medium, color: Lamp.amber).transition(.swap)
        case .done: Tick(size: 12, color: Lamp.green, drawsIn: false).transition(.swap)
        case .failed: Text("Couldn’t finish").ink(.caption, weight: .medium, color: Lamp.redSoft).transition(.swap)
        case .stopped: Text("Stopped").ink(.caption, weight: .medium, .dim).transition(.swap)
        case .blue(let words): Text(words).ink(.caption, weight: .medium, color: Lamp.blue).transition(.swap)
        case .word(let words, let amber):
            Text(words).ink(.caption, weight: .medium, color: amber ? Lamp.amber : Tone.textDim).transition(.swap)
        case .none: EmptyView()
        }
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
