import Combine
import SwiftUI
import NotchCore
import FerbKit

// The window's four places for what FERB does (T-1369, the redesign's sidebar): Today, History, Week ahead and
// Memory. Each draws from the store (FERBWindowStore, read again by the shell as the place opens) and, for what is live,
// from the notch's own model (`actions.notch`); Settings is SettingsFrame (FERBWindow.swift). A request opened from
// Today or History is its page in that place, with the way back above its title.

/// Today: what needs the owner, what is running and what came back. The window opens here.
struct TodayPage: View {
    @ObservedObject var store: FERBWindowStore
    @ObservedObject var selection: FERBWindowSelection
    let actions: FERBAppActions

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let opened = selection.opened, opened.from == .today {
                RequestPlacePage(store: store, selection: selection, opened: opened, notch: actions.notch)
                    .transition(.placeArrives)
            } else if let notch = actions.notch {
                LiveToday(store: store, selection: selection, notch: notch)
                    .transition(.placeArrives)
            } else {
                TodayBoard(facts: TodayFacts.make(tasks: store.tasks, reminders: store.reminders, schedules: store.schedules,
                                                  stopped: store.stopped, stopFacts: store.stopFacts, phase: TodayPage.phase(store), asOf: store.answeredAt[.today]),
                           store: store, selection: selection, notch: nil)
                    .transition(.placeArrives)
            }
        }
        .animation(Motion.enter, value: selection.opened)
        .modifier(FreshRequests(store: store, notch: actions.notch))
        .task { await store.loadSchedules() }                             // what comes later today
        .onReceive(NotificationCenter.default.publisher(for: .ferbSchedulesChanged)) { _ in
            Task { await store.loadSchedules() }
        }
    }

    /// Loading until FERB first answers the list of requests.
    static func phase(_ store: FERBWindowStore) -> TodayFacts.Phase {
        store.answeredAt[.today] == nil && store.tasks.isEmpty ? .loading : .live
    }
}

/// Today while the notch's model is there (always, in FERB.app): its open questions, its live lines and pictures, and
/// whether FERB's background service answers.
private struct LiveToday: View {
    @ObservedObject var store: FERBWindowStore
    @ObservedObject var selection: FERBWindowSelection
    @ObservedObject var notch: NotchModel

    /// FERB's background service isn't answering (the menu bar's own state).
    private var silent: Bool { notch.menuBarState == .notRunning }

    var body: some View {
        TodayBoard(facts: facts, store: store, selection: selection, notch: notch)
            // the menu bar's Stop and Lift reach Today too: one stopped state
            .onReceive(notch.$daemonStopped.removeDuplicates().dropFirst()) { store.stopped = $0 }
            .onChange(of: silent) { _, now in if !now { Task { await store.refresh(.today) } } }
    }

    private var facts: TodayFacts {
        var live: [String: (status: String, line: String)] = [:]
        for item in notch.taskItems {
            if let id = item.backendID { live[id] = (item.status, item.currentLine) }
        }
        return TodayFacts.make(tasks: store.tasks, live: live, questions: notch.pendingApprovals,
                               reminders: store.reminders, schedules: store.schedules, stopped: store.stopped, stopFacts: store.stopFacts,
                               phase: silent ? .silent : TodayPage.phase(store), asOf: store.answeredAt[.today])
    }
}

/// The list of requests kept current where it shows what runs: read again when a task starts or ends (the notch's own
/// running tasks, or the daemon's "a task ended") and when FERB last answered it, for "this is how things stood".
struct FreshRequests: ViewModifier {
    let store: FERBWindowStore
    let notch: NotchModel?

    func body(content: Content) -> some View {
        content
            .onReceive(store.$tasks.dropFirst()) { _ in store.answeredAt[.today] = Date() }
            .onReceive(running) { _ in
                notch?.discardFinishedPreviews()
                Task { await store.loadTasks() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .ferbSchedulesChanged)) { _ in
                Task { await store.loadTasks() }
            }
    }

    private var running: AnyPublisher<Set<String>, Never> {
        guard let notch else { return Empty().eraseToAnyPublisher() }
        return notch.$runningTasks.map { Set($0.keys) }.removeDuplicates().dropFirst().eraseToAnyPublisher()
    }
}

/// History: everything that ended, by day; a request opened from it is its page here.
struct HistoryPage: View {
    @ObservedObject var store: FERBWindowStore
    @ObservedObject var selection: FERBWindowSelection
    let actions: FERBAppActions

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let opened = selection.opened, opened.from == .history {
                RequestPlacePage(store: store, selection: selection, opened: opened, notch: actions.notch)
                    .transition(.placeArrives)
            } else {
                HistoryBoard(store: store, selection: selection)
                    .transition(.placeArrives)
            }
        }
        .animation(Motion.enter, value: selection.opened)
        .onReceive(store.$tasks.dropFirst()) { _ in store.answeredAt[.today] = Date() }
    }
}

/// Week ahead: schedules, reminders and timers, by day.
struct WeekAheadPage: View {
    @ObservedObject var store: FERBWindowStore
    @ObservedObject var selection: FERBWindowSelection
    let actions: FERBAppActions

    var body: some View {
        WeekBoard(store: store, notch: actions.notch)
            .onReceive(Publishers.Merge(store.$reminders.dropFirst().map { _ in () }, store.$schedules.dropFirst().map { _ in () })) {
                store.answeredAt[.week] = Date()
            }
    }
}

/// Memory: what FERB knows about the owner, what it noticed along the way, and what it brought in from elsewhere.
struct MemoryPlacePage: View {
    @ObservedObject var store: FERBWindowStore
    @ObservedObject var selection: FERBWindowSelection
    let actions: FERBAppActions

    var body: some View {
        // a memory opened from a request's "From memory" opens here with its Change panel
        MemoryBoard(store: store, opened: store.memoryOpened)
            .onAppear { store.memoryOpened = nil }
            .onReceive(store.$activeMemory.dropFirst()) { _ in store.answeredAt[.memory] = Date() }
    }
}
