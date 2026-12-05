// What FERB.app shows, drawn in the phone's design (kb PHN-720..PHN-729), the twin of Android's :design Rich.kt,
// Results.kt and Work.kt: FERB's words in rich text that folds as FERB.app's does, the sites row, each result card by
// its kind, the work row above the message box and a task's short view. Nothing here parses: the blocks come ready from
// the phone library (ferb-mobile `rich`, `shown`), read off the main actor and kept per entry.

import SwiftUI
import UIKit

// MARK: Rich text

/// A run of words with one look; `link` an address to open (http, https or mailto: the library makes no other).
public struct RichRun: Equatable, Sendable {
    public var text: String
    public var bold = false, italic = false, code = false, strike = false
    public var link: String?
    public init(_ text: String, bold: Bool = false, italic: Bool = false, code: Bool = false, strike: Bool = false, link: String? = nil) {
        self.text = text; self.bold = bold; self.italic = italic; self.code = code; self.strike = strike; self.link = link
    }
}

/// One block of FERB's words (FERB.app's MarkdownDocument.Block).
public enum RichBlock: Equatable, Sendable {
    case paragraph([RichRun])
    case heading(Int, [RichRun])
    case item(marker: String, level: Int, [RichRun])
    case quote([RichRun])
    case code(String, language: String)
    /// `align` per column from the Markdown's `:---:` markers (the library's "leading", "center", "trailing").
    case table(header: [[RichRun]], rows: [[[RichRun]]], align: [CellAlign] = [])
    case divider

    public static func plain(_ text: String) -> [RichBlock] { [.paragraph([RichRun(text)])] }
}

/// A table column's alignment (FERB.app's MarkdownDocument.Alignment).
public enum CellAlign: Equatable, Sendable {
    case leading, center, trailing
    public init(_ s: String) { self = s == "center" ? .center : (s == "trailing" ? .trailing : .leading) }
}

/// How the words look on their fill.
public struct RichLook: Sendable {
    public var size: CGFloat, ink: Color, dim: Color, link: Color, codeFill: Color
    public static let onBlack = RichLook(size: 16, ink: .white, dim: Ink.onDark, link: Color(hex: 0x9CC7FF), codeFill: Ink.darkFill)
    public static let onWhite = RichLook(size: 15, ink: .black, dim: Ink.detail, link: Color(hex: 0x1F6FEB), codeFill: Ink.fill)
}

/// The blocks as one attributed text, so selection and Copy run across the whole message (APP-637).
public func richText(_ blocks: [RichBlock], _ look: RichLook, tail: [(String, Bool)] = []) -> AttributedString {
    var out = AttributedString()
    func runs(_ rs: [RichRun], size: CGFloat, bold: Bool = false, color: Color? = nil) -> AttributedString {
        var a = AttributedString()
        for r in rs {
            var p = AttributedString(r.text)
            var font = r.code ? Font.system(size: size * 0.92, design: .monospaced) : Font.system(size: size, weight: (r.bold || bold) ? .semibold : .regular)
            if r.italic { font = font.italic() }
            p.font = font
            p.foregroundColor = color ?? look.ink
            // inline code keeps its monospaced face and no fill behind it (APP-1181); a fenced block keeps its own
            if r.strike { p.strikethroughStyle = .single }
            if let link = r.link, let url = URL(string: link) {
                // links in the words' own ink, underlined (phonechat.ferb, FerbMessage; APP-1192, IC-G12)
                p.link = url
                p.foregroundColor = color ?? look.ink
                p.underlineStyle = .single
            }
            a += p
        }
        return a
    }
    func plain(_ s: String, size: CGFloat, color: Color, bold: Bool = false) -> AttributedString {
        var p = AttributedString(s)
        p.font = .system(size: size, weight: bold ? .semibold : .regular)
        p.foregroundColor = color
        return p
    }
    var first = true
    for b in blocks {
        if !first { out += plain("\n\n", size: look.size * 0.5, color: look.ink) }
        first = false
        switch b {
        case .paragraph(let r): out += runs(r, size: look.size)
        case .heading(let level, let r):
            // the first level at a card's headline size, the others strong (phonechat.ferb, RichHeading)
            out += runs(r, size: level == 1 ? look.size * PhoneInk.heading.size / PhoneInk.body.size : look.size, bold: true)
        case .item(let marker, let level, let r):
            out += plain(String(repeating: "    ", count: level) + marker + "  ", size: look.size, color: look.dim)
            out += runs(r, size: look.size)
        case .quote(let r): out += plain("▎ ", size: look.size, color: look.dim) + runs(r, size: look.size, color: look.dim)
        case .code(let text, let language):
            if !language.isEmpty { out += plain(language + "\n", size: look.size * 0.75, color: look.dim) }
            var c = AttributedString(text)
            c.font = .system(size: look.size * 11 / 12, design: .monospaced)
            c.foregroundColor = look.ink
            c.backgroundColor = look.codeFill
            out += c
        case .table(let header, let rows, _):
            for (i, row) in ([header] + rows).enumerated() {
                if i > 0 { out += plain("\n", size: look.size, color: look.ink) }
                for (j, cell) in row.enumerated() {
                    if j > 0 { out += plain("  ·  ", size: look.size, color: look.dim) }
                    out += runs(cell, size: look.size, bold: i == 0)
                }
            }
        case .divider: out += plain("────────────", size: look.size, color: look.dim)
        }
    }
    // FERB.app's annotations (MarkdownContent.swift:36-47): the note at 11.5 and code's lines at 11 under its 12, grey,
    // "Couldn't confirm:" amber and bold (kb PHN-773)
    for (line, label) in tail {
        if !first { out += plain("\n\n", size: look.size * 0.5, color: look.ink) }
        first = false
        if label, let at = line.firstIndex(of: ":") {
            let head = String(line[...at]), rest = String(line[line.index(after: at)...])
            var h = plain(head, size: look.size * 11.5 / 12, color: Ink.amber, bold: true)
            h.foregroundColor = Ink.amber
            out += h + plain(rest, size: look.size * 11.5 / 12, color: look.dim)
        } else {
            out += plain(line, size: look.size * 11 / 12, color: look.dim)
        }
    }
    return out
}

/// The fold FERB.app's CollapsePolicy applies to a text.
public enum Fold: Sendable { case none, answer, row }

/// FERB.app's CollapsePolicy (CardRowState.swift:192-216): the lines a text folds to, or nil when it shows whole.
public enum FoldRule {
    public static func lines(_ fold: Fold, total: Int, lineHeight: CGFloat, viewport: CGFloat) -> Int? {
        guard lineHeight > 0, total > 0 else { return nil }
        let shown: Int
        switch fold {
        case .none: return nil
        case .row: guard total > 8 else { return nil }; shown = 3
        case .answer:
            guard viewport > 0, CGFloat(total) * lineHeight > viewport else { return nil }
            shown = max(1, Int((viewport / 2 / lineHeight).rounded(.down)))
        }
        return total - shown >= 3 ? shown : nil
    }
}

/// The chat list's tallest height (FERB.app folds answers to the chat's height, there the height the owner set).
private struct ChatViewportKey: EnvironmentKey { static let defaultValue: CGFloat = 0 }
/// Whether cards draw live state (today's chat); the earlier days are a record (APP-769).
private struct CardsLiveKey: EnvironmentKey { static let defaultValue = true }
/// The words of a result's verbs: the app passes the catalog's (result_their_email, result_copy, result_directions).
public struct CardWords: Sendable, Equatable {
    public var theirEmail: String, copy: String, directions: String
    public init(theirEmail: String = "Their email", copy: String = "Copy", directions: String = "Directions") {
        self.theirEmail = theirEmail; self.copy = copy; self.directions = directions
    }
}
private struct CardWordsKey: EnvironmentKey { static let defaultValue = CardWords() }
/// A fixed clock for countdowns and the work row's time (snapshots); nil: the phone's.
private struct CardClockKey: EnvironmentKey { static let defaultValue: Date? = nil }
/// Snapshots: every folded text drawn opened, as after "Show all".
private struct FoldsOpenKey: EnvironmentKey { static let defaultValue = false }
public extension EnvironmentValues {
    var chatViewport: CGFloat { get { self[ChatViewportKey.self] } set { self[ChatViewportKey.self] = newValue } }
    var cardsLive: Bool { get { self[CardsLiveKey.self] } set { self[CardsLiveKey.self] = newValue } }
    var cardWords: CardWords { get { self[CardWordsKey.self] } set { self[CardWordsKey.self] = newValue } }
    var cardClock: Date? { get { self[CardClockKey.self] } set { self[CardClockKey.self] = newValue } }
    var foldsOpen: Bool { get { self[FoldsOpenKey.self] } set { self[FoldsOpenKey.self] = newValue } }
}

/// FERB's words folded as FERB.app folds them (`fold` answer: past the chat's height to about half; row: past 8 lines
/// to 3), with "Show all"/"Show less"; a long press copies. Whether he opened it is kept by `key` while the app runs.
public struct RichWords: View {
    let text: AttributedString
    let look: RichLook
    let key: String
    var fold: Fold = .none
    var more = "Show all", less = "Show less"
    var whenFolded: AttributedString? = nil
    var width: CGFloat = 288
    @Environment(\.chatViewport) private var viewport
    @Environment(\.foldsOpen) private var foldsOpen
    @State private var opened = false
    private var open: Bool { opened || foldsOpen }

    public init(_ text: AttributedString, look: RichLook, key: String, fold: Fold = .none, more: String = "Show all",
                less: String = "Show less", whenFolded: AttributedString? = nil, width: CGFloat = 288) {
        self.text = text; self.look = look; self.key = key; self.fold = fold; self.more = more; self.less = less
        self.whenFolded = whenFolded; self.width = width
    }

    private var lineHeight: CGFloat { UIFont.systemFont(ofSize: look.size).lineHeight + 2 }

