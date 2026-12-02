package com.ferb.app.terminal

import com.ferb.core.FerbPhone
import com.ferb.core.Outcome
import com.ferb.mobile.Signer
import java.util.concurrent.Executors
import kotlinx.coroutines.runBlocking
import com.ferb.mobile.TerminalFit as LibFit
import com.ferb.mobile.TerminalList as LibList
import com.ferb.mobile.TerminalListSink as LibListSink
import com.ferb.mobile.TerminalSession as LibSession
import com.ferb.mobile.TerminalSink as LibSink
import com.ferb.mobile.UnwrappedTerminal as LibUnwrapped

/**
 * The phone library's terminals (ferb-mobile, T-1366; its protocol §6): each blocking call through FerbPhone.call, off
 * the main thread, in the app's types. The three the library only queues (input, paste, resize) go on one lane of
 * their own, in order: a key typed never waits on the main thread (kb PHN-682) and never overtakes the one before.
 */
class LibraryTerminals(private val phone: FerbPhone) : TerminalApi {
    override val available = true

    /** The library only queues these three; one lane of their own keeps them in order and off the main thread. */
    private val lane = Executors.newSingleThreadExecutor { r -> Thread(r, "ferb-terminal-keys").apply { isDaemon = true } }

    override suspend fun openTerminal(signer: Signer) = phone.call { it.openTerminal(signer).app() }
    override suspend fun terminalList() = phone.call { it.terminalList().app() }

    override suspend fun watchTerminals(sink: TerminalListSink): Outcome<TerminalStream> = phone.call { m ->
        val s = m.watchTerminals(object : LibListSink {
            override fun list(list: LibList) = sink.list(list.app())
            override fun ended(code: String?, message: String?) = sink.ended(code, message)
        })
        TerminalStream { runCatching { s.stop() }; runCatching { s.destroy() } }
    }

    override suspend fun createTerminal(cwd: String?, command: String?, cols: Int, rows: Int) =
        phone.call { it.createTerminal(cwd, command, cols.toUShort(), rows.toUShort()).app() }

    override suspend fun attachTerminal(id: String, cols: Int, rows: Int, sink: TerminalSink): Outcome<TerminalStream> = phone.call { m ->
        val s = m.attachTerminal(id, cols.toUShort(), rows.toUShort(), object : LibSink {
            override fun attached(session: LibSession) = sink.attached(session.app())
            override fun output(dataB64: String, replay: Boolean) = sink.output(dataB64, replay)
            override fun replayed() = sink.replayed()
            override fun reset() = sink.reset()
            override fun changed(session: LibSession) = sink.changed(session.app())
            override fun exited(code: Int?, by: String) = sink.exited(code, by)
            override fun inputFailed(code: String, message: String) = sink.inputFailed(code, message)
            override fun ended(code: String?, message: String?) = sink.ended(code, message)
        })
        TerminalStream { runCatching { s.stop() }; runCatching { s.destroy() } }
    }

    // a refused or lost one comes back through the attach's inputFailed (§6), so the outcome here is not read
    override fun terminalInput(id: String, text: String) = lane.execute { runBlocking { phone.call { it.terminalInput(id, text) } } }
    override fun terminalPaste(id: String, text: String, submit: Boolean) = lane.execute { runBlocking { phone.call { it.terminalPaste(id, text, submit) } } }
    override fun terminalResize(id: String, cols: Int, rows: Int) =
        lane.execute { runBlocking { phone.call { it.terminalResize(id, cols.toUShort(), rows.toUShort()) } } }

    override suspend fun terminalFit(id: String, fit: TerminalFit) = phone.call { it.terminalFit(id, fit.lib()).app() }
    override suspend fun closeTerminal(id: String) = phone.call { it.closeTerminal(id) }
    override suspend fun leaveTerminal() = phone.call { it.leaveTerminal() }

    private fun LibList.app() = TerminalList(sessions.map { it.app() }, unwrapped.map { it.app() }, hookInstalled)
    private fun LibSession.app() = TerminalSession(id, title, cwd, shortCwd, command, kind, startedBy, app, tty, cols.toInt(), rows.toInt(),
        when (fit) { LibFit.AUTO -> TerminalFit.AUTO; LibFit.PHONE -> TerminalFit.PHONE; LibFit.MAC -> TerminalFit.MAC },
        macAttached, phones.toInt(), alternateScreen, bracketedPaste, createdMs, activeMs)
    private fun LibUnwrapped.app() = UnwrappedTerminal(tty, pid.toInt(), command, kind, cwd, shortCwd, app)
    private fun TerminalFit.lib() = when (this) { TerminalFit.AUTO -> LibFit.AUTO; TerminalFit.PHONE -> LibFit.PHONE; TerminalFit.MAC -> LibFit.MAC }
}
