package com.ferb.app

import android.graphics.Bitmap
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.lifecycle.SavedStateHandle
import androidx.test.core.app.ApplicationProvider
import com.ferb.app.model.CameraView
import com.ferb.app.model.LiveView
import com.ferb.app.model.LocalFiles
import com.ferb.app.model.RunTask
import com.ferb.app.model.RunningUi
import com.ferb.app.model.Work
import com.ferb.app.model.WorkItem
import com.ferb.app.ui.CameraPage
import com.ferb.app.ui.Host
import com.ferb.app.ui.LivePage
import com.ferb.app.ui.Main
import com.ferb.app.ui.Sheets
import com.ferb.core.KeyHealth
import com.ferb.core.KeyState
import com.ferb.design.Phone
import com.ferb.design.components.MarkKind
import com.ferb.design.components.PhoneTab
import com.ferb.design.components.StopStage
import com.ferb.design.components.WorkWords
import com.ferb.design.preview.labMoment
import com.ferb.design.screens.LabAndroidChrome
import com.ferb.design.screens.PhoneInsets
import com.ferb.design.screens.PhoneScreen
import com.ferb.design.sky.SkyMoment
import com.ferb.mobile.InsomniaNotice
import com.ferb.mobile.InsomniaWarning
import com.ferb.mobile.LinkPath
import com.ferb.mobile.LinkPhase
import com.ferb.mobile.PhoneStatus
import com.github.takahirom.roborazzi.RoborazziOptions
import com.github.takahirom.roborazzi.RoborazziTaskType
import com.github.takahirom.roborazzi.captureRoboImage
import java.io.File
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * The redesign's Tasks tab, task short view, Watch live, camera, Mac tab and its cards as the Android app draws them
 * (APP-1192, T-1373), each state under the lab's own name (`<screen-id>--<state>.png`) with the lab's sample words, to be
 * held beside ~/Desktop/ferb-now-lab/pictures/lab. Written only when FERB_TABS_SHOTS names a folder; nothing is compared.
 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w412dp-h1000dp-port-mdpi")
class TabsLabShotsTest {
    @get:Rule val compose = createComposeRule()

    private val dir: File? = System.getenv("FERB_TABS_SHOTS")?.takeIf { it.isNotBlank() }?.let(::File)
    private val phone = FakePhone()
    private val vm by lazy {
        FerbViewModel(phone, Session { 0L }, Prefs(ApplicationProvider.getApplicationContext()), { true }, null, SavedStateHandle(),
            LocalFiles(java.nio.file.Files.createTempDirectory("ferb-tabs").toFile()) { null }, account = testAccount(), terminals = FakeTerminals())
    }
    private val host = object : Host {
        override fun stayConnected(on: Boolean) {}
        override fun blockScreenshots(on: Boolean) {}
        override fun askNotifications() {}
        override fun pickFiles(forChat: Boolean) {}
        override fun handOut(key: String, file: File, name: String, share: Boolean) {}
    }
    private val base = UiState(gate = Gate.MAIN, link = FakePhone.status(), keys = KeyHealth(KeyState.OK, KeyState.OK, KeyState.OK), conversation = "c1")
    private val noon = labMoment(12.5)
    private val night = labMoment(22.5)

    @Composable
    private fun Frame(moment: SkyMoment, ui: UiState, tab: PhoneTab, sheet: Sheet? = null) {
        Box(Modifier.size(Phone.frameWidth, Phone.frameHeight).testTag("phone")) {
            PhoneScreen(moment, insets = PhoneInsets.Lab, glide = false, season = false, seasonTime = 4.0, sheet = {
                Sheets(vm, ui, sheet, PhoneInsets.Lab, host)
                LabAndroidChrome()
            }) { Main(vm, ui, tab, home = false, PhoneInsets.Lab, moment, host) }
        }
    }

    @Composable
    private fun Page(moment: SkyMoment, content: @Composable () -> Unit) {
        Box(Modifier.size(Phone.frameWidth, Phone.frameHeight).testTag("phone")) {
            PhoneScreen(moment, insets = PhoneInsets.Lab, glide = false, season = false, seasonTime = 4.0, sheet = {
                content()
                LabAndroidChrome()
            }) {}
        }
    }

