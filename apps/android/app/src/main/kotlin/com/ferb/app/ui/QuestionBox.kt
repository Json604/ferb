package com.ferb.app.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicSecureTextField
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.foundation.text.input.TextObfuscationMode
import androidx.compose.foundation.text.input.clearText
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import com.ferb.app.FerbViewModel
import com.ferb.app.R
import com.ferb.app.model.Question
import com.ferb.design.FerbIcon
import com.ferb.design.FerbIcons
import com.ferb.design.FerbType
import com.ferb.design.Phone
import com.ferb.design.components.CardInk
import com.ferb.design.components.Mark
import com.ferb.design.components.MarkKind
import com.ferb.design.components.PhoneText
import com.ferb.design.components.Pill
import com.ferb.design.components.PillKind
import com.ferb.design.components.SecretCodeBoxes
import com.ferb.design.components.SecretKeypad
import com.ferb.design.components.pressable
import com.ferb.mobile.AnswerInput

/**
 * One of FERB's questions as a box in the chat, as FERB.app draws it (kb PHN-770; ApprovalView.swift, placed by
 * ConversationTranscript.swift:205-208 at the end of the chat and TurnCardView.swift:298-301 in its row): its header,
 * the question with its info icon (T-1346), the task's reason, why, the exact thing, the evidence, the buttons with the
 * Mac's words, the note, and the typed answer's box. It stays until it is answered anywhere or withdrawn (the transcript closes it); back never
 * dismisses it. The buttons act in place: a Yes that needs the fingerprint asks for it when pressed (the system's
 * prompt over the chat), No needs nothing. A hidden input is entered here: a code on the lab's own keypad (the system
 * keyboard never sees it), anything else in a password field; the screen stays out of screenshots while its field
 * shows, and the value is cleared once sent (PHN-110, PHN-502).
 *
 * [title]/[reason] are the transcript's words, shown alone while the live question isn't known (answered elsewhere, or
 * the status not in yet): FERB.app then draws the words only (TurnCardView.swift:302-305).
 */
