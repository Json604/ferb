package com.ferb.app.terminal

import android.app.Application
import androidx.test.core.app.ApplicationProvider
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/**
 * Live typing (kb PHN-857) against the owner's tested experiment, byte for byte: terminal/typing.json holds what his
 * LiveTerminalInputView sent for each case (recorded by running his class unchanged on Android's own EditText), and
 * FERB's field must send exactly that through the same input connection, except where a difference is named here.
 */
@RunWith(RobolectricTestRunner::class)
@Config(application = Application::class, sdk = [35])
class LiveTypingTest {
    private val fixture = JSONObject(javaClass.getResource("/terminal/typing.json")!!.readText())

    /**
     * The one deliberate difference (LiveTyping): a deletion counts characters, not UTF-16 units. The experiment sent
     * two DELs for one emoji deleted, so the Mac lost a character more than the phone did.
     */
    private val differences = mapOf(
        "an emoji deleted" to listOf(Sent("send", "hi 😀"), Sent("send", "\u007f")),
    )

    private fun run(steps: List<TypingStep>): List<Sent> {
        val field = LiveTerminalInputView(ApplicationProvider.getApplicationContext())
        val sent = ArrayList<Sent>()
        field.onSendBytes = { sent += Sent("send", it) }
        field.onPasteMultiLine = { sent += Sent("paste", it) }
        TypingScript.run(field, steps) { field.resetBuffer() }
        return sent
    }

    // decision: PHN-857
    @Test
    fun the_field_sends_what_the_experiment_sent_case_by_case() {
        val cases = fixture.getJSONArray("cases")
        assertTrue("the recorded cases are there", cases.length() >= 25)
        for (i in 0 until cases.length()) {
            val c = cases.getJSONObject(i)
            val name = c.getString("name")
            if (name in differences) continue
            assertEquals(name, Sent.parse(c.getJSONArray("out")), run(TypingStep.parse(c.getJSONArray("steps"))))
        }
    }

    // decision: PHN-857
    @Test
    fun deleting_an_emoji_deletes_one_character_on_the_mac() {
        val cases = fixture.getJSONArray("cases")
        val named = (0 until cases.length()).map { cases.getJSONObject(it) }.filter { it.getString("name") in differences }
        assertEquals("each named difference is a recorded case", differences.keys, named.map { it.getString("name") }.toSet())
        for (c in named) {
            val name = c.getString("name")
            val experiment = Sent.parse(c.getJSONArray("out"))
            val ours = run(TypingStep.parse(c.getJSONArray("steps")))
            assertEquals(name, differences[name], ours)
            assertTrue("$name still differs from the experiment (else drop the difference)", experiment != ours)
        }
    }

    // decision: PHN-857
    @Test
    fun the_field_is_the_experiments_keyboard_field() {
        val field = LiveTerminalInputView(ApplicationProvider.getApplicationContext())
        val type = field.inputType
        // suggestions and autocorrect on, several lines, and never capitalised (the owner's third try)
        assertEquals(android.text.InputType.TYPE_CLASS_TEXT, type and android.text.InputType.TYPE_MASK_CLASS)
        assertTrue(type and android.text.InputType.TYPE_TEXT_FLAG_AUTO_CORRECT != 0)
        assertTrue(type and android.text.InputType.TYPE_TEXT_FLAG_MULTI_LINE != 0)
        assertEquals(0, type and android.text.InputType.TYPE_TEXT_FLAG_CAP_SENTENCES)
        assertEquals(0, type and android.text.InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS)
        assertEquals(0, type and android.text.InputType.TYPE_MASK_VARIATION)
        // the four zero-width spaces, the cursor after them
        assertEquals(LiveTyping.SENTINEL, field.text.toString())
        assertEquals(4, field.selectionEnd)
    }
    /**
     * The owner's report (2026-12-03): in Claude Code he tapped in the middle of the line he was typing, then pressed
     * Backspace, and the phone and the Mac disagreed. A tap or a caret moved into the middle never moves anything on
     * the field: the cursor stays at the end, where the Mac's is, so each Backspace is one DEL there and typing goes
     * there too. The Mac's cursor moves only by the arrow keys, which start the field over.
     */
    // decision: PHN-857, PHN-861
    @Test
    fun a_caret_moved_into_the_line_never_drifts_from_the_macs() {
        val d = LiveTyping.DEL
        val s = LiveTyping.SENTINEL.length
        // the caret put into the middle of "hello world", then three Backspaces (the keyboard's delete), then XY
        val moved = run(listOf(TypingStep.Commit("hello world"), TypingStep.Select(s + 5, s + 5), TypingStep.Delete(1),
            TypingStep.Delete(1), TypingStep.Delete(1), TypingStep.Commit("XY")))
        assertEquals(listOf(Sent("send", "hello world"), Sent("send", d), Sent("send", d), Sent("send", d), Sent("send", "XY")), moved)
        // the same with the Backspace key held (each repeat is a key press)
        val held = run(listOf(TypingStep.Commit("ab"), TypingStep.Select(s, s), TypingStep.Key("DEL"), TypingStep.Key("DEL"),
            TypingStep.Key("DEL"), TypingStep.Key("DEL")))
        assertEquals(listOf(Sent("send", "ab"), Sent("send", d), Sent("send", d), Sent("send", d), Sent("send", d)), held)
        // the left arrow moves the Mac's cursor, then a Backspace deletes there and the field started over
        val arrow = run(listOf(TypingStep.Commit("abc"), TypingStep.Key("LEFT"), TypingStep.Delete(1), TypingStep.Commit("x")))
        assertEquals(listOf(Sent("send", "abc"), Sent("send", "\u001b[D"), Sent("send", d), Sent("send", "x")), arrow)
    }

    /**
     * The keyboard's swipe left from Backspace selects the last words and deletes them: a selection over the tail is kept,
     * so the words go as DELs; one reaching into the zero-width spaces is put back at the end (nothing the owner typed
     * elsewhere is deleted).
     */
    // decision: PHN-857, PHN-861
    @Test
    fun a_swipe_from_backspace_deletes_the_last_words() {
        val d = LiveTyping.DEL
        val s = LiveTyping.SENTINEL.length
        val swiped = run(listOf(TypingStep.Commit("git status"), TypingStep.Select(s + 4, s + 10), TypingStep.Commit("")))
        assertEquals(listOf(Sent("send", "git status"), Sent("send", d.repeat(6))), swiped)
        val all = run(listOf(TypingStep.Commit("git"), TypingStep.Select(0, s + 3), TypingStep.Commit("")))
        assertEquals(listOf(Sent("send", "git")), all)
    }
}
