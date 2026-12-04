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

/// History's search as the rows show it (APP-1182): FERB's `tasks.search` finds the requests (FERBWindowStore
/// `searchHistory`, WindowPlacesStore.swift); here only where his words stand in a row's text, to set them in bold (at
/// the start of a word, in any case and accents: "lease" in "Lease" and "leases", never in "please"), and the heading.
enum HistorySearch {
    /// Where the words first stand at the start of a word in the text.
    static func range(of words: String, in text: String) -> Range<String.Index>? {
        var from = text.startIndex
        while from < text.endIndex,
              let found = text.range(of: words, options: [.caseInsensitive, .diacriticInsensitive], range: from..<text.endIndex) {
            if found.lowerBound == text.startIndex || !isWordPart(text[text.index(before: found.lowerBound)]) { return found }
            from = text.index(after: found.lowerBound)
        }
        return nil
    }

    private static func isWordPart(_ c: Character) -> Bool { c.isLetter || c.isNumber }

    /// The best matches' heading, above every request with his words (APP-1182's ten best matches by words and
    /// meaning); the owner approved the words on 2026-12-04.
    static let bestHeading = "Best matches"

    /// The results' heading: "Four found, newest first".
    static func heading(_ count: Int) -> String {
        let number = PlaceCount.words(count)
        return number.prefix(1).uppercased() + number.dropFirst() + " found, newest first"
    }
}