@Composable
fun QuestionBox(vm: FerbViewModel, approvalId: String, title: String?, reason: String?, modifier: Modifier = Modifier) {
    // read from the chat's locals: only the boxes recompose when a question or a sending changes (kb PHN-714)
    val q = LocalQuestions.current.firstOrNull { it.approvalId == approvalId }
    // MEM-460: the review's question closes when nothing is left to answer: a list read empty takes its card away
    // (never a question card with no list); it is read whenever the card would show
    val isReview = q?.shown?.review == true
    if (isReview) LaunchedEffect(approvalId) { vm.loadReview() }
    val reviewNow by vm.review.collectAsState()
    if (isReview && reviewNow?.parts?.isEmpty() == true) return
    val busy = "answer:$approvalId" in LocalBusy.current
    val ink = CardInk.ferb
    val lines = q?.lines.orEmpty()
    Column(
        modifier.fillMaxWidth().padding(end = 28.dp).background(ink.card, RoundedCornerShape(Phone.cardCorner))
            .padding(horizontal = 16.dp, vertical = 14.dp).testTag("question:$approvalId"),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        if (q == null || lines.isEmpty()) {
            Head(ink, listOfNotNull(reason?.let { QuestionLine("header", it) },
                QuestionLine("question", title ?: stringResource(R.string.question_needs_answer))))
            return@Column
        }
        // kb PHN-855: FERB.app's card, line for line and in its order (ferb-mobile `question::lines`); the phone adds only
        // its own lines (the fingerprint line, "until I'm back", the private line, only on the Mac)
        val head = lines.takeWhile { it.role in HEAD_ROLES }
        Head(ink, head)
        var typed by remember(q.approvalId) { mutableStateOf("") }
        val secret = remember(q.approvalId) { TextFieldState() }
        val digits = remember(q.approvalId) { CharArray(MAX_CODE) }
        val count = remember(q.approvalId) { mutableIntStateOf(0) }
        DisposableEffect(q.approvalId) { onDispose { secret.clearText(); digits.fill('\u0000'); count.intValue = 0 } }
        if (q.hidden && !q.onlyOnMac) {
            DisposableEffect(q.approvalId) {
                vm.hiddenShown(q.approvalId, true)
                onDispose { vm.hiddenShown(q.approvalId, false) }
            }
        }
        for (part in parts(lines.drop(head.size))) {
            when (part) {
                is Part.Line -> when (part.line.role) {
                    "review" -> ReviewIn(vm, ink)
                    "exact" -> ExactBox(part.line.text, ink)
                    "evidence" -> Evidence(part.line.text.split("\n"), ink)
                    "note" -> if (!q.onlyOnMac) PhoneText(part.line.text, 13f, color = ink.secondary)
                    "field" -> when {
                        q.onlyOnMac -> OnlyOnMac(q, ink)
                        q.hidden && q.isCode -> {
                            PhoneText(part.line.text, 13.5f, color = ink.secondary)
                            SecretCodeBoxes(count.intValue, length = maxOf(6, minOf(MAX_CODE, count.intValue + 1)))
                            SecretKeypad(Modifier.background(ink.fill, RoundedCornerShape(14.dp)), bottomInset = 0.dp, onKey = { k ->
                                if (k == "⌫") { if (count.intValue > 0) { count.intValue--; digits[count.intValue] = '\u0000' } }
                                else if (count.intValue < MAX_CODE) { digits[count.intValue] = k[0]; count.intValue++ }
                            })
                        }
                        q.hidden -> SecretField(secret, part.line.text, ink)
                        else -> DarkField(typed, { typed = it }, part.line.text, ink)
                    }
                    else -> PhoneText(part.line.text, 14.5f, color = ink.secondary)
                }
                is Part.Options -> if (q.onlyOnMac) { if (lines.none { it.role == "field" }) OnlyOnMac(q, ink) } else Answers(vm, q, busy, ink)
                is Part.Buttons -> if (!q.onlyOnMac) {
                    if (q.hidden) {
                        PrivateLine(ink)
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            Pill(part.decline ?: stringResource(R.string.private_decline), kind = PillKind.GREY, fill = false, height = 44.dp,
                                onClick = if (busy) null else ({ secret.clearText(); vm.answer(q.approvalId, AnswerInput.Words("")) }))
                            val empty = if (q.isCode) count.intValue == 0 else secret.text.isEmpty()
                            Pill(part.send, Modifier.weight(1f), height = 44.dp, onClick = if (busy || empty) null else ({
                                if (q.isCode) {
                                    // the digits go into the library's SecretInput one by one and this array is zeroed at once (kb PHN-536)
                                    val n = count.intValue
                                    count.intValue = 0
                                    vm.answerHidden(q.approvalId, digits, n)
                                } else {
                                    // read character by character (no String of it here), the field cleared, the copy zeroed by the
                                    // view model once its units are in the library's SecretInput (kb PHN-536)
                                    val t = secret.text
                                    val chars = CharArray(t.length) { t[it] }
                                    secret.clearText()
                                    vm.answerHidden(q.approvalId, chars, chars.size)
                                }
                                Unit
                            }))
                        }
                    } else {
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            part.decline?.let { d ->
                                Pill(d, kind = PillKind.GREY, fill = false, height = 44.dp,
                                    onClick = if (busy) null else ({ vm.answer(q.approvalId, AnswerInput.Words("")); Unit }))
                            }
                            // his words: the answer, or words for the task beside a safety check's buttons (`chat.correct`, GATE-510)
                            Pill(part.send, Modifier.weight(1f), height = 44.dp, onClick = if (busy || typed.isBlank()) null else ({
                                val words = typed.trim()
                                vm.answer(q.approvalId, if (q.shown?.answerBox == "correction") AnswerInput.Correct(words) else AnswerInput.Words(words))
                                typed = ""
                                Unit
                            }))
                        }
                    }
                }
            }
        }
        if (busy) PhoneText("Sending your answer…", 13f, color = ink.secondary)
    }
}

private typealias QuestionLine = com.ferb.mobile.QuestionLine

/**
 * The lines drawn beside the asking mark, as FERB.app's card has them (ApprovalView.swift): the header, the task's title,
 * the tag, the question, the task's reason right under it (T-1346, owner 2026-11-27: "the AI's reason is the best adn
 * easy to undersatnd"), the payment page's line, then why FERB asks.
 */
private val HEAD_ROLES = setOf("header", "context", "from_task", "question", "basis", "why", "picture", "detail")

/** The lines under the head, the buttons standing together: the options as one part, the decline and send as one. */
private sealed interface Part {
    data class Line(val line: QuestionLine) : Part
    data class Options(val labels: List<String>) : Part
    data class Buttons(val decline: String?, val send: String) : Part
}

