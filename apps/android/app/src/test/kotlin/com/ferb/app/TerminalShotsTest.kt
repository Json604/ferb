package com.ferb.app

import android.os.Looper
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.lifecycle.SavedStateHandle
import androidx.test.core.app.ApplicationProvider
import com.ferb.app.model.LocalFiles
import com.ferb.app.model.Why
import com.ferb.app.terminal.TerminalApi
import com.ferb.app.terminal.TerminalList
import com.ferb.app.ui.Host
import com.ferb.app.ui.Main
import com.ferb.app.ui.Sheets
import com.ferb.core.KeyHealth
import com.ferb.core.KeyKind
import com.ferb.core.KeyState
import com.ferb.core.Outcome
import com.ferb.design.Phone
import com.ferb.design.components.PhoneTab
import com.ferb.design.preview.labMoment
import com.ferb.design.screens.LabAndroidChrome
import com.ferb.design.screens.PhoneInsets
import com.ferb.design.screens.PhoneScreen
import com.ferb.mobile.FileEntry
import com.ferb.mobile.Folder
import com.ferb.mobile.LinkPhase
import com.github.takahirom.roborazzi.captureRoboImage
import java.io.File
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * Terminal as the owner sees it (kb HAND-730, PHN-857), goldens in app/src/test/screenshots/terminal, drawn from the
 * iPhone's sample words so the two phones' pictures can be laid side by side (PHN-416): the Mac tab's row, the list
 * with the banner of unwrapped terminals, the list with none, the list reconnecting, New terminal, one session's
 * terminal with the quick keys, its menu, reconnecting with the Draft box, a note over it, Close's question, and the
 * unlock asked again. The terminal itself is xterm.js in a WebView, which Robolectric doesn't draw: its area is the
 * page's black here (the phone draws the session there).
 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w412dp-h1000dp-port-mdpi")
class TerminalShotsTest {
    @get:Rule val compose = createComposeRule()

    private companion object {
        /** The iPhone's sample (FerbDesign TerminalSample), so the two phones' goldens are drawn from the same words. */
        val SAMPLE = TerminalList(listOf(
            FakeTerminals.session("s1", "claude · FERB", "/Users/sam/Desktop/FERB", "claude", "claude", "mac", "VS Code", cols = 120, rows = 40),
            FakeTerminals.session("s2", "codex · garden-app", "/Users/sam/Projects/garden-app", "codex", "codex", "phone", null, cols = 53, rows = 38),
            FakeTerminals.session("s3", "Downloads (zsh)", "/Users/sam/Downloads", "zsh", "shell", "mac", "Terminal", cols = 80, rows = 24),
        ), emptyList(), hookInstalled = true)
        val BANNER = listOf(
            FakeTerminals.unwrapped("ttys002", "claude --resume", "/Users/sam/Desktop/FERB", "VS Code"),
            FakeTerminals.unwrapped("ttys005", "zsh", "/Users/sam", "Terminal"),
        )
    }

    private val phone = FakePhone()
    private val terms = FakeTerminals()
    private val session = Session { 0L }
    private val vm by lazy {
        FerbViewModel(phone, session, Prefs(ApplicationProvider.getApplicationContext()), { true }, null, SavedStateHandle(),
            LocalFiles(java.nio.file.Files.createTempDirectory("ferb-terminal-shots").toFile()) { null }, account = testAccount(), terminals = terms).also {
            it.prompts = object : Prompts {
                override fun signer(kind: KeyKind, why: Why) = FakeSigner(kind)
                override suspend fun local() = true
            }
        }
    }
    private val host = object : Host {
        override fun stayConnected(on: Boolean) {}
        override fun blockScreenshots(on: Boolean) {}
        override fun askNotifications() {}
        override fun pickFiles(forChat: Boolean) {}
        override fun handOut(key: String, file: File, name: String, share: Boolean) {}
    }
    private val base = UiState(gate = Gate.MAIN, link = FakePhone.status(), keys = KeyHealth(KeyState.OK, KeyState.OK, KeyState.OK))

