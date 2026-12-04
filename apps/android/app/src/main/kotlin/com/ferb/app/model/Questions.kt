package com.ferb.app.model

import com.ferb.core.KeyHealth
import com.ferb.core.KeyKind
import com.ferb.core.KeyState
import com.ferb.core.Outcome
import com.ferb.core.linkCode
import com.ferb.mobile.AnswerInput
import com.ferb.mobile.FerbException
import com.ferb.mobile.PhoneStatus
import com.ferb.mobile.QuestionItem
import com.ferb.mobile.QuestionNeeds
import com.ferb.mobile.SecretInput
import com.ferb.mobile.Signer
import com.ferb.mobile.StatusQuestion

/**
 * One of FERB's questions as the phone shows it, read from the question entry's body (the gateway's own fields:
 * GATE-566's title and summary, the exact thing, the options and their button words). Nothing here judges what a
 * question is about: which answers need the fingerprint is the Mac's to say (PHN-470), and the phone follows its
 * refusal (PHN-13: refused as locked, it unlocks and asks once more).
 */
data class Question(
    val approvalId: String,
    val taskId: String?,
    /** GATE-566's summary or title, else null (the app's own words). */
    val title: String?,
    val reason: String,
    val exact: String?,
    val kind: String,
    val capability: String?,
    val options: List<String>,
    val labels: List<String>,
    val hidden: Boolean,
    /** What answering needs, as the Mac's status says (null: no status yet). */
    val needs: QuestionNeeds? = null,
    /** The words were held back (a locked phone, PHN-126): only that a question waits. */
    val held: Boolean = false,
    /** What FERB.app's card shows for it (kb PHN-739, ferb-mobile `question`): header, question, why, exact, buttons. */
    val shown: com.ferb.mobile.QuestionShown? = null,
    /** The task's title FERB.app puts under the card's header (`questionContext`, kb PHN-855): [Questions.withContext]. */
    val context: String? = null,
    /** [lines] as [Questions.withContext] made them, off the main thread with the rest of the chat (kb PHN-682). */
    private val madeLines: List<com.ferb.mobile.QuestionLine>? = null,
    /**
     * What each option's button turns into while its answer goes (the lab's re.phone AskBody: "Hold it" becomes
     * "Holding it"), in the order of [options]; "" or missing: "Sending your answer…". The Mac's `progress_labels`
     * (e3 §10a `StatusQuestion.progressLabels`, PH-G2); empty from an older Mac.
     */
    val progress: List<String> = emptyList(),
) {
    /**
     * The card's lines, as FERB.app draws it at the end of the chat (ferb-mobile `question::lines`, kb PHN-855): the box
     * draws these, in this order, and adds only the phone's own lines. Empty while the words aren't known.
     */
    val lines: List<com.ferb.mobile.QuestionLine> get() = madeLines ?: makeLines()

    /** [lines] made now, from the library (a question that didn't come through [Questions.withContext]). */
    fun makeLines(): List<com.ferb.mobile.QuestionLine> =
        if (held || clarify) emptyList() else com.ferb.mobile.questionLines(shown ?: ownShown(), context)

    /** The card's words from the question's own fields, for a question an app made itself (none from the library). */
    private fun ownShown(): com.ferb.mobile.QuestionShown {
        val q = Json::quote
        val v = buildList {
            add("\"kind\":${q(kind)}")
            add("\"reason\":${q(reason)}")
            add("\"options\":[${options.joinToString(",") { q(it) }}]")
            add("\"labels\":[${labels.joinToString(",") { q(it) }}]")
            capability?.let { add("\"capability\":${q(it)}") }
            title?.takeIf { it != reason }?.let { add("\"summary\":${q(it)}") }
            exact?.let { add("\"exact\":${q(it)}") }
        }
        return com.ferb.mobile.questionShown(v.joinToString(",", "{", "}"))
    }

    /**
     * PHN-417, PHN-470: answered from the notification's buttons with no prompt. Unknown needs are not routine; nor is
     * the planner's question, which is answered by a message in the chat (kb PHN-762).
     */
    val routine: Boolean get() = needs?.let { it.canAnswer && !it.needsUnlock && !it.hidden } == true && !hidden && !clarify

    /**
     * The planner's question that waits on the owner (the Mac's status lists it as kind "clarify", kb PHN-761): FERB's
     * own bubble in the chat, answered by his next message; never a gateway question with buttons or a sheet.
     */
    val clarify: Boolean get() = kind == CLARIFY

    /** Only on the Mac (a hidden input on a phone that can't sign it, …): its words say why. */
    val onlyOnMac: Boolean get() = needs?.canAnswer == false

    /** The Yes needs the phone's signed proof: the fingerprint-only key when [QuestionNeeds.fingerprint]. */
    val needsProof: Boolean get() = needs?.let { it.needsUnlock && it.canAnswer } == true

    /** A hidden input's kind is a code (the keypad) rather than a password or a secret (the system keyboard). */
    val isCode: Boolean get() = kind == "owner_login_code"

    /** One of FERB's own checks (the gateway's OWN_CHECKS by capability): the class whose Yes may need the fingerprint. */
    val ownCheck: Boolean get() = capability in OWN_CHECKS

    /** The answers as buttons, in the order the Mac draws them; empty: the owner types the answer. */
    val choices: List<Choice>
        get() {
            if (hidden || options.isEmpty()) return emptyList()
            if (options.size >= 2 && options[0] == "Yes" && options[1] == "No") {
                // the gateway's yes/no: No is a plain No (it needs nothing, PHN-470); Yes is option 1, as FERB.app sends it.
                // Any option the Mac adds after them (PHN-607) is its own number, as FERB.app's numbering has it.
                return listOf(Choice(label(1), AnswerInput.Approve(false, null), yes = false, progress(1)),
                    Choice(label(0), AnswerInput.Approve(true, 1L), yes = true, progress(0))) +
                    (2 until options.size).map { Choice(label(it), AnswerInput.Approve(true, (it + 1).toLong()), yes = false, progress(it)) }
            }
            return options.indices.map { Choice(label(it), AnswerInput.Approve(true, (it + 1).toLong()), yes = it == 0, progress(it)) }
        }

    /** The button's words: FERB.app's (the card's `buttons`), else the option's label, else the option. */
    private fun label(i: Int): String = shown?.buttons?.getOrNull(i)?.takeIf { it.isNotEmpty() }
        ?: labels.getOrNull(i)?.trim()?.takeIf { it.isNotEmpty() } ?: options[i]

    /** What option [i]'s button says while its answer goes, when the Mac gave it. */
    private fun progress(i: Int): String? = progress.getOrNull(i)?.trim()?.takeIf { it.isNotEmpty() }

    /** [progress]: the button's own words while its answer goes (null: "Sending your answer…"). */
    data class Choice(val label: String, val input: AnswerInput, val yes: Boolean, val progress: String? = null)

    /**
     * The Mac offers "until I'm back at my Mac" on this question (PHN-610, PHN-611: the screen-use question, its
     * `QuestionNeeds.until_back`): a further Yes, answered with [AnswerInput.UntilBack], under the two buttons.
     */
    val untilBack: Boolean get() = needs?.untilBack == true && yesNo

    /** The gateway's Yes and No come first: the lab's two-button sheet, with any further option under them. */
    val yesNo: Boolean get() = !hidden && options.size >= 2 && options[0] == "Yes" && options[1] == "No"

    companion object {
        /** ferb-link role.rs OWN_CHECKS (the gateway's): FERB's own consequential checks. */
        val OWN_CHECKS = setOf("ferb.confirm", "ferb.retry", "conversation.approve", "memory.forget", "downloads.delete", "browsing.choose")

        /** The kind the Mac's status gives the planner's question (ferb-daemon phone/asking.rs). */
        const val CLARIFY = "clarify"

        /** ferb-link role.rs SECRET_KINDS: answered only through the sealed path (PHN-109, PHN-110). */
        val SECRET_KINDS = setOf("owner_login_code", "owner_admin_password", "owner_secret")
    }
}

