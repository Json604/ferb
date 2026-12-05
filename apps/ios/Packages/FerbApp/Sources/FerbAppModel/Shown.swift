import FerbCore
import FerbDesign
import FerbMobile
import Foundation

// FERB's words and answers as FERB.app draws them (kb PHN-720..; Android: model/Shown.kt): the phone library lays them
// out (its `richText`, `answerShown`, `noticeShown`), this turns its records into FerbDesign's pieces with dates in the
// phone's own format. The library is called off the main actor (PhoneApi.transcript prepares every row) and each
// result is kept per entry and text, so a redraw, a streamed word or a live line never parses again.

/// An answer ready to draw.
public struct AnswerUi: Equatable, Sendable {
    public var bubble: Bool
    public var blocks: [FerbDesign.RichBlock]
    public var copy: String
    public var note: String?
    public var lines: [String]
    public var details: [FerbDesign.RichBlock]
    public var sites: [String]
    public var above: [ResultShown]
    public var below: [ResultShown]
    public var pages: [String]
    public var files: [CardLine]
    public var statusWords: String?
    /// Code's "Not done:" reasons, drawn small under the words with the note (kb APP-978); not in `blocks`.
    public var gaps: [String] = []
    /// FERB's way out of what stopped it (APP-1165), whatever the answer's status: its buttons under the words.
    public var fix: FixShown? = nil
    /// Each card's Undo, in the order of `above` and `below` (nil: that card has none), e3 §9f.
    public var aboveUndo: [UndoTarget?] = []
    public var belowUndo: [UndoTarget?] = []
    /// What this answer relied on from memory (e3 §9a `used_memory`, ORCH-831; the redesign's re.phone.memory "Used"):
    /// one memory as its capsule ("Because you said" for his own words, "Because FERB noticed" for any other origin)
    /// with Change; several as one "Used N memories" line that opens them (the owner, 2026-12-05).
    public var used: [UsedShown] = []
    /// A link card's exact page by its site, so a site opens the page FERB read (e3 §9a `url`), not only the site.
    public var pageOf: [String: String] = [:]
    /// The pictures FERB shows with its words (e3 §10c `AnswerShown.pictures`), in order: their bytes come from the Mac
    /// by id (`picture(id)`) while it still holds them.
    public var pictures: [PictureShown] = []
}

/// One picture FERB shows (e3 §10c): its id for the bytes, what to call it, and whether it is a picture of a window on
/// the Mac (kept out of screenshots on this phone).
public struct PictureShown: Equatable, Hashable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let window: Bool
    public init(id: String, name: String, window: Bool) { self.id = id; self.name = name; self.window = window }
}

/// A memory an answer relied on (e3 §9a `UsedMemory`): what its capsule and the "What FERB keeps" sheet show; `origin`
/// `owner_stated` is his own words ("Because you said"), anything else FERB noticed ("Because FERB noticed"); `keptAt`
/// when it was kept ("From what you said on Thursday.").
public struct UsedShown: Equatable, Hashable, Sendable, Identifiable {
    public let id: String
    public let words: String
    public let origin: String?
    public let keptAt: Date?
    public init(id: String, words: String, origin: String? = "owner_stated", keptAt: Date?) {
        self.id = id; self.words = words; self.origin = origin; self.keptAt = keptAt
    }
    /// His own words, said back as "Because you said"; anything else is never said to be his.
    public var saidByOwner: Bool { origin == "owner_stated" }
}

/// The words FERB kept from his own message (e3 §9a: a note card's `kept`, marked at its first place in his words; the
/// redesign's re.phone.memory "Marked"): the capsule under his bubble says "Kept for next time", or "Kept: …" when FERB
/// keeps it in its own words, with Undo when the note card has the Mac's Undo (e3 §12a). No mark when the words aren't
/// found in his message.
public struct KeptMark: Equatable, Sendable {
    public let words: String
    public let note: String?
    public let undo: UndoTarget?

