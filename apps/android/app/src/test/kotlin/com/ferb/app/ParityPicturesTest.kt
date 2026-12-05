package com.ferb.app

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.size
import androidx.compose.ui.unit.dp
import com.ferb.design.screens.paddingOverBottom
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.lifecycle.SavedStateHandle
import androidx.test.core.app.ApplicationProvider
import com.ferb.app.model.ChatRow
import com.ferb.app.model.LocalFiles
import com.ferb.app.model.Question
import com.ferb.app.model.Request
import com.ferb.app.model.RunTask
import com.ferb.app.model.RunningUi
import com.ferb.app.ui.Host
import com.ferb.app.ui.Main
import com.ferb.app.ui.Sheets
import com.ferb.core.KeyHealth
import com.ferb.core.KeyState
import com.ferb.design.Phone
import com.ferb.design.components.MarkKind
import com.ferb.design.components.PhoneTab
import com.ferb.design.components.PlanPart
import com.ferb.design.components.StopStage
import com.ferb.design.components.WorkWords
import com.ferb.design.preview.labMoment
import com.ferb.design.screens.LabAndroidChrome
import com.ferb.design.screens.PhoneInsets
import com.ferb.design.screens.PhoneScreen
import com.ferb.design.sky.SkyMoment
import com.ferb.mobile.FileEntry
import com.ferb.mobile.Folder
import com.ferb.mobile.LinkPhase
import com.ferb.mobile.QuestionNeeds
import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * The redesign's states that only the two phones' parity sheet draws (T-1369), with the lab's sample words, and the
 * Stop that asks first (phonemore.sheet.task, phonemore.live), which is checked every run. The pictures are written
 * only when FERB_PARITY_DIR is set ([ParityPictures]); the picture-only tests are skipped without it.
 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w412dp-h1000dp-port-mdpi")
class ParityPicturesTest {
    @get:Rule val compose = createComposeRule()

    private val phone = FakePhone()
    private val vm by lazy {
        FerbViewModel(phone, Session { 0L }.also { it.unlocked() }, Prefs(ApplicationProvider.getApplicationContext()), { true }, null, SavedStateHandle(),
            LocalFiles(java.nio.file.Files.createTempDirectory("ferb-parity").toFile()) { null }, account = testAccount(), terminals = FakeTerminals())
    }
    private val host = object : Host {
        override fun stayConnected(on: Boolean) {}
        override fun blockScreenshots(on: Boolean) {}
        override fun askNotifications() {}
        override fun pickFiles(forChat: Boolean) {}
        override fun handOut(key: String, file: File, name: String, share: Boolean) {}
    }
    private val base = UiState(gate = Gate.MAIN, link = FakePhone.status(), keys = KeyHealth(KeyState.OK, KeyState.OK, KeyState.OK))
    private val noon = labMoment(12.5)
    private val night = labMoment(22.5)

    @Composable
    private fun Frame(moment: SkyMoment, ui: UiState, tab: PhoneTab = PhoneTab.CHAT, sheet: Sheet? = null) {
        Box(Modifier.size(Phone.frameWidth, Phone.frameHeight).testTag("phone")) {
            PhoneScreen(moment, insets = PhoneInsets.Lab, glide = false, season = false, sheet = {
                Sheets(vm, ui, sheet, PhoneInsets.Lab, host)
                LabAndroidChrome()
            }) { Main(vm, ui, tab, home = false, PhoneInsets.Lab, moment, host) }
        }
    }

    private fun save(name: String) {
        compose.mainClock.autoAdvance = false
        repeat(20) { compose.mainClock.advanceTimeByFrame() }
        ParityPictures.save(compose, name)
        compose.mainClock.autoAdvance = true
    }

    private fun pictures() = assumeTrue("parity pictures only when FERB_PARITY_DIR is set", ParityPictures.on)

    // ---- the request (re.phone.request) ------------------------------------------------------------------------

