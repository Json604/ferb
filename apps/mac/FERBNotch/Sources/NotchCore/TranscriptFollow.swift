import Foundation
import CoreGraphics

/// The answer comes forward (APP-720): what the chat transcript does when something arrives. The model asks for an
/// item by its id (a `TranscriptScrollRequest`); the transcript decides, from where the owner is and what they did,
/// whether to bring the item's top into view, show a pill naming it, or leave the view alone. Pure state: the
/// transcript (ConversationTranscript) measures and scrolls.

/// The ids the transcript gives the items a request can name.
public enum TranscriptTarget {
    public static func row(turn: UUID, part: String) -> String { "row-\(turn.uuidString)-\(part)" }
    public static func footer(turn: UUID) -> String { "footer-\(turn.uuidString)" }
    public static func answer(turn: UUID) -> String { "answer-\(turn.uuidString)" }
    public static func question(_ id: String) -> String { "question-\(id)" }
    public static func entry(_ id: UUID) -> String { "entry-\(id.uuidString)" }
    public static func isEntry(_ target: String) -> Bool { target.hasPrefix("entry-") }

    /// The turn an item drawn inside a turn belongs to: its answer, a card row or the card's footer; nil for an entry
    /// or a question.
    public static func turn(of target: String) -> UUID? {
        for prefix in ["answer-", "footer-", "row-"] where target.hasPrefix(prefix) {
            return UUID(uuidString: String(target.dropFirst(prefix.count).prefix(36)))
        }
        return nil
    }

    /// The entry that draws `target`: the entry itself; for a row or the footer, its turn; for an answer, its turn,
    /// or the last reply below it when it was answered below (APP-580). Nil when no shown entry draws it.
    public static func entry(holding target: String, in entries: [TranscriptEntry]) -> UUID? {
        if isEntry(target) { return entries.first { entry($0.id) == target }?.id }
        guard let turn = turn(of: target) else { return nil }
        if target.hasPrefix("answer-"), let reply = entries.last(where: {
            if case let .reply(reply, _) = $0 { return reply.turnID == turn } else { return false }
        }) { return reply.id }
        return entries.first { if case let .turn(shown, _) = $0 { return shown.id == turn } else { return false } }?.id
    }

    /// Where an item stands when the transcript hasn't laid it out: a lazy transcript lays out only the entries near
    /// the view, so an item in an entry before the first laid-out entry is above the view, after the last one below
    /// it. Nil when that can't be told (nothing laid out, or its entry is among those laid out).
    public static func outOfView(_ target: String, entries: [TranscriptEntry], laidOut anchors: [String: CGRect],
                                 viewport: CGFloat) -> ClosedRange<CGFloat>? {
        guard let holder = entry(holding: target, in: entries),
              let index = entries.firstIndex(where: { $0.id == holder }) else { return nil }
        let shown = entries.indices.filter { anchors[entry(entries[$0].id)] != nil }
        guard let first = shown.first, let last = shown.last else { return nil }
        let height = max(1, viewport)
        if index < first { return -2 * height ... -height }
        if index > last { return 2 * height ... 3 * height }
        return nil
    }
}

/// Where the transcript was when its host let go of it (the chat moving between the notch and the window, APP-745, or
/// the closed notch showing something else in its place): following the newest, or the entry at the top of the view.
public struct TranscriptResume: Equatable, Sendable {
    public let following: Bool
    public let topEntry: String?
    /// How far the top entry's top stood below the view's top (negative: above it), when the same rows are to come back
    /// at the same place; nil: the entry's top at the view's top.
    public let offset: CGFloat?
    /// The newest entry then: one newer when the chat shows again arrived while it was down.
    public let newest: String?
    public init(following: Bool, topEntry: String?, offset: CGFloat? = nil, newest: String? = nil) {
        self.following = following
        self.topEntry = topEntry
        self.offset = offset
        self.newest = newest
    }

    /// From the visible anchors (transcript coordinates): the first entry whose bottom is still in view.
    public static func at(_ anchors: [String: CGRect], following: Bool) -> TranscriptResume {
        let top = anchors.filter { TranscriptTarget.isEntry($0.key) && $0.value.maxY > 1 }
            .min { $0.value.minY < $1.value.minY }?.key
        return TranscriptResume(following: following, topEntry: following ? nil : top)
    }
}

/// One request to bring an item forward. `revealing`: the notch body was hidden when it arrived (FERB opens it to show
/// the item), so the transcript lands on the item without animating.
public struct TranscriptScrollRequest: Equatable {
    public enum Reason: Int, Comparable {
        /// A row filled quietly: never moves the view; a pill when it is out of sight.
        case quietFill
        /// The owner collapsed an item: its top stays in view.
        case collapse
        case answer
        case taskDone
        case needsYou
        /// The owner asked for the item himself (a quote's line clicked): it comes into view, a pill never stands in.
        case asked
        /// The owner sent a message or answered a question on the composer: the chat goes to its end and follows the
        /// newest again, wherever he had scrolled (owner 2026-12-03: "when i enter a message in mac ap then it deosnt
        /// auto scrill to down").
        case sent

