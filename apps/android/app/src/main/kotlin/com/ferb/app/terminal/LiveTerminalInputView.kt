package com.ferb.app.terminal

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Color
import android.text.Editable
import android.text.InputType
import android.text.TextWatcher
import android.view.KeyEvent
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputMethodManager
import android.widget.EditText

/**
 * The terminal's keyboard (kb PHN-857; the owner's experiment's LiveTerminalInputView, with one addition: a selection
 * the keyboard makes over the tail is kept, see onSelectionChanged): a 1 by 1 transparent EditText the keyboard types into as into any text field, so its suggestions, autocorrect, glide
 * typing, clipboard chips and dictation all work, while [LiveTyping] sends every change to the terminal at once. Not
 * capitalised (commands are lower case); the cursor is kept at the end so the keyboard always edits the tail
 * (a tap anywhere never moves it: the Mac's cursor moves only by the arrow keys). The WebView above it never takes the keyboard (TerminalWebView), so this field keeps it.
 */
@SuppressLint("ViewConstructor", "AppCompatCustomView")
class LiveTerminalInputView(context: Context) : EditText(context) {
    /** Typed bytes and control keys, as UTF-8 text. */
    var onSendBytes: ((String) -> Unit)? = null

    /** Several lines pasted at once (sent as one paste: bracketed when the program asks). */
    var onPasteMultiLine: ((String) -> Unit)? = null

    private var internalChange = false
    private val typing = LiveTyping(
        send = { onSendBytes?.invoke(it) },
        paste = { text -> onPasteMultiLine?.invoke(text) ?: onSendBytes?.invoke(text) },
    )

    init {
        background = null
        setTextColor(Color.TRANSPARENT)
        setHintTextColor(Color.TRANSPARENT)
        isCursorVisible = false
        setPadding(0, 0, 0, 0)
        isSingleLine = false
        // the keyboard's suggestions, autocorrect, glide typing and voice, without capitalising commands (trap: no
        // TYPE_TEXT_FLAG_CAP_SENTENCES; a VISIBLE_PASSWORD field hides the suggestions, the owner's second try)
        inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_AUTO_CORRECT or InputType.TYPE_TEXT_FLAG_MULTI_LINE
        imeOptions = EditorInfo.IME_FLAG_NO_FULLSCREEN or EditorInfo.IME_FLAG_NO_EXTRACT_UI

        resetBuffer()

        addTextChangedListener(object : TextWatcher {
            override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) {}
            override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) {}

            override fun afterTextChanged(s: Editable?) {
                if (internalChange) return
                if (typing.changed(s?.toString().orEmpty())) resetBuffer()
            }
        })
    }

    /** Back to the zero-width spaces alone: the keyboard starts a fresh word (a quick key, an Enter, a long line). */
    fun resetBuffer() {
        internalChange = true
        typing.reset()
        setText(LiveTyping.SENTINEL)
        setSelection(LiveTyping.SENTINEL.length)
        internalChange = false
    }

    override fun onSelectionChanged(selStart: Int, selEnd: Int) {
        super.onSelectionChanged(selStart, selEnd)
        val len = text?.length ?: 0
        if (internalChange || len < LiveTyping.SENTINEL.length) return
        // The cursor stays at the end, where the Mac's cursor is: the field never holds a caret of its own that could
        // drift from the terminal's (the cursor moves on the Mac only through the arrow keys, which start the field
        // over). Kept: a selection that ends at the end and stays out of the zero-width spaces (the keyboard's swipe
        // left from Backspace over the last words), so deleting it is a tail edit, sent as DELs.
        if (keeps(minOf(selStart, selEnd), maxOf(selStart, selEnd), len)) return
        internalChange = true
        setSelection(len)
        internalChange = false
    }

    private fun keeps(start: Int, end: Int, len: Int): Boolean = end == len && start >= LiveTyping.SENTINEL.length

    fun focusAndShowKeyboard() {
        requestFocus()
        val imm = context.getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager
        imm?.showSoftInput(this, InputMethodManager.SHOW_IMPLICIT)
    }

    fun hideKeyboard() {
        val imm = context.getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager
        imm?.hideSoftInputFromWindow(windowToken, 0)
    }

    override fun onKeyDown(keyCode: Int, event: KeyEvent): Boolean {
        val seq: String? = when (keyCode) {
            KeyEvent.KEYCODE_ENTER, KeyEvent.KEYCODE_NUMPAD_ENTER -> "\r"
            KeyEvent.KEYCODE_TAB -> if (event.isShiftPressed) "\u001b[Z" else "\t"
            KeyEvent.KEYCODE_ESCAPE -> "\u001b"
            KeyEvent.KEYCODE_DPAD_UP -> "\u001b[A"
            KeyEvent.KEYCODE_DPAD_DOWN -> "\u001b[B"
            KeyEvent.KEYCODE_DPAD_RIGHT -> "\u001b[C"
            KeyEvent.KEYCODE_DPAD_LEFT -> "\u001b[D"
            KeyEvent.KEYCODE_DEL -> {
                // an empty line still backspaces on the Mac; inside a word the field deletes and the change is sent
                if (typing.synced.isEmpty()) {
                    onSendBytes?.invoke(LiveTyping.DEL)
                    resetBuffer()
                    return true
                }
                null
            }
            else -> null
        }
        if (seq != null) {
            onSendBytes?.invoke(seq)
            resetBuffer()
            return true
        }
        return super.onKeyDown(keyCode, event)
    }
}
