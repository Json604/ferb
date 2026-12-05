import AppKit
import FerbKit
import NotchCore
import SwiftUI

// Each kind of result FERB gives back, drawn as the thing it is on the one anatomy (ThingKit.swift; APP-1192, the
// redesign's re.thing.when, .sent, .paid, .files, .answers, .pictures, .undo). The facts come from the card; the
// words around them ("Goes off in 2 h", "10 min timer · rings at 6:42 PM", "In Documents › Lease") are written here
// from those facts. A fact the card doesn't carry is left out, never invented.

// MARK: - Words

enum ThingWords {
    /// "TODAY", "TOMORROW", else the weekday ("THU"): the day over a reminder's time.
    static func dayLabel(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        if days == 0 { return "TODAY" }
        if days == 1 { return "TOMORROW" }
        return weekday(date, calendar: calendar)
    }

    /// The weekday as Calendar's icon has it: "THU".
    static func weekday(_ date: Date, calendar: Calendar = .current) -> String {
        var style = Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone)
        style = style.weekday(.abbreviated)
        return date.formatted(style).uppercased()
    }

    /// The time without its half of the day: "6:30" (in a 24-hour Mac's own way, "18:30").
    static func clock(_ date: Date, calendar: Calendar = .current) -> String {
        let style = Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone)
        return date.formatted(style.hour(.defaultDigits(amPM: .omitted)).minute())
    }

    /// "6:42 PM".
    static func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

    /// "11:00 – 11:30 AM": the half of the day once when both share it.
    static func range(_ start: Date, _ end: Date, calendar: Calendar = .current) -> String {
        let a = time(start), b = time(end)
        let half = { (d: Date) in calendar.component(.hour, from: d) < 12 }
        if half(start) == half(end), let mark = a.range(of: #"[\s\u{202F}]*[AaPp]\.?[Mm]\.?$"#, options: .regularExpression) {
            return String(a[..<mark.lowerBound]) + " – " + b
        }
        return a + " – " + b
    }

    /// "Fri 5 Dec".
    static func shortDay(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }

    /// How soon, in words that change only when the words would (re.thing.when): "in 2 h", "in 10 min", "in 3 days".
    static func soon(_ date: Date, now: Date) -> String? {
        let seconds = date.timeIntervalSince(now)
        guard seconds > 0 else { return nil }
        let minutes = Int((seconds / 60).rounded(.up))
        if minutes < 60 { return "in \(minutes) min" }
        let hours = minutes / 60
        if hours < 24 { return "in \(hours) h" }
        let days = hours / 24
        return days == 1 ? "in 1 day" : "in \(days) days"
    }

    /// "Goes off in 2 h"; once due, "Went off at 6:30 PM".
    static func goesOff(_ date: Date, now: Date) -> String {
        soon(date, now: now).map { "Goes off " + $0 } ?? "Went off at " + time(date)
    }

    /// "4 days until it ends, last day Fri 5 Dec" (an end at local midnight closes the day before).
    static func untilEnd(_ end: Date, now: Date) -> String? {
        let last = CountdownTarget.lastDay(of: end) ?? end
        guard let soon = soon(end, now: now) else { return nil }
        return String(soon.dropFirst(3)) + " until it ends, last day " + shortDay(last)
    }

    /// "Tomorrow, Friday", "Today at 8:00 AM", "Monday", "Mon 8 Dec": a first or next run, in words.
    static func when(_ date: Date, now: Date = Date(), calendar: Calendar = .current, withTime: Bool) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        let weekday = date.formatted(.dateTime.weekday(.wide))
        let at = withTime ? " at " + time(date) : ""
        switch days {
        case 0: return "today" + (withTime ? at : "")
        case 1: return withTime ? "tomorrow" + at : "tomorrow, " + weekday
        case 2..<7: return weekday + at
        default: return shortDay(date) + at
        }
    }

    /// "10 min timer", "1 h timer", "1 h 30 min timer", "45 s timer".
    static func timerLength(started: Date?, ends: Date?) -> String? {
        guard let started, let ends, ends > started else { return nil }
        let seconds = Int(ends.timeIntervalSince(started).rounded())
        if seconds < 60 { return "\(seconds) s timer" }
        let minutes = Int((Double(seconds) / 60).rounded())
        if minutes < 60 { return "\(minutes) min timer" }
        let hours = minutes / 60, rest = minutes % 60
        return rest == 0 ? "\(hours) h timer" : "\(hours) h \(rest) min timer"
    }

    /// Where a file is, the way Finder's path bar reads it: "In Documents › Lease" (from the home folder).
    static func folder(of url: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> String {
        "In " + place(url.deletingLastPathComponent(), home: home)
    }

    static func place(_ folder: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> String {
        let parts = folder.standardizedFileURL.pathComponents, homeParts = home.standardizedFileURL.pathComponents
        let shown = parts.starts(with: homeParts) && parts.count > homeParts.count
            ? Array(parts.dropFirst(homeParts.count)) : Array(parts.dropFirst().suffix(3))
        return shown.joined(separator: " › ")
    }

    static func capitalized(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }

    /// "table for four".
    static func party(_ count: Int) -> String {
        let spelled = NumberFormatter.localizedString(from: NSNumber(value: count), number: .spellOut)
        return "table for " + (count <= 10 ? spelled : String(count))
    }

    /// A person's one initial on their face.
    static func initial(_ name: String?) -> String {
        let person = (name ?? "").split(separator: "@").first.map(String.init) ?? ""
        return person.first(where: { $0.isLetter || $0.isNumber }).map { String($0).uppercased() } ?? "?"
    }
}

// MARK: - Undo

/// The Undo of each result, as FERB reports it (`undo` on the card, `result.undo` events) and while the owner's press
/// is on its way ("Undoing", "Putting it back"): one place, so the same thing shown twice says the same.
@MainActor
final class ResultUndo: ObservableObject {
    static let shared = ResultUndo()
    @Published private(set) var phases: [String: UndoPhase] = [:]
    /// Undos FERB no longer knows (gone with no reason): no verb at all.
    @Published private(set) var hidden: Set<String> = []
    private var asked: Set<String> = []

    func phase(_ undo: ResultThingFacts.Undo?) -> UndoPhase? {
        guard let undo, !hidden.contains(undo.id) else { return nil }
        if let shown = phases[undo.id] { return shown }
        return Self.phase(undo)
    }

    static func phase(_ undo: ResultThingFacts.Undo) -> UndoPhase? {
        switch undo.state {
        case "can": return .can
        case "undone": return .undone(undo.words ?? "Removed")
        case "gone": return undo.why.map { .gone($0) } ?? nil
        default: return nil
        }
    }

    /// A `result.undo` event: the undo's state now.
    func receive(_ data: [String: Any]) {
        guard let undo = ResultThingFacts.Undo(data) else { return }
        take(undo)
    }

    private func take(_ undo: ResultThingFacts.Undo) {
        if let phase = Self.phase(undo) { phases[undo.id] = phase; hidden.remove(undo.id) } else { hidden.insert(undo.id) }
    }

    /// The live state of the undos a turn's cards carry (a card keeps the state it had when the outcome was made), asked
    /// once per id while the app runs.
    func refresh(_ ids: [String], model: NotchModel) async {
        let fresh = ids.filter { !asked.contains($0) }
        guard !fresh.isEmpty else { return }
        asked.formUnion(fresh)
        guard let answer = try? await model.rpc.call("results.undos", params: ["ids": fresh]),
              let undos = answer["undos"] as? [Any] else { return }
        for item in undos { if let undo = ResultThingFacts.Undo(item) { take(undo) } }
    }

    func undo(_ id: String, model: NotchModel) { run(id, "results.undo", busy: .undoing, model: model) }
    func putBack(_ id: String, model: NotchModel) { run(id, "results.put_back", busy: .puttingBack, model: model) }

    /// Where one undo stands now (its press on its way, or FERB's answer).
    func set(_ id: String, _ phase: UndoPhase) { phases[id] = phase }

    private func run(_ id: String, _ method: String, busy: UndoPhase, model: NotchModel) {
        let before = phases[id]
        phases[id] = busy
        Task {
            do {
                let answer = try await model.rpc.call(method, params: ["id": id])
                let undo = ResultThingFacts.Undo(id: id, state: answer["state"] as? String ?? (busy == .undoing ? "undone" : "can"),
                                                 words: answer["words"] as? String, why: answer["why"] as? String)
                take(undo)
            } catch {
                phases[id] = before
                model.showProblem(error, otherwise: busy == .undoing ? "FERB couldn’t undo that." : "FERB couldn’t put that back.")
            }
        }
    }
}

/// A thing's Undo, wired: the card's undo with the owner's press.
private struct UndoWiring {
    let phase: UndoPhase?
    let undo: () -> Void
    let putBack: () -> Void

    @MainActor init(_ card: ResultCard, model: NotchModel?, live: Bool, store: ResultUndo) {
        guard live, let model, let facts = card.facts.undo else { phase = nil; undo = {}; putBack = {}; return }
        phase = store.phase(facts)
        undo = { store.undo(facts.id, model: model) }
        putBack = { store.putBack(facts.id, model: model) }
    }
}

// MARK: - When

/// A reminder, an event or a schedule just set; a timer set or rung; a schedule changed (re.thing.when).
struct WhenThing: View {
    let card: ResultCard
    var model: NotchModel?
    @Environment(\.cardsLive) private var live
    @ObservedObject private var undos = ResultUndo.shared

    var body: some View {
        if card.isTimer, let model {
            TimerThing(card: card, model: model)
        } else if card.kind == "calendar" {
            calendarEvent
        } else if card.changed {
            changed
        } else if card.kind == "schedule" || card.repeatRule != nil {
            repeating
        } else {
            reminder
        }
    }

    private var wiring: UndoWiring { UndoWiring(card, model: model, live: live, store: undos) }

    /// A reminder: the time is the visual, how soon is said in words.
    private var reminder: some View {
        let undo = wiring
        return TimelineView(.everyMinute) { context in
            ThingRow(card.what ?? "", line: card.whenDate.map { ThingWords.goesOff($0, now: live ? context.date : $0) },
                     undo: undo.phase, onUndo: undo.undo, onPutBack: undo.putBack) {
                if let when = card.whenDate {
                    TimeBlock(ThingWords.dayLabel(when, now: context.date), ThingWords.clock(when))
                }
            }
        }
    }

    /// Something that repeats: its time, and its days lit in a week; its rule; how long is left or when it first runs.
    private var repeating: some View {
        let undo = wiring
        return TimelineView(.everyMinute) { context in
            ThingRow(card.what ?? "", line: rule, foot: foot(now: context.date),
                     undo: undo.phase, onUndo: undo.undo, onPutBack: undo.putBack) {
                RepeatBlock(card.whenDate.map { ThingWords.clock($0) } ?? "", days: card.facts.days)
            } verbs: {
                if card.kind == "schedule", let model, live {
                    Verb("Change") { model.onOpenWeek?() }
                }
            }
        }
    }

    private var rule: String? {
        guard let rule = card.repeatRule ?? card.watch else { return nil }
        let words = ThingWords.capitalized(rule)
        return card.repeatRule != nil && card.watch != nil ? words + ", " + (card.watch ?? "") : words
    }

    private func foot(now: Date) -> String? {
        if live, let end = card.untilDate, let left = ThingWords.untilEnd(end, now: now) { return left }
        if card.kind == "schedule", let first = LiveProgress.time(card.facts.firstRun) ?? card.whenDate, first > now {
            return "First one " + ThingWords.when(first, now: now, withTime: false)
        }
        return nil
    }

    /// A schedule changed in place: what changed, the old struck through above the new (T-1066's facts).
    private var changed: some View {
        let undo = wiring
        return VStack(alignment: .leading, spacing: Space.s) {
            ThingRow(card.what ?? "", line: "Schedule changed",
                     foot: card.nextRunDate.map { "Next one " + ThingWords.when($0, withTime: true) },
                     undo: undo.phase, onUndo: undo.undo, onPutBack: undo.putBack) {
                RepeatBlock(card.whenDate.map { ThingWords.clock($0) } ?? "", days: card.facts.days)
            }
            if card.wasRepeat != nil || card.wasRequest != nil {
                Inset {
                    if let was = card.wasRepeat {
                        WasNow(label: "When", was: ThingWords.capitalized(was), now: ThingWords.capitalized(card.repeatRule ?? ""))
                    }
                    if let was = card.wasRequest {
                        WasNow(label: "Instructions", was: was, now: card.request ?? "")
                    }
                }
            }
        }
    }

    /// An event FERB put in a calendar: its date, its time range, which calendar and who is invited.
    private var calendarEvent: some View {
        let undo = wiring
        let start = card.whenDate, end = LiveProgress.time(card.facts.end)
        let range = start.map { s in end.map { ThingWords.range(s, $0) } ?? ThingWords.time(s) }
        let invited = card.facts.detail ?? card.facts.invited.map { $0.isEmpty ? "no one invited" : "\($0.count) invited" }
        let foot = [card.facts.calendar.map { $0 + " calendar" }, invited].compactMap { $0 }.joined(separator: " · ")
        return ThingRow(card.what ?? "", line: range, foot: foot.isEmpty ? nil : foot,
                        undo: undo.phase, onUndo: undo.undo, onPutBack: undo.putBack) {
            if let start { DateBlock(ThingWords.weekday(start), String(Calendar.current.component(.day, from: start))) }
        } verbs: {
            if let start, let model, live {
                Verb("Open") { model.openURL(URL(string: "ical://date/\(Int(start.timeIntervalSinceReferenceDate))") ?? URL(fileURLWithPath: "/")) }
            }
        }
    }
}

/// A timer, running: the only result whose digits count down, in the timer's orange; rung, its ring full with Done,
/// Repeat and Stop (re.thing.when). What it says after comes from FERB's row (DMN-548) as the older card did.
struct TimerThing: View {
    let card: ResultCard
    @ObservedObject var model: NotchModel
    /// The timer's arrival delivered into the chat (its reminder card): it rang.
    var rung = false
    @Environment(\.cardsLive) private var live
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// AV-G16 (cards.timer): a timer that has just rung glides down into its place at the chat's foot.
    @State private var glided = false

    private var record: TimerRecord? { card.timerID.flatMap { model.timerRecords[$0] } }
    private var ends: Date? { card.timerEnds }

    /// It rang a moment ago, here: its one box has just moved to the chat's foot (APP-769). A box restored from the
    /// saved chat, or seen later, doesn't move (APP-571).
    private var justRang: Bool {
        guard live, rung, record?.state != .cancelled, let ends else { return false }
        return Date().timeIntervalSince(ends) < 15
    }

    var body: some View {
        let gliding = justRang && !glided && !reduceMotion
        Group {
            if live, !rung, record?.state ?? .running == .running, let ends, ends > Date() {
                TimelineView(.periodic(from: Date(), by: 1)) { context in row(now: context.date) }
            } else {
                row(now: Date())
            }
        }
        .offset(y: gliding ? -Space.xl : 0)
        .opacity(gliding ? 0 : 1)
        .onAppear {
            if live { model.needTimerState(card.timerID) }
            if justRang, !glided { withAnimation(Motion.move) { glided = true } }
        }
    }

    private func row(now: Date) -> some View {
        let cancelled = record?.state == .cancelled
        let fired = rung || record?.state == .fired || (ends.map { $0 <= now } ?? false)
        let length = ThingWords.timerLength(started: card.startedDate, ends: ends)
        let at = ends.map { (fired ? "rang at " : "rings at ") + ThingWords.time($0) }
        // AV-G13: when FERB says when it was cancelled (DMN-626), the lab's "Cancelled at 10:39 AM"; else as before
        let line = cancelled ? record?.cancelledAt.map { "Cancelled at " + CardTime.time($0) }
                ?? [length, "cancelled"].compactMap { $0 }.joined(separator: " · ")
            : [length, at].compactMap { $0 }.joined(separator: " · ")
        let left = ends.map { $0.timeIntervalSince(now) } ?? 0
        let fraction = cancelled ? 0 : ends.flatMap { TimerClock.remaining(started: card.startedDate, ends: $0, now: now) } ?? 0
        return ThingRow(card.what ?? card.title ?? "Timer", line: line.isEmpty ? nil : line) {
            TimerBlock(TimerClock.countdown(left), fraction: fraction, done: fired && !cancelled,
                       filling: justRang && !glided && !reduceMotion, cancelled: cancelled)
        } verbs: {
            if live, let id = card.timerID {
                if fired && model.timerAlertOpen(id) {
                    if card.started != nil { Verb("Repeat") { model.repeatTimer(id) } }
                    Verb("Stop", .primary) { model.stopTimerAlert(id) }
                } else if !fired && !cancelled {
                    Verb("Cancel", .quiet) { model.cancelTimer(id) }
                }
            }
        }
    }
}

/// "What have I got scheduled?": the list itself, each schedule's name, rule and next run or state (T-1066).
struct SchedulesThing: View {
    let card: ResultCard

    var body: some View {
        let rows = card.schedules ?? []
        VStack(alignment: .leading, spacing: 0) {
            Text(rows.isEmpty ? "No schedules" : rows.count == 1 ? "1 schedule" : "\(rows.count) schedules")
                .ink(.caption, .faint).padding(.bottom, Space.xs)
            if !rows.isEmpty {
                Divided {
                    ForEach(rows, id: \.id) { row in
                        ScheduleLine(name: row.name, rule: rule(row), paused: row.state == "paused", next: next(row))
                    }
                }
            }
        }
    }

    private func rule(_ row: ScheduleListRow) -> String {
        ThingWords.capitalized(row.repeatRule) + (row.watch.map { ", " + $0 } ?? "")
    }

    private func next(_ row: ScheduleListRow) -> String {
        if row.state == "paused" { return "Paused" }
        if row.state != "active" { return ThingWords.capitalized(row.state) }
        return row.nextRunDate.map { "Next: " + ThingWords.when($0, withTime: true) } ?? ""
    }
}

/// A table booked: the date is the visual; no Undo (cancelling goes through the place, re.thing.when).
struct BookingThing: View {
    let card: ResultCard
    var model: NotchModel?
    @Environment(\.cardsLive) private var live

    var body: some View {
        let when = card.whenDate
        let held = LiveProgress.time(card.facts.heldUntil)
        let isHeld = held != nil || card.facts.held == true
        let line = [when.map(ThingWords.time), card.facts.detail
                    ?? held.map { "held until " + ThingWords.time($0).replacingOccurrences(of: ":00", with: "") + " " + ThingWords.when($0, withTime: false) }
                    ?? card.facts.party.map(ThingWords.party)].compactMap { $0 }.joined(separator: " · ")
        let foot = card.facts.foot ?? (isHeld ? "Held, not paid"
            : [card.facts.under.map { "Under " + $0 }, card.facts.distance].compactMap { $0 }.joined(separator: " · "))
        ThingRow(card.place ?? "", line: line.isEmpty ? nil : line, foot: foot.isEmpty ? nil : foot) {
            if let when { DateBlock(ThingWords.weekday(when), String(Calendar.current.component(.day, from: when))) }
        } verbs: {
            if live, let model, let address = card.facts.address,
               let maps = URL(string: "maps://?daddr=" + (address.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")) {
                Verb("Directions") { model.openURL(maps) }
            }
        }
    }
}

// MARK: - Sent and paid

/// What FERB sent for the owner, as what was sent: an email as a letter, a message as the message, a reply naming its
/// thread, a call with what came of it (re.thing.sent). No Undo on anything that has left his hands.
struct SentThing: View {
    let card: ResultCard
    var model: NotchModel?
    @Environment(\.cardsLive) private var live

    private var place: String {
        if let bundle = card.app {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) {
                return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
            }
            return bundle
        }
        return card.site ?? ""
    }

    private var facts: ResultThingFacts { card.facts }
    private var recipient: String { card.recipient ?? place }
    private var isMail: Bool { ["mailbox_send", "reply"].contains(kind ?? "") }
    /// A call the worker reported without a send record is its own card type (e1 10).
    private var kind: String? { card.type == "call" ? "call" : card.kind }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            ThingRow(title, line: line, foot: card.account.map { "From " + $0 }) {
                FaceBlock(ThingWords.initial(kind == "call" ? (card.recipient ?? place) : recipient))
            } verbs: {
                if live, let model {
                    if kind == "call" {
                        if let number = facts.number, let tel = URL(string: "tel:" + number.filter { !$0.isWhitespace }) {
                            Verb("Call back", .quiet) { model.openURL(tel) }
                        }
                    } else if let verb = verb {
                        Verb(verb) { open(model) }
                    }
                }
            }
            if let words = facts.words, !isMail {
                // the words as they went, in his own blue: they are his words
                HStack {
                    Spacer(minLength: 60)
                    Text(words).ink(.note, color: .white).fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, Space.m).padding(.vertical, Space.s)
                        .background(Lamp.blue, in: Radius.shape(Radius.surface))
                }
            } else if facts.firstLines != nil || !(facts.attachments ?? []).isEmpty {
                Inset {
                    if let first = facts.firstLines { FirstLines(text: first, lines: kind == "reply" ? 2 : 3) }
                    ForEach(Array((facts.attachments ?? []).enumerated()), id: \.offset) { _, file in
                        HStack { AttachmentTile(file: file); Spacer(minLength: 0) }
                    }
                }
            }
        }
    }

    private var title: String {
        switch kind {
        case "call": return facts.outcome ?? recipient
        case "mailbox_send", "reply": return facts.subject ?? "To " + recipient
        default: return "To " + recipient
        }
    }

    private var line: String? {
        switch kind {
        case "call":
            return ["Called " + recipient, facts.said].compactMap { $0 }.joined(separator: " · ")
        case "mailbox_send", "reply":
            guard facts.subject != nil else { return place.isEmpty ? nil : "In " + place }
            if facts.thread == true { return "To \(recipient) · in the same thread" }
            return ["To " + recipient, facts.address].compactMap { $0 }.joined(separator: " · ")
        default:
            return ([place.isEmpty ? nil : "In " + place, facts.delivered] as [String?]).compactMap { $0 }
                .joined(separator: " · ").nilIfEmpty
        }
    }

    private var verb: String? {
        switch card.app {
        case "com.apple.mail": return "Open in Mail"
        case "com.apple.MobileSMS": return "Open Messages"
        case .some: return "Open"
        case nil: return facts.open != nil || card.site != nil ? "Open" : nil
        }
    }

    private func open(_ model: NotchModel) {
        if let link = facts.open.flatMap(URL.init(string:)), ["message", "https", "sms", "imessage"].contains(link.scheme ?? "") {
            model.openURL(link)
        } else if let bundle = card.app, let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) {
            NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
        } else if let site = card.site {
            model.openSite(site)
        }
    }
}