    public init(words: String, note: String?, undo: UndoTarget?) { self.words = words; self.note = note; self.undo = undo }

    /// The first note card among `cards` whose kept words are in `message`.
    public static func of(_ cards: [ResultCard], message: String) -> KeptMark? {
        for c in cards where c.kindOf == "note" && c.state != "forgotten" {
            guard let kept = c.kept?.trimmingCharacters(in: .whitespacesAndNewlines), !kept.isEmpty,
                  message.range(of: kept) != nil else { continue }
            let text = (c.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return KeptMark(words: kept, note: text.isEmpty || text == kept ? nil : text, undo: UndoTarget.of(c))
        }
        return nil
    }
}

/// A result's Undo as the Mac made it (e3 §12a, ORCH-825, PHN-890): the card's `undo`, only where FERB can take it back
/// whole. `state` is the one it had when the outcome was made; where it stands now is the Mac's `undos` answer.
/// `signed`: the library's fact (e3 §13a, PHN-892) whether Undo and Put it back need his Face ID / fingerprint; the app
/// never decides it.
public struct UndoTarget: Hashable, Sendable {
    public let id: String
    public let state: String
    public let signed: Bool

    public init(_ id: String, state: String = "can", signed: Bool? = nil) {
        self.id = id
        self.state = state
        self.signed = signed ?? undoNeedsSignature(id: id)
    }

    public static func of(_ c: ResultCard) -> UndoTarget? {
        guard let u = c.undo, !u.id.isEmpty else { return nil }
        return UndoTarget(u.id, state: u.state, signed: u.signed)
    }
}

/// His message a fix sends again (APP-1165): the turn's own words and the quote they carried (kb APP-1146). Never its
/// files: those were on the Mac already.
public struct Resend: Equatable, Sendable {
    public let text: String
    public let replyTo: ReplyQuote?

    public init(_ text: String, replyTo: ReplyQuote? = nil) {
        self.text = text
        self.replyTo = replyTo
    }
}

/// One button of a fix (APP-1165; FERB.app's FixButton, Android's the same): its words and what pressing it does.
public struct FixButton: Equatable, Sendable {
    public enum Act: Equatable, Sendable {
        /// His message again, the way a typed message goes.
        case resend(Resend)
        /// `runtimes.use {runtime, roles}` (signed; no roles: every role), then his message again when the turn has one.
        case useRuntime(String, roles: [String], then: Resend?)
        /// These words as his next message.
        case send(String)
        /// `setup.open_place` (signed): a System Settings pane, or a tab (and page) of FERB's Settings, on the Mac.
        case openPlace(pane: String?, tab: String?, page: String?)
        /// `setup.browser_pair` (pair) or `setup.browser_open` (signed) for that profile, on the Mac.
        case openBrowser(browser: String, folder: String, pair: Bool)
        /// The Mac's unlock with this phone's own prompt.
        case unlock
        /// Forget this Mac (its sheet asks first), then pair again.
        case pairAgain
    }

    public let words: String
    public let act: Act

    public init(_ words: String, _ act: Act) {
        self.words = words
        self.act = act
    }

    /// It opens something on the Mac's screen: "Opens on your Mac" goes under it, and it says done a moment.
    public var onMac: Bool {
        switch act {
        case .openPlace, .openBrowser: return true
        default: return false
        }
    }
}

/// A fix as the phone draws it (APP-1165, the contract's phone column): its buttons in order (one per choice for
/// use_runtime_and_continue and choose, Try again last when `retry`), and words with no button (restart_ferb: FERB
/// restarts only on the Mac). Nil for a kind this app doesn't know, or one with nothing it can do.
public struct FixShown: Equatable, Sendable {
    public let buttons: [FixButton]
    public let line: String?

    public init(buttons: [FixButton], line: String? = nil) {
        self.buttons = buttons
        self.line = line
    }

