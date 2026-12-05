import AppKit
import Foundation
import SwiftUI
import NotchCore
import FerbKit

struct TaskItem: Identifiable, Equatable {
    let id: String
    let backendID: String?
    let localID: UUID?
    let title: String
    let status: String
    let activity: [TaskActivity]
    var answer: String? = nil
    var artifacts: [URL] = []
    /// A running loop's line (L31); its task is standing work while no round is acting.
    var standing: String? = nil
    var isRunning: Bool { Self.isRunning(status) }
    /// Paused in place by the owner (ORCH-308, the daemon's `task.paused`): not running and not ended; it resumes in
    /// place.
    var isPaused: Bool { status == "paused" }
    /// Running or paused in place: its round picture stays by the work row (frozen while paused, APP-404).
    var isUnderway: Bool { isRunning || isPaused }
    /// Still going: running, paused, or a loop kept between its rounds. Any of them can be stopped.
    var isOngoing: Bool { isUnderway || standing != nil }
    /// APP-890: what FERB is doing now, the one line its short view and its own box show (the whole list stays in
    /// Show activity and the Tasks page). APP-893: the daemon's plain live line (`task.progress`), worded as a card
    /// row's, never a tool's name.
    var currentLine: String { activity.last.map { RowDisplay.sentence($0.title) } ?? "Starting task…" }
    static func isRunning(_ status: String) -> Bool { status == "working" || status == "needs_user" }
}

/// The chat's work row in words (APP-901, owner 2026-11-12: "this paused task shoudl also relfect in these line, loader
/// adn time"): "1 active task · 1 paused", "1 paused task", "2 paused tasks · 1 kept going". It shows no time
/// (APP-1156).
struct WorkRowWords: Equatable {
    let text: String

    init(active: Int, paused: Int, kept: Int) {
        func tasks(_ n: Int) -> String { n == 1 ? "task" : "tasks" }
        var parts: [String] = []
        if active > 0 { parts.append("\(active) active \(tasks(active))") }
        if paused > 0 { parts.append(active > 0 ? "\(paused) paused" : "\(paused) paused \(tasks(paused))") }
        if kept > 0 { parts.append("\(kept) kept going") }
        text = parts.joined(separator: " · ")
    }
}

/// The task list as last built. The notch's size reads it on every pointer move, animation frame and keystroke, so it
/// is built once per change of what it reads, never per read (owner, 2026-10-25: the notch lagged as history grew).
/// Every input invalidates it where it is set (NotchModel.swift); a loop's line reads the clock, so each read makes it.
struct TaskListCache {
    struct Built {
        let rows: [TaskItem]
        /// The rows of loops kept going, whose line is made again at each read.
        let standing: [Int]
        let active: Int
        let paused: Int
        let kept: Int
    }

    fileprivate var built: Built?
    /// The temporary chat's list (its own turns, sessions and running tasks), built while it is on.
    fileprivate var builtTemporary: Built?
    /// How many times a list was built (tests count rebuilds).
    fileprivate(set) var builds = 0

    mutating func invalidate() { built = nil; builtTemporary = nil }
}

@MainActor
extension NotchModel {
    /// Running first, then kept loops, then the newest first; a task with no turn here (recovered from the daemon)
    /// counts as newest. Never the random task id's order (owner 2026-10-25: "it shows previous on top"). The shown
    /// chat's: the temporary chat's own tasks while it is on (owner 2026-11-23: its work row and round pictures as the
    /// saved chat has them), else the saved chat's.
    var taskItems: [TaskItem] {
        let list = shownTaskList
        guard !list.standing.isEmpty else { return list.rows }
        var rows = list.rows
        let now = Date()
        for index in list.standing { rows[index].standing = standingLine(rows[index].id, now: now) }
        return rows
    }

    var activeTaskCount: Int { shownTaskList.active }

    /// Tasks the owner paused (ORCH-308): counted apart from the active ones, with no spinner.
    var pausedTaskCount: Int { shownTaskList.paused }

