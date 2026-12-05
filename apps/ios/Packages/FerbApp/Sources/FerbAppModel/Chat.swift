import FerbDesign
import FerbMobile
import Foundation

// The chat as the phone draws it: the core's transcript (the Mac's own fold, transcripts.json's shape) turned into
// rows FerbDesign's pieces draw (Android: model/Chat.kt). Pure: every scenario of the engine's fixtures goes through
// it in the tests, through the real library.

/// A task's parts in one white card; `live` while a part runs or asks (Watch live and Stop show then).
public struct ChatTask: Equatable, Sendable {
    public let key: String
    public let taskId: String?
    public let headline: String
    public let done: Int
    public let total: Int
    public let parts: [PlanPart]
    /// FERB.app's running status line ("1 of 4 done · 2 running"), and once ended its footer and code's lines (kb PHN-726).
    public var status: String? = nil
    public var footer: String? = nil
    public var footerLines: [String] = []
    /// Each part's own live picture, by its step task id while its step works (FERB.app's RowPreview.watch); nil: none.
    public var watch: [String?] = []
    /// Per part, per step under it (`PlanPart.sub`): that step's task id while it runs and shows its own picture
    /// (FERB.app's feederLines: once per step, under the first part that waits on it); nil: none.
    public var subWatch: [[String?]] = []
    /// The card's colour as a whole (FERB.app's surfaceTint).
    public var tint: CardTint = .none

    public init(key: String, taskId: String?, headline: String, done: Int, total: Int, parts: [PlanPart],
                status: String? = nil, footer: String? = nil, footerLines: [String] = [], watch: [String?] = [],
                subWatch: [[String?]] = [], tint: CardTint = .none) {
        self.watch = watch
        self.subWatch = subWatch
        self.tint = tint
        self.status = status
        self.footer = footer
        self.footerLines = footerLines
        self.key = key
        self.taskId = taskId
        self.headline = headline
        self.done = done
        self.total = total
        self.parts = parts
    }

    public var live: Bool { parts.contains { $0.kind == .running || $0.kind == .asking } }
}

/// One line of a result card or a file. A file a finished task made carries its `taskId` and `index` (its place
/// among the outcome's sorted files): a tap fetches it from the Mac by those (kb PHN-535).
public struct CardLine: Equatable, Sendable {
    public let title: String
    public let detail: String?
    public var file: Bool = false
    public var taskId: String? = nil
    public var index: Int? = nil

    public init(title: String, detail: String?, file: Bool = false, taskId: String? = nil, index: Int? = nil) {
        self.title = title
        self.detail = detail
        self.file = file
        self.taskId = taskId
        self.index = index
    }
}

/// One row of the chat, top to bottom. `key` is stable across reads (an entry id and a part).
public enum ChatRow: Equatable, Identifiable {
    /// The owner's words (from this phone, the Mac or another device: drawn alike, as the Mac does, APP-916). `files`:
    /// their whole paths on the Mac, what the Mac is asked about them (APP-1189); drawn by their names.
    /// `given`: the pastes and addresses in `text` (e3 §10d), drawn as tiles with their words taken out.
    case owner(key: String, text: String, files: [String], note: String?, kept: KeptMark? = nil, given: [GivenPart] = [])
    /// FERB's words in a black bubble.
    case ferb(key: String, text: String)
    /// A short line on the sky: a notice, the Mac's note under a message, a live activity line (`live`: the turn's live
    /// line, one line of its words with no time, kb APP-1156).
    case line(key: String, text: String, quotes: [String], live: Bool = false)
    /// FERB.app's status words, notices and the draft line under a reply: smaller than the words and grey,
    /// "Delivered, with parts not done" amber (kb PHN-773).
    case small(key: String, text: String, amber: Bool)
    case task(ChatTask)
    /// Typed result cards and the files a task made.
    case cards(key: String, cards: [CardLine])
    /// FERB is writing: the typing dots, with the fixed "FERB is thinking…" beside them (kb PHN-628); no words under them
    /// (kb APP-1156).
    case typing(key: String)
    /// An open question, drawn where the chat reaches it; tapping opens its sheet. `title` and `reason` are the words
    /// FERB.app's inline question leads with (kb PHN-729).
    case asking(key: String, approvalId: String, title: String?, reason: String?, hidden: Bool)
    /// FERB's Markdown as FERB.app draws it (kb PHN-721): its blocks, its words for Copy, quieter lines under it, its fold.
    case rich(key: String, blocks: [FerbDesign.RichBlock], copy: String, tail: [String], fold: Fold)
    /// A turn's answer as FERB.app draws it (kb PHN-723, PHN-724).
    case answer(key: String, ui: AnswerUi)
    /// FERB's own message in its bubble with its boxes, quotes, facts and pages (NoticeView).
    case notice(key: String, text: String, quotes: [Quote], ui: NoticeUi)
    /// Result cards by kind (a first reply's receipts).
    case results(key: String, cards: [ResultShown], undo: [UndoTarget?] = [])
    /// A message in the outbox (PHN-401): waiting, sending or failed, cancellable.
    case outbox(key: String, item: OutboxItem)
    /// The top of the chat: older messages can be fetched, or wait for a better path.
    case older(key: String, state: OlderState)
    /// A day's start in the one continuous chat (kb PHN-627): "Today", "Yesterday", or the date; `day` in epoch days.
    case day(key: String, day: Int)
    /// A message he sent with files, held on the phone until its files are on the Mac (kb PHN-691).
    case withFiles(key: String, item: Sending)
    /// At the top of today's chat for VoiceOver: the way to earlier days, as the home page has it (kb PHN-698).
    case earlierLink(key: String)
    /// The memory import's live card at the end of today's chat while one runs (kb MEM-456): live state from the Mac's
    /// status, never an entry of the chat; its notice takes its place when it ends.
    case importProgress(key: String, card: ImportCard)
    /// A request as one slip (the owner's redesign, kb APP-1161): FERB's rows for one turn of his that became a task,
    /// gathered by `Requests.group` under his words. Drawn only: `ChatModel.rows` never makes one.
    case slip(key: String, slip: SlipRow)

