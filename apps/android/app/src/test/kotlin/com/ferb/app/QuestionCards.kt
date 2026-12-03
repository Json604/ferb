package com.ferb.app

import com.ferb.app.model.Json
import com.ferb.app.model.Question
import com.ferb.app.model.Questions
import com.ferb.mobile.PhoneStatus
import com.ferb.mobile.QuestionItem
import com.ferb.mobile.QuestionNeeds
import com.ferb.mobile.StatusQuestion
import com.ferb.mobile.StatusTask
import com.ferb.mobile.questionShown

/**
 * engine/fixtures/question-cards (kb PHN-855): every kind of question FERB.app draws, with the lines its card shows at
 * the end of the chat. A question reaches the phone as it does live: its entry as the store keeps it (only `stored`)
 * and the Mac's status (the approval, the running tasks); FERB.app's, the iPhone's and ferb-mobile's tests read the
 * same file.
 */
object QuestionCards {
    @Suppress("UNCHECKED_CAST")
    val root: Map<String, Any?> by lazy {
        Json.parse(QuestionCards::class.java.classLoader!!.getResource("cards.json")!!.readText()) as Map<String, Any?>
    }

    @Suppress("UNCHECKED_CAST")
    val cases: List<Map<String, Any?>> get() = (root["cases"] as List<Any?>).map { it as Map<String, Any?> }

    @Suppress("UNCHECKED_CAST")
    fun expected(c: Map<String, Any?>): List<Pair<String, String>> =
        (c["lines"] as List<Any?>).map { (it as List<Any?>).let { p -> p[0] as String to p[1] as String } }

    /** The question as the phone's chat holds it: the transcript's entry merged with the Mac's status, with its title. */
    @Suppress("UNCHECKED_CAST")
    fun question(c: Map<String, Any?>): Question {
        val approval = c["approval"] as Map<String, Any?>
        val id = approval["approval_id"] as String
        val kind = approval["kind"] as String
        val secret = kind in Question.SECRET_KINDS
        // the entry as the store keeps it (ferb-core QuestionBody): the approval's stored fields, whether it is hidden
        val stored = (root["stored"] as List<Any?>).map { it as String }
        val body = stored.filter { it in approval }.associateWith { approval[it] } + mapOf("secret" to secret, "answer" to null)
        val item = QuestionItem("e-$id", id, "r-1", approval["task_id"] as String?, "open", true, Fixtures.write(body), "end_of_chat", null)
        val approvalJson = Fixtures.write(approval)
        val own = approval["capability"] in Question.OWN_CHECKS
        val asked = StatusQuestion(id, kind, approval["capability"] as String?, approval["task_id"] as String?, approval["reason"] as String,
            (approval["options"] as List<Any?>).map { it as String }, false,
            QuestionNeeds(true, secret || own, secret, false, if (secret || own) "ch-1" else null, null, false), words = questionShown(approvalJson))
        val running = (c["running"] as List<Any?>).map { it as Map<String, Any?> }
            .map { StatusTask(it["task_id"] as String, it["name"] as String, it["goal"] as String, null, false) }
        val status = PhoneStatus(false, true, false, listOf(asked), running, emptyList(), null)
        return Questions.withContext(Questions.merged(Questions.open(listOf(item)), status), status, emptyList()).single()
    }

    /**
     * A fixture's kind of card with other words (the lab's sample words for the parity pictures): its approval with
     * [approval]'s fields put over it (a null removes one) and its running task named [task]. The lines then come from
     * the real path as they do live.
     */
    @Suppress("UNCHECKED_CAST")
    fun like(name: String, approval: Map<String, Any?>, task: String): Question {
        val c = cases.first { it["name"] == name }
        val a = (c["approval"] as Map<String, Any?>).toMutableMap()
        for ((k, v) in approval) if (v == null) a.remove(k) else a[k] = v
        val id = a["task_id"] as String
        return question(c + mapOf("approval" to a, "running" to listOf(mapOf("task_id" to id, "name" to task, "goal" to "$task."))))
    }
}