/** A question answered, as the chat keeps it under the composer: its id, what he answered, what it asked. */
data class AnsweredLast(val approvalId: String, val label: String, val question: String?)

object Questions {
    fun parse(q: QuestionItem): Question {
        val body = runCatching { Json.parse(q.bodyJson) }.getOrNull() as? Map<String, Any?> ?: emptyMap()
        val kind = body.str("kind") ?: "owner_question"
        // kb PHN-739: the Mac's words, from the library (a record an app made itself has none: read from its body)
        val shown = q.words ?: runCatching { com.ferb.mobile.questionShown(q.bodyJson) }.getOrNull()
        return Question(
            approvalId = q.approvalId.orEmpty(),
            taskId = q.taskId,
            title = shown?.question ?: body.str("summary") ?: body.str("title"),
            reason = body.str("reason").orEmpty(),
            exact = body.str("exact"),
            kind = kind,
            capability = body.str("capability"),
            options = body.strings("options"),
            labels = body.strings("labels"),
            hidden = kind in Question.SECRET_KINDS || body.bool("secret"),
            shown = shown,
            progress = body.strings("progress_labels"),
        )
    }

    /**
     * Each question with the task's title FERB.app shows under its header (kb PHN-855): the running task's heading from
     * the Mac's status, else its turn's title in [items], else "Task" and the id's start (`questionContext`).
     */
    fun withContext(questions: List<Question>, status: PhoneStatus?, items: List<com.ferb.mobile.Item>): List<Question> =
        questions.map { q ->
            // only the first turn of its task crosses to the library: the title FERB.app takes from it (not the whole chat)
            val turn = items.firstOrNull { it is com.ferb.mobile.Item.Turn && it.turn.taskId == q.taskId && q.taskId != null }
            val withTitle = q.copy(context = com.ferb.mobile.questionContext(q.taskId, status?.running.orEmpty(), listOfNotNull(turn)))
            withTitle.copy(madeLines = withTitle.makeLines())
        }

