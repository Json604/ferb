package com.ferb.app.terminal

/**
 * Live typing into a terminal (kb PHN-857; the owner's experiment's LiveTerminalInputView, which he tested on his
 * phone): the hidden field holds four zero-width spaces and, after them, what was typed since it last started over.
 * Every change is compared with what was already sent, so a letter goes at once, a correction the keyboard makes
 * ("phoen" to "phone ") deletes and types only what changed, a backspace into the zero-width spaces still reaches the
 * terminal however empty the line is, an Enter is a carriage return, and several lines pasted at once go as one paste.
 * No Android here: the field (LiveTerminalInputView) hands its whole text over and starts over when told.
 *
 * One deliberate difference from the experiment: a deletion counts characters, not UTF-16 units, so deleting an emoji
 * on the phone deletes one character on the Mac where the experiment deleted two (LiveTypingTest names it).
 */
class LiveTyping(private val send: (String) -> Unit, private val paste: (String) -> Unit) {
    /** What was typed after the zero-width spaces and has been sent. */
    var synced: String = ""
        private set

    /** The field starts over (a quick key, an Enter, a long line): nothing typed is waiting. */
    fun reset() {
        synced = ""
    }

    /**
     * The field's whole text after the keyboard changed it: sends what changed. True when the field must start over
     * (its text back to the zero-width spaces alone).
     */
    fun changed(full: String): Boolean {
        if (!full.startsWith(SENTINEL)) {
            // a backspace into the zero-width spaces (or a deletion reaching them): each one gone is a backspace
            val remaining = full.takeWhile { it == ZWSP }.length
            val deleted = (SENTINEL.length - remaining).coerceAtLeast(0)
            val backspaces = chars(synced) + deleted.coerceAtLeast(1)
            val leftover = full.dropWhile { it == ZWSP }
            send(DEL.repeat(backspaces))
            if (leftover.isNotEmpty()) return suffixChanged("", leftover)
            synced = ""
            return true
        }
        return suffixChanged(synced, full.substring(SENTINEL.length))
    }

    private fun suffixChanged(prev: String, current: String): Boolean {
        val newline = current.indexOf('\n')
        if (newline >= 0) {
            val delta = current.length - prev.length
            val severalLines = delta > 2 && current.trimEnd('\n').contains('\n')
            if (severalLines) {
                // a paste of several lines: what was typed before it goes, and the whole of it is pasted, unsent
                if (prev.isNotEmpty()) send(DEL.repeat(chars(prev)))
                paste(current)
                synced = ""
                return true
            }
            // the keyboard's Enter: what came before it, then a carriage return
            diff(prev, current.substring(0, newline))
            send("\r")
            synced = ""
            return true
        }
        diff(prev, current)
        synced = current
        // a long line starts over at a space, so the field stays short
        if (synced.length > LONG_LINE && synced.endsWith(' ')) {
            synced = ""
            return true
        }
        return false
    }

    private fun diff(prev: String, next: String) {
        if (prev == next) return
        // never splits a surrogate pair (Kotlin's commonPrefixWith)
        val common = prev.commonPrefixWith(next).length
        val gone = prev.codePointCount(common, prev.length)
        if (gone > 0) send(DEL.repeat(gone))
        val added = next.substring(common)
        if (added.isNotEmpty()) send(added)
    }

    private fun chars(s: String): Int = s.codePointCount(0, s.length)

    companion object {
        const val ZWSP = '​'

        /** Four zero-width spaces: no word for the keyboard's suggestions, and something for a backspace to delete. */
        const val SENTINEL = "​​​​"

        /** DEL, what a terminal's backspace sends. */
        const val DEL = "\u007f"

        /** The experiment's bound: past 240 typed at a space, the field starts over. */
        const val LONG_LINE = 240
    }
}
