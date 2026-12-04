package com.ferb.app

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.click
import androidx.lifecycle.SavedStateHandle
import androidx.test.core.app.ApplicationProvider
import com.ferb.app.model.AnswerUi
import com.ferb.app.model.ChatRow
import com.ferb.app.model.LocalFiles
import com.ferb.app.model.Question
import com.ferb.app.model.Request
import com.ferb.app.ui.Host
import com.ferb.app.ui.Main
import com.ferb.app.ui.Sheets
import com.ferb.core.KeyHealth
import com.ferb.core.KeyState
import com.ferb.design.Phone
import com.ferb.design.components.MarkKind
import com.ferb.design.components.PartNote
import com.ferb.design.components.PartTone
import com.ferb.design.components.PhoneTab
import com.ferb.design.components.PlanPart
import com.ferb.design.components.plainBlocks
import com.ferb.design.preview.labMoment
import com.ferb.design.screens.LabAndroidChrome
import com.ferb.design.screens.PhoneInsets
import com.ferb.design.screens.PhoneScreen
import com.ferb.design.sky.SkyMoment
import com.ferb.mobile.QuestionNeeds
import com.github.takahirom.roborazzi.RoborazziOptions
import com.github.takahirom.roborazzi.captureRoboImage
import java.io.File
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * The owner's redesign as the app draws it (kb APP-1161, T-1369), state by state with the lab's own sample words
 * (~/Desktop/ferb-ui-redesign, the phone exhibits named in each test), so each picture is held beside the lab's for the
 * owner's check. Goldens in src/test/screenshots/lab (`:app:recordRoborazziDebug` rewrites them).
 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w412dp-h1000dp-port-mdpi")
class LabCompareShotsTest {
    @get:Rule val compose = createComposeRule()

    private val phone = FakePhone()
    private val vm by lazy {
        FerbViewModel(phone, Session { 0L }, Prefs(ApplicationProvider.getApplicationContext()), { true }, null, SavedStateHandle(),
            LocalFiles(java.nio.file.Files.createTempDirectory("ferb-lab").toFile()) { null }, account = testAccount(), terminals = FakeTerminals(),
            // the fake Mac answers at once: on the main thread, so a busy suite can't starve the pictures' answers
            io = kotlinx.coroutines.Dispatchers.Main)
    }
    private val host = object : Host {
        override fun stayConnected(on: Boolean) {}
        override fun blockScreenshots(on: Boolean) {}
        override fun askNotifications() {}
        override fun pickFiles(forChat: Boolean) {}
        override fun handOut(key: String, file: File, name: String, share: Boolean) {}
    }
    private val base = UiState(gate = Gate.MAIN, link = FakePhone.status(), keys = KeyHealth(KeyState.OK, KeyState.OK, KeyState.OK))
    private val options = RoborazziOptions(compareOptions = RoborazziOptions.CompareOptions(changeThreshold = 0.001f))

    @Composable
    private fun Frame(moment: SkyMoment, ui: UiState, tab: PhoneTab = PhoneTab.CHAT, sheet: Sheet? = null, home: Boolean = false) {
        Box(Modifier.size(Phone.frameWidth, Phone.frameHeight).testTag("phone")) {
            // the season still (its own clock would never let the test go idle)
            PhoneScreen(moment, insets = PhoneInsets.Lab, glide = false, season = home, seasonTime = 4.0, sheet = {
                Sheets(vm, ui, sheet, PhoneInsets.Lab, host)
                LabAndroidChrome()
            }) { Main(vm, ui, tab, home = home, PhoneInsets.Lab, moment, host) }
        }
    }

    private fun shoot(name: String) {
        compose.mainClock.autoAdvance = false
        compose.mainClock.advanceTimeByFrame()
        compose.onNodeWithTag("phone").captureRoboImage("src/test/screenshots/lab/$name.png", roborazziOptions = options)
        ParityPictures.shot(compose, name)
    }

    private val noon = labMoment(12.5)
    private val night = labMoment(22.5)

    // ---- re.phone.request: one request, one slip ----------------------------------------------------------------

