import FerbCore
import FerbDesign
import FerbMobile
import Foundation
import Observation
import UserNotifications

/// What fills the screen: one at a time, nothing private before `main` (PHN-835). `signIn`: after the lock, before
/// anything else, while no FERB account is signed in on this phone (kb PHN-827).
public enum Gate: Sendable { case starting, failed, noScreenLock, locked, signIn, pair, codes, removed, main }

/// Why the pairing screen shows again (or nil on a first run).
public enum PairReason: Sendable { case wiped, removed, keys, unknown }

/// Why the Mac's side needs the owner's fingerprint again while the app is open (kb PHN-649's card).
public enum MacNeed: Sendable { case lapsed, cancelled, old }

/// Update fingerprint on the phone (PHN-849; owner 2026-11-28; Android's FingerprintCard): the card while this paired
/// phone's Face ID / Touch ID key is one the Mac can't use and the Mac can take a new one, or an update started here is
/// under way. `changed`: the card with its scan button, and why the last try didn't work; `waiting`: the link is
/// reaching the Mac (no code yet) or the Mac asks the owner with these six digits. Never the pairing screens.
public enum FingerprintStep: Equatable, Sendable {
    case changed(problem: Note?)
    case waiting(code: String?)
}

/// What pressing the microphone needs from the screen: nothing more, or iOS's microphone and speech questions.
public enum VoicePress: Sendable { case done, askMicrophone }

/// What slides up over the page. Only ids are kept (nothing saved holds question words, and never a private value).
public enum AppSheet: Equatable, Sendable {
    case relay, profile, forget, typeCode, scan, ownRelay, notifications, help, stopAll, settings
    /// Update fingerprint's scanner and its typed code (PHN-849): over the chat, never the pairing pages.
    case fingerprintScan, fingerprintTypeCode
    /// The connection control's sheet (kb PHN-752): which Mac, how the link stands, its path, Try again.
    case connection
    case days(key: String)
    case live(taskId: String)
    /// A running task's short view (kb PHN-725; FERB.app's TaskShortView): its picture, title, line, Watch live, Stop.
    case task(taskId: String, worker: String?)
    /// Every running task, each opening its short view: the work row's picture when more than one runs (APP-1229).
    case running
    /// The sites a task contacted (FERB.app's "Sites visited"), by the chat row that has them.
    case sites(row: String)
    /// "How it went" (re.phone.request, e3 §9b): each site FERB used for this request, what it took there, the one chosen.
    case trail(taskId: String)
    /// A memory FERB used, as the redesign's "What FERB keeps" sheet: Save his changed words, or Forget this, which asks
    /// first with what goes (re.phone.memory "Changing it", "Forget asks first"; e3 §9f).
    case memory(UsedShown)
    /// The words before the owner's first use of speaking to FERB, for this phone's kind of recognition (PHN-604).
    case voice(SpeechKind)
    /// The Mac asks for this phone's exact location once, for a task (GATE-613); the owner says yes or no here.
    case location(requestId: String)
    /// The words before iOS's own question, when the owner turns on sharing the city (SENSE-420).
    case city
    /// What reaches the phone while FERB is closed (iOS has no Stay connected, kb PHN-566): plain words.
    case background
    /// Insomnia mode's warning before the phone turns it on (APP-980): the two ways, the one Yes, Keep it working.
    case insomnia
    /// Show me (APP-983): the Mac's camera while this shows, out of screenshots and captures.
    case camera
    /// FERB's account on this phone (kb PHN-827): who is signed in, Sign out, Delete account.
    case account
    /// Sign out's confirmation (kb PHN-829: the Mac is forgotten with it).
    case signOut
    /// Delete account's confirmation.
    case deleteAccount
    /// The review of what FERB learned (MEM-485: the day's note's Review; the Mac's Memory page → To check).
    case review
    /// Terminal (HAND-730, PHN-857): the Mac's terminal sessions and one session's terminal, full screen.
    case terminal
    /// The question before something hard to undo he pressed (kb APP-1168): the act it asks about.
    case confirming(Ask)
    /// Notifications were refused for FERB: what that means, and Open Settings (phonemore.sheet.notifications
    /// "Notifications are off").
    case cantNotify
}

/// What the owner pressed that is hard to undo and asks first (kb APP-1168; the owner, 2026-12-03): the shared question
/// (FerbAppUI Confirm) names it and does it on his Yes. The terminal's Close, Stop everything, Forget this Mac, Sign out
/// and Delete account have sheets of their own in the same look. The same as Android's.
public enum Ask: Equatable, Sendable {
    /// A message that wasn't sent (the outbox's Remove or Cancel): its words go.
    case removeUnsent(id: String)
    /// A message with files that didn't go (Remove): its words and the copies of its files here go.
    case removeSending(id: String)
    /// End the temporary chat while it holds messages: they aren't kept.
    case endTemporary
    /// End Keep my Mac working while a task runs: the Mac may sleep and the task stop.
    case endInsomnia
}

/// A short line for the owner: a catalog key (Android's string name) and its arguments (the Mac's own words, when
/// the key is `err_mac_said`). Lines that say "your fingerprint" on Android name this phone's own kind
/// ([L.bio]).
public struct Note: Equatable, Sendable {
    public let key: String
    public let args: [String]
    /// The one thing the toast offers to do about it (APP-1165): its button; nil for none. By default the key's own
    /// (`fixes`), so every place that says it offers it.
    public let action: NoteAction?

    public init(_ key: String, _ args: String..., action: NoteAction? = nil) {
        self.key = key
        self.args = args
        self.action = action ?? Self.fixes[key]
    }

    /// Its toast goes by itself after `AlertToast.seconds` only when it has no button (APP-1165; Android's `lapses`).
    /// One with a button stays until he presses it, closes it, or what it is about ends while it shows
    /// (`NoteAction.resolved`).
    public var lapses: Bool { action == nil }

    /// The same words with a call's own Try again where trying again can help: the library's own failure
    /// (`err_failed`) with no fix of its own; never after the Mac's refusal or for a newer FERB (Android's `failed`).
    public func orAgain(_ again: NoteAction.Again) -> Note {
        action == nil && key == "err_failed" ? Note(key, args, action: .again(again)) : self
    }

    private init(_ key: String, _ args: [String], action: NoteAction?) {
        self.key = key
        self.args = args
        self.action = action
    }

    /// What each note offers (APP-1165, the one table both phones keep): the link dials now, the Mac's unlock, pairing
    /// again, the scanner for Update fingerprint, the own relay, Let FERB work again after Stop everything, this app's
    /// page in Settings.
    static let fixes: [String: NoteAction] = [
        "err_offline": .redial,
        "err_needs_unlock": .unlock,
        "needs_pairing_again": .pairAgain,
        "needs_fingerprint_update": .scan,
        "err_needs_better_path": .ownRelay,
        "stop_all_stopped": .liftStop,
        "voice_denied": .appSettings,
        "city_denied": .appSettings,
        "notify_denied": .notificationSettings,
    ]

    /// The words as the screen shows them.
    public var text: String {
        args.isEmpty ? L.bio(key) : String(format: L.s(key), locale: Locale.current, arguments: args)
    }

    /// The toast's mark for this note (the redesign's phonechat.toasts): a green tick when something is done, a red dot
    /// for a problem, none for plain information. By the note's key, the same list as Android's `NoteKind`.
    public var kind: Kind {
        if Self.done.contains(key) { return .done }
        if Self.problems.contains(key) { return .problem }
        return .plain
    }

    public enum Kind: Sendable { case plain, done, problem }

    static let done: Set<String> = [
        "fingerprint_done", "keys_registered", "profile_lock_off_note", "stop_all_done", "stop_all_stopped", "stopped",
    ]
    static let problems: Set<String> = [
        "account_delete_failed", "err_app_older", "err_failed", "err_mac_older", "err_mac_said", "err_offline", "err_other", "err_try_again",
        "files_folder_unreadable", "files_unreadable", "forget_mac_kept", "fingerprint_none", "pair_already", "pair_busy",
        "pair_denied", "pair_expired", "pair_limit", "pair_needs_internet", "pair_unreachable", "pair_wrong_code",
        "send_files_gone", "set_days_invalid", "signin_account_conflict", "signin_failed", "signin_no_email",
        "signin_not_answering", "signin_slow_down", "signin_unreachable", "signout_unreachable", "terminal_input_lost",
        "voice_unavailable",
    ]
}

/// What a toast offers to do about what it says (APP-1165; Android's the same): its one button, which the model runs
/// (`AppModel.act`), except this phone's Settings pages, which the screen opens.
public enum NoteAction: Equatable, Sendable {
    /// The link dials the Mac now (the connection sheet's Try again, kb PHN-752).
    case redial
    /// The Mac's unlock with this phone's own prompt (the Mac card's Unlock, kb PHN-649).
    case unlock
    /// Forget this Mac (its sheet asks first), then the pairing page.
    case pairAgain
    /// Update fingerprint: the scanner for the code the Mac shows (PHN-849).
    case scan
    /// What FERB's own relay is and where it is set (the own-relay sheet).
    case ownRelay
    /// Let FERB work again: the stop lifted (`stop.lift`), signed with this phone's Face ID / Touch ID, on his press
    /// only (PHN-112), as the Mac tab's stopped row.
    case liftStop
    /// This app's page in the phone's Settings.
    case appSettings
    /// This app's notification settings.
    case notificationSettings
    /// The same call once more.
    case again(Again)

    /// A call a toast's Try again makes once more.
    public enum Again: Equatable, Sendable {
        /// The temporary chat on (true) or off.
        case temporary(Bool)
        /// FERB's settings read from the Mac again (their sheet).
        case settings
    }

    /// The button's words (the catalog's).
    public var labelKey: String {
        switch self {
        case .redial, .again: "try_again"
        case .unlock: "mac_needs_unlock"
        case .pairAgain: "pair_again"
        case .scan: "scan_title"
        case .ownRelay: "mac_own_relay_title"
        case .liftStop: "mac_lift_stop"
        case .appSettings, .notificationSettings: "cant_notify_open_settings"
        }
    }

    /// What the fix is for has ended, by what the phone knows now (APP-1165; Android's the same): the Mac reached again,
    /// its unlock window open, the fingerprint updated, a way to the Mac other than the shared relay, the stop lifted
    /// (here or on the Mac). The toast goes
    /// when this turns true while it shows; one already true when it came is never an ending (the app's word may be
    /// older than the call's). The other fixes end only by his press or ×.
    public func resolved(_ ui: UiState) -> Bool {
        switch self {
        case .redial: ui.link?.phase == .online
        case .unlock: ui.status?.locked == false
        case .scan: ui.keys?.updateFingerprint == false
        case .ownRelay: ui.link.map { $0.phase == .online && $0.path != .publicRelay } ?? false
        case .liftStop: ui.status?.stopped == false
        case .pairAgain, .appSettings, .notificationSettings, .again: false
        }
    }
}

/// This phone's own switches, as the profile sheet shows them (no Stay connected on iPhone, kb PHN-566).
public struct PhoneSettings: Equatable, Sendable {
    public var blockScreenshots: Bool
    public var hideChecks: Bool
    /// Epoch ms (0: not paired yet).
    public var pairedSince: Int64
    public var shareCity: Bool
    /// "Face ID to open" (kb PHN-835).
    public var lockOn: Bool

    public init(blockScreenshots: Bool, hideChecks: Bool, pairedSince: Int64, shareCity: Bool, lockOn: Bool = true) {
        self.blockScreenshots = blockScreenshots
        self.hideChecks = hideChecks
        self.pairedSince = pairedSince
        self.shareCity = shareCity
        self.lockOn = lockOn
    }
}

/// The prompts only the screen can show: the system's Face ID / Touch ID / passcode prompt, with a key or without
/// one. [PhonePrompts] is the real one over FerbCore.
@MainActor
public protocol Prompts: AnyObject {
    /// A signer that shows the prompt for `kind` inside each signature (nil: no prompt can be shown now).
    func signer(_ kind: KeyKind, why: Why) -> Signer?
    /// The prompt alone (the app opens while the Mac can't be reached): true when the owner passed it.
    func local() async -> Bool
}

/// The real prompts: FerbCore's KeySigner (the key's own prompt) and Prompt.evaluate (no key).
@MainActor
public final class PhonePrompts: Prompts {
    private let phone: FerbPhone
    public init(_ phone: FerbPhone) { self.phone = phone }
    public func signer(_ kind: KeyKind, why: Why) -> Signer? { phone.signer(kind, reason: why.reason) }
    public func local() async -> Bool { await Prompt.evaluate(reason: Why.open.reason) }
}

/// One exact fix for the Mac's request (GATE-613; the shell's CoreLocation side).
@MainActor
public protocol Locator: AnyObject {
    /// iOS allows this app a location now (approximate or precise).
    func allowed() -> Bool
    /// One fresh fix, bounded by `timeout` seconds; nil when none came.
    func exact(timeout: Double) async -> LocationFix?
}

/// The Files tab: the places' counts, the folder open, the Mac's recent files and a search.
public struct FilesUi: Equatable, Sendable {
    public var folder: Folder? = nil
    public var loading: String? = nil
    public var problem: Note? = nil
    public var counts: [String: Int64] = [:]
    /// The Mac's recent files for this phone, or nil before (or when they couldn't be read: `recentNote`).
    public var recent: RecentFiles? = nil
    public var recentNote: Note? = nil
    public var search: SearchUi? = nil
    public init() {}
}

/// A search of names on the Mac: what was asked, where, and what came back (or why nothing did).
public struct SearchUi: Equatable, Sendable {
    public let query: String
    public let path: String?
    public var loading = true
    public var found: FoundFiles? = nil
    public var problem: Note? = nil

    public init(query: String, path: String?, loading: Bool = true, found: FoundFiles? = nil, problem: Note? = nil) {
        self.query = query
        self.path = path
        self.loading = loading
        self.found = found
        self.problem = problem
    }
}

/// What the screens draw (Android's UiState, field for field).
public struct UiState: Equatable {
    public var gate: Gate = .starting
    public var failure: String? = nil
    public var pairReason: PairReason? = nil
    public var pairing = false
    /// The pairing under way started from the scanner's code: the scanner stays with "Got it. Reaching your Mac" until
    /// the codes page (the redesign's phone.scan, state Code read).
    public var scanned = false
    public var pairError: Note? = nil
    /// The pairing gate shows "FERB runs on your Mac" first (kb PHN-829): signed in, no Mac paired yet, until "I've
    /// installed it — pair now" (a re-pairing goes straight to the pairing page).
    public var macFirst = false
    /// The link's code of the last pairing error (the account's refusals offer another account).
    public var pairErrorCode: String? = nil
    /// Delete account's failure line, on its sheet.
    public var accountProblem: Note? = nil
    public var link: LinkStatus? = nil
    public var keys: KeyHealth? = nil
    public var conversation: String? = nil
    /// The work row above the message box (kb PHN-725): what runs, from the chat's live state; nil when nothing does.
    public var running: RunningUi? = nil
    /// The chat's "today" (days since 1970; ChatModel.chatDay, kb PHN-697), held: it moves only when the app opens or
    /// unlocks, comes back to the front, or the Chat tab is chosen, so a day changing never moves the page under him.
    /// 0: not set (screens then ask ChatModel.chatDay themselves).
    public var chatDay: Int = 0
    /// What the chat holds (the Tasks tab falls back to it when the Mac's own list can't be read).
    public var chatWork: Work = .empty
    public var work: Work = .empty
    /// What finished or failed since the app was last open (the home screen's list and the corpus's counts).
    public var away: [WorkItem] = []
    public var questions: [Question] = []
    public var older: OlderState = .unknown
    public var needsMacUnlock = false
    /// Why the Mac's side needs the fingerprint again: the card with its one button (PHN-649); nil: nothing to do.
    public var macNeed: MacNeed? = nil
    /// The Mac doesn't know this phone's keys any more (`unlock_invalid`): it needs pairing again (PHN-649).
    public var macForgotPhone = false
    /// The Mac's own words when it removed this phone over its account (`account_mismatch` while binding, PHN-828):
    /// the removed page says them.
    public var removedWords: String? = nil
    /// The Mac's side while the app is already open (PHN-641): its unlock under way, or slow to answer.
    public var macLine: MacLine? = nil
    /// The Mac has really not been reachable (kb PHN-753): stopped for good, or not online for `UnlockTiming.linkLost`
    /// while the app is open and unlocked. Until then a link that isn't online is connecting, never an error.
    public var linkLost = false
    public var busy: Set<String> = []
    /// The lock page's Unlock (the redesign's phone.unlock): the system's prompt was closed, so a calm line says FERB
    /// is still locked; and the moment it opened ("Unlocked" with its tick, before the chat rises in).
    public var unlockCancelled = false
    public var unlockDone = false
    public var note: Note? = nil
    /// What a sheet's own action ended with, said in the sheet where it happened instead of a toast (the redesign's
    /// phonemore.sheet.*, APP-1192), by place: "lock", "keys", "city" (This phone), "settings" (its read), "saved:<key>"
    /// (a switch), "days:<key>" (a wrong number), "stop-all", "forget", "location", "pair", "insomnia". Cleared when the
    /// sheet changes.
    public var said: [String: Note] = [:]
    /// What FERB has waiting, as the Mac last said it (PHN-125): its questions' needs, Stop everything.
    public var status: PhoneStatus? = nil
    /// The Mac's own name and this phone's pairing date (kept by the library).
    public var mac: MacInfo? = nil
    /// The Mac's task list (`tasks.list`), or nil when it couldn't be read (the chat's list is used then).
    public var macTasks: [TaskRow]? = nil
    /// FERB's newest alert above the message box (kb APP-1105, PHN-791; FERB.app's alert line): the Mac getting hot,
    /// insomnia's end, a database set aside… never in the chat; nil when none waits. `alertCount`: how many wait.
    public var alert: StatusAlert? = nil
    public var alertCount: Int = 0
    /// Every alert waiting, oldest first (the toast's stack, kb APP-1109); `alertsOpen`: the stack is open.
    public var alerts: [StatusAlert] = []
    public var alertsOpen = false
    public var files = FilesUi()
    /// FERB's settings as read from the Mac, or nil before (or when they couldn't be read).
    public var settings: [MacSettingRow]? = nil
    /// A Face ID / Touch ID key made after pairing that the Mac doesn't know yet (PHN-133).
    public var newKeys = false
    /// Update fingerprint's card (PHN-849), or nil when the Mac can use this phone's Face ID / Touch ID key.
    public var fingerprint: FingerprintStep? = nil
    /// A fix's button at work, or done a moment (APP-1165), by where it shows (an answer's row, the insomnia card).
    public var fixing: [String: FixPress] = [:]
    public init() {}
}

/// Which button of a fix was pressed, and whether it is done (it says so a moment) or still at work.
public struct FixPress: Equatable, Sendable {
    public let index: Int
    public let done: Bool
    public init(index: Int, done: Bool) {
        self.index = index
        self.done = done
    }
}

/// What the screen keeps across a relaunch by the system (the shell stores it in scene storage): the tab, whether the
/// chat tab shows the home screen, the draft, and the questions already shown. Never a question's words or a private
/// value.
public struct SavedState: Codable, Equatable, Sendable {
    public var tab: String = "chat"
    public var home: Bool = true
    public var draft: String = ""
    public var presented: [String] = []
    public init() {}
}

/// The calm line about the Mac's side once the app is open (PHN-641); never a control.
public enum MacLine: Sendable { case opening, slow }

/// How long the unlock waits on the Mac (PHN-649; Android's STATEMENT_AGE_MS, MAC_SLOW_MS, RECHECK_MS, RECHECKS).
public struct UnlockTiming: Sendable {
    /// The opening prompt's statement is handed to the Mac at most this long after it was signed (the Mac's own
    /// bound is 120 s; the phone stops a little sooner so a send in flight still fits).
    public var statementAge: Double = 115
    /// A statement refused because the connection hasn't proved the device key yet is sent again after this.
    public var statementRetry: Double = 1
    public var statementTries = 6
    /// No answer from the Mac's unlock in this long: the line says the Mac is slow (the app is open already).
    public var macSlow: Double = 6
    /// A `locked` refusal is read again `rechecks` times, this far apart, before anything is asked.
    public var recheck: Double = 1.5
    public var rechecks = 2
    /// How long the link may be not online, with the app open and unlocked, before the app says it can't reach the Mac
    /// (kb PHN-753): 10 s, the owner's (kb PHN-757); the connect itself takes about a second after the link fix.
    public var linkLost: Double = 10
    public init(statementAge: Double = 115, statementRetry: Double = 1, statementTries: Int = 6, macSlow: Double = 6,
                recheck: Double = 1.5, rechecks: Int = 2, linkLost: Double = 10) {
        self.statementAge = statementAge
        self.statementRetry = statementRetry
        self.statementTries = statementTries
        self.macSlow = macSlow
        self.recheck = recheck
        self.rechecks = rechecks
        self.linkLost = linkLost
    }
}

