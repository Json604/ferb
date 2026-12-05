package com.ferb.app.model

import androidx.compose.runtime.Immutable
import com.ferb.design.components.MarkKind
import com.ferb.design.components.SlipState
import com.ferb.mobile.Item
import com.ferb.mobile.TranscriptView

// A request is one object (the owner's redesign, kb APP-1161, T-1369; ~/Desktop/ferb-ui-redesign re.phone.request): his
// words stay his white bubble, and everything FERB shows for a request that became a task is one slip under them, its
// state changing in place: the plan, the parts, the live line with its picture, the answer, the cards and the sites.
// FERB's question is not in the scroll: the slip says "Waiting for you" and the composer becomes the question. A plain
// question with a plain answer (no task) keeps FERB's bubble. The rows themselves are ChatModel's, unchanged: this
// only gathers a request's rows into its slip, so every row keeps what FERB.app's fold gives it.

/** A turn of his that became a task, as its slip draws it. */
@Immutable
data class Request(
    val entry: String,
    val taskId: String?,
    /** The task's short name ("Noodle bar table"), else his words' first line. */
    val title: String,
    /** The turn's status: working, needs_user, done, done_with_gaps, done_unverified, failed, cancelled, interrupted… */
    val status: String,
    /** The live state while it runs (working, needs_you, paused, sleeping); null once it ended. */
    val live: String?,
    /** FERB's first reply says only the plan (no asks answered at once, no receipts); the slip shows it all the same. */
    val planOnly: Boolean,
    /** The sites FERB reached while it works, each once in order (e3 §9e, `LiveView.sites`): the slip's foot while it
     *  runs; empty once it ended (the answer's own sites then). */
    val sites: List<String> = emptyList(),
    /** A request that carries an ended one on says so once, before its slip, in code's words (e3 §9g, APP-1158):
     *  "Picking up “Venue notes” from 27 Nov."; null from an older Mac or for any other request. */
    val pickingUp: String? = null,
)

/** One request's slip in the chat: its request, its rows (in the fold's order) and where it stands. */
@Immutable
data class SlipRow(
    val request: Request,
    val state: SlipState,
    /** The request in parts (a card), drawn as the slip's parts; null for one part or a checklist (its count is the head's). */
    val task: ChatRow.Task?,
    /** The count's source when it runs: the card's or checklist's done and total. */
    val done: Int,
    val total: Int,
    /** What it came to and FERB's words on the way, in order (answers, cards, results, FERB's words). */
    val outcome: List<ChatRow>,
    /** The small lines under it ("Delivered, with parts not done" in amber, notices). */
    val foot: List<ChatRow.Line>,
    /** FERB is working out its reply and says nothing yet: the dots, inside the slip. */
    val typing: Boolean,
    /** FERB's first reply (its acknowledgement, with what it answered at once), at the slip's top for the request's
     *  whole life (the owner, 2026-12-05: "where did the ack res go??? it just vanished right after this plan came - IT
     *  SHOULDNT"); null while it has said nothing. */
    val lead: ChatRow? = null,
)

object Requests {
    private val ENDED_DONE = setOf("done", "done_unverified", "done_with_gaps")

    /** Each request of [view] by its turn's entry: the turns of his that became a task. */
    fun of(view: TranscriptView?): Map<String, Request> {
        if (view == null) return emptyMap()
        val live = view.live.associateBy { it.entry }
        val out = HashMap<String, Request>()
        for (item in view.items) {
            val t = (item as? Item.Turn)?.turn ?: continue
            val taskId = t.taskId ?: t.card?.taskId?.takeIf { it.isNotEmpty() } ?: t.checklist?.taskId?.takeIf { it.isNotEmpty() }
            if (taskId == null && t.card == null && t.checklist == null) continue
            if (t.status == "merged") continue
            val first = t.firstReply
            val planOnly = first == null || (first.direct.isEmpty() && first.receiptsShown.isEmpty())
            val title = WorkModel.title(t).ifEmpty { t.card?.headline.orEmpty() }
            out[t.entry] = Request(t.entry, taskId, title, t.status, live[t.entry]?.state, planOnly, live[t.entry]?.sites.orEmpty(),
                t.pickingUp?.takeIf { it.isNotBlank() })
        }
        return out
    }

