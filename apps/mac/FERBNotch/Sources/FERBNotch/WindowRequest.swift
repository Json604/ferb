import AppKit
import SwiftUI
import NotchCore
import FerbKit

/// A request opened from Today or History (the redesign's re.window.request): on the left what the owner asked (the
/// part FERB kept marked, with Undo), what came of it (or what it is doing now, with the page FERB sees and Stop), his
/// verdict with Inspect once it has ended, and what FERB used from memory; on the right the trail, "How FERB got
/// there", each step with its site and what FERB took from it. The way back is above the title. A part FERB doesn't
/// send is not drawn (no field, no state).
struct RequestPlacePage: View {
    @ObservedObject var store: FERBWindowStore
    @ObservedObject var selection: FERBWindowSelection
    let opened: OpenedRequest
    let notch: NotchModel?
    /// The owner pressed Change on his verdict: Pass and Fail again.
    @State private var changingVerdict = false
    /// The verdict on its way.
    @State private var judging: String?
    @State private var inspecting = false
    /// The list was read again for it and it still wasn't there.
    @State private var missing = false
    /// The kept part of his words put back with Undo.
    @State private var unkept = false
    /// A way out or Carry on pressed: its words while FERB takes it.
    @State private var taking: String?

    /// The request in the list, in History's search, or read by its id (APP-1182: one found older than the loaded
    /// pages).
    private var row: TaskHistoryRow? { store.request(opened.taskID) }
    /// The same request read by its id, with his own message, its parts in full (APP-1190), its trail and what it used
    /// from memory.
    private var full: TaskHistoryRow? { store.opened[opened.taskID] }

    var body: some View {
        PlacePage(row.map { $0.name.isEmpty ? $0.id : $0.name } ?? " ", subtitle,
                  back: (title: opened.from.title, action: back)) {
            if let row {
                page(row)
            } else if missing {
                PlaceEmptyCard("FERB has no record of this request.")
            } else {
                loading
            }
        }
        .task(id: opened.taskID) {
            // always read by its id: his words and the parts in full come only that way (APP-1190)
            await store.readRequest(opened.taskID)
            if row == nil { await store.loadTasks() }
            missing = row == nil && store.problem == nil
        }
    }

    private func back() {
        withAnimation(Motion.enter) { selection.opened = nil }
    }

    // MARK: The page

    @ViewBuilder private func page(_ row: TaskHistoryRow) -> some View {
        let steps = trail(row)
        HStack(alignment: .top, spacing: Space.xl) {
            VStack(alignment: .leading, spacing: Space.xl) {
                asked(row)
                outcome(row, stepsShown: !steps.isEmpty)
                if !PlaceRequest.isOngoing(row) { judgement(row) }
                if let used = full?.usedMemory, !used.isEmpty { memory(used) }
            }
            .frame(width: steps.isEmpty ? nil : 372, alignment: .leading)
            .frame(maxWidth: steps.isEmpty ? .infinity : nil, alignment: .leading)
            if !steps.isEmpty { trailColumn(steps, row: row) }
        }
    }

    private var subtitle: String {
        guard let row else { return "" }
        let asked = row.createdAt.map { "Asked " + PlaceTime.spoken($0) + "." }
        let end = PlaceRequest.ended(row)
        /// When it ended, said as briefly as the day allows.
        func when(_ date: Date) -> String {
            if let start = row.createdAt, Calendar.current.isDate(start, inSameDayAs: date) { return "at " + PlaceTime.clock(date) }
            return PlaceTime.spoken(date)
        }
        let state: String
        switch row.status {
        case "planned", "running": state = "Working on it."
        case "needs_user": state = "Waiting for your answer."
        case "paused": state = "Paused."
        case "failed": state = "FERB couldn’t finish it."
        case "cancelled" where full != nil && full?.stopped == nil:
            state = "Not finished."           // it ended on his No, not on a stop (e1 §7, ORCH-829)
        case "cancelled":
            let who = full?.stopped?.byOwner == false ? "FERB stopped it" : "You stopped it"
            state = (full?.stopped?.at ?? end).map { "\(who) \(when($0))." } ?? who + "."
        case "interrupted": state = "Not finished."
        case "done_with_gaps": state = "Delivered, with parts not done."
        default:
            // what happened, in the verb its cards give ("Paid at 9:06.", e1 §7), else "Done"
            let verb = full?.doneWords ?? row.doneWords ?? "Done"
            state = end.map { "\(verb) \(when($0))." } ?? verb + "."
        }
        return [asked, state].compactMap { $0 }.joined(separator: " ")
    }