    /// Loops kept between their rounds (L31): standing work, counted apart from the active tasks.
    var keptGoingCount: Int { shownTaskList.kept }

    /// Whether a task of either chat runs now (the pill stays up for it, D14), whichever chat shows.
    var anyTaskRunning: Bool {
        builtTaskList.active > 0 || (temporaryChat != nil && builtTemporaryTaskList.active > 0)
    }

    /// The tasks of both chats still running or paused (their live pictures are kept).
    var underwayTaskIDs: Set<String> {
        let rows = builtTaskList.rows + (temporaryChat != nil ? builtTemporaryTaskList.rows : [])
        return Set(rows.filter(\.isUnderway).map { $0.backendID ?? $0.id })
    }

    /// The chat's work row: shown while a task runs or is paused, or a loop is kept; its spinner turns only for
    /// running work.
    var showsWorkRow: Bool { hasRunningWork || pausedTaskCount > 0 || keptGoingCount > 0 }

    /// The work row's words (APP-901).
    var workRowWords: WorkRowWords {
        WorkRowWords(active: activeTaskCount, paused: pausedTaskCount, kept: keptGoingCount)
    }

    var workRowText: String { workRowWords.text }

    /// The list the chat shows now: the temporary chat's while it is on, else the saved chat's.
    private var shownTaskList: TaskListCache.Built { temporaryChat != nil ? builtTemporaryTaskList : builtTaskList }

    private var builtTaskList: TaskListCache.Built {
        if let built = taskListCache.built { return built }
        let built = makeTaskList(.saved)
        taskListCache.built = built
        taskListCache.builds += 1
        return built
    }

    private var builtTemporaryTaskList: TaskListCache.Built {
        if let built = taskListCache.builtTemporary { return built }
        let built = makeTaskList(.temporary)
        taskListCache.builtTemporary = built
        taskListCache.builds += 1
        return built
    }

    /// The window's session changed. The list reads it only while it holds a task, and its draft only when that draft
    /// is the task's title, so typing, opening and closing keep the list.
    func taskListSessionChanged(from old: NotchSession) {
        guard taskListCache.built != nil else { return }
        if Self.taskFields(old) != Self.taskFields(session) || old.draft != session.draft && draftIsTaskTitle(session) {
            taskListCache.invalidate()
        }
    }

    private struct SessionTaskFields: Equatable {
        let local: UUID
        let backendTaskID: String?
        let attention: Bool
        let request: String?
        let activity: [TaskActivity]
    }

    /// What the list reads from a session that holds a task (`makeTaskList`), apart from its draft.
    private static func taskFields(_ work: NotchSession) -> SessionTaskFields? {
        guard let local = work.activeTaskID else { return nil }
        return SessionTaskFields(local: local, backendTaskID: work.backendTaskID, attention: work.phase == .attention,
                                 request: work.result?.request, activity: work.activity)
    }

    /// The draft is the row's title only when nothing before it names the task (`makeTaskList`).
    private func draftIsTaskTitle(_ work: NotchSession) -> Bool {
        guard let local = work.activeTaskID, work.result?.request == nil,
              work.backendTaskID.flatMap({ runningTasks[$0] }) == nil else { return false }
        let turns = source(ofTurn: local) == .temporary ? temporaryChat?.archive.turns ?? [] : savedConversation.turns
        return !turns.contains { $0.id == local }
    }

    /// Builds one chat's list from its conversation, its task sessions and its running tasks, with the open questions
    /// and loops: the same list for both chats, each with only its own (APP-1125).
    func makeTaskList(_ source: ChatSource) -> TaskListCache.Built {
        var sessions = workSessions
        if let id = session.activeTaskID { sessions[id] = session }
        sessions = sessions.filter { self.source(ofTurn: $0.key) == source }
        let running = runningTasks.filter { self.source(ofTask: $0.key) == source }
        let turns = source == .temporary ? temporaryChat?.archive.turns ?? [] : savedConversation.turns
        return makeTaskList(turns: turns, sessions: sessions, running: running)
    }

