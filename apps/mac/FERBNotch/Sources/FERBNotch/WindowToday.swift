import AppKit
import SwiftUI
import NotchCore
import FerbKit

// Today (the redesign's re.window.today, T-1369): the window opens here. Three shelves, each drawn only when it has
// something: what needs the owner (answered right here, with the notch's own lines, keys and model calls), what is
// running, and what came back today; Stop everything and Resume FERB at the head of the page.

// MARK: - What Today shows

/// When the owner stopped everything and what it stopped (`ping`: `stopped_at`, `stopped_tasks`, `stopped_questions`),
/// for the stopped card's sentence (re.window.today, FERB is stopped).
struct StopFacts: Equatable {
    var at: Date?
    var tasks: Int?
    var questions: Int?

    init(at: Date? = nil, tasks: Int? = nil, questions: Int? = nil) {
        self.at = at
        self.tasks = tasks
        self.questions = questions
    }

    init?(_ reply: [String: Any]) {
        at = WindowTime.parse(reply["stopped_at"])
        tasks = (reply["stopped_tasks"] as? NSNumber)?.intValue
        questions = (reply["stopped_questions"] as? NSNumber)?.intValue
        if at == nil && tasks == nil && questions == nil { return nil }
    }

    /// "You stopped everything at 11:20: two tasks and the question waiting for you. Nothing new starts until you
    /// resume." Without FERB's facts, only the last sentence.
    static func sentence(_ facts: StopFacts?, now: Date = Date()) -> String {
        let rest = "Nothing new starts until you resume."
        guard let facts, let at = facts.at else { return rest }
        let when = Calendar.current.isDate(at, inSameDayAs: now) ? "at " + PlaceTime.clock(at) : PlaceTime.spoken(at)
        var what: [String] = []
        if let tasks = facts.tasks, tasks > 0 { what.append(PlaceCount.words(tasks) + (tasks == 1 ? " task" : " tasks")) }
        if let questions = facts.questions, questions > 0 {
            what.append(questions == 1 ? "the question waiting for you" : "the \(PlaceCount.words(questions)) questions waiting for you")
        }
        let stopped = what.isEmpty ? "" : ": " + what.joined(separator: " and ")
        return "You stopped everything \(when)\(stopped). " + rest
    }
}

/// One request at work, as the Running shelf shows it.
struct RunningRequest: Identifiable, Equatable {
    struct Steps: Equatable {
        var done: Int
        var total: Int
    }

    let id: String
    var title: String
    /// What it is doing now, in code's words (the notch's live line), or what it waits for.
    var line: String
    /// The daemon's state: planned, running, needs_user (it waits for the owner), paused.
    var status: String
    var steps: Steps?

    var waiting: Bool { status == "needs_user" }
    var paused: Bool { status == "paused" }
}

/// The next thing planned, as Today's last line names it.
struct PlannedNext: Equatable {
    let title: String
    let at: Date
}

/// Everything Today draws, read from the store and the notch (`TodayPage`), or set by a test.
struct TodayFacts {
    enum Phase: Equatable {
        /// FERB hasn't answered the list of requests yet: the shapes of what is coming.
        case loading
        case live
        /// FERB's background service isn't answering: the last known page, dimmed, with a calm line.
        case silent
    }

    var phase: Phase = .live
    var now = Date()
    var questions: [DaemonApproval] = []
    var running: [RunningRequest] = []
    var cameBack: [TaskHistoryRow] = []
    var next: PlannedNext?
    var stopped = false
    /// When he stopped everything and what that stopped, when FERB says (WN-G9).
    var stopFacts: StopFacts?
    var stopping = false
    /// When FERB last answered the list, said while it isn't answering.
    var asOf: Date?

    /// Nothing needs the owner, nothing runs and nothing came back.
    var quiet: Bool { questions.isEmpty && running.isEmpty && cameBack.isEmpty && !stopped && !stopping }

    /// The day in one sentence: "Thursday 3 December. One thing needs you; two are running."
    var subtitle: String {
        let day = now.formatted(.dateTime.weekday(.wide).day().month(.wide)) + "."
        if stopping { return day + " Stopping everything FERB is doing." }
        if stopped { return day + " FERB is stopped." }
        if phase == .loading || quiet { return day }
        let asks = questions.count, runs = running.count
        let needs = asks == 0 ? "Nothing needs you"
            : asks == 1 ? "One thing needs you" : PlaceCount.words(asks).capitalized + " things need you"
        if runs > 0 { return day + " \(needs); \(PlaceCount.words(runs)) \(runs == 1 ? "is" : "are") running." }
        if asks > 0 { return day + " \(needs)." }
        return day + " All done; nothing needs you."
    }

