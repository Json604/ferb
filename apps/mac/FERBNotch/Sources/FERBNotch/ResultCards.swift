import AppKit
import SwiftUI
import NotchCore
import FerbKit

/// Typed cards (step 8e, owner 2026-10-31). The look follows Shapeshift's intent cards (MIT, Copyright (c) 2026
/// Shapeshift contributors; ThirdPartyNotices.txt): a title in semibold, soft capsule chips for the filled fields, a
/// hero number for amounts and countdowns, an initials avatar for a person; links show as the sites row (APP-700). Rebuilt in
/// SwiftUI for the dark notch; Shapeshift's text classifier is not used: the daemon's `type` decides each card.
/// Functional first; the owner polishes.

/// Whether the chat's cards draw live state (APP-769): today's chat does; another day's chat is a record, so its
/// cards draw as stored, with no countdown, ring, state from FERB's rows or buttons.
private struct CardsLiveKey: EnvironmentKey { static let defaultValue = true }
extension EnvironmentValues {
    var cardsLive: Bool {
        get { self[CardsLiveKey.self] }
        set { self[CardsLiveKey.self] = newValue }
    }
}

/// A request stopped part-way, carried on from its thing (re.thing.failed "Stopped by you": "Finish it" on what was left
/// half done); nil: no thing offers it (the slip's foot offers Do the rest).
private struct FinishStoppedKey: EnvironmentKey { static let defaultValue: (() -> Void)? = nil }
extension EnvironmentValues {
    var finishStopped: (() -> Void)? {
        get { self[FinishStoppedKey.self] }
        set { self[FinishStoppedKey.self] = newValue }
    }
}

/// The things a turn came to, under FERB's text (APP-1192, re.thing.family): one anatomy each, several divided by
/// hairlines with no box of their own, then the sites. Several files are one thing. Outside a request's slip (a plain
/// answer that set a reminder) they sit on the card surface a slip has.
struct ResultCardsView: View {
    let cards: [ResultCard]
    let turnID: UUID
    @ObservedObject var model: NotchModel
    /// The turn has the owner's bubble: what FERB kept is marked there (RQ-G24), never a card here.
    var keptAtBubble = true
    @Environment(\.inSlip) private var inSlip
    @Environment(\.cardsLive) private var live

    /// One thing in the list: a card, or the turn's files together.
    private enum Piece {
        case card(ResultCard)
        case files([URL])
        case pictures([ResultCard])
    }

    private var pieces: [Piece] {
        var out = CardLayout.below(cards).filter { !(keptAtBubble && $0.type == "note") }.map(Piece.card)
        let all = CardLayout.files(cards)
        let pictures = all.filter(\.isPictureFile)
        if !pictures.isEmpty { out.append(.pictures(pictures)) }
        let files = all.filter { !$0.isPictureFile }.compactMap(\.fileURL)
        if !files.isEmpty { out.append(.files(files)) }
        return out
    }

    var body: some View {
        // in a slip the links sit at its foot (LinkCardsRow draws nothing there): with nothing else this is no view, so
        // it takes no room of the slip's
        let pieces = pieces, links = inSlip ? [] : CardLayout.links(cards)
        if !pieces.isEmpty || !links.isEmpty {
            VStack(alignment: .leading, spacing: Space.s) {
                if !pieces.isEmpty {
                    let things = Divided {
                        ForEach(Array(pieces.enumerated()), id: \.offset) { index, piece in
                            thing(piece)
                                .padding(.top, index > 0 ? Space.s : 0)
                                .padding(.bottom, index < pieces.count - 1 ? Space.s : 0)
                        }
                    }
                    if inSlip || pieces.allSatisfy(Self.ownSurface) { things } else { things.card() }
                }
                if !links.isEmpty { LinkCardsRow(cards: links, model: model) }
            }
            .padding(.trailing, inSlip ? 0 : 28)
            .task(id: turnID) {
                // what each Undo can do now, not when the outcome was made (e1 5)
                guard live else { return }
                let ids = cards.compactMap(\.facts.undo?.id)
                if !ids.isEmpty { await ResultUndo.shared.refresh(ids, model: model) }
            }
        }
    }

    /// Cards that keep a surface of their own outside a slip (a memory's note, a secret).
    private static func ownSurface(_ piece: Piece) -> Bool {
        if case .card(let card) = piece { return ["note", "secret"].contains(card.type) }
        return false
    }