        public static func < (lhs: Reason, rhs: Reason) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    public let target: String
    public let reason: Reason
    /// What a pill calls it (a row's label).
    public let label: String
    public let generation: Int
    public let revealing: Bool

    public init(target: String, reason: Reason, label: String = "", generation: Int, revealing: Bool) {
        self.target = target
        self.reason = reason
        self.label = label
        self.generation = generation
        self.revealing = revealing
    }
}

/// A pill naming what arrived out of view; tapping it brings that item forward.
public struct TranscriptPill: Equatable {
    public let reason: TranscriptScrollRequest.Reason
    public let target: String
    public let label: String
    /// Several questions: how many, and the target stays the oldest.
    public var count: Int
    /// The item is above the view.
    public let up: Bool

    public var text: String {
        switch reason {
        case .needsYou: return count > 1 ? "FERB asks you · \(count)" : "FERB asks you"
        case .taskDone: return "Task done"
        case .answer: return "New answer"
        case .quietFill, .collapse, .asked, .sent: return label.isEmpty ? "A part is done" : "\(label) is done"
        }
    }

    /// The pill after `new` arrived: questions count up and keep the oldest target; otherwise the more urgent stays.
    public static func merged(_ current: TranscriptPill?, _ new: TranscriptPill) -> TranscriptPill {
        guard let current else { return new }
        if current.reason == .needsYou && new.reason == .needsYou {
            var counted = current
            counted.count += new.count
            return counted
        }
        return new.reason >= current.reason ? new : current
    }
}

/// The control at the foot of the chat's transcript (APP-1148, as PHN-662 on the phones): whenever the owner is not at
/// the end, a way back to the latest message in one click. A pill naming an item (APP-720) stands in for it; else "New
/// message" when something arrived below while he was up; else the down arrow alone; nothing at the end. FERB.app shows
/// one day at a time, so the phones' day label never applies here (another day's own "Continue in Today" goes to today).
public enum TranscriptJump: Equatable {
    case none
    /// Scrolled up with nothing new below: the down arrow alone.
    case latest
    /// Something arrived below while he was scrolled up.
    case newMessage
    /// An item that arrived out of view, named (APP-720).
    case pill(TranscriptPill)

    /// The words beside the arrow: nil for the arrow alone (and for nothing).
    public var text: String? {
        switch self {
        case .none, .latest: return nil
        case .newMessage: return "New message"
        case let .pill(pill): return pill.text
        }
    }

    /// A click goes to the latest message (the arrow, "New message"), not to an item a pill names.
    public var toLatest: Bool { self == .latest || self == .newMessage }

    /// Up for a pill whose item is above the view; every other jump goes down.
    public var up: Bool {
        if case let .pill(pill) = self { return pill.up }
        return false
    }
}

/// Whether the transcript is at its end, and what its foot shows (APP-1148). Pure state: the transcript reports each
/// place it is at and asks what to show.
public struct TranscriptEnd: Equatable {
    /// How long a click on the control hides it while FERB brings the view down (it goes at the end, or after this).
    public static let goingFor: TimeInterval = 1

    public private(set) var atEnd = true
    private var goingUntil: Date?

    public init() {}

    /// The view's place (as TranscriptFollow.observe takes it). Returns true when what the foot shows may have changed.
    @discardableResult
    public mutating func observe(offset: CGFloat, contentHeight: CGFloat, viewport: CGFloat, at now: Date) -> Bool {
        let before = self
        // the follow rules' slack for the end; content no taller than the view is always at its end
        atEnd = contentHeight <= viewport || offset + viewport >= contentHeight - TranscriptFollow.bottomSlack
        if atEnd || (goingUntil.map { now >= $0 } ?? false) { goingUntil = nil }
        return self != before
    }

    /// The owner clicked the control: it hides while the view goes down, so its words never change on the way.
    public mutating func goingDown(at now: Date) { goingUntil = now.addingTimeInterval(Self.goingFor) }

    /// What the foot shows. `unseen`: something arrived below since he scrolled up; `pill`: an item named (APP-720),
    /// shown wherever he is.
    public func jump(unseen: Bool, pill: TranscriptPill?, at now: Date) -> TranscriptJump {
        if let pill { return .pill(pill) }
        if atEnd { return .none }
        if let goingUntil, now < goingUntil { return .none }
        return unseen ? .newMessage : .latest
    }
}

public enum TranscriptDecision: Equatable {
    case none
    case scroll(target: String, animated: Bool)
    /// To the end, following the newest from there (the owner's own message).
    case end(animated: Bool)
    case pill(TranscriptPill)
}

/// Following the newest message, told apart from the owner's own scrolling: content that grows while the offset stays
/// is growth (a streaming reply, a row filling), and keeps the view pinned to the bottom while it follows; an offset
/// that changes without growth is the owner scrolling. FERB's own scrolls are announced (`scrolledByFERB`) and never
/// count as the owner's.
public struct TranscriptFollow: Equatable {
    /// The owner scrolled within this long: an arrival shows a pill instead of moving the view (D12).
    public static let recentScroll: TimeInterval = 10
    /// Within this of the bottom counts as at the bottom.
    public static let bottomSlack: CGFloat = 28

