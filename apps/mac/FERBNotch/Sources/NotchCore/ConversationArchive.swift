import Foundation

public struct ConversationTurn: Identifiable, Codable, Equatable {
    public let id: UUID
    public let createdAt: Date
    /// The message the owner sent. It is saved with the conversation (History shows both sides); the unsent
    /// composer draft never is (L20).
    public internal(set) var request: String
    /// True from sending until the daemon's `ack` returns the message as it redacted it (L7). While true, `request`
    /// is the owner's raw typed text: memory only, never saved (rule 14). Not coded.
    public internal(set) var awaitingRedaction = false
    public let sources: [URL]
    public var backendTaskID: String?
    public var answer = ""
    public var displayText: String?
    public var visibleAnswer: String { displayText.flatMap { $0.isEmpty ? nil : $0 } ?? answer }
    public var status = "working"
    public var artifacts: [URL] = []
    public var responseNotice: String?
    public var isProvisional: Bool { status == "working" && backendTaskID == nil && !answer.isEmpty }
    /// "Draft · still responding" under a reply still coming, except while the turn's live line shows under it: one
    /// grey line at a time, and that line already says FERB is at it (APP-1153).
    public var showsDraftLine: Bool { isProvisional && shownLiveLine == nil }
    /// The daemon's `request_id` for this message. Every contract event names it, so it ties events to this turn.
    public var requestID: String?
    /// The words an older daemon's `ack` carried (a canned phrase), kept as saved and never drawn (ORCH-570,
    /// APP-812). Today's `ack` is a receipt with no words: it starts the typing dots and carries the message as recorded.
    public var ack: String?
    /// The plan line: the planner's words when it returned a task (`plan`, L7).
    public var plan: String?
    /// Each finished part of the request as text, from chats saved before cards (2026-10-27); shown, never added to.
    public var parts: [String]?
    /// The outcome's `verified` flag, shown as a small check mark.
    public var verified: Bool?
    /// The one live step line under the plan line (`progress`, L8). Live state only: never saved.
    public var liveLine: LiveProgress? = nil
    /// The live line the chat draws. While FERB works out its reply the turn shows only the typing dots (APP-1156), so
    /// a line from before FERB's first words (`planning`: a lookup's line, the waiting words an older daemon still
    /// sends) is not drawn under them; a connection line is, and so is a hand-off's planning line under its ack.
    public var shownLiveLine: LiveProgress? {
        guard let liveLine, !(liveLine.planning && showsTyping) else { return nil }
        return liveLine
    }
    /// The question FERB asked (a `needs_user` answer), kept where it was shown once the final answer arrives.
    public var question: String?
    /// The notch inferred this turn's status itself (`interrupted`: its stream ended or its task stopped running with
    /// no confirmed answer from FERB); nil once FERB's own answer arrives. Saved, so a restart keeps it an inference.
    public var statusInferred: Bool?
    /// The daemon's goal for a task this chat didn't send (reconnected, recovered or started elsewhere); empty when
    /// unknown. Such a turn has no owner message: the goal is FERB's description, never words the owner typed.
    public var taskGoal: String?
    /// The task's short name (T-1055: the plan event's `name`), its heading in the task list; nil for a turn with no
    /// task or saved before names.
    public var taskName: String?
    /// The plan line on its own and code's lines under it ("Working in …"), from the plan event's fields; nil for a
    /// turn saved before they existed (its `plan` text is shown).
    public var planLine: String?
    public var planLines: [String]?
    /// A multi-part request's first reply (ORCH-319): the asks answered at once, then code's receipts (Remembered,
    /// 🗓 Scheduled), above the plan line.
    public var direct: [String]?
    public var receipts: [String]?
    /// A multi-part request's card (ORCH-319): a row per ask, filled in place, and the footer once the task ended.
    public var card: TurnCard?
    /// A single ask's checklist (APP-894): its plan's steps when it has three or more, collapsed once the task ended.
    public var checklist: StepChecklist?
    /// A one-ask answer's structured lines (ORCH-319): "Couldn't confirm: …" and code's lines. A turn saved with the
    /// "Correction: …" field older daemons sent decodes without it (ORCH-540: no answer carries one). `note` is the
    /// outcome's own `note`, which only a result recorded before ORCH-606 carries (its answer ends with that line); a
    /// newer outcome's `unconfirmed` (which conditions, and how to check them) stays in the record, never read here:
    /// the answer itself ends with the one fixed line (APP-915).
    public var note: String?
    public var codeLines: [String]?
    /// The offer of another AI service when an account problem ended the work (ORCH-315).
    public var runtimeSwitch: RuntimeSwitch?
    /// The fix FERB offers beside this answer (APP-1165): drawn in place of the offer above when there is one.
    public var fix: Fix?
    /// Typed cards (step 8e) of the reply or the outcome: drawn in place of the lines they stand for. Nil for a turn
    /// saved before cards, which draws its text as before.
    public var cards: [ResultCard]?
    /// The first reply's cards (a multi-part request's receipts), drawn in place of those receipts.
    public var receiptCards: [ResultCard]?
    /// The request this message was read together with (`merged`, ORCH-318): it has no reply of its own.
    public var mergedInto: String?
    /// RQ-G23 (asked of e1: the plan's `picking_up`): "Picking up “…” from yesterday.", a grey line before the slip.
    public var pickingUp: String?
    /// RQ-G13 (asked of e1: `task.steered` `request_id`, `said`): his changes sent while it ran, inside its slip.
    public var steers: [String]?
    /// RQ-G13: this message changed a running request (its task id); it shows in that request's slip, not on its own.
    public var steeredInto: String?
    /// RQ-G25 (e1 §8 `used_memory`): what FERB remembered and had in hand for this answer, in his words.
    public var usedMemory: [AnswerMemory]?
    /// The kinds of secret the daemon hid in this message (the ack's `hidden`: "saved secret" or a format's name, never
    /// a value); the notice under the message says so (`hiddenNotice`).
    public var hiddenKinds: [String]?
    /// The plan line as it streams (`plan_delta`), until the plan event replaces it. Live state only: never saved.
    public var streamingPlan: String? = nil
    /// FERB acknowledged the message and hasn't said anything else yet: the typing dots show. Live state only.
    public var awaitingReply = false
    /// The intro's look-don't-act preview of a suggested task (kb area app): its rows say what FERB
    /// would do; nothing was done. Never saved (`forStorage`).
    public var preview = false
    /// The owner sent this message from another of their devices (ENG-10: a phone; any client but this app): the turn
    /// is written from the engine's entries only (`EntryWatch.swift`), never by this app's stream, results or drafts.
    /// Saved, so it stays so after a relaunch; nil for every turn this app sent.
    public var sentElsewhere: Bool?
    /// The personal identifiers FERB kept sealed from this message for any site (the ack's `sealed`, GATE-604): kind
    /// and saved name, never a value; `shown` once the owner let the AI see it (GATE-602).
    public var sealed: [SealedIdentifier]?
    /// The engine's entry ids of this turn's owner message, of FERB's first reply (its plan) and of the answer it shows
    /// (ENG-8): what a reply to one of them names (`reply_to`). Nil when the app doesn't know it (an older daemon, a turn
    /// saved before replies); such a message offers no reply.
    public var entryID: String?
    public var planEntryID: String?
    public var answerEntryID: String?
    /// The message the owner quoted when he sent this one (its entry's `reply_to`); nil for a message that quotes none.
    public var replyTo: ReplyQuote?
    /// The links and long pastes he gave with this message, drawn as things (`shownGiven`, GivenItems.swift). Memory
    /// only: never saved.
    public var given: [GivenItem]? = nil

    /// The typing-dots bubble (APP-300): from the acknowledgement until FERB's first words (a streamed plan line or
    /// reply, the plan, the reply).
    public var showsTyping: Bool {
        awaitingReply && status == "working" && answer.isEmpty && plan == nil && (streamingPlan ?? "").isEmpty
            && mergedInto == nil && card == nil
    }
    /// The first reply's bubble above a card (APP-755, owner 2026-11-06: "keep the row in the card. and dont show in
    /// the above reply"): a part answered at once shows only as its own card row, so with a card the bubble says no
    /// direct answer, and the planner's own copy of one is taken out of the plan line (a line or paragraph that is exactly
    /// its text, ORCH-549; a turn saved before this reads the same). Without a card nothing changes.
    public var shownDirect: [String] { card == nil ? (direct ?? []) : [] }
    public var shownPlanLine: String? { planLine.map(withoutDirect) }
    public var shownPlan: String? { plan.map(withoutDirect) }
    /// Whether the first reply's bubble has words to show: a plan line left empty once the direct answer and the
    /// receipts drawn as cards are taken out draws no bubble (owner 2026-11-06: "i get these emptyu bbubbles eveytime
    /// on a timer request").
    public var firstReplySays: Bool {
        func says(_ text: String) -> Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        if let line = shownPlanLine {
            let receipts = CardLayout.remaining(receipts ?? [], receiptCards ?? [])
            return (shownDirect + receipts + [line] + (planLines ?? [])).contains(where: says)
        }
        if let plan = shownPlan { return says(plan) }
        return says(streamingPlan ?? "")
    }