    /**
     * The question he answered last (contract e3 §4, `QuestionItem.answered`), while its turn is still the chat's last:
     * the composer keeps "You answered" under it across a reload, as it does in the session (AC-G18). A hidden input,
     * a review answered item by item, one expired or withdrawn has no `answered`, so none.
     */
    fun lastAnswered(view: com.ferb.mobile.TranscriptView?): AnsweredLast? {
        val items = view?.items ?: return null
        val last = (items.lastOrNull { it is com.ferb.mobile.Item.Turn } as? com.ferb.mobile.Item.Turn)?.turn?.entry ?: return null
        val q = view.questions.lastOrNull { !it.open && it.approvalId != null && !it.answered.isNullOrBlank() && it.row?.turn == last } ?: return null
        val p = parse(q)
        return AnsweredLast(q.approvalId!!, q.answered!!, p.title ?: p.reason.takeIf { it.isNotBlank() })
    }

    /** The open questions of a transcript, oldest first. */
    fun open(items: List<QuestionItem>): List<Question> =
        items.filter { it.open && it.approvalId != null }.map(::parse)

    /** A question as the Mac's status gives it (the app is locked, or the chat hasn't brought it yet). */
    fun fromStatus(s: StatusQuestion): Question = Question(
        approvalId = s.approvalId, taskId = s.taskId, title = s.words?.question?.takeIf { !s.held }, reason = if (s.held) "" else s.reason,
        exact = s.words?.exact?.takeIf { !s.held },
        kind = when {
            s.kind == Question.CLARIFY -> Question.CLARIFY
            s.needs.hidden -> "owner_secret"
            else -> "owner_question"
        },
        capability = s.capability,
        options = if (s.held) emptyList() else s.options, labels = if (s.held) emptyList() else s.words?.buttons.orEmpty(),
        hidden = s.needs.hidden, needs = s.needs, held = s.held, shown = s.words?.takeIf { !s.held },
        progress = if (s.held) emptyList() else s.progressLabels,
    )

    /**
     * The transcript's open questions, each with its needs from [status], then the status's questions the transcript
     * doesn't hold yet (each question once): the questions the app's sheets and the Tasks tab answer. The planner's
     * question is not one of them (it is FERB's bubble in the chat, as on the Mac): see [waiting].
     */
    fun merged(transcript: List<Question>, status: PhoneStatus?): List<Question> = waiting(transcript, status).filterNot { it.clarify }

