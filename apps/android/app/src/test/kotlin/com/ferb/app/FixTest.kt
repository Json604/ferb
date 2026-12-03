package com.ferb.app

import android.app.Application
import android.os.Looper
import androidx.lifecycle.SavedStateHandle
import androidx.test.core.app.ApplicationProvider
import com.ferb.app.model.ChatModel
import com.ferb.app.model.ChatRow
import com.ferb.app.model.FixAct
import com.ferb.app.model.FixButton
import com.ferb.app.model.Fixes
import com.ferb.app.model.LocalFiles
import com.ferb.app.model.Resend
import com.ferb.app.model.Why
import com.ferb.core.KeyKind
import com.ferb.core.Outcome
import com.ferb.mobile.AnswerView
import com.ferb.mobile.FerbException
import com.ferb.mobile.Fix
import com.ferb.mobile.Item
import com.ferb.mobile.OlderState
import com.ferb.mobile.OutboxItem
import com.ferb.mobile.OwnerWords
import com.ferb.mobile.PhoneStatus
import com.ferb.mobile.ReplyQuote
import com.ferb.mobile.TranscriptView
import com.ferb.mobile.TurnItem
import java.nio.file.Files
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.TestCoroutineScheduler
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
 * A fix beside what failed (APP-1165): each kind FERB names becomes the phone's own buttons (or none, for a kind this
 * build doesn't know), a failed answer keeps its fix with the request Try again sends, each button does its one call
 * (signed where the Mac asks for it), shows its work and can't fire twice, and a note's fix comes with its words.
 */
@OptIn(ExperimentalCoroutinesApi::class)
@RunWith(RobolectricTestRunner::class)
@Config(application = Application::class, sdk = [35])
class FixTest {
    private val phone = FakePhone()
    private lateinit var session: Session
    private val prefs = Prefs(ApplicationProvider.getApplicationContext())
    private val signers = ArrayList<Pair<FakeSigner, Why>>()
    private var cancelPrompt = false
    private val root = Files.createTempDirectory("ferb-fix").toFile()
    private val scheduler = TestCoroutineScheduler()

    @Before
    fun setUp() {
        Dispatchers.setMain(UnconfinedTestDispatcher(scheduler))
        session = Session { 0L }
        session.unlocked()
        prefs.forgetPairing()
        phone.view = TranscriptView("c1", emptyList(), emptyList(), emptyList(), emptyList(), OlderState.Complete)
    }

    @After
    fun tearDown() {
        Dispatchers.resetMain()
        root.deleteRecursively()
    }

    private fun vm() = FerbViewModel(phone, session, prefs, { true }, null, SavedStateHandle(), LocalFiles(root) { null },
        account = testAccount(), io = Dispatchers.Main).also {
        it.prompts = object : Prompts {
            override fun signer(kind: KeyKind, why: Why) = FakeSigner(kind, cancelPrompt).also { s -> signers += s to why }
            override suspend fun local() = true
        }
    }

    private fun idle() = shadowOf(Looper.getMainLooper()).idle()

    private fun fix(kind: String, label: String = "Do it", retry: Boolean = false, pane: String? = null, runtime: String? = null,
                    role: String? = null, choices: List<String> = emptyList(), labels: List<String> = emptyList(), tab: String? = null,
                    page: String? = null, browser: String? = null, folder: String? = null, pair: Boolean = false) =
        Fix(kind, label, retry, pane, null, runtime, role, choices, labels, tab, page, browser, folder, pair)

    private val quote = ReplyQuote("e0", "reply", false, "What FERB said before")

    // ---- each kind as the phone offers it ------------------------------------------------------------------------

