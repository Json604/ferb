import AppKit
import Combine
import SwiftUI
import NotchCore
import FerbKit

// The pieces the window's four places share (T-1369, the redesign's Today, History, Week ahead and Memory), drawn from
// the design kit's tokens as the lab's own window pieces are (ferb-ui-redesign ExhibitsRWindow/Kit+RWindow.swift:
// ShelfHead, Ledger, EmptyCard, WaitingForFerb, the confirmation over the window, the sidebar's live rows).

// MARK: - Shelves

/// A shelf's name on a page: plain, sentence case, the weight of a group's title. No count: the shelf shows its things
/// and isn't drawn at all when it has none.
struct PlaceShelfHead<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing

    init(_ title: String, @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.title = title
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .center, spacing: Space.s) {
            Text(title).ink(.strong)
            Spacer(minLength: Space.s)
            trailing
        }
        .padding(.leading, Space.xs)
        .frame(minHeight: Metric.controlCompact)
    }
}

/// Rows in one soft group with hairlines between them, as a Settings card draws its rows.
struct PlaceLedger<Rows: View>: View {
    @ViewBuilder var rows: Rows
    init(@ViewBuilder rows: () -> Rows) { self.rows = rows() }

    var body: some View {
        Divided { rows }
            .padding(.horizontal, Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Tone.fill1, in: Radius.shape(Radius.group))
    }
}

/// What a place will hold, when it holds nothing yet: its title, a line, and at most one action.
struct PlaceEmptyCard<Action: View>: View {
    let title: String
    var line: String?
    @ViewBuilder var action: Action

    init(_ title: String, _ line: String? = nil, @ViewBuilder action: () -> Action = { EmptyView() }) {
        self.title = title
        self.line = line
        self.action = action()
    }

    var body: some View {
        HStack(alignment: .center, spacing: Space.m) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(title).ink(.strong, .dim)
                if let line { Text(line).ink(.note, .faint).lineSpacing(1.5).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 0)
            action
        }
        .padding(Space.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Tone.fill1, in: Radius.shape(Radius.surface))
    }
}

/// The page's calm line while FERB's background service isn't answering: the spinner after the words, never red.
struct PlaceWaitingLine: View {
    let words: String

    var body: some View {
        HStack(spacing: Space.s) {
            LiveLine(words, tone: .dim)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, Space.s + 2)
        .background(Tone.fill1, in: Radius.shape(Radius.group))
    }
}

/// A shelf still loading: its name's shape over the shapes of its rows (never "Nothing yet", never an error).
struct PlaceLoadingShelf<Rows: View>: View {
    var title: CGFloat = 80
    @ViewBuilder var rows: Rows

    init(title: CGFloat = 80, @ViewBuilder rows: () -> Rows) {
        self.title = title
        self.rows = rows()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Skeleton(width: title, height: 11).padding(.leading, Space.xs).padding(.vertical, 5)
            PlaceLedger { rows }
        }
    }
}

// MARK: - A confirmation over the page

/// What a confirmation asks before something that can't be undone: its title, what exactly goes, the act, and the safe
/// answer (Cancel, or a "Keep …" that says it better). Every question of the window's pages before something hard to
/// undo (APP-1168).
struct PlaceConfirmation: Identifiable {
    let id = UUID()
    let title: String
    let message: String
    let act: String
    var keep = "Cancel"
    let run: () async -> Void
}

/// The kit's ConfirmSheet, live: over the page, which dims; Cancel takes Esc; the act is red and no key presses it
/// (Return never deletes). It stays until the act has run, saying it runs.
struct PlaceConfirmLayer: View {
    @Binding var asking: PlaceConfirmation?
    @State private var running = false

    var body: some View {
        ZStack(alignment: .top) {
            if let asking {
                Color.black.opacity(0.32)
                    .contentShape(Rectangle())
                    .onTapGesture {}                                   // the page behind waits
                    .transition(.opacity)
                VStack(alignment: .leading, spacing: Space.m) {
                    FerbMark(size: 40, mood: .ready)
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text(asking.title).ink(.heading).fixedSize(horizontal: false, vertical: true)
                        Text(asking.message).ink(.note, .dim).lineSpacing(1.5).fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                    HStack(spacing: Space.s) {
                        Spacer(minLength: 0)
                        Button { self.asking = nil } label: {
                            HStack(spacing: 6) { Text(asking.keep); KeyHint("esc") }
                        }
                        .buttonStyle(.ferb(.regular))
                        .keyboardShortcut(.cancelAction)
                        .disabled(running)
                        ActionButton(asking.act, phase: running ? .working(asking.act) : .idle, rank: .destructive) {
                            Task {
                                running = true
                                await asking.run()
                                running = false
                                self.asking = nil
                            }
                        }
                    }
                    .padding(.top, Space.xs)
                }
                .padding(Space.l)
                .frame(width: 380, alignment: .leading)
                .background(Tone.floating, in: Radius.shape(Radius.surface))
                .shadow(color: .black.opacity(0.5), radius: 30, y: 14)
                .padding(.top, 150)
                .transition(.arrive)
            }
        }
        .animation(Motion.enter, value: asking?.id)
        .environment(\.colorScheme, .dark)
        // WN-G19: the window dims behind it, the sidebar too (the lab's ConfirmSheet over the whole window)
        .preference(key: PlaceConfirmingKey.self, value: asking != nil)
    }
}

