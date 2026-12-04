package com.ferb.app

import android.app.Application
import android.os.Looper
import androidx.lifecycle.SavedStateHandle
import androidx.test.core.app.ApplicationProvider
import com.ferb.app.model.LocalFiles
import com.ferb.app.model.Why
import com.ferb.app.terminal.QuickKeys
import com.ferb.app.terminal.TerminalApi
import com.ferb.app.terminal.TerminalFit
import com.ferb.app.terminal.TerminalPage
import com.ferb.core.KeyKind
import com.ferb.core.Outcome
import com.ferb.mobile.FerbException
import com.ferb.mobile.FileEntry
import com.ferb.mobile.Folder
import com.ferb.mobile.LinkPhase
import java.io.File
import java.nio.file.Files
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.setMain
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/**
 * Terminal on the phone (kb HAND-730, PHN-857; T-1367) over a fake library (FakeTerminals, T-1366's §6): the unlock on
 * opening with the fingerprint-only key, the Mac asking for it again and the page carrying on, an older Mac, the banner,
 * the streams in the background and after a drop, typing, pasting, the fit and New terminal.
 */
@OptIn(ExperimentalCoroutinesApi::class)
@RunWith(RobolectricTestRunner::class)
@Config(application = Application::class, sdk = [35])
class TerminalTest {
    private val phone = FakePhone()
    private val terms = FakeTerminals()
    private lateinit var session: Session
    private val signers = ArrayList<FakeSigner>()
    private val whys = ArrayList<Why>()
    private var cancelPrompt = false
    private val root: File = Files.createTempDirectory("ferb-terminal").toFile()

    @Before
    fun setUp() {
        Dispatchers.setMain(UnconfinedTestDispatcher())
        session = Session { 0L }
    }

    @After
    fun tearDown() {
        Dispatchers.resetMain()
        root.deleteRecursively()
    }

    private fun idle() = shadowOf(Looper.getMainLooper()).idle()

    private fun vm(terminals: TerminalApi = terms): FerbViewModel =
        FerbViewModel(phone, session, Prefs(ApplicationProvider.getApplicationContext()), { true }, null, SavedStateHandle(),
            LocalFiles(root) { null }, wait = {}, account = testAccount(), terminals = terminals).also {
            it.prompts = object : Prompts {
                override fun signer(kind: KeyKind, why: Why) = FakeSigner(kind, cancelPrompt).also { s -> signers.add(s); whys.add(why) }
                override suspend fun local() = true
            }
        }

    /** The app unlocked and in front, its window able to show a prompt. */
    private fun opened(): FerbViewModel {
        val vm = vm()
        session.unlocked()
        session.foreground(true)
        vm.windowReady(true)
        idle()
        vm.openTerminal()
        idle()
        return vm
    }

    /** Terminal open on [id]'s terminal, its screen up at 57 × 42 and the Mac's `attached` in. */
    private fun attached(id: String = "s1"): Pair<FerbViewModel, RecordingSurface> {
        val vm = opened()
        vm.terminal.openSession(id)
        val screen = RecordingSurface()
        vm.terminal.surfaceReady(screen, 57, 42)
        idle()
        terms.sink!!.attached(terms.list.sessions.first { it.id == id })
        idle()
        return vm to screen
    }

    // decision: PHN-857, GATE-634
    @Test
    fun opening_terminal_asks_the_fingerprint_only_key_and_opens_it_signed() {
        val vm = opened()
        assertEquals(Sheet.Terminal, vm.sheet.value)
        assertEquals(listOf(Why.TERMINAL), whys)
        assertEquals(KeyKind.STRONG, signers.single().kind)
        assertEquals(listOf("sig-STRONG"), terms.signed)
        // the list as the open gave it, then the Mac's live watch
        assertEquals(listOf("open", "watch"), terms.calls)
        val v = vm.terminal.view.value!!
        assertEquals(terms.list, v.list)
        assertEquals(TerminalPage.List, v.page)
    }

    // decision: PHN-857
    @Test
    fun a_cancelled_prompt_closes_terminal_and_nothing_else_is_asked() {
        cancelPrompt = true
        val vm = opened()
        assertNull(vm.terminal.view.value)
        assertNull(vm.sheet.value)
        assertEquals(listOf("open"), terms.calls)
    }

