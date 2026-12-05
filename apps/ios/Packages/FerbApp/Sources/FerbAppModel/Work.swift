import FerbDesign
import FerbMobile
import Foundation

// The Tasks tab and the home screen's list (MobileScreens.swift PhoneTasksPage, HomePage), from the same transcript
// the chat draws, or from the Mac's own list (Android: model/Work.kt): what waits for the owner, what runs, what
// finished (PHN-13: "Tasks is a tab: what runs, how far, Stop per task, what ran before").

/// How far a task is: parts done of all.
public struct WorkProgress: Equatable, Sendable {
    public let done: Int
    public let total: Int

    public init(done: Int, total: Int) {
        self.done = done
        self.total = total
    }
}

/// One task as the Tasks tab and the home screen list it. `entry` opens it in the chat; `approvalId` its question.
public struct WorkItem: Equatable, Sendable {
    public var kind: MarkKind
    public var title: String
    public var detail: String
    public var progress: WorkProgress? = nil
    public var entry: String? = nil
    public var approvalId: String? = nil
    public var taskId: String? = nil
    /// Paused (the redesign's phonemore.tasks, Long work): the row is dim and still, "Paused" leading its line
    /// (`detail` what follows it).
    public var paused: Bool = false
    /// What came back, as the thing it is (e3 contract §2, PHN-869: the Mac's `TaskRow.thing`, or `resultThing` over a
    /// turn's answer cards), for a finished row only; the sites its result names.
    public var thing: Thing? = nil
    public var sites: [String] = []
    /// Its state in the engine's word (working, needs_user, paused, standing, done, done_with_gaps, failed, stopped,
    /// cancelled, interrupted, ...): the Tasks tab says it in FERB.app's words (kb PHN-900). Empty when not known.
    public var status: String = ""
    /// What FERB answered, whole and plain (its first line is `detail`); Inspect shows it (kb PHN-900).
    public var answer: String = ""
    /// What a running task did so far, one line each (its live step rows); Inspect lists them (kb PHN-900).
    public var activity: [String] = []

    public init(kind: MarkKind, title: String, detail: String, progress: WorkProgress? = nil, entry: String? = nil,
                approvalId: String? = nil, taskId: String? = nil, paused: Bool = false, thing: Thing? = nil, sites: [String] = [],
                status: String = "", answer: String = "", activity: [String] = []) {
        self.thing = thing
        self.sites = sites
        self.status = status
        self.answer = answer
        self.activity = activity
        self.kind = kind
        self.title = title
        self.detail = detail
        self.progress = progress
        self.entry = entry
        self.approvalId = approvalId
        self.taskId = taskId
        self.paused = paused
    }
}

public struct Work: Equatable, Sendable {
    public var waiting: [WorkItem]
    public var running: [WorkItem]
    public var earlier: [WorkItem]

    public init(waiting: [WorkItem], running: [WorkItem], earlier: [WorkItem]) {
        self.waiting = waiting
        self.running = running
        self.earlier = earlier
    }

    public static let empty = Work(waiting: [], running: [], earlier: [])
    public var isEmpty: Bool { waiting.isEmpty && running.isEmpty && earlier.isEmpty }
}

