import SwiftUI
import NotchCore
import FerbKit

/// APP-894 (owner 2026-11-11: "3 or more than three steops in a single ask. tehn show it liek teh row"): a single ask's
/// steps, drawn in its request's slip (APP-1161, re.request): the slip's head carries the task's name, "2 of 4" and
/// the track; here a line per step: a tick, greyed, when done; the running step with its live line (its live picture is
/// in the work row, APP-1180); an empty circle for a step not started; a stopped, failed or won't-run
/// step in the parts' looks (ORCH-532, ORCH-613). Once the task ended the slip folds them to "4 steps" at its foot,
/// which opens them again (the same expansion key as before).
struct StepChecklistView: View {
    let checklist: StepChecklist
    let turn: ConversationTurn
    @ObservedObject var model: NotchModel

    var body: some View {
        let running = model.isRunning(task: checklist.taskID)
        // A checklist whose turn ended without its outcome (interrupted, read from history) isn't moving.
        let live = !checklist.finished && (running || ["working", "needs_user"].contains(turn.status))
        let lines = Self.lines(checklist, live: live, model: model)
        VStack(alignment: .leading, spacing: 7) {
            ForEach(lines) { line in
                ChecklistLineView(line: line, task: checklist.taskID, model: model)
            }
        }
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .transition(.arrive)
    }

    /// Each step's line now: its live state (or what it ended as), its own live line, an open question for its step
    /// task, its loop's round.
    @MainActor
    static func lines(_ checklist: StepChecklist, live: Bool, model: NotchModel) -> [ChecklistLine] {
        checklist.steps.map { step in
            let state = checklist.states[step.id]
            return ChecklistLine.make(step: step, state: state, ended: checklist.ended[step.id], live: live,
                                      liveLine: model.stepLive[step.stepTaskID],
                                      asking: Self.asks(model.pendingApprovals, step.stepTaskID),
                                      loop: Self.round(state, model.standingWork[checklist.taskID]))
        }
    }

    static func asks(_ approvals: [DaemonApproval], _ stepTask: String) -> Bool {
        guard !stepTask.isEmpty else { return false }
        return approvals.contains { ($0.sourceTaskID ?? "") == stepTask || ($0.sourceTaskID ?? "").hasPrefix(stepTask + ".") }
    }

    static func round(_ state: StepState?, _ work: StandingWork?) -> LoopRound? {
        guard state?.loop == true, let work else { return nil }
        return LoopRound(rounds: work.rounds, nextCheck: work.lastRoundEnd.map { $0.addingTimeInterval(work.gapSeconds) })
    }
}

/// One step's line (APP-894, APP-895; the kit's StepList row): its mark, its words (the planner's label, else its goal's
/// first clause, cut), what it is doing or how it ended. Read as "<label>, <state>".
struct ChecklistLineView: View {
    let line: ChecklistLine
    let task: String
    @ObservedObject var model: NotchModel
    /// APP-888, APP-895: a step a waiting part of a request in parts waits on shows its own live picture while it runs;
    /// a request with one ask keeps its picture in the work row only (APP-1180).
    var preview = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            mark.alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1.5 }
            VStack(alignment: .leading, spacing: 2) {
                Text(line.step.label).ink(.note, labelTone).lineLimit(1).truncationMode(.tail)
                if let words = line.words {
                    if line.isRunning {
                        LiveLine(words, working: false)
                    } else {
                        Text(words).ink(.caption, color: wordsColor).lineLimit(1).truncationMode(.tail)
                    }
                }
            }
            .layoutPriority(1)
            Spacer(minLength: 0)
            if preview, line.isRunning, !line.step.stepTaskID.isEmpty {
                RowPreview(model: model, preview: model.preview(task: task, worker: line.step.stepTaskID),
                           label: line.step.label, task: task)
                    .alignmentGuide(.firstTextBaseline) { $0[.top] + 12 }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(line.step.label + ", " + line.stateName + (line.isRunning ? line.words.map { ": " + $0 } ?? "" : ""))
    }

    @ViewBuilder private var mark: some View {
        switch line.kind {
        case .waiting: PartMark.clock.glyph()
        case .loop: PartMark.loop.glyph()
        // ORCH-613: the owner's decision, in the neutral ink a stopped task has, never the failure's red
        case .stopped: PartMark.stopped.glyph()
        case .notFinished: PartMark.unfinished.glyph()
        case .gaps: PartMark.gaps.glyph()
        default: StepGlyph(line.stepMark, size: 11)
        }
    }

    private var labelTone: InkTone {
        switch line.kind {
        case .done: return .dim                                     // done: greyed
        case .running, .loop, .needsYou: return .primary            // the step working now: highlighted
        default: return .faint
        }
    }

    private var wordsColor: Color {
        switch line.kind {
        case .needsYou, .gaps: return Lamp.amber
        case .failed: return Lamp.redSoft                           // "Won’t run" is quiet ink (re.notch.partlines)
        default: return Tone.textFaint
        }
    }
}
