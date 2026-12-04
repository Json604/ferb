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
        if next != dockState {
            if next.current != dockState.current { dockVoiceMissed = false }
            dockState = next
        }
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

    /// The docked question's keys answer it now (an empty field, the panel showing it).
    func dockKeysShown(_ question: DaemonApproval) -> Bool {
        dockKeysLive && question.id == dockedQuestion?.id && !isSending(question)
    }

    /// A key hint shows on an answer only while that key answers it.
    func dockKey(_ question: DaemonApproval, index: Int) -> String? {
        guard dockKeysLive, question.id == dockedQuestion?.id, !isSending(question) else { return nil }
        return QuestionDock.key(question, index: index)
    }

    /// Return in the composer: with an empty field, a routine question's first answer; else the draft is sent (to the
    /// docked question when it takes words, else as the owner's message).
    func composerReturn() {
        if dockKeysLive, let question = dockedQuestion, question.capability == MemoryReview.capability {
            // re.ask.review: Return keeps what is ticked
            if memoryReview.loaded, !memoryReview.sendingAll, memoryReview.approveLabel != nil {
                Task { await memoryReview.answerAll(approve: true) }
            }
            return
        }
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
        if question.capability == MemoryReview.capability {
            // re.ask.review: Esc keeps none
            guard memoryReview.loaded, !memoryReview.sendingAll else { return false }
            Task { await memoryReview.answerAll(approve: false) }
            return true
        }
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
        dockVoiceMissed = false
        dockPressed[question.id] = index
        chooseApproval(question, index: index)
    }

    /// "Yes, until I'm back at my Mac" on the screen question (re.ask.screen; e2 §3.6, the phone path's GATE-615).
    func dockUntilBack(_ question: DaemonApproval) {
        guard question.untilBack, !isSending(question) else { return }
        dockPressed[question.id] = UntilBack.index
        chooseApproval(question, index: 0, untilBack: true)
    }

    /// The typed words sent to the docked question: a check's correction (GATE-510, never a Yes) or a task's answer.
    /// Returns whether they went to the question.
    func sendDraftToDock() -> Bool {
        guard dockTakesWords, let question = dockedQuestion, !isSending(question) else { return false }
        let words = session.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return false }
        if question.answerBox == .correction {
            // re.ask.instead: the band folds, his words stand as his message at once (dim until FERB has them)
            correctApproval(question, text: words)
            session.draft = ""
        } else {
            // re.ask.typed: his words stay in the field, the send key its spinner, until FERB has them
            answerApproval(question, text: words)
        }
        pasteProvenance = PasteProvenance()
        return true
    }
}

/// An answer that didn't reach FERB (re.ask.*, "Didn't reach FERB"): the band says so in the answer's own words, where
/// it was pressed, with Try again when pressing again can send it (never a hidden value: it isn't kept).
struct DockProblem: Equatable {
    enum Retry: Equatable { case choose(Int), decline, typed(String), correct(String) }
    let words: String
    let retry: Retry?
}

/// The owner's words for a question, as his message quoting it (re.ask.typed "Answered", re.ask.instead "Sending",
/// re.ask.code "Entered": a hidden value only as dots, never its length). Live state, never history.
struct DockAnswered: Identifiable, Equatable {
    let id: String
    let words: String
    let quote: String
    var sending: Bool
    /// The chat's last entry when it was given: it stands right after that one.
    let afterEntry: UUID?
    /// The device that answered, when not this Mac ("From your iPhone", re.ask.screen).
    var from: String? = nil

    static let secretDots = "••••••"

    /// "From your iPhone" when the phone's app says so, else "From your phone".
    static func fromPhone(_ from: [String: Any]) -> String {
        let app = ((from["app"] as? String) ?? (from["kind"] as? String) ?? "").lowercased()
        return app.contains("ios") || app.contains("iphone") ? "From your iPhone" : "From your phone"
    }
}

/// A question that went without an answer (re.ask.yes-no "No longer needed"): grey, dimmed, with why, then gone.
struct DockLetGo: Equatable {
    let question: DaemonApproval
    let why: String?
}

@MainActor
extension NotchModel {
    /// The answer's own words for the band's problem line.
    func dockProblemWords(_ q: DaemonApproval, _ retry: DockProblem.Retry) -> String {
        switch retry {
        case .choose(let index):
            let label = q.options.indices.contains(index) ? q.optionLabel(index) : "Your answer"
            return "“\(label)” didn’t reach FERB, so nothing was done yet."
        case .decline:
            let label = q.cardLines(context: nil).first { $0.role == .decline }?.text ?? "Your answer"
            return "“\(label)” didn’t reach FERB, so nothing was done yet."
        case .typed: return "Your answer didn’t reach FERB. It’s still below; send it again."
        case .correct: return "Your words didn’t reach FERB. They’re still below; send them again."
        }
    }

    /// Try again on the band's problem: the same answer, pressed again by the owner.
    func retryDock(_ q: DaemonApproval) {
        guard let problem = dockProblems[q.id], let retry = problem.retry, !isSending(q) else { return }
        dockProblems[q.id] = nil
        switch retry {
        case .choose(let index): dockChoose(q, index: index)
        case .decline:
            dockPressed[q.id] = -1
            declineApproval(q)
        case .typed(let words): answerApproval(q, text: words)
        case .correct(let words):
            if session.draft.trimmingCharacters(in: .whitespacesAndNewlines) == words { session.draft = "" }
            correctApproval(q, text: words)
        }
    }