    public var body: some View {
        let shown = fold == .none || (fold == .answer && viewport <= 0) ? nil
            : FoldRule.lines(fold, total: Int((RichMeasure.height(text, size: look.size, width: width) / lineHeight).rounded()), lineHeight: lineHeight, viewport: viewport)
        VStack(alignment: .leading, spacing: 6) {
            let folded = shown != nil && !open
            Text(text).lineSpacing(2).lineLimit(folded ? shown : nil)
                .textSelection(.enabled)
                // the folded words fade out over their last lines (phonechat.ferb, FoldedText)
                .mask {
                    VStack(spacing: 0) {
                        Rectangle()
                        LinearGradient(colors: [.black, .black.opacity(folded && whenFolded == nil ? 0 : 1)], startPoint: .top, endPoint: .bottom)
                            .frame(height: 40)
                    }
                }
            if folded, let whenFolded { Text(whenFolded).lineSpacing(2) }
            if shown != nil {
                // "Show all" in the words' own ink with its chevron, which turns as it opens (FoldedText)
                Button { withAnimation(KitMotion.move) { opened.toggle() } } label: {
                    HStack(spacing: 5) {
                        Text(open ? less : more)
                        Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold))
                            .rotationEffect(.degrees(open ? 180 : 0))
                    }
                    .font(PhoneInk.label.font)
                    .foregroundStyle(look.ink)
                    .frame(minHeight: 32)
                    .contentShape(Rectangle().inset(by: -6))
                }.buttonStyle(.plain)
            }
        }
    }
}

/// The height of a text's words at a width, in the bubble's type (an estimate of the drawn text's own: what decides
/// FERB.app's fold), kept per text so a redraw never measures again.
enum RichMeasure {
    nonisolated(unsafe) private static let kept = NSCache<NSString, NSNumber>()

    static func height(_ text: AttributedString, size: CGFloat, width: CGFloat) -> CGFloat {
        let words = String(text.characters)
        let key = "\(size)|\(width)|\(words.hashValue)|\(words.count)" as NSString
        if let h = kept.object(forKey: key) { return CGFloat(h.doubleValue) }
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 2
        let h = NSAttributedString(string: words, attributes: [.font: UIFont.systemFont(ofSize: size), .paragraphStyle: style])
            .boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).height
        kept.setObject(NSNumber(value: Double(h)), forKey: key)
        return h
    }
}

/// FERB's bubble around rich words (FERB.app's FerbBubble; the redesign's PhoneFerbBubble): FERB's dark surface, tail at
/// the lower left, 50 points short of the far side. Inside a request's slip the words sit straight on it, with no bubble.
public struct FerbRichBubble<Content: View>: View {
    let content: Content
    var copy = ""
    @Environment(\.inSlip) private var inSlip
    @Environment(\.ferbSurface) private var surface
    public init(copy: String = "", @ViewBuilder content: () -> Content) { self.copy = copy; self.content = content() }
    public var body: some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: PhoneRadius.inner, bottomLeadingRadius: PhoneRadius.tail,
                                           bottomTrailingRadius: PhoneRadius.inner, topTrailingRadius: PhoneRadius.inner, style: .continuous)
        if inSlip {
            VStack(alignment: .leading, spacing: 8) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: 8) { content }
                .padding(.horizontal, 16).padding(.vertical, 11)
                .background(surface, in: shape)
                // swipes to reply and lights up as a quoted message when its row says so (kb APP-1146)
                .modifier(Quotable(shape: shape))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, 50)
        }
    }
}

// MARK: The sites row (APP-700)