private fun parts(lines: List<QuestionLine>): List<Part> {
    val out = mutableListOf<Part>()
    var decline: String? = null
    for (l in lines) {
        when (l.role) {
            "option" -> {
                val last = out.lastOrNull()
                if (last is Part.Options) out[out.size - 1] = Part.Options(last.labels + l.text) else out += Part.Options(listOf(l.text))
            }
            "decline" -> decline = l.text
            "send" -> { out += Part.Buttons(decline, l.text); decline = null }
            else -> out += Part.Line(l)
        }
    }
    return out
}

@Composable
private fun OnlyOnMac(q: Question, ink: CardInk) {
    PhoneText(listOfNotNull(q.needs?.problem, stringResource(R.string.question_on_mac)).joinToString("\n\n"), 14.5f, color = ink.secondary)
}

/** The review's list in its question's box: read from the Mac when the box first shows, answered in place (MEM-486). */
@Composable
private fun ReviewIn(vm: FerbViewModel, ink: CardInk) {
    val review by vm.review.collectAsState()
    val unticked by vm.unticked.collectAsState()
    review?.let { r ->
        MemoryReviewList(r, unticked, LocalBusy.current, ink, onToggle = vm::toggleReview, onAll = { vm.answerReviewAll(it) })
    }
}

/**
 * The head's lines beside the asking mark. Code's line on whose value it is (`basis`) sits behind a small info icon by
 * the question; a tap shows it under the question and another hides it (FERB.app shows it on hover).
 */
@Composable
private fun Head(ink: CardInk, lines: List<QuestionLine>) {
    val basis = lines.firstOrNull { it.role == "basis" }?.text
    var basisShown by remember(basis) { mutableStateOf(false) }
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Mark(MarkKind.ASKING)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            for (l in lines) {
                when (l.role) {
                    "header" -> PhoneText(l.text, 13f, FerbType.Medium, ink.secondary)
                    "context" -> PhoneText(l.text, 13f, color = ink.secondary, maxLines = 2)
                    // D33, GATE-225: a task's question, tagged by structure
                    "from_task" -> PhoneText(l.text, 11.5f, FerbType.Medium, ink.secondary,
                        Modifier.background(ink.fill, RoundedCornerShape(50)).padding(horizontal = 7.dp, vertical = 1.dp))
                    "question" -> if (basis == null) {
                        PhoneText(l.text, 16.5f, FerbType.Semibold, ink.primary, Modifier.semantics { contentDescription = l.text })
                    } else {
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            PhoneText(l.text, 16.5f, FerbType.Semibold, ink.primary, Modifier.weight(1f).semantics { contentDescription = l.text })
                            val more = stringResource(R.string.question_more)
                            FerbIcon(FerbIcons.info, 15f, ink.secondary,
                                Modifier.padding(top = 2.dp).pressable({ basisShown = !basisShown }, label = more), description = more)
                        }
                    }
                    "basis" -> if (basisShown) {
                        PhoneText(l.text, 13.5f, color = ink.secondary,
                            modifier = Modifier.fillMaxWidth().background(ink.fill, RoundedCornerShape(10.dp)).padding(horizontal = 10.dp, vertical = 8.dp))
                    }
                    "why" -> PhoneText(l.text, 14.5f, color = ink.primary)
                    // the payment page (GATE-579): the phone shows why it couldn't be captured
                    "picture" -> if (l.text.isNotEmpty()) PhoneText(l.text, 14.5f, color = ink.secondary)
                    else -> PhoneText(l.text, 14.5f, color = ink.secondary)
                }
            }
        }
    }
}

/** GATE-513: the exact thing approved, word for word, in a fixed-width face, in its own box. */
@Composable
private fun ExactBox(text: String, ink: CardInk) {
    androidx.compose.foundation.text.BasicText(
        text,
        Modifier.fillMaxWidth().background(ink.fill, RoundedCornerShape(12.dp)).padding(12.dp).semantics { contentDescription = "Exactly: $text" },
        style = FerbType.style(14.5f, color = ink.primary).copy(fontFamily = androidx.compose.ui.text.font.FontFamily.Monospace),
    )
}

@Composable
private fun Evidence(lines: List<String>, ink: CardInk) {
    var open by remember(lines) { mutableStateOf(false) }
    PhoneText((if (open) "▾ " else "▸ ") + "App-use evidence", 13.5f, FerbType.Medium, ink.secondary, Modifier.pressable({ open = !open }))
    if (open) for (line in lines) PhoneText(line, 13.5f, color = ink.secondary, modifier = Modifier.padding(start = 12.dp))
}

/**
 * The Mac's buttons, as the phone lays them out: the gateway's No and Yes side by side (the fingerprint line over them
 * where the Yes takes it), any further option under them, then "until I'm back" (PHN-610); other choices one under
 * another, the first dark.
 */
