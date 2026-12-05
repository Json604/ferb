// FERB outside its app: the Live Activity on the lock screen and in the Dynamic Island (the redesign's re.phone.island and
// re.phone.lock; kb APP-1192, PH-G9). The app starts and updates it while it runs or is in the background, from what the
// Mac's status already says (the running tasks, the open questions); the widget extension (apps/ios/Activity) only
// draws it. Keeping it current with the app closed waits on stage 5's push (PHN-421). Never in it: a live picture
// (PHN-454), a hidden value, or the words of FERB's own money, deletion and account-security checks while they must not
// show on the lock screen (PHN-422).

#if os(iOS)
import ActivityKit
import AppIntents
import SwiftUI

public struct FerbActivityAttributes: ActivityAttributes {
    public init() {}

    /// What the island and the lock-screen card show now.
    public struct ContentState: Codable, Hashable, Sendable {
        public enum Look: String, Codable, Hashable, Sendable {
            /// A task works: its name, the count and the track, its live line, Stop.
            case running
            /// A routine question: its words and its answers.
            case asks
            /// A question whose words or Yes need FERB: "Needs you", answered in the app (Face ID), no buttons there.
            case inApp
            /// One of FERB's own checks while its words must not show on the lock screen (PHN-422).
            case hidden
            /// It ended: a soft green with what was done.
            case done
            /// It couldn't finish: why, in one sentence.
            case failed
        }
        public var look: Look
        public var taskId: String?
        /// The task's name ("A table for Thursday").
        public var name: String
        public var step: Int?
        public var steps: Int?
        /// The live line in code's words, while it works.
        public var line: String?
        public var sites: [String]
        public var approvalId: String?
        /// The question's words; nil when the lock screen must not say them.
        public var question: String?
        public var why: String?
        /// A routine question's answers, the likely one first.
        public var answers: [String]
        /// The words under the answers: what asks for the phone's unlock first (PHN-854).
        public var unlockNote: String?
        /// PHN-854: which answers are a plain No, the only ones that go from the lock screen without the unlock; any
        /// other answer opens it first. Missing (a card from an older build) counts as none.
        public var goesAtOnce: [Bool]?
        /// Done: what was done ("Booked"); failed: why it couldn't.
        public var verb: String?
        public var sending: Bool

        public init(look: Look, taskId: String? = nil, name: String, step: Int? = nil, steps: Int? = nil, line: String? = nil,
                    sites: [String] = [], approvalId: String? = nil, question: String? = nil, why: String? = nil,
                    answers: [String] = [], unlockNote: String? = nil, goesAtOnce: [Bool]? = nil, verb: String? = nil,
                    sending: Bool = false) {
            self.look = look
            self.taskId = taskId
            self.name = name
            self.step = step
            self.steps = steps
            self.line = line
            self.sites = sites
            self.approvalId = approvalId
            self.question = question
            self.why = why
            self.answers = answers
            self.unlockNote = unlockNote
            self.goesAtOnce = goesAtOnce
            self.verb = verb
            self.sending = sending
        }

        /// "2 of 4", when the count is known.
        public var count: String? {
            guard let step, let steps, steps > 0 else { return nil }
            return "\(min(step, steps)) of \(steps)"
        }

        /// The answer at `index` goes without the phone's unlock: only a plain No (PHN-854).
        public func goesAtOnce(_ index: Int) -> Bool { goesAtOnce.map { index < $0.count && $0[index] } ?? false }
    }
}

/// What a press in the island or on the lock screen asks the app to do; the app sets the handler as it starts (the
/// intents run in the app's process).
@MainActor
public enum FerbActivityActions {
    public static var stop: ((String?) async -> Void)?
    public static var answer: ((String, String) async -> Void)?
}

/// Stop, from the island or the locked phone: no unlock (PHN-125 lets a locked connection stop FERB).
public struct FerbActivityStop: LiveActivityIntent {
    public static let title: LocalizedStringResource = "Stop"
    public static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed
    @Parameter(title: "Task") public var taskId: String?
    public init() {}
    public init(taskId: String?) { self.taskId = taskId }
    public func perform() async throws -> some IntentResult {
        await FerbActivityActions.stop?(taskId)
        return .result()
    }
}

/// An answer to a routine question. Every answer but the plain No asks for the phone's unlock first (PHN-854).
public struct FerbActivityAnswer: LiveActivityIntent {
    public static let title: LocalizedStringResource = "Answer"
    public static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    @Parameter(title: "Question") public var approvalId: String
    @Parameter(title: "Answer") public var answer: String
    public init() {}
    public init(approvalId: String, answer: String) { self.approvalId = approvalId; self.answer = answer }
    public func perform() async throws -> some IntentResult {
        await FerbActivityActions.answer?(approvalId, answer)
        return .result()
    }
}

/// The plain No: it goes at once, locked or not.
public struct FerbActivityDecline: LiveActivityIntent {
    public static let title: LocalizedStringResource = "No"
    public static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed
    @Parameter(title: "Question") public var approvalId: String
    @Parameter(title: "Answer") public var answer: String
    public init() {}
    public init(approvalId: String, answer: String) { self.approvalId = approvalId; self.answer = answer }
    public func perform() async throws -> some IntentResult {
        await FerbActivityActions.answer?(approvalId, answer)
        return .result()
    }
}