/// The sites FERB used (Kit+PhoneChat.swift `PhoneSitesChip`, APP-700, APP-753): the globe (the sites' own icons wait for
/// their engine work), the first site underlined, "+N" in its own small box; one target, on FERB's capsule.
public struct SitesChip: View {
    let sites: [String]
    var onOpen: (String) -> Void
    var onAll: () -> Void
    @Environment(\.ferbSurface) private var surface
    public init(sites: [String], onOpen: @escaping (String) -> Void, onAll: @escaping () -> Void) { self.sites = sites; self.onOpen = onOpen; self.onAll = onAll }
    public var body: some View {
        if let first = sites.first {
            HStack(spacing: 7) {
                Favicon(first, size: 18)
                Text(first).font(.system(size: 14, weight: .medium)).underline().foregroundStyle(.white).lineLimit(1)
                if sites.count > 1 {
                    Text("+\(sites.count - 1)").font(.system(size: 13, weight: .semibold)).monospacedDigit().foregroundStyle(.white)
                        .padding(.horizontal, 6).frame(minHeight: 22)
                        .background(PhoneTone.ferbFill, in: PhoneRadius.shape(6))
                }
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 36)
            .background(surface, in: Capsule())
            .frame(minHeight: PhoneMetric.hitTarget)
            .contentShape(Capsule())
            .onTapGesture { sites.count > 1 ? onAll() : onOpen(first) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(sites.count > 1 ? "Show all \(sites.count) visited sites" : "Open \(first)")
            .accessibilityAddTraits(.isButton)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: Result cards (FERB.app ResultCards.swift)

/// What a card counts down to: its time, and what it says before and once it is due.
public struct CountdownShown: Equatable, Sendable {
    public var at: Date, caption: String, dueCaption: String
    public init(at: Date, caption: String, dueCaption: String) { self.at = at; self.caption = caption; self.dueCaption = dueCaption }
}

/// FERB.app's Countdown.text without "in ": "2h 59m", "3d 4h", "12m", "40s"; "Now" once due.
public func countdownText(to at: Date, now: Date) -> String {
    let s = Int(at.timeIntervalSince(now).rounded(.down))
    if s <= 0 { return "Now" }
    if s < 60 { return "\(s)s" }
    let m = s / 60
    if m < 60 { return "\(m)m" }
    let h = m / 60
    if h < 24 { return "\(h)h \(m % 60)m" }
    return "\(h / 24)d \(h % 24)h"
}

public struct ScheduleShown: Equatable, Sendable {
    public var name: String, rule: String, state: String?, day: String?, time: String?
    public init(name: String, rule: String, state: String?, day: String?, time: String?) { self.name = name; self.rule = rule; self.state = state; self.day = day; self.time = time }
}

/// One result card's words, as the app read them from the card (FERB.app's views by `type`).
public enum ResultShown: Equatable, Sendable {
    case reminder(timer: Bool, title: String, words: String?, due: String?, repeats: Bool, countdown: CountdownShown?, at: Date? = nil)
    case event(meta: String, symbol: String, what: String, day: String?, time: String?, repeats: Bool, rule: String?, changes: [String], countdown: CountdownShown?, at: Date? = nil)
    case note(meta: String, text: String, forgotten: Bool)
    /// `receipt`: the page it paid on (e3 §9a `url`), opened by the lab's Receipt verb.
    case payment(title: String, site: String?, savedCard: String?, amount: String?, receipt: String? = nil)
    case send(initials: String, title: String, verb: String, symbol: String, account: String?)
    case schedules(meta: String, rows: [ScheduleShown])
    /// A booking the worker made (e3 §11a, the redesign's BookingThing): its calendar day, its place, its time with what it
    /// is, its name and address, and Directions to the address when the Mac gave one.
    case booking(place: String, at: Date?, lines: [String], directions: URL?)
    /// A saved secret the owner asked to see (kb GATE-634): its name, where it is kept, and for a login its place.
    case secret(name: String, place: String, shownPlace: String?)
    /// A call the worker made (e3 §11a, FERB.app's SentThing for a call, re.thing.sent "A call"): who it was to as their
    /// initial, what came of it, "Called <who> · what they said".
    case call(initials: String, title: String, line: String?)
    /// A refund the worker asked for (FERB.app's ReceiptThing for a refund, re.thing.paid "A refund"): the amount (or
    /// that it wasn't read), the merchant, where it goes, why; "Their email" opens the page the Mac named.
    case refund(title: String, amount: String?, line: String?, reason: String?, email: URL?)
    /// A comparison (FERB.app's ComparisonThing, re.thing.answers "A comparison"): the answer's table with what was
    /// compared across the top, FERB's pick lit (a column, else a row), the reason under it, and Copy.
    case comparison(header: [String], rows: [[String]], pickColumn: Int?, pickRow: Int?, reason: String?)
    /// A list FERB wrote (FERB.app's ListThing, re.thing.answers "A list"): numbered rows with hairlines, and Copy.
    case list(items: [String])
}

/// One card by its kind, on the phone's white card.
public struct ResultCardView: View {
    let card: ResultShown
    @Environment(\.cardsLive) private var live
    @Environment(\.cardWords) private var words
    @Environment(\.cardClock) private var clock
    @Environment(\.onFerb) private var onFerb
    @Environment(\.inSlip) private var inSlip
    @Environment(\.ferbSurface) private var surface
    @Environment(\.openURL) private var openURL
    private var ink: CardInk { CardInk(onFerb) }
    public init(_ card: ResultShown) { self.card = card }

    public var body: some View {
        // the live card (its Show) is the app's; drawn alone here, kept back
        if case let .secret(name, _, shownPlace) = card {
            SecretCardView(name: name, place: shownPlace, phase: .kept, now: Date())
        } else {
            regular
        }
    }

    /// The redesign's re.phone.results (APP-1192, IC-G9): each result drawn as the thing it is, in its slip: a reminder by
    /// its hour, a timer by the Clock app's orange ring, an event by its calendar day with "Was:" struck through and
    /// "Now:", the schedules with when each runs next, a payment as a receipt (the card by its saved name only,
    /// ORCH-321), a forgotten memory struck through. Undo and Put it back are the app's UndoableCard (IC-G10).
    private var regular: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch card {
            case .secret:
                EmptyView()
            case let .reminder(timer, title, words, due, repeats, countdown, at):
                if timer {
                    timerThing(title, countdown: countdown, at: at)
                } else {
                    HStack(alignment: .center, spacing: 14) {
                        if let hour = (at ?? countdown?.at).map(Self.hour) {
                            Text(hour).font(.system(size: 30, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(ink.primary)
                                .lineLimit(1).minimumScaleFactor(0.6)
                                .frame(width: 84, height: 52).background(tile, in: PhoneRadius.shape(PhoneRadius.chip))
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title).phone(.heading, ink.primary).fixedSize(horizontal: false, vertical: true)
                            if let due { Text(due + (repeats ? " · Repeats" : "")).phone(.note, ink.secondary).fixedSize(horizontal: false, vertical: true) }
                        }
                    }
                    if let words { Text(words).phone(.body, ink.primary).lineSpacing(2) }
                    if let countdown, live { countdownView(countdown) }
                }
            case let .event(m, symbol, what, day, time, repeats, rule, changes, countdown, at):
                if symbol == "timer" {
                    timerThing(what, countdown: countdown, at: at)
                } else {
                    HStack(spacing: 14) {
                        if let at { DayTile(day: Self.weekday(at), date: Self.date(at)) }
                        VStack(alignment: .leading, spacing: 2) {
                            if at == nil { meta(symbol, m) }
                            Text(what).phone(.heading, ink.primary).fixedSize(horizontal: false, vertical: true)
                            if let when = [day, time].compactMap({ $0 }).joined(separator: " at ").nilIfEmpty {
                                Text(when).phone(.note, ink.secondary)
                            }
                            if let rule { Text(rule).phone(.note, ink.secondary) }
                        }
                    }
                    if !changes.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(changes, id: \.self) { line in
                                if let colon = line.range(of: ": "), line.hasPrefix("Was") || line.hasPrefix("Instructions were") {
                                    (Text(line[..<colon.upperBound]).fontWeight(.semibold).foregroundColor(ink.secondary)
                                        + Text(line[colon.upperBound...]).foregroundColor(ink.secondary).strikethrough())
                                        .lineLimit(3)
                                } else if let colon = line.range(of: ": ") {
                                    (Text(line[..<colon.upperBound]).fontWeight(.semibold).foregroundColor(ink.primary)
                                        + Text(line[colon.upperBound...]).foregroundColor(ink.primary))
                                        .lineLimit(3)
                                } else {
                                    Text(line).foregroundColor(ink.secondary).lineLimit(3)
                                }
                            }
                        }
                        .font(PhoneInk.note.font)
                    }
                    if let countdown, live { countdownView(countdown) }
                }
            case let .note(m, text, forgotten):
                Text(m).phone(.caption, ink.secondary)
                Text(text).phone(.strong, forgotten ? ink.secondary : ink.primary).strikethrough(forgotten, color: ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            case let .payment(title, site, savedCard, amount, receipt):
                HStack(alignment: .firstTextBaseline) {
                    Text(amount ?? "Amount not read").font(.system(size: amount == nil ? 17 : 34, weight: .semibold, design: .rounded))
                        .monospacedDigit().foregroundStyle(amount == nil ? ink.secondary : ink.primary).lineLimit(1).minimumScaleFactor(0.6)
                    Spacer()
                    Text("Paid").phone(.caption, Lamp.green)
                }
                VStack(alignment: .leading, spacing: 6) {
                    receiptLine("To", title)
                    if let site { receiptLine("On", site) }
                    if let savedCard { receiptLine("Card", savedCard) }
                    receiptLine("Asked", "You approved")
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(tile, in: PhoneRadius.shape(PhoneRadius.chip))
                // the lab's ReceiptThing verb: the page it paid on, only when the Mac named one
                if let receipt, let url = URL(string: receipt) {
                    HStack { VerbPill("Receipt", look: .main) { openURL(url) }; Spacer(minLength: 0) }
                }
            case let .send(initials, title, verb, symbol, account):
                HStack(alignment: .top, spacing: 12) {
                    Text(initials).phone(.label, ink.primary).frame(width: 44, height: 44).background(ink.fill, in: Circle())
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title).phone(.strong, ink.primary).lineLimit(2)
                        HStack(spacing: 6) { Image(systemName: symbol).font(.system(size: 12)).foregroundStyle(ink.secondary); Text(verb).phone(.note, ink.secondary).lineLimit(1) }
                        if let account { Text("From " + account).phone(.note, ink.faint) }
                    }
                }
            case let .call(initials, title, line):
                HStack(spacing: 14) {
                    Text(initials).font(.system(size: 20, weight: .semibold, design: .rounded)).foregroundStyle(ink.primary)
                        .frame(width: 52, height: 52).background(tile, in: Circle())
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).phone(.heading, ink.primary).fixedSize(horizontal: false, vertical: true)
                        if let line { Text(line).phone(.note, ink.secondary).fixedSize(horizontal: false, vertical: true) }
                    }
                }
            case let .refund(title, amount, line, reason, email):
                HStack(spacing: 14) {
                    Text(amount ?? "Amount not read").font(.system(size: amount == nil ? 12 : 20, weight: .semibold, design: .rounded))
                        .monospacedDigit().foregroundStyle(amount == nil ? ink.secondary : ink.primary)
                        .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.6).padding(.horizontal, 6)
                        .frame(width: 84, height: 52).background(tile, in: PhoneRadius.shape(PhoneRadius.chip))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).phone(.heading, ink.primary).fixedSize(horizontal: false, vertical: true)
                        ForEach([line, reason].compactMap { $0 }, id: \.self) {
                            Text($0).phone(.note, ink.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                if let email {
                    HStack { VerbPill(words.theirEmail, look: .main) { openURL(email) }; Spacer(minLength: 0) }
                }
            case let .comparison(header, rows, pickColumn, pickRow, reason):
                if !header.isEmpty { comparison(header, rows, pickColumn, pickRow) }
                if let reason { Text(reason).phone(.note, ink.secondary).fixedSize(horizontal: false, vertical: true) }
                if live, !header.isEmpty {
                    HStack {
                        Spacer(minLength: 0)
                        VerbPill(words.copy, look: .quiet) {
                            UIPasteboard.general.string = ([header] + rows).map { $0.joined(separator: "\t") }.joined(separator: "\n")
                        }
                    }
                }
            case let .list(items):
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                        if index > 0 { Rectangle().fill(ink.primary.opacity(0.1)).frame(height: 1) }
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text("\(index + 1)").phone(.caption, ink.faint).monospacedDigit().frame(width: 14, alignment: .trailing)
                            Text(item).phone(.body, ink.primary).fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 8)
                    }
                }
                if live {
                    HStack {
                        Spacer(minLength: 0)
                        VerbPill(words.copy, look: .quiet) {
                            UIPasteboard.general.string = items.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
                        }
                    }
                }
            case let .booking(place, at, lines, directions):
                HStack(spacing: 14) {
                    if let at { DayTile(day: Self.weekday(at), date: Self.date(at)) }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(place).phone(.heading, ink.primary).fixedSize(horizontal: false, vertical: true)
                        ForEach(lines, id: \.self) { Text($0).phone(.note, ink.secondary).fixedSize(horizontal: false, vertical: true) }
                    }
                }
                if let directions {
                    HStack { VerbPill(words.directions, look: .main) { openURL(directions) }; Spacer(minLength: 0) }
                }
            case let .schedules(m, rows):
                Text(m).phone(.caption, ink.secondary)
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { index, r in
                        if index > 0 { Rectangle().fill(ink.primary.opacity(0.1)).frame(height: 1) }
                        HStack(alignment: .center, spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(r.name).phone(.strong, ink.primary)
                                Text(r.rule + (r.state.map { " · " + $0 } ?? "")).phone(.note, ink.secondary)
                            }
                            Spacer(minLength: 8)
                            if let next = [r.day, r.time].compactMap({ $0 }).joined(separator: " ").nilIfEmpty {
                                VStack(alignment: .trailing, spacing: 2) {
                                    Text("Next").phone(.caption, ink.secondary)
                                    Text(next).phone(.caption, ink.primary).monospacedDigit()
                                }
                            }
                        }
                        .padding(.vertical, 10)
                    }
                }
            }
        }
        .padding(inSlip ? (bare ? 0 : 14) : 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        // in a slip the thing sits on a quieter box of the slip's own surface (a booking straight on it, as the lab's
        // BookingThing); alone it is FERB's card
        .background(inSlip ? AnyShapeStyle(bare ? Color.clear : PhoneTone.ferbFill.opacity(0.6)) : AnyShapeStyle(onFerb ? surface : ink.card),
                    in: PhoneRadius.shape(inSlip ? PhoneRadius.chip : PhoneRadius.card))
        .accessibilityElement(children: .combine)
    }

    /// A thing the lab draws straight on its slip, with no box of its own (BookingThing, and the worker's other things
    /// drawn the same way: a call, a refund, a comparison, a list).
    private var bare: Bool {
        switch card {
        case .booking, .call, .refund, .comparison, .list: return true
        default: return false
        }
    }

    /// The lab's `Comparison` at the phone's width: the row names down the side (64 wide), what was compared across the
    /// top, FERB's pick lit on a soft fill, hairlines between the rows; a cell too long for its column shrinks a little,
    /// then ends in "…".
    private func comparison(_ header: [String], _ rows: [[String]], _ pickColumn: Int?, _ pickRow: Int?) -> some View {
        let height: CGFloat = 30
        let columns = max(header.count - 1, 0)
        return HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text(header.first ?? "").phone(.caption, ink.faint).lineLimit(1).frame(height: height, alignment: .leading)
                ForEach(Array(rows.enumerated()), id: \.offset) { r, row in
                    Text(row.first ?? "").phone(.caption, r == pickRow ? ink.primary : ink.faint).lineLimit(1).minimumScaleFactor(0.8)
                        .frame(height: height, alignment: .leading)
                }
            }
            .frame(width: 64, alignment: .leading)
            ForEach(0..<columns, id: \.self) { c in
                let picked = c + 1 == pickColumn
                VStack(alignment: .leading, spacing: 0) {
                    Text(header[c + 1]).phone(.label, picked ? ink.primary : ink.secondary).lineLimit(1).minimumScaleFactor(0.8)
                        .frame(height: height, alignment: .leading)
                    ForEach(Array(rows.enumerated()), id: \.offset) { r, row in
                        Text(c + 1 < row.count ? row[c + 1] : "").phone(.note, picked || r == pickRow ? ink.primary : ink.secondary)
                            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                            .frame(height: height, alignment: .leading)
                    }
                }
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(picked ? tile : AnyShapeStyle(Color.clear), in: PhoneRadius.shape(10))
            }
        }
        .background(alignment: .top) {
            VStack(spacing: 0) {
                Color.clear.frame(height: height)
                ForEach(rows.indices, id: \.self) { r in
                    Rectangle().fill(ink.primary.opacity(0.1)).frame(height: 1)
                    Color.clear.frame(height: height - 1)
                        .background(r == pickRow ? tile : AnyShapeStyle(Color.clear), in: PhoneRadius.shape(6))
                }
            }
        }
    }

    /// The tile a thing's face sits on: FERB's fill on its dark surface, the card's fill on the white card.
    private var tile: AnyShapeStyle { onFerb || inSlip ? AnyShapeStyle(PhoneTone.ferbFill) : AnyShapeStyle(ink.fill) }

    /// The redesign's `TimerThing`: the Clock app's orange ring with steady digits, "Done" in the full ring once due
    /// (APP-762, APP-763). The ring drains only when the timer's length is known (waiting on the Mac's card, IC-G9).
    private func timerThing(_ name: String, countdown: CountdownShown?, at: Date?) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let now = clock ?? ctx.date
            let end = countdown?.at ?? at
            let done = end.map { $0 <= now } ?? false
            HStack(spacing: 16) {
                ZStack {
                    Circle().stroke(Lamps.orange.opacity(0.25), lineWidth: 4)
                    Circle().stroke(Lamps.orange, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    Text(done ? "Done" : end.map { Self.left($0, now: now) } ?? "")
                        .font(.system(size: done ? 15 : 17, weight: .semibold, design: .rounded)).monospacedDigit()
                        .foregroundStyle(done ? Lamps.orange : ink.primary)
                        // an hour or more ("1:00:00") stays one line inside the ring
                        .lineLimit(1).minimumScaleFactor(0.6).padding(.horizontal, 7)
                }
                .frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).phone(.heading, ink.primary).fixedSize(horizontal: false, vertical: true)
                    if let end { Text((done ? "Done at " : "Rings at ") + Self.clockWords(end)).phone(.note, ink.secondary) }
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func receiptLine(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label).phone(.caption, ink.secondary).frame(width: 52, alignment: .leading)
            Text(value).phone(.note, ink.primary)
        }
    }

    static func hour(_ d: Date) -> String {
        let c = Calendar.current.dateComponents([.hour, .minute], from: d)
        let h = (c.hour ?? 0) % 12
        return String(format: "%d:%02d", h == 0 ? 12 : h, c.minute ?? 0)
    }
    static func weekday(_ d: Date) -> String { d.formatted(.dateTime.weekday(.abbreviated)).uppercased() }
    static func date(_ d: Date) -> String { String(Calendar.current.component(.day, from: d)) }
    static func clockWords(_ d: Date) -> String { d.formatted(date: .omitted, time: .shortened) }
    /// "3:12" (minutes and seconds) under an hour, "1:05:00" past it.
    static func left(_ end: Date, now: Date) -> String {
        let s = max(0, Int(end.timeIntervalSince(now).rounded(.up)))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }

    private func meta(_ symbol: String, _ text: String, timer: Bool = false) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 12, weight: .semibold))
            Text(text)
        }
        .font(PhoneInk.caption.font)
        .foregroundStyle(timer ? Lamps.orange : ink.secondary)
    }

    private func chips<C: View>(@ViewBuilder _ c: () -> C) -> some View { ChipFlow(spacing: 6) { c() } }

    /// Kit+PhoneChat.swift `InfoChip`: a day, a time, "Repeats", a site.
    private func chip(_ symbol: String?, _ text: String) -> some View {
        HStack(spacing: 5) {
            if let symbol { Image(systemName: symbol).font(.system(size: 12, weight: .medium)) }
            Text(text).lineLimit(1)
        }
        .font(.system(size: 14, weight: .medium))
        .foregroundStyle(ink.primary)
        .padding(.horizontal, 10).frame(minHeight: 28).background(ink.fill, in: Capsule())
    }

    private var repeatsBadge: some View { chip("repeat", "Repeats") }

    private func countdownView(_ c: CountdownShown) -> some View {
        TimelineView(.periodic(from: .now, by: 30)) { ctx in
            let now = clock ?? ctx.date
            HStack(alignment: .lastTextBaseline, spacing: 8) {
                Text(countdownText(to: c.at, now: now)).font(.system(size: 24, weight: .semibold, design: .rounded)).foregroundStyle(ink.primary).monospacedDigit()
                Text(c.at <= now ? c.dueCaption : c.caption).phone(.note, ink.secondary)
            }
        }
    }
}

