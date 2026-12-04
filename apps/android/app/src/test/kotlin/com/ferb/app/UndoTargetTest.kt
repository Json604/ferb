package com.ferb.app

import com.ferb.app.model.UndoTarget
import com.ferb.mobile.CardUndo
import com.ferb.mobile.ResultCard
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** Which results carry Undo (e3 §12a): exactly those whose card names the Mac's undo. */
class UndoTargetTest {
    private fun card(kindOf: String, kind: String? = null, id: String? = null, itemId: String? = null, state: String? = null) =
        ResultCard(kindOf = kindOf, line = null, title = null, due = null, repeatRule = null, nextRun = null, scheduleId = null,
            until = null, kind = kind, id = id, what = null, `when` = null, watch = null, started = null, timerId = null,
            repeatOf = null, itemId = itemId, text = null, state = state, amount = null, merchant = null, site = null,
            savedCard = null, recipient = null, app = null, account = null, host = null, path = null, name = null, page = null,
            importedFrom = null, changed = false, wasRepeat = null, wasRequest = null, request = null, count = null,
            schedules = null, place = null, shownPlace = null)

    // decision: PHN-890
    @Test
    fun a_card_has_undo_only_when_the_mac_names_one() {
        val c = card("event", "reminder", id = "r-1")
        assertEquals(UndoTarget("u-reminder-r-1", "can"), UndoTarget.of(c.copy(undo = CardUndo("u-reminder-r-1", "can"))))
        assertEquals(UndoTarget("u-files-t1", "gone"), UndoTarget.of(card("file").copy(undo = CardUndo("u-files-t1", "gone"))))
        // none from the Mac (a send, a payment, an older Mac): no Undo, whatever the kind
        assertNull(UndoTarget.of(c))
        assertNull(UndoTarget.of(card("note", itemId = "m-1")))
        assertNull(UndoTarget.of(c.copy(undo = CardUndo("", "can"))))
    }
}
