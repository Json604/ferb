package com.ferb.app.model

import com.ferb.mobile.PhoneStatus
import com.ferb.mobile.QuestionItem

/**
 * The questions the Mac says aren't waiting any more while this phone still holds them open (kb PHN-108; the owner,
 * 2026-12-05: he answered on the Mac, the phone kept the card, and its Use it got "That question isn't waiting any
 * more"): an answer the Mac refused as `question_not_waiting`, or an open question of the chat that the Mac's list of
 * what waits, read right after the chat synced, doesn't hold. Each is closed on the phone at once: no card, no
 * notification, no "Answer" chip; and it stays closed across refreshes until the Mac's chat reports a newer state for it
 * (its entry's state changes). Each is kept with the state its entry had then ("" when the chat holds no entry for it),
 * in the app's preferences, so the chat, the notifier and a notification's answer read the same.
 */
object NotWaiting {
    /** The Mac's code for an answer to a question that no longer waits. */
    const val CODE = "question_not_waiting"

    /** The most kept: the oldest go first (a closed question is soon gone from the chat anyway). */
    const val MOST = 64

    /** [closed] with [id] closed now, its chat entry (when the chat holds one) in [items]. */
    fun close(closed: Map<String, String>, id: String, items: List<QuestionItem>?): Map<String, String> {
        val state = items?.firstOrNull { it.approvalId == id }?.state.orEmpty()
        return (closed - id + (id to state)).entries.toList().takeLast(MOST).associate { it.key to it.value }
    }

    /**
     * What stays closed now: a question whose chat entry has another state than when it was closed is the Mac's newer
     * word and is no longer closed here; one the chat no longer holds open and the Mac doesn't list is forgotten.
     * [items] null: the chat wasn't read (locked), nothing is decided from it.
     */
    fun still(closed: Map<String, String>, items: List<QuestionItem>?, status: PhoneStatus?): Map<String, String> {
        if (closed.isEmpty() || items == null) return closed
        val byId = items.filter { it.approvalId != null }.associateBy { it.approvalId!! }
        val listed = status?.questions.orEmpty().mapTo(HashSet()) { it.approvalId }
        return closed.filter { (id, state) ->
            val e = byId[id]
            when {
                e != null -> e.open && e.state == state
                else -> state.isEmpty() && id in listed
            }
        }
    }

    /** The open questions of [items] that [status] (read after them) doesn't list: they no longer wait on the Mac. */
    fun unlisted(items: List<QuestionItem>, status: PhoneStatus): List<String> {
        val listed = status.questions.mapTo(HashSet()) { it.approvalId }
        return items.filter { it.open }.mapNotNull { it.approvalId }.filter { it !in listed }
    }

    /** [status] without the questions closed here (what the notifications, the chip and the cards follow). */
    fun strip(status: PhoneStatus?, closed: Set<String>): PhoneStatus? =
        if (status == null || closed.isEmpty() || status.questions.none { it.approvalId in closed }) status
        else status.copy(questions = status.questions.filterNot { it.approvalId in closed })
}
