import Foundation

/// One thing FERB says in the first-run intro: a line, and an optional smaller line under it. Shown as text (in the
/// notch, or in the bubble beside the orb), never read aloud. A line in the notch may offer the owner's choices and
/// one field to type into (an API key, an address); the intro controller acts on what was picked.
public struct IntroLine: Hashable, Sendable {
    public var text: String
    public var detail: String?
    public var choices: [IntroChoice]
    public var entry: IntroEntry?
    /// An app whose icon shows beside the line (the orb's bubble pointing at an app): its bundle's path.
    public var iconPath: String?
    public var checklist: [IntroChecklistItem] = []
    /// What the checklist's description box says while no item is hovered or active (the permissions' hint when nil).
    public var checklistHint: String?
    /// Set while FERB waits on something (a sign-in, the scan, a pairing, a task): the line shows that it is alive,
    /// with the spinner right after its last word (APP-665, APP-718). Nil: the line only says something. No timer is
    /// shown (APP-907, APP-1156).
    public var since: Date?
    /// Confirmed: a tick after the words (a grant macOS confirmed, a sign-in, a pairing that took, the task done).
    public var done = false
    /// Why something didn't work, in the failure's own colour under the line: the real reason (APP-685).
    public var reason: String?
    /// The choices are long and equal (the two suggestions, candidate profiles): one per row, the full width.
    public var stacked = false
    /// Keys drawn under the line: a control the tour teaches by doing, lit once FERB saw it used.
    public var keys: IntroKeys?

    public init(text: String, detail: String? = nil, choices: [IntroChoice] = [], entry: IntroEntry? = nil,
                iconPath: String? = nil, done: Bool = false, reason: String? = nil, stacked: Bool = false,
                keys: IntroKeys? = nil) {
        self.text = text
        self.detail = detail
        self.choices = choices
        self.entry = entry
        self.iconPath = iconPath
        self.done = done
        self.reason = reason
        self.stacked = stacked
        self.keys = keys
    }

    /// This line, shown as a wait that started at `since` (APP-665).
    public func waiting(since: Date) -> IntroLine {
        var line = self
        line.since = since
        return line
    }

    /// This line with a tick after its words: what it says is confirmed.
    public var confirmed: IntroLine {
        var line = self
        line.done = true
        line.since = nil
        return line
    }

    /// How long a wait has run, as the line shows it ("0:07", "1:02"); nil for the first few seconds, when a spinner
    /// says enough (APP-665).
    public static func elapsed(since: Date, now: Date) -> String? {
        let seconds = Int(now.timeIntervalSince(since))
        guard seconds >= elapsedAfter else { return nil }
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    /// A wait shorter than this shows only its spinner.
    public static let elapsedAfter = 3
}

/// A button under FERB's line: its id is what the intro controller is told, its title what the owner reads.
/// `provider`: a sign-in button, drawn with that provider's logo (kb APP-1140, APP-1141).
public struct IntroChoice: Hashable, Sendable {
    /// How much a choice matters on its line (the design kit's button ranks): at most one primary, the real next step.
    public enum Rank: Hashable, Sendable {
        /// The one obvious next step: solid.
        case primary
        /// Everything else that acts.
        case regular
        /// Back, Cancel, Later, Not now: words until hovered.
        case quiet
        /// Stops something (Stop it now).
        case destructive
    }

    /// What the button itself says it is doing: its own progress and its own result, where the eye already is.
    public enum Phase: Hashable, Sendable {
        case idle
        /// The words say what is happening, with the spinner after them.
        case working(String)
        /// Said with a tick in place of the title.
        case done(String)
    }

    public let id: String
    public let title: String
    public let provider: AccountProvider?
    public var rank: Rank
    /// Opens something outside FERB (System Settings, a browser page): the only choices drawn with ↗.
    public var leaves: Bool
    public var phase: Phase

    public init(_ id: String, _ title: String, provider: AccountProvider? = nil, rank: Rank = .regular,
                leaves: Bool = false, phase: Phase = .idle) {
        self.id = id
        self.title = title
        self.provider = provider
        self.rank = rank
        self.leaves = leaves
        self.phase = phase
    }

    public static func primary(_ id: String, _ title: String, leaves: Bool = false) -> IntroChoice {
        IntroChoice(id, title, rank: .primary, leaves: leaves)
    }

    public static func quiet(_ id: String, _ title: String) -> IntroChoice { IntroChoice(id, title, rank: .quiet) }
}

/// A field under FERB's line. `secure`: typed text is hidden and never kept by the line (an API key).
public struct IntroEntry: Hashable, Sendable {
    public let placeholder: String
    public let secure: Bool
    /// What is wrong with what was typed, said under the field in the failure's colour before FERB tries it. Never
    /// the typed text itself.
    public var problem: String?
    public init(placeholder: String, secure: Bool, problem: String? = nil) {
        self.placeholder = placeholder
        self.secure = secure
        self.problem = problem
    }
}

/// A key the tour shows under a control's line ("⌥ right"), and whether FERB saw it used.
public struct IntroKeys: Hashable, Sendable {
    public var caps: [String]
    /// A short word after the keys ("twice", "hold").
    public var note: String?
    /// FERB saw the owner use the control: the keys light in the owner's blue.
    public var lit: Bool
    /// The owner is holding the talk keys and FERB is listening.
    public var listening: Bool
    public init(_ caps: [String], note: String? = nil, lit: Bool = false, listening: Bool = false) {
        self.caps = caps
        self.note = note
        self.lit = lit
        self.listening = listening
    }
}

/// Where a checklist row stands, as its mark and the colour of its status show it.
public enum IntroRowMark: Hashable, Sendable {
    /// Not done yet: an empty ring.
    case off
    /// FERB is working on it now (asking macOS, opening Settings, checking, restarting, pairing): a spinner.
    case working
    /// Waiting for the owner (the switch, macOS's banner, a step in the browser): an amber dot.
    case asks
    /// Confirmed by the system (APP-510): a green tick. Only this ticks a row.
    case done
    /// It can't be done from here (a switch the Mac's administrator manages): a red cross.
    case failed
}

public struct IntroChecklistItem: Hashable, Sendable, Identifiable {
    public let id: String
    public let title: String
    /// Drawn after the title in quieter type, shortened in the middle first and whole on hover: a browser profile's
    /// signed-in account (HAND-424); "" for none.
    public let secondary: String
    public let detail: String
    public let complete: Bool
    public var actionID: String?
    public var active: Bool
    public var status: String?
    /// The row's mark when it is set; otherwise a complete row is done, an active one working, the rest off.
    public var marked: IntroRowMark?
    /// The group the row is listed under ("Together, no restart"); nil for none.
    public var group: String?
    public init(id: String, title: String, secondary: String = "", detail: String, complete: Bool,
                actionID: String? = nil, active: Bool = false, status: String? = nil, mark: IntroRowMark? = nil,
                group: String? = nil) {
        self.id = id; self.title = title; self.secondary = secondary; self.detail = detail; self.complete = complete
        self.actionID = actionID; self.active = active; self.status = status; self.marked = mark; self.group = group
    }

    /// What the row's mark shows. Only a complete row (confirmed by the system) ticks, whatever was set (APP-510).
    public var mark: IntroRowMark {
        if complete { return .done }
        if let marked, marked != .done { return marked }
        return active ? .working : .off
    }
}
