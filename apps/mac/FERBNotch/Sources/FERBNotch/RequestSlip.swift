import SwiftUI
import NotchCore
import FerbKit

/// Drawn inside a request's slip: FERB's bubbles, the card and the checklist give up their own surfaces, so the slip is
/// the one object (APP-1161).
private struct InSlipKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var inSlip: Bool {
        get { self[InSlipKey.self] }
        set { self[InSlipKey.self] = newValue }
    }
}

@MainActor
extension NotchModel {
    /// A request FERB went and did something for (a task: its plan, its card or its checklist) is one slip (APP-1161,
    /// re.request); a question FERB answered with words stays two bubbles, yours and its (re.notch.plain).
    static func isSlip(_ turn: ConversationTurn) -> Bool {
        turn.backendTaskID != nil || turn.card != nil || turn.checklist != nil
    }

    /// The slip's title: the task's short name (T-1055), else what the task list calls it, on one line.
    static func slipTitle(_ turn: ConversationTurn) -> String {
        title(of: turn).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// The open questions of this request's task (on the composer, APP-1161).
    func slipQuestions(_ turn: ConversationTurn) -> [DaemonApproval] {
        guard viewingToday || inTemporaryChat else { return [] }
        let byRow = rowQuestions(turn).values.flatMap { $0 }
        guard let task = turn.backendTaskID, !task.isEmpty else { return byRow }
        return shownApprovals.filter { $0.taskID == task || byRow.contains($0) }
    }

    /// Whether this request's task is still at it (a row or checklist that isn't moving is a record).
    func slipLive(_ turn: ConversationTurn) -> Bool {
        if let task = turn.backendTaskID, isRunning(task: task) { return true }
        return ["working", "needs_user", "previewRunning"].contains(turn.status) && turn.backendTaskID == nil
    }

    /// The slip's head (re.notch.slip, re.notch.parts): waiting for the owner, paused, its track while it works, or how
    /// it ended. Its colour is the slip's (`slipTint`).
    func slipMark(_ turn: ConversationTurn) -> SlipMark {
        let questions = slipQuestions(turn)
        if !questions.isEmpty {
            let docked = dockedQuestion.map { current in questions.contains { $0.id == current.id } } ?? false
            return docked ? .asks : .word("Waiting for you", amber: false)
        }
        if let task = turn.backendTaskID, pausedTasks.contains(task) { return .blue("Paused") }
        let live = turn.backendTaskID.map { isRunning(task: $0) } ?? false
        if live {
            if let card = turn.card {
                let rows = card.shownRows
                let displays = rows.map { RowDisplay.make(row: $0, steps: card.steps, rows: rows, live: true) }
                return .track(displays.map(\.stepMark), words: "\(card.done) of \(card.total) done")
            }
            if let checklist = turn.checklist, !checklist.finished {
                let lines = StepChecklistView.lines(checklist, live: true, model: self)
                let done = lines.filter { $0.kind == .done }.count
                return .track(lines.map(\.stepMark), words: ChecklistSummary.count(done: done, total: lines.count))
            }
            return .none
        }
        if turn.card?.rows.contains(where: { $0.state == "updated" }) == true { return .blue("Updated") }
        switch turn.status {
        case "done", "done_unverified": return .done
        case "failed": return .failed
        case "stopped": return .stopped
        case "needs_user": return .asks
        case "working", "interrupted": return turn.backendTaskID == nil ? .none : .word("Not finished", amber: false)
        default: return .none
        }
    }

    /// The whole slip's colour, as the request's card had before the redesign (APP-621, APP-1188): amber while it waits
    /// for the owner, red for a request that failed as a whole, the owner's blue while paused or once updated, neutral
    /// otherwise.
    func slipTint(_ mark: SlipMark) -> CardTint {
        switch mark {
        case .asks, .word("Waiting for you", _): return .asks
        case .failed: return .failed
        case .blue: return .paused
        default: return .none
        }
    }

    /// How far a request in parts or steps has got while it works, at the card's bottom as before the redesign
    /// (APP-1188): a request in parts as its card's status line said it ("1 of 4 done · 2 running · 1 waiting"), one ask's
    /// steps as "1 of 4"; nil for one step or once it ended.
    func slipProgress(_ turn: ConversationTurn) -> String? {
        // a request in parts, running or paused: "2 of 4 done · 1 paused · 1 waiting" (re.notch.partlines)
        if turn.card != nil, let counts = slipCounts(turn) { return counts }
        guard case .track(_, let words) = slipMark(turn) else { return nil }
        return words
    }

    /// A running or paused card's parts by state: “1 of 4 done · 2 running · 1 paused” (APP-718, no clock, APP-752).
    func slipCounts(_ turn: ConversationTurn) -> String? {
        guard let card = turn.card, let task = turn.backendTaskID, isRunning(task: task) || pausedTasks.contains(task),
              !turn.preview else { return nil }
        let rows = card.shownRows
        let questions = rowQuestions(turn)
        let displays = rows.map { row in
            RowDisplay.make(row: row, steps: card.steps, rows: rows, live: true,
                            hasQuestion: !(questions[row.part] ?? []).isEmpty,
                            liveLine: row.stepTaskID.flatMap { stepLive[$0] })
        }
        return CardStatusLine.text(card: card, displays: displays)
    }

    /// The sites a request's cards name, for its foot (re.sites): their icons, then the one host or "N sites".
    /// RQ-G3 (re.sites "One site"): the page's own name for a site, from its link card or `task.site`; nil: the host.
    func slipSiteTitle(_ turn: ConversationTurn, _ host: String) -> String? {
        let cards = (turn.receiptCards ?? []) + (turn.cards ?? [])
        return cards.first { $0.type == "link" && $0.host == host && $0.title != nil }?.title
            ?? turn.backendTaskID.flatMap { liveSiteTitles[$0]?[host] }
    }

    func slipSites(_ turn: ConversationTurn) -> [String] {
        var seen = Set<String>()
        let fromCards = LinkCardsRow.sites((turn.receiptCards ?? []) + (turn.cards ?? [])).all
        let fromLine = (turn.codeLines ?? []).first { $0.hasPrefix("Sites contacted:") }.map {
            VisitedSites(String($0.dropFirst("Sites contacted:".count)).trimmingCharacters(in: .whitespaces)).all
        } ?? []
        return (fromCards + fromLine + (turn.backendTaskID.flatMap { liveSites[$0] } ?? [])).filter { seen.insert($0).inserted }
    }
}

extension RowDisplay {
    /// The row's piece of the slip's track.
    var stepMark: StepMark {
        switch kind {
        case .waiting, .paused, .preview: return .waiting
        case .starting, .running, .checking, .retrying, .loop, .working, .previewRunning: return .running
        case .needsYou: return .asks
        case .done, .updated, .gaps: return .done
        case .failed: return .failed
        case .wontRun, .stopped, .notFinished: return .skipped
        }
    }
}

extension ChecklistLine {
    /// The step's piece of the slip's track.
    var stepMark: StepMark {
        switch kind {
        case .done, .gaps: return .done
        case .running, .loop: return .running
        case .upcoming, .waiting: return .waiting
        case .needsYou: return .asks
        case .failed: return .failed
        case .wontRun, .stopped, .notFinished: return .skipped
        }
    }
}

/// One request and everything it becomes (APP-1161, re.request): its name and where it stands at its head, then, in
/// one card, what FERB said first, its parts or steps with their live lines and pictures, what it came to, and at its
/// foot the sites, its steps and its own Stop. Nothing FERB showed in the turn's separate bubbles and cards is left
/// out: each is drawn inside the slip instead.
struct RequestSlip: View {
    let turn: ConversationTurn
    let answeredBelow: Bool
    var hidden: Set<String> = []
    @ObservedObject var model: NotchModel