/// A letter FERB saved as a draft and didn't send (e1 10, re.thing.failed): to whom, that it waits in Drafts, and
/// FERB's note about it.
struct DraftThing: View {
    let card: ResultCard
    var body: some View {
        ThingRow(card.what ?? card.title ?? "Draft", line: "To \(card.recipient ?? "") · saved in Drafts, not sent",
                 foot: card.facts.note) {
            FaceBlock(ThingWords.initial(card.recipient))
        }
    }
}

/// A file that went with a letter, as the file (the kit's GivenView document tile).
private struct AttachmentTile: View {
    let file: ResultThingFacts.Attachment

    private var kind: String {
        file.kind ?? (URL(fileURLWithPath: file.name).pathExtension.uppercased()).nilIfEmpty ?? "File"
    }

    /// "12 pages · 2.1 MB", from what the upload's receipt says.
    private var detail: String? {
        if let detail = file.detail { return detail }
        let parts = [file.pages.map { $0 == 1 ? "1 page" : "\($0) pages" },
                     file.size.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) }]
        return parts.compactMap { $0 }.joined(separator: " · ").nilIfEmpty
    }
    var body: some View {
        HStack(spacing: Space.s) {
            PageGlyph(kind: kind)
            VStack(alignment: .leading, spacing: 1) {
                Text(file.name).ink(.label).lineLimit(1).truncationMode(.middle)
                if let detail { Text(detail).ink(.caption, .faint).lineLimit(1) }
            }
        }
        .padding(.horizontal, Space.s)
        .frame(height: 52).frame(maxWidth: 190, alignment: .leading)
        .background(Tone.fill2, in: Radius.shape(Radius.inner))
    }
}

