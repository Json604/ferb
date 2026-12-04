package com.ferb.app.model

import com.ferb.mobile.GivenItem

/**
 * His message's words without what he pasted (contract e3 §10d, APP-1197): each paste and address is a tile of its own,
 * so the words under them are what is left, the seams closed to one space or one line break. The offsets are UTF-16,
 * as Kotlin's own indices; one that doesn't fit the words is left in them.
 */
object GivenWords {
    fun pasted(item: GivenItem, text: String): String? {
        val start = item.start?.toInt() ?: return null
        val end = item.end?.toInt() ?: return null
        return if (start in 0 until end && end <= text.length) text.substring(start, end) else null
    }

    fun rest(text: String, given: List<GivenItem>): String {
        val cuts = given.filter { (it.kind == "paste" || it.kind == "link") && pasted(it, text) != null }
            .map { it.start!!.toInt() to it.end!!.toInt() }.sortedBy { it.first }
        if (cuts.isEmpty()) return text
        val out = StringBuilder()
        var at = 0
        for ((start, end) in cuts) {
            if (start < at) { at = maxOf(at, end); continue }
            seam(out, text.substring(at, start))
            at = end
        }
        seam(out, text.substring(at))
        return out.toString().trim()
    }

    private fun seam(out: StringBuilder, piece: String) {
        if (out.isEmpty()) { out.append(piece); return }
        val left = out.toString().trimEnd(' ', '\t')
        val right = piece.trimStart(' ', '\t')
        if (right.isEmpty()) { out.setLength(0); out.append(left); return }
        val lineBreak = left.endsWith('\n') || right.startsWith('\n')
        out.setLength(0)
        out.append(left)
        if (!lineBreak && left.isNotEmpty()) out.append(' ')
        out.append(right)
    }

    /** A paste's line count: the Mac's, else counted. */
    fun lines(item: GivenItem, words: String): Int = item.lines?.toInt() ?: (words.trimEnd('\n').count { it == '\n' } + 1)
}

/**
 * What he pasted in the message box that is held out of the field as a tile (the lab's re.phone.given, re.given.paste;
 * the Mac's APP-934, APP-935): a paste that is wholly one web address, or one past the Mac's limit for a long paste.
 * [at] is its place in the field's words (UTF-16); on send it goes back there as the very text he pasted, so what goes
 * to the Mac is what pasting it into the field would have sent. [link] is the address when it is one.
 */
data class HeldPaste(val id: Long, val text: String, val at: Int, val link: String? = null)

object HeldPastes {
    /** FERB.app's LongPaste.limit (APP-934, as confirmed): more characters or more lines than this is long. */
    const val LIMIT_CHARACTERS = 2_000
    const val LIMIT_LINES = 30

    /** FERB.app's GivenLink.address: the whole text, trimmed, is one http(s) address with a dotted host; else null. */
    fun address(text: String): String? {
        val trimmed = text.trim()
        if (trimmed.isEmpty() || trimmed.any { it.isWhitespace() }) return null
        val uri = runCatching { java.net.URI(trimmed) }.getOrNull() ?: return null
        val scheme = uri.scheme?.lowercase() ?: return null
        if (scheme != "http" && scheme != "https") return null
        val host = uri.host ?: return null
        if (!host.contains('.') || host.startsWith('.') || host.endsWith('.')) return null
        return trimmed
    }

    /** Lines as the field shows them; a final line break doesn't start another (FERB.app's LongPaste.lines). */
    fun lines(text: String): Int = if (text.isEmpty()) 0 else text.trimEnd('\n').count { it == '\n' } + 1

    fun isLong(text: String): Boolean = text.length > LIMIT_CHARACTERS || lines(text) > LIMIT_LINES

    /**
     * The field went from [before] to [after]: the held places follow the edit (text put at a place goes after it; a
     * place inside words taken away moves to where they were), and a single insertion that is wholly an address or a
     * long paste is taken out of the field and held at its place. Typing never inserts more than a keyboard's word at a
     * time, so a whole address or a long text in one change is a paste. Returns the field's words and what is held.
     */
    fun follow(before: String, after: String, held: List<HeldPaste>, nextId: () -> Long): Pair<String, List<HeldPaste>> {
        if (before == after) return after to held
        var start = 0
        val most = minOf(before.length, after.length)
        while (start < most && before[start] == after[start]) start++
        var tail = 0
        while (tail < most - start && before[before.length - 1 - tail] == after[after.length - 1 - tail]) tail++
        // never half a character: the change starts and ends on whole ones
        while (start > 0 && after[start - 1].isHighSurrogate()) start--
        while (tail > 0 && after[after.length - tail].isLowSurrogate()) tail--
        val oldEnd = before.length - tail
        val inserted = after.substring(start, after.length - tail)
        val shift = inserted.length - (oldEnd - start)
        fun moved(at: Int) = when {
            at <= start -> at
            at >= oldEnd -> at + shift
            else -> start
        }
        val link = address(inserted)
        if (inserted.length > 1 && (link != null || isLong(inserted))) {
            val words = after.removeRange(start, start + inserted.length)
            // the places follow the paste's removal too: it never stood in the field
            val kept = held.map { it.copy(at = if (it.at >= oldEnd) it.at + start - oldEnd else minOf(it.at, start)) }
            return words to kept + HeldPaste(nextId(), inserted, start, link)
        }
        return after to held.map { it.copy(at = moved(it.at)) }
    }

    /**
     * The message as sent: every held paste back at its place, as pasted, in the order he pasted, in the field's words.
     * An address that would touch a word gets a space on that side, so it stays an address in the message (as the
     * iPhone does: he pastes the address, then types, and his words start where it was).
     */
    fun expanded(words: String, held: List<HeldPaste>): String {
        if (held.isEmpty()) return words
        val out = StringBuilder(words)
        // from the last place to the first, so each insertion leaves the earlier places where they are
        for (h in held.sortedWith(compareBy<HeldPaste>({ it.at.coerceIn(0, words.length) }, { it.id })).asReversed()) {
            val at = h.at.coerceIn(0, out.length)
            var piece = h.text
            if (h.link != null) {
                if (at > 0 && !out[at - 1].isWhitespace()) piece = " $piece"
                if (at < out.length && !out[at].isWhitespace()) piece = "$piece "
            }
            out.insert(at, piece)
        }
        return out.toString()
    }
}
