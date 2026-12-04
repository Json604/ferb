package com.ferb.app

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.unit.dp
import androidx.lifecycle.SavedStateHandle
import androidx.test.core.app.ApplicationProvider
import com.ferb.app.model.ChatRow
import com.ferb.app.model.LocalFiles
import com.ferb.app.model.Question
import com.ferb.app.ui.Host
import com.ferb.app.ui.Main
import com.ferb.app.ui.Sheets
import com.ferb.core.KeyHealth
import com.ferb.core.KeyState
import com.ferb.design.Phone
import com.ferb.design.components.PhoneTab
import com.ferb.design.components.SecretCard
import com.ferb.design.components.SecretPhase
import com.ferb.design.preview.labMoment
import com.ferb.design.screens.LabAndroidChrome
import com.ferb.design.screens.PhoneInsets
import com.ferb.design.screens.PhoneScreen
import com.ferb.design.sky.SkyMoment
import com.ferb.mobile.MemoryReview
import com.ferb.mobile.QuestionNeeds
import com.ferb.mobile.ReviewButton
import com.ferb.mobile.ReviewGroup
import com.ferb.mobile.ReviewItem
import com.ferb.mobile.ReviewPart
import java.io.File
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * FERB's questions as the app draws them, state by state with the lab's own sample words (~/Desktop/ferb-ui-redesign:
 * phonechat.question.*, phonechat.secret, re.phone.home's Needs you), each written under the lab's picture name into
 * FERB_PARITY_DIR to be held beside the lab's (kb APP-1192). No goldens: without the variable nothing is written.
 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w412dp-h1000dp-port-mdpi")
class LabQuestionShotsTest {
    @get:Rule val compose = createComposeRule()

    private val phone = FakePhone()
    private val vm by lazy {
        FerbViewModel(phone, Session { 0L }, Prefs(ApplicationProvider.getApplicationContext()), { true }, null, SavedStateHandle(),
            LocalFiles(java.nio.file.Files.createTempDirectory("ferb-lab-q").toFile()) { null }, account = testAccount(), terminals = FakeTerminals())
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
    private val golden = labMoment(17.2)

    @Composable
    private fun Frame(moment: SkyMoment, ui: UiState, home: Boolean = false) {
        Box(Modifier.size(Phone.frameWidth, Phone.frameHeight).testTag("phone")) {
            PhoneScreen(moment, insets = PhoneInsets.Lab, glide = false, season = home, seasonTime = 4.0, sheet = {
                Sheets(vm, ui, null, PhoneInsets.Lab, host)
                LabAndroidChrome()
            }) { Main(vm, ui, PhoneTab.CHAT, home = home, PhoneInsets.Lab, moment, host) }
        }
    }

    private fun shoot(name: String) {
        compose.waitForIdle()
        compose.mainClock.autoAdvance = false
        compose.mainClock.advanceTimeByFrame()
        ParityPictures.save(compose, name)
    }

    private fun owner(words: String) = listOf(ChatRow.Owner("u1", words, emptyList(), null))

    private val fingerprint = QuestionNeeds(true, true, false, true, "ch-1", null, false)

    // phonechat.question.play: Pay $24.00 to Blue Bottle (the money card, FERB.app's lines, the lab's words)
    private val pay = QuestionCards.like("money", mapOf("approval_id" to "ap-1", "task_id" to "t-1", "summary" to "Pay $24.00 to Blue Bottle?",
        "detail" to "FERB couldn’t capture the payment page. Money leaves your account. Yes covers only this payment.",
        "exact" to "$24.00 → bluebottle.example", "labels" to listOf("Pay $24.00", "Don’t pay"), "picture_problem" to null), "Order coffee")
        .copy(needs = fingerprint)

    // decision: APP-1192, PHN-417
    @Test
    fun play_arrives() {
        compose.setContent { Frame(noon, base.copy(rows = owner("Order my usual from Blue Bottle for pickup at 9"), questions = listOf(pay))) }
        shoot("phonechat.question.play--arrives")
    }

    // decision: APP-1192
    @Test
    fun play_sending() {
        // the press really goes (the docked box reads what is on its way from the view model): held on its way. A routine
        // Yes here, so no fingerprint prompt is needed in the test; the money card's own prompt is the same press.
        phone.heldAnswer = kotlinx.coroutines.CompletableDeferred()
        vm.prompts = object : Prompts {
            override fun signer(kind: com.ferb.core.KeyKind, why: com.ferb.app.model.Why) = FakeSigner(kind)
            override suspend fun local() = true
        }
        val q = pay.copy(needs = QuestionNeeds(true, false, false, false, null, null, false))
        compose.setContent { Frame(noon, base.copy(rows = owner("Order my usual from Blue Bottle for pickup at 9"), questions = listOf(q))) }
        compose.onNodeWithText("Pay $24.00", useUnmergedTree = true).performClick()
        shoot("phonechat.question.play--sending-your-answer")
    }

    /** Pressed, then the Mac has it (the question leaves its list): the amber lets go and one line keeps what he said. */
    // decision: APP-1192
    @Test
    fun play_answered() {
        val ui = mutableStateOf(base.copy(rows = owner("Order my usual from Blue Bottle for pickup at 9"), questions = listOf(pay)))
        compose.setContent { Frame(noon, ui.value) }
        compose.onNodeWithText("Pay $24.00", useUnmergedTree = true).performClick()
        ui.value = ui.value.copy(questions = emptyList())
        shoot("phonechat.question.play--answered")
    }

    // decision: APP-1192, GATE-225
    @Test
    fun multiple_choice() {
        val q = QuestionCards.like("choices", mapOf("approval_id" to "ap-2", "task_id" to "t-2", "summary" to "Which size should I order?",
            "reason" to "Which size should I order?"), "Order the running jacket")
        compose.setContent { Frame(noon, base.copy(rows = owner("Order the running jacket in my basket"), questions = listOf(q))) }
        shoot("phonechat.question.choose--multiple-choice")
    }

    // decision: APP-1192
    @Test
    fun only_on_the_mac() {
        val q = QuestionCards.like("sink", mapOf("approval_id" to "ap-3", "task_id" to "t-3", "summary" to "Delete the old project backups?",
            "detail" to "34 GB in Backups/2023. They can’t be brought back.", "exact" to "~/Backups/2023  (214 folders)",
            "labels" to listOf("Delete them", "Keep them")), "Clear some space")
            .copy(needs = QuestionNeeds(false, true, false, true, null, "On the Mac.", false))
        compose.setContent { Frame(noon, base.copy(rows = owner("Clear some space on my Mac"), questions = listOf(q))) }
        shoot("phonechat.question.more--only-on-the-mac")
    }

    // decision: APP-1192, MEM-486
    @Test
    fun review_list() {
        val keep = listOf(ReviewButton("approve", "Keep"), ReviewButton("decline", "Remove"))
        phone.memoryReview = MemoryReview(listOf(
            ReviewPart("always_on", "Keep these in mind all the time?", "", listOf(ReviewGroup("", listOf(
                ReviewItem("a1", "You work from home on Mondays and Fridays", "", keep),
                ReviewItem("a2", "You prefer trains to flying in the UK", "", keep),
            ), emptyList())), keep, emptyList()),
            ReviewPart("still_true", "Are these still true?", "From older chats", listOf(ReviewGroup("", listOf(
                ReviewItem("s1", "Your gym is on Market Street", "Last mentioned in March", emptyList()),
                ReviewItem("s2", "You take your coffee with oat milk", "", emptyList()),
            ), emptyList())), listOf(ReviewButton("yes", "Yes"), ReviewButton("no", "No")), emptyList()),
        ), 4uL, listOf(ReviewButton("approve", "Approve all"), ReviewButton("decline", "Decline all")), "Approve {n}", "Untick anything that isn’t right.")
        val q = ReviewData.question.copy(shown = ReviewData.shown.copy(why = "Untick anything that isn’t right."))
        compose.setContent { Frame(noon, base.copy(rows = owner("Bring in what ChatGPT knows about me"), questions = listOf(q))) }
        compose.waitForIdle()
        shoot("phonechat.question.more--review-list")
        vm.toggleReview("a2")
        shoot("phonechat.question.more--review-list-one-unticked")
    }

    // decision: APP-1192
    @Test
    fun evidence_open() {
        val q = QuestionCards.like("evidence", mapOf("approval_id" to "ap-4", "task_id" to "t-4"), "Email Sam the slides")
        compose.setContent { Frame(night, base.copy(rows = owner("Email Sam the slides for Thursday"), questions = listOf(q))) }
        shoot("phonechat.question.more--evidence-closed")
        compose.onNodeWithText("App-use evidence", useUnmergedTree = true).performClick()
        compose.mainClock.autoAdvance = true
        shoot("phonechat.question.more--evidence")
    }

    /** The words held back (a locked phone, PHN-126) or not in yet: the box says what it waits for. */
    // decision: APP-1192, PHN-126
    @Test
    fun before_it_is_known() {
        val q = Question("ap-5", null, null, "", null, "owner_question", null, emptyList(), emptyList(), false,
            needs = QuestionNeeds(true, false, false, false, null, null, false), held = true)
        compose.setContent { Frame(noon, base.copy(rows = owner("Update Firefox and then open the project file"), questions = listOf(q))) }
        shoot("phonechat.question.more--before-it-is-known")
    }

    /** The saved secret while the phone's own prompt is up (the lab's Face ID, the fingerprint on Android). */
    // decision: APP-1192, GATE-634
    @Test
    fun secret_asking() {
        compose.setContent {
            Box(Modifier.size(Phone.frameWidth, Phone.frameHeight).testTag("phone")) {
                PhoneScreen(noon, insets = PhoneInsets.Lab, glide = false, sheet = { LabAndroidChrome() }) {
                    Column(Modifier.fillMaxSize().padding(16.dp), verticalArrangement = androidx.compose.foundation.layout.Arrangement.Center) {
                        androidx.compose.runtime.CompositionLocalProvider(com.ferb.design.components.LocalOnFerb provides true) {
                            SecretCard("Studio Wi-Fi", "studio-5g", SecretPhase.Kept, 0L, asking = true)
                        }
                    }
                }
            }
        }
        shoot("phonechat.secret--asking-for-face-id")
    }

    // ---- re.phone.home: Needs you -------------------------------------------------------------------------------

    private val hold = QuestionCards.like("money", mapOf("approval_id" to "ap-6", "task_id" to "t-6", "summary" to "Hold the table with your Everyday card?",
        "detail" to "Nothing is charged unless you don’t turn up. Yes covers only this booking.", "exact" to "Lantern Kitchen · Thu 10 Dec, 8 PM · Everyday card",
        "labels" to listOf("Hold it", "Find another place"), "picture_problem" to null), "A table for Thursday")
        .copy(needs = fingerprint, progress = listOf("Holding it", ""))
    private val second = QuestionCards.like("link", mapOf("approval_id" to "ap-7", "task_id" to "t-7"), "Start the report")
    private val runReport = com.ferb.app.model.WorkItem(com.ferb.design.components.MarkKind.RUNNING, "The Q3 report to Maya", "Making the two charts", 0 to 3)
    private val backBill = com.ferb.app.model.WorkItem(com.ferb.design.components.MarkKind.DONE, "Electricity paid", "$84.20 to Northgrid")

    // decision: APP-1192, PHN-417
    @Test
    fun home_answered_in_place() {
        val work = com.ferb.app.model.Work(emptyList(), listOf(runReport), emptyList())
        compose.setContent {
            Frame(golden, base.copy(work = work, away = listOf(backBill), questions = listOf(hold), conversation = "c1", busy = setOf("answer:ap-6")), home = true)
        }
        shoot("re.phone.home--needs-you-holding-it")
    }

    // decision: APP-1192
    @Test
    fun home_two_questions() {
        val work = com.ferb.app.model.Work(emptyList(), listOf(runReport), emptyList())
        compose.setContent {
            Frame(golden, base.copy(work = work, away = listOf(backBill), questions = listOf(hold, second), conversation = "c1"), home = true)
        }
        shoot("re.phone.home--two-questions")
    }
}
