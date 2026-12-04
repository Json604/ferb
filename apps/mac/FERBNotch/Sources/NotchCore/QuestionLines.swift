import Foundation

/// One line of a question's card (kb PHN-855): what it is and its words. ApprovalView draws its card from these, in
/// this order; ferb-mobile `question::lines` gives both phones the same lines, and engine/fixtures/question-cards
/// holds every kind of question with the lines each must show, which FERB.app's, Android's, the iPhone's and
/// ferb-mobile's tests all read.
public struct QuestionLine: Equatable, Hashable {
    public enum Role: String, CaseIterable {
        /// The card's header (GATE-566) and the task's title under it (`questionContext`): at the end of the chat only.
        case header, context
        /// The small "from the task" tag (D33, GATE-225).
        case fromTask = "from_task"
        /// The one question, and code's line on whose value it is behind the info icon by it (T-1346).
        case question, basis
        /// "The task's reason: …" or "The task's note: …" (GATE-635).
        case why
        /// The payment page (GATE-579): its words are why it couldn't be captured, empty when it was.
        case picture
        /// The review's list in place of the detail (MEM-460).
        case review
        case detail, exact
        /// "App-use evidence", behind a disclosure: its words are the lines.
        case evidence
        /// One per button, in the options' order.
        case option
        /// What the 30-minute answer covers (GATE-566).
        case note
        /// The typed box's placeholder, the decline beside it and its send button.
        case field, decline, send
    }
    public let role: Role
    public let text: String
    public init(_ role: Role, _ text: String) {
        self.role = role
        self.text = text
    }
}

extension DaemonApproval {
    /// The card's lines as ApprovalView draws them: at the end of the chat under the header and the task's title
    /// `context` (`NotchModel.questionContext`); in a card row (`inRow`, APP-300) without either.
    public func cardLines(context: String?, inRow: Bool = false) -> [QuestionLine] {
        var out: [QuestionLine] = []
        if !inRow {
            // GATE-566: the header the daemon sends by the question's structure
            out.append(.init(.header, title ?? (isSecret ? "Private input needed" : "FERB needs your answer")))
            if let context, !context.isEmpty { out.append(.init(.context, context)) }
        }
        if fromTask { out.append(.init(.fromTask, "from the task")) }
        out.append(.init(.question, visibleReason))
        if let basis { out.append(.init(.basis, basis)) }
        if let why { out.append(.init(.why, (capability == "ferb.retry" ? "The task's note: " : "The task's reason: ") + why)) }
        if plainText {
            if hasPicture || pictureProblem != nil { out.append(.init(.picture, pictureProblem ?? "")) }
            if capability == MemoryReview.capability {
                out.append(.init(.review, ""))
            } else if let detail {
                out.append(.init(.detail, detail))
            }
            if let exact { out.append(.init(.exact, exact)) } else if thing != nil { out.append(.init(.exact, "")) }
        } else if let detail {
            out.append(.init(.detail, detail))
        }
        if !evidence.isEmpty { out.append(.init(.evidence, evidence.joined(separator: "\n"))) }
        if !isSecret {
            out += options.indices.map { .init(.option, optionLabel($0)) }
            if let note { out.append(.init(.note, note)) }
        }
        if answerBox != .none {
            if isSecret {
                out.append(.init(.field, fieldLabel ?? (kind == "owner_login_code" ? "Code" : "Type it here")))
            } else {
                out.append(.init(.field, answerBox == .correction ? "Or tell FERB what to do instead…" : "Or type your answer…"))
            }
            if isSecret || options.isEmpty { out.append(.init(.decline, isSecret ? declineLabel ?? "Don't fill in" : "Skip")) }
            out.append(.init(.send, isSecret ? sendLabel ?? "Fill in" : "Send"))
        }
        return out
    }
}
