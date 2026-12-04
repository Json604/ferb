package com.ferb.app.terminal

import android.os.Handler
import android.os.Looper
import com.ferb.app.FerbViewModel
import com.ferb.app.Note
import com.ferb.app.R
import com.ferb.core.Outcome
import com.ferb.core.linkCode
import com.ferb.mobile.FerbException
import com.ferb.mobile.FileEntry
import com.ferb.mobile.Folder
import com.ferb.mobile.Signer
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

/** Terminal's two pages: the Mac's sessions, or one session's terminal. */
sealed interface TerminalPage {
    data object List : TerminalPage
    data class Session(val id: String) : TerminalPage
}

/** New terminal's folder on the Mac: the folder shown, its subfolders (directories only), and how it reads. */
data class FolderPick(
    /** The folder's real path on the Mac; null before the first listing (the Mac's home). */
    val path: String? = null,
    /** The path as shown: the Mac's home is ~. */
    val shown: String = "~",
    val parent: String? = null,
    val folders: List<FileEntry> = emptyList(),
    /** The folder is one of the Mac's key places (its listing asked for the fingerprint). */
    val locked: Boolean = false,
    /** "More folders": the listing's next page. */
    val next: String? = null,
    val loading: Boolean = true,
    val problem: Note? = null,
    /** The folder whose reading failed ([problem]): Try again reads it again (the redesign's phonemore.terminal.new). */
    val retry: Pair<String?, Boolean>? = null,
)

/** The New terminal sheet: where it starts, the command typed into it (blank: a plain shell), and Start's state. */
data class NewTerminal(
    val folder: FolderPick = FolderPick(),
    val command: String = "",
    val starting: Boolean = false,
    /** Why the last Start didn't open a terminal: one red line above Start terminal (the redesign's "Couldn’t start"). */
    val problem: Note? = null,
)

/** What Terminal shows. Null while it isn't open. */
data class TerminalView(
    val page: TerminalPage = TerminalPage.List,
    /** The list as the Mac last sent it; null until the unlock opened Terminal. */
    val list: TerminalList? = null,
    /** The unwrapped terminals the owner put away from the banner (by tty). */
    val dismissed: Set<String> = emptySet(),
    /** The open session's facts (its title, size, fit), as the Mac last said them. */
    val session: TerminalSession? = null,
    /** The open session's stream gave `attached`: its screen is drawn. */
    val attached: Boolean = false,
    /** A stream dropped: it is attached again once the Mac can be reached. */
    val reconnecting: Boolean = false,
    /** The Mac asked for the unlock again (`fresh_unlock_required`): nothing goes until the prompt passes. */
    val needsUnlock: Boolean = false,
    /** The phone's prompt and pty.open are under way. */
    val unlocking: Boolean = false,
    val newTerminal: NewTerminal? = null,
    /** The sticky Ctrl key: the next letter typed goes as its control character. */
    val ctrl: Boolean = false,
    /** The draft box under the terminal is open (several lines written, then sent at once). */
    val draft: Boolean = false,
    /** The session's menu (to the bottom, close the terminal). */
    val menu: Boolean = false,
    /** A change of fit is under way. */
    val fitting: Boolean = false,
    /** Close's question is up: what runs in the terminal stops, so it asks first (as the iPhone does, PHN-416). */
    val confirmClose: Boolean = false,
    /** The session Close asks about when it came from a list row's ⋯ (null: the one shown). */
    val closeId: String? = null,
    /** Closing the session is under way. */
    val closing: Boolean = false,
    /** A short line over Terminal; it goes by itself. */
    val note: Note? = null,
    /**
     * Keys may not have reached the Mac (the link dropped with them on their way): said above the keys with an amber
     * dot until the next key is sent (the redesign's phonemore.terminal.session "Typing may be lost").
     */
    val inputLost: Boolean = false,
) {
    /** The unwrapped terminals to tell about: shown only when there is at least one (kb HAND-730). */
    val banner: List<UnwrappedTerminal> get() = list?.unwrapped.orEmpty().filter { it.tty !in dismissed }
}