    /**
     * Every question that waits on the owner, the planner's too (kb PHN-760, PHN-761): what the notifications follow.
     * With a status the Mac's list decides which wait (the transcript gives their full words); before the first status
     * the transcript's open questions do.
     */
    fun waiting(transcript: List<Question>, status: PhoneStatus?): List<Question> {
        val byId = status?.questions.orEmpty().associateBy { it.approvalId }
        // the card's words come from the Mac's status when it gives them (the approval as FERB.app reads it): the stored
        // entry keeps only the question's own fields, without the task's reason, why FERB asks or the field's words
        // (ferb-core QuestionBody; kb PHN-855, the owner's password card of 2026-12-01)
        val known = transcript.map { q ->
            byId[q.approvalId]?.let { s ->
                val words = s.words?.takeIf { !s.held }
                // the Mac's words for each pressed answer ("Holding it", e3 §10a) when it gives them
                val progress = s.progressLabels.takeIf { !s.held && it.isNotEmpty() } ?: q.progress
                if (words == null) q.copy(needs = s.needs, progress = progress)
                else q.copy(needs = s.needs, shown = words, title = words.question, exact = words.exact, progress = progress)
            } ?: q
        }
        val ids = known.map { it.approvalId }.toSet()
        return known + status?.questions.orEmpty().filter { it.approvalId !in ids }.map(::fromStatus)
    }
}

/** How an answer went. */
sealed interface Answered {
    data object Sent : Answered
    /** The owner cancelled the prompt: nothing was sent. */
    data object NotSent : Answered
    /** The Mac or the link said no: [error]'s words and code. */
    data class Failed(val error: FerbException) : Answered
    /** The Mac wants the fingerprint key, which Android destroyed when the fingerprints changed: pair again. */
    data object NeedsPairingAgain : Answered
}

/**
 * Sends one answer the way PHN-13 and PHN-470 have it: first as it is (a routine Yes, an ordinary answer and a plain
 * No need no proof from a session that proved the phone); if the Mac says this answer needs the phone's own proof
 * (`unlock_required`), it is signed once, by the fingerprint key where the phone has one (PHN-137), else the lock
 * key; if the Mac's unlock window had closed (`locked`), the phone unlocks toward the Mac and asks once more. A hidden
 * value always goes signed (the sealed path, either key; [answerHidden]). Never queued (PHN-448).
 */
class AnswerFlow(
    private val api: PhoneApi,
    private val keys: () -> KeyHealth?,
    private val signer: (KeyKind) -> Signer,
) {
    suspend fun answer(approvalId: String, input: AnswerInput, upfront: KeyKind? = null): Answered {
        var unlockedOnce = false
        var signedOnce = false
        // the Mac's status said this answer needs the phone's proof: asked for at once, not after a refusal
        var proof: Signer? = null
        if (upfront != null) {
            if (upfront == KeyKind.STRONG && keys()?.strong != KeyState.OK) return Answered.NeedsPairingAgain
            proof = signer(upfront)
            signedOnce = true
        }
        while (true) {
            val r = api.answer(approvalId, input, proof)
            val err = (r as? Outcome.Failed)?.error ?: return Answered.Sent
            if (err !is FerbException.NeedsUnlock) return done(r)
            when (err.linkCode) {
                "unlock_required", "unlock_invalid", "fresh_unlock_required" -> {
                    if (signedOnce) return Answered.Failed(err)
                    signedOnce = true
                    val k = keys()
                    proof = when {
                        k?.strong == KeyState.OK -> signer(KeyKind.STRONG)
                        k?.strong == KeyState.GONE -> return Answered.NeedsPairingAgain
                        k?.lock == KeyState.OK -> signer(KeyKind.LOCK)
                        else -> return Answered.NeedsPairingAgain
                    }
                }
                else -> {
                    if (unlockedOnce) return Answered.Failed(err)
                    unlockedOnce = true
                    when (val u = api.unlock(signer(KeyKind.LOCK))) {
                        is Outcome.Ok -> Unit
                        is Outcome.Failed -> return if (u.error is FerbException.NotSigned) Answered.NotSent else Answered.Failed(u.error)
                    }
                }
            }
        }
    }

    /**
     * A hidden value always goes signed, on the sealed path (PHN-110), from the library's [SecretInput] (never a
     * String): the library empties it whatever happens; the caller destroys it.
     */
    suspend fun answerHidden(approvalId: String, secret: SecretInput): Answered =
        done(api.answerHidden(approvalId, secret, signer(KeyKind.LOCK)))

    private fun done(r: Outcome<String>): Answered = when (r) {
        is Outcome.Ok -> Answered.Sent
        is Outcome.Failed -> if (r.error is FerbException.NotSigned) Answered.NotSent else Answered.Failed(r.error)
    }
}