public enum WorkModel {
    /// `asking` is the app's line for a question with no title of its own.
    public static func of(_ view: TranscriptView?, asking: String) -> Work {
        guard let view else { return .empty }
        var live: [String: LiveView] = [:]
        for l in view.live { live[l.entry] = l }
        let turns: [TurnItem] = view.items.compactMap { if case .turn(let t) = $0 { return t } else { return nil } }
        var byTask: [String: TurnItem] = [:]
        for t in turns { if let id = t.taskId { byTask[id] = t } }
        var waiting = Questions.open(view.questions).map { q -> WorkItem in
            let turn = q.taskId.flatMap { byTask[$0] }
            return WorkItem(kind: .asking, title: turn.map(title) ?? (q.title ?? asking), detail: q.title ?? oneLine(q.reason),
                            entry: turn?.entry, approvalId: q.approvalId, taskId: q.taskId)
        }
        var running: [WorkItem] = []
        var earlier: [WorkItem] = []
        for t in turns.reversed() {
            if t.taskId == nil && t.card == nil && t.checklist == nil { continue }
            let l = live[t.entry]
            let prog = progress(t)
            if l != nil || t.status == "working" || t.status == "needs_user" {
                let detail = l?.line?.text ?? l?.activity ?? l?.rows.first(where: \.spinner)?.words ?? t.firstReply?.planLine ?? ""
                let kind: MarkKind = (l?.state == "needs_you" || t.status == "needs_user") ? .asking : .running
                let status: String
                switch l?.state {
                case "paused": status = "paused"
                case "sleeping": status = "standing"
                case "needs_you": status = "needs_user"
                default: status = t.status == "needs_user" ? "needs_user" : "working"
                }
                place(WorkItem(kind: kind, title: title(t), detail: detail, progress: prog, entry: t.entry, taskId: t.taskId ?? t.card?.taskId ?? t.checklist?.taskId,
                               paused: l?.state == "paused", status: status,
                               activity: (l?.rows ?? []).compactMap { r in r.words.flatMap { $0.isBlank ? nil : $0 } }),
                      &waiting, &running)
            } else if t.status != "merged" {
                let mark = ChatModel.markOf(t.status)
                let answer = t.answer.map { ChatModel.plain($0.displayText ?? $0.text) } ?? ""
                earlier.append(WorkItem(kind: mark, title: title(t), detail: said(answer, mark),
                                        entry: t.entry, taskId: t.taskId,
                                        thing: mark == .done ? resultThing(cards: t.answer?.cards ?? []) : nil,
                                        status: t.status, answer: answer.trimmingCharacters(in: .whitespacesAndNewlines)))
            }
        }
        return Work(waiting: waiting, running: running, earlier: earlier)
    }

    /// The Tasks tab from the Mac's own list (`tasks.list`: every task, not only the ones this chat started): what
    /// waits for the owner is `waiting` (the open questions); a task runs while its status is not a finished one;
    /// `chat` gives the chat entry of a task this conversation holds, so a tap opens it there. A running row's line is
    /// what FERB is doing now in code's words (`live`, the running tasks this phone follows, by task id), never its goal
    /// (the redesign's phonemore.tasks, PT-G3).
    public static func fromMac(_ rows: [TaskRow], waiting: [WorkItem], chat: Work, live: [RunTask] = []) -> Work {
        var lines: [String: RunTask] = [:]
        for t in live { if let id = t.taskId { lines[id] = t } }
        var entries: [String: String?] = [:]
        for w in chat.running + chat.earlier { if let id = w.taskId { entries[id] = w.entry } }
        var did: [String: [String]] = [:]
        for w in chat.waiting + chat.running { if let id = w.taskId { did[id] = w.activity } }
        var waiting = waiting
        var running: [WorkItem] = []
        var earlier: [WorkItem] = []
        for r in rows {
            let title = oneLine(r.name.isEmpty ? r.goal : r.name)
            let progress = r.stepsTotal.flatMap { $0 > 0 ? WorkProgress(done: Int(r.stepsDone ?? 0), total: Int($0)) : nil }
            let mark = ChatModel.markOf(r.status)
            let finished = finishedStates.contains(r.status) || mark == .done || mark == .failed
            let entry = entries[r.taskId] ?? nil
            if !finished {
                let kind: MarkKind = mark == .asking ? .asking : .running
                let now = lines[r.taskId]
                let paused = r.status == "paused" || now?.paused == true
                place(WorkItem(kind: kind, title: title, detail: now?.line ?? r.line ?? "", progress: progress,
                               entry: entry, taskId: r.taskId, paused: paused, status: paused ? "paused" : r.status,
                               activity: did[r.taskId] ?? []), &waiting, &running)
            } else {
                let answer = ChatModel.plain(r.answer)
                earlier.append(WorkItem(kind: mark, title: title, detail: said(answer, mark), entry: entry, taskId: r.taskId,
                                        thing: mark == .done ? r.thing : nil, sites: r.sites,
                                        status: r.status, answer: answer.trimmingCharacters(in: .whitespacesAndNewlines)))
            }
        }
        return Work(waiting: waiting, running: running, earlier: earlier)
    }

