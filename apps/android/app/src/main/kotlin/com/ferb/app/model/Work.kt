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
    /**
     * Its state in the engine's word (working, needs_user, paused, standing, done, done_with_gaps, failed, stopped,
     * cancelled, interrupted, ...): the Tasks tab says it in FERB.app's words (kb PHN-900). Empty when not known.
     */
    val status: String = "",
    /** What FERB answered, whole and plain (its first line is [detail]); Inspect shows it (kb PHN-900). */
    val answer: String = "",
    /** What a running task did so far, one line each (its live step rows); Inspect lists them (kb PHN-900). */
    val activity: List<String> = emptyList(),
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
                val status = when (l?.state) {
                    "paused" -> "paused"
                    "sleeping" -> "standing"
                    "needs_you" -> "needs_user"
                    else -> if (t.status == "needs_user") "needs_user" else "working"
                }
                place(WorkItem(if (l?.state == "needs_you" || t.status == "needs_user") MarkKind.ASKING else MarkKind.RUNNING, title(t), detail, prog, t.entry, taskId = t.taskId ?: t.card?.taskId ?: t.checklist?.taskId,
                    paused = l?.state == "paused", status = status,
                    activity = l?.rows.orEmpty().mapNotNull { it.words?.takeIf(String::isNotBlank) }), waiting, running)
            } else if (t.status != "merged") {
                val mark = ChatModel.markOf(t.status)
                val answer = t.answer?.let { ChatModel.plain(it.displayText ?: it.text) }.orEmpty()
                earlier.add(WorkItem(mark, title(t), said(answer, mark), null, t.entry, taskId = t.taskId,
                    thing = if (mark == MarkKind.DONE) runCatching { com.ferb.mobile.resultThing(t.answer?.cards.orEmpty()) }.getOrNull() else null,
                    status = t.status, answer = answer.trim()))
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
        val did = (chat.waiting + chat.running).filter { it.taskId != null }.associate { it.taskId to it.activity }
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
                val paused = r.status == "paused" || now?.paused == true
                place(WorkItem(kind, title, now?.line?.takeIf { it.isNotEmpty() } ?: r.line.orEmpty(), progress, entries[r.taskId], taskId = r.taskId,
                    paused = paused, status = if (paused) "paused" else r.status, activity = did[r.taskId].orEmpty()), waiting, running)
            } else {
                val answer = ChatModel.plain(r.answer)
                earlier.add(WorkItem(mark, title, said(answer, mark), null, entries[r.taskId], taskId = r.taskId,
                    thing = r.thing.takeIf { mark == MarkKind.DONE }, status = r.status, answer = answer.trim()))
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

/** How a task's state reads in the Tasks tab, as FERB.app's TaskListView colours it (kb PHN-900). */
enum class TaskTone { ASKS, GAPS, FAILED, PAUSED, RUNNING, DONE, OTHER }

/** The Tasks tab's words for a task's state (strings.xml tl_*), FERB.app's TaskListView.status words. */
data class TaskWords(
    val sending: String = "Sending request",
    val needsAnswer: String = "Needs your answer",
    val working: String = "Working",
    val done: String = "Done",
    val gaps: String = "Delivered, with parts not done",
    val failed: String = "Couldn’t finish",
    val failedWhy: (String) -> String = { "Couldn’t finish: $it" },
    val stoppedByYou: String = "Stopped by you",
    val stopped: String = "Stopped",
    val notFinished: String = "Not finished",
    val paused: String = "Paused",
    val pausedWhy: (String) -> String = { "Paused: $it" },
    val keptGoing: String = "Kept going",
    val unknown: String = "Status unavailable",
)

/**
 * One task in the Tasks tab (kb PHN-900): its state in FERB.app's words and colour, whether it is still going (Stop
 * task) and the question that waits on it (Answer request).
 */
data class TaskLine(val key: String, val item: WorkItem, val words: String, val tone: TaskTone, val ongoing: Boolean, val question: String?) {
    /** The card's colour: amber asks, red couldn't, blue paused (FERB.app's TaskListView.tint). */
    val tint: com.ferb.design.Tint get() = when (tone) {
        TaskTone.ASKS -> com.ferb.design.Tint.ASKS
        TaskTone.FAILED -> com.ferb.design.Tint.FAILED
        TaskTone.PAUSED -> com.ferb.design.Tint.PAUSED
        else -> com.ferb.design.Tint.NONE
    }
}

/**
 * The Tasks tab as FERB.app's Tasks list (TaskList.swift TaskListView; the owner, 2026-12-05, kb PHN-900: "why not like
 * mac???"): one list, what runs first (a question waiting first among them), then what is paused or kept going, then
 * the rest newest first; each task its name, its state in its colour, and what can be done about it.
 */
object TaskList {
    data class Counts(val active: Int, val paused: Int, val kept: Int)

    fun lines(work: Work, words: TaskWords = TaskWords(), earlierMost: Int = 30): List<TaskLine> {
        val going = (work.waiting + work.running).map { line(it, words) }
        val (ongoing, running) = going.partition { it.tone == TaskTone.PAUSED || it.item.status == "standing" }
        val seen = HashSet<String>()
        return (running + ongoing + work.earlier.take(earlierMost).map { line(it, words) }).filter { seen.add(it.key) }
    }

    fun counts(lines: List<TaskLine>) = Counts(
        active = lines.count { it.ongoing && it.tone != TaskTone.PAUSED && it.item.status != "standing" },
        paused = lines.count { it.tone == TaskTone.PAUSED },
        kept = lines.count { it.item.status == "standing" },
    )

    private fun key(item: WorkItem) = item.taskId ?: item.approvalId?.let { "q:$it" } ?: item.entry?.let { "e:$it" } ?: "t:${item.title}"

    private fun line(item: WorkItem, w: TaskWords): TaskLine {
        val asks = item.kind == MarkKind.ASKING || item.status == "needs_user"
        val going = item.kind == MarkKind.ASKING || item.kind == MarkKind.RUNNING
        val (words, tone) = when {
            asks -> w.needsAnswer to TaskTone.ASKS
            going && item.taskId == null -> w.sending to TaskTone.RUNNING
            item.paused || item.status == "paused" -> (item.detail.takeIf { it.isNotBlank() }?.let(w.pausedWhy) ?: w.paused) to TaskTone.PAUSED
            item.status == "standing" -> item.detail.ifBlank { w.keptGoing } to TaskTone.OTHER
            going -> item.detail.ifBlank { w.working } to TaskTone.RUNNING
            else -> ended(item, w)
        }
        return TaskLine(key(item), item, words, tone, ongoing = going, question = item.approvalId)
    }

    /** An ended task's words (FERB.app's TaskListView.words). */
    private fun ended(item: WorkItem, w: TaskWords): Pair<String, TaskTone> = when (item.status.ifEmpty {
        // a row from before its status was kept: its mark says it
        when (item.kind) { MarkKind.DONE -> "done"; MarkKind.FAILED -> "failed"; else -> "" }
    }) {
        "done" -> w.done to TaskTone.DONE
        "done_unverified" -> w.done to TaskTone.OTHER
        "done_with_gaps" -> w.gaps to TaskTone.GAPS
        "failed" -> {
            val why = item.answer.ifBlank { item.detail }.lineSequence().firstOrNull()?.trim().orEmpty()
            (if (why.isEmpty()) w.failed else w.failedWhy(why)) to TaskTone.FAILED
        }
        "stopped" -> w.stoppedByYou to TaskTone.OTHER
        "cancelled" -> w.stopped to TaskTone.OTHER
        "interrupted" -> w.notFinished to TaskTone.OTHER
        "standing" -> w.keptGoing to TaskTone.OTHER
        else -> w.unknown to TaskTone.OTHER
    }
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
