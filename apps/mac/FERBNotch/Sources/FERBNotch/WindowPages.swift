import AppKit
import Combine
import SwiftUI
import NotchCore
import FerbKit

// History and Week ahead (the redesign's re.window.history and re.window.week, T-1369): what ended, by day, and what
// will happen, by day. Their data and actions are the store's (`tasks.list`, `schedules.*`, `reminders.*`).

// MARK: - History

/// The requests that ended before today, by the day they ended, newest first.
enum HistoryDays {
    struct Day: Identifiable, Equatable {
        let id: Date
        let rows: [TaskHistoryRow]
    }

    static func group(_ tasks: [TaskHistoryRow], now: Date = Date(), calendar: Calendar = .current) -> [Day] {
        let today = calendar.startOfDay(for: now)
        var byDay: [Date: [TaskHistoryRow]] = [:]
        for row in tasks where !PlaceRequest.isOngoing(row) {
            guard let end = PlaceRequest.ended(row) else { continue }
            let day = calendar.startOfDay(for: end)
            if day < today { byDay[day, default: []].append(row) }
        }
        return byDay.keys.sorted(by: >).map { day in
            Day(id: day, rows: (byDay[day] ?? []).sorted {
                (PlaceRequest.ended($0) ?? .distantPast) > (PlaceRequest.ended($1) ?? .distantPast)
            })
        }
    }
}

/// History: a ledger of what ended, one line each (its name, what came of it, when), by day; one opens its page. Refresh
/// reads the list again; Show older tasks reads the next page (`tasks.list` `before`). The lab's search is left out:
/// FERB has no call that finds requests by their words (`data.search` finds rows of the store's tables).
struct HistoryBoard: View {
    @ObservedObject var store: FERBWindowStore
    @ObservedObject var selection: FERBWindowSelection
    var now = Date()
    @State private var showingOlder: Bool
    @State private var refreshing = false

    init(store: FERBWindowStore, selection: FERBWindowSelection, now: Date = Date(), showingOlder: Bool = false) {
        self.store = store
        self.selection = selection
        self.now = now
        _showingOlder = State(initialValue: showingOlder)
    }

    private var days: [HistoryDays.Day] { HistoryDays.group(store.tasks, now: now) }
    private var loading: Bool { store.answeredAt[.today] == nil && store.tasks.isEmpty && store.problem == nil }

    var body: some View {
        PlacePage("History", "Everything FERB did, by day. Open one to see its whole story.", trailing: { refresh }) {
            VStack(alignment: .leading, spacing: Space.l) {
                WindowNotes(store: store)
                if loading {
                    ForEach(0..<2, id: \.self) { index in
                        PlaceLoadingShelf(title: [190, 140][index]) {
                            ForEach(0..<3, id: \.self) { row in skeletonRow(row) }
                        }
                    }
                } else {
                    if days.isEmpty && !store.moreTasks {
                        PlaceEmptyCard(store.tasks.isEmpty ? "No tasks yet." : "Nothing before today yet.")
                    }
                    ForEach(days) { day in
                        VStack(alignment: .leading, spacing: Space.s) {
                            PlaceShelfHead(PlaceTime.heading(day.id, now: now))
                            PlaceLedger {
                                ForEach(day.rows) { row in
                                    HistoryRow(row: row) {
                                        withAnimation(Motion.enter) {
                                            selection.opened = OpenedRequest(taskID: row.id, from: .history)
                                        }
                                    }
                                }
                            }
                        }
                        .transition(.arrive)
                    }
                    if store.moreTasks {
                        HStack {
                            Spacer(minLength: 0)
                            ActionButton("Show older tasks", phase: showingOlder ? .working("Showing older tasks") : .idle,
                                         compact: true) {
                                showingOlder = true
                                Task {
                                    await store.loadTasks(more: true)
                                    showingOlder = false
                                }
                            }
                            Spacer(minLength: 0)
                        }
                    }
                }
            }
            .animation(Motion.move, value: days.map(\.id))
        }
    }

    /// Today's Refresh, kept: the list is read again.
    private var refresh: some View {
        Button {
            refreshing = true
            Task {
                await store.loadTasks()
                refreshing = false
            }
        } label: {
            Image(systemName: "arrow.clockwise").font(.system(size: 12, weight: .semibold))
        }
        .buttonStyle(.ferb(.quiet, compact: true))
        .disabled(refreshing)
        .help("Refresh tasks")
        .accessibilityLabel("Refresh tasks")
    }