    // decision: PHN-313
    @Test
    fun a_mac_too_old_for_terminals_hides_terminal_until_it_is_seen_again() {
        terms.openScript += Outcome.Failed(FerbException.Refused("The Mac doesn't know pty.open.", TerminalApi.MAC_OLDER))
        val vm = opened()
        assertNull(vm.terminal.view.value)
        assertNull(vm.sheet.value)
        assertFalse(vm.terminal.available.value)
        assertEquals(R.string.err_mac_older, vm.ui.value.note?.res)
        vm.openTerminal()
        assertEquals("no second open while hidden", 1, terms.calls.count { it == "open" })
        // the Mac out of reach and back (it may have been updated): Terminal is offered again
        phone.link.value = FakePhone.status(LinkPhase.WAITING)
        idle()
        phone.link.value = FakePhone.status()
        idle()
        assertTrue(vm.terminal.available.value)
    }

    // decision: HAND-730
    @Test
    fun the_banner_names_unwrapped_terminals_only_when_there_are_some() {
        val vm = opened()
        assertTrue("none open before the hook: no banner", vm.terminal.view.value!!.banner.isEmpty())
        val two = listOf(FakeTerminals.unwrapped("ttys002", "claude --resume", "/Users/sam/Projects/orchard", "VS Code"),
            FakeTerminals.unwrapped("ttys004", "zsh", "/Users/sam", "Terminal"))
        terms.listSink!!.list(terms.list.copy(unwrapped = two))
        idle()
        assertEquals(two, vm.terminal.view.value!!.banner)
        vm.terminal.dismissBanner()
        assertTrue(vm.terminal.view.value!!.banner.isEmpty())
        // one more opens: only it shows; the ones put away stay away while they are open
        val three = two + FakeTerminals.unwrapped("ttys007", "htop", "/Users/sam", "Ghostty")
        terms.listSink!!.list(terms.list.copy(unwrapped = three))
        idle()
        assertEquals(listOf("ttys007"), vm.terminal.view.value!!.banner.map { it.tty })
        // all reopened on the Mac: none left, no banner
        terms.listSink!!.list(terms.list.copy(unwrapped = emptyList()))
        idle()
        assertTrue(vm.terminal.view.value!!.banner.isEmpty())
    }

    // decision: PHN-857
    @Test
    fun a_session_is_attached_once_its_screen_has_a_size_and_its_frames_reach_the_screen_in_order() {
        val vm = opened()
        vm.terminal.openSession("s1")
        idle()
        assertFalse("no size yet: nothing attached", terms.calls.any { it.startsWith("attach") })
        assertTrue("the list's watch stops for the session", "watch-closed" in terms.calls)
        val screen = RecordingSurface()
        vm.terminal.surfaceReady(screen, 57, 42)
        idle()
        assertEquals("attach:s1:57x42", terms.calls.last())
        val s = terms.sink!!
        s.attached(FakeTerminals.CLAUDE)
        s.output("cmVwbGF5", true)
        s.output("bW9yZQ==", true)
        s.replayed()
        s.output("bGl2ZQ==", false)
        s.reset()
        s.output("YWdhaW4=", true)
        s.replayed()
        idle()
        assertEquals(listOf("reset", "size:0x0", "write:cmVwbGF5", "write:bW9yZQ==", "replayed", "write:bGl2ZQ==", "reset", "write:YWdhaW4=", "replayed"), screen.ops)
        assertTrue(vm.terminal.view.value!!.attached)
    }

    // decision: PHN-857
    @Test
    fun the_mac_asking_for_the_unlock_again_prompts_once_then_attaches_again() {
        val (vm, _) = attached()
        terms.sink!!.inputFailed(TerminalApi.FRESH_UNLOCK, "The terminal's unlock ended.")
        idle()
        // in front with the window able to show it: the prompt came by itself, the Mac opened it, the session is back
        assertEquals(listOf(Why.TERMINAL, Why.TERMINAL), whys)
        assertEquals(2, terms.calls.count { it == "open" })
        assertEquals(2, terms.calls.count { it == "attach:s1:57x42" })
        val v = vm.terminal.view.value!!
        assertFalse(v.needsUnlock)
        assertEquals(TerminalPage.Session("s1"), v.page)
    }

