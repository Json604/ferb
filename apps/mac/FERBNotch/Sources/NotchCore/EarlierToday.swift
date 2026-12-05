import Foundation

/// RQ-G21 (re.notch.finished): a long day keeps its last few requests in view and folds the ones before into one line,
/// "6 earlier today", that opens on a click. (The lab's fold of each ended request to its outcome is not built: the
/// owner, 2026-12-05, "if there was a show more why is this new needed??"; a long answer keeps its Show more.) A request still going, or one waiting for him, is
/// never folded under the line, nor anything after it.
public enum EarlierToday {
    /// How many requests stay as they are at the end of the day.
    public static let kept = 3
    /// Ended requests (and nothing else) fold.
    public static let ended: Set<String> = ["done", "done_unverified", "done_with_gaps", "failed", "stopped", "cancelled"]

    /// The entries folded under the line (a run from the start of the day), and how many requests they hold; nothing
    /// when fewer than two would fold.
    public static func folded(_ entries: [TranscriptEntry]) -> (ids: [UUID], requests: Int) {
        let turns = entries.indices.filter { if case let .turn(turn, _) = entries[$0] { return turn.steeredInto == nil }; return false }
        guard turns.count > kept + 1 else { return ([], 0) }
        var cut = turns[turns.count - kept]
        if let open = entries.prefix(cut).firstIndex(where: { entry in
            if case let .turn(turn, _) = entry { return turn.steeredInto == nil && !ended.contains(turn.status) }
            return false
        }) { cut = open }
        let folded = entries.prefix(cut)
        let requests = folded.filter { if case let .turn(turn, _) = $0 { return turn.steeredInto == nil }; return false }.count
        guard requests >= 2 else { return ([], 0) }
        return (folded.map(\.id), requests)
    }

    /// "6 earlier today".
    public static func line(_ requests: Int) -> String { "\(requests) earlier today" }
}