    /// A task that waits for the owner is listed under what waits for him, never as running; once only, so a task
    /// whose open question is listed there already isn't listed again (owner 2026-11-23: two ChatGPT watches asking
    /// him were under Running).
    private static func place(_ item: WorkItem, _ waiting: inout [WorkItem], _ running: inout [WorkItem]) {
        if item.kind != .asking { running.append(item) }
        else if item.taskId == nil || !waiting.contains(where: { $0.taskId == item.taskId }) { waiting.append(item) }
    }

    private static let finishedStates: Set<String> = [
        "done", "failed", "stopped", "cancelled", "interrupted", "done_with_gaps", "done_unverified", "merged",
    ]

    static func progress(_ t: TurnItem) -> WorkProgress? {
        if let c = t.card { return WorkProgress(done: Int(c.done), total: Int(c.total)) }
        if let c = t.checklist { return WorkProgress(done: c.ended.count, total: c.steps.count) }
        return nil
    }

    /// What a finished task said: a failure's reason whole, on as many lines as it needs (PT-G1); else its first line.
    static func said(_ answer: String, _ mark: MarkKind) -> String {
        mark == .failed ? answer.trimmingCharacters(in: .whitespacesAndNewlines) : oneLine(answer)
    }

    public static func title(_ t: TurnItem) -> String { oneLine(t.taskName ?? t.words?.text ?? t.goal ?? "") }

    public static func oneLine(_ s: String) -> String {
        let line = (s.lines.first { !$0.isBlank } ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return line.count > 90 ? String(line.prefix(89)) + "…" : line
    }
}

/// How a task's state reads in the Tasks tab, as FERB.app's TaskListView colours it (kb PHN-900).
public enum TaskTone: Equatable, Sendable { case asks, gaps, failed, paused, running, done, other }

/// The Tasks tab's words for a task's state (the catalog's tl_*), FERB.app's TaskListView.status words.
public struct TaskWords: Sendable {
    public var sending = "Sending request"
    public var needsAnswer = "Needs your answer"
    public var working = "Working"
    public var done = "Done"
    public var gaps = "Delivered, with parts not done"
    public var failed = "Couldn’t finish"
    public var failedWhy: @Sendable (String) -> String = { "Couldn’t finish: " + $0 }
    public var stoppedByYou = "Stopped by you"
    public var stopped = "Stopped"
    public var notFinished = "Not finished"
    public var paused = "Paused"
    public var pausedWhy: @Sendable (String) -> String = { "Paused: " + $0 }
    public var keptGoing = "Kept going"
    public var unknown = "Status unavailable"

    public init() {}

    /// The app's own words, from its string catalog.
    public static var app: TaskWords {
        var w = TaskWords()
        w.sending = L.s("tl_sending"); w.needsAnswer = L.s("tl_needs_answer"); w.working = L.s("tl_working")
        w.done = L.s("tl_done"); w.gaps = L.s("tl_gaps"); w.failed = L.s("tl_failed")
        w.failedWhy = { L.s("tl_failed_why", $0) }
        w.stoppedByYou = L.s("tl_stopped_by_you"); w.stopped = L.s("tl_stopped"); w.notFinished = L.s("tl_not_finished")
        w.paused = L.s("tr_paused"); w.pausedWhy = { L.s("tl_paused_why", $0) }
        w.keptGoing = L.s("tl_kept_going"); w.unknown = L.s("tl_unknown")
        return w
    }
}

/// One task in the Tasks tab (kb PHN-900): its state in FERB.app's words and colour, whether it is still going (Stop
/// task) and the question that waits on it (Answer request).
public struct TaskLine: Equatable, Sendable, Identifiable {
    public var key: String
    public var item: WorkItem
    public var words: String
    public var tone: TaskTone
    public var ongoing: Bool
    public var question: String?
    public var id: String { key }