    /**
     * [rows] with each request's rows gathered into its slip, right under his words (the goal of a task from earlier and
     * "Read together with…" stay above it). FERB's questions leave the scroll: they are answered on the composer.
     */
    fun group(rows: List<ChatRow>, requests: Map<String, Request>): List<ChatRow> {
        if (requests.isEmpty()) return rows.filterNot { it is ChatRow.Asking }
        val out = ArrayList<ChatRow>(rows.size)
        var i = 0
        while (i < rows.size) {
            val r = rows[i]
            if (r is ChatRow.Asking) { i++; continue }
            val entry = r.key.substringBefore(':')
            val req = requests[entry]
            if (req == null || r is ChatRow.Day || r is ChatRow.Older || r is ChatRow.EarlierLink || r is ChatRow.Outbox || r is ChatRow.WithFiles) {
                out.add(r); i++; continue
            }
            // this request's rows: its own entry's, in the order the fold made them
            val mine = ArrayList<ChatRow>()
            while (i < rows.size) {
                val x = rows[i]
                if (x is ChatRow.Asking) { i++; continue }
                if (x.key != entry && !x.key.startsWith("$entry:")) break
                mine.add(x); i++
            }
            val above = mine.filter { it.key == entry || it.key == "$entry:goal" || it.key == "$entry:merged" }
            out.addAll(above)
            // the plan's own "Picking up …" sentence, a grey line before the slip (FERB.app's ChatLine)
            req.pickingUp?.let { out.add(ChatRow.Line("$entry:picking-up", it)) }
            // a request whose answer went below (APP-580) is no slip: its rows as the chat drew them before the redesign,
            // "Answered below" one quiet line under his words, never a box holding only that (the owner, 2026-12-05)
            if (mine.any { it.key == "$entry:below" }) out.addAll(mine - above.toSet())
            else out.add(slip(req, mine - above.toSet()))
        }
        return out
    }

    private fun slip(req: Request, rows: List<ChatRow>): ChatRow.Slip {
        val task = rows.firstNotNullOfOrNull { it as? ChatRow.Task }
        val card = task?.takeIf { it.key.endsWith(":card") }
        val line = rows.firstNotNullOfOrNull { (it as? ChatRow.Line)?.takeIf { l -> l.live } }?.text
        val typing = rows.any { it is ChatRow.Typing }
        val foot = rows.mapNotNull { (it as? ChatRow.Line)?.takeIf { l -> l.small && !l.live } }
        val lead = rows.firstOrNull { it is ChatRow.Rich && it.key == "${req.entry}:first" }
        val outcome = rows.filter { x ->
            when {
                x === task -> false
                x === lead -> false
                x is ChatRow.Typing -> false
                x is ChatRow.Line && (x.live || x.small) -> false
                else -> true
            }
        }
        val done = task?.done ?: 0
        val total = task?.total ?: 0
        val state = stateOf(req, line, card, done, total)
        return ChatRow.Slip("${req.entry}:slip", SlipRow(req, state, card, done, total, outcome, foot, typing && line == null, lead))
    }

    /** Where the request stands, from its live state and its turn's status. */
    fun stateOf(req: Request, line: String?, card: ChatRow.Task?, done: Int, total: Int): SlipState {
        val parts = card?.parts.orEmpty()
        return when {
            req.live == "needs_you" || req.status == "needs_user" || parts.any { it.kind == MarkKind.ASKING && it.display != "paused" } && req.live != null ->
                // what it waits for, in FERB's live words when it has them
                SlipState.Asks(line)
            req.live == "paused" || (req.live != null && parts.any { it.display == "paused" }) -> SlipState.Paused(line)
            req.live != null || req.status == "working" -> SlipState.Working(done, total, line)
            req.status in ENDED_DONE -> if (parts.any { it.updated }) SlipState.Updated(null) else SlipState.Done
            req.status == "failed" -> SlipState.Failed(null)
            req.status == "cancelled" || req.status == "stopped" -> SlipState.Stopped(null)
            req.status == "interrupted" || req.status == "not_finished" -> SlipState.Unfinished(null)
            else -> SlipState.Done
        }
    }
}
