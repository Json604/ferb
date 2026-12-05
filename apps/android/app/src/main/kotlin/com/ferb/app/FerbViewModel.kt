package com.ferb.app

import androidx.annotation.StringRes
import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.ferb.app.model.AccountModel
import com.ferb.app.model.AccountUi
import com.ferb.app.model.Answer
import com.ferb.app.model.AnswerFlow
import com.ferb.app.model.Provider
import com.ferb.app.model.Answered
import com.ferb.app.model.ChatModel
import com.ferb.app.model.ChatRow
import com.ferb.app.model.Coarse
import com.ferb.app.model.Corpus
import com.ferb.app.model.Dictation
import com.ferb.app.model.SpeechKind
import com.ferb.app.model.VoiceInput
import com.ferb.app.model.HomeWords
import com.ferb.app.model.LiveWatch
import com.ferb.app.model.LocalFiles
import com.ferb.app.model.UnlockStatement
import com.ferb.app.model.MacSettings
import com.ferb.app.model.Moment
import com.ferb.app.model.Phase
import com.ferb.app.model.PhoneApi
import com.ferb.app.model.Question
import com.ferb.app.model.Questions
import com.ferb.app.model.SettingRow
import com.ferb.app.model.Transfers
import com.ferb.app.model.Outgoing
import com.ferb.app.model.Unlocker
import com.ferb.app.model.Why
import com.ferb.app.model.Work
import com.ferb.app.model.WorkItem
import com.ferb.app.model.WorkModel
import com.ferb.app.model.keys
import com.ferb.core.KeyHealth
import com.ferb.core.KeyKind
import com.ferb.core.KeyState
import com.ferb.core.Outcome
import com.ferb.core.PhoneState
import com.ferb.core.detail
import com.ferb.core.linkCode
import com.ferb.design.components.MarkKind
import com.ferb.design.components.PhoneTab
import com.ferb.design.sky.SkyMoment
import com.ferb.design.sky.SkyPlace
import com.ferb.mobile.AnswerInput
import com.ferb.mobile.Attachment
import com.ferb.mobile.Change
import com.ferb.mobile.FerbException
import com.ferb.mobile.FileEntry
import com.ferb.mobile.Folder
import com.ferb.mobile.FoundFile
import com.ferb.mobile.FoundFiles
import com.ferb.mobile.LinkPath
import com.ferb.mobile.LinkPhase
import com.ferb.mobile.LinkStatus
import com.ferb.mobile.MacInfo
import com.ferb.mobile.OlderState
import com.ferb.mobile.PhoneStatus
import com.ferb.mobile.RecentFiles
import com.ferb.mobile.SecretInput
import com.ferb.mobile.Signer
import com.ferb.mobile.TaskRow
import com.ferb.mobile.TranscriptView
import java.time.ZoneId
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.selects.select
import androidx.compose.ui.graphics.asImageBitmap
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

/**
 * What fills the screen: one at a time, nothing private before [MAIN] (PHN-835). [SIGN_IN]: signed out of FERB's
 * account, right after the lock and before anything else (kb PHN-827); [PAIR] starts with the phone-first page (kb PHN-829).
 */
enum class Gate { STARTING, FAILED, NO_SCREEN_LOCK, LOCKED, SIGN_IN, PAIR, CODES, REMOVED, MAIN }

/** Why the pairing screen shows again (or null on a first run). */
enum class PairReason { WIPED, REMOVED, KEYS, UNKNOWN }

/** Why the Mac's side needs the owner's fingerprint again while the app is open (kb PHN-649's card). */
enum class MacNeed { LAPSED, CANCELLED, OLD }

/** What slides up over the page. Only ids are kept (saved state holds no question words and never a private value). */
/**
 * What the owner pressed that is hard to undo and asks first (kb APP-1168; the owner, 2026-12-03): the shared question
 * (ui/Sheets.kt Confirm) names it and does it on his Yes. The terminal's Close, Stop everything, Forget this Mac, Sign
 * out and Delete account have sheets of their own in the same look.
 */
sealed interface Ask {
    /** A message that wasn't sent (the outbox's Remove or Cancel): its words go. */
    data class RemoveUnsent(val id: String) : Ask

    /** A message with files that didn't go (Remove): its words and the copies of its files here go. */
    data class RemoveSending(val id: String) : Ask

    /** End the temporary chat while it holds messages: they aren't kept. */
    data object EndTemporary : Ask

    /** End Keep my Mac working while a task runs: the Mac may sleep and the task stop. */
    data object EndInsomnia : Ask
}

sealed interface Sheet {
    data object Relay : Sheet
    data object Profile : Sheet
    data object Forget : Sheet
    data object TypeCode : Sheet
    data object Scan : Sheet
    data object OwnRelay : Sheet
    data object Notifications : Sheet
    data object Help : Sheet
    data object StopAll : Sheet
    data object Settings : Sheet
    data class Days(val key: String) : Sheet
    data class Live(val taskId: String) : Sheet

    /** A running task's short view (kb PHN-725; FERB.app's TaskShortView): its picture, title and line, Watch live, Stop. */
    data class Task(val taskId: String, val worker: String? = null) : Sheet

    /** Every running task, each opening its short view: the work row's picture when more than one runs (APP-1229). */
    data object Running : Sheet

    /** The review of what FERB learned (MEM-485: the day's note's Review): the list, as the Mac's To check. */
    data object Review : Sheet

    /** The sites a task contacted (FERB.app's "Sites visited" list), by the chat row that has them. */
    data class Sites(val row: String) : Sheet

    /** "How it went" (re.phone.request, e3 §9b): each site FERB used for this request, what it took there, the one chosen. */
    data class Trail(val taskId: String) : Sheet

    /** The words before the owner's first use of speaking to FERB, for this phone's kind of recognition (PHN-604). */
    data class Voice(val kind: SpeechKind) : Sheet

    /** The Mac asks for this phone's exact location once, for a task (GATE-613); the owner says yes or no here. */
    data class Location(val requestId: String) : Sheet

    /** The words before Android's own question, when the owner turns on sharing the city (SENSE-420). */
    data object City : Sheet

    /** What keeps FERB's questions from reaching this phone, with the tap that fixes it (kb PHN-765). */
    data class CantNotify(val blocker: NotifyBlocker) : Sheet

    /** The connection control's sheet (kb PHN-752): which Mac, how the link stands, its path, Try again. */
    data object Connection : Sheet

    /** Insomnia mode's warning before the phone turns it on (APP-980): the two ways, the one Yes, Keep it working. */
    data object Insomnia : Sheet

    /** The question before something hard to undo he pressed (kb APP-1168): the act it asks about. */
    data class Confirming(val ask: Ask) : Sheet

    /** Show me (APP-983): the Mac's camera while this shows; screenshots as the owner's switch says (PHN-810). */
    data object Camera : Sheet

    /** FERB's account on this phone (kb PHN-827): who is signed in, Sign out, Delete account. */
    data object Account : Sheet
    data object SignOut : Sheet
    data object DeleteAccount : Sheet

    /** Terminal (kb HAND-730, PHN-857): the Mac's terminal sessions, after the phone's own unlock (TerminalModel). */
    data object Terminal : Sheet

    /**
     * A memory an answer relied on, opened by its Change (re.phone.memory "Changing it", "Forget asks first"): his words
     * to change (Save) or Forget this, which shows what would go first.
     */
    data class Memory(val used: com.ferb.app.model.UsedShown) : Sheet
}

/**
 * What a sheet's own action came to, said in that sheet where it happened (the redesign keeps a sheet's result in the
 * sheet: phonemore.sheet.*, APP-1192): [at] the place (a row, the sheet's foot), [note] the words. It goes when the sheet
 * changes. The places: [LOCK_OFF], [KEYS], [CITY], [SETTINGS], [SAVED] + a setting's key, [DAYS], [STOPPED], [FORGOT],
 * [LOCATION_SENT], [LOCATION_NONE], [CODE], [INSOMNIA_ON], [DELETE].
 */
data class SheetSaid(val at: String, val note: Note) {
    companion object {
        const val LOCK_OFF = "lock-off"
        const val TRAIL = "trail"
        const val KEYS = "keys"
        const val CITY = "city"
        const val SETTINGS = "settings"
        const val SAVED = "saved:"
        const val DAYS = "days"
        const val STOPPED = "stopped"
        const val FORGOT = "forgot"
        const val LOCATION_SENT = "location-sent"
        const val LOCATION_NONE = "location-none"
        const val CODE = "code"
        const val INSOMNIA_ON = "insomnia-on"
        const val DELETE = "delete"
    }
}

/** What a tap on the microphone needs from the screen: nothing more, or Android's microphone question. */
enum class VoicePress { DONE, ASK_MICROPHONE }

/**
 * A short line for the owner, in the app's words (string resources) or the Mac's own; [inner] a line said inside it;
 * [action] the fix it offers, drawn in the toast as its one button (APP-1165): its words' own by default
 * ([NoteAction.of], one table, so every place that says these words offers it); a call's own Try again only where the
 * words have none.
 */
data class Note(@StringRes val res: Int, val words: String? = null, val inner: Note? = null, val action: NoteAction? = NoteAction.of(res)) {
    /**
     * Its toast goes by itself after [LAPSE_MS] only when it has no button (APP-1165). One with a button stays until he
     * presses it, closes it, or what it is about ends while it shows ([NoteAction.resolved]).
     */
    val lapses: Boolean get() = action == null

    companion object {
        /** The six seconds a toast without a button stays (the redesign's phone.toast). */
        const val LAPSE_MS = 6_000L
    }
}

/**
 * The one thing a note offers beside its words (APP-1165: a failure that has a fix shows it, never only words). [label]
 * is the button's words. The phone's own paths only: a note never answers a question, and lifts a stop only on his own
 * press, signed, as the Mac tab's row does.
 */
sealed class NoteAction(@StringRes val label: Int) {
    /** Try again: [run] makes the call that failed once more (the same call, the same path). */
    class TryAgain(val run: () -> Unit) : NoteAction(R.string.try_again)

    /** Try again while the Mac can't be reached: the link dials now, as the connection sheet's Try again (PHN-752). */
    data object Reconnect : NoteAction(R.string.try_again)

    /** Unlock: the Mac's chat unlocked with the phone's one prompt (PHN-649). */
    data object Unlock : NoteAction(R.string.mac_needs_unlock)

    /** Pair again: Forget this Mac (asked first, PHN-408), then the pairing page. */
    data object PairAgain : NoteAction(R.string.pair_again)

    /** Scan the code: the scanner, for the code FERB on the Mac shows after Update fingerprint (PHN-133). */
    data object ScanCode : NoteAction(R.string.scan_title)

    /** Your own relay: what it is and where it is set (the shared relay refused this, PHN-410). */
    data object OwnRelay : NoteAction(R.string.mac_own_relay_title)

    /** Let FERB work again: the stop lifted (`stop.lift`), signed after the phone's prompt, on his press only (PHN-112). */
    data object LiftStop : NoteAction(R.string.mac_lift_stop)

    /** Open settings: Android's page for FERB, where a permission he said no to is turned on (the screen opens it). */
    data object AppSettings : NoteAction(R.string.cant_notify_open_settings)

    /** What keeps FERB's notifications from this phone, fixed by its one tap (kb PHN-765; the screen does it). */
    data class Notifications(val blocker: NotifyBlocker) : NoteAction(blocker.fix)

    companion object {
        /**
         * The fix that goes with a note's words (APP-1165), the same on both phones: the Mac out of reach dials again,
         * the unlock, pairing again (the Forget sheet first), Update fingerprint's scan, the own relay, Let FERB work
         * again after Stop everything, and Android's page for a permission he said no to. Other words have none of
         * their own.
         */
        fun of(@StringRes res: Int): NoteAction? = when (res) {
            R.string.err_offline -> Reconnect
            R.string.err_needs_unlock -> Unlock
            R.string.needs_pairing_again -> PairAgain
            R.string.needs_fingerprint_update -> ScanCode
            R.string.err_needs_better_path -> OwnRelay
            R.string.stop_all_stopped -> LiftStop
            R.string.voice_denied, R.string.city_denied -> AppSettings
            R.string.notify_denied -> Notifications(NotifyBlocker.NOTIFICATIONS_OFF)
            else -> null
        }
    }

    /**
     * What the fix is for has ended, by what the phone knows now (APP-1165; the iPhone's the same): the Mac reached
     * again, its unlock window open, the fingerprint updated, a way to the Mac other than the shared relay, the stop
     * lifted (here or on the Mac). The toast
     * goes when this turns true while it shows; one already true when it came is never an ending (the app's word may be
     * older than the call's). The other fixes end only by his press or ×.
     */
    fun resolved(ui: UiState): Boolean = when (this) {
        Reconnect -> ui.link?.phase == LinkPhase.ONLINE
        Unlock -> ui.status?.locked == false
        ScanCode -> ui.keys?.updateFingerprint == false
        OwnRelay -> ui.link?.let { it.phase == LinkPhase.ONLINE && it.path != LinkPath.PUBLIC_RELAY } == true
        LiftStop -> ui.status?.stopped == false
        else -> false
    }
}

/** This phone's own switches, as the profile sheet shows them. [lockOn]: "Fingerprint to open" (kb PHN-835). */
data class PhoneSettings(val stayConnected: Boolean, val blockScreenshots: Boolean, val hideChecks: Boolean, val pairedSince: Long, val shareCity: Boolean = false,
    val lockOn: Boolean = true)

/** The prompts only the screen can show: the system's fingerprint prompt, with a key or without one. */
/** The calm line about the Mac's side once the app is open (PHN-641); never a control. */
enum class MacLine { OPENING, SLOW }

interface Prompts {
    fun signer(kind: KeyKind, why: Why = Why.OPEN): Signer

    /** The prompt alone (the app opens while the Mac can't be reached): true when the owner passed it. */
    suspend fun local(): Boolean
}

/** The Files tab: the places' counts, the folder open, the Mac's recent files and a search. */
data class FilesUi(
    val folder: Folder? = null,
    val loading: String? = null,
    val problem: Note? = null,
    /** The folder whose opening failed ([problem]): its Try again opens it again (the redesign's phonemore.files). */
    val failedPath: String? = null,
    val counts: Map<String, Long> = emptyMap(),
    /** The Mac's recent files for this phone (`recentFiles`), or null before (or when they couldn't be read: [recentNote]). */
    val recent: RecentFiles? = null,
    val recentNote: Note? = null,
    val search: SearchUi? = null,
)

/** A search of names on the Mac: what was asked, where, and what came back (or why nothing did). */
data class SearchUi(
    val query: String,
    val path: String?,
    val loading: Boolean = true,
    val found: FoundFiles? = null,
    val problem: Note? = null,
)

/**
 * The temporary chat while it is on (the owner, 2026-11-23; memory only, never the phone's store): its turns as the
 * chat's rows, its open questions and what of it runs (the status's rows marked `temporary`). Null: the normal chat.
 */
data class TemporaryUi(
    val id: String?,
    val rows: List<ChatRow>,
    val questions: List<Question> = emptyList(),
    val running: com.ferb.app.model.RunningUi? = null,
    /** Its requests by turn: the chat draws each as one slip (kb APP-1161). */
    val requests: Map<String, com.ferb.app.model.Request> = emptyMap(),
)

data class UiState(
    val gate: Gate = Gate.STARTING,
    val failure: String? = null,
    val pairReason: PairReason? = null,
    val pairing: Boolean = false,
    val pairError: Note? = null,
    /** The link's code for [pairError], when the Mac refused the pairing (its account refusals offer another account). */
    val pairErrorCode: String? = null,
    val link: LinkStatus? = null,
    val keys: KeyHealth? = null,
    val conversation: String? = null,
    val rows: List<ChatRow> = emptyList(),
    /** The requests among [rows] by their turn's entry: the chat draws each as one slip (kb APP-1161, Requests.group). */
    val requests: Map<String, com.ferb.app.model.Request> = emptyMap(),
    /** The work row above the message box (kb PHN-725): what runs, from the chat's live state; null when nothing does. */
    val running: com.ferb.app.model.RunningUi? = null,
    /** Each entry's calendar day (epoch days, the phone's zone): the chat's day dividers (kb PHN-627). */
    val days: Map<String, Long> = emptyMap(),
    /**
     * The chat's "today" (epoch days; ChatModel.chatDay, kb PHN-697), held: it moves only when the app opens or unlocks,
     * comes back to the front, or the Chat tab is chosen, so a day changing never moves the page under him. 0: not set
     * (screens then ask ChatModel.chatDay themselves).
     */
    val chatDay: Long = 0,
    /**
     * The Mac has really not been reachable (kb PHN-753): stopped for good, or not online for [FerbViewModel.LINK_LOST_AFTER_MS]
     * while the app is open and unlocked. Until then a link that isn't online is connecting, never an error.
     */
    val linkLost: Boolean = false,
    /** What the chat holds (the Tasks tab falls back to it when the Mac's own list can't be read). */
    val chatWork: Work = Work(emptyList(), emptyList(), emptyList()),
    val work: Work = Work(emptyList(), emptyList(), emptyList()),
    /** What finished or failed since the app was last open (the home screen's list and the corpus's counts). */
    val away: List<WorkItem> = emptyList(),
    val questions: List<Question> = emptyList(),
    /** The last answered question while nothing came after its turn (AC-G18: the "You answered" box after a reload). */
    val answeredLast: com.ferb.app.model.AnsweredLast? = null,
    val older: OlderState = OlderState.Unknown,
    val needsMacUnlock: Boolean = false,
    /** Why the Mac's side needs the fingerprint again: the card with its one button (PHN-649); null: nothing to do. */
    val macNeed: MacNeed? = null,
    /** The Mac doesn't know this phone's keys any more (`unlock_invalid`): it needs pairing again (PHN-649). */
    val macForgotPhone: Boolean = false,
    /** The Mac's side while the app is already open (PHN-641): its unlock under way, or slow to answer. */
    val macLine: MacLine? = null,
    val busy: Set<String> = emptySet(),
    val note: Note? = null,
    /** What FERB has waiting, as the Mac last said it (PHN-125): its questions' needs, Stop everything. */
    val status: PhoneStatus? = null,
    /** The Mac's own name and this phone's pairing date (kept by the library). */
    val mac: MacInfo? = null,
    /** The Mac's task list (`tasks.list`), or null when it couldn't be read (the chat's list is used then). */
    val macTasks: List<TaskRow>? = null,
    /**
     * FERB's newest alert above the message box (kb APP-1105, PHN-791; FERB.app's alert line): the Mac getting hot,
     * insomnia's end, a database set aside… never in the chat; null when none waits. [alertCount]: how many wait.
     */
    val alert: com.ferb.mobile.StatusAlert? = null,
    val alertCount: Int = 0,
    /** Every alert waiting, oldest first (the toast's stack, kb APP-1109); [alertsOpen]: the stack is open. */
    val alerts: List<com.ferb.mobile.StatusAlert> = emptyList(),
    val alertsOpen: Boolean = false,
    val files: FilesUi = FilesUi(),
    /** FERB's settings as read from the Mac, or null before (or when they couldn't be read). */
    val settings: List<SettingRow>? = null,
    /** A fingerprint enrolled after pairing that the Mac doesn't know yet (PHN-133). */
    val newKeys: Boolean = false,
    /** An Update fingerprint was started here and hasn't ended: its card shows how it goes (the link's fingerprintUpdate). */
    val fingerprintUpdating: Boolean = false,
    /** Why the last Update fingerprint didn't start (no fingerprint on this phone, the link's refusal), or null. */
    val fingerprintNote: Note? = null,
    /** The temporary chat while it is on: the chat tab shows only it (null: the normal chat). */
    val temporary: TemporaryUi? = null,
    /** FERB's account on this phone (kb PHN-827): signed in or not, the sign-in page's line. */
    val account: AccountUi = AccountUi(),
    /** The account page's line (a delete that didn't go through). */
    val accountNote: Note? = null,
    /** The Mac's own words for why it removed this phone (an account that isn't its own, kb PHN-828), or null. */
    val removedNote: Note? = null,
    /** What the open sheet's own action came to, said in the sheet where it happened (the redesign, APP-1192), or null. */
    val said: SheetSaid? = null,
    /** The lock page's prompt was closed without unlocking: its line says so (the redesign's phone.unlock, APP-1192). */
    val unlockCancelled: Boolean = false,
) {
    /** The pairing's error is the Mac's refusal of this phone's account (kb PHN-828): another account fixes it (PHN-842). */
    val pairAccountRefused: Boolean get() = pairErrorCode in FerbViewModel.ACCOUNT_REFUSALS

    /** Signing out is under way (Sign out, Use another account): the pages show its pending state (kb PHN-842). */
    val signingOut: Boolean get() = "account" in busy
}

/**
 * The app's state over [PhoneApi]'s flows: the gate, the chat, tasks and questions, files, Watch live and FERB's
 * settings, and every action, each run off the main thread by the library. A screen turned or rebuilt keeps it; a new
 * process reads it from the phone's store.
 */