    private func skeletonRow(_ index: Int) -> some View {
        HStack(spacing: Space.m) {
            SkeletonRow(title: [170, 220, 150][index % 3], line: [240, 200, 260][index % 3])
            Spacer()
            Skeleton(width: 36, height: 9)
        }
        .padding(.vertical, Space.s)
    }
}

/// One thing FERB did: its name, what came of it in one line (red when it couldn't, quiet when the owner stopped it),
/// and when it ended. A click opens its page.
struct HistoryRow: View {
    let row: TaskHistoryRow
    let open: () -> Void

    var body: some View {
        let end = PlaceRequest.endLine(row)
        Button(action: open) {
            HStack(spacing: Space.m) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.name.isEmpty ? row.id : row.name).ink(.strong).lineLimit(1)
                    Text(end.words).ink(.note, color: end.color).lineLimit(1)
                }
                Spacer(minLength: Space.s)
                if let at = PlaceRequest.ended(row) {
                    Text(PlaceTime.clock(at)).ink(.caption, .faint).monospacedDigit().frame(minWidth: 44, alignment: .trailing)
                }
            }
            .padding(.vertical, Space.s)
            .contentShape(Rectangle())
        }
        .buttonStyle(SinkOnly())
        .pointingHand()
        .accessibilityLabel((row.name.isEmpty ? row.id : row.name) + ", " + end.words)
    }
}

// MARK: - Week ahead

/// One thing that will happen: a schedule's next run, or a reminder or a timer.
enum WeekThing: Identifiable, Equatable {
    case schedule(ScheduleRow)
    case reminder(ReminderRow)

    var id: String {
        switch self {
        case .schedule(let row): return "schedule " + row.id
        case .reminder(let row): return "reminder " + row.id
        }
    }

    /// Its next time.
    var at: Date? {
        switch self {
        case .schedule(let row): return row.nextRun
        case .reminder(let row): return row.at
        }
    }

    var title: String {
        switch self {
        case .schedule(let row): return row.name.isEmpty ? row.request : row.name
        case .reminder(let row): return row.name.isEmpty ? row.message : row.name
        }
    }
}

/// The week as one list by day: Today, Tomorrow, the days after, then Later and Paused. Each thing appears once, at
/// its next time.
enum WeekDays {
    struct Day: Identifiable, Equatable {
        enum Kind: Equatable { case day, later, paused }
        let id: String
        let kind: Kind
        let things: [WeekThing]
    }

    static func group(schedules: [ScheduleRow], reminders: [ReminderRow], now: Date = Date(),
                      calendar: Calendar = .current) -> [Day] {
        let today = calendar.startOfDay(for: now)
        var dated: [WeekThing] = reminders.map(WeekThing.reminder)
        var later: [WeekThing] = []
        var paused: [WeekThing] = []
        for row in schedules {
            switch row.state {
            case "active" where row.nextRun != nil: dated.append(.schedule(row))
            case "paused": paused.append(.schedule(row))
            default: later.append(.schedule(row))
            }
        }
        var days: [Date: [WeekThing]] = [:]
        for thing in dated {
            guard let at = thing.at else { later.append(thing); continue }
            let offset = calendar.dateComponents([.day], from: today, to: calendar.startOfDay(for: at)).day ?? 0
            if offset < 7 { days[max(today, calendar.startOfDay(for: at)), default: []].append(thing) }
            else { later.append(thing) }
        }
        var out: [Day] = days.keys.sorted().map { day in
            let offset = calendar.dateComponents([.day], from: today, to: day).day ?? 0
            let title = offset == 0 ? "Today"
                : offset == 1 ? "Tomorrow · " + PlaceTime.day(day, now: now, calendar: calendar)
                : PlaceTime.day(day, now: now, calendar: calendar)
            return Day(id: title, kind: .day, things: (days[day] ?? []).sorted { ($0.at ?? .distantFuture) < ($1.at ?? .distantFuture) })
        }
        if !later.isEmpty {
            out.append(Day(id: "Later", kind: .later, things: later.sorted { ($0.at ?? .distantFuture) < ($1.at ?? .distantFuture) }))
        }
        if !paused.isEmpty { out.append(Day(id: "Paused", kind: .paused, things: paused)) }
        return out
    }

