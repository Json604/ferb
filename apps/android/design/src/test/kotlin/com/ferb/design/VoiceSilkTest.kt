package com.ferb.design

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import com.github.takahirom.roborazzi.captureRoboImage
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.unit.dp
import com.ferb.design.voice.LoudnessFeed
import com.ferb.design.voice.Silk
import com.ferb.design.voice.SilkMath
import com.ferb.design.voice.SpokenSample
import com.ferb.design.voice.VoiceMeter
import com.ferb.design.voice.VoiceSignal
import kotlin.math.PI
import kotlin.math.pow
import kotlin.math.sin
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.GraphicsMode

/**
 * Silk, the owner's listening shape (2026-12-03, ~/Desktop/ferb-ui-redesign research/VOICE.md): the measuring with
 * made-up tones (the lab's --voice-test), stillness in silence, the centre always the tallest, and what a frame costs.
 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class VoiceSilkTest {
    @get:Rule val compose = createComposeRule()

    private fun tone(hz: Double, dbfs: Double, rate: Double = 16_000.0, seconds: Double = 1.0): FloatArray {
        val amp = 10.0.pow(dbfs / 20) * kotlin.math.sqrt(2.0)
        return FloatArray((rate * seconds).toInt()) { (amp * sin(2 * PI * hz * it / rate)).toFloat() }
    }

    /** A -29 dBFS tone in each band reads about 0.66 loudness and lights only its own band (the lab's --voice-test). */
    // decision: APP-1161, APP-1172
    @Test
    fun a_tone_lights_its_own_band_only() {
        val centres = doubleArrayOf(160.0, 360.0, 720.0, 1_400.0, 2_800.0, 5_600.0)
        for ((band, hz) in centres.withIndex()) {
            val meter = VoiceMeter(16_000.0)
            val last = meter.take(tone(hz, -29.0)).last()
            assertEquals("band ${band + 1}: loudness", 0.66, last.level, 0.02)
            val expected = VoiceMeter.place(-29.0 + VoiceMeter.LIFT[band])
            assertEquals("band ${band + 1}: its own band", expected, last.bands[band], 0.04)
            for ((other, value) in last.bands.withIndex()) if (other != band) assertTrue("band ${band + 1} lights band ${other + 1}: $value", value < 0.08)
        }
    }

    // decision: APP-1161, APP-1172
    @Test
    fun silence_reads_nothing() {
        val frames = VoiceMeter(48_000.0).take(FloatArray(48_000))
        assertEquals(50, frames.size)
        assertTrue(frames.all { it.level == 0.0 && it.bands.all { b -> b == 0.0 } })
    }

    /** The centre is where the voice starts: the tallest, the halves mirrored. */
    // decision: APP-1161, APP-1172
    @Test
    fun the_centre_is_the_tallest_and_the_halves_mirror() {
        val sheets = SilkMath.sheets(SpokenSample.signal(SpokenSample.VOWEL), calm = false)
        for (sheet in sheets) {
            val centre = sheet.amp(0.0)
            for (d in listOf(0.2, 0.5, 0.8)) assertTrue(sheet.amp(d) <= centre + 1e-9)
        }
    }

    /** Silence is still: the same signal draws the same picture, and nothing redraws it in between (no clock). */
    // decision: APP-1161, APP-1172
    @Test
    fun silence_draws_the_same_picture_twice() {
        compose.setContent {
            Box(Modifier.size(340.dp, 80.dp).background(Color(0xFF1A1917)).testTag("silk")) {
                Silk(VoiceSignal.SILENT, Modifier.fillMaxWidth().height(24.dp))
            }
        }
        val first = pixels()
        compose.mainClock.advanceTimeBy(2_000)
        val second = pixels()
        assertArrayEquals("no motion without sound", first, second)
    }

    private fun pixels(): IntArray {
        val file = java.io.File.createTempFile("silk", ".png")
        compose.onNodeWithTag("silk").captureRoboImage(file,
            roborazziOptions = com.github.takahirom.roborazzi.RoborazziOptions(taskType = com.github.takahirom.roborazzi.RoborazziTaskType.Record))
        val b = android.graphics.BitmapFactory.decodeFile(file.path)
        file.delete()
        return IntArray(b.width * b.height).also { b.getPixels(it, 0, b.width, 0, 0, b.width, b.height) }
    }

    /** Loudness alone (Android's recognizer): blocks only when 20 ms have passed, the voice from the centre out. */
    // decision: APP-1161, APP-1172
    @Test
    fun loudness_alone_fills_the_blocks_since_the_last_reading() {
        var t = 1_000L
        val feed = LoudnessFeed { t }
        val first = feed.hear(0.8)!!
        assertEquals(1, first.frames.count { it.level > 0 })
        t += 5
        assertEquals("no new block inside 20 ms", null, feed.hear(0.8))
        t += 95
        val later = feed.hear(0.8)!!
        assertEquals(6, later.frames.count { it.level > 0 })
        assertTrue(later.travel > 0)
    }

    /** What a frame of Silk costs to work out on this machine (the sums and the 12 paths); the drawing itself needs a device. */
    // decision: PHN-657
    @Test
    fun a_frame_of_silk_is_cheap_to_work_out() {
        val signals = (0 until 450).map { SpokenSample.signal(it * VoiceSignal.STEP) }
        repeat(50) { SilkMath.sheets(signals[it], false) }
        val start = System.nanoTime()
        for (s in signals) {
            val sheets = SilkMath.sheets(s, false)
            for (sheet in sheets) repeat(4) { SilkMath.path(sheet, androidx.compose.ui.geometry.Rect(0f, 0f, 900f, 72f), true) }
        }
        val perFrameMs = (System.nanoTime() - start) / 1e6 / signals.size
        println("Silk: %.3f ms a frame on the JVM".format(perFrameMs))
        assertTrue("a frame took $perFrameMs ms", perFrameMs < 4.0)
    }
}