    private fun shoot(name: String) {
        compose.mainClock.autoAdvance = false
        compose.mainClock.advanceTimeByFrame()
        compose.mainClock.advanceTimeBy(600)
        val d = dir ?: return
        d.mkdirs()
        compose.onNodeWithTag("phone").captureRoboImage(File(d, "$name.png"), roborazziOptions = RoborazziOptions(taskType = RoborazziTaskType.Record))
    }

    // ---- phonemore.tasks ------------------------------------------------------------------------------------------

    private val invoice = WorkItem(MarkKind.FAILED, "Download the October invoice",
        "The site asked for a code sent by text, and none arrived. Ask again when your phone can get texts, or download it from the billing page yourself.")
    private val backup = WorkItem(MarkKind.DONE, "Back up the thesis folder", "Copied to the external drive")
    private val downloads = WorkItem(MarkKind.DONE, "Clean up Downloads", "214 files moved to Archive")
    private val threeGroups = Work(
        listOf(WorkItem(MarkKind.ASKING, "Pay the electricity bill", "Asks before paying $84.20 to Northgrid Energy", approvalId = "ap-9")),
        listOf(WorkItem(MarkKind.RUNNING, "Compare standing desks", "Comparing price and delivery", 1 to 3, taskId = "t-1"),
            WorkItem(MarkKind.RUNNING, "Book a table for Friday", "Checking times for four at 8 PM", 2 to 4)),
        listOf(backup, invoice),
    )

    @Test fun tasks_three_groups() {
        compose.setContent { Frame(noon, base.copy(work = threeGroups), PhoneTab.TASKS) }
        shoot("phonemore.tasks--three-groups")
    }

    @Test fun tasks_long_work() {
        val work = Work(emptyList(), listOf(
            WorkItem(MarkKind.RUNNING, "Plan the weekend in Lisbon", "Comparing flights from three sites", 3 to 8),
            WorkItem(MarkKind.RUNNING, "Order printer ink", "Goes on when your Mac wakes", paused = true),
        ), listOf(backup, downloads))
        compose.setContent { Frame(labMoment(8.5), base.copy(work = work), PhoneTab.TASKS) }
        shoot("phonemore.tasks--long-work")
    }

    @Test fun tasks_failed_in_full() {
        val work = Work(emptyList(), emptyList(), listOf(invoice,
            WorkItem(MarkKind.FAILED, "Renew the car insurance", "The insurer’s page stopped answering halfway through. Nothing was paid. Ask FERB again later."),
            backup, downloads))
        compose.setContent { Frame(noon, base.copy(work = work), PhoneTab.TASKS) }
        shoot("phonemore.tasks--failed-in-full")
    }

    @Test fun tasks_empty() {
        compose.setContent { Frame(noon, base.copy(status = PhoneStatus(false, true, false, emptyList(), emptyList(), emptyList(), null)), PhoneTab.TASKS) }
        shoot("phonemore.tasks--empty")
    }

    @Test fun tasks_loading() {
        compose.setContent { Frame(noon, base.copy(link = FakePhone.status(phase = LinkPhase.CONNECTING)), PhoneTab.TASKS) }
        shoot("phonemore.tasks--loading")
    }

    @Test fun tasks_mac_out_of_reach() {
        compose.setContent { Frame(noon, base.copy(work = threeGroups, linkLost = true, link = FakePhone.status(phase = LinkPhase.WAITING)), PhoneTab.TASKS) }
        shoot("phonemore.tasks--mac-out-of-reach")
    }

    // ---- phonemore.sheet.task --------------------------------------------------------------------------------------

    private val desks = RunningUi(WorkWords.of(1, 0, 0), true, listOf(RunTask("e1", "t-1", "Compare standing desks", "Comparing price and delivery", false, false)))

    @Test fun task_sheet_waiting_for_the_first_picture() {
        compose.setContent { Frame(noon, base.copy(work = threeGroups, running = desks), PhoneTab.TASKS, Sheet.Task("t-1")) }
        shoot("phonemore.sheet.task--waiting-for-the-first-picture")
    }