    /// Today from what FERB said: the requests (`tasks.list`), the notch's live lines by task id, the open questions,
    /// the reminders and schedules, and whether FERB is stopped.
    static func make(tasks: [TaskHistoryRow], live: [String: (status: String, line: String)] = [:],
                     questions: [DaemonApproval] = [], reminders: [ReminderRow] = [], schedules: [ScheduleRow] = [],
                     stopped: Bool = false, stopFacts: StopFacts? = nil, phase: Phase = .live, asOf: Date? = nil, now: Date = Date(),
                     calendar: Calendar = .current) -> TodayFacts {
        var facts = TodayFacts(phase: phase, now: now, questions: questions, stopped: stopped, stopFacts: stopFacts, asOf: asOf)
        // a request waiting for the owner's answer is on the Needs you shelf, not again under Running
        let asking = Set(questions.compactMap(\.taskID))
        facts.running = tasks.filter { PlaceRequest.isOngoing($0) && !asking.contains($0.id) }.map { row in
            let shown = live[row.id]
            let status = shown.map { ["needs_user", "paused"].contains($0.status) ? $0.status : row.status } ?? row.status
            let line = status == "needs_user" ? PlaceRequest.statusLine(status)
                : status == "paused" ? PlaceRequest.statusLine(status)
                : shown?.line ?? PlaceRequest.statusLine(status)
            return RunningRequest(id: row.id, title: row.name.isEmpty ? row.id : row.name, line: line, status: status,
                                  steps: row.steps.map { RunningRequest.Steps(done: $0.done, total: $0.total) })
        }
        facts.cameBack = tasks
            .filter { !PlaceRequest.isOngoing($0) && PlaceRequest.ended($0).map { calendar.isDate($0, inSameDayAs: now) } == true }
            .sorted { (PlaceRequest.ended($0) ?? .distantPast) > (PlaceRequest.ended($1) ?? .distantPast) }
        let week = calendar.date(byAdding: .day, value: 7, to: now) ?? now
        let planned = reminders.compactMap { row in row.at.map { PlannedNext(title: row.name, at: $0) } }
            + schedules.filter { $0.state == "active" }.compactMap { row in row.nextRun.map { PlannedNext(title: row.name, at: $0) } }
        facts.next = planned.filter { $0.at > now && $0.at < week }.min { $0.at < $1.at }
        return facts
    }
}

// MARK: - The page

/// Today drawn from its facts. Its actions are the store's and the notch's own calls.
struct TodayBoard: View {
    let facts: TodayFacts
    @ObservedObject var store: FERBWindowStore
    @ObservedObject var selection: FERBWindowSelection
    let notch: NotchModel?
    @State private var stoppingNow = false
    /// Stop everything's question while something runs (APP-1168).
    @State private var asking: PlaceConfirmation?
    /// The question the owner brought forward from the "Next" rows.
    @State private var chosen: String?

    private var shown: TodayFacts {
        var facts = facts
        facts.stopping = facts.stopping || stoppingNow
        return facts
    }

    private var silent: Bool { shown.phase == .silent }

    var body: some View {
        PlacePage("Today", shown.subtitle, trailing: { stopControl }) {
            VStack(alignment: .leading, spacing: Space.xl) {
                if !silent { WindowNotes(store: store) }
                switch shown.phase {
                case .loading: loading
                case .live where shown.quiet: quietDay
                default: shelves
                }
            }
            .animation(Motion.move, value: shown.questions.map(\.id))
            .animation(Motion.move, value: shown.running.map(\.id))
        }
        .overlay { PlaceConfirmLayer(asking: $asking) }
    }

    // MARK: Stop everything and Resume FERB