    public var key: String {
        switch self {
        case .owner(let k, _, _, _, _, _), .ferb(let k, _), .line(let k, _, _, _), .small(let k, _, _), .cards(let k, _), .typing(let k),
             .asking(let k, _, _, _, _), .outbox(let k, _), .older(let k, _), .day(let k, _), .withFiles(let k, _), .earlierLink(let k),
             .rich(let k, _, _, _, _), .answer(let k, _), .notice(let k, _, _, _), .results(let k, _, _), .importProgress(let k, _),
             .slip(let k, _):
            return k
        case .task(let t):
            return t.key
        }
    }

    public var id: String { key }
}

/// Reply to a message (kb APP-1146, APP-1147; FERB.app's ReplyQuote.swift): what a row's bubble offers as a quote when
/// he replies to it (nil: no reply, a bubble with no words or no engine entry), and what his
/// message quotes (drawn above his words). Both come from the phone library's fold.
public struct RowReply: Equatable, Sendable {
    public var quote: ReplyQuote?
    public var quoting: ReplyQuote?
    public init(quote: ReplyQuote? = nil, quoting: ReplyQuote? = nil) { self.quote = quote; self.quoting = quoting }
}

public enum ChatModel {
    /// Each row's reply (kb APP-1146), by the row's key as `rows` makes it: his message (`entry`) offers its own quote
    /// and shows what it quotes; FERB's first reply (`entry:first`), the answer drawn at a turn (`entry:answer`, with a
    /// card `entry:card:answer`), a later answer (`entry:answer`) and a notice or reminder (`entry`) offer theirs. Only
    /// rows with something are in it.
    public static func replies(_ view: TranscriptView?) -> [String: RowReply] {
        var out: [String: RowReply] = [:]
        func put(_ key: String, quote: ReplyQuote?, quoting: ReplyQuote? = nil) {
            if quote != nil || quoting != nil { out[key] = RowReply(quote: quote, quoting: quoting) }
        }
        for item in view?.items ?? [] {
            switch item {
            case .turn(let t):
                put(t.entry, quote: t.messageQuote, quoting: t.replyTo)
                put("\(t.entry):first", quote: t.firstReplyQuote)
                put("\(t.entry):answer", quote: t.answerQuote)
                put("\(t.entry):card:answer", quote: t.answerQuote)
            case .reply(let r):
                put("\(r.entry):answer", quote: r.quote)
            case .notice(let n), .reminder(let n):
                put(n.entry, quote: n.quote)
            }
        }
        return out
    }

    /// The key of the row among `rows` whose bubble is the engine entry `entryId` (where a tap on a quote of it goes),
    /// or nil when none of them shows it.
    public static func quotedRow(_ rows: [ChatRow], _ replies: [String: RowReply], entryId: String) -> String? {
        rows.first { replies[$0.key]?.quote?.entryId == entryId }?.key
    }

    /// When `item`'s entry was made (the library's `at`: seconds since 2001-01-01, Foundation's reference date).
    public static func date(_ item: Item) -> Date {
        switch item {
        case .turn(let t): Date(timeIntervalSinceReferenceDate: t.at)
        case .reply(let r): Date(timeIntervalSinceReferenceDate: r.at)
        case .notice(let n), .reminder(let n): Date(timeIntervalSinceReferenceDate: n.at)
        }
    }

    /// The calendar day of `date` in `calendar`'s zone, as epoch days (Android's LocalDate.toEpochDay()).
    public static func day(_ date: Date, _ calendar: Calendar) -> Int {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let start = utc.date(from: DateComponents(year: c.year, month: c.month, day: c.day))!
        return Int((start.timeIntervalSince1970 / 86_400).rounded(.down))
    }

    private static func entry(_ item: Item) -> String {
        switch item {
        case .turn(let t): t.entry
        case .reply(let r): r.entry
        case .notice(let n), .reminder(let n): n.entry
        }
    }

    /// Each entry's day (epoch days), for `withDays`.
    public static func days(_ view: TranscriptView?, _ calendar: Calendar) -> [String: Int] {
        var out: [String: Int] = [:]
        for item in view?.items ?? [] { out[entry(item)] = day(date(item), calendar) }
        return out
    }