    private val ask = "Find a table for four on Thursday at 8, near the office, and book it."
    private val table = Request("o1", "t-1", "A table for Thursday", "working", "working", true)

    private fun requestRows(line: String?, done: Int, total: Int) = listOfNotNull(
        ChatRow.Owner("o1", ask, emptyList(), null),
        ChatRow.Task("o1:checklist", "t-1", "A table for Thursday", done, total, (0 until total).map { i ->
            PlanPart(if (i < done) MarkKind.DONE else if (i == done) MarkKind.RUNNING else MarkKind.WAITING, "Step ${i + 1}")
        }),
        line?.let { ChatRow.Line("o1:line", it, live = true) },
    )

    // the money card as FERB.app draws it (engine/fixtures/question-cards "money"), with the lab's words
    private val hold = QuestionCards.like("money", mapOf("approval_id" to "ap-1", "task_id" to "t-1", "summary" to "Hold the table with your Everyday card?",
        "detail" to "Nothing is charged unless you don’t turn up. Yes covers only this booking.", "exact" to "Lantern Kitchen · Thu 10 Dec, 8 PM · Everyday card",
        "labels" to listOf("Hold it", "Find another place"), "picture_problem" to null), "A table for Thursday")
        // a card hold is money: the Mac's status says its Yes needs the fingerprint (PHN-417)
        .copy(needs = QuestionNeeds(true, true, false, true, "ch-1", null, false))

    // decision: APP-1161
    @Test
    fun request_working() {
        compose.setContent {
            Frame(noon, base.copy(rows = requestRows("Comparing three places near the office", 1, 4), requests = mapOf("o1" to table),
                running = com.ferb.app.model.RunningModel.of(null)))
        }
        shoot("request-working-noon")
    }

    // decision: APP-1161, PHN-417, ORCH-321
    @Test
    fun request_needs_you_on_the_composer() {
        compose.setContent {
            Frame(noon, base.copy(rows = requestRows(null, 1, 4), requests = mapOf("o1" to table.copy(live = "needs_you")), questions = listOf(hold)))
        }
        shoot("request-needs-you-noon")
    }

    // decision: APP-1161, PHN-417
    @Test
    fun request_needs_you_at_night() {
        compose.setContent {
            Frame(night, base.copy(rows = requestRows(null, 1, 4), requests = mapOf("o1" to table.copy(live = "needs_you")), questions = listOf(hold)))
        }
        shoot("request-needs-you-night")
    }

    // decision: APP-1161, APP-1192, APP-1185
    @Test
    fun request_done() {
        val answer = AnswerUi(true, plainBlocks("Booked Lantern Kitchen for Thursday at 8 PM, a table for four under your name."),
            "Booked Lantern Kitchen", null, emptyList(), emptyList(),
            listOf("tablemap.example", "cityeats.example", "reviews.example", "lanternkitchen.example"), emptyList(), emptyList(), emptyList(), emptyList(), null)
        val rows = listOf(
            ChatRow.Owner("o1", ask, emptyList(), null),
            ChatRow.Task("o1:checklist", "t-1", "A table for Thursday", 4, 4, emptyList()),
            ChatRow.Answer("o1:answer", answer),
        )
        compose.setContent { Frame(noon, base.copy(rows = rows, requests = mapOf("o1" to table.copy(status = "done", live = null)))) }
        // ended well: the slip's head is its title alone, no tick (the owner, 2026-12-04: "i dont want it anywhere")
        compose.onAllNodes(androidx.compose.ui.test.hasContentDescription("Done"), useUnmergedTree = true).assertCountEquals(0)
        shoot("request-done-noon")
    }

    // ---- re.phone.parts: a request in parts ----------------------------------------------------------------------

    private val offsite = "Plan the offsite for the 14th and send Maya the options"

    private fun partsRows(parts: List<PlanPart>, done: Int) = listOf(
        ChatRow.Owner("p1", offsite, emptyList(), null),
        ChatRow.Task("p1:card", "t-2", "Plan the offsite", done, parts.size, parts),
    )

