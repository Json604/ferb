import FerbDesign
import FerbMobile
import Foundation

// A request is one object (the owner's redesign, kb APP-1161, T-1369; ~/Desktop/ferb-ui-redesign re.phone.request): his
// words stay his white bubble, and everything FERB shows for a request that became a task is one slip under them, its
// state changing in place: the plan, the parts, the live line with its picture, the answer, the cards and the sites.
// FERB's question is not in the scroll: the slip says "Waiting for you" and the composer becomes the question. A plain
// question with a plain answer (no task) keeps FERB's bubble. The rows themselves are ChatModel's, unchanged: this only
// gathers a request's rows into its slip, so every row keeps what FERB.app's fold gives it. (Android: model/Requests.kt,
// the same rules.)

/// A turn of his that became a task, as its slip draws it.
public struct Request: Equatable, Sendable {
    public let entry: String
    public let taskId: String?
    /// The task's short name ("Noodle bar table"), else his words' first line.
    public let title: String
    /// The turn's status: working, needs_user, done, done_with_gaps, done_unverified, failed, cancelled, interrupted…
    public let status: String
    /// The live state while it runs (working, needs_you, paused, sleeping); nil once it ended.
    public let live: String?
    /// FERB's first reply says only the plan (no asks answered at once, no receipts); the slip shows it all the same.
    public let planOnly: Bool
    /// The sites FERB reached while it works, each once in order (e3 §9e, `LiveView.sites`): the slip's foot while it
    /// runs; empty once it ended (the answer's own sites then).
    public var sites: [String] = []

    public init(entry: String, taskId: String?, title: String, status: String, live: String?, planOnly: Bool, sites: [String] = []) {
        self.sites = sites
        self.entry = entry
        self.taskId = taskId
        self.title = title
        self.status = status
        self.live = live
        self.planOnly = planOnly
    }
}

/// One request's slip in the chat: its request, its rows (in the fold's order) and where it stands.
public struct SlipRow: Equatable {
    public let request: Request
    public let state: SlipState
    /// The request in parts (a card), drawn as the slip's parts; nil for one part or a checklist (its count is the head's).
    public let task: ChatTask?
    /// The task row whatever its kind (a checklist too): its pictures and its tap.
    public let anyTask: ChatTask?
    /// The count's source while it runs: the card's or checklist's done and total.
    public let done: Int
    public let total: Int
    /// What it came to and FERB's words on the way, in order (answers, cards, results, FERB's words).
    public let outcome: [ChatRow]
    /// The small lines under it ("Delivered, with parts not done" in amber, notices).
    public let foot: [ChatRow]
    /// FERB is working out its reply and says nothing yet: the dots, inside the slip.
    public let typing: Bool
    /// FERB's first reply (its acknowledgement, with what it answered at once), at the slip's top for the request's whole
    /// life (the owner, 2026-12-05: "where did the ack res go??? it just vanished right after this plan came - IT
    /// SHOULDNT"); nil while it has said nothing. Held in a list: a slip is itself a chat row.
    public var leads: [ChatRow] = []
    public var lead: ChatRow? { leads.first }
}

public enum Requests {
    private static let endedDone: Set<String> = ["done", "done_unverified", "done_with_gaps"]

    /// Each request of `view` by its turn's entry: the turns of his that became a task.
    public static func of(_ view: TranscriptView?) -> [String: Request] {
        guard let view else { return [:] }
        var live: [String: LiveView] = [:]
        for l in view.live { live[l.entry] = l }
        var out: [String: Request] = [:]
        for item in view.items {
            guard case .turn(let t) = item else { continue }
            let taskId = t.taskId ?? t.card.flatMap { $0.taskId.isEmpty ? nil : $0.taskId } ?? t.checklist.flatMap { $0.taskId.isEmpty ? nil : $0.taskId }
            if taskId == nil && t.card == nil && t.checklist == nil { continue }
            if t.status == "merged" { continue }
            let first = t.firstReply
            let planOnly = first == nil || (first!.direct.isEmpty && first!.receiptsShown.isEmpty)
            let named = WorkModel.title(t)
            let title = named.isEmpty ? (t.card?.headline ?? "") : named
            out[t.entry] = Request(entry: t.entry, taskId: taskId, title: title, status: t.status, live: live[t.entry]?.state, planOnly: planOnly,
                                   sites: live[t.entry]?.sites ?? [])
        }
        return out
    }

