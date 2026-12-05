package com.ferb.app.model

import androidx.compose.ui.graphics.vector.ImageVector
import com.ferb.core.MainGuard
import com.ferb.design.components.CardIcons
import com.ferb.design.components.CountdownShown
import com.ferb.design.components.ResultShown
import com.ferb.design.components.RichBlock
import com.ferb.design.components.RichRun
import com.ferb.design.components.ScheduleShown
import com.ferb.mobile.AnswerView
import com.ferb.mobile.ResultCard
import java.time.Instant
import java.time.LocalDate
import java.time.OffsetDateTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.util.Locale

// FERB's words and answers as FERB.app draws them (kb PHN-720..): the phone library lays them out (its `rich_text`,
// `answer_shown`, `notice_shown`: FERB.app's MarkdownDocument, AnswerView and NoticeView in one place for both phones);
// this turns its records into the design's pieces, with the dates in the phone's own format. Every library call here
// runs off the main thread (the rows are built there, kb PHN-682) and each result is kept per entry and text, so a
// redraw, a streamed token or a live line never parses again.

/** An answer ready to draw: the design's blocks, the cards by kind, the sites, the files. */
data class AnswerUi(
    val bubble: Boolean,
    val blocks: List<RichBlock>,
    val copy: String,
    val note: String?,
    val lines: List<String>,
    val details: List<RichBlock>,
    val sites: List<String>,
    val above: List<ResultShown>,
    val below: List<ResultShown>,
    val pages: List<String>,
    val files: List<CardLine>,
    val statusWords: String?,
    /** Code's "Not done:" reasons, drawn small under the words with the note (kb APP-978); not in [blocks]. */
    val gaps: List<String> = emptyList(),
    /** What FERB offers beside this answer (APP-1165): drawn as buttons under it ([Fixes]); null: nothing. */
    val fix: com.ferb.mobile.Fix? = null,
    /** Each card's Undo, in the order of [above] and [below] (null: that card has none), e3 §12a. */
    val aboveUndo: List<UndoTarget?> = emptyList(),
    val belowUndo: List<UndoTarget?> = emptyList(),
    /** The pictures FERB shows under its words (contract e3 §10c, `AnswerShown.pictures`), in order; bytes by [PictureShown.id]. */
    val pictures: List<PictureShown> = emptyList(),
    /**
     * What the answer relied on from memory (the `used_memory` card, ORCH-831; re.phone.memory "Used"): one as its capsule
     * ("Because you said" for his own words, "Because FERB noticed" for any other origin) with Change; several as one
     * "Used N memories" line that opens them (the owner, 2026-12-05).
     */
    val used: List<UsedShown> = emptyList(),
)

/**
 * A memory an answer relied on (PHN-874): the capsule's words and the sheet's; [origin] `owner_stated` is his own words
 * ("Because you said"), anything else FERB noticed ("Because FERB noticed"); [keptAt] its day.
 */
data class UsedShown(val id: String, val words: String, val keptAt: Instant?, val origin: String? = "owner_stated") {
    /** His own words, said back as "Because you said"; anything else is never said to be his. */
    val saidByOwner: Boolean get() = origin == "owner_stated"
}

/** A picture FERB shows (e3 §10c): its id for `picture(id)` and what a screen reader says for it. */
data class PictureShown(val id: String, val label: String)

/**
 * A card's Undo (e3 §12a, PHN-889, PHN-890): the Mac's own undo id and where it stood when the outcome was made. Only a
 * card the Mac can take back whole carries one; where it stands now comes from `undos` when the card is drawn, and Undo
 * and Put it back are the Mac's signed `undo` / `putBack`.
 */
data class UndoTarget(val id: String, val state: String, val signed: Boolean = true) {
    companion object {
        /** [signed]: the library's `CardUndo.signed` (PHN-892, the Mac's own table): the fingerprint is asked, and its mark drawn, only then. */
        fun of(c: ResultCard): UndoTarget? = c.undo?.takeIf { it.id.isNotEmpty() }?.let { UndoTarget(it.id, it.state, it.signed) }
    }
}