    // decision: APP-1161, PHN-737, PHN-733
    @Test
    fun parts_running() {
        val parts = listOf(
            PlanPart(MarkKind.DONE, "Find venues near London", rich = plainBlocks("Three fit twelve people with a day room: Hartwell House, The Grove, Coworth Park."),
                display = "done", key = "p1:a"),
            PlanPart(MarkKind.RUNNING, "Check the 14th", "Asking Hartwell House for the 14th", display = "running"),
            PlanPart(MarkKind.WAITING, "Send Maya the best three", "Waiting for Check the 14th", display = "waiting"),
        )
        compose.setContent {
            Frame(noon, base.copy(rows = partsRows(parts, 1), requests = mapOf("p1" to Request("p1", "t-2", "Plan the offsite", "working", "working", true))))
        }
        shoot("parts-running-noon")
    }

    // decision: APP-1161, ORCH-613, APP-977
    @Test
    fun parts_one_couldnt_one_stopped() {
        val parts = listOf(
            PlanPart(MarkKind.FAILED, "Move the screenshots", "Couldn’t do it: the folder is protected. Allow FERB in Privacy & Security, then try again.",
                tone = PartTone.RED, display = "failed"),
            PlanPart(MarkKind.FAILED, "Empty the old downloads", "Stopped by you.", display = "stopped"),
            PlanPart(MarkKind.DONE, "Sort the PDFs", rich = plainBlocks("12 PDFs moved to Documents/PDFs."), display = "done", key = "p1:c"),
        )
        val rows = listOf(
            ChatRow.Owner("p1", "Tidy my Desktop", emptyList(), null),
            ChatRow.Task("p1:card", "t-2", "Tidy the Desktop", 1, 3, parts),
            ChatRow.Line("p1:status", "1 of 3 done · 1 couldn’t · 1 stopped by you", small = true),
        )
        compose.setContent {
            Frame(labMoment(17.2), base.copy(rows = rows, requests = mapOf("p1" to Request("p1", "t-2", "Tidy the Desktop", "done", null, true))))
        }
        shoot("parts-a-part-couldnt-golden")
    }

    // decision: APP-1161, PHN-773, APP-977
    @Test
    fun parts_delivered_with_parts_not_done() {
        val parts = listOf(
            PlanPart(MarkKind.DONE, "Cancel the magazine", rich = plainBlocks("Cancelled from next month."), display = "done", key = "g:a"),
            PlanPart(MarkKind.DONE, "Cancel the gym", rich = plainBlocks("I drafted the letter; the gym only cancels in person or by post."),
                notes = listOf(PartNote("the letter still needs your signature.", "Not done: ", PartTone.AMBER)), display = "gaps", key = "g:b"),
        )
        val rows = listOf(
            ChatRow.Owner("g1", "Cancel my gym and the magazine", emptyList(), null),
            ChatRow.Task("g1:card", "t-3", "Cancel the subscriptions", 2, 2, parts),
            ChatRow.Line("g1:status", "Delivered, with parts not done", small = true, amber = true),
        )
        compose.setContent {
            Frame(night, base.copy(rows = rows, requests = mapOf("g1" to Request("g1", "t-3", "Cancel the subscriptions", "done_with_gaps", null, true))))
        }
        shoot("parts-delivered-with-gaps-night")
    }

    // ---- phonechat.question.*: questions on the composer ---------------------------------------------------------

    // decision: APP-1161, GATE-585, PHN-417
    @Test
    fun question_terminal_asks_for_the_fingerprint() {
        // the terminal card as FERB.app draws it (engine/fixtures/question-cards "terminal"): GATE-585's note under its buttons
        val q = QuestionCards.question(QuestionCards.cases.first { it["name"] == "terminal" })
            .copy(needs = QuestionNeeds(true, true, false, true, "ch-1", null, false))
        val rows = listOf(ChatRow.Owner("u1", "Update Firefox and then open the project file", emptyList(), null))
        compose.setContent { Frame(noon, base.copy(rows = rows, questions = listOf(q))) }
        shoot("question-terminal-noon")
    }

