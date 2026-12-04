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