    var body: some View {
        let mark = model.slipMark(turn)
        let checklistKey = ExpansionState.key(turn: turn.id, item: "checklist")
        let stepsEnded = turn.card == nil && turn.checklist.map { list in
            list.finished || !model.slipLive(turn) && !["working", "needs_user"].contains(turn.status)
        } == true
        SlipCard(title: NotchModel.slipTitle(turn), tint: model.slipTint(mark), progress: model.slipProgress(turn)) {
            // waiting on its question: one dim line saying what it waits for, under the head (re.ask.*, QU-G28)
            if let waits = model.slipQuestions(turn).first?.slipLine {
                Text(waits).ink(.note, .dim).fixedSize(horizontal: false, vertical: true).transition(.arrive)
            }
            FirstReplyView(turn: turn, model: model)
            if let cards = turn.receiptCards {
                ResultCardsView(cards: CardBoxes.shown(cards, hiding: hidden), turnID: turn.id, model: model,
                                keptAtBubble: turn.taskGoal == nil)
            }
            // re.notch.slip, "Paused": why it paused, in the task's words, in its body
            if let task = turn.backendTaskID, model.pausedTasks.contains(task), let why = model.pausedWhy[task] {
                Text(why).ink(.note).fixedSize(horizontal: false, vertical: true).transition(.arrive)
            }
            if let checklist = turn.checklist, turn.card == nil {
                if model.expandedText.isOpen(checklistKey) {
                    StepChecklistView(checklist: checklist, turn: turn, model: model)      // APP-894: every step
                } else if !stepsEnded {
                    // re.request: while it works, the step at work in code's words (APP-1159); while it waits, the
                    // question's own words; the bottom line carries "1 of 4", the foot opens every step once it ends
                    SlipStepLines(checklist: checklist, turn: turn, questions: model.slipQuestions(turn), model: model)
                }
            }
            if let card = turn.card {
                TurnCardView(card: card, turn: turn, model: model)
                if let cards = turn.cards {
                    ResultCardsView(cards: CardBoxes.shown(cards, hiding: hidden), turnID: turn.id, model: model,
                                    keptAtBubble: turn.taskGoal == nil)
                }
            }
            ForEach(Array((turn.parts ?? []).enumerated()), id: \.offset) { _, part in    // parts saved before cards
                if !part.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    MarkdownContent(part).equatable()
                }
            }
            if let question = turn.question,
               !model.shownArchive.repliesBelow(turn.id).contains(where: { $0.part == .question }) {
                MarkdownContent(question).equatable()
            }
            if answeredBelow {
                Text("Answered below").ink(.caption, .faint)
            } else {
                SlipOutcome(turn: turn, hidden: hidden, model: model)
            }
            // The turn's one live line, last in its body (APP-1153): a connection line, a hand-off's planning line, the
            // task's own line where no part or step says it (APP-1159)
            if let live = turn.shownLiveLine {
                SlipLiveLine(turn: turn, live: live, model: model)
            }
        } foot: {
            // re.sites, re.request: the sites' own icons and "N sites" at the left (gathering while it works), "N steps ›"
            // at the right once it ended. No Stop on the card (APP-1180), and no empty bar when there is neither (the
            // owner, 2026-12-04: "what is this empty space???")
            let sites = model.slipSites(turn)
            let steps = stepsLine(checklistKey, ended: stepsEnded)
            if !sites.isEmpty || steps != nil {
                SlipFoot(steps: steps) {
                    if !sites.isEmpty { SlipSites(sites: sites, title: model.slipSiteTitle(turn, sites[0]), model: model) }
                } trailing: { EmptyView() }
            }
        }
        .environment(\.inSlip, true)
        .modifier(SlipReply(turn: turn, model: model))
        .modifier(WaitingSlipTap(question: model.slipQuestions(turn).first?.id, model: model))
    }