/**
 * The words FERB kept from his own message (e3 §9a: a note card's `kept`, marked at its first place in his words; the
 * redesign's re.phone.memory "Marked"): the capsule under his bubble says "Kept for next time", or "Kept: …" when FERB
 * keeps it in its own words ([note]), with the card's Undo (e3 §12a) when the Mac gives one. This is where a kept memory
 * shows: there is no "Remembered" card (APP-1161). No mark when the words aren't in his message.
 */
data class KeptMark(val words: String, val note: String?, val undo: UndoTarget?) {
    companion object {
        /** The first kept note among [cards] whose kept words are in [message]. */
        fun of(cards: List<ResultCard>, message: String): KeptMark? {
            for (c in cards) {
                if (c.kindOf != "note" || c.state == "forgotten" || c.state == "proposed") continue
                val kept = c.kept?.trim()?.takeIf { it.isNotEmpty() && message.contains(it) } ?: continue
                val text = c.text?.trim().orEmpty()
                return KeptMark(kept, text.takeIf { it.isNotEmpty() && it != kept }, UndoTarget.of(c))
            }
            return null
        }
    }
}

/**
 * The "Not done:" lines code writes under a delivered-with-gaps answer (ferb-supervisor `with_gap_lines`; FERB.app's
 * GapLines, TurnCard.swift): after the answer and a blank line, one line per reason. Only that block is recognised: a
 * paragraph every line of which starts with "Not done: " and has a reason, after the answer's first paragraph (or the
 * whole text when the answer was empty). The same words inside the answer's own paragraphs stay words (kb APP-978).
 */
data class GapLines(val body: String, val reasons: List<String>) {
    companion object {
        const val LABEL = "Not done:"
        fun of(text: String): GapLines {
            val paragraphs = text.split("\n\n")
            val kept = ArrayList<String>()
            val reasons = ArrayList<String>()
            val lead = "$LABEL "
            paragraphs.forEachIndexed { i, p ->
                val lines = p.split("\n")
                val block = (i > 0 || paragraphs.size == 1) && lines.all { it.startsWith(lead) && it.substring(lead.length).isNotBlank() }
                if (block) lines.forEach { reasons += it.substring(lead.length) } else kept += p
            }
            return GapLines(if (reasons.isEmpty()) text else kept.joinToString("\n\n"), reasons)
        }
    }
}

/** A notice's layout (FERB.app's NoticeView): its reminder boxes, whether one says it all, its facts and pages. */
data class NoticeUi(val boxSays: Boolean, val above: List<ResultShown>, val notes: List<ResultShown>, val pages: List<String>,
    /** MEM-485: the day's note's button (its page is the review, which the phone shows in a sheet), else null. */
    val review: String? = null)