    /// Today's Stop everything / Resume FERB (the Tasks page's before), at the head of the page that shows what runs.
    /// The menu bar keeps its own.
    @ViewBuilder private var stopControl: some View {
        if shown.stopped {
            Button("Resume FERB") { Task { await store.resumeEverything() } }
                .buttonStyle(.ferb(.primary, compact: true))
        } else if shown.stopping {
            ActionButton("Stop everything", phase: .working("Stopping"), rank: .destructive, compact: true)
        } else if shown.phase == .live && !shown.quiet {
            Button("Stop everything") {
                // with something running it asks first: what runs stops and can't be picked up again (APP-1168);
                // with nothing running it only holds new work until Resume FERB
                if shown.running.isEmpty { stopEverything() } else { asking = Self.stopQuestion(stopEverything) }
            }
            .buttonStyle(.ferb(.destructive, compact: true))
        }
    }

    private func stopEverything() {
        stoppingNow = true
        Task {
            await store.stopEverything()
            stoppingNow = false
        }
    }

    /// Stop everything's question (APP-1168).
    static func stopQuestion(_ run: @escaping () -> Void) -> PlaceConfirmation {
        PlaceConfirmation(title: "Stop everything?",
                          message: "Every task running now stops, and FERB starts nothing new until you resume it.",
                          act: "Stop everything", keep: "Keep going") { run() }
    }

    // MARK: Shelves

