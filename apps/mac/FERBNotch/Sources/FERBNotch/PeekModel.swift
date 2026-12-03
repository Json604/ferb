import AppKit
import Foundation
import SwiftUI
import NotchCore

/// One thing the closed notch's peek holds (APP-1161: arrivals as a peek from the closed notch; re.notch.peek,
/// re.notch.closed.two): a question, FERB's own question in words, a request that ended, or an alert that needs the
/// owner. Its words are read from the model when drawn, so a streamed answer reads as it grows.
struct PeekItem: Equatable, Identifiable {
    enum Kind: Int, Equatable, Comparable {
        // The order the peek shows them in: questions, then what couldn't finish, then results (re.notch.closed.two).
        case question = 0, followUp, notice, failed, result
        static func < (a: Kind, b: Kind) -> Bool { a.rawValue < b.rawValue }
    }

    let id: String
    let kind: Kind
    var turnID: UUID?
    var approvalID: String?

    static func question(_ id: String) -> PeekItem { PeekItem(id: "q:" + id, kind: .question, approvalID: id) }
    static func followUp(_ turn: UUID) -> PeekItem { PeekItem(id: "f:" + turn.uuidString, kind: .followUp, turnID: turn) }
    static func result(_ turn: UUID, failed: Bool) -> PeekItem {
        PeekItem(id: "r:" + turn.uuidString, kind: failed ? .failed : .result, turnID: turn)
    }
    static func notice(_ identity: String) -> PeekItem { PeekItem(id: "n:" + identity, kind: .notice) }
}

/// The closed notch at the size of the news (APP-1161, superseding APP-720's opening by itself, and APP-301's and
/// APP-571's opening without focus): a question or a result comes out of the housing as a small peek, without taking
/// focus (the notch's panels never become key for it); the whole chat opens only when the owner opens it. A question
/// that can't be undone is never answered from the peek: it offers only Open to answer. The camera edge's glow, the
/// acknowledgement and plan preview (six seconds), reminder arrivals and the timer stay as they are.
@MainActor
extension NotchModel {
    /// The peek's width: the kit's `Peek` (380 points, re.notch.peek).
    static let peekWidth: CGFloat = 380

    /// Arrivals peek in the notch: the chat closed, outside the tour and window mode (where the window comes forward
    /// without focus, D22, as before).
    var arrivalsPeek: Bool { !chatInWindow && !bodyVisible && introLine == nil && !tourRunning }

    /// The item the peek shows now: the most urgent first, then the oldest of its kind.
    var peekItem: PeekItem? {
        peekItems.enumerated().min { a, b in
            a.element.kind == b.element.kind ? a.offset < b.offset : a.element.kind < b.element.kind
        }?.element
    }

    /// The peek is on the closed notch now.
    var peekShows: Bool { !bodyVisible && introLine == nil && !introPulsing && peekItem != nil }

    /// Adds an arrival to the peek (the newest of the same thing replaces the older one).
    func peek(_ item: PeekItem) {
        guard arrivalsPeek else { return }
        let wasVisible = surfaceVisible, before = surfaceSize
        peekItems.removeAll { $0.id == item.id || (item.turnID != nil && $0.turnID == item.turnID && $0.kind != .question) }
        peekItems.append(item)
        acknowledgement.dismissTransient()          // a plan preview gives way; a reminder arrival waits under it
        if wasVisible != surfaceVisible || before != surfaceSize || !wasVisible { onBackgroundChange?(true) }
        else { onBackgroundChange?(true) }
    }

    /// Questions answered elsewhere leave the peek; a peek with nothing left folds back into the housing.
    func refreshPeek() {
        let open = Set(pendingApprovals.map(\.id))
        let kept = peekItems.filter { $0.kind != .question || open.contains($0.approvalID ?? "") }
        guard kept != peekItems else { return }
        peekItems = kept
        if !bodyVisible { onBackgroundChange?(true) }
    }

    /// The owner opened the chat: what the peek held is in it now (the questions on the composer, the results in their
    /// slips), so the peek empties.
    func clearPeek() {
        guard !peekItems.isEmpty else { return }
        peekItems = []
        measuredPeek = nil
    }

    /// The question a question item stands for, while it waits.
    func peekQuestion(_ item: PeekItem) -> DaemonApproval? {
        guard let id = item.approvalID else { return nil }
        return pendingApprovals.first { $0.id == id }
    }

    /// The turn a follow-up or result item stands for.
    func peekTurn(_ item: PeekItem) -> ConversationTurn? {
        guard let id = item.turnID else { return nil }
        return shownArchive.turns.first { $0.id == id } ?? savedConversation.turns.first { $0.id == id }
    }

    /// The peek's item was opened (Open to answer, Something else…, Open FERB, a click on it): the chat opens, with the
    /// question on the composer when it is one. The owner's own open: it takes the keyboard.
    func openPeek(_ item: PeekItem?) {
        if let item, let id = item.approvalID { showDockQuestion(id) }
        if !viewingToday { selectDay(Date(), focus: false) }
        showingTasks = false
        showingSources = false
        showingHistory = false
        showingActivity = false
        expand()
    }