    /// Something was said today (kb PHN-626): an entry of today, or a message of his still in the outbox. False for an
    /// empty chat: then the chat tab shows the home screen (a first-time user, or a new day with nothing said yet).
    /// What counts as "today" for the chat (kb PHN-697; Android's ChatModel.chatDay): the phone's local calendar day
    /// of `date`. The one place this rule lives (the owner will decide what midnight does mid-conversation); the model
    /// holds its answer and moves it only at a natural moment (the app opened or unlocked or back in front, the Chat
    /// tab chosen), never under him.
    public static func chatDay(_ date: Date, _ calendar: Calendar) -> Int { day(date, calendar) }

    /// The chat's two places (kb PHN-696): today's rows, and the earlier days'.
    public struct Places: Equatable {
        public let today: [ChatRow]
        public let earlier: [ChatRow]
    }

    /// Splits `rows` (as `withDays` made them) at `day` (kb PHN-696, FERB.app's day separation): today has the rows of
    /// that day and after, his outbox and messages with files, and the open questions of earlier days at its end (FERB.app
    /// shows questions only in today's chat), with no day starts; earlier has every row before it with their day starts
    /// and the "earlier messages" row at its top, and no questions. Rows with no day (no times known) are today's.
    public static func split(_ rows: [ChatRow], day: Int) -> Places {
        var today: [ChatRow] = []
        var earlier: [ChatRow] = []
        var asked: [ChatRow] = []
        var current: Int?
        for r in rows {
            switch r {
            case .day(_, let d):
                current = d
                if d < day { earlier.append(r) }
            case .older: earlier.append(r)
            case .outbox, .withFiles: today.append(r)
            case .asking: if let c = current, c < day { asked.append(r) } else { today.append(r) }
            default: if let c = current, c < day { earlier.append(r) } else { today.append(r) }
            }
        }
        return Places(today: today + asked, earlier: earlier)
    }

    /// The memory import card's one key: it stays while the import runs, so its bar moves in place (kb MEM-456).
    public static let importKey = "memory-import"

    /// What the chat draws (kb PHN-696): the earlier days as they are; or today's rows, then the questions the chat
    /// doesn't hold yet (`loose`, kb PHN-770), then the memory import's card while the Mac's status has one (kb MEM-456;
    /// FERB.app's ConversationTranscript rows, Android's Chat()). The card is never in the earlier days. The way to
    /// earlier days is a pull and hold at today's top (the owner, 2026-12-04); with `link` (VoiceOver, which can't feel
    /// for it) it is a row at their top.
    public static func shown(_ places: Places, earlier: Bool, loose: [ChatRow], importing: ImportCard?, link: Bool = false) -> [ChatRow] {
        if earlier { return places.earlier }
        let card: [ChatRow] = importing.map { [.importProgress(key: importKey, card: $0)] } ?? []
        let today = places.today + loose + card
        return link && hasEarlier(places) ? [.earlierLink(key: "earlier-link")] + today : today
    }

    /// Today's chat has earlier days to open: something said today, and something said before it (kb PHN-698).
    public static func hasEarlier(_ places: Places) -> Bool {
        !places.today.isEmpty && places.earlier.contains { if case .day = $0 { return false } else { return true } }
    }

    /// Something was said on `day` or after (kb PHN-696): one of its rows, or a message of his still in the outbox.
    /// Rows with no day (no times known) count as said.
    public static func said(_ rows: [ChatRow], _ days: [String: Int], from day: Int) -> Bool {
        rows.contains { r in
            switch r {
            case .older, .day, .earlierLink, .asking: return false
            case .outbox, .withFiles: return true
            default: return (days[String(r.key.split(separator: ":", maxSplits: 1).first ?? "")] ?? day) >= day
            }
        }
    }

    public static func saidToday(_ view: TranscriptView?, today: Int, _ calendar: Calendar) -> Bool {
        guard let view else { return false }
        return !view.outbox.isEmpty || view.items.contains { day(date($0), calendar) >= today }
    }

    /// `rows` with a day's start before the first row of each day (kb PHN-627); the outbox is today; a question shares
    /// the day of what is above it.
    public static func withDays(_ rows: [ChatRow], _ days: [String: Int], today: Int) -> [ChatRow] {
        guard !days.isEmpty, !rows.isEmpty else { return rows }
        var out: [ChatRow] = []
        var current: Int?
        for r in rows {
            let d: Int?
            switch r {
            case .older: d = nil
            case .outbox, .withFiles: d = today
            case .asking: d = current
            default: d = days[String(r.key.split(separator: ":", maxSplits: 1).first ?? "")]
            }
            if let d, d != current {
                out.append(.day(key: "day:\(d)", day: d))
                current = d
            }
            out.append(r)
        }
        return out
    }

    /// The day row `index` of `rows` (as `withDays` made them) belongs to (kb PHN-663): the day of the nearest day's
    /// start at or above it, or below it for a row before the first (the "earlier messages" row). Nil without days.
    public static func dayAt(_ rows: [ChatRow], _ index: Int) -> Int? {
        guard rows.indices.contains(index) else { return nil }
        for i in stride(from: index, through: 0, by: -1) { if case .day(_, let d) = rows[i] { return d } }
        for i in (index + 1)..<rows.count { if case .day(_, let d) = rows[i] { return d } }
        return nil
    }