/// Whether a page's confirmation is up, for the window to dim its sidebar under it (WN-G19).
struct PlaceConfirmingKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

/// The sidebar's share of a confirmation's dimming: the same black as the page's, and it takes the clicks.
struct PlaceConfirmDim: ViewModifier {
    let shown: Bool

    func body(content: Content) -> some View {
        content.overlay {
            if shown {
                Color.black.opacity(0.32)
                    .contentShape(Rectangle())
                    .onTapGesture {}
                    .transition(.opacity)
            }
        }
        .animation(Motion.enter, value: shown)
    }
}

// MARK: - Words for times and requests

/// How the window's pages say when: the day as a heading, a time of day, "today at 9:02".
enum PlaceTime {
    /// "Thursday 3 December" (the year too when it isn't this year).
    static func day(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        if calendar.isDate(date, equalTo: now, toGranularity: .year) {
            return date.formatted(.dateTime.weekday(.wide).day().month(.wide))
        }
        return date.formatted(.dateTime.weekday(.wide).day().month(.wide).year())
    }

    /// A time of day as the Mac says it ("9:06", "18:20").
    static func clock(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

    /// "today at 9:02", "yesterday at 9:02", "on Tuesday 1 December at 9:02".
    static func spoken(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "today at " + clock(date) }
        if let before = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: before) {
            return "yesterday at " + clock(date)
        }
        return "on " + day(date, now: now, calendar: calendar) + " at " + clock(date)
    }

    /// A found row's day, short (the lab's History results): "Today", a weekday within the week ("Tue"), else "24 Nov"
    /// (and the year when it isn't this year).
    static func short(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "Today" }
        let today = calendar.startOfDay(for: now)
        if let weekAgo = calendar.date(byAdding: .day, value: -6, to: today), date >= weekAgo, date < today {
            return date.formatted(.dateTime.weekday(.abbreviated))
        }
        if calendar.isDate(date, equalTo: now, toGranularity: .year) {
            return date.formatted(.dateTime.day().month(.abbreviated))
        }
        return date.formatted(.dateTime.day().month(.abbreviated).year())
    }

    /// History's day heading: "Yesterday · Wednesday 2 December", else the day.
    static func heading(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        if let before = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: before) {
            return "Yesterday · " + day(date, now: now, calendar: calendar)
        }
        return day(date, now: now, calendar: calendar)
    }
}

/// A request as the window's pages say it (`tasks.list` rows): still going or ended, and how it ended, in FERB's words.
enum PlaceRequest {
    /// Still going: running, about to start, waiting for the owner's answer, or paused in place.
    static let ongoing: Set<String> = ["planned", "running", "needs_user", "paused"]

    static func isOngoing(_ row: TaskHistoryRow) -> Bool { ongoing.contains(row.status) }

    /// When it ended (its last change), else when it was asked.
    static func ended(_ row: TaskHistoryRow) -> Date? { row.updatedAt ?? row.createdAt }

    /// The first line of FERB's answer, without Markdown's marks: what a row has room for.
    static func firstLine(_ text: String) -> String {
        for raw in text.split(whereSeparator: \.isNewline) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            while let first = line.first, "#>*•".contains(first) {
                line.removeFirst()
                line = line.trimmingCharacters(in: .whitespaces)
            }
            if line.hasPrefix("- ") { line.removeFirst(2) }
            line = line.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
            if !line.isEmpty { return line }
        }
        return ""
    }

    /// The one line under an ended request: its answer's first line, coloured by how it ended (APP-621, APP-628:
    /// the colour says it, no icon). A failure is its reason in soft red; what the owner stopped says so quietly.
    static func endLine(_ row: TaskHistoryRow) -> (words: String, color: Color) {
        let first = firstLine(row.answer)
        switch row.status {
        case "failed": return (first.isEmpty ? Mood.failed.word : "Couldn’t: " + first, Lamp.redSoft)   // re.window.history
        case "cancelled": return ("Stopped by you." + (first.isEmpty ? "" : " " + first), Tone.textFaint)
        case "interrupted": return ("Not finished." + (first.isEmpty ? "" : " " + first), Tone.textFaint)
        case "done_with_gaps": return ("Delivered, with parts not done", Lamp.amber)        // ORCH-651
        default: return (first.isEmpty ? Mood.done.word : first, Tone.textDim)
        }
    }

    /// A running request's count as the lab says it: the step it is on, of all ("2 of 4" with one done,
    /// re.window.today's RunningRow and re.window.request).
    static func onStep(done: Int, total: Int) -> String { "\(min(done + 1, max(total, 1))) of \(total)" }

    /// What it is doing now, when no live line came from the notch.
    static func statusLine(_ status: String) -> String {
        switch status {
        case "planned": return "Starting task…"
        case "needs_user": return "Needs your answer"
        case "paused": return "Paused"
        default: return "Working"
        }
    }
}