    /// The first thing still to come, for the page's subtitle: a running timer shows its own countdown, so it isn't it.
    static func next(_ days: [Day], now: Date = Date()) -> WeekThing? {
        days.filter { $0.kind != .paused }.flatMap(\.things)
            .filter { thing in
                if case .reminder(let row) = thing, row.isTimer { return false }
                return (thing.at ?? .distantPast) > now
            }
            .min { $0.at! < $1.at! }
    }
}

/// Week ahead: schedules, reminders and timers by day, each at its next time, with every control the Schedules &
/// Reminders page had: a schedule's Pause and Resume (its switch) and Cancel, its end, how often it failed in a row and
/// why; a reminder's or a timer's Cancel. The full instruction opens under its name (T-1055).
struct WeekBoard: View {
    @ObservedObject var store: FERBWindowStore
    var now = Date()
    /// FERB's answer to the owner's last change of a thing, said in its row (by the thing's id), and the switch as he
    /// set it until FERB has answered: kept here, as a row moves to another day when it is paused or resumed.
    @State private var answers: [String: String]
    @State private var switched: [String: Bool] = [:]
    @State private var working: Set<String> = []
    /// A schedule's Cancel asks first: it won't run again (APP-1168).
    @State private var asking: PlaceConfirmation?

    init(store: FERBWindowStore, now: Date = Date(), answers: [String: String] = [:]) {
        self.store = store
        self.now = now
        _answers = State(initialValue: answers)
    }

    private var days: [WeekDays.Day] { WeekDays.group(schedules: store.schedules, reminders: store.reminders, now: now) }
    private var loading: Bool {
        store.answeredAt[.week] == nil && store.schedules.isEmpty && store.reminders.isEmpty && store.problem == nil
    }

    var body: some View {
        PlacePage("Week ahead", subtitle) {
            VStack(alignment: .leading, spacing: Space.l) {
                if let problem = store.problem { Problem(problem).textSelection(.enabled).transition(.arrive) }
                if loading {
                    ForEach(0..<3, id: \.self) { index in
                        PlaceLoadingShelf(title: [60, 190, 150][index]) {
                            ForEach(0..<(index == 1 ? 2 : 1), id: \.self) { row in
                                HStack(spacing: Space.m) {
                                    Skeleton(width: 56, height: 10)
                                    SkeletonRow(title: [180, 220][row], line: [140, 200][row])
                                    Spacer()
                                    Skeleton(width: 34, height: 20, radius: 10)
                                }
                                .padding(.vertical, Space.s)
                            }
                        }
                    }
                } else if days.isEmpty {
                    empty
                } else {
                    ForEach(days) { day in
                        VStack(alignment: .leading, spacing: Space.s) {
                            PlaceShelfHead(day.id)
                            PlaceLedger {
                                ForEach(day.things) { thing in
                                    WeekRow(thing: thing, kind: day.kind, now: now, answer: answers[thing.id],
                                            switched: switched[thing.id], working: working.contains(thing.id),
                                            change: { row, action, on in
                                                if action == "cancel" {
                                                    asking = Self.cancelQuestion(row) { change(thing.id, row, action, on) }
                                                } else {
                                                    change(thing.id, row, action, on)
                                                }
                                            },
                                            cancel: { row in cancel(thing.id, row) })
                                }
                            }
                        }
                    }
                }
            }
            .animation(Motion.move, value: days)
        }
        .overlay { PlaceConfirmLayer(asking: $asking) }
        // APP-884: a timer set, cancelled or fired, or a run ended elsewhere shows here without reopening the page
        .onReceive(NotificationCenter.default.publisher(for: .ferbSchedulesChanged)) { _ in
            Task { await store.loadSchedules() }
        }
    }

    /// A schedule's Cancel's question (APP-1168): pausing is the switch beside it, so this is for good.
    static func cancelQuestion(_ row: ScheduleRow, _ run: @escaping () -> Void) -> PlaceConfirmation {
        PlaceConfirmation(title: "Cancel “\(row.name.isEmpty ? row.request : row.name)”?",
                          message: "It won’t run again. To pause it instead, use its switch.",
                          act: "Cancel schedule", keep: "Keep it") { run() }
    }

    /// A schedule paused, resumed or cancelled (`schedules.change`): FERB's own line about it is said in its row.
    private func change(_ id: String, _ row: ScheduleRow, _ action: String, _ on: Bool?) {
        switched[id] = on
        working.insert(id)
        Task {
            await store.change(row, action)
            withAnimation(Motion.enter) { answers[id] = store.problem == nil ? store.note : nil }
            switched[id] = nil
            working.remove(id)
        }
    }