    /// “4 steps ›” once the request ended (re.request, re.notch.parts): opens every step in place (APP-894). A request in
    /// parts counts its plan's steps.
    private func stepsLine(_ key: String, ended: Bool) -> (words: String, open: Bool, toggle: () -> Void)? {
        let count: Int
        if let card = turn.card {
            guard card.finished, !model.slipLive(turn), card.plan.count > 1 else { return nil }
            count = card.plan.count
        } else {
            guard ended, let checklist = turn.checklist, checklist.steps.count > 1 else { return nil }
            count = checklist.steps.count
        }
        return ("\(count) steps", model.expandedText.isOpen(key), {
            model.toggleExpanded(key, target: TranscriptTarget.answer(turn: turn.id))
        })
    }
}

/// A slip that waits brings its question to the composer when clicked (re.ask.queue); a slip that doesn't wait takes no
/// click of its own, so its text and buttons are as they are.
private struct WaitingSlipTap: ViewModifier {
    let question: String?
    let model: NotchModel

    func body(content: Content) -> some View {
        if let question {
            content.contentShape(Rectangle()).onTapGesture { model.showDockQuestion(question) }
        } else {
            content
        }
    }
}

/// The slip's reply arrow (APP-1146): it quotes what FERB said last in it, its answer, else its plan.
private struct SlipReply: ViewModifier {
    let turn: ConversationTurn
    @ObservedObject var model: NotchModel

