package com.ferb.app

import com.ferb.app.model.NoteKind
import com.ferb.app.model.NoteKinds
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The toast's marks (the redesign's phonechat.toasts): a done line gets the green tick, a problem the red dot, anything
 * else none; the iPhone keeps the same list by the same names (FerbAppModel NoteKinds).
 */
class NoteKindsTest {
    // decision: APP-1161
    @Test
    fun each_line_has_one_kind() {
        assertTrue("a line is never both done and a problem", NoteKinds.done.intersect(NoteKinds.problem).isEmpty())
        assertEquals(NoteKind.DONE, NoteKinds.of(R.string.fingerprint_done))
        assertEquals(NoteKind.DONE, NoteKinds.of(R.string.stop_all_done))
        assertEquals(NoteKind.DONE, NoteKinds.of(R.string.stop_all_stopped))
        assertEquals(NoteKind.PROBLEM, NoteKinds.of(R.string.pair_wrong_code))
        assertEquals(NoteKind.PROBLEM, NoteKinds.of(R.string.err_offline))
        assertEquals(NoteKind.PROBLEM, NoteKinds.of(R.string.terminal_input_lost))
        assertEquals(NoteKind.PLAIN, NoteKinds.of(R.string.still_working))
        assertEquals(NoteKind.PLAIN, NoteKinds.of(R.string.voice_limit))
        // the library's own failure in plain words is a problem too (APP-1165, ORCH-789)
        assertEquals(NoteKind.PROBLEM, NoteKinds.of(R.string.err_failed))
        // the parity brief's lists, and Stop everything's line with Let FERB work again (APP-1165)
        assertEquals("the lists the parity brief names", 6 to 31, NoteKinds.done.size to NoteKinds.problem.size)
    }
}