    // decision: APP-1165
    @Test
    fun each_kind_becomes_the_phones_own_buttons() {
        // Try again only where his own request can be sent again
        assertEquals(listOf(FixButton(null, FixAct.Resend)), Fixes.of(fix("retry", "Try Again", retry = true), resend = true)!!.buttons)
        assertNull("a turn FERB started has nothing to send again", Fixes.of(fix("retry", "Try Again", retry = true), resend = false))
        // one button per service to switch to, in FERB's words; Try again after them when the fix offers it
        val switch = Fixes.of(fix("use_runtime_and_continue", "Use Codex", retry = true, runtime = "claude", role = "worker",
            choices = listOf("codex", "anthropic_api"), labels = listOf("Use Codex", "Use the Anthropic API")), resend = true)!!
        assertEquals(listOf(FixButton("Use Codex", FixAct.UseRuntime("codex", "worker")),
            FixButton("Use the Anthropic API", FixAct.UseRuntime("anthropic_api", "worker")), FixButton(null, FixAct.Resend)), switch.buttons)
        assertFalse("a switch acts on the Mac's settings, it opens nothing there", switch.onMac)
        // a choice sends its words as his next message
        assertEquals(listOf(FixButton("Ask Again", FixAct.Send("book the table"))),
            Fixes.of(fix("choose", "Ask Again", choices = listOf("book the table"), labels = listOf("Ask Again")), resend = false)!!.buttons)
        // places on the Mac: a pane, a tab of FERB's Settings, the AI tab for a sign-in or a key; each says it opens there
        val pane = Fixes.of(fix("open_pane", "Allow Screen Recording…", pane = "screen_recording"), resend = true)!!
        assertEquals(listOf(FixButton("Allow Screen Recording…", FixAct.OpenPlace("screen_recording", null, null))), pane.buttons)
        assertTrue(pane.onMac)
        assertEquals(FixAct.OpenPlace(null, "browsers", null),
            Fixes.of(fix("open_ferb_settings", "Open Browsers…", tab = "browsers"), resend = true)!!.buttons.single().act)
        assertEquals(FixAct.OpenPlace(null, "ai", null), Fixes.of(fix("sign_in", "Sign In to Claude", runtime = "claude"), resend = true)!!.buttons.single().act)
        assertEquals(FixAct.OpenPlace(null, "ai", null), Fixes.of(fix("add_key", "Add OpenAI Key…", runtime = "openai_api"), resend = true)!!.buttons.single().act)
        assertEquals(FixAct.OpenBrowser("chrome", "Default", true),
            Fixes.of(fix("open_extension", "Pair Chrome", browser = "chrome", folder = "Default", pair = true), resend = true)!!.buttons.single().act)
        // restarting FERB is the Mac's: no button, the line says so
        val restart = Fixes.of(fix("restart_ferb", "Restart FERB"), resend = true)!!
        assertTrue(restart.buttons.isEmpty() && restart.restartOnMac)
        assertEquals(FixAct.Unlock, Fixes.of(fix("unlock", "Unlock"), resend = false)!!.buttons.single().act)
        assertEquals(FixAct.PairAgain, Fixes.of(fix("pair_again", "Pair Again"), resend = false)!!.buttons.single().act)
        // a kind this build doesn't know draws nothing, not even its Try again; nor does a button with nothing to do
        assertNull(Fixes.of(fix("teleport", "Beam Me Up", retry = true), resend = true))
        assertNull(Fixes.of(fix("open_pane", "Open Settings…"), resend = true))
        assertNull(Fixes.of(fix("open_extension", "Open Chrome", browser = "chrome"), resend = true))
        assertNull(Fixes.of(null, resend = true))
    }

    // ---- a failed answer keeps its fix ---------------------------------------------------------------------------

    private fun turn(entry: String, words: OwnerWords?, answer: AnswerView, from: String = "owner", replyTo: ReplyQuote? = null) =
        Item.Turn(TurnItem(entry = entry, at = 0.0, legacy = false, clientId = null, requestId = "r-$entry", taskId = "t-$entry", from = from,
            taskName = null, status = "failed", statusInferred = false, notice = null, mergedInto = null, question = null, answeredBelow = false,
            answer = answer, card = null, checklist = null, firstReply = null, parts = emptyList(), goal = if (words == null) "Daily check" else null,
            words = words, replyTo = replyTo))