object Present {
    private const val KEEP = 4_000
    private val kept = object : LinkedHashMap<Any, Any>(64, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<Any, Any>?) = size > KEEP
    }

    @Suppress("UNCHECKED_CAST")
    private fun <T : Any> keep(key: Any, make: () -> T): T {
        synchronized(kept) { kept[key]?.let { return it as T } }
        val made = make()
        synchronized(kept) { kept[key] = made }
        return made
    }

    /**
     * The page a site row opens (FERB.app's VisitedSites.link): https:// and the host only; anything that isn't a plain
     * host (a scheme, a path, a user part, spaces) opens nothing.
     */
    fun siteLink(host: String): String? {
        if (host.isEmpty() || !host.all { it.isLetterOrDigit() || it in ".-:[]" }) return null
        return "https://$host"
    }

    /** FERB's Markdown as the design's blocks (FERB.app's MarkdownDocument). */
    fun rich(text: String): List<RichBlock> = plainOnly(text) ?: keep("r" to text) {
        MainGuard.offMain("rich_text")
        com.ferb.mobile.richText(text).map(::block)
    }

    /**
     * Words with nothing Markdown or a link could start (no mark, no list or quote start, no address): the library would
     * give one paragraph per run of lines, each one plain run, so they are made here without a call across (a call
     * costs more than reading them; the test holds the two equal over every fixture's words).
     */
    fun plainOnly(text: String): List<RichBlock>? {
        if (text.length > 4_000 || text.any { it in MARKS } || "://" in text || "www." in text) return null
        val paragraphs = ArrayList<RichBlock>()
        val run = ArrayList<String>()
        for (line in text.replace("\r\n", "\n").split('\n')) {
            val t = line.trim()
            if (line.isBlank()) { if (run.isNotEmpty()) { paragraphs += RichBlock.Paragraph(listOf(RichRun(run.joinToString("\n")))); run.clear() }; continue }
            if (t[0] == '-' || t[0] == '+' || t[0].isDigit() || line.firstOrNull()?.isWhitespace() == true) return null
            run += line
        }
        if (run.isNotEmpty()) paragraphs += RichBlock.Paragraph(listOf(RichRun(run.joinToString("\n"))))
        return paragraphs
    }

    private const val MARKS = "*_`[]<>#|~\\!@&"


    /** A reply as it streams: only its newest words are kept (one per key), so every piece is read once. */
    private val streaming = HashMap<String, Pair<String, List<RichBlock>>>()

    fun richNow(key: String, text: String): List<RichBlock> {
        synchronized(streaming) { streaming[key]?.let { if (it.first == text) return it.second } }
        MainGuard.offMain("rich_text")
        val blocks = com.ferb.mobile.richText(text).map(::block)
        synchronized(streaming) { if (streaming.size > 16) streaming.clear(); streaming[key] = text to blocks }
        return blocks
    }

    /** An answer as FERB.app draws it; [card]: its turn has a card of parts; [hidden]: boxes a later item draws. */
    fun answer(a: AnswerView, card: Boolean, hidden: List<String>, taskId: String?, zone: ZoneId = ZoneId.systemDefault()): AnswerUi =
        keep(listOf("a", a, card, hidden, taskId)) {
            MainGuard.offMain("answer_shown")
            // code's "Not done:" lines leave the words and are drawn small under them (kb APP-978)
            val shownGaps = GapLines.of(a.displayText ?: a.text)
            val fullGaps = GapLines.of(a.text)
            val gaps = shownGaps.reasons.ifEmpty { fullGaps.reasons }
            val words = if (gaps.isEmpty()) a else a.copy(text = fullGaps.body, displayText = a.displayText?.let { GapLines.of(it).body })
            val s = com.ferb.mobile.answerShown(words, card, hidden)
            // a comparison card draws the answer's first table as the comparison; the words keep the rest (FERB.app's
            // ConversationTranscript; the iPhone's the same)
            val (blocks, compared) = comparing(s.blocks.map(::block), s.below.mapNotNull { card(it, zone, null) })
            val undos = s.below.filter { card(it, zone, null) != null }.map { UndoTarget.of(it) }
            // a comparison with no table in the words and no reason has nothing to draw
            val kept = compared.indices.filter { i -> (compared[i] as? ResultShown.Comparison)?.let { it.header.isNotEmpty() || it.reason != null } ?: true }
            val below = kept.map { compared[it] }
            AnswerUi(
                bubble = s.bubble || gaps.isNotEmpty(),
                blocks = blocks,
                copy = s.copy,
                note = s.note,
                lines = s.lines,
                details = s.details.map(::block),
                sites = s.sites,
                above = s.above.mapNotNull { card(it, zone, null) },
                below = below,
                pages = s.pages.map(::page),
                files = s.files.map { f ->
                    CardLine(ChatModel.fileName(f.path), ChatModel.folderOf(f.path), file = true,
                        taskId = if (f.index != null) taskId else null, index = f.index?.toInt())
                },
                statusWords = s.statusWords,
                gaps = gaps,
                fix = a.fix,
                aboveUndo = s.above.filter { card(it, zone, null) != null }.map { UndoTarget.of(it) },
                belowUndo = kept.map { undos[it] },
                pictures = s.pictures.mapNotNull { p ->
                    p.id?.takeIf { it.isNotEmpty() }?.let { PictureShown(it, p.caption ?: p.name ?: p.site ?: "") }
                },
                used = s.below.filter { it.kindOf == "used_memory" }.flatMap { it.items }
                    .filter { it.words.isNotBlank() }
                    .map { UsedShown(it.id, it.words, time(it.keptAt), it.origin) },
            )
        }

    /** A notice's cards as FERB.app lays them out. */
    fun notice(text: String, quotes: Int, cards: List<ResultCard>, hidden: List<String>, zone: ZoneId = ZoneId.systemDefault()): NoticeUi =
        // no cards: nothing to lay out (the library's answer then is always this)
        if (cards.isEmpty()) NoticeUi(false, emptyList(), emptyList(), emptyList()) else keep(listOf("n", text, quotes, cards, hidden)) {
            MainGuard.offMain("notice_shown")
            val s = com.ferb.mobile.noticeShown(text, quotes.toUInt(), cards, hidden)
            NoticeUi(s.boxSays, s.above.mapNotNull { card(it, zone, s.boxWords) }, s.notes.mapNotNull { card(it, zone, null) }, s.pages.map(::page),
                s.pages.firstOrNull { it.page == Review.PAGE }?.let { it.line ?: "Review" })
        }

    /** Receipt cards under the first reply (no layout of their own on the Mac but the same card views). */
    fun cards(cards: List<ResultCard>, hidden: List<String>, zone: ZoneId = ZoneId.systemDefault()): List<ResultShown> =
        cards.filter { box(it)?.let { b -> b !in hidden } ?: true }
            .filter { it.kindOf in setOf("reminder", "event", "note", "payment", "send", "schedules") }
            .mapNotNull { card(it, zone, null) }

    /** A card's box (FERB.app's ResultCard.box; the library's `shown::card_box`). */
    private fun box(c: ResultCard): String? = when (c.kindOf) {
        "event" -> c.id.takeIf { c.kind in setOf("timer", "reminder", "schedule") }
        "reminder" -> c.scheduleId ?: c.repeatOf ?: c.timerId
        else -> null
    }

    private fun page(c: ResultCard): String = c.line ?: when (c.page) {
        "memory" -> "Open the Memory page"
        else -> "Open Phone settings"
    }

    // ---- the blocks ------------------------------------------------------------------------------------------------

    private fun runs(s: List<com.ferb.mobile.RichSpan>): List<RichRun> = s.map { RichRun(it.text, it.bold, it.italic, it.code, it.strike, it.link) }

    internal fun block(b: com.ferb.mobile.RichBlock): RichBlock = when (b) {
        is com.ferb.mobile.RichBlock.Paragraph -> RichBlock.Paragraph(runs(b.spans))
        is com.ferb.mobile.RichBlock.Heading -> RichBlock.Heading(b.level.toInt(), runs(b.spans))
        is com.ferb.mobile.RichBlock.ListItem -> RichBlock.Item(b.marker, b.level.toInt(), runs(b.spans))
        is com.ferb.mobile.RichBlock.Quote -> RichBlock.Quote(runs(b.spans))
        is com.ferb.mobile.RichBlock.Code -> RichBlock.Code(b.text, b.language)
        is com.ferb.mobile.RichBlock.Table -> RichBlock.Table(b.header.map { runs(it.spans) }, b.rows.map { r -> r.cells.map { runs(it.spans) } },
            b.align.map(com.ferb.design.components.CellAlign::of))
        com.ferb.mobile.RichBlock.Divider -> RichBlock.Divider
    }

    // ---- the cards: FERB.app's ResultCards.swift words -------------------------------------------------------------

    fun time(text: String?): Instant? = text?.let {
        runCatching { OffsetDateTime.parse(it).toInstant() }.getOrNull() ?: runCatching { Instant.parse(it) }.getOrNull()
    }

    /** CardTime.day: Today, Tomorrow, a weekday within the week, else a short date. */
    fun day(at: Instant, zone: ZoneId, today: LocalDate = LocalDate.now(zone), locale: Locale = Locale.getDefault()): String {
        val d = at.atZone(zone).toLocalDate()
        val days = java.time.temporal.ChronoUnit.DAYS.between(today, d)
        return when {
            days == 0L -> "Today"
            days == 1L -> "Tomorrow"
            days in 2..6 -> d.format(DateTimeFormatter.ofPattern("EEEE", locale))
            else -> d.format(DateTimeFormatter.ofPattern("EEE, MMM d", locale))
        }
    }

    fun clock(at: Instant, zone: ZoneId, locale: Locale = Locale.getDefault()): String =
        at.atZone(zone).format(DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT).withLocale(locale))

    private fun cap(s: String) = s.replaceFirstChar { it.titlecase() }

    /** A card's countdown (FERB.app's CountdownLine): to the schedule's end when it has one, else a reminder's next run. */
    private fun countdown(c: ResultCard, zone: ZoneId): CountdownShown? {
        if (c.kindOf != "reminder" && c.kindOf != "event") return null
        time(c.until)?.let { end ->
            val local = end.atZone(zone)
            val caption = if (local.hour == 0 && local.minute == 0 && local.second == 0) "until it ends, last day " + day(end.minusSeconds(1), zone)
            else "until it ends, " + day(end, zone) + " " + clock(end, zone)
            return CountdownShown(end.toEpochMilli(), caption, "ended")
        }
        if (c.kindOf == "reminder") time(c.nextRun)?.let { next ->
            return CountdownShown(next.toEpochMilli(), "until the next one, " + day(next, zone) + " " + clock(next, zone), "next run due")
        }
        return null
    }

    /**
     * The first comparison card takes the answer's first table: what was compared across the top, the rows down the
     * side, FERB's pick lit as a column (else a row); the table leaves the words. Without a table nothing changes.
     */
    fun comparing(blocks: List<RichBlock>, below: List<ResultShown>): Pair<List<RichBlock>, List<ResultShown>> {
        val at = below.indexOfFirst { it is ResultShown.Comparison }
        val t = blocks.indexOfFirst { it is RichBlock.Table }
        if (at < 0 || t < 0) return blocks to below
        val c = below[at] as ResultShown.Comparison
        val table = blocks[t] as RichBlock.Table
        fun text(runs: List<com.ferb.design.components.RichRun>) = runs.joinToString("") { it.text }.trim()
        val header = table.header.map(::text)
        val rows = table.rows.map { r -> r.map(::text) }
        val pick = c.pickName?.trim()?.lowercase()
        val column = pick?.let { p -> header.indices.drop(1).firstOrNull { header[it].lowercase() == p } }
        val row = if (column == null) pick?.let { p -> rows.indexOfFirst { it.firstOrNull()?.lowercase() == p }.takeIf { it >= 0 } } else null
        return blocks.filterIndexed { i, _ -> i != t } to below.toMutableList().also { it[at] = c.copy(header = header, rows = rows, pickColumn = column, pickRow = row) }
    }

    fun card(c: ResultCard, zone: ZoneId, words: String?): ResultShown? = when (c.kindOf) {
        "reminder" -> ResultShown.Reminder(
            timer = c.kind == "timer", title = c.title ?: "Scheduled reminder", words = words,
            due = time(c.due)?.let { "Due " + day(it, zone) + ", " + clock(it, zone) }, repeats = c.repeatRule != null,
            countdown = countdown(c, zone),
        )
        "event" -> {
            val timer = c.kind == "timer"
            val icon: ImageVector = if (timer) CardIcons.timer else if (c.kind == "reminder") CardIcons.reminder else CardIcons.calendar
            val meta = if (timer) "Timer set" else if (c.kind == "reminder") "Reminder set" else if (c.changed) "Schedule changed" else "Scheduled"
            val changes = if (!c.changed) emptyList() else buildList {
                c.wasRepeat?.let { add("Was" to it); add("Now" to (c.repeatRule ?: "")) }
                c.wasRequest?.let { add("Instructions were" to it); add("Instructions now" to (c.request ?: "")) }
            }
            val rule = c.repeatRule?.let { cap(it) + (c.watch?.let { w -> ", $w" } ?: "") } ?: c.watch?.let(::cap)
            val w = time(c.`when`)
            ResultShown.Event(meta, icon, c.what ?: "", w?.let { day(it, zone) }, w?.let { clock(it, zone) }, c.repeatRule != null, rule, changes, countdown(c, zone))
        }
        // a memory kept is marked in his own words (KeptMark), never a "Remembered" card (APP-1161); a note still waiting
        // for his Keep and one forgotten are their cards
        "note" -> when (c.state) {
            "proposed" -> ResultShown.Note("Saved in my words · waits for your Keep", c.text ?: "", false)
            "forgotten" -> ResultShown.Note("Forgotten", c.text ?: "", true)
            else -> null
        }
        "payment" -> ResultShown.Payment(c.merchant ?: c.site ?: "Payment", c.site?.takeIf { it != c.merchant }, c.savedCard, c.amount)
        "send" -> {
            val place = c.app ?: c.site ?: ""
            val verb = mapOf("call" to "Called", "mailbox_send" to "Emailed", "post" to "Posted", "reply" to "Replied")[c.kind] ?: "Sent"
            val icon = mapOf("call" to CardIcons.call, "mailbox_send" to CardIcons.mail, "post" to CardIcons.post, "reply" to CardIcons.reply)[c.kind] ?: CardIcons.send
            ResultShown.Send(initials(c.recipient ?: ""), c.recipient ?: place, verb + if (c.recipient == null) "" else " · $place", icon, c.account)
        }
        "schedules" -> {
            val rows = c.schedules.orEmpty()
            ResultShown.Schedules(
                when (rows.size) { 0 -> "No schedules"; 1 -> "1 schedule"; else -> "${rows.size} schedules" },
                rows.map { r ->
                    val next = time(r.nextRun)
                    ScheduleShown(r.name, cap(r.repeatRule) + (r.watch?.let { ", $it" } ?: ""), r.state.takeIf { it != "active" },
                        next?.let { day(it, zone) }, next?.let { clock(it, zone) })
                },
            )
        }
        // e3 §11a: a booking the worker made, as the redesign's BookingThing (its day, place, time and what, whose name)
        "booking" -> (c.place ?: c.site)?.let { place ->
            val w = time(c.`when`)?.atZone(zone)
            val locale = Locale.getDefault()
            ResultShown.Booking(
                place,
                w?.dayOfWeek?.getDisplayName(java.time.format.TextStyle.SHORT, locale)?.uppercase(locale)?.trimEnd('.'),
                w?.dayOfMonth?.toString(),
                listOf(listOfNotNull(w?.let { clock(it.toInstant(), zone) }, c.detail), listOfNotNull(c.foot, c.address))
                    .map { it.joinToString(" · ") }.filter { it.isNotEmpty() },
                c.address,
            )
        }
        // e3 §11a, PHN-887: the worker's call (FERB.app's SentThing for a call, re.thing.sent "A call"): whom it was to as
        // their initial, what came of it, "Called <who> · what they said"; no Call back (no number reaches the phone)
        "call" -> {
            val who = c.recipient ?: c.app ?: c.site ?: ""
            if (c.outcome == null && who.isBlank()) null else {
                val line = listOfNotNull(who.takeIf { it.isNotBlank() }?.let { "Called $it" }, c.said).joinToString(" · ")
                ResultShown.Call((who.ifBlank { c.outcome ?: "?" }).trim().take(1).uppercase().ifEmpty { "?" }, c.outcome ?: who,
                    line.ifEmpty { null })
            }
        }
        // PHN-887: a refund the worker asked for (FERB.app's ReceiptThing for a refund, re.thing.paid "A refund")
        "refund" -> if (c.amount == null && c.merchant == null) null else ResultShown.Refund(
            c.merchant ?: c.site ?: "", c.amount, c.detail ?: ("To your " + (c.savedCard ?: "card")), c.reason,
            c.url?.takeIf { u -> runCatching { java.net.URI(u) }.getOrNull()?.let { it.scheme?.lowercase() in setOf("https", "http") && it.host != null } == true },
        )
        // PHN-887: a list FERB wrote (FERB.app's ListThing): numbered rows with hairlines, and Copy
        "list" -> if (c.listItems.isEmpty()) null else ResultShown.Items(c.listItems)
        // PHN-887: a comparison: its table is the answer's ([comparing] fills it in); here its pick and its reason
        "comparison" -> ResultShown.Comparison(emptyList(), emptyList(), null, null, c.reason, c.pick)
        // kb GATE-634: a saved secret the owner asked to see, drawn by its own live card (place and name, never a value)
        "secret" -> c.place?.let { place -> ResultShown.Secret(c.name ?: "Secret", place, c.shownPlace) }
        // a kind this build doesn't draw: nothing (its line stays in FERB's words, as on the Mac)
        else -> null
    }

    /** FERB.app's ResultCard.initials: the first letters of the first two words of the name (an address's name part). */
    fun initials(name: String): String {
        val person = name.substringBefore('@')
        val letters = person.split(Regex("[^\\p{L}\\p{N}]+")).filter { it.isNotEmpty() }.take(2).joinToString("") { it.first().uppercase() }
        return letters.ifEmpty { "?" }
    }

}