    /// The entry a row belongs to: its key up to the first ":".
    public static func entry(_ key: String) -> String { String(key.split(separator: ":", maxSplits: 1).first ?? "") }

    /// `rows` with each request's rows gathered into its slip, right under his words (the goal of a task from earlier and
    /// "Read together with…" stay above it). FERB's questions leave the scroll: they are answered on the composer.
    public static func group(_ rows: [ChatRow], _ requests: [String: Request]) -> [ChatRow] {
        let asking: (ChatRow) -> Bool = { if case .asking = $0 { return true } else { return false } }
        if requests.isEmpty { return rows.filter { !asking($0) } }
        var out: [ChatRow] = []
        out.reserveCapacity(rows.count)
        var i = 0
        while i < rows.count {
            let r = rows[i]
            if asking(r) { i += 1; continue }
            let e = entry(r.key)
            let passes: Bool = {
                switch r {
                case .day, .older, .earlierLink, .outbox, .withFiles, .importProgress, .slip: return true
                default: return false
                }
            }()
            guard let req = requests[e], !passes else { out.append(r); i += 1; continue }
            // this request's rows: its own entry's, in the order the fold made them
            var mine: [ChatRow] = []
            while i < rows.count {
                let x = rows[i]
                if asking(x) { i += 1; continue }
                if x.key != e && !x.key.hasPrefix(e + ":") { break }
                mine.append(x)
                i += 1
            }
            let aboveKeys: Set<String> = [e, e + ":goal", e + ":merged", e + ":picking"]
            out.append(contentsOf: mine.filter { aboveKeys.contains($0.key) })
            // a request whose answer went below (APP-580) is no slip: its rows as the chat drew them before the redesign,
            // "Answered below" one quiet line under his words, never a box holding only that (the owner, 2026-12-05)
            if mine.contains(where: { $0.key == e + ":below" }) {
                out.append(contentsOf: mine.filter { !aboveKeys.contains($0.key) })
            } else {
                out.append(slip(req, mine.filter { !aboveKeys.contains($0.key) }))
            }
        }
        return out
    }

    private static func slip(_ req: Request, _ rows: [ChatRow]) -> ChatRow {
        var task: ChatTask?
        var line: String?
        var typing = false
        var foot: [ChatRow] = []
        var outcome: [ChatRow] = []
        var lead: ChatRow?
        for x in rows {
            switch x {
            case .task(let t) where task == nil:
                task = t
            case .typing:
                typing = true
            case .line(_, let text, _, let live) where live:
                if line == nil { line = text }
            case .small:
                foot.append(x)
            case .rich(let key, _, _, _, _) where key == "\(req.entry):first" && lead == nil:
                lead = x
            default:
                outcome.append(x)
            }
        }
        let card = task.flatMap { $0.key.hasSuffix(":card") ? $0 : nil }
        let done = task?.done ?? 0
        let total = task?.total ?? 0
        let state = stateOf(req, line: line, card: card, done: done, total: total)
        return .slip(key: "\(req.entry):slip", slip: SlipRow(request: req, state: state, task: card, anyTask: task, done: done, total: total,
                                                             outcome: outcome, foot: foot, typing: typing && line == nil, leads: lead.map { [$0] } ?? []))
    }

    /// Where the request stands, from its live state and its turn's status.
    public static func stateOf(_ req: Request, line: String?, card: ChatTask?, done: Int, total: Int) -> SlipState {
        let parts = card?.parts ?? []
        if req.live == "needs_you" || req.status == "needs_user"
            || (parts.contains { $0.kind == .asking && $0.display != "paused" } && req.live != nil) {
            return .asks(nil)
        }
        if req.live == "paused" || (req.live != nil && parts.contains { $0.display == "paused" }) { return .paused(line) }
        if req.live != nil || req.status == "working" { return .working(done: done, total: total, line: line) }
        if endedDone.contains(req.status) { return parts.contains(where: \.updated) ? .updated(nil) : .done }
        if req.status == "failed" { return .failed(nil) }
        if req.status == "cancelled" || req.status == "stopped" { return .stopped(nil) }
        if req.status == "interrupted" || req.status == "not_finished" { return .unfinished(nil) }
        return .done
    }
}