    private fun failed(text: String, f: Fix?) = AnswerView(text, null, "failed", false, emptyList(), null, null, null, null, f)
    private fun words(text: String, files: List<String> = emptyList()) = OwnerWords(text, files, emptyList(), emptyList(), null)

    // decision: APP-1165
    @Test
    fun a_failed_answer_keeps_its_fix_with_the_request_try_again_sends() {
        val retry = fix("restart_ferb", "Restart FERB", retry = true)
        val view = TranscriptView("c1", listOf(
            turn("e1", words("Check my mail"), failed("FERB stopped on your Mac.", retry), replyTo = quote),
            turn("e2", null, failed("The daily check didn't finish.", retry), from = "ferb"),
            turn("e3", words("Send these", files = listOf("/Users/me/a.pdf")), failed("Couldn't send.", retry)),
            // no words of its own: the fix alone is still drawn
            turn("e4", words("Open my notes"), failed("", fix("open_pane", "Allow Accessibility…", pane = "accessibility"))),
        ), emptyList(), emptyList(), emptyList(), OlderState.Complete)
        val answers = ChatModel.rows(view).filterIsInstance<ChatRow.Answer>().associateBy { it.key }
        assertEquals("his words and the message they replied to", Resend("Check my mail", quote), answers["e1:answer"]!!.again)
        assertNull("a turn FERB started: nothing of his to send again", answers["e2:answer"]!!.again)
        assertNull("without its files it would be another request", answers["e3:answer"]!!.again)
        assertEquals("accessibility", (Fixes.of(answers["e4:answer"]!!.ui.fix, true)!!.buttons.single().act as FixAct.OpenPlace).pane)
    }

    // ---- what each button does -------------------------------------------------------------------------------------

    // decision: APP-1165, PHN-698
    @Test
    fun try_again_sends_his_request_as_a_typed_message_goes_and_leaves_the_box_alone() {
        val vm = vm()
        vm.typed("half a thought")
        vm.fix("e1:answer", 0, FixAct.Resend, Resend("Check my mail"))
        idle()
        assertTrue(phone.calls.contains("send:Check my mail"))
        assertEquals("what he is typing stays", "half a thought", vm.draft.value)
        // with the message it replied to
        vm.fix("e2:answer", 0, FixAct.Resend, Resend("And the other one", quote))
        idle()
        assertEquals("And the other one" to emptyList<com.ferb.mobile.Attachment>(), phone.sentWith.last())
        assertEquals(quote, phone.sentQuotes.last())
        // a choice is his next message
        vm.fix("e3:answer", 0, FixAct.Send("book the table"), null)
        idle()
        assertTrue(phone.calls.contains("send:book the table"))
        assertTrue("nothing was asked of the fingerprint", signers.isEmpty())
    }

    // decision: APP-1165, ORCH-715
    @Test
    fun in_the_temporary_chat_try_again_goes_there() {
        val vm = vm()
        vm.toggleTemporary()
        idle()
        vm.typed("still typing")
        vm.fix("e1:answer", 0, FixAct.Resend, Resend("Check my mail", quote))
        idle()
        assertEquals(listOf("Check my mail"), phone.temporarySent)
        assertEquals(quote, phone.temporaryQuotes.last())
        assertFalse("never through the outbox", phone.calls.any { it.startsWith("send:") })
        assertEquals("still typing", vm.draft.value)
    }