    // decision: APP-1161, PHN-110, PHN-502
    @Test
    fun question_private_code() {
        val q = Question("ap-3", null, null, "The 6-digit code the site just sent to your phone.", null, "owner_login_code", null,
            emptyList(), emptyList(), true, needs = QuestionNeeds(true, true, true, false, "ch-1", null, false))
        val rows = listOf(ChatRow.Owner("u1", "Check my course assignments", emptyList(), null))
        compose.setContent { Frame(night, base.copy(rows = rows, questions = listOf(q))) }
        shoot("question-private-code-night")
    }

    // ---- re.phone.home: Home is the day --------------------------------------------------------------------------

    private val runTable = com.ferb.app.model.WorkItem(MarkKind.RUNNING, "A table for Thursday", "Comparing three places near the office", 1 to 4)
    private val runReport = com.ferb.app.model.WorkItem(MarkKind.RUNNING, "The Q3 report to Maya", "Making the two charts", 0 to 3)
    private val runLease = com.ferb.app.model.WorkItem(MarkKind.RUNNING, "A summary of the lease", "Reading page 9 of 12", 2 to 5)
    // what came back is the thing it gave (contract e3 §2, PH-G1): a payment shows its amount
    private val backBill = com.ferb.app.model.WorkItem(MarkKind.DONE, "Electricity paid", "$84.20 to Northgrid",
        thing = com.ferb.mobile.Thing("receipt", null, "$84.20", null, null))
    private val backBrief = com.ferb.app.model.WorkItem(MarkKind.DONE, "Morning brief", "Three lines today",
        thing = com.ferb.mobile.Thing("brief", null, null, null, null))
    private val backBackup = com.ferb.app.model.WorkItem(MarkKind.DONE, "Thesis folder backed up", "On the external drive",
        thing = com.ferb.mobile.Thing("brief", null, null, null, null))

    // decision: APP-1161, PHN-864
    @Test
    fun home_busy() {
        val work = com.ferb.app.model.Work(emptyList(), listOf(runTable, runReport, runLease), emptyList())
        compose.setContent { Frame(noon, base.copy(work = work, away = listOf(backBill), conversation = "c1"), home = true) }
        shoot("home-busy-noon")
    }

    // decision: APP-1161, PHN-417, ORCH-321
    @Test
    fun home_needs_you_answered_in_place() {
        val work = com.ferb.app.model.Work(emptyList(), listOf(runReport), emptyList())
        compose.setContent { Frame(labMoment(17.2), base.copy(work = work, away = listOf(backBill), questions = listOf(hold), conversation = "c1"), home = true) }
        shoot("home-needs-you-golden")
    }

    /** Home's card answers with its buttons only (the lab's re.phone.home): no typed field, no Send; a tap opens it in the chat. */
    // decision: APP-1161, PHN-770
    @Test
    fun home_question_opens_in_the_chat() {
        compose.setContent { Frame(noon, base.copy(questions = listOf(hold), conversation = "c1"), home = true) }
        compose.onNodeWithTag("home-question").assertExists()
        org.junit.Assert.assertTrue("no Send on Home's card",
            compose.onAllNodesWithText("Send", useUnmergedTree = true).fetchSemanticsNodes().isEmpty())
        org.junit.Assert.assertTrue("no typed field on Home's card",
            compose.onAllNodesWithText("Or tell FERB what to do instead…", useUnmergedTree = true).fetchSemanticsNodes().isEmpty())
        compose.onNodeWithTag("home-question").performTouchInput { click(androidx.compose.ui.geometry.Offset(width / 2f, 30f)) }
        compose.waitForIdle()
        org.junit.Assert.assertEquals(PhoneTab.CHAT, vm.tab.value)
        org.junit.Assert.assertTrue("the chat opens (Home leaves)", vm.earlier.value)
    }

    // decision: APP-1161
    @Test
    fun home_quiet_morning() {
        compose.setContent { Frame(labMoment(8.5), base.copy(away = listOf(backBrief, backBackup), conversation = "c1"), home = true) }
        shoot("home-quiet-morning")
    }

