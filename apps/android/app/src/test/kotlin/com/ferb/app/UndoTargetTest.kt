package com.ferb.app

import com.ferb.app.model.UndoTarget
import com.ferb.mobile.ResultCard
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** Which results carry Undo and what it calls (e3 §9f): a reminder or timer plainly, a schedule and a kept memory signed. */
class UndoTargetTest {
    private fun card(kindOf: String, kind: String? = null, id: String? = null, itemId: String? = null, state: String? = null) =
        ResultCard(kindOf = kindOf, line = null, title = null, due = null, repeatRule = null, nextRun = null, scheduleId = null,
            until = null, kind = kind, id = id, what = null, `when` = null, watch = null, started = null, timerId = null,
            repeatOf = null, itemId = itemId, text = null, state = state, amount = null, merchant = null, site = null,
            savedCard = null, recipient = null, app = null, account = null, host = null, path = null, name = null, page = null,
            importedFrom = null, changed = false, wasRepeat = null, wasRequest = null, request = null, count = null,
            schedules = null, place = null, shownPlace = null)

    // decision: PHN-873
    @Test
    fun each_kind_of_result_gets_its_own_undo_or_none() {
        assertEquals(UndoTarget.Reminder("r-1"), UndoTarget.of(card("event", "reminder", id = "r-1")))
        assertEquals(UndoTarget.Reminder("t-1", timer = true), UndoTarget.of(card("event", "timer", id = "t-1")))
        assertEquals(UndoTarget.Schedule("s-1"), UndoTarget.of(card("event", "schedule", id = "s-1")))
        assertEquals(UndoTarget.Memory("m-1"), UndoTarget.of(card("note", itemId = "m-1")))
        // signed: everything but a reminder or timer asks for the fingerprint first
        assertEquals(listOf(false, true, true), listOf(UndoTarget.Reminder("r"), UndoTarget.Schedule("s"), UndoTarget.Memory("m")).map { it.signed })
        // nothing to undo: no id (an older Mac), a forgotten note, another kind of card
        assertNull(UndoTarget.of(card("event", "reminder")))
        assertNull(UndoTarget.of(card("note", itemId = "m-2", state = "forgotten")))
        assertNull(UndoTarget.of(card("payment", id = "p-1")))
    }
}