    // decision: APP-1165, PHN-112, PHN-133
    @Test
    fun another_service_is_signed_then_his_request_goes_again() {
        val vm = vm()
        vm.fix("e1:answer", 1, FixAct.UseRuntime("codex", "worker"), Resend("Check my mail"))
        idle()
        assertEquals(listOf("use-runtime:codex:worker", "send:Check my mail"), phone.calls.filter { it.startsWith("use-runtime") || it.startsWith("send:") })
        assertEquals(Why.SETTING, signers.single().second)
        // a turn that can't be sent again: the switch alone
        phone.calls.clear()
        vm.fix("e2:answer", 0, FixAct.UseRuntime("claude", "orchestrator"), null)
        idle()
        assertEquals(listOf("use-runtime:claude:orchestrator"), phone.calls.filter { it.startsWith("use-runtime") || it.startsWith("send:") })
        // the prompt closed: nothing changes, nothing is sent, nothing is said
        phone.calls.clear()
        cancelPrompt = true
        vm.fix("e3:answer", 0, FixAct.UseRuntime("codex", "worker"), Resend("Check my mail"))
        idle()
        assertFalse(phone.calls.any { it.startsWith("send:") })
        assertNull(vm.ui.value.note)
    }

    // decision: APP-1165, PHN-117, PHN-655, PHN-656
    @Test
    fun a_place_on_the_mac_opens_signed_shows_its_work_and_fires_once() {
        val vm = vm()
        val gate = CompletableDeferred<Unit>()
        phone.fixGate = gate
        val place = FixAct.OpenPlace("login_items", null, null)
        vm.fix("insomnia", 0, place, null)
        idle()
        assertTrue("the pressed button says it is working at once", "fix:insomnia:0" in vm.ui.value.busy)
        // a second tap while it works is said, never a second call
        vm.fix("insomnia", 0, place, null)
        idle()
        assertEquals(Note(R.string.still_working), vm.ui.value.note)
        gate.complete(Unit)
        idle()
        assertEquals(1, phone.calls.count { it == "open-place:login_items::" })
        assertEquals(Why.OPEN_PLACE, signers.single().second)
        assertTrue("it went: the tick a moment", "fixed:insomnia:0" in vm.ui.value.busy)
        scheduler.advanceTimeBy(FerbViewModel.STOPPED_SHOWN_MS + 100)
        scheduler.runCurrent()
        assertFalse("then the button rests", vm.ui.value.busy.any { it.contains("insomnia") })
        // FERB's Settings, a tab and a page
        vm.fix("e1:answer", 0, FixAct.OpenPlace(null, "phone", "terminal"), null)
        idle()
        assertTrue(phone.calls.contains("open-place::phone:terminal"))
    }

    // decision: APP-1165, PHN-117
    @Test
    fun a_browser_profile_opens_or_pairs_and_the_macs_words_say_why_not() {
        val vm = vm()
        vm.fix("e1:answer", 0, FixAct.OpenBrowser("chrome", "Profile 1", pair = true), null)
        idle()
        assertTrue(phone.calls.contains("open-browser:chrome:Profile 1:true"))
        assertEquals(Why.BROWSER, signers.single().second)
        phone.openBrowserWhy = "Chrome didn't answer."
        vm.fix("e2:answer", 0, FixAct.OpenBrowser("chrome", "Default", pair = false), null)
        idle()
        assertEquals(Note(R.string.err_mac_said, "Chrome didn't answer."), vm.ui.value.note)
    }

    // decision: APP-1165, PHN-112
    @Test
    fun lifting_the_stop_is_signed_and_only_on_his_press() {
        phone.status = PhoneStatus(false, true, true, emptyList(), emptyList(), emptyList(), null, null)
        val vm = vm()
        assertFalse("never by itself", phone.calls.contains("lift-stop"))
        vm.liftStop()
        idle()
        assertTrue(phone.calls.contains("lift-stop"))
        assertEquals(Why.YES, signers.single().second)
        assertEquals(false, vm.ui.value.status?.stopped)
    }