    /// Lays out every answer, notice and Markdown bubble of `view` through the phone library and keeps them (Present),
    /// so `rows` on the main actor finds them all. Off the main actor: the library is called here.
    public static func prepare(_ view: TranscriptView) { _ = rows(view) }

    /// The rows of `view` with the outbox at the end. FERB's words come laid out by the phone library, kept per entry.
    public static func rows(_ view: TranscriptView?) -> [ChatRow] {
        guard let view else { return [] }
        var out: [ChatRow] = []
        switch view.older {
        case .available, .needsBetterPath: out.append(.older(key: "older", state: view.older))
        default: break
        }
        var live: [String: LiveView] = [:]
        for l in view.live { live[l.entry] = l }
        var turnList: [TurnItem] = []
        for item in view.items { if case .turn(let t) = item { turnList.append(t) } }
        var turns: [String: TurnItem] = [:]
        for t in turnList { turns[t.entry] = t }
        let open = view.questions.filter(\.open)
        var placed = Set<String>()
        var questionBelow = Set<String>()
        for item in view.items { if case .reply(let r) = item, r.part == "question" { questionBelow.insert(r.answers) } }
        func ask(_ q: QuestionItem) {
            guard let id = q.approvalId, placed.insert(id).inserted else { return }
            let p = Questions.parse(q)
            // FERB.app's card (kb PHN-739): its one question, with its header ("Check before FERB goes on") under it
            if let s = p.shown {
                out.append(.asking(key: "q:\(id)", approvalId: id, title: s.question, reason: s.header.isEmpty ? nil : s.header, hidden: p.hidden))
            } else {
                out.append(.asking(key: "q:\(id)", approvalId: id, title: p.title, reason: p.reason.isBlank ? nil : p.reason, hidden: p.hidden))
            }
        }
        for item in view.items {
            switch item {
            case .turn(let t):
                var merged: String?
                if let lead = t.mergedInto {
                    let at = turnList.firstIndex { $0.requestId == lead }
                    let mine = turnList.firstIndex { $0.entry == t.entry } ?? 0
                    merged = at.map { "Read together with your message " + ($0 < mine ? "above" : "below") } ?? "Read together with your other message"
                }
                turn(t, live[t.entry], merged: merged, questionBelow: questionBelow.contains(t.entry), &out)
                // where FERB.app draws an open question (ConversationTranscript, `rowPlacements`): a card row's in its
                // turn; every other one at the end of the chat, below what was said since (kb PHN-770). Never under
                // the first turn of its task or request: a message read with an earlier one shares its task, and its
                // question then sat above his newer words (owner 2026-11-23).
                for q in open where q.row.map({ !$0.turn.isEmpty && $0.turn == t.entry }) == true { ask(q) }
            case .reply(let r):
                let turn = turns[r.answers]
                if r.quotesRequest {
                    let quote = (turn?.goal).flatMap { $0.isEmpty ? nil : $0 } ?? (turn?.words?.text).flatMap { $0.isBlank ? nil : $0 }
                    out.append(.line(key: "\(r.entry):quote", text: "↩ " + (quote.map(oneLine) ?? "A task from earlier"), quotes: []))
                }
                if let said = r.said {
                    answer(r.entry, said, card: false, hidden: r.hidden, &out, taskId: turn?.taskId, status: nil, resend: resend(turn))
                } else if r.part == "question", let turn, let q = turn.question {
                    out.append(rich("\(r.entry):q", q))
                    let below = view.items.contains { if case .reply(let x) = $0 { return x.answers == r.answers && x.part == "answer" } else { return false } }
                    if !below, let a = turn.answer {
                        answer(r.entry, a, card: turn.card != nil, hidden: turn.hidden, &out, taskId: turn.taskId, status: turn.statusWords,
                               gapped: turn.status == gaps, resend: resend(turn))
                    }
                } else if let turn, let a = turn.answer {
                    answer(r.entry, a, card: turn.card != nil, hidden: turn.hidden, &out, taskId: turn.taskId, status: turn.statusWords,
                           gapped: turn.status == gaps, resend: resend(turn))
                }
            case .notice(let n), .reminder(let n):
                out.append(.notice(key: n.entry, text: n.text, quotes: n.quotes, ui: Present.notice(n.text, quotes: n.quotes.count, cards: n.cards ?? [], hidden: n.hidden)))
            }
        }
        for q in open { ask(q) }
        for o in view.outbox { out.append(.outbox(key: "o:\(o.id)", item: o)) }
        return out
    }

    /// Code's lines without the plan's stated list of steps (the plan event's lines open with its one line ending in a
    /// colon, "Here's the plan; I'm starting now. Reply to change anything:", then a "- " line per step), for a request
    /// whose parts or steps already show them; every other line (estimates, what it may send, where it works) stays.
    public static func withoutStatedSteps(_ lines: [String]) -> [String] {
        guard let first = lines.first, first.trimmingCharacters(in: .whitespaces).hasSuffix(":"),
              lines.count > 1, lines[1].hasPrefix("- ") else { return lines }
        return Array(lines.dropFirst().drop { $0.hasPrefix("- ") })
    }