    // decision: PHN-857
    @Test
    fun the_lists_watch_ended_by_the_grant_asks_again_and_watches_again() {
        val vm = opened()
        terms.listSink!!.ended(TerminalApi.FRESH_UNLOCK, "The terminal's unlock ended.")
        idle()
        assertEquals(2, terms.calls.count { it == "open" })
        assertEquals(2, terms.calls.count { it == "watch" })
        assertFalse(vm.terminal.view.value!!.needsUnlock)
    }

    // decision: PHN-857, PHN-615
    @Test
    fun the_unlock_asked_again_waits_for_the_window_and_a_cancelled_prompt_keeps_its_button() {
        val (vm, _) = attached()
        // a system sheet has the window: no prompt yet
        vm.windowReady(false)
        terms.sink!!.ended(TerminalApi.FRESH_UNLOCK, "The terminal's unlock ended.")
        idle()
        assertEquals("never prompted without the window", 1, whys.size)
        assertTrue(vm.terminal.view.value!!.needsUnlock)
        cancelPrompt = true
        vm.windowReady(true)
        idle()
        assertEquals("prompted once the window is his", 2, whys.size)
        assertTrue("cancelled: the Unlock card stays", vm.terminal.view.value!!.needsUnlock)
        assertEquals(1, terms.calls.count { it.startsWith("attach:") })
        // nothing typed goes while it waits
        vm.terminal.type("x")
        assertTrue(terms.inputs.isEmpty())
        // the card's Unlock: the prompt again, and the session is attached again
        cancelPrompt = false
        vm.terminal.unlockAgain()
        idle()
        assertFalse(vm.terminal.view.value!!.needsUnlock)
        assertEquals(2, terms.calls.count { it == "attach:s1:57x42" })
    }

    // decision: PHN-857, PHN-15
    @Test
    fun back_in_front_after_the_grant_idled_out_the_prompt_comes_and_the_session_is_back() {
        val (vm, _) = attached()
        session.foreground(false)
        idle()
        // five idle minutes with no stream: the Mac refuses the attach until the phone's unlock comes again
        terms.attachRefusal = Outcome.Failed(FerbException.NeedsUnlock("The terminal's unlock ended.", TerminalApi.FRESH_UNLOCK))
        session.foreground(true)
        idle()
        assertEquals(2, whys.size)
        assertEquals(2, terms.calls.count { it == "open" })
        assertEquals(listOf("attach:s1:57x42", "attach:s1:57x42", "attach:s1:57x42"), terms.calls.filter { it.startsWith("attach:") })
        assertFalse(vm.terminal.view.value!!.needsUnlock)
    }

    // decision: PHN-857, PHN-15
    @Test
    fun closing_terminal_and_locking_the_app_end_the_macs_grant() {
        val vm = opened()
        vm.terminal.close()
        idle()
        assertNull(vm.sheet.value)
        assertEquals(1, terms.calls.count { it == "leave" })
        vm.openTerminal()
        idle()
        assertEquals(Sheet.Terminal, vm.sheet.value)
        session.lockNow()
        idle()
        assertNull(vm.terminal.view.value)
        assertNull(vm.sheet.value)
        assertEquals(2, terms.calls.count { it == "leave" })
        // another page over it (a question's tap) closes it too
        session.unlocked()
        idle()
        vm.openTerminal()
        idle()
        vm.show(Sheet.Profile)
        idle()
        assertNull(vm.terminal.view.value)
        assertEquals(3, terms.calls.count { it == "leave" })
    }

    // decision: PHN-857
    @Test
    fun the_background_streams_nothing_and_the_front_attaches_again() {
        val (vm, _) = attached()
        session.foreground(false)
        idle()
        assertEquals("attach-closed:s1", terms.calls.last())
        session.foreground(true)
        idle()
        assertEquals("attach:s1:57x42", terms.calls.last())
        assertEquals(TerminalPage.Session("s1"), vm.terminal.view.value!!.page)
        assertEquals("no prompt for coming back while the grant holds", 1, whys.size)
    }