/// Numbers in a sentence: one to ten as words, then digits.
enum PlaceCount {
    static func words(_ n: Int) -> String {
        let names = ["no", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"]
        return names.indices.contains(n) ? names[n] : String(n)
    }
}

// MARK: - The sidebar's places

/// The window's five places in the sidebar (the redesign's re.window.frame): a row brightens under the pointer and
/// shows the hand, sinks when pressed, the chosen row's light slides to the next and its name turns medium. A lamp sits
/// on a place only while it needs the owner (re.window.sidebar), and the lamps are kept true here, where the window
/// always shows: Today's while a question waits for him, Memory's while its review waits.
struct PlacesList: View {
    @ObservedObject var store: FERBWindowStore
    @ObservedObject var selection: FERBWindowSelection
    @ObservedObject var review: MemoryReviewModel
    let notch: NotchModel?
    @State private var hovered: FERBSection?
    @Namespace private var light

    init(store: FERBWindowStore, selection: FERBWindowSelection, notch: NotchModel?, hovered: FERBSection? = nil) {
        self.store = store
        self.selection = selection
        self.review = store.memoryReview
        self.notch = notch
        _hovered = State(initialValue: hovered)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(FERBSection.allCases) { place in
                row(place)
            }
        }
        .background { if let notch { QuestionWatch(notch: notch) { set(.today, $0) } } }
        .onAppear {
            set(.memory, review.review.count > 0)
            Task { await review.load() }                       // the review's list, read once as the window opens
        }
        .onChange(of: review.review.count) { _, count in set(.memory, count > 0) }
    }

    private func row(_ place: FERBSection) -> some View {
        let chosen = selection.section == place
        let lit = chosen || hovered == place
        return Button {
            withAnimation(Motion.move) {
                selection.place = place == .settings ? .settings() : WindowPlace(section: place)
            }
        } label: {
            HStack(spacing: Space.s) {
                Image(systemName: place.symbol).font(.system(size: 13, weight: .medium))
                    .foregroundStyle(lit ? Tone.text : Tone.textDim).frame(width: 20)
                Text(place.title).font(.system(size: 13, weight: chosen ? .medium : .regular))
                    .foregroundStyle(lit ? Tone.text : Tone.textDim)
                Spacer(minLength: 0)
                if lamp(place) { LampDot(Lamp.amber, size: 5).transition(.opacity) }
            }
            .padding(.horizontal, Space.s)
            .frame(height: 30)
            .background {
                ZStack {
                    if hovered == place && !chosen { Radius.shape(Radius.control).fill(Tone.fill0) }
                    if chosen { Radius.shape(Radius.control).fill(Tone.fill2).matchedGeometryEffect(id: "chosen", in: light) }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(SinkOnly())
        .ferbHover(pointing: true, label: place.title) { inside in
            if inside { hovered = place } else if hovered == place { hovered = nil }
        }
        .animation(Motion.hover, value: hovered)
        .animation(Motion.enter, value: lamp(place))
        .accessibilityLabel(place.title)
        .accessibilityValue(lamp(place) ? "Needs you" : "")
        .accessibilityAddTraits(chosen ? [.isSelected] : [])
    }

    private func lamp(_ place: FERBSection) -> Bool {
        store.placeLamps.contains(place) || (place == .settings && !store.settingsLamps.isEmpty)
    }

    private func set(_ place: FERBSection, _ on: Bool) {
        guard store.placeLamps.contains(place) != on else { return }
        if on { store.placeLamps.insert(place) } else { store.placeLamps.remove(place) }
    }

    /// Whether a question waits for the owner, from the notch's own list (the one he answers there and on Today).
    private struct QuestionWatch: View {
        let notch: NotchModel
        let changed: (Bool) -> Void
        var body: some View {
            Color.clear
                .onAppear { changed(!notch.pendingApprovals.isEmpty) }
                .onReceive(notch.$pendingApprovals.map(\.isEmpty).removeDuplicates()) { changed(!$0) }
        }
    }
}

/// A page arriving in the window: it rises a few points into place while the old one fades out faster
/// (re.window.frame · Play: changing place). With Reduce Motion it only fades.
extension AnyTransition {
    static var placeArrives: AnyTransition {
        .asymmetric(insertion: .modifier(active: Arrives(shown: false, rise: 10, blur: 0), identity: Arrives(shown: true)),
                    removal: .opacity.animation(Motion.exit))
    }
}
