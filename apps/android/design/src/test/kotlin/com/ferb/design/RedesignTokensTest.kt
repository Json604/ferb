package com.ferb.design

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import org.junit.Assert.assertEquals
import org.junit.Test
import kotlin.math.roundToInt

/**
 * The phone's tokens are the owner's redesign's (kb APP-1161, T-1369): Kit.kt against the lab's tokens.json
 * (~/Desktop/ferb-ui-redesign, copied to src/test/resources/lab/redesign-tokens.json). When the lab changes: copy its
 * tokens.json again and follow the failures.
 */
class RedesignTokensTest {
    private val tokens = MiniJson.resource("lab/redesign-tokens.json").obj()

    private fun Color.hex(): String = "#%02X%02X%02X".format((red * 255).roundToInt(), (green * 255).roundToInt(), (blue * 255).roundToInt())

    private fun weight(name: String) = when (name) {
        "regular" -> FontWeight.Normal; "medium" -> FontWeight.Medium; "semibold" -> FontWeight.SemiBold; else -> error(name)
    }

    // decision: APP-1161, PHN-416
    @Test
    fun the_phones_surfaces_and_inks_are_the_redesigns() {
        val phone = tokens["color"].obj()["phone"].obj()
        val ours = mapOf(
            "ferb" to PhoneTone.ferb, "ferbLifted" to PhoneTone.ferbLifted, "ferbFill" to PhoneTone.ferbFill, "onFerbDim" to PhoneTone.onFerbDim,
            "paper" to PhoneTone.paper, "onPaperDim" to PhoneTone.onPaperDim, "onPaperFaint" to PhoneTone.onPaperFaint, "paperFill" to PhoneTone.paperFill,
            "paperLine" to PhoneTone.paperLine, "amber" to PhoneTone.amber, "amberOnPaper" to PhoneTone.amberOnPaper, "red" to PhoneTone.red,
            "redOnFerb" to PhoneTone.redOnFerb, "blueOnFerb" to PhoneTone.blueOnFerb,
        )
        for ((name, c) in ours) assertEquals(name, phone[name] as String, c.hex())
        val lamp = tokens["color"].obj()["lamp"].obj()
        assertEquals(lamp["amber"].obj()["value"], Lamp.amber.hex())
        assertEquals(lamp["green"].obj()["value"], Lamp.green.hex())
        assertEquals(lamp["red"].obj()["value"], Lamp.red.hex())
        assertEquals(lamp["redSoft"].obj()["value"], Lamps.redSoft.hex())
        assertEquals(lamp["orange"].obj()["value"], Lamps.orange.hex())
    }

    /** A card that asks is a deep amber over FERB's black, a failure deep red, paused a faint cool blue (owner, 3 December). */
    // decision: APP-1161
    @Test
    fun a_cards_state_is_a_deep_tint_of_ferbs_card() {
        assertEquals(Lamp.amber.copy(alpha = 0.22f), Tint.ASKS.wash)
        assertEquals(Lamp.red.copy(alpha = 0.22f), Tint.FAILED.wash)
        assertEquals("#3B82F6", Tint.PAUSED.wash.hex())
        assertEquals(0.13f, Tint.PAUSED.wash.alpha, 0.002f)
        assertEquals(Color.Transparent, Tint.NONE.wash)
    }

    // decision: APP-1161, PHN-409
    @Test
    fun eight_type_sizes_and_their_tracking() {
        val type = tokens["type"].obj()["phone"].obj()
        val ours = mapOf(
            "greeting" to PhoneInk.GREETING, "title" to PhoneInk.TITLE, "heading" to PhoneInk.HEADING, "body" to PhoneInk.BODY,
            "strong" to PhoneInk.STRONG, "note" to PhoneInk.NOTE, "label" to PhoneInk.LABEL, "caption" to PhoneInk.CAPTION,
        )
        assertEquals(type.keys, ours.keys)
        for ((name, role) in ours) {
            val t = type[name].obj()
            assertEquals("$name size", t["size"].num(), role.size.toDouble(), 0.0)
            assertEquals("$name weight", weight(t["weight"] as String), role.weight)
            assertEquals("$name tracking", (t["tracking"] as? Number)?.toDouble() ?: 0.0, role.tracking.toDouble(), 1e-6)
        }
    }

    // decision: APP-1161
    @Test
    fun four_radii_and_one_spacing_scale() {
        val r = tokens["radius"].obj()["phone"].obj()
        assertEquals(r["sheet"].num(), PhoneRadius.sheet.value.toDouble(), 0.0)
        assertEquals(r["card"].num(), PhoneRadius.card.value.toDouble(), 0.0)
        assertEquals(r["inner"].num(), PhoneRadius.inner.value.toDouble(), 0.0)
        assertEquals(r["chip"].num(), PhoneRadius.chip.value.toDouble(), 0.0)
        assertEquals(r["sheet"].num(), Phone.sheetCorner.value.toDouble(), 0.0)
        val space = tokens["space"].obj()
        val ours = listOf(Spacing.xxs, Spacing.xs, Spacing.s, Spacing.m, Spacing.l, Spacing.xl, Spacing.xxl).map { it.value.toDouble() }
        assertEquals(listOf("xxs", "xs", "s", "m", "l", "xl", "xxl").map { space[it].num() }, ours)
        val metric = tokens["metric"].obj()
        assertEquals(metric["phonePill"].num(), PhoneMetric.pill.value.toDouble(), 0.0)
        assertEquals(metric["phoneHitTarget"].num(), PhoneMetric.hitTarget.value.toDouble(), 0.0)
    }

    /** The redesign's movements the shared table (motion.json) doesn't hold: quick, move, settle, progress, the spinner. */
    // decision: APP-1161, PHN-851
    @Test
    fun the_movements_are_the_redesigns() {
        val m = tokens["motion"].obj()
        assertEquals(m["quick"].obj()["duration"].num() * 1000, KitMotion.QUICK_MS.toDouble(), 0.5)
        fun spring(name: String, s: LabSpring) {
            val o = m[name].obj()["spring"].obj()
            assertEquals("$name duration", o["duration"].num(), s.duration, 1e-9)
            assertEquals("$name bounce", o["bounce"].num(), s.bounce, 1e-9)
        }
        spring("move", KitMotion.move)
        spring("settle", KitMotion.settle)
        spring("progress", KitMotion.progress)
        val spinner = m["spinner"].obj()
        assertEquals(spinner["arc"].num(), KitMotion.SPINNER_ARC.toDouble(), 1e-6)
        assertEquals(spinner["turn"].num() * 1000, KitMotion.SPINNER_TURN_MS.toDouble(), 0.5)
        assertEquals(m["enter"].obj()["duration"].num() * 1000, Motion.ENTER_MS.toDouble(), 0.5)
        assertEquals(m["exit"].obj()["linear"].num() * 1000, Motion.EXIT_MS.toDouble(), 0.5)
    }

    /** FERB's surface lifts over a dark sky (the lab's dawn, dusk and night) and stays black over a lit one. */
    // decision: APP-1161
    @Test
    fun ferbs_surface_lifts_over_a_dark_sky() {
        assertEquals(PhoneTone.ferbLifted, ferbFor(0.2))
        assertEquals(PhoneTone.ferbLifted, ferbFor(0.31))
        assertEquals(PhoneTone.ferb, ferbFor(0.6))
        assertEquals(PhoneTone.ferb, ferbFor(0.8))
    }
}
