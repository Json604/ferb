import SwiftUI
import NotchCore
import FerbKit

enum DetailsWords {
    /// What the answer's shown words leave out: the rest after them when they open it, else all of it.
    static func rest(of full: String, after shown: String) -> String {
        let shown = shown.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !shown.isEmpty, full.hasPrefix(shown) else { return full }
        let rest = full.dropFirst(shown.count).trimmingCharacters(in: .whitespacesAndNewlines)
        return rest.isEmpty ? full : rest
    }

}

/// "Details" under an answer (notch.chat.ferb): a chevron that turns and the word, the rest opening in place under
/// it in the dim ink. Open or not is kept with the chat's other folds (ExpansionState).
struct DetailsFold<Content: View>: View {
    let key: String
    let target: String
    @ObservedObject var model: NotchModel
    @ViewBuilder let content: () -> Content

    var body: some View {
        let open = model.expandedText.isOpen(key)
        VStack(alignment: .leading, spacing: Space.xs) {
            Button { model.toggleExpanded(key, target: target) } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)).foregroundStyle(Tone.textFaint)
                        .rotationEffect(.degrees(open ? 90 : 0))
                    Text("Details").ink(.caption, weight: .medium, .dim)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointingHand()
            .accessibilityLabel("Details")
            if open { content().padding(.leading, 12) }
        }
        .padding(.leading, Space.m)
        .animation(Motion.move, value: open)
    }
}

// MARK: Days and History (notch.chat.greeting, re.notch.days)

/// A day as the chat names it: "Today", "Yesterday", the weekday within the week, else "27 Nov"; and at length,
/// "Wednesday 2 December".
enum DayName {
    static func short(_ day: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        if calendar.isDate(day, inSameDayAs: now) { return "Today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(day, inSameDayAs: yesterday) {
            return "Yesterday"
        }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: day), to: calendar.startOfDay(for: now)).day ?? 99
        return format(day, days >= 0 && days < 7 ? "EEEE" : "d MMM", calendar)
    }

    static func long(_ day: Date, calendar: Calendar = .current) -> String { format(day, "EEEE d MMMM", calendar) }

    /// History's row: "Yesterday", else the day at length.
    static func row(_ day: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let name = short(day, now: now, calendar: calendar)
        return name == "Today" || name == "Yesterday" ? name : long(day, calendar: calendar)
    }

    private static func format(_ day: Date, _ template: String, _ calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_GB")
        formatter.dateFormat = template
        return formatter.string(from: day)
    }
}

/// What a past day came to (`chat.history.days`' `summaries`, contract request notch NC-G16): its requests' names and
/// the sites they used.
struct DaySummary: Equatable {
    let requests: Int
    let titles: [String]
    let sites: [String]

    init?(_ value: [String: Any]) {
        guard let titles = value["titles"] as? [String] else { return nil }
        self.titles = titles
        requests = value["requests"] as? Int ?? titles.count
        sites = value["sites"] as? [String] ?? []
    }

    init(requests: Int, titles: [String], sites: [String]) {
        self.requests = requests; self.titles = titles; self.sites = sites
    }

    /// From the day's requests (`tasks.list {day}`, e1 §9): their names in the order asked and the sites they used.
    init?(tasks: [[String: Any]]) {
        guard !tasks.isEmpty else { return nil }
        let names = tasks.compactMap { row in
            ((row["name"] as? String) ?? (row["goal"] as? String))?.trimmingCharacters(in: .whitespacesAndNewlines)
        }.filter { !$0.isEmpty }
        var seen = Set<String>()
        let sites = tasks.flatMap { $0["sites"] as? [String] ?? [] }.filter { seen.insert($0).inserted }
        self.init(requests: tasks.count, titles: names, sites: sites)
    }

    /// "A table for Thursday, the lease, a reply to Maya, and 2 more": the first three names, the rest counted.
    var line: String {
        let shown = titles.prefix(3).enumerated().map { $0.offset == 0 ? $0.element : Self.lowered($0.element) }
        let more = max(requests, titles.count) - shown.count
        if more > 0 { return shown.joined(separator: ", ") + ", and \(more) more" }
        if shown.count < 2 { return shown.joined() }
        return shown.dropLast().joined(separator: ", ") + (shown.count > 2 ? ", " : ", ") + shown.last!
    }