    /// A button opens something on the Mac.
    public var onMac: Bool { buttons.contains(where: \.onMac) }

    /// `resend`: his message, when the turn has one (FERB's own turn, a task from earlier, has none: then no Try
    /// again, and a switch of service only switches).
    public static func of(_ fix: Fix?, resend: Resend?) -> FixShown? {
        // valid only with its words (the contract: `kind` and `label` are strings)
        guard let fix, !fix.label.isBlank else { return nil }
        func words(_ i: Int) -> String? { i < fix.labels.count && !fix.labels[i].isBlank ? fix.labels[i] : nil }
        let label = fix.label
        var buttons: [FixButton] = []
        var line: String?
        switch fix.kind {
        case "retry":
            break
        case "use_runtime_and_continue":
            // the role that failed; none named: an empty list, which the library leaves out, so the Mac takes every role
            let roles = fix.role.flatMap { $0.isBlank ? nil : [$0] } ?? []
            for (i, runtime) in fix.choices.enumerated() where !runtime.isBlank {
                // the engine's words for each service ("Use Codex"); never a bare service id
                if let w = words(i) { buttons.append(FixButton(w, .useRuntime(runtime, roles: roles, then: resend))) }
            }
        case "choose":
            // each choice's own words on its button, else the words it sends
            for (i, said) in fix.choices.enumerated() where !said.isBlank {
                buttons.append(FixButton(words(i) ?? said, .send(said)))
            }
        case "open_pane":
            if let pane = fix.pane, !pane.isBlank { buttons.append(FixButton(label, .openPlace(pane: pane, tab: nil, page: nil))) }
        case "open_ferb_settings":
            if let tab = fix.tab, !tab.isBlank {
                buttons.append(FixButton(label, .openPlace(pane: nil, tab: tab, page: fix.page.flatMap { $0.isBlank ? nil : $0 })))
            }
        case "sign_in", "add_key":
            // the sign-in and the keys are FERB's Settings → AI on the Mac
            buttons.append(FixButton(label, .openPlace(pane: nil, tab: "ai", page: nil)))
        case "open_extension":
            if let browser = fix.browser, let folder = fix.folder, !browser.isBlank, !folder.isBlank {
                buttons.append(FixButton(label, .openBrowser(browser: browser, folder: folder, pair: fix.pair)))
            }
        case "restart_ferb":
            line = L.s("fix_restart_on_mac")
        case "unlock":
            buttons.append(FixButton(label, .unlock))
        case "pair_again":
            buttons.append(FixButton(label, .pairAgain))
        default:
            // a kind this app doesn't know draws nothing
            return nil
        }
        if fix.kind == "retry" || fix.retry, let resend { buttons.append(FixButton(L.s("try_again"), .resend(resend))) }
        return buttons.isEmpty && line == nil ? nil : FixShown(buttons: buttons, line: line)
    }
}

/// The "Not done:" lines code writes under a delivered-with-gaps answer (ferb-supervisor `with_gap_lines`; FERB.app's
/// GapLines, TurnCard.swift; Android's GapLines): after the answer and a blank line, one line per reason. Only that block
/// is recognised: a paragraph every line of which starts with "Not done: " and has a reason, after the answer's first
/// paragraph (or the whole text when the answer was empty). The same words inside the answer's own paragraphs stay words
/// (kb APP-978).
public struct GapLines: Equatable, Sendable {
    public static let label = "Not done:"
    public let body: String
    public let reasons: [String]

