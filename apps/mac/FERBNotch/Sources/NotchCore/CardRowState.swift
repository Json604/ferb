import Foundation
import CoreGraphics

/// The long-task card's row states (APP-718, APP-719, daemon ORCH-531/532): each plan step's state as the daemon sends
/// it (`step` events, `task.step` on the bus, a card payload's `steps`), and what a row shows from its own state, its
/// step's and whether its turn is still running. Pure: TurnCardView draws it.

/// One plan step's state: waiting (on `waitsOn`), starting, running, checking, retrying, needs_you, done, failed,
/// not_finished or wont_run. Live state only: never saved, so history never shows it.
public struct StepState: Equatable {
    public let status: String
    public let waitsOn: [String]
    public let attempt: Int
    public let startedAt: Date?
    public let endedAt: Date?
    /// The daemon's order of this step's changes; a payload's state recorded before a restart has none.
    public let seq: String?
    public let loop: Bool
    /// A wait step's own time or event (its plan's `until`, `event`).
    public let until: Date?
    public let event: String?
    /// The daemon's own words for what a waiting step waits for (ORCH-644: "Waiting for “…” to finish"); an older
    /// daemon sends none.
    public let line: String?

    public init?(_ value: Any?) {
        guard let value = value as? [String: Any], let status = value["status"] as? String, !status.isEmpty else { return nil }
        self.status = status
        waitsOn = value["waits_on"] as? [String] ?? []
        attempt = (value["attempt"] as? NSNumber)?.intValue ?? 0
        startedAt = LiveProgress.time(value["started_at"])
        endedAt = LiveProgress.time(value["ended_at"])
        seq = (value["seq"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        loop = value["loop"] as? Bool ?? false
        until = LiveProgress.time(value["until"])
        event = (value["event"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        line = (value["line"] as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// `new` replaces `current`: a state with a later seq, or any state over none; a state without a seq (from the
    /// record) only fills a step the card knows nothing of.
    public static func replaces(_ new: StepState, _ current: StepState?) -> Bool {
        guard let current else { return true }
        guard let seq = new.seq else { return false }
        guard let shown = current.seq else { return true }
        return seq > shown
    }
}

/// A loop row's round, from the task's `loop.status` (L31): how many rounds ran and when the next check is.
public struct LoopRound: Equatable {
    public let rounds: Int
    public let nextCheck: Date?
    public init(rounds: Int, nextCheck: Date?) {
        self.rounds = rounds
        self.nextCheck = nextCheck
    }
}

/// What one card row shows (APP-718): its state's words and the small spinner after them while its step works (a still
/// dot under Reduce Motion, drawn by the view). No clock (APP-752, owner 2026-11-06: "remove the timer from these
/// boxes").
public struct RowDisplay: Equatable {
    public enum Kind: String {
        case waiting, starting, running, checking, retrying, needsYou, paused, done, updated, failed, wontRun
        case notFinished, loop, working, preview, previewRunning
        /// ORCH-651: delivered, with conditions not done; its text ends with code's "Not done:" lines.
        case gaps
        /// ORCH-613: the owner said no to the part's action on its own card: their decision, drawn as a stop is
        /// (neutral, never red), its text the worker's own words.
        case stopped
    }

    public let kind: Kind
    /// The state's words; nil when the row's own text says it (done, updated, failed, a question).
    public let words: String?
    public let spinner: Bool
    /// A wait for a time or an event (its plan's `until`, `event`): drawn with the clock glyph (re.notch.partlines).
    public let clock: Bool

    public init(kind: Kind, words: String? = nil, spinner: Bool = false, clock: Bool = false) {
        self.kind = kind
        self.words = words
        self.spinner = spinner
        self.clock = clock
    }

    /// Counted as running in the card's status line.
    public var isRunning: Bool { [.starting, .running, .checking, .retrying, .loop, .working].contains(kind) }
    /// Its text collapses to its first lines (APP-719): an answer or a failure; a row that needs the owner stays open.
    public var collapses: Bool { [.done, .updated, .failed, .wontRun, .stopped].contains(kind) }

    /// A row's display from its own state, its step's (`steps`, by step id), the card's rows (to name a step it waits
    /// for by its row's label; APP-895: a step no row answers by its plan line's words, `plan`), whether its turn is
    /// still running (`live`: history and a dead task never show live states), an open question for it, its step's live
    /// line and its loop's round.
    public static func make(row: CardRow, steps: [String: StepState], rows: [CardRow], live: Bool,
                            hasQuestion: Bool = false, liveLine: LiveProgress? = nil, loop: LoopRound? = nil,
                            plan: [PlanStep] = []) -> RowDisplay {
        if row.state == "preview" { return RowDisplay(kind: live ? .previewRunning : .preview) }
        if hasQuestion || row.state == "asks" { return RowDisplay(kind: .needsYou) }
        if row.state == "paused" { return RowDisplay(kind: .paused) }
        if row.state == "updated" { return RowDisplay(kind: .updated) }
        if row.state == "done" { return RowDisplay(kind: .done) }
        if row.state == "done_with_gaps" { return RowDisplay(kind: .gaps, words: "Delivered, with parts not done") }
        if row.state == "stopped" { return RowDisplay(kind: .stopped) }
        let step = row.step.flatMap { steps[$0] }
        if row.state == "failed" {
            return step?.status == "wont_run"
                ? RowDisplay(kind: .wontRun, words: "Won’t run: an earlier step couldn’t be done") : RowDisplay(kind: .failed)
        }
        guard live else { return RowDisplay(kind: .notFinished, words: "Not finished") }
        guard let step else {
            // An older daemon sends no step states: the row is only known to be under way.
            return steps.isEmpty ? RowDisplay(kind: .working, words: "Working", spinner: true)
                : RowDisplay(kind: .starting, words: "Starting…", spinner: true)
        }
        var seen = Set<String>()
        let names = step.waitsOn.compactMap { dep in
            rows.first { $0.step == dep && !$0.direct && $0.part != row.part }?.label
                ?? plan.first { $0.id == dep }?.label
        }.filter { !$0.isEmpty && seen.insert($0).inserted }
        return forStep(step, waitingFor: names, liveLine: liveLine, loop: loop)
    }

    /// What a step's live state says (a card row's, a checklist line's): `waitingFor` names what it waits on.
    public static func forStep(_ step: StepState, waitingFor names: [String], liveLine: LiveProgress?,
                               loop: LoopRound?) -> RowDisplay {
        if step.loop, let loop, ["starting", "running", "checking", "retrying"].contains(step.status) {
            var words = "Round \(max(1, loop.rounds))"
            if let next = loop.nextCheck { words += " · next check " + Self.clock(next) }
            return RowDisplay(kind: .loop, words: words)
        }
        switch step.status {
        case "waiting":
            // a wait for a time or an event says it with the clock glyph (re.notch.partlines: "Waiting until 9:41",
            // "Waiting for its event"); else what it waits on
            if let until = step.until { return RowDisplay(kind: .waiting, words: "Waiting until " + Self.clock(until), clock: true) }
            if step.event != nil { return RowDisplay(kind: .waiting, words: "Waiting for its event", clock: true) }
            if names.isEmpty, let line = step.line { return RowDisplay(kind: .waiting, words: line) }
            return RowDisplay(kind: .waiting, words: names.isEmpty ? "Waiting for an earlier step"
                              : "Waiting for " + Self.list(names))
        case "starting": return RowDisplay(kind: .starting, words: "Starting…", spinner: true)
        case "running":
            return RowDisplay(kind: .running, words: liveLine.map { Self.sentence($0.text) } ?? "Working", spinner: true)
        case "retrying":     // APP-724: the attempt, then its live line, like a running row (no time, APP-752)
            let attempt = "Trying again (attempt \(max(2, step.attempt)))"
            return RowDisplay(kind: .retrying, words: liveLine.map { attempt + " · " + $0.text } ?? attempt,
                              spinner: true)
        case "needs_you": return RowDisplay(kind: .needsYou, words: "Needs you")
        case "not_finished": return RowDisplay(kind: .notFinished, words: "Not finished")
        case "wont_run": return RowDisplay(kind: .wontRun, words: "Won’t run: an earlier step couldn’t be done")
        case "done_with_gaps": return RowDisplay(kind: .gaps, words: "Delivered, with parts not done")
        default:
            // checking; or done / failed a moment before the row posts its answer
            return RowDisplay(kind: .checking, words: "Checking the result", spinner: true)
        }
    }

    public static func clock(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = DateFormatter.dateFormat(fromTemplate: "jmm", options: 0, locale: .current)
        return formatter.string(from: date)
    }

    static func list(_ names: [String]) -> String {
        guard names.count > 1 else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
    }

    /// The live line as the row's words: its first letter capitalized. APP-893: a task's short view and its own box
    /// say it the same way.
    public static func sentence(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.uppercased() + text.dropFirst()
    }
}

/// The running card's one status line (APP-718, APP-723 without the time, APP-752): "1 of 4 done · 1 stopped by you ·
/// 2 running · 1 waiting" (the daemon's footer says the first two the same way, ORCH-613).
public enum CardStatusLine {
    public static func text(card: TurnCard, displays: [RowDisplay]) -> String {
        var pieces = ["\(card.done) of \(card.total) done"]
        let stopped = displays.filter { $0.kind == .stopped }.count
        if stopped > 0 { pieces.append("\(stopped) stopped by you") }
        let running = displays.filter(\.isRunning).count
        let waiting = displays.filter { $0.kind == .waiting }.count
        let paused = displays.filter { $0.kind == .paused }.count
        let asking = displays.filter { $0.kind == .needsYou }.count
        if running > 0 { pieces.append("\(running) running") }
        if paused > 0 { pieces.append("\(paused) paused") }            // re.notch.partlines, "Paused and updated"
        if waiting > 0 { pieces.append("\(waiting) waiting") }
        if asking > 0 { pieces.append("\(asking) need\(asking == 1 ? "s" : "") you") }
        return pieces.joined(separator: " · ")
    }
}

/// Collapsed text (APP-719, APP-725, display only), the same text with the rest one click away, never a second version.
/// A chat answer collapses only when it is taller than the transcript's visible height (APP-587: the height the owner
/// set) and then shows about half that height; a done or failed row collapses only past ~8 lines and then shows 3.
/// Nothing collapses when what it would hide is under ~3 lines.
public enum CollapsePolicy {
    public enum Kind: Equatable {
        case row
        case answer(viewport: CGFloat)
    }

    public static let rowLines = 3              // a collapsed row shows this many lines
    public static let rowLongerThanLines = 8    // a row collapses only when its text is longer than this
    public static let leastHiddenLines = 3      // never collapse to hide less than this

    /// The height a text collapses to, whole lines only; nil when it shows whole (no control).
    public static func clamp(_ kind: Kind, natural: CGFloat, lineHeight: CGFloat) -> CGFloat? {
        guard lineHeight > 0 else { return nil }
        let clamp: CGFloat
        switch kind {
        case .row:
            guard natural > CGFloat(rowLongerThanLines) * lineHeight + lineHeight / 2 else { return nil }
            clamp = CGFloat(rowLines) * lineHeight
        case .answer(let viewport):
            guard natural > viewport else { return nil }
            clamp = max(1, (viewport / 2 / lineHeight).rounded(.down)) * lineHeight
        }
        return natural - clamp >= CGFloat(leastHiddenLines) * lineHeight ? clamp : nil
    }
}

/// Which collapsed texts the owner opened, by (turn, part or answer). Kept while FERB.app runs (it survives the card's
/// updates); a relaunch starts collapsed.
public struct ExpansionState: Equatable {
    public private(set) var open: Set<String> = []
    public init() {}

    public static func key(turn: UUID, item: String) -> String { turn.uuidString + "/" + item }
    public func isOpen(_ key: String) -> Bool { open.contains(key) }
    public mutating func toggle(_ key: String) {
        if open.remove(key) == nil { open.insert(key) }
    }
}