// MARK: The lock screen (re.phone.lock `LiveCard`)

/// FERB's Live Activity on the lock screen: FERB's dark card while it runs, a deep amber tint with white words while it
/// asks, the result itself when it ends. No clock and no elapsed time: the count and the live line are the progress.
public struct FerbLiveCard: View {
    let state: FerbActivityAttributes.ContentState
    public init(_ state: FerbActivityAttributes.ContentState) { self.state = state }

    private var tint: CardTint {
        switch state.look {
        case .asks, .hidden, .inApp: return .asking
        case .failed: return .failed
        default: return .none
        }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch state.look {
            case .running:
                head(state.name, mood: .working) {
                    if let count = state.count { Text(count).phone(.caption, PhoneTone.onFerbDim).monospacedDigit() }
                }
                if let step = state.step, let steps = state.steps, steps > 0 { PhoneTrack(step: step, of: steps) }
                // No live picture: the preview never goes into a notification or a Live Activity (PHN-454).
                if let line = state.line { PhoneLiveLine(line) }
                HStack(spacing: 8) {
                    if !state.sites.isEmpty {
                        Text(state.sites.count > 3 ? "\(state.sites.count) sites" : state.sites.joined(separator: " · "))
                            .phone(.caption, PhoneTone.onFerbDim).lineLimit(1)
                    }
                    Spacer()
                    Button(intent: FerbActivityStop(taskId: state.taskId)) {
                        VerbPill("Stop", symbol: "stop.fill", look: .quiet)
                    }
                    .buttonStyle(.plain)
                }
            case .asks:
                VStack(alignment: .leading, spacing: 10) {
                    Text("Needs you").phone(.caption, CardTint.asking.phoneAccent)
                    Text(state.question ?? "FERB has a question").phone(.heading, .white).fixedSize(horizontal: false, vertical: true)
                    if let why = state.why { Text(why).phone(.note, CardTint.asking.phoneInkDim).fixedSize(horizontal: false, vertical: true) }
                    answers
                    if let note = state.unlockNote { Text(note).phone(.caption, CardTint.asking.phoneInkDim) }
                }
            case .inApp:
                head("FERB has a question", mood: .asking) { EmptyView() }
                if let q = state.question { Text(q).phone(.heading, .white).fixedSize(horizontal: false, vertical: true) }
                HStack(spacing: 8) {
                    Image(systemName: "faceid").font(.system(size: 14, weight: .semibold)).foregroundStyle(CardTint.asking.phoneInkDim)
                    Text("Needs Face ID. Tap to answer it in FERB.").phone(.note, CardTint.asking.phoneInkDim)
                }
            case .hidden:
                head("FERB has a check for you", mood: .asking) { EmptyView() }
                HStack(spacing: 8) {
                    Image(systemName: "faceid").font(.system(size: 14, weight: .semibold)).foregroundStyle(CardTint.asking.phoneInkDim)
                    Text("Unlock your phone to see it.").phone(.note, CardTint.asking.phoneInkDim)
                }
            case .done:
                head(state.name, mood: .done) {
                    Text(state.verb ?? "Done").phone(.caption, Lamp.green)
                }
            case .failed:
                head(state.name, mood: .failed) {
                    Text("Couldn’t finish").phone(.caption, CardTint.failed.phoneAccent)
                }
                if let why = state.verb { Text(why).phone(.body, .white).fixedSize(horizontal: false, vertical: true) }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack {
                PhoneRadius.shape(PhoneRadius.card).fill(.black)
                PhoneRadius.shape(PhoneRadius.card).fill(tint.phoneWash)
            }
        }
    }

