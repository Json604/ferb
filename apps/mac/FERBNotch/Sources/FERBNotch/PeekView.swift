import SwiftUI
import NotchCore
import FerbKit

/// The closed notch's peek (APP-1161; re.notch.peek, re.notch.closed.flow, re.notch.closed.two): one question or one
/// result at a time, grown out of the housing on the notch's black. An everyday question's answers are pressed here
/// (each its own progress); a question that can't be undone, a hidden input and FERB's own question in words offer only
/// Open to answer, which opens the chat with the question on the composer. A result says what it came to; a click (or,
/// as a reminder arrival, the pointer reaching it, APP-624) opens the chat at it. What else waits is said at its foot.
/// The peek never takes the keyboard, so it shows no key hints.
struct PeekContent: View {
    @ObservedObject var model: NotchModel
    let item: PeekItem
    /// Drawn only to be measured: no actions run.
    var measuring = false

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            switch item.kind {
            case .question:
                if let question = model.peekQuestion(item) { questionBody(question) }
            case .followUp:
                PeekHead(title: model.peekTitle(item) ?? "FERB", mark: .asks)
                if let turn = model.peekTurn(item) {
                    Text(model.peekWords(turn)).ink(.strong).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                }
                openButton("Open to answer")
            case .notice:
                PeekHead(title: "FERB", mark: .asks)
                Text(OwnerAlerts.toast(model.alerts)?.text ?? "FERB needs you").ink(.note).lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                openButton("Open FERB")
            case .failed, .result:
                let failed = item.kind == .failed
                PeekHead(title: model.peekTitle(item) ?? "FERB", mark: failed ? .failed : .done)
                if let turn = model.peekTurn(item) {
                    Text(model.peekWords(turn))
                        .ink(failed ? .note : .body, color: failed ? Lamp.redSoft : Tone.text)
                        .lineSpacing(2).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let more = model.peekMoreWords(after: item) {
                PeekMore(words: more) { open() }
            }
        }
        .padding(.horizontal, Space.l)
        .padding(.top, Space.s)
        .padding(.bottom, Space.m)
        .frame(width: NotchModel.peekWidth, alignment: .leading)
        .animation(Motion.move, value: item)
    }

    @ViewBuilder private func questionBody(_ question: DaemonApproval) -> some View {
        let sending = model.isSending(question)
        PeekHead(title: model.questionContext(question) ?? question.title ?? "FERB", mark: .asks)
        Text(question.visibleReason).ink(.strong).lineLimit(4).fixedSize(horizontal: false, vertical: true)
        // why FERB asks: FERB's own line, else the task's reason (GATE-513, GATE-225)
        if let why = question.detail ?? question.why {
            Text(why).ink(.note, .dim).lineLimit(3).fixedSize(horizontal: false, vertical: true)
        }
        if QuestionDock.routine(question) && !question.options.isEmpty {
            // An everyday question's answers, here. The pressed one becomes its own progress (APP-718).
            HStack(spacing: Space.s) {
                ForEach(Array(question.options.prefix(2).indices), id: \.self) { index in
                    DockAnswerButton(title: question.optionLabel(index), rank: index == 0 ? .primary : .regular,
                                     sending: sending && model.dockPressed[question.id] == index) {
                        guard !measuring else { return }
                        model.answerFromPeek(question, index: index)
                    }
                    .disabled(sending && model.dockPressed[question.id] != index)
                }
                Spacer(minLength: 0)
                if question.options.count > 2 || QuestionDock.takesWords(question) {
                    // more answers than fit, or the owner's own words: on the composer
                    Button("Something else…") { open() }.buttonStyle(.ferb(.quiet, compact: true))
                        .disabled(sending)
                }
            }
            .padding(.top, 2)
        } else {
            // Paying, sending, a terminal, deleting, a password: answered only where its exact thing can be read
            // (GATE-513), with no Return (QuestionDock).
            HStack(spacing: Space.s) {
                Button("Open to answer") { open() }.buttonStyle(.ferb(.regular))
                Spacer(minLength: 0)
            }
            .padding(.top, 2)
        }
    }

    private func openButton(_ title: String) -> some View {
        HStack(spacing: Space.s) {
            Button(title) { open() }.buttonStyle(.ferb(.regular))
            Spacer(minLength: 0)
        }
        .padding(.top, 2)
    }

    private func open() {
        guard !measuring else { return }
        model.openPeek(item)
    }
}

/// The peek on the closed notch's surface: below the camera housing when docked, a click anywhere but its buttons
/// opening the chat at its item (as a reminder arrival's does, APP-622).
struct PeekSurface: View {
    @ObservedObject var model: NotchModel
    let item: PeekItem

    var body: some View {
        PeekContent(model: model, item: item)
            .padding(.top, model.isNotchDocked ? model.cutoutHeight : 0)
            .contentShape(Rectangle())
            .onTapGesture { model.openPeek(item) }
            .pointingHand("peek")
            .accessibilityElement(children: .contain)
            .accessibilityLabel(accessibilityTitle)
    }

    private var accessibilityTitle: String {
        switch item.kind {
        case .question, .followUp, .notice: return "FERB needs you"
        case .failed: return "Couldn’t finish"
        case .result: return "Done"
        }
    }
}