    private func makeTaskList(turns: [ConversationTurn], sessions: [UUID: NotchSession],
                              running runningTasks: [String: String]) -> TaskListCache.Built {
        var rows: [String: TaskItem] = [:]
        var asked: [String: Int] = [:]          // the conversation's order: a later turn was asked later
        for (index, turn) in turns.enumerated() where turn.backendTaskID?.isEmpty == false {
            let id = turn.backendTaskID!
            asked[id] = index
            let active = runningTasks[id] != nil || sessions.values.contains { $0.backendTaskID == id && $0.activeTaskID != nil }
            let status = TaskItem.isRunning(turn.status) && !active ? "Status unavailable" : turn.status
            rows[id] = TaskItem(id: id, backendID: id, localID: turn.id, title: Self.title(of: turn),
                                status: status, activity: [], answer: turn.visibleAnswer, artifacts: turn.artifacts)
        }
        for (local, work) in sessions where work.activeTaskID != nil {
            let id = work.backendTaskID ?? local.uuidString
            let title = work.backendTaskID.flatMap { runningTasks[$0] }
                ?? turns.first(where: { $0.id == local }).map(Self.title(of:))
                ?? work.result?.request ?? work.draft
            rows[id] = TaskItem(id: id, backendID: work.backendTaskID, localID: local,
                title: title.isEmpty ? (work.backendTaskID == nil ? "New request" : "A task from earlier") : title,
                status: work.phase == .attention ? "needs_user" : "working",
                activity: work.backendTaskID.flatMap { taskActivities[$0] } ?? work.activity)
        }
        let now = Date()
        for (id, title) in runningTasks where !id.isEmpty {
            let old = rows[id]
            // a question of its own shows first, then the owner's pause (ORCH-308, APP-901)
            let status = pendingApprovals.contains(where: { $0.taskID == id }) ? "needs_user"
                : pausedTasks.contains(id) ? "paused"
                : standingWork[id].map { $0.state == "acting" ? "working" : "standing" } ?? "working"
            rows[id] = TaskItem(id: id, backendID: id, localID: old?.localID, title: title, status: status,
                activity: taskActivities[id] ?? old?.activity ?? [], standing: standingLine(id, now: now))
        }
        // Each row's place is worked out once, not in every comparison.
        let sorted = rows.values.map { ($0, $0.isRunning, $0.isOngoing, asked[$0.id] ?? Int.max) }.sorted {
            if $0.1 != $1.1 { return $0.1 }
            if $0.2 != $1.2 { return $0.2 }
            return $0.3 != $1.3 ? $0.3 > $1.3 : $0.0.id < $1.0.id
        }.map(\.0)
        return TaskListCache.Built(rows: sorted, standing: sorted.indices.filter { sorted[$0].standing != nil },
                                   active: sorted.filter(\.isRunning).count,
                                   paused: sorted.filter(\.isPaused).count,
                                   kept: sorted.filter { $0.status == "standing" }.count)
    }

    /// "Keeping: <goal> · fixed N times · last X min ago", plus the loop's state when it waits longer or needs you.
    func standingLine(_ id: String, now: Date) -> String? {
        guard let work = standingWork[id] else { return nil }
        var parts = ["Keeping: \(work.goal)"]
        if work.rounds > 0 { parts.append("fixed \(work.rounds) \(work.rounds == 1 ? "time" : "times")") }
        if let end = work.lastRoundEnd {
            let minutes = max(0, Int(now.timeIntervalSince(end) / 60))
            parts.append(minutes == 0 ? "last just now" : minutes < 60 ? "last \(minutes) min ago" : "last \(minutes / 60) hr ago")
        }
        if work.state == "backing_off" { parts.append("waiting longer between fixes") }
        if work.state == "paused" { parts.append("paused: needs you") }
        return parts.joined(separator: " · ")
    }

