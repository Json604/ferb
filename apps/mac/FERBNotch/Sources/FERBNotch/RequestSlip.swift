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

    /// RQ-G4 (re.sites "The trail, opened"): the trail in place of the slip's foot, read from FERB's records each time
    /// it opens (e1 §3); closing it shows the foot again.
    func toggleTrail(_ turn: ConversationTurn) {
        let key = ExpansionState.key(turn: turn.id, item: "trail")
        let opening = !expandedText.isOpen(key)
        toggleExpanded(key, target: TranscriptTarget.answer(turn: turn.id))
        guard opening, let task = turn.backendTaskID else { return }
        Task { [weak self] in
            guard let self, let reply = try? await self.rpc.call("tasks.list", params: ["task_id": task, "trail": true]),
                  let sites = TrailSite.list(reply, taskID: task) else { return }
            self.trails[task] = sites
        }
    }

    /// RQ-G14 (re.notch.stop, e1 §6): Do the rest carries the stopped request on in place, the button's words as his
    /// message.
    func doTheRest(_ turn: ConversationTurn) {
        guard let task = turn.backendTaskID else { return }
        carryOn(taskID: task, words: "Do the rest")
    }

    /// RQ-G21: the requests folded under "N earlier today" on today's chat (shown folded once the line opens).
    var earlierToday: (ids: [UUID], requests: Int) {
        guard viewingToday, !inTemporaryChat else { return ([], 0) }
        return EarlierToday.folded(visibleEntries)
    }

    /// RQ-G21 (re.notch.finished "Folded"): a request that ended folds to what it came to once another follows it;
    /// the newest stays as it came.
    func foldsToOutcome(_ turn: ConversationTurn) -> Bool {
        guard !inTemporaryChat, NotchModel.isSlip(turn), EarlierToday.ended.contains(turn.status) else { return false }
        return EarlierToday.newestTurn(visibleEntries) != turn.id
    }

    /// The earlier-today fold's place in `expandedText` (not a preference).
    static let earlierTodayFold = "earlier-today"

    /// RQ-G2 (e1 §2): `task.site` comes once per host and only while FERB.app listens, so after a (re)connect or lost
    /// events each running task's sites so far are read from its row (`tasks.list {task_id, trail: true}`'s
    /// `sites_so_far`, in the order reached), filed by task as the event is (the event names only the task).
    func catchUpSites() {
        for task in runningTasks.keys where !sitesAsked.contains(task) {
            sitesAsked.insert(task)
            Task { [weak self] in
                guard let self else { return }
                let reply = try? await self.rpc.call("tasks.list", params: ["task_id": task, "trail": true])
                guard let reply else { self.sitesAsked.remove(task); return }
                self.mergeSites(Self.sitesSoFar(reply, taskID: task), into: task)
            }
        }
        sitesAsked.formIntersection(runningTasks.keys)
    }

    /// `sites_so_far` of the row for `taskID` in a `tasks.list` reply (`{tasks: [rows]}`, as TrailSite.list reads it).
    nonisolated static func sitesSoFar(_ reply: [String: Any], taskID: String) -> [String] {
        let row = (reply["tasks"] as? [[String: Any]] ?? []).first { $0["task_id"] as? String == taskID }
        return (row?["sites_so_far"] as? [String] ?? []).filter { VisitedSites.link($0) != nil }
    }

    /// The sites read so far, before any the events brought since, each once.
    func mergeSites(_ sites: [String], into task: String) {
        guard !sites.isEmpty else { return }
        var seen = Set<String>()
        let merged = (sites + (liveSites[task] ?? [])).filter { seen.insert($0).inserted }
        if merged != liveSites[task] { liveSites[task] = merged }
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
    /// RQ-G21: an earlier request of a long day: folded to what it came to, his words inside it once it opens.
    var folded = false
    @ObservedObject var model: NotchModel

    private var openKey: String { ExpansionState.key(turn: turn.id, item: "slip") }

    var body: some View {
        if folded && !model.expandedText.isOpen(openKey) && turn.card == nil && turn.status != "failed" {
            foldedSlip
        } else {
            slip
                .contentShape(Rectangle())
                .onTapGesture { if folded && !model.expandedText.isOpen(openKey) { open() } }
        }
    }

    private func open() {
        model.toggleExpanded(openKey, target: TranscriptTarget.answer(turn: turn.id))
    }

    /// re.notch.finished "Folded": its outcome in one line, the sites it used at the line's right; a click opens it.
    private var foldedSlip: some View {
        let line = turn.visibleAnswer.split(whereSeparator: \.isNewline).first.map(String.init)?
            .trimmingCharacters(in: .whitespaces) ?? ""
        let shown = (try? AttributedString(markdown: line)).map { String($0.characters) } ?? line
        let sites = model.slipSites(turn)
        return SlipCard(title: NotchModel.slipTitle(turn), tint: model.slipTint(model.slipMark(turn)), progress: nil) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                Text(shown.isEmpty ? TaskListView.words(turn.status, answer: nil) : shown).ink(.note)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if !sites.isEmpty { FaviconStack(sites, size: 14, shown: 3).fixedSize() }
            }
        } foot: { EmptyView() }
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
        .pointingHand()
        .accessibilityAddTraits(.isButton)
    }

    /// A waiting slip with nothing else in it (no words, steps, things or sites) keeps its waiting line: an empty box
    /// says less than the line does.
    private var slipIsEmptyWithout: Bool {
        !turn.firstReplySays && turn.checklist == nil && turn.card == nil && (turn.receiptCards ?? []).isEmpty
            && model.slipSites(turn).isEmpty
    }

    /// Whether the slip's step lines are drawn with a step waiting for him, which shows its question's reason.
    private func stepLineSaysReason(stepsEnded: Bool, checklistKey: String) -> Bool {
        guard let checklist = turn.checklist, turn.card == nil, !stepsEnded,
              !model.expandedText.isOpen(checklistKey) else { return false }
        return StepChecklistView.lines(checklist, live: true, model: model).contains { $0.kind == .needsYou }
    }

    private var slip: some View {
        let mark = model.slipMark(turn)
        let checklistKey = ExpansionState.key(turn: turn.id, item: "checklist")
        let stepsEnded = turn.card == nil && turn.checklist.map { list in
            list.finished || !model.slipLive(turn) && !["working", "needs_user"].contains(turn.status)
        } == true
        let trailKey = ExpansionState.key(turn: turn.id, item: "trail")
        let trail = model.expandedText.isOpen(trailKey) ? turn.backendTaskID.flatMap { model.trails[$0] } : nil
        // re.notch.trouble "Reconnecting": a request at work while FERB isn't answering says it waits for FERB, in its
        // working line, never that it failed (NC-G50)
        // (a message FERB hasn't had yet waits in his bubble instead: "Sends when FERB is back")
        let waitsForFERB = model.slipLive(turn) && model.connectionTroubleLine != nil
            && !model.sendingTurns.contains(turn.id)
        let stepLinesShown = turn.checklist != nil && turn.card == nil && !stepsEnded && !model.expandedText.isOpen(checklistKey)
        return SlipCard(title: NotchModel.slipTitle(turn), tint: model.slipTint(mark), progress: model.slipProgress(turn)) {
            // re.notch.finished "One opened": his words in blue at its head, once an earlier request opens
            if folded && model.expandedText.isOpen(openKey) { SlipSaid(said: turn.request) }
            // re.notch.steer: a change he sent while it ran, in his blue, where it landed
            ForEach(Array((turn.steers ?? []).enumerated()), id: \.offset) { _, said in
                SlipSaid(said: said, saidAs: "You changed it:")
            }
            // waiting on its question: one dim line saying what it waits for (re.ask.*, QU-G28), only where nothing
            // else says it: not for the question on the composer (its why is right below) nor when the slip's step
            // line already gives its reason (the owner, 2026-12-04: "remove if its redundant")
            if let question = model.slipQuestions(turn).first, let waits = question.slipLine,
               slipIsEmptyWithout || (model.dockedQuestion?.id != question.id
                                      && !stepLineSaysReason(stepsEnded: stepsEnded, checklistKey: checklistKey)) {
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
                    SlipStepLines(checklist: checklist, turn: turn, questions: model.slipQuestions(turn),
                                  waitsForFERB: waitsForFERB, model: model)
                }
            }
            if let card = turn.card {
                let things = CardBoxes.shown(turn.cards ?? [], hiding: hidden)
                TurnCardView(card: card, turn: turn, model: model, things: things)
                // RS-G38: a thing tied to one part shows under that part; the rest after the parts
                let rest = things.filter { !TurnCardView.placed($0, in: card) }
                if turn.cards != nil {
                    ResultCardsView(cards: rest, turnID: turn.id, model: model, keptAtBubble: turn.taskGoal == nil)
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
            if waitsForFERB {
                if !stepLinesShown { LiveLine(SlipStepLines.waitingForFERB).transition(.arrive) }
            } else if let live = turn.shownLiveLine {
                SlipLiveLine(turn: turn, live: live, model: model)
            }
        } foot: {
            if let trail, !trail.isEmpty {
                // re.sites "The trail, opened": each site, what FERB took from it, the one it chose; then Hide the trail
                VStack(alignment: .leading, spacing: Space.s) {
                    Hairline().padding(.vertical, 2)
                    // re.thing.trail "Many sites": the first five, then the rest behind one quiet click
                    let moreKey = ExpansionState.key(turn: turn.id, item: "trail-more")
                    let shown = trail.count > 5 && !model.expandedText.isOpen(moreKey) ? Array(trail.prefix(5)) : trail
                    VStack(spacing: 0) {
                        ForEach(Array(shown.enumerated()), id: \.offset) { _, site in
                            let key = ExpansionState.key(turn: turn.id, item: "trail-site-" + site.site)
                            // RS-G47: the site where a call failed starts open; a click turns any site's steps
                            TrailSiteView(site: site, open: site.stoppedHere != model.expandedText.isOpen(key)) {
                                model.toggleExpanded(key, target: TranscriptTarget.answer(turn: turn.id))
                            }
                        }
                    }
                    if shown.count < trail.count {
                        HStack {
                            let more = trail.count - shown.count
                            Button(more == 1 ? "1 more site" : "\(more) more sites") {
                                model.toggleExpanded(moreKey, target: TranscriptTarget.answer(turn: turn.id))
                            }
                            .buttonStyle(.ferb(.quiet, compact: true)).padding(.leading, -Space.s)
                            Spacer()
                        }
                    }
                    // the foot stays: the trail's sites by their icons and count, "Hide the trail ⌄" at the right
                    let footSites = trail.map(\.site)
                    SlipFoot(steps: ("Hide the trail", true, { model.toggleTrail(turn) })) {
                        SlipSites(sites: footSites, title: model.slipSiteTitle(turn, footSites[0]), model: model,
                                  openTrail: { model.toggleTrail(turn) })
                    } trailing: {
                        EmptyView()
                    }
                }
            } else {
                // re.sites, re.request: the sites' own icons and "N sites" at the left (gathering while it works), "N
                // steps ›" at the right once it ended. No Stop on the card (APP-1180), and no empty bar when there is
                // neither (the owner, 2026-12-04: "what is this empty space???"). A stopped request offers Do the rest
                // at its right (re.notch.stop).
                // a site the answer already shows as a link (RQ-G5) isn't said again at the foot
                let linked = Set(AnswerLinks.split(turn.visibleAnswer,
                                                   titles: AnswerLinks.titles((turn.receiptCards ?? []) + (turn.cards ?? [])))
                                    .chips.map(\.host))
                let sites = model.slipSites(turn).filter { !linked.contains($0) }
                let steps = stepsLine(checklistKey, ended: stepsEnded)
                // e1 §6: offered on a request that ended stopped part-way; FERB refuses the send when it can't
                // (a thing left half done offers it on itself instead, as "Finish it": re.thing.failed)
                let rest = stoppedPartWay && !finishesOnThing
                if !sites.isEmpty || steps != nil || rest {
                    SlipFoot(steps: steps) {
                        if !sites.isEmpty {
                            SlipSites(sites: sites, title: model.slipSiteTitle(turn, sites[0]), model: model,
                                      openTrail: turn.backendTaskID == nil ? nil : { model.toggleTrail(turn) })
                        }
                    } trailing: {
                        if rest {
                            Button("Do the rest") { model.doTheRest(turn) }.buttonStyle(.ferb(.quiet, compact: true))
                        }
                    }
                }
            }
        }
        .environment(\.inSlip, true)
        .environment(\.finishStopped, stoppedPartWay && finishesOnThing
                     ? { if let task = turn.backendTaskID { model.carryOn(taskID: task, words: "Finish it") } } : nil)
        .modifier(SlipReply(turn: turn, model: model))
        .modifier(WaitingSlipTap(question: model.slipQuestions(turn).first?.id, model: model))
    }

    /// e1 §6: a request that ended stopped part-way can be carried on (FERB refuses the send when it can't, and says
    /// why). (A request done with parts not done offers each part's own way out, as the lab draws it: re.thing.partial.)
    private var stoppedPartWay: Bool {
        (model.slipMark(turn) == .stopped || turn.status == "cancelled") && turn.backendTaskID != nil
            && !model.inTemporaryChat
    }

    /// A thing it came to was left half done (files partly moved): that thing carries the way to finish.
    private var finishesOnThing: Bool {
        ((turn.receiptCards ?? []) + (turn.cards ?? [])).contains(where: MovesThing.partly)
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
    /// FERB isn't answering: the step at work says it waits for FERB (re.notch.trouble, "Reconnecting").
    var waitsForFERB = false
    @ObservedObject var model: NotchModel

    static let waitingForFERB = "Waiting for FERB to reconnect"

    var body: some View {
        // re.request: working, only the live line; waiting for him, the question's own words (it is answered on the
        // composer)
        let lines = StepChecklistView.lines(checklist, live: true, model: model)
            .filter { $0.isRunning || $0.kind == .needsYou }
        VStack(alignment: .leading, spacing: Space.xs) {
            ForEach(lines) { line in
                HStack(spacing: Space.s) {
                    if line.isRunning {
                        LiveLine(waitsForFERB ? Self.waitingForFERB : line.words ?? line.step.label)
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
    /// RQ-G4: a click opens the request's trail in place (re.sites); nil: the one site, or the list of all.
    var openTrail: (() -> Void)? = nil
    @State private var listOpen = false

    var body: some View {
        Button {
            if let openTrail { openTrail() } else if sites.count == 1 { _ = model.openSite(sites[0]) } else { listOpen = true }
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

/// His own words inside a slip, in his blue (the lab's RSlip `said`): a change he sent while it ran ("You changed it:"),
/// or what he asked, once an earlier request of the day opens.
struct SlipSaid: View {
    let said: String
    var saidAs: String? = nil

    var body: some View {
        (Text(saidAs.map { $0 + " " } ?? "").foregroundColor(Tone.textFaint) + Text("“\(said)”").foregroundColor(Lamp.blue))
            .font(Ink.note.font).fixedSize(horizontal: false, vertical: true)
            .transition(.arrive)
    }
}

/// One site of the opened trail (the lab's TrailSite, re.thing.trail): its row (icon, name, what FERB took, Chosen)
/// and, when it opens, the steps FERB's record of its calls there gives (RS-G46), a failed one in the site's own words
/// in red (RS-G47). A site with no recorded steps is the row alone.
struct TrailSiteView: View {
    let site: TrailSite
    let open: Bool
    let toggle: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: Space.s) {
                TrailRow(site.site, took: site.line, chosen: site.chosen)
                if !site.steps.isEmpty {
                    Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)).foregroundStyle(Tone.textFaint)
                        .rotationEffect(.degrees(open ? 90 : 0))
                        .frame(width: 10)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { if !site.steps.isEmpty { toggle() } }
            if open && !site.steps.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(site.steps.enumerated()), id: \.offset) { _, step in
                        let state = RequestPlacePage.mark(step.state)
                        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                            StepGlyph(state, size: 10).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1.5 }
                            VStack(alignment: .leading, spacing: 1) {
                                Text(step.title).ink(.caption, state == .failed ? .primary : .dim)
                                    .fixedSize(horizontal: false, vertical: true)
                                if let line = step.line {
                                    Text(line).ink(.caption, color: state == .failed ? Lamp.redSoft : Tone.textFaint)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                }
                .padding(.leading, 22)
                .padding(.top, 2)
                .padding(.bottom, Space.s)
                .transition(.arrive)
            }
        }
        .animation(Motion.move, value: open)
    }
}
