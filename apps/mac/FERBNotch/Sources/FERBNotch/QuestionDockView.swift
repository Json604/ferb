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
            .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded() } action: { model.dockBandHeight = $0 }
            .onDisappear { model.dockBandHeight = 0 }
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
        if dockState.mode == .open, let question = dockedQuestion, let hint = QuestionDock.hint(question) { return hint }
        // with things on it, what to do with them (the lab's ThingComposer)
        let things = goingFiles.count + receivingFiles.count + heldPastes.count   // the ones that will go
        if things > 0 { return "Say what to do with \(things == 1 ? "this" : "these")…" }
        // a request set down until he says how to go on (re.notch.slip, "Paused")
        if pausedTaskCount > 0 { return "Say how to go on…" }
        return "Ask anything…"
    }
}
