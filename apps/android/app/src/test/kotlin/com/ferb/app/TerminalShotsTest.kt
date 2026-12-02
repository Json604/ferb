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
 * Terminal as the owner sees it (kb HAND-730, PHN-857), goldens in app/src/test/screenshots/terminal: the Mac tab's
 * row, the list with the banner of unwrapped terminals, the list with none, New terminal, one session's terminal with
 * the quick keys, and the unlock asked again. The terminal itself is xterm.js in a WebView, which Robolectric doesn't
 * draw: its area is the page's black here (the phone draws the session there).
 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w412dp-h1000dp-port-mdpi")
class TerminalShotsTest {
    @get:Rule val compose = createComposeRule()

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
    }

    /** The Mac tab with Terminal among its rows, above Stop everything (the entry point; hidden for an older Mac). */
    // decision: PHN-857
    @Test
    fun the_mac_tab_offers_terminal() {
        compose.setContent { Frame(sheet = null, hour = 12.5) }
        shoot("mac-row.png")
    }

    /** The list: the banner (only because two terminals were open before the hook), Mac tabs and a phone's session. */
    // decision: HAND-730, PHN-857
    @Test
    fun the_list_with_the_banner_of_terminals_opened_before() {
        terms.list = terms.list.copy(unwrapped = listOf(
            FakeTerminals.unwrapped("ttys002", "claude --resume", "/Users/sam/Projects/orchard", "VS Code"),
            FakeTerminals.unwrapped("ttys004", "zsh", "/Users/sam", "Terminal"),
        ))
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

    /** New terminal: the Mac's home and its folders, the command blank by default with the three quick fills. */
    // decision: PHN-857
    @Test
    fun new_terminal_with_the_folder_picker() {
        phone.filesScript += Outcome.Ok(Folder("/Users/sam", "/Users", false, listOf("Desktop", "Documents", "notes", "Projects").map {
            FileEntry(it, "/Users/sam/$it", true, false, 0uL, 0L, false)
        }, 4uL, false, 0uL, null))
        open()
        vm.terminal.newTerminal()
        idle()
        compose.setContent { Frame() }
        shoot("new.png")
    }

    /** One session: its bar (program, folder and size, the fit, text size, more), the terminal, and the quick keys. */
    // decision: PHN-857
    @Test
    fun a_session_with_the_quick_keys() {
        open()
        vm.terminal.openSession("s1")
        vm.terminal.surfaceReady(RecordingSurface(), 57, 42)
        idle()
        terms.sink!!.attached(FakeTerminals.CLAUDE)
        idle()
        compose.setContent { Frame() }
        shoot("session.png")
    }

    /** The Mac asked for the unlock again and the prompt was cancelled: the way back on the page. */
    // decision: PHN-857
    @Test
    fun the_unlock_asked_again() {
        open()
        vm.terminal.openSession("s1")
        vm.terminal.surfaceReady(RecordingSurface(), 57, 42)
        idle()
        terms.sink!!.attached(FakeTerminals.CLAUDE)
        idle()
        // no window for the prompt (a system sheet over it): the card waits with its button
        vm.windowReady(false)
        terms.sink!!.ended(TerminalApi.FRESH_UNLOCK, "The terminal's unlock ended.")
        idle()
        compose.setContent { Frame() }
        shoot("locked.png")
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