    public init(_ text: String) {
        let paragraphs = text.components(separatedBy: "\n\n")
        let lead = Self.label + " "
        var kept: [String] = [], reasons: [String] = []
        for (i, paragraph) in paragraphs.enumerated() {
            let lines = paragraph.components(separatedBy: "\n")
            let block = (i > 0 || paragraphs.count == 1)
                && lines.allSatisfy { $0.hasPrefix(lead) && !$0.dropFirst(lead.count).allSatisfy(\.isWhitespace) }
            if block { reasons += lines.map { String($0.dropFirst(lead.count)) } } else { kept.append(paragraph) }
        }
        body = reasons.isEmpty ? text : kept.joined(separator: "\n\n")
        self.reasons = reasons
    }
}

/// A notice's layout (FERB.app's NoticeView).
public struct NoticeUi: Equatable, Sendable {
    public var boxSays: Bool
    public var above: [ResultShown]
    public var notes: [ResultShown]
    public var pages: [String]
    /// MEM-485: the day's note's button (its page is the review, which the phone shows in a sheet), else nil.
    public var review: String? = nil
    static let none = NoticeUi(boxSays: false, above: [], notes: [], pages: [])

    public init(boxSays: Bool, above: [ResultShown], notes: [ResultShown], pages: [String], review: String? = nil) {
        self.boxSays = boxSays
        self.above = above
        self.notes = notes
        self.pages = pages
        self.review = review
    }
}

public enum Present {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var kept: [String: Any] = [:]
    nonisolated(unsafe) private static var order: [String] = []
    private static let keep = 4000

    private static func kept<T>(_ key: String, _ make: () -> T) -> T {
        lock.lock()
        if let v = kept[key] as? T { lock.unlock(); return v }
        lock.unlock()
        let v = make()
        lock.lock()
        if kept[key] == nil { order.append(key) }
        kept[key] = v
        if order.count > keep { kept[order.removeFirst()] = nil }
        lock.unlock()
        return v
    }

    /// FERB's Markdown as FerbDesign's blocks.
    public static func rich(_ text: String) -> [FerbDesign.RichBlock] {
        if let p = plainOnly(text) { return p }
        return kept("r\u{1}" + text) {
            MainGuard.offMain("rich_text")
            return FerbMobile.richText(source: text).map(block)
        }
    }

    /// A reply as it streams: read each time (only its newest words matter).
    public static func richNow(_ text: String) -> [FerbDesign.RichBlock] {
        if let p = plainOnly(text) { return p }
        MainGuard.offMain("rich_text")
        return FerbMobile.richText(source: text).map(block)
    }

    /// Words with nothing Markdown or a link could start: the library's answer made here without a call across
    /// (Android's Present.plainOnly; the tests hold the two equal).
    public static func plainOnly(_ text: String) -> [FerbDesign.RichBlock]? {
        if text.count > 4000 || text.contains(where: { "*_`[]<>#|~\\!@&".contains($0) }) || text.contains("://") || text.contains("www.") { return nil }
        var out: [FerbDesign.RichBlock] = []
        var run: [String] = []
        for line in text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
            if line.allSatisfy(\.isWhitespace) {
                if !run.isEmpty { out.append(.paragraph([RichRun(run.joined(separator: "\n"))])); run = [] }
                continue
            }
            if let f = line.first, f == "-" || f == "+" || f.isNumber || f.isWhitespace { return nil }
            run.append(line)
        }
        if !run.isEmpty { out.append(.paragraph([RichRun(run.joined(separator: "\n"))])) }
        return out
    }