    @Test fun task_sheet_stopping() {
        compose.setContent { Frame(noon, base.copy(work = threeGroups, running = desks, busy = setOf("stop:t-1")), PhoneTab.TASKS, Sheet.Task("t-1")) }
        shoot("phonemore.sheet.task--stopping")
    }

    @Test fun task_sheet_asks_you() {
        val q = QuestionCards.like("money", mapOf("approval_id" to "ap-9", "task_id" to "t-1", "summary" to "Pay $84.20 to Northgrid Energy?",
            "labels" to listOf("Pay", "Not now"), "picture_problem" to null), "Compare standing desks")
        compose.setContent { Frame(noon, base.copy(work = threeGroups, running = desks, questions = listOf(q)), PhoneTab.TASKS, Sheet.Task("t-1")) }
        shoot("phonemore.sheet.task--asks-you")
    }

    @Test fun task_sheet_stopped() {
        compose.setContent {
            Page(noon) {
                com.ferb.design.components.Sheet(title = "Compare standing desks", bottomInset = PhoneInsets.Lab.bottom, onDismiss = {}) {
                    com.ferb.design.components.SheetTitle("Compare standing desks", {})
                    com.ferb.design.components.TaskShortView(
                        com.ferb.design.components.WorkTask("t-1", "Compare standing desks", "Comparing price and delivery", false, false, null),
                        empty = null, onWatch = {}, onStop = {}, stage = StopStage.STOPPED, progress = 1 to 3)
                }
            }
        }
        shoot("phonemore.sheet.task--stopped")
    }

    // ---- phonemore.live ----------------------------------------------------------------------------------------------

    private val line = "Comparing the tariff on octopus.energy with last year’s bill"

    private fun live(v: LiveView, name: String, stage: StopStage = StopStage.IDLE) {
        compose.setContent { Page(night) { LivePage(v, PhoneInsets.Lab, onClose = {}, onStop = {}, onAgain = {}, stage = stage) } }
        shoot(name)
    }

    @Test fun live_waiting() = live(LiveView("t-1", line = line), "phonemore.live--waiting-for-the-first-picture")
    @Test fun live_watching() = live(LiveView("t-1", frame = screen(), line = line), "phonemore.live--watching")
    @Test fun live_stop_asks() = live(LiveView("t-1", frame = screen(), line = line), "phonemore.live--stop,-are-you-sure", StopStage.ASKING)
    @Test fun live_stopping() = live(LiveView("t-1", frame = screen(), line = line), "phonemore.live--stopping", StopStage.STOPPING)
    @Test fun live_ended() = live(LiveView("t-1", line = line, ended = Note(R.string.live_ended)), "phonemore.live--the-preview-stopped")
    @Test fun live_unlock() = live(LiveView("t-1", ended = Note(R.string.live_needs_unlock), needsUnlock = true), "phonemore.live--unlock-to-watch")
    @Test fun live_relay() = live(LiveView("t-1", ended = Note(R.string.not_on_shared_relay)), "phonemore.live--not-on-the-shared-relay")
    @Test fun live_offline() = live(LiveView("t-1", ended = Note(R.string.err_offline)), "phonemore.live--your-mac-can’t-be-reached")

    private fun screen(): Bitmap = Bitmap.createBitmap(160, 100, Bitmap.Config.ARGB_8888).apply { eraseColor(0xFFF4F4F6.toInt()) }

    // ---- phonemore.camera --------------------------------------------------------------------------------------------

    private val someone = "Someone’s at your Mac" to "The cover came up 1 minute ago. The Mac is still unlocked under it."

    private fun camera(v: CameraView, name: String, notice: Pair<String, String>? = null, locking: Boolean = false) {
        compose.setContent {
            Page(night) { CameraPage(v, PhoneInsets.Lab, onClose = {}, onLock = {}, onFine = if (notice != null) ({}) else null, onAgain = {}, notice = notice, locking = locking) }
        }
        shoot(name)
    }