    /**
     * Stop everything's toast: with the Mac in reach it says only that FERB is stopped, beside Let FERB work again, which
     * lifts the stop signed and only on his press, and goes once the stop is lifted; out of reach it keeps the Mac's
     * words and goes by itself.
     */
    // decision: APP-1165, APP-1171, PHN-112
    @Test
    fun stopping_everything_offers_let_ferb_work_again_where_the_phone_can_lift_it() {
        phone.status = PhoneStatus(false, true, true, emptyList(), emptyList(), emptyList(), null, null)
        val vm = vm()
        vm.stopEverything()
        idle()
        val n = vm.ui.value.note!!
        assertEquals(R.string.stop_all_stopped, n.res)
        assertEquals(NoteAction.LiftStop, n.action)
        assertEquals(R.string.mac_lift_stop, n.action!!.label)
        assertFalse("it stays until he presses it", n.lapses)
        assertFalse("never by itself", phone.calls.contains("lift-stop"))
        assertFalse("the stop is on", NoteAction.LiftStop.resolved(vm.ui.value))
        vm.noteAction(n.action!!)
        idle()
        assertNull("the toast goes", vm.ui.value.note)
        assertTrue(phone.calls.contains("lift-stop"))
        assertEquals(Why.YES, signers.single().second)
        assertTrue("lifted: what it was about has ended", NoteAction.LiftStop.resolved(vm.ui.value))
        phone.link.value = FakePhone.status(com.ferb.mobile.LinkPhase.WAITING)
        idle()
        vm.stopEverything()
        idle()
        assertEquals("out of reach: the Mac's words, nothing to press", Note(R.string.stop_all_done), vm.ui.value.note)
        assertTrue(vm.ui.value.note!!.lapses)
    }

    // decision: APP-1165, PHN-401, ORCH-789
    @Test
    fun a_message_the_mac_refused_goes_again_and_the_refused_one_goes() {
        val refused = OutboxItem("o9", "Book it", "2026-01-02T10:00:00+00:00", "failed", null, "ferb_error", true, emptyList(), quote)
        phone.outbox += refused
        val vm = vm()
        vm.retryOutbox(refused)
        idle()
        assertEquals("Book it", phone.sentWith.last().first)
        assertEquals("what it quoted goes with it", quote, phone.sentQuotes.last())
        assertTrue(phone.calls.contains("cancel:o9"))
        assertFalse(phone.outbox.any { it.id == "o9" })
    }

    // ---- a note's fix ----------------------------------------------------------------------------------------------

    // decision: APP-1165, PHN-752, ORCH-789
    @Test
    fun a_notes_fix_comes_with_its_words() {
        assertEquals(NoteAction.Reconnect, FerbViewModel.errorNote(FerbException.Offline("The Mac did not answer (timed out).", "mac_unreachable")).action)
        assertEquals(NoteAction.Unlock, FerbViewModel.errorNote(FerbException.NeedsUnlock("locked", "locked")).action)
        assertEquals(NoteAction.OwnRelay, FerbViewModel.errorNote(FerbException.NeedsBetterPath("shared relay", null)).action)
        assertEquals(NoteAction.PairAgain, Note(R.string.needs_pairing_again).action)
        assertEquals(NoteAction.ScanCode, Note(R.string.needs_fingerprint_update).action)
        assertEquals(NoteAction.AppSettings, Note(R.string.voice_denied).action)
        assertEquals(NoteAction.Notifications(NotifyBlocker.NOTIFICATIONS_OFF), Note(R.string.notify_denied).action)
        assertNull("the Mac's own refusal: nothing to tap", FerbViewModel.errorNote(FerbException.Refused("No.", "ferb_error")).action)
        assertNull("a newer FERB is needed: nothing to tap here", FerbViewModel.errorNote(FerbException.Refused("old", "mac_link_older")).action)
        // the library's own failure: plain words, never its text (ORCH-789)
        val inner = FerbViewModel.errorNote(FerbException.BadReply("expected value at line 1 column 1", null))
        assertEquals(Note(R.string.err_failed), inner)
        assertEquals(Note(R.string.err_failed), FerbViewModel.pairNote("account_mismatch", null))
        // the same words, the same fix, wherever they are said
        assertEquals(Note(R.string.err_offline), Note(R.string.err_offline))
    }