    // decision: APP-1161, PHN-628
    @Test
    fun home_loading() {
        compose.setContent { Frame(noon, base.copy(link = FakePhone.status(com.ferb.mobile.LinkPhase.CONNECTING)), home = true) }
        shoot("home-loading-noon")
    }

    // decision: APP-1161, PHN-416
    @Test
    fun home_seasons_keep_to_the_empty_sky() {
        compose.setContent { Frame(labMoment(8.5), base.copy(away = listOf(backBackup), conversation = "c1"), home = true) }
        shoot("home-seasons-morning")
    }

    // ---- phone.topbar, phonemore.tasks, phonemore.mac: the tabs ----------------------------------------------------

    // decision: PHN-801, PHN-825, APP-1161
    @Test
    fun tasks_three_groups() {
        val work = com.ferb.app.model.Work(
            listOf(com.ferb.app.model.WorkItem(MarkKind.ASKING, "Pay the electricity bill", "Asks before paying $84.20 to Northgrid Energy", approvalId = "ap-9")),
            listOf(com.ferb.app.model.WorkItem(MarkKind.RUNNING, "Compare standing desks", "Comparing price and delivery", 1 to 3),
                com.ferb.app.model.WorkItem(MarkKind.RUNNING, "Book a table for Friday", "Checking times for four at 8 PM", 2 to 4)),
            listOf(com.ferb.app.model.WorkItem(MarkKind.DONE, "Back up the thesis folder", "Copied to the external drive"),
                com.ferb.app.model.WorkItem(MarkKind.FAILED, "Download the October invoice",
                    "The site asked for a code sent by text, and none arrived. Ask again when your phone can get texts, or download it from the billing page yourself.")),
        )
        compose.setContent { Frame(noon, base.copy(work = work, conversation = "c1"), tab = PhoneTab.TASKS) }
        shoot("tasks-three-groups-noon")
    }

    // decision: PHN-418, APP-1161
    @Test
    fun mac_connected_directly() {
        compose.setContent { Frame(noon, base.copy(conversation = "c1"), tab = PhoneTab.MAC) }
        shoot("mac-direct-noon")
    }

    // decision: PHN-418, PHN-444, APP-1161
    @Test
    fun mac_on_the_shared_relay() {
        val relay = FakePhone.status(path = com.ferb.mobile.LinkPath.PUBLIC_RELAY)
        compose.setContent { Frame(night, base.copy(link = relay, conversation = "c1"), tab = PhoneTab.MAC) }
        shoot("mac-shared-relay-night")
    }

    // decision: PHN-801, PHN-845, APP-1161
    @Test
    fun this_phone_sheet() {
        compose.setContent { Frame(noon, base.copy(conversation = "c1"), tab = PhoneTab.MAC, sheet = Sheet.Profile) }
        shoot("sheet-this-phone-noon")
    }

    // decision: APP-1161
    @Test
    fun stop_everything_sheet() {
        compose.setContent { Frame(noon, base.copy(conversation = "c1"), tab = PhoneTab.MAC, sheet = Sheet.StopAll) }
        shoot("sheet-stop-everything-noon")
    }

    // ---- re.given on the phone: what he gives FERB, as the things they are ----------------------------------------