    @ViewBuilder private var shelves: some View {
        if silent { PlaceWaitingLine(words: silentWords) }
        if shown.stopped {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("FERB is stopped").ink(.strong)
                Text(StopFacts.sentence(shown.stopFacts)).ink(.note, .dim).fixedSize(horizontal: false, vertical: true)
            }
            .card(.paused, padding: Space.m + 2)
            .transition(.arrive)
        }
        if !shown.questions.isEmpty { needsYou.opacity(silent ? 0.55 : 1).transition(.arrive) }
        if !shown.running.isEmpty { runningShelf.opacity(silent ? 0.55 : 1).transition(.arrive) }
        if !shown.cameBack.isEmpty { cameBackShelf.opacity(silent ? 0.55 : 1) }
        if let next = shown.next { laterLine(next) }
    }

    private var silentWords: String {
        guard let asOf = shown.asOf else { return "FERB isn’t answering. Today updates by itself when FERB is back" }
        return "FERB isn’t answering. This is how things stood at \(PlaceTime.clock(asOf)); it updates by itself when FERB is back"
    }

    // MARK: Needs you

    private var current: DaemonApproval? {
        shown.questions.first { $0.id == chosen } ?? shown.questions.first
    }

    @ViewBuilder private var needsYou: some View {
        let questions = shown.questions
        VStack(alignment: .leading, spacing: Space.s) {
            PlaceShelfHead("Needs you")
            if let current, let notch {
                let index = questions.firstIndex { $0.id == current.id } ?? 0
                TodayQuestion(notch: notch, approval: current,
                              count: questions.count > 1 ? (index + 1, questions.count) : nil, silent: silent)
                    .id(current.id)
                    .transition(.arrive)
                ForEach(Array(questions.enumerated()), id: \.element.id) { position, other in
                    if other.id != current.id { nextRow(other, position: position + 1, of: questions.count) }
                }
            }
        }
    }

    /// Another question waiting: one line; a click brings it forward.
    private func nextRow(_ approval: DaemonApproval, position: Int, of count: Int) -> some View {
        Hoverable(radius: Radius.inner, rest: Tone.fill1, action: { withAnimation(Motion.move) { chosen = approval.id } }) { _ in
            HStack(spacing: Space.s) {
                Text("Next").ink(.caption, weight: .medium, color: Lamp.amber)
                Text(approval.visibleReason).ink(.note, .dim).lineLimit(1)
                Spacer(minLength: Space.s)
                Text("\(position) of \(count)").ink(.caption, .faint).monospacedDigit()
            }
            .padding(.horizontal, Space.m)
            .frame(height: Metric.control + 4)
        }
        .disabled(silent)
        .accessibilityLabel("Next question: " + approval.visibleReason)
    }

    // MARK: Running

    private var runningShelf: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            PlaceShelfHead("Running")
            PlaceLedger {
                ForEach(shown.running) { request in
                    RunningRequestRow(request: request, notch: notch, silent: silent, stopping: shown.stopping,
                                      open: { open(request.id) },
                                      stop: { Task { await store.stopRequest(request.id) } })
                }
            }
        }
    }

    // MARK: Came back today

    private var cameBackShelf: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            PlaceShelfHead("Came back today") {
                Button("History") { selection.place = WindowPlace(section: .history) }
                    .buttonStyle(.ferb(.quiet, compact: true))
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: Space.s), GridItem(.flexible(), spacing: Space.s)],
                      alignment: .leading, spacing: Space.s) {
                ForEach(shown.cameBack) { row in
                    CameBackTile(row: row) { open(row.id) }
                }
            }
        }
    }

    /// What is still to come, in one quiet line: the way into the week.
    private func laterLine(_ next: PlannedNext) -> some View {
        let today = Calendar.current.isDate(next.at, inSameDayAs: shown.now)
        let day = CardTime.day(next.at, now: shown.now)
        let when = today ? "at " + PlaceTime.clock(next.at)
            : (day == "Tomorrow" ? "tomorrow" : day) + " at " + PlaceTime.clock(next.at)
        return HStack(spacing: Space.s) {
            Text(today ? "Later today:" : "Next in your week:").ink(.note, .faint)
            Text(next.title + (today ? " " : ", ") + when).ink(.note, .dim).lineLimit(1)
            Button("Week ahead") { selection.place = WindowPlace(section: .week) }
                .buttonStyle(.ferb(.quiet, compact: true))
        }
        .padding(.leading, Space.xs)
    }

    private func open(_ id: String) {
        withAnimation(Motion.enter) { selection.opened = OpenedRequest(taskID: id, from: .today) }
    }

    // MARK: A quiet day

    private var quietDay: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("Nothing needs you, and nothing is running.").ink(.title)
                Text("When you hand FERB something, it shows here in three shelves. Each one appears only when it has something in it.")
                    .ink(.body, .dim).fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: Space.s) {
                ghost("Needs you", "A question FERB has for you, answered right here with the same buttons the notch would show.")
                ghost("Running", "What FERB is doing now: its name, how far it is, and the page it’s looking at.")
                ghost("Came back today", "What FERB finished: a booking as a booking, a sent email as a letter, a payment as its amount.")
            }
            if let next = shown.next { laterLine(next) }
        }
    }

    private func ghost(_ name: String, _ words: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.l) {
            Text(name).ink(.strong, .dim).frame(width: 128, alignment: .leading)
            Text(words).ink(.note, .faint).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Space.l)
        .padding(.vertical, Space.m)
        .background(Tone.fill0, in: Radius.shape(Radius.surface))
    }

    // MARK: Loading

    private var loading: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            VStack(alignment: .leading, spacing: Space.s) {
                Skeleton(width: 80, height: 11).padding(.leading, Space.xs).padding(.vertical, 5)
                VStack(alignment: .leading, spacing: Space.m) {
                    Skeleton(width: 120, height: 9)
                    Skeleton(width: 380, height: 12)
                    Skeleton(width: 300, height: 9)
                    HStack(spacing: Space.s) {
                        Skeleton(width: 96, height: 28, radius: Radius.control)
                        Skeleton(width: 80, height: 28, radius: Radius.control)
                    }
                }
                .padding(Space.m)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Tone.fill1, in: Radius.shape(Radius.surface))
            }
            PlaceLoadingShelf(title: 64) {
                ForEach(0..<2, id: \.self) { index in
                    HStack(spacing: Space.m) {
                        Skeleton(width: Metric.previewCircle, height: Metric.previewCircle, radius: Metric.previewCircle / 2)
                        SkeletonRow(title: [200, 170][index], line: [260, 220][index])
                        Spacer()
                        Skeleton(width: 80, height: 9)
                    }
                    .padding(.vertical, Space.s + 2)
                }
            }
            VStack(alignment: .leading, spacing: Space.s) {
                Skeleton(width: 120, height: 11).padding(.leading, Space.xs).padding(.vertical, 5)
                HStack(spacing: Space.s) {
                    ForEach(0..<2, id: \.self) { _ in
                        HStack(spacing: Space.m) {
                            Skeleton(width: 40, height: 40, radius: Radius.inner)
                            SkeletonRow(title: 130, line: 180)
                            Spacer(minLength: 0)
                        }
                        .padding(Space.m)
                        .background(Tone.fill1, in: Radius.shape(Radius.surface))
                    }
                }
            }
        }
    }
}

// MARK: - A question, answered on Today

