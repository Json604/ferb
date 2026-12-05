package com.ferb.app

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performScrollToIndex
import androidx.lifecycle.SavedStateHandle
import androidx.test.core.app.ApplicationProvider
import com.ferb.app.model.ChatModel
import com.ferb.app.model.ChatRow
import com.ferb.app.model.LocalFiles
import com.ferb.app.model.Requests
import com.ferb.app.ui.Host
import com.ferb.app.ui.Main
import com.ferb.core.KeyHealth
import com.ferb.core.KeyState
import com.ferb.design.Phone
import com.ferb.design.components.PhoneTab
import com.ferb.design.preview.labMoment
import com.ferb.design.screens.LabAndroidChrome
import com.ferb.design.screens.PhoneInsets
import com.ferb.design.screens.PhoneScreen
import com.ferb.mobile.TranscriptView
import com.github.takahirom.roborazzi.captureRoboImage
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import java.io.File

/**
 * An answer that came after a later message (APP-580): it goes below, quoting his message, and where it would have been
 * the chat says "Answered below" in one quiet grey line under his words, as before the redesign and as FERB.app does;
 * never a request's box holding only that line (the owner, 2026-12-05). Goldens in app/src/test/screenshots/reply.
 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w412dp-h1000dp-port-mdpi")
class AnsweredBelowShotsTest {
    @get:Rule val compose = createComposeRule()

    private val phone = FakePhone()
    private val session = Session { 0L }
    private val vm by lazy {
        FerbViewModel(phone, session, Prefs(ApplicationProvider.getApplicationContext()), { true }, null, SavedStateHandle(),
            LocalFiles(java.nio.file.Files.createTempDirectory("ferb-below-shots").toFile()) { null }, account = testAccount())
    }
    private val host = object : Host {
        override fun stayConnected(on: Boolean) {}
        override fun blockScreenshots(on: Boolean) {}
        override fun askNotifications() {}
        override fun pickFiles(forChat: Boolean) {}
        override fun handOut(key: String, file: File, name: String, share: Boolean) {}
    }
    private val base = UiState(gate = Gate.MAIN, link = FakePhone.status(), keys = KeyHealth(KeyState.OK, KeyState.OK, KeyState.OK), conversation = "c1")

    @Composable
    private fun Frame(ui: UiState) {
        Box(Modifier.size(Phone.frameWidth, Phone.frameHeight).testTag("phone")) {
            PhoneScreen(labMoment(21.5), insets = PhoneInsets.Lab, glide = false, sheet = { LabAndroidChrome() }) {
                Main(vm, ui, PhoneTab.CHAT, home = false, PhoneInsets.Lab, labMoment(21.5), host)
            }
        }
    }

    private fun shoot(view: TranscriptView, name: String): List<ChatRow> {
        val rows = ChatModel.rows(view)
        val requests = Requests.of(view)
        compose.setContent { Frame(base.copy(rows = rows, requests = requests)) }
        compose.onNodeWithTag("chat-list").performScrollToIndex(Requests.group(rows, requests).lastIndex)
        compose.mainClock.autoAdvance = false
        repeat(40) { compose.mainClock.advanceTimeByFrame() }
        compose.onNodeWithTag("phone").captureRoboImage("src/test/screenshots/reply/$name", roborazziOptions = ScreenShotsTest.options)
        return Requests.group(rows, requests)
    }

    // decision: APP-580
    // decision: PHN-893
    @Test
    fun a_task_answered_below_is_one_quiet_line_under_his_words_not_a_box() {
        val shown = shoot(chat(task = true), "answered-below-task.png")
        // no request box for the turn whose answer went below; its line stays under his words
        assertTrue(shown.none { it is ChatRow.Slip && it.key == "m1:slip" })
        val below = shown.indexOfFirst { it.key == "m1:below" }
        assertTrue(below > shown.indexOfFirst { it.key == "m1" })
        assertTrue(below < shown.indexOfFirst { it.key == "m2" })
        // the later request is still a slip, and the answer below quotes his words
        assertEquals("↩ yes that one", (shown.single { it.key.endsWith(":quote") } as ChatRow.Line).text)
    }

    // decision: APP-580
    // decision: PHN-893
    @Test
    fun a_reply_answered_below_is_one_quiet_line_under_his_words() {
        val shown = shoot(chat(task = false), "answered-below-reply.png")
        assertTrue(shown.any { it.key == "m1:below" && it is ChatRow.Line && it.text == "Answered below" })
    }

    /** The owner's chat of 2026-12-05 in invented words: his answer to FERB's question, answered after a later message. */
    private fun chat(task: Boolean): TranscriptView {
        val at = "2026-01-02T09:00:00+00:00"
        fun said(id: String, request: String, text: String, task: String? = null) =
            Parity.entry(id, "message", request, mapOf("text" to text, "attachments" to emptyList<String>(), "hidden" to emptyList<String>()), task = task, at = at)
        fun answer(id: String, request: String, text: String, answers: String, task: String? = null, below: Boolean = false): Map<String, Any?> {
            val e = Parity.entry(id, "answer", request, mapOf("from" to if (task != null) "task" else "chat", "text" to text, "status" to "done",
                "verified" to false, "artifacts" to emptyList<String>(), "note" to null, "lines" to emptyList<String>(), "cards" to emptyList<Any>()),
                task = task, answers = answers, at = at)
            return if (below) e + ("placement" to "below") else e
        }
        val t1 = if (task) "t-1" else null
        val entries = listOfNotNull(
            said("m0", "r0", "is the second example in that talk true too?"),
            answer("a0", "r0", "Which example do you mean: the one shown in the talk, or a different one?", "m0"),
            said("m1", "r1", "yes that one", t1),
            if (task) Parity.entry("p1", "plan", "r1", mapOf("text" to "I'll look into it.", "plan_line" to "I'll look into it.",
                "lines" to emptyList<String>(), "name" to "Check the example"), task = t1, at = at) else null,
            said("m2", "r2", "don't open the book. just search"),
            answer("a2", "r2", "Got it.", "m2"),
            answer("a1", "r1", "**Mostly, yes.** The example in the talk is real, but it is told more neatly than it happened.\n\n" +
                "- The first part matches what was written at the time.\n- The ending was added later.\n\n" +
                "So it is fair as a story, but not word for word.", "m1", t1, below = true),
        )
        return Parity.view(*entries.toTypedArray())
    }
}
