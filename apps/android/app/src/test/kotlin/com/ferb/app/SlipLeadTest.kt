package com.ferb.app

import com.ferb.app.model.ChatModel
import com.ferb.app.model.ChatRow
import com.ferb.app.model.Request
import com.ferb.app.model.Requests
import com.ferb.design.components.MarkKind
import com.ferb.design.components.PlanPart
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * FERB's acknowledgement stays at the top of its request's slip for the request's whole life, its parts under it (the
 * owner, 2026-12-05: "where did the ack res go??? it just vanished right after this plan came - IT SHOULDNT"); with the
 * parts shown, the plan's own list of steps isn't said again.
 */
class SlipLeadTest {
    // decision: APP-1224
    @Test
    fun the_acknowledgement_leads_the_slip_of_a_request_in_parts_once() {
        val first = ChatRow.Rich("e1:first", emptyList(), "Finding the rules and checking the sites.", listOf("Working in Chrome"))
        val card = ChatRow.Task("e1:card", "t1", "Rules and sites", 0, 2,
            listOf(PlanPart(MarkKind.RUNNING, "Find the rules", "Reading"), PlanPart(MarkKind.WAITING, "Check the sites", null)))
        val rows = listOf(ChatRow.Line("e1", "find the rules and check the sites"), first, card)
        for (live in listOf("working", null)) {
            val requests = mapOf("e1" to Request("e1", "t1", "Rules and sites", if (live == null) "done" else "working", live, true))
            val slip = Requests.group(rows, requests).filterIsInstance<ChatRow.Slip>().single().slip
            assertEquals("at work and ended alike ($live)", first, slip.lead)
            assertFalse("said once, at the top", slip.outcome.contains(first))
            assertEquals(card, slip.task)
        }
    }

    // decision: APP-1224
    @Test
    fun the_stated_steps_go_and_every_other_line_stays() {
        val lines = listOf("Here's the plan; I'm starting now. Reply to change anything:", "- Find the rules", "- Check the sites",
            "About 3 minutes", "Working in Chrome")
        assertEquals(listOf("About 3 minutes", "Working in Chrome"), ChatModel.withoutStatedSteps(lines))
        assertEquals(listOf("Working in Chrome"), ChatModel.withoutStatedSteps(listOf("Working in Chrome")))
        assertTrue(ChatModel.withoutStatedSteps(emptyList()).isEmpty())
    }
}
