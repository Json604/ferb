import SwiftUI
import NotchCore
import FerbKit

/// The docked question's band height (APP-1161): the transcript gives up that much room while a question is docked.
@MainActor
final class DockBandHeight: ObservableObject {
    @Published var height: CGFloat = 0
}

/// Draws `content` again when the docked question's band changes height, and nothing else does: the transcript's frame
/// and the day loader's read the band through it, so the rows and the rest of the chat never redraw for it.
struct DockBandReader<Content: View>: View {
    @ObservedObject var band: DockBandHeight
    @ViewBuilder let content: () -> Content

    var body: some View { content() }
}

/// A question docked on the composer (APP-1161; the lab's AskDock, re.ask.*): its band, in the asking amber across its
/// whole width (APP-621: one fill, no stripe), drawn above the composer's own field as one rounded surface (ChatBody's
/// composer holds both, so the field keeps its identity, caret and input method while a question comes and goes). A
/// question that came while the owner was typing something else waits as one line over his words, with Answer now
/// (re.ask.draft): his caret, his words and his Return stay his.
struct QuestionDockBand: View {
    @ObservedObject var model: NotchModel
    let question: DaemonApproval
    /// FERB's panel holds the keyboard: key hints show only then. Observed here, never by the chat around the band.
    @ObservedObject var panelKey: PanelKeyState

    var body: some View {
        band
            .padding(Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(CardTint.asks.fill)
            .modifier(DockBandMeasure(model: model))
            .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var band: some View {
        if model.dockState.mode == .line {
            // re.ask.draft: the question waits as one line over the owner's words
            HStack(spacing: Space.s) {
                Text(question.title ?? (question.isSecret ? "Private input needed" : "FERB needs your answer"))
                    .ink(.caption, weight: .medium, color: Lamp.amber).lineLimit(1).fixedSize()
                Text(question.visibleReason).ink(.note, .dim).lineLimit(1)
                Spacer(minLength: 0)
                Button("Answer now") { model.answerDockNow() }.buttonStyle(.ferb(.regular, compact: true))
            }
            .transition(.arrive)
        } else {
            ApprovalView(model: model, approval: question, panelKey: panelKey.isKey)
                .id(question.id)
                .transition(.arrive)
        }
    }
}

@MainActor
extension NotchModel {
    /// The composer's hint: what typing does under the question on it (QuestionDock.hint), else the field's own
    /// (APP-555: "Ask anything…").
    var composerPlaceholder: String {
        if dockVoiceMissed, dockedQuestion != nil { return "FERB didn’t catch that. Hold the keys and say it again." }
        if dockState.mode == .open, let question = dockedQuestion, let hint = QuestionDock.hint(question) { return hint }
        // with things on it, what to do with them (the lab's ThingComposer)
        let things = goingFiles.count + receivingFiles.count + heldPastes.count   // the ones that will go
        if things > 0 { return "Say what to do with \(things == 1 ? "this" : "these")…" }
        // a request set down until he says how to go on (re.notch.slip, "Paused")
        if pausedTaskCount > 0 { return "Say how to go on…" }
        return "Ask anything…"
    }
}

/// A question no longer needed (re.ask.yes-no "No longer needed"): the band without its amber, a grey head, the
/// question dimmed and one line why, for a moment, then it folds by itself (NotchModel.letDockGo).
struct QuestionLetGoBand: View {
    let model: NotchModel
    let letGo: DockLetGo

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text("No longer needed").ink(.caption, weight: .medium, color: Tone.textFaint).frame(minHeight: 16)
            Text(letGo.question.visibleReason).ink(.strong, .dim).fixedSize(horizontal: false, vertical: true)
            if let why = letGo.why {
                Text(why).ink(.note, .dim).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Tone.fill1)
        .modifier(DockBandMeasure(model: model))
        .transition(.arrive)
    }
}


/// The owner's words for a question as his message, quoting the question (re.ask.typed "Answered"), dim until FERB has
/// them (re.ask.instead "Sending"); a hidden value only as dots (re.ask.code "Entered"); from his phone, said under it
/// (re.ask.screen "Answered on your phone").
struct DockAnswerBubble: View {
    let answer: DockAnswered