    private func withoutDirect(_ text: String) -> String {
        guard let card else { return text }
        let answers = (direct ?? []) + card.rows.filter(\.direct).compactMap(\.text)
        var shown = text
        for answer in Set(answers) { shown = Self.withoutWhole(shown, answer) }
        return shown
    }

    /// `text` without each paragraph or line that is exactly `piece` (ignoring the whitespace around it), and without
    /// the blank lines that leaves; never a match inside other words ("4" leaves "compare the 4 laptops" alone,
    /// ORCH-549). The daemon's rule (supervisor.without_whole), for live and restored turns alike.
    public static func withoutWhole(_ text: String, _ piece: String) -> String {
        let piece = piece.trimmingCharacters(in: .whitespacesAndNewlines)
        func trimmed(_ part: Substring) -> String { part.trimmingCharacters(in: .whitespacesAndNewlines) }
        let paragraphs = text.components(separatedBy: "\n\n")
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        guard !piece.isEmpty, lines.contains(where: { trimmed($0) == piece })
                || paragraphs.contains(where: { trimmed(Substring($0)) == piece }) else { return text }
        var shown = paragraphs.filter { trimmed(Substring($0)) != piece }
            .map { $0.split(separator: "\n", omittingEmptySubsequences: false).filter { trimmed($0) != piece }
                .joined(separator: "\n") }
            .joined(separator: "\n\n")
        while shown.contains("\n\n\n") { shown = shown.replacingOccurrences(of: "\n\n\n", with: "\n\n") }
        return shown.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    public var isRecovered: Bool { taskGoal != nil }
    public var isVerified: Bool { verified == true }
    /// What a report about this answer names (L35): its task, or its request when a planning failure ended the turn
    /// before any task existed.
    public var reportID: String? { backendTaskID ?? requestID }
    /// Whether the answer offers Send to developer (L35), by the rule the daemon's `reports.failure` applies: FERB
    /// recorded that the turn ended badly (its task ended failed or interrupted, or its turn failed: the reply or
    /// error says so). A status the notch inferred itself (`statusInferred`; a draft cut off before FERB confirmed it,
    /// `interrupted` with no task, saved before that flag existed) is no such record.
    public var offersReport: Bool {
        guard reportID != nil, statusInferred != true else { return false }
        return status == "failed" || (status == "interrupted" && backendTaskID != nil)
    }
    /// FERB's lines above the answer, in order: an older daemon's acknowledgement (saved, not drawn), the plan line,
    /// then each told part.
    public var ferbLines: [String] { [ack, plan].compactMap { $0 } + (parts ?? []) }
    /// The request as one line, for a late reply's quote.
    public var quote: String { (taskGoal ?? request).split(whereSeparator: \.isWhitespace).joined(separator: " ") }

    enum CodingKeys: String, CodingKey {
        case id, createdAt, request, sources, backendTaskID, answer, displayText, status, artifacts, responseNotice
        case requestID, ack, plan, parts, verified, question, taskGoal, taskName, statusInferred
        case planLine, planLines, direct, receipts, card, note, codeLines, runtimeSwitch, fix, mergedInto
        case cards, receiptCards, hiddenKinds, checklist, sentElsewhere, sealed
        case entryID, planEntryID, answerEntryID, replyTo
        case pickingUp, steers, steeredInto, usedMemory
    }
}

extension ConversationTurn {
    /// Read tolerantly (APP-801): only `id` and `createdAt` are required. Any other key may be missing (saved before it
    /// existed) and starts as a new turn's does; a card or list element that can't be read is left out, not the turn.
    /// A stored property added here is read here too, never left to synthesized decoding.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        request = try c.value(.request, or: "")
        sources = try c.value(.sources, or: [])
        backendTaskID = try c.decodeIfPresent(String.self, forKey: .backendTaskID)
        answer = try c.value(.answer, or: "")
        displayText = try c.decodeIfPresent(String.self, forKey: .displayText)
        status = try c.value(.status, or: "working")
        artifacts = try c.value(.artifacts, or: [])
        responseNotice = try c.decodeIfPresent(String.self, forKey: .responseNotice)
        requestID = try c.decodeIfPresent(String.self, forKey: .requestID)
        ack = try c.decodeIfPresent(String.self, forKey: .ack)
        plan = try c.decodeIfPresent(String.self, forKey: .plan)
        parts = try c.decodeIfPresent([String].self, forKey: .parts)
        verified = try c.decodeIfPresent(Bool.self, forKey: .verified)
        question = try c.decodeIfPresent(String.self, forKey: .question)
        statusInferred = try c.decodeIfPresent(Bool.self, forKey: .statusInferred)
        taskGoal = try c.decodeIfPresent(String.self, forKey: .taskGoal)
        taskName = try c.decodeIfPresent(String.self, forKey: .taskName)
        planLine = try c.decodeIfPresent(String.self, forKey: .planLine)
        planLines = try c.decodeIfPresent([String].self, forKey: .planLines)
        direct = try c.decodeIfPresent([String].self, forKey: .direct)
        receipts = try c.decodeIfPresent([String].self, forKey: .receipts)
        card = try c.lossy(TurnCard.self, .card)
        checklist = try c.lossy(StepChecklist.self, .checklist)
        note = try c.decodeIfPresent(String.self, forKey: .note)
        codeLines = try c.decodeIfPresent([String].self, forKey: .codeLines)
        runtimeSwitch = try c.lossy(RuntimeSwitch.self, .runtimeSwitch)
        fix = try c.lossy(Fix.self, .fix)
        cards = try c.lossyList(ResultCard.self, .cards)
        receiptCards = try c.lossyList(ResultCard.self, .receiptCards)
        mergedInto = try c.decodeIfPresent(String.self, forKey: .mergedInto)
        hiddenKinds = try c.decodeIfPresent([String].self, forKey: .hiddenKinds)
        sentElsewhere = try c.decodeIfPresent(Bool.self, forKey: .sentElsewhere)
        sealed = try c.lossyList(SealedIdentifier.self, .sealed)
        entryID = try c.decodeIfPresent(String.self, forKey: .entryID)
        planEntryID = try c.decodeIfPresent(String.self, forKey: .planEntryID)
        answerEntryID = try c.decodeIfPresent(String.self, forKey: .answerEntryID)
        replyTo = try c.lossy(ReplyQuote.self, .replyTo)
        pickingUp = try c.decodeIfPresent(String.self, forKey: .pickingUp)
        steers = try c.decodeIfPresent([String].self, forKey: .steers)
        steeredInto = try c.decodeIfPresent(String.self, forKey: .steeredInto)
        usedMemory = try c.lossyList(AnswerMemory.self, .usedMemory)
    }
}

/// One identifier FERB kept sealed from the owner's message (GATE-604): its kind ("PAN") and the name it is saved
/// under, which fills it on any site; `shown` once the owner let the AI see it (GATE-602).
public struct SealedIdentifier: Codable, Equatable {
    public let kind: String
    public let name: String
    public var shown: Bool

    public init(kind: String, name: String, shown: Bool = false) {
        self.kind = kind
        self.name = name
        self.shown = shown
    }

    /// The ack's `{kind, name}`.
    public init?(_ item: [String: Any]) {
        guard let kind = item["kind"] as? String, let name = item["name"] as? String, !name.isEmpty else { return nil }
        self.init(kind: kind, name: name)
    }

    private enum CodingKeys: String, CodingKey { case kind, name, shown }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(String.self, forKey: .kind)
        name = try c.decode(String.self, forKey: .name)
        shown = try c.decodeIfPresent(Bool.self, forKey: .shown) ?? false
    }
}

extension ConversationReply {
    private enum CodingKeys: String, CodingKey { case id, turnID, createdAt, afterTurnID, part, said, entryID }

    /// Read tolerantly (APP-801): a part this build doesn't know (a newer build's) reads as none, which shows the answer;
    /// a reply saved before later answers (APP-914) has no words of its own.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        turnID = try c.decode(UUID.self, forKey: .turnID)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        afterTurnID = try c.decode(UUID.self, forKey: .afterTurnID)
        part = try c.lossy(ReplyPart.self, .part)
        said = try c.lossy(LaterAnswer.self, .said)
        entryID = try c.decodeIfPresent(String.self, forKey: .entryID)
    }
}

extension NoticeQuote {
    private enum CodingKeys: String, CodingKey { case text, origin }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        text = try c.decode(String.self, forKey: .text)
        origin = try c.value(.origin, or: "")
    }
}

extension ConversationNotice {
    private enum CodingKeys: String, CodingKey {
        case id, entryID, createdAt, noticedAt, text, quotes, tag, afterTurnID, proposals, cards, sourceEntryID
    }

