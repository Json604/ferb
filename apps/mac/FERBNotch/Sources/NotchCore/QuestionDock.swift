import Foundation

/// Questions answered where the owner types (APP-1161, the redesign's “questions on the composer”, superseding APP-581's
/// inline cards): every open question of the chat shown waits its turn on the composer, one at a time, and the keys
/// that answer it are fixed here, by the question's structure and never by its words (AGENTS.md rule 4).
///
/// Two safety rules live here so every place that answers by key reads the same ones:
///   - Return answers only a routine question's first choice (a task's own question, FERB's check-in, the memory
///     review). Every check of FERB's gateway (`ferb.confirm`, `ferb.retry`: paying, sending, a terminal, deleting,
///     account security, certificates, a value found in outside content, and the rest), a hidden input and an offer of
///     another service never answer to Return: a Return meant for another window can never pay, send, run or delete.
///   - Esc gives the safe answer: a gateway check's own No, or the decline of FERB's own two answers. A question with
///     no single safe answer (a task's own choices) takes no Esc.
public enum QuestionDock {
    /// The gateway's own No: the option a check records for a refusal (ferb-gateway `words::NO`). The option's value,
    /// never its button's words.
    public static let gatewayNo = "No"

    /// The gateway's checks: confirmations and retries. Their answers never take Return.
    public static func isGatewayCheck(_ q: DaemonApproval) -> Bool {
        ["ferb.confirm", "ferb.retry"].contains(q.capability ?? "")
    }

    /// A question Return may answer: a task's own question (choices or words), FERB's check-in on a long task (its
    /// buttons only), FERB's own question that takes no words, the memory review. Never a gateway check, a hidden
    /// input or an offer of another service.
    public static func routine(_ q: DaemonApproval) -> Bool {
        guard !q.isSecret, !isGatewayCheck(q), q.runtimeSwitch == nil, !q.corrects else { return false }
        return true
    }

    /// Hard to undo, as the keys treat it: everything that isn't routine.
    public static func hard(_ q: DaemonApproval) -> Bool { !routine(q) }

    /// The safe answer's index: a gateway check's own No, or the second of FERB's own two (its decline); nil for none.
    /// A task's own choices have none: neither of two places, sizes or dates is a No, so Esc answers none of them and
    /// does what it does without a question (only a typed question's Skip declines, `escapeDeclines`).
    public static func safeIndex(_ q: DaemonApproval) -> Int? {
        guard !q.isSecret else { return nil }
        if isGatewayCheck(q), let no = q.options.firstIndex(of: gatewayNo) { return no }
        if q.fromTask { return nil }
        return q.options.count == 2 ? 1 : nil
    }

    /// The key written quietly inside answer `index`'s button, or nil for none: esc on the safe answer; on a routine
    /// question ↩ on the first of one or two answers, a digit on each of three or more.
    public static func key(_ q: DaemonApproval, index: Int) -> String? {
        guard q.options.indices.contains(index), !q.isSecret else { return nil }
        if index == safeIndex(q) { return "esc" }
        if hard(q) { return nil }
        if q.options.count >= 3 { return "\(index + 1)" }
        return index == 0 ? "↩" : nil
    }

    /// Esc declines a question with no answers to choose from: a typed question's Skip, a hidden input's own decline
    /// (“Don't fill in”). Never a Yes.
    public static func escapeDeclines(_ q: DaemonApproval) -> Bool { q.options.isEmpty }

    /// The answer Return gives with an empty field, or nil (a hard question: Return does nothing).
    public static func returnAnswer(_ q: DaemonApproval) -> Int? {
        guard routine(q), !q.options.isEmpty, q.options.count <= 2 else { return nil }
        return 0
    }

    /// The answer a digit key picks with an empty field, or nil: only on a routine question of three or more answers.
    public static func digitAnswer(_ q: DaemonApproval, digit: Int) -> Int? {
        guard routine(q), q.options.count >= 3, digit >= 1, digit <= q.options.count else { return nil }
        return digit - 1
    }

    /// What the composer's typed words do while `q` is on it: go to the question (a correction of a gateway check's
    /// task, GATE-510; a task's typed answer), or stay the owner's message (FERB's own buttons-only questions, a hidden
    /// input whose words go only through its sealed field).
    public static func takesWords(_ q: DaemonApproval) -> Bool {
        !q.isSecret && q.answerBox != .none
    }

    /// The hint the composer's field shows under the question.
    public static func hint(_ q: DaemonApproval) -> String? {
        guard takesWords(q) else { return nil }
        return q.answerBox == .correction ? "Or tell FERB what to do instead…" : "Or type your answer…"
    }
}

/// How the question on the composer stands against what the owner is typing (re.ask.draft).
public enum DockMode: Equatable {
    /// The question came while the owner was typing something else: it waits as one line above his words, and Return
    /// sends his message.
    case line
    /// The owner opened it over his draft (Answer now): its answers are clicked, and Return still sends his message.
    case overDraft
    /// The question has the composer: an empty field's Return and Esc answer it as `QuestionDock` says, and typed words
    /// go to it when it takes words.
    case open
}

/// Which waiting question is on the composer and how it stands: the queue in the order the questions came, the one
/// the owner is looking at, and the draft rule. Pure; the model keeps one and updates it on each change.
public struct DockState: Equatable {
    /// The question on the composer now (its approval id).
    public private(set) var current: String?
    public private(set) var mode: DockMode = .open

    public init() {}

    /// The questions waiting changed (`ids`, in the order they came): the one on the composer stays while it waits;
    /// otherwise the first takes its place. A question that takes the composer while the owner has words in it waits
    /// as one line (`draftEmpty` false).
    public mutating func update(_ ids: [String], draftEmpty: Bool) {
        guard let first = ids.first else { current = nil; mode = .open; return }
        if let current, ids.contains(current) { return }
        current = first
        mode = draftEmpty ? .open : .line
    }

    /// The owner looked at another waiting question (the arrows by “1 of 3”, a click on its slip).
    public mutating func show(_ id: String, among ids: [String], draftEmpty: Bool) {
        guard ids.contains(id), id != current else { return }
        current = id
        if mode == .line || !draftEmpty { mode = draftEmpty ? .open : .overDraft }
    }

    /// Answer now: the line opens over the owner's draft.
    public mutating func openOverDraft() { if mode == .line { mode = .overDraft } }

    /// The draft emptied (sent, or cleared): the question has the composer again.
    public mutating func draftEmptied() { mode = .open }

    /// The position of the question on the composer among `ids`, from 1, and how many wait.
    public func position(in ids: [String]) -> (at: Int, of: Int)? {
        guard let current, let index = ids.firstIndex(of: current), ids.count > 1 else { return nil }
        return (index + 1, ids.count)
    }
}