    /// An answer as FERB.app draws it; `card`: its turn has a card of parts; `hidden`: boxes a later item draws.
    public static func answer(_ a: AnswerView, card: Bool, hidden: [String], taskId: String?) -> AnswerUi {
        kept("a\u{1}\(a.hashValue)\u{1}\(a.text.count)\u{1}\(card)\u{1}\(hidden)\u{1}\(taskId ?? "")") {
            MainGuard.offMain("answer_shown")
            // code's "Not done:" lines leave the words and are drawn small under them (kb APP-978)
            let full = GapLines(a.text)
            let gaps = a.displayText.map { GapLines($0).reasons }.flatMap { $0.isEmpty ? nil : $0 } ?? full.reasons
            var words = a
            if !gaps.isEmpty {
                words.text = full.body
                words.displayText = a.displayText.map { GapLines($0).body }
            }
            let s = FerbMobile.answerShown(answer: words, card: card, hidden: hidden)
            // a comparison card draws the answer's first table as the comparison; the words keep the rest (FERB.app's
            // ConversationTranscript, APP-1192)
            let (blocks, below) = comparing(s.blocks.map(block), s.below.compactMap { shown($0, words: nil) },
                                            picks: s.below.filter { $0.kindOf == "comparison" }.map(\.pick))
            return AnswerUi(
                bubble: s.bubble || !gaps.isEmpty, blocks: blocks, copy: s.copy, note: s.note, lines: s.lines,
                details: s.details.map(block), sites: s.sites,
                above: s.above.compactMap { shown($0, words: nil) }, below: below,
                pages: s.pages.map(page),
                files: s.files.map { f in
                    CardLine(title: ChatModel.fileName(f.path), detail: fileDetail(f.path, a.cards ?? []), file: true,
                             taskId: f.index != nil ? taskId : nil, index: f.index.map(Int.init))
                },
                statusWords: s.statusWords, gaps: gaps,
                aboveUndo: s.above.compactMap { c in shown(c, words: nil).map { _ in UndoTarget.of(c) } },
                belowUndo: s.below.compactMap { c in shown(c, words: nil).map { _ in UndoTarget.of(c) } },
                used: s.below.filter { $0.kindOf == "used_memory" }.flatMap(\.items)
                    .filter { !$0.words.isBlank }
                    .map { UsedShown(id: $0.id, words: $0.words, origin: $0.origin, keptAt: time($0.keptAt)) },
                pageOf: Dictionary((a.cards ?? []).filter { $0.kindOf == "link" }.compactMap { c in
                    c.host.flatMap { h in c.url.flatMap { u in webPage(u).map { _ in (h, u) } } }
                }, uniquingKeysWith: { first, _ in first }),
                pictures: s.pictures.compactMap { c in
                    c.id.flatMap { $0.isEmpty ? nil : PictureShown(id: $0, name: c.caption ?? c.name ?? "", window: c.source == "window") }
                })
        }
    }