    /** A picture's bytes as the Mac sends them (a small PNG of one colour). */
    private fun picture(argb: Int): ByteArray {
        val b = android.graphics.Bitmap.createBitmap(48, 32, android.graphics.Bitmap.Config.ARGB_8888)
        b.eraseColor(argb)
        return java.io.ByteArrayOutputStream().also { b.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, it) }.toByteArray()
    }

    // decision: APP-1189, PHN-868
    @Test
    fun given_things_sent() {
        val paths = listOf("/Users/o/Desktop/room one.jpg", "/Users/o/Desktop/room two.jpg", "/Users/o/Desktop/Site visit.pdf",
            "/Users/o/Desktop/old notes.txt")
        phone.things = mapOf(
            paths[0] to com.ferb.mobile.GivenThing(paths[0], "room one.jpg", "picture", 812_000uL, null, false, false),
            paths[1] to com.ferb.mobile.GivenThing(paths[1], "room two.jpg", "picture", 904_000uL, null, false, false),
            paths[2] to com.ferb.mobile.GivenThing(paths[2], "Site visit.pdf", "document", 2_100_000uL, 12u, false, false),
            paths[3] to com.ferb.mobile.GivenThing(paths[3], "old notes.txt", "", 0uL, null, false, true),
        )
        phone.pictures = mapOf(paths[0] to picture(0xFF8FA9C4.toInt()), paths[1] to picture(0xFFC9B48A.toInt()))
        val rows = listOf(ChatRow.Owner("o1", "Everything from the site visit. Which room fits twelve?", paths.map { it.substringAfterLast('/') },
            null, paths = paths))
        compose.setContent { Frame(noon, base.copy(rows = rows)) }
        // the row asks the Mac as it is drawn
        compose.waitUntil(5_000) { vm.givenPictures.value.size == 2 }
        shoot("given-things-sent-noon")
        org.junit.Assert.assertEquals(listOf("things:4", "picture", "picture"), phone.calls.filter { it.startsWith("things") || it == "picture" })
    }

    // ---- phonechat: the chat's parts ---------------------------------------------------------------------------

    // decision: APP-1161
    @Test
    fun owner_message_on_its_way() {
        val rows = listOf(
            ChatRow.Owner("w1", "What’s the weather like on Saturday?", emptyList(), null),
            ChatRow.Ferb("w2", "Dry and bright, 14° at noon. A light wind from the west after 3."),
            ChatRow.Outbox("o:1", com.ferb.mobile.OutboxItem("1", "Then book the 10 am tennis court at the park for Saturday", "2026-01-02T10:00:00+00:00", "sending", null, null, false, emptyList())),
        )
        compose.setContent { Frame(noon, base.copy(rows = rows, conversation = "c1")) }
        shoot("owner-on-its-way-noon")
    }

    // decision: APP-1105, APP-1152, APP-1161
    @Test
    fun an_alert_toast() {
        val rows = listOf(ChatRow.Owner("w1", "What’s the weather like on Saturday?", emptyList(), null),
            ChatRow.Ferb("w2", "Dry and bright, 14° at noon. A light wind from the west after 3."))
        val alert = com.ferb.mobile.StatusAlert("a1", "Your Mac is getting warm. FERB slowed its live pictures.", null)
        compose.setContent { Frame(night, base.copy(rows = rows, conversation = "c1", alerts = listOf(alert), alert = alert, alertCount = 1)) }
        shoot("toast-alert-night")
    }

    // decision: APP-1161, GATE-635, T-1346
    @Test
    fun question_a_routine_check() {
        // the link card as FERB.app draws it (engine/fixtures/question-cards "link")
        val q = QuestionCards.question(QuestionCards.cases.first { it["name"] == "link" })
        val rows = listOf(ChatRow.Owner("u1", "Start the report from Ana’s template", emptyList(), null))
        compose.setContent { Frame(noon, base.copy(rows = rows, questions = listOf(q))) }
        shoot("question-yes-or-no-noon")
    }

    // decision: APP-1161, PHN-725
    @Test
    fun the_work_row_while_the_slip_is_out_of_sight() {
        val rows = listOf(ChatRow.Owner("r1", "Research standing desks under $500 and add the best to my basket", emptyList(), null),
            ChatRow.Ferb("r2", "On it. I’ll compare three shops on price and delivery."))
        val running = com.ferb.app.model.RunningUi(com.ferb.design.components.WorkWords.of(1, 0, 0), true,
            listOf(com.ferb.app.model.RunTask("e9", "t-9", "Standing desks", "Comparing price and delivery", false, false)))
        compose.setContent { Frame(night, base.copy(rows = rows, conversation = "c1", running = running)) }
        shoot("workrow-one-task-night")
    }
}