@Composable
private fun Answers(vm: FerbViewModel, q: Question, busy: Boolean, ink: CardInk) {
    val choices = q.choices
    val act = { input: AnswerInput -> if (busy) null else ({ vm.answer(q.approvalId, input); Unit }) }
    if (q.yesNo) {
        val (no, yes) = choices[0] to choices[1]
        // the phone's own line, said only where the Mac's status says the Yes needs the fingerprint-only key
        if (q.needsProof && q.needs?.fingerprint == true) {
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                FerbIcon(FerbIcons.fingerprint, 14f, ink.secondary)
                PhoneText(stringResource(R.string.question_yes_fingerprint), 13.5f, color = ink.secondary)
            }
        }
        Row(Modifier.fillMaxWidth().padding(top = 2.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Pill(no.label, kind = PillKind.GREY, fill = false, height = 44.dp, onClick = act(no.input))
            Pill(yes.label, Modifier.weight(1f), PillKind.BLACK, height = 44.dp, onClick = act(yes.input))
        }
        for (c in choices.drop(2)) Pill(c.label, kind = PillKind.GREY, height = 44.dp, onClick = act(c.input))
        if (q.untilBack) {
            Pill(stringResource(R.string.until_back_yes), kind = PillKind.GREY, height = 44.dp, onClick = act(AnswerInput.UntilBack))
            PhoneText(stringResource(R.string.until_back_note), 13.5f, color = ink.secondary)
        }
    } else {
        choices.forEachIndexed { i, c -> Pill(c.label, kind = if (i == 0) PillKind.BLACK else PillKind.GREY, height = 44.dp, onClick = act(c.input)) }
    }
}

/** FERB.app's typed box: his own words, up to four lines. */
@Composable
private fun DarkField(value: String, onChange: (String) -> Unit, hint: String, ink: CardInk) {
    Box(Modifier.fillMaxWidth().heightIn(min = 48.dp).background(ink.fill, RoundedCornerShape(14.dp)).padding(horizontal = 14.dp, vertical = 12.dp)) {
        BasicTextField(value, onChange, Modifier.fillMaxWidth().semantics { contentDescription = hint },
            textStyle = FerbType.style(16f, color = ink.primary), cursorBrush = SolidColor(ink.primary), maxLines = 4)
        if (value.isEmpty()) PhoneText(hint, 16f, color = ink.faint)
    }
}

/**
 * A hidden input in the box (PHN-109, PHN-110, PHN-502): the value goes straight to the Mac on the sealed path and is
 * kept nowhere (plain remember, never saved state; cleared when sent and when the box goes); the screen stays out of
 * screenshots while the field shows ([FerbViewModel.hiddenShown]). A password or other secret takes the system keyboard
 * in its password mode; a code the lab's own keypad (above), so the system keyboard never sees it.
 */
@Composable
private fun SecretField(field: TextFieldState, hint: String, ink: CardInk) {
    Box(Modifier.fillMaxWidth().heightIn(min = 48.dp).background(ink.fill, RoundedCornerShape(14.dp)).padding(horizontal = 14.dp, vertical = 12.dp)) {
        BasicSecureTextField(
            field, Modifier.fillMaxWidth().semantics { contentDescription = "Private answer" },
            textStyle = FerbType.style(17f, color = ink.primary), textObfuscationMode = TextObfuscationMode.Hidden,
            keyboardOptions = KeyboardOptions(KeyboardCapitalization.None, autoCorrectEnabled = false, keyboardType = KeyboardType.Password, imeAction = ImeAction.Done),
            cursorBrush = SolidColor(ink.primary),
        )
        if (field.text.isEmpty()) PhoneText(hint, 16f, color = ink.faint)
    }
}

@Composable
private fun PrivateLine(ink: CardInk) {
    Row(Modifier.semantics(mergeDescendants = true) {}, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        FerbIcon(FerbIcons.lockFill, 13f, ink.secondary)
        PhoneText("Private: it goes straight to your Mac and is not kept on this phone.", 13.5f, color = ink.secondary)
    }
}

private const val MAX_CODE = 10

/** The open questions as the view model merged them (their needs from the Mac's status), for the boxes in the chat. */
val LocalQuestions = androidx.compose.runtime.compositionLocalOf<List<Question>> { emptyList() }

/** What is on its way (`answer:<id>` while a box's answer is sent). */
val LocalBusy = androidx.compose.runtime.compositionLocalOf<Set<String>> { emptySet() }
