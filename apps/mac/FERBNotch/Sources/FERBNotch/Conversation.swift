import Foundation
import NotchCore

@MainActor
extension NotchModel {
    /// Typing stays enabled while a question is open; the question is shown inline in the chat (spec §4.7).
    var canCompose: Bool { session.phase != .listening }
    var hasRunningWork: Bool { activeTaskCount > 0 }
    var displayPhase: SessionPhase {
        if !pendingApprovals.isEmpty { return .attention }
        if hasRunningWork && session.phase != .attention { return .working }
        return session.phase == .working && isStanding(session) ? .ready : session.phase
    }
    /// A newly created background task takes precedence over an older approval/result color on the compact marker.
    var indicatorSignal: String {
        "\(taskStateRevision):\(hasRunningWork ? SessionPhase.working : displayPhase):\(runningTasks.keys.sorted())"
    }
    var indicatorPhase: SessionPhase {
        if expanded || acknowledgedIndicatorSignal == indicatorSignal { return .ready }
        return hasRunningWork ? .working : displayPhase
    }
    var workStatus: String {
        let active = workSessions.values.filter { $0.activeTaskID != nil && !isStanding($0) }
        if active.count > 1 { return "\(active.count) requests running" }
        return (session.activeTaskID != nil && !isStanding(session) ? session : active.first)?.activity.last?.title ?? "Working…"
    }
    /// A session whose task is a loop between its rounds (L31): standing work, not running work, until a round acts.
    func isStanding(_ work: NotchSession) -> Bool {
        guard let id = work.backendTaskID, let loop = standingWork[id] else { return false }
        return loop.state != "acting"
    }
    var visibleEntries: [TranscriptEntry] {
        // The temporary chat shows whole, on no day: it is one conversation held in memory (TemporaryChatModel.swift)
        if let temporary = temporaryChat {
            if let shown = shownTranscript, shown.day == .distantPast { return shown.entries }
            let entries = temporary.archive.transcript()
            shownTranscript = (.distantPast, entries)
            return entries
        }
        let day = Calendar.current.startOfDay(for: followsToday ? Date() : selectedDay)
        if let shown = shownTranscript, shown.day == day { return shown.entries }
        let all = conversation.transcript(on: day)
        // A day shows its newest page; earlier entries come in as the owner scrolls up (APP-806)
        let entries = window(for: day, all: all).shown(all)
        shownTranscript = (day, entries)
        return entries
    }
    /// Open questions that belong to no card row shown here (APP-300's placement, kept for what reads it). Every open
    /// question is answered on the composer now (APP-1161, `dockQuestions`), none in the transcript.
    var inlineQuestions: [DaemonApproval] {
        guard viewingToday || inTemporaryChat else { return [] }
        let approvals = shownApprovals
        let placed = shownArchive.rowPlacements(approvals)
        guard !placed.isEmpty else { return approvals }
        let shown = Set(visibleEntries.compactMap { entry -> UUID? in
            if case let .turn(turn, _) = entry { return turn.id } else { return nil }
        })
        return approvals.filter { approval in placed[approval.id].map { !shown.contains($0.turnID) } ?? true }
    }
    /// The memory import's card at the end of today's chat (MEM-456): live state, after the open questions.
    var inlineMemoryImport: MemoryImportCard? { viewingToday ? memoryImport : nil }
    /// Whether the chat draws its transcript (entries, the memory import's live card; the open questions wait on the
    /// composer, APP-1161): the one test the body's layout, its greeting and its height all read. A day sized as empty
    /// while it draws a transcript pushed the chat's rows and the composer out of the panel (owner 2026-11-23: "its
    /// blank after i approved all the memory messages": the import's card with nothing else to show).
    var showsTranscript: Bool { !visibleEntries.isEmpty || inlineMemoryImport != nil }
    /// The open questions shown inside this turn's card, by part (APP-300). Live state: only in today's chat.
    func rowQuestions(_ turn: ConversationTurn) -> [String: [DaemonApproval]] {
        let approvals = shownApprovals
        guard viewingToday || inTemporaryChat, turn.card != nil, !approvals.isEmpty else { return [:] }
        let placed = shownArchive.rowPlacements(approvals)
        return Dictionary(grouping: approvals.filter { placed[$0.id]?.turnID == turn.id }) { placed[$0.id]!.part }
    }
    /// The task a question belongs to: its goal, or its short id when the goal isn't known (a secret prompt must
    /// always say which task asks).
    func questionContext(_ approval: DaemonApproval) -> String? {
        guard let taskID = approval.taskID, !taskID.isEmpty else { return nil }
        if let goal = runningTasks[taskID], !goal.isEmpty { return goal }
        if let turn = (temporaryChat?.archive.turns ?? []).first(where: { $0.backendTaskID == taskID })
            ?? savedConversation.turns.first(where: { $0.backendTaskID == taskID }) {
            let title = Self.title(of: turn)
            if title != Self.unknownTaskTitle { return title }
        }
        return "Task " + String(taskID.prefix(8))
    }
    var viewingToday: Bool { followsToday || Calendar.current.isDateInToday(selectedDay) }

