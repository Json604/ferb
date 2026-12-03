import SwiftUI

// Everything the owner presses, switches or types into on the Mac. One rule runs through all of it:
// the control answers the hand first (it brightens under the pointer, sinks under the press), and then says
// what happened in its own place (its label becomes the work, then the result).
//
// In FERB's notch panels SwiftUI's hover never fires, so every control here hovers through the AppKit hover source
// (`ferbHover`, Hover.swift), which works in the panels and the window alike.

// MARK: Buttons

/// How much a button matters. One primary per surface at most.
public enum ButtonRank {
    /// The one obvious next step: solid ivory.
    case primary
    /// Everything else that acts.
    case regular
    /// Acts that should not draw the eye: words only until hovered.
    case quiet
    /// Removes or stops something for good.
    case destructive
}

public struct FerbButtonStyle: ButtonStyle {
    public var rank: ButtonRank
    public var compact: Bool
    /// Fills the width it is given (a card's full-width answer).
    public var wide: Bool

    public init(_ rank: ButtonRank = .regular, compact: Bool = false, wide: Bool = false) {
        self.rank = rank
        self.compact = compact
        self.wide = wide
    }

    public func makeBody(configuration: Configuration) -> some View {
        Face(rank: rank, compact: compact, wide: wide, pressed: configuration.isPressed) { configuration.label }
    }

    struct Face<Label: View>: View {
        let rank: ButtonRank
        let compact: Bool
        let wide: Bool
        let pressed: Bool
        @ViewBuilder var label: Label
        @State private var hovered = false
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            label
                .font(.system(size: compact ? 11 : 12, weight: .medium))
                .lineLimit(1)
                .foregroundStyle(ink)
                .padding(.horizontal, compact ? Space.s : Space.m)
                .frame(maxWidth: wide ? .infinity : nil)
                .frame(minHeight: compact ? Metric.controlCompact : Metric.control)
                .background(fill, in: Radius.shape(compact ? Radius.chip : Radius.control))
                .contentShape(Radius.shape(Radius.control))
                .opacity(enabled ? 1 : 0.4)
                .sinks(pressed)
                .animation(Motion.hover, value: hovered)
                .ferbHover(pointing: enabled, label: "button") { hovered = $0 && enabled }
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

public extension ButtonStyle where Self == FerbButtonStyle {
    static func ferb(_ rank: ButtonRank = .regular, compact: Bool = false, wide: Bool = false) -> FerbButtonStyle {
        FerbButtonStyle(rank, compact: compact, wide: wide)
    }
}

/// What a button that starts something is doing. The button itself reports it, where the eye already is.
public enum ActionPhase: Equatable {
    case idle
    /// The words say what is happening ("Checking…"), with the spinner after them (APP-718).
    case working(String)
    /// Said for a moment, then the button rests again.
    case done(String)
    /// Stays until pressed again.
    case failed(String)
}

/// A button whose label becomes its own progress and then its own result. It never goes dead and grey while it
/// works: it says what it is doing.
public struct ActionButton: View {
    public var title: String
    public var phase: ActionPhase
    public var rank: ButtonRank
    public var compact: Bool
    public var action: () -> Void

    public init(_ title: String, phase: ActionPhase = .idle, rank: ButtonRank = .regular, compact: Bool = false,
                action: @escaping () -> Void = {}) {
        self.title = title
        self.phase = phase
        self.rank = rank
        self.compact = compact
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            ZStack {
                switch phase {
                case .idle:
                    Text(title).transition(.swap)
                case .working(let words):
                    HStack(spacing: 6) {
                        Text(words)
                        Spinner(size: compact ? 9 : 10, color: rank == .primary ? Tone.ink0 : Tone.text)
                    }
                    .transition(.swap)
                case .done(let words):
                    HStack(spacing: 5) {
                        Tick(size: compact ? 9 : 10, color: rank == .primary ? Tone.ink0 : Lamp.green)
                        Text(words)
                    }
                    .transition(.swap)
                case .failed(let words):
                    Text(words).foregroundStyle(rank == .primary ? Tone.ink0 : Lamp.redSoft).transition(.swap)
                }
            }
            .animation(Motion.quick, value: phase)
        }
        .buttonStyle(.ferb(rank, compact: compact))
        .allowsHitTesting(!isWorking)
        .animation(Motion.move, value: phase)
    }

    private var isWorking: Bool {
        if case .working = phase { return true }
        return false
    }
}

/// A round button that is only a symbol: close, send, stop, reply.
public struct IconButton: View {
    public var symbol: String
    public var label: String
    public var size: CGFloat
    public var filled: Bool
    public var tint: Color?
    public var action: () -> Void
    @State private var hovered = false
    @State private var pressed = false