    // decision: PHN-857
    @Test
    fun a_dropped_stream_is_attached_again_once_the_mac_is_reached() {
        val (vm, _) = attached()
        phone.link.value = FakePhone.status(LinkPhase.WAITING)
        terms.sink!!.ended("link_closed", "The link dropped.")
        idle()
        assertTrue(vm.terminal.view.value!!.reconnecting)
        assertEquals(1, terms.calls.count { it == "attach:s1:57x42" })
        phone.link.value = FakePhone.status()
        idle()
        assertEquals(2, terms.calls.count { it == "attach:s1:57x42" })
        terms.sink!!.attached(FakeTerminals.CLAUDE)
        idle()
        assertFalse(vm.terminal.view.value!!.reconnecting)
    }

    /**
     * FERB on the Mac restarts (an update, a crash): the stream ends with the link, no `exited`; the grant went with FERB,
     * so the session is attached again after the unlock; a Mac tab's session comes back with its id within about 5 s,
     * so a `not_found` meanwhile is waited out, and the session is drawn again on the same page (HAND-731).
     */
    // decision: HAND-731, PHN-857
    @Test
    fun a_mac_tabs_session_is_back_on_its_page_after_ferb_restarts() {
        val (vm, screen) = attached()
        phone.link.value = FakePhone.status(LinkPhase.WAITING)
        terms.sink!!.ended("link_closed", "The link dropped.")
        idle()
        // nothing typed goes into the gap
        vm.terminal.type("x")
        assertTrue(terms.inputs.isEmpty())
        val notBack = Outcome.Failed(FerbException.Refused("No such session.", TerminalApi.NOT_FOUND))
        terms.attachScript += Outcome.Failed(FerbException.NeedsUnlock("FERB started again.", TerminalApi.FRESH_UNLOCK))
        terms.attachScript += notBack
        terms.attachScript += notBack
        phone.link.value = FakePhone.status()
        idle()
        // the unlock asked again, then the same id until the tab's session is back (the first, the grant's, two not yet)
        assertEquals(2, whys.size)
        assertEquals(5, terms.calls.count { it == "attach:s1:57x42" })
        assertEquals(TerminalPage.Session("s1"), vm.terminal.view.value!!.page)
        screen.ops.clear()
        terms.sink!!.attached(FakeTerminals.CLAUDE)
        idle()
        assertEquals("reset", screen.ops.first())
        val v = vm.terminal.view.value!!
        assertTrue(v.attached)
        assertFalse(v.reconnecting)
        vm.terminal.type("y")
        assertEquals(listOf("s1" to "y"), terms.inputs)
    }

    // decision: HAND-731
    @Test
    fun a_mac_tab_that_never_comes_back_goes_to_the_list_after_its_tries() {
        val (vm, _) = attached()
        terms.sink!!.ended("link_closed", "The link dropped.")
        repeat(5) { terms.attachScript += Outcome.Failed(FerbException.Refused("No such session.", TerminalApi.NOT_FOUND)) }
        idle()
        // tried again four times (1, 2, 4, 8 s on a real clock), then the list, which no longer has it
        assertEquals(TerminalPage.List, vm.terminal.view.value!!.page)
        assertEquals(1 + 5, terms.calls.count { it == "attach:s1:57x42" })
        assertEquals("watch", terms.calls.last())
    }

    // decision: HAND-731
    @Test
    fun a_phones_own_session_gone_with_ferb_goes_back_to_the_list_at_once() {
        val (vm, _) = attached("s3")
        terms.sink!!.ended("link_closed", "The link dropped.")
        terms.attachScript += Outcome.Failed(FerbException.Refused("No such session.", TerminalApi.NOT_FOUND))
        idle()
        assertEquals(TerminalPage.List, vm.terminal.view.value!!.page)
        assertEquals(2, terms.calls.count { it == "attach:s3:57x42" })
    }

    // decision: HAND-730
    @Test
    fun a_session_that_ends_goes_back_to_the_list() {
        val (vm, _) = attached()
        terms.sink!!.exited(0, "mac")
        idle()
        assertEquals(TerminalPage.List, vm.terminal.view.value!!.page)
        assertEquals("watch", terms.calls.last())
        // one already gone when attached: the list again
        terms.attachRefusal = Outcome.Failed(FerbException.Refused("No such session.", TerminalApi.NOT_FOUND))
        vm.terminal.openSession("s2")
        idle()
        assertEquals("attach:s2:57x42", terms.calls.last { it.startsWith("attach:") })
        assertEquals(TerminalPage.List, vm.terminal.view.value!!.page)
    }