    @ViewBuilder private func thing(_ piece: Piece) -> some View {
        switch piece {
        case .card(let card): ResultCardView(card: card, turnID: turnID, model: model)
        case .pictures(let cards): PicturesThing(cards: cards, model: model)
        case .files(let urls):
            if !inSlip { VStack(alignment: .leading, spacing: Space.s) { ForEach(urls, id: \.self) { AnswerFile(url: $0, model: model) } } }
            else if urls.count == 1, let url = urls.first {
                FileThing(url: url, model: model, undo: cards.first { $0.type == "file" && $0.path == url.path }?.facts.undo)
            }
            else { FilesThing(urls: urls, model: model) }
        }
    }
}

/// One card by its type, as the thing it is.
struct ResultCardView: View {
    let card: ResultCard
    let turnID: UUID
    @ObservedObject var model: NotchModel

    var body: some View {
        switch card.type {
        case "reminder": ReminderCard(card: card, model: model)    // a timer's: its Stop and Repeat (DMN-548)
        case "event": WhenThing(card: card, model: model)
        case "note": NoteCard(card: card, model: model)
        case "payment", "refund": ReceiptThing(card: card, model: model)
        case "send", "call": SentThing(card: card, model: model)
        case "draft": DraftThing(card: card)
        case "schedules": SchedulesThing(card: card)
        case "booking": BookingThing(card: card, model: model)
        case "moves": MovesThing(card: card, model: model)
        case "comparison": ComparisonThing(card: card, model: model)
        case "list": ListThing(card: card, model: model)
        case "secret": SecretCardLive(card: card, model: model)
        default: EmptyView()
        }
    }
}

/// The surface every card sits on: the kit's card (one fill, one continuous corner, no outline, APP-551, APP-621).
/// Inside a request's slip (APP-1161) a card is an inner surface, one step up from the slip's own fill.
struct CardSurface<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.inSlip) private var inSlip

    var body: some View {
        content
            .padding(.horizontal, Space.m).padding(.vertical, inSlip ? Space.s + 2 : Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(inSlip ? Tone.fill1 : Tone.fill2, in: Radius.shape(inSlip ? Radius.inner : Radius.surface))
    }
}

/// Shapeshift's `Chip`: a soft capsule with an icon, for a filled field.
struct CardChip: View {
    let icon: String?
    let text: String
    var tint: Color = Palette.ink

    var body: some View {
        HStack(spacing: 4) {
            if let icon { Image(systemName: icon).font(.system(size: 9.5, weight: .medium)).foregroundStyle(Tone.textFaint) }
            Text(verbatim: text).lineLimit(1)
        }
        .font(Ink.caption.font).monospacedDigit()
        .foregroundStyle(tint)
        .padding(.horizontal, Space.s).frame(height: Metric.controlCompact)
        .background(Tone.fill1, in: Radius.shape(Radius.chip))
    }
}

/// The card's title: the kit's strong line (13, semibold here, as the kit's ThingCard).
private struct CardTitle: View {
    let text: String
    var body: some View {
        // chat text draws through FERB's own text view (APP-788)
        NativeMessageText(text, size: Ink.strong.size, bold: true).fixedSize(horizontal: false, vertical: true)
    }
}

/// A small label above a title: what kind of card this is (the kit's ThingCard head: its symbol and its kind).
private struct CardMeta: View {
    let icon: String
    let text: String
    var color: Color = Tone.textFaint
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: icon).font(.system(size: 10, weight: .semibold))
            Text(text).font(.system(size: Ink.caption.size, weight: .medium))
        }
        .foregroundStyle(color)
        .accessibilityElement(children: .combine)
    }
}

/// How long ago an arrival was due over its time (the lab's DueIn): "Now", then "2 min ago", changing at the minute.
private struct DueAgo: View {
    let due: Date
    /// The arrival's figure; in the chat's box, the heading's size.
    var large = true
    var body: some View {
        TimelineView(.everyMinute) { context in
            VStack(alignment: .trailing, spacing: Space.xxs) {
                Text(SinceDue.text(since: due, now: context.date))
                    .font(.system(size: (large ? Ink.display : Ink.heading).size, weight: .semibold)).tracking(-0.3)
                    .monospacedDigit()
                    .foregroundStyle(Tone.text)
                    .contentTransition(.numericText())
                Text(CardTime.time(due)).ink(.caption, .faint)
            }
        }
    }
}