    private static func rich(_ key: String, _ text: String, tail: [String] = [], fold: Fold = .none, keep: Bool = true) -> ChatRow {
        .rich(key: key, blocks: keep ? Present.rich(text) : Present.richNow(text), copy: text, tail: tail, fold: fold)
    }

    private static func turn(_ t: TurnItem, _ live: LiveView?, merged: String?, questionBelow: Bool, _ out: inout [ChatRow]) {
        let e = t.entry
        // the words FERB kept from his message are marked in it, and their note card leaves the answer (re.phone.memory)
        let kept = t.from == "owner" ? t.words.flatMap { w in KeptMark.of((t.answer?.cards ?? []) + (t.firstReply?.receiptCards ?? []), message: w.text) } : nil
        let marked: Set<String> = kept?.undo.map { [$0.id] } ?? []
        if t.from == "owner", let words = t.words {
            out.append(.owner(key: e, text: words.text, files: words.files, note: words.hiddenNotice, kept: kept,
                              given: GivenPart.of(words.given, in: words.text)))
        } else if let goal = t.goal {
            out.append(.line(key: "\(e):goal", text: goal.isEmpty ? "A task from earlier" : goal, quotes: []))
        }
        if let merged { out.append(.line(key: "\(e):merged", text: merged, quotes: [])) }
        // "Picking up “Venue notes” from 27 Nov.": the plan's own sentence when this request carries an ended one on, a
        // grey line before its slip (e3 §9g, FERB.app's ChatLine; Android's Requests.group)
        if let picking = t.pickingUp, !picking.isBlank { out.append(.line(key: "\(e):picking", text: picking, quotes: [])) }
        let first = t.firstReply
        if let first, first.says {
            // FERB.app's FirstReplyView: the asks answered at once (Markdown) only without a card, the receipts no card
            // stands for, the plan line, code's lines under it quieter; a long one folds (APP-911)
            let line = first.planLine ?? first.plan
            let said = (t.card == nil ? first.direct : []) + first.receiptsShown + [line].compactMap { $0 }
            let text = said.filter { !$0.isBlank }.joined(separator: "\n\n")
            let stated = first.planLine != nil ? first.planLines.filter { !$0.isBlank } : []
            // with its parts or steps shown under it, the plan's own list of steps isn't said again (FERB.app's
            // FirstReplyView.withoutStatedSteps)
            let tail = t.card != nil || t.checklist != nil ? withoutStatedSteps(stated) : stated
            if !text.isEmpty || !tail.isEmpty { out.append(rich("\(e):first", text, tail: tail, fold: .answer)) }
        } else if first == nil, let p = live?.streamingPlan, !p.isBlank {
            out.append(.rich(key: "\(e):first", blocks: FerbDesign.RichBlock.plain(p), copy: p, tail: [], fold: .none))
        }
        if let rc = first?.receiptCards, !rc.isEmpty {
            let shown = Present.receipts(rc.filter { c in UndoTarget.of(c).map { !marked.contains($0.id) } ?? true }, hidden: t.hidden)
            if !shown.isEmpty { out.append(.results(key: "\(e):receipts", cards: shown.map(\.0), undo: shown.map(\.1))) }
        }
        if t.card == nil, let c = t.checklist { out.append(.task(checklist(e, t, c, first?.planLine, live))) }
        if let c = t.card {
            out.append(.task(card(e, t, c, first?.planLine, live)))
            if let a = t.answer { answer("\(e):card", a, card: true, hidden: t.hidden, &out, taskId: t.taskId, status: nil, resend: resend(t), marked: marked) }
        }
        for (i, p) in t.parts.enumerated() where !p.isBlank { out.append(rich("\(e):parts:\(i)", p)) }
        // FERB.app's typing dots while FERB works out its reply, with no words under them: a planning line (a lookup's,
        // an older Mac's waiting words) is not drawn while they show; a connection line is (kb APP-1156)
        let typing = live.map { $0.typing && ($0.streamingReply ?? "").isBlank } ?? false
        let line = live?.line.flatMap { typing && $0.planning ? nil : $0 }
        if typing { out.append(.typing(key: "\(e):typing")) }
        if let q = t.question, !questionBelow { out.append(rich("\(e):asked", q)) }
        if t.answeredBelow {
            out.append(.line(key: "\(e):below", text: "Answered below", quotes: []))
        } else if t.card == nil {
            if let streaming = live?.streamingReply, !streaming.isBlank, t.answer == nil {
                out.append(rich("\(e):answer", streaming, keep: false))
                // FERB.app's `showsDraftLine`: a reply that isn't a task's, still coming; not while the turn's live line
                // shows under it, one grey line at a time (kb APP-1153)
                if t.taskId == nil && line == nil {
                    out.append(.small(key: "\(e):draft", text: "Draft · still responding", amber: false))
                }
            } else if let a = t.answer {
                answer(e, a, card: false, hidden: t.hidden, &out, taskId: t.taskId, status: nil, resend: resend(t), marked: marked)
            }
        }
        if let n = live?.replyNotice { out.append(.small(key: "\(e):reply-notice", text: n, amber: false)) }
        if let n = t.notice { out.append(.small(key: "\(e):notice", text: n, amber: false)) }
        else if let w = t.statusWords { out.append(.small(key: "\(e):status", text: w, amber: t.status == gaps)) }
        // the turn's live line, its words only (FERB.app's LiveLineView; no seconds count, kb APP-1156), last, under what
        // FERB said so far (kb APP-1153): a connection line, a hand-off's planning line under its ack, a lookup's line
        // under a reply still being written
        if let l = line { out.append(.line(key: "\(e):line", text: l.text, quotes: [], live: true)) }
    }