    // MARK: What the owner asked

    private func asked(_ row: TaskHistoryRow) -> some View {
        // his own message as the chat shows it (APP-576, APP-816: a message is at most the chat's width less its
        // sides); the goal FERB restated only when the chat kept none (APP-1190)
        let words = full?.asked ?? (row.goal.isEmpty ? row.name : row.goal)
        let kept = full?.kept.flatMap { kept in words.range(of: kept.span).map { (kept, $0) } }
        return VStack(alignment: .leading, spacing: Space.s) {
            PlaceShelfHead("You asked")
            VStack(alignment: .leading, spacing: Space.xs) {
                Group {
                    if let kept {
                        KeptText(String(words[..<kept.1.lowerBound]), kept: String(words[kept.1]),
                                 String(words[kept.1.upperBound...]), marked: !unkept)
                    } else {
                        Text(words).ink(.body, color: .white).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .textSelection(.enabled)
                .padding(.horizontal, Space.m)
                .padding(.vertical, Space.s)
                .background(Lamp.blue, in: Radius.shape(Radius.surface))
                .frame(maxWidth: Metric.chatWidth - 2 * Metric.chatSide, alignment: .leading)
                if let span = kept?.0 {
                    // re.window.request: the part FERB kept, with Undo (Memory's Not right on that memory)
                    HStack(spacing: Space.s) {
                        if unkept {
                            Text("Not kept").ink(.caption, .faint)
                        } else {
                            Text("Kept for next time").ink(.caption, .faint)
                            Button("Undo") {
                                Task { if await store.retractMemory(span.memoryID) { withAnimation(Motion.move) { unkept = true } } }
                            }
                            .buttonStyle(.ferb(.quiet, compact: true))
                        }
                    }
                    .padding(.leading, Space.xs)
                }
            }
        }
    }

    // MARK: What came of it

    @ViewBuilder private func outcome(_ row: TaskHistoryRow, stepsShown: Bool) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            PlaceShelfHead(PlaceRequest.isOngoing(row) ? "Now" : "What came back")
            switch row.status {
            case "planned", "running", "needs_user", "paused": now(row)
            case "failed": couldnt(row)
            case "cancelled": stoppedCard(row)
            default:
                let cards = (full?.cards ?? row.cards).filter { !["note", "used_memory", "link"].contains($0.type) }   // sites: the trail
                if let notch, !(CardLayout.below(cards) + CardLayout.files(cards)).isEmpty {
                    // WN-G5: what it came to drawn as the chat draws it (results' things, their verbs and quiet undo),
                    // one surface the way a slip holds them (re.window.request, Finished)
                    ResultCardsView(cards: cards, turnID: EntryFold.uuid("request " + row.id), model: notch)
                        .environment(\.inSlip, true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .card(padding: Space.m + 2)
                } else {
                    // APP-1183: the thing it came to beside what came back (the lab's ThingGlyph at 52)
                    HStack(alignment: .top, spacing: Space.m) {
                        if let thing = row.thing { ThingGlyph(Thing(thing), size: 52) }
                        answer(row, stepsShown: stepsShown)
                    }
                    .card(padding: Space.m + 2)
                }
            }
        }
    }

    /// Couldn't (re.window.request): the request's name as the card's title (e1 §7: FERB has no separate title), the
    /// reason in soft red, and its ways out as the chat offers them (APP-1165's fix, the chat's own calls).
    @ViewBuilder private func couldnt(_ row: TaskHistoryRow) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            if !row.name.isEmpty { Text(row.name).ink(.strong) }
            Text(row.answer.isEmpty ? Mood.failed.word : row.answer)
                .ink(.note, color: Lamp.redSoft).lineSpacing(1.5).fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            // Try again sends his own message again; without it, only the other ways out
            let message = (full?.asked ?? row.asked).map { FixMessage(text: $0) }
            let fix = (full?.fix ?? []).filter { message != nil || $0.act != .resend }
            if let notch, !fix.isEmpty {
                FixButtons(buttons: fix, key: "request " + row.id, message: message, model: notch, fills: false)
                    .padding(.top, Space.xs)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(.failed, padding: Space.m + 2)
    }

    /// Stopped (re.window.request): who stopped it, what FERB had when it stopped (its answer), and Carry on when it
    /// can go on from there (e1 §6, §7).
    @ViewBuilder private func stoppedCard(_ row: TaskHistoryRow) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            // no `stopped`: it ended on his No (e1 §7), so no one "stopped" it; its answer says how it ended
            if full == nil || full?.stopped != nil {
                Text(full?.stopped?.byOwner == false ? "FERB stopped this." : "You stopped this.").ink(.strong)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !row.answer.isEmpty {
                Text(row.answer).ink(.note, .dim).lineSpacing(1.5).fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            if full?.canCarryOn == true || row.canCarryOn {
                HStack(spacing: Space.s) {
                    ActionButton("Carry on", phase: taking == "Carry on" ? .working("Carrying on") : .idle, compact: true) {
                        take("Carry on") { await store.carryOn(row) }
                    }
                    .disabled(taking != nil)
                }
                .padding(.top, Space.xs)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: Space.m + 2)
    }

    private func take(_ label: String, _ act: @escaping () async -> Void) {
        taking = label
        Task {
            await act()
            taking = nil
            await store.readRequest(opened.taskID)
        }
    }

    @ViewBuilder private func answer(_ row: TaskHistoryRow, stepsShown: Bool) -> some View {
                VStack(alignment: .leading, spacing: Space.s) {
                    if row.status == "done_with_gaps" {
                        Text("Delivered, with parts not done").ink(.caption, weight: .medium, color: Lamp.amber)
                    } else if row.status == "interrupted" {
                        Text("Not finished").ink(.caption, weight: .medium, .faint)
                    }
                    if let parts = full?.parts, parts.count > 1 {
                        // a request in parts: each part's whole answer, as the chat shows it, never the saved index
                        // (APP-1190, ORCH-535)
                        ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                            if index > 0 { Hairline().padding(.vertical, 2) }
                            RequestPartView(part: part)
                        }
                    } else if row.answer.isEmpty {
                        Text(Mood.done.word).ink(.note, .dim)
                    } else {
                        MarkdownContent(row.answer, size: Ink.body.size).equatable()
                    }
                    if let full, full.parts.count > 1, !full.sites.isEmpty, let notch {
                        // where it went, as the chat's sites row (re.sites), in place of the index's sites line
                        VisitedSitesView(sites: VisitedSites(hosts: full.sites), model: notch)
                    }
                    if !stepsShown, let steps = row.steps, steps.total > 1 {
                        Text(ChecklistSummary.collapsed(done: steps.done, total: steps.total)).ink(.caption, .faint)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// While it is going (re.window.request, Running): the live line (or what it waits for) with the track, the page
    /// FERB sees, large, as one still frame (TaskStillFrame), under the words that say so, and Stop.
    private func now(_ row: TaskHistoryRow) -> some View {
        let item = notch?.taskItems.first { $0.backendID == row.id }
        let status = item.map { ["needs_user", "paused"].contains($0.status) ? $0.status : row.status } ?? row.status
        let line = status == "needs_user" || status == "paused" ? PlaceRequest.statusLine(status)
            : item.flatMap { $0.activity.isEmpty ? nil : $0.currentLine } ?? row.line ?? PlaceRequest.statusLine(status)
        return VStack(alignment: .leading, spacing: Space.m) {
            HStack(spacing: Space.s) {
                if status == "needs_user" {
                    Text(line).ink(.caption, color: Lamp.amber)
                } else if status == "paused" {
                    Text(line).ink(.caption, .faint)
                } else {
                    LiveLine(line)
                }
                Spacer(minLength: Space.s)
                if let steps = row.steps, steps.total > 0 {
                    StepTrack((0..<steps.total).map { $0 < steps.done ? .done : ($0 == steps.done ? .running : .waiting) })
                        .frame(width: CGFloat(min(steps.total, 8)) * 14)
                }
            }
            if let notch, let item {
                // the page FERB sees, large: one still frame, never live video in the window (TaskStillFrame)
                TaskStillFrame(preview: notch.preview(for: item))
                    .frame(maxWidth: .infinity)
                    .frame(height: 150)
                    .clipShape(Radius.shape(Radius.inner))
                    .overlay { Radius.shape(Radius.inner).strokeBorder(Lamp.amber, lineWidth: 1.5) }
                    .accessibilityLabel("What FERB sees now")
            }
            HStack(spacing: Space.s) {
                if notch != nil && item != nil { Text("What FERB sees now").ink(.caption, .faint) }
                Spacer(minLength: 0)
                Button("Stop") { Task { await store.stopRequest(row.id) } }
                    .buttonStyle(.ferb(.regular, compact: true))
                    .help("Stop only this task")
            }
        }
        .card(padding: Space.m + 2)
    }

    // MARK: His verdict and the full record

    /// Pass / Fail (`verdict.set`) once a request has ended, then "Your verdict: pass" with Change; Inspect (`trace.get`,
    /// written to a file and opened) beside it. While it runs the row is not drawn (re.window.request). His pass counts
    /// as verified for what FERB learns; his fail overrides the checker (MEM-3).
    private func judgement(_ row: TaskHistoryRow) -> some View {
        HStack(spacing: Space.s) {
            if let verdict = row.verdict, !changingVerdict {
                if verdict == "pass" { Tick(size: 10, color: Lamp.green) }
                Text("Your verdict: \(verdict)").ink(.note, .dim)
                Button("Change") { changingVerdict = true }.buttonStyle(.ferb(.quiet, compact: true))
            } else {
                Text("Your verdict").ink(.note, .faint)
                ForEach(["pass", "fail"], id: \.self) { verdict in
                    ActionButton(verdict.capitalized, phase: judging == verdict ? .working(verdict.capitalized) : .idle,
                                 compact: true) { judge(row, verdict) }
                        .disabled(judging != nil)
                }
            }
            Spacer(minLength: Space.s)
            Button("Inspect") {
                inspecting = true
                Task {
                    await store.inspect(row)
                    inspecting = false
                }
            }
            .buttonStyle(.ferb(.quiet, compact: true))
            .disabled(inspecting)
            .help("Open FERB’s full record of this task")
        }
        .padding(.leading, Space.xs)
    }

    private func judge(_ row: TaskHistoryRow, _ verdict: String) {
        judging = verdict
        Task {
            await store.setVerdict(row, verdict)
            judging = nil
            changingVerdict = false
        }
    }

    // MARK: From memory

    /// What FERB used from memory for this request (re.window.request): each memory's words, when it was kept, and
    /// Change, which opens it on Memory.
    private func memory(_ used: [UsedMemory]) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            PlaceShelfHead("From memory")
            VStack(alignment: .leading, spacing: Space.xs) {
                ForEach(Array(used.enumerated()), id: \.offset) { _, memory in
                    HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                        VStack(alignment: .leading, spacing: 1) {
                            (Text("Used ").foregroundColor(Tone.textFaint) + Text("“\(memory.words)”").foregroundColor(Tone.textDim))
                                .font(Ink.note.font).fixedSize(horizontal: false, vertical: true)
                            if let at = memory.keptAt {
                                Text("Kept on " + at.formatted(.dateTime.day().month(.wide))).ink(.caption, .faint)
                            }
                        }
                        Spacer(minLength: Space.s)
                        if !memory.id.isEmpty {
                            Button("Change") {
                                store.memoryOpened = memory.id
                                withAnimation(Motion.enter) { selection.place = WindowPlace(section: .memory) }
                            }
                            .buttonStyle(.ferb(.quiet, compact: true))
                        }
                    }
                    .padding(.leading, Space.xs)
                }
            }
        }
    }

    // MARK: The trail

    /// The request's trail: FERB's own (`trail` with the request read by its id, any request), else the steps of its
    /// checklist the chat still holds.
    private func trail(_ row: TaskHistoryRow) -> [TrailStepRow] {
        if let sent = full?.trail, !sent.isEmpty { return sent }
        return stepLines(row)
    }

    /// The request's steps as the notch's card has them (its checklist, APP-894): each step's mark, its words and what
    /// it is doing or how it ended. Empty when the chat holds no checklist for it.
    private func stepLines(_ row: TaskHistoryRow) -> [TrailStepRow] {
        guard let notch else { return [] }
        let turns = (notch.temporaryChat?.archive.turns ?? []) + notch.savedConversation.turns
        guard let checklist = turns.first(where: { $0.backendTaskID == row.id && $0.checklist != nil })?.checklist else {
            return []
        }
        let live = !checklist.finished && notch.isRunning(task: checklist.taskID)
        return StepChecklistView.lines(checklist, live: live, model: notch).map { line in
            TrailStepRow(title: line.step.label, state: Self.state(line.kind), line: line.words)
        }
    }

    static func state(_ kind: ChecklistLine.Kind) -> String {
        switch kind {
        case .done, .gaps: return "done"
        case .running, .loop: return "running"
        case .upcoming, .waiting: return "waiting"
        case .needsYou: return "asks"
        case .failed: return "failed"
        case .wontRun, .stopped, .notFinished: return "skipped"
        }
    }

    static func mark(_ state: String) -> StepMark {
        switch state {
        case "done": return .done
        case "running": return .running
        case "asks": return .asks
        case "failed": return .failed
        case "skipped", "stopped": return .skipped           // e1 §3: the step a stopped request ended on
        default: return .waiting
        }
    }

    /// The trail's count, as the lab says it: the step it is on while it runs ("2 of 4"), how far it got when he
    /// stopped it ("2 of 4 done"), else its steps and sites ("4 steps · 4 sites").
    static func trailCount(_ steps: [TrailStepRow], status: String) -> String {
        let done = steps.filter { $0.state == "done" }.count
        if PlaceRequest.ongoing.contains(status) { return PlaceRequest.onStep(done: done, total: steps.count) }
        if status == "cancelled" { return "\(done) of \(steps.count) done" }
        let sites = Set(steps.compactMap(\.site)).count
        let words = steps.count == 1 ? "1 step" : "\(steps.count) steps"
        return sites == 0 ? words : words + " · " + (sites == 1 ? "1 site" : "\(sites) sites")
    }

    private func trailColumn(_ steps: [TrailStepRow], row: TaskHistoryRow) -> some View {
        let live = PlaceRequest.isOngoing(row)
        return VStack(alignment: .leading, spacing: Space.s) {
            PlaceShelfHead("How FERB got there") {
                Text(Self.trailCount(steps, status: row.status))
                    .ink(.caption, live ? .dim : .faint).monospacedDigit()
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    TrailStepView(step: step, last: index == steps.count - 1)
                }
            }
            .padding(Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Tone.fill1, in: Radius.shape(Radius.group))
        }
    }

