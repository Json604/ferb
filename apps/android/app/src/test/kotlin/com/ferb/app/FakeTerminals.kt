package com.ferb.app

import com.ferb.app.terminal.TerminalApi
import com.ferb.app.terminal.TerminalFit
import com.ferb.app.terminal.TerminalList
import com.ferb.app.terminal.TerminalListSink
import com.ferb.app.terminal.TerminalSession
import com.ferb.app.terminal.TerminalSink
import com.ferb.app.terminal.TerminalStream
import com.ferb.app.terminal.TerminalSurface
import com.ferb.app.terminal.UnwrappedTerminal
import com.ferb.core.Outcome
import com.ferb.mobile.FerbException
import com.ferb.mobile.Signer

/**
 * The phone library's terminals for the JVM tests and the screenshots (T-1366's §6, as TerminalApi has it): a Mac with
 * sessions the test sets, the calls it records, the answers it scripts, and the sinks it hands back so a test sends
 * the Mac's frames itself. Invented sessions and folders only.
 */
class FakeTerminals : TerminalApi {
    override var available = true
    val calls = ArrayList<String>()
    var list = TerminalList(listOf(CLAUDE, ZSH, CODEX), emptyList(), hookInstalled = true)

    /** What each open says, in turn (then the list). */
    val openScript = ArrayDeque<Outcome<TerminalList>>()

    /** A refusal for the next watch, attach or create (then they work). */
    var watchRefusal: Outcome.Failed? = null
    var attachRefusal: Outcome.Failed? = null
    var createRefusal: Outcome.Failed? = null
    val signed = ArrayList<String>()
    var listSink: TerminalListSink? = null
    var sink: TerminalSink? = null
    val inputs = ArrayList<Pair<String, String>>()
    val pastes = ArrayList<Triple<String, String, Boolean>>()
    val resizes = ArrayList<Triple<String, Int, Int>>()

    override suspend fun openTerminal(signer: Signer): Outcome<TerminalList> {
        calls += "open"
        val sig = signer.sign("pty.open") ?: return Outcome.Failed(FerbException.NotSigned("Nothing was sent.", null))
        signed += sig
        return openScript.removeFirstOrNull() ?: Outcome.Ok(list)
    }

    override suspend fun terminalList(): Outcome<TerminalList> {
        calls += "list"
        return Outcome.Ok(list)
    }

    override suspend fun watchTerminals(sink: TerminalListSink): Outcome<TerminalStream> {
        calls += "watch"
        watchRefusal?.let { watchRefusal = null; return it }
        listSink = sink
        // the Mac's first frame comes at once
        sink.list(list)
        return Outcome.Ok(TerminalStream { calls += "watch-closed" })
    }

    override suspend fun createTerminal(cwd: String?, command: String?, cols: Int, rows: Int): Outcome<TerminalSession> {
        calls += "create:$cwd:$command:${cols}x$rows"
        createRefusal?.let { createRefusal = null; return it }
        val folder = cwd?.substringAfterLast('/') ?: "~"
        return Outcome.Ok(session("p1", if (command != null) "$command · $folder" else "$folder (zsh)", cwd ?: "/Users/sam", command ?: "zsh",
            if (command != null) command else "shell", "phone", null, cols, rows))
    }

    /** What each attach says, in turn, before [attachRefusal] and success (a Mac restarting: the grant, then not found). */
    val attachScript = ArrayDeque<Outcome.Failed>()

    override suspend fun attachTerminal(id: String, cols: Int, rows: Int, sink: TerminalSink): Outcome<TerminalStream> {
        calls += "attach:$id:${cols}x$rows"
        attachScript.removeFirstOrNull()?.let { return it }
        attachRefusal?.let { attachRefusal = null; return it }
        this.sink = sink
        return Outcome.Ok(TerminalStream { calls += "attach-closed:$id" })
    }

    override fun terminalInput(id: String, text: String) {
        inputs += id to text
    }

    override fun terminalPaste(id: String, text: String, submit: Boolean) {
        pastes += Triple(id, text, submit)
    }

    override fun terminalResize(id: String, cols: Int, rows: Int) {
        resizes += Triple(id, cols, rows)
    }

    override suspend fun terminalFit(id: String, fit: TerminalFit): Outcome<TerminalSession> {
        calls += "fit:$id:$fit"
        val s = list.sessions.firstOrNull { it.id == id } ?: return Outcome.Failed(FerbException.Refused("No such session.", TerminalApi.NOT_FOUND))
        // Mac Width takes the Mac window's columns at once; the others the phone's
        return Outcome.Ok(s.copy(fit = fit, cols = if (fit == TerminalFit.MAC) 120 else 57, rows = if (fit == TerminalFit.MAC) 40 else 42))
    }

    override suspend fun closeTerminal(id: String): Outcome<Boolean> {
        calls += "close:$id"
        return Outcome.Ok(true)
    }

    override suspend fun leaveTerminal(): Outcome<Unit> {
        calls += "leave"
        return Outcome.Ok(Unit)
    }

    companion object {
        fun session(id: String, title: String, cwd: String, command: String, kind: String, startedBy: String, app: String?,
                    cols: Int = 57, rows: Int = 42, fit: TerminalFit = TerminalFit.AUTO) = TerminalSession(
            id, title, cwd, cwd.replaceFirst("/Users/sam", "~"), command, kind, startedBy, app, "/dev/ttys0${id.length}", cols, rows, fit,
            macAttached = startedBy == "mac", phones = 0, alternateScreen = kind != "shell", bracketedPaste = true,
            createdMs = 1_764_652_800_000, activeMs = 1_764_652_812_345)

        val CLAUDE = session("s1", "claude · orchard", "/Users/sam/Projects/orchard", "claude", "claude", "mac", "VS Code")
        val ZSH = session("s2", "notes (zsh)", "/Users/sam/notes", "zsh", "shell", "mac", "Terminal", cols = 100, rows = 30)
        val CODEX = session("s3", "codex · tidepool", "/Users/sam/Projects/tidepool", "codex", "codex", "phone", null)

        fun unwrapped(tty: String, command: String, cwd: String, app: String) =
            UnwrappedTerminal(tty, 4242, command, if (command.startsWith("claude")) "claude" else "shell", cwd, cwd.replaceFirst("/Users/sam", "~"), app)
    }
}

/** A terminal screen standing in for xterm.js: what it was asked, in order. */
class RecordingSurface : TerminalSurface {
    val ops = ArrayList<String>()
    override fun reset() { ops += "reset" }
    override fun write(b64: String) { ops += "write:$b64" }
    override fun replayed() { ops += "replayed" }
    override fun setFixedSize(cols: Int, rows: Int) { ops += "size:${cols}x$rows" }
    override fun scrollToBottom() { ops += "bottom" }
}