/// A repeating arrival's series in a sentence under its title (cards.arrival.reminder): "Next one tomorrow at 9:00 AM.",
/// "4 days until it ends, last day Fri 5 Dec.", at the minute.
private struct SeriesLine: View {
    let target: CountdownTarget
    var body: some View {
        TimelineView(.everyMinute) { context in
            Text(SeriesWords.line(target, now: context.date))
                .ink(.body, .dim).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

/// When, as Shapeshift's `formatWhen` says it: Today, Tomorrow, a weekday within the week, else a short date.
enum CardTime {
    static func day(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now),
                                           to: calendar.startOfDay(for: date)).day ?? 0
        if days == 0 { return "Today" }
        if days == 1 { return "Tomorrow" }
        if days > 1 && days < 7 { return date.formatted(.dateTime.weekday(.wide)) }
        return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

    static func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }
}

/// A scheduled run came due: its title, when it was due, its rule, and a countdown to the schedule's recorded end when
/// it has one (ORCH-320), else to its next run (a deadline only in the request's words gets none).
struct ReminderCard: View {
    let card: ResultCard
    var framed = true
    /// A reminder's own words under its title in chat, when they say more than it (APP-769: its arrival's one box).
    var words: String? = nil
    /// For the arrival's and the timer's buttons (Done, Stop, Repeat); nil where nothing acts (a measurement).
    var model: NotchModel? = nil
    @Environment(\.cardsLive) private var live

    var body: some View {
        Group {
            if card.isTimer && framed, let model {                                // in chat: the timer, rung (re.thing.when)
                TimerThing(card: card, model: model, rung: true)
            } else if card.isTimer {                                              // APP-762: the timer's end
                TimerDoneView(card: card, model: live ? model : nil, framed: framed)
            }
            else if framed { CardSurface { details } }
            else if card.kind == "schedule" { scheduledDetails }                      // a scheduled run's result
            else { arrivalDetails }
        }
    }

    /// What kind of card this is: a timer says it's a timer (its row's kind, T-1055); a schedule's run or a reminder
    /// says Reminder. The title is the short name, never the instruction.
    private var meta: (icon: String, text: String) { card.isTimer ? ("timer", "Timer") : ("bell.fill", "Reminder") }

