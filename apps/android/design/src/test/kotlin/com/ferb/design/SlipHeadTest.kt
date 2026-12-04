package com.ferb.design

import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import com.ferb.design.components.PhoneSlip
import com.ferb.design.components.SlipState
import com.ferb.design.components.SlipWords
import com.ferb.design.components.slipProgress
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/**
 * The top of a request's card. The owner, 2026-12-04: "remove this green tick from phone and mac app both" (APP-1185),
 * of the bold task name above it "ofc remove it" (APP-1187), and, shown how a request looked before the redesign, "yeah
 * its good" (APP-1188): no row at its top (no name, no state words); its colour says where it stands and how far it got
 * is a line at its bottom. The Mac's SlipHeadTests and the iPhone's are the same.
 */
@RunWith(RobolectricTestRunner::class)
@Config(qualifiers = "w412dp-h700dp-port-mdpi")
class SlipHeadTest {
    @get:Rule val compose = createComposeRule()

    // decision: APP-1187, APP-1188, APP-1185
    @Test
    fun noTopRowAndHowFarItGotAtTheBottom() {
        val words = SlipWords()
        assertNull(slipProgress(SlipState.Done, words, null))
        assertNull(slipProgress(SlipState.Working(0, 1, "Running a command"), words, null))
        assertEquals("1 of 3", slipProgress(SlipState.Working(1, 3, null), words, null))
        assertEquals("1 of 2 done", slipProgress(SlipState.Done, words, 1 to 2))

        compose.setContent { PhoneSlip("Pair phone with ADB", SlipState.Asks("Which phone?")) }
        compose.onNodeWithText("Pair phone with ADB").assertDoesNotExist()
        compose.onNodeWithText("Waiting for you").assertDoesNotExist()
        compose.onNodeWithText("Which phone?").assertExists()
    }
}
