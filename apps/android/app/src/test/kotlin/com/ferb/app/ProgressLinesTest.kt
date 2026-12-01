package com.ferb.app

import android.app.Application
import com.ferb.app.Parity.entry
import com.ferb.app.Parity.message
import com.ferb.app.model.ChatModel
import com.ferb.app.model.ChatRow
import com.ferb.app.model.Json
import com.ferb.mobile.TranscriptView
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/**
 * engine/fixtures/progress-lines (kb APP-1159, PHN-856): what a running task's turn shows live after each frame, which
 * FERB.app's, the iPhone's and ferb-mobile's tests read too. Through the real phone library as a phone gets it: the
 * Mac's stored message and plan, then each frame on the watch (`{type: live}`, the answer as a `change`), and the chat
 * rows drawn from it. A live line the Mac shows and the phone drops fails here.
 */
object ProgressLines {
    @Suppress("UNCHECKED_CAST")
    val cases: List<Map<String, Any?>> by lazy {
        val root = Json.parse(ProgressLines::class.java.classLoader!!.getResource("lines.json")!!.readText()) as Map<String, Any?>
        (root["cases"] as List<Any?>).map { it as Map<String, Any?> }
    }

    fun named(name: String): Map<String, Any?> = cases.single { it["name"] == name }

    /** The views after each step of [c], drawn by the real library. */
    @Suppress("UNCHECKED_CAST")
    fun views(c: Map<String, Any?>): List<TranscriptView> {
        val request = c["request_id"] as String
        val task = c["task_id"] as String
        val plan = (c["plan"] as Map<String, Any?>).toMutableMap()
        (plan["checklist"] as? Map<String, Any?>)?.let { plan["checklist"] = it + ("task_id" to task) }
        val m1 = message("m1", request, "do it", task = task)
        val mac = FixtureMac(FixtureConversation("invented", "progress", "C1", listOf(m1, entry("p1", "plan", request, plan, task = task))))
        val out = ArrayList<TranscriptView>()
        FixtureMac.transcript(mac) { m ->
            val sink = assertNotNullOf(mac.sink)
            val conv = m.currentConversation()!!
            for (step in c["steps"] as List<Map<String, Any?>>) {
                val answer = step["answer"] as String?
                if (answer != null) {
                    val a = Parity.answer("a1", request, "m1", answer, task = task)
                    sink.frame(Fixtures.write(mapOf("type" to "change", "entry" to a)))
                } else {
                    sink.frame(Fixtures.write(mapOf("type" to "live", "request_id" to request, "frame" to step["frame"])))
                }
                out.add(m.transcript(conv))
            }
        }
        return out
    }

    private fun <T> assertNotNullOf(v: T?): T { assertNotNull(v); return v!! }
}

@RunWith(RobolectricTestRunner::class)
@Config(application = Application::class, sdk = [35])
class ProgressLinesTest {
    private val cases get() = ProgressLines.cases

    // decision: APP-1159, PHN-856
    @Suppress("UNCHECKED_CAST")
    @Test
    fun every_live_line_the_mac_shows_the_phone_shows_after_each_frame() {
        assertTrue(cases.size >= 3)
        for (c in cases) {
            val name = c["name"]
            val steps = c["steps"] as List<Map<String, Any?>>
            for ((i, v) in ProgressLines.views(c).withIndex()) {
                val rows = ChatModel.rows(v)
                val line = rows.filterIsInstance<ChatRow.Line>().firstOrNull { it.key.endsWith(":line") }
                assertEquals("$name step $i: the turn's live line", steps[i]["line"], line?.text)
                line?.let { assertTrue("$name step $i: drawn as the live line", it.live) }
                val want = steps[i]["checklist"] as List<List<Any?>>? ?: continue
                val task = rows.filterIsInstance<ChatRow.Task>().single { it.key.endsWith(":checklist") }
                assertEquals("$name step $i: the checklist's lines", want.map { listOf(it[0], it[2]) },
                    task.parts.map { listOf(it.title, it.detail) })
                assertEquals("$name step $i: its count", (steps[i]["done"] as Double).toInt(), task.done)
                assertEquals(want.size, task.total)
            }
        }
    }
}
