package com.ferb.design

import com.ferb.design.components.TableFit
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** How a Markdown table's columns share the bubble (kb PHN-901): fill when they fit, wrap when the words fit, else scroll. */
class TableFitTest {
    private fun sum(w: List<Float>) = w.sum()

    // decision: PHN-901
    @Test
    fun a_short_table_fills_the_bubble_in_proportion() {
        val fit = TableFit.widths(listOf(80f, 60f), listOf(60f, 30f), 300f, 48f, 200f)
        assertFalse(fit.scrolls)
        assertEquals(300f, sum(fit.widths), 0.01f)
        assertTrue(fit.widths[0] > fit.widths[1])
    }

    // decision: PHN-901
    @Test
    fun long_cells_wrap_inside_the_bubble_instead_of_running_past_it() {
        // the owner's table: both columns far wider than the bubble on one line, their words narrow
        val fit = TableFit.widths(listOf(620f, 300f), listOf(95f, 90f), 290f, 48f, 200f)
        assertFalse(fit.scrolls)
        assertEquals(290f, sum(fit.widths), 0.01f)
        assertTrue(fit.widths.all { it >= 90f })
    }

    // decision: PHN-901
    @Test
    fun a_table_whose_words_cannot_fit_scrolls_with_capped_columns() {
        val fit = TableFit.widths(listOf(300f, 120f, 140f, 400f), listOf(105f, 80f, 85f, 115f), 290f, 48f, 200f)
        assertTrue(fit.scrolls)
        assertEquals(listOf(200f, 120f, 140f, 200f), fit.widths)
        assertTrue(sum(fit.widths) > 290f)
    }

    // decision: PHN-901
    @Test
    fun a_narrow_column_keeps_its_floor() {
        val fit = TableFit.widths(listOf(10f, 10f), listOf(10f, 10f), 400f, 48f, 200f)
        assertFalse(fit.scrolls)
        assertEquals(200f, fit.widths[0], 0.01f)
        val many = TableFit.widths(List(12) { 10f }, List(12) { 10f }, 400f, 48f, 200f)
        assertTrue(many.scrolls)
        assertTrue(many.widths.all { it == 48f })
    }
}
