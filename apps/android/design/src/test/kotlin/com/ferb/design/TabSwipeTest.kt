package com.ferb.design

import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.BasicText
import androidx.compose.runtime.MutableFloatState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipeLeft
import androidx.compose.ui.test.swipeRight
import androidx.compose.ui.test.swipeUp
import androidx.compose.ui.unit.dp
import com.ferb.design.components.LocalTabSwipe
import com.ferb.design.components.PhoneTab
import com.ferb.design.components.TabBarHost
import com.ferb.design.components.TopBar
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/**
 * Swipe left and right between the tabs (the owner, 2026-12-03): a sideways drag on a page lands on the next tab and
 * back, the bar's pill goes with the finger, a drag up and down stays the page's, and a row that scrolls sideways keeps
 * its own drag.
 */
@RunWith(RobolectricTestRunner::class)
@Config(qualifiers = "w412dp-h900dp-port-mdpi")
class TabSwipeTest {
    @get:Rule val compose = createComposeRule()

    private var tab by mutableStateOf(PhoneTab.CHAT)
    private var swipe: MutableFloatState? = null
    private var composedChat = mutableIntStateOf(0)

    private fun show() = compose.setContent {
        TabBarHost(Modifier.fillMaxSize()) {
            swipe = LocalTabSwipe.current
            TabSwipe(tab, enabled = true, onSwiped = { tab = it }, neighbour = { Page(it) }) { Page(tab) }
        }
    }

    @androidx.compose.runtime.Composable
    private fun Page(t: PhoneTab) {
        if (t == PhoneTab.CHAT) androidx.compose.runtime.SideEffect { composedChat.intValue++ }
        Column(Modifier.fillMaxSize().background(Color.White)) {
            TopBar(t, onTab = { tab = it })
            BasicText(t.title)
            // a row that scrolls sideways (the file tiles' kind)
            Row(Modifier.fillMaxWidth().height(80.dp).horizontalScroll(rememberScrollState()).testTag("tiles-${t.name}")) {
                repeat(12) { Box(Modifier.size(64.dp).background(Color.Gray)); Box(Modifier.width(8.dp)) }
            }
        }
    }

    // decision: APP-1161
    @Test
    fun a_sideways_drag_lands_on_the_next_tab_and_back() {
        show()
        compose.onNodeWithTag("tab-swipe").performTouchInput { swipeLeft(startX = width * 0.8f, endX = width * 0.1f, durationMillis = 300) }
        compose.waitForIdle()
        assertEquals(PhoneTab.TASKS, tab)
        compose.onNodeWithTag("tab-swipe").performTouchInput { swipeRight(startX = width * 0.2f, endX = width * 0.9f, durationMillis = 300) }
        compose.waitForIdle()
        assertEquals(PhoneTab.CHAT, tab)
        // no wrap at the first tab
        compose.onNodeWithTag("tab-swipe").performTouchInput { swipeRight(startX = width * 0.2f, endX = width * 0.9f, durationMillis = 300) }
        compose.waitForIdle()
        assertEquals(PhoneTab.CHAT, tab)
    }

    /** While the finger is down the pill has gone part of the way, and only the offsets moved: the page did not recompose. */
    // decision: APP-1161, PHN-657
    @Test
    fun the_pill_follows_the_finger_and_the_page_stays_composed() {
        show()
        compose.waitForIdle()
        val before = composedChat.intValue
        compose.onNodeWithTag("tab-swipe").performTouchInput {
            down(center.copy(y = height * 0.6f))
            repeat(10) { moveBy(androidx.compose.ui.geometry.Offset(-20f, 0f)) }
        }
        compose.waitForIdle()
        val f = swipe!!.floatValue
        assertTrue("the pill follows: $f", f > 0.2f && f < 1f)
        assertEquals("the page recomposed while dragged", before, composedChat.intValue)
        compose.onNodeWithTag("tab-swipe").performTouchInput { up() }
    }

    // decision: APP-1161
    @Test
    fun up_and_down_and_a_sideways_row_keep_their_own_drag() {
        show()
        compose.onNodeWithTag("tab-swipe").performTouchInput { swipeUp() }
        compose.waitForIdle()
        assertEquals(PhoneTab.CHAT, tab)
        compose.onNodeWithTag("tiles-CHAT").performTouchInput { swipeLeft(durationMillis = 300) }
        compose.waitForIdle()
        assertEquals("the row took its own drag", PhoneTab.CHAT, tab)
    }

    // decision: APP-1161
    /** The owner's video (2026-12-04): the bar kept the old tab for most of a second after the page had landed. */
    @Test
    fun a_swipe_changes_the_tab_as_soon_as_its_page_is_in_place() {
        show()
        compose.mainClock.autoAdvance = false
        compose.onNodeWithTag("tab-swipe").performTouchInput { swipeLeft(startX = width * 0.8f, endX = width * 0.1f, durationMillis = 300) }
        var waited = 0L
        while (tab != PhoneTab.TASKS && waited < 2000) { compose.mainClock.advanceTimeBy(16); waited += 16 }
        assertEquals(PhoneTab.TASKS, tab)
        assertTrue("the tab changed ${waited} ms after the finger left", waited <= 50)
        compose.mainClock.autoAdvance = true
    }
}