    /// The arrival fills the notch (APP-762, as the timer's alert does), as the lab draws it (cards.arrival.reminder):
    /// the bell (a repeating one's repeat mark) in a neutral disc, what it is in small words with a repeating one's rule
    /// as FERB writes it, the title large, its own words (or how long its series has left) under it, Done, which
    /// dismisses it (the chat keeps its message, APP-622), and at the right how long ago it was due over its time
    /// (APP-627's details).
    private var arrivalDetails: some View {
        let repeats = card.repeatRule != nil
        return HStack(alignment: .top, spacing: Space.l) {
            ZStack {
                Circle().fill(Tone.fill2)
                Image(systemName: repeats ? "repeat" : meta.icon)
                    .font(.system(size: Self.tile * 0.42, weight: .semibold)).foregroundStyle(Tone.text)
            }
            .frame(width: Self.tile, height: Self.tile)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Space.s) {
                CardMeta(icon: repeats ? "repeat" : "bell", text: meta.text + (card.repeatRule.map { " · " + $0 } ?? ""),
                         color: Tone.textDim)
                Text(card.title ?? "Scheduled reminder")
                    .ink(.display).fixedSize(horizontal: false, vertical: true)
                if let target = card.countdown {
                    SeriesLine(target: target)
                } else if let words {
                    Text(words).ink(.body, .dim).fixedSize(horizontal: false, vertical: true)
                }
                Button("Done") { model?.stopTimerAlert(card.timerID) }
                    .buttonStyle(.ferb(.primary))
                    .accessibilityLabel("Dismiss the reminder")
                    .padding(.top, Space.xs)
            }
            Spacer(minLength: Space.s)
            if let due = card.dueDate { DueAgo(due: due) }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    /// The arrival's subject disc (the lab's SubjectTile at its arrival size).
    private static let tile: CGFloat = 44

    /// A scheduled run's result out of the notch (cards.arrival.reminder, Scheduled result; the lab's
    /// ScheduledArrived): the schedule's mark in a neutral disc, "Scheduled · <its rule>", the title large, the result's
    /// words, Open in chat and Done. No due figure: it came when it ran.
    private var scheduledDetails: some View {
        HStack(alignment: .top, spacing: Space.l) {
            ZStack {
                Circle().fill(Tone.fill2)
                Image(systemName: "calendar.badge.clock")
                    .font(.system(size: Self.tile * 0.42, weight: .semibold)).foregroundStyle(Tone.text)
            }
            .frame(width: Self.tile, height: Self.tile)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Space.s) {
                CardMeta(icon: "calendar.badge.clock", text: "Scheduled" + (card.repeatRule.map { " · " + $0 } ?? ""),
                         color: Tone.textDim)
                Text(card.title ?? "Scheduled task").ink(.display).fixedSize(horizontal: false, vertical: true)
                if let words {
                    Text(words).ink(.body, .dim).fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: Space.s) {
                    Button("Open in chat") { model?.openReminderChat() }.buttonStyle(.ferb(.primary))
                    Button("Done") { model?.stopTimerAlert(card.timerID) }
                        .buttonStyle(.ferb(.regular))
                        .accessibilityLabel("Dismiss the result")
                }
                .padding(.top, Space.xs)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    /// Its box in the chat once it arrived (cards.arrival.reminder, Opened into the chat; the lab's
    /// ReminderArrivedInChat): "Reminder · now" (then how long ago), the title, its words, at the right how long ago it
    /// was due over its time, and Done while its arrival waits for him.
    private var details: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: Space.xs) {
                    if let due = card.dueDate, live {
                        TimelineView(.everyMinute) { context in
                            CardMeta(icon: "bell", text: meta.text + " · " + SinceDue.text(since: due, now: context.date)
                                .lowercased(), color: Tone.textDim)
                        }
                    } else {
                        CardMeta(icon: "bell", text: meta.text + (card.repeatRule.map { " · " + $0 } ?? ""),
                                 color: Tone.textDim)
                    }
                    Text(card.title ?? "Scheduled reminder").ink(.strong).fixedSize(horizontal: false, vertical: true)
                    if let words {
                        Text(words).ink(.note, .dim).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer()
                if let due = card.dueDate { DueAgo(due: due, large: false) }
            }
            if live, let model, !model.stoppedTimers.contains(card.timerID ?? "") {
                HStack {
                    Button("Done") { model.stopTimerAlert(card.timerID) }
                        .buttonStyle(.ferb(.primary))
                        .accessibilityLabel("Dismiss the reminder")
                    Spacer()
                }
            }
        }
    }
}

/// The hero countdown of a reminder or event card: to the schedule's end ("until it ends, last day Mon 3 Nov") or to
/// its next run.
private struct CountdownLine: View {
    let target: CountdownTarget
    var prominent = false

    var body: some View {
        let at = target.date
        TimelineView(.periodic(from: Date(), by: 30)) { context in
            let left = Countdown.text(to: at, now: context.date)
            let layout = prominent ? AnyLayout(VStackLayout(alignment: .trailing, spacing: 7))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 6))
            layout {
                Text(verbatim: left == "now" ? "Now" : String(left.dropFirst(3)))
                    .font(.system(size: prominent ? 29 : 22, weight: .semibold)).monospacedDigit()
                    .tracking(prominent ? -0.7 : -0.3)
                    .foregroundStyle(Tone.text)
                    .contentTransition(.numericText(countsDown: true))
                Text(Self.caption(target, due: left == "now"))
                    .ink(.caption, .dim)
                    .multilineTextAlignment(prominent ? .trailing : .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityLabel(Self.caption(target, due: false) + ", " + Countdown.text(to: at, now: Date()))
    }

    static func caption(_ target: CountdownTarget, due: Bool) -> String {
        switch target {
        case .end(let end):
            if due { return "ended" }
            if let day = CountdownTarget.lastDay(of: end) { return "until it ends, last day " + CardTime.day(day) }
            return "until it ends, " + CardTime.day(end) + " " + CardTime.time(end)
        case .nextRun(let next):
            return due ? "next run due" : "until the next one, " + CardTime.day(next) + " " + CardTime.time(next)
        }
    }
}

/// "Repeats" with FERB's words for the rule in its tooltip.
private struct RepeatsBadge: View {
    let rule: String?
    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "repeat").font(.system(size: 9, weight: .semibold))
            Text("Repeats")
        }
        .font(.system(size: Ink.micro.size, weight: .semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 7).frame(height: 18)
        .background(Lamp.blue, in: Capsule())
        .help(rule ?? "")
        .accessibilityLabel("Repeats " + (rule ?? ""))
    }
}

/// A reminder or schedule just set: what, its day and time chips, "Repeats" with its rule.
struct EventCard: View {
    let card: ResultCard
    @Environment(\.cardsLive) private var live