    /// One of a routine question's answers pressed in the peek: answered where it was given, nothing opens.
    func answerFromPeek(_ question: DaemonApproval, index: Int) {
        guard QuestionDock.routine(question) else { openPeek(.question(question.id)); return }
        dockChoose(question, index: index)
    }

    /// The other things waiting behind the peek's item, said in words (re.notch.closed.two): “1 more: The lease,
    /// checked”, “3 more”.
    func peekMoreWords(after item: PeekItem) -> String? {
        let others = peekItems.filter { $0.id != item.id }
        guard !others.isEmpty else { return nil }
        if others.count == 1, let other = others.first, let title = peekTitle(other) {
            return "1 more: " + title
        }
        return "\(others.count) more"
    }

    /// The head's title: the request's short name (its slip's title), else the task a question belongs to.
    func peekTitle(_ item: PeekItem) -> String? {
        if let question = peekQuestion(item) { return questionContext(question) }
        if let turn = peekTurn(item) { return Self.slipTitle(turn) }
        return nil
    }

    /// A result's words at peek size: the first lines of what FERB said, as plain text.
    func peekWords(_ turn: ConversationTurn) -> String {
        let answer = turn.visibleAnswer
        if let made = peekWordsMade[turn.id], made.answer == answer, made.status == turn.status { return made.words }
        let words = Self.peekWords(answer: answer, question: turn.question)
        if peekWordsMade.count > 32 { peekWordsMade.removeAll() }
        peekWordsMade[turn.id] = (answer, turn.status, words)
        return words
    }

    private static func peekWords(answer: String, question: String?) -> String {
        let shown = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = shown.isEmpty ? (question ?? "") : shown
        let plain = (try? AttributedString(markdown: text, options: .init(
            interpretedSyntax: .inlineOnlyPreservingWhitespace))).map { String($0.characters) } ?? text
        return plain.split(separator: "\n", omittingEmptySubsequences: true).prefix(4).joined(separator: " ")
    }

    /// The peek's height, measured once per its words and width (the notch's size reads it on every frame).
    var peekHeight: CGFloat {
        guard let item = peekItem else { return 0 }
        let key = peekMeasureKey(item)
        if let measured = measuredPeek, measured.key == key, measured.width == Self.peekWidth {
            return min(availableSurfaceSize.height, measured.height)
        }
        let content = PeekContent(model: self, item: item, measuring: true)
            .frame(width: Self.peekWidth).environment(\.colorScheme, .dark)
        let height = ceil(NSHostingView(rootView: content).fittingSize.height) + (isNotchDocked ? cutoutHeight : 0)
        measuredPeek = (key, Self.peekWidth, height)
        return min(availableSurfaceSize.height, height)
    }

    private func peekMeasureKey(_ item: PeekItem) -> String {
        var key = item.id + "|" + String(peekItems.count) + "|" + (peekMoreWords(after: item) ?? "")
        if let question = peekQuestion(item) {
            key += "|" + question.visibleReason + (question.detail ?? "") + String(isSending(question))
        }
        if let turn = peekTurn(item) { key += "|" + peekWords(turn).prefix(400) + turn.status }
        return key
    }
}

/// The closed notch at the size of the news (re.notch.closed, APP-1161, departing from APP-629's notch that drew
/// nothing while FERB worked): while FERB works with the notch closed, two small ears beside the housing, the amber lamp
/// breathing on one side and the count on the other ("2 of 4": the request's steps; "2 tasks" with two running); a
/// question left waiting holds the lamp steady. A count, never a clock (APP-1156). Drawn by the timer's own
/// click-through shape (APP-771), which a running timer keeps for itself.
@MainActor
extension NotchModel {
    struct ClosedEars: Equatable {
        /// A question waits: the lamp holds steady.
        let asks: Bool
        let words: String?
    }

    /// What the closed notch's ears say now; nil when there is nothing to say.
    var closedEars: ClosedEars? {
        let asks = !pendingApprovals.isEmpty
        guard hasRunningWork || asks else { return nil }
        let running = runningTasks.keys.filter { id in !(standingWork[id].map { $0.state != "acting" } ?? false) }
        if running.count > 1 { return ClosedEars(asks: asks, words: "\(running.count) tasks") }
        guard let task = running.first,
              let turn = shownArchive.turns.last(where: { $0.backendTaskID == task }) else {
            return ClosedEars(asks: asks, words: nil)
        }
        if let card = turn.card, card.total > 1 { return ClosedEars(asks: asks, words: "\(card.done) of \(card.total)") }
        if let checklist = turn.checklist, !checklist.finished, checklist.steps.count > 1 {
            let done = checklist.doneCount(live: true)
            return ClosedEars(asks: asks, words: ChecklistSummary.count(done: done, total: checklist.steps.count))
        }
        return ClosedEars(asks: asks, words: nil)
    }
}
