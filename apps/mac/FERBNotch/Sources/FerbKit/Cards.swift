import SwiftUI

// Cards: work in parts, what FERB made, and what FERB asks. A card is one rounded surface. Its whole colour
// says its state (amber asks, red failed, blue paused); there are no stripes and no leading state icons
// (APP-621, APP-628). Inside a card, parts are separated by hairlines, never boxed (PHN-737).

// MARK: Work in parts

/// One part of a request, as its row in the card (APP-718). The words say what the step is doing; the spinner
/// sits after them; the row's own live picture sits at its end (APP-888).
public struct PartRow<Picture: View>: View {
    public var title: String
    public var state: StepMark
    /// Code's words: "Waiting for the page to load", "Checking the result", "Trying again".
    public var line: String?
    /// Sub-steps of this part, from two on (APP-1159).
    public var steps: [Step]
    /// The part's answer, once it has one (PHN-733).
    public var answer: String?
    @ViewBuilder public var picture: Picture

    public init(_ title: String, _ state: StepMark, line: String? = nil, steps: [Step] = [], answer: String? = nil,
                @ViewBuilder picture: () -> Picture = { EmptyView() }) {
        self.title = title
        self.state = state
        self.line = line
        self.steps = steps
        self.answer = answer
        self.picture = picture()
    }

    public var body: some View {
        HStack(alignment: .top, spacing: Space.s) {
            VStack(alignment: .leading, spacing: Space.xs) {
                HStack(spacing: 6) {
                    Text(title).ink(.strong, state == .waiting || state == .skipped ? .dim : .primary)
                    if state == .done { Tick(size: 10, color: Lamp.green).transition(.swap) }
                }
                if let line, state != .done {
                    switch state {
                    case .running: LiveLine(line)
                    case .failed: Text(line).ink(.caption, color: Lamp.redSoft).fixedSize(horizontal: false, vertical: true)
                    case .asks: Text(line).ink(.caption, color: Lamp.amber)
                    default: Text(line).ink(.caption, .faint)
                    }
                }
                if steps.count >= 2 { StepList(steps).padding(.top, 2) }
                if let answer {
                    Text(answer).ink(.note, .dim).lineSpacing(1.5).fixedSize(horizontal: false, vertical: true).transition(.arrive)
                }
            }
            Spacer(minLength: 0)
            picture
        }
        .padding(.vertical, Space.s + 2)
        .animation(Motion.move, value: state)
    }
}

/// A request in parts: one card, a hairline between the parts, the count and track at its head.
public struct PartsCard<Rows: View>: View {
    public var title: String
    public var states: [StepMark]
    public var tint: CardTint
    @ViewBuilder public var rows: Rows

    public init(_ title: String, states: [StepMark], tint: CardTint = .none, @ViewBuilder rows: () -> Rows) {
        self.title = title
        self.states = states
        self.tint = tint
        self.rows = rows()
    }

    private var done: Int { states.filter { $0 == .done }.count }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Space.s) {
                Text(title).ink(.caption, .dim).lineLimit(1)
                Spacer(minLength: Space.s)
                if states.count > 1 {
                    StepTrack(states).frame(width: CGFloat(states.count) * 14)
                    Text(done == states.count ? "All \(states.count) done" : "\(done) of \(states.count)")
                        .ink(.caption, .dim).monospacedDigit().contentTransition(.numericText())
                }
            }
            .padding(.bottom, Space.xs)
            Divided { rows }
        }
        .padding(.horizontal, Space.m)
        .padding(.top, Space.s + 2)
        .padding(.bottom, 2)
        .background(tint.fill, in: Radius.shape(Radius.surface))
        .animation(Motion.enter, value: tint)
    }
}

/// Children one under another with a hairline between each two.
public struct Divided<Content: View>: View {
    @ViewBuilder public var content: Content
    public init(@ViewBuilder content: () -> Content) { self.content = content() }
    public var body: some View {
        _VariadicView.Tree(Root()) { content }
    }
    private struct Root: _VariadicView_MultiViewRoot {
        func body(children: _VariadicView.Children) -> some View {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(children.enumerated()), id: \.element.id) { index, child in
                    if index > 0 { Hairline() }
                    // An earlier row sits above a later one, so a menu that drops from a row covers the rows under it.
                    child.zIndex(Double(children.count - index))
                }
            }
        }
    }
}

