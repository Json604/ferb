import Foundation

/// FERB.app's first-run intro: its beats, in the spec's order (kb area app). The raw values are what a quit tour
/// keeps (`IntroProgress`), so they never change: the FERB account step came later as 8 and runs right after Meet
/// (APP-1138). Order is `order`, never the raw value.
public enum IntroBeat: Int, CaseIterable, Equatable, Comparable {
    case meet = 0, account = 8, signIn = 1, permissions, browsers, identity, tryIt, control, home

    /// Where the beat comes in the tour.
    public var order: Int { Self.allCases.firstIndex(of: self) ?? 0 }

    public static func < (a: IntroBeat, b: IntroBeat) -> Bool { a.order < b.order }
}

/// Where the running tour is (setup.track): the beats this tour plays, in order, and the one on now. The notch draws
/// them as a short track of dots in its left ear; a tour of one beat draws none.
public struct IntroTrack: Equatable {
    public var plan: [IntroBeat]
    public var at: IntroBeat
    public init(plan: [IntroBeat], at: IntroBeat) {
        self.plan = plan
        self.at = at
    }
    /// A one-beat tour (a sign-out's account step alone) has no shape to show.
    public var shown: Bool { plan.count > 1 }
}

/// What this install still needs, read by the launch decision.
public struct IntroNeeds: Equatable {
    public var setupDone: Bool
    /// The model service FERB thinks with is connected (the tour's Sign in beat).
    public var signedIn: Bool
    /// The owner is signed in to their FERB account (APP-1127); false only when FERB knows they aren't.
    public var account: Bool
    public var missingPermissions: [String]
    public var unpairedBrowsers: Bool
    /// This is the install's first run (set by the launch wiring), not inferred from the other needs.
    public var firstRun: Bool

    public init(setupDone: Bool, signedIn: Bool, missingPermissions: [String], unpairedBrowsers: Bool, firstRun: Bool,
                account: Bool = true) {
        self.setupDone = setupDone
        self.signedIn = signedIn
        self.account = account
        self.missingPermissions = missingPermissions
        self.unpairedBrowsers = unpairedBrowsers
        self.firstRun = firstRun
    }
}

public enum IntroPlan {
    /// The beats this install gets. A finished setup gets none unless replayed (replay is the whole tour). A first run gets
    /// every beat; an upgrade gets only the beats for what is missing, then home.
    /// FERB's own email (identity) is offered whenever browsers are. Signed out of the FERB account: the account step
    /// comes first whatever else is planned, on a finished setup too, as a short step and not the whole tour (APP-1138).
    public static func beats(_ needs: IntroNeeds, replay: Bool) -> [IntroBeat] {
        if replay { return IntroBeat.allCases }
        if needs.firstRun { return IntroBeat.allCases }
        let account: [IntroBeat] = needs.account ? [] : [.account]
        if needs.setupDone { return account }
        var plan: [IntroBeat] = []
        if !needs.signedIn { plan.append(.signIn) }
        if !needs.missingPermissions.isEmpty { plan.append(.permissions) }
        if needs.unpairedBrowsers { plan += [.browsers, .identity] }
        if !plan.isEmpty { plan.append(.home) }
        return account + plan
    }

    /// Plans are in beat order.
    public static func next(after beat: IntroBeat, in plan: [IntroBeat]) -> IntroBeat? {
        plan.first { $0 > beat }
    }
}

/// Where the intro stands across a quit and relaunch.
public struct IntroProgress {
    public static let beatKey = "FERBIntroBeat"
    public static let doneKey = "FERBIntroDone"
    public static let planKey = "FERBIntroPlan"
    public static let tourKey = "FERBIntroTour"
    /// The tour's version. Every install whose last whole tour was an older version plays this one once, as a first
    /// run, keeping its data, sign-in and grants (APP-635). Raise it only on the owner's word that a new tour should
    /// reach existing installs.
    public static let currentTour = 2
    private let defaults: UserDefaults

    public init(defaults: UserDefaults) { self.defaults = defaults }

    public var resumeBeat: IntroBeat? {
        get {
            guard defaults.object(forKey: Self.beatKey) != nil else { return nil }
            return IntroBeat(rawValue: defaults.integer(forKey: Self.beatKey))
        }
        set {
            if let newValue { defaults.set(newValue.rawValue, forKey: Self.beatKey) }
            else { defaults.removeObject(forKey: Self.beatKey) }
        }
    }

    public var done: Bool {
        get { defaults.bool(forKey: Self.doneKey) }
        set { defaults.set(newValue, forKey: Self.doneKey) }
    }

    /// Whether this install has started the whole current tour (a first run, a replay or a resumed whole tour).
    public var tourSeen: Bool {
        get { defaults.integer(forKey: Self.tourKey) >= Self.currentTour }
        set { defaults.set(newValue ? Self.currentTour : 0, forKey: Self.tourKey) }
    }

    /// The beats of the tour running now (written when it starts), so a quit tour resumes with its own plan.
    public var plan: [IntroBeat]? {
        get { (defaults.array(forKey: Self.planKey) as? [Int])?.compactMap(IntroBeat.init(rawValue:)) }
        set {
            if let newValue { defaults.set(newValue.map(\.rawValue), forKey: Self.planKey) }
            else { defaults.removeObject(forKey: Self.planKey) }
        }
    }

    public static let grantKey = "FERBIntroPendingGrant"

    /// The grant the permission beat was waiting on, kept across a quit (macOS's Quit & Reopen): the resumed beat
    /// acknowledges it when macOS now confirms it (APP-687).
    public var pendingGrant: String? {
        get { defaults.string(forKey: Self.grantKey) }
        set {
            if let newValue { defaults.set(newValue, forKey: Self.grantKey) }
            else { defaults.removeObject(forKey: Self.grantKey) }
        }
    }

    /// The beats of a tour a quit interrupted (every beat if its plan wasn't kept); nil when none was.
    public var interrupted: [IntroBeat]? {
        resumeBeat == nil ? nil : (plan ?? IntroBeat.allCases)
    }

    public mutating func clear() {
        defaults.removeObject(forKey: Self.beatKey)
        defaults.removeObject(forKey: Self.doneKey)
        defaults.removeObject(forKey: Self.planKey)
        defaults.removeObject(forKey: Self.grantKey)
    }
}