    func body(content: Content) -> some View {
        if let reply = model.bubbleReply(entryID: turn.answerEntryID, kind: "answer", owner: false,
                                         text: turn.visibleAnswer)
            ?? model.bubbleReply(entryID: turn.planEntryID, kind: "plan", owner: false,
                                 text: turn.shownPlanLine ?? turn.shownPlan ?? "") {
            content.modifier(QuotableBubble(quote: reply.quote, side: .ferb, model: model, cornerRadius: Radius.surface))
        } else {
            content.padding(.trailing, QuotableBubble.gutter)
        }
    }
}

/// A single ask's steps at work, folded in the slip (re.request): each running or asking step's line in code's words,
/// the spinner after them, and that step's own round picture (APP-888, shown once: APP-891).
private struct SlipStepLines: View {
    let checklist: StepChecklist
    let turn: ConversationTurn
    var questions: [DaemonApproval] = []
    @ObservedObject var model: NotchModel

    var body: some View {
        // re.request: working, only the live line; waiting for him, the question's own words (it is answered on the
        // composer)
        let lines = StepChecklistView.lines(checklist, live: true, model: model)
            .filter { $0.isRunning || $0.kind == .needsYou }
        VStack(alignment: .leading, spacing: Space.xs) {
            ForEach(lines) { line in
                HStack(spacing: Space.s) {
                    if line.isRunning {
                        LiveLine(line.words ?? line.step.label)
                    } else {
                        Text(questions.first?.visibleReason ?? line.words ?? line.step.label)
                            .ink(.note, .dim).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    // no live picture in a card: the pictures are in the work row at the chat's foot (the owner, 2026-12-04, APP-1180)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(line.step.label + ", " + line.stateName)
            }
        }
        .transition(.arrive)
    }
}

/// The task's one live line while no part or step says it (APP-1159), the spinner after the words, and the task's own
/// round picture beside it (APP-900, shown once: APP-891).
private struct SlipLiveLine: View {
    let turn: ConversationTurn
    let live: LiveProgress
    @ObservedObject var model: NotchModel

    var body: some View {
        HStack(spacing: Space.s) {
            LiveLineView(progress: live)
            Spacer(minLength: 0)
            // no live picture in a card: the pictures are in the work row at the chat's foot (the owner, 2026-12-04, APP-1180)
        }
    }
}

/// What the request came to, drawn in the slip (the answer, its cards and sites, its status, its report and switch).
private struct SlipOutcome: View {
    let turn: ConversationTurn
    var hidden: Set<String> = []
    @ObservedObject var model: NotchModel

    var body: some View {
        AnswerView(turn: turn, answerEntry: turn.answerEntryID, hidden: hidden, model: model)
    }
}

/// The sites at a slip's foot (re.sites): their own icons laid over one another, then the one host or "N sites", in
/// faint caption with no box. A click opens the one site, or the list of all.
struct SlipSites: View {
    let sites: [String]
    /// The one site's page name (the lab's SiteChip); nil: its host.
    var title: String? = nil
    @ObservedObject var model: NotchModel
    @State private var listOpen = false

    var body: some View {
        Button {
            if sites.count == 1 { _ = model.openSite(sites[0]) } else { listOpen = true }
        } label: {
            HStack(spacing: Space.s) {
                FaviconStack(sites, size: 14).fixedSize()
                Text(sites.count == 1 ? (title ?? sites[0]) : "\(sites.count) sites").ink(.caption, .faint).lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointingHand()
        .accessibilityLabel(sites.count == 1 ? "Open \(sites[0])" : "Show all \(sites.count) visited sites")
        .popover(isPresented: $listOpen) {
            VisitedSitesList(sites: sites, model: model)
        }
        .onChange(of: model.expanded) { _, visible in if !visible { listOpen = false } }
    }
}