    private static func lowered(_ title: String) -> String {
        guard let first = title.first, first.isUppercase,
              title.dropFirst().first.map({ !$0.isUppercase }) ?? true else { return title }
        return first.lowercased() + title.dropFirst()
    }
}

/// One thing a past day came to (`chat.history.day`, contract request notch NC-G16).
struct DayOutcome: Equatable, Identifiable {
    enum State: String { case done, gaps, failed, asks, stopped, interrupted }
    let id: String
    let title: String
    let outcome: String
    let state: State
    let sites: [String]
    let verb: String?
    /// The question this request waits on him for now (`asks.approval_id`), for Answer.
    var askID: String?

    init?(_ value: [String: Any]) {
        guard let title = value["title"] as? String, let outcome = value["outcome"] as? String else { return nil }
        id = value["turn"] as? String ?? value["request_id"] as? String ?? UUID().uuidString
        self.title = title
        self.outcome = outcome
        state = (value["state"] as? String).flatMap(State.init(rawValue:)) ?? .done
        sites = value["sites"] as? [String] ?? []
        verb = value["verb"] as? String
    }

    /// One request of a past day as `tasks.list {day}` sends it (e1 §9): its name, its answer's first line in FERB's
    /// words for how it ended, its sites; Answer on a question left open, Try again on one that couldn't finish.
    init?(task row: [String: Any]) {
        guard let id = row["task_id"] as? String else { return nil }
        let name = ((row["name"] as? String) ?? (row["goal"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        let status = row["status"] as? String ?? ""
        let answer = (row["answer"] as? String).flatMap {
            $0.split(whereSeparator: \.isNewline).first.map { String($0).trimmingCharacters(in: .whitespaces) }
        }
        self.id = id
        title = name
        // how it stands, each only when true (e1 §9, ORCH-828): the question open now, who stopped it, its fix
        let asks = row["asks"] as? [String: Any]
        let stoppedBy = (row["stopped"] as? [String: Any])?["by"] as? String
        let canCarryOn = row["can_carry_on"] as? Bool == true
        let hasFix = Fix(row["fix"]) != nil
        askID = asks?["approval_id"] as? String
        if askID != nil {
            state = .asks
        } else {
            switch status {
            case "done", "done_unverified": state = .done
            case "done_with_gaps": state = .gaps
            case "failed": state = .failed
            case "needs_user", "waiting": state = .asks
            case "cancelled", "stopped": state = stoppedBy == "you" ? .stopped : .interrupted
            default: state = .interrupted
            }
        }
        switch state {
        case .done, .gaps: outcome = answer.flatMap { $0.isEmpty ? nil : $0 } ?? TaskListView.words(status, answer: nil)
        case .failed: outcome = answer.flatMap { $0.isEmpty ? nil : $0 } ?? TaskListView.words("failed", answer: nil)
        case .asks:
            let summary = (asks?["summary"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            outcome = summary.isEmpty ? "Waiting for your answer" : "Still waiting for you: " + summary
        case .stopped:
            // "Stopped by you; three parts not done" (the lab's "after the brief" is not sent)
            let steps = row["steps"] as? [String: Any]
            let left = ((steps?["total"] as? Int) ?? 0) - ((steps?["done"] as? Int) ?? 0)
            outcome = TaskListView.words("stopped", answer: nil)
                + (canCarryOn && left > 0 ? "; " + PlaceCount.words(left) + (left == 1 ? " part not done" : " parts not done") : "")
        case .interrupted:
            if status == "paused" {
                outcome = TaskListView.words("paused", answer: nil,
                                             pausedWhy: ((row["paused"] as? [String: Any])?["why"] as? String).flatMap { $0.isEmpty ? nil : $0 })
            } else {
                // ended another way (his No to its question): its own answer, else "Not finished"
                outcome = answer.flatMap { $0.isEmpty ? nil : $0 } ?? TaskListView.words("interrupted", answer: nil)
            }
        }
        sites = row["sites"] as? [String] ?? []
        verb = state == .asks ? "answer" : state == .stopped && canCarryOn ? "do_the_rest"
            : state == .failed && hasFix ? "try_again" : nil
    }

    /// Left open: a question never answered, a request stopped with parts left. It stays at the top of its day.
    var unfinished: Bool { state == .asks || (state == .stopped && verb != nil) }

    var tone: Color {
        switch state {
        case .asks: return Lamp.amber
        case .failed: return Lamp.redSoft
        case .stopped, .interrupted: return Tone.textDim
        default: return Tone.text
        }
    }

    var verbWords: String? {
        switch verb {
        case "answer": return "Answer"
        case "do_the_rest": return "Do the rest"
        case "try_again": return "Try again"
        default: return nil
        }
    }
}

/// Today, the day on show, Tasks and History at the chat's head (re.notch.days): on another day "Today" goes back and
/// the day on show sits on its own chip.
struct ChatDaysBar: View {
    @ObservedObject var model: NotchModel

    var body: some View {
        HStack(spacing: Space.xs) {
            if model.viewingToday {
                Text("Today").ink(.label).padding(.horizontal, Space.s)
            } else {
                Button("Today") { model.selectDay(Date()) }.buttonStyle(.ferb(.quiet, compact: true))
                Text(DayName.short(model.selectedDay)).ink(.label)
                    .padding(.horizontal, Space.s)
                    .frame(height: Metric.controlCompact)
                    .background(Tone.fill2, in: Radius.shape(Radius.chip))
            }
            Spacer(minLength: Space.s)
            Button("Tasks", action: model.toggleTasks).buttonStyle(.ferb(model.showingTasks ? .regular : .quiet, compact: true))
            Button("History") {
                model.showingHistory.toggle()
                if model.showingHistory { model.refreshHistoryDays() }
                model.onPresentationChange?(true)
            }
            .buttonStyle(.ferb(.quiet, compact: true))          // re.notch.days "History": not lit while open
        }
        .frame(height: Metric.controlCompact)
    }
}

/// History (re.notch.days): the days FERB has kept, newest first, each by what it came to; a click opens the day.
struct HistoryList: View {
    @ObservedObject var model: NotchModel

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            HStack {
                Text("History").ink(.heading)
                Spacer()
                Button("Back to Today") {
                    model.showingHistory = false
                    model.onPresentationChange?(true)
                }
                .buttonStyle(.ferb(.quiet, compact: true))
            }
            if model.listedDays.isEmpty {
                Text("Your conversations will appear here.").ink(.note, .dim)
                    .frame(maxWidth: .infinity).frame(height: 88)
                    .background(Tone.fill1, in: Radius.shape(Radius.surface))
            } else {
                ScrollView(.vertical) {
                    Divided {
                        ForEach(model.listedDays, id: \.self) { day in row(day) }
                    }
                    .padding(.horizontal, Space.m)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Tone.fill1, in: Radius.shape(Radius.surface))
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func row(_ day: Date) -> some View {
        let summary = model.historySummaries[Calendar.current.startOfDay(for: day)]
        return Button { model.selectDay(day) } label: {
            HStack(spacing: Space.m) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(DayName.row(day)).ink(.strong)
                    if let summary, !summary.titles.isEmpty {
                        Text(summary.line).ink(.note, .dim).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: Space.s)
                if let sites = summary?.sites, !sites.isEmpty { FaviconStack(sites, size: 14, shown: 3) }
            }
            .padding(.vertical, Space.s + 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointingHand()
        // what the day came to, read when its row comes on screen (e1 §9: the line is the app's, from the day's rows)
        .task(id: day) { model.loadDaySummary(day) }
    }
}

/// Another day at its head: the day at length and how many requests it held.
struct DayHeader: View {
    let day: Date
    let requests: Int?

    var body: some View {
        Text(DayName.long(day) + (requests.map { " · \($0) " + ($0 == 1 ? "request" : "requests") } ?? ""))
            .ink(.caption, .faint).padding(.leading, Space.xs)
    }
}

/// Another day as what it came to (re.notch.days): what was left open first, then each request's name over its one
/// line, its sites and its verb. A row opens the day's conversation at that request.
struct DayOutcomesView: View {
    let outcomes: [DayOutcome]
    @ObservedObject var model: NotchModel

    var body: some View {
        // what was left open first: questions, then requests stopped with parts left (re.notch.days), each in the order asked
        let ordered = outcomes.filter { $0.state == .asks } + outcomes.filter { $0.unfinished && $0.state != .asks }
            + outcomes.filter { !$0.unfinished }
        ScrollView(.vertical) {
            Divided {
                ForEach(ordered) { outcome in
                    HStack(alignment: .center, spacing: Space.m) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(outcome.title).ink(.caption, .faint).lineLimit(1)
                            Text(outcome.outcome).ink(.note, color: outcome.tone).lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: Space.s)
                        if !outcome.sites.isEmpty { FaviconStack(outcome.sites, size: 14, shown: 3) }
                        if let verb = outcome.verbWords {
                            Button(verb) { act(outcome) }.buttonStyle(.ferb(.regular, compact: true))
                        }
                    }
                    .padding(.vertical, Space.s + 1)
                    .contentShape(Rectangle())
                    .onTapGesture { model.openDayConversation() }
                }
            }
            .padding(.horizontal, Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Tone.fill1, in: Radius.shape(Radius.surface))
        }
    }

    /// A row's one verb: Answer brings the open question to the composer, Do the rest carries the request on in place
    /// (e1 §6); Try again opens the day's conversation, where the request's own fix sends his message again.
    private func act(_ outcome: DayOutcome) {
        switch outcome.verb {
        case "answer" where outcome.askID.map { id in model.pendingApprovals.contains { $0.id == id } } == true:
            model.focusQuestion(outcome.askID!)
        case "do_the_rest":
            model.carryOn(taskID: outcome.id, words: "Do the rest")
        default:
            model.openDayConversation()
        }
    }
}

/// A day with nothing said (notch.chat.greeting, "Another day, nothing said").
struct EmptyDayView: View {
    static let height: CGFloat = 96
    let day: Date

    var body: some View {
        let name = DayName.short(day)
        VStack(spacing: Space.xs) {
            Text(name == "Yesterday" ? "Nothing was said yesterday." : "Nothing was said on \(name).").ink(.body, .dim)
            Text("Choose another day, or carry on today.").ink(.caption, .faint)
        }
        .frame(maxWidth: .infinity).frame(height: Self.height)
    }
}

/// A day still loading: the shapes of what is coming, breathing (notch.chat.greeting "Loading today": messages
/// alternating; re.notch.days "Loading a day": its rows in a card).
struct DaySkeletons: View {
    let today: Bool

    var body: some View {
        if today {
            VStack(spacing: Space.m) {
                bubble(mine: true, width: 220)
                bubble(mine: false, width: 280, lines: 2)
                bubble(mine: true, width: 160)
                bubble(mine: false, width: 250, lines: 3)
            }
        } else {
            VStack(alignment: .leading, spacing: Space.s) {
                ForEach(0..<4, id: \.self) { index in SkeletonRow(title: 110, line: [240, 200, 260, 180][index]) }
            }
            .padding(Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Tone.fill1, in: Radius.shape(Radius.surface))
        }
    }

    private func bubble(mine: Bool, width: CGFloat, lines: Int = 1) -> some View {
        Skeleton(width: width, height: CGFloat(18 + lines * 16), radius: Radius.surface)
            .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
    }
}

/// FERB not there yet, or gone for a moment (re.notch.trouble): a grey line with a spinner after it, never red.
struct ConnectionLine: View {
    @ObservedObject var model: NotchModel

    var body: some View {
        if let words = model.connectionTroubleLine {
            HStack(spacing: Space.s) {
                HStack(spacing: 6) {
                    Text(words).ink(.caption, .faint)
                    Spinner(size: 9, color: Tone.textFaint)
                }
                .padding(.leading, Space.xs)
                Spacer(minLength: 0)
                // at the line's right edge, as the lab draws it (re.notch.trouble "Offline, a message waits")
                if model.daemonLink.state == .unreachable {
                    Button("Reconnect") {
                        model.disconnectDaemon()
                        model.connectDaemon()
                    }
                    .buttonStyle(.ferb(.quiet, compact: true))
                }
            }
            .accessibilityElement(children: .combine)
        }
    }
}

/// The day's slips as their shapes while FERB connects (re.notch.trouble, "Connecting").
struct ConnectingSkeletons: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            slip(lines: 2)
            slip(lines: 1)
        }
    }

    private func slip(lines: Int) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack {
                Skeleton(width: 150, height: 11)
                Spacer()
                Skeleton(width: 40, height: 9)
            }
            ForEach(0..<lines, id: \.self) { index in Skeleton(width: index == 0 ? 260 : 190, height: 9) }
        }
        .card()
    }
}