    /// ORCH-651's status: delivered with parts not done, said in amber (FERB.app ConversationTranscript.swift:678-683).
    private static let gaps = "done_with_gaps"

    /// His message a fix may send again (APP-1165): his own turn's words and the quote they carried. Nil for FERB's own
    /// turn (a task from earlier, a schedule's run), for words that weren't kept, and for a message that carried files:
    /// a phone sends only its own uploads, never the Mac's files again, and a retry without them is another request.
    static func resend(_ t: TurnItem?) -> Resend? {
        guard let t, t.from == "owner", let w = t.words, !w.text.isBlank, w.files.isEmpty else { return nil }
        return Resend(w.text, replyTo: t.replyTo)
    }

    private static func answer(_ key: String, _ a: AnswerView, card: Bool, hidden: [String], _ out: inout [ChatRow], taskId: String?, status: String?,
                               gapped: Bool = false, resend: Resend? = nil, marked: Set<String> = []) {
        var ui = Present.answer(a, card: card, hidden: hidden, taskId: taskId)
        if !marked.isEmpty {
            // a note card marked in his message is drawn there, not again under the answer
            let keep = ui.below.indices.filter { i in !(i < ui.belowUndo.count && ui.belowUndo[i].map { marked.contains($0.id) } == true) }
            ui.below = keep.map { ui.below[$0] }
            ui.belowUndo = keep.map { $0 < ui.belowUndo.count ? ui.belowUndo[$0] : nil }
        }
        // FERB's way out of what stopped it, under the words whatever the answer's status (APP-1165)
        ui.fix = FixShown.of(a.fix, resend: resend)
        if ui.bubble || !ui.pictures.isEmpty || !ui.above.isEmpty || !ui.below.isEmpty || !ui.used.isEmpty || !ui.sites.isEmpty || !ui.files.isEmpty || !ui.pages.isEmpty || ui.fix != nil {
            out.append(.answer(key: "\(key):answer", ui: ui))
        }
        if let w = status ?? ui.statusWords { out.append(.small(key: "\(key):status", text: w, amber: status != nil ? gapped : a.status == gaps)) }
    }

    /// A row's words without their look (tests, and what reading the chat aloud would say).
    public static func words(_ row: ChatRow) -> String {
        switch row {
        case .owner(_, let t, _, _, _, _), .ferb(_, let t), .line(_, let t, _, _), .small(_, let t, _): return t
        case .rich(_, _, let copy, let tail, _): return ([copy] + tail).joined(separator: "\n")
        case .answer(_, let ui):
            return ([ui.copy] + ui.gaps.map { GapLines.label + " " + $0 } + [ui.note].compactMap { $0 } + ui.lines)
                .filter { !$0.isEmpty }.joined(separator: "\n")
        case .notice(_, let text, _, _): return text
        case .task(let t): return t.headline + "\n" + t.parts.map(\.title).joined(separator: "\n")
        case .slip(_, let s):
            return ([s.request.title] + [s.task.map { words(.task($0)) }].compactMap { $0 } + s.outcome.map(words) + s.foot.map(words))
                .filter { !$0.isEmpty }.joined(separator: "\n")
        case .importProgress(_, let c):
            return ([c.title] + c.rows.flatMap { r in [c.rows.count > 1 ? r.name : "", r.line, r.count, r.foundLine, r.detail, r.note] })
                .filter { !$0.isEmpty }.joined(separator: "\n")
        default: return ""
        }
    }