    /// The card's colour: amber asks, red couldn't, blue paused (FERB.app's TaskListView.tint).
    public var tint: CardTint {
        switch tone {
        case .asks: return .asking
        case .failed: return .failed
        case .paused: return .updated
        default: return .none
        }
    }
}

/// The Tasks tab as FERB.app's Tasks list (TaskList.swift TaskListView; the owner, 2026-12-05, kb PHN-900: "why not like
/// mac???"): one list, what runs first (a question waiting first among them), then what is paused or kept going, then
/// the rest newest first; each task its name, its state in its colour, and what can be done about it. Android:
/// model/Work.kt `TaskList`.
public enum TaskList {
    public struct Counts: Equatable, Sendable {
        public var active: Int
        public var paused: Int
        public var kept: Int
        public init(active: Int, paused: Int, kept: Int) { self.active = active; self.paused = paused; self.kept = kept }
    }

    public static func lines(_ work: Work, words: TaskWords = TaskWords(), earlierMost: Int = 30) -> [TaskLine] {
        let going = (work.waiting + work.running).map { line($0, words) }
        let held = going.filter { $0.tone == .paused || $0.item.status == "standing" }
        let running = going.filter { !($0.tone == .paused || $0.item.status == "standing") }
        var seen = Set<String>()
        return (running + held + work.earlier.prefix(earlierMost).map { line($0, words) }).filter { seen.insert($0.key).inserted }
    }

    public static func counts(_ lines: [TaskLine]) -> Counts {
        Counts(active: lines.filter { $0.ongoing && $0.tone != .paused && $0.item.status != "standing" }.count,
               paused: lines.filter { $0.tone == .paused }.count,
               kept: lines.filter { $0.item.status == "standing" }.count)
    }

    static func key(_ item: WorkItem) -> String {
        item.taskId ?? item.approvalId.map { "q:" + $0 } ?? item.entry.map { "e:" + $0 } ?? "t:" + item.title
    }

    static func line(_ item: WorkItem, _ w: TaskWords) -> TaskLine {
        let asks = item.kind == .asking || item.status == "needs_user"
        let going = item.kind == .asking || item.kind == .running
        let words: String
        let tone: TaskTone
        if asks { (words, tone) = (w.needsAnswer, .asks) }
        else if going && item.taskId == nil { (words, tone) = (w.sending, .running) }
        else if item.paused || item.status == "paused" { (words, tone) = (item.detail.isBlank ? w.paused : w.pausedWhy(item.detail), .paused) }
        else if item.status == "standing" { (words, tone) = (item.detail.isBlank ? w.keptGoing : item.detail, .other) }
        else if going { (words, tone) = (item.detail.isBlank ? w.working : item.detail, .running) }
        else { (words, tone) = ended(item, w) }
        return TaskLine(key: key(item), item: item, words: words, tone: tone, ongoing: going, question: item.approvalId)
    }

    /// An ended task's words (FERB.app's TaskListView.words).
    static func ended(_ item: WorkItem, _ w: TaskWords) -> (String, TaskTone) {
        // a row from before its status was kept: its mark says it
        let status = !item.status.isEmpty ? item.status : item.kind == .done ? "done" : item.kind == .failed ? "failed" : ""
        switch status {
        case "done": return (w.done, .done)
        case "done_unverified": return (w.done, .other)
        case "done_with_gaps": return (w.gaps, .gaps)
        case "failed":
            let why = (item.answer.isBlank ? item.detail : item.answer).lines.first?.trimmingCharacters(in: .whitespaces) ?? ""
            return (why.isEmpty ? w.failed : w.failedWhy(why), .failed)
        case "stopped": return (w.stoppedByYou, .other)
        case "cancelled": return (w.stopped, .other)
        case "interrupted": return (w.notFinished, .other)
        case "standing": return (w.keptGoing, .other)
        default: return (w.unknown, .other)
        }
    }
}
