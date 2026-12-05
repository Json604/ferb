// The Live Activity's words from what the phone already knows (kb APP-1192, PH-G9; the redesign's re.phone.island and
// re.phone.lock): the oldest open question first, else the oldest running task; the same lock-screen rules as the
// notifications (PHN-422 FERB's own checks wordless while the switch is on, a hidden input never, PHN-854 every answer
// but the plain No asks for the phone's unlock first). Updated while the app runs or is in the background; with the
// app closed it waits on stage 5's push (PHN-421).

#if os(iOS)
import ActivityKit
import FerbDesign
import Foundation

@MainActor
public enum LiveActivityShown {
    public typealias State = FerbActivityAttributes.ContentState

    /// `previews`: the phone shows notification previews always (Settings, Notifications, Show Previews). Otherwise,
    /// as Android's public version (PHN-422), the card says only that FERB works or asks: no task, line, site or words.
    public static func state(running: RunningUi?, questions: [Question], hideChecks: Bool, busy: Set<String>, bio: String,
                             previews: Bool = true) -> State? {
        if let q = questions.first(where: { !$0.temporary }), !previews {
            return State(look: .inApp, taskId: q.taskId, name: "FERB has a question", approvalId: q.approvalId)
        }
        if let q = questions.first(where: { !$0.temporary }) {
            let words = NotificationPlanner.headline(q) ?? q.title ?? "FERB has a question"
            if q.hidden || q.held { return State(look: .inApp, taskId: q.taskId, name: words, approvalId: q.approvalId) }
            if q.ownCheck && hideChecks { return State(look: .hidden, taskId: q.taskId, name: "FERB has a check for you", approvalId: q.approvalId) }
            let choices = q.choices
            if q.routine && choices.count == 2 {
                // the likely one first: Yes before No, as the notification's buttons
                let order = choices.sorted { $0.yes && !$1.yes }
                let first = order[0], second = order[1]
                let note: String? = !first.input.plainNo && second.input.plainNo
                    ? "\(first.label) asks for \(bio) first. \(second.label) goes at once." : nil
                return State(look: .asks, taskId: q.taskId, name: words, approvalId: q.approvalId, question: words,
                             why: NotificationPlanner.detail(q), answers: [first.label, second.label], unlockNote: note,
                             goesAtOnce: [first.input.plainNo, second.input.plainNo],
                             sending: busy.contains("answer:\(q.approvalId)"))
            }
            return State(look: .inApp, taskId: q.taskId, name: words, approvalId: q.approvalId, question: words)
        }
        guard let r = running, r.running, let t = r.tasks.first(where: { !$0.paused }) ?? r.tasks.first else { return nil }
        if !previews {
            return State(look: .running, taskId: t.taskId, name: "FERB is working", step: t.total.map { min((t.done ?? 0) + 1, $0) },
                         steps: t.total)
        }
        // the count says the step under way ("2 of 4"), and the sites reached so far (e3 §5, §6): none when not known
        return State(look: .running, taskId: t.taskId, name: t.title, step: t.total.map { min((t.done ?? 0) + 1, $0) }, steps: t.total,
                     line: t.line.isEmpty ? nil : t.line, sites: Array(t.sites.prefix(12)))
    }
}

/// Starts, updates and ends the one Live Activity. Off unless the app turns it on (tests never start one).
@MainActor
public final class LiveActivityKeeper {
    nonisolated(unsafe) public static var enabled = false
    private var activity: Activity<FerbActivityAttributes>?
    private var last: LiveActivityShown.State?
    private var work: Task<Void, Never>?

    public init() {}

    public func sync(_ state: LiveActivityShown.State?) {
        guard Self.enabled, state != last else { return }
        let previous = last
        last = state
        let before = work
        work = Task { [weak self] in
            await before?.value
            guard let self else { return }
            if let state {
                let content = ActivityContent(state: state, staleDate: nil)
                if let a = self.activity {
                    await a.update(content)
                } else if ActivityAuthorizationInfo().areActivitiesEnabled {
                    self.activity = try? Activity.request(attributes: FerbActivityAttributes(), content: content, pushType: nil)
                }
            } else if let a = self.activity {
                self.activity = nil
                // done: a soft green with what was done, then gone; the result waits on Home (re.phone.island)
                if let p = previous, p.look == .running {
                    let done = LiveActivityShown.State(look: .done, taskId: p.taskId, name: p.name, verb: "Done")
                    await a.end(ActivityContent(state: done, staleDate: nil), dismissalPolicy: .after(.now + 4))
                } else {
                    await a.end(nil, dismissalPolicy: .immediate)
                }
            }
        }
    }
}
#endif