    public init(_ symbol: String, label: String, size: CGFloat = 24, filled: Bool = false, tint: Color? = nil,
                action: @escaping () -> Void = {}) {
        self.symbol = symbol
        self.label = label
        self.size = size
        self.filled = filled
        self.tint = tint
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.46, weight: .semibold))
                .foregroundStyle(tint != nil && filled ? Tone.ink0 : (hovered ? Tone.text : Tone.textDim))
                .frame(width: size, height: size)
                .background((tint ?? Tone.text).opacity(filled ? (tint != nil ? (hovered ? 1 : 0.92) : (hovered ? 0.17 : 0.08)) : (hovered ? 0.08 : 0)),
                            in: Circle())
                .contentShape(Circle().inset(by: -4))
        }
        .buttonStyle(SinkOnly())
        .ferbHover(pointing: true) { hovered = $0 }
        .animation(Motion.hover, value: hovered)
        .help(label)
        .accessibilityLabel(label)
    }
}

/// A press that sinks and nothing else, for custom faces.
public struct SinkOnly: ButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label.sinks(configuration.isPressed)
    }
}

/// Anything clickable that is not a button face: a file chip, a row, a link. It brightens one step and shows
/// the hand (APP-753, APP-779). Nothing opens on hover.
public struct Hoverable<Content: View>: View {
    public var radius: CGFloat
    public var rest: Color
    public var action: () -> Void
    @ViewBuilder public var content: (Bool) -> Content
    @State private var hovered = false

    public init(radius: CGFloat = Radius.inner, rest: Color = Tone.fill1, action: @escaping () -> Void = {},
                @ViewBuilder content: @escaping (Bool) -> Content) {
        self.radius = radius
        self.rest = rest
        self.action = action
        self.content = content
    }

    public var body: some View {
        Button(action: action) {
            content(hovered)
                .background(hovered ? Tone.fill3 : rest, in: Radius.shape(radius))
                .contentShape(Radius.shape(radius))
        }
        .buttonStyle(SinkOnly())
        .ferbHover(pointing: true) { hovered = $0 }
        .animation(Motion.hover, value: hovered)
    }
}

// MARK: Switch, choice, field

/// A switch, shaped and sized as the Mac's small switch is, in the owner's blue. FERB draws its own because the
/// Mac's switch turns grey in a window that is not the key window, and FERB's panels never are.
public struct FerbSwitch: View {
    @Binding public var isOn: Bool
    public var label: String
    @State private var hovered = false

    public init(_ label: String = "", isOn: Binding<Bool>) {
        self.label = label
        self._isOn = isOn
    }

    public var body: some View {
        Button { withAnimation(Motion.panel) { isOn.toggle() } } label: {
            Capsule().fill(isOn ? Lamp.blue : (hovered ? Tone.fill3 : Tone.fill2))
                .frame(width: 34, height: 20)
                .overlay(alignment: isOn ? .trailing : .leading) {
                    Circle().fill(.white).frame(width: 16, height: 16).padding(2).shadow(color: .black.opacity(0.25), radius: 1.5, y: 1)
                }
                .contentShape(Rectangle().inset(by: -4))
        }
        .buttonStyle(SinkOnly())
        .ferbHover(pointing: true) { hovered = $0 }
        .animation(Motion.hover, value: hovered)
        .accessibilityLabel(label)
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityAddTraits(.isToggle)
    }
}

/// One of a few: the chosen one is a lighter piece that slides between them, so the eye follows the change.
public struct Choice: View {
    public var options: [String]
    @Binding public var selection: String
    @Namespace private var space
    @Calm private var calm

    public init(_ options: [String], selection: Binding<String>) {
        self.options = options
        self._selection = selection
    }

    public var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                Button { withAnimation(calm ? Motion.quick : Motion.panel) { selection = option } } label: {
                    Text(option)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(option == selection ? Tone.text : Tone.textDim)
                        .padding(.horizontal, Space.m)
                        .frame(minHeight: Metric.control - 4)
                        .background {
                            if option == selection {
                                Radius.shape(Radius.control - 2).fill(Tone.fill3).matchedGeometryEffect(id: "thumb", in: space)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .pointingHand()
            }
        }
        .padding(2)
        .background(Tone.fill1, in: Radius.shape(Radius.control))
    }
}

/// A menu that looks like FERB's buttons and opens the Mac's own menu.
public struct MenuPicker: View {
    public var options: [String]
    @Binding public var selection: String
    @State private var hovered = false