/// The app's state over [PhoneApi]: the gate, the chat, tasks and questions, files, Watch live and FERB's settings,
/// and every action (Android's FerbViewModel, feature for feature). The shell makes one per scene and tells it the
/// scene's phase through [Session.foreground]; a relaunch reads it from the phone's store and [saved].
@MainActor
@Observable
public final class AppModel {
    @ObservationIgnored private let timing: UnlockTiming
    /// The phone's steady clock in seconds (the unlock statement's age, PHN-649).
    @ObservationIgnored private let steady: () -> Double
    public static let tasksPage = 30
    /// How many recent files the Files tab asks for.
    public static let recentFilesCount = 20
    /// The exact fix's bound: the Mac waits 60 s for the answer; the owner's yes and the fix share that.
    public static let exactWait: Double = 20
    /// The lab's three places (PhoneFilesPage), as the Mac's paths.
    public static let places = ["~/Desktop", "~/Documents", "~/Downloads"]
    /// The Mac no longer knows this phone: pair again.
    public static let removedCodes: Set<String> = ["device_revoked", "not_paired", "unknown_phone"]

    /// Everything but the chat's rows. Set only when something in it changed: every view that reads it runs again on a
    /// set, so an apply that changes nothing here (a streamed word) runs none of them (kb PHN-714).
    public internal(set) var ui: UiState {
        get {
            access(keyPath: \.ui)
            return uiValue
        }
        set {
            guard newValue != uiValue else { return }
            let dayMoved = newValue.chatDay != uiValue.chatDay
            withMutation(keyPath: \.ui) { uiValue = newValue }
            if dayMoved { rebuildPlaces() }
            syncLiveActivity()
        }
    }
    @ObservationIgnored private var uiValue = UiState()
    /// FERB on the lock screen and in the Dynamic Island while it works or asks (APP-1192, PH-G9); off in tests.
    @ObservationIgnored private lazy var liveActivity: LiveActivityKeeper = {
        let k = LiveActivityKeeper()
        FerbActivityActions.stop = { [weak self] id in _ = await self?.stop(id).value }
        FerbActivityActions.answer = { [weak self] id, label in
            guard let self, let q = self.ui.questions.first(where: { $0.approvalId == id }),
                  let c = q.choices.first(where: { $0.label == label }) else { return }
            _ = await self.answer(id, c.input).value
        }
        return k
    }()

    private func syncLiveActivity() {
        guard LiveActivityKeeper.enabled else { return }
        liveActivity.sync(LiveActivityShown.state(running: uiValue.running, questions: uiValue.questions,
                                                  hideChecks: prefs.hideChecksOnLockScreen, busy: uiValue.busy, bio: L.bioWord(),
                                                  previews: lockPreviews))
    }
    /// The phone shows notification previews always (PHN-422): until read, it doesn't (the private card).
    @ObservationIgnored private var lockPreviews = false
    /// Reads the phone's Show Previews setting, as it may have changed while FERB was away; the card follows it.
    public func readLockPreviews() async {
        let shows = await UNUserNotificationCenter.current().notificationSettings().showPreviewsSetting == .always
        guard shows != lockPreviews else { return }
        lockPreviews = shows
        syncLiveActivity()
    }
    /// The chat's rows as the library lays them out (ChatModel.rows), and each entry's calendar day (epoch days, the
    /// phone's zone: the day dividers, kb PHN-627): apart from [ui], so a streamed word changes only these.
    public private(set) var rows: [ChatRow] = []
    public private(set) var days: [String: Int] = [:]
    /// Each row's reply by its key (kb APP-1146, ChatModel.replies): the quote its bubble offers, the one his message shows.
    public private(set) var replies: [String: RowReply] = [:]
    /// The chat's requests that became tasks, by their turn's entry (the redesign's one slip per request, kb APP-1161):
    /// the chat gathers each one's rows into its slip (Requests.group).
    public private(set) var requests: [String: Request] = [:]
    /// Today's chat and the earlier days as the chat draws them (ChatModel.withDays and split over the rows and the
    /// messages with files, kb PHN-696), made off the main actor for a long chat (kb PHN-714).
    public private(set) var places = ChatModel.Places(today: [], earlier: [])
    /// Something was said on the chat's day (ChatModel.said): the home page's rule, kept as one value.
    public private(set) var saidToday = false
    @ObservationIgnored private var placesGeneration = 0
    /// Above this many rows the chat's places are made off the main actor (Android FerbViewModel.OFF_MAIN_ENTRIES).
    public static let offMainEntries = 100
    #if DEBUG
    /// Long chats whose rows were made on the main thread (tests: must stay 0).
    nonisolated(unsafe) static var longChatsMadeOnMain = 0
    #endif
    /// The temporary chat while it is on (the owner, 2026-11-23): its rows as the chat draws them, read from the Mac and
    /// held in memory only (never in saved state, the store or the outbox); nil while it is off. The chat tab shows it
    /// in place of the chat until the dashed bubble ends it, here or on another device.
    public private(set) var temporary: TemporaryShown?
    /// The work row while the temporary chat shows (kb PHN-725): only its tasks (`ui.running` has only the chat's).
    public private(set) var temporaryRunning: RunningUi?
    /// Reads of the temporary chat: only the newest one's answer is shown, and none lands while a toggle or a send is
    /// on its way (that call's own answer is the chat after it; a read asked meanwhile runs after it).
    @ObservationIgnored private var temporaryReads = 0
    @ObservationIgnored private var temporaryCalling = false
    @ObservationIgnored private var temporaryReadAfter = false
    /// The chosen tab and whether the chat tab shows the home screen.
    public private(set) var tab: PhoneTab
    /// The chat tab shows the earlier days (kb PHN-696): "Earlier messages" opened them; Today and a send come back.
    public private(set) var earlier = false

    /// The chat tab shows today's home page (kb PHN-696): today, with nothing said on it yet (his send, FERB's post, a
    /// message with files on its way). Typing, speaking or picking a file never changes it; something said today does.
    public var home: Bool {
        !earlier && temporary == nil && outgoing.messages.isEmpty && !saidToday
    }
    /// Counts the Chat tab's taps while on Chat: each one takes the chat to its end (kb PHN-662).
    public private(set) var chatToEnd = 0
    public private(set) var draft: String
    public private(set) var settings: PhoneSettings
    public private(set) var sheet: AppSheet?
    /// Questions shown once already: kept in saved state only (questions are boxes in the chat since kb PHN-770).
    private var presented: Set<String>

    public let transfers: Transfers
    /// The message box's files and the messages that carry files (kb PHN-690, PHN-691); kept on the phone, off main.
    public let outgoing: Outgoing
    public let live: LiveWatch
    /// The owner's review of what an import brought in (kb MEM-460): the list on its question's card.
    public let review = ImportReview()
    /// Show me (APP-983): the Mac's camera, pulled only while its view shows.
    public let camera: CameraWatch
    /// Terminal sessions (HAND-730, PHN-857) over the library's terminal calls (TerminalLibrary.swift); nil only for a
    /// model made without them (the Mac tab has no Terminal row then).
    public let terminal: TerminalModel?
    /// The work row's round live pictures (kb PHN-725), only while it shows, unlocked, in front and not on the shared relay.
    public let thumbnails: Thumbnails
    @ObservationIgnored private var workRowIds: [String] = []