/// A question's key as the window takes it. Which key answers which question is `QuestionDock`'s (NotchCore), the one
/// rule the notch's composer reads too: Esc gives the safe answer, Return only a routine question's first answer and
/// never a hard-to-undo one, a digit one of three or more.
enum PlaceQuestion {
    static func shortcut(_ key: String?) -> KeyboardShortcut? {
        switch key {
        case nil: return nil
        case "↩": return .defaultAction
        case "esc": return .cancelAction
        case let digit?: return digit.count == 1 ? KeyboardShortcut(KeyEquivalent(Character(digit)), modifiers: []) : nil
        }
    }
}

/// The question on Today: the lines the notch draws, in its order (`cardLines`, PHN-855), in the composer's look (the
/// kit's AskComposer): the gateway's header, the task, the question with its basis, the task's reason, the payment page,
/// the detail, the exact thing, the evidence, the answers with their keys, what a Yes covers, and the typed box. Every
/// answer is the notch's own model call, and its keys are the notch's (`QuestionDock`), working only while its box isn't
/// being typed in.
struct TodayQuestion: View {
    @ObservedObject var notch: NotchModel
    let approval: DaemonApproval
    var count: (Int, Int)?
    var silent = false
    @State private var typed = ""
    @State private var evidenceOpen = false
    /// The owner answered here: the notch's line about that answer shows under it.
    @State private var answeredHere = false
    @FocusState private var typing: Bool

