package com.ferb.app

import com.ferb.app.model.ChatRow
import com.ferb.app.model.Request
import com.ferb.app.model.Requests
import org.junit.Assert.assertEquals
import org.junit.Test

/** A request that carries an ended one on says so once, before its slip, in code's words (e3 §9g). */
class PickingUpTest {
    // decision: APP-1158
    @Test
    fun the_picking_up_line_stands_before_the_slip_and_only_where_the_mac_sent_it() {
        val rows = listOf(ChatRow.Line("e1", "Finish the venue notes"), ChatRow.Line("e1:reply", "On it."),
            ChatRow.Line("e2", "And the weather?"), ChatRow.Line("e2:reply", "Dry."))
        val requests = mapOf(
            "e1" to Request("e1", "t1", "Venue notes", "working", "working", false, pickingUp = "Picking up “Venue notes” from 27 Nov."),
            "e2" to Request("e2", "t2", "Weather", "done", null, false),
        )
        val out = Requests.group(rows, requests)
        assertEquals(listOf("e1", "e1:picking-up", "e1:slip", "e2", "e2:slip"), out.map { it.key })
        assertEquals("Picking up “Venue notes” from 27 Nov.", (out[1] as ChatRow.Line).text)
    }
}