    /// The task's short name (T-1055), else the owner's message, or for a task this chat didn't send, the daemon's
    /// goal (already its heading). Never an acknowledgement an older daemon sent (APP-812).
    static func title(of turn: ConversationTurn) -> String {
        if let name = turn.taskName, !name.isEmpty { return name }
        if !turn.request.isEmpty { return turn.request }
        if let goal = turn.taskGoal, !goal.isEmpty { return goal }
        return turn.plan ?? unknownTaskTitle
    }

    static let unknownTaskTitle = "A task from earlier"

    /// The sites a task's turn names (its link cards' hosts), for the Tasks row's details.
    func taskSites(_ item: TaskItem) -> [String] {
        guard let turn = shownArchive.turns.first(where: { turn in
            (item.localID != nil && turn.id == item.localID) || (item.backendID != nil && turn.backendTaskID == item.backendID)
        }) else { return [] }
        return LinkCardsRow.sites((turn.cards ?? []) + (turn.receiptCards ?? [])).all
    }

    func toggleTasks() {
        showingTasks.toggle()
        if !showingTasks { clearTaskInspection() }
        onInteraction?()
        onPresentationChange?(true)
    }

    func clearTaskInspection() {
        taskInspectionJob?.cancel()
        taskInspectionJob = nil
        taskInspectionRequest = UUID()
        inspectedTaskID = nil
        taskInspection = nil
        taskRecordURL = nil
    }

    func inspectTask(_ item: TaskItem) {
        clearTaskInspection()
        inspectedTaskID = item.id
        let request = taskInspectionRequest
        guard let backend = item.backendID, !backend.isEmpty else {
            taskInspection = "Waiting for FERB to assign this request a task."
            return
        }
        taskInspectionJob = Task {
            do {
                let trace = try await rpc.call("trace.get", params: ["task_id": backend])
                guard taskInspectionRequest == request, !Task.isCancelled else { return }
                if let outcome = trace["outcome"] as? [String: Any],
                   let result = outcome["result"] as? [String: Any], let status = result["status"] as? String {
                    inChat(source(ofTask: backend)) {
                        guard let turn = conversation.turns.first(where: { $0.backendTaskID == backend }) else { return }
                        conversation.finish(id: turn.id, answer: result["answer"] as? String ?? result["summary"] as? String ?? turn.answer,
                            status: status, artifacts: (result["artifacts"] as? [String] ?? []).filter { $0.hasPrefix("/") }.map { URL(fileURLWithPath: $0) },
                            displayText: result["display_text"] as? String, verified: result["verified"] as? Bool ?? false)
                        saveConversation()
                    }
                }
                let url = try await taskRecordFiles.write(trace)
                guard taskInspectionRequest == request, !Task.isCancelled else {
                    taskRecordFiles.discard(url)
                    return
                }
                taskRecordURL = url
            } catch {
                guard taskInspectionRequest == request, !Task.isCancelled else { return }
                taskInspection = Self.problem(error, otherwise: FixWords.recordNotRead).0
            }
        }
    }

    func isStopping(_ item: TaskItem) -> Bool {
        stoppingTaskIDs.contains(item.id) || item.localID.map { pendingStops.contains($0) } == true
    }

    func stopTask(_ item: TaskItem) {
        guard item.isOngoing, !isStopping(item) else { return }
        guard let backend = item.backendID else {
            if let local = item.localID { pendingStops.insert(local) }
            return
        }
        guard !backend.isEmpty else { return }
        stoppingTaskIDs.insert(backend)
        Task {
            do {
                _ = try await rpc.call("task.stop", params: ["task_ids": [backend]])
                await refreshDaemonStatus()
            } catch {
                showProblem(error, otherwise: FixWords.notStopped)
            }
            stoppingTaskIDs.remove(backend)
        }
    }
}