    /**
     * A toast without a button goes by itself; one with a button stays until he presses it, closes it, or what it is
     * about ends: the Mac reached again, its unlock window open, the fingerprint updated, a way other than the shared
     * relay. Try again and the others end only by his press or ×.
     */
    // decision: APP-1171, APP-1165
    @Test
    fun a_toast_with_a_button_stays_until_what_it_is_about_ends() {
        assertTrue("no button: it goes by itself", Note(R.string.stop_all_done).lapses)
        assertFalse(Note(R.string.err_offline).lapses)
        assertFalse(Note(R.string.err_failed, action = NoteAction.TryAgain {}).lapses)
        val away = UiState(link = FakePhone.status(com.ferb.mobile.LinkPhase.CONNECTING))
        val back = UiState(link = FakePhone.status(com.ferb.mobile.LinkPhase.ONLINE))
        assertFalse(NoteAction.Reconnect.resolved(away))
        assertTrue("the Mac is reached again", NoteAction.Reconnect.resolved(back))
        assertFalse(NoteAction.OwnRelay.resolved(UiState(link = FakePhone.status(path = com.ferb.mobile.LinkPath.PUBLIC_RELAY))))
        assertTrue(NoteAction.OwnRelay.resolved(back))
        assertFalse(NoteAction.Unlock.resolved(UiState(status = PhoneStatus(true, false, false, emptyList(), emptyList(), emptyList(), null))))
        assertTrue(NoteAction.Unlock.resolved(UiState(status = PhoneStatus(false, true, false, emptyList(), emptyList(), emptyList(), null))))
        val changed = com.ferb.core.KeyHealth(com.ferb.core.KeyState.OK, com.ferb.core.KeyState.OK, com.ferb.core.KeyState.GONE, strongOnMac = true)
        assertFalse(NoteAction.ScanCode.resolved(UiState(keys = changed)))
        assertTrue(NoteAction.ScanCode.resolved(UiState(keys = com.ferb.core.KeyHealth(com.ferb.core.KeyState.OK, com.ferb.core.KeyState.OK, com.ferb.core.KeyState.OK))))
        assertFalse("Try again ends only by his press or ×", NoteAction.TryAgain {}.resolved(back))
        assertFalse(NoteAction.PairAgain.resolved(back))
    }

    // decision: APP-1165, PHN-752
    @Test
    fun a_notes_button_runs_its_fix_and_the_toast_goes() {
        val vm = vm()
        phone.temporaryRefusal = Outcome.Failed(FerbException.Refused("not now", null))
        vm.toggleTemporary()
        idle()
        val n = vm.ui.value.note!!
        assertEquals(R.string.temporary_start_failed, n.res)
        phone.temporaryRefusal = null
        vm.noteAction(n.action!!)
        idle()
        assertNull("the toast goes", vm.ui.value.note)
        assertEquals("its Try again made the same call once more", 2, phone.calls.count { it == "temporary:true" })
        // out of reach: the same words, and their button dials the link now
        phone.temporaryRefusal = Outcome.Failed(FerbException.Offline("The Mac did not answer.", "mac_unreachable"))
        vm.toggleTemporary()
        idle()
        assertEquals(Note(R.string.temporary_end_failed, action = NoteAction.Reconnect), vm.ui.value.note)
        vm.noteAction(vm.ui.value.note!!.action!!)
        idle()
        assertTrue("the link dials now", phone.calls.contains("retry-link"))
        phone.temporaryRefusal = null
        vm.noteAction(NoteAction.OwnRelay)
        assertEquals(Sheet.OwnRelay, vm.sheet.value)
        vm.noteAction(NoteAction.PairAgain)
        assertEquals("pairing again asks first", Sheet.Forget, vm.sheet.value)
    }
}