/**
 * Terminal on the phone (kb HAND-730, PHN-857; T-1367): opening it asks the phone's own unlock and opens it on the Mac
 * with the fingerprint-only key, as a saved secret is shown (GATE-634); the list of sessions follows the Mac live;
 * one session's terminal is attached once its screen knows its size, and everything typed goes through the library's
 * queue. When the Mac asks for the unlock again (`fresh_unlock_required`: the phone locked, Terminal idled five
 * minutes, twelve hours passed) the prompt comes again, once, when the window can show it, and the page carries on
 * where it was. A Mac too old for terminals (`mac_link_older`) hides Terminal until the Mac is seen again. In the
 * background nothing is streamed (the Mac's grant then idles out as its rule says); back in front it attaches again.
 * Nothing of a session is kept: the bytes go from the stream to the screen.
 */
class TerminalModel(
    private val scope: CoroutineScope,
    private val api: TerminalApi,
    /** The paired Mac is online. */
    private val online: StateFlow<Boolean>,
    /** The app is in front. */
    private val front: StateFlow<Boolean>,
    /** The window can show the system's prompt now (resumed and focused, PHN-615). */
    private val ready: StateFlow<Boolean>,
    /** A signer for one sensitive call (the fingerprint-only key where the phone has one); null: none (said). */
    private val signer: suspend () -> (() -> Signer)?,
    /** A folder of the Mac (a key place asks for its own fingerprint), a page at a time. */
    private val folders: suspend (path: String?, locked: Boolean, after: String?) -> Outcome<Folder>,
    /** Terminal closed by itself (a cancelled prompt, an older Mac): its page goes. */
    private val closed: () -> Unit,
    /** A line said after Terminal's page is gone. */
    private val say: (Note) -> Unit,
    /** Runs on the main thread, in order (the link's threads hand every frame here). */
    private val post: (() -> Unit) -> Unit = { f -> MainPost.post(f) },
    /** A short wait (a reconnect's backoff); tests pass one that returns at once. */
    private val wait: suspend (Long) -> Unit = { delay(it) },
) {
    private val _view = MutableStateFlow<TerminalView?>(null)
    val view: StateFlow<TerminalView?> = _view.asStateFlow()

    private val hidden = MutableStateFlow(false)

    /** The Mac tab offers Terminal: the library has terminals and the Mac didn't say it is too old for them. */
    val available: StateFlow<Boolean> = hidden.map { api.available && !it }.stateIn(scope, SharingStarted.Eagerly, api.available)

    /** The Mac's grant is held (pty.open passed and nothing ended it since). */
    private var granted = false
    private var unlocking = false
    private val due = MutableStateFlow(false)

    private var watchGen = 0
    private var watchStream: TerminalStream? = null
    private var attachGen = 0
    private var attachStream: TerminalStream? = null
    private var browseGen = 0
    private var retry: Job? = null

    /** The reconnect under way: a retry from before (a closed page, a newer retry) never acts. */
    private var retryGen = 0
    private var backoff = FIRST_BACKOFF_MS

    /** The screen the open session draws into, and its size in cells. */
    private var surface: TerminalSurface? = null
    private var size: Pair<Int, Int>? = null

    /**
     * The open session was drawn on this page before (HAND-731): a Mac tab's session lives through FERB's restarts and
     * comes back with the same id within about 5 s, so a `not_found` when attaching it again is waited out
     * ([REJOIN_TRIES] tries on the reconnect's backoff, about 15 s) before the page goes back to the list.
     */
    private var shown = false
    private var rejoinTries = 0

    /** The Mac's home (the first listing of New terminal), and where the last new terminal started. */
    private var home: String? = null
    private var lastFolder: FolderPick? = null

    init {
        scope.launch {
            // in the background nothing streams; back in front it goes on where it was
            front.collect { f -> if (f) resume() else detach() }
        }
        scope.launch {
            // the Mac seen again after it was out of reach: it may have been updated, so Terminal is offered again
            var was = online.value
            online.collect { o ->
                if (o && !was) hidden.value = false
                was = o
            }
        }
        scope.launch {
            // the Mac asked for the unlock again: one prompt, when the window can show it (PHN-615)
            combine(front, ready, due) { f, r, d -> f && r && d }.distinctUntilChanged().collect { go ->
                if (go) {
                    due.value = false
                    unlock(again = true)
                }
            }
        }
    }

    // ---- opening and closing ----------------------------------------------------------------------------------------

    /** The Mac tab's Terminal: the page at once, then the prompt and pty.open. */
    fun open() {
        if (_view.value != null) return
        _view.value = TerminalView()
        unlock(again = false)
    }

    /** "Unlock" after a prompt the owner cancelled while the Mac wanted it again. */
    fun unlockAgain() = unlock(again = true)

    /** Back: the sheet, the menu, the session (it goes on on the Mac), then Terminal itself. */
    fun back() {
        val v = _view.value ?: return
        when {
            v.newTerminal != null -> cancelNew()
            v.confirmClose -> cancelClose()
            v.menu -> _view.update { it?.copy(menu = false) }
            v.page is TerminalPage.Session -> toList()
            else -> close()
        }
    }

    /** Terminal closed on this phone: the streams end and the Mac's grant with them (pty.leave). */
    fun close() {
        if (_view.value == null) return
        shutdown()
        _view.value = null
        val leave = granted
        granted = false
        if (leave) scope.launch { api.leaveTerminal() }
        closed()
    }

    /** The app locked (PHN-15): Terminal closes; the Mac ends the grant with the lock too. */
    fun locked() = close()

    private fun unlock(again: Boolean) {
        if (unlocking || _view.value == null) return
        unlocking = true
        _view.update { it?.copy(unlocking = true) }
        scope.launch {
            try {
                val make = signer()
                val r = if (make == null) null else api.openTerminal(make())
                when {
                    // closed while the prompt showed: the grant it gave goes at once
                    r is Outcome.Ok && _view.value == null -> api.leaveTerminal()
                    r is Outcome.Ok -> {
                        granted = true
                        backoff = FIRST_BACKOFF_MS
                        _view.update { v -> v?.copy(list = r.value, needsUnlock = false, dismissed = kept(v.dismissed, r.value)) }
                        resume()
                    }
                    else -> openFailed((r as? Outcome.Failed)?.error, again)
                }
            } finally {
                unlocking = false
                _view.update { it?.copy(unlocking = false) }
            }
        }
    }

    private fun openFailed(e: FerbException?, again: Boolean) {
        if (_view.value == null) return
        when {
            e?.linkCode == TerminalApi.MAC_OLDER -> older()
            // no key could sign (said already), or the owner cancelled: nothing opened; a reopen keeps its Unlock
            e == null || e is FerbException.NotSigned -> if (!again) close()
            !again -> { close(); say(FerbViewModel.errorNote(e)) }
            else -> note(FerbViewModel.errorNote(e))
        }
    }

    /** The Mac's FERB is too old for terminals (PHN-313): Terminal goes until the Mac is seen again. */
    private fun older() {
        hidden.value = true
        granted = false
        close()
        say(Note(R.string.err_mac_older))
    }

    private fun needUnlock() {
        granted = false
        stopWatch()
        stopAttach()
        retryGen++
        retry?.cancel()
        _view.update { it?.copy(needsUnlock = true, reconnecting = false, attached = false, menu = false) }
        due.value = true
    }

    private fun shutdown() {
        stopWatch()
        stopAttach()
        retryGen++
        retry?.cancel()
        retry = null
        due.value = false
        browseGen++
    }

    // ---- streams ------------------------------------------------------------------------------------------------------

    /** The page's stream again: the list's watch, or the session's attach once its screen has a size. */
    private fun resume() {
        val v = _view.value ?: return
        if (!granted || v.needsUnlock || !front.value) return
        when (v.page) {
            TerminalPage.List -> watch()
            is TerminalPage.Session -> attach()
        }
    }

    /** In the background: no stream (the page stays as it was). */
    private fun detach() {
        stopWatch()
        stopAttach()
        retryGen++
        retry?.cancel()
    }

    private fun watch() {
        stopWatch()
        val gen = ++watchGen
        val sink = object : TerminalListSink {
            override fun list(list: TerminalList) = post { if (gen == watchGen) listed(list) }
            override fun ended(code: String?, message: String?) = post { if (gen == watchGen) ended(code) }
        }
        scope.launch {
            when (val r = api.watchTerminals(sink)) {
                is Outcome.Ok -> if (gen == watchGen) watchStream = r.value else r.value.close()
                is Outcome.Failed -> if (gen == watchGen) refused(r.error, attach = false)
            }
        }
    }

    private fun stopWatch() {
        watchGen++
        watchStream?.close()
        watchStream = null
    }

    private fun listed(list: TerminalList) {
        backoff = FIRST_BACKOFF_MS
        _view.update { v -> v?.copy(list = list, dismissed = kept(v.dismissed, list), reconnecting = false) }
    }

    /** The banner's put-away terminals still open (a terminal that appears later shows the banner again). */
    private fun kept(dismissed: Set<String>, list: TerminalList): Set<String> = dismissed.intersect(list.unwrapped.mapTo(HashSet()) { it.tty })

    private fun attach() {
        val v = _view.value ?: return
        val id = (v.page as? TerminalPage.Session)?.id ?: return
        // the session takes the phone's size from its first frame, so the screen measures itself first
        val (cols, rows) = size ?: return
        if (surface == null || !granted || v.needsUnlock) return
        stopAttach()
        val gen = ++attachGen
        _view.update { it?.copy(attached = false) }
        val sink = object : TerminalSink {
            override fun attached(session: TerminalSession) = post { if (gen == attachGen) attachedTo(session) }
            override fun output(dataB64: String, replay: Boolean) = post { if (gen == attachGen) surface?.write(dataB64) }
            override fun replayed() = post { if (gen == attachGen) surface?.replayed() }
            override fun reset() = post { if (gen == attachGen) surface?.reset() }
            override fun changed(session: TerminalSession) = post { if (gen == attachGen) changedTo(session) }
            override fun exited(code: Int?, by: String) = post { if (gen == attachGen) toList() }
            override fun inputFailed(code: String, message: String) = post { if (gen == attachGen) inputFailed(code) }
            override fun ended(code: String?, message: String?) = post { if (gen == attachGen) ended(code) }
        }
        scope.launch {
            when (val r = api.attachTerminal(id, cols, rows, sink)) {
                is Outcome.Ok -> if (gen == attachGen) attachStream = r.value else r.value.close()
                is Outcome.Failed -> if (gen == attachGen) refused(r.error, attach = true)
            }
        }
    }

    private fun stopAttach() {
        attachGen++
        attachStream?.close()
        attachStream = null
    }

    private fun attachedTo(s: TerminalSession) {
        backoff = FIRST_BACKOFF_MS
        shown = true
        rejoinTries = 0
        surface?.reset()
        _view.update { it?.copy(session = s, attached = true, reconnecting = false) }
        // Mac Width keeps the Mac's columns and rows; the other fits take the phone's (the experiment's init)
        fixTo(s)
    }

    private fun changedTo(s: TerminalSession) {
        val old = _view.value?.session
        _view.update { it?.copy(session = s) }
        when {
            s.fit == TerminalFit.MAC && (old?.fit != TerminalFit.MAC || old.cols != s.cols || old.rows != s.rows) -> fixTo(s)
            s.fit != TerminalFit.MAC && old?.fit == TerminalFit.MAC -> fixTo(s)
        }
    }

    /** Mac Width: the screen keeps the Mac's whole size (its rows too: the owner's gap, 2026-12-03); else it fits. */
    private fun fixTo(s: TerminalSession) {
        if (s.fit == TerminalFit.MAC) surface?.setFixedSize(s.cols, s.rows) else surface?.setFixedSize(0, 0)
    }

    /** A stream ended: closed by the app (nothing), the grant ended, an older Mac, the session gone, or the link. */
    private fun ended(code: String?) {
        when (code) {
            null -> Unit
            TerminalApi.FRESH_UNLOCK -> needUnlock()
            TerminalApi.MAC_OLDER -> older()
            TerminalApi.NOT_FOUND -> toList()
            else -> reconnect()
        }
    }

    private fun inputFailed(code: String) {
        when (code) {
            TerminalApi.FRESH_UNLOCK -> needUnlock()
            TerminalApi.MAC_OLDER -> older()
            TerminalApi.NOT_FOUND -> toList()
            // the link dropped with keys on their way: they may not have arrived (said above the keys until the next one)
            else -> _view.update { it?.copy(inputLost = true) }
        }
    }

    /** A call was refused. */
    private fun refused(e: FerbException, attach: Boolean) {
        when {
            e.linkCode == TerminalApi.FRESH_UNLOCK -> needUnlock()
            e.linkCode == TerminalApi.MAC_OLDER -> older()
            e is FerbException.Offline -> reconnect()
            // a Mac tab's session shown here before, not back yet after FERB restarted (HAND-731): it comes back with
            // its id, so it is attached again on the reconnect's backoff, a few times
            attach && notFound(e) && rejoining() -> {
                rejoinTries++
                reconnect()
            }
            // the session ended before it could be shown: the list, which no longer has it
            attach && notFound(e) -> toList()
            attach -> { toList(); note(FerbViewModel.errorNote(e)) }
            else -> note(FerbViewModel.errorNote(e))
        }
    }

    private fun notFound(e: FerbException) = e.linkCode == TerminalApi.NOT_FOUND || e is FerbException.NotFound

    /** The page's session is a Mac tab's that was drawn here, and its rejoin's tries aren't used up. */
    private fun rejoining(): Boolean = shown && _view.value?.session?.startedBy == "mac" && rejoinTries < REJOIN_TRIES

    /** The stream again once the Mac can be reached: after 1 s, then longer each time it fails (at most 15 s). */
    private fun reconnect() {
        if (_view.value == null) return
        stopWatch()
        stopAttach()
        _view.update { it?.copy(reconnecting = true, attached = false) }
        val gen = ++retryGen
        retry?.cancel()
        retry = scope.launch {
            online.first { it }
            wait(backoff)
            if (gen != retryGen) return@launch
            backoff = (backoff * 2).coerceAtMost(MAX_BACKOFF_MS)
            resume()
        }
    }

    // ---- the session's screen -------------------------------------------------------------------------------------------

    /** A session from the list: its terminal, attached once its screen is up. */
    fun openSession(id: String) {
        val v = _view.value ?: return
        stopWatch()
        shown = false
        rejoinTries = 0
        _view.update {
            it?.copy(page = TerminalPage.Session(id), session = v.list?.sessions?.firstOrNull { s -> s.id == id }, attached = false,
                ctrl = false, draft = false, menu = false, reconnecting = false)
        }
        attach()
    }

    /** Back to the list: the session goes on on the Mac. */
    fun toList() {
        stopAttach()
        shown = false
        rejoinTries = 0
        _view.update { it?.copy(page = TerminalPage.List, session = null, attached = false, ctrl = false, draft = false, menu = false) }
        resume()
    }

    /** The terminal's screen is up at [cols] × [rows] (a new screen: the session is attached again for its replay). */
    fun surfaceReady(s: TerminalSurface, cols: Int, rows: Int) {
        surface = s
        size = cols to rows
        attach()
    }

    /** The screen went (the page left, the activity was made again). */
    fun surfaceGone(s: TerminalSurface) {
        if (surface !== s) return
        surface = null
        stopAttach()
    }

    /** The screen fit itself to a new size: in Auto Fit the session takes it. */
    fun resized(cols: Int, rows: Int) {
        size = cols to rows
        val id = liveId() ?: return
        if (_view.value?.attached != true) return
        // the experiment's floor: a half-laid-out screen sends nothing
        if (cols < 16 || rows < 6) return
        api.terminalResize(id, cols, rows)
    }

    /** What the owner typed (a key, a word, a correction): at once. With Ctrl held, a letter goes as its control. */
    fun type(raw: String) {
        val id = typingId() ?: return
        if (raw.isEmpty()) return
        val payload = if (_view.value?.ctrl == true && raw.length == 1) {
            _view.update { it?.copy(ctrl = false) }
            val ch = raw[0].lowercaseChar()
            if (ch in 'a'..'z') (ch.code - 'a'.code + 1).toChar().toString() else raw
        } else {
            raw
        }
        if (_view.value?.inputLost == true) _view.update { it?.copy(inputLost = false) }
        api.terminalInput(id, payload)
    }

    /** A paste (the Paste key, several lines from the keyboard): one paste, bracketed when the program asks. */
    fun paste(text: String) {
        val id = typingId() ?: return
        if (text.isEmpty()) return
        if (_view.value?.inputLost == true) _view.update { it?.copy(inputLost = false) }
        api.terminalPaste(id, text, submit = false)
        surface?.scrollToBottom()
    }

    /** The draft's Send: the text as one paste and Enter after it (trap 7); an empty draft is Enter alone. */
    fun sendDraft(text: String) {
        val id = typingId() ?: return
        if (text.isEmpty()) type("\r") else api.terminalPaste(id, text, submit = true)
        surface?.scrollToBottom()
    }

    fun toggleCtrl() = _view.update { it?.copy(ctrl = !it.ctrl) }
    fun toggleDraft() = _view.update { it?.copy(draft = !it.draft) }
    fun toggleMenu() = _view.update { it?.copy(menu = !it.menu) }
    fun scrollToBottom() {
        _view.update { it?.copy(menu = false) }
        surface?.scrollToBottom()
    }

    /** Auto Fit → Fit Phone → Mac Width → Auto Fit. */
    fun cycleFit() {
        val v = _view.value ?: return
        val s = v.session ?: return
        if (v.fitting || liveId() == null) return
        val next = when (s.fit) {
            TerminalFit.AUTO -> TerminalFit.PHONE
            TerminalFit.PHONE -> TerminalFit.MAC
            TerminalFit.MAC -> TerminalFit.AUTO
        }
        _view.update { it?.copy(fitting = true) }
        scope.launch {
            val r = api.terminalFit(s.id, next)
            _view.update { it?.copy(fitting = false) }
            when (r) {
                is Outcome.Ok -> if (liveId() == s.id) {
                    _view.update { it?.copy(session = r.value) }
                    fixTo(r.value)
                }
                is Outcome.Failed -> refused(r.error, attach = false)
            }
        }
    }

    /**
     * The menu's Close terminal, or a list row's ⋯ ([id], as the iPhone's): the question first (its shell and programs
     * end; a Mac tab's tab closes too).
     */
    fun askClose(id: String? = null) {
        val v = _view.value ?: return
        if (id == null && liveId() == null) return
        if (id != null && (v.needsUnlock || v.list == null)) return
        _view.update { it?.copy(menu = false, confirmClose = true, closeId = id) }
    }

    fun cancelClose() = _view.update { it?.copy(confirmClose = false, closeId = null) }

    /** Close's Yes: the terminal's shell and programs end (a Mac tab's tab closes too). */
    fun closeSession() {
        val v = _view.value ?: return
        val id = v.closeId?.takeIf { !v.needsUnlock } ?: liveId() ?: return
        if (v.closing) return
        _view.update { it?.copy(menu = false, confirmClose = false, closeId = null, closing = true) }
        scope.launch {
            val r = api.closeTerminal(id)
            _view.update { it?.copy(closing = false) }
            when (r) {
                is Outcome.Ok -> if (liveId() == id) toList()
                // already gone: the list (never waited for, as a Mac tab's rejoin is)
                is Outcome.Failed -> if (notFound(r.error)) toList() else refused(r.error, attach = false)
            }
        }
    }

    /** The open session, while Terminal holds the Mac's grant. */
    private fun liveId(): String? {
        val v = _view.value ?: return null
        if (v.needsUnlock) return null
        return (v.page as? TerminalPage.Session)?.id
    }

    /** The open session while it is drawn: what is typed while it reconnects is never sent into the gap. */
    private fun typingId(): String? = liveId()?.takeIf { _view.value?.attached == true }

    // ---- the list ---------------------------------------------------------------------------------------------------

    /** The banner's close: the terminals it names are put away (one that opens later brings it back). */
    fun dismissBanner() = _view.update { v -> v?.copy(dismissed = v.list?.unwrapped.orEmpty().mapTo(HashSet()) { it.tty }) }

    fun note(n: Note?) = _view.update { it?.copy(note = n) }

    // ---- New terminal -------------------------------------------------------------------------------------------------

    /** New terminal: the folder where the last one started, else the Mac's home. */
    fun newTerminal() {
        val v = _view.value ?: return
        if (v.newTerminal != null || v.needsUnlock) return
        val from = lastFolder
        _view.update { it?.copy(newTerminal = NewTerminal(folder = from?.copy(loading = true, problem = null) ?: FolderPick()), menu = false) }
        browse(from?.path, from?.locked == true)
    }

    fun cancelNew() {
        browseGen++
        _view.update { it?.copy(newTerminal = null) }
    }

    fun setCommand(text: String) = _view.update { v -> v?.copy(newTerminal = v.newTerminal?.copy(command = text)) }

    /** A command chip: its command, or empty again when it is the one filled in. */
    fun chooseCommand(c: String) = _view.update { v -> v?.copy(newTerminal = v.newTerminal?.let { it.copy(command = if (it.command == c) "" else c) }) }

    /** A place chip ([PLACES]): the Mac's home, or a folder in it. */
    fun goTo(place: String) = browse(if (place == "~") null else place)

    /** A folder of the Mac to start in (a key place asks for its own fingerprint, PHN-121). */
    fun browse(path: String?, locked: Boolean = false) {
        if (_view.value?.newTerminal == null) return
        // the folder being read shows no rows of the one before (Reading the folders… in their place)
        updateFolder { it.copy(folders = emptyList(), next = null, loading = true, problem = null, retry = null) }
        val gen = ++browseGen
        scope.launch {
            val r = folders(path, locked, null)
            if (gen != browseGen) return@launch
            when (r) {
                is Outcome.Ok -> {
                    val f = r.value
                    if (path == null && home == null) home = f.path
                    // a place chip read first: the home is its real path less the place's own part
                    if (path != null && path.startsWith("~/") && home == null && f.path.endsWith(path.removePrefix("~"))) {
                        home = f.path.removeSuffix(path.removePrefix("~"))
                    }
                    updateFolder { FolderPick(f.path, shown(f.path), f.parent, f.entries.filter { e -> e.dir }, f.locked, f.next, loading = false) }
                }
                is Outcome.Failed -> if (r.error !is FerbException.NotSigned) {
                    updateFolder { it.copy(loading = false, problem = FerbViewModel.errorNote(r.error), retry = path to locked) }
                } else {
                    updateFolder { it.copy(loading = false) }
                }
            }
        }
    }

    /** The folder above. */
    fun up() {
        val f = _view.value?.newTerminal?.folder ?: return
        f.parent?.let { browse(it) }
    }

    /** The listing's next page ("More folders"). */
    fun moreFolders() {
        val f = _view.value?.newTerminal?.folder ?: return
        val path = f.path ?: return
        val next = f.next ?: return
        updateFolder { it.copy(loading = true, problem = null, retry = null) }
        val gen = ++browseGen
        scope.launch {
            val r = folders(path, f.locked, next)
            if (gen != browseGen) return@launch
            when (r) {
                is Outcome.Ok -> updateFolder { it.copy(folders = it.folders + r.value.entries.filter { e -> e.dir }, next = r.value.next, loading = false) }
                is Outcome.Failed -> updateFolder { it.copy(loading = false, problem = FerbViewModel.errorNote(r.error), retry = path to f.locked) }
            }
        }
    }

    /** Try again under a folder that couldn't be read: reads that folder again. */
    fun retryFolder() {
        val f = _view.value?.newTerminal?.folder ?: return
        val (path, locked) = f.retry ?: return
        if (f.next != null && path == f.path) moreFolders() else browse(path, locked)
    }

    /**
     * Start: a new session in the folder shown, typing the command (blank: a plain shell), at the phone's size (its
     * last screen's, else [estimate]); then its terminal.
     */
    fun start(estimate: Pair<Int, Int>) {
        val v = _view.value ?: return
        val nt = v.newTerminal ?: return
        if (nt.starting) return
        val cwd = nt.folder.path
        val command = nt.command.trim().takeIf { it.isNotEmpty() }
        val (cols, rows) = size ?: estimate
        _view.update { it?.copy(newTerminal = nt.copy(starting = true, problem = null)) }
        scope.launch {
            when (val r = api.createTerminal(cwd, command, cols.coerceIn(24, 300), rows.coerceIn(10, 150))) {
                is Outcome.Ok -> {
                    lastFolder = nt.folder.takeIf { it.path != null }
                    // in the list at once (the watch brings the Mac's own list back when the page returns to it)
                    _view.update { it?.copy(newTerminal = null, list = it.list?.let { l -> l.copy(sessions = l.sessions + r.value) }) }
                    openSession(r.value.id)
                }
                is Outcome.Failed -> {
                    val e = r.error
                    // the unlock asked again or a Mac too old: as everywhere; anything else, one red line above Start
                    // (where the finger was; the redesign's phonemore.terminal.new "Couldn’t start")
                    val own = e.linkCode != TerminalApi.FRESH_UNLOCK && e.linkCode != TerminalApi.MAC_OLDER && e !is FerbException.NotSigned
                    _view.update { it?.copy(newTerminal = it.newTerminal?.copy(starting = false, problem = if (own) FerbViewModel.errorNote(e) else null)) }
                    if (!own) refused(e, attach = false)
                }
            }
        }
    }

    private fun updateFolder(f: (FolderPick) -> FolderPick) =
        _view.update { v -> v?.copy(newTerminal = v.newTerminal?.let { nt -> nt.copy(folder = f(nt.folder)) }) }

    private fun shown(path: String): String {
        val h = home ?: return path
        return when {
            path == h -> "~"
            path.startsWith("$h/") -> "~" + path.removePrefix(h)
            else -> path
        }
    }

    companion object {
        /**
         * Terminal's first opening, while the phone's prompt and the Mac answer: the page waits and the Mac tab's row
         * shows its spinner (the redesign's phonemore.terminal.way). The unlock asked again is its own page.
         */
        fun opening(v: TerminalView?): Boolean = v != null && v.list == null && v.unlocking && !v.needsUnlock

        /** New terminal's place chips: the Mac's home and the Files tab's three (the same on the iPhone). */
        val PLACES = listOf("~", "~/Desktop", "~/Documents", "~/Downloads")

        /** New terminal's command chips (the owner's three agents); the field stays empty until one is tapped. */
        val COMMANDS = listOf("claude", "codex", "agy")

        const val FIRST_BACKOFF_MS = 1_000L
        const val MAX_BACKOFF_MS = 15_000L

        /** A Mac tab's session not back yet after FERB restarted: attached again this many times (1, 2, 4, 8 s). */
        const val REJOIN_TRIES = 4
    }
}