extension NotchModel {
    /// The chat's line while FERB isn't answering (re.notch.trouble); nil while connected, and in a model that never
    /// connects (a test's).
    var connectionTroubleLine: String? {
        guard watchesConnection else { return nil }
        switch daemonLink.state {
        case .connected: return nil
        case .connecting: return daemonLink.everConnected ? "Reconnecting to FERB" : "Connecting to FERB"
        case .unreachable: return "FERB isn’t answering yet. Still trying"
        }
    }

    /// Another day's conversation, from its outcomes ("Show the conversation", a row, a verb).
    func openDayConversation() {
        dayConversationShown = true
        onPresentationChange?(true)
    }

    /// What the shown past day came to, when FERB said (`chat.history.day`); nil: its conversation shows.
    var shownDayOutcomes: [DayOutcome]? {
        guard !viewingToday, !inTemporaryChat, !dayConversationShown else { return nil }
        return dayOutcomes[shownDay]
    }

    /// A History row's line and sites, read once when the row comes on screen (`tasks.list {day}`, e1 §9).
    func loadDaySummary(_ day: Date) {
        guard chatStore.store == .daemon else { return }
        let start = Calendar.current.startOfDay(for: day)
        guard historySummaries[start] == nil else { return }
        Task { [weak self] in
            guard let self, self.historySummaries[start] == nil,
                  let reply = try? await self.rpc.call("tasks.list", params: ["day": HistoryEntry.day(start)]),
                  let rows = reply["tasks"] as? [[String: Any]], let summary = DaySummary(tasks: rows) else { return }
            self.historySummaries[start] = summary
        }
    }