    private fun idle() = shadowOf(Looper.getMainLooper()).idle()

    /** Terminal open on its list, the app unlocked and in front. */
    private fun open() {
        session.unlocked()
        session.foreground(true)
        vm.windowReady(true)
        idle()
        vm.openTerminal()
        idle()
    }

    @Composable
    private fun Frame(tab: PhoneTab = PhoneTab.MAC, sheet: Sheet? = Sheet.Terminal, hour: Double = 22.5) {
        Box(Modifier.size(Phone.frameWidth, Phone.frameHeight).testTag(ScreenShotsTest.PHONE)) {
            PhoneScreen(labMoment(hour), insets = PhoneInsets.Lab, glide = false, sheet = {
                Sheets(vm, base, sheet, PhoneInsets.Lab, host)
                LabAndroidChrome()
            }) { Main(vm, base, tab, home = false, PhoneInsets.Lab, labMoment(hour), host) }
        }
    }

    private fun shoot(name: String) {
        compose.mainClock.autoAdvance = false
        repeat(40) { compose.mainClock.advanceTimeByFrame() }
        compose.onNodeWithTag(ScreenShotsTest.PHONE).captureRoboImage("src/test/screenshots/terminal/$name", roborazziOptions = ScreenShotsTest.options)
        ParityPictures.shot(compose, name)
    }

    /** The Mac tab with Terminal among its rows, above Stop everything (the entry point; hidden for an older Mac). */
    // decision: PHN-857
    @Test
    fun the_mac_tab_offers_terminal() {
        compose.setContent { Frame(sheet = null, hour = 12.5) }
        shoot("mac-row.png")
    }

    /** The list: the banner (only because two terminals were open before the hook), Mac tabs and a phone's session. */
    // decision: HAND-730, PHN-857, PHN-416
    @Test
    fun the_list_with_the_banner_of_terminals_opened_before() {
        terms.list = SAMPLE.copy(unwrapped = BANNER)
        open()
        compose.setContent { Frame() }
        shoot("list.png")
    }

    /** No sessions and the Mac's hook off: what to do on each side; no banner (nothing was open before). */
    // decision: HAND-730
    @Test
    fun the_list_with_nothing_open_and_the_hook_off() {
        terms.list = TerminalList(emptyList(), emptyList(), hookInstalled = false)
        open()
        compose.setContent { Frame() }
        shoot("list-empty.png")
    }

    /** The link dropped under the list: the turning mark says it comes again (the iPhone's list-reconnecting). */
    // decision: PHN-857, PHN-416
    @Test
    fun the_list_reconnecting() {
        terms.list = SAMPLE
        open()
        phone.link.value = FakePhone.status(LinkPhase.WAITING)
        terms.listSink!!.ended("link_closed", "The link dropped.")
        idle()
        compose.setContent { Frame() }
        shoot("list-reconnecting.png")
    }

    /** New terminal as the iPhone draws it: the places, the Mac's home and its folders, the command empty by default with
     *  the three quick fills (the iPhone's new-plain). */
    // decision: PHN-857
    @Test
    fun new_terminal_with_the_folder_picker() {
        terms.list = SAMPLE
        phone.filesScript += Outcome.Ok(Folder("/Users/sam", "/Users", false, listOf("Desktop", "Documents", "Downloads", "Projects").map {
            FileEntry(it, "/Users/sam/$it", true, false, 0uL, 0L, false)
        }, 4uL, false, 0uL, null))
        open()
        vm.terminal.newTerminal()
        idle()
        compose.setContent { Frame() }
        shoot("new.png")
    }

    /** One session: its bar (title, folder and size, the fit, text size, more), the terminal, and the quick keys. */
    // decision: PHN-857, PHN-416
    @Test
    fun a_session_with_the_quick_keys() {
        attached()
        compose.setContent { Frame() }
        shoot("session.png")
    }