/** The main thread's queue (one Handler for every frame, so they keep their order). */
private object MainPost {
    private val handler by lazy { Handler(Looper.getMainLooper()) }
    fun post(f: () -> Unit) {
        handler.post(f)
    }
}

/**
 * The quick keys under the terminal (the owner's experiment's strip, in its order): each key's label and bytes. A key
 * that moves or ends the line ([resetsWord]) also starts the keyboard's word over, so its suggestions begin clean.
 */
object QuickKeys {
    data class Key(val label: String, val bytes: String, val danger: Boolean = false)

    val ESC = Key("Esc", "\u001b")
    val SHIFT_TAB = Key("⇧Tab", "\u001b[Z")
    val TAB = Key("Tab", "\t")
    val CTRL_C = Key("Ctrl+C", "\u0003", danger = true)
    val UP = Key("↑", "\u001b[A")
    val DOWN = Key("↓", "\u001b[B")
    val LEFT = Key("←", "\u001b[D")
    val RIGHT = Key("→", "\u001b[C")
    val CTRL_O = Key("Ctrl+O", "\u000f")
    val SLASH = Key("/", "/")
    val AT = Key("@", "@")
    val F2 = Key("F2", "\u001bOQ")
    val CTRL_D = Key("Ctrl+D", "\u0004")

    /** Before the sticky Ctrl and Paste: Esc, ⇧Tab, Tab, Ctrl+C, the arrows, Ctrl+O. */
    val first = listOf(ESC, SHIFT_TAB, TAB, CTRL_C, UP, DOWN, LEFT, RIGHT, CTRL_O)

    /** After them: /, @, F2, Ctrl+D. */
    val last = listOf(SLASH, AT, F2, CTRL_D)

    /** The experiment's rule: an escape sequence, Enter, Tab, Ctrl+C and Ctrl+D start the keyboard's word over. */
    fun resetsWord(bytes: String): Boolean =
        bytes.startsWith("\u001b") || bytes == "\r" || bytes == "\t" || bytes == "\u0003" || bytes == "\u0004"
}