/// A payment, as a receipt: the amount is the visual; to whom, with which saved card (its name, never digits:
/// ORCH-321), that the owner said yes, and what it was for (re.thing.paid). A refund the same way. No Undo.
struct ReceiptThing: View {
    let card: ResultCard
    var model: NotchModel?
    @Environment(\.cardsLive) private var live
    @Environment(\.fileViewerSpot) private var viewerSpot

    var body: some View {
        let refund = card.type == "refund"
        ThingRow(card.merchant ?? card.site ?? "Payment", line: line(refund), foot: foot(refund)) {
            if let amount = card.amount { AmountBlock(amount) } else { AmountNotRead() }
        } verbs: {
            if live, let model {
                if refund, let email = (card.facts.email ?? card.facts.url).flatMap(URL.init(string:)),
                   ["https", "message"].contains(email.scheme ?? "") {
                    Verb("Their email") { model.openURL(email) }
                } else if !refund, let receipt = card.facts.receipt ?? card.facts.url {
                    Verb("Receipt") {
                        if receipt.hasPrefix("/") { model.openFile(URL(fileURLWithPath: receipt), in: viewerSpot) }
                        else if let url = URL(string: receipt), url.scheme == "https" { model.openURL(url) }
                    }
                }
            }
        }
    }

    private func line(_ refund: Bool) -> String? {
        if refund {
            if let detail = card.facts.detail { return detail }
            return ["To your " + (card.savedCard ?? "card"), card.facts.arrives].compactMap { $0 }.joined(separator: " · ")
        }
        return [card.savedCard, "you approved"].compactMap { $0 }.joined(separator: " · ")
    }

    private func foot(_ refund: Bool) -> String? {
        if refund { return card.facts.reason }
        if let site = card.site, site != card.merchant, card.merchant != nil {
            return (card.facts.purpose.map { $0 + " · through " } ?? "Through ") + site
        }
        return card.facts.purpose
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