    // decision: PHN-857
    @Test
    fun typing_pasting_and_the_draft_go_as_the_experiment_sent_them() {
        val (vm, screen) = attached()
        val t = vm.terminal
        t.type("l")
        t.type("s")
        // the sticky Ctrl: the next letter is its control character, then Ctrl lets go
        t.toggleCtrl()
        t.type("c")
        assertFalse(t.view.value!!.ctrl)
        // with Ctrl held a key that isn't one letter goes as it is, and Ctrl stays (the experiment's rule)
        t.toggleCtrl()
        t.type("\u001b[A")
        assertTrue(t.view.value!!.ctrl)
        t.type("/")
        assertFalse(t.view.value!!.ctrl)
        assertEquals(listOf("l", "s", "\u0003", "\u001b[A", "/"), terms.inputs.map { it.second })
        // a paste, and the draft's send: one paste with Enter after it (trap 7); an empty draft is Enter
        t.paste("one\ntwo")
        t.sendDraft("fix the failing test")
        t.sendDraft("")
        assertEquals(listOf(Triple("s1", "one\ntwo", false), Triple("s1", "fix the failing test", true)), terms.pastes)
        assertEquals("\r", terms.inputs.last().second)
        assertTrue(screen.ops.count { it == "bottom" } >= 3)
        // the screen's own size: in Auto Fit the session takes it (never a half-laid-out one)
        t.resized(48, 30)
        t.resized(10, 4)
        assertEquals(listOf(Triple("s1", 48, 30)), terms.resizes)
    }

    // decision: PHN-857, PHN-861
    @Test
    fun the_fit_goes_auto_phone_mac_and_mac_width_keeps_the_macs_columns() {
        val (vm, screen) = attached()
        val t = vm.terminal
        screen.ops.clear()
        t.cycleFit()
        idle()
        assertEquals(TerminalFit.PHONE, t.view.value!!.session!!.fit)
        t.cycleFit()
        idle()
        assertEquals(TerminalFit.MAC, t.view.value!!.session!!.fit)
        t.cycleFit()
        idle()
        assertEquals(TerminalFit.AUTO, t.view.value!!.session!!.fit)
        assertEquals(listOf("fit:s1:PHONE", "fit:s1:MAC", "fit:s1:AUTO"), terms.calls.filter { it.startsWith("fit") })
        assertEquals(listOf("size:0x0", "size:120x40", "size:0x0"), screen.ops)
        // the Mac's window changed while in Mac Width: its new columns, and its new rows (a screen with other rows than
        // the Mac's draws Claude Code's lines in the wrong place: the owner's gap, 2026-12-03)
        terms.sink!!.changed(FakeTerminals.CLAUDE.copy(fit = TerminalFit.MAC, cols = 132))
        idle()
        assertEquals("size:132x42", screen.ops.last())
        terms.sink!!.changed(FakeTerminals.CLAUDE.copy(fit = TerminalFit.MAC, cols = 132, rows = 57))
        idle()
        assertEquals("size:132x57", screen.ops.last())
    }