// MARK: The work row and a task's short view (FERB.app ChatBody.swift WorkRowView, TaskActivityBubble.swift)

/// One running task as the work row shows it; `picture` its live picture while one is shown (in memory only).
public struct WorkTask: Equatable, Identifiable {
    public var id: String, title: String, line: String, waiting: Bool, paused: Bool
    public var picture: UIImage?
    public init(id: String, title: String, line: String, waiting: Bool = false, paused: Bool = false, picture: UIImage? = nil) {
        self.id = id; self.title = title; self.line = line; self.waiting = waiting; self.paused = paused; self.picture = picture
    }
}

/// The row's words (FERB.app's WorkRowWords): "1 active task" … "1 active task · 1 paused · 1 kept going"; no time.
public struct WorkWords: Equatable, Sendable {
    public var text: String
    public static func of(active: Int, paused: Int, kept: Int) -> WorkWords {
        func tasks(_ n: Int) -> String { n == 1 ? "task" : "tasks" }
        var parts: [String] = []
        if active > 0 { parts.append("\(active) active \(tasks(active))") }
        if paused > 0 { parts.append(active > 0 ? "\(paused) paused" : "\(paused) paused \(tasks(paused))") }
        if kept > 0 { parts.append("\(kept) kept going") }
        return WorkWords(text: parts.joined(separator: " · "))
    }
}

/// The work row (Kit+PhoneChat.swift `PhoneWorkRow`; FERB.app's WorkRowView): on FERB's dark capsule so it reads on every
/// sky, the round pictures of the first two tasks (their amber ring and dot, APP-900), the count in words with the spinner
/// after it (what is paused in soft blue, nothing turning when only paused work is left; no time, APP-1156), and View
/// tasks, 44 points to hit. No "+N" (the owner, 2026-12-05, APP-1229: "also no +N, why its there??? i just meant click on
/// 'View tasks' goes to the Tasks tab and the preview bubble opens its view/list"): a picture opens its task's short view
/// or, with several running, the list of them all; the count in words says how many run.
// decision: APP-1229
public struct ActiveWorkRow: View {
    let words: WorkWords
    let running: Bool
    let tasks: [WorkTask]
    var onPicture: (WorkTask) -> Void
    var onViewTasks: () -> Void
    var viewTasks = "View tasks"
    @Environment(\.ferbSurface) private var surface

    public init(words: WorkWords, running: Bool, tasks: [WorkTask], viewTasks: String = "View tasks",
                onPicture: @escaping (WorkTask) -> Void, onViewTasks: @escaping () -> Void) {
        self.words = words; self.running = running; self.tasks = tasks; self.viewTasks = viewTasks
        self.onPicture = onPicture; self.onViewTasks = onViewTasks
    }

    public var body: some View {
        HStack(spacing: 10) {
            if !tasks.isEmpty {
                HStack(spacing: -8) {
                    ForEach(tasks.prefix(2)) { t in
                        Button { onPicture(t) } label: { RoundPicture(task: t, size: PhoneMetric.previewCircle) }.buttonStyle(.plain)
                            .accessibilityLabel("Live preview of \(t.title)")
                    }
                }
            }
            if !running {
                Image(systemName: "pause.circle").font(.system(size: 15, weight: .medium)).foregroundStyle(PhoneTone.onFerbDim)
            }
            HStack(spacing: 6) {
                countWords.font(PhoneInk.note.font).lineLimit(1)
                if running { Spin(size: 11, color: PhoneTone.onFerbDim) }
            }
            .layoutPriority(-1)
            Spacer(minLength: 4)
            Button(action: onViewTasks) { Text(viewTasks).phone(.label, .white).fixedSize().frame(minHeight: PhoneMetric.hitTarget).contentShape(Rectangle()) }
                .buttonStyle(.plain)
        }
        .padding(.leading, tasks.isEmpty ? 14 : 7)
        .padding(.trailing, 14)
        .frame(minHeight: PhoneMetric.hitTarget)
        .background(surface, in: Capsule())
    }

    /// The count in FERB's dim ink, with what is paused in soft blue: the word does the work, nothing moves.
    private var countWords: Text {
        let pieces = words.text.components(separatedBy: " · ")
        return pieces.enumerated().reduce(Text("")) { line, item in
            line + Text((item.offset > 0 ? " · " : "") + item.element)
                .foregroundColor(item.element.contains("paused") ? CardTint.updated.phoneAccent : PhoneTone.onFerbDim)
        }
    }
}