    private var lines: [QuestionLine] { approval.cardLines(context: notch.questionContext(approval)) }
    /// The answer pressed, here or on the notch's composer: the notch's own record of it.
    private var pressed: Int? { notch.dockPressed[approval.id] }
    private var sending: Bool { notch.isSending(approval) }
    private var keysLive: Bool { !typing && !sending && !silent }
    private var options: [String] { approval.isSecret ? [] : approval.options }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: Space.s) {
                    head
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in draw(line) }
                    if !options.isEmpty { answers.padding(.top, 2) }
                    if let note = lines.first(where: { $0.role == .note }) { AnswerNote(note.text) }
                }
                .padding(Space.m)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(CardTint.asks.fill)
                if lines.contains(where: { $0.role == .field }) { field }
            }
            .clipShape(Radius.shape(Radius.surface))
            .disabled(silent)
            if answeredHere, let problem = notch.promptError { Problem(problem).transition(.arrive) }
        }
        .animation(Motion.move, value: sending)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(lines.first { $0.role == .header }?.text ?? "FERB needs your answer")
    }

    private var head: some View {
        HStack(spacing: Space.s) {
            Text(lines.first { $0.role == .header }?.text ?? "FERB needs your answer")
                .ink(.caption, weight: .medium, color: Lamp.amber)
            Spacer(minLength: 0)
            if let count { Text("\(count.0) of \(count.1)").ink(.caption, .dim).monospacedDigit() }
        }
    }

    /// One line above the answers, as its role says.
    @ViewBuilder private func draw(_ line: QuestionLine) -> some View {
        switch line.role {
        case .fromTask:
            Tag("from the task")
        case .question:
            if approval.plainText {
                QuestionWords(line.text, basis: approval.basis).textSelection(.enabled)
            } else {
                MarkdownContent(line.text, size: Ink.strong.size).equatable()
            }
        case .why:
            // the lab's curly apostrophe; the shared card-lines fixture keeps its straight one
            Text(line.text.replacingOccurrences(of: "The task's ", with: "The task’s "))
                .ink(.note, .dim).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        case .picture:
            // re.ask.exact: the notch's small picture, opening larger in place (beside the receipt when there is one)
            if approval.thing == nil { QuestionPicture(model: notch, approval: approval) }
        case .review:
            MemoryReviewList(model: notch.memoryReview, compact: false)
        case .detail:
            if approval.plainText {
                Text(line.text).ink(.note, .dim).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            } else {
                MarkdownContent(line.text, size: Ink.note.size).equatable()
            }
        case .exact:
            if let thing = approval.thing {                // the exact thing drawn as itself, as on the notch
                ExactThingView(thing: thing, picture: approval.hasPicture
                                   ? AnyView(PaymentThumb(model: notch, pictures: notch.paymentPictures, approval: approval))
                                   : nil,
                               pictureProblem: approval.pictureProblem)
            } else {
                CodeBox(line.text)
            }
        case .evidence:
            Button { withAnimation(Motion.move) { evidenceOpen.toggle() } } label: {
                EvidenceFold(approval.evidence, open: evidenceOpen)
            }
            .buttonStyle(.plain)
        case .header, .basis, .option, .note, .field, .decline, .send, .context:
            // the head, the info icon, the answers and the box; the lab's composer on Today draws no task line
            // (re.window.today's AskComposer, APP-1192)
            EmptyView()
        }
    }

    // MARK: The answers

    /// One row of answers (never drawn twice, so each key is bound once).
    private var answers: some View {
        HStack(spacing: Space.s) { answerButtons }
    }

    @ViewBuilder private var answerButtons: some View {
        ForEach(Array(options.indices), id: \.self) { index in
            let label = approval.optionLabel(index)
            let key = QuestionDock.key(approval, index: index)
            if sending && pressed == index {
                // the answer's own working words ("Paying", e2 `progress_labels`, QU-G1), else its words with the spinner (WN-G13)
                ActionButton(label, phase: .working(approval.progressLabel(index) ?? label), rank: index == 0 ? .primary : .regular)
            } else {
                Button { choose(index) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(label)
                        if keysLive, let key { KeyHint(key, onIvory: index == 0) }
                    }
                }
                .buttonStyle(.ferb(index == 0 ? .primary : .regular))
                .keyboardShortcut(keysLive ? PlaceQuestion.shortcut(key) : nil)
                .disabled(sending)
            }
        }
    }

    /// The notch's own answer path (`dockChoose`: the pressed answer, then the question's RPC as its card always sent it).
    private func choose(_ index: Int) {
        guard !sending, !silent else { return }
        answeredHere = true
        notch.dockChoose(approval, index: index)
    }

    // MARK: The typed box

    private var placeholder: String { lines.first { $0.role == .field }?.text ?? "Or tell FERB what to do instead…" }
    private var decline: String? { lines.first { $0.role == .decline }?.text }
    private var sendWords: String { lines.first { $0.role == .send }?.text ?? "Send" }

    private var field: some View {
        HStack(alignment: .center, spacing: Space.s) {
            Group {
                if approval.isSecret {
                    SecureField("", text: $typed, prompt: Text(placeholder).foregroundColor(Tone.textFaint))
                        .privacySensitive()
                        .accessibilityLabel(approval.kind == "owner_login_code" ? "Private verification code" : "Private password or secret")
                } else {
                    TextField("", text: $typed, prompt: Text(placeholder).foregroundColor(Tone.textFaint))
                        .accessibilityLabel(approval.answerBox == .correction ? "Tell the task something else instead" : "Your answer")
                }
            }
            .textFieldStyle(.plain)
            .font(Ink.body.font)
            .foregroundStyle(Tone.text)
            .focused($typing)
            .onSubmit(send)
            .frame(maxWidth: .infinity, minHeight: 20, alignment: .leading)
            if let decline {
                let escapes = keysLive && QuestionDock.escapeDeclines(approval)
                Button {
                    typed = ""
                    answeredHere = true
                    notch.dockPressed[approval.id] = -1
                    notch.declineApproval(approval)
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(decline)
                        if escapes { KeyHint("esc") }
                    }
                }
                .buttonStyle(.ferb(.quiet, compact: true))
                .keyboardShortcut(escapes ? KeyboardShortcut.cancelAction : nil)
                .disabled(sending)
            }
            if approval.isSecret {
                Button(sending ? "Sending…" : sendWords, action: send)
                    .buttonStyle(.ferb(.primary, compact: true))
                    .disabled(typed.isEmpty || sending)
            } else if typed.isEmpty {
                // re.window.today (AskComposer): an empty box offers the microphone, the notch's own dictation into
                // the composer this question is docked on; the arrow comes once something is typed
                IconButton("mic", label: "Hold right Command and Option to talk", action: notch.startDictation)
                    .disabled(sending)
            } else {
                IconButton("arrow.up", label: sendWords, filled: true, tint: Tone.text, action: send)
                    .disabled(sending)
            }
        }
        .padding(.leading, Space.m)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .background(Tone.fill1)
    }

    private func send() {
        guard !typed.isEmpty, !sending, !silent else { return }
        let words = typed
        typed = ""
        answeredHere = true
        if approval.answerBox == .correction { notch.correctApproval(approval, text: words) }
        else { notch.answerApproval(approval, text: words) }
    }
}

