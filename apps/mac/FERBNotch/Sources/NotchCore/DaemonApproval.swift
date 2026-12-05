import Foundation

public struct DaemonApproval: Identifiable, Equatable {
    public let id: String
    public let taskID: String?
    public let kind: String
    public let reason: String
    /// FERB's own question in one line, written by the daemon's code (P27): the card's one question, carrying the facts
    /// that decide it (GATE-225: no Details; the full line with the step stays in the daemon's record).
    public let summary: String?
    /// The task's reason, shown smaller under the question (owner 2026-10-27: "just ask simply what you want with a small
    /// reason below").
    public let why: String?
    /// FERB's own question's why line (GATE-513): plain words under the question, from the daemon's code.
    public let detail: String?
    /// T-1346 (owner 2026-11-27: "the ferb treats line should go in an onhover icon"): code's line on why FERB counts a
    /// value as yours, apart from `detail`; the card keeps it behind a small info icon by the question. Nil when the
    /// question has none, or from a daemon from before (its detail then still carries it).
    public let basis: String?
    /// The exact thing the owner approves (GATE-513): a command, an address, a value, a path, an amount; the card shows
    /// it in its own code box, word for word.
    public let exact: String?
    /// A task's (model-written) question: the card draws a small "from the task" tag (D33, GATE-225). Structural,
    /// from the daemon's flag, never read from the text.
    public let fromTask: Bool
    /// The one question the card shows (item 10, 2026-11-05: "it shoudlbe just its question directly").
    public var visibleReason: String { summary.flatMap { $0.isEmpty ? nil : $0 } ?? reason }
    /// FERB's own code-written question (it has a summary, or it is a confirmation FERB's code raised): shown verbatim,
    /// never as Markdown, so a command's backticks, asterisks, brackets and backslashes read as typed (D31).
    public var plainText: Bool { !(summary ?? "").isEmpty || capability == "ferb.confirm" }
    public let capability: String?
    public let options: [String]
    /// GATE-566: each option's button words from the daemon (an action word such as "Send" for Yes); an empty or missing
    /// one shows the option itself. The answer sent is still the option's number.
    public let labels: [String]
    /// GATE-566: a line under the buttons (what the 30-minute answer covers).
    public let note: String?
    /// GATE-566: a hidden input's field placeholder, decline and send words from the daemon.
    public let fieldLabel: String?
    public let declineLabel: String?
    public let sendLabel: String?
    /// The card's header, by the question's structure (GATE-566), from the daemon; nil keeps the app's own.
    public let title: String?
    public let evidence: [String]
    /// The task id the question was asked for, before the notch filed it under its root task (`task_id` is the root):
    /// a step's task id, or a task under it, ties a confirmation to that step's row in a card (ORCH-319).
    public let sourceTaskID: String?
    /// The part of a multi-part request FERB's own question is about (ORCH-319).
    public let part: String?
    /// The offer of another AI service (`runtime.switch`, ORCH-315): answered only with its buttons.
    public let runtimeSwitch: RuntimeSwitch?
    /// The words on option `index`'s button: the daemon's label for it, else the option itself (GATE-566).
    public func optionLabel(_ index: Int) -> String {
        let label = labels.indices.contains(index) ? labels[index].trimmingCharacters(in: .whitespaces) : ""
        return label.isEmpty ? options[index] : label
    }
    public var isSecret: Bool { ["owner_login_code", "owner_admin_password", "owner_secret"].contains(kind) }
    /// FERB's own question about whether the task goes on (a check-in, "Resume?", a closed tab, a runtime offer):
    /// answered only with its buttons; the daemon refuses typed words (ORCH-536). The daemon's flag, never the text.
    public let optionsOnly: Bool
    /// A safety check that belongs to a task (a confirmation, a retry, a conversation's scope): besides its buttons, the
    /// owner's words for that task go as a correction through `chat.correct`, never as a Yes (GATE-510).
    public let corrects: Bool
    /// GATE-579, APP-828: a payment question whose page FERB captured when it asked: the card fetches that one-time
    /// picture by the question's id (`questions.picture`), kept in memory only while the question is open.
    public let hasPicture: Bool
    /// ORCH-832: the id of the picture `questions.picture` answers (the first of `pictures`, else the payment page's
    /// `pic-<question>`), for Keep; and whether it is kept already (else one-time, shown while the question is open).
    public let pictureID: String?
    public let pictureKept: Bool
    /// GATE-579: the line the card shows in the picture's place when the page couldn't be captured.
    public let pictureProblem: String?
    /// re.ask.*: the words each answer becomes while it goes ("Holding", "Paying"), one per option; "" or missing keeps
    /// the button's own words with its spinner (contract requests/questions.md, QU-G1).
    public let progressLabels: [String]
    /// A task's typed question's hint: what a good answer looks like (QU-G7).
    public let hint: String?
    /// What the question is about, from the gateway's rule (contract e2 §3.1): the keys read it with `hard`.
    public let topic: String?
    /// The daemon says the Yes is hard to undo (e2 §3.1); nil from an older daemon.
    public let hard: Bool?
    /// The answer that destroys (deleting for good, QU-G10): drawn red.
    public let destructiveIndex: Int?
    /// The exact thing drawn as itself (re.ask.exact; QU-G11..QU-G14, QU-G16): a receipt, a letter, files, a command.
    public let thing: ExactThing?
    /// A login code's digits, when the page says (QU-G18): its boxes. Never its value.
    public let codeLength: Int?
    /// The screen question may be answered "Yes, until I'm back at my Mac" (re.ask.screen, e2 §3.6).
    public let untilBack: Bool
    /// The page's own words refusing the code he gave the last time (QU-G21; e2 §3.5 `again.refused`). Never the code.
    public let refused: String?
    /// The field the page asked for again (e2 §3.3 `again.what`: "password", "login code", "card detail" or "secret").
    public let againWhat: String?