    @ViewBuilder private var answers: some View {
        if let id = state.approvalId, !state.answers.isEmpty {
            HStack(spacing: 8) {
                ForEach(Array(state.answers.enumerated()), id: \.offset) { index, answer in
                    if !state.goesAtOnce(index) {
                        Button(intent: FerbActivityAnswer(approvalId: id, answer: answer)) {
                            VerbPill(answer, look: index == 0 ? .main : .quiet,
                                     phase: index == 0 && state.sending ? .working("Saving it") : .idle, grows: index == 0)
                                .opacity(index > 0 && state.sending ? 0.45 : 1)
                        }
                        .buttonStyle(.plain)
                    } else {
                        Button(intent: FerbActivityDecline(approvalId: id, answer: answer)) {
                            VerbPill(answer, look: .quiet).opacity(state.sending ? 0.45 : 1)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func head<Trailing: View>(_ title: String, mood: Mood, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 10) {
            FerbMark(size: 24)
            Text(title).phone(.strong, .white).lineLimit(1)
            Spacer(minLength: 6)
            trailing()
        }
    }
}

// MARK: The Dynamic Island (re.phone.island `IslandLayer`)

/// The compact island's left: the amber lamp while it works or asks, the green tick when done.
public struct FerbIslandLeading: View {
    let state: FerbActivityAttributes.ContentState
    public init(_ state: FerbActivityAttributes.ContentState) { self.state = state }
    public var body: some View {
        switch state.look {
        case .done: Tick(size: 13, color: Lamp.green)
        case .failed: LampDot(color: Lamp.red, size: 9)
        default: LampDot(color: PhoneTone.amber, size: 9)
        }
    }
}

/// The compact island's right: "2 of 4" while it works; a routine question's first words in amber, or "Needs you" for
/// one answered in FERB; what was done in green.
public struct FerbIslandTrailing: View {
    let state: FerbActivityAttributes.ContentState
    public init(_ state: FerbActivityAttributes.ContentState) { self.state = state }
    public var body: some View {
        switch state.look {
        case .running:
            Text(state.count ?? "").font(PhoneInk.label.font).monospacedDigit().foregroundStyle(.white)
                .contentTransition(.numericText())
        case .asks:
            Text(state.question ?? "Needs you").font(PhoneInk.label.font).foregroundStyle(PhoneTone.amber).lineLimit(1)
                .minimumScaleFactor(0.85).frame(maxWidth: 160)
        case .inApp, .hidden:
            Text("Needs you").font(PhoneInk.label.font).foregroundStyle(PhoneTone.amber).lineLimit(1)
        case .done:
            Text(state.verb ?? "Done").font(PhoneInk.label.font).foregroundStyle(Lamp.green).lineLimit(1)
        case .failed:
            Text("Couldn’t finish").font(PhoneInk.label.font).foregroundStyle(CardTint.failed.phoneAccent).lineLimit(1)
        }
    }
}

/// The island pressed and held: the routine question with its answers, one answered in FERB, or the running task with
/// its track, live line and Stop. No live picture (PHN-454).
public struct FerbIslandExpanded: View {
    let state: FerbActivityAttributes.ContentState
    public init(_ state: FerbActivityAttributes.ContentState) { self.state = state }
    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch state.look {
            case .asks, .inApp, .hidden:
                HStack(spacing: 8) {
                    LampDot(color: PhoneTone.amber, size: 8)
                    Text("Needs you").font(PhoneInk.caption.font).foregroundStyle(PhoneTone.amber)
                    Spacer()
                }
                Text(state.look == .hidden ? "FERB has a check for you" : state.question ?? "FERB has a question")
                    .phone(.heading, .white).fixedSize(horizontal: false, vertical: true).padding(.top, 6)
                Spacer(minLength: 10)
                if state.look == .asks, let id = state.approvalId, state.answers.count >= 2 {
                    HStack(spacing: 8) {
                        Button(intent: FerbActivityAnswer(approvalId: id, answer: state.answers[0])) {
                            VerbPill(state.answers[0], look: .main, phase: state.sending ? .working("Saving it") : .idle, grows: true)
                        }
                        .buttonStyle(.plain)
                        let second = VerbPill(state.answers[1], look: .quiet).opacity(state.sending ? 0.45 : 1)
                        if state.goesAtOnce(1) {
                            Button(intent: FerbActivityDecline(approvalId: id, answer: state.answers[1])) { second }
                                .buttonStyle(.plain)
                        } else {
                            Button(intent: FerbActivityAnswer(approvalId: id, answer: state.answers[1])) { second }
                                .buttonStyle(.plain)
                        }
                    }
                } else {
                    HStack(spacing: 8) {
                        Image(systemName: "faceid").font(.system(size: 14, weight: .semibold)).foregroundStyle(PhoneTone.onFerbDim)
                        Text("Needs Face ID. Tap to answer it in FERB.").phone(.note, PhoneTone.onFerbDim)
                    }
                }
            case .running:
                HStack {
                    HStack(spacing: 8) {
                        LampDot(color: PhoneTone.amber, size: 8)
                        Text("Working").font(PhoneInk.caption.font).foregroundStyle(PhoneTone.onFerbDim)
                    }
                    Spacer()
                    if let count = state.count { Text(count).font(PhoneInk.caption.font).monospacedDigit().foregroundStyle(PhoneTone.onFerbDim) }
                }
                Text(state.name).phone(.heading, .white).lineLimit(2).padding(.top, 6)
                if let step = state.step, let steps = state.steps, steps > 0 { PhoneTrack(step: step, of: steps).padding(.top, 10) }
                Spacer(minLength: 10)
                HStack(spacing: 10) {
                    if let line = state.line { PhoneLiveLine(line) }
                    Spacer(minLength: 0)
                    Button(intent: FerbActivityStop(taskId: state.taskId)) { StopButton() }.buttonStyle(.plain)
                }
            case .done:
                HStack(spacing: 8) {
                    Tick(size: 13, color: Lamp.green)
                    Text(state.verb ?? "Done").font(PhoneInk.caption.font).foregroundStyle(Lamp.green)
                    Spacer()
                }
                Text(state.name).phone(.heading, .white).lineLimit(2).padding(.top, 6)
            case .failed:
                Text(state.name).phone(.heading, .white).lineLimit(2)
                if let why = state.verb { Text(why).phone(.note, PhoneTone.onFerbDim).padding(.top, 6) }
            }
        }
        .padding(.horizontal, 6)
    }
}
#endif