    private func cancel(_ id: String, _ row: ReminderRow) {
        working.insert(id)
        Task {
            await store.cancel(row)
            working.remove(id)
        }
    }

    private var subtitle: String {
        guard !days.isEmpty else { return "What FERB will do for you, and when." }
        var words = ""
        if let next = WeekDays.next(days, now: now), let at = next.at {
            let today = Calendar.current.isDate(at, inSameDayAs: now)
            let day = CardTime.day(at, now: now)
            words = "Next: \(next.title)" + (today ? " at " : ", " + (day == "Tomorrow" ? "tomorrow" : day) + " at ")
                + PlaceTime.clock(at) + "."
        }
        let failing = store.schedules.filter { $0.failures > 0 }.count
        if failing > 0 {
            words += (words.isEmpty ? "" : " ") + (failing == 1 ? "One keeps failing." : "\(PlaceCount.words(failing).capitalized) keep failing.")
        }
        return words.isEmpty ? "What FERB will do for you, and when." : words
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("Nothing is planned this week.").ink(.title)
                Text("Ask FERB to do something regularly or to remind you of something, and it appears here on the day it will happen, with a switch to pause it.")
                    .ink(.body, .dim).fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: Space.s) {
                Text("For example").ink(.caption, .faint).padding(.leading, Space.xs)
                PlaceLedger {
                    ForEach(["“Give me a morning brief every weekday at 8.”", "“Remind me to call Maya at 6.”",
                             "“Check the flight price every morning and tell me if it drops.”"], id: \.self) { words in
                        HStack {
                            Text(words).ink(.body, .dim)
                            Spacer()
                        }
                        .padding(.vertical, Space.s + 2)
                    }
                }
            }
        }
    }
}

/// One thing in the week at its next time: when, what, how it repeats (or that it happens once), and its control. A
/// schedule's switch is on while it will run and off while paused, with Cancel beside it; a reminder has Cancel; a
/// running timer counts down in the timer's orange with its ring and ✕. A schedule that keeps failing says so in red,
/// with FERB's reason.
struct WeekRow: View {
    let thing: WeekThing
    let kind: WeekDays.Day.Kind
    var now = Date()
    /// FERB's answer to the owner's last change of it.
    var answer: String?
    /// The switch as the owner set it, until FERB has answered.
    var switched: Bool?
    var working = false
    let change: (ScheduleRow, String, Bool?) -> Void
    let cancel: (ReminderRow) -> Void
    @State private var open = false

    var body: some View {
        switch thing {
        case .reminder(let row) where row.isTimer:
            TimelineView(.periodic(from: now, by: 1)) { context in
                line(time: Self.left(row, at: context.date), timeColor: Lamp.orange, title: thing.title,
                     words: Self.timerWords(row), detail: nil) {
                    HStack(spacing: Space.s) {
                        ProgressRing(Self.fraction(row, at: context.date), tint: Lamp.orange, line: 2).frame(width: 14, height: 14)
                        IconButton("xmark", label: "Cancel the timer", size: 20) { cancel(row) }.disabled(working)
                    }
                }
            }
        case .reminder(let row):
            line(time: time(row.at), timeColor: Tone.textDim, title: thing.title, words: row.repeats.map(Self.sentence) ?? "Once",
                 detail: row.hasDetail ? row.message : nil) {
                Button("Cancel") { cancel(row) }.buttonStyle(.ferb(.quiet, compact: true)).disabled(working)
            }
        case .schedule(let row):
            VStack(alignment: .leading, spacing: Space.s) {
                line(time: time(row.nextRun), timeColor: row.state == "paused" ? Tone.textFaint : Tone.textDim,
                     title: thing.title, words: scheduleWords(row),
                     detail: !row.request.isEmpty && row.request != row.name ? row.request : nil,
                     dimmed: row.state == "paused") {
                    HStack(spacing: Space.s) {
                        if ["active", "paused"].contains(row.state) {
                            let on = switched ?? (row.state == "active")
                            SavedNote(shown: answer != nil, words: on ? "On" : "Paused")
                            FerbSwitch(thing.title, isOn: Binding(get: { on }, set: { change(row, $0 ? "resume" : "pause", $0) }))
                                .disabled(working)
                        }
                        Button("Cancel") { change(row, "cancel", nil) }.buttonStyle(.ferb(.quiet, compact: true)).disabled(working)
                    }
                }
                if row.failures > 0 { failing(row) }
            }
        }
    }

