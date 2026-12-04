import AppKit
import SwiftUI
import NotchCore
import FerbKit

/// A request opened from Today or History (the redesign's re.window.request): what the owner asked, what came of it (or
/// what it is doing now, with Stop), his verdict with Inspect, and its steps as FERB has them. The way back is above the
/// title. The lab's trail with each site and page picture, and what FERB used from memory, need records FERB doesn't
/// keep yet (not in Bundle 1): the page shows the facts it has.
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

    /// The request in the list, in History's search, or read by its id (APP-1182: one found older than the loaded
    /// pages).
    private var row: TaskHistoryRow? { store.request(opened.taskID) }
    /// The same request read by its id, with his own message and its parts in full (APP-1190).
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
        let steps = stepLines(row)
        HStack(alignment: .top, spacing: Space.xl) {
            VStack(alignment: .leading, spacing: Space.xl) {
                asked(row)
                outcome(row, stepsShown: !steps.isEmpty)
                judgement(row)
            }
            .frame(maxWidth: steps.isEmpty ? .infinity : 372, alignment: .leading)
            if !steps.isEmpty { stepsColumn(steps, live: PlaceRequest.isOngoing(row)) }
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
        case "cancelled": state = end.map { "You stopped it \(when($0))." } ?? "You stopped it."
        case "interrupted": state = "Not finished."
        case "done_with_gaps": state = "Delivered, with parts not done."
        default: state = end.map { "Done \(when($0))." } ?? "Done."
        }
        return [asked, state].compactMap { $0 }.joined(separator: " ")
    }

    // MARK: What the owner asked

    private func asked(_ row: TaskHistoryRow) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            PlaceShelfHead("You asked")
            // his own message as the chat shows it (APP-576, APP-816: a message is at most the chat's width less its
            // sides); the goal FERB restated only when the chat kept none (APP-1190)
            Text(full?.asked ?? (row.goal.isEmpty ? row.name : row.goal)).ink(.body, color: .white)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, Space.m)
                .padding(.vertical, Space.s)
                .background(Lamp.blue, in: Radius.shape(Radius.surface))
                .frame(maxWidth: Metric.chatWidth - 2 * Metric.chatSide, alignment: .leading)
        }
    }

    // MARK: What came of it

    @ViewBuilder private func outcome(_ row: TaskHistoryRow, stepsShown: Bool) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            PlaceShelfHead(PlaceRequest.isOngoing(row) ? "Now" : "What came back")
            switch row.status {
            case "planned", "running", "needs_user", "paused": now(row)
            case "failed":
                Text(row.answer.isEmpty ? Mood.failed.word : row.answer).ink(.note, color: Lamp.redSoft)
                    .lineSpacing(1.5).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    .card(.failed, padding: Space.m + 2)
            case "cancelled":
                VStack(alignment: .leading, spacing: Space.s) {
                    Text("Stopped by you.").ink(.strong)
                    if !row.answer.isEmpty {
                        Text(row.answer).ink(.note, .dim).lineSpacing(1.5).fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                }
                .card(padding: Space.m + 2)
            default:
                // APP-1183: the thing it came to beside what came back (the lab's ThingGlyph at 52)
                HStack(alignment: .top, spacing: Space.m) {
                    if let thing = row.thing { ThingGlyph(Thing(thing), size: 52) }
                    answer(row, stepsShown: stepsShown)
                }
                .card(padding: Space.m + 2)
            }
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

    /// While it is going: its live picture, the live line (or what it waits for), the count and Stop.
    private func now(_ row: TaskHistoryRow) -> some View {
        let item = notch?.taskItems.first { $0.backendID == row.id }
        let status = item.map { ["needs_user", "paused"].contains($0.status) ? $0.status : row.status } ?? row.status
        let line = status == "needs_user" || status == "paused" ? PlaceRequest.statusLine(status)
            : item?.currentLine ?? PlaceRequest.statusLine(status)
        return VStack(alignment: .leading, spacing: Space.m) {
            HStack(spacing: Space.s) {
                if let notch, let item {
                    PreviewCircle(loaded: true) { TaskVideoView(preview: notch.preview(for: item), compact: true) }
                }
                if status == "needs_user" {
                    Text(line).ink(.caption, color: Lamp.amber)
                } else if status == "paused" {
                    Text(line).ink(.caption, .faint)
                } else {
                    LiveLine(line)
                }
                Spacer(minLength: Space.s)
                if let steps = row.steps, steps.total > 1 {
                    StepTrack((0..<steps.total).map { $0 < steps.done ? .done : ($0 == steps.done ? .running : .waiting) })
                        .frame(width: CGFloat(min(steps.total, 8)) * 14)
                    Text(ChecklistSummary.count(done: steps.done, total: steps.total)).ink(.caption, .dim).monospacedDigit()
                }
            }
            HStack(spacing: Space.s) {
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
    /// written to a file and opened) always. His pass counts as verified for what FERB learns; his fail overrides the
    /// checker (MEM-3).
    private func judgement(_ row: TaskHistoryRow) -> some View {
        HStack(spacing: Space.s) {
            if !PlaceRequest.isOngoing(row) {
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

    // MARK: Its steps

    /// The request's steps as the notch's card has them (its checklist, APP-894): each step's mark, its words and what
    /// it is doing or how it ended. Empty when the chat holds no checklist for it.
    private func stepLines(_ row: TaskHistoryRow) -> [Step] {
        guard let notch else { return [] }
        let turns = (notch.temporaryChat?.archive.turns ?? []) + notch.savedConversation.turns
        guard let checklist = turns.first(where: { $0.backendTaskID == row.id && $0.checklist != nil })?.checklist else {
            return []
        }
        let live = !checklist.finished && notch.isRunning(task: checklist.taskID)
        return StepChecklistView.lines(checklist, live: live, model: notch).map { line in
            Step(line.step.label, Self.mark(line.kind), line: line.words)
        }
    }

    static func mark(_ kind: ChecklistLine.Kind) -> StepMark {
        switch kind {
        case .done, .gaps: return .done
        case .running, .loop: return .running
        case .upcoming, .waiting: return .waiting
        case .needsYou: return .asks
        case .failed: return .failed
        case .wontRun, .stopped, .notFinished: return .skipped
        }
    }

    private func stepsColumn(_ steps: [Step], live: Bool) -> some View {
        let done = steps.filter { $0.state == .done }.count
        return VStack(alignment: .leading, spacing: Space.s) {
            PlaceShelfHead("Steps") {
                Text(live ? ChecklistSummary.count(done: done, total: steps.count)
                          : ChecklistSummary.collapsed(done: done, total: steps.count))
                    .ink(.caption, live ? .dim : .faint).monospacedDigit()
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    stepRow(step, last: index == steps.count - 1)
                }
            }
            .padding(Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Tone.fill1, in: Radius.shape(Radius.group))
        }
    }

    /// One step on its thread to the next: its glyph, its words, and what it does now or why it stopped.
    private func stepRow(_ step: Step, last: Bool) -> some View {
        HStack(alignment: .top, spacing: Space.s) {
            VStack(spacing: Space.xs) {
                StepGlyph(step.state, size: 12).padding(.top, 2)
                if !last { Rectangle().fill(Tone.hairline).frame(width: 1).frame(maxHeight: .infinity) }
            }
            .frame(width: 14)
            VStack(alignment: .leading, spacing: 3) {
                Text(step.title).ink(.note, step.state == .waiting || step.state == .skipped ? .faint : .primary)
                    .fixedSize(horizontal: false, vertical: true)
                if let line = step.line {
                    if step.state == .running {
                        LiveLine(line, working: false)
                    } else {
                        Text(line).ink(.caption, color: step.state == .failed ? Lamp.redSoft
                                       : (step.state == .asks ? Lamp.amber : Tone.textFaint))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.bottom, last ? 0 : Space.m)
            Spacer(minLength: Space.s)
        }
        .fixedSize(horizontal: false, vertical: true)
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
