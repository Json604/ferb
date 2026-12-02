package com.ferb.app

import android.app.Application
import android.os.Looper
import com.ferb.app.terminal.LibraryTerminals
import com.ferb.app.terminal.TerminalList
import com.ferb.app.terminal.TerminalListSink
import com.ferb.core.FakeMac
import com.ferb.core.FerbPhone
import com.ferb.core.KeyKind
import com.ferb.core.MainGuard
import com.ferb.core.MemoryProtector
import com.ferb.core.Outcome
import com.ferb.core.PhoneIdentity
import com.ferb.core.PhoneState
import com.ferb.core.SoftwareKeys
import com.ferb.core.Uplink
import com.ferb.core.UplinkFactory
import com.ferb.core.Vault
import com.ferb.core.linkCode
import com.ferb.mobile.LinkPath
import com.ferb.mobile.LinkPhase
import com.ferb.mobile.LinkStatus
import com.ferb.mobile.Mobile
import com.ferb.mobile.Signer
import java.nio.file.Files
import java.util.concurrent.CopyOnWriteArrayList
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/**
 * Terminal's seam over the real phone library (the host's build of T-1366's ferb-mobile-ffi) and :core's fake Mac: each
 * call reaches the library through FerbPhone and comes back typed, opening Terminal is signed after its challenge, the
 * typed keys go from their own lane, and nothing enters the library on the main thread (kb PHN-682). The fake Mac knows
 * no `pty.*` method and an app-supplied transport carries no terminal streams (T-1366's §6), so the answers here are
 * refusals: what is checked is the path, not a Mac's terminals.
 */
@RunWith(RobolectricTestRunner::class)
@Config(application = Application::class, sdk = [35])
class LibraryTerminalsTest {
    private val onMain = CopyOnWriteArrayList<String>()
    private val root = Files.createTempDirectory("ferb-library-terminals").toFile()

    @Before
    fun setUp() {
        MainGuard.onMain = { what -> onMain += what }
    }

    @After
    fun tearDown() {
        MainGuard.onMain = null
        root.deleteRecursively()
    }

    private fun until(what: String, ms: Long = 20_000, done: () -> Boolean) {
        val end = System.nanoTime() + ms * 1_000_000
        while (true) {
            shadowOf(Looper.getMainLooper()).idle()
            if (done()) break
            if (System.nanoTime() > end) fail("never happened: $what")
            Thread.sleep(2)
        }
    }

    /** [block] on a thread of its own, the main thread's work running meanwhile (as on a phone). */
    private fun <T> off(block: suspend () -> T): T {
        val result = java.util.concurrent.atomic.AtomicReference<Result<T>?>(null)
        Thread { result.set(runCatching { runBlocking { block() } }) }.start()
        until("a call into the library ends") { result.get() != null }
        return result.get()!!.getOrThrow()
    }

    /** A link online on a direct path to [mac]. */
    private class OnlineLink(private val mac: FakeMac) : UplinkFactory {
        override fun start(start: com.ferb.core.UplinkStart): Uplink = object : Uplink {
            override fun attach(mobile: Mobile) {
                mobile.connectTransport(mac)
                mobile.linkEvent("""{"type":"state","phase":"online","tier":"direct"}""")
            }
            override fun pair(code: String, account: String) {}
            override fun updateFingerprint(code: String, strongPub: String) {}
            override fun endpointId(): String = ""
            override fun status() = LinkStatus(LinkPhase.ONLINE, LinkPath.DIRECT, "a direct connection", null, true, true, false, null, false, null, null, null, false, false, null)
            override fun setActive(on: Boolean) {}
            override fun setOpen(on: Boolean) {}
            override fun networkChanged(kind: String?) {}
            override fun retry() {}
            override fun forget() {}
            override fun shutdown() {}
            override fun close() {}
        }
    }

    // decision: PHN-857, PHN-682
    @Test
    fun terminals_calls_go_through_the_library_off_the_main_thread() {
        val keys = SoftwareKeys()
        val vault = Vault(java.io.File(root, "vault"), MemoryProtector(), keys)
        vault.saveLinkState("invented-link-state".toByteArray())
        vault.saveRegisteredKeys(keys.ensure())
        val mac = FakeMac()
        val phone = FerbPhone(vault, OnlineLink(mac), PhoneIdentity("Invented phone", "test"))
        val terminals = LibraryTerminals(phone)
        try {
            off { phone.start() }
            until("the phone opens") { phone.state.value is PhoneState.Open }
            val signed = CopyOnWriteArrayList<String>()
            val signer = object : Signer {
                override fun sign(payload: String): String? = keys.sign(KeyKind.STRONG, payload).also { signed += payload }
            }
            // opening: a challenge, the payload signed by the fingerprint key, then pty.open with its proof
            val opened = off { terminals.openTerminal(signer) }
            assertTrue("$opened", opened is Outcome.Failed)
            assertEquals("method_not_allowed", (opened as Outcome.Failed).error.linkCode)
            assertTrue("${mac.calls}", mac.calls.indexOf("link.challenge") in 0 until mac.calls.indexOf("pty.open"))
            assertTrue("the open was signed for pty.open: $signed", signed.single().contains("pty.open"))
            assertEquals(1, mac.proofs.size)
            // a plain call, typed back
            val listed = off { terminals.terminalList() }
            assertTrue("$listed", listed is Outcome.Failed && "pty.list" in mac.calls)
            // a stream: refused on an app-supplied transport, never a crash
            val watched = off {
                terminals.watchTerminals(object : TerminalListSink {
                    override fun list(list: TerminalList) {}
                    override fun ended(code: String?, message: String?) {}
                })
            }
            assertTrue("$watched", watched is Outcome.Failed)
            // typing: from the main thread it only queues, and reaches the library on its own lane, in order
            terminals.terminalInput("s1", "l")
            terminals.terminalInput("s1", "s")
            terminals.terminalResize("s1", 57, 42)
            until("the typed keys reach the Mac") { mac.calls.count { it == "pty.input" } >= 1 }
            assertTrue("nothing entered the library on the main thread: $onMain", onMain.isEmpty())
        } finally {
            Thread { runCatching { phone.close() } }.apply { start(); join(15_000) }
        }
    }
}