// MARK: - A request at work

/// One request at work: its live picture as the small circle (the notch's own, streaming only while this window shows
/// it), the name, the live line with its spinner after the words, the count and its track, and a quiet Stop. The row
/// opens the request's page.
struct RunningRequestRow: View {
    let request: RunningRequest
    let notch: NotchModel?
    var silent = false
    var stopping = false
    let open: () -> Void
    let stop: () -> Void
    @State private var stopAsked = false

    var body: some View {
        HStack(spacing: Space.m) {
            Button(action: open) {
                HStack(spacing: Space.m) {
                    picture
                    VStack(alignment: .leading, spacing: 3) {
                        Text(request.title).ink(.strong).lineLimit(1)
                        line
                    }
                    Spacer(minLength: Space.s)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(SinkOnly())
            .pointingHand()
            .accessibilityLabel(request.title + ", " + request.line)
            if let steps = request.steps, steps.total > 0 {
                HStack(spacing: Space.s) {
                    StepTrack(track(steps)).frame(width: CGFloat(min(steps.total, 8)) * 14)
                    Text(PlaceRequest.onStep(done: steps.done, total: steps.total)).ink(.caption, .dim).monospacedDigit()
                }
            }
            Button("Stop") {
                stopAsked = true
                stop()
            }
            .buttonStyle(.ferb(.quiet, compact: true))
            .disabled(silent || stopping || stopAsked)
            .help("Stop only this task")
        }
        .padding(.vertical, Space.s + 2)
    }

    @ViewBuilder private var line: some View {
        if silent {
            Text("Last: " + request.line).ink(.caption, .faint).lineLimit(1)
        } else if stopping || stopAsked {
            LiveLine("Stopping")
        } else if request.waiting {
            Text(request.line).ink(.caption, color: Lamp.amber).lineLimit(1)
        } else if request.paused {
            Text(request.line).ink(.caption, .faint).lineLimit(1)
        } else {
            LiveLine(request.line)
        }
    }

    /// The notch's own live picture of the task when it has one; else the circle's place, quiet.
    @ViewBuilder private var picture: some View {
        if let notch, let item = notch.taskItems.first(where: { $0.backendID == request.id }) {
            PreviewCircle(loaded: true) {
                TaskVideoView(preview: notch.preview(for: item), compact: true, active: !silent)
            }
            .opacity(silent ? 0.5 : 1)
        } else {
            Circle().fill(Tone.fill1).frame(width: Metric.previewCircle, height: Metric.previewCircle)
        }
    }

    private func track(_ steps: RunningRequest.Steps) -> [StepMark] {
        (0..<steps.total).map { index in
            index < steps.done ? .done : (index == steps.done ? (silent || request.paused ? .waiting : .running) : .waiting)
        }
    }
}

// MARK: - Came back today

/// One request that came back today, small (the lab's CameBackTile, APP-1183): the thing it came to, its name, the
/// first line of what came of it (red when it couldn't be done, quiet when the owner stopped it), when, and the sites
/// it used as their icons. A click opens its page.
struct CameBackTile: View {
    let row: TaskHistoryRow
    let open: () -> Void

    var body: some View {
        let end = PlaceRequest.endLine(row)
        Hoverable(radius: Radius.surface, rest: Tone.fill1, action: open) { _ in
            HStack(spacing: Space.m) {
                ThingGlyph(Thing(row.thing ?? .brief))
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.name.isEmpty ? row.id : row.name).ink(.strong).lineLimit(1)
                    Text(end.words).ink(.note, color: end.color).lineLimit(1)
                }
                Spacer(minLength: Space.xs)
                VStack(alignment: .trailing, spacing: 6) {
                    if let at = PlaceRequest.ended(row) { Text(PlaceTime.clock(at)).ink(.caption, .faint).monospacedDigit() }
                    if !row.sites.isEmpty { FaviconStack(row.sites, size: 12, shown: 3) }
                }
                .frame(height: 40, alignment: .top)
            }
            .padding(.horizontal, Space.m)
            .padding(.vertical, Space.s + 2)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityLabel(row.name + ", " + end.words)
    }
}