    var body: some View {
        VStack(alignment: .trailing, spacing: Space.xs) {
            OwnerBubble(answer.words, state: answer.sending ? .sending : .sent, quote: answer.quote)
            if let from = answer.from { Text(from).ink(.caption, .faint) }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

/// FERB holds the screen for a task (`foreground.changed`).
struct ScreenInUse: Equatable {
    let taskID: String
    /// The app whose window gets the input (e2 §3.4 `app`).
    var app: String?
    /// The task's own words for this call (e2 §3.4 `why`), absent when it gave none.
    var why: String?
}

/// "FERB is using your screen" in the question's place (re.ask.screen "Using your screen"): no amber, the live line, how
/// to take it back, and Stop (that task's own stop).
struct ScreenInUseBand: View {
    @ObservedObject var model: NotchModel
    let screen: ScreenInUse
    @State private var stopping = false

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.s) {
                Text("FERB is using your screen").ink(.caption, weight: .medium, color: Lamp.amber)
                Spacer(minLength: 0)
                ActionButton("Stop", phase: stopping ? .working("Stopping") : .idle, rank: .regular, compact: true) {
                    stopping = true
                    let task = screen.taskID
                    Task {
                        _ = try? await model.rpc.call("task.stop", params: ["task_ids": [task]])
                        stopping = false
                    }
                }
            }
            .frame(minHeight: 16)
            // the task's own words for this call, else its live line
            if let line = screen.why ?? model.screenLine(screen.taskID) { LiveLine(line, tone: .dim) }
            // true only while "until I'm back at my Mac" holds (GATE-615): otherwise nothing takes it back that way
            if model.untilBackHolds { Text("Move the pointer or press a key to take it back.").ink(.caption, .faint) }
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Tone.fill1)
        .modifier(DockBandMeasure(model: model))
        .transition(.arrive)
    }
}

/// The band in the question's place, measured so the chat's rows make room for it; nothing shown there, no room.
struct DockBandMeasure: ViewModifier {
    let model: NotchModel

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded() } action: { model.dockBandHeight = $0 }
            .onDisappear { if !model.dockShowsBand { model.dockBandHeight = 0 } }
    }
}

@MainActor
extension NotchModel {
    /// e2 §3.4: `screen.use` brackets one call: `{task_id, active: true, app, tool, why?}` before its input goes to the
    /// screen in front, `{task_id, active: false}` when that call's run ends. The band shows from the first and goes a
    /// moment after the last; a stopped or ended task's band goes with it.
    func receiveScreenUse(_ data: [String: Any]) {
        let task = data["task_id"] as? String
        if data["active"] as? Bool == true, let task {
            screenLetGo?.cancel()
            screenLetGo = nil
            func words(_ key: String) -> String? {
                (data[key] as? String).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
            }
            let next = ScreenInUse(taskID: task, app: words("app"), why: words("why"))
            if screenInUse != next { screenInUse = next }
        } else if let shown = screenInUse, task == nil || shown.taskID == task {
            screenLetGo?.cancel()
            screenLetGo = Task { [weak self] in
                try? await Task.sleep(for: self?.screenLetGoHold ?? .zero)
                guard !Task.isCancelled, let self, self.screenInUse == shown else { return }
                self.screenInUse = nil
                self.screenLetGo = nil
            }
        }
    }

    /// Whether "until I'm back at my Mac" holds now (GATE-615), read when FERB.app connects.
    func refreshUntilBack() async {
        guard let reply = try? await rpc.call("screen_use.status", params: [:]) else { return }
        let holds = reply["active"] as? Bool ?? false
        if untilBackHolds != holds { untilBackHolds = holds }
    }

    /// The task's own live line while it holds the screen (e2 §3.7: the existing progress line).
    func screenLine(_ task: String) -> String? {
        if let step = stepLive[task] { return step.text }
        return shownArchive.turns.last { $0.backendTaskID == task }?.liveLine?.text
    }
}