    /// The answered words stand as the owner's message after the chat's last entry.
    func noteDockAnswer(_ q: DaemonApproval, words: String, sending: Bool) {
        dockAnswers.removeAll { $0.id == q.id }
        dockAnswers.append(DockAnswered(id: q.id, words: words, quote: q.visibleReason, sending: sending,
                                        afterEntry: visibleEntries.last?.id))
    }

    /// A question answered on a paired phone, as its entry says (e2 §3.2, `answer.from` `{device: "phone", name,
    /// app}`; absent for this Mac): his answer as his message quoting it, with where it came from (re.ask.screen
    /// "Answered on your phone"). Dots for a hidden input, never its value; nothing when the entry has no words.
    func noteAnswered(_ q: DaemonApproval, on body: [String: Any]) {
        guard let answer = body["answer"] as? [String: Any], let from = answer["from"] as? [String: Any],
              from["device"] as? String == "phone" else { return }
        let said = [answer["said"], answer["choice"]].lazy.compactMap { ($0 as? String).flatMap { $0.isEmpty ? nil : $0 } }.first
        let words = body["secret"] as? Bool == true ? DockAnswered.secretDots : said ?? ""
        guard !words.isEmpty else { return }
        noteDockAnswer(q, words: words, sending: false)
        if let index = dockAnswers.firstIndex(where: { $0.id == q.id }) {
            dockAnswers[index].from = DockAnswered.fromPhone(from)
        }
    }

    /// QU-G4 (e2 §3.2): after FERB.app starts again, today's answers he typed come back from the question entries
    /// FERB keeps (`answer.said`; a hidden input's only as dots, never its value), each under its request's card, as
    /// his message quoting the question. A button's answer stands as no message, as it did when he pressed it; an
    /// answer whose request isn't in the chat is left out rather than put in the wrong place.
    func restoreDockAnswers(_ entries: [ChatEntry]) {
        for entry in entries where entry.kind == "question" && !entry.open {
            guard let id = entry.approvalID, !dockAnswers.contains(where: { $0.id == id }),
                  let answer = entry.body["answer"] as? [String: Any],
                  let turn = entry.requestID.flatMap(conversation.turn(requestID:)) else { continue }
            let said = (answer["said"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let choice = (answer["choice"] as? String) ?? ""
            let phone = (answer["from"] as? [String: Any])?["device"] as? String == "phone"
            // a phone's button answer stood as his message too (QU-G27, `noteAnswered`)
            let words = entry.body["secret"] as? Bool == true
                ? (entry.state == "answered" && choice.isEmpty ? DockAnswered.secretDots : "")
                : (said.isEmpty && phone ? choice : said)
            guard !words.isEmpty else { continue }
            let summary = (entry.body["summary"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            var restored = DockAnswered(id: id, words: words, quote: summary ?? entry.body["reason"] as? String ?? "",
                                        sending: false, afterEntry: turn.id)
            if let from = answer["from"] as? [String: Any], from["device"] as? String == "phone" {
                restored.from = DockAnswered.fromPhone(from)
            }
            dockAnswers.append(restored)
        }
    }

    /// FERB has the words: the message stops being dim.
    func dockAnswerArrived(_ id: String) {
        guard let index = dockAnswers.firstIndex(where: { $0.id == id }) else { return }
        dockAnswers[index].sending = false
    }

    /// The question stopped being needed (`approval.resolved` "superseded"): its band stays a moment, grey, with why
    /// (re.ask.yes-no), then folds by itself.
    func letDockGo(_ q: DaemonApproval, why: String?) {
        guard q.id == dockedQuestion?.id else { return }
        dockLetGo = DockLetGo(question: q, why: why)
        let id = q.id
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.letGoSeconds) { [weak self] in
            if self?.dockLetGo?.question.id == id { self?.dockLetGo = nil }
        }
    }

    static let letGoSeconds: TimeInterval = 4
}

@MainActor
extension NotchModel {
    /// The docked question is answered only with its buttons (a check-in, a closed tab, "Resume?": the daemon refuses
    /// words, ORCH-536): the composer's field goes while it is on the composer (re.ask.checks "Keep going?").
    var dockHidesField: Bool {
        guard let question = dockedQuestion, dockState.mode == .open else { return false }
        return question.optionsOnly && session.draft.isEmpty && session.attachments.isEmpty && heldPastes.isEmpty
    }

    /// The docked question's typed answer is on its way: the field keeps the words, the send key spins.
    var dockSendingWords: Bool {
        guard let question = dockedQuestion, isSending(question), !session.draft.isEmpty else { return false }
        return QuestionDock.takesWords(question)
    }
}

/// The screen question's third answer, as the lab words it (re.ask.screen); not one of the daemon's options.
enum UntilBack {
    static let index = -1
    static let label = "Yes, until I’m back at my Mac"
    static let note = "Until you’re back, FERB uses the screen without asking. Payments, deleting, new recipients and the like still ask."
}