    /// Each stream owns a task session; the composer belongs to the window.
    func withWorkSession(_ id: UUID, action: () -> Void) {
        let foreground = session
        let attentionBefore = attentionStartedAt
        let isSelected = session.activeTaskID == id
        if !isSelected {
            guard let work = workSessions[id], work.activeTaskID != nil else { return }
            session = work
            // what shows is the window's: an arrival in the frame peeks or not by the chat as the owner sees it, never
            // by the snapshot's own (APP-1161)
            if foreground.isExpanded { session.expand() } else { session.collapse() }
        }
        defer {
            if session.activeTaskID != nil { workSessions[id] = session }
            else { workSessions.removeValue(forKey: id) }
            if !isSelected { session = foreground }
            session.draft = foreground.draft
            // Presentation belongs to the window, never a background work snapshot. An arrival during the frame opens
            // the chat only where arrivals still open it (window mode, the tour); in the notch it peeks (APP-1161).
            let arrivalOpens = attentionBefore != attentionStartedAt && (chatInWindow || introLine != nil || tourRunning)
            if foreground.isExpanded || arrivalOpens { session.expand() } else { session.collapse() }
            onBackgroundChange?(true)
        }
        action()
    }

    /// The owner's "Let the AI see" under a message (GATE-602, owner GATE-601: lasting until taken back in Settings →
    /// Data): FERB stops hiding the one identifier saved as `name`.
    func showIdentifier(_ name: String, turnID: UUID) {
        Task { @MainActor in
            guard (try? await rpc.call("secrets.unmask", params: ["name": name])) != nil else { return }
            inChat(source(ofTurn: turnID)) {
                conversation.markShown(id: turnID, name: name)
                saveConversation()
            }
        }
    }

    /// Keeps the saved chat. The temporary chat is never kept (ORCH-702): inside `inChat(.temporary)` nothing is written.
    func saveConversation() {
        guard chatSource == .saved else { return }
        // In FERB's database (APP-805): the entries that changed are written; the preferences archive stays as it was.
        if chatStore.store == .daemon { writeHistorySoon(); return }
        guard !archiveBlocked else {
            promptError = "Earlier history couldn’t be read or set aside, so new messages aren’t being saved."
            return
        }
        do { preferences.set(try JSONEncoder().encode(conversation.forStorage()), forKey: "FERBConversationArchive") }
        catch { showProblem(error, otherwise: FixWords.historyNotSaved) }     // MAC-29: the encoder's words to the log
    }

    /// `focus: false`: FERB itself shows the day (the intro), without taking focus (rule 10).
    func selectDay(_ day: Date, focus: Bool = true) {
        followsToday = Calendar.current.isDateInToday(day)
        resetWindow(day)                    // opened again: its newest page (APP-806)
        selectedDay = Calendar.current.startOfDay(for: day)
        showingHistory = false
        showingSources = false
        showingActivity = false
        if focus {
            onInteraction?()
            onPresentationChange?(true)
        } else {
            onBackgroundChange?(true)
        }
    }

    func recordAnswer(announce: Bool, displayText: String? = nil, verified: Bool = false) {
        guard let receipt = session.result else { return }
        // APP-919: the session's own turn, else the task's newest turn; never an earlier turn the task ran under before a
        // later message restarted it (it has its answer: the end said again there was a third copy, live 2026-11-15)
        let existing = conversation.turns.first { $0.id == receipt.id }
            ?? receipt.backendTaskID.flatMap { task in conversation.turns.last { $0.backendTaskID == task } }
        let id = existing?.id ?? receipt.id
        if receipt.isResumed {
            // A task this chat didn't send (reconnected or recovered): its request is the daemon's goal, never shown
            // as words the owner typed.
            conversation.begin(id: id, request: "", sources: receipt.sources, date: receipt.createdAt, goal: receipt.request)
        } else {
            conversation.begin(id: id, request: receipt.request, sources: receipt.sources, date: receipt.createdAt, unredacted: true)
        }
        if let taskID = receipt.backendTaskID { conversation.bind(id: id, taskID: taskID) }
        conversation.finish(id: id, answer: receipt.answer, status: receipt.status, artifacts: receipt.artifacts,
            displayText: displayText, verified: verified)
        saveConversation()
        onBackgroundChange?(true)
    }
}