    // MARK: Loading

    private var loading: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            VStack(alignment: .leading, spacing: Space.s) {
                Skeleton(width: 70, height: 11).padding(.leading, Space.xs).padding(.vertical, 5)
                Skeleton(width: 340, height: 44, radius: Radius.surface)
            }
            VStack(alignment: .leading, spacing: Space.s) {
                Skeleton(width: 100, height: 11).padding(.leading, Space.xs).padding(.vertical, 5)
                Skeleton(height: 90, radius: Radius.surface)
            }
        }
    }
}

/// One step of a request's trail (the lab's TrailStep, re.window.request): its glyph on a thread to the next, what
/// FERB did, the site with its icon, its live line while it runs or what the site said when it failed, and what FERB
/// took from there.
struct TrailStepView: View {
    let step: TrailStepRow
    var last = false

    var body: some View {
        let state = RequestPlacePage.mark(step.state)
        HStack(alignment: .top, spacing: Space.s) {
            VStack(spacing: Space.xs) {
                StepGlyph(state, size: 12).padding(.top, 2)
                if !last { Rectangle().fill(Tone.hairline).frame(width: 1).frame(maxHeight: .infinity) }
            }
            .frame(width: 14)
            VStack(alignment: .leading, spacing: 3) {
                Text(step.title).ink(.note, state == .waiting || state == .skipped ? .faint : .primary)
                    .fixedSize(horizontal: false, vertical: true)
                if let site = step.site {
                    HStack(spacing: 5) {
                        Favicon(site, size: 12)
                        Text(site).ink(.caption, .dim).lineLimit(1)
                    }
                }
                if let line = step.line {
                    switch state {
                    case .running: LiveLine(line, working: false)
                    case .failed: Text(line).ink(.caption, color: Lamp.redSoft).fixedSize(horizontal: false, vertical: true)
                    case .asks: Text(line).ink(.caption, color: Lamp.amber).fixedSize(horizontal: false, vertical: true)
                    default: Text(line).ink(.caption, .faint).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if let took = step.took { Text(took).ink(.caption, .faint).fixedSize(horizontal: false, vertical: true) }
            }
            .padding(.bottom, last ? 0 : Space.m)
            Spacer(minLength: Space.s)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// One part of a request on its History page (APP-1190): its label, then its whole answer as the chat's part row shows
/// it, then what wasn't confirmed.
private struct RequestPartView: View {
    let part: RequestPart

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(part.label).ink(.caption, .faint)
            if part.answer.isEmpty {
                Text(part.state == "failed" ? "Couldn’t finish" : "Not finished").ink(.note, .dim)
            } else {
                MarkdownContent(part.answer, size: Ink.body.size).equatable()
            }
            if let note = part.unconfirmed { Caveat("Couldn’t confirm:", note) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
