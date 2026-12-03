import AppKit
import Foundation
import NotchCore

/// Questions answered where the owner types (APP-1161, the redesign's re.ask.*; superseding APP-581's inline cards and
/// APP-300's question inside its row): the shown chat's open questions take turns on the composer, one at a time, in
/// the order they came. The keys are `QuestionDock`'s: Esc gives the safe answer, Return a routine question's first
/// answer and never a hard-to-undo one, a digit one of three or more; all only with an empty field, and only while the
/// question has the composer (not while it waits as one line over the owner's draft, re.ask.draft).
@MainActor
extension NotchModel {
    /// The open questions the composer takes, in the order they came: the shown chat's, today only.
    var dockQuestions: [DaemonApproval] {
        guard viewingToday || inTemporaryChat else { return [] }
        return shownApprovals
    }

    /// The question on the composer now.
    var dockedQuestion: DaemonApproval? {
        let questions = dockQuestions
        guard !questions.isEmpty else { return nil }
        return questions.first { $0.id == dockState.current } ?? questions.first
    }

    /// The waiting questions changed: the one on the composer stays while it waits, else the first takes its place.
    func refreshDock() {
        var next = dockState
        next.update(dockQuestions.map(\.id), draftEmpty: session.draft.isEmpty)
        if next != dockState { dockState = next }
    }

    /// “1 of 3”, or nil for one alone.
    var dockPosition: (at: Int, of: Int)? {
        let ids = dockQuestions.map(\.id)
        var state = dockState
        state.update(ids, draftEmpty: true)
        return state.position(in: ids)
    }

    /// The arrows by “1 of 3”: another waiting question comes to the composer, nothing is answered.
    func stepDock(_ delta: Int) {
        let ids = dockQuestions.map(\.id)
        guard let current = dockedQuestion?.id, let index = ids.firstIndex(of: current) else { return }
        let next = index + delta
        guard ids.indices.contains(next) else { return }
        showDockQuestion(ids[next])
    }

    /// A slip that waits was clicked, or Tasks' Answer request: its question comes to the composer.
    func showDockQuestion(_ id: String) {
        var next = dockState
        next.show(id, among: dockQuestions.map(\.id), draftEmpty: session.draft.isEmpty)
        if next != dockState { dockState = next }
    }

    /// Answer now (re.ask.draft): the question opens over the owner's draft; his Return still sends his message.
    func answerDockNow() {
        var next = dockState
        next.openOverDraft()
        if next != dockState { dockState = next }
        onBackgroundChange?(true)
    }

    /// Whether the composer's typed words go to the docked question when sent (a correction of a check's task, a task's
    /// typed answer), rather than as the owner's message.
    var dockTakesWords: Bool {
        guard let question = dockedQuestion, dockState.mode == .open else { return false }
        return QuestionDock.takesWords(question) && session.attachments.isEmpty && heldPastes.isEmpty
    }

    /// The field is empty: a key may answer the docked question.
    private var dockKeysLive: Bool {
        dockState.mode == .open && session.draft.isEmpty && session.attachments.isEmpty && heldPastes.isEmpty
            && shownPaste == nil && bodyVisible
    }

    /// A key hint shows on an answer only while that key answers it.
    func dockKey(_ question: DaemonApproval, index: Int) -> String? {
        guard dockKeysLive, question.id == dockedQuestion?.id, !isSending(question) else { return nil }
        return QuestionDock.key(question, index: index)
    }

    /// Return in the composer: with an empty field, a routine question's first answer; else the draft is sent (to the
    /// docked question when it takes words, else as the owner's message).
    func composerReturn() {
        if dockKeysLive, let question = dockedQuestion, !isSending(question),
           let index = QuestionDock.returnAnswer(question) {
            dockChoose(question, index: index)
            return
        }
        startWork()
    }

    /// A digit typed into an empty composer: one of a routine question's three or more answers. True when it answered.
    func composerDigit(_ digit: Int) -> Bool {
        guard dockKeysLive, let question = dockedQuestion, !isSending(question),
              let index = QuestionDock.digitAnswer(question, digit: digit) else { return false }
        dockChoose(question, index: index)
        return true
    }

    /// Esc, after an enlarged picture, a pasted text's editor and a reply's quote: the docked question's safe answer, or
    /// its decline when it has no answers to choose from. True when it answered (the notch stays open).
    func dockEscape() -> Bool {
        guard dockKeysLive, let question = dockedQuestion, !isSending(question) else { return false }
        if let index = QuestionDock.safeIndex(question) {
            dockChoose(question, index: index)
            return true
        }
        guard QuestionDock.escapeDeclines(question) else { return false }
        dockPressed[question.id] = -1
        declineApproval(question)
        return true
    }

    /// The key hint on a question's decline (Skip, Don't fill in): esc, while it answers.
    func dockKeyForDecline(_ question: DaemonApproval, panelKey: Bool) -> String? {
        guard panelKey, dockKeysLive, question.id == dockedQuestion?.id, !isSending(question),
              QuestionDock.escapeDeclines(question) else { return nil }
        return "esc"
    }

    /// An answer pressed on the dock: the question's own RPC, as its card always sent it (APP-726, GATE-566).
    func dockChoose(_ question: DaemonApproval, index: Int) {
        guard question.options.indices.contains(index), !isSending(question) else { return }
        dockPressed[question.id] = index
        chooseApproval(question, index: index)
    }

    /// The typed words sent to the docked question: a check's correction (GATE-510, never a Yes) or a task's answer.
    /// Returns whether they went to the question.
    func sendDraftToDock() -> Bool {
        guard dockTakesWords, let question = dockedQuestion, !isSending(question) else { return false }
        let words = session.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return false }
        if question.answerBox == .correction { correctApproval(question, text: words) }
        else { answerApproval(question, text: words) }
        session.draft = ""
        pasteProvenance = PasteProvenance()
        return true
    }
}
