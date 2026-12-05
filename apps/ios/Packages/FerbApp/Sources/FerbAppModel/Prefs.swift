import Foundation

/// The app's own settings on this phone (never FERB's data: no chat, no question words), in UserDefaults under the
/// same names as Android's Prefs.kt. Tests pass a suite of their own. There is no Stay connected on iPhone (kb
/// PHN-566): iOS gives an app in the background only a short while.
public final class Prefs: @unchecked Sendable {
    private let d: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        d = defaults
    }

    /// kb PHN-835, PHN-846: "Face ID to open" (the phone's own kind), on unless the owner turns it off. Off is the Mac's
    /// too: set only after the Mac took the phone's signed `phone.lock_off`; the Mac's record wins when it says on.
    public var lockOnOpen: Bool {
        get { d.object(forKey: "app_lock") as? Bool ?? true }
        set { d.set(newValue, forKey: "app_lock") }
    }

    /// kb PHN-847: the owner locked FERB with "Lock FERB now" and hasn't opened it since: it opens only with Face ID
    /// (the phone's own kind) or the passcode, even with `lockOnOpen` off. Set by the button, cleared by the next unlock;
    /// kept across a new process. (Android's lockedByHand.)
    public var lockedByHand: Bool {
        get { d.bool(forKey: "locked_by_hand") }
        set { d.set(newValue, forKey: "locked_by_hand") }
    }

    /// PHN-420 on iOS (kb PHN-810, PHN-811): the pictures of the Mac out of screenshots and FERB hidden while the screen
    /// is recorded or mirrored; on unless the owner turns it off. The app switcher is always covered.
    public var blockScreenshots: Bool {
        get { d.object(forKey: "secure") as? Bool ?? true }
        set { d.set(newValue, forKey: "secure") }
    }

    /// PHN-422: the lock screen never shows the words of FERB's own checks (on by default, a setting).
    public var hideChecksOnLockScreen: Bool {
        get { d.object(forKey: "hide_checks") as? Bool ?? true }
        set { d.set(newValue, forKey: "hide_checks") }
    }

    /// SENSE-420: the owner turned on sharing this phone's city with FERB (and iOS allowed an approximate location).
    /// Off until he does, or allows the location at the first run (kb PHN-638); the city itself is kept in memory only.
    public var shareCity: Bool {
        get { d.bool(forKey: "share_city") }
        set { d.set(newValue, forKey: "share_city") }
    }

    /// When this phone was first seen paired (epoch ms), for "Paired with … since".
    public var pairedSince: Int64 {
        get { (d.object(forKey: "paired_since") as? NSNumber)?.int64Value ?? 0 }
        set { d.set(NSNumber(value: newValue), forKey: "paired_since") }
    }

    /// The first open after pairing has not happened yet (the corpus's justPaired).
    public var justPaired: Bool {
        get { d.bool(forKey: "just_paired") }
        set { d.set(newValue, forKey: "just_paired") }
    }

    /// The previous open (epoch seconds) and its time zone: the corpus's awayHours, lastOpen, firstToday, newPlace.
    public var lastOpen: Int64 {
        get { (d.object(forKey: "last_open") as? NSNumber)?.int64Value ?? 0 }
        set { d.set(NSNumber(value: newValue), forKey: "last_open") }
    }

    public var lastZone: String? {
        get { d.string(forKey: "last_zone") }
        set { d.set(newValue, forKey: "last_zone") }
    }

    /// The first run's asks already answered or passed over (FirstRun.Ask raw values, kb PHN-636): never asked again.
    public var firstRunAsked: Set<String> {
        get { Set(d.stringArray(forKey: "first_run_asked") ?? []) }
        set { d.set(newValue.sorted(), forKey: "first_run_asked") }
    }

    /// The owner was told once, in context, before iOS's notification question.
    public var notificationsExplained: Bool {
        get { d.bool(forKey: "notify_explained") }
        set { d.set(newValue, forKey: "notify_explained") }
    }

    /// Speaking to FERB (kb PHN-604): the kinds of speech recognition (SpeechKind raw values) the owner was told about
    /// before his first use of each: on the phone itself, or Apple's speech service.
    public var voiceTold: Set<String> {
        get { Set(d.stringArray(forKey: "voice_told") ?? []) }
        set { d.set(Array(newValue).sorted(), forKey: "voice_told") }
    }

    /// Answers, results and questions already announced (entry or question ids only: never their words).
    public var announced: Set<String> {
        get { Set(d.stringArray(forKey: "announced") ?? []) }
        set { d.set(Array(newValue).sorted(), forKey: "announced") }
    }

    /// The questions the Mac said aren't waiting any more while the chat still held them open (kb PHN-108,
    /// [NotWaiting]): each id with its chat entry's state when it was closed, oldest first.
    public var notWaiting: [NotWaiting.Closed] {
        get {
            (d.stringArray(forKey: "not_waiting") ?? []).map { s in
                let parts = s.split(separator: "\u{1f}", maxSplits: 1, omittingEmptySubsequences: false)
                return NotWaiting.Closed(id: String(parts[0]), state: parts.count > 1 ? String(parts[1]) : "")
            }
        }
        set { if newValue != notWaiting { d.set(newValue.map { "\($0.id)\u{1f}\($0.state)" }, forKey: "not_waiting") } }
    }

    /// Finished tasks the owner has had the app open since (entry ids only): the home screen's "while you were away".
    public var seen: Set<String> {
        get { Set(d.stringArray(forKey: "seen") ?? []) }
        set { d.set(Array(newValue).sorted(), forKey: "seen") }
    }

    /// This install's device id for FERB's account (kb PHN-827): random, made at the first start, not secret (the site
    /// records it with the sign-in). Its absence marks a new install. Forget this Mac and signing out keep it.
    public var accountDeviceId: String? {
        get { d.string(forKey: "account_device_id") }
        set { d.set(newValue, forKey: "account_device_id") }
    }

    /// The FERB account id this phone's pairing is bound to (kb PHN-828): set by a pairing made signed in, or by
    /// binding a pairing made before sign-in existed (`phone.bind_account`); nil for such a legacy pairing until then.
    /// An opaque id, not secret. Goes with the pairing.
    public var pairedAccount: String? {
        get { d.string(forKey: "paired_account") }
        set { d.set(newValue, forKey: "paired_account") }
    }

    /// Forget this Mac: what belonged to that pairing goes; the phone's own switches stay.
    /// Insomnia mode's ends already said (their ids only, APP-980): each is said once, in the app or as a quiet
    /// notification, whichever sees it first. True for the first claim of `id`.
    public func claimInsomniaEnd(_ id: String) -> Bool {
        var said = Set(d.stringArray(forKey: "insomnia_said") ?? [])
        if said.contains(id) { return false }
        // an end is kept by the Mac 10 minutes: a short list is enough
        if said.count >= 32 { said = [] }
        said.insert(id)
        d.set(Array(said).sorted(), forKey: "insomnia_said")
        return true
    }

    public func forgetPairing() {
        // the lock switch's "off" lives with the pairing on the Mac (PHN-846): a new pairing starts with it on
        for k in ["paired_since", "just_paired", "announced", "seen", "insomnia_said", "paired_account", "app_lock"] {
            d.removeObject(forKey: k)
        }
    }
}