    @Test fun camera_starting() = camera(CameraView(), "phonemore.camera--starting")
    @Test fun camera_live() = camera(CameraView(frame = screen(), state = "live"), "phonemore.camera--live")
    @Test fun camera_someone() = camera(CameraView(frame = screen(), state = "live"), "phonemore.camera--someone’s-at-your-mac", someone)
    @Test fun camera_locking() = camera(CameraView(frame = screen(), state = "live"), "phonemore.camera--locking-the-mac", someone, locking = true)
    @Test fun camera_stopped() = camera(CameraView(ended = Note(R.string.camera_ended)), "phonemore.camera--the-camera-stopped")
    @Test fun camera_unlock() = camera(CameraView(ended = Note(R.string.camera_needs_unlock), needsUnlock = true), "phonemore.camera--unlock-to-see-it")
    @Test fun camera_not_allowed() = camera(CameraView(state = "denied",
        text = "FERB isn’t allowed to use your Mac’s camera. You can allow it in System Settings > Privacy & Security > Camera."), "phonemore.camera--not-allowed")
    @Test fun camera_didnt_start() = camera(CameraView(state = "failed", text = "Your Mac’s camera didn’t start."), "phonemore.camera--didn’t-start")
    @Test fun camera_relay() = camera(CameraView(ended = Note(R.string.camera_needs_better_path)), "phonemore.camera--not-on-the-shared-relay")

    // ---- phonemore.mac -----------------------------------------------------------------------------------------------

    private fun mac(ui: UiState, name: String, moment: SkyMoment = noon) {
        compose.setContent { Frame(moment, ui, PhoneTab.MAC) }
        shoot(name)
    }

    private val stoppedStatus = PhoneStatus(false, true, true, emptyList(), emptyList(), emptyList(), null)

    @Test fun mac_direct() = mac(base, "phonemore.mac--connected-directly")
    @Test fun mac_shared() = mac(base.copy(link = FakePhone.status(path = LinkPath.PUBLIC_RELAY)), "phonemore.mac--shared-relay")
    @Test fun mac_own() = mac(base.copy(link = FakePhone.status(path = LinkPath.OWN_RELAY)), "phonemore.mac--own-relay", labMoment(17.5))
    @Test fun mac_connecting() = mac(base.copy(link = FakePhone.status(phase = LinkPhase.CONNECTING)), "phonemore.mac--connecting")
    @Test fun mac_offline() = mac(base.copy(link = FakePhone.status(phase = LinkPhase.WAITING)), "phonemore.mac--can’t-be-reached")
    @Test fun mac_stopped() = mac(base.copy(status = stoppedStatus), "phonemore.mac--ferb-stopped")

    // ---- phonemore.mac.cards -----------------------------------------------------------------------------------------

    private val off = phone.insomnia.copy(helper = null)
    private val onLine = "Covered and working. Ends 10 minutes after FERB’s work is done."

    private fun cards(i: com.ferb.mobile.Insomnia?, name: String, busy: Set<String> = emptySet(), screenUse: Boolean = false) {
        val st = PhoneStatus(false, true, false, emptyList(), emptyList(), emptyList(), null, i).let {
            if (screenUse) it.copy(screenUse = com.ferb.mobile.ScreenUse(true, null, null, null, false)) else it
        }
        mac(base.copy(status = st, busy = busy), name)
    }

    @Test fun cards_off() = cards(off, "phonemore.mac.cards--keep-working:-off")
    @Test fun cards_starting() = cards(off, "phonemore.mac.cards--starting", setOf("insomnia"))
    @Test fun cards_on() = cards(off.copy(on = true, variant = "shield", line = onLine), "phonemore.mac.cards--keep-working:-on")
    @Test fun cards_someone() = cards(off.copy(on = true, variant = "shield", line = onLine,
        notice = InsomniaNotice("n-1", "touched", null, "The trackpad was touched twice while the screen was covered.", null, 2u)), "phonemore.mac.cards--someone’s-at-your-mac")
    @Test fun cards_app() = cards(off.copy(on = true, variant = "shield", line = onLine,
        notice = InsomniaNotice("n-2", "activation", null, "Mail came to the front while the screen was covered.", "Mail", 1u)), "phonemore.mac.cards--an-app-opened")
    @Test fun cards_locking() = cards(off.copy(on = true, variant = "shield", line = onLine,
        notice = InsomniaNotice("n-1", "touched", null, "The trackpad was touched twice while the screen was covered.", null, 2u)),
        "phonemore.mac.cards--locking-the-mac", setOf("lock-mac"))
    @Test fun cards_warnings() = cards(off.copy(on = true, variant = "shield", line = onLine,
        warnings = listOf(InsomniaWarning("w-1", "battery_low", "Your Mac’s battery is at 12%. Plug it in, or it sleeps soon.", null)),
        helper = com.ferb.mobile.InsomniaHelper("failed", null, "FERB’s helper on your Mac can’t cover the screen: it needs Accessibility in System Settings.", null)),
        "phonemore.mac.cards--warnings")
    @Test fun cards_ending() = cards(off.copy(on = true, variant = "shield", line = onLine), "phonemore.mac.cards--ending", setOf("insomnia-end"))
    @Test fun cards_screen_use() = cards(null, "phonemore.mac.cards--screen-use", screenUse = true)
    @Test fun cards_screen_use_saving() = cards(null, "phonemore.mac.cards--screen-use:-asking-again", setOf("screen-use"), screenUse = true)