    /// Read tolerantly (APP-801): a quote, proposal or card that can't be read is left out, not the notice.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        entryID = try c.decode(UUID.self, forKey: .entryID)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        noticedAt = try c.decodeIfPresent(Date.self, forKey: .noticedAt)
        text = try c.decode(String.self, forKey: .text)
        quotes = try c.lossyList(NoticeQuote.self, .quotes) ?? []
        tag = try c.decodeIfPresent(String.self, forKey: .tag)
        afterTurnID = try c.decodeIfPresent(UUID.self, forKey: .afterTurnID)
        proposals = try c.lossyList(LearningProposal.self, .proposals)
        cards = try c.lossyList(ResultCard.self, .cards)
        sourceEntryID = try c.decodeIfPresent(String.self, forKey: .sourceEntryID)
    }
}

extension ConversationTurn {
    /// The turn as one of its later answers shows it (APP-914): that answer's words, status, lines and cards in place of
    /// the turn's own, for the reply that draws it (the quote, the answer, its cards and boxes).
    public func saying(_ said: LaterAnswer) -> ConversationTurn {
        var shown = self
        shown.answer = said.answer
        shown.displayText = said.displayText
        shown.status = said.status
        shown.verified = said.verified
        shown.artifacts = said.artifacts
        shown.note = said.note
        shown.codeLines = said.codeLines
        shown.cards = said.cards
        shown.runtimeSwitch = said.runtimeSwitch
        shown.fix = said.fix
        shown.responseNotice = nil
        shown.statusInferred = nil
        shown.question = nil
        shown.liveLine = nil
        return shown
    }

    /// The daemon's name for one of the owner's own saved secrets (`Redactor.kinds`).
    static let savedSecret = "saved secret"

    /// Code's notice under the owner's message when FERB hid a secret in it (owner, 2026-11-01): a reminder, nothing
    /// to change, since the value never left the Mac.
    public var hiddenNotice: String? {
        let kinds = hiddenKinds ?? []
        let kept = sealed ?? []
        let formats = kinds.filter { kind in kind != Self.savedSecret && !kept.contains { $0.kind == kind } }
        var lines: [String] = []
        if kinds.contains(Self.savedSecret) { lines.append("That's one of your saved secrets. I hid it from the service I think with.") }
        if !kept.isEmpty {
            // GATE-604: kept sealed for any site, so FERB never asks for it again
            let them = kept.count == 1 ? "it" : "them"
            let names = kept.map { "“\($0.name)”" }
            let named = names.count > 1 ? names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
                : names[0]
            lines.append("That looked like \(Self.named(kept.map(\.kind))). I hid \(them) from the service I think with and kept \(them) "
                         + "sealed as \(named), so I can fill \(them) in on any site without asking you again.")
        }
        if !formats.isEmpty {
            let them = formats.count == 1 ? "it" : "them"
            lines.append("That looked like \(Self.named(formats)). I hid \(them) from the service I think with and didn't save \(them). "
                         + "Best not to paste keys and passwords into chats.")
        }
        return lines.isEmpty ? nil : lines.joined(separator: " ")
    }

    /// Kinds as a sentence says them, as the daemon's `named_kinds` does: each with its article, joined with "and". An
    /// acronym (all capitals, or no vowel: "AWS", "npm") takes the article its first letter's name does.
    static func named(_ kinds: [String]) -> String {
        let said = kinds.map { kind -> String in
            let word = kind.split(separator: " ").first.map(String.init) ?? kind
            let acronym = word == word.uppercased() || !word.contains(where: { "aeiouAEIOU".contains($0) })
            let first = word.prefix(1).uppercased()
            return ((acronym ? "AEFHILMNORSX" : "AEIO").contains(first) && !first.isEmpty ? "an " : "a ") + kind
        }
        guard said.count > 2 else { return said.joined(separator: " and ") }
        return said.dropLast().joined(separator: ", ") + " and " + said[said.count - 1]
    }
}

/// The card row an open question is shown in.
public struct RowPlace: Equatable {
    public let turnID: UUID
    public let part: String
}

/// The current step of a running task, as the daemon describes it from the tool and its target.
public struct LiveProgress: Equatable {
    public let text: String
    public let startedAt: Date
    /// A line from before the task exists (`progress {planning: true}`): a lookup's line (ORCH-766), the walk of a
    /// plan's files (ORCH-625), a hand-off's planning line (ORCH-747), or the waiting words an older daemon sends. Never
    /// drawn under the typing dots (APP-1156, `ConversationTurn.shownLiveLine`) and ended by FERB's first words; any
    /// other line (a connection's) is drawn as before.
    public let planning: Bool
    /// The task's own line (APP-1159): what its worker does now, in code's words from its tool calls (`showTaskLine`).
    public let task: Bool

    public init(text: String, startedAt: Date, planning: Bool = false, task: Bool = false) {
        self.text = text
        self.startedAt = startedAt
        self.planning = planning
        self.task = task
    }

    /// What a live frame says a task does now (APP-1159, APP-893; the sources of TaskItem.currentLine and of the phone
    /// library's `LiveView.current`): a `progress` line that is neither a connection's nor a planning one (a step's
    /// line built by code from its tool calls, a wait's line), a step's summary (`subtask`), a check (`verification`).
    /// Nil for any other frame.
    public static func taskWords(_ frame: [String: Any]) -> String? {
        let words: String?
        switch frame["type"] as? String {
        case "progress":
            words = frame["connection"] == nil && frame["planning"] as? Bool != true ? frame["text"] as? String : nil
        case "subtask": words = frame["summary"] as? String
        case "verification": words = "Checking the result"
        default: words = nil
        }
        return words.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Reads the daemon's ISO 8601 timestamps (`at`, `started_at`): offset required, fractional seconds optional.
    public static func time(_ value: Any?) -> Date? {
        guard let text = value as? String, !text.isEmpty else { return nil }
        return try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(text)
    }
}

/// A late answer (L6): it arrived after later entries, so it is shown at the bottom with a one-line quote of its
/// question. The answer itself stays on its turn, so History keeps both entries and one copy of the text.
public struct ConversationReply: Identifiable, Codable, Equatable {
    public let id: UUID
    /// The turn this answers.
    public let turnID: UUID
    /// When the answer arrived; History files the reply under this day.
    public let createdAt: Date
    /// The newest turn when the answer arrived; the reply is shown after it.
    public let afterTurnID: UUID
    /// What it shows: FERB's question, or the answer. Replies saved before parts existed show the answer.
    public var part: ReplyPart? = nil
    /// A later answer of its turn, in its own words (APP-914): FERB said more after the turn's answer (a reply while
    /// the task runs, then the task's end; several replies to one message). Nil: it shows its turn's answer or
    /// question (L6), as every reply saved before this did.
    public var said: LaterAnswer? = nil
    /// The engine's entry id of a later answer's own words (APP-914), so it can be quoted; nil when unknown.
    public var entryID: String? = nil
}

/// What a later answer says (APP-914): an answer's own fields, as a turn holds its one answer.
public struct LaterAnswer: Codable, Equatable {
    public var answer: String
    public var displayText: String?
    public var status: String
    public var verified = false
    public var artifacts: [URL] = []
    public var note: String?
    public var codeLines: [String]?
    public var cards: [ResultCard]?
    public var runtimeSwitch: RuntimeSwitch?
    /// Its fix (APP-1165).
    public var fix: Fix?

    public init(answer: String, displayText: String? = nil, status: String, verified: Bool = false,
                artifacts: [URL] = [], note: String? = nil, codeLines: [String]? = nil, cards: [ResultCard]? = nil,
                runtimeSwitch: RuntimeSwitch? = nil, fix: Fix? = nil) {
        self.answer = answer
        self.displayText = displayText
        self.status = status
        self.verified = verified
        self.artifacts = artifacts
        self.note = note
        self.codeLines = codeLines
        self.cards = cards
        self.runtimeSwitch = runtimeSwitch
        self.fix = fix
    }

    private enum CodingKeys: String, CodingKey {
        case answer, displayText, status, verified, artifacts, note, codeLines, cards, runtimeSwitch, fix
    }

    /// Read tolerantly (APP-801): only its words are required; a card or offer that can't be read is left out.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        answer = try c.decode(String.self, forKey: .answer)
        displayText = try c.decodeIfPresent(String.self, forKey: .displayText)
        status = try c.value(.status, or: "done")
        verified = try c.value(.verified, or: false)
        artifacts = try c.value(.artifacts, or: [])
        note = try c.decodeIfPresent(String.self, forKey: .note)
        codeLines = try c.decodeIfPresent([String].self, forKey: .codeLines)
        cards = try c.lossyList(ResultCard.self, .cards)
        runtimeSwitch = try c.lossy(RuntimeSwitch.self, .runtimeSwitch)
        fix = try c.lossy(Fix.self, .fix)
    }
}

public enum ReplyPart: String, Codable {
    case question, answer
}

/// Outside text a notice quotes, with where it came from. It is data (MP2), shown as a quote.
public struct NoticeQuote: Codable, Equatable {
    public let text: String
    public let origin: String

    public init(text: String, origin: String) {
        self.text = text
        self.origin = origin
    }
}