/// History: a ledger of what ended, one line each (the thing it came to, its name, what came of it, its sites, when), by
/// day; one opens its page. Refresh reads the list again; Show older tasks reads the next page (`tasks.list` `before`).
/// Search is at the top (the lab's SearchBox): from two characters FERB searches what he asked and what came back
/// (APP-1182): the best matches first, then every request with his words newest first, 50 at a time as he scrolls; the
/// last results stay while the next come; while the first come, a calm line and the rows' shapes; nothing found says
/// what was searched.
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
    private var query: String { store.historySearch.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// The search's words, from two characters (under that History shows its days).
    private var searched: String? { FERBWindowStore.searchWords(store.historySearch) }

    var body: some View {
        PlacePage("History", "Everything FERB did, by day. Open one to see its whole story.", trailing: { refresh }) {
            VStack(alignment: .leading, spacing: Space.l) {
                HistorySearchBox(text: $store.historySearch, searching: searched != nil && store.searching)
                WindowNotes(store: store)
                if searched != nil {
                    searchResults
                } else if loading {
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
        // each keystroke starts the search anew; the one before it is dropped (FERBWindowStore.searchGeneration)
        .onChange(of: store.historySearch) { _, typed in Task { await store.searchHistory(typed) } }
    }

    /// The search's own states (the lab's Searching, Results and Nothing found): the best matches, then every request
    /// with his words newest first; the last row coming into view reads the next batch.
    @ViewBuilder private var searchResults: some View {
        if let found = store.found, !(found.isEmpty && found.more) {
            if found.isEmpty {
                PlaceEmptyCard("Nothing FERB did mentions “\(found.words)”",
                               "Try another word, a site’s name, or a person. History searches what you asked and what came back, not your files.") {
                    Button("Clear the search") { store.historySearch = "" }.buttonStyle(.ferb(.regular, compact: true))
                }
                .transition(.arrive)
            } else {
                if !found.best.isEmpty {
                    VStack(alignment: .leading, spacing: Space.s) {
                        PlaceShelfHead(HistorySearch.bestHeading)
                        PlaceLedger { ForEach(found.best) { foundRow($0, match: found.words) } }
                    }
                    .transition(.arrive)
                }
                if !found.rows.isEmpty {
                    VStack(alignment: .leading, spacing: Space.s) {
                        PlaceShelfHead(HistorySearch.heading(found.count))
                        PlaceLedger {
                            ForEach(found.rows) { row in
                                foundRow(row, match: found.words)
                                    .onAppear { if row.id == found.rows.last?.id { Task { await store.searchMore() } } }
                            }
                        }
                    }
                    .transition(.arrive)
                }
                if found.more && store.searching {
                    LiveLine("Looking through everything FERB did", tone: .faint).padding(.leading, Space.xs)
                }
            }
        } else if store.searching || store.found != nil {
            LiveLine("Looking through everything FERB did", tone: .faint).padding(.leading, Space.xs)
            PlaceLedger { ForEach(0..<3, id: \.self) { row in skeletonRow(row) } }
        }
    }

    private func foundRow(_ row: TaskHistoryRow, match: String) -> some View {
        HistoryRow(row: row, match: match, time: { PlaceTime.short($0, now: now) }) {
            withAnimation(Motion.enter) {
                selection.opened = OpenedRequest(taskID: row.id, from: .history)
            }
        }
    }

    /// Today's Refresh, kept: the list is read again.
    private var refresh: some View {
        Button {
            refreshing = true
            Task {
                await store.loadTasks()
                if searched != nil { await store.searchHistory(store.historySearch) }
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
            Skeleton(width: 32, height: 32, radius: Radius.chip + 1)
            SkeletonRow(title: [170, 220, 150][index % 3], line: [240, 200, 260][index % 3])
            Spacer()
            Skeleton(width: 36, height: 9)
        }
        .padding(.vertical, Space.s)
    }
}

/// One thing FERB did (the lab's DoneRow): the thing it came to, its name, what came of it in one line (red when it
/// couldn't, quiet when the owner stopped it), the sites it used as their icons, and when it ended. A click opens its
/// page. Found by a search, the words found are set in bold (never marked, the highlighter's mark means "kept") and the
/// time is its day ("Today", "Tue", "24 Nov").
struct HistoryRow: View {
    let row: TaskHistoryRow
    var match: String?
    var time: (Date) -> String = { PlaceTime.clock($0) }
    let open: () -> Void

    var body: some View {
        let end = PlaceRequest.endLine(row)
        Button(action: open) {
            HStack(spacing: Space.m) {
                ThingGlyph(Thing(row.thing ?? .brief), size: 32)
                    .opacity(end.color == Tone.textDim ? 1 : 0.6)
                VStack(alignment: .leading, spacing: 2) {
                    found(row.name.isEmpty ? row.id : row.name, role: .strong, color: Tone.text, bold: true)
                    found(end.words, role: .note, color: end.color, bold: end.color == Tone.textDim)
                }
                Spacer(minLength: Space.s)
                if !row.sites.isEmpty { FaviconStack(row.sites, size: 12, shown: 3) }
                if let at = PlaceRequest.ended(row) {
                    Text(time(at)).ink(.caption, .faint).monospacedDigit().frame(minWidth: 44, alignment: .trailing)
                }
            }
            .padding(.vertical, Space.s)
            .contentShape(Rectangle())
        }
        .buttonStyle(SinkOnly())
        .pointingHand()
        .accessibilityLabel((row.name.isEmpty ? row.id : row.name) + ", " + end.words)
    }

    /// The text with what the search found set in bold, in the title and in a line that came out plainly (as the
    /// lab's: a couldn't or a stopped line stays as it is).
    private func found(_ text: String, role: Ink, color: Color, bold: Bool) -> some View {
        var words = AttributedString(text)
        if bold, let match, let at = HistorySearch.range(of: match, in: text),
           let start = AttributedString.Index(at.lowerBound, within: words),
           let end = AttributedString.Index(at.upperBound, within: words) {
            words[start..<end].font = .system(size: role.size, weight: .bold)
            words[start..<end].foregroundColor = Tone.text
        }
        return Text(words).font(role.font).tracking(role.tracking).foregroundStyle(color).lineLimit(1)
    }
}

/// History's search box (the lab's SearchBox, Kit+RWindow.swift): the soft field with its glass, the words typed, and
/// while searching the spinner at its end; with words in it, a blue edge and the clear ×. Esc clears it too.
struct HistorySearchBox: View {
    @Binding var text: String
    var searching = false
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: Space.s) {
            Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .medium)).foregroundStyle(Tone.textFaint)
            TextField("", text: $text, prompt: Text("Search everything FERB did").foregroundColor(Tone.textFaint))
                .textFieldStyle(.plain)
                .font(Ink.body.font)
                .foregroundStyle(Tone.text)
                .focused($focused)
                .onExitCommand { text = "" }
                .accessibilityLabel("Search everything FERB did")
            if searching { Spinner(size: 10, color: Tone.textDim).transition(.opacity) }
            if !text.isEmpty {
                IconButton("xmark", label: "Clear the search", size: 18, filled: true) { text = "" }
                    .transition(.opacity)
            }
        }
        .padding(.leading, Space.s + 2)
        .padding(.trailing, Space.xs + 1)
        .frame(height: Metric.control + 2)
        .background(text.isEmpty ? Tone.fill1 : Tone.fill2, in: Radius.shape(Radius.control))
        .overlay(Radius.shape(Radius.control).strokeBorder(Lamp.blue.opacity(text.isEmpty ? 0 : 0.7), lineWidth: 1.5))
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
        .animation(Motion.quick, value: searching)
        .animation(Motion.hover, value: text.isEmpty)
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
    /// The notch's model, for a failing schedule's fix (APP-1165's buttons); nil in a test without one.
    var notch: NotchModel?
    var now = Date()
    /// FERB's answer to the owner's last change of a thing, said in its row (by the thing's id), and the switch as he
    /// set it until FERB has answered: kept here, as a row moves to another day when it is paused or resumed.
    @State private var answers: [String: String]
    @State private var switched: [String: Bool] = [:]
    @State private var working: Set<String> = []

    init(store: FERBWindowStore, notch: NotchModel? = nil, now: Date = Date(), answers: [String: String] = [:]) {
        self.store = store
        self.notch = notch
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
                                    WeekRow(thing: thing, kind: day.kind, notch: notch, now: now, answer: answers[thing.id],
                                            switched: switched[thing.id], working: working.contains(thing.id),
                                            change: { row, action, on in change(thing.id, row, action, on) },
                                            cancel: { row in cancel(thing.id, row) })
                                }
                            }
                        }
                    }
                }
            }
            .animation(Motion.move, value: days)
        }
        // APP-884: a timer set, cancelled or fired, or a run ended elsewhere shows here without reopening the page
        .onReceive(NotificationCenter.default.publisher(for: .ferbSchedulesChanged)) { _ in
            Task { await store.loadSchedules() }
        }
    }

    /// A schedule paused, resumed or cancelled (`schedules.change`): FERB's own line about it is said in its row.
    private func change(_ id: String, _ row: ScheduleRow, _ action: String, _ on: Bool?) {
        switched[id] = on
        working.insert(id)
        Task {
            await store.change(row, action)
            // re.window.week (Pausing one): pausing answers in place, in the row's line; resuming says "On" beside the switch
            withAnimation(Motion.enter) {
                answers[id] = store.problem != nil ? nil : (action == "pause" ? WeekRow.pausedWords : "")
            }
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
            words += (words.isEmpty ? "" : " ") + (failing == 1 ? "One check keeps failing." : "\(PlaceCount.words(failing).capitalized) checks keep failing.")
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
    var notch: NotchModel?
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
            line(time: time(row.at), timeColor: Tone.textDim, title: thing.title, words: row.repeats.map { "Then " + $0 } ?? "Once",
                 detail: row.hasDetail ? row.message : nil) {
                Button("Cancel") { cancel(row) }.buttonStyle(.ferb(.quiet, compact: true)).disabled(working)
            }
        case .schedule(let row):
            VStack(alignment: .leading, spacing: Space.s) {
                line(time: time(row.nextRun), timeColor: row.state == "paused" ? Tone.textFaint : Tone.textDim,
                     title: thing.title, words: answer.flatMap { $0.isEmpty ? nil : $0 } ?? scheduleWords(row),
                     detail: !row.request.isEmpty && row.request != row.name ? row.request : nil,
                     dimmed: row.state == "paused", padded: false) {
                    HStack(spacing: Space.s) {
                        if ["active", "paused"].contains(row.state) {
                            let on = switched ?? (row.state == "active")
                            SavedNote(shown: answer != nil, words: on ? "On" : "Paused")
                            FerbSwitch(thing.title, isOn: Binding(get: { on }, set: { change(row, $0 ? "resume" : "pause", $0) }))
                                .disabled(working)
                        }
                    }
                }
                if row.failures > 0 { failing(row) }
            }
            .padding(.vertical, Space.s + 2)
        }
    }

    /// The row's one line: when, what, how, its control; FERB's answer to the last change under it.
    private func line<Control: View>(time: String, timeColor: Color, title: String, words: String?, detail: String?,
                                     dimmed: Bool = false, padded: Bool = true,
                                     @ViewBuilder control: () -> Control) -> some View {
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
            }
            Spacer(minLength: Space.m)
            control().alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
        }
        .padding(.vertical, padded ? Space.s + 2 : 0)
    }

    /// A schedule that keeps failing (re.window.week, One keeps failing): one red line saying why, and FERB's fix at
    /// its end when FERB sends one.
    private func failing(_ row: ScheduleRow) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            Text(Self.failingWords(row)).ink(.note, color: Lamp.redSoft).fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Spacer(minLength: Space.s)
            if let fix = row.fix, let notch {
                FixButtons(buttons: [fix], key: "schedule|" + row.id, model: notch, fills: false)
            }
        }
        .padding(.leading, 70 + Space.m)
    }

    /// "The last two checks couldn’t finish: <FERB's reason>."
    static func failingWords(_ row: ScheduleRow) -> String {
        let reason = row.lastResult.flatMap { $0.status == "failed" ? PlaceRequest.firstLine($0.answer) : nil } ?? ""
        let runs = row.failures == 1 ? "The last check couldn’t finish" : "The last \(PlaceCount.words(row.failures)) checks couldn’t finish"
        guard let first = reason.first else { return runs + "." }
        // the reason goes on the sentence after its colon: its first word in lower case, unless it is a name or "I"
        let second = reason.dropFirst().first
        let lowered = second.map { $0.isLowercase } == true ? first.lowercased() + reason.dropFirst() : reason
        return runs + ": " + lowered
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

    /// How a schedule repeats and ends, as the lab says it (re.window.week): "Then every weekday", "Then every day until
    /// 11 December"; paused, when it would run and how it repeats: "Would run on Sunday at 9 AM, then every Sunday". The
    /// time FERB's rule ends on is the row's own column, so it is not said twice.
    private func scheduleWords(_ row: ScheduleRow) -> String? {
        let rule = Self.repeats(row.rule)
        if row.state == "paused" {
            guard let next = row.nextRun else { return rule.map { "Paused. " + Self.sentence($0) } }
            let when = "Would run on " + next.formatted(.dateTime.weekday(.wide)) + " at " + Self.hour(next)
            return rule.map { when + ", then " + $0 } ?? when
        }
        var words = rule.map { "Then " + $0 }
        if let end = row.until {
            let day = (CountdownTarget.lastDay(of: end) ?? end).formatted(.dateTime.day().month(.wide))
            words = (words ?? "Then") + " until " + day
        }
        return words
    }

    /// FERB's rule without the time it ends on ("every weekday at 8:00" is "every weekday").
    static func repeats(_ rule: String) -> String? {
        var words = rule.trimmingCharacters(in: .whitespaces)
        if let at = words.range(of: #" at \d{1,2}:\d{2}( ?[AaPp][Mm])?$"#, options: .regularExpression) { words.removeSubrange(at) }
        if words == "weekdays" { words = "every weekday" }
        return words.isEmpty ? nil : words
    }

    /// "9 AM", "7:30 AM".
    static func hour(_ date: Date) -> String {
        Calendar.current.component(.minute, from: date) == 0
            ? date.formatted(.dateTime.hour(.defaultDigits(amPM: .abbreviated))) : PlaceTime.clock(date)
    }

    /// The line a schedule's row says once he paused it (re.window.week, Pausing one).
    static let pausedWords = "Paused. Won’t run until you switch it back on."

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