    @ObservationIgnored let api: PhoneApi
    /// FERB's account on this phone (kb PHN-827): signed out shows the sign-in page, whatever else holds.
    public let account: AccountModel
    /// "I've installed it — pair now" was chosen (the phone-first page gives way to the pairing page).
    @ObservationIgnored private var pairChosen = false
    /// Update fingerprint (PHN-849): one started here hasn't ended (its card follows the link's `fingerprintUpdate`), and
    /// why the last one didn't start or take.
    @ObservationIgnored private var fingerprintUpdating = false
    @ObservationIgnored private var fingerprintNote: Note?
    /// What the link said of the previous update when this one started: until it says something else, it is not this
    /// update's word (the app's copy of the link's status can lag the call by a moment).
    @ObservationIgnored private var fingerprintBefore: FingerprintUpdate??
    /// Binding a legacy pairing was tried since the last unlock (at most once per unlock, kb PHN-828).
    @ObservationIgnored private var bindTried = false
    @ObservationIgnored let session: Session
    @ObservationIgnored private let prefs: Prefs
    @ObservationIgnored private let local: LocalFiles
    @ObservationIgnored private let screenLock: () -> Bool
    @ObservationIgnored private let corpus: Corpus?
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let locator: Locator?
    @ObservationIgnored private let coarse: () -> Coarse?
    @ObservationIgnored private let locationAnswered: () -> Void
    @ObservationIgnored private let voice: VoiceInput?
    @ObservationIgnored private let micAllowed: () -> Bool
    @ObservationIgnored private var dictation: Dictation?
    @ObservationIgnored private var spokenOnto = ""
    /// FERB is listening: from the tap on the microphone until the last words are in the box (PHN-899).
    public private(set) var listening = false
    /// What the microphone shows (kb PHN-643): getting ready, listening, finishing, or nothing.
    public private(set) var mic: MicState = .idle
    /// How loud the phone hears him while it listens, 0...1.
    public private(set) var micLevel: Float = 0
    /// The last second of what the microphone hears while it listens (Silk's frames and travel); silent otherwise.
    public private(set) var heardVoice: VoiceSignal = .silent
    @ObservationIgnored private var partials = 0
    /// The cross or the minute ended it (not leaving the app, the lock or typing).
    @ObservationIgnored private var stopped = false
    /// The minute ended it (kb PHN-899).
    @ObservationIgnored private var limited = false
    /// The longest one dictation listens (`Dictation.limit`; a test makes it short).
    @ObservationIgnored public var listenLimit: TimeInterval = Dictation.limit
    @ObservationIgnored private var voiceStarted = Date.distantPast
    @ObservationIgnored private let box = PromptBox()
    @ObservationIgnored let unlocker: Unlocker
    @ObservationIgnored private var follows: [AnyObject] = []
    /// The count towards "can't reach the Mac" (kb PHN-753).
    @ObservationIgnored private var lostTask: Task<Void, Never>?
    @ObservationIgnored private var changesTask: Task<Void, Never>?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var refreshing = false
    @ObservationIgnored private var dirty = false
    @ObservationIgnored private var tasksLoading = false
    /// Alerts put away on this phone this session: hidden at once, before the Mac's next status drops them (PHN-791).
    @ObservationIgnored private var dismissedAlerts = Set<String>()
    /// The toast's wait before it leaves by itself (kb APP-1109): `AlertToast.seconds`; a test gives its own.
    @ObservationIgnored public var alertDelay: @Sendable (Double) async -> Void = { s in try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
    /// His finger is on the toast: it doesn't leave while held.
    public private(set) var alertHeld = false
    @ObservationIgnored private var alertLapse: Task<Void, Never>?
    @ObservationIgnored private var lastView: TranscriptView?

    /// When this model started, and whether the chat's first entries were logged (`ferb-app`, kb PHN-629).
    @ObservationIgnored private let born = Date()
    @ObservationIgnored private var storedShown = false

    /// Today in the phone's own zone (epoch days): "said today" (kb PHN-626).
    /// The chat's day rule, asked now (kb PHN-697): only ChatModel.chatDay says what "today" is.
    private func today() -> Int { ChatModel.chatDay(now(), Calendar.current) }

    /// The chat's held day catches up with the clock: only at a natural moment (kb PHN-697).
    private func turnTheDay() {
        let d = today()
        if ui.chatDay != d { ui.chatDay = d }
    }
    @ObservationIgnored private var pending: String?
    @ObservationIgnored private var pendingLocation: String?
    @ObservationIgnored private var pendingCamera = false
    /// Key places' files the owner opened in another app: they go when he is back in FERB (PHN-11).
    @ObservationIgnored private var openedKeyFiles: Set<String> = []
    /// The open before this one (the corpus's awayHours, lastOpen, firstToday, newPlace).
    @ObservationIgnored private var previousOpen: Double?
    @ObservationIgnored private var previousZone: String?

    /// The scene is active (no app switcher, system alert or Face ID sheet over it): the prompt by itself is shown only
    /// then (PHN-615). Set by the shell from the scene's phase.
    private var windowReady = false

    /// The shell: the scene became active (true) or inactive or background (false).
    public func setWindowReady(_ ready: Bool) {
        windowReady = ready
    }

    /// The prompts the screen shows (set by the shell once its window exists).
    public var prompts: Prompts? {
        get { box.prompts }
        set { box.prompts = newValue }
    }

    /// A screen that must stay out of screen captures whatever the owner's switch says: only a private answer being
    /// typed (PHN-110). Every other page, sheet and picture follows his Block screenshots switch, Watch live, a task's
    /// short view and the Mac's camera included (owner 2026-11-23, kb PHN-810, PHN-811). The shell
    /// hides the app's content while the screen is captured then.
    public var mustSecure: Bool { !hiddenBoxes.isEmpty }

    /// The question boxes with a hidden input's field on screen now: the screen stays out of captures (PHN-110).
    public private(set) var hiddenBoxes: Set<String> = []
    public func hiddenShown(_ approvalId: String, _ on: Bool) {
        if on { hiddenBoxes.insert(approvalId) } else { hiddenBoxes.remove(approvalId) }
    }

    /// A question's box to bring into view in today's chat (a notification's tap, the Tasks tab's row; kb PHN-770).
    public private(set) var toQuestion: (id: String, n: Int)? = nil
    /// The quoted message's row to bring into view (a tap on a quote, kb APP-1146), and whether it was asked for after
    /// the question's box (the chat brings the newer one).
    public private(set) var toQuoted: (key: String, n: Int)? = nil
    @ObservationIgnored private var quotedLast = false

    /// The row the chat brings into view: the newest of a question's box and a quoted message.
    public var chatReveal: (id: String, n: Int)? {
        if quotedLast, let q = toQuoted { return (q.key, q.n) }
        return toQuestion.map { ("q:\($0.id)", $0.n) }
    }

    /// Today's chat with this question's box in view: where it is answered (kb PHN-770).
    public func goToQuestion(_ approvalId: String) {
        tab = .chat
        earlier = false
        sheet = nil
        toQuestion = (approvalId, (toQuestion?.n ?? 0) + 1)
        quotedLast = false
    }

    // MARK: reply to a message (kb APP-1146, APP-1147; FERB.app's ReplyQuotes.swift)

    /// The quote waiting in the message box, and whether it was taken in the temporary chat: it shows only where it was
    /// taken (one of the normal chat waits while the temporary chat is on), and one of the temporary chat goes when it
    /// ends.
    public struct ComposerQuote: Equatable, Sendable {
        public let quote: ReplyQuote
        public let temporary: Bool
    }
    public private(set) var composerQuote: ComposerQuote?
    /// The row lit up for a moment as the quoted message (FERB.app's `quoteHighlight`).
    public private(set) var quoteLit: String?
    @ObservationIgnored private var litTimer: Task<Void, Never>?

    /// The quote the message box shows: only in the chat it was taken in.
    public var shownQuote: ReplyQuote? {
        guard let q = composerQuote, q.temporary == (temporary != nil) else { return nil }
        return q.quote
    }

    /// He swiped a bubble (or chose Reply): its quote waits above the words and the box takes the cursor. A newer one
    /// replaces it; the draft stays.
    public func reply(to quote: ReplyQuote) {
        composerQuote = ComposerQuote(quote: quote, temporary: temporary != nil)
        focusAsk = true
    }

    /// The quote's ✕: it goes, the draft stays.
    public func dropReplyQuote() { composerQuote = nil }

    /// The temporary chat ended: a quote taken in it goes with it (the Mac forgot what it quotes).
    private func dropTemporaryQuote() {
        if composerQuote?.temporary == true { composerQuote = nil }
    }

    /// The quote of the message sent now: it goes with the draft.
    private func takeQuote() -> ReplyQuote? {
        guard let q = shownQuote else { return nil }
        composerQuote = nil
        return q
    }

    /// A tap on a quote: the quoted message comes into view and lights up for a moment. It is found among the rows the
    /// phone holds: in the other place (today's chat or the earlier days) the chat goes there first; when the phone
    /// doesn't hold it (older than the pages fetched, or gone) nothing moves, as on FERB.app and Android.
    public func showQuoted(_ quote: ReplyQuote) {
        // the temporary chat's quotes are looked for among its own rows only
        if let t = temporary {
            guard let key = ChatModel.quotedRow(t.rows, t.replies, entryId: quote.entryId) else { return }
            light(key)
            return
        }
        let here = earlier ? places.earlier : places.today
        let there = earlier ? places.today : places.earlier
        let key: String
        if let k = ChatModel.quotedRow(here, replies, entryId: quote.entryId) {
            key = k
        } else if let k = ChatModel.quotedRow(there, replies, entryId: quote.entryId) {
            key = k
            tab = .chat
            if earlier { backToToday() } else { openChat() }
        } else {
            return
        }
        light(key)
    }

    /// The quoted message's row comes into view and lights up for a moment.
    private func light(_ key: String) {
        toQuoted = (key, (toQuoted?.n ?? 0) + 1)
        quotedLast = true
        quoteLit = key
        litTimer?.cancel()
        litTimer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_400_000_000)
            guard !Task.isCancelled, let self, self.quoteLit == key else { return }
            self.quoteLit = nil
        }
    }

    /// What the shell keeps in scene storage (and passes back at the next launch).
    public var saved: SavedState {
        var s = SavedState()
        s.tab = Self.name(of: tab)
        s.home = home
        // what is typed in a temporary chat is never kept (nothing of it is saved by the phone)
        s.draft = temporary == nil ? held.expanded(draft) : ""
        s.presented = presented.sorted()
        return s
    }

    public init(api: PhoneApi, account: AccountModel, session: Session, prefs: Prefs, local: LocalFiles,
                screenLock: @escaping () -> Bool = { Biometry.screenLockSet }, corpus: Corpus? = .bundled,
                saved: SavedState = SavedState(), now: @escaping () -> Date = Date.init, locator: Locator? = nil,
                coarse: @escaping () -> Coarse? = { nil }, locationAnswered: @escaping () -> Void = {},
                voice: VoiceInput? = nil, micAllowed: @escaping () -> Bool = { false }, timing: UnlockTiming = UnlockTiming(),
                steady: @escaping () -> Double = { Session.monotonic() }, terminalApi: TerminalApi? = nil) {
        self.timing = timing
        self.steady = steady
        self.api = api
        self.account = account
        self.session = session
        self.prefs = prefs
        self.local = local
        self.screenLock = screenLock
        self.corpus = corpus
        self.now = now
        self.locator = locator
        self.coarse = coarse
        self.locationAnswered = locationAnswered
        self.voice = voice
        self.micAllowed = micAllowed
        tab = Self.tab(named: saved.tab)
        draft = saved.draft
        presented = Set(saved.presented)
        settings = PhoneSettings(blockScreenshots: prefs.blockScreenshots, hideChecks: prefs.hideChecksOnLockScreen,
                                 pairedSince: prefs.pairedSince, shareCity: prefs.shareCity, lockOn: prefs.lockOnOpen)
        let box = self.box
        unlocker = Unlocker(api: api, keys: { api.state.keys }, signer: { kind, why in box.prompts?.signer(kind, why: why) })
        transfers = Transfers(api: api, local: local, unlocker: unlocker)
        outgoing = Outgoing(api: api, transfers: transfers, local: local)
        live = LiveWatch(api: api)
        camera = CameraWatch(api: api)
        thumbnails = Thumbnails(api: api)
        let opener = unlocker
        terminal = terminalApi.map { t in
            TerminalModel(api: t, withWindow: { block in await opener.run(block) }, signer: { await box.model?.freshSigner(.terminal) },
                          folders: { path, locked, after in
                              guard let m = box.model else { return .failed(.Closed(detail: "", linkCode: nil)) }
                              // a key place asks for its own Face ID / Touch ID, as the Files tab does (PHN-121)
                              return await m.unlocker.withProof(locked, .file) { signer in await m.api.files(path: path, signer: signer, after: after) }
                          },
                          say: { box.model?.note($0) })
        }
        outgoing.onSent = { [weak self] item in
            guard let self else { return }
            if item.waitingFor == "unlock" { macLocked() }
            refresh()
        }
        outgoing.onSentTemporary = { [weak self] t in self?.showTemporary(t) }
        box.model = self
        terminal?.onClosed = { [weak self] in if self?.sheet == .terminal { self?.sheet = nil } }
        ui.chatDay = today()
        followAccount()
        start()
    }

    private struct GateInput: Equatable {
        let state: PhoneState
        let link: LinkStatus?
        let locked: Bool
        let signedIn: Bool
    }

    /// Remakes [places] and [saidToday] from the rows, the days, the messages with files and the chat's day: in place for
    /// a short chat, off the main actor for a long one (only the newest result is kept).
    private func rebuildPlaces() {
        placesGeneration += 1
        let gen = placesGeneration
        let day = ui.chatDay > 0 ? ui.chatDay : today()
        let rows = self.rows
        let days = self.days
        // (a temporary chat's message with files shows only in it)
        let all = rows + outgoing.messages.filter { !$0.temporary }.map { ChatRow.withFiles(key: "send:\($0.id)", item: $0) }
        let make = { (ChatModel.split(ChatModel.withDays(all, days, today: day), day: day), ChatModel.said(rows, days, from: day)) }
        if all.count <= Self.offMainEntries {
            publishPlaces(make())
            return
        }
        Task.detached(priority: .userInitiated) { [weak self] in
            let made = make()
            await MainActor.run { [weak self] in
                guard let self, gen == self.placesGeneration else { return }
                self.publishPlaces(made)
            }
        }
    }

    private func publishPlaces(_ made: (ChatModel.Places, Bool)) {
        if places != made.0 { places = made.0 }
        if saidToday != made.1 { saidToday = made.1 }
    }

    private func start() {
        follows.append(Follow({ [weak self] () -> [Sending]? in self?.outgoing.messages }) { [weak self] (_: [Sending]) in self?.rebuildPlaces() })
        follows.append(Follow({ [weak self] () -> GateInput? in guard let self else { return nil }; return GateInput(state: api.state, link: api.link, locked: session.locked, signedIn: account.account != nil) }) { [weak self] (g: GateInput) in
            guard let self else { return }
            ui.link = g.link
            ui.keys = g.state.keys
            gateOf(g.state, g.link, g.locked)
            showPending()
            if g.state.isOpen && g.link?.paired == true && prefs.pairedSince == 0 {
                // a pairing made signed in carried the account's assertion: it is this account's from the start
                prefs.pairedAccount = account.account?.id
                prefs.pairedSince = Int64(now().timeIntervalSince1970 * 1000)
                prefs.justPaired = true
                refreshProfile()
            }
        })
        let stream = api.changes()
        changesTask = Task { [weak self] in
            for await c in stream {
                guard let self else { return }
                switch c {
                case .closed: break
                case .status: statusChanged()
                case .mac: readMac()
                // the temporary chat's watch moved it, as transcript/live move the chat: read from memory (ORCH-715)
                case .temporary: showLastTemporary()
                case .locationWanted(let id):
                    pendingLocation = id
                    showPending()
                default: refresh()
                }
            }
        }
        // the link came online while the app is open and unlocked: fetch what changed (one call, no timer)
        follows.append(Follow({ [weak self] () -> Bool? in guard let self else { return nil }; return api.link.map { $0.phase == .online && $0.paired } ?? false }) { [weak self] (online: Bool) in
            guard let self else { return }
            // not while the opening prompt's statement is on its way: its unlock reads the chat itself
            if online && !session.locked && statement == nil { Task { await self.syncNow() } }
            if online { bindIfNeeded() }
            // Terminal's streams come back with the link (the replay brings the screen back)
            terminal?.linkOnline(online)
        })
        // can't reach the Mac (kb PHN-753): only once it has stopped for good, or hasn't been online for
        // timing.linkLost of the app being open and unlocked; every open starts the count again (connecting is normal:
        // on his phone it takes about 25 s tonight, two dials timing out before the third answers)
        follows.append(Follow({ [weak self] () -> Int? in
            guard let self else { return nil }
            let phase = api.link?.phase
            if phase == .stopped { return 2 }
            if phase == .online || phase == nil || session.locked || !session.front { return 0 }
            return 1
        }) { [weak self] (away: Int) in
            guard let self else { return }
            lostTask?.cancel()
            ui.linkLost = away == 2
            if away == 1 {
                let after = timing.linkLost
                lostTask = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: UInt64(after * 1_000_000_000))
                    if !Task.isCancelled { self?.ui.linkLost = true }
                }
            }
        })
        // files cross the path again (PHN-444): what waited for it is tried once more, by itself
        follows.append(Follow({ [weak self] () -> Bool? in guard let self else { return nil }; return api.link.map { $0.bulkAllowed && $0.phase == .online } ?? false }) { [weak self] (bulk: Bool) in
            guard let self else { return }
            if bulk { transfers.bulkAllowed() }
        })
        // the box's files and the messages on their way, as FERB left them (read off the main thread); a message with
        // files that waited for the Mac, or for a path that carries files, starts when it can
        let outgoing = self.outgoing
        Task { [weak self] in
            await outgoing.load().value
            guard let self else { return }
            follows.append(Follow({ [weak self] () -> [Bool]? in
                guard let self else { return nil }
                return [api.link?.phase == .online, api.link?.bulkAllowed == true]
            }) { [weak self] (_: [Bool]) in self?.outgoing.linkChanged() })
        }
        follows.append(Follow({ [weak self] () -> Bool? in guard let self else { return nil }; return session.locked }) { [weak self] (locked: Bool) in
            guard let self else { return }
            if !locked {
                // the account's tokens refreshed when they are about to end (never a lockout when offline); a pairing
                // made before sign-in existed is bound to the account (once per unlock until it is)
                bindTried = false
                Task {
                    await self.account.check()
                    self.bindIfNeeded()
                }
                // opened or unlocked: today's chat, on the day it is now (kb PHN-696, PHN-697)
                turnTheDay()
                earlier = false
                refresh()
                // a temporary chat started or ended while the app was locked or closed shows as it is now
                readTemporary()
                outgoing.unlocked()
                // a request for the exact location that came while the app was closed or locked
                Task {
                    if case .ok(let id?) = await self.api.locationWanted() {
                        self.pendingLocation = id
                        self.showPending()
                    }
                }
            } else {
                // PHN-15: nothing private stays open; the preview stops, the fetched files go
                AppLog.i("lock shown")
                macTask?.cancel()
                statementTask?.cancel()
                statementTask = nil
                statement = nil
                macPending = false
                ui.macLine = nil
                ui.needsMacUnlock = false
                ui.macNeed = nil
                stopListening()
                live.stop()
                camera.stop()
                thumbnails.show([])
                // Terminal closes with the lock (its grant ends there too, PHN-857)
                terminal?.leave()
                switch sheet {
                case .live, .task, .running, .settings, .days, .location, .camera, .insomnia, .terminal: sheet = nil
                default: break
                }
                review.locked()
                // the viewer closes with the lock: the fetched files it shows go now (PHN-11, PHN-515)
                viewer = nil
                transfers.locked()
                outgoing.locked()
                ui.files = FilesUi()
                ui.settings = nil
                ui.macTasks = nil
                // kb PHN-845: with the owner's lock switch off it opens again now, after all of the above
                lockHandled = true
                openUnasked()
            }
        })
        // PHN-615: the lock page that came with opening or returning asks by itself, once, while the scene is active
        follows.append(Follow({ [weak self] () -> Bool? in
            guard let self else { return nil }
            return windowReady && session.promptDue && ui.gate == .locked
        }) { [weak self] (due: Bool) in
            if due { self?.autoUnlock() }
        })
        // kb APP-1109: the toast leaves by itself after its seconds while it may (each change starts its wait again)
        follows.append(Follow({ [weak self] () -> String?? in guard let self else { return nil }; return .some(lapsing) }) { [weak self] (id: String?) in
            self?.lapse(id)
        })
        // MEM-485: the owner opened FERB here (in front, unlocked, the Mac reachable): the Mac's first open of the day
        // shows what waits for him to check; every later open does nothing there. Once per coming to that state.
        follows.append(Follow({ [weak self] () -> Bool? in
            guard let self else { return nil }
            return session.front && !session.locked && (api.link.map { $0.phase == .online && $0.paired } ?? false)
        }) { [weak self] (open: Bool) in
            guard let self, open else { return }
            Task { _ = await self.api.reviewOpened() }
        })
        // PHN-648: while the app is unlocked and in front the device key's presence keeps the Mac's window open
        follows.append(Follow({ [weak self] () -> Bool? in guard let self else { return nil }; return !session.locked && session.front }) { [weak self] (open: Bool) in
            self?.api.setOpen(open)
        })
        follows.append(Follow({ [weak self] () -> Bool? in guard let self else { return nil }; return session.front }) { [weak self] (front: Bool) in
            guard let self else { return }
            if !front {
                // leaving the app: what finished so far has been seen; the preview stops (PHN-454)
                markSeen()
                stopListening()
                thumbnails.show([])
                if live.showing { closeLive() }
                // the Mac's camera only while he looks at it (APP-983)
                if camera.showing { closeCamera() }
            } else {
                transfers.dropKeyPlaceFiles(openedKeyFiles)
                openedKeyFiles = []
                let local = self.local, at = now()
                Task.detached { local.dropOld(now: at) }
                // back in front: a natural moment for the chat's day to move (kb PHN-697)
                turnTheDay()
                markRead()
                showPending()
                readTemporary()
                // kb PHN-845: locked while away, with the owner's lock switch off: open without the prompt
                openUnasked()
            }
        })
        readMac()
        refresh()
        readTemporary()
    }

    // ---- the gate -------------------------------------------------------------------------------------------------

    private func gateOf(_ s: PhoneState, _ l: LinkStatus?, _ locked: Bool) {
        let signedIn = account.account != nil
        var wiped: Lost?
        if case .open(_, let w) = s { wiped = w }
        let keys = s.keys
        let removed = l?.phase == .stopped && Self.removedCodes.contains(l?.problem?.code ?? "")
        let gate: Gate
        switch s {
        // the lock page needs neither the library, the store nor the link: it shows at the first frame (PHN-633)
        // signed out (kb PHN-827): the sign-in, right after the lock and before anything else of FERB's
        // with the owner's lock switch off there is no lock page: the start's, the moment before it opens (PHN-845),
        // unless he locked it by hand (kb PHN-847)
        case .closed, .starting: gate = !screenLock() ? .noScreenLock : locked ? (asksToOpen() ? .locked : .starting) : !signedIn ? .signIn : .starting
        case .failed: gate = !signedIn && !locked && screenLock() ? .signIn : .failed
        case .open:
            if !screenLock() { gate = .noScreenLock }
            else if locked { gate = asksToOpen() ? .locked : .starting }
            else if !signedIn { gate = .signIn }
            else if let l {
                if l.phase == .pairingWaitForMac { gate = .codes }
                else if removed { gate = .removed }
                else if ui.macForgotPhone && l.paired { gate = .removed }
                else if !l.paired { gate = .pair }
                else if keys?.pairAgain == true { gate = .removed }
                else { gate = .main }
            } else { gate = .starting }
        }
        let reason: PairReason?
        if removed { reason = .removed }
        else if ui.macForgotPhone && l?.paired == true { reason = .unknown }
        else if keys?.pairAgain == true && l?.paired == true { reason = .keys }
        else if wiped != nil { reason = .wiped }
        else { reason = nil }
        if ui.pairing, let l {
            if l.paired && l.phase == .online { ui.pairing = false }
            else if l.phase == .stopped || l.phase == .waiting || l.phase == .idle, let p = l.problem {
                ui.pairing = false
                pairRefused(Self.pairNote(p.code, p.detail), code: p.code)
            }
            // the Mac has the code and asks its owner: the typed code's sheet gives way to the six digits
            if sheet == .typeCode && (l.phase == .pairingWaitForMac || l.paired) { sheet = nil }
        }
        // the lock page shown again later starts plain (its "Unlocked" moment was the last opening's)
        if gate == .locked && ui.gate != .locked && !ui.busy.contains("unlock") { ui.unlockDone = false; ui.unlockCancelled = false }
        ui.gate = gate
        ui.pairReason = reason
        ui.macFirst = gate == .pair && reason == nil && !pairChosen && !ui.pairing
        fingerprintOf(gate == .main ? keys : nil, l?.fingerprintUpdate)
        if case .failed(let code, let detail) = s { ui.failure = "\(code): \(detail)" } else { ui.failure = nil }
    }

    /// Reads the gate again (a passcode may have been set in Settings meanwhile).
    public func recheck() {
        gateOf(api.state, api.link, session.locked)
        openUnasked()
        showPending()
    }

    /// A notification's tap: the question opens as soon as the app is unlocked.
    public func openQuestion(_ approvalId: String) {
        pending = approvalId
        tab = .chat
        showPending()
    }

    /// A notification's tap: the Mac's request for the exact location opens as soon as the app is unlocked.
    public func openLocation(_ requestId: String) {
        pendingLocation = requestId
        showPending()
    }

    /// The notice's Show me (APP-983): the camera view opens as soon as the app is unlocked.
    public func openCamera() {
        pendingCamera = true
        showPending()
    }

    private func showPending() {
        if ui.gate != .main || session.locked { return }
        if let id = pending {
            pending = nil
            goToQuestion(id)
            return
        }
        if pendingCamera && session.front {
            pendingCamera = false
            tab = .mac
            showCamera()
            return
        }
        guard let loc = pendingLocation else { return }
        // in front: the sheet; in the background the notification posts the request instead (no answer without the app)
        if !session.front { return }
        if let s = sheet, !s.isLocation { return }
        pendingLocation = nil
        show(.location(requestId: loc))
    }

    // ---- reading ---------------------------------------------------------------------------------------------------

    /// Reads the transcript again (coalesced: a burst of changes is one read after the one under way).
    @discardableResult
    public func refresh() -> Task<Void, Never>? {
        if refreshing {
            dirty = true
            return refreshTask
        }
        refreshing = true
        refreshTask = Task {
            repeat {
                dirty = false
                var view: TranscriptView?
                if case .ok(let v) = await api.transcript() { view = v }
                await apply(view)
            } while dirty
            refreshing = false
            markRead()
            if tab == .tasks { loadTasks() }
        }
        return refreshTask
    }

    private func markSeen() {
        let done = ui.chatWork.earlier.compactMap(\.entry)
        if !done.isEmpty { prefs.seen = prefs.seen.union(done) }
    }

    @ObservationIgnored private var applyChain: Task<Void, Never>?
    @ObservationIgnored private var statusQueued = false

    /// The Mac's status changed: the screens are drawn again from the transcript as last read. At most one waits.
    private func statusChanged() {
        if statusQueued { return }
        statusQueued = true
        Task { await apply(nil, statusOnly: true) }
    }

    /// The transcript and the Mac's last status as the screens draw them; `statusOnly`: the transcript as last read.
    /// The status is read from the library off the main actor (kb PHN-682), so the applies run one after another, in
    /// the order asked, and the last one has the newest of both.
    private func apply(_ read: TranscriptView?, statusOnly: Bool = false) async {
        let before = applyChain
        let t = Task { [weak self] in
            await before?.value
            guard let self else { return }
            if statusOnly { self.statusQueued = false } else { self.lastView = read }
            // the questions the Mac said no longer wait stay closed here till its chat says more of them (kb PHN-108)
            let last = await self.api.lastStatus()
            let closed = self.stillClosed(self.lastView, last)
            let status = NotWaiting.strip(last, closed)
            let view = NotWaiting.strip(self.lastView, closed)
            let mac = self.ui.macTasks
            // made from the whole transcript: off the main actor for a long chat (kb PHN-714), in place for a short one
            let made: Made
            if (view?.items.count ?? 0) > Self.offMainEntries {
                made = await Task.detached(priority: .userInitiated) { Made(view, status, mac) }.value
            } else {
                made = Made(view, status, mac)
            }
            self.applyNow(view, status, made)
        }
        applyChain = t
        await t.value
    }

    /// The transcript and the Mac's last status (each question's needs, Stop everything, PHN-125) as the screens draw them.
    /// What an apply makes from the whole transcript (the rows, their days, the work row, the chat's work).
    private struct Made: @unchecked Sendable {
        let rows: [ChatRow]
        let days: [String: Int]
        let replies: [String: RowReply]
        let requests: [String: Request]
        let running: RunningUi?
        let chatWork: Work

        init(_ view: TranscriptView?, _ status: PhoneStatus?, _ mac: [TaskRow]?) {
            #if DEBUG
            if Thread.isMainThread && (view?.items.count ?? 0) > AppModel.offMainEntries { AppModel.longChatsMadeOnMain += 1 }
            #endif
            rows = ChatModel.rows(view)
            days = ChatModel.days(view, Calendar.current)
            replies = ChatModel.replies(view)
            requests = Requests.of(view)
            // the chat's work row never counts a temporary chat's tasks
            running = RunningModel.of(view, status: statusPart(status, temporary: false), mac: mac)
            chatWork = WorkModel.of(view, asking: "")
        }
    }

    private func applyNow(_ view: TranscriptView?, _ status: PhoneStatus?, _ made: Made) {
        // with the task's title FERB.app shows under each card's header (kb PHN-855)
        let questions = Questions.withContext(Questions.merged(view.map { Questions.open($0.questions) } ?? [], status), status, view?.items ?? [])
        let chatWork = made.chatWork
        if prefs.lastOpen == 0 && prefs.seen.isEmpty { prefs.seen = Set(chatWork.earlier.compactMap(\.entry)) }
        let seen = prefs.seen
        ui.conversation = view?.conversation
        // FERB's words come laid out by the library, made off the main actor when the transcript was read and kept per
        // entry (ChatModel.prepare, LibraryPhone.transcript): here only found again (PHN-682)
        rows = made.rows
        ui.running = made.running
        if days != made.days { days = made.days }
        if replies != made.replies { replies = made.replies }
        if requests != made.requests { requests = made.requests }
        rebuildPlaces()
        if !storedShown && !rows.isEmpty {
            storedShown = true
            AppLog.i("chat entries ready \(Int(Date().timeIntervalSince(born) * 1000)) ms after the app started: \(rows.count) rows")
        }
        ui.chatWork = chatWork
        // the home list keeps a failure's first line; the Tasks tab says it whole (PT-G1)
        ui.away = chatWork.earlier.filter { w in w.entry.map { !seen.contains($0) } ?? true }
            .map { w in var w = w; w.detail = WorkModel.oneLine(w.detail); return w }
        ui.questions = questions
        ui.older = view?.older ?? .unknown
        ui.status = status
        showAlerts(status)
        rebuildWork()
        runTemporary()
    }

    // MARK: FERB's alerts (kb APP-1105, APP-1106, PHN-791)

    /// The newest alert the Mac's status lists that wasn't put away here (FERB.app shows the newest the same way).
    private func showAlerts(_ status: PhoneStatus?) {
        let waiting = (status?.alerts ?? []).filter { !dismissedAlerts.contains($0.id) }
        if ui.alert != waiting.last { ui.alert = waiting.last }
        if ui.alertCount != waiting.count { ui.alertCount = waiting.count }
        if ui.alerts != waiting { ui.alerts = waiting }
        if ui.alertsOpen && waiting.count < 2 { ui.alertsOpen = false }
    }

    /// "N alerts" tapped: the stack opens (every waiting alert, each with its ×) or closes (kb APP-1109).
    public func toggleAlerts() { ui.alertsOpen = !ui.alertsOpen && ui.alertCount > 1 }

    /// His finger went down on the toast or came up (kb APP-1109).
    public func holdAlert(_ held: Bool) { if alertHeld != held { alertHeld = held } }

    /// The toast that may leave by itself now: shown on the chat, in front, unlocked, the stack closed, not held.
    private var lapsing: String? {
        guard let id = ui.alert?.id, !ui.alertsOpen, tab == .chat, session.front, !session.locked, !alertHeld else { return nil }
        return id
    }

    /// FERB.app's AlertToastView: the toast shown its six seconds in front of him is seen, so it is put away everywhere.
    private func lapse(_ id: String?) {
        alertLapse?.cancel()
        guard let id else { return }
        let wait = alertDelay
        // a long alert stays long enough to be read (phonechat.toasts)
        let seconds = AlertToast.seconds(for: ui.alert?.text ?? "")
        alertLapse = Task { [weak self] in
            await wait(seconds)
            guard !Task.isCancelled, let self, self.lapsing == id else { return }
            self.dismissAlert(id)
        }
    }

    /// The alert's ×: gone here at once, and on every device once the Mac has it (`attention.ack`).
    public func dismissAlert(_ id: String) {
        dismissedAlerts.insert(id)
        showAlerts(ui.status)
        Task { _ = await api.dismissAlert(id: id) }
    }

    /// The Tasks tab: the Mac's own list where it answers, else the chat's (offline, or the Mac's window closed).
    private func rebuildWork() {
        let waiting = waitingOf(ui.questions, ui.chatWork)
        if let mac = ui.macTasks {
            ui.work = WorkModel.fromMac(mac, waiting: waiting, chat: ui.chatWork, live: ui.running?.tasks ?? [])
        } else {
            var w = ui.chatWork
            w.waiting = waiting
            ui.work = w
        }
    }

    private func waitingOf(_ questions: [Question], _ chat: Work) -> [WorkItem] {
        var fromChat: [String: WorkItem] = [:]
        for w in chat.waiting { if let id = w.approvalId { fromChat[id] = w } }
        return questions.map { q in
            fromChat[q.approvalId] ?? WorkItem(kind: .asking, title: q.title ?? "", detail: WorkModel.oneLine(q.reason),
                                               approvalId: q.approvalId, taskId: q.taskId)
        }
    }

    /// Reads the Mac's task list (no prompt: while the Mac's window is closed the chat's list stays).
    @discardableResult
    public func loadTasks() -> Task<Void, Never>? {
        if tasksLoading { return nil }
        tasksLoading = true
        return Task {
            defer { tasksLoading = false }
            if session.locked || api.link?.phase != .online { return }
            switch await api.tasks(limit: Self.tasksPage, before: nil) {
            case .ok(let page):
                ui.macTasks = page.tasks
                ui.running = RunningModel.of(lastView, status: statusPart(await api.lastStatus(), temporary: false), mac: page.tasks)
            case .failed(let e): if case .NeedsUnlock = e { macLocked() }
            }
            rebuildWork()
        }
    }

    private func readMac() {
        Task { if case .ok(let m?) = await api.cachedMacInfo() { macSays(m) } }
    }

    /// After the Mac's unlock: its name and this phone's pairing date, and whether a key waits to be registered.
    private func afterMacUnlock() async {
        if case .ok(let m) = await api.macInfo() { macSays(m) }
        let fresh = await api.unregisteredKeys()
        ui.newKeys = fresh?.strong != nil
    }

    private func syncNow() async {
        let asked = Date()
        AppLog.i("chat sync asked at \(Int(asked.timeIntervalSince(born) * 1000)) ms")
        switch await api.sync() {
        case .failed(let e):
            AppLog.i("chat sync failed after \(Int(Date().timeIntervalSince(asked) * 1000)) ms")
            if case .NeedsUnlock = e { macLocked() }
        case .ok:
            AppLog.i("chat sync answered after \(Int(Date().timeIntervalSince(asked) * 1000)) ms")
            macPending = false
            ui.needsMacUnlock = false
            readTemporary()
            // opened without the prompt (kb PHN-846): the Mac's word on this phone, which no unlock read
            if macInfoDue { macInfoDue = false; await afterMacUnlock() }
            await checkWaiting()
        }
    }

    /// The chat on screen, the app open and unlocked: the Mac learns how far the owner has read (one mark, latest).
    private func markRead() {
        guard let conv = ui.conversation else { return }
        if ui.gate != .main || session.locked || !session.front { return }
        if tab != .chat || home || temporary != nil { return }
        // one mark on its way at a time, and at most one more behind it: every read of the chat asks for one, and on
        // a slow link each started its own call to the Mac before the first had answered (kb PHN-682)
        if marking { markAgain = true; return }
        marking = true
        Task { [weak self] in
            repeat {
                self?.markAgain = false
                _ = await self?.api.markReadLatest(conversation: self?.ui.conversation ?? conv)
            } while self?.markAgain == true
            self?.marking = false
        }
    }
    @ObservationIgnored private var marking = false
    @ObservationIgnored private var markAgain = false

    // ---- the app lock (PHN-835, PHN-845, PHN-13, PHN-125) ----------------------------------------------------------

    /// One prompt opens the app, at once, whatever the link is doing (PHN-649; Android's unlockApp). On a paired phone
    /// the lock key signs, inside that prompt, an unlock statement the phone makes itself; the app opens the moment the
    /// prompt passes and the statement goes to the Mac whenever the link is up (`handStatement`). Not paired: the
    /// prompt alone.
    @discardableResult
    public func unlockApp(auto: Bool = false) -> Task<Void, Never> {
        busy("unlock") { [self] in
            guard let p = prompts else { return }
            _ = session.takePrompt() // the owner's tap takes the due prompt too: after its cancel nothing asks by itself
            ui.unlockCancelled = false
            ui.unlockDone = false
            if auto && !windowReady { session.promptAgain(); AppLog.i("unlock: screen elsewhere, prompt later"); return }
            AppLog.i("unlock started auto=\(auto)")
            let shown = Date()
            if await api.statementReady(), let inner = p.signer(.lock, why: .open) {
                let payload = UnlockStatement.make(wallMs: Int64(now().timeIntervalSince1970 * 1000))
                AppLog.i("prompt shown (signs the unlock statement)")
                let sig = await Task.detached { inner.sign(payload: payload) }.value
                AppLog.i("prompt result \(sig != nil ? "passed" : "cancelled") after \(ms(since: shown)) ms")
                guard let sig else { ui.unlockCancelled = true; return }
                await unlockedMoment()
                openApp()
                AppLog.i("local unlock done; the statement waits for the link")
                statement = UnlockStatement(payload: payload, sig: sig, signedAt: steady())
                handStatement()
                return
            }
            AppLog.i("prompt shown (alone)")
            let passed = await p.local()
            AppLog.i("prompt result \(passed ? "passed" : "cancelled") after \(ms(since: shown)) ms")
            if !passed { ui.unlockCancelled = true }
            if passed {
                await unlockedMoment()
                openApp()
                _ = await api.unlocked()
                AppLog.i("local unlock done")
            }
        }
    }

    @ObservationIgnored private var macTask: Task<Void, Never>?
    /// The Mac couldn't be unlocked yet (offline, or its answer was lost): it is, once the link is up again.
    @ObservationIgnored private var macPending = false
    /// The statement signed in the opening prompt, until the Mac took it (PHN-649).
    @ObservationIgnored private var statement: UnlockStatement?
    @ObservationIgnored private var statementTask: Task<Void, Never>?
    /// The statement grew too old before the link was up: the Mac's side needs the fingerprint once more.
    @ObservationIgnored private var statementExpired = false

    private func ms(since d: Date) -> Int { Int(Date().timeIntervalSince(d) * 1000) }

    /// How long the lock page says "Unlocked" before the chat rises in (the redesign's phone.unlock: 0.4 s).
    nonisolated(unsafe) public static var unlockedHold: Duration = .milliseconds(400)

    /// The prompt passed: the lock page's button says "Unlocked" with its tick for a moment, then the app opens.
    private func unlockedMoment() async {
        ui.unlockDone = true
        if Self.unlockedHold > .zero { try? await Task.sleep(for: Self.unlockedHold) }
    }

    /// The app is open: the lock's state, the open's facts (PHN-13). `unasked`: without the prompt (PHN-846).
    private func openApp(unasked: Bool = false) {
        // kb PHN-847: the prompt passed: "Lock FERB now" is spent
        if !unasked { prefs.lockedByHand = false }
        session.unlocked()
        opened()
        statementExpired = false
        macInfoDue = unasked
        ui.macNeed = nil
        ui.needsMacUnlock = false
    }

    /// Opened without the prompt and the Mac's word on this phone's lock not read since (kb PHN-846).
    @ObservationIgnored private var macInfoDue = false
    /// The lock's own clearing (the `session.locked` follow) ran since the last open: the app may open unasked.
    @ObservationIgnored private var lockHandled = false

    /// The owner's lock switch is off (kb PHN-835, PHN-846): the app, locked and in front, opens without the prompt.
    /// Nothing is signed: the Mac gives this phone chat and tasks by its own record of the switch (`phone.lock_off`),
    /// and everything else asks as before (files after the idle minutes, a hard Yes, a private answer, a setting). A
    /// phone with no passcode still can't use the app. (Android's openUnasked.)
    private func openUnasked() {
        guard lockHandled, session.locked, session.front, !asksToOpen(), screenLock(), ui.gate != .failed else { return }
        AppLog.i("opened without the lock: the owner's switch is off")
        lockHandled = false
        openApp(unasked: true)
        Task {
            _ = await api.unlocked()
            // no unlock statement reads the chat this time: the link already up reads it now (else its coming online)
            if api.link?.paired == true && api.link?.phase == .online { await syncNow() }
        }
    }

    /// The locked app opens only with the prompt: the owner's lock switch is on (kb PHN-835), or he locked it with
    /// "Lock FERB now" and hasn't opened it since (kb PHN-847).
    private func asksToOpen() -> Bool { settings.lockOn || prefs.lockedByHand }

    /// "Lock FERB now" in This phone (kb PHN-847; Android's lockNow): the app locks at once, by the five minutes' own
    /// path (PHN-15: the lock page, the Mac told, the fetched files gone; `LockTeller`), the sheet closing into the lock
    /// page in the same frame. It opens again only with the prompt, even with the lock switch off, until that prompt
    /// passes; the Mac is told it was by hand, so it holds a lock-off phone's chat and tasks until the next signed
    /// unlock (PHN-848).
    public func lockNow() {
        guard !session.locked else { return }
        AppLog.i("locked by hand")
        prefs.lockedByHand = true
        sheet = nil
        session.lockNow(byHand: true)
        // the lock page in this same update, not after the gate's follow hops (the rest of the lock's clearing follows)
        gateOf(api.state, api.link, session.locked)
    }

    /// This phone's "Face ID to open" (kb PHN-835, PHN-846; Android's setAppLock). Off is the Mac's to keep: one prompt
    /// signs `phone.lock_off` (the Face ID key where the phone has one, PHN-129), and only once the Mac took it does the
    /// phone open without asking, so whoever holds the unlocked phone can't quietly take the lock away. On again takes
    /// nothing: the phone asks again at once, and the Mac is told (only ever stricter; again from the Mac's next word if
    /// it can't be told now).
    @discardableResult
    public func setAppLock(_ on: Bool) -> Task<Void, Never> {
        busy("app-lock", tap: true) { [self] in
            if on {
                prefs.lockOnOpen = true
                refreshProfile()
                _ = await api.setLockOff(false, signer: nil)
                return
            }
            guard settings.lockOn, let signer = await freshSigner(.lockOff) else { return }
            switch await api.setLockOff(true, signer: signer) {
            case .ok:
                prefs.lockOnOpen = false
                refreshProfile()
                say("lock", Note("profile_lock_off_note"), in: .profile)
            case .failed(let e):
                if case .NotSigned = e {} else { failed(e) }
            }
        }
    }

    /// The Mac's word on this phone (`phone.list`) and its record of the lock switch (kb PHN-846): the Mac has it off
    /// while the phone has it on: the Mac is told on (only ever stricter); the Mac has it on while the phone has it off
    /// (paired again, or removed): the phone asks again too. Not while the switch itself is being changed.
    private func macSays(_ m: MacInfo) {
        ui.mac = m
        if ui.busy.contains("app-lock") { return }
        switch m.lockOff {
        case true?: if prefs.lockOnOpen { Task { _ = await api.setLockOff(false, signer: nil) } }
        case false?:
            if !prefs.lockOnOpen {
                AppLog.i("the Mac has this phone's lock on: on here too")
                prefs.lockOnOpen = true
                refreshProfile()
            }
        case nil: break
        }
    }

    /// Hands the opening prompt's statement to the Mac once the link is up and paired, with its age by the phone's
    /// steady clock: no prompt, no line (Android's handStatement).
    private func handStatement() {
        guard let st = statement, statementTask == nil else { return }
        statementTask = Task { [self] in
            defer { statementTask = nil }
            let up = { (l: LinkStatus?) -> Bool in l.map { $0.paired && $0.phase == .online } ?? false }
            while !up(api.link) {
                if steady() - st.signedAt > timing.statementAge || statement !== st {
                    if statement === st {
                        AppLog.i("statement dropped: the link wasn't up in time")
                        statement = nil
                        statementExpired = true
                    }
                    return
                }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
            if statement !== st { return }
            if api.link?.macOlder == true {
                AppLog.i("statement: the Mac is older; its own unlock")
                statement = nil
                await unlockMacNow()
                return
            }
            for attempt in 1...timing.statementTries {
                let age = steady() - st.signedAt
                if age > timing.statementAge { break }
                let sent = Date()
                switch await api.unlockWithStatement(payload: st.payload, sig: st.sig, ageMs: UInt64(max(0, age) * 1000)) {
                case .ok:
                    AppLog.i("mac unlock by statement ok in \(ms(since: sent)) ms (age \(Int(age * 1000)) ms)")
                    statement = nil
                    macPending = false
                    ui.needsMacUnlock = false
                    ui.macNeed = nil
                    ui.macLine = nil
                    refresh()
                    await afterMacUnlock()
                    return
                case .failed(let e):
                    let code = e.linkCode ?? AppLog.kind(e)
                    AppLog.i("mac unlock by statement failed \(code) (try \(attempt), age \(Int(age * 1000)) ms)")
                    if code == "locked" {
                        // the connection hasn't proved the device key yet: a moment, then again
                        try? await Task.sleep(nanoseconds: UInt64(timing.statementRetry * 1e9))
                        continue
                    }
                    if code == "unlock_invalid" { statement = nil; macForgot(); return }
                    if code == "unlock_required" { break }
                    if api.link?.phase == .online, case .Offline = e {} else if api.link?.phase == .online { break }
                    // the link dropped under it: once it is back, again
                    try? await Task.sleep(nanoseconds: UInt64(timing.statementRetry * 1e9))
                    while !up(api.link) { try? await Task.sleep(nanoseconds: 50_000_000) }
                    continue
                }
                break
            }
            statement = nil
            statementExpired = true
            needMac(.old)
        }
    }

    /// The Mac doesn't know this phone's keys (`unlock_invalid`): the page that says to pair again (PHN-649).
    private func macForgot() {
        AppLog.i("mac doesn't know this phone's keys: pair again")
        ui.macForgotPhone = true
        ui.macNeed = nil
        ui.needsMacUnlock = false
        recheck()
    }

    /// The card: the Mac's side needs the fingerprint once, and why (PHN-649). Never while a statement is on its way.
    private func needMac(_ why: MacNeed) {
        if statement != nil || session.locked { return }
        AppLog.i("mac needs the fingerprint: \(why)")
        ui.macNeed = why
        ui.needsMacUnlock = true
        ui.macLine = nil
    }

    /// The Mac said its window is closed (a private call came back `locked`). First the same read again
    /// (`timing.rechecks` times): right after a reconnect the phone proves itself on the new connection and the window
    /// is open again; a statement on its way settles it too. Still locked: the card asks once (PHN-649). Nothing asks
    /// by itself.
    func macLocked() {
        if macRunning || ui.busy.contains("unlock-mac") || ui.busy.contains("unlock") { return }
        if session.locked || api.link?.paired != true { return }
        if statement != nil { handStatement(); return }
        macRunning = true
        macTask = Task { [self] in
            defer { macRunning = false }
            if api.link?.phase != .online { macPending = true; return }
            var open = false
            for _ in 0..<timing.rechecks {
                try? await Task.sleep(nanoseconds: UInt64(timing.recheck * 1e9))
                if session.locked { return }
                if api.link?.phase != .online { macPending = true; return }
                if case .ok = await api.sync() { open = true; break }
            }
            if open {
                AppLog.i("mac locked: open again after the recheck")
                macPending = false
                ui.needsMacUnlock = false
                ui.macNeed = nil
                refresh()
                return
            }
            needMac(statementExpired ? .old : .lapsed)
        }
    }

    @ObservationIgnored private var macRunning = false

    /// The due prompt (PHN-615), taken once; none while another unlock is already asking.
    private func autoUnlock() {
        guard prompts != nil else { return }
        let took = session.takePrompt()
        if !took || ui.busy.contains("unlock") { return }
        unlockApp(auto: true)
    }

    /// The card's Unlock: the Mac's own challenge unlock, one prompt (PHN-649).
    @discardableResult
    public func unlockMac() -> Task<Void, Never> {
        busy("unlock-mac", tap: true) { [self] in await unlockMacNow() }
    }

    private func unlockMacNow() async {
        guard let p = prompts, let inner = p.signer(.lock, why: .open) else { return }
        let asked = Date()
        ui.macLine = .opening
        ui.needsMacUnlock = false
        ui.macNeed = nil
        let call = Task { await api.unlock(inner) }
        let slow = Task { [self] in
            try? await Task.sleep(nanoseconds: UInt64(timing.macSlow * 1e9))
            if !Task.isCancelled && ui.macLine == .opening { ui.macLine = .slow }
        }
        let r = await call.value
        slow.cancel()
        ui.macLine = nil
        switch r {
        case .ok:
            AppLog.i("mac unlock answered ok in \(ms(since: asked)) ms")
            statementExpired = false
            macPending = false
            refresh()
            await afterMacUnlock()
        case .failed(let e):
            let code = e.linkCode ?? AppLog.kind(e)
            AppLog.i("mac unlock failed \(code) in \(ms(since: asked)) ms")
            switch e {
            case .NotSigned: needMac(.cancelled)
            case .NeedsSigner: failed(e)
            default:
                if code == "unlock_invalid" { macForgot() } else { macPending = true; needMac(.lapsed) }
            }
        }
    }

    private func opened() {
        // the first open after pairing is the one in which the pairing happened; the next open is an ordinary one
        prefs.justPaired = false
        previousOpen = prefs.lastOpen > 0 ? Double(prefs.lastOpen) : nil
        previousZone = prefs.lastZone
        prefs.lastOpen = Int64(now().timeIntervalSince1970)
        prefs.lastZone = TimeZone.current.identifier
    }

    /// PHN-133: registers the Face ID / Touch ID key made after pairing (one prompt), so hard Yeses can use it.
    @discardableResult
    public func registerKeys() -> Task<Void, Never> {
        busy("keys", tap: true) { [self] in
            guard let p = prompts else { return }
            let lock = p.signer(.lock, why: .keys) ?? Declined()
            let strong = p.signer(.strong, why: .keys) ?? Declined()
            switch await api.registerKeys({ kind in kind == .strong ? strong : lock }) {
            case .ok(let did):
                ui.newKeys = false
                // the row stays, "Done" under it, while the sheet shows (phonemore.sheet.phone "Face ID changed")
                if did { say("keys", Note("keys_registered"), in: .profile) }
            case .failed(let e):
                if case .NotSigned = e { return }
                failed(e)
            }
        }
    }

    // ---- pairing (PHN-442, PHN-447) ---------------------------------------------------------------------------------

    /// Pairs from a code (PHN-102), carrying the server's signed word of this phone's account for its own link id: the
    /// Mac's daemon pairs only a phone of its own account, before it asks the owner (PHN-828).
    @discardableResult
    public func pair(_ code: String, scanned: Bool = false) -> Task<Void, Never> {
        busy("pair") { [self] in
            let text = code.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { return }
            ui.scanned = scanned
            ui.pairing = true
            ui.pairError = nil
            ui.pairErrorCode = nil
            ui.said["pair"] = nil
            // typed: the sheet stays while it reaches the Mac and says a refusal under its field (phonemore.sheet.pairing)
            if sheet != .typeCode { sheet = nil }
            guard let endpoint = await api.endpointId(), !endpoint.isEmpty else {
                ui.pairing = false
                pairRefused(Self.errorNote(.Closed(detail: "FERB is not open.", linkCode: nil)), code: nil)
                return
            }
            let assertion: String
            switch await account.assertion(endpoint: endpoint) {
            case .ok(let a): assertion = a
            case .offline:
                ui.pairing = false
                pairRefused(Note("pair_needs_internet"), code: nil)
                return
            case .down:
                ui.pairing = false
                pairRefused(Note("signin_not_answering"), code: nil)
                return
            case .signedOut:
                // the gate shows the sign-in now
                ui.pairing = false
                if sheet == .typeCode { sheet = nil }
                return
            }
            if case .failed(let e) = await api.pair(text, account: assertion) {
                ui.pairing = false
                pairRefused(Self.pairNote(e.linkCode ?? e.code, e.detail), code: e.linkCode ?? e.code)
            }
        }
    }

    /// A pairing that didn't take: under the typed code's field while that sheet shows (the field keeps what he typed,
    /// phonemore.sheet.pairing "Wrong code"), else on the pairing page.
    private func pairRefused(_ n: Note, code: String?) {
        ui.pairErrorCode = code
        if sheet == .typeCode { ui.said["pair"] = n } else { ui.pairError = n }
    }

    // ---- Update fingerprint (PHN-849) --------------------------------------------------------------------------------

    /// The card from the keys' health and the link's word on the update started here: Done is said once and the card
    /// goes with the changed key; a failure stays on the card in the link's words (Android's fingerprintHeard).
    private func fingerprintOf(_ keys: KeyHealth?, _ update: FingerprintUpdate?) {
        if fingerprintUpdating, let before = fingerprintBefore, before == update {
            // still the previous update's word
        } else if fingerprintUpdating {
            fingerprintBefore = nil
            switch update {
            case .done?:
                AppLog.i("fingerprint update: done")
                fingerprintUpdating = false
                fingerprintNote = nil
                note(Note("fingerprint_done"))
            case .failed(let p)?:
                AppLog.i("fingerprint update failed: \(p.code)")
                fingerprintUpdating = false
                fingerprintNote = Self.fingerprintFailed(p)
            default: break
            }
        }
        let step: FingerprintStep?
        if keys == nil || !(keys?.updateFingerprint == true || fingerprintUpdating) { step = nil }
        else if fingerprintUpdating, case .waiting(let code)? = update { step = .waiting(code: code) }
        else { step = .changed(problem: fingerprintNote) }
        if ui.fingerprint != step { ui.fingerprint = step }
    }

    /// Why an Update fingerprint didn't take, in the link's words: what stopped it, then what would allow it; a Mac whose
    /// FERB doesn't know updates yet is said as such (kb PHN-656).
    public static func fingerprintFailed(_ p: LinkProblem) -> Note {
        if p.code == "mac_link_older" { return Note("err_mac_older") }
        return Note("err_mac_said", [p.detail, p.allow ?? ""].filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.joined(separator: " "))
    }

    private func refreshFingerprint() { fingerprintOf(ui.gate == .main ? api.state.keys : nil, api.link?.fingerprintUpdate) }

    /// The card's Scan the code: the scanner, over the chat (never the pairing pages).
    public func scanForFingerprint() {
        fingerprintNote = nil
        refreshFingerprint()
        show(.fingerprintScan)
    }

    /// A scanned or typed code from Update fingerprint on the Mac: a new Face ID / Touch ID key goes to the Mac with
    /// it; the card then shows the six digits to compare, and Done says so (PHN-849). The phone stays paired whatever
    /// happens.
    @discardableResult
    public func updateFingerprint(_ code: String) -> Task<Void, Never> {
        busy("fingerprint", tap: true) { [self] in
            let text = code.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { return }
            sheet = nil
            fingerprintUpdating = true
            fingerprintNote = nil
            fingerprintBefore = .some(api.link?.fingerprintUpdate)
            refreshFingerprint()
            AppLog.i("fingerprint update: asked")
            if case .failed(let e) = await api.updateFingerprint(text) {
                AppLog.i("fingerprint update refused: \(e.linkCode ?? e.code)")
                fingerprintUpdating = false
                fingerprintNote = e.linkCode == FerbPhone.noFingerprint ? Note("fingerprint_none") : Self.errorNote(e)
            }
            refreshFingerprint()
        }
    }

    /// "I've installed it — pair now" on the phone-first page: the pairing page (kb PHN-829).
    public func choosePair() {
        pairChosen = true
        recheck()
    }

    // ---- the account (kb PHN-827..829) -------------------------------------------------------------------------------

    /// Wires the account's sign-ins to the app: a different account than the last one here forgets the Mac paired under
    /// it (a phone pairs only within one account, PHN-828); a sign-in says who is signed in.
    private func followAccount() {
        account.onSignedIn = { [weak self] info, changed in
            guard let self else { return }
            pairChosen = false
            if changed {
                AppLog.i("a different account signed in: the Mac paired under the other one is forgotten")
                Task { await self.forgetHere(quiet: true) }
            }
            note(Note("signin_signed_in_as", info.email))
            recheck()
            bindTried = false
            bindIfNeeded()
        }
        // signed out by the site (kb REL-453): only asked to sign in again, still paired with its Mac (the same account
        // carries on); only a deleted account also leaves the Mac, as Sign out does
        account.onSignedOutBySite = { [weak self] reason in
            guard let self else { return }
            guard reason == "account_deleted" else {
                AppLog.i("the site ended the sign-in: sign in again; still paired")
                self.sheet = nil
                self.recheck()
                return
            }
            AppLog.i("the account was deleted: this phone leaves its Mac as on Sign out")
            busy("account") {
                self.sheet = nil
                await self.forgetHere(quiet: true)
                self.pairChosen = false
                self.recheck()
            }
        }
    }

    /// A pairing made before sign-in existed has no account on the Mac's side: the phone binds it (kb PHN-828) with the
    /// site's assertion for its link id, while signed in, paired, online and unlocked, at most once per unlock until the
    /// Mac says bound. `account_mismatch`: the Mac removed this phone (its words on the removed page); the Mac signed
    /// out, an unconfirmed account, no network: nothing changes, tried again at the next unlock (never unpaired).
    private func bindIfNeeded() {
        // pairedSince 0: a pairing just made (signed in, with the assertion): the gate's follow records its account
        guard !bindTried, !session.locked, let acct = account.account, prefs.pairedAccount == nil, prefs.pairedSince > 0,
              let l = api.link, l.paired, l.phase == .online else { return }
        bindTried = true
        Task { [self] in
            guard let endpoint = await api.endpointId(), !endpoint.isEmpty,
                  case .ok(let assertion) = await account.assertion(endpoint: endpoint) else { return }
            switch await api.bindAccount(assertion: assertion) {
            case .ok(true):
                if account.account?.id == acct.id {
                    prefs.pairedAccount = acct.id
                    AppLog.i("the pairing is bound to the account")
                }
            case .ok(false):
                break
            case .failed(let e):
                AppLog.i("binding the pairing: \(e.linkCode ?? e.code)")
                if e.linkCode == "account_mismatch" {
                    ui.removedWords = e.detail.isEmpty ? nil : e.detail
                    ui.macForgotPhone = true
                    recheck()
                }
            }
        }
    }

    /// Sign out: after its question in Settings, or at once from "Use another account" where the phone isn't paired
    /// (the phone-first page, the Mac's refusal of this account, its removal over it: kb PHN-842). This phone leaves its
    /// Mac first (best effort `phone.forget_self` through the link, then forgotten here), then the account: the site
    /// told first, everything here cleared whatever it said (PHN-843). The pending state is `busy` "account"; the
    /// sign-in shows, with a line when the site couldn't be told.
    @discardableResult
    public func signOut() -> Task<Void, Never> {
        busy("account", tap: true) { [self] in
            sheet = nil
            await forgetHere(quiet: true)
            await account.signOut()
            pairChosen = false
            // the refusal or removal that offered another account is over with this account
            ui.pairError = nil
            ui.pairErrorCode = nil
            ui.removedWords = nil
            ui.macForgotPhone = false
            recheck()
        }
    }

    /// Signing out is under way (Sign out, Use another account): the pages show its pending state (kb PHN-842).
    public var signingOut: Bool { ui.busy.contains("account") }

    /// Delete account (confirmed): the site must delete it; only then the same clearing as Sign out.
    @discardableResult
    public func deleteAccount() -> Task<Void, Never> {
        busy("account", tap: true) { [self] in
            ui.accountProblem = nil
            guard await account.delete() else {
                if account.account != nil { ui.accountProblem = Note("account_delete_failed") }
                return
            }
            sheet = nil
            await forgetHere(quiet: true)
            pairChosen = false
            recheck()
        }
    }

    /// Cancel on the codes screen: the half-made pairing is forgotten, ready to start again.
    @discardableResult
    public func cancelPairing() -> Task<Void, Never> {
        busy("pair") { [self] in
            ui.pairing = false
            _ = await api.forget()
        }
    }

    public func clearPairError() {
        ui.pairError = nil
        ui.pairErrorCode = nil
    }

    /// The pairing's error is the Mac's refusal of this phone's account (kb PHN-828): another account fixes it.
    public var pairAccountRefused: Bool { ui.pairErrorCode.map(Self.accountRefusals.contains) ?? false }

    // ---- chat -----------------------------------------------------------------------------------------------------

    /// His edit of the box's words. With `holding` (the chat's box, not an answer typed under a question) a paste that is
    /// wholly a web address, or one over the lab's limit, leaves the words and waits in the box as its thing (APP-1192,
    /// re.phone.given); for an address the Mac reads its page (`given.link`) so its tile can show it.
    public func typed(_ text: String, holding: Bool = false) {
        dictation?.cancel()
        let before = held.things.count
        draft = held.edited(from: draft, to: text, hold: holding)
        let urls = held.things.dropFirst(before).compactMap { t -> String? in if case .link(let u) = t.kind { return u } else { return nil } }
        if !urls.isEmpty { askLinkPages(urls) }
    }

    /// What he pasted that waits in the box as a thing (a page's tile, "Pasted text"), each at its place in his words.
    public private(set) var held = HeldThings()

    /// A held thing's ×: it and its words leave the box (the lab's ✕ drops it, APP-934).
    public func removeHeld(_ id: Int) { held.remove(id) }

    // ---- speaking to FERB (kb PHN-899, PHN-604, PHN-605) ------------------------------------------------------------

    /// What was in the message box, then the spoken words (one space between).
    public static func joinSpoken(_ before: String, _ said: String) -> String {
        if said.trimmingCharacters(in: .whitespaces).isEmpty { return before }
        if before.trimmingCharacters(in: .whitespaces).isEmpty { return said }
        return String(before.reversed().drop(while: { $0.isWhitespace }).reversed()) + " " + said
    }

    /// A tap on the microphone (kb PHN-899: tap to talk, no holding): while FERB listens the button is a cross and the
    /// tap stops it; otherwise it starts listening. Before the first use of this phone's kind of recognition FERB says
    /// what happens to his voice (`.voice`), then iOS asks for the microphone and speech recognition; with both, FERB
    /// listens until the cross or a minute, through pauses, and the words go into the message box after what is there.
    /// Nothing is recorded, stored or sent to the Mac; the words are never sent by themselves.
    @discardableResult
    public func voiceTap() -> VoicePress {
        if let d = dictation, !d.finishing { voiceStop(); return .done }
        // a new tap while the last words are still on their way: those words are kept now and a new one starts
        if let d = dictation { AppLog.i("voice: tapped while finishing; kept and started again"); d.cancel() }
        if dictation != nil || ui.gate != .main || session.locked { return .done }
        guard let input = voice, input.kind() != .none else { note(Note("voice_unavailable")); return .done }
        let kind = input.kind()
        if !prefs.voiceTold.contains(kind.rawValue) { show(.voice(kind)); return .done }
        if !micAllowed() { return .askMicrophone }
        voiceStarted = Date()
        partials = 0
        stopped = false
        limited = false
        spokenOnto = draft
        listening = true
        heardVoice = .silent
        mic = .readying
        AppLog.i("voice start kind=\(kind.rawValue)")
        let d = Dictation(input: input, kind: kind, words: { [weak self] said in
            guard let self else { return }
            self.partials += 1
            self.draft = Self.joinSpoken(self.spokenOnto, said)
        }, ended: { [weak self] end in self?.voiceEnded(end) }, later: { seconds, block in
            let task = Task { @MainActor in
                try? await Task.sleep(for: .seconds(seconds))
                if !Task.isCancelled { block() }
            }
            return { task.cancel() }
        }, ready: { [weak self] in
            guard let self, self.mic == .readying else { return }
            self.mic = .listening
            AppLog.i("voice ready after \(self.ms(since: self.voiceStarted)) ms")
        }, level: { [weak self] l in
            guard let self, self.mic == .listening else { return }
            self.micLevel = l
        }, frames: { [weak self] f in
            // one update a block (20 ms) while he speaks: Silk redraws only when a frame arrives, never on a timer
            guard let self, self.mic == .listening else { return }
            self.heardVoice = self.heardVoice.adding(f)
        }, limit: listenLimit, stopping: { [weak self] in
            guard let self else { return }
            AppLog.i("voice: a minute, stopping")
            self.limited = true
            self.finishing()
        })
        dictation = d
        d.start()
        return .done
    }

    /// The owner tapped the cross: the recogniser gives its last words, then they stay in the message box. Before it was
    /// ready, with nothing heard, it just stops.
    private func voiceStop() {
        guard let d = dictation else { return }
        if mic == .readying && d.text.isEmpty { d.cancel(); return }
        finishing()
        d.finish()
    }

    /// The cross or the minute: the last words are on their way (the spinner after them).
    private func finishing() {
        mic = .finishing
        micLevel = 0
        heardVoice = .silent
        stopped = true
    }

    /// The owner read the words on `.voice` and goes on: iOS's questions next, if they aren't answered.
    public func voiceTold(_ kind: SpeechKind) {
        prefs.voiceTold.insert(kind.rawValue)
        if case .voice = sheet { sheet = nil }
    }

    /// iOS's answer to the microphone and speech questions.
    public func microphoneAnswered(_ granted: Bool) { note(Note(granted ? "voice_ready" : "voice_denied")) }

    private func voiceEnded(_ end: Dictation.End) {
        let noSpeech = dictation?.lastNoSpeech ?? false
        dictation = nil
        listening = false
        mic = .idle
        micLevel = 0
        heardVoice = .silent
        switch end {
        case .words(let text):
            AppLog.i("voice end partials=\(partials) after \(ms(since: voiceStarted)) ms")
            draft = Self.joinSpoken(spokenOnto, text)
            // stopped, and nothing was heard: said, never nothing (kb PHN-643); the minute's end said too (PHN-899)
            if text.trimmingCharacters(in: .whitespaces).isEmpty && stopped { note(Note("voice_no_speech")) }
            else if limited { note(Note("voice_limit")) }
        case .failed(let languageMissing, let code):
            AppLog.i("voice error code=\(code) languageMissing=\(languageMissing) after \(ms(since: voiceStarted)) ms")
            draft = spokenOnto
            // no on-device speech for this language: Apple's service next time, after its words
            if languageMissing, let next = voice?.kind(), next == .service, !prefs.voiceTold.contains(next.rawValue) {
                show(.voice(next))
            } else {
                note(Note(Self.voiceFailure(languageMissing: languageMissing, noSpeech: noSpeech, code: code)))
            }
        }
    }

    /// Each way the recogniser can fail, in plain words (kb PHN-643; Android's voiceFailure); never nothing.
    static func voiceFailure(languageMissing: Bool, noSpeech: Bool, code: Int) -> String {
        if languageMissing { return "voice_language" }
        if noSpeech { return "voice_no_speech" }
        switch code {
        case -1: return "voice_network"        // Apple's recogniser not available now
        case AppModel.micStartFailed: return "voice_mic_busy"
        case 1101, 1107, 203, -1009, -1001: return "voice_network"   // the speech service unreachable or timed out
        default: return "voice_failed"
        }
    }

    /// AppleSpeech's code when the microphone couldn't start (another app holds it).
    public static let micStartFailed = -3

    /// Leaving the app or the lock: the microphone stops at once, and what was said stays in the box.
    private func stopListening() { dictation?.cancel() }

    /// Sends through the outbox (PHN-401): with the Mac off it waits there, visible and cancellable. Files go with it.
    @discardableResult
    public func send() -> Task<Void, Never> {
        busy("send") { [self] in
            // what he pasted as things goes back into his words at its places, exactly as pasted (APP-1192)
            let text = held.expanded(draft).trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty || !outgoing.chips.isEmpty { held.clear() }
            let files = transfers.ready
            // the temporary chat sends as the chat does (the owner, 2026-11-24, ORCH-715), to the Mac's memory only
            // (never the outbox): the box's files go to the Mac first, then the message with them; files already on the
            // Mac go with it now
            if temporary != nil {
                // the quote he chose goes with the words as `reply_to` (kb APP-1146), as in the chat
                if !outgoing.chips.isEmpty {
                    draft = ""
                    outgoing.send(text, onMac: files, temporary: true, replyTo: takeQuote())
                    if !files.isEmpty { transfers.sent() }
                    return
                }
                if text.isEmpty && files.isEmpty { return }
                draft = ""
                let quote = takeQuote()
                // his message shows at once as the chat shows his outbox, until the Mac's chat holds it (APP-1126)
                temporarySends += 1
                temporarySending = OutboxItem(id: "temporary-\(temporarySends)", text: text,
                                              createdAt: ISO8601DateFormatter().string(from: now()), state: "sending",
                                              waitingFor: nil, reason: nil, tried: false, attachments: files, replyTo: quote)
                if let t = lastTemporary { showTemporary(t) }
                var sent = false
                await callTemporary {
                    let r = files.isEmpty && quote == nil
                        ? await self.api.sendTemporary(text) : await self.api.sendTemporary(text, attachments: files, replyTo: quote)
                    if case .ok = r { sent = true }
                    return r
                } failed: { e in
                    self.draft = text
                    if let quote, self.composerQuote == nil { self.composerQuote = ComposerQuote(quote: quote, temporary: true) }
                    self.failed(e)
                }
                if sent && !files.isEmpty { transfers.sent() }
                return
            }
            // files in the box: the message shows at once and goes when its files are on the Mac (kb PHN-690, PHN-691)
            if !outgoing.chips.isEmpty {
                draft = ""
                // a send from the earlier days goes to today, where his message is (kb PHN-698)
                earlier = false
                outgoing.send(text, onMac: files, replyTo: takeQuote())
                if !files.isEmpty { transfers.sent() }
                return
            }
            if text.isEmpty && files.isEmpty { return }
            draft = ""
            earlier = false
            // the quote he chose goes with the words as `reply_to` (kb APP-1146) and comes back with them if it fails
            let quote = takeQuote()
            let r = files.isEmpty && quote == nil ? await api.send(text) : await api.sendWith(text, attachments: files, replyTo: quote)
            switch r {
            case .ok(let item):
                if !files.isEmpty { transfers.sent() }
                if item.waitingFor == "unlock" { macLocked() }
            case .failed(let e):
                draft = text
                if let quote, composerQuote == nil { composerQuote = ComposerQuote(quote: quote, temporary: false) }
                failed(e)
            }
            await refresh()?.value
        }
    }

    /// The questions of APP-1168, asked only where something is lost: Remove on a message that wasn't sent; ending the
    /// temporary chat once it holds messages; ending Keep my Mac working while a task runs. Otherwise the act at once.
    @discardableResult
    public func ask(_ a: Ask) -> Task<Void, Never>? {
        let now: Bool
        switch a {
        case .endTemporary: now = temporary?.rows.isEmpty ?? true
        // the Mac's own count of the tasks running now
        case .endInsomnia: now = (ui.status?.insomnia?.working ?? 0) == 0
        default: now = false
        }
        if now { return confirmed(a) }
        show(.confirming(a))
        return nil
    }

    /// His Yes to an [ask]: the sheet goes and the act is done (its task, to wait for).
    @discardableResult
    public func confirmed(_ a: Ask) -> Task<Void, Never>? {
        if case .confirming = sheet { show(nil) }
        switch a {
        case .removeUnsent(let id): return cancelOutbox(id)
        case .removeSending(let id):
            removeSending(id)
            return nil
        case .endTemporary: return toggleTemporary()
        case .endInsomnia: return endInsomnia()
        }
    }

    @discardableResult
    public func cancelOutbox(_ id: String) -> Task<Void, Never> {
        busy("cancel:\(id)") { [self] in
            switch await api.cancel(outboxId: id) {
            case .ok(let c): if c.mayHaveArrived { note(Note("outbox_may_have_arrived")) }
            case .failed(let e): failed(e)
            }
            await refresh()?.value
        }
    }

    /// The tasks the Mac confirmed stopped from this phone: the short view and Watch live say "Stopped", then fold.
    public private(set) var stoppedTasks: Set<String> = []

    /// Stop needs no unlock (PHN-125: a locked connection can stop FERB) and is never queued.
    @discardableResult
    public func stop(_ taskId: String?) -> Task<Void, Never> {
        busy("stop:\(taskId ?? "")") { [self] in
            guard let taskId else { return }
            switch await api.stop(taskIds: [taskId]) {
            case .ok: stoppedTasks.insert(taskId); note(Note("stopped"))
            case .failed(let e): failed(e)
            }
        }
    }

    /// "Ask me again" (PHN-611): FERB stops using the Mac's screen without asking; the line goes. When it ends on the
    /// Mac (the owner came back, the Mac slept) the status says so too; no notification.
    @discardableResult
    public func endScreenUse() -> Task<Void, Never> {
        busy("screen-use") { [self] in
            switch await api.endScreenUse() {
            case .ok(let end):
                ui.status?.screenUse = end.screenUse
                note(Note("screen_use_ended"))
            case .failed(let e):
                failed(e)
            }
        }
    }

    // ---- insomnia mode (APP-980..APP-985) ----------------------------------------------------------------------

    /// "Keep my Mac working" turned on: its warning first (APP-980), never straight on.
    public func askInsomnia() { show(.insomnia) }

    /// Keep it working (APP-980, APP-984): the way he chose and his one Yes, signed like a setting (a sensitive change
    /// on the Mac, PHN-112). The sheet goes once the Mac took it.
    @discardableResult
    public func startInsomnia(variant: String, screenYes: Bool) -> Task<Void, Never> {
        busy("insomnia", tap: true) { [self] in
            guard let signer = await freshSigner(.insomnia) else { return }
            switch await unlocker.run({ await api.startInsomnia(variant: variant, screenYes: screenYes, signer: signer) }) {
            case .ok(let r):
                ui.status?.insomnia = r.insomnia
                // already on: said in the sheet, which stays with Close (phonemore.sheet.insomnia "Already on")
                if r.already && sheet == .insomnia { ui.said["insomnia"] = Note("insomnia_already") }
                else if sheet == .insomnia { sheet = nil }
                else if r.already { note(Note("insomnia_already")) }
            case .failed(let e):
                if case .NotSigned = e {} else { failed(e) }
            }
        }
    }

    /// End (plain: it only takes something away; no Face ID). Asked first only while a task runs ([ask], APP-1168). How
    /// it ended is said once from the Mac's status.
    @discardableResult
    public func endInsomnia() -> Task<Void, Never> {
        busy("insomnia-end", tap: true) { [self] in
            switch await api.endInsomnia() {
            case .ok(let r): ui.status?.insomnia = r.insomnia
            case .failed(let e): failed(e)
            }
        }
    }

    /// Lock my Mac (APP-983): the owner's button only; FERB never locks by itself.
    @discardableResult
    public func lockMac() -> Task<Void, Never> {
        busy("lock-mac", tap: true) { [self] in
            switch await api.lockMac() {
            case .ok(let r):
                if let i = r.insomnia { ui.status?.insomnia = i }
                if !r.text.isEmpty { note(Note("err_mac_said", r.text)) }
            case .failed(let e): failed(e)
            }
        }
    }

    /// It's fine: the notice is answered; FERB goes on.
    @discardableResult
    public func insomniaFine(_ noticeId: String) -> Task<Void, Never> {
        busy("insomnia-fine", tap: true) { [self] in
            switch await api.dismissInsomniaNotice(noticeId) {
            case .ok(let i): ui.status?.insomnia = i
            case .failed(let e): failed(e)
            }
        }
    }

    /// Show me (APP-983): the camera view; the library refuses it on the public relay and the view says why.
    public func showCamera() {
        sheet = .camera
        camera.start()
    }

    /// The app locked under the camera: unlock (one prompt) and look again.
    @discardableResult
    public func cameraAgain() -> Task<Void, Never> {
        busy("camera") { [self] in
            guard sheet == .camera, let p = prompts else { return }
            if camera.view?.needsUnlock == true {
                guard let s = p.signer(.lock, why: .open) else { return }
                switch await api.unlock(s) {
                case .ok: ui.needsMacUnlock = false
                case .failed(let e):
                    if case .NotSigned = e {} else { failed(e) }
                    return
                }
            }
            camera.start()
        }
    }

    public func closeCamera() {
        camera.stop()
        if sheet == .camera { sheet = nil }
    }

    /// "Stop everything on the Mac" (DMN-1, PHN-125): after the owner's confirmation; no prompt, never queued.
    @discardableResult
    public func stopEverything() -> Task<Void, Never> {
        busy("stop-all", tap: true) { [self] in
            switch await api.stopEverything() {
            case .ok:
                // "Stopped" with its tick on the sheet's own button, then the sheet folds and the Mac tab's row says it
                // (phonemore.sheet.stop); no toast
                if sheet == .stopAll { ui.said["stop-all"] = Note("sheet_stopped") }
                else { note(Note(ui.link?.phase == .online ? "stop_all_stopped" : "stop_all_done")) }
                _ = await api.status()
                await apply(nil, statusOnly: true)
            case .failed(let e):
                if sheet == .stopAll { sheet = nil }
                failed(e)
            }
        }
    }

    /// Where each result's Undo stands now (e3 §12a, PHN-890): the Mac's last answer to `undos`, `undo` or `putBack`, by
    /// the card's undo id. Until it answers, the card's own state (`can` when the outcome was made).
    public private(set) var undoNow: [String: UndoState] = [:]
    private var undoAsking: Set<String> = []

    public func undoState(_ t: UndoTarget) -> UndoState { undoNow[t.id] ?? UndoState(id: t.id, state: t.state, words: nil, why: nil) }

    /// Asks the Mac where these cards' Undo stands now, as they are drawn (FERB does not watch the disk, and no event
    /// reaches the phone, e3 §12a). Plain; a failure leaves the card as it was.
    @discardableResult
    public func askUndos(_ ids: [String]) -> Task<Void, Never>? {
        let new = ids.filter { !$0.isEmpty && undoAsking.insert($0).inserted }
        guard !new.isEmpty else { return nil }
        return Task { @MainActor [self] in
            defer { new.forEach { undoAsking.remove($0) } }
            if case .ok(let states) = await api.undos(ids: new) {
                for st in states where new.contains(st.id) { undoNow[st.id] = st }
            }
        }
    }

    /// Undo on a result, or Put it back after one (e3 §12a). Signed (Face ID / Touch ID first, PHN-112) only where the
    /// library says so (`t.signed`, e3 §13a, PHN-892); a reminder's or timer's goes at once, with only the unlock window.
    /// The Mac answers the state now, also for a stale card; a real failure shows the Mac's own sentence and the card
    /// keeps the state it had.
    @discardableResult
    public func undo(_ t: UndoTarget, back: Bool = false) -> Task<Void, Never> {
        busy("undo:" + t.id, tap: true) { [self] in
            // unsigned: the library never asks the signer, so none is made (no prompt, no key registration)
            let fresh: Signer? = t.signed ? await freshSigner(.yes) : Declined()
            guard let signer = fresh else { return }
            let r = await unlocker.run { back ? await api.putBack(id: t.id, signer: signer) : await api.undo(id: t.id, signer: signer) }
            switch r {
            case .ok(let st): undoNow[t.id] = UndoState(id: t.id, state: st.state, words: st.words, why: st.why)
            case .failed(.NotSigned): break
            case .failed(let e): failed(e)
            }
        }
    }

    /// The memory sheet's state: what Forget would delete (after the Mac said so; nil: the sheet shows the words), the
    /// memories forgotten here (their capsule goes) and the words he saved in place of FERB's (the capsule says them).
    public private(set) var forgetting: MemoryForget?
    public private(set) var memoriesForgotten: Set<String> = []
    public private(set) var memoryWords: [String: String] = [:]

    /// The answers (by row key) whose "Used N memories" line is open: each memory shows with Change (ORCH-831).
    public private(set) var memoriesOpen: Set<String> = []

    /// "Used N memories" pressed: its memories open in place, or close again.
    public func toggleMemories(_ key: String) {
        if memoriesOpen.contains(key) { memoriesOpen.remove(key) } else { memoriesOpen.insert(key) }
    }

    public func showMemory(_ m: UsedShown) {
        forgetting = nil
        show(.memory(m))
    }

    /// Save on the memory sheet: his words in place of the memory (`memory.edit`, sensitive: Face ID first).
    @discardableResult
    public func saveMemory(_ id: String, _ words: String) -> Task<Void, Never> {
        busy("memory-save", tap: true) { [self] in
            let text = words.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, let signer = await freshSigner(.yes) else { return }
            switch await unlocker.run({ await api.editMemory(id: id, content: text, signer: signer) }) {
            case .ok:
                memoryWords[id] = text
                if case .memory? = sheet { show(nil) }
            case .failed(let e):
                if case .NotSigned = e {} else { failed(e) }
            }
        }
    }

    /// Forget this, then Forget: the first press asks the Mac what would go (nothing is deleted), the second deletes it
    /// for good (`memory.forget`, sensitive: each signed).
    @discardableResult
    public func forgetMemory(_ id: String) -> Task<Void, Never> {
        busy("memory-forget", tap: true) { [self] in
            let confirm = forgetting != nil
            guard let signer = await freshSigner(.yes) else { return }
            switch await unlocker.run({ await api.forgetMemory(id: id, confirm: confirm, signer: signer) }) {
            case .ok(let f):
                if confirm {
                    memoriesForgotten.insert(id)
                    forgetting = nil
                    if case .memory? = sheet { show(nil) }
                } else {
                    forgetting = f
                }
            case .failed(let e):
                if case .NotSigned = e {} else { failed(e) }
            }
        }
    }

    /// Keep it, on the forget page: back to the memory's words.
    public func keepMemory() { forgetting = nil }

    /// "Let FERB work again" on the Mac tab's stopped row (APP-1165): FERB's stop is lifted only on his own press, signed
    /// with this phone's Face ID / Touch ID (`stop.lift` is sensitive, PHN-112).
    @discardableResult
    public func liftStop() -> Task<Void, Never> {
        busy("lift-stop", tap: true) { [self] in
            guard let signer = await freshSigner(.yes) else { return }
            switch await unlocker.run({ await api.liftStop(signer: signer) }) {
            case .ok:
                _ = await api.status()
                await apply(nil, statusOnly: true)
            case .failed(let e):
                if case .NotSigned = e {} else { failed(e) }
            }
        }
    }

    @discardableResult
    public func loadOlder() -> Task<Void, Never> {
        busy("older") { [self] in
            guard let conv = ui.conversation, ui.older == .available else { return }
            if case .failed(let e) = await api.loadOlder(conversation: conv), case .NeedsUnlock = e { macLocked() }
            await refresh()?.value
        }
    }

    // ---- questions (PHN-415, PHN-417, PHN-470) ----------------------------------------------------------------------

    /// Sends an answer. Where the Mac's status says the answer needs the phone's proof, Face ID / Touch ID (on a phone
    /// without it, the lock key's prompt) is asked up front; a plain No and an empty answer never ask. A refusal still
    /// asks once, as before (AnswerFlow). Kb PHN-520.
    @discardableResult
    public func answer(_ approvalId: String, _ input: AnswerInput) -> Task<Void, Never> {
        busy("answer:\(approvalId)") { [self] in
            guard let p = prompts else { return }
            let q = ui.questions.first { $0.approvalId == approvalId }
            let declines: Bool
            switch input {
            case .approve(let granted, _): declines = !granted
            case .words(let text): declines = text.isEmpty
            default: declines = false
            }
            var upfront: KeyKind?
            // "until I'm back" needs the app's unlock (the locked path unlocks and tries once more), never Face ID
            let untilBack: Bool
            if case .untilBack = input { untilBack = true } else { untilBack = false }
            if let q, q.needsProof, !declines, !untilBack { upfront = q.needs?.fingerprint == true ? .strong : .lock }
            let flow = AnswerFlow(api: api, keys: { [api] in api.state.keys }, signer: { kind in p.signer(kind, why: .yes) })
            answered(approvalId, await flow.answer(approvalId, input, upfront: upfront))
        }
    }

    private func answered(_ approvalId: String, _ r: Answered) {
        switch r {
        case .sent:
            refresh()
        case .notSent: break
        case .needsPairingAgain: note(Note(ui.keys?.updateFingerprint == true ? "answer_needs_fingerprint" : "answer_needs_pairing"))
        case .failed(let e) where e.linkCode == NotWaiting.code: notWaiting(approvalId)
        case .failed(let e): failed(e)
        }
    }

    /// The chat's questions as last read, the temporary chat's too.
    private var chatQuestions: [QuestionItem]? {
        lastView.map { $0.questions + (lastTemporary?.transcript.questions ?? []) }
    }

    /// The ids closed here that stay closed (kb PHN-108, [NotWaiting.still]); kept so.
    private func stillClosed(_ view: TranscriptView?, _ status: PhoneStatus?) -> Set<String> {
        let items = view.map { $0.questions + (lastTemporary?.transcript.questions ?? []) }
        let still = NotWaiting.still(prefs.notWaiting, items, status)
        prefs.notWaiting = still
        return Set(still.map(\.id))
    }

    /// The Mac refused his answer because the question no longer waits (kb PHN-108: answered on the Mac, or ended): its
    /// card closes at once and stays closed till the Mac's chat says more of it ([NotWaiting]), with one short line.
    private func notWaiting(_ approvalId: String) {
        prefs.notWaiting = NotWaiting.close(prefs.notWaiting, approvalId, chatQuestions)
        note(Note("question_gone"))
        closedChanged()
    }

    /// Closed questions changed: the chat, the temporary chat and the notifications are drawn again without them.
    private func closedChanged() {
        if let t = lastTemporary { showTemporary(t) }
        statusChanged()
    }

    /// After the chat synced (the app opened, the link back): the Mac's list of what waits, read now, closes every open
    /// question of the chat it doesn't hold (kb PHN-108): one answered on the Mac while this phone was away, or whose
    /// entry the Mac's chat left open. One cheap call, only when the chat holds an open question.
    private func checkWaiting() async {
        guard case .ok(let v?) = await api.transcript() else { return }
        let items = v.questions + (lastTemporary?.transcript.questions ?? [])
        let known = Set(prefs.notWaiting.map(\.id))
        guard items.contains(where: { q in q.open && q.approvalId.map { !known.contains($0) } ?? false }) else { return }
        guard case .ok(let status) = await api.status() else { return }
        let stale = NotWaiting.unlisted(items, status).filter { !known.contains($0) }
        if stale.isEmpty { return }
        AppLog.i("questions no longer waiting on the Mac: \(stale.count)")
        prefs.notWaiting = stale.reduce(prefs.notWaiting) { NotWaiting.close($0, $1, items) }
        if let t = lastTemporary { showTemporary(t) }
        refresh()
    }

    /// A hidden answer (PHN-109, PHN-110; kb PHN-536): the typed UTF-16 units go into the library's [SecretInput] one
    /// at a time (each a plain number, so the secret never becomes a String here), `units` is overwritten with zeros
    /// at once, before anything else happens, and the SecretInput is emptied when the answer ends, whether it was
    /// sent, refused or the prompt was cancelled (the owner types it again then). Nothing the model keeps holds it.
    @discardableResult
    public func answerHidden(_ approvalId: String, units: inout [UInt16]) -> Task<Void, Never> {
        let secret = SecretInput()
        for u in units { secret.push(unit: u) }
        for i in units.indices { units[i] = 0 }
        let what = "answer:\(approvalId)"
        return Task { [self] in
            defer { secret.clear() }
            guard let p = prompts, !ui.busy.contains(what) else { return }
            ui.busy.insert(what)
            defer { ui.busy.remove(what) }
            let flow = AnswerFlow(api: api, keys: { [api] in api.state.keys }, signer: { kind in p.signer(kind, why: .yes) })
            answered(approvalId, await flow.answerHidden(approvalId, secret: secret))
        }
    }

    // ---- files (PHN-113, PHN-115, PHN-121, PHN-127) ----------------------------------------------------------------

    /// The Files tab opened: the Mac's recent files for this phone (the Mac's unlock: asked once if its window closed)
    /// and the places' counts, read only when cheap (no prompt; left out when they can't be read).
    @discardableResult
    public func filesOpened() -> Task<Void, Never>? {
        if session.locked || api.link?.phase != .online { return nil }
        let recent = loadRecent()
        if !ui.files.counts.isEmpty { return recent }
        return Task {
            await recent.value
            var counts: [String: Int64] = [:]
            for place in Self.places {
                guard case .ok(let f) = await api.files(path: place, signer: nil) else { break }
                counts[place] = Int64(f.total)
            }
            ui.files.counts = counts
        }
    }

    // MARK: The chat's viewer (the owner, 2026-12-05; Viewer.swift)

    /// What the chat's viewer has open, if anything: a box over the chat's own place, never a new screen.
    public internal(set) var viewer: ViewerState?

    // MARK: What his messages' files are on the Mac (APP-1189)

    /// What each of his messages' files is on the Mac, by its path: asked once per path while the app runs.
    public private(set) var given: [String: GivenThing] = [:]
    /// A small picture of each of his messages' pictures, by path, newest kept (never on the public relays: the Mac
    /// refuses it there).
    public private(set) var givenPictures: [String: Data] = [:]
    @ObservationIgnored private var givenAsked = Set<String>()
    @ObservationIgnored private var givenPictureOrder: [String] = []
    /// The most paths one ask takes (the Mac's `phone.things` takes 24), and the small pictures kept at once.
    public static let givenMost = 24
    public static let givenPicturesKept = 40

    /// Asks the Mac what these files are (when a message with them is drawn): each path once; one not answered (locked,
    /// offline) is asked again the next time it is drawn. Never asks for the fingerprint: the tiles show their names
    /// till the phone is unlocked.
    @discardableResult
    public func askGiven(_ paths: [String]) -> Task<Void, Never>? {
        let new = Array(paths.filter { $0.hasPrefix("/") && givenAsked.insert($0).inserted }.prefix(Self.givenMost))
        guard !new.isEmpty else { return nil }
        return Task { @MainActor [self] in
            switch await api.givenThings(paths: new) {
            case .ok(let things):
                for t in things { given[t.path] = t }
                for t in things where t.kind == "picture" {
                    guard case .ok(let jpeg) = await api.givenPicture(path: t.path) else { continue }
                    givenPictures[t.path] = jpeg
                    givenPictureOrder.removeAll { $0 == t.path }
                    givenPictureOrder.append(t.path)
                    while givenPictureOrder.count > Self.givenPicturesKept { givenPictures[givenPictureOrder.removeFirst()] = nil }
                }
            case .failed:
                givenAsked.subtract(new)
            }
        }
    }

    // MARK: A pasted address's page, the pictures FERB shows (e3 §10c, §10e)

    /// A pasted address's page by its address, once read (`given.link`); an address whose ask failed (locked, offline)
    /// is asked again the next time it is drawn.
    public private(set) var linkPages: [String: LinkPage] = [:]
    @ObservationIgnored private var linkAsked = Set<String>()
    /// The addresses being asked now: their tiles show the grey square and bar.
    private var linkReading = Set<String>()
    public func linkAsking(_ url: String) -> Bool { linkReading.contains(url) }

    /// Asks the Mac for these addresses' pages (when a message with them is drawn): each once while the app runs.
    @discardableResult
    public func askLinkPages(_ urls: [String]) -> Task<Void, Never>? {
        let new = urls.filter { linkAsked.insert($0).inserted }
        guard !new.isEmpty else { return nil }
        linkReading.formUnion(new)
        return Task { @MainActor [self] in
            for url in new {
                defer { linkReading.remove(url) }
                switch await api.linkPage(url: url) {
                case .ok(let page): linkPages[url] = page
                case .failed: linkAsked.remove(url)
                }
            }
        }
    }

    /// The pictures FERB shows in its answers, by id, newest kept; one that can't come on this path (the shared relay)
    /// is simply not drawn.
    public private(set) var answerPictures: [String: Data] = [:]
    @ObservationIgnored private var pictureAsked = Set<String>()
    @ObservationIgnored private var pictureOrder: [String] = []

    /// Asks the Mac for these pictures' bytes (when an answer with them is drawn): each id once; one not answered
    /// (locked, offline, the shared relay) is asked again the next time it is drawn.
    @discardableResult
    public func askPictures(_ ids: [String]) -> Task<Void, Never>? {
        let new = ids.filter { pictureAsked.insert($0).inserted }
        guard !new.isEmpty else { return nil }
        return Task { @MainActor [self] in
            for id in new {
                switch await api.picture(id: id) {
                case .ok(let p?):
                    answerPictures[id] = p.bytes
                    if !p.kept { oneTimePictures.insert(id) }
                    pictureOrder.removeAll { $0 == id }
                    pictureOrder.append(id)
                    while pictureOrder.count > Self.givenPicturesKept { answerPictures[pictureOrder.removeFirst()] = nil }
                // ORCH-832: none from the Mac is a one-time picture that's gone (a kept one stays with its chat)
                case .ok(nil): picturesGone.insert(id)
                case .failed: pictureAsked.remove(id)
                }
            }
        }
    }

    /// ORCH-832: the pictures FERB showed that the Mac holds only for now (one-time) until he keeps them; the Keeps on
    /// their way; the one-time pictures the Mac no longer has (ORCH-807: memory only unless kept), drawn as their place
    /// with the Mac's line, "This one-time picture is gone."
    public private(set) var oneTimePictures = Set<String>()
    public private(set) var keepingPictures = Set<String>()
    public private(set) var picturesGone = Set<String>()

    /// His Keep on a one-time picture while it shows (`pictures.keep`, ORCH-832): kept on the Mac with its chat, the
    /// mark goes; refused (the Mac no longer has it), it is gone; not reached, Keep is there again.
    @discardableResult
    public func keepPicture(_ id: String) -> Task<Void, Never>? {
        guard oneTimePictures.contains(id), keepingPictures.insert(id).inserted else { return nil }
        return Task { @MainActor [self] in
            let r = await api.keepPicture(id: id)
            keepingPictures.remove(id)
            switch r {
            case .ok(true): oneTimePictures.remove(id)
            case .ok(false): break
            case .failed(.Refused):
                oneTimePictures.remove(id)
                answerPictures[id] = nil
                picturesGone.insert(id)
            case .failed: break
            }
        }
    }

    /// The Mac's recent files: made by FERB, fetched or sent by this phone (T-1211).
    @discardableResult
    public func loadRecent() -> Task<Void, Never> {
        busy("recent") { [self] in
            switch await unlocker.run({ await api.recentFiles(limit: Self.recentFilesCount) }) {
            case .ok(let r):
                ui.files.recent = r
                ui.files.recentNote = nil
            case .failed(let e):
                if case .NotSigned = e { return }
                ui.files.recentNote = Self.errorNote(e)
            }
        }
    }

    /// Searches names on the Mac, inside the folder open (or the whole home folder). Never by contents.
    @discardableResult
    public func search(_ query: String) -> Task<Void, Never>? {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty { return nil }
        let path = ui.files.folder?.path
        ui.files.search = SearchUi(query: q, path: path)
        return busy("search") { [self] in
            let r = await unlocker.run { await api.searchFiles(query: q, path: path) }
            guard var s = ui.files.search, s.query == q, s.path == path else { return }
            s.loading = false
            switch r {
            case .ok(let found): s.found = found
            case .failed(let e):
                if case .NotSigned = e { s.problem = Note("files_not_opened") } else { s.problem = Self.errorNote(e) }
            }
            ui.files.search = s
        }
    }

    /// The next page of matches, added under the ones shown (PHN-609: 500 a page, as many pages as the owner asks for).
    @discardableResult
    public func searchMore() -> Task<Void, Never>? {
        guard let s = ui.files.search, let next = s.found?.next else { return nil }
        return busy("more") { [self] in
            let r = await unlocker.run { await api.searchFiles(query: s.query, path: s.path, after: next) }
            guard var now = ui.files.search, now.query == s.query, now.path == s.path, now.found?.next == next, let had = now.found else { return }
            switch r {
            case .ok(var page):
                page.files = had.files + page.files
                now.found = page
            case .failed(let e): now.problem = Self.errorNote(e)
            }
            ui.files.search = now
        }
    }

    public func closeSearch() { ui.files.search = nil }

    /// A found or recent file: a folder opens in the browser (the search closes), a file is fetched as from a folder.
    public func openFound(_ f: FoundFile) {
        if f.dir {
            closeSearch()
            openFolder(f.path)
        } else {
            transfers.fetch(f.path, name: f.name, size: Int64(f.size), keyPlace: false)
        }
    }

    /// Gets the open folder whole (PHN-13): the Mac lists every file under it, then each is fetched into this phone's
    /// fetched files. A key place's folder is not fetched whole (each of its files asks for Face ID by itself).
    @discardableResult
    public func fetchFolder() -> Task<Void, Never> {
        busy("tree") { [self] in
            guard let f = ui.files.folder, !f.locked else { return }
            switch await unlocker.run({ await api.tree(path: f.path, signer: nil) }) {
            case .ok(let tree):
                if tree.files.isEmpty { note(Note("files_tree_empty")) } else { transfers.fetchFolder(tree) }
            case .failed(let e):
                if case .NotSigned = e { return }
                ui.files.problem = filesNote(e)
                filesRetry = { [weak self] in _ = self?.fetchFolder() }
            }
        }
    }

    /// What the red problem box's Try again does (phonemore.files, Couldn't open): the same call once more.
    @ObservationIgnored private var filesRetry: (() -> Void)?

    /// Try again on a folder that couldn't be opened, read further or listed whole.
    public func retryFiles() {
        let again = filesRetry
        filesRetry = nil
        ui.files.problem = nil
        again?()
    }

    /// A folder the owner picked in the system's folder picker: sent whole to the Mac.
    @discardableResult
    public func sendFolder(_ url: URL, forChat: Bool) -> Task<Void, Never> {
        busy("stage") { [self] in
            let local = self.local
            let folder = await Task.detached { local.folder(url) }.value
            guard let folder else { return note(Note("files_folder_unreadable")) }
            if folder.files.isEmpty {
                local.release(folder)
                return note(Note("files_folder_empty"))
            }
            transfers.sendFolder(folder, forChat: forChat)
        }
    }

    /// A file on a finished task's result card (kb PHN-535): fetched by the task and its place; opened on a tap.
    public func fetchTaskFile(_ taskId: String, index: Int, name: String) {
        transfers.fetchTaskFile(taskId, index: UInt64(index), name: name)
    }

    /// Opens a folder of the Mac; a key place asks for Face ID / Touch ID for that very path first (PHN-121).
    @discardableResult
    public func openFolder(_ path: String, keyPlace: Bool = false) -> Task<Void, Never> {
        busy("folder") { [self] in
            ui.files.loading = path
            ui.files.problem = nil
            let r = await unlocker.withProof(keyPlace, .file) { signer in await api.files(path: path, signer: signer) }
            ui.files.loading = nil
            switch r {
            case .ok(let f): ui.files.folder = f
            case .failed(let e):
                ui.files.problem = filesNote(e)
                filesRetry = { [weak self] in _ = self?.openFolder(path, keyPlace: keyPlace) }
            }
        }
    }

    /// The open folder's next page, added under the entries shown (PHN-609: 500 a page, as many pages as the owner
    /// asks for); a key place's folder asks for Face ID / Touch ID for its path again, as opening it did (PHN-121).
    @discardableResult
    public func folderMore() -> Task<Void, Never>? {
        guard let f = ui.files.folder, let next = f.next else { return nil }
        return busy("more") { [self] in
            let r = await unlocker.withProof(f.locked, .file) { signer in await api.files(path: f.path, signer: signer, after: next) }
            guard let now = ui.files.folder, now.path == f.path, now.next == next else { return }
            switch r {
            case .ok(var page):
                page.entries = now.entries + page.entries
                ui.files.folder = page
            case .failed(let e):
                ui.files.problem = filesNote(e)
                filesRetry = { [weak self] in _ = self?.folderMore() }
            }
        }
    }

    /// Up one folder; from a place, back to the places.
    public func folderUp() {
        guard let f = ui.files.folder else { return }
        if let parent = f.parent, !Self.places.contains(f.path), f.path != "~" {
            openFolder(parent)
        } else {
            ui.files.folder = nil
            ui.files.problem = nil
        }
    }

    /// A folder opens (its task returned), a file is fetched.
    @discardableResult
    public func openEntry(_ e: FileEntry) -> Task<Void, Never>? {
        if e.dir { return openFolder(e.path, keyPlace: e.locked) }
        transfers.fetch(e.path, name: e.name, size: Int64(e.size), keyPlace: e.locked)
        return nil
    }

    /// The owner opened or shared a fetched file in another app (his tap: Quick Look's or the share sheet's): a key
    /// place's copy goes when he is back (kb PHN-516).
    public func handedOut(_ key: String) {
        if transfers.list.first(where: { $0.key == key })?.keyPlace == true { openedKeyFiles.insert(key) }
    }

    /// Files the owner picked in the system's picker (their URLs): copied here, then sent to the Mac.
    @discardableResult
    public func sendFiles(_ urls: [URL], forChat: Bool) -> Task<Void, Never> {
        busy("stage") { [self] in
            if urls.isEmpty { return }
            let local = self.local
            let staged = await Task.detached { urls.compactMap(local.stage) }.value
            if staged.count < urls.count { note(Note("files_unreadable")) }
            // for the chat they wait in the message box until Send (kb PHN-690); from the Files tab the tap is the send
            if !staged.isEmpty {
                if forChat { outgoing.pick(staged) } else { transfers.send(staged, forChat: false) }
            }
        }
    }

    /// A file's cross in the message box: it goes; nothing was sent.
    public func unpick(_ key: String) { outgoing.unpick(key) }

    /// A message with files: stop it while its files go, try it again, send its words without the files, remove it.
    public func stopSending(_ id: String) { outgoing.cancel(id) }
    public func retrySending(_ id: String) { outgoing.retry(id) }
    @discardableResult
    public func sendTextOnly(_ id: String) -> Task<Void, Never>? { outgoing.textOnly(id) }
    public func removeSending(_ id: String) { outgoing.remove(id) }

    /// The files of a finished batch go to the composer, to send with a message.
    public func attachToChat(_ batch: String) {
        transfers.attach(batch)
        openChat()
    }

    /// Pauses a file, or the file under way in a batch.
    public func pause(_ key: String) {
        guard let t = transfers.list.first(where: { $0.key == key }) else { return }
        let running = t.batch.map { b in transfers.list.first { $0.batch == b && $0.phase == .running } } ?? t
        if let running { transfers.pause(running.key) }
    }

    private func filesNote(_ e: FerbError) -> Note {
        if case .NotSigned = e { return Note("files_not_opened") }
        return Self.errorNote(e)
    }

    // ---- Watch live (PHN-454) ----------------------------------------------------------------------------------------

    /// Watch live: never asked for on the public relay (its rule is said instead); elsewhere a full screen of its own.
    public func watchLive(_ taskId: String?) {
        guard let taskId else { return }
        let l = api.link
        if l?.path == .publicRelay || (l?.phase == .online && l?.bulkAllowed == false) {
            note(Note("not_on_shared_relay"))
            return
        }
        sheet = .live(taskId: taskId)
        live.start(taskId)
    }

    /// A running task's short view (kb PHN-725): its larger picture comes from the same live preview as Watch live.
    /// The trail of the request "How it went" shows (e3 §9b), read when it opens; nil while it loads or when it failed.
    public private(set) var trail: RequestPage?

    /// Opens "How it went" for `taskId` and reads its trail (one call, after the unlock when the Mac asks for it).
    public func showTrail(_ taskId: String) {
        trail = nil
        show(.trail(taskId: taskId))
        ui.busy.insert("trail")
        Task { @MainActor in
            let r = await unlocker.run { await api.request(taskId: taskId, trail: true) }
            ui.busy.remove("trail")
            guard sheet == .trail(taskId: taskId) else { return }
            switch r {
            case .ok(let page): trail = page
            case .failed(let e): say("trail", Self.errorNote(e), in: .trail(taskId: taskId))
            }
        }
    }

    public func showTask(_ taskId: String?, worker: String? = nil) {
        guard let taskId else { return }
        sheet = .task(taskId: taskId, worker: worker)
        let l = api.link
        if !(l?.path == .publicRelay || (l?.phase == .online && l?.bulkAllowed == false)) { live.start(taskId, worker: worker) }
    }

    /// A tap on one of the work row's round pictures (APP-1229, the owner: "if clicked on preview show that list here and
    /// only take to tasks if clicked on view tasks"): over the chat, never another tab or day. One task running: its
    /// short view; more: the list of every running task, each opening its short view.
    // decision: APP-1229
    public func workRowPicture(_ running: RunningUi, entry: String) {
        if running.tasks.count > 1 { show(.running) }
        else { showTask(running.tasks.first { $0.entry == entry }?.taskId ?? running.tasks.first?.taskId) }
    }

    /// The card rows on screen with their own pictures, by row (kb PHN-726; FERB.app's RowPreview): their keys.
    @ObservationIgnored private var rowPictureKeys: [String: [String]] = [:]
    /// The tasks whose card rows show their pictures now: the work row leaves their circles out (APP-891).
    public private(set) var tasksWithRowPictures: Set<String> = []

    /// The work row is on screen with these tasks' pictures (empty: it went), kb PHN-725. A request in parts on screen
    /// shows its running parts' own (the owner, 2026-12-05), and the work row then leaves that task out (APP-891).
    public func workRowShown(_ ids: [String]) {
        workRowIds = ids
        updatePictures()
    }

    /// A card on screen with its rows' pictures (`keys`, Thumbnails.key of task and step); empty: it went (kb PHN-726).
    public func rowPictures(_ row: String, _ keys: [String]) {
        rowPictureKeys[row] = keys.isEmpty ? nil : keys
        updatePictures()
    }

    /// Asks for the pictures on screen: only while the app is unlocked and in front and the path carries pictures.
    private func updatePictures() {
        let rows = rowPictureKeys.values.flatMap { $0 }
        let taken = Set(rows.compactMap { $0.split(separator: "\u{1F}").first.map(String.init) })
        if taken != tasksWithRowPictures { tasksWithRowPictures = taken }
        let l = api.link
        let bulk = l?.phase == .online && l?.bulkAllowed == true && l?.path != .publicRelay
        let want = rows + workRowIds.filter { !taken.contains($0) }
        thumbnails.show(!session.locked && session.front && bulk ? want : [])
    }

    /// The Mac's window closed under the preview: unlock (one prompt) and watch again.
    @discardableResult
    public func watchAgain() -> Task<Void, Never> {
        busy("live") { [self] in
            guard case .live(let taskId) = sheet, let p = prompts else { return }
            if live.view?.needsUnlock == true {
                guard let s = p.signer(.lock, why: .open) else { return }
                switch await api.unlock(s) {
                case .ok: ui.needsMacUnlock = false
                case .failed(let e):
                    if case .NotSigned = e {} else { failed(e) }
                    return
                }
            }
            live.start(taskId)
        }
    }

    public func closeLive() {
        live.stop()
        if case .live = sheet { sheet = nil }
    }

    // ---- Terminal (HAND-730, PHN-857) ---------------------------------------------------------------------------------

    /// The Mac tab's Terminal row: this phone's own Face ID / Touch ID, the Mac's signed `pty.open`, then the list full
    /// screen. Hidden while the paired Mac's FERB has no terminals (`mac_link_older`).
    public var terminalShown: Bool { terminal.map { !$0.unsupported } ?? false }

    @discardableResult
    public func openTerminal() -> Task<Void, Never> {
        busy("terminal", tap: true) { [self] in
            guard let t = terminal else { return }
            if await t.open() { show(.terminal) }
        }
    }

    /// Terminal's ×: the list and any terminal go, and the grant with them (`pty.leave`).
    public func closeTerminal() {
        if sheet == .terminal { show(nil) } else { terminal?.leave() }
    }

    // ---- FERB's settings (PHN-404, PHN-112, PHN-133) ----------------------------------------------------------------

    @discardableResult
    public func openSettings() -> Task<Void, Never> {
        busy("settings", tap: true) { [self] in
            show(.settings)
            ui.said["settings"] = nil
            switch await unlocker.run({ await api.settings() }) {
            case .ok(let values): ui.settings = MacSettings.rows(values)
            case .failed(let e):
                if case .NotSigned = e {
                    if ui.settings == nil && sheet == .settings { sheet = nil }
                } else if ui.settings == nil && sheet == .settings {
                    // the sheet stays and says it in red with Try again (phonemore.sheet.settings "Couldn't read")
                    let n = Self.errorNote(e)
                    ui.said["settings"] = n.key == "err_offline" ? Note("sheet_settings_unreachable") : n
                } else {
                    // the words' own fix (the way to the Mac, its unlock), else the read again after the library's own
                    // failure; never after the Mac's No (APP-1165)
                    note(Self.errorNote(e).orAgain(.settings))
                }
            }
        }
    }

    /// One change, one prompt: the Face ID / Touch ID key where the phone has one, else the lock key (PHN-133).
    @discardableResult
    public func setSetting(_ key: String, valueJson: String) -> Task<Void, Never> {
        busy("setting:\(key)", tap: true) { [self] in
            guard let spec = MacSettings.spec(key) else { return note(Note("err_app_older")) }
            guard let signer = await freshSigner(.setting) else { return }
            switch await unlocker.run({ await api.setSetting(key: key, valueJson: valueJson, signer: signer) }) {
            case .ok(let stored):
                let row = MacSettings.row(spec, stored)
                ui.settings = ui.settings?.map { $0.spec.key == key ? row : $0 }
                if case .days = sheet { sheet = .settings }
                // "Saved" with its tick under the switch (phonemore.sheet.settings "Saved")
                else if sheet == .settings, case .toggle = spec.kind { ui.said["saved:\(key)"] = Note("sheet_saved") }
            case .failed(let e):
                if case .NotSigned = e {} else { failed(e) }
            }
        }
    }

    /// A saved secret shown back to the owner (kb GATE-634): one prompt (the Face ID / Touch ID key where the phone has
    /// one), then the Mac's signed `secrets.show`. The value goes only to `shown`, which the card holds while it shows;
    /// it is never kept in the app's state. `failed`: the Mac's words when it refused ("" when he cancelled, or when the
    /// app's own note says why).
    @discardableResult
    public func showSecret(place: String, name: String, shown: @escaping @MainActor (String) -> Void,
                           failed: @escaping @MainActor (String) -> Void) -> Task<Void, Never> {
        busy("secret:\(place)/\(name)", tap: true) { [self] in
            guard let signer = await freshSigner(.secret) else { return }
            switch await unlocker.run({ await api.showSecret(place: place, name: name, signer: signer) }) {
            case .ok(let value):
                shown(value)
            case .failed(let e):
                switch e {
                case .Refused(let detail, _), .NotFound(let detail, _): failed(detail)
                case .NotSigned: failed("")
                default: failed(""); self.failed(e)
                }
            }
        }
    }

    /// The signer for one sensitive call (PHN-112, PHN-133): the Face ID / Touch ID key where the phone has one, else
    /// the lock key. A key made after the pairing that the Mac doesn't know yet is registered first (its one prompt, kb
    /// PHN-656). Nil when there is none (said) or the owner cancelled.
    func freshSigner(_ why: Why) async -> Signer? {
        guard let p = prompts else { note(Note("err_try_again")); return nil }
        if await api.unregisteredKeys()?.strong != nil {
            AppLog.i("\(why): registering the Face ID key first")
            let lock = p.signer(.lock, why: .keys) ?? Declined()
            let strong = p.signer(.strong, why: .keys) ?? Declined()
            switch await api.registerKeys({ kind in kind == .strong ? strong : lock }) {
            case .ok: ui.newKeys = false
            case .failed(let e):
                if case .NotSigned = e {} else { failed(e) }
                return nil
            }
        }
        guard let kind = unlocker.freshKind() else {
            note(Note(ui.keys?.updateFingerprint == true ? "needs_fingerprint_update" : "needs_pairing_again"))
            return nil
        }
        guard let signer = p.signer(kind, why: why) else { note(Note("err_try_again")); return nil }
        return signer
    }

    @discardableResult
    public func setSwitch(_ key: String, on: Bool) -> Task<Void, Never> { setSetting(key, valueJson: on ? "true" : "false") }

    @discardableResult
    public func setDays(_ key: String, text: String) -> Task<Void, Never>? {
        guard let days = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)), days >= 1 else {
            // in red under the field (phonemore.sheet.settings "Days: not a number")
            if case .days(key)? = sheet { ui.said["days:\(key)"] = Note("set_days_invalid") } else { note(Note("set_days_invalid")) }
            return nil
        }
        return setSetting(key, valueJson: String(days))
    }

    // ---- navigation and sheets ------------------------------------------------------------------------------------

    public func choose(_ t: PhoneTab) {
        if t == .chat {
            // choosing the Chat tab is a natural moment for the chat's day to move (kb PHN-697); on the chat already:
            // from the earlier days back to today, in today to its end (kb PHN-662, PHN-698)
            turnTheDay()
            if tab == .chat { if earlier { earlier = false } else { chatToEnd += 1 } }
        }
        tab = t
        switch t {
        case .tasks: loadTasks()
        case .files: filesOpened()
        case .chat: markRead()
        default: break
        }
    }

    /// "Try again" on the connection sheet (kb PHN-752): the link dials now; it never waits on the main thread.
    public func retryLink() {
        // it hands its word to the link's own lane and returns (as setOpen does): it never waits here
        api.retryLink()
    }

    /// "Earlier messages" (the home page's, or the pull and hold at the top of today's chat): the earlier days (kb PHN-696).
    public func openChat(focus: Bool = false) {
        tab = .chat
        earlier = true
        markRead()
        if focus { focusAsk = true }
    }

    /// The message box takes the cursor once (a tap on FERB's question's notification: he answers it there, kb PHN-739;
    /// a reply to a message, kb APP-1146).
    public private(set) var focusAsk = false
    public func focusTaken() { focusAsk = false }

    /// Back to today from the earlier days (kb PHN-698): its chat, or its home page while nothing was said on it.
    public func backToToday() {
        tab = .chat
        earlier = false
        turnTheDay()
    }

    public func show(_ s: AppSheet?) {
        func watching(_ x: AppSheet?) -> Bool { switch x { case .live, .task: return true; default: return false } }
        if watching(sheet) && !watching(s) { live.stop() }
        if sheet == .camera && s != .camera { camera.stop() }
        if sheet == .terminal && s != .terminal { terminal?.leave() }
        if sheet != s { ui.said = [:] }
        sheet = s
        if s == nil && pendingLocation != nil { showPending() }
    }

    public func note(_ n: Note?) { ui.note = n }

    /// Says `n` in `place` on the sheet it belongs to while that sheet shows (APP-1192), else as a toast.
    func say(_ place: String, _ n: Note, in shown: AppSheet) {
        if sheet == shown { ui.said[place] = n } else { note(n) }
    }

    /// Clears what a sheet said at `place` (a field typed again).
    public func unsay(_ place: String) { if ui.said[place] != nil { ui.said[place] = nil } }

    /// The profile's switches changed outside the model: read them again.
    public func refreshProfile() {
        settings = PhoneSettings(blockScreenshots: prefs.blockScreenshots, hideChecks: prefs.hideChecksOnLockScreen,
                                 pairedSince: prefs.pairedSince, shareCity: prefs.shareCity, lockOn: prefs.lockOnOpen)
    }

    public func hideChecks(_ on: Bool) {
        prefs.hideChecksOnLockScreen = on
        refreshProfile()
    }

    /// PHN-420 on iOS (kb PHN-810, PHN-811): every picture of the Mac out of screenshots and FERB hidden while the screen is
    /// recorded or mirrored.
    public func blockScreenshots(_ on: Bool) {
        prefs.blockScreenshots = on
        refreshProfile()
    }

    /// How many times this Mac was forgotten from here: the root's success tap follows it (PS-G38).
    public private(set) var forgotten = 0

    /// Forget this Mac (PHN-408): the fetched chat, the Mac, the keys and the files here go; the pairing screen comes.
    @discardableResult
    public func forget() -> Task<Void, Never> {
        busy("forget", tap: true) { [self] in
            let inSheet = sheet == .forget
            if !inSheet { sheet = nil }
            let told = await forgetHere(quiet: false, inSheet: inSheet)
            // the pairing is gone: a firm success tap as the sheet closes (phonemore.sheet.forget, PS-G38)
            if told != nil { forgotten += 1 }
            guard inSheet, sheet == .forget else { return }
            if told == false {
                // the Mac couldn't be told: said in the sheet, its button "Forgotten on this phone", then it closes
                ui.said["forget"] = Note("forget_mac_kept")
                try? await Task.sleep(for: .seconds(4))
            }
            if sheet == .forget { show(nil) }
        }
    }

    /// Forget this Mac's work: the Mac is told first when it can be (`link.forget`, the daemon's `phone.forget_self`,
    /// PHN-646), then everything of that pairing goes here. `quiet` (signing out, another account): no line about a Mac
    /// that couldn't be told, and none at all when no Mac was paired.
    /// Whether the Mac was told (nil: nothing was forgotten).
    @discardableResult
    private func forgetHere(quiet: Bool, inSheet: Bool = false) async -> Bool? {
        live.stop()
        camera.stop()
        let wasPaired = api.link?.paired == true
        if quiet && !wasPaired && prefs.pairedSince == 0 {
            // nothing paired: the link's identity stays (no Mac knows it)
            return nil
        }
        switch await api.forget() {
        case .ok(let told):
            statement = nil
            ui.macForgotPhone = false
            ui.removedWords = nil
            ui.macNeed = nil
            ui.needsMacUnlock = false
            pairChosen = false
            // PHN-646: the Mac removed this phone too, or it couldn't be told (then it still lists it until removed)
            AppLog.i("forgot the Mac; the Mac was \(told ? "told" : "not reachable")")
            if !told && !quiet && !inSheet { note(Note("forget_mac_kept")) }
            prefs.forgetPairing()
            temporary = nil
            lastTemporary = nil
            tab = .chat
            earlier = false
            presented = []
            viewer = nil
            transfers.clear()
            outgoing.clear()
            composerQuote = nil
            ui.mac = nil
            ui.macTasks = nil
            ui.files = FilesUi()
            ui.settings = nil
            ui.status = nil
            review.locked()
            refreshProfile()
            return told
        case .failed(let e):
            if inSheet && sheet == .forget { sheet = nil }
            failed(e)
            return nil
        }
    }

    /// The home screen's words for this moment (the lab's corpus, FerbDesign's words engine; kb PHN-507).
    public func homeWords(_ sky: SkyMoment) -> HomeTexts? {
        guard let corpus else { return nil }
        let link: String
        switch ui.link?.path {
        case .direct: link = "direct"
        case .ownRelay: link = "own"
        case .publicRelay: link = "shared"
        default: link = "offline"
        }
        let m = Moment(sky: sky, waiting: ui.work.waiting.count, done: ui.away.filter { $0.kind == .done }.count,
                       failed: ui.away.filter { $0.kind == .failed }.count, running: ui.work.running.count, link: link,
                       firstRun: ui.link?.paired != true, justPaired: prefs.justPaired,
                       lastOpen: previousOpen.map { Date(timeIntervalSince1970: $0) }, lastZone: previousZone)
        return HomeTexts(m, corpus: corpus)
    }

    /// The sky's place (PHN-420): the last coarse fix, rounded to 2 decimals, while the owner shares the city; else
    /// the time zone's principal place.
    public func skyPlace() -> SkyPlace {
        let zone = TimeZone.current.identifier
        if let c = coarse() { return SkyPlace(name: zone, latitude: c.latitude, longitude: c.longitude, zone: zone) }
        return SkyPlace.fromZone()
    }

    // ---- the exact location for a task (GATE-613, SENSE-420; kb PHN-537) -----------------------------------------------

    /// The owner said yes on the sheet: iOS's permission was asked by the screen first (`granted`); then one fix (at
    /// most [exactWait]) goes to the Mac, or the reason none does.
    @discardableResult
    public func shareLocation(_ requestId: String, granted: Bool) -> Task<Void, Never> {
        busy("location") { [self] in
            let l = locator
            let can = granted && (l?.allowed() ?? false)
            let fix = can ? await l?.exact(timeout: Self.exactWait) : nil
            let why: String? = fix != nil ? nil : (can ? L.s("loc_why_none") : L.s("loc_why_denied"))
            await answerLocation(requestId, fix, why, shared: true)
        }
    }

    /// The owner said no: the Mac is told at once, plainly.
    @discardableResult
    public func declineLocation(_ requestId: String) -> Task<Void, Never> {
        busy("location") { [self] in await answerLocation(requestId, nil, L.s("loc_why_no")) }
    }

    /// `shared`: he said Share once (the sheet stays and says how it went: "Sent to your Mac" with its tick, then it
    /// folds; or the red line and Close, phonemore.sheet.location); a No closes it at once.
    private func answerLocation(_ requestId: String, _ fix: LocationFix?, _ why: String?, shared: Bool = false) async {
        var here = false
        if case .location(let id) = sheet, id == requestId { if shared { here = true } else { sheet = nil } }
        locationAnswered()
        switch await api.answerLocation(requestId: requestId, fix: fix, whyNot: why) {
        case .ok:
            guard here, case .location(requestId)? = sheet else { return note(Note(fix != nil ? "exact_sent" : "exact_not_sent")) }
            ui.said["location"] = Note(fix != nil ? "sheet_exact_sent" : "sheet_exact_not_shared")
            if fix != nil {
                try? await Task.sleep(for: .seconds(1.2))
                if case .location(requestId)? = sheet { show(nil) }
            }
        case .failed(let e):
            if case .location(requestId)? = sheet { sheet = nil }
            failed(e)
        }
    }

    /// The owner's switch for sharing the city changed (the screen asked iOS first): read the profile again.
    public func cityChanged(granted: Bool) {
        // in red under the city's switch (phonemore.sheet.phone "City refused")
        if !granted { say("city", Note("city_denied"), in: .profile) }
        refreshProfile()
    }

    // ---- the temporary chat (the owner, 2026-11-23) -------------------------------------------------------------

    /// The dashed bubble: on starts a temporary chat (or shows the one already on), off ends it; the same bubble does
    /// both, on any device. A failed toggle says so and leaves the chat as it was.
    @discardableResult
    public func toggleTemporary() -> Task<Void, Never> { setTemporary(temporary == nil) }

    /// On or off as asked (the bubble, or a failed toggle's Try again: the same call once more, never the opposite one
    /// when it changed meanwhile on another device).
    @discardableResult
    public func setTemporary(_ on: Bool) -> Task<Void, Never> {
        busy("temporary", tap: true) { [self] in
            if on == (temporary != nil) { return }
            await callTemporary { await self.api.setTemporaryChat(on: on) } failed: { e in
                AppLog.i("temporary chat \(on ? "start" : "end") failed: \(e.linkCode ?? "")")
                // the words say to try again: the toast's Try again does it (APP-1165), unless what stopped it has its
                // own fix (out of reach: the link dials again; the unlock)
                self.note(Note(on ? "temporary_start_failed" : "temporary_end_failed",
                               action: Self.errorNote(e).action ?? .again(.temporary(on))))
            }
            if temporary != nil {
                tab = .chat
                earlier = false
            }
        }
    }

    /// A toggle or a send: its answer is the temporary chat after it; reads asked meanwhile run after it.
    private func callTemporary(_ call: @escaping @MainActor () async -> Outcome<TemporaryChat>,
                               failed: @MainActor (FerbError) -> Void) async {
        temporaryCalling = true
        temporaryReads += 1
        let r = await call()
        temporaryCalling = false
        temporarySending = nil
        switch r {
        case .ok(let t): showTemporary(t)
        case .failed(let e):
            if let t = lastTemporary { showTemporary(t) }
            failed(e)
        }
        if temporaryReadAfter {
            temporaryReadAfter = false
            showLastTemporary()
        }
    }

    /// Each `Change.temporary` (it went on or off on any device, or its watch brought a change or a live frame: streamed
    /// words, the plan line, a step, the answer): the temporary chat as the library holds it, from memory, as the chat's
    /// transcript is read on its changes (the owner, 2026-11-24, ORCH-715). A toggle or a send under way shows its own
    /// answer first; only the newest read is shown.
    @discardableResult
    func showLastTemporary() -> Task<Void, Never>? {
        if temporaryCalling {
            temporaryReadAfter = true
            return nil
        }
        temporaryReads += 1
        let mine = temporaryReads
        return Task { [weak self] in
            guard let self else { return }
            let r = await self.api.lastTemporaryChat()
            guard mine == self.temporaryReads, case .ok(let t) = r else { return }
            if let t { self.showTemporary(t) } else if self.lastTemporary != nil { self.temporaryEnded() }
        }
    }

    /// Reads the temporary chat from the Mac (the app opened, unlocked or back in front, the link up): whether one is on,
    /// and all of it; after that its watch keeps it. Shown while it is on, dropped once it is off. A read that fails
    /// changes nothing.
    @discardableResult
    func readTemporary() -> Task<Void, Never>? {
        if temporaryCalling {
            temporaryReadAfter = true
            return nil
        }
        temporaryReads += 1
        let mine = temporaryReads
        return Task { [weak self] in
            guard let self else { return }
            let r = await self.api.temporaryChat()
            guard mine == self.temporaryReads, case .ok(let t) = r else { return }
            self.showTemporary(t)
        }
    }

    /// The temporary chat as the Mac said it last (memory only), and his message in it on its way (reads of the chat
    /// wait while it goes, so none shows it twice).
    @ObservationIgnored private var lastTemporary: TemporaryChat?
    @ObservationIgnored private var temporarySending: OutboxItem?
    @ObservationIgnored private var temporarySends = 0

    /// The temporary chat as the Mac said it: its rows (FERB's words laid out by the library) while on, nothing off;
    /// his message on its way at its end until the send is answered.
    private func showTemporary(_ t: TemporaryChat) {
        // ended (on any device): its messages with files still on their way go too
        if lastTemporary != nil && !t.on { outgoing.dropTemporary(); dropTemporaryQuote() }
        lastTemporary = t.on ? t : nil
        // a question the Mac said no longer waits is no card in it either (kb PHN-108)
        let closed = Set(prefs.notWaiting.map(\.id))
        var open = t
        if !closed.isEmpty, let v = NotWaiting.strip(t.transcript, closed) { open.transcript = v }
        let shown = t.on ? TemporaryShown(open, sending: temporarySending) : nil
        if temporary != shown { temporary = shown }
        runTemporary()
    }

    /// The temporary chat ended (the library holds none now): the normal chat shows, and its messages with files still
    /// on their way go.
    private func temporaryEnded() {
        outgoing.dropTemporary()
        dropTemporaryQuote()
        lastTemporary = nil
        if temporary != nil { temporary = nil }
        runTemporary()
    }

    /// The temporary chat's work row: its turns' live lines and the Mac's running rows that are its.
    private func runTemporary() {
        let r = temporary.flatMap { t in
            RunningModel.of(t.transcript, status: statusPart(ui.status, temporary: true) ?? PhoneStatus(
                locked: false, words: true, stopped: false, questions: [], running: [], results: [], screenUse: nil), mac: nil)
        }
        if temporaryRunning != r { temporaryRunning = r }
    }

    // ---- a fix: FERB's way out of what stopped it (APP-1165) --------------------------------------------------------

    /// How long a button that opened something on the Mac says it is done.
    @ObservationIgnored public var fixDoneSeconds: Double = 1.2

    /// A fix's button pressed: `place` is where the fix shows (an answer's row, the insomnia card), `index` which of its
    /// buttons. One at a time per place: the pressed one says it is at work, a tap on another says FERB is still on it
    /// (kb PHN-656); one that opened something on the Mac says done a moment. It does only what its own button says:
    /// never answers a question, lifts a stop or changes what a question asks.
    @discardableResult
    public func fix(_ button: FixButton, at place: String, index: Int) -> Task<Void, Never> {
        busy("fix:\(place)", tap: true) { [self] in
            ui.fixing[place] = FixPress(index: index, done: false)
            let done = await runFix(button.act)
            if done && button.onMac {
                ui.fixing[place] = FixPress(index: index, done: true)
                try? await Task.sleep(nanoseconds: UInt64(fixDoneSeconds * 1_000_000_000))
            }
            ui.fixing[place] = nil
        }
    }

    /// What a fix's button shows: its words, with the spinner while it works or the tick once done.
    public func fixPhase(_ place: String, _ index: Int, _ button: FixButton) -> ActionPhase {
        guard let p = ui.fixing[place], p.index == index else { return .idle }
        return p.done ? .done(button.words) : .working(button.words)
    }

    /// The button's act; true when it went (a place opened on the Mac, a message on its way).
    private func runFix(_ act: FixButton.Act) async -> Bool {
        switch act {
        case .resend(let r):
            return await sendAgain(r)
        case .send(let words):
            return await sendAgain(Resend(words))
        case .useRuntime(let runtime, let roles, let then):
            guard let signer = await freshSigner(.setting) else { return false }
            switch await unlocker.run({ await api.useRuntime(runtime: runtime, roles: roles, signer: signer) }) {
            case .ok: break
            case .failed(let e):
                if case .NotSigned = e {} else { failed(e) }
                return false
            }
            // then his message again, as FERB.app does; FERB's own turn has none: the switch is all
            guard let then else { return true }
            return await sendAgain(then)
        case .openPlace(let pane, let tab, let page):
            guard let signer = await freshSigner(.openPlace) else { return false }
            switch await unlocker.run({ await api.openPlace(pane: pane, tab: tab, page: page, signer: signer) }) {
            case .ok: return true
            case .failed(let e):
                if case .NotSigned = e {} else { failed(e) }
                return false
            }
        case .openBrowser(let browser, let folder, let pair):
            guard let signer = await freshSigner(.browser) else { return false }
            switch await unlocker.run({ await api.openBrowser(browser: browser, folder: folder, pair: pair, signer: signer) }) {
            case .ok(nil): return true
            case .ok(let why?):
                // the Mac's own words for why that profile didn't pair
                note(Note("err_mac_said", why))
                return false
            case .failed(let e):
                if case .NotSigned = e {} else { failed(e) }
                return false
            }
        case .unlock:
            await unlockMac().value
            return true
        case .pairAgain:
            show(.forget)
            return true
        }
    }

    /// His message sent again as a typed one goes (a fix's Try again, a choice's words; APP-1165): to the temporary chat
    /// while it shows, else through the outbox (PHN-401), with the quote it carried. True when it went.
    private func sendAgain(_ r: Resend) async -> Bool {
        if temporary != nil {
            // his message shows at once, as the chat shows his outbox (APP-1126)
            temporarySends += 1
            temporarySending = OutboxItem(id: "temporary-\(temporarySends)", text: r.text, createdAt: ISO8601DateFormatter().string(from: now()),
                                          state: "sending", waitingFor: nil, reason: nil, tried: false, attachments: [], replyTo: r.replyTo)
            if let t = lastTemporary { showTemporary(t) }
            var sent = false
            await callTemporary {
                let out = r.replyTo == nil
                    ? await self.api.sendTemporary(r.text) : await self.api.sendTemporary(r.text, attachments: [], replyTo: r.replyTo)
                if case .ok = out { sent = true }
                return out
            } failed: { e in
                self.failed(e)
            }
            return sent
        }
        // a send from the earlier days goes to today, where his message is (kb PHN-698)
        earlier = false
        let out = r.replyTo == nil ? await api.send(r.text) : await api.sendWith(r.text, attachments: [], replyTo: r.replyTo)
        switch out {
        case .ok(let item):
            if item.waitingFor == "unlock" { macLocked() }
            await refresh()?.value
            return true
        case .failed(let e):
            failed(e)
            return false
        }
    }

    /// A toast's button (APP-1165): the toast goes and its action runs. This phone's Settings pages are opened by the
    /// screen (the model has no way to them).
    public func act(on n: Note) {
        if ui.note == n { note(nil) }
        guard let a = n.action else { return }
        switch a {
        case .redial: retryLink()
        case .unlock: unlockMac()
        case .pairAgain: show(.forget)
        case .scan: scanForFingerprint()
        case .ownRelay: show(.ownRelay)
        case .liftStop: liftStop()
        case .appSettings, .notificationSettings: break
        case .again(.temporary(let on)): setTemporary(on)
        case .again(.settings): openSettings()
        }
    }

    /// Try again on a message the Mac didn't take (APP-1165): its words (with what it quotes and its files already on the
    /// Mac) go again as a new message, and the one that wasn't sent goes once the new one is in the outbox. Why it
    /// failed is never shown in its raw words (ORCH-789). One job with its Remove (the same row).
    @discardableResult
    public func retryOutbox(_ item: OutboxItem) -> Task<Void, Never> {
        busy("cancel:\(item.id)", tap: true) { [self] in
            // a send from the earlier days goes to today, where his message is (kb PHN-698)
            earlier = false
            let again = item.attachments.isEmpty && item.replyTo == nil
                ? await api.send(item.text) : await api.sendWith(item.text, attachments: item.attachments, replyTo: item.replyTo)
            switch again {
            case .ok(let sent):
                _ = await api.cancel(outboxId: item.id)
                if sent.waitingFor == "unlock" { macLocked() }
            case .failed(let e):
                failed(e)
            }
            await refresh()?.value
        }
    }

    // ---- helpers ---------------------------------------------------------------------------------------------------

    func failed(_ e: FerbError) { note(Self.errorNote(e)) }

    /// Runs `block` once at a time per `what` (the screen greys the control while `ui.busy` holds it).
    @discardableResult
    /// One job of `what` at a time. A tap (`tap`) that comes while it still runs is never a silent no-op: it says FERB
    /// is still on it (kb PHN-656).
    func busy(_ what: String, tap: Bool = false, _ block: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        Task { [self] in
            if ui.busy.contains(what) {
                if tap { note(Note("still_working")) }
                AppLog.i("tap while \(what) is still working")
                return
            }
            ui.busy.insert(what)
            await block()
            ui.busy.remove(what)
        }
    }

    public static func errorNote(_ e: FerbError) -> Note {
        if e.linkCode == Unlocker.pairAgain { return Note("needs_pairing_again") }
        if e.linkCode == Unlocker.updateFingerprint { return Note("needs_fingerprint_update") }
        // a feature the paired Mac's FERB doesn't have yet: said, never a silent failure (kb PHN-656)
        if e.linkCode == "mac_link_older" || e.linkCode == "method_not_allowed" { return Note("err_mac_older") }
        if e.linkCode == "app_older" { return Note("err_app_older") }
        switch e {
        case .Offline: return Note("err_offline")
        case .NeedsBetterPath: return Note("err_needs_better_path")
        case .NeedsUnlock: return Note("err_needs_unlock")
        case .Refused, .NotFound: return Note("err_mac_said", e.detail)
        default:
            // the phone library's own failure: plain words, never its raw text (ORCH-789); the log keeps its code only
            AppLog.i("failed: \(e.code) \(e.linkCode ?? "-")")
            return Note("err_failed")
        }
    }

    /// The Mac's refusals of the phone's account at pairing (the link's error codes, kb PHN-828).
    public static let accountRefusals: Set<String> = ["account_mismatch", "mac_signed_out", "account_unconfirmed"]

    public static func pairNote(_ code: String?, _ detail: String?) -> Note {
        switch code {
        case "pair_window_closed": return Note("pair_expired")
        case "pair_secret_wrong", "bad_request", "refused": return Note("pair_wrong_code")
        case "device_limit": return Note("pair_limit")
        case "pair_denied": return Note("pair_denied")
        case "pair_busy": return Note("pair_busy")
        case "already_paired": return Note("pair_already")
        case "mac_unreachable", "offline": return Note("pair_unreachable")
        // the Mac's own words for an account it won't pair with (kb PHN-828): they name both accounts
        case let c? where accountRefusals.contains(c) && !(detail ?? "").isEmpty: return Note("err_mac_said", detail ?? "")
        default:
            // never a bare code or the link's raw words (ORCH-789); the log keeps the code only
            AppLog.i("pairing failed: \(code ?? "-")")
            return Note("err_failed")
        }
    }

    static func name(of tab: PhoneTab) -> String {
        switch tab {
        case .chat: "chat"
        case .tasks: "tasks"
        case .files: "files"
        case .mac: "mac"
        }
    }

    static func tab(named name: String) -> PhoneTab { PhoneTab.allCases.first { Self.name(of: $0) == name } ?? .chat }
}

extension AppSheet {
    var isLocation: Bool { if case .location = self { return true } else { return false } }
}

/// Where the model's prompts live, so the unlocker made in init can reach the ones the shell sets later.
@MainActor
private final class PromptBox {
    var prompts: Prompts?
    /// The model itself, for what init makes before it exists (Terminal's prompt, folders and notes).
    weak var model: AppModel?
}

/// No prompt could be shown: signs nothing (the library answers `not_signed`).
private final class Declined: Signer, @unchecked Sendable {
    func sign(payload: String) -> String? { nil }
}