/// Every running task, as the work row's picture opens them over the chat when more than one runs (APP-1229; FERB.app's
/// list of the other tasks, TaskActivityBubble.otherTasks): rows straight on the sheet, a hairline between each two, each
/// its round live picture, its name, what it does now (amber while it waits for him; nothing yet for a task started
/// elsewhere) and the chevron; a tap opens its short view.
// decision: APP-1229
public struct RunningTasksList: View {
    let tasks: [WorkTask]
    var onTask: (WorkTask) -> Void

    public init(tasks: [WorkTask], onTask: @escaping (WorkTask) -> Void) {
        self.tasks = tasks
        self.onTask = onTask
    }

    public var body: some View {
        RowStack(inset: 44) {
            ForEach(tasks) { t in
                HStack(spacing: 14) {
                    RoundPicture(task: t, size: PhoneMetric.previewCircle)
                        .accessibilityLabel("Live preview of \(t.title)")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t.title).phone(.strong, PhoneTone.onPaper).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        if !t.line.isEmpty {
                            Text(t.line).phone(.note, t.waiting ? PhoneTone.amberOnPaper : PhoneTone.onPaperDim).lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 8)
                    RowOpens()
                }
                .padding(.vertical, 8)
                .frame(minHeight: 56)
                .contentShape(Rectangle())
                .pressable({ onTask(t) })
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("running-task")
            }
        }
    }
}

/// A task's round live picture (Progress.swift `PreviewCircle` at the phone's 30): its amber ring and dot; before the
/// first frame a black disc with a small spinner.
public struct RoundPicture: View {
    let task: WorkTask
    let size: CGFloat
    public init(task: WorkTask, size: CGFloat) { self.task = task; self.size = size }
    public var body: some View { LiveCircle(picture: task.picture, size: size) }
}

/// A task's short view (FERB.app's TaskShortView; the redesign's phonemore.sheet.task): its larger picture on the
/// paper's grey (or why there is none), what it is doing now with the spinner after it (amber while it waits for him),
/// its steps and count, Watch live and Stop. Stop is red words on a pale red wash and says it is at work while the Mac
/// stops the task.
public struct TaskShortView: View {
    let task: WorkTask
    var empty: String?
    var onWatch: (() -> Void)?
    var onStop: (() -> Void)?
    /// Draws the larger picture out of screenshots (the app's screenshot shield, as Watch live's frame).
    var shield: (AnyView) -> AnyView = { $0 }
    var stopping: Bool
    var done: Int?
    var total: Int?
    var count: (Int, Int) -> String
    /// The Mac confirmed the stop: "Stopped" with its tick, then the sheet folds.
    var stopped: Bool
    var words: StopWords
    var watchTitle: String
    /// The open question's words while the task asks him (its sheet's title is then "FERB has a question").
    var question: String?
    /// Stop asks first, in the sheet itself (phonemore.sheet.task): "Stop this task?" with Keep going beside it.
    @State private var asking: Bool
    public init(task: WorkTask, empty: String?, onWatch: (() -> Void)?, onStop: (() -> Void)?, shield: @escaping (AnyView) -> AnyView = { $0 },
                stopping: Bool = false, stopped: Bool = false, asking: Bool = false, done: Int? = nil, total: Int? = nil,
                count: @escaping (Int, Int) -> String = { "\($0) of \($1)" }, words: StopWords = StopWords(), watchTitle: String = "Watch live",
                question: String? = nil) {
        self.question = question
        self.task = task; self.empty = empty; self.onWatch = onWatch; self.onStop = onStop; self.shield = shield
        self.stopping = stopping; self.stopped = stopped; self.done = done; self.total = total; self.count = count
        self.words = words; self.watchTitle = watchTitle
        _asking = State(initialValue: asking)
    }
    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ZStack {
                PhoneRadius.shape(PhoneRadius.inner).fill(PhoneTone.paperFill)
                if let p = task.picture {
                    shield(AnyView(Image(uiImage: p).resizable().scaledToFit()))
                        .clipShape(PhoneRadius.shape(PhoneRadius.inner - 6)).padding(6)
                        .opacity(stopped ? 0.5 : 1)
                } else if let empty {
                    Text(empty).phone(.note, PhoneTone.onPaperDim).multilineTextAlignment(.center).padding(.horizontal, 24)
                } else if !stopped {
                    // before the first picture: a calm line and the spinner where the picture will be (phonemore.sheet.task)
                    PaperLoader(words.firstPicture)
                }
            }
            .aspectRatio(16 / 10, contentMode: .fit)
            VStack(alignment: .leading, spacing: 8) {
                if stopped {
                    Text(words.stoppedLine).phone(.body, .black)
                    Text(words.stoppedNote).phone(.note, PhoneTone.onPaperDim).fixedSize(horizontal: false, vertical: true)
                } else if stopping {
                    HStack(spacing: 7) { Text(words.stoppingLine).phone(.body, .black); Spin(size: 12, color: .black) }
                } else if task.waiting {
                    // it asks him: the question in strong black, then where to answer it, in amber
                    if let question, !question.isEmpty {
                        Text(question).phone(.strong, .black).fixedSize(horizontal: false, vertical: true)
                    }
                    Text(words.waitingAnswer).phone(.note, PhoneTone.amberOnPaper).fixedSize(horizontal: false, vertical: true)
                } else if !task.line.isEmpty {
                    HStack(spacing: 7) {
                        Text(task.line).phone(.body, .black).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        if !task.paused { Spin(size: 12, color: .black) }
                    }
                }
                if let done, let total, total > 1 {
                    HStack(spacing: 10) {
                        PaperStepTrack(states: PaperStepTrack.states(done: done, total: total, stopped: stopped)).frame(width: 60)
                        Text(stopped ? words.doneCount(done, total) : count(min(done + 1, total), total))
                            .phone(.caption, PhoneTone.onPaperDim).monospacedDigit()
                    }
                }
            }
            .accessibilityElement(children: .combine)
            Group {
                if stopped {
                    PhonePill(words.stop, look: .grey, phase: .done(words.stopped))
                } else if stopping {
                    PhonePill(words.stop, look: .red, phase: .working(words.stopping))
                } else if asking {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(words.ask).phone(.note, PhoneTone.onPaperDim).fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 10) {
                            PhonePill(words.keep, look: .grey) { asking = false }
                            PhonePill(words.yes, symbol: "stop.fill", look: .red, action: onStop.map { f in { asking = false; f() } })
                        }
                    }
                    .transition(.opacity)
                } else {
                    HStack(spacing: 10) {
                        PhonePill(watchTitle, symbol: "eye", look: .grey, action: onWatch)
                        PhonePill(words.stop, symbol: "stop.fill", look: .red, action: onStop.map { _ in { asking = true } })
                    }
                }
            }
            .animation(KitMotion.move, value: asking)
            .sensoryFeedback(.warning, trigger: asking) { _, new in new }
            .sensoryFeedback(.success, trigger: stopped) { _, new in new }
        }
    }
}

/// The words of a task's Stop on the phones (phonemore.sheet.task, phonemore.live): Stop asks first, then says it is at
/// work and that it stopped. The app passes the catalog's (task_stop_ask, task_keep_going, task_stop_yes, task_stopping,
/// slip_stopped, live_stop).
public struct StopWords: Sendable {
    public var stop: String, ask: String, keep: String, yes: String, stopping: String, stopped: String
    /// The short view's lines (phonemore.sheet.task): while it stops, once it stopped, before the first picture, while it
    /// asks him, and the stopped count.
    public var stoppingLine: String, stoppedLine: String, stoppedNote: String, firstPicture: String, waitingAnswer: String
    public var doneCount: @Sendable (Int, Int) -> String
    public init(stop: String = "Stop", ask: String = "Stop this task? What FERB found so far stays in the chat.", keep: String = "Keep going",
                yes: String = "Stop task", stopping: String = "Stopping", stopped: String = "Stopped",
                stoppingLine: String = "Stopping on your Mac", stoppedLine: String = "Stopped.",
                stoppedNote: String = "What FERB found so far stays in the chat.", firstPicture: String = "Waiting for the first picture…",
                waitingAnswer: String = "Waiting for your answer in the chat",
                doneCount: @escaping @Sendable (Int, Int) -> String = { "\($0) of \($1) done" }) {
        self.stop = stop; self.ask = ask; self.keep = keep; self.yes = yes; self.stopping = stopping; self.stopped = stopped
        self.stoppingLine = stoppingLine; self.stoppedLine = stoppedLine; self.stoppedNote = stoppedNote; self.firstPicture = firstPicture
        self.waitingAnswer = waitingAnswer; self.doneCount = doneCount
    }
}


/// Chips laid out left to right, wrapping to the next line (FERB.app's FlowRow).
struct ChipFlow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0, height: rows.last.map { $0.y + $0.height } ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for i in row.items {
                let size = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: bounds.minY + row.y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
        }
    }

    private struct Row { var items: [Int] = []; var y: CGFloat = 0; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows = [Row()]
        for i in subviews.indices {
            let size = subviews[i].sizeThatFits(.unspecified)
            if !rows[rows.count - 1].items.isEmpty && rows[rows.count - 1].width + spacing + size.width > width {
                let last = rows[rows.count - 1]
                rows.append(Row(y: last.y + last.height + spacing))
            }
            rows[rows.count - 1].width += (rows[rows.count - 1].items.isEmpty ? 0 : spacing) + size.width
            rows[rows.count - 1].height = max(rows[rows.count - 1].height, size.height)
            rows[rows.count - 1].items.append(i)
        }
        return rows.filter { !$0.items.isEmpty }
    }
}

// MARK: The card of a request in parts (kb PHN-737; FERB.app's TurnCardView)