    private static func card(_ e: String, _ t: TurnItem, _ c: CardView, _ planLine: String?, _ live: LiveView?) -> ChatTask {
        var liveRows: [String: LiveRow] = [:]
        for r in live?.rows ?? [] { liveRows[r.id] = r }
        // APP-895: under a row still waiting, the steps it waits on that no row answers, each its own line
        let feeders = Dictionary(grouping: live?.feeders ?? [], by: \.part)
        let parts = c.rows.map { r -> PlanPart in
            let l = liveRows[r.row.part]
            var p = part(r.row, display: l?.kind ?? r.shows.kind, words: l?.words ?? r.shows.words, key: "\(e):\(r.row.part)")
            p.sub = (feeders[r.row.part] ?? []).map { f in PlanPart(kind: markOf(f.line.kind), title: f.label, detail: f.line.words) }
            return p
        }
        // FERB.app's feederLines: a step under a waiting row shows its picture while it runs or repeats (ChecklistLine.isRunning),
        // under the first row only
        var shownSteps = Set<String>()
        let subWatch = c.rows.map { r -> [String?] in
            (feeders[r.row.part] ?? []).map { f in
                ["running", "loop"].contains(f.line.kind) && !f.stepTaskId.isEmpty && shownSteps.insert(f.step).inserted ? f.stepTaskId : nil
            }
        }
        // FERB.app's surfaceTint: amber while it asks, red when a part failed, blue when one was updated or paused
        let states = Set(c.rows.map(\.row.state))
        let tint: CardTint = !(live?.openQuestions ?? []).isEmpty || states.contains("asks") ? .asking
            : states.contains("failed") ? .failed
            : states.contains("paused") || states.contains("updated") ? .updated : .none
        // FERB.app's RowPreview.watch: a row whose own step works now (starting, running, retrying, checking) and
        // that isn't answered at once or settled shows that step's picture
        let watch = c.rows.map { r -> String? in
            guard let l = liveRows[r.row.part], ["starting", "running", "retrying", "checking", "working"].contains(l.kind), !r.row.direct,
                  let step = r.row.stepTaskId, !step.isEmpty else { return nil }
            return step
        }
        return ChatTask(key: "\(e):card", taskId: c.taskId.isEmpty ? t.taskId : c.taskId,
                        headline: c.headline ?? planLine ?? t.taskName ?? "", done: Int(c.done), total: Int(c.total), parts: parts,
                        status: live?.cardLine, footer: c.line, footerLines: c.linesShown, watch: watch, subWatch: subWatch, tint: tint)
    }

    /// One part of a card as FERB.app's CardRowView shows it (kb PHN-733): by what the row shows now (`display`, the
    /// live RowDisplay or the stored Shows), its answer in rich text (done, updated, delivered with gaps, needs you), a
    /// failure's or stop's words, else its state words; then "Couldn't confirm", "Updated: …" and "You chose …".
    static func part(_ row: FerbMobile.CardRow, display: String, words: String?, key: String) -> PlanPart {
        var p = PlanPart(kind: markOf(display), title: row.label, key: key)
        // code's "Not done:" lines under a part's words: small notes, "Not done:" amber, as FERB.app (kb APP-978)
        let gapped = row.text.map(GapLines.init)
        let text = gapped.flatMap { $0.body.isBlank ? nil : $0.body }
        switch display {
        case "preview": p.detail = "Preview: I'd do this step"
        case "previewRunning": p.detail = "Preview: as if working…"
        case "failed": p.detail = text ?? "Couldn't do it."; p.tone = .red
        case "wontRun": p.detail = words; p.tone = .red
        case "stopped": p.detail = text
        case "done", "updated": p.rich = text.map(Present.rich)
        case "gaps": p.detail = words; p.tone = .amber; p.rich = text.map(Present.rich)
        case "needsYou", "paused":
            if let text { p.rich = Present.rich(text) } else if row.question == nil { p.detail = words; p.tone = .amber }
        default: p.detail = words
        }
        for reason in gapped?.reasons ?? [] { p.notes.append(PartNote(label: GapLines.label + " ", text: reason, tone: .amber)) }
        if let note = row.note { p.notes.append(PartNote(label: "Couldn't confirm: ", text: note, tone: .amber)) }
        if let why = row.why, display == "updated" { p.notes.append(PartNote(text: why.hasPrefix("Updated") ? why : "Updated: " + why, tone: .blue)) }
        if let chosen = row.chosen { p.notes.append(PartNote(text: "You chose " + chosen, tone: .dim)) }
        if let q = row.question, display == "needsYou" || display == "paused" { p.notes.append(PartNote(text: q.text, tone: .dim)) }
        p.updated = display == "updated"
        p.display = display
        return p
    }

    private static func checklist(_ e: String, _ t: TurnItem, _ c: ChecklistView, _ planLine: String?, _ live: LiveView?) -> ChatTask {
        var liveRows: [String: LiveRow] = [:]
        for r in live?.checklist ?? [] { liveRows[r.id] = r }
        var lines: [String: ChecklistLine] = [:]
        for l in c.lines { lines[l.step] = l }
        let parts = c.steps.map { s -> PlanPart in
            let l = liveRows[s.id]
            let kind: MarkKind
            if let l { kind = markOf(l.kind) }
            else if let end = c.ended[s.id] { kind = markOf(end) }
            else if live != nil { kind = .waiting }
            else if t.status == "working" || t.status == "needs_user" { kind = .waiting }
            else { kind = markOf(t.status) }
            return PlanPart(kind: kind, title: s.label, detail: l?.words ?? lines[s.id]?.words)
        }
        // one ask's steps show no picture of their own: its task's is in the work row (APP-1180), as on FERB.app
        // FERB.app's count ("1 of 2", ChecklistLine kinds): the steps done now, live while it runs (kb APP-1159), else as
        // they ended; never every step that ended, nor none while it runs
        let done = c.steps.filter { s in (liveRows[s.id]?.kind ?? c.ended[s.id]) == "done" }.count
        return ChatTask(key: "\(e):checklist", taskId: c.taskId.isEmpty ? t.taskId : c.taskId,
                        headline: c.collapsed ?? planLine ?? t.taskName ?? "", done: done, total: c.steps.count, parts: parts)
    }