    public init(_ options: [String], selection: Binding<String>) {
        self.options = options
        self._selection = selection
    }

    public var body: some View {
        Menu {
            ForEach(options, id: \.self) { option in
                Button(option) { selection = option }
            }
        } label: {
            HStack(spacing: 6) {
                Text(selection).font(.system(size: 12, weight: .medium)).foregroundStyle(Tone.text)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(Tone.textFaint)
            }
            .padding(.horizontal, Space.m)
            .frame(minHeight: Metric.control)
            .background(hovered ? Tone.fill3 : Tone.fill1, in: Radius.shape(Radius.control))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .fixedSize()
        .ferbHover { hovered = $0 }
        .animation(Motion.hover, value: hovered)
    }
}

/// A text field: a soft fill, no bezel (APP-896). Focus brightens the fill and draws one quiet ring in the
/// owner's blue, so the keyboard's place is never in doubt.
public struct FerbField: View {
    public var placeholder: String
    @Binding public var text: String
    public var secure: Bool
    public var mono: Bool
    /// Shown under the field in red, in plain words.
    public var problem: String?
    @FocusState private var focused: Bool

    public init(_ placeholder: String, text: Binding<String>, secure: Bool = false, mono: Bool = false, problem: String? = nil) {
        self.placeholder = placeholder
        self._text = text
        self.secure = secure
        self.mono = mono
        self.problem = problem
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Group {
                if secure { SecureField("", text: $text, prompt: prompt) } else { TextField("", text: $text, prompt: prompt) }
            }
            .textFieldStyle(.plain)
            .font(.system(size: 13, design: mono ? .monospaced : .default))
            .foregroundStyle(Tone.text)
            .focused($focused)
            .padding(.horizontal, Space.s)
            .frame(minHeight: Metric.control)
            .background(focused ? Tone.fill2 : Tone.fill1, in: Radius.shape(Radius.control))
            .overlay(Radius.shape(Radius.control).strokeBorder((problem ?? "").isEmpty == false ? Lamp.red.opacity(0.8) : Lamp.blue.opacity(focused ? 0.7 : 0), lineWidth: 1.5))
            .animation(Motion.hover, value: focused)
            if let problem, !problem.isEmpty {
                Text(problem).ink(.caption, color: Lamp.redSoft).transition(.arrive)
            }
        }
        .animation(Motion.enter, value: problem)
    }

    private var prompt: Text { Text(placeholder).foregroundColor(Tone.textFaint) }
}

// MARK: Small pieces

/// A key as the keyboard shows it.
public struct Keycap: View {
    public var key: String
    public init(_ key: String) { self.key = key }
    public var body: some View {
        Text(key)
            .font(.system(size: 11, weight: .medium, design: .rounded))
            .foregroundStyle(Tone.text)
            .padding(.horizontal, 6)
            .frame(minWidth: 22, minHeight: 20)
            .background(Tone.fill2, in: Radius.shape(Radius.chip))
    }
}

/// A small word on a quiet capsule: a status under a bubble, a count, "+3".
public struct Tag: View {
    public var text: String
    public var color: Color
    public init(_ text: String, color: Color = Tone.textDim) {
        self.text = text
        self.color = color
    }
    public var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .frame(minHeight: 16)
            .background(Tone.fill1, in: Capsule())
    }
}

/// "Saved", said beside the thing that was saved, then gone. Every setting answers this way.
public struct SavedNote: View {
    public var shown: Bool
    public var words: String
    public init(shown: Bool, words: String = "Saved") {
        self.shown = shown
        self.words = words
    }
    public var body: some View {
        HStack(spacing: 4) {
            Tick(size: 9, color: Lamp.green)
            Text(words).ink(.caption, .dim)
        }
        .opacity(shown ? 1 : 0)
        .offset(x: shown ? 0 : 4)
        .animation(shown ? Motion.enter : Motion.exit, value: shown)
        .accessibilityHidden(!shown)
    }
}

/// Something went wrong, said in plain words where it happened, with the way out beside it.
public struct Problem: View {
    public var words: String
    public var action: String?
    public var onAction: () -> Void
    public init(_ words: String, action: String? = nil, onAction: @escaping () -> Void = {}) {
        self.words = words
        self.action = action
        self.onAction = onAction
    }
    public var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            Text(words).ink(.note, color: Lamp.redSoft).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: Space.s)
            if let action {
                Button(action, action: onAction).buttonStyle(.ferb(.regular, compact: true))
            }
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, Space.s)
        .background(Lamp.red.opacity(0.14), in: Radius.shape(Radius.inner))
    }
}