    /// The row's one line: when, what, how, its control; FERB's answer to the last change under it.
    private func line<Control: View>(time: String, timeColor: Color, title: String, words: String?, detail: String?,
                                     dimmed: Bool = false, @ViewBuilder control: () -> Control) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.m) {
            Text(time).ink(.body, color: timeColor).monospacedDigit().frame(width: 70, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                if let detail {
                    Button { withAnimation(Motion.move) { open.toggle() } } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            Text(title).ink(.body, dimmed ? .dim : .primary).multilineTextAlignment(.leading)
                            Image(systemName: open ? "chevron.up" : "chevron.down")
                                .font(.system(size: 8, weight: .bold)).foregroundStyle(Tone.textFaint)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .pointingHand()
                    .accessibilityHint(open ? "Hides the full instruction" : "Shows the full instruction")
                } else {
                    Text(title).ink(.body, dimmed ? .dim : .primary)
                }
                if let words { Text(words).ink(.caption, .faint).fixedSize(horizontal: false, vertical: true) }
                if open, let detail {
                    Text(detail).ink(.caption, .dim).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        .transition(.arrive)
                }
                if let answer { Text(answer).ink(.caption, .dim).fixedSize(horizontal: false, vertical: true).transition(.arrive) }
            }
            Spacer(minLength: Space.m)
            control().alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
        }
        .padding(.vertical, Space.s + 2)
    }

    private func failing(_ row: ScheduleRow) -> some View {
        let reason = row.lastResult.flatMap { $0.status == "failed" ? PlaceRequest.firstLine($0.answer) : nil } ?? ""
        return VStack(alignment: .leading, spacing: 2) {
            Text("Failed \(row.failures) time(s) in a row").ink(.note, color: Lamp.redSoft)
            if !reason.isEmpty {
                Text(reason).ink(.note, color: Lamp.redSoft).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
        }
        .padding(.leading, 70 + Space.m)
        .padding(.bottom, Space.s)
    }

    /// When, in the row's own column: the time on a day of the week, the date further on, the weekday when paused.
    private func time(_ date: Date?) -> String {
        guard let date else { return "" }
        switch kind {
        case .day: return PlaceTime.clock(date)
        case .later: return date.formatted(.dateTime.day().month(.abbreviated))
        case .paused: return date.formatted(.dateTime.weekday(.abbreviated))
        }
    }

    /// A schedule's rule (FERB's words) and its end, as the Schedules page said it.
    private func scheduleWords(_ row: ScheduleRow) -> String? {
        var words = row.rule.isEmpty ? nil : Self.sentence(row.rule)
        if let end = row.until {
            let said = "Ends: " + (CountdownTarget.lastDay(of: end).map { "end of " + $0.formatted(date: .abbreviated, time: .omitted) }
                ?? end.formatted(date: .abbreviated, time: .shortened))
            words = words.map { $0 + " · " + said } ?? said
        }
        return words
    }

    // MARK: Words and numbers

    static func sentence(_ words: String) -> String { words.prefix(1).uppercased() + words.dropFirst() }

    /// "A 12-minute timer", from when it started and when it ends.
    static func timerWords(_ row: ReminderRow) -> String {
        guard let started = row.started, let at = row.at, at > started else { return "Timer" }
        let seconds = Int(at.timeIntervalSince(started).rounded())
        if seconds < 60 { return "A \(seconds)-second timer" }
        if seconds % 3600 == 0 { return "A \(seconds / 3600)-hour timer" }
        return "A \(Int((Double(seconds) / 60).rounded()))-minute timer"
    }

    /// What is left of a timer: "6:42", "1:02:03".
    static func left(_ row: ReminderRow, at now: Date) -> String {
        let seconds = max(0, Int((row.at ?? now).timeIntervalSince(now).rounded(.up)))
        let (h, m, s) = (seconds / 3600, seconds % 3600 / 60, seconds % 60)
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// How much of a timer has run.
    static func fraction(_ row: ReminderRow, at now: Date) -> Double {
        guard let started = row.started, let at = row.at, at > started else { return 0 }
        return min(1, max(0, now.timeIntervalSince(started) / at.timeIntervalSince(started)))
    }
}