/// The running work at the foot of the chat: up to two live pictures, "+N", and one live line (APP-900).
public struct WorkRow: View {
    public var line: String
    public var pictures: Int
    public var more: Int
    public var loaded: Bool

    public init(_ line: String, pictures: Int = 1, more: Int = 0, loaded: Bool = true) {
        self.line = line
        self.pictures = pictures
        self.more = more
        self.loaded = loaded
    }

    public var body: some View {
        HStack(spacing: Space.s) {
            HStack(spacing: -6) {
                ForEach(0..<min(pictures, 2), id: \.self) { index in
                    PreviewCircle(loaded: loaded) { MiniPage(tint: index == 0 ? Color(hex: 0x3D9BFF) : Color(hex: 0x34C759)) }
                }
            }
            if more > 0 { Tag("+\(more)") }
            LiveLine(line)
            Spacer(minLength: 0)
            Button("Stop") {}.buttonStyle(.ferb(.quiet, compact: true))
        }
    }
}

// MARK: Things FERB made

/// A thing FERB made or set: a reminder, an event, a note, a payment, a schedule. One layout for all of them,
/// so they read as one family: what it is, the thing, its details, what can be done with it.
public struct ThingCard<Trailing: View, Actions: View>: View {
    public var kind: String
    public var symbol: String
    public var title: String
    public var details: [String]
    public var tint: CardTint
    @ViewBuilder public var trailing: Trailing
    @ViewBuilder public var actions: Actions

    public init(kind: String, symbol: String, title: String, details: [String] = [], tint: CardTint = .none,
                @ViewBuilder trailing: () -> Trailing = { EmptyView() }, @ViewBuilder actions: () -> Actions = { EmptyView() }) {
        self.kind = kind
        self.symbol = symbol
        self.title = title
        self.details = details
        self.tint = tint
        self.trailing = trailing()
        self.actions = actions()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(alignment: .top, spacing: Space.s) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Image(systemName: symbol).font(.system(size: 10, weight: .semibold))
                        Text(kind).font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(Tone.textFaint)
                    Text(title).ink(.strong).fixedSize(horizontal: false, vertical: true)
                    ForEach(details, id: \.self) { Text($0).ink(.note, .dim).fixedSize(horizontal: false, vertical: true) }
                }
                Spacer(minLength: 0)
                trailing
            }
            actions
        }
        .card(tint)
    }
}

// MARK: What FERB asks

public enum AnswerPhase: Equatable {
    case waiting
    /// The owner pressed; the answer is on its way to FERB.
    case sending(String)
    /// Answered: the card rests and shows what was said.
    case answered(String)
    /// No longer needed.
    case gone(String)
}

/// A question (GATE-513): one question in plain words, why FERB asks, and the exact thing in a code box.
/// The whole card is amber while it waits. Once answered it lets go of the colour and keeps one line.
public struct QuestionCard<Extra: View>: View {
    public var question: String
    public var why: String?
    public var exact: String?
    public var yes: String
    public var no: String?
    public var phase: AnswerPhase
    @ViewBuilder public var extra: Extra

    public init(_ question: String, why: String? = nil, exact: String? = nil, yes: String = "Yes", no: String? = "No",
                phase: AnswerPhase = .waiting, @ViewBuilder extra: () -> Extra = { EmptyView() }) {
        self.question = question
        self.why = why
        self.exact = exact
        self.yes = yes
        self.no = no
        self.phase = phase
        self.extra = extra()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text(question).ink(.strong).fixedSize(horizontal: false, vertical: true)
            if phase == .waiting || isSending {
                if let why { Text(why).ink(.note, .dim).fixedSize(horizontal: false, vertical: true) }
                if let exact { CodeBox(exact) }
                extra
                HStack(spacing: Space.s) {
                    ActionButton(yes, phase: sendingWords.map { .working($0) } ?? .idle, rank: .primary)
                    if let no, !isSending { Button(no) {}.buttonStyle(.ferb(.regular)).transition(.opacity) }
                }
                .padding(.top, 2)
            } else if case .answered(let said) = phase {
                HStack(spacing: 5) {
                    Tick(size: 10, color: Tone.textDim)
                    Text(said).ink(.note, .dim)
                }
                .transition(.arrive)
            } else if case .gone(let why) = phase {
                Text(why).ink(.note, .faint).transition(.arrive)
            }
        }
        .card(phase == .waiting || isSending ? .asks : .none)
        .animation(Motion.move, value: phase)
    }

    private var isSending: Bool { sendingWords != nil }
    private var sendingWords: String? {
        if case .sending(let words) = phase { return words }
        return nil
    }
}

