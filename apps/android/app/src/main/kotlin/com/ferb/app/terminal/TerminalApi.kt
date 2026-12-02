package com.ferb.app.terminal

import com.ferb.core.Outcome
import com.ferb.mobile.FerbException
import com.ferb.mobile.Signer

// Terminal sessions on the phone (kb HAND-730, PHN-857; T-1367): what the app asks of the phone library, in the app's
// own types. The library's calls (ferb-mobile's open_terminal … leave_terminal, T-1366) map onto [TerminalApi] one for
// one; until they are in the bindings the app runs on [NoTerminals], which offers no Terminal at all, and the JVM tests
// and screenshots on a fake.

/** How a session's size follows its screens: Auto Fit (whoever typed or resized last), Fit Phone, Mac Width. */
enum class TerminalFit { AUTO, PHONE, MAC }

/** One live session on the Mac (pty.* `Session`): a Mac tab FERB wraps, or one a phone started. */
data class TerminalSession(
    val id: String,
    /** `"<command> · <folder>"` for an agent, `"<folder> (<command>)"` otherwise: the Mac's words. */
    val title: String,
    val cwd: String,
    val shortCwd: String,
    /** The foreground program as typed (`claude --resume`). */
    val command: String,
    /** claude, codex, agy, opencode, grok, aider, shell or tool. */
    val kind: String,
    /** "mac" (a terminal tab on the Mac) or "phone". */
    val startedBy: String,
    /** The Mac app a tab lives in (VS Code, Terminal, iTerm2…); null for a phone's. */
    val app: String?,
    val tty: String,
    val cols: Int,
    val rows: Int,
    val fit: TerminalFit,
    val macAttached: Boolean,
    val phones: Int,
    /** A full-screen program: a swipe is arrow keys. */
    val alternateScreen: Boolean,
    val bracketedPaste: Boolean,
    val createdMs: Long,
    val activeMs: Long,
)

/** A terminal opened on the Mac before FERB wrapped its tabs: it can't be reached until it is opened again. */
data class UnwrappedTerminal(
    val tty: String,
    val pid: Int,
    val command: String,
    val kind: String,
    val cwd: String,
    val shortCwd: String,
    val app: String,
)

/** The Mac's live sessions, its unwrapped terminals, and whether its zshrc hook is on (FERB.app's switch). */
data class TerminalList(
    val sessions: List<TerminalSession>,
    val unwrapped: List<UnwrappedTerminal>,
    val hookInstalled: Boolean,
)

/** The list as it changes (pty.watch), on the link's thread: post and return. */
interface TerminalListSink {
    fun list(list: TerminalList)

    /** The watch stopped: [code] null when the app closed it, else the link's code. */
    fun ended(code: String?, message: String?)
}

/** One session's terminal (pty.attach), on the link's thread, in order: post and return. */
interface TerminalSink {
    /** First: clear the terminal; the replay follows. */
    fun attached(session: TerminalSession)

    /** Bytes as standard base64: decoded to a Uint8Array for xterm.js, never to text (a UTF-8 sequence may be split). */
    fun output(dataB64: String, replay: Boolean)

    /** The replay is all there: to the bottom, and fit. */
    fun replayed()

    /** The phone fell behind: clear the terminal; a fresh replay follows. */
    fun reset()

    fun changed(session: TerminalSession)

    /** Last: the session ended (its tab closed, a phone closed it, its shell exited, FERB stopped). */
    fun exited(code: Int?, by: String)

    /** A queued input, paste or resize was refused or lost. */
    fun inputFailed(code: String, message: String)

    /** The stream stopped: [code] null when the app closed it, else why (the link dropped, the grant ended). */
    fun ended(code: String?, message: String?)
}

/** A watch or an attach under way: [close] ends it (more than once is fine). */
fun interface TerminalStream {
    fun close()
}

/**
 * What Terminal asks of the phone library (ferb-mobile, T-1366's §6). The blocking calls are `suspend` and run off the
 * main thread; [terminalInput], [terminalPaste] and [terminalResize] only queue in the library and return at once, so
 * a key typed reaches the link without waiting for a thread (the library keeps one call in flight per session and
 * joins what is typed meanwhile).
 */
interface TerminalApi {
    /** This build's library carries terminals: the Mac tab offers Terminal. */
    val available: Boolean

    /** pty.open, signed by [signer] after the phone's own prompt (the fingerprint-only key where it has one). */
    suspend fun openTerminal(signer: Signer): Outcome<TerminalList>
    suspend fun terminalList(): Outcome<TerminalList>
    suspend fun watchTerminals(sink: TerminalListSink): Outcome<TerminalStream>

    /** A new terminal in [cwd] (null: the Mac's home) typing [command] once its shell started (null: a plain shell). */
    suspend fun createTerminal(cwd: String?, command: String?, cols: Int, rows: Int): Outcome<TerminalSession>

    /** The session's terminal at the phone's size ([cols] × [rows]: a resize from the phone). */
    suspend fun attachTerminal(id: String, cols: Int, rows: Int, sink: TerminalSink): Outcome<TerminalStream>
    fun terminalInput(id: String, text: String)

    /** A paste: bracketed when the program asks; [submit] writes Enter 28 ms after it (trap 7). */
    fun terminalPaste(id: String, text: String, submit: Boolean)
    fun terminalResize(id: String, cols: Int, rows: Int)
    suspend fun terminalFit(id: String, fit: TerminalFit): Outcome<TerminalSession>
    suspend fun closeTerminal(id: String): Outcome<Boolean>

    /** pty.leave: Terminal closed on this phone, its grant ends. */
    suspend fun leaveTerminal(): Outcome<Unit>

    companion object {
        /** The Mac's codes Terminal acts on (T-1366's §3, §4; PHN-313). */
        const val FRESH_UNLOCK = "fresh_unlock_required"
        const val MAC_OLDER = "mac_link_older"
        const val NOT_FOUND = "not_found"
    }
}

/** A build whose phone library has no terminals yet: Terminal isn't offered, and every call says so. */
object NoTerminals : TerminalApi {
    override val available = false
    private fun no(): Outcome.Failed = Outcome.Failed(FerbException.Refused("Terminal isn't in this build of FERB.", "unsupported"))
    override suspend fun openTerminal(signer: Signer): Outcome<TerminalList> = no()
    override suspend fun terminalList(): Outcome<TerminalList> = no()
    override suspend fun watchTerminals(sink: TerminalListSink): Outcome<TerminalStream> = no()
    override suspend fun createTerminal(cwd: String?, command: String?, cols: Int, rows: Int): Outcome<TerminalSession> = no()
    override suspend fun attachTerminal(id: String, cols: Int, rows: Int, sink: TerminalSink): Outcome<TerminalStream> = no()
    override fun terminalInput(id: String, text: String) {}
    override fun terminalPaste(id: String, text: String, submit: Boolean) {}
    override fun terminalResize(id: String, cols: Int, rows: Int) {}
    override suspend fun terminalFit(id: String, fit: TerminalFit): Outcome<TerminalSession> = no()
    override suspend fun closeTerminal(id: String): Outcome<Boolean> = no()
    override suspend fun leaveTerminal(): Outcome<Unit> = no()
}