/// What colours the card as a whole (FERB.app's surfaceTint): amber while it asks, red when a part failed, blue when updated or paused.
public enum CardTint: Sendable { case none, asking, failed, updated
    var color: Color? {
        switch self {
        case .none: return nil
        case .asking: return Color(hex: 0xFFB020)
        case .failed: return Color(hex: 0xE5281B)
        case .updated: return Color(hex: 0x3B82F6)
        }
    }
}

/// The card as FERB.app draws it (the owner: "see these box cut outs for rows, see hte mac ones … so clean while
/// running adn after too. please make it clean liek mac"): one card on FERB's surface, no fill behind any part, no
/// buttons. A running or waiting part is one line: a thin spinner or a small hollow circle, its label, its state words
/// in the quieter ink (each of the two at most half the line when both are long, cut with "…"), its own picture at the
/// far right. Under a waiting part, the steps it waits on that no part answers are compact lines (FERB.app's
/// ChecklistLineView under a waiting CardRowView, APP-895): their marks under the part's label, a smaller label that
/// keeps the line before its state words do, and the step's own picture while it runs, once per step. A part that ended
/// is its label as a small heading with its answer under it, hairlines between them; the footer is the done line in bold
/// with code's lines after it. A tap on a running part with no picture opens its task's short view (Watch live and Stop
/// are there).
public struct PartsCard: View {
    let headline: String
    let progress: String
    let parts: [PlanPart]
    var tint: CardTint = .none
    var status: String?
    var footer: String?
    var footerLines: [String] = []
    var watching: [Bool] = []
    var pictures: [UIImage?] = []
    var onPicture: ((Int) -> Void)?
    var onPart: ((Int) -> Void)?
    /// Per part, per step under it (`PlanPart.sub`): whether that step shows its own picture, the picture, and its tap.
    var subWatching: [[Bool]] = []
    var subPictures: [[UIImage?]] = []
    var onSubPicture: ((Int, Int) -> Void)?
    var more = "Show more", less = "Show less"
    @Environment(\.onFerb) private var onFerb

    public init(headline: String, progress: String, parts: [PlanPart], tint: CardTint = .none, status: String? = nil, footer: String? = nil,
                footerLines: [String] = [], watching: [Bool] = [], pictures: [UIImage?] = [], onPicture: ((Int) -> Void)? = nil,
                onPart: ((Int) -> Void)? = nil, subWatching: [[Bool]] = [], subPictures: [[UIImage?]] = [],
                onSubPicture: ((Int, Int) -> Void)? = nil, more: String = "Show more", less: String = "Show less") {
        self.headline = headline; self.progress = progress; self.parts = parts; self.tint = tint; self.status = status; self.footer = footer
        self.footerLines = footerLines; self.watching = watching; self.pictures = pictures; self.onPicture = onPicture; self.onPart = onPart
        self.subWatching = subWatching; self.subPictures = subPictures; self.onSubPicture = onSubPicture
        self.more = more; self.less = less
    }

    /// The nested steps' column (FERB.app's feeder lines sit at the row's own text edge): the part's label starts after
    /// its padding, its 14-point mark and the 8 between them.
    static let subIndent: CGFloat = 14 + 14 + 8
    /// FERB.app's RowSpinner draws its 9-point circle with a 1.4 line; the card here is drawn about 1.2 times its size.
    static let spinnerWidth: CGFloat = 1.7

    private static func live(_ k: MarkKind) -> Bool { k == .running || k == .waiting }

    public var body: some View {
        let ink = CardInk(onFerb)
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(headline).phone(.label, ink.secondary).lineLimit(1)
                Spacer(minLength: 8)
                Text(progress).phone(.status, ink.secondary).monospacedDigit()
            }
            .padding(.horizontal, 14).padding(.top, 6).padding(.bottom, 4)
            ForEach(Array(parts.enumerated()), id: \.offset) { i, p in
                if Self.live(p.kind) {
                    let watch = i < watching.count && watching[i]
                    line(p, ink, picture: watch ? .some(i < pictures.count ? pictures[i] : nil) : nil, index: i)
                    if !p.sub.isEmpty {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(p.sub.enumerated()), id: \.offset) { j, s in
                                let w = i < subWatching.count && j < subWatching[i].count && subWatching[i][j]
                                let pic = i < subPictures.count && j < subPictures[i].count ? subPictures[i][j] : nil
                                subLine(s, ink, picture: w ? .some(pic) : nil) { onSubPicture?(i, j) }
                            }
                        }
                        .padding(.leading, Self.subIndent).padding(.trailing, 14).padding(.bottom, 4)
                    }
                } else {
                    if i > 0 && !Self.live(parts[i - 1].kind) { hairline(ink) }
                    ended(p, ink)
                }
            }
            if let status {
                hairline(ink)
                Text(status).phone(.status, ink.secondary).lineLimit(1).padding(.horizontal, 14).padding(.top, 6).padding(.bottom, 2)
            }
            if footer != nil || !footerLines.isEmpty {
                hairline(ink)
                (Text(footer ?? "").fontWeight(.semibold).foregroundColor(ink.primary)
                 + Text((footer != nil && !footerLines.isEmpty ? "   " : "") + footerLines.joined(separator: "   ")).foregroundColor(ink.secondary))
                    .font(.system(size: 14))
                    .padding(.horizontal, 14).padding(.top, 8).padding(.bottom, 4)
            }
        }
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ink.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay { if let c = tint.color { RoundedRectangle(cornerRadius: 22, style: .continuous).fill(c.opacity(0.14)).allowsHitTesting(false) } }
    }

    private func hairline(_ ink: CardInk) -> some View { Rectangle().fill(ink.line).frame(height: 1).padding(.horizontal, 14) }

    @ViewBuilder private func line(_ p: PlanPart, _ ink: CardInk, picture: UIImage??, index: Int?) -> some View {
        let waiting = p.kind == .waiting
        HStack(spacing: 8) {
            Group {
                if waiting { Circle().stroke(ink.faint, lineWidth: 1.2).frame(width: 10, height: 10) }
                else { RunningArc(color: ink.secondary, width: Self.spinnerWidth).padding(1) }
            }
            .frame(width: 14, height: 14)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { label(p, ink, waiting).fixedSize(); words(p, ink).fixedSize() }
                HStack(spacing: 8) { label(p, ink, waiting); words(p, ink) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let picture {
                Button { if let index { onPicture?(index) } } label: {
                    Group { if let image = picture { Image(uiImage: image).resizable().scaledToFill() } else { Ink.darkFill } }
                        .frame(width: 24, height: 24).clipShape(Circle())
                        .overlay(Circle().stroke(Ink.amber.opacity(0.65), lineWidth: 1))
                }
                .buttonStyle(.plain).accessibilityLabel("Live preview of \(p.title)")
            }
        }
        .padding(.leading, 14).padding(.trailing, 14).padding(.vertical, 3)
        .frame(minHeight: 34)
        .contentShape(Rectangle())
        .onTapGesture { if picture == nil, let index { onPart?(index) } }
        .accessibilityElement(children: .combine)
    }

    /// A step under a waiting part (FERB.app's ChecklistLineView): its small mark, its label (semibold while it runs,
    /// greyed once done) that keeps the line before its state words do, those words, and its picture while it runs.
    private func subLine(_ p: PlanPart, _ ink: CardInk, picture: UIImage??, onPicture: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            subMark(p.kind, ink).frame(width: 14, height: 14)
            Text(p.title).phone(p.kind == .running ? .label : .note,
                                p.kind == .done ? ink.faint : p.kind == .running || p.kind == .asking ? ink.primary : ink.secondary)
                .lineLimit(1).truncationMode(.tail).layoutPriority(1)
            if let d = p.detail, !d.isEmpty {
                Text(d).phone(.note, p.kind == .asking ? ink.amberText : p.kind == .failed ? ink.red : ink.secondary)
                    .lineLimit(1).truncationMode(.tail)
            }
            Spacer(minLength: 0)
            if let picture {
                Button(action: onPicture) {
                    Group { if let image = picture { Image(uiImage: image).resizable().scaledToFill() } else { Ink.darkFill } }
                        .frame(width: 24, height: 24).clipShape(Circle())
                        .overlay(Circle().stroke(Ink.amber.opacity(0.65), lineWidth: 1))
                }
                .buttonStyle(.plain).accessibilityLabel("Live preview of \(p.title)")
            }
        }
        .padding(.vertical, 1)
        .frame(minHeight: 26)
        .accessibilityElement(children: .combine)
    }

    /// FERB.app's checklist marks at the phone's size: a check, the turning arc, a hollow circle, a question, a cross.
    @ViewBuilder private func subMark(_ k: MarkKind, _ ink: CardInk) -> some View {
        switch k {
        case .done: Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(ink.secondary)
        case .running: RunningArc(color: ink.secondary, width: Self.spinnerWidth).padding(1)
        case .waiting: Circle().stroke(ink.faint, lineWidth: 1.2).frame(width: 10, height: 10)
        case .asking: Image(systemName: "questionmark.circle.fill").font(.system(size: 10)).foregroundStyle(Ink.amber)
        case .failed: Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(ink.red)
        }
    }

    private func label(_ p: PlanPart, _ ink: CardInk, _ waiting: Bool) -> some View {
        Text(p.title).phone(waiting ? .body : .strong, waiting ? ink.secondary : ink.primary).lineLimit(1)
    }

    @ViewBuilder private func words(_ p: PlanPart, _ ink: CardInk) -> some View {
        if let d = p.detail, !d.isEmpty { Text(d).phone(.note, p.tone.color(onFerb)).lineLimit(1) }
    }

    private func ended(_ p: PlanPart, _ ink: CardInk) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(p.title).phone(.label, ink.secondary).lineLimit(2)
                if p.updated {
                    Text("UPDATED").font(.system(size: 10, weight: .bold)).tracking(0.5).foregroundStyle(.white)
                        .padding(.horizontal, 5).background(ink.link, in: RoundedRectangle(cornerRadius: 4))
                }
            }
            if let d = p.detail { Text(d).phone(.body, p.tone == .dim ? ink.primary : p.tone.color(onFerb)).lineSpacing(2) }
            if let rich = p.rich {
                let look = RichLook(size: 15, ink: ink.primary, dim: ink.secondary, link: ink.link, codeFill: ink.fill)
                RichBlocksView(rich, look: look, key: p.key, fold: .row, more: more, less: less, width: 300)
            }
            ForEach(Array(p.notes.enumerated()), id: \.offset) { _, n in
                (Text(n.label ?? "").fontWeight(.semibold).foregroundColor(n.tone.color(onFerb)) + Text(n.text).foregroundColor(n.label == nil ? n.tone.color(onFerb) : ink.secondary))
                    .font(.system(size: 13.5))
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// FERB's blocks drawn whole: words as one selectable text that folds as FERB.app's (`RichWords`); a table as a grid
/// that scrolls sideways when wider than its place (at most 12 columns and 200 rows reach here). With a table the
/// text doesn't fold.
public struct RichBlocksView: View {
    let blocks: [RichBlock]
    let look: RichLook
    let key: String
    var fold: Fold = .none
    var more = "Show all", less = "Show less"
    var tail: [(String, Bool)] = []
    var width: CGFloat = 288

    public init(_ blocks: [RichBlock], look: RichLook, key: String, fold: Fold = .none, more: String = "Show all", less: String = "Show less",
                tail: [(String, Bool)] = [], width: CGFloat = 288) {
        self.blocks = blocks; self.look = look; self.key = key; self.fold = fold; self.more = more; self.less = less; self.tail = tail; self.width = width
    }

    public var body: some View {
        if !blocks.contains(where: Self.isBlockView) {
            // kept per message (RichTextCache): a body run again, or a row scrolling back in, builds nothing (kb PHN-716)
            RichWords(RichTextCache.text(key, blocks, look, tail: tail), look: look, key: key, fold: fold, more: more, less: less,
                      whenFolded: tail.isEmpty ? nil : RichTextCache.text(key + ":tail", [], look, tail: tail), width: width)
        } else {
            // a list, code or a table is its own block (phonechat.ferb: RichList's hanging indent, RichCode's well,
            // RichTable's grid; APP-1192, IC-G12); the words between stay one selectable text each
            RichFold(height: RichMeasure.height(RichTextCache.text(key, blocks, look, tail: tail), size: look.size, width: width),
                     look: look, fold: fold, more: more, less: less) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(segments.enumerated()), id: \.offset) { i, seg in
                        switch seg {
                        case .words(let bs):
                            Text(RichTextCache.text("\(key):\(i)", bs, look, tail: i == segments.count - 1 ? tail : [])).lineSpacing(2)
                                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        case .list(let items): list(items)
                        case .code(let text, let language): code(text, language)
                        case .table(let header, let rows, let align): RichTableView(header: header, rows: rows, align: align, look: look)
                        }
                    }
                    if case .words = segments.last {} else if !tail.isEmpty {
                        Text(RichTextCache.text("\(key):tail", [], look, tail: tail)).lineSpacing(2)
                    }
                }
            }
        }
    }

    private static func isBlockView(_ b: RichBlock) -> Bool {
        switch b {
        case .table, .item, .code: return true
        default: return false
        }
    }

    private enum Segment {
        case words([RichBlock]), list([(String, Int, [RichRun])]), code(String, String), table([[RichRun]], [[[RichRun]]], [CellAlign])
    }

    private var segments: [Segment] {
        var out: [Segment] = [], run: [RichBlock] = [], items: [(String, Int, [RichRun])] = []
        func flush() {
            if !run.isEmpty { out.append(.words(run)); run = [] }
            if !items.isEmpty { out.append(.list(items)); items = [] }
        }
        for b in blocks {
            switch b {
            case let .item(marker, level, r):
                if !run.isEmpty { out.append(.words(run)); run = [] }
                items.append((marker, level, r))
            case let .table(h, r, a): flush(); out.append(.table(h, r, a))
            case let .code(t, l): flush(); out.append(.code(t, l))
            default:
                if !items.isEmpty { out.append(.list(items)); items = [] }
                run.append(b)
            }
        }
        flush()
        return out
    }

    /// RichList: the markers in the dim ink, each item's wrapped lines hanging under its first word.
    private func list(_ items: [(String, Int, [RichRun])]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(item.0).font(.system(size: look.size)).foregroundStyle(look.dim).monospacedDigit()
                        .frame(minWidth: 12, alignment: .leading)
                    Text(richText([.paragraph(item.2)], look)).lineSpacing(2).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.leading, CGFloat(item.1) * 20)
            }
        }
    }

    /// RichCode: monospaced on a darker well, its language in a caption.
    private func code(_ text: String, _ language: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if !language.isEmpty { Text(language).phone(.caption, look.dim) }
            Text(text).font(.system(size: look.size - 2, design: .monospaced)).foregroundStyle(look.ink)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(look.ink.opacity(0.08), in: PhoneRadius.shape(PhoneRadius.chip))
    }
}