    // ---- phonemore.files ---------------------------------------------------------------------------------------------

    private val day = 1_764_892_800L // a Thursday in December, as seconds
    private fun e(name: String, dir: Boolean = false, size: ULong = 0uL) =
        com.ferb.mobile.FileEntry(name, "/Users/sam/Documents/$name", dir, false, size, day, false)
    private fun found(name: String, path: String, dir: Boolean = false, size: ULong = 0uL, source: String = "", at: String? = null, task: String? = null) =
        com.ferb.mobile.FoundFile(name, path, dir, size, day, source, at, null, task)
    private val recent = com.ferb.mobile.RecentFiles(listOf(
        found("Lisbon weekend.pdf", "/Users/sam/Documents/Lisbon weekend.pdf", size = 1_200_000uL, source = "made", task = "Plan the weekend in Lisbon"),
        found("IMG_2041.jpg", "/Users/sam/Downloads/FERB from phone/IMG_2041.jpg", size = 2_400_000uL, source = "sent"),
        found("Tax return 2025.pdf", "/Users/sam/Documents/Taxes/Tax return 2025.pdf", size = 840_000uL, source = "fetched"),
    ), 0uL)
    private val counts = mapOf("~/Desktop" to 14L, "~/Documents" to 212L, "~/Downloads" to 38L)
    private val docs = com.ferb.mobile.Folder("/Users/sam/Documents", "/Users/sam", false, listOf(
        e("Bills", dir = true), e("Flat", dir = true), e("Lease.pdf", size = 1_100_000uL), e("Notes.txt", size = 4_000uL),
    ), 4uL, false, 0uL, null)

    private fun files(ui: UiState, name: String, transfers: List<com.ferb.app.model.Transfer> = emptyList()) {
        vm.transfers.setForTest(transfers)
        compose.setContent { Frame(noon, ui, PhoneTab.FILES) }
        shoot(name)
    }