class FerbViewModel(
    private val api: PhoneApi,
    private val session: Session,
    private val prefs: Prefs,
    private val screenLock: () -> Boolean,
    private val corpus: Corpus?,
    private val saved: SavedStateHandle,
    private val local: LocalFiles,
    private val now: () -> Long = System::currentTimeMillis,
    /** One exact fix for the Mac's request (GATE-613); null where the phone can't read one (tests without it). */
    private val locator: Locator? = null,
    /** The last coarse fix while the owner shares the city (SENSE-420): the sky's place; else the time zone's. */
    private val coarse: StateFlow<Coarse?> = MutableStateFlow(null),
    /** The app's words for what goes to the Mac (a string resource as text). */
    private val say: (Int) -> String = { "" },
    /** The location request was answered here: its notification goes. */
    private val locationAnswered: () -> Unit = {},
    /** The phone's speech recogniser (PHN-899); null where there is none (most tests). */
    private val voice: VoiceInput? = null,
    /** Android allowed FERB the microphone. */
    private val micAllowed: () -> Boolean = { false },
    /** How a short pause is waited (tests pass one that returns at once). */
    private val wait: suspend (Long) -> Unit = { delay(it) },
    /** Where the opening prompt's signature waits (its prompt blocks): never the main thread (tests: their own). */
    internal val io: kotlinx.coroutines.CoroutineDispatcher = Dispatchers.IO,
    /** The phone's steady clock in ms (the unlock statement's age, PHN-649). */
    private val steady: () -> Long = { android.os.SystemClock.elapsedRealtime() },
    /** FERB's account (kb PHN-827): signed out blocks everything after the lock; pairing carries its statement. */
    private val account: AccountModel,
    /** Terminal sessions (kb HAND-730, PHN-857): the phone library's, or none (no Terminal offered). */
    terminals: com.ferb.app.terminal.TerminalApi = com.ferb.app.terminal.NoTerminals,
) : ViewModel() {
    /** FERB's alerts put away on this phone this session (kb PHN-791): hidden at once, before the Mac's next status drops
     *  them. Declared first: the constructor's first read applies a status before the properties below are made. */
    private val dismissedAlerts: MutableSet<String> = java.util.Collections.synchronizedSet(HashSet<String>())

    /**
     * The lock's own clearing (the `session.locked` collector) ran since the last open: the app may open unasked (kb
     * PHN-846). Declared before the constructor's flows, which may open it.
     */
    private var lockHandled = false

    /** Opened without the prompt and the Mac's word on this phone's lock not read since (kb PHN-846). */
    private var macInfoDue = false

    /** The toast's wait before it leaves by itself (kb APP-1109): [AlertToast.SECONDS]; a test gives its own. */
    internal var alertDelay: suspend (Long) -> Unit = { kotlinx.coroutines.delay(it) }

    /** His finger is on the toast: it doesn't leave while held (kb APP-1109). */
    private val alertHeld = MutableStateFlow(false)

    private val _ui = MutableStateFlow(UiState())
    val ui: StateFlow<UiState> = _ui.asStateFlow()

    /** The chosen tab and whether the chat tab shows the home screen; saved across process death. */
    val tab: StateFlow<PhoneTab> = saved.getStateFlow("tab", PhoneTab.CHAT)
    /**
     * The chat tab shows today's home page (kb PHN-696): today, with nothing said on it yet (his send, FERB's post, a
     * message with files on its way). Typing, speaking or picking a file never changes it; something said today does.
     */
    private val _home = MutableStateFlow(true)
    val home: StateFlow<Boolean> = _home.asStateFlow()

    /** The chat tab shows the earlier days (kb PHN-696): "Earlier messages" opened them; Today and a send come back. */
    val earlier: StateFlow<Boolean> = saved.getStateFlow("earlier", false)

    /** "I've installed it — pair now" was tapped: the pairing page instead of the phone-first one (kb PHN-829). */
    val pairNow: StateFlow<Boolean> = saved.getStateFlow("pair_now", false)

    /** Opens the sign-in's address in a Custom Tab, else the default browser (the activity sets it; none in tests). */
    var openBrowser: ((String) -> Unit)? = null
    val draft: StateFlow<String> = saved.getStateFlow("draft", "")
    private val _settings = MutableStateFlow(readSettings())
    val settings: StateFlow<PhoneSettings> = _settings.asStateFlow()
    private val _sheet = MutableStateFlow<Sheet?>(null)
    val sheet: StateFlow<Sheet?> = _sheet.asStateFlow()
    private val _viewer = MutableStateFlow<com.ferb.app.model.ViewerState?>(null)
    /** What is open in the chat's viewer, if anything (see [view]). */
    val viewer: StateFlow<com.ferb.app.model.ViewerState?> = _viewer

    /** The question boxes with a hidden input's field on screen now: the screen stays out of screenshots (PHN-110). */
    private val hiddenBoxes = MutableStateFlow<Set<String>>(emptySet())
    fun hiddenShown(approvalId: String, on: Boolean) = hiddenBoxes.update { if (on) it + approvalId else it - approvalId }

    private val _toQuestion = kotlinx.coroutines.flow.MutableSharedFlow<String>(extraBufferCapacity = 1)
    /** A question's box to bring into view in today's chat (a notification's tap, the Tasks tab's row; kb PHN-770). */
    val toQuestion: kotlinx.coroutines.flow.SharedFlow<String> = _toQuestion

    /** Today's chat with this question's box in view: where it is answered (kb PHN-770). */
    /**
     * Home's Needs-you card tapped (the lab's re.phone.home): the chat opens with that question docked on the composer,
     * where its field is. Home shows only when nothing was said today, so the chat opens on the days before; the
     * question goes to the chat once it is there to take it.
     */
    fun openQuestionInChat(approvalId: String) {
        saved["tab"] = PhoneTab.CHAT
        saved["earlier"] = true
        _sheet.value = null
        viewModelScope.launch {
            kotlinx.coroutines.withTimeoutOrNull(2_000) { _toQuestion.subscriptionCount.first { it > 0 } }
            _toQuestion.tryEmit(approvalId)
        }
    }

    fun goToQuestion(approvalId: String) {
        saved["tab"] = PhoneTab.CHAT
        saved["earlier"] = false
        _sheet.value = null
        _toQuestion.tryEmit(approvalId)
    }
    var prompts: Prompts? = null
    private val windowReady = MutableStateFlow(false)
    private var refreshing: Job? = null
    private var dirty = false

    // (declared before `init`, which already reads the chat: a property further down is still null then)
    private val applying = kotlinx.coroutines.sync.Mutex()
    private var statusJob: Job? = null
    private var statusAgain = false
    private var markJob: Job? = null
    private var markAgain = false

    private val unlocker = Unlocker(api, { api.state.value.keys }) { kind, why -> prompts?.signer(kind, why) }
    val transfers = Transfers(viewModelScope, api, local, unlocker)

    /** The message box's files and the messages that carry files (kb PHN-690, PHN-691); kept on the phone, off main. */
    val outgoing = Outgoing(viewModelScope, api, transfers, local, io, sentTemporary = { t -> viewModelScope.launch { showTemporary(t) } }) { item ->
        if (item.waitingFor == "unlock") macLocked()
        refresh()
    }
    val live = LiveWatch(viewModelScope, api)

    // FERB's review of what an import brought in (kb MEM-460..457): read when its question's card shows, memory only
    // (declared before `init`, whose lock collector clears it)
    private val _review = MutableStateFlow<com.ferb.mobile.MemoryReview?>(null)
    /** The review as the Mac last said it (null before the first read): its question's card and its sheet draw it. */
    val review: StateFlow<com.ferb.mobile.MemoryReview?> = _review.asStateFlow()
    private val _unticked = MutableStateFlow<Set<String>>(emptySet())
    /** The review's lines the owner unticked (MEM-486): the exceptions Approve all declines. Only lines still listed. */
    val unticked: StateFlow<Set<String>> = _unticked.asStateFlow()

    /** Show me (APP-983): the Mac's camera, pulled only while its view shows. */
    val camera = com.ferb.app.model.CameraWatch(viewModelScope, api)

    /**
     * Terminal (kb HAND-730, PHN-857): opened from the Mac tab with the phone's own unlock (the fingerprint-only key
     * where it has one, as a saved secret, GATE-634); a key place's folder in New terminal asks for its own (PHN-121).
     */
    val terminal = com.ferb.app.terminal.TerminalModel(
        viewModelScope, terminals,
        online = api.link.map { it?.phase == LinkPhase.ONLINE && it.paired }.stateIn(viewModelScope, kotlinx.coroutines.flow.SharingStarted.Eagerly, false),
        front = session.front,
        ready = windowReady,
        signer = { freshSigner(Why.TERMINAL) },
        folders = { path, locked, after -> unlocker.withProof(locked, Why.FILE) { s -> api.files(path, s, after) } },
        closed = { if (_sheet.value == Sheet.Terminal) _sheet.value = null },
        say = { note(it) },
        wait = wait,
    )

    /** Terminal from the Mac tab: its page at once, then the phone's prompt. */
    fun openTerminal() {
        if (!terminal.available.value) return
        _sheet.value = Sheet.Terminal
        terminal.open()
    }

    init {
        viewModelScope.launch {
            // MEM-485: the owner opened FERB here (in front, unlocked, the Mac reachable): the Mac's first open of the day
            // shows what waits for him to check; every later open does nothing there. Once per coming to that state.
            combine(session.front, session.locked, api.link.map { it?.phase == LinkPhase.ONLINE && it.paired }) { front, locked, online ->
                front && !locked && online
            }.distinctUntilChanged().collect { if (it) api.reviewOpened() }
        }
    }

    /** The work row's round live pictures (kb PHN-725), only while it shows, unlocked, in front and not on the shared relay. */
    val thumbnails = com.ferb.app.model.Thumbnails(viewModelScope, api)
    private val workRowShows = MutableStateFlow<List<String>>(emptyList())

    /** The card rows on screen with their own pictures, by row (kb PHN-726; FERB.app's RowPreview): their keys. */
    private val rowPictureKeys = MutableStateFlow<Map<String, List<String>>>(emptyMap())

    /** The tasks whose card rows show their pictures now: the work row leaves their circles out (APP-891). */
    val tasksWithRowPictures: StateFlow<Set<String>> = rowPictureKeys.map { m -> m.values.flatten().mapTo(HashSet()) { it.substringBefore('\u001F') } }
        .stateIn(viewModelScope, kotlinx.coroutines.flow.SharingStarted.Eagerly, emptySet())

    /** Key places' files the owner opened in another app: they go when he is back in FERB (PHN-11). */
    private val openedKeyFiles = HashSet<String>()

    private val _mustSecure = MutableStateFlow(false)

    /**
     * A screen that must stay out of screenshots whatever the owner's switch says: only a private answer being typed
     * (PHN-110). Every other page follows the switch (kb PHN-810, PHN-811). MainActivity adds FLAG_SECURE while it is true.
     */
    val mustSecure: StateFlow<Boolean> = _mustSecure.asStateFlow()

    init {
        _ui.update { it.copy(chatDay = today()) }
        // FERB's alerts leave by themselves (kb APP-1109, FERB.app's AlertToastView): the toast shown for six seconds while
        // the app is in front on the chat, unlocked, the stack closed and his finger off it, is seen: put away everywhere
        viewModelScope.launch {
            combine(_ui.map { it.alert?.id to it.alertsOpen }.distinctUntilChanged(), tab, session.front, session.locked, alertHeld) { (id, open), t, front, locked, held ->
                id.takeIf { it != null && !open && t == PhoneTab.CHAT && front && !locked && !held }
            }.distinctUntilChanged().collectLatest { id ->
                if (id == null) return@collectLatest
                alertDelay(com.ferb.app.model.AlertToast.SECONDS * 1000L)
                dismissAlert(id)
            }
        }
        viewModelScope.launch {
            // today's home page while nothing was said on the chat's day and the earlier days aren't open (kb PHN-696)
            combine(earlier, _ui, outgoing.messages) { e, u, m -> !e && m.isEmpty() && !ChatModel.saidToday(lastView, u.chatDay, zone) }
                .distinctUntilChanged().collect { _home.value = it }
        }
        viewModelScope.launch {
            // every page follows the owner's switch, Watch live, a short view and the Mac's camera
            // included (owner 2026-11-23, kb PHN-810, PHN-811); only a hidden answer's box forces the block (PHN-110)
            hiddenBoxes.map { it.isNotEmpty() }.collect { _mustSecure.value = it }
        }
        viewModelScope.launch {
            // the work row's pictures: while it shows, the app unlocked and in front, and the path carries pictures
            // the rows' own pictures first, then the work row's for the tasks no row shows (APP-891); at most 4
            val wanted = combine(workRowShows, rowPictureKeys) { ids, rows ->
                val r = rows.values.flatten()
                val taken = r.mapTo(HashSet()) { it.substringBefore('\u001F') }
                r + ids.filter { it !in taken }
            }
            combine(wanted, session.locked, session.front, api.link) { keys, locked, front, l ->
                val bulk = l?.phase == LinkPhase.ONLINE && l.bulkAllowed && l.path != LinkPath.PUBLIC_RELAY
                if (!locked && front && bulk) keys else emptyList()
            }.distinctUntilChanged().collect { thumbnails.show(it) }
        }
        viewModelScope.launch {
            // kb REL-453: the server ending this sign-in only asks to sign in again: the phone stays paired with its Mac
            // (signing in to the same account carries on). Only a deleted account also leaves the Mac, as Sign out.
            account.ended.collect { reason ->
                if (reason != "account_deleted") {
                    AppLog.i("the sign-in server ended this sign-in: sign in again; still paired")
                    return@collect
                }
                AppLog.i("the account was deleted: forgetting the Mac")
                busy("account") { forgetMac(); saved["pair_now"] = false; _ui.update { it.copy(accountNote = null) } }
            }
        }
        viewModelScope.launch {
            // kb PHN-828: a pairing made before FERB's account existed is bound to the account signed in here: once per
            // unlock (and again after a sign-in), when the link is online, until the Mac says it is bound
            var wasLocked = true
            var wasIn: String? = null
            combine(session.locked, api.link, account.state) { locked, l, a -> Triple(locked, l, a.account?.id) }.collect { (locked, l, id) ->
                if (locked) { wasLocked = true; wasIn = id; return@collect }
                if (wasLocked || id != wasIn) bindTried = false
                wasLocked = false
                wasIn = id
                // a fresh pairing records its account itself (pairedSince is set with it); only an older one binds
                if (bindTried || id == null || l?.paired != true || l.phase != LinkPhase.ONLINE) return@collect
                if (prefs.pairedSince == 0L || prefs.pairedAccount == id) return@collect
                bindTried = true
                launch { bindAccount(id) }
            }
        }
        viewModelScope.launch {
            // kb PHN-827: signed out blocks everything after the lock, whatever else is ready
            account.state.collect { a ->
                // signed out: no sheet of the signed-in app waits behind the sign-in page
                if (a.known && a.account == null) _sheet.value = null
                _ui.update { gateOf(it.copy(account = a), api.state.value, api.link.value, session.locked.value) }
            }
        }
        viewModelScope.launch {
            combine(api.state, api.link, session.locked) { s, l, locked -> Triple(s, l, locked) }.collect { (s, l, locked) ->
                _ui.update { gateOf(it.copy(link = l, keys = s.keys), s, l, locked) }
                fingerprintHeard(l?.fingerprintUpdate)
                showPending()
                if (s is PhoneState.Open && l?.paired == true && prefs.pairedSince == 0L) {
                    prefs.pairedSince = now()
                    prefs.justPaired = true
                    // the account this pairing was made under (kb PHN-828): another account signing in here forgets it
                    prefs.pairedAccount = account.accountId
                }
            }
        }
        viewModelScope.launch {
            api.changes.collect { c ->
                when (c) {
                    is Change.Closed -> Unit
                    is Change.Status -> statusChanged()
                    is Change.Mac -> readMac()
                    is Change.LocationWanted -> { pendingLocation = c.requestId; showPending() }
                    // the temporary chat's watch moved it, as Transcript/Live move the chat: read from memory (ORCH-715)
                    is Change.Temporary -> showLastTemporary()
                    else -> refresh()
                }
            }
        }
        viewModelScope.launch {
            // PHN-648: while the app is unlocked and in front the device key's presence keeps the Mac's window open
            combine(session.locked, session.front) { locked, front -> !locked && front }.distinctUntilChanged()
                .collect { api.setOpen(it) }
        }
        viewModelScope.launch {
            // Terminal's page replaced by anything else (a question's tap, signing out): Terminal closes, its grant goes
            _sheet.collect { s -> if (s != Sheet.Terminal && terminal.view.value != null) terminal.close() }
        }
        viewModelScope.launch {
            // PHN-615: the lock page that came with opening or returning asks by itself, once, when the window is the
            // owner's (resumed, focused: no system sheet or other prompt over it)
            combine(windowReady, session.promptDue, _ui.map { it.gate }.distinctUntilChanged()) { ready, due, gate ->
                ready && due && gate == Gate.LOCKED
            }.distinctUntilChanged().collect { if (it) autoUnlock() }
        }
        viewModelScope.launch {
            // the link came online while the app is open and unlocked: fetch what changed. Once per coming online
            // (the link's status changes several times a minute on a path that moves, and each word of it started a
            // whole sync), and not while the opening prompt's statement is on its way: its unlock reads the chat itself
            api.link.map { it?.phase == LinkPhase.ONLINE && it.paired }.distinctUntilChanged()
                .collect { online -> if (online && !session.locked.value && statement == null) { syncNow(); readTemporary() } }
        }
        viewModelScope.launch {
            // can't reach the Mac (kb PHN-753): only once it has stopped for good, or hasn't been online for
            // LINK_LOST_AFTER_MS of the app being open and unlocked; every open starts the count again (connecting is
            // normal: about a second after the link fix)
            combine(api.link.map { it?.phase }, session.locked, session.front) { phase, locked, front ->
                when {
                    phase == LinkPhase.STOPPED -> 2
                    phase == LinkPhase.ONLINE || phase == null || locked || !front -> 0
                    else -> 1
                }
            }.distinctUntilChanged()
                .collectLatest { away ->
                    if (away == 1) wait(LINK_LOST_AFTER_MS)
                    val lost = away != 0
                    if (_ui.value.linkLost != lost) _ui.update { it.copy(linkLost = lost) }
                }
        }
        viewModelScope.launch {
            // files cross the path again (PHN-444): what waited for it is tried once more, by itself
            api.link.map { it?.bulkAllowed == true && it.phase == LinkPhase.ONLINE }.distinctUntilChanged().collect { if (it) transfers.bulkAllowed() }
        }
        viewModelScope.launch {
            // the box's files and the messages on their way, as FERB left them (read off the main thread)
            withContext(io) { outgoing.load() }
            // a message with files that waited for the Mac, or for a path that carries files, starts when it can
            api.link.map { it?.phase to it?.bulkAllowed }.distinctUntilChanged().collect { outgoing.linkChanged() }
        }
        viewModelScope.launch {
            session.locked.collect { locked ->
                if (!locked) {
                    // each open: the sign-in is still good (a refresh when due; the server's no signs out, kb PHN-827)
                    launch { account.check() }
                    // the home screen only for an empty chat: a first-time user, or a new day with nothing said yet
                    // (kb PHN-626); the chat as soon as something was said today
                    // opened or unlocked: today's chat, on the day it is now (kb PHN-696, PHN-697)
                    turnTheDay()
                    saved["earlier"] = false
                    refresh()
                    // a temporary chat on the Mac shows again (locking or closing the app never ends it)
                    readTemporary()
                    outgoing.unlocked()
                    // a request for the exact location that came while the app was closed or locked
                    (api.locationWanted() as? Outcome.Ok)?.value?.let { pendingLocation = it; showPending() }
                } else {
                    // PHN-15: nothing private stays open; the preview stops, the fetched files go
                    AppLog.i("lock shown")
                    macJob?.cancel()
                    statementJob?.cancel()
                    statement = null
                    macPending = false
                    _ui.update { it.copy(macLine = null, needsMacUnlock = false, macNeed = null) }
                    stopListening()
                    live.stop()
                    camera.stop()
                    // Terminal closes with the lock; the Mac ends its grant with the lock too (PHN-857)
                    terminal.locked()
                    if (_sheet.value is Sheet.Live || _sheet.value is Sheet.Task || _sheet.value is Sheet.Running || _sheet.value is Sheet.Settings || _sheet.value is Sheet.Days ||
                        _sheet.value is Sheet.Location || _sheet.value is Sheet.Camera || _sheet.value is Sheet.Insomnia) _sheet.value = null
                    _review.value = null
                    _unticked.value = emptySet()
                    // the chat's viewer closes with the lock: its fetched file goes with the rest (PHN-15, PHN-515)
                    _viewer.value = null
                    transfers.locked()
                    outgoing.locked()
                    _ui.update { it.copy(files = FilesUi(), settings = null, macTasks = null) }
                    // kb PHN-845: with the owner's lock switch off it opens again now, after all of the above
                    lockHandled = true
                    openUnasked()
                }
            }
        }
        viewModelScope.launch {
            session.front.collect { front ->
                if (!front) {
                    // leaving the app: what finished so far has been seen; the preview stops (PHN-454)
                    markSeen()
                    stopListening()
                    if (live.showing) closeLive()
                    // the Mac's camera only while he looks at it (APP-983)
                    if (camera.showing) closeCamera()
                } else {
                    transfers.dropKeyPlaceFiles(openedKeyFiles.toList())
                    openedKeyFiles.clear()
                    // disk work on its own job: this collector never waits on it, so a leave that follows at once
                    // still closes the camera and the preview right away
                    launch(Dispatchers.IO) { local.dropOld(now()) }
                    // back in front: a natural moment for the chat's day to move (kb PHN-697)
                    turnTheDay()
                    markRead()
                    showPending()
                    // kb PHN-845: locked while away, with the owner's lock switch off: open without the prompt
                    openUnasked()
                }
            }
        }
        readMac()
        refresh()
        readTemporary()
    }

    // ---- the gate -------------------------------------------------------------------------------------------------

    private fun gateOf(u: UiState, s: PhoneState, l: LinkStatus?, locked: Boolean): UiState {
        val wiped = (s as? PhoneState.Open)?.wiped
        val keys = s.keys
        val removed = l?.phase == LinkPhase.STOPPED && l.problem?.code in REMOVED_CODES
        val gate = when {
            s is PhoneState.Failed -> Gate.FAILED
            !screenLock() -> Gate.NO_SCREEN_LOCK
            // the lock page needs neither the library, the store nor the link: it shows at the first frame (PHN-633);
            // with the owner's lock switch off there is no lock page: the start's, the moment before it opens (PHN-845),
            // unless he locked it by hand (kb PHN-847)
            locked -> if (asksToOpen()) Gate.LOCKED else Gate.STARTING
            // kb PHN-827: FERB's account first, before anything else; it needs neither the library nor the link
            !u.account.known -> Gate.STARTING
            u.account.account == null -> Gate.SIGN_IN
            s is PhoneState.Closed || s is PhoneState.Starting -> Gate.STARTING
            l == null -> Gate.STARTING
            l.phase == LinkPhase.PAIRING_WAIT_FOR_MAC -> Gate.CODES
            removed -> Gate.REMOVED
            u.macForgotPhone && l.paired -> Gate.REMOVED
            !l.paired -> Gate.PAIR
            keys?.pairAgain == true -> Gate.REMOVED
            else -> Gate.MAIN
        }
        val reason = when {
            removed -> PairReason.REMOVED
            u.macForgotPhone && l?.paired == true -> PairReason.UNKNOWN
            keys?.pairAgain == true && l?.paired == true -> PairReason.KEYS
            wiped != null -> PairReason.WIPED
            else -> null
        }
        var pairing = u.pairing
        var pairError = u.pairError
        var pairErrorCode = u.pairErrorCode
        if (pairing && l != null) {
            if (l.paired && l.phase == LinkPhase.ONLINE) pairing = false
            else if (l.phase == LinkPhase.STOPPED || l.phase == LinkPhase.WAITING || l.phase == LinkPhase.IDLE) {
                l.problem?.let { pairing = false; pairError = pairNote(it.code, it.detail); pairErrorCode = it.code }
            }
        }
        return u.copy(gate = gate, pairReason = reason, pairing = pairing, pairError = pairError, pairErrorCode = pairErrorCode,
            failure = (s as? PhoneState.Failed)?.error?.let { "${it.javaClass.simpleName}: ${it.message}" })
    }

    /** Reads the gate again (the screen lock may have been set in Android's settings meanwhile). */
    fun recheck() {
        _ui.update { gateOf(it, api.state.value, api.link.value, session.locked.value) }
        openUnasked()
        showPending()
    }

    /** A notification's tap: the question opens as soon as the app is unlocked. */
    fun openQuestion(approvalId: String) {
        pending = approvalId
        saved["tab"] = PhoneTab.CHAT
        showPending()
    }

    private var pending: String? = null
    private var pendingCamera = false

    /** The notice's Show me (APP-983): the camera view opens as soon as the app is unlocked. */
    fun openCamera() {
        pendingCamera = true
        showPending()
    }
    private var pendingLocation: String? = null

    /** A notification's tap: the Mac's request for the exact location opens as soon as the app is unlocked. */
    fun openLocation(requestId: String) {
        pendingLocation = requestId
        showPending()
    }

    private fun showPending() {
        if (_ui.value.gate != Gate.MAIN || session.locked.value) return
        pending?.let { id ->
            pending = null
            goToQuestion(id)
            return
        }
        if (pendingCamera && session.front.value) {
            pendingCamera = false
            saved["tab"] = PhoneTab.MAC
            showCamera()
            return
        }
        val loc = pendingLocation ?: return
        // in front: the sheet; in the background the Notifier posts the request instead (no answer without the app)
        if (!session.front.value || (_sheet.value != null && _sheet.value !is Sheet.Location)) return
        pendingLocation = null
        show(Sheet.Location(loc))
    }

    // ---- reading ---------------------------------------------------------------------------------------------------

    /** Reads the transcript again (coalesced: a burst of changes is one read after the one under way). */
    fun refresh() {
        if (refreshing?.isActive == true) { dirty = true; return }
        refreshing = viewModelScope.launch {
            do {
                dirty = false
                val view = (api.transcript() as? Outcome.Ok)?.value
                apply(view)
            } while (dirty)
            markRead()
            if (tab.value == PhoneTab.TASKS) loadTasks()
        }
    }

    private fun markSeen() {
        val done = _ui.value.chatWork.earlier.mapNotNull { it.entry }
        if (done.isNotEmpty()) prefs.seen = prefs.seen + done
    }

    private var lastView: TranscriptView? = null

    /** When this model started, and whether the chat's first entries were logged (`ferb-app`, kb PHN-629). */
    private val born = android.os.SystemClock.elapsedRealtime()
    private var storedShown = false

    /** The phone's own zone and today in it (epoch days): the chat's days and "said today" (kb PHN-626, PHN-627). */
    private val zone: java.time.ZoneId get() = java.time.ZoneId.systemDefault()
    /** The chat's day rule, asked now (kb PHN-697): only ChatModel.chatDay says what "today" is. */
    private fun today(): Long = ChatModel.chatDay(now(), zone)

    /** The chat's held day catches up with the clock: only at a natural moment (kb PHN-697). */
    private fun turnTheDay() {
        val d = today()
        if (_ui.value.chatDay != d) _ui.update { it.copy(chatDay = d) }
    }

    /** The Mac's status changed: the screens are drawn again from the transcript as last read (one at a time). */
    private fun statusChanged() {
        if (statusJob?.isActive == true) { statusAgain = true; return }
        statusJob = viewModelScope.launch {
            do {
                statusAgain = false
                apply(null, statusOnly = true)
            } while (statusAgain)
        }
    }

    /**
     * The transcript and the Mac's last status (each question's needs, Stop everything, PHN-125) as the screens draw
     * them; [statusOnly]: the transcript as last read. The status is read from the library off the main thread (kb
     * PHN-682), so one apply runs at a time and the last one in has the newest of both.
     */
    private suspend fun apply(read: TranscriptView?, statusOnly: Boolean = false) = applying.withLock {
        val view = if (statusOnly) lastView else read
        lastView = view
        // the questions the Mac said no longer wait stay closed here till its chat says more of them (kb PHN-108)
        val chatQuestions = view?.questions?.let { q -> q + lastTemporary?.takeIf { it.on }?.transcript?.questions.orEmpty() }
        val closed = com.ferb.app.model.NotWaiting.still(prefs.notWaiting, chatQuestions, api.lastStatus()).also { prefs.notWaiting = it }.keys
        val status = com.ferb.app.model.NotWaiting.strip(api.lastStatus(), closed)
        val asked = view?.let { v -> if (closed.isEmpty()) v else v.copy(questions = v.questions.filterNot { it.approvalId in closed }) }
        // a temporary chat's questions and tasks (the status's rows marked `temporary`) show only in its own view
        val normal = status?.let { s -> s.copy(questions = s.questions.filterNot { it.temporary }, running = s.running.filterNot { it.temporary }) }
        val temporary = lastTemporary?.takeIf { it.on }?.let { t ->
            val own = status?.let { s -> s.copy(questions = s.questions.filter { it.temporary }, running = s.running.filter { it.temporary }) }
            // his message on its way is his outbox row at its end, as in the chat (APP-1126), until the Mac's chat holds it
            val sending = temporarySending?.takeIf { p -> ChatModel.said(t.transcript, p.item.text) <= p.before }
            val shown = (sending?.let { p -> t.transcript.copy(outbox = listOf(p.item)) } ?: t.transcript).let { v -> if (closed.isEmpty()) v else v.copy(questions = v.questions.filterNot { it.approvalId in closed }) }
            TemporaryUi(t.id, ChatModel.rows(shown), Questions.withContext(Questions.merged(Questions.open(t.transcript.questions.filterNot { it.approvalId in closed }), own), status, t.transcript.items),
                com.ferb.app.model.RunningModel.of(t.transcript, own, null), com.ferb.app.model.Requests.of(shown))
        }
        // everything made from the whole transcript is made off the main thread: on a long chat it is many
        // milliseconds per streamed word, more than a frame on a phone (kb PHN-714). The rows read the phone library's
        // layout of FERB's words, made when the transcript was read and kept per entry (ChatModel.prepare, PHN-682).
        // A short chat is made where it is (well under a millisecond; no hop, so a test's main looper sees it at once).
        val make = {
            // with the task's title FERB.app shows under each card's header (kb PHN-855)
            val questions = Questions.withContext(Questions.merged(asked?.let { Questions.open(it.questions) }.orEmpty(), normal), status, view?.items.orEmpty())
            Made(questions, WorkModel.of(asked, ""), ChatModel.rows(asked), com.ferb.app.model.RunningModel.of(view, normal, _ui.value.macTasks), ChatModel.days(view, zone),
                com.ferb.app.model.Requests.of(view))
        }
        val made = if ((view?.items?.size ?: 0) > OFF_MAIN_ENTRIES) withContext(io) { make() } else make()
        val questions = made.questions
        val chatWork = made.chatWork
        if (prefs.lastOpen == 0L && prefs.seen.isEmpty()) prefs.seen = chatWork.earlier.mapNotNull { it.entry }.toSet()
        val seen = prefs.seen
        // the home list keeps a failure's first line; the Tasks tab says it whole (PT-G1)
        val away = chatWork.earlier.filter { it.entry !in seen }.map { it.copy(detail = com.ferb.app.model.WorkModel.oneLine(it.detail)) }
        _ui.update {
            it.copy(conversation = view?.conversation, rows = made.rows, requests = made.requests, running = made.running, chatWork = chatWork, away = away,
                questions = questions, answeredLast = com.ferb.app.model.Questions.lastAnswered(view), older = view?.older ?: OlderState.Unknown, status = status, days = made.days, temporary = temporary)
        }
        showAlerts(status)
        if (!storedShown && _ui.value.rows.isNotEmpty()) {
            storedShown = true
            AppLog.i("chat entries ready ${android.os.SystemClock.elapsedRealtime() - born} ms after the app started: ${_ui.value.rows.size} rows, link ${_ui.value.link?.phase}")
        }
        rebuildWork()
    }

    // ---- the temporary chat (the owner, 2026-11-23) ----------------------------------------------------------------

    /** The temporary chat as last read from the Mac (memory only; null or off: the normal chat). */
    private var lastTemporary: com.ferb.mobile.TemporaryChat? = null
    private var temporaryJob: Job? = null
    private var temporaryAgain = false

    private var lastTemporaryJob: Job? = null
    private var lastTemporaryAgain = false

    /**
     * Each `Change.Temporary` (it went on or off on any client, or its watch brought a change or a live frame: streamed
     * words, the plan line, a step, the answer): the temporary chat as the library holds it, from memory, as the chat's
     * transcript is read on its changes (the owner, 2026-11-24, ORCH-715). One at a time; the last one in wins.
     */
    fun showLastTemporary() {
        if (lastTemporaryJob?.isActive == true) { lastTemporaryAgain = true; return }
        lastTemporaryJob = viewModelScope.launch {
            do {
                lastTemporaryAgain = false
                if (session.locked.value) return@launch
                (api.lastTemporaryChat() as? Outcome.Ok)?.let { showTemporary(it.value) }
            } while (lastTemporaryAgain)
        }
    }

    /**
     * Reads the temporary chat from the Mac (on start, unlock and the link coming online: whether one is on, and all of
     * it; after that its watch keeps it). A read that fails keeps what shows; one at a time.
     */
    fun readTemporary() {
        if (temporaryJob?.isActive == true) { temporaryAgain = true; return }
        temporaryJob = viewModelScope.launch {
            do {
                temporaryAgain = false
                if (session.locked.value) return@launch
                (api.temporaryChat() as? Outcome.Ok)?.value?.let { showTemporary(it) }
            } while (temporaryAgain)
        }
    }

    private suspend fun showTemporary(t: com.ferb.mobile.TemporaryChat?) {
        // off drops the copy at once: the normal chat shows again, and its messages still on their way go
        val was = lastTemporary
        lastTemporary = t?.takeIf { it.on }
        if (was != null && lastTemporary == null) {
            outgoing.dropTemporary()
            // a quote taken in it goes with it: the Mac forgot what it quotes
            if (_quoteTemporary.value) setReplyQuote(null)
        }
        apply(null, statusOnly = true)
    }

    /** The dashed bubble: the same tap turns the temporary chat on and off (never queued; a failure says so). */
    fun toggleTemporary(): Job = busy("temporary", tap = true) {
        val on = _ui.value.temporary == null
        when (val r = api.setTemporaryChat(on)) {
            is Outcome.Ok -> showTemporary(r.value)
            // the words say to try again: the toast's Try again does it (APP-1165), unless what stopped it has its own
            // fix (out of reach: the link dials again; the unlock)
            is Outcome.Failed -> note(Note(if (on) R.string.temporary_start_failed else R.string.temporary_end_failed,
                action = errorNote(r.error).action ?: NoteAction.TryAgain { toggleTemporary() }))
        }
    }

    /**
     * His message in the temporary chat while it goes to the Mac: drawn as the chat draws his outbox (his bubble at the
     * end, the list going to it) until the Mac's chat holds it. [before]: how many of his messages with these words the
     * chat held when he sent it.
     */
    private class TemporarySending(val item: com.ferb.mobile.OutboxItem, val before: Int)
    private var temporarySending: TemporarySending? = null
    private var temporarySends = 0

    /**
     * A message in the temporary chat: sent now with `fresh: true`, never the outbox; it shows at once as his message on
     * its way, as in the chat (APP-1126). A failure takes it away and puts the words back in the box.
     */
    private suspend fun sendTemporary(text: String, files: List<Attachment> = emptyList(), quote: com.ferb.mobile.ReplyQuote? = null,
                                      fromBox: Boolean = true) {
        if (text.isEmpty() && files.isEmpty()) return
        // words a fix sends again (APP-1165) never touch what he is typing or quoting
        if (fromBox) clearBox()
        // the quote goes with the words (a quote of the normal chat waits there)
        if (fromBox && quote != null) setReplyQuote(null)
        temporarySends += 1
        val at = java.time.Instant.ofEpochMilli(now()).toString()
        temporarySending = TemporarySending(
            com.ferb.mobile.OutboxItem("temporary-$temporarySends", text, at, "sending", null, null, false, files, quote),
            ChatModel.said(lastTemporary?.transcript, text),
        )
        apply(null, statusOnly = true)
        val r = if (files.isEmpty() && quote == null) api.sendTemporary(text) else api.sendTemporaryWith(text, files, quote)
        temporarySending = null
        when (r) {
            is Outcome.Ok -> { if (files.isNotEmpty()) transfers.sent(); showTemporary(r.value) }
            // not sent: his words and the quote are back in the box, as in the chat
            is Outcome.Failed -> {
                if (fromBox) {
                    saved["draft"] = text
                    if (quote != null && _replyQuote.value == null) setReplyQuote(quote, temporary = true)
                }
                apply(null, statusOnly = true)
                failed(r.error)
            }
        }
    }

    /** What [apply] makes from a transcript, off the main thread. */
    private class Made(
        val questions: List<Question>,
        val chatWork: Work,
        val rows: List<ChatRow>,
        val running: com.ferb.app.model.RunningUi?,
        val days: Map<String, Long>,
        val requests: Map<String, com.ferb.app.model.Request>,
    )

    /** The Tasks tab: the Mac's own list where it answers, else the chat's (offline, or the Mac's window closed). */
    private fun rebuildWork() {
        val u = _ui.value
        val waiting = waitingOf(u.questions, u.chatWork)
        val work = u.macTasks?.let { WorkModel.fromMac(it, waiting, u.chatWork, u.running?.tasks.orEmpty()) } ?: u.chatWork.copy(waiting = waiting)
        _ui.update { it.copy(work = work) }
    }

    private fun waitingOf(questions: List<Question>, chat: Work): List<WorkItem> {
        val fromChat = chat.waiting.associateBy { it.approvalId }
        return questions.map { q ->
            fromChat[q.approvalId] ?: WorkItem(MarkKind.ASKING, q.title.orEmpty(), WorkModel.oneLine(q.reason), approvalId = q.approvalId, taskId = q.taskId)
        }
    }

    private var tasksJob: Job? = null

    /** Reads the Mac's task list (no prompt: while the Mac's window is closed the chat's list stays). */
    fun loadTasks() {
        if (tasksJob?.isActive == true) return
        tasksJob = viewModelScope.launch {
            if (session.locked.value || api.link.value?.phase != LinkPhase.ONLINE) return@launch
            when (val r = api.tasks(TASKS_PAGE, null)) {
                is Outcome.Ok -> _ui.update { it.copy(macTasks = r.value.tasks, running = com.ferb.app.model.RunningModel.of(lastView, api.lastStatus(), r.value.tasks)) }
                is Outcome.Failed -> if (r.error is FerbException.NeedsUnlock) macLocked()
            }
            rebuildWork()
        }
    }

    private fun readMac() {
        viewModelScope.launch { (api.cachedMacInfo() as? Outcome.Ok)?.value?.let { macSays(it) } }
    }

    /** After the Mac's unlock: its name and this phone's pairing date, and whether a key waits to be registered. */
    private fun afterMacUnlock() {
        viewModelScope.launch {
            (api.macInfo() as? Outcome.Ok)?.value?.let { macSays(it) }
            val fresh = api.unregisteredKeys()
            _ui.update { it.copy(newKeys = fresh?.strong != null) }
        }
    }

    private suspend fun syncNow() {
        val asked = android.os.SystemClock.elapsedRealtime()
        AppLog.i("chat sync asked at ${asked - born} ms")
        when (val r = api.sync()) {
            is Outcome.Failed -> {
                AppLog.i("chat sync failed after ${android.os.SystemClock.elapsedRealtime() - asked} ms: ${r.error::class.simpleName}")
                if (r.error is FerbException.NeedsUnlock) macLocked()
            }
            is Outcome.Ok -> {
                AppLog.i("chat sync answered after ${android.os.SystemClock.elapsedRealtime() - asked} ms")
                macPending = false; _ui.update { it.copy(needsMacUnlock = false, macNeed = null) }
                // opened without the prompt (kb PHN-846): the Mac's word on this phone, which no unlock read
                if (macInfoDue) { macInfoDue = false; afterMacUnlock() }
                checkWaiting()
            }
        }
    }

    /** The chat on screen, the app open and unlocked: the Mac learns how far the owner has read (one mark, latest). */
    private fun markRead() {
        val conv = _ui.value.conversation ?: return
        if (_ui.value.gate != Gate.MAIN || session.locked.value || !session.front.value) return
        if (tab.value != PhoneTab.CHAT || home.value || _ui.value.temporary != null) return
        // one mark on its way at a time, and at most one more behind it: every read of the chat asks for one, and on
        // a slow link each started its own call to the Mac before the first had answered (kb PHN-682)
        if (markJob?.isActive == true) { markAgain = true; return }
        markJob = viewModelScope.launch {
            do {
                markAgain = false
                api.markReadLatest(_ui.value.conversation ?: conv)
            } while (markAgain)
        }
    }

    // ---- the app lock (PHN-835, PHN-845, PHN-13, PHN-125, PHN-649) --------------------------------------------------

    /**
     * One prompt opens the app, at once, whatever the link is doing (PHN-649). On a paired phone the lock key signs,
     * inside that prompt, an unlock statement the phone makes itself; the app opens the moment the prompt passes and
     * the statement goes to the Mac whenever the link is up ([handStatement]). Not paired: the prompt alone.
     */
    fun unlockApp(auto: Boolean = false): Job = busy("unlock") {
        val p = prompts ?: return@busy
        session.takePrompt() // the owner's tap takes the due prompt too: after its cancel nothing asks by itself
        if (auto && !windowReady.value) { session.promptAgain(); AppLog.i("unlock: screen elsewhere, prompt later"); return@busy }
        AppLog.i("unlock started auto=$auto")
        val shown = now()
        if (api.statementReady()) {
            val payload = UnlockStatement.make(now())
            AppLog.i("prompt shown (signs the unlock statement)")
            val signer = p.signer(KeyKind.LOCK)
            val sig = withContext(io) { runCatching { signer.sign(payload) }.getOrNull() }
            AppLog.i("prompt result ${if (sig != null) "passed" else "cancelled"} after ${now() - shown} ms")
            if (sig == null) { _ui.update { it.copy(unlockCancelled = true) }; return@busy }
            openApp()
            AppLog.i("local unlock done; the statement waits for the link")
            statement = UnlockStatement(payload, sig, steady())
            handStatement()
            return@busy
        }
        AppLog.i("prompt shown (alone)")
        val passed = p.local()
        AppLog.i("prompt result ${if (passed) "passed" else "cancelled"} after ${now() - shown} ms")
        if (passed) {
            openApp()
            api.unlocked()
            AppLog.i("local unlock done")
        } else {
            _ui.update { it.copy(unlockCancelled = true) }
        }
    }

    /** The app is open: the lock's state, the open's facts (PHN-13). [unasked]: without the prompt (PHN-846). */
    private fun openApp(unasked: Boolean = false) {
        // kb PHN-847: the prompt passed: "Lock FERB now" is spent
        if (!unasked) prefs.lockedByHand = false
        session.unlocked()
        opened()
        statementExpired = false
        macInfoDue = unasked
        _ui.update { it.copy(macNeed = null, needsMacUnlock = false, unlockCancelled = false) }
    }

    /**
     * The owner's lock switch is off (kb PHN-835, PHN-846): the app, locked and in front, opens without the prompt.
     * Nothing is signed: the Mac gives this phone chat and tasks by its own record of the switch (`phone.lock_off`), and
     * everything else asks as before (files after the idle minutes, a hard Yes, a private answer, a setting). A phone
     * with no screen lock still can't use the app.
     */
    private fun openUnasked() {
        if (!lockHandled || !session.locked.value || !session.front.value || asksToOpen() || !screenLock()) return
        if (_ui.value.gate == Gate.FAILED) return
        AppLog.i("opened without the lock: the owner's switch is off")
        lockHandled = false
        openApp(unasked = true)
        viewModelScope.launch {
            api.unlocked()
            // no unlock statement reads the chat this time: the link already up reads it now (else its coming online)
            val l = api.link.value
            if (l?.paired == true && l.phase == LinkPhase.ONLINE) syncNow()
        }
    }

    /**
     * The locked app opens only with the prompt: the owner's lock switch is on (kb PHN-835), or he locked it with "Lock
     * FERB now" and hasn't opened it since (kb PHN-847).
     */
    private fun asksToOpen(): Boolean = _settings.value.lockOn || prefs.lockedByHand

    /**
     * "Lock FERB now" in This phone (kb PHN-847): the app locks at once, by the five minutes' own path (PHN-15: the
     * lock page, the Mac told, the fetched files gone; [tellMacOnLock]), the sheet closing into the lock page in the
     * same frame. It opens again only with the prompt, even with the lock switch off, until that prompt passes; the
     * Mac is told it was by hand, so it holds a lock-off phone's chat and tasks until the next signed unlock (PHN-848).
     */
    fun lockNow() {
        if (session.locked.value) return
        AppLog.i("locked by hand")
        prefs.lockedByHand = true
        _sheet.value = null
        session.lockNow(byHand = true)
    }

    /**
     * This phone's "Fingerprint to open" (kb PHN-835, PHN-846). Off is the Mac's to keep: one prompt signs
     * `phone.lock_off` (the fingerprint-only key where the phone has one, PHN-129), and only once the Mac took it does
     * the phone open without asking, so whoever holds the unlocked phone can't quietly take the lock away. On again
     * takes nothing: the phone asks again at once, and the Mac is told (only ever stricter; again from the Mac's next
     * word if it can't be told now).
     */
    fun setAppLock(on: Boolean) = busy("app-lock", tap = true) {
        if (on) {
            prefs.lockOnOpen = true
            refreshProfile()
            api.setLockOff(false, null)
            return@busy
        }
        if (!_settings.value.lockOn) return@busy
        val signer = freshSigner(Why.LOCK_OFF) ?: return@busy
        when (val r = api.setLockOff(true, signer())) {
            is Outcome.Ok -> {
                prefs.lockOnOpen = false
                refreshProfile()
                sayInSheet(Sheet.Profile, SheetSaid.LOCK_OFF, Note(R.string.profile_lock_off_note))
            }
            is Outcome.Failed -> if (r.error !is FerbException.NotSigned) failed(r.error)
        }
    }

    /**
     * The Mac's word on this phone (`phone.list`), and its record of the lock switch (kb PHN-846): the Mac has it off
     * while the phone has it on: the Mac is told on (only ever stricter); the Mac has it on while the phone has it
     * off (paired again, or removed): the phone asks again too. Not while the switch itself is being changed.
     */
    private fun macSays(m: MacInfo) {
        _ui.update { it.copy(mac = m) }
        if ("app-lock" in _ui.value.busy) return
        when (m.lockOff) {
            true -> if (prefs.lockOnOpen) viewModelScope.launch { api.setLockOff(false, null) }
            false -> if (!prefs.lockOnOpen) {
                AppLog.i("the Mac has this phone's lock on: on here too")
                prefs.lockOnOpen = true
                refreshProfile()
            }
            null -> Unit
        }
    }

    /** The statement signed in the opening prompt, until the Mac took it (PHN-649). */
    private var statement: UnlockStatement? = null
    private var statementJob: Job? = null

    /** The statement grew too old before the link was up: the Mac's side needs the fingerprint once more. */
    private var statementExpired = false

    /**
     * Hands the opening prompt's statement to the Mac once the link is up and paired, with its age by the phone's
     * steady clock: no prompt, no line. A connection that hasn't proved the device key yet is tried again in a moment;
     * an older Mac (one that doesn't know the statement) gets the Mac's own unlock, one prompt; a statement older than
     * [STATEMENT_AGE_MS] is dropped and, if the Mac then says it is locked, the card asks once.
     */
    private fun handStatement() {
        val st = statement ?: return
        if (statementJob?.isActive == true) return
        statementJob = viewModelScope.launch {
            val left = STATEMENT_AGE_MS - (steady() - st.signedAt)
            val l = withTimeoutOrNull(left.coerceAtLeast(0)) {
                api.link.first { it != null && it.paired && it.phase == LinkPhase.ONLINE }
            }
            if (statement !== st) return@launch
            if (l == null) {
                AppLog.i("statement dropped: the link wasn't up in time")
                statement = null
                statementExpired = true
                return@launch
            }
            if (l.macOlder) {
                AppLog.i("statement: the Mac is older; its own unlock")
                statement = null
                unlockMacNow()
                return@launch
            }
            for (attempt in 1..STATEMENT_TRIES) {
                val age = steady() - st.signedAt
                if (age > STATEMENT_AGE_MS) break
                val sent = steady()
                when (val r = api.unlockWithStatement(st.payload, st.sig, age)) {
                    is Outcome.Ok -> {
                        AppLog.i("mac unlock by statement ok in ${steady() - sent} ms (age $age ms)")
                        statement = null
                        macPending = false
                        _ui.update { it.copy(needsMacUnlock = false, macNeed = null, macLine = null) }
                        refresh()
                        afterMacUnlock()
                        return@launch
                    }
                    is Outcome.Failed -> {
                        val code = r.error.linkCode ?: r.error.javaClass.simpleName
                        AppLog.i("mac unlock by statement failed $code (try $attempt, age $age ms)")
                        when (code) {
                            // the connection hasn't proved the device key yet: a moment, then again
                            "locked" -> wait(STATEMENT_RETRY_MS)
                            "unlock_invalid" -> { statement = null; macForgot(); return@launch }
                            "unlock_required" -> break
                            else -> {
                                if (api.link.value?.phase == LinkPhase.ONLINE && r.error !is FerbException.Offline) break
                                // the link dropped under it: once it is back, again
                                wait(STATEMENT_RETRY_MS)
                                api.link.first { it != null && it.phase == LinkPhase.ONLINE }
                            }
                        }
                    }
                }
            }
            statement = null
            statementExpired = true
            needMac(MacNeed.OLD)
        }
    }

    /** The Mac doesn't know this phone's keys (`unlock_invalid`): the page that says to pair again (PHN-649). */
    private fun macForgot() {
        AppLog.i("mac doesn't know this phone's keys: pair again")
        _ui.update { gateOf(it.copy(macForgotPhone = true, macNeed = null, needsMacUnlock = false), api.state.value, api.link.value, session.locked.value) }
    }

    /** The card: the Mac's side needs the fingerprint once, and why (PHN-649). Never while a statement is on its way. */
    private fun needMac(why: MacNeed) {
        if (statement != null || session.locked.value) return
        AppLog.i("mac needs the fingerprint: $why")
        _ui.update { it.copy(macNeed = why, needsMacUnlock = true, macLine = null) }
    }

    /** The Mac couldn't be unlocked yet (offline, or its answer was lost): it is, once the link is up again. */
    private var macPending = false
    private var macJob: Job? = null

    /**
     * The Mac said its window is closed (a private call came back `locked`). First the same read again ([RECHECKS]
     * times, [RECHECK_MS] apart): right after a reconnect the phone proves itself on the new connection and the window
     * is open again; a statement on its way settles it too. Still locked: the card asks once, with its reason
     * (PHN-649). Nothing asks by itself.
     */
    private fun macLocked() {
        if (macJob?.isActive == true || "unlock-mac" in _ui.value.busy || "unlock" in _ui.value.busy) return
        if (session.locked.value || api.link.value?.paired != true) return
        if (statement != null) { handStatement(); return }
        macJob = viewModelScope.launch {
            if (api.link.value?.phase != LinkPhase.ONLINE) { macPending = true; return@launch }
            var open = false
            for (i in 1..RECHECKS) {
                wait(RECHECK_MS)
                if (session.locked.value) return@launch
                if (api.link.value?.phase != LinkPhase.ONLINE) { macPending = true; return@launch }
                if (api.sync() is Outcome.Ok) { open = true; break }
            }
            if (open) {
                AppLog.i("mac locked: open again after the recheck")
                macPending = false
                _ui.update { it.copy(needsMacUnlock = false, macNeed = null) }
                refresh()
                return@launch
            }
            needMac(if (statementExpired) MacNeed.OLD else MacNeed.LAPSED)
        }
    }

    /** The card's Unlock: the Mac's own challenge unlock, one prompt (PHN-649). */
    fun unlockMac() = busy("unlock-mac", tap = true) { unlockMacNow() }

    private suspend fun unlockMacNow() {
        val p = prompts ?: return
        val asked = now()
        _ui.update { it.copy(macLine = MacLine.OPENING, needsMacUnlock = false, macNeed = null) }
        val call = viewModelScope.async { api.unlock(p.signer(KeyKind.LOCK)) }
        val r = withTimeoutOrNull(MAC_SLOW_MS) { call.await() } ?: run {
            _ui.update { it.copy(macLine = MacLine.SLOW) }
            call.await()
        }
        _ui.update { it.copy(macLine = null) }
        when (r) {
            is Outcome.Ok -> {
                AppLog.i("mac unlock answered ok in ${now() - asked} ms")
                statementExpired = false
                macPending = false
                refresh()
                afterMacUnlock()
            }
            is Outcome.Failed -> {
                val code = r.error.linkCode ?: r.error.javaClass.simpleName
                AppLog.i("mac unlock failed $code in ${now() - asked} ms")
                when {
                    r.error is FerbException.NotSigned -> needMac(MacNeed.CANCELLED)
                    code == "unlock_invalid" -> macForgot()
                    r.error is FerbException.NeedsSigner -> failed(r.error)
                    else -> { macPending = true; needMac(MacNeed.LAPSED) }
                }
            }
        }
    }

    /**
     * MainActivity: the activity is resumed and its window has the focus (false while paused, or while a system
     * dialog, the shade or a prompt is over it). The prompt by itself is shown only then (PHN-615).
     */
    fun windowReady(ready: Boolean) {
        windowReady.value = ready
    }

    /** The due prompt (PHN-615), taken once; none while another unlock is already asking. */
    private fun autoUnlock() {
        if (prompts == null) return
        val take = session.takePrompt()
        if (!take || "unlock" in _ui.value.busy) return
        unlockApp(auto = true)
    }

    /** The open before this one (the corpus's awayHours, lastOpen, firstToday, newPlace). */
    private var previousOpen: Double? = null
    private var previousZone: String? = null

    private fun opened() {
        // the first open after pairing is the one in which the pairing happened; the next open is an ordinary one
        prefs.justPaired = false
        previousOpen = prefs.lastOpen.takeIf { it > 0 }?.toDouble()
        previousZone = prefs.lastZone
        prefs.lastOpen = now() / 1000
        prefs.lastZone = ZoneId.systemDefault().id
    }

    /** PHN-133: registers the fingerprint key made after pairing (one prompt), so hard Yeses can use it. */
    fun registerKeys() = busy("keys", tap = true) {
        val p = prompts ?: return@busy
        when (val r = api.registerKeys { kind -> p.signer(kind, Why.KEYS) }) {
            is Outcome.Ok -> {
                // the row stays with "Done." under it while the sheet is open (phonemore.sheet.phone · Face ID changed)
                if (r.value) sayInSheet(Sheet.Profile, SheetSaid.KEYS, Note(R.string.keys_registered))
                _ui.update { it.copy(newKeys = false) }
            }
            is Outcome.Failed -> if (r.error !is FerbException.NotSigned) failed(r.error)
        }
    }

    // ---- Update fingerprint (PHN-133: a new fingerprint-only key without pairing again) ------------------------------

    /**
     * A code read by the scanner or typed: on the paired app (the main page) it is FERB on the Mac's Update fingerprint
     * code; anywhere else a pairing's. An update never shows the pairing pages: the link stays paired and online.
     */
    fun codeRead(code: String) = if (_ui.value.gate == Gate.MAIN) updateFingerprint(code) else pair(code)

    /** The card's Scan the code: the scanner, over the main page. */
    fun scanForFingerprint() {
        _ui.update { it.copy(fingerprintNote = null) }
        show(Sheet.Scan)
    }

    fun updateFingerprint(code: String) = busy("fingerprint") {
        val text = code.trim()
        if (text.isEmpty()) return@busy
        _sheet.value = null
        fingerprintUnderWay = false
        _ui.update { it.copy(fingerprintUpdating = true, fingerprintNote = null) }
        when (val r = api.updateFingerprint(text)) {
            is Outcome.Ok -> Unit
            is Outcome.Failed -> _ui.update {
                it.copy(fingerprintUpdating = false, fingerprintNote = if (r.error.linkCode == com.ferb.core.FerbPhone.NO_FINGERPRINT) {
                    Note(R.string.fingerprint_none)
                } else errorNote(r.error))
            }
        }
    }

    /**
     * The link said Waiting since this update started: only then is a Done or a failure this update's (the link keeps
     * the last update's outcome until the next one starts, and the keys' health can move before the link's word).
     */
    private var fingerprintUnderWay = false

    /** The link's word on the update this app started: Done says so once; a failure stays on the card in its words. */
    private fun fingerprintHeard(f: com.ferb.mobile.FingerprintUpdate?) {
        if (!_ui.value.fingerprintUpdating) return
        if (f is com.ferb.mobile.FingerprintUpdate.Waiting) fingerprintUnderWay = true
        if (!fingerprintUnderWay) return
        when (f) {
            is com.ferb.mobile.FingerprintUpdate.Done -> {
                _ui.update { it.copy(fingerprintUpdating = false, fingerprintNote = null) }
                note(Note(R.string.fingerprint_done))
            }
            is com.ferb.mobile.FingerprintUpdate.Failed -> _ui.update { it.copy(fingerprintUpdating = false, fingerprintNote = fingerprintFailed(f.problem)) }
            else -> Unit
        }
    }

    // ---- pairing (PHN-442, PHN-447) ---------------------------------------------------------------------------------

    fun pair(code: String) = busy("pair") {
        val text = code.trim()
        if (text.isEmpty()) return@busy
        // typed: the sheet stays, its Pair says "Pairing", and a wrong code is said in red under the field with the text
        // kept (phonemore.sheet.pairing · Pairing, Wrong code); scanned: the page behind says it, as before
        val typed = _sheet.value == Sheet.TypeCode
        _ui.update { it.copy(pairing = !typed, pairError = null, pairErrorCode = null, said = null) }
        if (!typed) _sheet.value = null
        val refused = { n: Note?, code: String? ->
            if (typed && _sheet.value == Sheet.TypeCode && n != null && code !in ACCOUNT_REFUSALS) {
                _ui.update { it.copy(pairing = false, said = SheetSaid(SheetSaid.CODE, n)) }
            } else {
                if (typed && _sheet.value == Sheet.TypeCode) _sheet.value = null
                _ui.update { it.copy(pairing = false, pairError = n, pairErrorCode = code) }
            }
        }
        // kb PHN-828: the server's signed statement of this phone's account, for this link's own id; the Mac's daemon
        // refuses a phone of another account (or of none) before it asks the owner
        val endpoint = api.endpointId()
        val statement = when (val a = endpoint?.let { account.assertion(it) }) {
            is Answer.Ok -> a.value
            null -> { refused(Note(R.string.err_try_again), null); return@busy }
            Answer.Offline -> { refused(Note(R.string.pair_needs_internet), null); return@busy }
            is Answer.Refused -> {
                // signed out by the server: the sign-in page comes by itself; else the server isn't answering
                val n = if (a.error == AccountModel.SIGNED_OUT) null else Note(R.string.signin_not_answering)
                refused(n, null)
                return@busy
            }
        }
        when (val r = api.pair(text, statement)) {
            is Outcome.Ok -> if (typed) {
                _ui.update { it.copy(pairing = true) }
                if (_sheet.value == Sheet.TypeCode) _sheet.value = null
            }
            is Outcome.Failed -> refused(pairNote(r.error.linkCode ?: r.code, r.detail), r.error.linkCode ?: r.code)
        }
    }

    /** Cancel on the codes screen: the half-made pairing is forgotten, ready to start again. */
    fun cancelPairing() = busy("pair") {
        _ui.update { it.copy(pairing = false) }
        api.forget()
    }

    fun clearPairError() = _ui.update { it.copy(pairError = null, pairErrorCode = null) }

    // ---- FERB's account (kb PHN-827, PHN-829) -----------------------------------------------------------------------

    /** "Continue with Google" / "Continue with Apple": the site's sign-in in a Custom Tab (or the default browser). */
    fun signIn(provider: Provider) = busy("signin") {
        val url = account.begin(provider)
        val open = openBrowser
        if (open == null || runCatching { open(url) }.isFailure) account.browserLeft()
    }

    /** The App Link back from the browser (`/app/callback`): used only when its state is this sign-in's. */
    fun signInReturned(url: String) = viewModelScope.launch {
        val before = account.accountId
        if (!account.returned(url)) return@launch
        val now = account.accountId ?: return@launch
        // kb PHN-828: a Mac paired under another account isn't this account's: it is forgotten here
        val pairedUnder = prefs.pairedAccount
        if (now != before && pairedUnder != null && pairedUnder != now && _ui.value.link?.paired == true) forgetMac()
    }

    /** Back in the app without the browser's answer (it was closed): the sign-in buttons work again. */
    fun browserLeft() = account.browserLeft()

    /** A bind of an older pairing was tried in this unlock (kb PHN-828): at most once per unlock or sign-in. */
    private var bindTried = false

    /**
     * Binds a pairing made before FERB's account to [id] (kb PHN-828): the server's statement for this link's id, then
     * `phone.bind_account`. Bound: recorded, never asked again. `account_mismatch`: the Mac removed this phone; its words
     * show on the removed page. Anything else (offline, the Mac signed out, unconfirmed): nothing changes, tried again
     * at the next unlock; never an unpairing.
     */
    private suspend fun bindAccount(id: String) {
        val endpoint = api.endpointId() ?: return
        val statement = (account.assertion(endpoint) as? Answer.Ok)?.value ?: return
        when (val r = api.bindAccount(statement)) {
            is Outcome.Ok -> if (r.value && account.accountId == id) {
                prefs.pairedAccount = id
                AppLog.i("the pairing is bound to the account")
            }
            is Outcome.Failed -> if ((r.error.linkCode ?: r.code) == "account_mismatch") {
                AppLog.i("the Mac refused this phone's account; it removed the phone")
                _ui.update { gateOf(it.copy(macForgotPhone = true, removedNote = pairNote("account_mismatch", r.detail)),
                    api.state.value, api.link.value, session.locked.value) }
            }
        }
    }

    /** "I've installed it — pair now" (true), or back to the phone-first page (false). */
    fun pairNow(on: Boolean) {
        saved["pair_now"] = on
        if (!on) _sheet.value = null
    }

    /**
     * Sign out: after its question in Settings, or at once from "Use another account" where the phone isn't paired
     * (the phone-first page, the Mac's refusal of this account, its removal over it: kb PHN-842). The Mac is asked to
     * remove this phone and everything of it here goes (as Forget this Mac), then the account: the server told first,
     * what is kept here cleared whatever it said (PHN-843). The pending state is `busy` "account"; the sign-in page
     * comes, with a line when the server couldn't be told.
     */
    fun signOut() = busy("account", tap = true) {
        // the sheet stays and its pill says "Signing out" while it works (phonemore.sheet.account · Signing out)
        forgetMac()
        if (_sheet.value == Sheet.SignOut) _sheet.value = null
        account.signOut()
        saved["pair_now"] = false
        _ui.update { it.copy(accountNote = null, pairError = null, pairErrorCode = null, removedNote = null, macForgotPhone = false) }
    }

    /** Delete account (after its question): only when the server deleted it, the Mac and everything here go too. */
    fun deleteAccount() = busy("account", tap = true) {
        _ui.update { it.copy(accountNote = null, said = null) }
        if (!account.delete()) {
            // said in red in the delete sheet, above Delete account to try again (phonemore.sheet.account · Couldn't delete)
            if (_sheet.value == Sheet.DeleteAccount) _ui.update { it.copy(said = SheetSaid(SheetSaid.DELETE, Note(R.string.account_delete_failed))) }
            else _ui.update { it.copy(accountNote = Note(R.string.account_delete_failed)) }
            return@busy
        }
        _sheet.value = null
        forgetMac()
        saved["pair_now"] = false
    }

    // ---- chat -----------------------------------------------------------------------------------------------------

    fun typed(text: String) {
        dictation?.cancel()
        saved["draft"] = text
    }

    private val _held = MutableStateFlow<List<com.ferb.app.model.HeldPaste>>(emptyList())
    private var heldIds = 0L

    /**
     * What he pasted that is held out of the message box as a tile (the lab's re.phone.given): a whole address, a long
     * paste. Memory only, like the files in the box; it goes back into the words, at its place, when he sends.
     */
    val held: StateFlow<List<com.ferb.app.model.HeldPaste>> = _held.asStateFlow()

    /**
     * The message box's own field: as [typed], and a paste that is wholly an address or past the long-paste limit
     * becomes a tile (an address's page is asked of the Mac at once, `given.link`, APP-1198).
     */
    fun typedInBox(text: String) {
        dictation?.cancel()
        val before = _held.value
        val (words, held) = com.ferb.app.model.HeldPastes.follow(draft.value, text, before) { ++heldIds }
        _held.value = held
        saved["draft"] = words
        held.drop(before.size).forEach { h -> h.link?.let(::askLinkPage) }
    }

    /** A held paste's cross: it goes, as a file's does; nothing was sent. */
    fun unhold(id: Long) = _held.update { held -> held.filterNot { it.id == id } }

    /** The box emptied by a send: its words and what was held with them. */
    private fun clearBox() {
        saved["draft"] = ""
        _held.value = emptyList()
    }

    // ---- speaking to FERB (kb PHN-899, PHN-604, PHN-605) ------------------------------------------------------------

    private var dictation: Dictation? = null
    private var spokenOnto = ""
    private val _listening = MutableStateFlow(false)

    /** FERB is listening: from the tap on the microphone until the last words are in the box. */
    val listening: StateFlow<Boolean> = _listening.asStateFlow()
    private val _mic = MutableStateFlow(com.ferb.design.components.MicState.IDLE)

    /** What the microphone shows (kb PHN-643): getting ready, listening, finishing, or nothing. */
    val mic: StateFlow<com.ferb.design.components.MicState> = _mic.asStateFlow()
    private val _micLevel = MutableStateFlow(0f)

    /** How loud the phone hears him while it listens, 0..1. */
    val micLevel: StateFlow<Float> = _micLevel.asStateFlow()
    private val voiceFeed = com.ferb.design.voice.LoudnessFeed(now)
    private val _voiceSignal = MutableStateFlow(com.ferb.design.voice.VoiceSignal.SILENT)

    /**
     * The voice while the phone listens (Silk is drawn from it: the owner's listening shape, 2026-12-03): the last
     * second in 20 ms blocks, a new value only when a block begins, nothing in between (no timer of its own).
     */
    val voiceSignal: StateFlow<com.ferb.design.voice.VoiceSignal> = _voiceSignal.asStateFlow()
    private var partials = 0
    private var voiceStarted = 0L
    /** The cross or the minute ended it (not leaving the app, the lock or typing). */
    private var stopped = false
    /** The minute ended it (kb PHN-899). */
    private var limited = false

    /**
     * A tap on the microphone (kb PHN-899: tap to talk, no holding): while FERB listens the button is a cross and the
     * tap stops it ([voiceStop]); otherwise it starts listening. Before the first use of this phone's kind of
     * recognition FERB says what happens to his voice (Sheet.Voice), then Android asks for the microphone; with both,
     * FERB listens until the cross or a minute, through pauses, and the words go into the message box after what is
     * there. Nothing is recorded, stored or sent to the Mac; the words are never sent by themselves.
     */
    fun voiceTap(): VoicePress {
        val current = dictation
        if (current != null && !current.finishing) { voiceStop(); return VoicePress.DONE }
        // a new tap while the last words are still on their way: those words are kept now and a new one starts
        current?.let { AppLog.i("voice: tapped while finishing; kept and started again"); it.cancel() }
        if (dictation != null || _ui.value.gate != Gate.MAIN || session.locked.value) return VoicePress.DONE
        val input = voice
        val kind = input?.kind() ?: SpeechKind.NONE
        if (input == null || kind == SpeechKind.NONE) { voiceMiss(R.string.voice_unavailable); return VoicePress.DONE }
        if (kind.name !in prefs.voiceTold) { show(Sheet.Voice(kind)); return VoicePress.DONE }
        if (!micAllowed()) return VoicePress.ASK_MICROPHONE
        _voiceMissed.value = null
        voiceStarted = now()
        partials = 0
        stopped = false
        limited = false
        spokenOnto = draft.value
        voiceFeed.reset()
        _voiceSignal.value = com.ferb.design.voice.VoiceSignal.SILENT
        _listening.value = true
        _mic.value = com.ferb.design.components.MicState.READYING
        AppLog.i("voice start kind=$kind")
        val d = Dictation(input, kind, words = { said -> partials++; saved["draft"] = joinSpoken(spokenOnto, said) }, ended = ::voiceEnded,
            later = { ms, block -> val job = viewModelScope.launch { kotlinx.coroutines.delay(ms); block() }; { job.cancel() } },
            ready = {
                if (_mic.value == com.ferb.design.components.MicState.READYING) {
                    _mic.value = com.ferb.design.components.MicState.LISTENING
                    AppLog.i("voice ready after ${now() - voiceStarted} ms")
                }
            },
            level = {
                if (_mic.value == com.ferb.design.components.MicState.LISTENING) {
                    _micLevel.value = it
                    voiceFeed.hear(it.toDouble())?.let { v -> _voiceSignal.value = v }
                }
            },
            stopping = { AppLog.i("voice: a minute, stopping"); limited = true; finishing() })
        dictation = d
        d.start()
        return VoicePress.DONE
    }

    private val _voiceMissed = MutableStateFlow<Int?>(null)
    /**
     * What the microphone missed, in words where he is looking (the lab's ChatComposer `.missed`: a StatusChip above the
     * message box, never a toast); it goes after the toast's six seconds or at the next press. A miss with a fix of its
     * own (the microphone off: Android's settings) stays a toast with its button (APP-1165).
     */
    val voiceMissed: StateFlow<Int?> = _voiceMissed
    private var missJob: Job? = null
    private fun voiceMiss(res: Int) {
        _voiceMissed.value = res
        missJob?.cancel()
        missJob = viewModelScope.launch { kotlinx.coroutines.delay(Note.LAPSE_MS); _voiceMissed.value = null }
    }

    /**
     * The owner tapped the cross: the recogniser gives its last words, then they stay in the message box. Before it was
     * ready, with nothing heard, it just stops.
     */
    private fun voiceStop() {
        val d = dictation ?: return
        if (_mic.value == com.ferb.design.components.MicState.READYING && d.text.isEmpty()) { d.cancel(); return }
        finishing()
        d.finish()
    }

    /** The cross or the minute: the last words are on their way (the spinner after them). */
    private fun finishing() {
        _mic.value = com.ferb.design.components.MicState.FINISHING
        _micLevel.value = 0f
        stopped = true
    }

    /** The owner read the words on Sheet.Voice and goes on: Android's microphone question next, if it isn't answered. */
    fun voiceTold(kind: SpeechKind) {
        prefs.voiceTold = prefs.voiceTold + kind.name
        if (_sheet.value is Sheet.Voice) _sheet.value = null
    }

    /** Android's answer to the microphone question. */
    fun microphoneAnswered(granted: Boolean) { if (granted) note(Note(R.string.voice_ready)) else voiceMiss(R.string.voice_denied) }

    private fun voiceEnded(end: Dictation.End) {
        dictation = null
        _listening.value = false
        _mic.value = com.ferb.design.components.MicState.IDLE
        _micLevel.value = 0f
        when (end) {
            is Dictation.End.Words -> {
                AppLog.i("voice end partials=$partials after ${now() - voiceStarted} ms")
                saved["draft"] = joinSpoken(spokenOnto, end.text)
                // stopped, and nothing was heard: said, never nothing (kb PHN-643); the minute's end said too (PHN-899)
                if (end.text.isBlank() && stopped) voiceMiss(R.string.voice_no_speech)
                else if (limited) voiceMiss(R.string.voice_limit)
            }
            is Dictation.End.Failed -> {
                AppLog.i("voice error code=${end.code} languageMissing=${end.languageMissing} after ${now() - voiceStarted} ms")
                saved["draft"] = spokenOnto
                // the phone has no on-device speech for this language: its own service next time, after its words
                val next = voice?.kind()
                if (end.languageMissing && next == SpeechKind.SERVICE && next.name !in prefs.voiceTold) show(Sheet.Voice(next))
                // every failure is the lab's StatusChip line above the box, with no button (phonechat.voice; the lead's
                // ruling for APP-1192: APP-1165's Settings toast stays only where the lab draws none)
                else voiceMiss(voiceFailure(end))
            }
        }
    }

    /** Each way the recogniser can fail, in plain words (kb PHN-643); never nothing. */
    private fun voiceFailure(end: Dictation.End.Failed): Int = if (end.languageMissing) R.string.voice_language else when (end.code) {
        android.speech.SpeechRecognizer.ERROR_NO_MATCH, android.speech.SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> R.string.voice_no_speech
        android.speech.SpeechRecognizer.ERROR_NETWORK, android.speech.SpeechRecognizer.ERROR_NETWORK_TIMEOUT,
        android.speech.SpeechRecognizer.ERROR_SERVER, android.speech.SpeechRecognizer.ERROR_SERVER_DISCONNECTED -> R.string.voice_network
        android.speech.SpeechRecognizer.ERROR_AUDIO -> R.string.voice_mic_busy
        android.speech.SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> R.string.voice_denied
        android.speech.SpeechRecognizer.ERROR_RECOGNIZER_BUSY, android.speech.SpeechRecognizer.ERROR_CLIENT,
        android.speech.SpeechRecognizer.ERROR_TOO_MANY_REQUESTS -> R.string.voice_busy
        else -> R.string.voice_failed
    }

    /** Leaving the app or the lock: the microphone stops at once, and what was said stays in the box. */
    private fun stopListening() { dictation?.cancel() }

    /** Sends through the outbox (PHN-401): with the Mac off it waits there, visible and cancellable. Files go with it. */
    fun send() = busy("send") {
        // what he pasted goes back at its place, so the Mac gets the words as pasting into the field would have sent them
        val text = com.ferb.app.model.HeldPastes.expanded(draft.value, _held.value).trim()
        val files = transfers.ready.value
        // the message he replies to goes with it, as his words do (kb APP-1146; FERB.app's takeComposerQuote): the
        // quote shown in the chat on now
        val quote = shownQuote()
        if (_ui.value.temporary != null) {
            // the temporary chat sends as the chat does (the owner, 2026-11-24, ORCH-715): the box's files go to the
            // Mac first, then the message with them, `fresh`; files already on the Mac go with it now
            if (outgoing.chips.value.isNotEmpty()) {
                clearBox()
                if (quote != null) setReplyQuote(null)
                outgoing.send(text, files, temporary = true, replyTo = quote)
                if (files.isNotEmpty()) transfers.sent()
                return@busy
            }
            sendTemporary(text, files, quote)
            return@busy
        }
        // files in the box: the message shows at once and goes when its files are on the Mac (kb PHN-690, PHN-691)
        if (outgoing.chips.value.isNotEmpty()) {
            clearBox()
            if (quote != null) setReplyQuote(null)
            // a send from the earlier days goes to today, where his message is (kb PHN-698)
            saved["earlier"] = false
            outgoing.send(text, files, replyTo = quote)
            if (files.isNotEmpty()) transfers.sent()
            return@busy
        }
        if (text.isEmpty() && files.isEmpty()) return@busy
        clearBox()
        if (quote != null) setReplyQuote(null)
        saved["earlier"] = false
        val r = if (files.isEmpty() && quote == null) api.send(text) else api.sendWith(text, files, quote)
        when (r) {
            is Outcome.Ok -> {
                if (files.isNotEmpty()) transfers.sent()
                if (r.value.waitingFor == "unlock") macLocked()
                cantNotifyOnce()
            }
            // not sent: his words and the quote are back in the box (a message that waits keeps its quote in the outbox)
            is Outcome.Failed -> { saved["draft"] = text; if (replyQuote.value == null) setReplyQuote(quote); failed(r.error) }
        }
        refresh()
    }

    /** A file's cross in the message box: it goes; nothing was sent. */
    fun unpick(key: String) = outgoing.unpick(key)

    /** A message with files: stop it while its files go, try it again, send its words without the files, remove it. */
    fun stopSending(id: String) = outgoing.cancel(id)
    fun retrySending(id: String) = outgoing.retry(id)
    fun sendTextOnly(id: String) = outgoing.textOnly(id)
    fun removeSending(id: String) = outgoing.remove(id)

    /**
     * The questions of APP-1168, asked only where something is lost: Remove on a message that wasn't sent; ending the
     * temporary chat once it holds messages; ending Keep my Mac working while a task runs. Otherwise the act at once.
     */
    fun ask(a: Ask) {
        val now = when (a) {
            Ask.EndTemporary -> _ui.value.temporary?.rows.isNullOrEmpty()
            // the Mac's own count of the tasks running now
            Ask.EndInsomnia -> (_ui.value.status?.insomnia?.working ?: 0u) == 0u
            else -> false
        }
        if (now) confirmed(a) else show(Sheet.Confirming(a))
    }

    /** His Yes to an [ask]: the sheet goes and the act is done. */
    fun confirmed(a: Ask) {
        if (_sheet.value is Sheet.Confirming) show(null)
        when (a) {
            is Ask.RemoveUnsent -> cancelOutbox(a.id)
            is Ask.RemoveSending -> removeSending(a.id)
            Ask.EndTemporary -> toggleTemporary()
            Ask.EndInsomnia -> endInsomnia()
        }
    }

    fun cancelOutbox(id: String) = busy("cancel:$id") {
        when (val r = api.cancel(id)) {
            is Outcome.Ok -> if (r.value.mayHaveArrived) note(Note(R.string.outbox_may_have_arrived))
            is Outcome.Failed -> failed(r.error)
        }
        refresh()
    }

    /**
     * Try again on a message the Mac didn't take (APP-1165): its words (with what it quotes and its files already on the
     * Mac) go again as a new message, and the one that wasn't sent goes once the new one is in the outbox.
     */
    fun retryOutbox(o: com.ferb.mobile.OutboxItem) = busy("cancel:${o.id}", tap = true) {
        saved["earlier"] = false
        val r = if (o.attachments.isEmpty() && o.replyTo == null) api.send(o.text) else api.sendWith(o.text, o.attachments, o.replyTo)
        when (r) {
            is Outcome.Ok -> {
                if (r.value.waitingFor == "unlock") macLocked()
                api.cancel(o.id)
            }
            is Outcome.Failed -> failed(r.error)
        }
        refresh()
    }

    // ---- a fix beside an answer (APP-1165) ------------------------------------------------------------------------

    /**
     * One of a fix's buttons (APP-1165; [com.ferb.app.model.Fixes]). [row]: the answer's row, so its buttons run one at a
     * time and the pressed one ([i]) shows its work; [again]: the turn's request (his words and what they replied to),
     * which Try again and a switch to another service send again as a typed message goes. A sensitive call is signed
     * after the phone's prompt (PHN-112); one that opens something on the Mac's screen is callable from here (PHN-117).
     */
    fun fix(row: String, i: Int, act: com.ferb.app.model.FixAct, again: com.ferb.app.model.Resend?) = busy("fix:$row", tap = true) {
        val pressed = "fix:$row:$i"
        _ui.update { it.copy(busy = it.busy + pressed) }
        try {
            when (act) {
                com.ferb.app.model.FixAct.Resend -> again?.let { resend(it) }
                is com.ferb.app.model.FixAct.Send -> resend(com.ferb.app.model.Resend(act.words))
                is com.ferb.app.model.FixAct.UseRuntime -> {
                    val signer = freshSigner(Why.SETTING) ?: return@busy
                    // the role that failed; a fix that names none means every role (an empty list here: the library has
                    // to leave `roles` out for the Mac to read it so; the engine names the role today)
                    when (val r = unlocker.run { api.useRuntime(act.runtime, listOfNotNull(act.role), signer()) }) {
                        // then his request again, where it can be sent again; else the switch alone
                        is Outcome.Ok -> again?.let { resend(it) }
                        is Outcome.Failed -> if (r.error !is FerbException.NotSigned) failed(r.error)
                    }
                }
                is com.ferb.app.model.FixAct.OpenPlace -> {
                    val signer = freshSigner(Why.OPEN_PLACE) ?: return@busy
                    when (val r = unlocker.run { api.openPlace(act.pane, act.tab, act.page, signer()) }) {
                        is Outcome.Ok -> fixDone(row, i)
                        is Outcome.Failed -> if (r.error !is FerbException.NotSigned) failed(r.error)
                    }
                }
                is com.ferb.app.model.FixAct.OpenBrowser -> {
                    val signer = freshSigner(Why.BROWSER) ?: return@busy
                    when (val r = unlocker.run { api.openBrowser(act.browser, act.folder, act.pair, signer()) }) {
                        // the Mac's own words when the profile didn't pair
                        is Outcome.Ok -> r.value?.let { why -> note(Note(R.string.err_mac_said, why)) } ?: fixDone(row, i)
                        is Outcome.Failed -> if (r.error !is FerbException.NotSigned) failed(r.error)
                    }
                }
                com.ferb.app.model.FixAct.Unlock -> unlockMacNow()
                com.ferb.app.model.FixAct.PairAgain -> show(Sheet.Forget)
            }
        } finally {
            _ui.update { it.copy(busy = it.busy - pressed) }
        }
    }

    /** The pressed button says it went, with its tick, a moment (as a stopped task's Stop), then rests. */
    private suspend fun fixDone(row: String, i: Int) {
        val done = "fixed:$row:$i"
        _ui.update { it.copy(busy = it.busy + done) }
        try { delay(STOPPED_SHOWN_MS) } finally { _ui.update { it.copy(busy = it.busy - done) } }
    }

    /**
     * A request sent again by a fix (its Try again, or one of its choices, APP-1165): as a typed message goes (the
     * outbox, or the temporary chat while it is on), with the message it replied to, never touching what he is typing or
     * quoting now.
     */
    private suspend fun resend(again: com.ferb.app.model.Resend) {
        val text = again.text
        if (text.isBlank()) return
        if (_ui.value.temporary != null) { sendTemporary(text, quote = again.replyTo, fromBox = false); return }
        // a send from the earlier days goes to today, where his message is (kb PHN-698)
        saved["earlier"] = false
        val q = again.replyTo
        when (val r = if (q == null) api.send(text) else api.sendWith(text, emptyList(), q)) {
            is Outcome.Ok -> {
                if (r.value.waitingFor == "unlock") macLocked()
                cantNotifyOnce()
            }
            is Outcome.Failed -> failed(r.error)
        }
        refresh()
    }

    /** Stop needs no unlock (PHN-125: a locked connection can stop FERB) and is never queued. */
    fun stop(taskId: String?) = busy("stop:$taskId") {
        if (taskId == null) return@busy
        when (val r = api.stop(listOf(taskId))) {
            is Outcome.Ok -> {
                // stopped from its short view or Watch live: that Stop says "Stopped" with the tick, then the sheet folds
                // (the redesign's phonemore.sheet.task); from anywhere else, the toast says it
                val shown = _sheet.value
                if ((shown as? Sheet.Task)?.taskId == taskId || (shown as? Sheet.Live)?.taskId == taskId) {
                    stoppedTask.value = taskId
                    kotlinx.coroutines.delay(STOPPED_SHOWN_MS)
                    if (_sheet.value == shown) { if (shown is Sheet.Live) closeLive() else _sheet.value = null }
                    stoppedTask.value = null
                } else note(Note(R.string.stopped))
            }
            is Outcome.Failed -> failed(r.error)
        }
    }

    /** The task the open short view or Watch live just stopped (its Stop says "Stopped" a moment before the sheet folds). */
    val stoppedTask = MutableStateFlow<String?>(null)

    /** "Stop everything on the Mac" (DMN-1, PHN-125): after the owner's confirmation; no fingerprint, never queued. */
    fun stopEverything() = busy("stop-all", tap = true) {
        when (val r = api.stopEverything()) {
            is Outcome.Ok -> {
                // the Mac in reach: the sheet says "Stopped" with its tick, then folds, and the Mac tab's row says it is
                // stopped with Let FERB work again (phonemore.sheet.stop · Stopped); out of reach the sheet folds and the
                // toast keeps the Mac's words, offering nothing (APP-1165)
                val inReach = _ui.value.link?.phase == LinkPhase.ONLINE
                if (inReach && _sheet.value == Sheet.StopAll) {
                    _ui.update { it.copy(said = SheetSaid(SheetSaid.STOPPED, Note(R.string.sheet_stopped))) }
                    api.status(); apply(null, statusOnly = true)
                    delay(STOPPED_SHOWN_MS)
                    if (_sheet.value == Sheet.StopAll) show(null)
                } else {
                    if (_sheet.value == Sheet.StopAll) show(null)
                    note(Note(if (inReach) R.string.stop_all_stopped else R.string.stop_all_done))
                    api.status(); apply(null, statusOnly = true)
                }
            }
            is Outcome.Failed -> { if (_sheet.value == Sheet.StopAll) show(null); failed(r.error) }
        }
    }

    /**
     * Let FERB work again (APP-1165): lifts the stop (`stop.lift`) only on his own press, signed after the phone's
     * prompt like any sensitive change (PHN-112). The Mac's status then says FERB goes on.
     */
    fun liftStop() = busy("lift-stop", tap = true) {
        val signer = freshSigner(Why.YES) ?: return@busy
        when (val r = unlocker.run { api.liftStop(signer()) }) {
            is Outcome.Ok -> { api.status(); apply(null, statusOnly = true) }
            is Outcome.Failed -> if (r.error !is FerbException.NotSigned) failed(r.error)
        }
    }

    /**
     * "Ask me again" (PHN-611): FERB stops using the Mac's screen without asking; the line goes when the Mac's status
     * says so. When it ends on the Mac (the owner came back, the Mac slept) the status says so too; no notification.
     */
    fun endScreenUse() = busy("screen-use") {
        when (val r = api.endScreenUse()) {
            is Outcome.Ok -> {
                _ui.update { u -> u.copy(status = u.status?.copy(screenUse = r.value.screenUse)) }
                note(Note(R.string.screen_use_ended))
            }
            is Outcome.Failed -> failed(r.error)
        }
    }

    // ---- insomnia mode (APP-980..APP-985) ------------------------------------------------------------------------

    /** The Mac's insomnia mode as its status last said it (none: an older Mac, which can't do it). */
    private fun keepInsomnia(i: com.ferb.mobile.Insomnia?) {
        if (i != null) _ui.update { u -> u.copy(status = u.status?.copy(insomnia = i)) }
    }

    /** "Keep my Mac working" turned on: its warning first (APP-980), never straight on. */
    fun askInsomnia() = show(Sheet.Insomnia)

    /**
     * Keep it working (APP-980, APP-984): the way he chose and his one Yes, signed with the fingerprint like a setting
     * (a sensitive change on the Mac, PHN-112). The sheet goes once the Mac took it.
     */
    fun startInsomnia(variant: String, screenYes: Boolean) = busy("insomnia", tap = true) {
        val signer = freshSigner(Why.INSOMNIA) ?: return@busy
        when (val r = unlocker.run { api.startInsomnia(variant, screenYes, signer()) }) {
            is Outcome.Ok -> {
                keepInsomnia(r.value.insomnia)
                // already on: said in the sheet in place of its ends line, with Close (phonemore.sheet.insomnia · Already
                // on); else the sheet folds and the Mac tab's card shows it on
                if (r.value.already && _sheet.value == Sheet.Insomnia) {
                    _ui.update { it.copy(said = SheetSaid(SheetSaid.INSOMNIA_ON, Note(R.string.insomnia_already))) }
                } else {
                    if (_sheet.value == Sheet.Insomnia) _sheet.value = null
                    if (r.value.already) note(Note(R.string.insomnia_already))
                }
            }
            is Outcome.Failed -> if (r.error !is FerbException.NotSigned) failed(r.error)
        }
    }

    /**
     * End (plain: it only takes something away; no fingerprint). Asked first only while a task runs ([ask], APP-1168).
     * How it ended is said once from the Mac's status.
     */
    fun endInsomnia() = busy("insomnia-end", tap = true) {
        when (val r = api.endInsomnia()) {
            is Outcome.Ok -> keepInsomnia(r.value.insomnia)
            is Outcome.Failed -> failed(r.error)
        }
    }

    /** Lock my Mac (APP-983): the owner's button only; FERB never locks by itself. */
    fun lockMac() = busy("lock-mac", tap = true) {
        when (val r = api.lockMac()) {
            is Outcome.Ok -> {
                keepInsomnia(r.value.insomnia)
                if (r.value.text.isNotEmpty()) note(Note(R.string.err_mac_said, r.value.text))
            }
            is Outcome.Failed -> failed(r.error)
        }
    }

    /** It's fine: the notice is answered; FERB goes on. */
    fun insomniaFine(noticeId: String) = busy("insomnia-fine", tap = true) {
        when (val r = api.dismissInsomniaNotice(noticeId)) {
            is Outcome.Ok -> keepInsomnia(r.value)
            is Outcome.Failed -> failed(r.error)
        }
    }

    /** Show me (APP-983): the camera view; the library refuses it on the public relay and the view says why. */
    fun showCamera() {
        _sheet.value = Sheet.Camera
        camera.start()
    }

    /** The app locked under the camera: unlock (one prompt) and look again. */
    fun cameraAgain() = busy("camera") {
        if (_sheet.value != Sheet.Camera) return@busy
        val p = prompts ?: return@busy
        if (camera.view.value?.needsUnlock == true) {
            when (val r = api.unlock(p.signer(KeyKind.LOCK, Why.OPEN))) {
                is Outcome.Ok -> _ui.update { it.copy(needsMacUnlock = false) }
                is Outcome.Failed -> { if (r.error !is FerbException.NotSigned) failed(r.error); return@busy }
            }
        }
        camera.start()
    }

    fun closeCamera() {
        camera.stop()
        if (_sheet.value == Sheet.Camera) _sheet.value = null
    }

    fun loadOlder() = busy("older") {
        val conv = _ui.value.conversation ?: return@busy
        if (_ui.value.older !is OlderState.Available) return@busy
        when (val r = api.loadOlder(conv)) {
            is Outcome.Failed -> if (r.error is FerbException.NeedsUnlock) macLocked()
            is Outcome.Ok -> Unit
        }
        refresh()
    }

    // ---- questions (PHN-415, PHN-417, PHN-470) ----------------------------------------------------------------------

    /**
     * Sends an answer. Where the Mac's status says the answer needs the phone's proof, the fingerprint (on a phone
     * without one, the lock key's prompt) is asked up front; a plain No and an empty answer never ask. A refusal still
     * asks once, as before (AnswerFlow).
     */
    fun answer(approvalId: String, input: AnswerInput) = busy("answer:$approvalId") {
        val p = prompts ?: return@busy
        val q = _ui.value.questions.firstOrNull { it.approvalId == approvalId }
        val declines = (input is AnswerInput.Approve && !input.granted) || (input is AnswerInput.Words && input.text.isEmpty())
        // "until I'm back" needs the app's unlock (the locked path below unlocks and tries once more), never a fingerprint
        val upfront = if (q != null && q.needsProof && !declines && input !is AnswerInput.UntilBack) {
            if (q.needs?.fingerprint == true) KeyKind.STRONG else KeyKind.LOCK
        } else {
            null
        }
        val flow = AnswerFlow(api, { api.state.value.keys }) { kind -> p.signer(kind, Why.YES) }
        answered(approvalId, flow.answer(approvalId, input, upfront))
    }

    private suspend fun answered(approvalId: String, r: Answered) {
        when (r) {
            Answered.Sent -> refresh()
            Answered.NotSent -> Unit
            Answered.NeedsPairingAgain ->
                note(Note(if (_ui.value.keys?.updateFingerprint == true) R.string.answer_needs_fingerprint else R.string.answer_needs_pairing))
            is Answered.Failed -> if (r.error.linkCode == com.ferb.app.model.NotWaiting.CODE) notWaiting(approvalId) else failed(r.error)
        }
    }

    /**
     * The Mac refused his answer because the question no longer waits (kb PHN-108: answered on the Mac, or ended): its
     * card closes at once and stays closed till the Mac's chat says more of it ([com.ferb.app.model.NotWaiting]), with
     * one short line.
     */
    private suspend fun notWaiting(approvalId: String) {
        val items = lastView?.questions?.let { q -> q + lastTemporary?.transcript?.questions.orEmpty() }
        prefs.notWaiting = com.ferb.app.model.NotWaiting.close(prefs.notWaiting, approvalId, items)
        note(Note(R.string.question_gone))
        apply(null, statusOnly = true)
    }

    /**
     * After the chat synced (the app opened, the link back): the Mac's list of what waits, read now, closes every open
     * question of the chat it doesn't hold (kb PHN-108): one answered on the Mac while this phone was away, or whose
     * entry the Mac's chat left open. One cheap call, only when the chat holds an open question.
     */
    private suspend fun checkWaiting() {
        val items = (api.transcript() as? Outcome.Ok)?.value?.questions?.let { q -> q + lastTemporary?.transcript?.questions.orEmpty() } ?: return
        if (items.none { it.open && it.approvalId != null && it.approvalId !in prefs.notWaiting }) return
        val status = (api.status() as? Outcome.Ok)?.value ?: return
        val stale = com.ferb.app.model.NotWaiting.unlisted(items, status).filter { it !in prefs.notWaiting }
        if (stale.isEmpty()) return
        AppLog.i("questions no longer waiting on the Mac: ${stale.size}")
        prefs.notWaiting = stale.fold(prefs.notWaiting) { m, id -> com.ferb.app.model.NotWaiting.close(m, id, items) }
        refresh()
    }

    /**
     * A hidden answer (PHN-109, PHN-110; kb PHN-536): the [count] typed characters of [chars] go into the library's
     * [SecretInput] one UTF-16 unit at a time (each a plain number, so the secret never becomes a String or a byte
     * buffer here), [chars] is overwritten with zeros at once, before anything else happens, and the SecretInput is
     * emptied and destroyed when the answer ends, whether it was sent, refused or the prompt was cancelled (the owner
     * types it again then). Nothing the view model keeps holds the secret.
     */
    fun answerHidden(approvalId: String, chars: CharArray, count: Int): Job {
        val secret = SecretInput()
        try {
            for (i in 0 until count.coerceIn(0, chars.size)) secret.push(chars[i].code.toUShort())
        } finally {
            chars.fill('\u0000')
        }
        val what = "answer:$approvalId"
        return viewModelScope.launch {
            try {
                val p = prompts ?: return@launch
                if (what in _ui.value.busy) return@launch
                _ui.update { it.copy(busy = it.busy + what) }
                try {
                    val flow = AnswerFlow(api, { api.state.value.keys }) { kind -> p.signer(kind, Why.YES) }
                    answered(approvalId, flow.answerHidden(approvalId, secret))
                } finally {
                    _ui.update { it.copy(busy = it.busy - what) }
                }
            } finally {
                runCatching { secret.clear() }
                secret.destroy()
            }
        }
    }

    // ---- files (PHN-113, PHN-115, PHN-121, PHN-127) ----------------------------------------------------------------

    /**
     * The Files tab opened: the Mac's recent files for this phone (the Mac's unlock: asked once if its window closed)
     * and the places' counts, read only when cheap (no prompt; left out when they can't be read).
     */
    fun filesOpened() {
        if (session.locked.value || api.link.value?.phase != LinkPhase.ONLINE) return
        loadRecent()
        if (_ui.value.files.counts.isNotEmpty()) return
        viewModelScope.launch {
            val counts = HashMap<String, Long>()
            for (place in PLACES) {
                val r = api.files(place, null)
                if (r is Outcome.Ok) counts[place] = r.value.total.toLong() else break
            }
            _ui.update { it.copy(files = it.files.copy(counts = counts)) }
        }
    }

    // ---- the sites' own icons (contract e3 §1, AC-G7, PS-G30) ----------------------------------------------------

    private val _siteIcons = MutableStateFlow<Map<String, androidx.compose.ui.graphics.ImageBitmap>>(emptyMap())
    /** The sites' own icons FERB on the Mac holds, by host (the kit's `LocalSiteIcon` reads them; else the letter tile). */
    val siteIcons: StateFlow<Map<String, androidx.compose.ui.graphics.ImageBitmap>> = _siteIcons
    /** When each host was last asked: once per host while the app runs, again after [SITE_ICON_RETRY_MS] if it had none. */
    private val siteIconAsked = HashMap<String, Long>()

    /**
     * Asks the Mac for a site's icon when a view first draws that host (FERB.app's `SiteIcons.shared` rule): never
     * twice for a host that has one; a refusal (the shared relay, locked, offline) or none is asked again 10 minutes on.
     */
    fun wantSiteIcon(host: String) {
        if (host.isEmpty() || host in _siteIcons.value) return
        val t = now()
        val last = siteIconAsked[host]
        if (last != null && t - last < SITE_ICON_RETRY_MS) return
        siteIconAsked[host] = t
        viewModelScope.launch {
            val bytes = (withContext(io) { api.siteIcon(host) } as? Outcome.Ok)?.value ?: return@launch
            val image = withContext(io) { android.graphics.BitmapFactory.decodeByteArray(bytes, 0, bytes.size)?.asImageBitmap() } ?: return@launch
            _siteIcons.update { it + (host to image) }
        }
    }

    // ---- what his messages' files are on the Mac (APP-1189) ------------------------------------------------------

    private val _given = MutableStateFlow<Map<String, com.ferb.mobile.GivenThing>>(emptyMap())
    /** What each of his messages' files is on the Mac, by its path: asked once per path while the app runs. */
    val given: StateFlow<Map<String, com.ferb.mobile.GivenThing>> = _given
    private val _givenPictures = MutableStateFlow<Map<String, androidx.compose.ui.graphics.ImageBitmap>>(emptyMap())
    /** A small picture of each of his messages' pictures, by path (never on the public relays: the Mac refuses it). */
    val givenPictures: StateFlow<Map<String, androidx.compose.ui.graphics.ImageBitmap>> = _givenPictures
    private val givenAsked = mutableSetOf<String>()

    /**
     * Asks the Mac what these files are (when a message with them is drawn): each path once; one not answered (locked,
     * offline) is asked again the next time it is drawn. Never asks for the fingerprint: the tiles show their names till
     * the phone is unlocked.
     */
    fun askGiven(paths: List<String>) {
        val new = paths.filter { it.startsWith("/") && givenAsked.add(it) }.take(GIVEN_MOST)
        if (new.isEmpty()) return
        viewModelScope.launch {
            when (val r = withContext(io) { api.givenThings(new) }) {
                is Outcome.Ok -> {
                    _given.update { it + r.value.associateBy { t -> t.path } }
                    for (t in r.value.filter { it.kind == "picture" }) {
                        val bytes = (withContext(io) { api.givenPicture(t.path) } as? Outcome.Ok)?.value ?: continue
                        val image = withContext(io) {
                            android.graphics.BitmapFactory.decodeByteArray(bytes, 0, bytes.size)?.asImageBitmap()
                        } ?: continue
                        // the newest pictures are kept; a message scrolled far back asks again when shown
                        _givenPictures.update { (it + (t.path to image)).entries.toList().takeLast(GIVEN_PICTURES_KEPT).associate { e -> e.key to e.value } }
                    }
                }
                is Outcome.Failed -> givenAsked.removeAll(new.toSet())
            }
        }
    }

    // ---- a pasted address's page; the pictures FERB shows (contract e3 §10c, §10e) -------------------------------------

    /** What is known of a pasted address's page: [page] once read; [failed] when the Mac couldn't be asked. */
    data class LinkTile(val page: com.ferb.mobile.LinkPage? = null, val failed: Boolean = false)

    private val _linkPages = MutableStateFlow<Map<String, LinkTile>>(emptyMap())
    /** Each pasted address's page by its address; absent while it is asked. */
    val linkPages: StateFlow<Map<String, LinkTile>> = _linkPages
    private val linksAsked = mutableSetOf<String>()

    /**
     * Asks the Mac for a pasted address's page (when a message with it is drawn), once per address while the app runs;
     * one not answered (locked, offline) is asked again the next time it is drawn. Never asks for the fingerprint: the
     * tile shows the address till then. The page's own picture is kept for the chat's viewer (the tile draws none).
     */
    fun askLinkPage(url: String) {
        if (url.isEmpty() || !linksAsked.add(url)) return
        viewModelScope.launch {
            when (val r = withContext(io) { api.linkPage(url) }) {
                is Outcome.Ok -> _linkPages.update { it + (url to LinkTile(r.value)) }
                is Outcome.Failed -> { linksAsked.remove(url); _linkPages.update { it + (url to LinkTile(failed = true)) } }
            }
        }
    }

    private val _shownPictures = MutableStateFlow<Map<String, androidx.compose.ui.graphics.ImageBitmap>>(emptyMap())
    /** The pictures FERB showed in its answers, by id: only those the Mac gave (none while locked or on the shared relay). */
    val shownPictures: StateFlow<Map<String, androidx.compose.ui.graphics.ImageBitmap>> = _shownPictures
    private val picturesAsked = mutableSetOf<String>()

    /**
     * Asks the Mac for a picture FERB showed (when its answer is drawn), once per id; null (the Mac no longer holds it)
     * is said where the picture was, as FERB.app says it; refused (the shared relay) leaves it undrawn, as before; a
     * failure to reach the Mac asks again the next time it is drawn.
     */
    fun askPicture(id: String) {
        if (id.isEmpty() || !picturesAsked.add(id)) return
        viewModelScope.launch {
            when (val r = withContext(io) { api.picture(id) }) {
                is Outcome.Ok -> {
                    // ORCH-832: none from the Mac is a one-time picture that's gone (a kept one stays with its chat)
                    val p = r.value ?: return@launch _picturesGone.update { it + id }
                    val image = withContext(io) { android.graphics.BitmapFactory.decodeByteArray(p.bytes, 0, p.bytes.size)?.asImageBitmap() } ?: return@launch
                    if (!p.kept) _oneTimePictures.update { it + id }
                    _shownPictures.update { (it + (id to image)).entries.toList().takeLast(GIVEN_PICTURES_KEPT).associate { e -> e.key to e.value } }
                }
                is Outcome.Failed -> if (r.error is FerbException.Offline || r.error is FerbException.NeedsUnlock) picturesAsked.remove(id)
            }
        }
    }

    private val _oneTimePictures = MutableStateFlow<Set<String>>(emptySet())
    /** ORCH-832: the pictures FERB showed that the Mac holds only for now (one-time), until he keeps them. */
    val oneTimePictures: StateFlow<Set<String>> = _oneTimePictures
    private val _keepingPictures = MutableStateFlow<Set<String>>(emptySet())
    /** Keeps on their way to the Mac. */
    val keepingPictures: StateFlow<Set<String>> = _keepingPictures
    private val _picturesGone = MutableStateFlow<Set<String>>(emptySet())
    /**
     * One-time pictures the Mac no longer has (ORCH-807, ORCH-832: memory only unless kept): the answer draws their
     * place with the Mac's line, "This one-time picture is gone."
     */
    val picturesGone: StateFlow<Set<String>> = _picturesGone

    /**
     * ORCH-832: his Keep on a one-time picture while it shows (`pictures.keep`): kept on the Mac with its chat, the mark
     * goes; refused (the Mac no longer has it), it is gone; not reached, Keep is there again.
     */
    fun keepPicture(id: String) {
        if (id !in _oneTimePictures.value || id in _keepingPictures.value) return
        _keepingPictures.update { it + id }
        viewModelScope.launch {
            val r = withContext(io) { api.keepPicture(id) }
            _keepingPictures.update { it - id }
            when (r) {
                is Outcome.Ok -> if (r.value) _oneTimePictures.update { it - id }
                is Outcome.Failed -> if (r.error is FerbException.Refused) {
                    _oneTimePictures.update { it - id }
                    _shownPictures.update { it - id }
                    _picturesGone.update { it + id }
                }
            }
        }
    }

    // ---- the chat's viewer (the owner, 2026-12-05: "a smooth curved box on the chat view only ... inside it") -------

    /**
     * His tap on a thing in the chat: it opens in the chat's viewer. A file the viewer draws is fetched from the Mac as
     * the Files tab fetches (by its path, a key place's with its own fingerprint, PHN-121; a task's by its task and
     * place, PHN-535); one it can't draw is fetched only when he asks for Open with.
     */
    fun view(what: com.ferb.app.model.Viewing) {
        closeViewer()
        _viewer.value = when (what) {
            is com.ferb.app.model.Viewing.Picture -> { askPicture(what.id); com.ferb.app.model.ViewerState(what) }
            is com.ferb.app.model.Viewing.Link -> { askLinkPage(what.url); com.ferb.app.model.ViewerState(what) }
            is com.ferb.app.model.Viewing.MacFile ->
                if (!what.gone && com.ferb.app.model.ViewKind.of(what.name).draws) viewerFetch(what) else com.ferb.app.model.ViewerState(what)
            is com.ferb.app.model.Viewing.TaskFile -> {
                val had = transfers.ofTask(what.taskId, what.index.toLong())?.takeIf { it.phase != Phase.FAILED }
                if (had != null || com.ferb.app.model.ViewKind.of(what.name).draws) viewerFetch(what) else com.ferb.app.model.ViewerState(what)
            }
            else -> com.ferb.app.model.ViewerState(what)
        }
    }

    /** Its bytes, for Open with (a kind the viewer doesn't draw) or once more after a fetch that failed. */
    fun viewerFetch() {
        val s = _viewer.value ?: return
        val t = s.key?.let { k -> transfers.list.value.firstOrNull { it.key == k } }
        when {
            t == null -> _viewer.value = viewerFetch(s.what)
            t.phase == Phase.FAILED -> { transfers.remove(t.key); _viewer.value = viewerFetch(s.what) }
            t.phase == Phase.PAUSED || t.phase == Phase.WAITING_PATH -> transfers.resume(t.key)
        }
    }

    private fun viewerFetch(what: com.ferb.app.model.Viewing): com.ferb.app.model.ViewerState = when (what) {
        is com.ferb.app.model.Viewing.MacFile -> {
            val had = transfers.list.value.any { it.way == com.ferb.app.model.Way.FETCH && it.batch == null && it.macPath == what.path && it.phase != Phase.FAILED }
            com.ferb.app.model.ViewerState(what, transfers.fetch(what.path, what.name, what.size, what.closed, viewer = true), started = !had)
        }
        is com.ferb.app.model.Viewing.TaskFile -> {
            val had = transfers.ofTask(what.taskId, what.index.toLong())?.takeIf { it.phase != Phase.FAILED }
            com.ferb.app.model.ViewerState(what, transfers.fetchTaskFile(what.taskId, what.index.toLong(), what.name), started = had == null)
        }
        else -> com.ferb.app.model.ViewerState(what)
    }

    /**
     * The viewer closes (×, a swipe down, a tap beside it, Back): a key place's copy goes now (PHN-11), and a fetch it
     * started that hasn't finished stops and goes; a finished one stays in the app's cache like any fetched file
     * (gone at the lock, PHN-515).
     */
    fun closeViewer() {
        val s = _viewer.value ?: return
        _viewer.value = null
        val t = s.key?.let { k -> transfers.list.value.firstOrNull { it.key == k } } ?: return
        if (t.keyPlace || (s.started && t.phase != Phase.DONE)) transfers.remove(t.key)
    }

    /** The Mac's recent files: made by FERB, fetched or sent by this phone (T-1211). */
    fun loadRecent() = busy("recent") {
        when (val r = unlocker.run { api.recentFiles(RECENT_FILES) }) {
            is Outcome.Ok -> _ui.update { it.copy(files = it.files.copy(recent = r.value, recentNote = null)) }
            is Outcome.Failed -> if (r.error !is FerbException.NotSigned) _ui.update { it.copy(files = it.files.copy(recentNote = errorNote(r.error))) }
        }
    }

    /** Searches names on the Mac, inside the folder open (or the whole home folder). Never by contents. */
    fun search(query: String) {
        val q = query.trim()
        if (q.isEmpty()) return
        val path = _ui.value.files.folder?.path
        _ui.update { it.copy(files = it.files.copy(search = SearchUi(q, path))) }
        busy("search") {
            val r = unlocker.run { api.searchFiles(q, path) }
            _ui.update { u ->
                val s = u.files.search?.takeIf { it.query == q && it.path == path } ?: return@update u
                u.copy(files = u.files.copy(search = when (r) {
                    is Outcome.Ok -> s.copy(loading = false, found = r.value)
                    is Outcome.Failed -> s.copy(loading = false, problem = if (r.error is FerbException.NotSigned) Note(R.string.files_not_opened) else errorNote(r.error))
                }))
            }
        }
    }

    /** The next page of matches, added under the ones shown (PHN-609: 500 a page, as many pages as the owner asks for). */
    fun searchMore() {
        val s = _ui.value.files.search ?: return
        val next = s.found?.next ?: return
        busy("more") {
            val r = unlocker.run { api.searchFiles(s.query, s.path, next) }
            _ui.update { u ->
                val now = u.files.search?.takeIf { it.query == s.query && it.path == s.path && it.found?.next == next } ?: return@update u
                val had = now.found ?: return@update u
                u.copy(files = u.files.copy(search = when (r) {
                    is Outcome.Ok -> now.copy(found = r.value.copy(files = had.files + r.value.files))
                    is Outcome.Failed -> now.copy(problem = errorNote(r.error))
                }))
            }
        }
    }

    fun closeSearch() = _ui.update { it.copy(files = it.files.copy(search = null)) }

    /** A found or recent file: a folder opens in the browser (the search closes), a file is fetched as from a folder. */
    fun openFound(f: FoundFile) {
        if (f.dir) { closeSearch(); openFolder(f.path) } else transfers.fetch(f.path, f.name, f.size.toLong(), false)
    }

    /**
     * Gets the open folder whole (PHN-13): the Mac lists every file under it, then each is fetched into this phone's
     * fetched files. A key place's folder is not fetched whole (each of its files asks for the fingerprint by itself).
     */
    fun fetchFolder() = busy("tree") {
        val f = _ui.value.files.folder ?: return@busy
        if (f.locked) return@busy
        when (val r = unlocker.run { api.tree(f.path, null) }) {
            is Outcome.Ok -> if (r.value.files.isEmpty()) note(Note(R.string.files_tree_empty)) else transfers.fetchFolder(r.value)
            is Outcome.Failed -> if (r.error !is FerbException.NotSigned) _ui.update { it.copy(files = it.files.copy(problem = filesNote(r.error))) }
        }
    }

    /** A folder the owner picked in the system's folder picker (a tree Uri as text): sent whole to the Mac. */
    fun sendFolder(uri: String, forChat: Boolean) = busy("stage") {
        val folder = withContext(Dispatchers.IO) { local.folder(uri) }
        when {
            folder == null -> note(Note(R.string.files_folder_unreadable))
            folder.files.isEmpty() -> note(Note(R.string.files_folder_empty))
            else -> transfers.sendFolder(folder, forChat)
        }
    }

    /** A file on a finished task's result card (kb PHN-535): fetched by the task and its place; opened on a tap. */
    fun fetchTaskFile(taskId: String, index: Int, name: String) {
        transfers.fetchTaskFile(taskId, index.toLong(), name)
    }

    /** Opens a folder of the Mac; a key place asks for the fingerprint for that very path first (PHN-121). */
    fun openFolder(path: String, keyPlace: Boolean = false) = busy("folder") {
        _ui.update { it.copy(files = it.files.copy(loading = path, problem = null, failedPath = null)) }
        val r = unlocker.withProof(keyPlace, Why.FILE) { signer -> api.files(path, signer) }
        _ui.update {
            when (r) {
                is Outcome.Ok -> it.copy(files = it.files.copy(folder = r.value, loading = null))
                is Outcome.Failed -> it.copy(files = it.files.copy(loading = null, problem = filesNote(r.error), failedPath = path))
            }
        }
    }

    /**
     * The open folder's next page, added under the entries shown (PHN-609: 500 a page, as many pages as the owner
     * asks for); a key place's folder asks for the fingerprint for its path again, as opening it did (PHN-121).
     */
    fun folderMore() {
        val f = _ui.value.files.folder ?: return
        val next = f.next ?: return
        busy("more") {
            val r = unlocker.withProof(f.locked, Why.FILE) { signer -> api.files(f.path, signer, next) }
            _ui.update {
                val now = it.files.folder?.takeIf { cur -> cur.path == f.path && cur.next == next } ?: return@update it
                when (r) {
                    is Outcome.Ok -> it.copy(files = it.files.copy(folder = r.value.copy(entries = now.entries + r.value.entries)))
                    is Outcome.Failed -> it.copy(files = it.files.copy(problem = filesNote(r.error)))
                }
            }
        }
    }

    /** Up one folder; from a place, back to the places. */
    fun folderUp() {
        val f = _ui.value.files.folder ?: return
        val parent = f.parent
        if (parent == null || f.path in PLACES || f.path == "~") _ui.update { it.copy(files = it.files.copy(folder = null, problem = null)) }
        else openFolder(parent)
    }

    fun openEntry(e: FileEntry) {
        if (e.dir) openFolder(e.path, e.locked) else transfers.fetch(e.path, e.name, e.size.toLong(), e.locked)
    }

    /** The owner opened or shared a fetched file in another app (his tap): a key place's copy goes when he is back. */
    fun handedOut(key: String) {
        if (transfers.list.value.firstOrNull { it.key == key }?.keyPlace == true) openedKeyFiles.add(key)
    }

    /** Files the owner picked in the system's picker (content Uris as text): copied here, then sent to the Mac. */
    fun sendFiles(uris: List<String>, forChat: Boolean) = busy("stage") {
        if (uris.isEmpty()) return@busy
        if (forChat) { stageIntoBox(uris); return@busy }
        val staged = withContext(Dispatchers.IO) { uris.mapNotNull(local::stage) }
        if (staged.size < uris.size) note(Note(R.string.files_unreadable))
        // for the chat they wait in the message box until Send (kb PHN-690); from the Files tab the tap is the send
        if (staged.isNotEmpty()) { if (forChat) outgoing.pick(staged) else transfers.send(staged, forChat = false) }
    }

    /**
     * Picked for the chat (AC-G4): each file's tile is in the box at once, dim with its bar while it is copied in
     * (re.phone.given · Still arriving); one that can't be read leaves and the note says so.
     */
    private suspend fun stageIntoBox(uris: List<String>) {
        val picked = withContext(io) { uris.map { u -> local.peek(u) } }
        val keys = picked.map { p -> p?.let { outgoing.arriving(it.name, it.size ?: 0L) } }
        var unread = picked.count { it == null }
        for ((p, key) in picked.zip(keys)) {
            if (p == null || key == null) continue
            val size = p.size?.takeIf { it > 0 }
            var shown = 0f
            val staged = withContext(io) {
                local.stage(p) { n -> size?.let { (n.toFloat() / it).coerceIn(0f, 1f) }?.takeIf { it - shown >= 0.02f }?.let { shown = it; outgoing.arrivingAt(key, it) } }
            }
            if (staged != null) outgoing.arrived(key, staged) else { outgoing.lost(key); unread++ }
        }
        if (unread > 0) note(Note(R.string.files_unreadable))
    }

    /** The files of a finished batch go to the composer, to send with a message. */
    fun attachToChat(batch: String) {
        transfers.attach(batch)
        openChat()
    }

    /** Pauses a file, or the file under way in a batch. */
    fun pause(key: String) {
        val t = transfers.list.value.firstOrNull { it.key == key } ?: return
        val running = if (t.batch != null) transfers.list.value.firstOrNull { it.batch == t.batch && it.phase == Phase.RUNNING } else t
        running?.let { transfers.pause(it.key) }
    }

    private fun filesNote(e: FerbException): Note = when {
        e is FerbException.NotSigned -> Note(R.string.files_not_opened)
        else -> errorNote(e)
    }

    // ---- FERB's review of what an import brought in (kb MEM-460..457) -------------------------------------------------

    /** The review as the Mac has it now, read when its card shows (the Mac's unlock if its window closed). A failure keeps the list. */
    fun loadReview() = busy(com.ferb.app.model.Review.LOAD) {
        when (val r = unlocker.run { api.memoryReview() }) {
            is Outcome.Ok -> showReview(r.value)
            is Outcome.Failed -> AppLog.i("memory review not read: ${r.error.linkCode ?: r.error.javaClass.simpleName}")
        }
    }

    /**
     * The owner's answer to items of one part (one item, a group's or all of the part's), on its way under [key]
     * ([com.ferb.app.model.Review.key]): the Mac's reply is the list from then on (an answered item leaves it). A failure
     * leaves the list as it was and says why.
     */
    fun answerReview(part: String, ids: List<String>, answer: String, key: String = com.ferb.app.model.Review.key(part, ids.singleOrNull())) =
        busy(key, tap = true) {
            when (val r = unlocker.run { api.answerMemoryReview(part, ids, answer) }) {
                is Outcome.Ok -> {
                    showReview(r.value)
                    // the last answer closes FERB's question on the Mac: the chat follows
                    if (r.value.count == 0uL) refresh()
                }
                is Outcome.Failed -> if (r.error !is FerbException.NotSigned) failed(r.error)
            }
        }

    private fun showReview(r: com.ferb.mobile.MemoryReview) {
        _review.value = r
        val listed = com.ferb.app.model.Review.ids(r).toSet()
        _unticked.update { it intersect listed }
    }

    /** One tap on a line (MEM-486): ticked lines are approved by Approve all, unticked ones declined. */
    fun toggleReview(id: String) = _unticked.update { if (id in it) it - id else it + id }

    /**
     * Approve all ([approve]: every ticked line its part's yes, every unticked one its no) or Decline all (every line its
     * no), in one call; the Mac's reply is the list from then on. A failure leaves it as it was and says why.
     */
    fun answerReviewAll(approve: Boolean) = busy(com.ferb.app.model.Review.ALL, tap = true) {
        val r = _review.value ?: return@busy
        val ids = com.ferb.app.model.Review.ids(r)
        val off = _unticked.value
        val yes = if (approve) ids.filter { it !in off } else emptyList()
        val no = if (approve) ids.filter { it in off } else ids
        when (val out = unlocker.run { api.answerMemoryReviewAll(yes, no) }) {
            is Outcome.Ok -> {
                showReview(out.value)
                if (out.value.count == 0uL) refresh()
            }
            is Outcome.Failed -> if (out.error !is FerbException.NotSigned) failed(out.error)
        }
    }

    /** The day's note's Review (MEM-485): the review in a sheet (the phone has no Memory page), read now. */
    fun openReview() {
        show(Sheet.Review)
        loadReview()
    }

    // ---- Watch live (PHN-454) ----------------------------------------------------------------------------------------

    /** Watch live: never asked for on the public relay (its rule is said instead); elsewhere a full screen of its own. */
    fun watchLive(taskId: String?) {
        if (taskId == null) return
        val l = api.link.value
        if (l?.path == LinkPath.PUBLIC_RELAY || (l?.phase == LinkPhase.ONLINE && !l.bulkAllowed)) {
            note(Note(R.string.not_on_shared_relay))
            return
        }
        _sheet.value = Sheet.Live(taskId)
        live.start(taskId)
    }

    /** A running task's short view (kb PHN-725): its larger picture comes from the same live preview as Watch live. */
    fun showTask(taskId: String?, worker: String? = null) {
        if (taskId == null) return
        _sheet.value = Sheet.Task(taskId, worker)
        val l = api.link.value
        if (l?.path != LinkPath.PUBLIC_RELAY && !(l?.phase == LinkPhase.ONLINE && !l.bulkAllowed)) live.start(taskId, worker)
    }

    /**
     * A tap on one of the work row's round pictures (APP-1229, the owner: "if clicked on preview show that list here and
     * only take to tasks if clicked on view tasks"): over the chat, never another tab or day. One task running: its short
     * view; more: the list of every running task, each opening its short view.
     */
    // decision: APP-1229
    fun workRowPicture(running: com.ferb.app.model.RunningUi, entry: String) {
        if (running.tasks.size > 1) show(Sheet.Running)
        else showTask(running.tasks.firstOrNull { it.entry == entry }?.taskId ?: running.tasks.firstOrNull()?.taskId)
    }

    /** The work row is on screen with these tasks' pictures (empty: it went): kb PHN-725. */
    fun workRowShown(taskIds: List<String>) { workRowShows.value = taskIds }

    // ---- FERB's alerts (kb APP-1105, APP-1106, PHN-791) ---------------------------------------------------------------

    /** The newest alert the Mac's status lists that wasn't put away here (FERB.app shows the newest the same way). */
    private fun showAlerts(status: PhoneStatus?) {
        val waiting = status?.alerts.orEmpty().filter { it.id !in dismissedAlerts }
        _ui.update {
            it.copy(alert = waiting.lastOrNull(), alertCount = waiting.size, alerts = waiting,
                alertsOpen = it.alertsOpen && waiting.size > 1)
        }
    }

    /** "N alerts" tapped: the stack opens (every waiting alert, each with its ×) or closes (kb APP-1109). */
    fun toggleAlerts() = _ui.update { it.copy(alertsOpen = !it.alertsOpen && it.alertCount > 1) }

    /** His finger went down on the toast or came up (kb APP-1109). */
    fun alertHeld(held: Boolean) { alertHeld.value = held }

    /** The alert's ×: gone here at once, and on every device once the Mac has it (`attention.ack`). */
    fun dismissAlert(id: String) {
        dismissedAlerts.add(id)
        showAlerts(_ui.value.status)
        viewModelScope.launch { api.dismissAlert(id) }
    }

    /** A card on screen with its rows' pictures ([keys]: Thumbnails.key of task and step); empty: it went (kb PHN-726). */
    fun rowPictures(row: String, keys: List<String>) {
        rowPictureKeys.update { m -> if (keys.isEmpty()) m - row else m + (row to keys) }
    }

    /** The Mac's window closed under the preview: unlock (one prompt) and watch again. */
    fun watchAgain() = busy("live") {
        val s = _sheet.value as? Sheet.Live ?: return@busy
        val p = prompts ?: return@busy
        if (live.view.value?.needsUnlock == true) {
            when (val r = api.unlock(p.signer(KeyKind.LOCK))) {
                is Outcome.Ok -> _ui.update { it.copy(needsMacUnlock = false) }
                is Outcome.Failed -> { if (r.error !is FerbException.NotSigned) failed(r.error); return@busy }
            }
        }
        live.start(s.taskId)
    }

    fun closeLive() {
        live.stop()
        if (_sheet.value is Sheet.Live) _sheet.value = null
    }

    // ---- FERB's settings (PHN-404, PHN-112, PHN-133) ----------------------------------------------------------------

    /** "Try again" on the connection sheet (kb PHN-752): the link dials now; it never waits on the main thread. */
    fun retryLink() {
        viewModelScope.launch(io) { api.retryLink() }
        // the connection sheet's Try again says "Trying" until the link answers or a short while passes
        // (phonemore.sheet.connection · Trying again)
        busy("retry-link") {
            kotlinx.coroutines.withTimeoutOrNull(RETRY_SHOWN_MS) { _ui.first { it.link?.phase == LinkPhase.ONLINE } }
        }
    }

    fun openSettings(): Job = busy("settings", tap = true) {
        show(Sheet.Settings)
        _ui.update { it.copy(said = null) }
        when (val r = unlocker.run { api.settings() }) {
            is Outcome.Ok -> _ui.update { it.copy(settings = MacSettings.rows(r.value)) }
            is Outcome.Failed -> when {
                r.error is FerbException.NotSigned -> if (_ui.value.settings == null && _sheet.value == Sheet.Settings) _sheet.value = null
                // the sheet stays and says it in place, with Try again (phonemore.sheet.settings · Couldn't read)
                _sheet.value == Sheet.Settings && _ui.value.settings == null -> _ui.update {
                    it.copy(said = SheetSaid(SheetSaid.SETTINGS, if (r.error is FerbException.Offline) Note(R.string.sheet_settings_unreachable) else errorNote(r.error)))
                }
                else -> failed(r.error) { openSettings() }
            }
        }
    }

    /** One change, one prompt: the fingerprint-only key where the phone has one, else the lock key (PHN-133). */
    fun setSetting(key: String, valueJson: String) = busy("setting:$key", tap = true) {
        val spec = MacSettings.spec(key) ?: run { AppLog.i("setting $key unknown here"); note(Note(R.string.err_app_older)); return@busy }
        val signer = freshSigner(Why.SETTING) ?: return@busy
        when (val r = unlocker.run { api.setSetting(key, valueJson, signer()) }) {
            is Outcome.Ok -> {
                val row = MacSettings.row(spec, r.value)
                _ui.update { u -> u.copy(settings = u.settings?.map { if (it.spec.key == key) row else it }) }
                if (_sheet.value is Sheet.Days) show(Sheet.Settings)
                // a switch says "Saved" under its row (phonemore.sheet.settings · Saved)
                else if (_sheet.value == Sheet.Settings && spec.kind == com.ferb.app.model.SettingKind.SWITCH) {
                    _ui.update { it.copy(said = SheetSaid(SheetSaid.SAVED + key, Note(R.string.sheet_saved))) }
                }
            }
            is Outcome.Failed -> if (r.error !is FerbException.NotSigned) failed(r.error)
        }
    }

    /**
     * The signer for one sensitive call (PHN-112, PHN-133): the fingerprint-only key where the phone has one, else the
     * lock key. A fingerprint key made after the pairing that the Mac doesn't know yet is registered first (its one
     * prompt, kb PHN-656). Null when there is none (said) or the owner cancelled.
     */
    private suspend fun freshSigner(why: Why): (() -> com.ferb.mobile.Signer)? {
        val p = prompts ?: run { note(Note(R.string.err_try_again)); return null }
        if (api.unregisteredKeys()?.strong != null) {
            AppLog.i("$why: registering the fingerprint key first")
            when (val r = api.registerKeys { kind -> p.signer(kind, Why.KEYS) }) {
                is Outcome.Ok -> _ui.update { it.copy(newKeys = false) }
                is Outcome.Failed -> { if (r.error !is FerbException.NotSigned) failed(r.error); return null }
            }
        }
        val kind = unlocker.freshKind() ?: run {
            note(Note(if (_ui.value.keys?.updateFingerprint == true) R.string.needs_fingerprint_update else R.string.needs_pairing_again))
            return null
        }
        return { p.signer(kind, why) }
    }

    /**
     * A saved secret shown back to the owner (kb GATE-634): one prompt (the fingerprint-only key where the phone has
     * one), then the Mac's signed `secrets.show`. The value goes only to [shown], which the card holds while it shows;
     * it is never kept in the app's state. [failed]: the Mac's words when it refused ("" when he cancelled, or when the
     * app's own note says why).
     */
    fun showSecret(place: String, name: String, shown: (String) -> Unit, failed: (String) -> Unit) = busy("secret:$place/$name", tap = true) {
        val signer = freshSigner(Why.SECRET) ?: return@busy
        when (val r = unlocker.run { api.showSecret(place, name, signer()) }) {
            is Outcome.Ok -> shown(r.value)
            is Outcome.Failed -> when (val e = r.error) {
                // the Mac's own words on the card ("nothing is saved under that name for that place")
                is FerbException.Refused, is FerbException.NotFound -> failed(e.detail ?: "")
                is FerbException.NotSigned -> failed("")
                // offline, pair again, …: the app's own note, the card kept as it was
                else -> { failed(""); failed(e) }
            }
        }
    }

    fun setSwitch(key: String, on: Boolean) = setSetting(key, if (on) "true" else "false")

    /** The signer for a call the Mac's table says is plain (PHN-892): never asked; it would give no proof. */
    private object NoProof : com.ferb.mobile.Signer { override fun sign(payload: String): String? = null }

    /** Where each card's Undo stands now, by its undo id, as the Mac last said (e3 §12a, PHN-890). */
    private val _undos = MutableStateFlow<Map<String, com.ferb.mobile.UndoState>>(emptyMap())
    val undos: StateFlow<Map<String, com.ferb.mobile.UndoState>> = _undos.asStateFlow()
    private val undosAsking = mutableSetOf<String>()

    /**
     * Asks the Mac where a card's Undo stands now, each time the card is drawn (e3 §12a: FERB does not watch the disk and
     * no event reaches the phone). One ask per id at a time; a failure leaves the card as it was.
     */
    fun askUndo(id: String) {
        if (id.isEmpty() || !undosAsking.add(id)) return
        viewModelScope.launch {
            try {
                val r = withContext(io) { api.undos(listOf(id)) }
                if (r is Outcome.Ok) r.value.firstOrNull { it.id == id }?.let { u -> _undos.update { it + (id to u) } }
            } finally { undosAsking.remove(id) }
        }
    }

    /**
     * Undo on a result, or Put it back after one ([back]) (e3 §12a, PHN-890): the Mac's call, the fingerprint first when
     * the card's undo is [signed] (PHN-892). The answer is the state now (a stale card is never an error); a real failure shows the Mac's sentence and the
     * card keeps the state it had.
     */
    fun undo(id: String, back: Boolean = false, signed: Boolean = true) = busy("undo:$id", tap = true) {
        // a reminder's or timer's Undo asks for nothing (PHN-891, PHN-892): the library asks the signer nothing for it
        val signer: () -> com.ferb.mobile.Signer = if (signed) freshSigner(Why.SETTING) ?: return@busy else ({ NoProof })
        when (val r = unlocker.run { if (back) api.putBack(id, signer()) else api.undo(id, signer()) }) {
            is Outcome.Ok -> _undos.update { it + (id to r.value) }
            is Outcome.Failed -> if (r.error !is FerbException.NotSigned) failed(r.error)
        }
    }

    /**
     * The memories under the answers (ORCH-831, re.phone.memory): the answers (by row key) whose "Used N memories" is open,
     * the memories forgotten here (their capsule goes), the words he saved in place of FERB's (the capsule says them),
     * and what Forget would delete once the Mac said so (null: the sheet shows the words).
     */
    data class Memories(val open: Set<String> = emptySet(), val forgotten: Set<String> = emptySet(),
                        val words: Map<String, String> = emptyMap(), val forgetting: com.ferb.mobile.MemoryForget? = null)
    private val _memories = MutableStateFlow(Memories())
    val memories: StateFlow<Memories> = _memories.asStateFlow()

    /** "Used N memories" under an answer: its memories open in place, each with its Change, or close again. */
    fun toggleMemories(key: String) = _memories.update { it.copy(open = if (key in it.open) it.open - key else it.open + key) }

    /** Change on a memory's capsule: its sheet with his words. */
    fun showMemory(m: com.ferb.app.model.UsedShown) {
        _memories.update { it.copy(forgetting = null) }
        show(Sheet.Memory(m))
    }

    /** Save on the memory's sheet: his words in place of the memory (`memory.edit`, sensitive: the fingerprint first). */
    fun saveMemory(id: String, words: String) = busy("memory-save", tap = true) {
        val text = words.trim()
        if (text.isEmpty()) return@busy
        val signer = freshSigner(Why.YES) ?: return@busy
        when (val r = unlocker.run { api.editMemory(id, text, signer()) }) {
            is Outcome.Ok -> {
                _memories.update { it.copy(words = it.words + (id to text)) }
                if (_sheet.value is Sheet.Memory) show(null)
            }
            is Outcome.Failed -> if (r.error !is FerbException.NotSigned) failed(r.error)
        }
    }

    /**
     * Forget this, then Forget: the first press asks the Mac what would go (nothing is deleted), the second deletes it
     * for good (`memory.forget`, sensitive: each signed, MEM-2).
     */
    fun forgetMemory(id: String) = busy("memory-forget", tap = true) {
        val confirm = _memories.value.forgetting != null
        val signer = freshSigner(Why.YES) ?: return@busy
        when (val r = unlocker.run { api.forgetMemory(id, confirm, signer()) }) {
            is Outcome.Ok -> if (confirm) {
                _memories.update { it.copy(forgotten = it.forgotten + id, forgetting = null) }
                if (_sheet.value is Sheet.Memory) show(null)
            } else {
                _memories.update { it.copy(forgetting = r.value) }
            }
            is Outcome.Failed -> if (r.error !is FerbException.NotSigned) failed(r.error)
        }
    }

    /** Keep it, on the forget page: back to the memory's words. */
    fun keepMemory() = _memories.update { it.copy(forgetting = null) }

    /** The request "How it went" shows (e3 §9b), read when it opens; null while it loads or when it failed. */
    private val _trail = MutableStateFlow<com.ferb.mobile.RequestPage?>(null)
    val trail: StateFlow<com.ferb.mobile.RequestPage?> = _trail.asStateFlow()

    /** Opens "How it went" for [taskId] and reads its trail (one call, after the unlock when the Mac asks for it). */
    fun showTrail(taskId: String) {
        _trail.value = null
        _ui.update { if (it.said?.at == SheetSaid.TRAIL) it.copy(said = null) else it }
        show(Sheet.Trail(taskId))
        busy("trail") {
            val r = unlocker.run { api.request(taskId, true) }
            if (_sheet.value != Sheet.Trail(taskId)) return@busy
            when (r) {
                is Outcome.Ok -> _trail.value = r.value
                is Outcome.Failed -> if (r.error !is FerbException.NotSigned)
                    _ui.update { it.copy(said = SheetSaid(SheetSaid.TRAIL, errorNote(r.error))) }
            }
        }
    }

    fun setDays(key: String, text: String) {
        val days = text.trim().toIntOrNull()
        // a wrong number is said in red under the field (phonemore.sheet.settings · Days: not a number)
        if (days == null || days < 1) { _ui.update { it.copy(said = SheetSaid(SheetSaid.DAYS, Note(R.string.set_days_invalid))) }; return }
        _ui.update { if (it.said?.at == SheetSaid.DAYS) it.copy(said = null) else it }
        setSetting(key, days.toString())
    }

    // ---- navigation and sheets ------------------------------------------------------------------------------------

    /** The Chat tab tapped while on Chat: the chat goes to its end (kb PHN-662). Heard only by a chat on screen. */
    private val _chatToEnd = kotlinx.coroutines.flow.MutableSharedFlow<Unit>(extraBufferCapacity = 1)
    val chatToEnd: kotlinx.coroutines.flow.SharedFlow<Unit> = _chatToEnd

    fun choose(t: PhoneTab) {
        if (t == PhoneTab.CHAT) {
            // choosing the Chat tab is a natural moment for the chat's day to move (kb PHN-697); on the chat already:
            // from the earlier days back to today, in today to its end (kb PHN-662, PHN-698)
            turnTheDay()
            if (tab.value == PhoneTab.CHAT) { if (earlier.value) saved["earlier"] = false else _chatToEnd.tryEmit(Unit) }
        }
        saved["tab"] = t
        when (t) {
            PhoneTab.TASKS -> loadTasks()
            PhoneTab.FILES -> filesOpened()
            PhoneTab.CHAT -> markRead()
            else -> Unit
        }
    }

    /** "Earlier messages" (the home page's, or the top of today's chat): the earlier days (kb PHN-696). */
    fun openChat(focus: Boolean = false) {
        saved["tab"] = PhoneTab.CHAT; saved["earlier"] = true; markRead()
        if (focus) _focusAsk.value = true
    }

    private val _focusAsk = MutableStateFlow(false)
    /** The message box takes the cursor once (a tap on FERB's question's notification: he answers it there, kb PHN-739). */
    val focusAsk: StateFlow<Boolean> = _focusAsk.asStateFlow()
    fun focusTaken() { _focusAsk.value = false }

    // ---- reply to a message (kb APP-1146) ---------------------------------------------------------------------------

    private val _replyQuote = MutableStateFlow(readReplyQuote())
    private val _quoteTemporary = MutableStateFlow(saved.get<ArrayList<String>>("reply_quote")?.getOrNull(4) == "temporary")

    /**
     * The message he replies to, above the message box (the owner, 2026-11-27: "quote any ferb's reply message, either
     * slide or an on hover icon maybe"; "yeah my messages too"): it goes with his next message as `reply_to`, and the
     * box's ✕ (or Esc) drops it; the draft stays either way. Kept as the draft is, across a rebuilt screen. It shows only
     * in the chat it was taken in ([quoteTemporary]): one of the normal chat waits while the temporary chat is on.
     */
    val replyQuote: StateFlow<com.ferb.mobile.ReplyQuote?> = _replyQuote.asStateFlow()

    /** Whether [replyQuote] was taken in the temporary chat (it shows there only) or in the normal chat. */
    val quoteTemporary: StateFlow<Boolean> = _quoteTemporary.asStateFlow()

    private fun readReplyQuote(): com.ferb.mobile.ReplyQuote? {
        val kept = saved.get<ArrayList<String>>("reply_quote") ?: return null
        if (kept.size < 4 || kept[0].isEmpty()) return null
        return com.ferb.mobile.ReplyQuote(kept[0], kept[1], kept[2] == "owner", kept[3])
    }

    private fun setReplyQuote(q: com.ferb.mobile.ReplyQuote?, temporary: Boolean = false) {
        _replyQuote.value = q
        _quoteTemporary.value = q != null && temporary
        saved["reply_quote"] = q?.let {
            arrayListOf(it.entryId, it.kind, if (it.byOwner) "owner" else "ferb", it.excerpt, if (temporary) "temporary" else "chat")
        }
    }

    /** The quote the message box shows in the chat on now: only in the chat it was taken in. */
    private fun shownQuote(): com.ferb.mobile.ReplyQuote? =
        _replyQuote.value?.takeIf { _quoteTemporary.value == (_ui.value.temporary != null) }

    /** He swiped a message (or chose Reply on it): its quote goes above the message box, which takes the cursor. */
    fun reply(to: com.ferb.mobile.ReplyQuote) {
        if (to.entryId.isEmpty()) return
        setReplyQuote(to, temporary = _ui.value.temporary != null)
        _focusAsk.value = true
    }

    /** The quote's ✕ or Esc: the quote goes, the draft stays. False when none shows (Esc then does what it did). */
    fun dropReplyQuote(): Boolean {
        if (shownQuote() == null) return false
        setReplyQuote(null)
        return true
    }

    /** Where a tap on a quote goes: [item] (the library's `quotedItem`; empty: look for the bubble only) and its entry. */
    data class Quoted(val item: String, val entryId: String, val n: Int)

    private val _quoted = MutableStateFlow<Quoted?>(null)

    /** A quote was tapped: the chat brings this message into view, then calls [quotedReached]. */
    val quoted: StateFlow<Quoted?> = _quoted.asStateFlow()
    private var quotedTaps = 0
    private val _quoteLit = MutableStateFlow<String?>(null)

    /** The entry of the quoted message that lights up briefly once it is in view (FERB.app's `quoteHighlight`). */
    val quoteLit: StateFlow<String?> = _quoteLit.asStateFlow()

    /**
     * He tapped a quote (above his sent message, or the one in the box): the quoted message comes into view and lights
     * up briefly, in today's chat or the earlier days, wherever its day is. Nothing moves when the pages this phone
     * holds don't have it (an older message no page fetched yet, or one gone): FERB.app does the same.
     */
    fun showQuoted(q: com.ferb.mobile.ReplyQuote) {
        val temporary = _ui.value.temporary != null
        val view = lastView
        viewModelScope.launch {
            // the temporary chat's quotes are looked for among its own rows only
            val item = if (temporary) "" else view?.let { v -> withContext(io) { runCatching { com.ferb.mobile.quotedItem(v.items, q.entryId) }.getOrNull() } }
                ?: return@launch
            if (!temporary) {
                val today = _ui.value.chatDay.takeIf { it > 0 } ?: ChatModel.chatDay(System.currentTimeMillis(), zone)
                val day = _ui.value.days[item]
                saved["earlier"] = day != null && day < today
            }
            saved["tab"] = PhoneTab.CHAT
            _sheet.value = null
            val t = Quoted(item, q.entryId, ++quotedTaps)
            _quoted.value = t
            // a chat that never finds it lets it go (its page still loading, the rows changed under it)
            kotlinx.coroutines.delay(QUOTED_WAIT_MS)
            if (_quoted.value == t) _quoted.value = null
        }
    }

    /** The chat brought the quoted message into view: it lights up for a moment. */
    fun quotedReached(t: Quoted) {
        if (_quoted.value == t) _quoted.value = null
        _quoteLit.value = t.entryId
        viewModelScope.launch {
            kotlinx.coroutines.delay(QUOTE_LIT_MS)
            if (_quoteLit.value == t.entryId) _quoteLit.value = null
        }
    }

    /** Back to today from the earlier days (kb PHN-698): its chat, or its home page while nothing was said on it. */
    fun backToToday() {
        saved["tab"] = PhoneTab.CHAT
        saved["earlier"] = false
        turnTheDay()
    }

    fun show(s: Sheet?) {
        val watching = { x: Sheet? -> x is Sheet.Live || x is Sheet.Task }
        if (watching(_sheet.value) && !watching(s)) live.stop()
        if (_sheet.value is Sheet.Camera && s !is Sheet.Camera) camera.stop()
        if (s != _sheet.value) _ui.update { if (it.said != null) it.copy(said = null) else it }
        _sheet.value = s
        if (s == null && pendingLocation != null) showPending()
    }

    /** [note] said in [sheet] at [at] while that sheet is open; else in the toast, as before (APP-1192). */
    private fun sayInSheet(sheet: Sheet, at: String, note: Note) {
        if (_sheet.value == sheet) _ui.update { it.copy(said = SheetSaid(at, note)) } else note(note)
    }

    fun note(n: Note?) = _ui.update { it.copy(note = n) }

    /**
     * A note's button (APP-1165): the toast goes and its fix runs. Android's own pages ([NoteAction.AppSettings],
     * [NoteAction.Notifications]) are opened by the screen.
     */
    fun noteAction(a: NoteAction) {
        note(null)
        when (a) {
            is NoteAction.TryAgain -> a.run()
            NoteAction.Reconnect -> retryLink()
            NoteAction.Unlock -> unlockMac()
            NoteAction.PairAgain -> show(Sheet.Forget)
            NoteAction.ScanCode -> scanForFingerprint()
            NoteAction.OwnRelay -> show(Sheet.OwnRelay)
            NoteAction.LiftStop -> liftStop()
            NoteAction.AppSettings, is NoteAction.Notifications -> Unit
        }
    }

    private fun readSettings() = PhoneSettings(prefs.stayConnected, prefs.blockScreenshots, prefs.hideChecksOnLockScreen, prefs.pairedSince, prefs.shareCity,
        prefs.lockOnOpen)

    /** The profile's switches changed outside the view model (the service, the screenshot switch): read them again. */
    fun refreshProfile() { _settings.value = readSettings() }

    /** What keeps FERB's questions from reaching this phone (NotifyHealth, set by the activity; none in tests). */
    var notifyBlocker: () -> NotifyBlocker? = { null }

    /** The app is on screen (read again by the profile sheet when he comes back from Android's settings). */
    val front: StateFlow<Boolean> get() = session.front

    /**
     * Once per kind, after he sends something from the phone: if FERB's questions couldn't reach him once he leaves,
     * he is told now, while he is still here, with the tap that fixes it (kb PHN-765).
     */
    private fun cantNotifyOnce() {
        val b = notifyBlocker() ?: return
        if (b.name in prefs.toldBlockers || _sheet.value != null) return
        prefs.toldBlockers = prefs.toldBlockers + b.name
        show(Sheet.CantNotify(b))
    }

    fun hideChecks(on: Boolean) { prefs.hideChecksOnLockScreen = on; refreshProfile() }

    /** Forget this Mac (PHN-408): the fetched chat, the Mac, the keys and the files here go; the pairing screen comes. */
    fun forget() = busy("forget", tap = true) {
        when (forgetMac()) {
            null -> if (_sheet.value == Sheet.Forget) show(null)
            // the Mac couldn't be told: said in the sheet, its pill "Forgotten on this phone", before it closes
            // (phonemore.sheet.forget · Mac out of reach)
            false -> if (_sheet.value == Sheet.Forget) {
                _ui.update { it.copy(said = SheetSaid(SheetSaid.FORGOT, Note(R.string.forget_mac_kept))) }
                delay(FORGET_SAID_MS)
                if (_sheet.value == Sheet.Forget) show(null)
            } else note(Note(R.string.forget_mac_kept))
            true -> if (_sheet.value == Sheet.Forget) show(null)
        }
    }

    /**
     * Forget this Mac's work, shared with Sign out (kb PHN-827): the Mac is asked to remove this phone (bounded), then
     * the fetched chat, the Mac, the keys and the files here go. True: the Mac was told; false: it couldn't be; null:
     * the phone couldn't forget (said).
     */
    private suspend fun forgetMac(): Boolean? {
        live.stop()
        return when (val r = api.forget()) {
            is Outcome.Ok -> {
                prefs.forgetPairing(); saved["tab"] = PhoneTab.CHAT; saved["earlier"] = false; setReplyQuote(null)
                withContext(Dispatchers.IO) { transfers.clear(); outgoing.clear() }
                statement = null
                _ui.update { it.copy(mac = null, macTasks = null, files = FilesUi(), settings = null, status = null,
                    macForgotPhone = false, removedNote = null, macNeed = null, needsMacUnlock = false) }
                // PHN-646: the Mac removed this phone too, or it couldn't be told (then it still lists it until removed there)
                AppLog.i("forgot the Mac; the Mac was ${if (r.value) "told" else "not reachable"}")
                r.value
            }
            is Outcome.Failed -> { failed(r.error); null }
        }
    }

    /** The home screen's words for this moment (the lab's corpus). */
    fun homeWords(sky: SkyMoment): HomeWords? {
        val c = corpus ?: return null
        val u = _ui.value
        val link = when (u.link?.path) {
            LinkPath.DIRECT -> "direct"; LinkPath.OWN_RELAY -> "own"; LinkPath.PUBLIC_RELAY -> "shared"; else -> "offline"
        }
        val m = Moment(sky, u.work.waiting.size, u.away.count { it.kind == MarkKind.DONE },
            u.away.count { it.kind == MarkKind.FAILED }, u.work.running.size, link,
            firstRun = u.link?.paired != true, justPaired = prefs.justPaired, lastOpen = previousOpen, lastZone = previousZone)
        return c.texts(m)
    }

    /**
     * The sky's place (PHN-420): the last coarse fix, rounded to 2 decimals, while the owner shares the city; else the
     * time zone's principal place.
     */
    fun skyPlace(): SkyPlace = coarse.value?.let { SkyPlace(it.latitude, it.longitude, ZoneId.systemDefault()) } ?: SkyPlace.fromZone(ZoneId.systemDefault())

    /** The coarse fix as it changes (the sky follows it). */
    val skyFix: StateFlow<Coarse?> get() = coarse

    // ---- the exact location for a task (GATE-613, SENSE-420; kb PHN-537) -----------------------------------------------

    /**
     * The owner said yes on the sheet: Android's permission was asked by the screen first ([granted]); then one fix
     * (satellites where allowed, else the network, at most [EXACT_WAIT_MS]) goes to the Mac, or the reason none does.
     */
    fun shareLocation(requestId: String, granted: Boolean) = busy("location") {
        val l = locator
        val fix = if (granted && l != null && l.coarse()) l.exact(EXACT_WAIT_MS) else null
        val why = when {
            fix != null -> null
            !granted || l == null || !l.coarse() -> say(R.string.loc_why_denied)
            else -> say(R.string.loc_why_none)
        }
        answerLocation(requestId, fix, why)
    }

    /** The owner said no: the Mac is told at once, plainly. */
    fun declineLocation(requestId: String) = busy("location") {
        answerLocation(requestId, null, say(R.string.loc_why_no), declined = true)
    }

    private suspend fun answerLocation(requestId: String, fix: com.ferb.mobile.LocationFix?, why: String?, declined: Boolean = false) {
        val open = (_sheet.value as? Sheet.Location)?.requestId == requestId
        if (open && declined) _sheet.value = null
        locationAnswered()
        when (val r = api.answerLocation(requestId, fix, why)) {
            is Outcome.Ok -> when {
                // said in the sheet: "Sent to your Mac" with its tick, then it folds; a fix not found in time, in red
                // with Close (phonemore.sheet.location · Sent, Not shared)
                open && !declined && (_sheet.value as? Sheet.Location)?.requestId == requestId -> if (fix != null) {
                    _ui.update { it.copy(said = SheetSaid(SheetSaid.LOCATION_SENT, Note(R.string.exact_sent))) }
                    delay(STOPPED_SHOWN_MS)
                    if ((_sheet.value as? Sheet.Location)?.requestId == requestId) show(null)
                } else {
                    _ui.update { it.copy(said = SheetSaid(SheetSaid.LOCATION_NONE, Note(R.string.sheet_exact_not_shared))) }
                }
                else -> note(Note(if (fix != null) R.string.exact_sent else R.string.exact_not_sent))
            }
            is Outcome.Failed -> { if (open && (_sheet.value as? Sheet.Location)?.requestId == requestId) show(null); failed(r.error) }
        }
    }

    /** The owner's switch for sharing the city changed (the screen asked Android first): read the profile again. */
    fun cityChanged(granted: Boolean) {
        // said in red under the city's switch while This phone is open (phonemore.sheet.phone · City refused)
        if (!granted) sayInSheet(Sheet.Profile, SheetSaid.CITY, Note(R.string.city_denied))
        refreshProfile()
    }

    // ---- helpers ---------------------------------------------------------------------------------------------------

    /**
     * A failure said in the toast, with its fix (APP-1165): its words' own, else [again], the same call once more, where
     * trying again can help (the library's own failure); never after the Mac's refusal or for a newer FERB.
     */
    private fun failed(e: FerbException, again: (() -> Unit)? = null) = note(errorNote(e).let { n ->
        if (n.action == null && again != null && n.res == R.string.err_failed) n.copy(action = NoteAction.TryAgain(again)) else n
    })

    /**
     * One job of [what] at a time. A tap ([tap]) that comes while it still runs is never a silent no-op: it says FERB
     * is still on it (kb PHN-656); the control shows its working state from `ui.busy` meanwhile.
     */
    private fun busy(what: String, tap: Boolean = false, block: suspend () -> Unit): Job = viewModelScope.launch {
        if (what in _ui.value.busy) {
            if (tap) note(Note(R.string.still_working))
            AppLog.i("tap while $what is still working")
            return@launch
        }
        _ui.update { it.copy(busy = it.busy + what) }
        try { block() } finally { _ui.update { it.copy(busy = it.busy - what) } }
    }

    override fun onCleared() {
        dictation?.cancel()
        live.stop()
        camera.stop()
        super.onCleared()
    }

    companion object {
        /** How long a tapped quote's message stays lit (FERB.app's `showQuoted`: 1.4 s, kb APP-1146). */
        const val QUOTE_LIT_MS = 1_400L

        /** How long a stopped task's "Stopped" stays in its sheet before the sheet folds. */
        const val STOPPED_SHOWN_MS = 1_200L

        /** How long the connection sheet's Try again says "Trying" at most (the link's own redial goes on after). */
        const val RETRY_SHOWN_MS = 8_000L

        /** How long Forget this Mac's "couldn't reach your Mac" stays in its sheet before the sheet closes. */
        const val FORGET_SAID_MS = 4_000L

        /** How long the chat may take to find a tapped quote's message (a page switch, rows still coming) before it lets go. */
        const val QUOTED_WAIT_MS = 3_000L

        /**
         * How long the link may be not online, with the app open and unlocked, before the app says it can't reach the
         * Mac: 10 s, the owner's (kb PHN-757); the connect itself takes about a second after the link fix.
         */
        const val LINK_LOST_AFTER_MS = 10_000L
        /**
         * The opening prompt's statement is handed to the Mac at most this long after it was signed (PHN-649): the
         * Mac's own bound is `statement_age_s`, 120 s; the phone stops a little sooner so a send in flight still fits.
         */
        const val STATEMENT_AGE_MS = 115_000L

        /** A statement refused because the connection hasn't proved the device key yet is sent again after this. */
        const val STATEMENT_RETRY_MS = 1_000L
        const val STATEMENT_TRIES = 6

        /** No answer from the Mac's unlock in this long: the line says the Mac is slow (the app is open already). */
        const val MAC_SLOW_MS = 6_000L

        /**
         * A `locked` refusal is read again [RECHECKS] times, this long apart, before anything is asked: right after a
         * reconnect the phone proves itself on the new connection and the Mac's window is open again.
         */
        const val RECHECK_MS = 1_500L
        const val RECHECKS = 2

        /** What was in the message box, then the spoken words (one space between). */
        fun joinSpoken(before: String, said: String): String = when {
            said.isBlank() -> before
            before.isBlank() -> said
            else -> before.trimEnd() + " " + said
        }
        const val TASKS_PAGE = 30

        /** Above this many entries the chat's rows are made off the main thread (kb PHN-714). */
        const val OFF_MAIN_ENTRIES = 100

        /** How many recent files the Files tab asks for. */
        const val RECENT_FILES = 20
        /** The most paths one ask about a message's files takes (the Mac's `phone.things` takes 24). */
        const val GIVEN_MOST = 24
        /** His messages' small pictures kept in memory at once (about 0.5 MB each). */
        const val GIVEN_PICTURES_KEPT = 40
        /** A site whose icon couldn't be had is asked again after this (contract e3 §1). */
        const val SITE_ICON_RETRY_MS = 10 * 60_000L

        /** The exact fix's bound: the Mac waits 60 s for the answer; the owner's yes and the fix share that. */
        const val EXACT_WAIT_MS = 20_000L

        /** The lab's three places (PhoneFilesPage), as the Mac's paths. */
        val PLACES = listOf("~/Desktop", "~/Documents", "~/Downloads")

        /** The Mac's refusals of this phone's account at pairing (the link's codes, kb PHN-828). */
        val ACCOUNT_REFUSALS = setOf("account_mismatch", "mac_signed_out", "account_unconfirmed")

        /** The Mac said no to this phone after the codes (ferb-link bridge.rs: "Pairing was not approved on the Mac."). */
        const val PAIR_DENIED = "pair_denied"

        /** The Mac no longer knows this phone: pair again. */
        val REMOVED_CODES = setOf("device_revoked", "not_paired", "unknown_phone")

        /** Why an Update fingerprint didn't take, in the link's words (what stopped it, then what would allow it). */
        fun fingerprintFailed(p: com.ferb.mobile.LinkProblem): Note = when (p.code) {
            // a Mac whose FERB doesn't know updates yet (kb PHN-656: said, never silent)
            "mac_link_older" -> Note(R.string.err_mac_older)
            else -> Note(R.string.err_mac_said, listOfNotNull(p.detail, p.allow).filter { it.isNotBlank() }.joinToString(" "))
        }

        fun errorNote(e: FerbException): Note = when {
            e.linkCode == Unlocker.PAIR_AGAIN -> Note(R.string.needs_pairing_again)
            e.linkCode == Unlocker.UPDATE_FINGERPRINT -> Note(R.string.needs_fingerprint_update)
            // a feature the paired Mac's FERB doesn't have yet: said, never a silent failure (kb PHN-656)
            e.linkCode == "mac_link_older" || e.linkCode == "method_not_allowed" -> Note(R.string.err_mac_older)
            e.linkCode == "app_older" -> Note(R.string.err_app_older)
            e is FerbException.Offline -> Note(R.string.err_offline)
            e is FerbException.NeedsBetterPath -> Note(R.string.err_needs_better_path)
            e is FerbException.NeedsUnlock -> Note(R.string.err_needs_unlock)
            e is FerbException.Refused || e is FerbException.NotFound -> Note(R.string.err_mac_said, e.detail)
            // the phone library's own failures: plain words; the log keeps the failure's kind and code, never its text (as the iPhone)
            else -> { AppLog.i("failed: ${e.javaClass.simpleName} ${e.linkCode.orEmpty()}"); Note(R.string.err_failed) }
        }


        fun pairNote(code: String?, detail: String?): Note = when (code) {
            "pair_window_closed" -> Note(R.string.pair_expired)
            "pair_secret_wrong", "bad_request", "refused" -> Note(R.string.pair_wrong_code)
            "device_limit" -> Note(R.string.pair_limit)
            "pair_denied" -> Note(R.string.pair_denied)
            "pair_busy" -> Note(R.string.pair_busy)
            "already_paired" -> Note(R.string.pair_already)
            "mac_unreachable", "offline" -> Note(R.string.pair_unreachable)
            // kb PHN-828: the Mac's daemon refused this phone's account; its own words name both accounts
            "account_mismatch", "mac_signed_out", "account_unconfirmed" ->
                if (detail.isNullOrBlank()) failedWords(code) else Note(R.string.err_mac_said, detail)
            else -> failedWords(code)
        }

        /** A failure with no words of the owner's: plain words; its code only in the log (ORCH-789). */
        private fun failedWords(code: String?): Note {
            AppLog.i("failed: ${code.orEmpty()}")
            return Note(R.string.err_failed)
        }
    }
}