    private val ask = "Find a table for four on Thursday at 8, near the office, and book it."
    private val table = Request("o1", "t-1", "A table for Thursday", "working", "needs_you", true)
    private fun rows(done: Int, total: Int) = listOf(
        ChatRow.Owner("o1", ask, emptyList(), null),
        ChatRow.Task("o1:checklist", "t-1", "A table for Thursday", done, total, (0 until total).map { i ->
            PlanPart(if (i < done) MarkKind.DONE else if (i == done) MarkKind.RUNNING else MarkKind.WAITING, "Step ${i + 1}")
        }),
    )
    // the money card as FERB.app draws it (engine/fixtures/question-cards "money"), with the lab's words
    private val hold = QuestionCards.like("money", mapOf("approval_id" to "ap-1", "task_id" to "t-1", "summary" to "Hold the table with your Everyday card?",
        "detail" to "Nothing is charged unless you don’t turn up. Yes covers only this booking.", "exact" to "Lantern Kitchen · Thu 10 Dec, 8 PM · Everyday card",
        "labels" to listOf("Hold it", "Find another place"), "picture_problem" to null), "A table for Thursday")
        // a card hold is money: the Mac's status says its Yes needs the fingerprint (PHN-417)
        .copy(needs = QuestionNeeds(true, true, false, true, "ch-1", null, false))
    private val running = RunningUi(WorkWords.of(1, 0, 0), true,
        listOf(RunTask("e1", "t-1", "A table for Thursday", "Comparing three places near the office", false, false)))

    /** Yes pressed: it says "Sending your answer…" with the spinner until the Mac has it, the others dimmed. */
    // decision: APP-1161
    @Test
    fun the_request_while_its_answer_is_on_its_way() {
        pictures()
        vm.prompts = object : Prompts {
            override fun signer(kind: com.ferb.core.KeyKind, why: com.ferb.app.model.Why) = FakeSigner(kind)
            override suspend fun local() = true
        }
        phone.heldAnswer = kotlinx.coroutines.CompletableDeferred()
        compose.setContent { Frame(noon, base.copy(rows = rows(1, 4), requests = mapOf("o1" to table), questions = listOf(hold))) }
        compose.onNodeWithText("Hold it", useUnmergedTree = true).performClick()
        compose.waitForIdle()
        compose.onNodeWithText("Sending your answer…", useUnmergedTree = true).assertExists()
        save("re.phone.request--answering")
        phone.heldAnswer!!.complete(Unit)
    }

    // decision: APP-1161
    @Test
    fun the_request_once_answered_keeps_what_he_said_a_moment() {
        pictures()
        val routine = hold.copy(needs = QuestionNeeds(true, false, false, false, null, null, false), capability = "owner.ask")
        var ui by mutableStateOf(base.copy(rows = rows(1, 4), requests = mapOf("o1" to table), questions = listOf(routine)))
        compose.setContent { Frame(noon, ui) }
        compose.onNodeWithText("Hold it", useUnmergedTree = true).performClick()
        ui = ui.copy(questions = emptyList(), requests = mapOf("o1" to table.copy(live = "working")))
        compose.waitForIdle()
        save("re.phone.request--answered")
    }

    // decision: APP-1161
    @Test
    fun the_composer_s_stop_while_ferb_works() {
        pictures()
        compose.setContent {
            Frame(noon, base.copy(rows = rows(1, 4), requests = mapOf("o1" to table.copy(live = "working")), running = running))
        }
        save("phonechat.composer--stop")
    }

    // decision: APP-1161, PHN-733
    @Test
    fun a_request_in_parts_paused() {
        pictures()
        val parts = listOf(
            PlanPart(MarkKind.DONE, "Find venues near London", display = "done", key = "p1:a"),
            PlanPart(MarkKind.WAITING, "Check the 14th", "Paused until you’re back", display = "paused"),
            PlanPart(MarkKind.WAITING, "Send Maya the best three", "Waiting for Check the 14th", display = "waiting"),
        )
        val rows = listOf(ChatRow.Owner("p1", "Plan the offsite for the 14th and send Maya the options", emptyList(), null),
            ChatRow.Task("p1:card", "t-2", "Plan the offsite", 1, 3, parts))
        compose.setContent { Frame(noon, base.copy(rows = rows, requests = mapOf("p1" to Request("p1", "t-2", "Plan the offsite", "working", "paused", true)))) }
        save("re.phone.parts--paused")
    }

    // ---- the toast (phonechat.toasts) ------------------------------------------------------------------------------

    private val chat = listOf(ChatRow.Owner("w1", "What’s the weather like on Saturday?", emptyList(), null),
        ChatRow.Ferb("w2", "Dry and bright, 14° at noon. A light wind from the west after 3."))

    // decision: APP-1161
    @Test
    fun a_done_note_has_the_tick_and_a_problem_the_red_dot() {
        compose.setContent { Frame(noon, base.copy(rows = chat, conversation = "c1", note = Note(R.string.fingerprint_done))) }
        compose.onNodeWithTag("note-done", useUnmergedTree = true).assertExists()
        if (ParityPictures.on) save("phonechat.toasts--done")
    }

