package com.ferb.design

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.text.BasicText
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipeDown
import androidx.compose.ui.unit.dp
import com.ferb.design.components.HoldPull
import com.ferb.design.components.HoldPullState
import com.ferb.design.components.holdPull
import com.ferb.design.components.rememberHoldPull
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/**
 * The pull and hold at the top of today's chat, found on any scroll (the owner, 2026-12-04: "make the earlier message
 * scroll and hold even more sensitive so its easily discoverable on any scroll"): a short pull already starts the hold,
 * and a fling that reaches the top shows the mark as the list comes out and springs back, and never opens anything.
 * The app's ChatListTest pulls and holds the real chat; the iPhone's HoldPullTests are the same.
 */
@RunWith(RobolectricTestRunner::class)
@Config(qualifiers = "w412dp-h700dp-port-mdpi")
class HoldPullTest {
    @get:Rule val compose = createComposeRule()

    private class Rig(val list: LazyListState, val pull: HoldPullState, val opened: () -> Int)

    /** Forty rows on a list with a hold pull at its top, scrolled to [at]. */
    private fun rig(at: Int): Rig {
        var opened = 0
        lateinit var pull: HoldPullState
        val list = LazyListState(at)
        compose.setContent {
            pull = rememberHoldPull(enabled = true) { opened++ }
            Box(Modifier.fillMaxSize()) {
                LazyColumn(Modifier.fillMaxSize().holdPull(pull).testTag("list"), state = list) {
                    items(40) { BasicText("Row $it", Modifier.fillMaxWidth().height(48.dp)) }
                }
            }
        }
        compose.waitForIdle()
        return Rig(list, pull, { opened })
    }

    // decision: PHN-867, PHN-866
    @Test
    fun a_short_pull_starts_the_hold_and_the_hold_is_still_eight_tenths_of_a_second() {
        assertEquals(36.dp, HoldPull.reach)
        assertEquals(0.65f, HoldPull.FOLLOW)
        assertEquals("the list follows most of the finger's way", 65f, HoldPull.shown(100f, 1000f), 0.01f)
        assertEquals(800L, HoldPull.HOLD_MS)
        // the mark's foot rides above the first row where it is now, never over it
        for (s in 0..120 step 6) assertTrue(HoldPull.markFoot(56f, s.toFloat(), 10f) < 56f + s)
        val r = rig(0)
        compose.mainClock.autoAdvance = false
        // 84 dp of finger, the test's touch slop (16) and all: the list comes down past the reach and the ring fills
        compose.onNodeWithTag("list").performTouchInput {
            down(Offset(centerX, top + 100f))
            repeat(12) { moveBy(Offset(0f, 7f)) }
        }
        compose.mainClock.advanceTimeByFrame()
        assertTrue("a short pull is past the reach: ${r.pull.shown}", r.pull.shown >= 36f)
        compose.mainClock.advanceTimeBy(HoldPull.HOLD_MS - 150)
        assertFalse("the ring isn't full before 0.8 s", r.pull.full)
        compose.mainClock.advanceTimeBy(300)
        assertTrue("full after 0.8 s", r.pull.full)
        compose.onNodeWithTag("list").performTouchInput { up() }
        compose.mainClock.autoAdvance = true
        compose.waitForIdle()
        assertEquals(1, r.opened())
    }

    // decision: PHN-867
    @Test
    fun a_fling_that_reaches_the_top_shows_the_mark_springs_back_and_opens_nothing() {
        val r = rig(6)
        compose.mainClock.autoAdvance = false
        compose.onNodeWithTag("list").performTouchInput { swipeDown(startY = top + 20f, endY = bottom - 20f, durationMillis = 80) }
        var most = 0f
        repeat(150) {
            compose.mainClock.advanceTimeByFrame()
            most = maxOf(most, r.pull.shown)
            assertFalse("a peek never fills the ring", r.pull.progress > 0f || r.pull.full)
        }
        compose.mainClock.autoAdvance = true
        compose.waitForIdle()
        assertEquals("the fling reached the top", 0, r.list.firstVisibleItemIndex)
        assertTrue("the list came out by the reach, the mark with it: $most", most >= 35f)
        assertEquals("and sprang back", 0f, r.pull.shown)
        assertEquals("nothing opens by itself", 0, r.opened())
        assertEquals(0, r.list.firstVisibleItemScrollOffset)
    }

    /** Owner 2026-12-05: "shouldnt it change beased on state??? earler -> hold -> leave". */
    // decision: PHN-897
    @Test
    fun the_marks_words_follow_where_the_pull_stands() {
        assertEquals("Earlier messages", HoldPull.words(false, false, "Earlier messages", "Keep holding", "Let go to see them"))
        assertEquals("Keep holding", HoldPull.words(false, true, "Earlier messages", "Keep holding", "Let go to see them"))
        assertEquals("Let go to see them", HoldPull.words(true, true, "Earlier messages", "Keep holding", "Let go to see them"))
    }
}