    /// A file's second line from its card (e3 §9a): where it is on the Mac in the Mac's words, its size and where it came
    /// from ("48 KB · Documents › Lease · From backup.example"); without a card, its folder's name as before.
    static func fileDetail(_ path: String, _ cards: [ResultCard]) -> String? {
        guard let c = cards.first(where: { $0.kindOf == "file" && $0.path == path }) else { return ChatModel.folderOf(path) }
        let size = c.size.flatMap { $0 > 0 ? ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) : nil }
        let parts = [size, c.folder ?? ChatModel.folderOf(path), c.source.map { "From " + $0 }].compactMap { $0 }.filter { !$0.isBlank }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Maps' directions to an address (the booking's Directions).
    static func directions(_ address: String) -> URL? {
        guard !address.isBlank else { return nil }
        var u = URLComponents(string: "https://maps.apple.com/")
        u?.queryItems = [URLQueryItem(name: "daddr", value: address)]
        return u?.url
    }

    /// An http(s) page the phone may open; nil for anything else.
    public static func webPage(_ url: String) -> URL? {
        guard let u = URL(string: url), let scheme = u.scheme?.lowercased(), scheme == "https" || scheme == "http", u.host != nil else { return nil }
        return u
    }

    /// A notice's cards as FERB.app lays them out.
    public static func notice(_ text: String, quotes: Int, cards: [ResultCard], hidden: [String]) -> NoticeUi {
        if cards.isEmpty { return .none }
        return kept("n\u{1}\(text)\u{1}\(quotes)\u{1}\(cards.hashValue)\u{1}\(hidden)") {
            MainGuard.offMain("notice_shown")
            let s = FerbMobile.noticeShown(text: text, quotes: UInt32(quotes), cards: cards, hidden: hidden)
            return NoticeUi(boxSays: s.boxSays, above: s.above.compactMap { shown($0, words: s.boxWords) },
                            notes: s.notes.compactMap { shown($0, words: nil) }, pages: s.pages.map(page),
                            review: s.pages.first { $0.page == "review" }.map { $0.line ?? "Review" })
        }
    }

    /// Receipt cards under a first reply, by kind.
    public static func cards(_ cards: [ResultCard], hidden: [String]) -> [ResultShown] { receipts(cards, hidden: hidden).map(\.0) }

    /// Receipt cards under a first reply, by kind, each with the Mac's Undo when it has one (e3 §12a).
    public static func receipts(_ cards: [ResultCard], hidden: [String]) -> [(ResultShown, UndoTarget?)] {
        cards.filter { box($0).map { !hidden.contains($0) } ?? true }
            .filter { ["reminder", "event", "note", "payment", "send", "schedules"].contains($0.kindOf) }
            .compactMap { c in shown(c, words: nil).map { ($0, UndoTarget.of(c)) } }
    }

    private static func box(_ c: ResultCard) -> String? {
        switch c.kindOf {
        case "event": return ["timer", "reminder", "schedule"].contains(c.kind ?? "") ? c.id : nil
        case "reminder": return c.scheduleId ?? c.repeatOf ?? c.timerId
        default: return nil
        }
    }

    private static func page(_ c: ResultCard) -> String { c.line ?? (c.page == "memory" ? "Open the Memory page" : "Open Phone settings") }

    /// The page a site row opens (FERB.app's VisitedSites.link): https:// and a plain host only.
    public static func siteLink(_ host: String) -> URL? {
        guard !host.isEmpty, host.allSatisfy({ $0.isLetter || $0.isNumber || ".-:[]".contains($0) }) else { return nil }
        return URL(string: "https://" + host)
    }

    private static func runs(_ s: [RichSpan]) -> [RichRun] { s.map { RichRun($0.text, bold: $0.bold, italic: $0.italic, code: $0.code, strike: $0.strike, link: $0.link) } }

    private static func block(_ b: FerbMobile.RichBlock) -> FerbDesign.RichBlock {
        switch b {
        case .paragraph(let s): return .paragraph(runs(s))
        case .heading(let level, let s): return .heading(Int(level), runs(s))
        case .listItem(let marker, let level, let s): return .item(marker: marker, level: Int(level), runs(s))
        case .quote(let s): return .quote(runs(s))
        case .code(let text, let language): return .code(text, language: language)
        case .table(let header, let rows, let align):
            return .table(header: header.map { runs($0.spans) }, rows: rows.map { $0.cells.map { runs($0.spans) } }, align: align.map(CellAlign.init))
        case .divider: return .divider
        }
    }

    // MARK: the cards' words (FERB.app's ResultCards.swift)

    public static func time(_ text: String?) -> Date? {
        guard let text else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: text) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: text)
    }

    /// CardTime.day: Today, Tomorrow, a weekday within the week, else a short date.
    public static func day(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        if days == 0 { return "Today" }
        if days == 1 { return "Tomorrow" }
        if days > 1 && days < 7 { return date.formatted(.dateTime.weekday(.wide)) }
        return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

    public static func clock(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

    private static func cap(_ s: String) -> String { s.prefix(1).capitalized + s.dropFirst() }

    private static func countdown(_ c: ResultCard) -> CountdownShown? {
        guard c.kindOf == "reminder" || c.kindOf == "event" else { return nil }
        if let end = time(c.until) {
            let parts = Calendar.current.dateComponents([.hour, .minute, .second], from: end)
            let caption = parts.hour == 0 && parts.minute == 0 && parts.second == 0
                ? "until it ends, last day " + day(end.addingTimeInterval(-1)) : "until it ends, " + day(end) + " " + clock(end)
            return CountdownShown(at: end, caption: caption, dueCaption: "ended")
        }
        if c.kindOf == "reminder", let next = time(c.nextRun) {
            return CountdownShown(at: next, caption: "until the next one, " + day(next) + " " + clock(next), dueCaption: "next run due")
        }
        return nil
    }

    /// The first comparison card takes the answer's first table (its header across the top, its rows), with the column
    /// whose name is the card's pick lit, else the row; the table leaves the words. Without a table the card keeps its
    /// reason alone.
    public static func comparing(_ blocks: [FerbDesign.RichBlock], _ below: [ResultShown], picks: [String?]) -> ([FerbDesign.RichBlock], [ResultShown]) {
        guard let at = below.firstIndex(where: { if case .comparison = $0 { return true } else { return false } }),
              case let .comparison(_, _, _, _, reason) = below[at],
              let t = blocks.firstIndex(where: { if case .table = $0 { return true } else { return false } }),
              case let .table(head, body, _) = blocks[t] else { return (blocks, below) }
        let text: ([FerbDesign.RichRun]) -> String = { $0.map(\.text).joined().trimmingCharacters(in: .whitespaces) }
        let header = head.map(text), rows = body.map { $0.map(text) }
        let pick = (picks.first ?? nil)?.lowercased().trimmingCharacters(in: .whitespaces)
        let column = pick.flatMap { p in header.indices.dropFirst().first { header[$0].lowercased() == p } }
        let row = column == nil ? pick.flatMap { p in rows.firstIndex { $0.first?.lowercased() == p } } : nil
        var out = below
        out[at] = .comparison(header: header, rows: rows, pickColumn: column, pickRow: row, reason: reason)
        var words = blocks
        words.remove(at: t)
        return (words, out)
    }

    public static func shown(_ c: ResultCard, words: String?) -> ResultShown? {
        switch c.kindOf {
        case "reminder":
            return .reminder(timer: c.kind == "timer", title: c.title ?? "Scheduled reminder", words: words,
                             due: time(c.due).map { "Due " + day($0) + ", " + clock($0) }, repeats: c.repeatRule != nil, countdown: countdown(c),
                             at: time(c.due))
        case "event":
            let timer = c.kind == "timer"
            let symbol = timer ? "timer" : c.kind == "reminder" ? "alarm" : "calendar"
            let meta = timer ? "Timer set" : c.kind == "reminder" ? "Reminder set" : c.changed ? "Schedule changed" : "Scheduled"
            var changes: [String] = []
            if c.changed {
                if let was = c.wasRepeat { changes += ["Was: " + was, "Now: " + (c.repeatRule ?? "")] }
                if let was = c.wasRequest { changes += ["Instructions were: " + was, "Instructions now: " + (c.request ?? "")] }
            }
            let rule = c.repeatRule.map { cap($0) + (c.watch.map { ", " + $0 } ?? "") } ?? c.watch.map(cap)
            let w = time(c.when)
            return .event(meta: meta, symbol: symbol, what: c.what ?? "", day: w.map { day($0) }, time: w.map(clock), repeats: c.repeatRule != nil,
                          rule: rule, changes: changes, countdown: countdown(c), at: w)
        case "note":
            // no Remembered card (the owner's APP-1161): what FERB kept is marked in his own words (re.phone.memory,
            // IC-G35) and lives on the Memory page; a note card is drawn only when it waits for his Keep or was forgotten
            // (re.phone.results "Forgotten")
            switch c.state {
            case "proposed": return .note(meta: "Saved in my words · waits for your Keep", text: c.text ?? "", forgotten: false)
            case "forgotten": return .note(meta: "Forgotten", text: c.text ?? "", forgotten: true)
            default: return nil
            }
        case "payment":
            return .payment(title: c.merchant ?? c.site ?? "Payment", site: c.site == c.merchant ? nil : c.site, savedCard: c.savedCard, amount: c.amount,
                            receipt: c.url.flatMap(webPage)?.absoluteString)
        case "send":
            let place = c.app ?? c.site ?? ""
            let verb = ["call": "Called", "mailbox_send": "Emailed", "post": "Posted", "reply": "Replied"][c.kind ?? ""] ?? "Sent"
            let symbol = ["call": "phone.fill", "mailbox_send": "envelope.fill", "post": "square.and.pencil", "reply": "arrowshape.turn.up.left.fill"][c.kind ?? ""] ?? "paperplane.fill"
            return .send(initials: initials(c.recipient ?? ""), title: c.recipient ?? place, verb: verb + (c.recipient == nil ? "" : " · " + place),
                         symbol: symbol, account: c.account)
        case "schedules":
            let rows = c.schedules ?? []
            return .schedules(meta: rows.isEmpty ? "No schedules" : rows.count == 1 ? "1 schedule" : "\(rows.count) schedules", rows: rows.map { r in
                let next = time(r.nextRun)
                return ScheduleShown(name: r.name, rule: cap(r.repeatRule) + (r.watch.map { ", " + $0 } ?? ""), state: r.state == "active" ? nil : r.state,
                                     day: next.map { day($0) }, time: next.map(clock))
            })
        case "booking":
            // the worker's booking (e3 §11a): the lab's BookingThing; a `when` that can't be read leaves the day out
            let at = time(c.when)
            let nonEmpty: ([String?]) -> String? = { parts in
                let p = parts.compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                return p.isEmpty ? nil : p.joined(separator: " · ")
            }
            let lines = [nonEmpty([at.map(clock), c.detail]), nonEmpty([c.foot, c.address])].compactMap { $0 }
            guard let place = c.place ?? c.title ?? c.site, !place.isBlank else { return nil }
            return .booking(place: place, at: at, lines: lines, directions: c.address.flatMap(directions))
        case "call":
            // the worker's call (e3 §11a; FERB.app's SentThing for a call): what came of it, whom it was to, what they said
            let who = c.recipient ?? c.app ?? c.site ?? ""
            guard c.outcome != nil || !who.isBlank else { return nil }
            let line = ([who.isBlank ? nil : "Called " + who, c.said] as [String?]).compactMap { $0 }.joined(separator: " · ")
            return .call(initials: String((who.isBlank ? (c.outcome ?? "?") : who).first ?? "?").uppercased(), title: c.outcome ?? who, line: line.isEmpty ? nil : line)
        case "refund":
            // FERB.app's ReceiptThing for a refund: the line is the Mac's detail, else where the money goes
            guard c.amount != nil || c.merchant != nil else { return nil }
            return .refund(title: c.merchant ?? c.site ?? "", amount: c.amount, line: c.detail ?? "To your " + (c.savedCard ?? "card"),
                           reason: c.reason, email: c.url.flatMap(webPage))
        case "list":
            return c.listItems.isEmpty ? nil : .list(items: c.listItems)
        case "comparison":
            // its table is the answer's (`comparing` fills it in); here its pick and its reason
            return .comparison(header: [], rows: [], pickColumn: nil, pickRow: nil, reason: c.reason)
        case "secret":
            // kb GATE-634: a saved secret the owner asked to see, drawn by its own live card (place and name, no value)
            return c.place.map { .secret(name: c.name ?? "Secret", place: $0, shownPlace: c.shownPlace) }
        default:
            return nil   // a kind this build doesn't draw: its line stays in FERB's words, as on the Mac
        }
    }

    /// FERB.app's ResultCard.initials.
    public static func initials(_ name: String) -> String {
        let person = name.split(separator: "@").first.map(String.init) ?? name
        let letters = person.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).prefix(2).compactMap { $0.first.map { String($0).uppercased() } }.joined()
        return letters.isEmpty ? "?" : letters
    }
}
