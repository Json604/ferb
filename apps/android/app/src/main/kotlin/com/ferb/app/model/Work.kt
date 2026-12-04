package com.ferb.app.model

import com.ferb.design.components.MarkKind
import com.ferb.mobile.Item
import com.ferb.mobile.TaskRow
import com.ferb.mobile.TranscriptView
import com.ferb.mobile.TurnItem

// The Tasks tab and the home screen's list (MobileScreens.swift PhoneTasksPage, HomePage), from the same transcript
// the chat draws: what waits for the owner, what runs, what finished (PHN-13: "Tasks is a tab: what runs, how far,
// Stop per task, what ran before"). The Mac's tasks.list would add tasks no message here started (FFI list).

/** One task as the Tasks tab and the home screen list it. [entry] opens it in the chat; [approvalId] opens its question. */
data class WorkItem(
    val kind: MarkKind,
    val title: String,
    val detail: String,
    val progress: Pair<Int, Int>? = null,
    val entry: String? = null,
    val approvalId: String? = null,
    val taskId: String? = null,
    /** Paused (phonemore.tasks Long work): the row is dim and still, "Paused" leading its line ([detail] what follows). */
    val paused: Boolean = false,
    /**
     * What a finished request gave (contract e3 §2, PH-G1): the Mac list's `TaskRow.thing`, or `resultThing` over the
     * turn's answer cards; null while it runs and for a failure. Home's Came back draws its face.
     */
    val thing: com.ferb.mobile.Thing? = null,
)

data class Work(val waiting: List<WorkItem>, val running: List<WorkItem>, val earlier: List<WorkItem>) {
    val isEmpty: Boolean get() = waiting.isEmpty() && running.isEmpty() && earlier.isEmpty()
}

object WorkModel {
    /** [asking] is the app's line for a question with no title of its own. */
    fun of(view: TranscriptView?, asking: String): Work {
        if (view == null) return Work(emptyList(), emptyList(), emptyList())
        val live = view.live.associateBy { it.entry }
        val turns = view.items.mapNotNull { (it as? Item.Turn)?.turn }
        val byTask = turns.filter { it.taskId != null }.associateBy { it.taskId }
        val waiting = Questions.open(view.questions).map { q ->
            val turn = q.taskId?.let(byTask::get)
            WorkItem(MarkKind.ASKING, turn?.let(::title) ?: (q.title ?: asking), q.title ?: oneLine(q.reason), approvalId = q.approvalId, entry = turn?.entry, taskId = q.taskId)
        }.toMutableList()
        val running = ArrayList<WorkItem>()
        val earlier = ArrayList<WorkItem>()
        for (t in turns.asReversed()) {
            if (t.taskId == null && t.card == null && t.checklist == null) continue
            val l = live[t.entry]
            val prog = progress(t)
            if (l != null || t.status == "working" || t.status == "needs_user") {
                val detail = l?.line?.text ?: l?.activity ?: l?.rows?.firstOrNull { it.spinner }?.words ?: t.firstReply?.planLine ?: ""
                place(WorkItem(if (l?.state == "needs_you" || t.status == "needs_user") MarkKind.ASKING else MarkKind.RUNNING, title(t), detail, prog, t.entry, taskId = t.taskId,
                    paused = l?.state == "paused"), waiting, running)
            } else if (t.status != "merged") {
                val mark = ChatModel.markOf(t.status)
                earlier.add(WorkItem(mark, title(t), said(t.answer?.let { ChatModel.plain(it.displayText ?: it.text) }.orEmpty(), mark), null, t.entry, taskId = t.taskId,
                    thing = if (mark == MarkKind.DONE) runCatching { com.ferb.mobile.resultThing(t.answer?.cards.orEmpty()) }.getOrNull() else null))
            }
        }
        return Work(waiting, running, earlier)
    }

    /**
     * The Tasks tab from the Mac's own list (`tasks.list`: every task, not only the ones this chat started): what waits
     * for the owner is [waiting] (the open questions); a task runs while its status is not a finished one; [chat]
     * gives the chat entry of a task this conversation holds, so a tap opens it there. A running row's line is what FERB
     * is doing now in code's words ([live], the running tasks this phone follows, by task id; else the row's own `line`:
     * the Mac's running step, or why it waits), never its goal (the redesign's phonemore.tasks, PT-G3).
     */
    fun fromMac(rows: List<TaskRow>, waiting: List<WorkItem>, chat: Work, live: List<RunTask> = emptyList()): Work {
        val lines = live.filter { it.taskId != null }.associateBy { it.taskId }
        val entries = (chat.running + chat.earlier).filter { it.taskId != null }.associate { it.taskId to it.entry }
        val waiting = waiting.toMutableList()
        val running = ArrayList<WorkItem>()
        val earlier = ArrayList<WorkItem>()
        for (r in rows) {
            val title = oneLine(r.name.ifEmpty { r.goal })
            val progress = r.stepsTotal?.takeIf { it > 0u }?.let { (r.stepsDone ?: 0u).toInt() to it.toInt() }
            val mark = ChatModel.markOf(r.status)
            val finished = r.status in FINISHED || mark == MarkKind.DONE || mark == MarkKind.FAILED
            if (!finished) {
                val kind = if (mark == MarkKind.ASKING) MarkKind.ASKING else MarkKind.RUNNING
                val now = lines[r.taskId]
                place(WorkItem(kind, title, now?.line?.takeIf { it.isNotEmpty() } ?: r.line.orEmpty(), progress, entries[r.taskId], taskId = r.taskId,
                    paused = r.status == "paused" || now?.paused == true), waiting, running)
            } else {
                earlier.add(WorkItem(mark, title, said(ChatModel.plain(r.answer), mark), null, entries[r.taskId], taskId = r.taskId,
                    thing = r.thing.takeIf { mark == MarkKind.DONE }))
            }
        }
        return Work(waiting, running, earlier)
    }