/// The tasks page in the notch (notch.progress.tasks): what is running first, each task a row card whose whole colour
/// says its state (amber asks, red couldn't, blue paused, APP-621), its state in its own words and colour, and its
/// actions as quiet buttons. The words are FERB's own.
struct TaskListView: View {
    @ObservedObject var model: NotchModel

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.s) {
                Button(action: model.toggleTasks) { Label("Back", systemImage: "chevron.left") }
                    .buttonStyle(.ferb(.quiet, compact: true))
                Text("Tasks").ink(.strong)
                Text(Self.summary(model.taskItems, asks: model.pendingApprovals)).ink(.caption, .dim)
                Spacer()
            }
            .frame(height: Metric.controlCompact)
            ScrollView {
                // Lazy: a day of a hundred tasks opens and updates as fast as a few (owner 2026-11-08).
                LazyVStack(alignment: .leading, spacing: Space.s) {
                    if model.taskItems.isEmpty {
                        VStack(spacing: Space.xs) {
                            Text("No tasks yet.").ink(.body, .dim)
                            Text("When you ask FERB to do something, it shows here while it runs.").ink(.caption, .faint)
                        }
                        .frame(maxWidth: .infinity).frame(height: 160)
                    }
                    ForEach(model.taskItems) { item in row(item) }
                }
            }
        }
    }

    private func row(_ item: TaskItem) -> some View {
        let question = model.pendingApprovals.first { item.backendID != nil && $0.taskID == item.backendID }
        let inspected = model.inspectedTaskID == item.id
        return VStack(alignment: .leading, spacing: Space.s) {
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title).ink(.strong).textSelection(.enabled)
                    .lineLimit(inspected ? nil : 2).fixedSize(horizontal: false, vertical: true)
                status(item, asks: question != nil)
            }
            if inspected { details(item).transition(.arrive) }
            HStack(spacing: Space.xs) {
                if let question {
                    Button("Answer") {
                        // The question waits on the composer; the owner asked to answer it (APP-1161).
                        model.toggleTasks()
                        model.focusQuestion(question.id)
                    }
                    .buttonStyle(.ferb(.primary, compact: true))
                }
                Button(inspected ? "Hide details" : "Details") {
                    if inspected { model.clearTaskInspection() } else { model.inspectTask(item) }
                }
                .buttonStyle(.ferb(.quiet, compact: true))
                Spacer()
                if item.isOngoing {
                    ActionButton("Stop task", phase: model.isStopping(item) ? .working("Stopping") : .idle,
                                 rank: .quiet, compact: true) { model.stopTask(item) }
                        .help("Stop only this task")
                }
            }
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint(item, asks: question != nil).map(\.fill) ?? Tone.fill1, in: Radius.shape(Radius.inner))
        .animation(Motion.move, value: inspected)
    }

    /// The row's state in its colour: amber needs you, red couldn't, the owner's blue paused (APP-621).
    private func tint(_ item: TaskItem, asks: Bool) -> CardTint? {
        if asks || item.status == "needs_user" { return .asks }
        if item.status == "failed" { return .failed }
        if item.isPaused { return .paused }
        return nil
    }

    @ViewBuilder private func status(_ item: TaskItem, asks: Bool) -> some View {
        let words = status(item)
        if asks || item.status == "needs_user" {
            Text(words).ink(.caption, weight: .medium, color: Lamp.amber)
        } else if item.status == "done_with_gaps" {
            Text(words).ink(.caption, weight: .semibold, color: Lamp.amber)
        } else if item.status == "failed" {
            Text(words).ink(.caption, color: Lamp.redSoft)
        } else if item.isPaused {
            Text(words).ink(.caption, color: Lamp.blue)
        } else if item.isRunning {
            LiveLine(words)
        } else if item.status == "done" {
            // a finished task's words alone, no green tick (the owner, 2026-12-04, APP-1185)
            Text(words).ink(.caption, .dim)
        } else {
            Text(words).ink(.caption, .faint)
        }
    }

    @ViewBuilder private func details(_ item: TaskItem) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Hairline()
            if let answer = item.answer, !answer.isEmpty {
                MarkdownContent(answer, size: Ink.note.size).equatable()
            }
            // the files and sites as chips, one row (notch.progress.tasks, "Details open")
            let sites = model.taskSites(item)
            if !item.artifacts.isEmpty || !sites.isEmpty {
                FlowRow(spacing: Space.xs) {
                    ForEach(item.artifacts, id: \.self) { url in FileChip(url: url, model: model) }
                    if let first = sites.first {
                        Button { _ = model.openSite(first) } label: { SitesChip(first, more: sites.count - 1) }
                            .buttonStyle(.plain)
                    }
                }
            }
            // the activity as plain lines in FERB's words
            VStack(alignment: .leading, spacing: 3) {
                ForEach(item.activity) { event in
                    Text(event.title).ink(.caption, .faint).textSelection(.enabled)
                }
            }
            if let url = model.taskRecordURL {
                HStack(spacing: Space.xs) {
                    Button("Open full record") { model.onOpenDocument?(url) }.buttonStyle(.ferb(.regular, compact: true))
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                        .buttonStyle(.ferb(.quiet, compact: true))
                }
            } else if let said = model.taskInspection {
                Text(said).ink(.caption, .faint).fixedSize(horizontal: false, vertical: true)
            } else {
                LiveLine("Preparing the full record")
            }
        }
    }

    /// Each state in FERB's words, never the engine's (notch.progress.tasks): "Couldn’t finish: …", "Stopped by you",
    /// "Not finished", "Paused: …", "Status unavailable".
    private func status(_ item: TaskItem) -> String {
        if item.backendID == nil && item.isRunning { return "Sending request" }
        if item.status == "needs_user" { return "Needs your answer" }
        if let standing = item.standing { return standing }
        if item.status == "working" { return item.activity.last?.title ?? "Working" }
        return Self.words(item.status, answer: item.answer, pausedWhy: item.backendID.flatMap { model.pausedWhy[$0] })
    }

    /// A row's words for an ended, paused or unknown state.
    static func words(_ status: String, answer: String?, pausedWhy: String? = nil) -> String {
        switch status {
        case "done", "done_unverified": return "Done"
        case "done_with_gaps": return "Delivered, with parts not done"      // ORCH-651
        case "failed":
            let why = answer.flatMap { $0.split(whereSeparator: \.isNewline).first.map(String.init) }?
                .trimmingCharacters(in: .whitespaces)
            return why.map { $0.isEmpty ? "Couldn’t finish" : "Couldn’t finish: " + $0 } ?? "Couldn’t finish"
        case "stopped": return "Stopped by you"
        // a request stopped (by him, by FERB's stop) or ended on his No: the engine stores each as cancelled
        case "cancelled": return "Stopped"
        case "interrupted": return "Not finished"
        case "paused": return pausedWhy.map { "Paused: " + $0 } ?? "Paused"
        case "standing": return "Kept going"
        default: return "Status unavailable"
        }
    }

    /// The page's summary: "2 running · 1 paused · 1 needs you" (and "· 1 kept going"); nothing with no tasks.
    static func summary(_ items: [TaskItem], asks: [DaemonApproval]) -> String {
        guard !items.isEmpty else { return "" }
        let running = items.filter(\.isRunning).count
        let paused = items.filter(\.isPaused).count
        let needs = items.filter { item in
            item.status == "needs_user" || asks.contains { item.backendID != nil && $0.taskID == item.backendID }
        }.count
        let kept = items.filter { $0.status == "standing" }.count
        var pieces = ["\(running) running"]
        if paused > 0 { pieces.append("\(paused) paused") }
        if needs > 0 { pieces.append("\(needs) needs you") }
        if kept > 0 { pieces.append("\(kept) kept going") }
        return pieces.joined(separator: " · ")
    }
}