    /** The session's More menu: FERB's own dark panel under the bar (the iPhone's page-menu). */
    // decision: PHN-857, PHN-416
    @Test
    fun the_sessions_menu() {
        attached()
        vm.terminal.toggleMenu()
        idle()
        compose.setContent { Frame() }
        shoot("session-menu.png")
    }

    /** Reconnecting, Mac Width, Ctrl armed and the Draft box open (the iPhone's page-draft). */
    // decision: PHN-857, PHN-416
    @Test
    fun a_session_reconnecting_with_the_draft_box() {
        attached()
        val t = vm.terminal
        t.cycleFit()
        idle()
        t.cycleFit()
        idle()
        t.toggleCtrl()
        t.toggleDraft()
        phone.link.value = FakePhone.status(LinkPhase.WAITING)
        terms.sink!!.ended("link_closed", "The link dropped.")
        idle()
        compose.setContent { Frame() }
        shoot("session-draft.png")
    }

    /** Keys that may not have reached the Mac: the note over the page (the iPhone's page-notice). */
    // decision: PHN-857, PHN-416
    @Test
    fun what_you_typed_may_not_have_arrived() {
        attached()
        terms.sink!!.inputFailed("link_closed", "The link dropped.")
        idle()
        compose.setContent { Frame() }
        shoot("session-input-lost.png")
    }

    /** Close terminal asks first, from a list row's ⋯ (the iPhone's question, words and way in, PHN-416). */
    // decision: HAND-730, PHN-416
    @Test
    fun closing_a_terminal_asks_first() {
        terms.list = SAMPLE.copy(sessions = SAMPLE.sessions.take(1))
        open()
        vm.terminal.askClose("s1")
        idle()
        compose.setContent { Frame() }
        shoot("close.png")
        assertTrue("nothing closes before the Yes", terms.calls.none { it.startsWith("close:") })
    }

    /** The Mac asked for the unlock again and the prompt was cancelled: the way back on the page. */
    // decision: PHN-857
    @Test
    fun the_unlock_asked_again() {
        attached()
        // no window for the prompt (a system sheet over it): the card waits with its button
        vm.windowReady(false)
        terms.sink!!.ended(TerminalApi.FRESH_UNLOCK, "The terminal's unlock ended.")
        idle()
        compose.setContent { Frame() }
        shoot("locked.png")
    }

    /** The iPhone's sample session (FerbDesign TerminalSample) open and drawn at 57 × 42. */
    private fun attached() {
        terms.list = SAMPLE
        open()
        vm.terminal.openSession("s1")
        vm.terminal.surfaceReady(RecordingSurface(), 57, 42)
        idle()
        terms.sink!!.attached(SAMPLE.sessions[0].copy(cols = 57, rows = 42))
        idle()
    }

    /** The banner is drawn only while some terminal can't be reached, and goes when none is left (kb HAND-730). */
    // decision: HAND-730
    @Test
    fun the_banner_is_drawn_only_when_there_are_unwrapped_terminals() {
        open()
        compose.setContent { Frame() }
        compose.waitForIdle()
        compose.onNodeWithTag("terminal-sessions").assertExists()
        compose.onNodeWithTag("terminal-banner").assertDoesNotExist()
        terms.listSink!!.list(terms.list.copy(unwrapped = listOf(FakeTerminals.unwrapped("ttys002", "zsh", "/Users/sam", "Terminal"))))
        idle()
        compose.waitForIdle()
        compose.onNodeWithTag("terminal-banner").assertExists()
        terms.listSink!!.list(terms.list.copy(unwrapped = emptyList()))
        idle()
        compose.waitForIdle()
        compose.onNodeWithTag("terminal-banner").assertDoesNotExist()
        assertTrue(vm.terminal.view.value!!.banner.isEmpty())
    }
}