    public private(set) var following = true
    public private(set) var ownerScrolledAt: Date?
    private var offset: CGFloat?
    private var height: CGFloat?
    private var viewport: CGFloat?
    private var settlingUntil: Date?
    /// FERB's own scroll goes to the end: the places on the way there never stop the following.
    private var settlingToEnd = false

    public init() {}

    /// A new measurement: `offset` is how far the content's top is above the view's top, `contentHeight` its height,
    /// `viewport` the view's own height. Returns true when the view should be pinned to the bottom (it grew, or the view
    /// changed height, while following).
    @discardableResult
    public mutating func observe(offset: CGFloat, contentHeight: CGFloat, viewport: CGFloat, at now: Date) -> Bool {
        defer { self.offset = offset; self.height = contentHeight; self.viewport = viewport }
        guard let lastOffset = self.offset, let lastHeight = self.height else { return false }
        let moved = abs(offset - lastOffset) > 0.5
        let grew = abs(contentHeight - lastHeight) > 0.5
        // The chat's own rows took or gave back room (the work row, a docked question's band, the composer growing with
        // a long draft): never the owner's scroll; at the end the end stays in view
        let resized = self.viewport.map { abs(viewport - $0) > 0.5 } ?? false
        let atBottom = offset + viewport >= contentHeight - Self.bottomSlack
        if let until = settlingUntil, now < until {
            // FERB's own scroll: on the way to an item the following ends unless it lands at the bottom; on the way to
            // the end (only ever down) it stays, and what grows or takes room meanwhile is followed; a move up then is
            // the owner's
            if moved {
                if !settlingToEnd || offset < lastOffset { following = atBottom }
                return false
            }
            return (grew || resized) && following && !atBottom
        }
        settlingUntil = nil
        settlingToEnd = false
        if resized { return following && !atBottom }
        if moved && !grew {
            ownerScrolledAt = now
            following = atBottom
            return false
        }
        if grew && !moved { return following && !atBottom }
        // Rows built as the owner scrolls (a lazy transcript) grow it while it moves: following only at the bottom,
        // so a later growth never pulls the owner back down (APP-809)
        if grew && moved { following = atBottom }
        return false
    }

    /// FERB is about to scroll (to the bottom, or to an item): offset changes until it settles aren't the owner's.
    /// `toEnd`: it goes to the end, so the following holds on the way.
    public mutating func scrolledByFERB(at now: Date, settle: TimeInterval = 0.6, toEnd: Bool = false) {
        settlingUntil = now.addingTimeInterval(settle)
        settlingToEnd = toEnd
    }

    /// The owner tapped the jump control or a pill: from here the view follows again.
    public mutating func follow() { following = true }

    /// A transcript shown again where the owner had left it (TranscriptResume): it follows the newest only if it did.
    public mutating func resume(following: Bool) { self.following = following }

    /// The owner opened a folded text (Show more, owner 2026-11-27: "dont move me just expand the text"): the view
    /// stays where he reads and stops following the newest, so the growth below is never followed to the end.
    public mutating func hold() { following = false }

    public func ownerScrolledRecently(at now: Date) -> Bool {
        guard let ownerScrolledAt else { return false }
        return now.timeIntervalSince(ownerScrolledAt) < Self.recentScroll
    }

    /// What an arrival does. `target`: the item's top and bottom in the view's coordinates (0 is the view's top), nil
    /// when it isn't measured yet. A question, an answer or a task's end brings the item's top into view (animated,
    /// except under Reduce Motion or when the notch is just opening for it), unless the owner scrolled within the
    /// last 10 s: then a pill names it. A quiet fill never moves the view: a pill when it is out of sight.
    public func decide(_ request: TranscriptScrollRequest, target: ClosedRange<CGFloat>?, viewport: CGFloat,
                       reduceMotion: Bool, at now: Date) -> TranscriptDecision {
        let topVisible = target.map { $0.lowerBound >= -1 && $0.lowerBound < viewport - 8 } ?? false
        let wholeVisible = target.map { $0.lowerBound >= -1 && $0.upperBound <= viewport + 1 } ?? false
        let pill = TranscriptPill(reason: request.reason, target: request.target, label: request.label, count: 1,
                                  up: (target?.lowerBound ?? 0) < 0)
        switch request.reason {
        case .quietFill:
            return topVisible ? .none : .pill(pill)
        case .collapse:
            return topVisible ? .none : .scroll(target: request.target, animated: !reduceMotion)
        case .asked:
            return topVisible ? .none : .scroll(target: request.target, animated: !reduceMotion && !request.revealing)
        case .sent:
            return .end(animated: !reduceMotion && !request.revealing)
        case .answer, .taskDone, .needsYou:
            if request.revealing { return .scroll(target: request.target, animated: false) }
            if ownerScrolledRecently(at: now) { return topVisible ? .none : .pill(pill) }
            if wholeVisible { return .none }
            return .scroll(target: request.target, animated: !reduceMotion)
        }
    }
}
