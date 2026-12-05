package com.ferb.app

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.lifecycle.SavedStateHandle
import androidx.test.core.app.ApplicationProvider
import com.ferb.app.model.LocalFiles
import com.ferb.app.model.TaskList
import com.ferb.app.model.TaskTone
import com.ferb.app.model.Work
import com.ferb.app.model.WorkItem
import com.ferb.app.ui.Host
import com.ferb.app.ui.Main
import com.ferb.app.ui.Sheets
import com.ferb.core.KeyHealth
import com.ferb.core.KeyState
import com.ferb.design.Phone
import com.ferb.design.components.MarkKind
import com.ferb.design.components.PhoneTab
import com.ferb.design.preview.labMoment
import com.ferb.design.screens.LabAndroidChrome
import com.ferb.design.screens.PhoneInsets
import com.ferb.design.screens.PhoneScreen
import com.github.takahirom.roborazzi.RoborazziOptions
import com.github.takahirom.roborazzi.RoborazziTaskType
import com.github.takahirom.roborazzi.captureRoboImage
import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * The Tasks tab as FERB.app's Tasks list (the owner, 2026-12-05: "why not like mac???"): each task its name, its state
 * in its colour and Inspect, Stop task while it is still going, Answer request while a question waits; Inspect opens
 * the details in place and a tap never opens the chat or another day. Pictures go to the folder FERB_TASKS_SHOTS names.
 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w412dp-h1000dp-port-mdpi")
class TaskListTest {
    @get:Rule val compose = createComposeRule()

    private val dir: File? = System.getenv("FERB_TASKS_SHOTS")?.takeIf { it.isNotBlank() }?.let(::File)
    private val phone = FakePhone()
    private val vm by lazy {
        FerbViewModel(phone, Session { 0L }, Prefs(ApplicationProvider.getApplicationContext()), { true }, null, SavedStateHandle(),
            LocalFiles(java.nio.file.Files.createTempDirectory("ferb-task-list").toFile()) { null }, account = testAccount(), terminals = FakeTerminals())
    }
    private val host = object : Host {
        override fun stayConnected(on: Boolean) {}
        override fun blockScreenshots(on: Boolean) {}
        override fun askNotifications() {}
        override fun pickFiles(forChat: Boolean) {}
        override fun handOut(key: String, file: File, name: String, share: Boolean) {}
    }
    private val base = UiState(gate = Gate.MAIN, link = FakePhone.status(), keys = KeyHealth(KeyState.OK, KeyState.OK, KeyState.OK), conversation = "c1")

    private val work = Work(
        listOf(WorkItem(MarkKind.ASKING, "Pay the electricity bill", "Asks before paying $84.20 to Northgrid Energy", approvalId = "ap-9", taskId = "t-pay", status = "needs_user")),
        listOf(
            WorkItem(MarkKind.RUNNING, "Compare standing desks", "Comparing price and delivery", 1 to 3, taskId = "t-desk", status = "working",
                activity = listOf("Opened three shops", "Comparing price and delivery")),
            WorkItem(MarkKind.RUNNING, "Order printer ink", "waiting for your Mac to wake", taskId = "t-ink", paused = true, status = "paused"),
        ),
        listOf(
            WorkItem(MarkKind.DONE, "Back up the thesis folder", "Copied to the external drive", taskId = "t-backup", status = "done",
                answer = "Copied the thesis folder to the external drive.\nNothing was left out."),
            WorkItem(MarkKind.FAILED, "Download the October invoice", "The site asked for a code sent by text, and none arrived.", taskId = "t-invoice",
                status = "failed", answer = "The site asked for a code sent by text, and none arrived.\nAsk again when your phone can get texts."),
            WorkItem(MarkKind.DONE, "Clean up Downloads", "Stopped", taskId = "t-clean", status = "stopped"),
        ),
    )

    @Composable
    private fun Frame(ui: UiState) {
        Box(Modifier.size(Phone.frameWidth, Phone.frameHeight).testTag("phone")) {
            PhoneScreen(labMoment(12.5), insets = PhoneInsets.Lab, glide = false, season = false, seasonTime = 4.0, sheet = {
                Sheets(vm, ui, vm.sheet.value, PhoneInsets.Lab, host)
                LabAndroidChrome()
            }) { Main(vm, ui, PhoneTab.TASKS, home = false, PhoneInsets.Lab, labMoment(12.5), host) }
        }
    }

