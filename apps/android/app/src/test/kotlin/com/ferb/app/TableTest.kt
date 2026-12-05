package com.ferb.app

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.getBoundsInRoot
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.lifecycle.SavedStateHandle
import androidx.test.core.app.ApplicationProvider
import com.ferb.app.model.AnswerUi
import com.ferb.app.model.ChatRow
import com.ferb.app.model.LocalFiles
import com.ferb.app.model.Present
import com.ferb.app.ui.Host
import com.ferb.app.ui.Main
import com.ferb.core.KeyHealth
import com.ferb.core.KeyState
import com.ferb.design.Phone
import com.ferb.design.components.CellAlign
import com.ferb.design.components.FerbRichBubble
import com.ferb.design.components.PhoneTab
import com.ferb.design.components.RichBlock
import com.ferb.design.components.RichBlocks
import com.ferb.design.components.onBlack
import com.ferb.design.preview.labMoment
import com.ferb.design.screens.LabAndroidChrome
import com.ferb.design.screens.PhoneInsets
import com.ferb.design.screens.PhoneScreen
import com.github.takahirom.roborazzi.RoborazziOptions
import com.github.takahirom.roborazzi.RoborazziTaskType
import com.github.takahirom.roborazzi.captureRoboImage
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import java.io.File

/**
 * A Markdown table in FERB's words draws as a table (kb PHN-901): the library's cells, header and `:---:` alignment
 * reach the design; each row's cells share one height; a table that fits fills the bubble, one that can't scrolls
 * sideways inside it. Goldens: his table, a wide one and a short one, at night and noon.
 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w412dp-h1000dp-port-mdpi")
class TableTest {
    @get:Rule val compose = createComposeRule()

    companion object {
        /** The owner's table (his phone's picture, 2026-12-05). */
        const val HIS = "Comparison with FERB:\n\n" +
            "| Use case | Better fit |\n|---|---|\n" +
            "| Proactive morning briefs and periodic monitoring of connected business accounts | Claude Duet |\n" +
            "| WhatsApp | FERB for your own chats on this Mac |\n" +
            "| Booking, forms and anything that needs your **logged-in** browser | FERB, in your own apps |\n" +
            "| Questions where both are comparable | Either |\n"
        const val WIDE = "The three plans side by side:\n\n" +
            "| Plan | Monthly price | Storage included | What sharing allows |\n|:---|---:|:---:|---|\n" +
            "| Individual | \$9.99 | 100 GB | Only you, on every device |\n" +
            "| Family | \$16.99 | 2 TB | Up to five people, each with private folders |\n" +
            "| Professional | \$29.99 | 5 TB | Unlimited collaborators with `admin` controls ([details](https://example.com/plans)) |\n"
        const val SHORT = "This weekend:\n\n| Day | High |\n|---|---:|\n| Saturday | 14° |\n| Sunday | 11° |\n"
    }

    private fun blocks(md: String) = com.ferb.mobile.richText(md).map { Present.block(it) }
    private fun table(md: String) = blocks(md).filterIsInstance<RichBlock.Table>().single()
    private fun text(runs: List<com.ferb.design.components.RichRun>) = runs.joinToString("") { it.text }

    // decision: PHN-901
    @Test
    fun the_library_hands_over_cells_header_and_alignment() {
        val his = table(HIS)
        assertEquals(listOf("Use case", "Better fit"), his.header.map(::text))
        assertEquals(4, his.rows.size)
        assertEquals("WhatsApp", text(his.rows[1][0]))
        assertTrue(his.rows[2][0].any { it.bold && it.text == "logged-in" })
        assertEquals(listOf(CellAlign.LEADING, CellAlign.LEADING), his.align)
        val wide = table(WIDE)
        assertEquals(listOf(CellAlign.LEADING, CellAlign.TRAILING, CellAlign.CENTER, CellAlign.LEADING), wide.align)
        assertTrue(wide.rows[2][3].any { it.code && it.text == "admin" })
        assertTrue(wide.rows[2][3].any { it.link == "https://example.com/plans" })
    }

    @Composable
    private fun Bubble(md: String, width: Dp = 330.dp) {
        Box(Modifier.width(width).testTag("bubble")) {
            FerbRichBubble { RichBlocks(blocks(md), onBlack, "t") }
        }
    }

    private fun bounds(text: String) = compose.onNodeWithText(text, substring = true, useUnmergedTree = true).getBoundsInRoot()

    // decision: PHN-901
    @Test
    fun each_row_is_as_tall_as_its_tallest_cell_and_the_table_stays_in_the_bubble() {
        compose.setContent { Bubble(HIS) }
        compose.waitForIdle()
        val rows = listOf(
            "Use case" to "Better fit",
            "Proactive morning briefs" to "Claude Duet",
            "WhatsApp" to "FERB for your own chats",
            "Booking, forms" to "FERB, in your own apps",
            "Questions where both" to "Either",
        )
        val bubble = compose.onNodeWithTag("bubble").getBoundsInRoot()
        var below = Dp.Unspecified
        for ((left, right) in rows) {
            val a = bounds(left)
            val b = bounds(right)
            assertEquals("row of $left: both cells start together", a.top.value, b.top.value, 0.5f)
            if (below != Dp.Unspecified) assertTrue("row of $left starts under the row above", a.top >= below - 0.5.dp)
            below = maxOf(a.bottom, b.bottom)
            assertTrue("$right stays inside the bubble", b.right <= bubble.right)
            assertTrue("$left sits left of $right", a.right <= b.left + 0.5.dp)
        }
        // the long cell wrapped: its row is taller than the one-line row under it
        val tall = bounds("Proactive morning briefs")
        val short = bounds("WhatsApp")
        assertTrue(tall.bottom - tall.top > (short.bottom - short.top) * 1.5f)
        // nothing to scroll: the table fits
        compose.onNodeWithTag("bubble").assertNoScroller()
    }

    // decision: PHN-901
    @Test
    fun a_table_too_wide_for_the_bubble_scrolls_inside_it_and_the_bubble_keeps_its_width() {
        compose.setContent { Bubble(WIDE) }
        compose.waitForIdle()
        val bubble = compose.onNodeWithTag("bubble").getBoundsInRoot()
        assertTrue(bubble.right - bubble.left <= 330.dp + 0.5.dp)
        val scroller = compose.onNode(SemanticsMatcher.keyIsDefined(SemanticsProperties.HorizontalScrollAxisRange), useUnmergedTree = true)
        val range = scroller.fetchSemanticsNode().config[SemanticsProperties.HorizontalScrollAxisRange]
        assertTrue("it scrolls sideways", range.maxValue() > 0f)
        val box = scroller.getBoundsInRoot()
        assertTrue("its place stays inside the bubble", box.right <= bubble.right && box.left >= bubble.left)
        // rows still line up while scrolled
        val a = bounds("Professional")
        val b = bounds("\$29.99")
        assertEquals(a.top.value, b.top.value, 0.5f)
    }

    private fun androidx.compose.ui.test.SemanticsNodeInteraction.assertNoScroller() {
        val found = compose.onAllNodes(SemanticsMatcher.keyIsDefined(SemanticsProperties.HorizontalScrollAxisRange), useUnmergedTree = true)
            .fetchSemanticsNodes().map { it.config[SemanticsProperties.HorizontalScrollAxisRange].maxValue() }
        assertTrue("no sideways scrolling for a table that fits: $found", found.all { it == 0f })
    }

    // ---- pictures: his table, a wide one and a short one, in the real chat at night and noon ----------------------

    private val phone = FakePhone()
    private val vm by lazy {
        FerbViewModel(phone, Session { 0L }, Prefs(ApplicationProvider.getApplicationContext()), { true }, null, SavedStateHandle(),
            LocalFiles(java.nio.file.Files.createTempDirectory("ferb-tables").toFile()) { null }, account = testAccount())
    }
    private val host = object : Host {
        override fun stayConnected(on: Boolean) {}
        override fun blockScreenshots(on: Boolean) {}
        override fun askNotifications() {}
        override fun pickFiles(forChat: Boolean) {}
        override fun handOut(key: String, file: File, name: String, share: Boolean) {}
    }
    private val base = UiState(gate = Gate.MAIN, link = FakePhone.status(), keys = KeyHealth(KeyState.OK, KeyState.OK, KeyState.OK), conversation = "c1")

    private fun shot(asked: String, md: String, name: String, hour: Double) {
        val answer = AnswerUi(true, blocks(md), md, null, emptyList(), emptyList(), emptyList(), emptyList(), emptyList(), emptyList(), emptyList(), null)
        val rows = listOf(ChatRow.Owner("o1", asked, emptyList(), null), ChatRow.Answer("o1:answer", answer))
        compose.setContent {
            Box(Modifier.size(Phone.frameWidth, Phone.frameHeight).testTag("phone")) {
                PhoneScreen(labMoment(hour), insets = PhoneInsets.Lab, glide = false, sheet = { LabAndroidChrome() }) {
                    Main(vm, base.copy(rows = rows), PhoneTab.CHAT, home = false, PhoneInsets.Lab, labMoment(hour), host)
                }
            }
        }
        compose.mainClock.autoAdvance = false
        repeat(40) { compose.mainClock.advanceTimeByFrame() }
        compose.onNodeWithTag("phone").captureRoboImage("src/test/screenshots/$name.png", roborazziOptions = ScreenShotsTest.options)
        System.getenv("FERB_TABLE_SHOTS")?.takeIf { it.isNotBlank() }?.let { dir ->
            File(dir).mkdirs()
            compose.onNodeWithTag("phone").captureRoboImage(File(dir, "android-$name.png"), roborazziOptions = RoborazziOptions(taskType = RoborazziTaskType.Record))
        }
    }

    // decision: PHN-901
    @Test fun his_table_night() = shot("How does Claude Duet compare with FERB?", HIS, "table-his-night", 22.5)

    // decision: PHN-901
    @Test fun his_table_noon() = shot("How does Claude Duet compare with FERB?", HIS, "table-his-noon", 12.5)

    // decision: PHN-901
    @Test fun wide_table_night() = shot("Compare the storage plans", WIDE, "table-wide-night", 22.5)

    // decision: PHN-901
    @Test fun wide_table_noon() = shot("Compare the storage plans", WIDE, "table-wide-noon", 12.5)

    // decision: PHN-901
    @Test fun short_table_night() = shot("Weekend weather?", SHORT, "table-short-night", 22.5)

    // decision: PHN-901
    @Test fun short_table_noon() = shot("Weekend weather?", SHORT, "table-short-noon", 12.5)
}