    @Test fun files_places() = files(base.copy(files = FilesUi(counts = counts, recent = recent)), "phonemore.files--places-and-recent")
    @Test fun files_loading() = files(base.copy(files = FilesUi()), "phonemore.files--loading")
    @Test fun files_nothing_recent() = files(base.copy(files = FilesUi(counts = counts, recent = com.ferb.mobile.RecentFiles(emptyList(), 0uL))),
        "phonemore.files--nothing-recent-yet")
    @Test fun files_couldnt_open() = files(base.copy(files = FilesUi(counts = counts, recent = recent, problem = Note(R.string.err_offline),
        failedPath = "~/Documents")), "phonemore.files--couldn’t-open")
    @Test fun files_relay() = files(base.copy(link = FakePhone.status(path = LinkPath.PUBLIC_RELAY), files = FilesUi(counts = counts, recent = recent)),
        "phonemore.files--not-on-the-shared-relay")
    @Test fun files_opening() = files(base.copy(files = FilesUi(counts = counts, recent = recent, loading = "~/Documents")), "phonemore.files--opening-a-place")
    @Test fun folder_rows() = files(base.copy(files = FilesUi(folder = docs)), "phonemore.files.folder--rows")
    @Test fun folder_empty() = files(base.copy(files = FilesUi(folder = docs.copy(entries = emptyList(), total = 0uL))), "phonemore.files.folder--empty")
    @Test fun folder_loading() = files(base.copy(files = FilesUi(folder = docs, loading = "/Users/sam/Documents/Flat")), "phonemore.files.folder--loading")
    @Test fun folder_long() = files(base.copy(files = FilesUi(folder = docs.copy(total = 212uL, cut = true, next = "p2"))), "phonemore.files.folder--long-folder")
    @Test fun folder_more() = files(base.copy(files = FilesUi(folder = docs.copy(total = 212uL, cut = true, next = "p2")), busy = setOf("more")),
        "phonemore.files.folder--loading-more")
    @Test fun folder_whole() = files(base.copy(files = FilesUi(folder = docs), busy = setOf("tree")), "phonemore.files.folder--getting-the-whole-folder")
    @Test fun search_looking() = files(base.copy(files = FilesUi(search = SearchUi("lease", null))), "phonemore.files.search--looking")
    @Test fun search_found() = files(base.copy(files = FilesUi(search = SearchUi("flat", null, loading = false, found = com.ferb.mobile.FoundFiles("/Users/sam", "flat", listOf(
        found("Flat", "/Users/sam/Documents/Flat", dir = true),
        found("Flat inventory.pdf", "/Users/sam/Documents/Flat/Flat inventory.pdf", size = 1_100_000uL),
        found("flat-plan.png", "/Users/sam/Downloads/flat-plan.png", size = 640_000uL),
    ), 3_000uL, 0uL, false, false, 0uL, null)))), "phonemore.files.search--found")
    @Test fun search_none() = files(base.copy(files = FilesUi(search = SearchUi("zebra", null, loading = false,
        found = com.ferb.mobile.FoundFiles("/Users/sam", "zebra", emptyList(), 3_000uL, 0uL, false, false, 0uL, null)))), "phonemore.files.search--nothing-found")

    private fun t(phase: com.ferb.app.model.Phase, done: Long, problem: Note? = null, way: com.ferb.app.model.Way = com.ferb.app.model.Way.FETCH) =
        com.ferb.app.model.Transfer("k1", way, "Lease.pdf", "/x/l", "~/Documents/Lease.pdf", done, 3_800_000, phase, problem = problem)
    private val placesUi get() = base.copy(files = FilesUi(counts = counts, recent = recent))

    @Test fun tr_fetching() = files(placesUi, "phonemore.files.transfers--fetching", listOf(t(com.ferb.app.model.Phase.RUNNING, 2_300_000)))
    @Test fun tr_paused() = files(placesUi, "phonemore.files.transfers--paused", listOf(t(com.ferb.app.model.Phase.PAUSED, 2_300_000)))
    @Test fun tr_failed() = files(placesUi, "phonemore.files.transfers--failed", listOf(t(com.ferb.app.model.Phase.FAILED, 2_300_000, Note(R.string.err_offline))))
    @Test fun tr_waiting() = files(placesUi, "phonemore.files.transfers--waiting-for-a-better-path", listOf(t(com.ferb.app.model.Phase.WAITING_PATH, 2_300_000)))
    @Test fun tr_fetched() = files(placesUi, "phonemore.files.transfers--fetched", listOf(t(com.ferb.app.model.Phase.DONE, 3_800_000)))
    @Test fun tr_sending_several() = files(placesUi, "phonemore.files.transfers--sending-several", listOf(
        com.ferb.app.model.Transfer("b1.0", com.ferb.app.model.Way.SEND, "Plan.pdf", "/x/a", null, 3_000_000, 3_000_000, com.ferb.app.model.Phase.DONE, batch = "b1"),
        com.ferb.app.model.Transfer("b1.1", com.ferb.app.model.Way.SEND, "Budget.xlsx", "/x/b", null, 8_000_000, 20_000_000, com.ferb.app.model.Phase.RUNNING, batch = "b1"),
        com.ferb.app.model.Transfer("b1.2", com.ferb.app.model.Way.SEND, "Notes.txt", "/x/c", null, 0, 18_000_000, com.ferb.app.model.Phase.RUNNING, batch = "b1"),
    ))
}