    /**
     * A task that waits for the owner is listed under what waits for him, never as running; once only, so a task whose
     * open question is listed there already isn't listed again (owner 2026-11-23: two ChatGPT watches asking him were
     * under Running).
     */
    private fun place(item: WorkItem, waiting: MutableList<WorkItem>, running: MutableList<WorkItem>) {
        when {
            item.kind != MarkKind.ASKING -> running.add(item)
            item.taskId == null || waiting.none { it.taskId == item.taskId } -> waiting.add(item)
        }
    }

    private val FINISHED = setOf("done", "failed", "stopped", "cancelled", "interrupted", "done_with_gaps", "done_unverified", "merged")

    private fun progress(t: TurnItem): Pair<Int, Int>? =
        t.card?.let { it.done.toInt() to it.total.toInt() } ?: t.checklist?.let { it.ended.size to it.steps.size }

    /** What a finished task said: a failure's reason whole, on as many lines as it needs (PT-G1); else its first line. */
    private fun said(answer: String, mark: MarkKind): String = if (mark == MarkKind.FAILED) answer.trim() else oneLine(answer)

    fun title(t: TurnItem): String = oneLine(t.taskName ?: t.words?.text ?: t.goal ?: "")

    fun oneLine(s: String): String = s.lineSequence().firstOrNull { it.isNotBlank() }.orEmpty().trim().let { if (it.length > 90) it.take(89) + "…" else it }
}

/**
 * A thing's face (contract e3 §2, Kit+RPhone.swift `ThingFace`): a payment its amount in whole units (the tile is 44
 * wide; the row's line says it whole), a reminder its hour and a booking its day from `at`. When `at` or the amount
 * can't be read, the brief's face: never a made-up day, hour or sum.
 */
object ThingFaces {
    fun of(thing: com.ferb.mobile.Thing, zone: java.time.ZoneId = java.time.ZoneId.systemDefault(),
           locale: java.util.Locale = java.util.Locale.getDefault()): com.ferb.design.components.ThingFace {
        val brief = com.ferb.design.components.ThingFace.Brief
        return when (thing.kind) {
            "receipt" -> thing.amount?.let(::whole)?.let { com.ferb.design.components.ThingFace.Receipt(it) } ?: brief
            "reminder" -> instant(thing.at, zone)?.let {
                com.ferb.design.components.ThingFace.Reminder(java.time.format.DateTimeFormatter.ofPattern("H:mm", locale).format(it))
            } ?: brief
            "booking" -> instant(thing.at, zone)?.let {
                com.ferb.design.components.ThingFace.Booking(
                    it.dayOfWeek.getDisplayName(java.time.format.TextStyle.SHORT, locale).uppercase(locale).trimEnd('.'), it.dayOfMonth.toString())
            } ?: brief
            "letter" -> com.ferb.design.components.ThingFace.Letter
            "document" -> com.ferb.design.components.ThingFace.Page(thing.docType.orEmpty())
            else -> brief
        }
    }

    /** "$84.20" → "$84"; "€1,250.00" → "€1,250"; anything else as it is when it is short, else null. */
    internal fun whole(amount: String): String? {
        val a = amount.trim()
        if (a.isEmpty()) return null
        val m = Regex("""^(\D*?)\s*(\d[\d,. ]*?)(?:[.,]\d{1,2})?\s*(\D*)$""").matchEntire(a) ?: return a.takeIf { it.length <= 5 }
        return (m.groupValues[1] + m.groupValues[2] + m.groupValues[3]).trim().takeIf { it.isNotEmpty() }
    }

    private fun instant(at: String?, zone: java.time.ZoneId): java.time.ZonedDateTime? {
        val s = at?.trim().orEmpty()
        if (s.isEmpty()) return null
        return runCatching { java.time.OffsetDateTime.parse(s).atZoneSameInstant(zone) }.getOrNull()
            ?: runCatching { java.time.LocalDateTime.parse(s).atZone(zone) }.getOrNull()
    }
}