    // decision: PHN-857, PHN-121
    @Test
    fun new_terminal_starts_in_the_folder_shown_with_the_command_or_a_plain_shell() {
        // the Mac's home (asked with no path), then a folder in it
        phone.filesScript += Outcome.Ok(Folder("/Users/sam", "/Users", false,
            listOf(entry("/Users/sam/Projects"), entry("/Users/sam/notes"), FileEntry("todo.txt", "/Users/sam/todo.txt", false, false, 10uL, 0L, false)), 3uL, false, 0uL, null))
        phone.folders["/Users/sam/Projects"] = Folder("/Users/sam/Projects", "/Users/sam", false,
            listOf(entry("/Users/sam/Projects/orchard"), entry("/Users/sam/Projects/tidepool")), 2uL, false, 0uL, null)
        val vm = opened()
        val t = vm.terminal
        t.newTerminal()
        idle()
        var nt = t.view.value!!.newTerminal!!
        // the Mac's home, as ~, and only its folders
        assertEquals("~", nt.folder.shown)
        assertEquals(listOf("Projects", "notes"), nt.folder.folders.map { it.name })
        assertEquals("", nt.command)
        t.browse("/Users/sam/Projects")
        idle()
        nt = t.view.value!!.newTerminal!!
        assertEquals("~/Projects", nt.folder.shown)
        t.setCommand("  claude ")
        t.start(60 to 40)
        idle()
        assertEquals("create:/Users/sam/Projects:claude:60x40", terms.calls.last { it.startsWith("create") })
        assertNull(t.view.value!!.newTerminal)
        assertEquals(TerminalPage.Session("p1"), t.view.value!!.page)
        // a blank command: a plain shell, in the folder the last one started in, at the phone's own size
        t.surfaceReady(RecordingSurface(), 57, 42)
        idle()
        t.toList()
        t.newTerminal()
        idle()
        assertEquals("~/Projects", t.view.value!!.newTerminal!!.folder.shown)
        t.start(60 to 40)
        idle()
        assertEquals("create:/Users/sam/Projects:null:57x42", terms.calls.last { it.startsWith("create") })
    }

    /** A start the Mac refused is said in one line above Start terminal, the sheet staying open (the redesign's "Couldn’t start"). */
    // decision: PHN-857, APP-1192
    @Test
    fun a_refused_start_is_said_above_start_terminal() {
        phone.filesScript += Outcome.Ok(Folder("/Users/sam", "/Users", false, listOf(entry("/Users/sam/Projects")), 1uL, false, 0uL, null))
        val vm = opened()
        val t = vm.terminal
        t.newTerminal()
        idle()
        terms.createRefusal = Outcome.Failed(FerbException.Offline("The Mac can't be reached.", null))
        t.start(60 to 40)
        idle()
        val nt = t.view.value!!.newTerminal!!
        assertEquals(false, nt.starting)
        assertEquals(FerbViewModel.errorNote(FerbException.Offline("The Mac can't be reached.", null)), nt.problem)
        assertNull("not the page's note", t.view.value!!.note)
        t.start(60 to 40)
        idle()
        assertNull(t.view.value!!.newTerminal)
    }

    /** Close terminal asks first (what runs in it stops); only its Yes ends the session, as on the iPhone (PHN-416). */
    // decision: HAND-730, PHN-416
    @Test
    fun closing_a_terminal_asks_first() {
        val (vm, _) = attached()
        val t = vm.terminal
        t.toggleMenu()
        t.askClose()
        idle()
        assertTrue(t.view.value!!.confirmClose)
        assertFalse(t.view.value!!.menu)
        assertFalse("nothing closed before the Yes", terms.calls.any { it.startsWith("close:") })
        // Back (or Cancel) puts the question away and the terminal stays
        t.back()
        assertFalse(t.view.value!!.confirmClose)
        assertEquals(TerminalPage.Session("s1"), t.view.value!!.page)
        t.askClose()
        t.closeSession()
        idle()
        assertEquals("close:s1", terms.calls.last { it.startsWith("close:") })
        assertFalse(t.view.value!!.confirmClose)
        assertEquals(TerminalPage.List, t.view.value!!.page)
    }

    /** A list row's ⋯ asks the same question about that row's session, as the iPhone's does (PHN-416). */
    // decision: HAND-730, PHN-416
    @Test
    fun a_list_rows_more_asks_to_close_that_session() {
        val vm = opened()
        val t = vm.terminal
        t.askClose("s2")
        idle()
        assertTrue(t.view.value!!.confirmClose)
        assertFalse("nothing closed before the Yes", terms.calls.any { it.startsWith("close:") })
        t.cancelClose()
        assertFalse(t.view.value!!.confirmClose)
        assertNull(t.view.value!!.closeId)
        t.askClose("s2")
        t.closeSession()
        idle()
        assertEquals("close:s2", terms.calls.last { it.startsWith("close:") })
        assertFalse(t.view.value!!.confirmClose)
        assertEquals(TerminalPage.List, t.view.value!!.page)
    }

