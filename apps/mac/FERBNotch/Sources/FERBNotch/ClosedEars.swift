import AppKit
import Foundation
import SwiftUI
import NotchCore

/// The closed notch at the size of the news (re.notch.closed, APP-1161, departing from APP-629's notch that drew
/// nothing while FERB worked): while FERB works with the notch closed, two small ears beside the housing, the amber lamp
/// breathing on one side and the count on the other ("2 of 4": the request's steps; "2 tasks" with two running); a
/// question left waiting holds the lamp steady. A count, never a clock (APP-1156). Drawn by the timer's own
/// click-through shape (APP-771), which a running timer keeps for itself.
@MainActor
extension NotchModel {
    struct ClosedEars: Equatable {
        /// A question waits: the lamp holds steady.
        let asks: Bool
        let words: String?
    }

    /// What the closed notch's ears say now; nil when there is nothing to say.
    var closedEars: ClosedEars? {
        let asks = !pendingApprovals.isEmpty
        guard hasRunningWork || asks else { return nil }
        let running = runningTasks.keys.filter { id in !(standingWork[id].map { $0.state != "acting" } ?? false) }
        if running.count > 1 { return ClosedEars(asks: asks, words: "\(running.count) tasks") }
        guard let task = running.first,
              let turn = shownArchive.turns.last(where: { $0.backendTaskID == task }) else {
            return ClosedEars(asks: asks, words: nil)
        }
        if let card = turn.card, card.total > 1 { return ClosedEars(asks: asks, words: "\(card.done) of \(card.total)") }
        if let checklist = turn.checklist, !checklist.finished, checklist.steps.count > 1 {
            let done = checklist.doneCount(live: true)
            return ClosedEars(asks: asks, words: ChecklistSummary.count(done: done, total: checklist.steps.count))
        }
        return ClosedEars(asks: asks, words: nil)
    }
}
