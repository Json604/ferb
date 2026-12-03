package com.ferb.design

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshots.Snapshot
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.unit.dp
import com.ferb.design.components.PhoneLiveLine
import com.ferb.design.components.PhoneText
import com.github.takahirom.roborazzi.RoborazziOptions
import com.github.takahirom.roborazzi.RoborazziTaskType
import com.github.takahirom.roborazzi.captureRoboImage
import java.io.File
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * A running task's live line sweeps (owner 2026-12-03: "the grey/black color moving the words like it happens in most
 * of the chat steps"): the band's phase is read only while drawing, so a sweeping line redraws itself alone and never
 * recomposes or lays anything out. The same numbers as FERB.app and the iPhone. (A test clock cancels endless
 * animations, so the sweep's own clock is stood in for by a phase the test moves; Robolectric draws only when asked, so
 * the redraw itself shows in the pictures, not in a count.)
 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w480dp-h200dp-port-xhdpi")
class ShimmerTest {
    @get:Rule val compose = createComposeRule()

    @Before fun count() = Runs.install()

    @After fun stop() = Runs.uninstall()

    // decision: APP-1169
    @Test
    fun the_same_sweep_as_the_mac_and_the_iphone() {
        assertEquals(1800, Shimmer.PERIOD_MS)
        assertEquals(6f, Shimmer.BAND_EMS)
        assertEquals(-42f, Shimmer.centre(0f, 300f, 84f))
        assertEquals(342f, Shimmer.centre(1f, 300f, 84f))
        // a lighter band over the grey words on FERB's dark surface, a darker one over grey words on paper
        assertEquals(androidx.compose.ui.graphics.Color.White, Shimmer.highlight(PhoneTone.onFerbDim))
        assertEquals(androidx.compose.ui.graphics.Color.Black, Shimmer.highlight(PhoneTone.onPaperDim))
    }

    // decision: APP-1169, PHN-711
    @Test
    fun a_sweep_redraws_the_line_alone_and_lays_nothing_out() {
        var phase by mutableFloatStateOf(0f)
        var layouts = 0
        compose.setContent {
            Box(Modifier.background(PhoneTone.ferb).padding(12.dp).layout { measurable, constraints ->
                layouts++
                val placeable = measurable.measure(constraints)
                layout(placeable.width, placeable.height) { placeable.place(0, 0) }
            }) {
                PhoneText("Reading the opening hours on three sites", PhoneInk.NOTE, PhoneTone.onFerbDim,
                    Modifier.shimmerDraw(androidx.compose.ui.graphics.Color.White, 84f) { phase })
            }
        }
        compose.waitForIdle()
        assertTrue("the line was laid out when shown", layouts > 0)
        compose.mainClock.autoAdvance = false
        Runs.reset()
        layouts = 0
        repeat(30) {
            phase = it / 30f
            Snapshot.sendApplyNotifications()
            compose.mainClock.advanceTimeByFrame()
        }
        assertEquals("nothing laid out while it swept", 0, layouts)
        assertEquals("nothing recomposed while it swept", 0, Runs.of("com.ferb.design.components.PhoneText"))
    }

    /** Three stills of the sweep for the owner's look (FERB_SHIMMER_PICTURES names a folder; never part of the suite). */
    @Test
    fun pictures_of_the_sweep() {
        val folder = System.getenv("FERB_SHIMMER_PICTURES") ?: return
        val record = RoborazziOptions(taskType = RoborazziTaskType.Record)
        var phase by mutableFloatStateOf(0.2f)
        var rest by mutableStateOf(false)
        compose.mainClock.autoAdvance = false
        compose.setContent {
            Box(Modifier.testTag("line").background(PhoneTone.ferb).padding(16.dp)) {
                // the live line as the slip draws it, at rest (what a golden shows), or its words at a point of the sweep
                if (rest) PhoneLiveLine("Reading the opening hours on three sites")
                else PhoneText("Reading the opening hours on three sites", PhoneInk.NOTE, PhoneTone.onFerbDim,
                    Modifier.liveShimmer(true, PhoneTone.onFerbDim, PhoneInk.NOTE.size, phase = phase), maxLines = 1)
            }
        }
        for ((i, p) in listOf(0.25f, 0.5f, 0.75f).withIndex()) {
            phase = p
            Snapshot.sendApplyNotifications()
            compose.mainClock.advanceTimeByFrame()
            compose.onNodeWithTag("line").captureRoboImage(File(folder, "android-${i + 1}.png").path, roborazziOptions = record)
        }
        rest = true
        Snapshot.sendApplyNotifications()
        compose.mainClock.advanceTimeByFrame()
        compose.onNodeWithTag("line").captureRoboImage(File(folder, "android-at-rest.png").path, roborazziOptions = record)
    }
}