/// Something FERB learned about the owner and asks them to confirm, with the owner's decision once made.
public struct LearningProposal: Codable, Equatable {
    public let id: String
    public let text: String
    /// "confirmed" or "not right" for a learning digest item; "kept", "dropped" or "edited" for a guess; nil while
    /// undecided.
    public var decision: String?
    /// "guess" for one of FERB's older guesses about the owner (L36: Keep, Edit or Drop); nil for a digest item.
    public var kind: String?

    public init(id: String, text: String, decision: String? = nil, kind: String? = nil) {
        self.id = id
        self.text = text
        self.decision = decision
        self.kind = kind
    }
}

/// A FERB message no turn asked for (L9): something FERB noticed, or what it learned and needs confirmed. It is shown
/// where it arrived, after the newest turn.
public struct ConversationNotice: Codable, Equatable {
    /// The daemon's id, so a notice is shown once however often it is delivered.
    public let id: String
    public let entryID: UUID
    /// When it reached this chat.
    public let createdAt: Date
    /// When the daemon noticed it (`at`), when known.
    public let noticedAt: Date?
    public let text: String
    public let quotes: [NoticeQuote]
    /// The small label shown with it ("noticed").
    public let tag: String?
    /// The newest turn when it arrived; nil when the chat had none.
    public let afterTurnID: UUID?
    /// The learning digest's proposals, each answered in place.
    public var proposals: [LearningProposal]?
    /// Typed cards from FERB's own records (step 12c: a memory import's examples as note cards and its page button).
    public var cards: [ResultCard]?
    /// Where the engine folded it (MEM-461: "memory-review", the review of what an import brought in): kept, never drawn.
    public var folded: String?
    /// The engine's entry id of this notice, so it can be quoted; nil when unknown (`entryID` is the app's own).
    public var sourceEntryID: String? = nil
}

/// One entry of the chat as shown, top to bottom.
public enum TranscriptEntry: Identifiable, Equatable {
    case turn(ConversationTurn, answeredBelow: Bool)
    case reply(ConversationReply, answering: ConversationTurn)
    case notice(ConversationNotice)

    public var id: UUID {
        switch self {
        case let .turn(turn, _): return turn.id
        case let .reply(reply, _): return reply.id
        case let .notice(notice): return notice.entryID
        }
    }

    public var createdAt: Date {
        switch self {
        case let .turn(turn, _): return turn.createdAt
        case let .reply(reply, _): return reply.createdAt
        case let .notice(notice): return notice.createdAt
        }
    }
}

/// Calendar days are a presentation grouping; the daemon conversation remains continuous.
public struct ConversationArchive: Codable, Equatable {
    public internal(set) var turns: [ConversationTurn] = []
    public internal(set) var replies: [ConversationReply] = []
    public internal(set) var notices: [ConversationNotice] = []
    /// The notices the chat draws: FERB's alerts an earlier build saved here are kept but never drawn (APP-1105,
    /// APP-1107).
    public var shownNotices: [ConversationNotice] {
        notices.filter { !OwnerAlerts.isAlert(id: $0.id) && ($0.folded ?? "").isEmpty }
    }

    /// MEM-461: the notices the engine folded into another place (by the engine's notice id) are marked, never deleted,
    /// and not drawn again. Whether any changed.
    @discardableResult
    public mutating func fold(noticeID: String, into place: String) -> Bool {
        var changed = false
        for index in notices.indices where notices[index].id == noticeID && notices[index].folded != place {
            notices[index].folded = place
            changed = true
        }
        return changed
    }
    /// Turns whose next answer is told elsewhere (ORCH-579: a task the owner stopped from a later message, whose reply
    /// tells the stop and what the task had found): that answer is filed on its own turn, never posted again below.
    private var toldElsewhere: Set<UUID> = []
    /// The words of a turn's task end that another message's reply says (ORCH-688, APP-1113: `told_in` without
    /// `keeps_words`): that end is filed on its turn as its state only (status, card, checklist), never its words,
    /// cards or sites again.
    private var saidElsewhere: [UUID: String] = [:]
    public init() {}

