import FerbAppModel
import FerbDesign
import SwiftUI

/// The Tasks tab as FERB.app's Tasks list (TaskList.swift TaskListView; the owner, 2026-12-05, kb PHN-900: "why not
/// like mac???"): the count line, then each task one compact card on FERB's dark surface, tinted amber while it asks,
/// red when it couldn't finish, blue while paused: its name, then its state in its colour with Inspect and, while it
/// is still going, Stop task on the same line; Answer request under them while a question waits on it. Inspect opens
/// its details in place (Hide details folds them); a tap never opens the chat or another day. Android: ui/TaskList.kt.
// decision: PHN-900
struct TaskListTab: View {
    @Bindable var model: AppModel
    /// One task inspected at a time, as FERB.app's inspectedTaskID.
    @State private var inspected: String?
    @Environment(\.skyInk) private var ink

    /// `inspected`: the task whose details show at first (tests draw it so).
    init(model: AppModel, inspected: String? = nil) {
        _model = Bindable(model)
        _inspected = State(initialValue: inspected)
    }

    var body: some View {
        let lines = TaskList.lines(model.ui.work, words: .app)
        let online = model.ui.link?.phase == .online
        let loading = online && model.ui.macTasks == nil && model.ui.conversation == nil && lines.isEmpty
        VStack(spacing: 0) {
            TopBar(chosen: .tasks, waiting: nil, onTab: { model.choose($0) }, onProfile: { model.show(.profile) })
            // the redesign pages' scroll: the page as it is when it fits, else scrolling (Kit+PhoneMore.swift TabPage)
            FitOrScroll {
                VStack(alignment: .leading, spacing: 8) {
                    if model.ui.linkLost && !lines.isEmpty { StatusChip(L.s("tasks_last_heard"), mark: .attention).padding(.top, 4) }
                    if !loading && !lines.isEmpty {
                        Text(count(TaskList.counts(lines)))
                            .phone(.status, ink.low.opacity(ink.low == .black ? 0.62 : 0.72))
                            .padding(.leading, 8).padding(.top, 10).padding(.bottom, 2)
                            .accessibilityIdentifier("task-count")
                    }
                    if loading {
                        ForEach(0..<3, id: \.self) { i in
                            VStack(alignment: .leading, spacing: 10) {
                                PhoneSkeleton(width: [190, 150, 210][i], height: 13)
                                PhoneSkeleton(width: [120, 160, 100][i], height: 11)
                            }
                            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                            .background { SurfaceFill(radius: PhoneRadius.inner) }
                            .accessibilityHidden(true)
                        }
                    } else if lines.isEmpty {
                        EmptySky(L.s("tasks_empty"))
                    } else {
                        ForEach(lines) { line in
                            TaskCard(model: model, line: line, open: inspected == line.key) {
                                withAnimation(KitMotion.quick) { inspected = inspected == line.key ? nil : line.key }
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, 16)
            }
        }
    }

    /// "2 active · 1 paused · 1 kept going" (FERB.app's Tasks header).
    private func count(_ c: TaskList.Counts) -> String {
        var parts = [L.s("tl_active", c.active)]
        if c.paused > 0 { parts.append(L.s("tl_paused", c.paused)) }
        if c.kept > 0 { parts.append(L.s("tl_kept", c.kept)) }
        return parts.joined(separator: " · ")
    }
}

/// One task (FERB.app's TaskListView.row): its name, its state, Inspect, Stop task, Answer request, its details.
private struct TaskCard: View {
    @Bindable var model: AppModel
    let line: TaskLine
    let open: Bool
    let onInspect: () -> Void

    var body: some View {
        let item = line.item
        VStack(alignment: .leading, spacing: 8) {
            Text(item.title.isEmpty ? L.s("question_default_title") : item.title).phone(.strong, PhoneTone.onFerb)
                .lineLimit(open ? nil : 2).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                StateWords(line: line).frame(maxWidth: .infinity, alignment: .leading)
                pill(L.s(open ? "tl_hide" : "tl_inspect"), action: onInspect)
                if line.ongoing, let id = item.taskId {
                    pill(L.s("task_stop_yes"), phase: model.ui.busy.contains("stop:\(id)") ? .working(L.s("task_stopping")) : .idle) {
                        model.stop(id)
                    }
                }
            }
            if let question = line.question {
                // the question waits on today's composer: Answer request goes to it there (kb PHN-770, APP-1161)
                MiniPill(L.s("tl_answer"), primary: true) { model.goToQuestion(question) }
            }
            if open { TaskDetails(model: model, line: line).transition(.opacity) }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { ZStack { SurfaceFill(radius: PhoneRadius.inner); PhoneRadius.shape(PhoneRadius.inner).fill(line.tint.phoneWash) } }
        .accessibilityIdentifier("task:\(line.key)")
    }

    /// FERB.app's compact quiet button, on FERB's grey.
    private func pill(_ title: String, phase: ActionPhase = .idle, action: @escaping () -> Void) -> some View {
        MiniPill(title, phase: phase, action: action).environment(\.ferbSurface, PhoneTone.ferbFill)
    }
}

/// The state in its colour (FERB.app's TaskListView.status): amber asks, red couldn't, blue paused, the live line sweeping.
private struct StateWords: View {
    let line: TaskLine
    var body: some View {
        let faint = PhoneTone.onFerbDim.opacity(0.7)
        switch line.tone {
        case .asks: Text(line.words).phone(.status, PhoneTone.amber).lineLimit(2)
        case .gaps: Text(line.words).font(.system(size: PhoneInk.status.size, weight: .semibold)).foregroundStyle(PhoneTone.amber).lineLimit(2)
        case .failed: Text(line.words).phone(.status, PhoneTone.redOnFerb).lineLimit(2)
        case .paused: Text(line.words).phone(.status, PhoneTone.blueOnFerb).lineLimit(2)
        case .running: ShimmerText(line.words, .status, color: PhoneTone.onFerbDim, lines: 2)
        // a finished task's words alone, no green tick (APP-1185)
        case .done: Text(line.words).phone(.status, PhoneTone.onFerbDim).lineLimit(2)
        case .other: Text(line.words).phone(.status, faint).lineLimit(2)
        }
    }
}

/// What Inspect shows in place (FERB.app's TaskListView.details): what FERB answered, the task's id, what it did so far,
/// and How it went (the request's trail, read when it opens) where FERB.app opens the full task record.
private struct TaskDetails: View {
    @Bindable var model: AppModel
    let line: TaskLine

    var body: some View {
        let item = line.item
        let faint = PhoneTone.onFerbDim.opacity(0.7)
        let blank = { (s: String) in s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let answer = blank(item.answer) ? (line.ongoing ? "" : item.detail) : item.answer
        VStack(alignment: .leading, spacing: 8) {
            Rectangle().fill(PhoneTone.ferbLine).frame(height: 1)
            if !blank(answer) {
                Text(answer).phone(.note, PhoneTone.onFerb.opacity(0.88)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            if let id = item.taskId {
                Text(L.s("tl_task", id)).font(.system(size: 11, design: .monospaced)).foregroundStyle(faint).textSelection(.enabled)
            }
            if !item.activity.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(item.activity.enumerated()), id: \.offset) { _, a in Text(a).phone(.caption, PhoneTone.onFerbDim) }
                }
            }
            if let id = item.taskId {
                MiniPill(L.s("trail_title")) { model.showTrail(id) }.environment(\.ferbSurface, PhoneTone.ferbFill)
            } else {
                Text(L.s("tl_no_task_yet")).phone(.caption, faint)
            }
        }
        .accessibilityIdentifier("task-details")
    }
}