    // decision: APP-1161
    @Test
    fun a_problem_note_has_the_red_dot() {
        compose.setContent { Frame(night, base.copy(rows = chat, conversation = "c1", note = Note(R.string.pair_unreachable))) }
        compose.onNodeWithTag("note-problem", useUnmergedTree = true).assertExists()
        if (ParityPictures.on) save("phonechat.toasts--problem")
    }

    // ---- the Mac tab (phonemore.mac) -------------------------------------------------------------------------------

    // decision: APP-1161, PHN-750
    @Test
    fun the_mac_while_connecting_and_out_of_reach() {
        pictures()
        var ui by mutableStateOf(base.copy(link = FakePhone.status(LinkPhase.CONNECTING), conversation = "c1"))
        compose.setContent { Frame(noon, ui, tab = PhoneTab.MAC) }
        save("phonemore.mac--connecting")
        ui = base.copy(link = FakePhone.status(LinkPhase.IDLE), conversation = "c1", linkLost = true)
        compose.waitForIdle()
        save("phonemore.mac--cant-be-reached")
    }

    // ---- Stop asks first (phonemore.sheet.task, phonemore.live) ----------------------------------------------------

    /** The short view's Stop asks first in the sheet itself; only Stop task stops the task (the redesign's phonemore.sheet.task). */
    // decision: APP-1161, PHN-125
    @Test
    fun the_short_view_s_stop_asks_first() {
        var ui by mutableStateOf(base.copy(rows = rows(1, 4), requests = mapOf("o1" to table.copy(live = "working")), running = running,
            work = com.ferb.app.model.Work(emptyList(), listOf(com.ferb.app.model.WorkItem(MarkKind.RUNNING, "A table for Thursday",
                "Comparing three places near the office", 1 to 4, taskId = "t-1")), emptyList())))
        compose.setContent { Frame(noon, ui, sheet = Sheet.Task("t-1")) }
        if (ParityPictures.on) save("phonemore.sheet.task--running")
        compose.onNodeWithTag("stop").performClick()
        compose.onNodeWithText("Stop this task? What FERB found so far stays in the chat.", useUnmergedTree = true).assertExists()
        assertTrue("Stop alone stops nothing", phone.calls.none { it.startsWith("stop") })
        if (ParityPictures.on) save("phonemore.sheet.task--stop-are-you-sure")
        compose.onNodeWithText("Keep going", useUnmergedTree = true).performClick()
        compose.onNodeWithTag("stop").assertExists()
        compose.onNodeWithTag("stop").performClick()
        compose.onNodeWithTag("stop-task").performClick()
        compose.waitForIdle()
        assertEquals(listOf("stop:t-1"), phone.calls.filter { it.startsWith("stop") })
        if (ParityPictures.on) {
            ui = ui.copy(busy = setOf("stop:t-1"))
            compose.waitForIdle()
            save("phonemore.sheet.task--stopping")
        }
    }

    // decision: APP-1161, PHN-454
    @Test
    fun watch_live_s_stop_asks_first() {
        pictures()
        val bitmap = android.graphics.Bitmap.createBitmap(320, 200, android.graphics.Bitmap.Config.ARGB_8888).apply {
            android.graphics.Canvas(this).drawColor(android.graphics.Color.rgb(236, 239, 243))
        }
        val view = com.ferb.app.model.LiveView("t-1", bitmap, "working", "Comparing the tariff on octopus.energy with last year’s bill")
        var stage by mutableStateOf(StopStage.IDLE)
        compose.setContent {
            Box(Modifier.size(Phone.frameWidth, Phone.frameHeight).testTag("phone")) {
                PhoneScreen(night, insets = PhoneInsets.Lab, glide = false, sheet = {
                    com.ferb.app.ui.LivePage(view, PhoneInsets.Lab, {}, {}, null, stage = stage, onAsk = {})
                    LabAndroidChrome()
                }) { Main(vm, base.copy(rows = chat), PhoneTab.CHAT, home = false, PhoneInsets.Lab, night, host) }
            }
        }
        save("phonemore.live--watching")
        stage = StopStage.ASKING
        compose.waitForIdle()
        save("phonemore.live--stop-are-you-sure")
    }

    // ---- sheets (phonemore.sheet.*) --------------------------------------------------------------------------------

    // decision: APP-1161
    @Test
    fun the_sheets() {
        pictures()
        var sheet by mutableStateOf<Sheet?>(Sheet.Notifications)
        compose.setContent { Frame(noon, base.copy(rows = chat, conversation = "c1"), tab = PhoneTab.MAC, sheet = sheet) }
        save("phonemore.sheet.notifications--resting")
        sheet = Sheet.TypeCode
        compose.waitForIdle()
        save("phonemore.sheet.pairing--type-code")
        sheet = Sheet.Insomnia
        compose.waitForIdle()
        save("phonemore.sheet.insomnia--asking")
    }