    var body: some View {
        CardSurface {
            VStack(alignment: .leading, spacing: 7) {
                CardMeta(icon: card.isTimer ? "timer" : card.kind == "reminder" ? "alarm" : "calendar",
                         text: card.isTimer ? "Timer set" : card.kind == "reminder" ? "Reminder set"
                            : card.changed ? "Schedule changed" : "Scheduled")
                CardTitle(text: card.what ?? "")
                if card.changed { ScheduleChangeLines(card: card) }
                HStack(spacing: 5) {
                    if let when = card.whenDate {
                        CardChip(icon: "calendar", text: CardTime.day(when))
                        CardChip(icon: "clock", text: CardTime.time(when))
                    }
                    if card.repeatRule != nil { RepeatsBadge(rule: card.repeatRule) }
                }
                if let rule = card.repeatRule {
                    Text(verbatim: rule.prefix(1).capitalized + rule.dropFirst() + (card.watch.map { ", " + $0 } ?? ""))
                        .ink(.caption, .dim)
                } else if let watch = card.watch {
                    Text(verbatim: watch.prefix(1).capitalized + watch.dropFirst())
                        .ink(.caption, .dim)
                }
                if live, let target = card.countdown { CountdownLine(target: target) }
            }
        }
    }
}

/// A schedule changed in place (T-1066): what it was and what it is now, as FERB's code wrote both from its records.
private struct ScheduleChangeLines: View {
    let card: ResultCard

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let was = card.wasRepeat {
                line("Was", was)
                line("Now", card.repeatRule ?? "")
            }
            if let was = card.wasRequest {
                line("Instructions were", was)
                line("Instructions now", card.request ?? "")
            }
        }
    }

    private func line(_ label: String, _ text: String) -> some View {
        (Text(verbatim: label + ": ").fontWeight(.semibold) + Text(verbatim: text))
            .font(Ink.caption.font).foregroundStyle(Tone.textDim).lineLimit(3)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The owner's schedules (T-1066, owner: "where is honesty in ferb stating how many schedules are there"): the
/// count and each one's name, timing, state and next run, all from FERB's records, so they can't be misstated.
struct SchedulesCard: View {
    let card: ResultCard

    var body: some View {
        let rows = card.schedules ?? []
        CardSurface {
            VStack(alignment: .leading, spacing: 8) {
                CardMeta(icon: "calendar", text: rows.isEmpty ? "No schedules"
                         : rows.count == 1 ? "1 schedule" : "\(rows.count) schedules")
                ForEach(rows, id: \.id) { row in
                    VStack(alignment: .leading, spacing: 3) {
                        CardTitle(text: row.name)
                        Text(verbatim: row.repeatRule.prefix(1).capitalized + row.repeatRule.dropFirst()
                             + (row.watch.map { ", " + $0 } ?? ""))
                            .ink(.caption, .dim)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 5) {
                            if row.state != "active" { CardChip(icon: "pause.circle", text: row.state) }
                            if let next = row.nextRunDate {
                                CardChip(icon: "calendar", text: CardTime.day(next))
                                CardChip(icon: "clock", text: CardTime.time(next))
                            }
                        }
                    }
                }
            }
        }
    }
}

/// A remembered fact (Shapeshift's NoteCard): its words; tapping offers Correct and Forget. Correct edits the item in
/// the owner's words (`memory.edit`); Forget shows exactly what goes (`memory.forget` without confirm) and deletes it
/// only on the owner's second tap.
struct NoteCard: View {
    let card: ResultCard
    @ObservedObject var model: NotchModel
    @State private var open = false
    @State private var editing: String?
    @State private var forgetting: [String]?
    @State private var busy = false