    /// A past day's outcomes, asked for when the day opens (contract request notch NC-G16). An older daemon refuses the
    /// call: the day shows its conversation as before.
    func refreshDayOutcomes(_ day: Date) {
        guard chatStore.store == .daemon else { return }
        let start = Calendar.current.startOfDay(for: day)
        Task { [weak self] in
            // the day's requests in the order asked (e1 §9, `tasks.list {day}`); an older daemon refuses the day
            guard let self, let reply = try? await self.rpc.call("tasks.list", params: ["day": HistoryEntry.day(start),
                                                                                         "cards": true]),
                  let rows = reply["tasks"] as? [[String: Any]] else { return }
            if let summary = DaySummary(tasks: rows) { self.historySummaries[start] = summary }
            let outcomes = rows.compactMap { DayOutcome(task: $0) }
            guard !outcomes.isEmpty else { return }
            self.dayOutcomes[start] = outcomes
        }
    }
}

extension NotchModel {
    /// A request that finished and that the owner hasn't seen yet, as the menu bar says it ("Done: Book a table for
    /// four", notch.menubar): the request's own words on one line; nil once seen or when it didn't finish well.
    var doneTitle: String? {
        guard indicatorPhase == .result, let result = session.result, result.status == "done" else { return nil }
        let line = result.request.split(whereSeparator: \.isNewline).first.map(String.init)?
            .trimmingCharacters(in: .whitespaces) ?? ""
        guard !line.isEmpty else { return nil }
        return line.count > 48 ? String(line.prefix(47)) + "…" : line
    }
}
