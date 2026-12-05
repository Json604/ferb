package com.ferb.app

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.click
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextReplacement
import org.junit.Assert.assertEquals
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
        ParityPictures.save(compose, "phonechat.question.yesno--yes-asks-for-face-id")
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

    // ---- e3 §10-11: what he gave, pictures in FERB's answer, a booking --------------------------------------------

    private fun given(kind: String, path: String? = null, name: String? = null, fileKind: String? = null, size: Long? = null,
                      start: Int? = null, end: Int? = null, lines: Int? = null, site: String? = null, url: String? = null) =
        com.ferb.mobile.GivenItem(kind, path, name, fileKind, name?.substringAfterLast('.'), size, null, false,
            start?.toUInt(), end?.toUInt(), lines?.toUInt(), site, url)

    private val brief = ChatRow.Ferb("f0", "Decide today: sign the lease by 5, and pick Tuesday or Wednesday for the supplier.")
    private val menu = "https://lanternkitchen.example/menus/autumn"

    // decision: APP-1197
    @Test
    fun given_a_link_sent() {
        val text = "$menu\nWhat time do they close on Thursdays?"
        phone.linkPages = mapOf(menu to page(menu))
        val rows = listOf(brief, ChatRow.Owner("o1", text, emptyList(), null,
            given = listOf(given("link", start = 0, end = menu.length, site = "lanternkitchen.example", url = menu))))
        compose.setContent { Frame(night, base.copy(rows = rows)) }
        compose.waitUntil(5_000) { vm.linkPages.value[menu]?.page != null }
        compose.onNodeWithText("What time do they close on Thursdays?").assertExists()
        shoot("given-a-link-night")
        ParityPictures.save(compose, "re.phone.given--a-link")
    }

    // decision: APP-1197
    @Test
    fun given_a_long_paste_sent() {
        val paste = "Hi all, a few notes before Thursday: the venue changed and we still need a projector.\n" +
            (2..48).joinToString("\n") { "Line $it of the notes" }
        val text = "$paste\n\nTurn this into three lines for Sam."
        val rows = listOf(brief, ChatRow.Owner("o1", text, emptyList(), null,
            given = listOf(given("paste", start = 0, end = paste.length, lines = 48))))
        compose.setContent { Frame(night, base.copy(rows = rows)) }
        compose.onNodeWithText("Turn this into three lines for Sam.").assertExists()
        shoot("given-a-long-paste-night")
        ParityPictures.save(compose, "re.phone.given--a-long-paste")
    }

    // decision: APP-1189, APP-1197
    @Test
    fun given_several_things_sent() {
        val paths = listOf("/Users/o/Desktop/Lease agreement.pdf", "/Users/o/Desktop/front.jpg")
        phone.things = mapOf(paths[1] to com.ferb.mobile.GivenThing(paths[1], "front.jpg", "picture", 812_000uL, null, false, false))
        phone.pictures = mapOf(paths[1] to picture(0xFF8FA9C4.toInt()))
        phone.linkPages = mapOf(menu to page(menu))
        val words = "Book this place for Thursday at 8 and check the lease allows a sign outside."
        val text = "$menu $words"
        val rows = listOf(brief, ChatRow.Owner("o1", text, paths.map { it.substringAfterLast('/') }, null, paths = paths, given = listOf(
            given("file", path = paths[0], name = "Lease agreement.pdf", fileKind = "document", size = 2_100_000),
            given("file", path = paths[1], name = "front.jpg", fileKind = "picture", size = 812_000),
            given("link", start = 0, end = menu.length, site = "lanternkitchen.example", url = menu))))
        compose.setContent { Frame(night, base.copy(rows = rows)) }
        compose.waitUntil(5_000) { vm.linkPages.value[menu]?.page != null && vm.givenPictures.value.size == 1 }
        compose.onNodeWithText(words).assertExists()
        shoot("given-several-things-night")
        ParityPictures.save(compose, "re.phone.given--sent")
    }

    // decision: ORCH-821, ORCH-832
    @Test
    fun pictures_in_ferbs_answer() {
        // kept (his words asked to keep it, or he tapped Keep): drawn as any picture, no mark
        phone.shown = mapOf("pic-a1" to picture(0xFF8C6B4F.toInt()))
        phone.kept = setOf("pic-a1")
        val answer = AnswerUi(true, plainBlocks("This is the back room. It seats twelve and has its own door to the street."),
            "This is the back room.", null, emptyList(), emptyList(), emptyList(), emptyList(), emptyList(), emptyList(), emptyList(), null,
            pictures = listOf(com.ferb.app.model.PictureShown("pic-a1", "The back room")))
        val rows = listOf(ChatRow.Owner("o1", "What does the back room look like?", emptyList(), null), ChatRow.Answer("o1:answer", answer))
        compose.setContent { Frame(noon, base.copy(rows = rows)) }
        compose.waitUntil(5_000) { vm.shownPictures.value.containsKey("pic-a1") }
        compose.onNodeWithTag("picture-one-time:pic-a1", useUnmergedTree = true).assertDoesNotExist()
        shoot("answer-pictures-noon")
        ParityPictures.save(compose, "re.given.phone--in-ferb’s-answer")
    }

    /** Runs what the main thread has queued (the fake Mac answers there), a few frames' worth. */
    private fun settle() {
        repeat(5) {
            org.robolectric.Shadows.shadowOf(android.os.Looper.getMainLooper()).idle()
            compose.mainClock.advanceTimeBy(50)
        }
    }

    // decision: ORCH-832
    @Test
    fun a_one_time_picture_carries_keep_until_kept() {
        phone.shown = mapOf("pic-once" to picture(0xFF8C6B4F.toInt()))
        val answer = AnswerUi(true, plainBlocks("This is the back room. It seats twelve and has its own door to the street."),
            "This is the back room.", null, emptyList(), emptyList(), emptyList(), emptyList(), emptyList(), emptyList(), emptyList(), null,
            pictures = listOf(com.ferb.app.model.PictureShown("pic-once", "The back room")))
        val rows = listOf(ChatRow.Owner("o1", "What does the back room look like?", emptyList(), null), ChatRow.Answer("o1:answer", answer))
        compose.setContent { Frame(noon, base.copy(rows = rows)) }
        compose.waitUntil(5_000) { "pic-once" in vm.oneTimePictures.value }
        compose.onNodeWithText("One-time").assertExists()
        ParityPictures.save(compose, "re.given.phone--a-one-time-picture")
        compose.onNodeWithTag("picture-keep:pic-once", useUnmergedTree = true).performClick()
        settle()
        org.junit.Assert.assertTrue("pic-once" !in vm.oneTimePictures.value && vm.keepingPictures.value.isEmpty())
        org.junit.Assert.assertTrue("keep:pic-once" in phone.calls)
        compose.onNodeWithTag("picture-one-time:pic-once", useUnmergedTree = true).assertDoesNotExist()
        ParityPictures.save(compose, "re.given.phone--a-kept-picture")
    }

    // decision: ORCH-832
    @Test
    fun a_one_time_picture_the_mac_no_longer_has_says_so() {
        // none comes back for it: its line, nothing drawn
        val gone = AnswerUi(true, plainBlocks("This is the back room. It seats twelve and has its own door to the street."),
            "This is the back room.", null, emptyList(), emptyList(), emptyList(), emptyList(), emptyList(), emptyList(), emptyList(), null,
            pictures = listOf(com.ferb.app.model.PictureShown("pic-gone", "")))
        val rows = listOf(ChatRow.Owner("o1", "What does the back room look like?", emptyList(), null), ChatRow.Answer("o1:answer", gone))
        compose.setContent { Frame(noon, base.copy(rows = rows)) }
        settle()
        org.junit.Assert.assertTrue("pic-gone" in vm.picturesGone.value)
        compose.onNodeWithText("This one-time picture is gone.").assertExists()
        ParityPictures.save(compose, "re.given.phone--a-one-time-picture-gone")
    }

    // decision: ORCH-832
    @Test
    fun a_keep_the_mac_refuses_leaves_the_picture_gone() {
        phone.shown = mapOf("pic-late" to picture(0xFF8C6B4F.toInt()))
        phone.keepGone = true
        vm.askPicture("pic-late")
        settle()
        org.junit.Assert.assertTrue("pic-late" in vm.oneTimePictures.value)
        vm.keepPicture("pic-late")
        settle()
        org.junit.Assert.assertTrue("keep:pic-late" in phone.calls)
        org.junit.Assert.assertTrue("pic-late" in vm.picturesGone.value)
        org.junit.Assert.assertFalse(vm.shownPictures.value.containsKey("pic-late"))
        org.junit.Assert.assertFalse("pic-late" in vm.oneTimePictures.value)
    }

    // decision: ORCH-822
    @Test
    fun a_booking_in_its_slip() {
        val c = com.ferb.mobile.ResultCard(kindOf = "booking", line = null, title = null, due = null, repeatRule = null, nextRun = null,
            scheduleId = null, until = null, kind = null, id = null, what = null, `when` = "2026-12-10T20:00:00+00:00", watch = null,
            started = null, timerId = null, repeatOf = null, itemId = null, text = null, state = null, amount = null, merchant = null,
            site = "lanternkitchen.example", savedCard = null, recipient = null, app = null, account = null, host = null, path = null,
            name = null, page = null, importedFrom = null, changed = false, wasRepeat = null, wasRequest = null, request = null,
            count = null, schedules = null, place = "Lantern Kitchen", shownPlace = null, by = "worker", detail = "table for four",
            foot = "Under your name", address = "4 Mill Lane")
        val booking = com.ferb.app.model.Present.card(c, java.time.ZoneOffset.UTC, null)!!
        // a maps app on the phone opens the place: Directions shows
        val maps = android.content.Intent(android.content.Intent.ACTION_VIEW, android.net.Uri.parse("geo:0,0?q=" + android.net.Uri.encode("4 Mill Lane")))
        org.robolectric.Shadows.shadowOf(ApplicationProvider.getApplicationContext<android.content.Context>().packageManager)
            .addResolveInfoForIntent(maps, android.content.pm.ResolveInfo().apply {
                activityInfo = android.content.pm.ActivityInfo().apply { packageName = "com.example.maps"; name = "Maps" }
            })
        val answer = AnswerUi(false, emptyList(), "", null, emptyList(), emptyList(),
            listOf("tablemap.example", "cityeats.example", "reviews.example", "lanternkitchen.example"), emptyList(), listOf(booking),
            emptyList(), emptyList(), null)
        val rows = listOf(
            ChatRow.Owner("o1", ask, emptyList(), null),
            ChatRow.Task("o1:checklist", "t-1", "A table for Thursday", 4, 4, emptyList()),
            ChatRow.Answer("o1:answer", answer),
        )
        compose.setContent { Frame(noon, base.copy(rows = rows, requests = mapOf("o1" to table.copy(status = "done", live = null)))) }
        compose.onNodeWithText("Lantern Kitchen").assertExists()
        compose.onNodeWithText(" · table for four", substring = true).assertExists()
        compose.onNodeWithTag("booking:directions", useUnmergedTree = true).assertExists()
        shoot("result-booking-noon")
        ParityPictures.save(compose, "re.phone.results--a-booking")
    }

    // ---- re.phone.given / re.given.phone: things in the message box ----------------------------------------------

    private val files = java.nio.file.Files.createTempDirectory("ferb-given").toFile()

    /** A file the box holds, on this phone: a picture's file is a picture (so the tile draws it). */
    private fun boxed(name: String, size: Long, argb: Int? = null, arriving: Float? = null): com.ferb.app.model.Chip {
        val f = File(files, name)
        // only pictures are written: a document or a video stays a name (Robolectric's PDF and video readers are native and
        // can abort the test process)
        if (argb != null) f.writeBytes(picture(argb))
        return com.ferb.app.model.Chip("c-$name", name, size, f.path, arriving = arriving)
    }

    private val booked = ChatRow.Ferb("f0", "Booked. Lantern Kitchen, Thursday at 8 pm, a table for four.")
    private val morning = listOf(ChatRow.Owner("o0", "Morning brief", emptyList(), null), brief)
    private val autumn = "https://lanternkitchen.example/menus/autumn"
    /** What the Mac answers for a pasted address (GATE-646): its site, never the page. */
    private fun page(url: String = autumn) = com.ferb.mobile.LinkPage(url, "lanternkitchen.example", false, null, null, "not_opened", null)

    /** The box as he leaves it: [chips] picked, [pasted] put in its field (each through the field's own path), [typed]. */
    private fun box(moment: SkyMoment, rows: List<ChatRow>, chips: List<com.ferb.app.model.Chip>, pasted: List<String>, typed: String?, name: String,
                    lab: String, read: Boolean = true) {
        vm.outgoing.setForTest(chips)
        var field = ""
        for (p in pasted) { field += p; vm.typedInBox(field); field = vm.draft.value }
        if (typed != null) vm.typedInBox(vm.draft.value + typed)
        compose.setContent { Frame(moment, base.copy(conversation = "c1", rows = rows)) }
        if (read && pasted.any { it.startsWith("https://") }) compose.waitUntil(5_000) { vm.linkPages.value[autumn] != null }
        shoot(name)
        ParityPictures.save(compose, lab)
    }

    // decision: APP-934
    @Test
    fun the_box_with_things() {
        phone.linkPages = mapOf(autumn to page())
        box(noon, listOf(booked), listOf(boxed("IMG_2041.jpeg", 3_200_000, 0xFFC9A27A.toInt()), boxed("Lease agreement.pdf", 2_100_000)),
            listOf(autumn), "Check the lease allows a sign outside.", "box-with-things-noon", "re.given.phone--composer-with-things")
        // what he pasted is a tile, not words in the field; the field keeps only what he typed
        org.junit.Assert.assertEquals("Check the lease allows a sign outside.", vm.draft.value)
    }

    // decision: GATE-645
    @Test
    fun a_link_while_its_page_is_read() {
        phone.linkWait = kotlinx.coroutines.CompletableDeferred()
        box(noon, listOf(booked), emptyList(), listOf(autumn), null, "box-link-reading-noon", "re.given.phone--pasting-a-link", read = false)
        phone.linkWait?.complete(Unit)
    }

    // decision: GATE-645
    @Test
    fun a_link_once_its_page_is_read() {
        phone.linkPages = mapOf(autumn to page())
        box(night, listOf(booked), emptyList(), listOf(autumn), "What’s on this for groups?", "box-link-read-night", "re.given.phone--pasting-a-link-read")
    }

    // decision: GATE-645
    @Test
    fun a_link_in_the_box() {
        phone.linkPages = mapOf(autumn to page())
        box(noon, morning, emptyList(), listOf(autumn), null, "box-a-link-noon", "re.phone.given--a-link-composer")
    }

    // decision: APP-934
    @Test
    fun a_long_paste_in_the_box() {
        val paste = "Hi all, a few notes before Thursday: the venue changed and we still need a projector.\n" +
            (2..48).joinToString("\n") { "Line $it of the notes" }
        box(noon, morning, emptyList(), listOf(paste), null, "box-a-long-paste-noon", "re.phone.given--a-long-paste-composer")
        // sending puts it back where it was pasted, as the very words he pasted
        vm.typedInBox(vm.draft.value + "Turn this into three lines for Sam.")
        org.junit.Assert.assertEquals(paste + "Turn this into three lines for Sam.",
            com.ferb.app.model.HeldPastes.expanded(vm.draft.value, vm.held.value))
    }

    // decision: APP-934
    @Test
    fun several_things_in_the_box() {
        phone.linkPages = mapOf(autumn to page())
        box(noon, morning, listOf(boxed("Lease agreement.pdf", 2_100_000), boxed("IMG_2041.jpeg", 3_200_000, 0xFFC9A27A.toInt())),
            listOf(autumn), "Book this place for Thursday at 8 and check the lease allows a sign outside.", "box-several-things-noon",
            "re.phone.given--several-things-composer")
    }

    // decision: PHN-863
    @Test
    fun photos_in_the_box() {
        box(noon, morning, listOf(boxed("IMG_2041.jpeg", 3_200_000, 0xFFC9A27A.toInt()), boxed("IMG_2042.jpeg", 2_900_000, 0xFF8FA9C4.toInt()),
            boxed("IMG_2043.jpeg", 3_000_000, 0xFF8C6B4F.toInt())), emptyList(), null, "box-photos-noon", "re.phone.given--photos-composer")
    }

    // decision: PHN-863
    @Test
    fun a_document_in_the_box() {
        box(noon, morning, listOf(boxed("Lease agreement.pdf", 2_100_000)), emptyList(), null, "box-a-document-noon", "re.phone.given--a-document-composer")
    }

    // decision: PHN-863
    @Test
    fun a_thing_still_arriving() {
        box(noon, morning, listOf(boxed("Lease agreement.pdf", 2_100_000), boxed("walkthrough.mov", 14_000_000, arriving = 0.45f)), emptyList(), null,
            "box-still-arriving-noon", "re.phone.given--still-arriving-composer")
    }

    private fun sendingShot(moment: SkyMoment, phase: com.ferb.app.model.SendPhase, name: String, lab: String,
                            path: com.ferb.mobile.LinkPath? = null, note: com.ferb.app.Note? = null, done: Long = 0) {
        val going = com.ferb.app.model.Sending("m1", "Does the lease allow a sign outside?",
            listOf(boxed("Lease agreement.pdf", 2_100_000), boxed("IMG_2041.jpeg", 3_200_000, 0xFFC9A27A.toInt())), emptyList(), phase, note = note,
            done = done, total = 5_300_000)
        if (path != null) phone.link.value = FakePhone.status(path = path)
        vm.outgoing.setForTest(emptyList(), listOf(going))
        compose.setContent { Frame(moment, base.copy(conversation = "c1", rows = listOf(brief), link = phone.link.value)) }
        shoot(name)
        ParityPictures.save(compose, lab)
    }

    // decision: PHN-691
    @Test
    fun files_going() = sendingShot(noon, com.ferb.app.model.SendPhase.UPLOADING, "files-going-noon", "re.phone.given--files-on-their-way-going",
        done = 3_300_000)

    /** One photo going at 40 %: its ring on its own picture, nothing under the message (the owner, 2026-12-05). */
    // decision: PHN-691
    @Test
    fun a_photo_going() {
        val going = com.ferb.app.model.Sending("m1", "The sign by the door", listOf(boxed("IMG_2041.jpeg", 3_200_000, 0xFFC9A27A.toInt())), emptyList(),
            com.ferb.app.model.SendPhase.UPLOADING, done = 1_280_000, total = 3_200_000)
        vm.outgoing.setForTest(emptyList(), listOf(going))
        compose.setContent { Frame(noon, base.copy(conversation = "c1", rows = listOf(brief))) }
        compose.onNodeWithTag("upload-ring").assertExists()
        compose.onNodeWithTag("sending-status").assertDoesNotExist()
        shoot("photo-going-noon")
    }

    // decision: PHN-691
    @Test
    fun files_there_the_message_goes() = sendingShot(noon, com.ferb.app.model.SendPhase.SENDING, "files-sending-noon", "re.phone.given--files-on-their-way-sending")

    // decision: PHN-691
    @Test
    fun files_wait_for_the_mac() = sendingShot(night, com.ferb.app.model.SendPhase.WAITING_LINK, "files-waiting-link-night",
        "re.phone.given--files-on-their-way-unreachable")

    // decision: PHN-410, PHN-691
    @Test
    fun files_wait_for_a_path() = sendingShot(noon, com.ferb.app.model.SendPhase.WAITING_PATH, "files-waiting-path-noon",
        "re.phone.given--files-waiting-relay", path = com.ferb.mobile.LinkPath.PUBLIC_RELAY)

    // decision: PHN-691
    @Test
    fun files_wait_for_the_unlock() = sendingShot(night, com.ferb.app.model.SendPhase.LOCKED, "files-locked-night", "re.phone.given--files-waiting-locked")

    // decision: PHN-691
    @Test
    fun files_stopped() = sendingShot(noon, com.ferb.app.model.SendPhase.STOPPED, "files-stopped-noon", "re.phone.given--files-not-sent-stopped")

    // decision: PHN-691
    @Test
    fun files_closed_first() = sendingShot(noon, com.ferb.app.model.SendPhase.CLOSED, "files-closed-noon", "re.phone.given--files-not-sent-closed")

    // decision: PHN-691
    @Test
    fun files_gone() = sendingShot(night, com.ferb.app.model.SendPhase.FAILED, "files-gone-night", "re.phone.given--files-not-sent-gone",
        note = com.ferb.app.Note(R.string.send_files_gone))

    // ---- PHN-887: the worker's call, refund, comparison and list, straight on the slip ----------------------------

    private val workerBase = com.ferb.mobile.ResultCard(kindOf = "call", line = null, title = null, due = null, repeatRule = null, nextRun = null,
        scheduleId = null, until = null, kind = null, id = null, what = null, `when` = null, watch = null,
        started = null, timerId = null, repeatOf = null, itemId = null, text = null, state = null, amount = null, merchant = null,
        site = null, savedCard = null, recipient = null, app = null, account = null, host = null, path = null,
        name = null, page = null, importedFrom = null, changed = false, wasRepeat = null, wasRequest = null, request = null,
        count = null, schedules = null, place = null, shownPlace = null, by = "worker")

    /** His request, its slip done with the worker's [card] on it; [words]: FERB's answer's words (a table for a comparison). */
    private fun workerShot(asked: String, title: String, card: com.ferb.mobile.ResultCard, name: String, lab: String, words: String = "") {
        val shown = com.ferb.app.model.Present.card(card, java.time.ZoneOffset.UTC, null)!!
        val blocks = if (words.isEmpty()) emptyList() else com.ferb.mobile.richText(words).map { com.ferb.app.model.Present.block(it) }
        val (left, below) = com.ferb.app.model.Present.comparing(blocks, listOf(shown))
        val answer = AnswerUi(false, left, "", null, emptyList(), emptyList(), emptyList(), emptyList(), below, emptyList(), emptyList(), null)
        val rows = listOf(
            ChatRow.Owner("o1", asked, emptyList(), null),
            ChatRow.Task("o1:checklist", "t-1", title, 3, 3, emptyList()),
            ChatRow.Answer("o1:answer", answer),
        )
        compose.setContent { Frame(noon, base.copy(rows = rows, requests = mapOf("o1" to table.copy(title = title, status = "done", live = null)))) }
        shoot(name)
        ParityPictures.save(compose, lab)
    }

    // decision: PHN-887
    @Test
    fun a_call_in_its_slip() = workerShot("Call Lantern Kitchen and move Thursday to 8:30.", "Call Lantern Kitchen",
        workerBase.copy(kindOf = "call", recipient = "Lantern Kitchen", outcome = "Moved to 8:30 PM", said = "they said yes"),
        "result-call-noon", "re.thing.sent--a-call")

    // decision: PHN-887
    @Test
    fun a_refund_in_its_slip() = workerShot("Ask Northgrid to refund the double charge.", "Refund from Northgrid",
        workerBase.copy(kindOf = "refund", merchant = "Northgrid Energy", amount = "$84.20", detail = "To your Everyday card · in 3 to 5 days",
            reason = "The November bill was charged twice", url = "https://northgrid.example/help/refunds/8812"),
        "result-refund-noon", "re.thing.paid--a-refund")

    // decision: PHN-887
    @Test
    fun a_comparison_in_its_slip() {
        val table = "| | Arc Desk | Riser Two | Oakline |\n|---|---|---|---|\n| Price | \$519 | \$389 | \$629 |\n" +
            "| Height | 64–129 cm | 71–121 cm | 62–127 cm |\n| Motors | Two | One | Two |\n| Noise | Quiet | Hums | Quiet |\n" +
            "| Warranty | 10 years | 5 years | 15 years |"
        workerShot("Compare three standing desks under \$650 for me.", "Three standing desks",
            workerBase.copy(kindOf = "comparison", title = "Three standing desks", pick = "Arc Desk",
                reason = "I’d pick the Arc Desk: two quiet motors and ten years’ cover for \$110 less than the Oakline. The Riser Two is cheapest but hums, and you take calls at your desk."),
            "result-comparison-noon", "re.thing.answers--a-comparison", words = table)
    }

    // decision: PHN-887
    @Test
    fun a_list_in_its_slip() = workerShot("What do I need to bring to the lease signing?", "For the lease signing",
        workerBase.copy(kindOf = "list", title = "For the lease signing", listItems = listOf("The signed lease, both copies", "Sam’s deposit cheque",
            "Your ID for the landlord", "The sign drawings from Maya", "Keys to the old office")),
        "result-list-noon", "re.thing.answers--a-list")

    // ---- PHN-890: a card's Undo and Put it back are the Mac's (re.phone.results "A reminder", re.thing.undo) ----------

    /** "Remind me to call Sam at 6." done, its reminder with the Mac's undo; [now]: what `undos` answers for it. */
    private fun undoShot(now: com.ferb.mobile.UndoState, name: String, lab: String) {
        phone.undoStates["u-timer-r-1"] = now
        val card = workerBase.copy(kindOf = "event", kind = "reminder", id = "r-1", what = "Call Sam", `when` = "2026-01-02T18:00:00+00:00",
            by = null, undo = com.ferb.mobile.CardUndo("u-timer-r-1", "can", signed = false))
        val shown = com.ferb.app.model.Present.card(card, java.time.ZoneOffset.UTC, null)!!
        val answer = AnswerUi(false, emptyList(), "", null, emptyList(), emptyList(), emptyList(), emptyList(), listOf(shown), emptyList(),
            emptyList(), null, belowUndo = listOf(com.ferb.app.model.UndoTarget.of(card)))
        val rows = listOf(
            ChatRow.Owner("o1", "Remind me to call Sam at 6.", emptyList(), null),
            ChatRow.Task("o1:checklist", "t-1", "A reminder", 1, 1, emptyList()),
            ChatRow.Answer("o1:answer", answer),
        )
        compose.setContent { Frame(noon, base.copy(rows = rows, requests = mapOf("o1" to table.copy(title = "A reminder", status = "done", live = null)))) }
        compose.waitUntil(5_000) { vm.undos.value["u-timer-r-1"] == now }
        compose.waitForIdle()
        shoot(name)
        ParityPictures.save(compose, lab)
    }

    // decision: PHN-890
    @Test
    fun a_reminder_with_undo() {
        undoShot(com.ferb.mobile.UndoState("u-timer-r-1", "can", null, null), "result-reminder-undo-noon", "re.phone.results--a-reminder")
        compose.onNodeWithTag("undo:u-timer-r-1", useUnmergedTree = true).assertExists()
    }

    // decision: PHN-890
    @Test
    fun a_reminder_undone() {
        undoShot(com.ferb.mobile.UndoState("u-timer-r-1", "undone", "Removed", null), "result-reminder-undone-noon",
            "re.phone.results--a-reminder-undone")
        compose.onNodeWithText("Removed").assertExists()
        compose.onNodeWithText("Put it back", substring = true, useUnmergedTree = true).assertExists()
    }

    // decision: PHN-890
    @Test
    fun a_reminder_no_longer_undoable() {
        undoShot(com.ferb.mobile.UndoState("u-timer-r-1", "gone", null, "Nothing to take back: it has gone off."),
            "result-reminder-gone-noon", "re.thing.undo--no-longer-possible")
        compose.onNodeWithText("Nothing to take back: it has gone off.").assertExists()
        compose.onNodeWithTag("undo:u-timer-r-1", useUnmergedTree = true).assertDoesNotExist()
    }

    /** "Good, but keep morning briefs short, …" with what FERB kept marked in it (re.phone.memory); [now]: `undos`' answer. */
    private fun keptShot(now: com.ferb.mobile.UndoState, at: SkyMoment, name: String, lab: String) {
        phone.undoStates["u-memory-m1"] = now
        val kept = com.ferb.app.model.KeptMark("keep morning briefs short, with decisions first.", null, com.ferb.app.model.UndoTarget("u-memory-m1", "can"))
        val rows = listOf(
            ChatRow.Ferb("f0", "Here’s this morning’s brief: the supplier call moved to 11, two decisions are waiting on you, and Sam’s venue answer is in."),
            ChatRow.Owner("o1", "Good, but keep morning briefs short, with decisions first.", emptyList(), null, kept = kept),
            ChatRow.Ferb("f1", "Will do."),
        )
        compose.setContent { Frame(at, base.copy(rows = rows)) }
        compose.waitUntil(5_000) { vm.undos.value["u-memory-m1"] == now }
        compose.waitForIdle()
        shoot(name)
        ParityPictures.save(compose, lab)
    }

    // decision: PHN-890
    @Test
    fun kept_words_marked_with_undo() {
        keptShot(com.ferb.mobile.UndoState("u-memory-m1", "can", null, null), noon, "memory-marked-noon", "re.phone.memory--marked")
        compose.onNodeWithText("Kept for next time").assertExists()
    }

    // decision: PHN-890
    @Test
    fun kept_words_undone() {
        keptShot(com.ferb.mobile.UndoState("u-memory-m1", "undone", "Not kept", null), night, "memory-undone-night", "re.phone.memory--undone")
        compose.onNodeWithText("Not kept").assertExists()
    }

    /**
     * "Morning brief" and FERB's answer with the memories it relied on (ORCH-831: usually none or one, at most five) in
     * its `used_memory` card, laid out through the library as the app does; [open]: "Used N memories" pressed.
     */
    private fun memoryLineShot(memories: List<com.ferb.mobile.UsedMemory>, name: String, open: Boolean = false) {
        memoryLine(memories)
        if (open) compose.onNodeWithText("Used ${memories.size} memories").performClick()
        compose.waitForIdle()
        shoot(name)
    }

    private val hisMemory = com.ferb.mobile.UsedMemory("m-1", "keep morning briefs short, with decisions first", "owner_stated", null)
    private val noticedMemory = com.ferb.mobile.UsedMemory("m-4", "you take calls at your desk most mornings", "observed", null)
    /** One his, two FERB noticed. */
    private val threeMemories = listOf(hisMemory,
        com.ferb.mobile.UsedMemory("m-2", "Sam handles the venue", "inferred", null),
        com.ferb.mobile.UsedMemory("m-3", "the supplier prefers calls before noon", "third_party", null))

    /** The answer with [memories], its sheets as the view model opens them, signing allowed. */
    private fun memoryLine(memories: List<com.ferb.mobile.UsedMemory>) {
        vm.prompts = object : Prompts {
            override fun signer(kind: com.ferb.core.KeyKind, why: com.ferb.app.model.Why) = FakeSigner(kind)
            override suspend fun local() = true
        }
        val cards = if (memories.isEmpty()) emptyList() else listOf(workerBase.copy(kindOf = "used_memory", by = null, items = memories))
        val answer = com.ferb.app.model.Present.answer(com.ferb.mobile.AnswerView(
            "Decide today: sign the lease by 5, and pick Tuesday or Wednesday for the supplier.\n\nNothing else needs you.",
            null, "done", false, emptyList(), null, null, cards, null, null), card = false, hidden = emptyList(), taskId = null)
        val rows = listOf(ChatRow.Owner("o1", "Morning brief", emptyList(), null), ChatRow.Answer("o1:answer", answer))
        compose.setContent {
            val sheet = vm.sheet.collectAsState().value
            Frame(noon, base.copy(rows = rows), sheet = sheet)
        }
        compose.waitForIdle()
    }

    // one of his own: "Because you said", one line, with Change
    // decision: ORCH-831
    // decision: APP-1218
    @Test
    fun memory_line_one_his() {
        memoryLineShot(listOf(hisMemory), "memory-line-one-his-noon")
        compose.onNodeWithText("Because you said", substring = true).assertExists()
        compose.onNodeWithText("Change").assertExists()
    }

    // one FERB noticed is never said to be his words
    // decision: ORCH-831
    // decision: APP-1218
    @Test
    fun memory_line_one_noticed() {
        memoryLineShot(listOf(noticedMemory), "memory-line-one-noticed-noon")
        compose.onNodeWithText("Because FERB noticed", substring = true).assertExists()
        compose.onAllNodesWithText("Because you said", substring = true).assertCountEquals(0)
    }

    // several: one quiet line, no memory shown until it is opened
    // decision: ORCH-831
    // decision: APP-1218
    @Test
    fun memory_line_three() {
        memoryLineShot(threeMemories, "memory-line-three-noon")
        compose.onNodeWithText("Used 3 memories").assertExists()
        compose.onAllNodesWithText("Change").assertCountEquals(0)
    }

    // opened: each its own line with Change; pressed again, closed
    // decision: ORCH-831
    // decision: APP-1218
    @Test
    fun memory_line_three_opened() {
        memoryLineShot(threeMemories, "memory-line-three-opened-noon", open = true)
        compose.onAllNodesWithText("Change").assertCountEquals(3)
        compose.onAllNodesWithText("Because FERB noticed", substring = true).assertCountEquals(2)
        compose.mainClock.autoAdvance = true   // shoot() held the clock
        compose.onNodeWithText("Used 3 memories").performClick()
        compose.waitForIdle()
        compose.onAllNodesWithText("Change").assertCountEquals(0)
    }

    // decision: ORCH-831
    // decision: APP-1218
    @Test
    fun memory_line_none() {
        memoryLineShot(emptyList(), "memory-line-none-noon")
        compose.onAllNodesWithText("Change").assertCountEquals(0)
        compose.onAllNodesWithText("memories", substring = true).assertCountEquals(0)
    }

    // Change opens the memory as the lab's sheet (re.phone.memory "Changing it"): his words, Save, Forget this
    // decision: ORCH-831, PHN-873
    @Test
    fun memory_change_opens_its_sheet() {
        memoryLine(listOf(hisMemory))
        compose.onNodeWithText("Change").performClick()
        compose.waitForIdle()
        compose.onNodeWithText("What FERB keeps").assertExists()
        shoot("memory-line-changing-noon")
    }

    // Forget this asks the Mac what would go and shows it first (re.phone.memory "Forget asks first", MEM-2)
    // decision: ORCH-831, PHN-873
    @Test
    fun memory_forget_asks_first() {
        memoryLine(listOf(hisMemory))
        compose.onNodeWithText("Change").performClick()
        compose.onNodeWithText("Forget this").performClick()
        compose.waitUntil(5_000) { vm.memories.value.forgetting != null }
        compose.waitForIdle()
        compose.onNodeWithText("FERB deletes:").assertExists()
        assertEquals(listOf("forgetMemory:m-1:false"), phone.calls.filter { it.startsWith("forgetMemory") })
        shoot("memory-line-forget-asks-noon")
    }

    // Forget deletes it (signed) and its capsule goes; Save puts his words on the capsule
    // decision: ORCH-831, PHN-873
    @Test
    fun memory_forgotten_and_changed() {
        memoryLine(threeMemories)
        compose.onNodeWithText("Used 3 memories").performClick()
        compose.onAllNodesWithText("Change")[0].performClick()
        compose.onNodeWithText("Forget this").performClick()
        compose.waitUntil(5_000) { vm.memories.value.forgetting != null }
        compose.onNodeWithText("Forget").performClick()
        compose.waitUntil(5_000) { "m-1" in vm.memories.value.forgotten }
        compose.waitForIdle()
        assertEquals(null, vm.sheet.value)
        // the line counts what is left, still open
        compose.onNodeWithText("Used 2 memories").assertExists()
        compose.onNodeWithText("Sam handles the venue", substring = true).assertExists()
        compose.onAllNodesWithText("Change")[0].performClick()
        compose.onNodeWithText("Sam handles the venue").performTextReplacement("Sam handles the venue and the caterer")
        compose.onNodeWithText("Save").performClick()
        compose.waitUntil(5_000) { vm.memories.value.words["m-2"] != null }
        compose.waitForIdle()
        compose.onNodeWithText("Sam handles the venue and the caterer", substring = true).assertExists()
        assertEquals(listOf("forgetMemory:m-1:false", "forgetMemory:m-1:true", "editMemory:m-2:Sam handles the venue and the caterer"),
            phone.calls.filter { it.startsWith("forgetMemory") || it.startsWith("editMemory") })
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