    private fun shoot(name: String) {
        compose.mainClock.autoAdvance = false
        repeat(30) { compose.mainClock.advanceTimeByFrame() }
        val d = dir ?: return
        d.mkdirs()
        compose.onNodeWithTag("phone").captureRoboImage(File(d, "$name.png"), roborazziOptions = RoborazziOptions(taskType = RoborazziTaskType.Record))
    }

    // decision: PHN-900
    @Test
    fun the_list_is_the_macs_running_first_in_its_words() {
        val lines = TaskList.lines(work)
        assertEquals(listOf("t-pay", "t-desk", "t-ink", "t-backup", "t-invoice", "t-clean"), lines.map { it.key })
        assertEquals(listOf("Needs your answer", "Comparing price and delivery", "Paused: waiting for your Mac to wake", "Done",
            "Couldn’t finish: The site asked for a code sent by text, and none arrived.", "Stopped by you"), lines.map { it.words })
        assertEquals(listOf(TaskTone.ASKS, TaskTone.RUNNING, TaskTone.PAUSED, TaskTone.DONE, TaskTone.FAILED, TaskTone.OTHER), lines.map { it.tone })
        assertEquals(listOf(true, true, true, false, false, false), lines.map { it.ongoing })
        assertEquals(listOf("ap-9", null, null, null, null, null), lines.map { it.question })
        assertEquals(TaskList.Counts(active = 2, paused = 1, kept = 0), TaskList.counts(lines))
    }

    // decision: PHN-900
    @Test
    fun a_row_shows_its_name_state_and_inspect_and_stop_only_while_going() {
        compose.setContent { Frame(base.copy(work = work)) }
        compose.onNodeWithText("Back up the thesis folder").assertExists()
        compose.onNodeWithText("Done").assertExists()
        compose.onNodeWithText("2 active · 1 paused").assertExists()
        assertEquals(6, compose.onAllNodesWithText("Inspect").fetchSemanticsNodes().size)
        // Stop task on the three still going (asking, running, paused), never on an ended one
        assertEquals(3, compose.onAllNodesWithText("Stop task").fetchSemanticsNodes().size)
        // Answer request only where a question waits
        assertEquals(1, compose.onAllNodesWithText("Answer request").fetchSemanticsNodes().size)
        shoot("android-tasks")
    }

    // decision: PHN-900
    @Test
    fun inspect_opens_the_details_in_place_and_the_tab_and_day_never_change() {
        compose.setContent { Frame(base.copy(work = work)) }
        val tab = vm.tab.value
        // a tap on the row's name opens nothing (it opened an earlier day's chat before)
        compose.onNodeWithText("Download the October invoice").performClick()
        compose.waitForIdle()
        assertEquals(tab, vm.tab.value)
        assertFalse(vm.earlier.value)
        assertNull(vm.sheet.value)
        // Inspect opens its details where it is, Hide details folds them
        compose.onAllNodesWithText("Inspect")[4].performClick()
        compose.waitForIdle()
        compose.onNodeWithText("Hide details").assertExists()
        compose.onNodeWithText("Task t-invoice").assertExists()
        compose.onNodeWithText("Ask again when your phone can get texts.", substring = true).assertExists()
        assertEquals(tab, vm.tab.value)
        assertFalse(vm.earlier.value)
        assertNull(vm.sheet.value)
        shoot("android-tasks-inspected")
        compose.mainClock.autoAdvance = true
        compose.onNodeWithText("Hide details").performClick()
        compose.waitForIdle()
        assertEquals(0, compose.onAllNodesWithText("Task t-invoice").fetchSemanticsNodes().size)
        assertEquals(6, compose.onAllNodesWithText("Inspect").fetchSemanticsNodes().size)
    }

    // decision: PHN-900
    @Test
    fun answer_request_goes_to_the_question_on_todays_composer() {
        compose.setContent { Frame(base.copy(work = work)) }
        compose.onNodeWithText("Answer request").performClick()
        compose.waitForIdle()
        assertEquals(PhoneTab.CHAT, vm.tab.value)
        assertFalse(vm.earlier.value)
    }
}