    var body: some View {
        CardSurface {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    CardMeta(icon: "brain", text: Self.label(card.state))
                    Spacer(minLength: 0)
                    if Self.actionable(card.state) {
                        IconButton("ellipsis", label: "Correct or forget this", size: 20) {
                            withAnimation(Motion.move) { open.toggle() }
                        }
                    }
                }
                NativeMessageText(said).fixedSize(horizontal: false, vertical: true)
                if open && Self.actionable(card.state) { actions }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { if Self.actionable(card.state) && editing == nil { open = true } }
    }

    /// Its words in FERB's own text view (APP-788): a forgotten fact secondary and struck through.
    private var said: NSAttributedString {
        let forgotten = card.state == "forgotten"
        let text = NSMutableAttributedString(attributedString: NativeMessageText(card.text ?? "", size: Ink.body.size,
                                                                                 secondary: forgotten).text)
        if forgotten {
            text.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue,
                              range: NSRange(location: 0, length: text.length))
        }
        return text
    }

    @ViewBuilder private var actions: some View {
        if let words = editing {
            VStack(alignment: .leading, spacing: 6) {
                TextField("In your words…", text: Binding(get: { words }, set: { editing = $0 }), axis: .vertical)
                    .font(Ink.body.font).ferbField(inset: 7)
                    .onSubmit(save)
                HStack(spacing: 6) {
                    Button("Save", action: save).buttonStyle(FerbButtonStyle(primary: true))
                        .disabled(busy || words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Button("Cancel") { editing = nil }.buttonStyle(FerbButtonStyle(quiet: true))
                }
            }
        } else if let going = forgetting {
            VStack(alignment: .leading, spacing: 5) {
                // a delete for good asks first, saying exactly what goes (the kit's ConfirmSheet: the act red, no Return)
                Text("Forget this? FERB deletes:").ink(.label)
                ForEach(Array(going.enumerated()), id: \.offset) { _, line in
                    Text(verbatim: "• " + line).ink(.caption, .dim)
                }
                HStack(spacing: 6) {
                    Button("Keep it") { forgetting = nil }.buttonStyle(.ferb(.regular, compact: true))
                    Button("Forget") {
                        busy = true
                        model.forgetMemory(itemID: card.itemID ?? "") { _ in busy = false; forgetting = nil; open = false }
                    }
                    .buttonStyle(.ferb(.destructive, compact: true)).disabled(busy)
                }
                .padding(.top, 2)
            }
        } else {
            HStack(spacing: 6) {
                Button("Correct") { editing = card.text ?? "" }.buttonStyle(FerbButtonStyle())
                Button("Forget") {
                    busy = true
                    model.forgetPlan(itemID: card.itemID ?? "") { plan in busy = false; forgetting = plan }
                }
                .buttonStyle(FerbButtonStyle(quiet: true)).disabled(busy)
            }
        }
    }

    private func save() {
        guard let words = editing?.trimmingCharacters(in: .whitespacesAndNewlines), !words.isEmpty else { return }
        busy = true
        model.correctMemory(itemID: card.itemID ?? "", text: words) { ok in
            busy = false
            if ok { editing = nil; open = false }
        }
    }

    static func actionable(_ state: String?) -> Bool { state != "forgotten" }

    static func label(_ state: String?) -> String {
        switch state {
        case "proposed": return "Saved in my words · waits for your Keep"
        case "corrected": return "Remembered · corrected"
        case "forgotten": return "Forgotten"
        default: return "Remembered"
        }
    }
}

/// A payment the owner approved that ran (Shapeshift's ExpenseRow): the merchant and site on the left, the amount as
/// the page showed it on the right, and the name of the owner's saved card that paid (ORCH-321). Never a card digit:
/// FERB's facts carry none.
struct ExpenseRow: View {
    let card: ResultCard