/// How a table's columns share its place (kb PHN-901; Android's TableFit): `natural` each column's width on one line,
/// `least` its longest word's, both with the cell's padding. When the natural widths fit, the columns grow in
/// proportion until the table fills `available`, as FERB.app's table fills the message; when only the words fit, each
/// column wraps, the room past the words going where the text is longest; otherwise the table keeps its natural widths,
/// none past `cap`, and scrolls sideways. No column is narrower than `floor`.
public enum TableFit {
    public struct Fit: Equatable { public let widths: [CGFloat]; public let scrolls: Bool }

    public static func widths(natural: [CGFloat], least: [CGFloat], available: CGFloat, floor: CGFloat, cap: CGFloat) -> Fit {
        let most = natural.map { min(max($0, floor), max(floor, cap)) }
        let words = least.enumerated().map { c, w in min(max(w, floor), most[c]) }
        let sumMost = most.reduce(0, +), sumWords = words.reduce(0, +)
        if most.isEmpty { return Fit(widths: [], scrolls: false) }
        if sumMost <= available { return Fit(widths: most.map { $0 + (available - sumMost) * $0 / sumMost }, scrolls: false) }
        if sumWords <= available {
            let spare = available - sumWords, want = sumMost - sumWords
            return Fit(widths: words.enumerated().map { c, w in w + spare * (most[c] - w) / want }, scrolls: false)
        }
        return Fit(widths: most, scrolls: true)
    }

    /// The narrowest the table can be with every column wrapping at its longest word: it fits when this does.
    public static func leastWidth(natural: [CGFloat], least: [CGFloat], floor: CGFloat, cap: CGFloat) -> CGFloat {
        least.enumerated().map { c, w in min(max(w, floor), min(max(natural[c], floor), max(floor, cap))) }.reduce(0, +)
    }

    /// The room around a cell's words, the narrowest and widest a column grows to (Android's the same).
    public static let padX: CGFloat = 10, padY: CGFloat = 7, floor: CGFloat = 48, cap: CGFloat = 200
}

/// A table's cells in rows, each row as tall as its tallest cell, so a wrapped cell grows its whole row. The subviews
/// are the cells row by row; `least` is each column's longest word with the cell's padding (SwiftUI's own narrowest
/// text breaks inside words). `fit`: the columns share the width offered as `TableFit` says, and the table's own (ideal)
/// width is its longest words', so `ViewThatFits` takes it whenever the words fit; otherwise each column keeps its
/// natural width (none past the cap), for the table that scrolls.
struct TableLayout: Layout {
    let columns: Int
    let fit: Bool
    let least: [CGFloat]

    /// The columns' widths and the rows' heights for a width offered (nil: the table's own).
    func solve(_ offered: CGFloat?, _ subviews: Subviews) -> (widths: [CGFloat], heights: [CGFloat]) {
        var natural = [CGFloat](repeating: 0, count: columns)
        for (i, cell) in subviews.enumerated() { natural[i % columns] = max(natural[i % columns], ceil(cell.sizeThatFits(.unspecified).width)) }
        let words = (0..<columns).map { $0 < least.count ? least[$0] : 0 }
        let place: CGFloat = fit ? (offered ?? TableFit.leastWidth(natural: natural, least: words, floor: TableFit.floor, cap: TableFit.cap)) : 0
        let widths = TableFit.widths(natural: natural, least: words, available: place, floor: TableFit.floor, cap: TableFit.cap).widths
        var heights = [CGFloat](repeating: 0, count: (subviews.count + columns - 1) / columns)
        for (i, cell) in subviews.enumerated() {
            heights[i / columns] = max(heights[i / columns], cell.sizeThatFits(ProposedViewSize(width: widths[i % columns], height: nil)).height)
        }
        return (widths, heights)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard columns > 0, !subviews.isEmpty else { return .zero }
        let s = solve(proposal.width.flatMap { $0.isFinite ? $0 : nil }, subviews)
        return CGSize(width: s.widths.reduce(0, +), height: s.heights.reduce(0, +))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard columns > 0, !subviews.isEmpty else { return }
        // solved again for the place it was given (a layout is asked its size more than once, for other widths)
        let s = solve(fit ? bounds.width : nil, subviews)
        var y = bounds.minY
        for r in s.heights.indices {
            var x = bounds.minX
            for c in 0..<columns {
                let i = r * columns + c
                guard i < subviews.count else { break }
                subviews[i].place(at: CGPoint(x: x, y: y), anchor: .topLeading,
                                  proposal: ProposedViewSize(width: s.widths[c], height: s.heights[r]))
                x += s.widths[c]
            }
            y += s.heights[r]
        }
    }