/// The exact thing a question is about: a command, an address, an amount. Selectable.
public struct CodeBox: View {
    public var text: String
    public init(_ text: String) { self.text = text }
    public var body: some View {
        Text(text)
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(Tone.text)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, Space.s)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.black.opacity(0.28), in: Radius.shape(Radius.inner))
    }
}

/// Something FERB couldn't do: the whole card red, what happened in one natural sentence, and the way on.
public struct FailureCard<Actions: View>: View {
    public var title: String
    public var reason: String
    @ViewBuilder public var actions: Actions

    public init(_ title: String, reason: String, @ViewBuilder actions: () -> Actions = { EmptyView() }) {
        self.title = title
        self.reason = reason
        self.actions = actions()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text(title).ink(.strong)
            Text(reason).ink(.note, color: Lamp.redSoft).fixedSize(horizontal: false, vertical: true)
            actions
        }
        .card(.failed)
    }
}

/// An alert from something FERB watches (APP-1105, APP-1152): it rises over the chat's foot, stays six seconds
/// in front of the owner, and is never saved into the chat.
public struct AlertToast: View {
    public var words: String
    public var count: Int
    public init(_ words: String, count: Int = 1) {
        self.words = words
        self.count = count
    }
    public var body: some View {
        HStack(spacing: Space.s) {
            LampDot(Lamp.amber, size: 7, glow: true)
            Text(words).ink(.note).lineLimit(2)
            Spacer(minLength: Space.s)
            if count > 1 { Tag("\(count) alerts") }
            IconButton("xmark", label: "Dismiss", size: 20)
        }
        .padding(.leading, Space.m)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .background(Tone.floating, in: Radius.shape(Radius.surface))
        .shadow(color: .black.opacity(0.4), radius: 14, y: 6)
    }
}

// MARK: Timers

/// A timer as Apple's Clock shows one (APP-762): a ring that drains, the time left in steady digits, and at the
/// end "Done" in the full ring with Stop and Repeat. Orange is the timer's own colour (APP-763).
public struct TimerCard: View {
    public var name: String
    public var remaining: String
    public var fraction: Double
    public var done: Bool

    public init(_ name: String, remaining: String, fraction: Double, done: Bool = false) {
        self.name = name
        self.remaining = remaining
        self.fraction = fraction
        self.done = done
    }

    public var body: some View {
        HStack(spacing: Space.m) {
            ZStack {
                ProgressRing(done ? 1 : fraction, tint: Lamp.orange, line: 3.5)
                Image(systemName: done ? "bell.fill" : "timer").font(.system(size: 13, weight: .semibold)).foregroundStyle(Lamp.orange)
                    .contentTransition(.symbolEffect(.replace))
            }
            .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 1) {
                Text(done ? "Done" : remaining)
                    .font(.system(size: 24, weight: .medium)).monospacedDigit().tracking(-0.3)
                    .foregroundStyle(done ? Lamp.orange : Tone.text)
                    .contentTransition(.numericText(countsDown: true))
                Text(name).ink(.note, .dim)
            }
            Spacer(minLength: 0)
            if done {
                HStack(spacing: 6) {
                    Button("Repeat") {}.buttonStyle(.ferb(.regular))
                    Button("Stop") {}.buttonStyle(.ferb(.primary))
                }
                .transition(.arrive)
            } else {
                IconButton("xmark", label: "Cancel timer", filled: true)
            }
        }
        .card(.none)
        .animation(Motion.move, value: done)
    }
}