    /// A row's, a line's or a turn's state as the phone's marks draw it (each shape its own, never colour alone).
    public static func markOf(_ kind: String) -> MarkKind {
        switch kind {
        case "done", "updated", "gaps", "done_with_gaps", "done_unverified": return .done
        case "needsYou", "needs_you", "needs_user", "asks": return .asking
        case "failed", "notFinished", "wontRun", "stopped", "cancelled", "interrupted": return .failed
        case "waiting", "paused", "sleeping", "upcoming": return .waiting
        default: return .running // working, running, starting, retrying, checking, previewRunning
        }
    }

    public static func cardLine(_ c: ResultCard) -> CardLine {
        let title = c.title ?? c.what ?? c.text ?? c.name ?? c.line ?? c.kindOf
        let detail = [c.due ?? c.when ?? c.nextRun, c.repeatRule, c.path.flatMap(folderOf)].compactMap { $0 }.first
            ?? (c.line != title ? c.line : nil)
        return CardLine(title: title, detail: detail, file: c.kindOf == "file")
    }

    public static func fileName(_ path: String) -> String {
        let p = trimEnd(path)
        return p.lastIndex(of: "/").map { String(p[p.index(after: $0)...]) } ?? p
    }

    public static func folderOf(_ path: String) -> String? {
        let p = trimEnd(path)
        guard let slash = p.lastIndex(of: "/") else { return nil }
        let parent = String(p[..<slash])
        let name = parent.lastIndex(of: "/").map { String(parent[parent.index(after: $0)...]) } ?? parent
        return name.isEmpty ? nil : name
    }

    private static func trimEnd(_ s: String) -> String {
        var s = Substring(s)
        while s.last == "/" { s = s.dropLast() }
        return String(s)
    }

    private static func oneLine(_ s: String) -> String {
        let first = s.lines.first ?? ""
        return first.count > 80 ? String(first.prefix(79)) + "…" : first
    }

    private static let heading = try! NSRegularExpression(pattern: "^#{1,6}\\s+")
    private static let bullet = try! NSRegularExpression(pattern: "^\\s*[-*]\\s+")
    private static let mdLink = try! NSRegularExpression(pattern: "\\[([^\\]]+)]\\(([^)]+)\\)")

    /// FERB's answers are Markdown; the phone's bubble draws plain text (the lab's bubble has no rich text), so the
    /// marks that only style are taken out: bold and italic stars, code ticks, heading hashes, a link's brackets.
    public static func plain(_ md: String) -> String {
        func sub(_ re: NSRegularExpression, _ s: String, _ with: String) -> String {
            re.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: with)
        }
        let out = md.lines.map { line -> String in
            var l = sub(heading, line, "")
            l = sub(bullet, l, "• ")
            l = l.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "__", with: "").replacingOccurrences(of: "`", with: "")
            return sub(mdLink, l, "$1")
        }.joined(separator: "\n")
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// A paste or an address inside his words (e3 §10d `GivenItem`, kind paste or link): where it sits in the text in
/// UTF-16 offsets, and what its tile shows. Only those whose offsets fit the words are kept (the Mac leaves out one
/// whose words the phone changed).
public struct GivenPart: Equatable, Hashable, Sendable {
    public enum Kind: Equatable, Hashable, Sendable {
        /// The address and its site (the Mac's, else the address's host).
        case link(url: String, site: String)
        /// Its first words on one line and its line count.
        case paste(first: String, lines: Int)
    }
    public let kind: Kind
    public let at: Range<Int>

    public static func of(_ items: [GivenItem], in text: String) -> [GivenPart] {
        let u = Array(text.utf16)
        var out: [GivenPart] = []
        for g in items where g.kind == "paste" || g.kind == "link" {
            guard let s = g.start.map(Int.init), let e = g.end.map(Int.init), s < e, e <= u.count,
                  !out.contains(where: { $0.at.overlaps(s..<e) }) else { continue }
            let words = String(decoding: u[s..<e], as: UTF16.self)
            if g.kind == "link" {
                let url = (g.url ?? words).trimmingCharacters(in: .whitespacesAndNewlines)
                let site = g.site ?? URL(string: url)?.host ?? url
                out.append(GivenPart(kind: .link(url: url, site: site), at: s..<e))
            } else {
                let lines = g.lines.map(Int.init) ?? words.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).count
                out.append(GivenPart(kind: .paste(first: firstWords(words), lines: lines), at: s..<e))
            }
        }
        return out
    }

    /// A paste's first words on one line, as its tile shows them.
    public static func firstWords(_ words: String) -> String {
        let first = words.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.prefix(3).joined(separator: " ")
        return String(first.prefix(200))
    }

    /// His words without these parts: what stays under their tiles.
    public static func words(_ text: String, without parts: [GivenPart]) -> String {
        guard !parts.isEmpty else { return text }
        let u = Array(text.utf16)
        var pieces: [String] = []
        var at = 0
        for p in parts.sorted(by: { $0.at.lowerBound < $1.at.lowerBound }) where p.at.lowerBound >= at && p.at.upperBound <= u.count {
            pieces.append(String(decoding: u[at..<p.at.lowerBound], as: UTF16.self))
            at = p.at.upperBound
        }
        pieces.append(String(decoding: u[at...], as: UTF16.self))
        return pieces.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: " ")
    }
}
