import FerbMobile
import Foundation

/// The questions the Mac says aren't waiting any more while this phone still holds them open (kb PHN-108; the owner,
/// 2026-12-05: he answered on the Mac, the phone kept the card, and its Use it got "That question isn't waiting any
/// more"): an answer the Mac refused as `question_not_waiting`, or an open question of the chat that the Mac's list of
/// what waits, read right after the chat synced, doesn't hold. Each is closed on the phone at once: no card, no
/// notification, no "Answer" button on the Live Activity; and it stays closed across refreshes until the Mac's chat
/// reports a newer state for it (its entry's state changes). Each is kept, oldest first, with the state its entry had
/// then ("" when the chat holds no entry for it), in the app's preferences, so the chat and the notifications read the
/// same. As Android's NotWaiting.
public enum NotWaiting {
    /// The Mac's code for an answer to a question that no longer waits.
    public static let code = "question_not_waiting"

    /// The most kept: the oldest go first (a closed question is soon gone from the chat anyway).
    public static let most = 64

    public struct Closed: Equatable, Sendable {
        public let id: String
        public let state: String
        public init(id: String, state: String) { self.id = id; self.state = state }
    }

    /// `closed` with `id` closed now, its chat entry (when the chat holds one) in `items`.
    public static func close(_ closed: [Closed], _ id: String, _ items: [QuestionItem]?) -> [Closed] {
        let state = items?.first { $0.approvalId == id }?.state ?? ""
        return Array((closed.filter { $0.id != id } + [Closed(id: id, state: state)]).suffix(most))
    }

    /// What stays closed now: a question whose chat entry has another state than when it was closed is the Mac's newer
    /// word and is no longer closed here; one the chat no longer holds open and the Mac doesn't list is forgotten.
    /// `items` nil: the chat wasn't read (locked), nothing is decided from it.
    public static func still(_ closed: [Closed], _ items: [QuestionItem]?, _ status: PhoneStatus?) -> [Closed] {
        guard !closed.isEmpty, let items else { return closed }
        var byId: [String: QuestionItem] = [:]
        for i in items { if let id = i.approvalId { byId[id] = i } }
        let listed = Set((status?.questions ?? []).map(\.approvalId))
        return closed.filter { c in
            if let e = byId[c.id] { return e.open && e.state == c.state }
            return c.state.isEmpty && listed.contains(c.id)
        }
    }

    /// The open questions of `items` that `status` (read after them) doesn't list: they no longer wait on the Mac.
    public static func unlisted(_ items: [QuestionItem], _ status: PhoneStatus) -> [String] {
        let listed = Set(status.questions.map(\.approvalId))
        return items.filter(\.open).compactMap(\.approvalId).filter { !listed.contains($0) }
    }

    /// `status` without the questions closed here (what the notifications, the Live Activity and the cards follow).
    public static func strip(_ status: PhoneStatus?, _ closed: Set<String>) -> PhoneStatus? {
        guard var s = status, !closed.isEmpty, s.questions.contains(where: { closed.contains($0.approvalId) }) else { return status }
        s.questions = s.questions.filter { !closed.contains($0.approvalId) }
        return s
    }

    /// `view` without the questions closed here.
    public static func strip(_ view: TranscriptView?, _ closed: Set<String>) -> TranscriptView? {
        guard var v = view, !closed.isEmpty else { return view }
        v.questions = v.questions.filter { q in q.approvalId.map { !closed.contains($0) } ?? true }
        return v
    }
}