    private enum CodingKeys: String, CodingKey { case turns, replies, notices }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Entry by entry (APP-801): one that can't be read is left out and counted, never the whole history.
        turns = try container.decode([Lossy<ConversationTurn>].self, forKey: .turns).compactMap(\.value)
        // A message saved with the paste markers 0.27.1's ack echoed back reads as the owner wrote it (APP-712)
        for index in turns.indices { turns[index].request = PasteMarkers.removed(from: turns[index].request) }
        // Archives saved before late replies and notices existed have none.
        replies = try container.lossyList(ConversationReply.self, .replies) ?? []
        notices = try container.lossyList(ConversationNotice.self, .notices) ?? []
    }

    /// Adds back the entries of an archive kept aside earlier (APP-801, `ArchiveStore.recover`): each turn, reply and
    /// notice this chat doesn't have, placed among the others by when it was made. A turn for a request another turn
    /// here already shows is left out (a request belongs to one turn), and so are its replies. Nothing already here
    /// changes. Returns how many entries were added.
    @discardableResult
    public mutating func restore(_ older: ConversationArchive) -> Int {
        let turnIDs = Set(turns.map(\.id))
        let requests = Set(turns.compactMap(\.requestID))
        let addedTurns = older.turns.filter { turn in
            !turnIDs.contains(turn.id) && !(turn.requestID.map(requests.contains) ?? false)
        }
        turns = Self.merged(turns, addedTurns, by: \.createdAt)
        let shownTurns = Set(turns.map(\.id))
        let replyIDs = Set(replies.map(\.id))
        let addedReplies = older.replies.filter { !replyIDs.contains($0.id) && shownTurns.contains($0.turnID) }
        replies = Self.merged(replies, addedReplies, by: \.createdAt)
        let noticeIDs = Set(notices.map(\.id))
        let entryIDs = Set(notices.map(\.entryID))
        let addedNotices = older.notices.filter { !noticeIDs.contains($0.id) && !entryIDs.contains($0.entryID) }
        notices = Self.merged(notices, addedNotices, by: \.createdAt)
        return addedTurns.count + addedReplies.count + addedNotices.count
    }

    /// `added` placed among `kept`, both in their own order: each added entry goes before the first kept one made
    /// after it.
    private static func merged<Entry>(_ kept: [Entry], _ added: [Entry], by date: (Entry) -> Date) -> [Entry] {
        guard !added.isEmpty else { return kept }
        let added = added.enumerated().sorted { (date($0.element), $0.offset) < (date($1.element), $1.offset) }
            .map(\.element)
        var out: [Entry] = []
        var k = 0
        for entry in added {
            while k < kept.count && date(kept[k]) <= date(entry) { out.append(kept[k]); k += 1 }
            out.append(entry)
        }
        return out + kept[k...]
    }

    public func turns(on date: Date, calendar: Calendar = .current) -> [ConversationTurn] {
        turns.filter { calendar.isDate($0.createdAt, inSameDayAs: date) }
    }

    public var days: [Date] {
        let dates = turns.map(\.createdAt) + replies.map(\.createdAt) + notices.map(\.createdAt)
        return Array(Set(dates.map { Calendar.current.startOfDay(for: $0) })).sorted(by: >)
    }

    /// The chat in display order: each turn, followed by the late replies and notices that arrived while it was the
    /// newest, in arrival order. With a date, only the entries created that day (a reply counts on the day its answer
    /// arrived); that day is picked out first, so a long history isn't rebuilt on every read.
    public func transcript(on date: Date? = nil, calendar: Calendar = .current) -> [TranscriptEntry] {
        let day = date.flatMap { calendar.dateInterval(of: .day, for: $0) }
        let shown: (Date) -> Bool = { when in day.map { $0.start <= when && when < $0.end } ?? true }
        var following: [UUID?: [TranscriptEntry]] = [:]
        // A reply or notice said after a turn not in hand (an earlier day's, not read since FERB.app opened) still shows,
        // before the turns in hand, in arrival order: it came before any of them. Left out, a day of notices only drew
        // nothing (owner 2026-11-23: "its blank after i approved all the memory messages").
        let held = Set(turns.map(\.id))
        for (anchor, entry) in appended(where: shown) {
            following[anchor.flatMap { held.contains($0) ? $0 : nil }, default: []].append(entry)
        }
        // A later answer (APP-914) is said after the turn's own answer, which stays on the turn
        let answeredBelow = Set(replies.filter { $0.said == nil }.map(\.turnID))
        var entries = following[nil] ?? []
        for turn in turns {
            if shown(turn.createdAt) { entries.append(.turn(turn, answeredBelow: answeredBelow.contains(turn.id))) }
            if let after = following[turn.id] { entries += after }
        }
        return entries
    }

    /// Late replies and notices accepted by `include`, each with the turn it follows, in arrival order.
    private func appended(where include: (Date) -> Bool) -> [(UUID?, TranscriptEntry)] {
        var items: [(Date, Int, UUID?, TranscriptEntry)] = []
        for reply in replies where include(reply.createdAt) {
            guard let answered = turns.first(where: { $0.id == reply.turnID }) else { continue }
            items.append((reply.createdAt, items.count, reply.afterTurnID,
                          .reply(reply, answering: reply.said.map(answered.saying) ?? answered)))
        }
        for notice in shownNotices where include(notice.createdAt) {
            items.append((notice.createdAt, items.count, notice.afterTurnID, .notice(notice)))
        }
        return items.sorted { ($0.0, $0.1) < ($1.0, $1.1) }.map { ($0.2, $0.3) }
    }

    /// The id of the entry shown last: the newest turn, or the latest reply or notice shown after it.
    private var lastEntryID: UUID? {
        guard let newest = turns.last else { return shownNotices.last?.entryID }
        let reply = replies.last { $0.afterTurnID == newest.id }
        let notice = shownNotices.last { $0.afterTurnID == newest.id }
        // In arrival order, as `transcript` shows them; at the same instant a notice follows a reply.
        if let reply, let notice { return notice.createdAt >= reply.createdAt ? notice.entryID : reply.id }
        return notice?.entryID ?? reply?.id ?? newest.id
    }

    /// The late replies shown for a turn that show its own question or answer, oldest first (its later answers,
    /// APP-914, say words of their own).
    public func repliesBelow(_ turnID: UUID) -> [ConversationReply] {
        replies.filter { $0.turnID == turnID && $0.said == nil }
    }

    /// Whether a later answer (APP-914) shows right under its own turn: said while that turn was the chat's newest, on
    /// its day, with no notice between them. It then needs no quote of the request; otherwise it quotes it (L6).
    public func followsItsTurn(_ reply: ConversationReply) -> Bool {
        guard reply.said != nil, reply.afterTurnID == reply.turnID,
              let turn = turns.first(where: { $0.id == reply.turnID }),
              Calendar.current.isDate(turn.createdAt, inSameDayAs: reply.createdAt) else { return false }
        return !shownNotices.contains { $0.afterTurnID == reply.turnID && $0.createdAt < reply.createdAt }
    }

    /// Whether `answer` is a later answer of the turn at `index` (APP-914): the turn already shows FERB's own answer (not
    /// one the notch inferred, a question waiting on the owner, a merged message or a card, whose rows are its answer)
    /// and these are other words. The same words again are the same answer.
    private func isLaterAnswer(at index: Int, _ answer: String?) -> Bool {
        let turn = turns[index]
        guard let answer, !answer.isEmpty, answer != turn.answer, !turn.answer.isEmpty, turn.card == nil,
              !turn.preview, turn.statusInferred != true else { return false }
        return !Self.awaitingAnswer.contains(turn.status) && !["needs_user", "merged"].contains(turn.status)
    }

    /// FERB said more after the turn's answer (APP-914): kept as its own reply under the turn, placed after the chat's
    /// newest turn as it arrives (right under the turn while it is the newest; at the bottom quoting it otherwise,
    /// APP-580). The turn's own answer doesn't change. The same words said again update that reply: its status and
    /// words, and its lines and cards unless `wordsOnly`. Returns whether anything changed; nothing changes for words
    /// that aren't a later answer (`isLaterAnswer`).
    @discardableResult
    public mutating func answerLater(id: UUID, _ said: LaterAnswer, wordsOnly: Bool = false, at date: Date = Date()) -> Bool {
        guard let index = turns.firstIndex(where: { $0.id == id }), isLaterAnswer(at: index, said.answer),
              let newest = turns.last else { return false }
        if let shown = replies.lastIndex(where: { $0.turnID == id && $0.said?.answer == said.answer }) {
            let before = replies[shown]
            var kept = said
            if wordsOnly, let earlier = before.said {
                kept.note = earlier.note
                kept.codeLines = earlier.codeLines
                kept.cards = earlier.cards
                kept.runtimeSwitch = earlier.runtimeSwitch
                kept.fix = earlier.fix
            }
            replies[shown].said = kept
            return replies[shown] != before
        }
        replies.append(ConversationReply(id: UUID(), turnID: id, createdAt: date, afterTurnID: newest.id, part: .answer,
                                         said: said))
        return true
    }

    /// `goal`: the turn is a task this chat didn't send, described by the daemon's goal.
    /// `unredacted`: `request` is raw typed text the daemon has not yet redacted; it stays out of every save until
    /// `acknowledge` brings the daemon's redacted message.
    public mutating func begin(id: UUID, request: String, sources: [URL], date: Date = Date(), goal: String? = nil,
                               unredacted: Bool = false) {
        guard !turns.contains(where: { $0.id == id }) else { return }
        var turn = ConversationTurn(id: id, createdAt: date, request: request, sources: sources, taskGoal: goal)
        turn.awaitingRedaction = unredacted
        turns.append(turn)
    }

    public static let unsavedPlaceholder = "Message not saved — sent before FERB confirmed it"

    /// The archive as it may be written to disk: a turn still awaiting the daemon's redaction saves a placeholder instead of its text.
    public func forStorage() -> ConversationArchive {
        var copy = self
        copy.turns.removeAll { $0.preview }
        for index in copy.turns.indices where copy.turns[index].awaitingRedaction { copy.turns[index].request = Self.unsavedPlaceholder }
        return copy
    }

    // MARK: The intro's preview (kb area app)

    /// A suggested task shown as the real chat shows a task, from `intro.preview`'s events (`plan`, a `part` per step,
    /// each marked `preview: true`), in a turn of its own marked preview. `running`: replayed as if under way, for
    /// practising Stop (its status `previewRunning` until `stopPreview`).
    public mutating func beginPreview(id: UUID, request: String, running: Bool = false, date: Date = Date()) {
        guard !turns.contains(where: { $0.id == id }) else { return }
        var turn = ConversationTurn(id: id, createdAt: date, request: request, sources: [])
        turn.preview = true
        turn.status = running ? "previewRunning" : "preview"
        turns.append(turn)
    }

    /// One preview event on its preview turn: the plan line and an empty card, then each step as a row. Events not
    /// marked preview are never applied here.
    public mutating func applyPreview(id: UUID, _ event: [String: Any]) {
        guard event["preview"] as? Bool == true,
              let index = turns.firstIndex(where: { $0.id == id && $0.preview }) else { return }
        let request = event["request_id"] as? String ?? ""
        switch event["type"] as? String {
        case "plan":
            var details = event
            details.removeValue(forKey: "task_id")
            showPlan(id: id, text: event["text"] as? String ?? "", details: details)
            if ((event["total"] as? NSNumber)?.intValue ?? 0) > 0 {
                turns[index].card = TurnCard(["request_id": request, "rows": [[String: Any]](), "total": event["total"] ?? 0],
                                             taskID: "preview:" + request)
            }
        case "part":
            guard let taskID = turns[index].card?.taskID else { return }
            var row = event
            row["task_id"] = taskID
            row["state"] = "preview"
            turns[index].card?.apply(part: row)
        default: break
        }
    }

    /// The replayed preview was stopped: it stays as a preview, no longer under way.
    public mutating func stopPreview(id: UUID) {
        guard let index = turns.firstIndex(where: { $0.id == id && $0.preview }) else { return }
        turns[index].status = "previewStopped"
    }

    /// The tour ended: its previews leave the chat.
    public mutating func removePreviews() {
        turns.removeAll { $0.preview }
    }

    /// Posts a FERB message no turn asked for, once per daemon id. Returns whether it is new to this chat. One of FERB's
    /// alerts is never kept in the chat (APP-1107): it shows above the composer instead.
    @discardableResult
    public mutating func addNotice(id: String, text: String, quotes: [NoticeQuote] = [], tag: String? = "noticed",
                                   noticedAt: Date? = nil, proposals: [LearningProposal]? = nil, cards: [ResultCard]? = nil,
                                   at date: Date = Date()) -> Bool {
        guard !id.isEmpty, !text.isEmpty, !OwnerAlerts.isAlert(id: id), !notices.contains(where: { $0.id == id })
        else { return false }
        notices.append(ConversationNotice(id: id, entryID: UUID(), createdAt: date, noticedAt: noticedAt, text: text,
                                          quotes: quotes, tag: tag, afterTurnID: turns.last?.id, proposals: proposals,
                                          cards: cards))
        return true
    }

    /// GATE-618: a notice FERB.app wrote itself changes its words in place (the "Are you back?" line becomes the
    /// welcome). False when there is no such notice.
    public mutating func rewordNotice(id: String, text: String) -> Bool {
        guard let index = notices.firstIndex(where: { $0.id == id }), !text.isEmpty else { return false }
        let n = notices[index]
        notices[index] = ConversationNotice(id: n.id, entryID: n.entryID, createdAt: n.createdAt, noticedAt: n.noticedAt,
                                            text: text, quotes: n.quotes, tag: n.tag, afterTurnID: n.afterTurnID,
                                            proposals: n.proposals, cards: n.cards, sourceEntryID: n.sourceEntryID)
        return true
    }

    /// GATE-618: a notice FERB.app wrote itself goes (a hold that passed in silence). False when there is none.
    public mutating func removeNotice(id: String) -> Bool {
        guard let index = notices.firstIndex(where: { $0.id == id }) else { return false }
        notices.remove(at: index)
        return true
    }

    /// Records the owner's decision on one proposal of a learning digest.
    public mutating func decide(noticeID: String, proposalID: String, decision: String) {
        guard let index = notices.firstIndex(where: { $0.id == noticeID }),
              let item = notices[index].proposals?.firstIndex(where: { $0.id == proposalID }) else { return }
        notices[index].proposals?[item].decision = decision
    }

    /// A finished task this chat didn't send (started elsewhere, or before a restart), filed among the turns at the
    /// time its result arrived and answered in place: it is FERB's message, not a late answer to the owner.
    public mutating func recordRecovered(taskID: String, goal: String, answer: String, status: String, artifacts: [URL],
                                         displayText: String?, verified: Bool, at date: Date) {
        guard !turns.contains(where: { $0.backendTaskID == taskID }) else { return }
        var turn = ConversationTurn(id: UUID(), createdAt: date, request: "", sources: [], backendTaskID: taskID,
                                    taskGoal: goal)
        turn.answer = answer
        turn.displayText = displayText
        turn.status = status
        turn.artifacts = artifacts
        turn.verified = verified
        turns.insert(turn, at: turns.firstIndex { $0.createdAt > date } ?? turns.endIndex)
    }

    public mutating func bind(id: UUID, taskID: String) {
        guard let index = turns.firstIndex(where: { $0.id == id }) else { return }
        turns[index].backendTaskID = taskID
    }

    /// Ties the daemon's `request_id` to a turn. A turn belongs to one request and a request to one turn: this
    /// returns false when the event names another turn's request, and that event must not be applied here.
    public mutating func bindRequest(id: UUID, requestID: String) -> Bool {
        if let owner = turns.first(where: { $0.requestID == requestID }) { return owner.id == id }
        guard let index = turns.firstIndex(where: { $0.id == id }) else { return true }
        guard turns[index].requestID == nil else { return false }
        turns[index].requestID = requestID
        return true
    }

    public func turn(requestID: String) -> ConversationTurn? {
        turns.first { $0.requestID == requestID }
    }

    /// `message`: the owner's message as the daemon redacted it (L7); it replaces the raw text the turn was sent with.
    /// Without one the raw text stays in memory only. `hidden`: the kinds of secret hidden in it (`hiddenNotice`).
    public mutating func acknowledge(id: UUID, text: String, message: String? = nil, hidden: [String]? = nil,
                                     sealed: [SealedIdentifier]? = nil) {
        guard let index = turns.firstIndex(where: { $0.id == id }) else { return }
        if let message, !message.isEmpty {
            // As the daemon records it; paste markers an older daemon echoed back never show (APP-712)
            turns[index].request = PasteMarkers.removed(from: message)
            turns[index].awaitingRedaction = false
        }
        if let hidden, !hidden.isEmpty { turns[index].hiddenKinds = hidden }
        if let sealed, !sealed.isEmpty { turns[index].sealed = sealed }
        if turns[index].status == "working" { turns[index].awaitingReply = true }
        guard !text.isEmpty else { return }
        turns[index].ack = text
    }

    /// GATE-602: the owner let the AI see the identifier saved as `name`, kept from this message.
    public mutating func markShown(id: UUID, name: String) {
        guard let index = turns.firstIndex(where: { $0.id == id }),
              let kept = turns[index].sealed?.firstIndex(where: { $0.name == name }) else { return }
        turns[index].sealed?[kept].shown = true
    }

    /// The plan event (L7): its text, and its fields when the daemon sends them (`details`, ORCH-319): the plan line
    /// and code's lines, the asks answered at once, the receipts and the card.
    public mutating func showPlan(id: UUID, text: String, details: [String: Any] = [:]) {
        guard let index = turns.firstIndex(where: { $0.id == id }) else { return }
        turns[index].streamingPlan = nil
        turns[index].awaitingReply = false
        if !text.isEmpty { turns[index].plan = text }
        if details["name"] != nil || details["goal"] != nil {
            let name = ShortName.of(details, fallback: "goal")
            if !name.isEmpty { turns[index].taskName = name }
        }
        if let picking = details["picking_up"] as? String, !picking.isEmpty { turns[index].pickingUp = picking }
        if let line = details["plan_line"] as? String {
            turns[index].planLine = line
            turns[index].planLines = (details["lines"] as? [String] ?? []).filter { !$0.isEmpty }
        }
        if let direct = details["direct"] as? [[String: Any]] {
            turns[index].direct = direct.compactMap { $0["text"] as? String }
                .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        }
        if let receipts = details["receipts"] as? [String] { turns[index].receipts = receipts.filter { !$0.isEmpty } }
        if let cards = ResultCard.list(details["cards"]) { turns[index].receiptCards = cards }
        if let taskID = details["task_id"] as? String, let card = TurnCard(details["card"], taskID: taskID) {
            place(card, at: index)
        }
        if let taskID = details["task_id"] as? String,
           let checklist = StepChecklist(details["checklist"], taskID: taskID) {
            place(checklist, at: index)
        }
        turns[index].liveLine = nil            // a line from before the plan (ORCH-625's walk) is over
    }

    /// A newer picture of a turn's checklist merges into the one shown; another task's replaces it.
    private mutating func place(_ checklist: StepChecklist, at index: Int) {
        if var shown = turns[index].checklist, shown.taskID == checklist.taskID, !shown.finished {
            shown.merge(checklist)
            turns[index].checklist = shown
        } else if turns[index].checklist?.finished != true || turns[index].checklist?.taskID != checklist.taskID {
            turns[index].checklist = checklist
        }
    }

    /// Whether a step task's live line has a place to show: a card row, a step a card row waits on (APP-895) or a
    /// checklist line (APP-894).
    public func showsStep(_ stepTaskID: String) -> Bool {
        turns.contains { turn in
            turn.card?.rows.contains { $0.stepTaskID == stepTaskID } == true
                || turn.card?.plan.contains { $0.stepTaskID == stepTaskID } == true
                || turn.checklist?.steps.contains { $0.stepTaskID == stepTaskID } == true
        }
    }

    /// A running single ask's checklist as `chat.status` reports it (a reconnect): merged into the task's turn.
    @discardableResult
    public mutating func showChecklist(_ checklist: StepChecklist) -> Bool {
        guard let index = turns.lastIndex(where: { $0.backendTaskID == checklist.taskID }) else { return false }
        let before = turns[index]
        place(checklist, at: index)
        return turns[index] != before
    }

    /// The plan line as it streams (`plan_delta`); the plan event replaces it.
    public mutating func streamPlan(id: UUID, delta: String) {
        guard !delta.isEmpty, let index = turns.firstIndex(where: { $0.id == id && $0.status == "working" }) else { return }
        turns[index].streamingPlan = (turns[index].streamingPlan ?? "") + delta
        turns[index].awaitingReply = false
        endWaitingLine(at: index)
    }

    /// FERB's own words started, so a line from while it worked them out (a lookup's line, an older daemon's waiting
    /// word) is over and never shows under them (APP-1156); a connection line stays as before.
    private mutating func endWaitingLine(at index: Int) {
        if turns[index].liveLine?.planning == true { turns[index].liveLine = nil }
    }

    public mutating func abortPlanStream(id: UUID) {
        guard let index = turns.firstIndex(where: { $0.id == id }) else { return }
        turns[index].streamingPlan = nil
        turns[index].liveLine = nil            // the plan goes back for repair: its walk's line is over (ORCH-625)
        // APP-786: the streamed reply was withdrawn (the planner is repairing its plan): until the real one comes, the
        // turn shows FERB still replying (the typing dots), never nothing under the owner's message
        if turns[index].plan == nil, turns[index].status == "working" { turns[index].awaitingReply = true }
    }

    /// A newer picture of a turn's card merges into the one shown; another turn's card replaces it.
    private mutating func place(_ card: TurnCard, at index: Int) {
        if var shown = turns[index].card, shown.requestID == card.requestID, shown.taskID == card.taskID {
            shown.merge(card)
            turns[index].card = shown
        } else {
            turns[index].card = card
        }
    }

    /// A row's change (`part`, on the turn's stream and on the bus as `task.part`), applied to the row keyed by its
    /// task and part in whichever card shows it: this run's card, else the card that first showed the part, else the
    /// newest card with that part; a part no card shows yet joins this run's card. Returns the turn that changed.
    @discardableResult
    public mutating func applyPart(_ event: [String: Any]) -> UUID? {
        guard let taskID = event["task_id"] as? String, let part = event["part"] as? String else { return nil }
        let request = event["request_id"] as? String
        let first = event["card_request_id"] as? String
        func showing(_ requestID: String?) -> Int? {
            guard let requestID else { return nil }
            return turns.lastIndex { $0.card?.taskID == taskID && $0.card?.requestID == requestID && $0.card?.row(part) != nil }
        }
        let index = showing(request) ?? showing(first)
            ?? turns.lastIndex { $0.card?.taskID == taskID && $0.card?.row(part) != nil }
            ?? turns.lastIndex { $0.card?.taskID == taskID && $0.card?.requestID == request }
        guard let index, turns[index].card?.apply(part: event) == true else { return nil }
        return turns[index].id
    }

    /// A step's state (`step`, on the turn's stream and on the bus as `task.step`, ORCH-531), applied to the card of its
    /// task and turn, else the task's newest card. Live state: nothing to save. Returns the turn that changed.
    @discardableResult
    public mutating func applyStep(_ event: [String: Any]) -> UUID? {
        guard let taskID = event["task_id"] as? String else { return nil }
        let request = event["request_id"] as? String
        if let index = turns.lastIndex(where: { $0.checklist?.taskID == taskID }) {   // a single ask (APP-894)
            return turns[index].checklist?.apply(step: event) == true ? turns[index].id : nil
        }
        guard let index = turns.lastIndex(where: { $0.card?.taskID == taskID && $0.card?.requestID == request })
                ?? turns.lastIndex(where: { $0.card?.taskID == taskID }),
              turns[index].card?.apply(step: event) == true else { return nil }
        return turns[index].id
    }

    /// A card the daemon reports for a running or resumed task (`chat.status`, a resumed task's plan): merged into the
    /// turn showing it, else given to the turn of its request or to the task's newest turn without one; a task this
    /// chat has no turn for gets one, described by its goal. Returns whether anything changed.
    @discardableResult
    public mutating func showCard(_ card: TurnCard, goal: String, at date: Date = Date()) -> Bool {
        let before = turns
        if let index = turns.lastIndex(where: { $0.card?.requestID == card.requestID && $0.card?.taskID == card.taskID })
            ?? turns.lastIndex(where: { !card.requestID.isEmpty && $0.requestID == card.requestID })
            ?? turns.lastIndex(where: { $0.backendTaskID == card.taskID && $0.card == nil }) {
            if turns[index].backendTaskID == nil { turns[index].backendTaskID = card.taskID }
            place(card, at: index)
        } else {
            var turn = ConversationTurn(id: UUID(), createdAt: date, request: "", sources: [], backendTaskID: card.taskID,
                                        taskGoal: goal)
            turn.requestID = card.requestID.isEmpty ? nil : card.requestID
            turn.card = card
            turns.append(turn)
        }
        return turns != before
    }

    /// The outcome's own fields (ORCH-319) on the turn that asked (its request, else the task's newest turn): a
    /// one-ask answer's "Couldn't confirm" and code lines; a multi-part task's footer; the offer of another
    /// AI service. Returns whether the turn changed.
    @discardableResult
    public mutating func applyOutcome(_ event: [String: Any]) -> Bool {
        guard let taskID = event["task_id"] as? String else { return false }
        let request = event["request_id"] as? String
        guard let index = turns.lastIndex(where: { request != nil && $0.requestID == request })
            ?? turns.lastIndex(where: { $0.backendTaskID == taskID }) else { return false }
        let before = turns[index]
        let repliesBefore = replies
        func words(_ key: String) -> String? { (event[key] as? String).flatMap { $0.isEmpty ? nil : $0 } }
        let note = words("note")
        let codeLines = (event["lines"] as? [String]).flatMap { $0.isEmpty ? nil : $0 }
        let offer = RuntimeSwitch(event["runtime_switch"])
        let fix = Fix(event["fix"])
        let answer = event["answer"] as? String ?? event["summary"] as? String
        // ORCH-688, APP-1113: another message's reply says this end: its words, lines and cards are that reply's
        let elsewhere = words("told_in") != nil && (event["keeps_words"] as? Bool) != true
        if elsewhere {
            if let answer, !answer.isEmpty { saidElsewhere[turns[index].id] = answer }
        } else if isLaterAnswer(at: index, answer), let answer {
            // APP-914: the task's end after the turn's answer (a reply while it ran) is said after it, with its own
            // lines and cards; the turn keeps its answer
            let artifacts = (event["artifacts"] as? [String] ?? []).filter { $0.hasPrefix("/") }.map { URL(fileURLWithPath: $0) }
            answerLater(id: turns[index].id, LaterAnswer(answer: answer, displayText: event["display_text"] as? String,
                status: event["status"] as? String ?? "failed", verified: event["verified"] as? Bool ?? false,
                artifacts: artifacts, note: note, codeLines: codeLines, cards: ResultCard.list(event["cards"]),
                runtimeSwitch: offer, fix: fix))
        } else {
            turns[index].note = note
            turns[index].codeLines = codeLines
            turns[index].runtimeSwitch = offer
            turns[index].fix = fix
            if let cards = ResultCard.list(event["cards"]) { turns[index].cards = keepingSettled(cards, turns[index].cards) }
            if let used = AnswerMemory.list(cards: event["cards"]) { turns[index].usedMemory = used }
        }
        if let card = TurnCard(event["card"], taskID: taskID) { place(card, at: index) }
        // APP-894: what each step ended as, from the outcome's record; the checklist collapses to its one line
        if let ended = StepChecklist(event["checklist"], taskID: taskID) {
            var checklist = turns[index].checklist?.taskID == taskID ? turns[index].checklist ?? ended : ended
            checklist.end(ended)
            turns[index].checklist = checklist
        }
        // ORCH-579: the reply to the owner's stop tells this task's end (`told_in`: that message's request)
        // (only while the turn awaits its answer: this runs again once the answer is filed)
        if words("told_in") != nil, Self.awaitingAnswer.contains(turns[index].status) {
            toldElsewhere.insert(turns[index].id)
        }
        return turns[index] != before || replies != repliesBefore
    }

    /// A reply's cards (step 8e: a remembered fact, a reminder or schedule just set).
    public mutating func showCards(id: UUID, _ value: Any?) {
        guard let cards = ResultCard.list(value), let index = turns.firstIndex(where: { $0.id == id }) else { return }
        turns[index].cards = keepingSettled(cards, turns[index].cards)
    }

    /// A note card the owner corrected or forgot here keeps saying so when the same cards arrive again.
    private func keepingSettled(_ cards: [ResultCard], _ shown: [ResultCard]?) -> [ResultCard] {
        cards.map { card in
            guard card.type == "note", let settled = shown?.first(where: {
                $0.type == "note" && $0.itemID == card.itemID && ["corrected", "forgotten"].contains($0.state ?? "")
            }) else { return card }
            return settled
        }
    }

    /// The owner corrected (`text`) or forgot (`forgotten`) a remembered item from its note card: every card of that
    /// item says so, in History too.
    public mutating func settleNote(itemID: String, text: String? = nil, forgotten: Bool = false, retracted: Bool = false) {
        for index in turns.indices {
            for list in [\ConversationTurn.cards, \ConversationTurn.receiptCards] {
                guard var cards = turns[index][keyPath: list] else { continue }
                var changed = false
                for i in cards.indices where cards[i].type == "note" && cards[i].itemID == itemID {
                    if let text { cards[i].text = text }
                    cards[i].state = forgotten ? "forgotten" : retracted ? "retracted" : "corrected"
                    changed = true
                }
                if changed { turns[index][keyPath: list] = cards }
            }
        }
    }

    /// A failed reply's offer of another AI service (ORCH-315).
    public mutating func offerRuntimeSwitch(id: UUID, _ offer: RuntimeSwitch?) {
        guard let offer, let index = turns.firstIndex(where: { $0.id == id }) else { return }
        turns[index].runtimeSwitch = offer
    }

    /// A reply's fix (APP-1165): set when the reply has one, never cleared by one without (the projector's `reply`).
    public mutating func offerFix(id: UUID, _ fix: Fix?) {
        guard let fix, let index = turns.firstIndex(where: { $0.id == id }) else { return }
        turns[index].fix = fix
    }

    /// The message was read together with another one (`merged`, ORCH-318): that message's reply answers it.
    public mutating func merge(id: UUID, into requestID: String) {
        guard let index = turns.firstIndex(where: { $0.id == id && $0.status == "working" && $0.backendTaskID == nil }) else { return }
        turns[index].mergedInto = requestID
        turns[index].status = "merged"
        turns[index].awaitingReply = false
        turns[index].streamingPlan = nil
        turns[index].liveLine = nil
    }

    /// Where each open question is shown in a card (APP-300: a question with its buttons inside its row): the
    /// newest turn whose card has a row it belongs to. A question no row claims stays at the end of the chat.
    public func rowPlacements(_ approvals: [DaemonApproval]) -> [String: RowPlace] {
        var placed: [String: RowPlace] = [:]
        let carded = turns.filter { $0.card != nil }.reversed()
        for approval in approvals {
            for turn in carded {
                if let row = turn.card?.rows.first(where: { $0.asks(approval) }) {
                    placed[approval.id] = RowPlace(turnID: turn.id, part: row.part)
                    break
                }
            }
        }
        return placed
    }

    /// Replaces the turn's one live line while it waits for its answer.
    public mutating func showProgress(id: UUID, text: String, startedAt: Date, planning: Bool = false) {
        guard !text.isEmpty, let index = turns.firstIndex(where: { $0.id == id && $0.status == "working" }) else { return }
        turns[index].liveLine = LiveProgress(text: text, startedAt: startedAt, planning: planning)
    }

    /// APP-1159 (owner 2026-12-01, "A and B"): what a running task does now, in code's words built from its tool calls
    /// (APP-718's line; `LiveProgress.taskWords`), as the turn's one live line under its plan, for every task no card row
    /// or checklist line shows (those show it in their own row). It changes as the calls happen, with no model call and
    /// no time; it replaces a connection line (the connection is back and the work goes on), which it also ends in a
    /// card's or checklist's turn; it goes at the answer (`finish`) and is never saved. The phones' library draws the
    /// same line (ferb-mobile live.rs `turn_view`). Returns whether the turn changed.
    @discardableResult
    public mutating func showTaskLine(taskID: String, text: String, startedAt: Date) -> Bool {
        guard !taskID.isEmpty, !text.isEmpty,
              let index = turns.lastIndex(where: { $0.backendTaskID == taskID }),
              ["working", "needs_user"].contains(turns[index].status) else { return false }
        let before = turns[index].liveLine
        if turns[index].card == nil, turns[index].checklist == nil {
            turns[index].liveLine = LiveProgress(text: RowDisplay.sentence(text), startedAt: startedAt, task: true)
        } else if before?.planning == false {
            turns[index].liveLine = nil
        }
        return turns[index].liveLine != before
    }

    /// The live line describes a stream that is still reporting; without one it would show a stale step.
    public mutating func clearLiveLine(id: UUID) {
        guard let index = turns.firstIndex(where: { $0.id == id }) else { return }
        turns[index].liveLine = nil
    }

    public mutating func append(id: UUID, delta: String) {
        guard let index = turns.firstIndex(where: { $0.id == id && $0.status == "working" && $0.backendTaskID == nil }) else { return }
        turns[index].answer += delta
        if !delta.isEmpty { endWaitingLine(at: index) }
    }

    public mutating func clearProvisionalReply(id: UUID) {
        guard let index = turns.firstIndex(where: { $0.id == id && ["working", "interrupted"].contains($0.status) }) else { return }
        turns[index].answer = ""
        turns[index].responseNotice = nil
        turns[index].status = "working"
        turns[index].statusInferred = nil
    }

    public mutating func abortReply(id: UUID, reason: String) {
        guard let index = turns.firstIndex(where: { $0.id == id && $0.status == "working" && $0.backendTaskID == nil }) else { return }
        turns[index].answer = ""
        turns[index].responseNotice = reason.isEmpty ? "The draft was interrupted. Waiting for FERB’s final response." : reason
        turns[index].status = "interrupted"
        turns[index].statusInferred = true
        turns[index].liveLine = nil
    }

    public mutating func interruptRestoredDrafts() {
        // a message another device sent waits on the engine, not on this app (ENG-10)
        for id in turns.filter({ $0.status == "working" && $0.backendTaskID == nil && $0.sentElsewhere != true }).map(\.id) {
            abortReply(id: id, reason: "FERB closed before this draft was confirmed.")
        }
    }

    /// Records a turn's answer and removes its live line. A turn's first answer that arrives after later entries
    /// is shown at the bottom as a reply quoting the question (L6); the turn itself then reads "answered below".
    /// The final answer to a question FERB asked (`needs_user`) is placed the same way, and the question stays where
    /// it was shown. `inferred`: the notch inferred `status` itself, with no answer from FERB (`statusInferred`).
    public mutating func finish(id: UUID, answer: String, status: String, artifacts: [URL], displayText: String? = nil,
                                verified: Bool = false, inferred: Bool = false, at date: Date = Date()) {
        guard let index = turns.firstIndex(where: { $0.id == id }) else { return }
        var answer = answer, artifacts = artifacts, displayText = displayText, verified = verified
        if !answer.isEmpty, saidElsewhere[id] == answer {
            // ORCH-688, APP-1113: the end another message's reply says: here only its state, and nothing after an
            // answer the turn already shows
            if isLaterAnswer(at: index, answer) { return }
            answer = ""
            artifacts = []
            displayText = nil
            verified = false
        }
        // APP-914: other words after the turn's answer are a later answer, said after it; the turn keeps its own
        if !inferred, isLaterAnswer(at: index, answer) {
            answerLater(id: id, LaterAnswer(answer: answer, displayText: displayText, status: status, verified: verified,
                                            artifacts: artifacts), wordsOnly: true, at: date)
            return
        }
        let before = turns[index].status
        let firstAnswer = Self.awaitingAnswer.contains(before) && !Self.awaitingAnswer.contains(status)
        let afterQuestion = before == "needs_user" && status != "needs_user" && !Self.awaitingAnswer.contains(status)
        if afterQuestion { turns[index].question = turns[index].visibleAnswer }
        turns[index].answer = answer
        turns[index].displayText = displayText
        turns[index].status = status
        turns[index].artifacts = artifacts
        turns[index].responseNotice = nil
        turns[index].verified = verified
        turns[index].statusInferred = inferred ? true : nil
        turns[index].liveLine = nil
        // The final answer replaces the turn's streamed draft whichever channel it streamed on: a steer's reply
        // streams as a plan line (plan_delta, plan_end) and ends as `reply`, with no plan event to clear it (APP-714)
        turns[index].streamingPlan = nil
        // A card fills in place (ORCH-319): its rows and footer are the answer, never a reply further down.
        // A task's end the reply to the owner's stop tells (ORCH-579) is filed here, never posted again below.
        guard toldElsewhere.remove(id) == nil else { return }
        guard firstAnswer || afterQuestion, turns[index].card == nil, let newest = turns.last else { return }
        if firstAnswer && !repliesBelow(id).isEmpty { return }
        // Its words so far are shown on the turn, or in the reply below it that showed the question.
        let shownAt = repliesBelow(id).last?.id ?? id
        guard shownAt != lastEntryID else { return }   // nothing is shown below it: answered in place
        replies.append(ConversationReply(id: UUID(), turnID: id, createdAt: date, afterTurnID: newest.id,
                                         part: status == "needs_user" ? .question : .answer))
    }

    /// Statuses of a turn that has no answer yet.
    private static let awaitingAnswer: Set<String> = ["working", "interrupted"]
}