    // ---- files (phonemore.files.folder) ----------------------------------------------------------------------------

    // decision: APP-1161, PHN-750
    @Test
    fun a_folder_before_its_list_and_a_file_opening() {
        pictures()
        val docs = Folder("~/Documents", "~", false, listOf(
            FileEntry("Flat", "~/Documents/Flat", true, false, 0u, 0, false),
            FileEntry("Lease agreement (signed).pdf", "~/Documents/Lease agreement (signed).pdf", false, false, 1_100_000u, 1_767_348_000, false),
            FileEntry("Budget 2026.numbers", "~/Documents/Budget 2026.numbers", false, false, 96_000u, 1_767_348_000, false),
        ), 3u, false, 0u, null)
        // Documents opening from the places: its page at once, rows in their shape (the lab's "Loading")
        var ui by mutableStateOf(base.copy(files = FilesUi(loading = "~/Documents")))
        compose.setContent { Frame(noon, ui, tab = PhoneTab.FILES) }
        compose.onNodeWithTag("folder-loading").assertExists()
        save("phonemore.files.folder--before-the-list")
        vm.transfers.setForTest(listOf(com.ferb.app.model.Transfer("f1", com.ferb.app.model.Way.FETCH, "Lease agreement (signed).pdf", "/x/l",
            "~/Documents/Lease agreement (signed).pdf", 200_000, 1_100_000, com.ferb.app.model.Phase.RUNNING)))
        ui = base.copy(files = FilesUi(folder = docs))
        compose.waitForIdle()
        save("phonemore.files.folder--fetching-a-file")
    }

    // ---- Silk, the voice in the composer (the owner's listening shape, 2026-12-03) ----------------------------------

    private fun voiceScreen(time: Double, words: String, mic: com.ferb.design.components.MicState = com.ferb.design.components.MicState.LISTENING) = compose.setContent {
        Box(Modifier.size(Phone.frameWidth, Phone.frameHeight).testTag("phone")) {
            PhoneScreen(night, insets = PhoneInsets.Lab, glide = false, sheet = { LabAndroidChrome() }) {
                androidx.compose.foundation.layout.Column(Modifier.fillMaxSize()) {
                    com.ferb.design.components.TopBar(PhoneTab.CHAT)
                    androidx.compose.foundation.layout.Spacer(Modifier.weight(1f))
                    com.ferb.design.components.PhoneComposer(
                        Modifier.paddingOverBottom(PhoneInsets.Lab, 8.dp, start = 12.dp, end = 12.dp),
                        placeholder = "Ask anything…", typed = words, onValueChange = {}, listening = mic != com.ferb.design.components.MicState.IDLE,
                        listeningText = "Listening…", mic = mic,
                        voice = com.ferb.design.voice.SpokenSample.signal(time), onMic = {},
                        micLabel = if (mic == com.ferb.design.components.MicState.IDLE) "Start talking" else "Stop talking",
                    )
                }
            }
        }
    }

    // decision: APP-1161, PHN-643
    @Test
    fun the_voice_in_the_composer() {
        pictures()
        voiceScreen(0.5, "")
        save("phonechat.voice--listening")
    }

    /** Tap to talk (kb PHN-899): the microphone before the tap; listening, its button is the cross, Silk behind the words. */
    // decision: PHN-899
    @Test
    fun the_composer_before_listening() {
        pictures()
        voiceScreen(0.5, "", com.ferb.design.components.MicState.IDLE)
        save("tap.phone--idle")
        compose.onNodeWithTag("mic").assertExists()
    }

    // decision: PHN-899
    @Test
    fun the_composer_while_listening_shows_the_cross() {
        pictures()
        val t = com.ferb.design.voice.SpokenSample.VOWEL
        voiceScreen(t, com.ferb.design.voice.SpokenSample.heard(t))
        save("tap.phone--listening-with-the-cross")
        compose.onNodeWithTag("mic-stop").assertExists()
    }

    // decision: APP-1161, PHN-643
    @Test
    fun the_voice_in_the_composer_with_words() {
        pictures()
        val t = com.ferb.design.voice.SpokenSample.VOWEL
        voiceScreen(t, com.ferb.design.voice.SpokenSample.heard(t))
        save("voice.phone--in-the-composer")
    }
}