    /// Each column's longest word as `cell` draws it (the header semibold, code monospaced), with the cell's padding.
    static func least(_ rows: [[[RichRun]]], columns: Int, size: CGFloat) -> [CGFloat] {
        var out = [CGFloat](repeating: 0, count: columns)
        for (r, row) in rows.enumerated() {
            for c in 0..<min(columns, row.count) {
                for run in row[c] {
                    let font = run.code ? UIFont.monospacedSystemFont(ofSize: size * 0.92, weight: .regular)
                        : UIFont.systemFont(ofSize: size, weight: (run.bold || r == 0) ? .semibold : .regular)
                    for word in run.text.split(whereSeparator: { $0.isWhitespace }) {
                        let w = (String(word) as NSString).size(withAttributes: [.font: font]).width
                        out[c] = max(out[c], ceil(w) + 2 * TableFit.padX)
                    }
                }
            }
        }
        return out
    }
}

/// Drawn still (the pictures, which leave scroll views out): the wide table clipped at the place's edge, at its start,
/// with the bar under it as the scroll view's would be.
struct StillScrollLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.count == 3 else { return .zero }
        let table = subviews[0].sizeThatFits(.unspecified)
        return CGSize(width: proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? table.width, height: table.height + 9)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 3 else { return }
        let table = subviews[0].sizeThatFits(.unspecified)
        subviews[0].place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(table))
        let y = bounds.minY + table.height + 6
        subviews[1].place(at: CGPoint(x: bounds.minX, y: y), anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: 3))
        let thumb = max(24, bounds.width * min(1, bounds.width / max(table.width, 1)))
        subviews[2].place(at: CGPoint(x: bounds.minX, y: y), anchor: .topLeading, proposal: ProposedViewSize(width: thumb, height: 3))
    }
}

/// A table as FERB.app draws it (MarkdownContent.swift `table`, kb PHN-901): on a quiet well with the code box's corner,
/// the header row semibold in the ink, the rows in the dim ink with even digits, a hairline between rows, each column
/// aligned as its `:---:` marker says. It fills its place when its columns' words fit (wrapping long cells); when they
/// can't it keeps its place's width and scrolls sideways, the edge it continues past fading out with a bar under it
/// that shows where it is. At most 12 columns and 200 rows reach here (ferb-mobile `rich`).
public struct RichTableView: View {
    let header: [[RichRun]]
    let rows: [[[RichRun]]]
    let align: [CellAlign]
    let look: RichLook
    @Environment(\.stillMotion) private var still
    @State private var available: CGFloat = 0
    @State private var content: CGRect = .zero

    public init(header: [[RichRun]], rows: [[[RichRun]]], align: [CellAlign], look: RichLook) {
        self.header = header; self.rows = rows; self.align = align; self.look = look
    }

    private var columns: Int { header.count }
    private var all: [[[RichRun]]] { [header] + rows }

    public var body: some View {
        if columns == 0 { EmptyView() } else {
            ViewThatFits(in: .horizontal) {
                table(fit: true)
                scroller
            }
        }
    }

    @ViewBuilder private var scroller: some View {
        if still != nil {
            StillScrollLayout {
                table(fit: false)
                Capsule().fill(look.ink.opacity(0.10))
                Capsule().fill(look.ink.opacity(0.40))
            }
            .clipped()
            .mask(fade(start: false, end: true, bar: true))
        } else {
            VStack(alignment: .leading, spacing: 6) {
                ScrollView(.horizontal, showsIndicators: false) {
                    table(fit: false)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("rich-table")) } action: { content = $0 }
                }
                .coordinateSpace(name: "rich-table")
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { available = $0 }
                .mask(fade(start: -content.minX > 0.5, end: available == 0 || content.maxX > available + 0.5, bar: false))
                track
            }
        }
    }

    private func table(fit: Bool) -> some View {
        let size = look.size - 1.5
        let headLook = RichLook(size: size, ink: look.ink, dim: look.dim, link: look.link, codeFill: look.codeFill)
        let bodyLook = RichLook(size: size, ink: look.dim, dim: look.dim, link: look.link, codeFill: look.codeFill)
        return TableLayout(columns: columns, fit: fit, least: TableLayout.least(all, columns: columns, size: size)) {
            ForEach(Array(all.enumerated()), id: \.offset) { r, row in
                ForEach(0..<columns, id: \.self) { c in
                    cell(c < row.count ? row[c] : [], look: r == 0 ? headLook : bodyLook, head: r == 0,
                         align: c < align.count ? align[c] : .leading, line: r < all.count - 1)
                }
            }
        }
        .textSelection(.enabled)
        .background(look.ink.opacity(0.08), in: PhoneRadius.shape(PhoneRadius.chip))
    }

    private func cell(_ runs: [RichRun], look cellLook: RichLook, head: Bool, align a: CellAlign, line: Bool) -> some View {
        // the header semibold (richText draws a bold run semibold)
        Text(richText([.paragraph(head ? runs.map { var r = $0; r.bold = true; return r } : runs)], cellLook))
            .monospacedDigit()
            .lineSpacing(2)
            .multilineTextAlignment(a == .center ? .center : (a == .trailing ? .trailing : .leading))
            .padding(.horizontal, TableFit.padX).padding(.vertical, TableFit.padY)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: a == .center ? .top : (a == .trailing ? .topTrailing : .topLeading))
            .overlay(alignment: .bottom) {
                if line { Rectangle().fill(look.ink.opacity(0.12)).frame(height: 1) }
            }
    }

    /// The edge the table continues past fades out, so it reads as more to see, never as words cut off; with `bar` the
    /// bar under it (its last 9 points) is not faded.
    private func fade(start: Bool, end: Bool, bar: Bool) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                LinearGradient(colors: [start ? .clear : .black, .black], startPoint: .leading, endPoint: .trailing).frame(width: 28)
                Rectangle()
                LinearGradient(colors: [.black, end ? .clear : .black], startPoint: .leading, endPoint: .trailing).frame(width: 28)
            }
            if bar { Rectangle().frame(height: 9) }
        }
    }

    /// A slim bar under a table that scrolls: how much of it shows and where.
    private var track: some View {
        GeometryReader { g in
            let w = max(24, g.size.width * min(1, available / max(content.width, 1)))
            let travel = max(content.width - available, 1)
            let x = (g.size.width - w) * min(1, max(0, -content.minX / travel))
            ZStack(alignment: .leading) {
                Capsule().fill(look.ink.opacity(0.10))
                Capsule().fill(look.ink.opacity(0.40)).frame(width: w).offset(x: x)
            }
        }
        .frame(height: 3)
    }
}

/// Blocks folded by height as `RichWords` folds its words (FERB.app's CollapsePolicy on the whole message's lines), with
/// the same fade and "Show all".
struct RichFold<Content: View>: View {
    let height: CGFloat
    let look: RichLook
    var fold: Fold
    var more: String, less: String
    @ViewBuilder var content: Content
    @Environment(\.chatViewport) private var viewport
    @Environment(\.foldsOpen) private var foldsOpen
    @State private var opened = false

    init(height: CGFloat, look: RichLook, fold: Fold, more: String, less: String, @ViewBuilder content: () -> Content) {
        self.height = height; self.look = look; self.fold = fold; self.more = more; self.less = less; self.content = content()
    }

    var body: some View {
        let lineHeight = UIFont.systemFont(ofSize: look.size).lineHeight + 2
        let shown = fold == .none || (fold == .answer && viewport <= 0) ? nil
            : FoldRule.lines(fold, total: Int((height / lineHeight).rounded()), lineHeight: lineHeight, viewport: viewport)
        let open = opened || foldsOpen
        let folded = shown != nil && !open
        VStack(alignment: .leading, spacing: 6) {
            content
                .frame(maxHeight: folded ? CGFloat(shown ?? 0) * lineHeight : nil, alignment: .top)
                .clipped()
                .mask {
                    VStack(spacing: 0) {
                        Rectangle()
                        LinearGradient(colors: [.black, .black.opacity(folded ? 0 : 1)], startPoint: .top, endPoint: .bottom).frame(height: 40)
                    }
                }
            if shown != nil {
                Button { withAnimation(KitMotion.move) { opened.toggle() } } label: {
                    HStack(spacing: 5) {
                        Text(open ? less : more)
                        Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold)).rotationEffect(.degrees(open ? 180 : 0))
                    }
                    .font(PhoneInk.label.font)
                    .foregroundStyle(look.ink)
                    .frame(minHeight: 32)
                    .contentShape(Rectangle().inset(by: -6))
                }.buttonStyle(.plain)
            }
        }
    }
}

/// FERB's words as built for the chat, kept for the messages seen most recently (Android's RichCache, kb PHN-716): a
/// body run again, or a row scrolling back into the list, finds its text here instead of building it on that frame.
/// Kept per message key and checked against its blocks (the model's own array: equal at once while unchanged; a
/// streamed word makes new ones), its lines under the words and its look's size.
public enum RichTextCache {
    private struct Kept { let blocks: [RichBlock]; let tail: [String]; let size: CGFloat; let text: AttributedString }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var kept: [String: Kept] = [:]
    nonisolated(unsafe) private static var order: [String] = []
    /// How many texts were built (tests: a message seen again adds none).
    nonisolated(unsafe) public private(set) static var builds = 0

    public static func text(_ key: String, _ blocks: [RichBlock], _ look: RichLook, tail: [(String, Bool)] = []) -> AttributedString {
        let t = tail.map { "\($0.1 ? 1 : 0)\($0.0)" }
        lock.lock()
        if let k = kept[key], k.size == look.size, k.tail == t, k.blocks == blocks { lock.unlock(); return k.text }
        lock.unlock()
        let made = richText(blocks, look, tail: tail)
        lock.lock()
        builds += 1
        if kept[key] == nil {
            order.append(key)
            if order.count > 400 { kept[order.removeFirst()] = nil }
        }
        kept[key] = Kept(blocks: blocks, tail: t, size: look.size, text: made)
        lock.unlock()
        return made
    }
}

extension String {
    /// nil for "", the string otherwise.
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