    /// QU-G21: what the band says when the page asked again: its own new words, else that it asked for the field again.
    public var askedAgainLine: String? {
        if let refused { return refused }
        return againWhat.map { "The page asked for your \($0) again." }
    }

    /// What a waiting slip says it waits for (re.ask.*, e2 §3.10): the asking AI's reason, else the question's summary.
    public var slipLine: String? { why ?? summary.flatMap { $0.isEmpty ? nil : $0 } }

    /// The words option `index` becomes while it goes, or nil.
    public func progressLabel(_ index: Int) -> String? {
        guard progressLabels.indices.contains(index) else { return nil }
        let words = progressLabels[index].trimmingCharacters(in: .whitespaces)
        return words.isEmpty ? nil : words
    }

    /// The card's text box (APP-726): none, an answer (a secret, a question without choices, a task's question with
    /// choices, in a row too), or the owner's words for the task beside a safety check's buttons.
    public enum AnswerBox: Equatable { case none, answer, correction }
    public var answerBox: AnswerBox {
        if isSecret || options.isEmpty { return .answer }
        if optionsOnly || runtimeSwitch != nil { return .none }
        if corrects { return .correction }
        return fromTask ? .answer : .none
    }
    public init?(_ value: [String: Any]) {
        guard let id = value["approval_id"] as? String, !id.isEmpty else { return nil }
        self.id = id
        taskID = value["task_id"] as? String
        kind = value["kind"] as? String ?? "owner_question"
        reason = value["reason"] as? String ?? "FERB needs your answer."
        capability = value["capability"] as? String
        summary = value["summary"] as? String
        fromTask = value["from_task"] as? Bool ?? false
        why = (value["why"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        detail = (value["detail"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        basis = (value["basis"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        exact = (value["exact"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        options = value["options"] as? [String] ?? []
        labels = value["labels"] as? [String] ?? []
        note = (value["note"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        fieldLabel = (value["field_label"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        declineLabel = (value["decline_label"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        sendLabel = (value["send_label"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        title = (value["title"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        evidence = value["evidence"] as? [String] ?? []
        sourceTaskID = value["source_task_id"] as? String ?? taskID
        part = (value["part"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        runtimeSwitch = RuntimeSwitch(value["runtime_switch"])
        optionsOnly = value["options_only"] as? Bool ?? false
        corrects = value["corrects"] as? Bool ?? false
        // e2 §1.1: a question's pictures; the first is what `questions.picture` answers
        hasPicture = value["picture"] as? Bool ?? false || !((value["pictures"] as? [Any]) ?? []).isEmpty
        let first = (value["pictures"] as? [Any])?.first as? [String: Any]
        let approvalID = value["approval_id"] as? String ?? ""
        pictureID = (first?["id"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? (hasPicture && !approvalID.isEmpty ? "pic-\(approvalID)" : nil)
        pictureKept = first?["kept"] as? Bool ?? false
        pictureProblem = (value["picture_problem"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        progressLabels = value["progress_labels"] as? [String] ?? []
        hint = (value["hint"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        topic = (value["topic"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        hard = value["hard"] as? Bool
        destructiveIndex = (value["destructive"] as? NSNumber)?.intValue
        thing = ExactThing(value["thing"])
        codeLength = (value["code_length"] as? NSNumber).map(\.intValue).flatMap { (1...12).contains($0) ? $0 : nil }
        untilBack = value["until_back"] as? Bool ?? false
        let again = value["again"] as? [String: Any]
        refused = (again?["refused"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        againWhat = (again?["what"] as? String).flatMap { $0.isEmpty ? nil : $0 }
    }
}

/// The exact thing a hard-to-undo question approves, drawn as what it is (re.ask.exact, the lab's ExactPayment,
/// ExactEmail, ExactDelete, ExactCommand). Fields as the daemon sends them; a card is named, never its digits (ORCH-321).
public enum ExactThing: Equatable {
    case payment(amount: String, was: String?, payee: String, site: String, card: String?, purpose: String?)
    case email(toName: String?, toAddress: String, from: String?, subject: String?, preview: String?, moreLines: Int?,
               attachments: Int?)
    case delete(count: Int, size: String?, folder: [String], names: [String], more: Int?, kinds: [String],
                untouched: String?, list: [String])
    case command(command: String, app: String?, folder: String?, user: String?)

    /// Built from contract e2 §3.2's `thing`. A letter only when the send carries its subject or first lines (else
    /// the question's code box, as before); the folder line, first names, kinds and untouched line of a deletion are
    /// read from its paths.
    public init?(_ wire: Any?) {
        guard let v = wire as? [String: Any], let kind = v["kind"] as? String else { return nil }
        func s(_ k: String) -> String? { (v[k] as? String).flatMap { $0.isEmpty ? nil : $0 } }
        func n(_ k: String) -> Int? { (v[k] as? NSNumber)?.intValue }
        func list(_ k: String) -> [String] { (v[k] as? [String] ?? []).filter { !$0.isEmpty } }
        switch kind {
        case "payment":
            guard let amount = s("amount") else { return nil }
            self = .payment(amount: amount, was: s("was"), payee: s("payee") ?? s("site") ?? "", site: s("site") ?? "",
                            card: s("card"), purpose: s("purpose"))
        case "send":
            // e2 §3.3: `to` is one string (as the card says it); a list from an older engine is read too
            let to = s("to").map { [$0] } ?? list("to")
            guard s("verb") != "call", !to.isEmpty, s("subject") != nil || s("preview") != nil else { return nil }
            let (name, address) = to.count == 1 ? Self.recipient(to[0]) : (nil, to.joined(separator: ", "))
            self = .email(toName: name, toAddress: address, from: s("from"), subject: s("subject"), preview: s("preview"),
                          moreLines: n("more_lines"), attachments: n("attachments"))
        case "delete":
            guard let count = n("count") else { return nil }
            let paths = list("paths")
            let parents = Set(paths.map { ($0 as NSString).deletingLastPathComponent })
            let folder = parents.count == 1 ? Self.shownFolder(parents.first ?? "") : []
            let names = paths.prefix(3).map { ($0 as NSString).lastPathComponent }
            var kinds: [String] = []
            for path in paths {
                let ext = (path as NSString).pathExtension.uppercased()
                if !ext.isEmpty, !kinds.contains(ext) { kinds.append(ext) }
                if kinds.count == 3 { break }
            }
            self = .delete(count: count, size: s("size"), folder: folder, names: names,
                           more: count > names.count ? count - names.count : nil, kinds: kinds,
                           untouched: folder.first.map { "Nothing else in \($0) is touched." },
                           list: paths.map(Self.shownPath))
        case "command":
            guard let command = s("command") else { return nil }
            let folder = v["home"] as? Bool == true ? "your home folder"
                : s("folder").map { ($0 as NSString).lastPathComponent }
            let user = s("as").map { $0 == "administrator" ? "an administrator" : $0 }
            self = .command(command: command, app: s("app"), folder: folder, user: user)
        default:
            return nil
        }
    }

    /// "Sam Okafor <sam@studio.example>" as its name and address; a bare address has no name.
    static func recipient(_ text: String) -> (String?, String) {
        guard let open = text.lastIndex(of: "<"), text.hasSuffix(">") else { return (nil, text) }
        let name = text[..<open].trimmingCharacters(in: .whitespaces)
        let address = String(text[text.index(after: open)..<text.index(before: text.endIndex)])
        return (name.isEmpty ? nil : name, address)
    }

    /// A folder as the owner names it: inside his home, the folders under it ("Downloads › Old installers").
    static func shownFolder(_ path: String) -> [String] {
        let parts = (path as NSString).pathComponents.filter { $0 != "/" }
        if parts.count >= 2, parts[0] == "Users" { return Array(parts.dropFirst(2)) }
        return parts
    }

    /// A path in the list: "~/…" inside a home folder.
    static func shownPath(_ path: String) -> String {
        let parts = (path as NSString).pathComponents.filter { $0 != "/" }
        guard parts.count > 2, parts[0] == "Users" else { return path }
        return "~/" + parts.dropFirst(2).joined(separator: "/")
    }
}