    var body: some View {
        CardSurface {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: "creditcard.fill").font(.system(size: 15)).foregroundStyle(Tone.text)
                    .frame(width: 34, height: 34)
                    .background(Tone.fill1, in: Radius.shape(Radius.chip + 2))
                VStack(alignment: .leading, spacing: 4) {
                    CardTitle(text: card.merchant ?? card.site ?? "Payment")
                    FlowRow(spacing: 5) {
                        CardChip(icon: "checkmark.seal", text: "You approved").fixedSize()
                        if let site = card.site, site != card.merchant { CardChip(icon: "globe", text: site).fixedSize() }
                        if let saved = card.savedCard { CardChip(icon: "creditcard", text: saved).fixedSize() }
                    }
                }
                .layoutPriority(1)
                Spacer(minLength: 8)
                Text(verbatim: card.amount ?? "Amount not read")
                    .font(.system(size: card.amount == nil ? Ink.caption.size : Ink.title.size,
                                  weight: card.amount == nil ? .regular : .semibold)).monospacedDigit()
                    .tracking(card.amount == nil ? 0 : Ink.title.tracking)
                    .foregroundStyle(card.amount == nil ? Tone.textFaint : Tone.text)
                    .lineLimit(1).minimumScaleFactor(0.6).fixedSize()
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// A send that ran (Shapeshift's ContactCard): an initials avatar, the recipient, and where it went.
struct ContactCard: View {
    let card: ResultCard

    var body: some View {
        CardSurface {
            HStack(alignment: .top, spacing: 10) {
                Text(card.initials).font(.system(size: 13, weight: .semibold)).foregroundStyle(Tone.text)
                    .frame(width: 34, height: 34).background(Tone.fill2, in: Circle())
                VStack(alignment: .leading, spacing: 5) {
                    CardTitle(text: card.recipient ?? place)
                    HStack(spacing: 6) {
                        Image(systemName: Self.icon(card.kind)).font(.system(size: 10.5)).foregroundStyle(Tone.textFaint)
                        Text(verbatim: Self.verb(card.kind) + (card.recipient == nil ? "" : " · " + place))
                            .ink(.caption, .dim).lineLimit(1)
                    }
                    if let account = card.account {
                        Text(verbatim: "From " + account).ink(.caption, .faint)
                    }
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// The app's name for a Mac app's bundle id (looked up on this Mac, never fetched), else the site.
    private var place: String {
        if let bundle = card.app {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) {
                return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
            }
            return bundle
        }
        return card.site ?? ""
    }

    static func icon(_ kind: String?) -> String {
        ["call": "phone.fill", "mailbox_send": "envelope.fill", "post": "square.and.pencil",
         "reply": "arrowshape.turn.up.left.fill"][kind ?? ""] ?? "paperplane.fill"
    }

    static func verb(_ kind: String?) -> String {
        ["call": "Called", "mailbox_send": "Emailed", "post": "Posted", "reply": "Replied"][kind ?? ""] ?? "Sent"
    }
}

/// The sites a task contacted, one card each from the daemon: shown as the sites row (APP-700), the first site and
/// "+N" opening the list of all, in chat and in the notch. Nothing is fetched.
struct LinkCardsRow: View {
    @Environment(\.inSlip) private var inSlip
    let cards: [ResultCard]
    @ObservedObject var model: NotchModel

    static func sites(_ cards: [ResultCard]) -> VisitedSites { VisitedSites(hosts: CardLayout.links(cards).compactMap(\.host)) }

    var body: some View {
        let sites = Self.sites(cards)
        // in a slip the sites sit at its foot (re.sites, SlipSites)
        if !sites.all.isEmpty && !inSlip { VisitedSitesView(sites: sites, model: model, leading: 0) }
    }
}

/// A file the task made: its icon and name; a click opens it in FERB's viewer. The name is selectable, and the
/// context menu and drag-out are every file card's own (FileCardMenu, APP-1222).
struct FileChip: View {
    let url: URL
    @ObservedObject var model: NotchModel
    @StateObject private var card = FileCardState()
    /// The place this card opens its file in (the FERB window's page; nil, the chat).
    @Environment(\.fileViewerSpot) private var viewerSpot
    @ObservedObject private var facts = GivenFileFacts.shared
    @State private var hovered = false
    func open() { card.open(url, with: model, in: viewerSpot) }
    /// NC-G52 (re.notch.trouble "A file that’s gone"): moved or deleted since, said on the chip without a click.
    private var gone: Bool { card.unavailable || facts.facts(url)?.missing == true }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Button(action: open) {
                HStack(spacing: 6) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().scaledToFit()
                        .frame(width: 16, height: 16)
                    SelectableName(text: url.lastPathComponent, size: Ink.label.size, weight: .medium, click: open,
                                   actions: CardAction.file(url, model: model, card: card))
                }
                .foregroundStyle(Tone.text)
                .padding(.horizontal, Space.s).frame(height: Metric.control)
                .background(hovered ? Tone.fill3 : Tone.fill1, in: Radius.shape(Radius.control))
                .cardHover($hovered, link: true, drawsFill: false, label: "file")
                .contentShape(Radius.shape(Radius.control))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open \(url.lastPathComponent)")
            .modifier(FileCardMenu(url: url, model: model, card: card))
            .opacity(gone ? 0.45 : 1)
            if gone { FileUnavailableLine() }
        }
        .onAppear { GivenFileFacts.shared.load(url) }
    }
}

/// Chips laid out left to right, wrapping to the next line. A chip wider than the whole row (a page's long name)
/// is given the row's width and cuts its words to fit, never running past the message (owner, 2026-12-05: "this box
/// not adjusting acc to space - FIX THEM ALL").
struct FlowRow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        let height = rows.last.map { $0.y + $0.height } ?? 0
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for index in row.items {
                let size = Self.size(subviews[index], within: bounds.width)
                subviews[index].place(at: CGPoint(x: x, y: bounds.minY + row.y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
        }
    }

    /// A chip's own size, or, wider than the row, its size at the row's width.
    private static func size(_ subview: LayoutSubview, within width: CGFloat) -> CGSize {
        let own = subview.sizeThatFits(.unspecified)
        guard width.isFinite, own.width > width else { return own }
        return subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
    }

    private struct Row { var items: [Int] = []; var y: CGFloat = 0; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = [Row()]
        for index in subviews.indices {
            let size = Self.size(subviews[index], within: width)
            if !rows[rows.count - 1].items.isEmpty && rows[rows.count - 1].width + spacing + size.width > width {
                let last = rows[rows.count - 1]
                rows.append(Row(y: last.y + last.height + spacing))
            }
            var row = rows[rows.count - 1]
            row.width += (row.items.isEmpty ? 0 : spacing) + size.width
            row.height = max(row.height, size.height)
            row.items.append(index)
            rows[rows.count - 1] = row
        }
        return rows.filter { !$0.items.isEmpty }
    }
}

// MARK: - Memory actions from a note card

@MainActor
extension NotchModel {
    /// Correct: the item's words become the owner's (`memory.edit`, journaled as the owner's edit).
    func correctMemory(itemID: String, text: String, done: @escaping (Bool) -> Void) {
        Task {
            do {
                _ = try await rpc.call("memory.edit", params: ["id": itemID, "content": text])
                conversation.settleNote(itemID: itemID, text: text)
                conversation.settleMemoryUse(itemID: itemID, words: text)
                saveConversation()
                done(true)
            } catch {
                showProblem(error, otherwise: FixWords.memoryNotChanged)
                done(false)
            }
        }
    }

    /// RQ-G24's Undo: the memory is set aside (`memory.retract`; the Memory page can bring it back), never deleted.
    func retractMemory(itemID: String, done: @escaping (Bool) -> Void) {
        Task {
            do {
                _ = try await rpc.call("memory.retract", params: ["id": itemID, "reason": "the owner, in the chat"])
                conversation.settleNote(itemID: itemID, retracted: true)
                saveConversation()
                done(true)
            } catch {
                showProblem(error, otherwise: FixWords.memoryNotChanged)
                done(false)
            }
        }
    }

    /// What a forget would delete, exactly (`memory.forget` without `confirm` deletes nothing).
    func forgetPlan(itemID: String, done: @escaping ([String]?) -> Void) {
        Task {
            do {
                let plan = try await rpc.call("memory.forget", params: ["id": itemID, "confirm": false])
                done(plan["will_delete"] as? [String] ?? [])
            } catch {
                showProblem(error, otherwise: FixWords.memoryNotChanged)
                done(nil)
            }
        }
    }

    /// Forget, after the owner saw what goes.
    func forgetMemory(itemID: String, done: @escaping (Bool) -> Void) {
        Task {
            do {
                _ = try await rpc.call("memory.forget", params: ["id": itemID, "confirm": true])
                conversation.settleNote(itemID: itemID, forgotten: true)
                conversation.settleMemoryUse(itemID: itemID, forgotten: true)
                saveConversation()
                done(true)
            } catch {
                showProblem(error, otherwise: FixWords.memoryNotChanged)
                done(false)
            }
        }
    }
}