    /** New terminal's places, its command chips (a second tap empties the command) and More folders, as on the iPhone. */
    // decision: PHN-857, PHN-416
    @Test
    fun new_terminal_places_command_chips_and_more_folders() {
        phone.filesScript += Outcome.Ok(Folder("/Users/sam", "/Users", false, listOf(entry("/Users/sam/Desktop")), 1uL, false, 0uL, null))
        phone.folders["~/Desktop"] = Folder("/Users/sam/Desktop", "/Users/sam", false, listOf(entry("/Users/sam/Desktop/FERB")), 2uL, false, 0uL, "p2")
        phone.morePages += Folder("/Users/sam/Desktop", "/Users/sam", false, listOf(entry("/Users/sam/Desktop/garden")), 2uL, false, 1uL, null)
        val vm = opened()
        val t = vm.terminal
        t.newTerminal()
        idle()
        assertEquals("~", t.view.value!!.newTerminal!!.folder.shown)
        t.goTo("~/Desktop")
        idle()
        var f = t.view.value!!.newTerminal!!.folder
        assertEquals("~/Desktop", f.shown)
        assertEquals(listOf("FERB"), f.folders.map { it.name })
        assertEquals("p2", f.next)
        t.moreFolders()
        idle()
        f = t.view.value!!.newTerminal!!.folder
        assertEquals(listOf("FERB", "garden"), f.folders.map { it.name })
        assertNull(f.next)
        t.chooseCommand("claude")
        assertEquals("claude", t.view.value!!.newTerminal!!.command)
        t.chooseCommand("claude")
        assertEquals("", t.view.value!!.newTerminal!!.command)
        t.chooseCommand("codex")
        phone.filesScript += Outcome.Ok(Folder("/Users/sam", "/Users", false, listOf(entry("/Users/sam/Desktop")), 1uL, false, 0uL, null))
        t.goTo("~")
        idle()
        assertEquals("~", t.view.value!!.newTerminal!!.folder.shown)
        t.start(60 to 40)
        idle()
        assertEquals("create:/Users/sam:codex:60x40", terms.calls.last { it.startsWith("create") })
    }

    // decision: PHN-857
    @Test
    fun input_lost_on_the_way_is_said() {
        val (vm, _) = attached()
        terms.sink!!.inputFailed("link_closed", "The link dropped.")
        idle()
        // said above the keys (the redesign's "Typing may be lost") until the next key goes
        assertEquals(true, vm.terminal.view.value!!.inputLost)
        vm.terminal.type("a")
        assertEquals(false, vm.terminal.view.value!!.inputLost)
    }

    // decision: PHN-857
    @Test
    fun the_quick_keys_that_start_the_keyboards_word_over_are_the_experiments() {
        val resets = (QuickKeys.first + QuickKeys.last).filter { QuickKeys.resetsWord(it.bytes) }.map { it.label }
        assertEquals(listOf("Esc", "⇧Tab", "Tab", "Ctrl+C", "↑", "↓", "←", "→", "F2", "Ctrl+D"), resets)
        assertFalse(QuickKeys.resetsWord("\u000f"))
        assertTrue(QuickKeys.resetsWord("\r"))
    }

    // decision: HAND-730
    @Test
    fun a_build_without_terminals_offers_none() {
        val vm = vm(com.ferb.app.terminal.NoTerminals)
        session.unlocked()
        idle()
        assertFalse(vm.terminal.available.value)
        vm.openTerminal()
        idle()
        assertNull(vm.sheet.value)
        assertNull(vm.terminal.view.value)
    }

    /**
     * PHN-682's shape for Terminal's seam too: every call that can wait in the library is `suspend`; the three plain
     * ones only queue (T-1366 §6: "only queue and return at once"), so a key reaches the link without a thread hop.
     */
    // decision: PHN-682
    @Test
    fun everything_of_terminal_that_can_wait_is_a_suspend_function() {
        val plain = setOf("terminalInput", "terminalPaste", "terminalResize")
        val found = TerminalApi::class.java.declaredMethods.filter { m ->
            !m.isSynthetic && m.name != "getAvailable" && m.parameterTypes.lastOrNull() != kotlin.coroutines.Continuation::class.java
        }.map { it.name }.toSet()
        assertEquals(plain, found)
    }

    private fun entry(path: String) = FileEntry(path.substringAfterLast('/'), path, true, false, 0uL, 0L, false)
}