/// RQ-G25: a memory FERB had in hand for an answer (e1 §8: the result's `used_memory` card, its `items`: `id`, `words`,
/// `origin`), and what he did with it here.
public struct AnswerMemory: Codable, Equatable {
    public let id: String
    public var words: String
    /// `owner_stated` (his own words: "Because you said"), else `inferred`, `observed`, `third_party`.
    public var origin: String?
    /// nil while it stands; "corrected" after Change and Save, "forgotten" after Forget.
    public var state: String?

    public init(id: String, words: String, origin: String? = "owner_stated", state: String? = nil) {
        self.id = id; self.words = words; self.origin = origin; self.state = state
    }

    public init?(_ value: Any) {
        guard let used = value as? [String: Any], let id = used["id"] as? String, !id.isEmpty,
              let words = (used["words"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !words.isEmpty
        else { return nil }
        self.init(id: id, words: words, origin: used["origin"] as? String)
    }

    /// His own words, said back as "Because you said"; anything else isn't said to be his.
    public var saidByOwner: Bool { origin == "owner_stated" }

    /// The result's `used_memory` card's items, from its raw cards; nil when it has none.
    public static func list(cards value: Any?) -> [AnswerMemory]? {
        let card = (value as? [Any] ?? []).compactMap { $0 as? [String: Any] }.first { $0["type"] as? String == "used_memory" }
        let used = (card?["items"] as? [Any] ?? []).compactMap(AnswerMemory.init)
        return used.isEmpty ? nil : used
    }
}

extension ConversationArchive {
    /// RQ-G13: his change to a running request (`task.steered`): its words land in that request's slip, and the message
    /// that carried them is drawn there instead of on its own. False when no request of this chat is the task.
    @discardableResult
    public mutating func steer(taskID: String, requestID: String?, said: String?) -> Bool {
        guard let lead = turns.lastIndex(where: { $0.backendTaskID == taskID }) else { return false }
        var words = said?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let requestID, let index = turns.firstIndex(where: { $0.requestID == requestID }), index != lead {
            turns[index].steeredInto = taskID
            if words?.isEmpty ?? true { words = turns[index].request }
        }
        guard let words, !words.isEmpty else { return false }
        if !(turns[lead].steers ?? []).contains(words) { turns[lead].steers = (turns[lead].steers ?? []) + [words] }
        return true
    }

    /// RQ-G25: a memory changed or forgotten from under an answer, on every answer that used it.
    public mutating func settleMemoryUse(itemID: String, words: String? = nil, forgotten: Bool = false) {
        for index in turns.indices {
            guard var used = turns[index].usedMemory, used.contains(where: { $0.id == itemID }) else { continue }
            for i in used.indices where used[i].id == itemID {
                if let words { used[i].words = words }
                used[i].state = forgotten ? "forgotten" : "corrected"
            }
            turns[index].usedMemory = used
        }
    }
}
