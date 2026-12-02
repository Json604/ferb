package com.ferb.app.terminal

import android.view.KeyEvent
import android.view.inputmethod.EditorInfo
import android.widget.EditText
import org.json.JSONArray
import org.json.JSONObject

/**
 * What a keyboard does to the terminal's hidden field, step by step, the way Gboard does it: through the field's own
 * input connection (commit, compose, delete before the cursor, move the cursor, a composing region over a word) or as
 * a key event; and a quick-key chip's [Reset]. Read from the typing fixture (terminal/typing.json) and run on a real
 * EditText under Robolectric, so the field, its TextWatcher and the input connection are Android's own.
 */
sealed interface TypingStep {
    data class Commit(val text: String) : TypingStep
    data class Compose(val text: String) : TypingStep
    data object Finish : TypingStep
    data class Region(val start: Int, val end: Int) : TypingStep
    data class Delete(val before: Int) : TypingStep
    data class Select(val start: Int, val end: Int) : TypingStep
    data class Key(val name: String) : TypingStep
    data object Reset : TypingStep

    companion object {
        fun parse(steps: JSONArray): List<TypingStep> = (0 until steps.length()).map { i ->
            val s = steps.getJSONObject(i)
            when {
                s.has("commit") -> Commit(s.getString("commit"))
                s.has("compose") -> Compose(s.getString("compose"))
                s.has("finish") -> Finish
                s.has("region") -> s.getJSONArray("region").let { Region(it.getInt(0), it.getInt(1)) }
                s.has("delete") -> Delete(s.getInt("delete"))
                s.has("select") -> s.getJSONArray("select").let { Select(it.getInt(0), it.getInt(1)) }
                s.has("key") -> Key(s.getString("key"))
                s.has("reset") -> Reset
                else -> error("unknown step $s")
            }
        }
    }
}

/** What the field sent, in order: typed bytes, or a paste. */
data class Sent(val kind: String, val text: String) {
    fun json(): JSONObject = JSONObject().put(kind, text)

    companion object {
        fun parse(out: JSONArray): List<Sent> = (0 until out.length()).map { i ->
            val o = out.getJSONObject(i)
            if (o.has("send")) Sent("send", o.getString("send")) else Sent("paste", o.getString("paste"))
        }
    }
}

object TypingScript {
    private val keys = mapOf(
        "ENTER" to (KeyEvent.KEYCODE_ENTER to 0),
        "TAB" to (KeyEvent.KEYCODE_TAB to 0),
        "SHIFT_TAB" to (KeyEvent.KEYCODE_TAB to (KeyEvent.META_SHIFT_ON or KeyEvent.META_SHIFT_LEFT_ON)),
        "ESCAPE" to (KeyEvent.KEYCODE_ESCAPE to 0),
        "UP" to (KeyEvent.KEYCODE_DPAD_UP to 0),
        "DOWN" to (KeyEvent.KEYCODE_DPAD_DOWN to 0),
        "LEFT" to (KeyEvent.KEYCODE_DPAD_LEFT to 0),
        "RIGHT" to (KeyEvent.KEYCODE_DPAD_RIGHT to 0),
        "DEL" to (KeyEvent.KEYCODE_DEL to 0),
    )

    /** Runs [steps] on [field]; [reset] is what a quick-key chip does to it. */
    fun run(field: EditText, steps: List<TypingStep>, reset: () -> Unit) {
        val ic = field.onCreateInputConnection(EditorInfo()) ?: error("the field gives no input connection")
        for (s in steps) {
            when (s) {
                is TypingStep.Commit -> ic.commitText(s.text, 1)
                is TypingStep.Compose -> ic.setComposingText(s.text, 1)
                TypingStep.Finish -> ic.finishComposingText()
                is TypingStep.Region -> ic.setComposingRegion(s.start, s.end)
                is TypingStep.Delete -> ic.deleteSurroundingText(s.before, 0)
                is TypingStep.Select -> ic.setSelection(s.start, s.end)
                is TypingStep.Key -> {
                    // the key's press only: what the field does with a key happens there (its release changes nothing)
                    val (code, meta) = keys[s.name] ?: error("unknown key ${s.name}")
                    field.onKeyDown(code, KeyEvent(0L, 0L, KeyEvent.ACTION_DOWN, code, 0, meta))
                }
                TypingStep.Reset -> reset()
            }
        }
    }
}
