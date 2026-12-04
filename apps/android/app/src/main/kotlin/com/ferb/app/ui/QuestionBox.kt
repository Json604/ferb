package com.ferb.app.ui

import android.view.HapticFeedbackConstants
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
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
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.graphics.Color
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
import com.ferb.design.KitMotion
import com.ferb.design.LocalFerb
import com.ferb.design.PhoneInk
import com.ferb.design.PhoneRadius
import com.ferb.design.PhoneTone
import com.ferb.design.Tint
import com.ferb.design.components.ActionPhase
import com.ferb.design.components.AskHeader
import com.ferb.design.components.CardInk
import com.ferb.design.components.ExactBox
import com.ferb.design.components.LocalOnFerb
import com.ferb.design.components.PhoneText
import com.ferb.design.components.Pill
import com.ferb.design.components.PillKind
import com.ferb.design.components.Spinner
import com.ferb.design.components.pressable
import com.ferb.mobile.AnswerInput

/**
 * One of FERB's questions as the redesign draws it (kb APP-1161; ~/Desktop/ferb-ui-redesign phonechat.question.*): FERB's
 * dark card under a deep amber tint, white words and its label in amber, docked on the composer as one surface with the
 * field ([docked]: its foot square), or standing alone (Home's Needs you shelf). Its lines are FERB.app's card's, in its
 * order (kb PHN-855, ferb-mobile `question::lines`): the header with the task's title, the question with its info icon
 * (T-1346), the task's reason, why, the exact thing in its box, the evidence; the phone adds only its own lines (what a
 * Yes covers and that it asks for the fingerprint, just above the buttons; "until I'm back"; the private line; only on
 * the Mac). The order is the lab's re.phone AskBody, the same on both phones: the header and the task's title on one
 * row, the question, why, the exact thing, then Yes first in white filling the row and No after it on a quiet wash, the
 * fingerprint line and what a Yes covers under them; pressing Yes turns it into "Sending your answer…" with the
 * spinner, and the others dim. It stays until it is answered anywhere or withdrawn; back never
 * dismisses it (PHN-770). A Yes that needs the fingerprint asks for it when pressed (the system's prompt), No needs
 * nothing. A hidden input is entered here: a code on the card's own keypad (the system keyboard never sees it), anything
 * else in a password field; the screen stays out of screenshots while its field shows, and the value is cleared once
 * sent (PHN-110, PHN-502). Docked, the composer's field under the card takes the typed answer or the correction.
 *
 * [title]/[reason] are the transcript's words, shown alone while the live question isn't known (answered elsewhere, or
 * the status not in yet). [count]: "1 of 2" when several wait.
 */
@Composable
fun QuestionBox(vm: FerbViewModel, approvalId: String, title: String?, reason: String?, modifier: Modifier = Modifier, docked: Boolean = false,
                count: String? = null, onOpen: (() -> Unit)? = null) {
    // Home's Needs you ([onOpen], the lab's re.phone.home): the card answers with its buttons only; its typed field and
    // Send are in the chat, which a tap on the card opens with the question docked on the composer
    val home = onOpen != null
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
    val ferb = LocalFerb.current
    val shape = if (docked) RoundedCornerShape(topStart = PhoneRadius.card, topEnd = PhoneRadius.card) else RoundedCornerShape(PhoneRadius.card)
    androidx.compose.runtime.CompositionLocalProvider(LocalOnFerb provides true) {
    Column(
        modifier.fillMaxWidth().background(ferb, shape).background(Tint.ASKS.wash, shape)
            .then(if (onOpen != null) Modifier.pressable(onOpen) else Modifier)
            // insets: the phone chat's card (16) docked or in the chat; Home's Needs you is re.phone's AskBody (18)
            .padding(if (home) 18.dp else 16.dp).animateContentSize().testTag("question:$approvalId"),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        if (q == null || lines.isEmpty()) {
            // its words not in yet (held back while the Mac's side is locked, PHN-126, or the status not read): the box says
            // what it waits for, the spinner after the words (the lab's phonechat.question.more "Before it is known")
            AskHeader(reason ?: stringResource(R.string.question_needs_answer), null, count)
            PhoneText(title ?: stringResource(R.string.question_default_title), PhoneInk.HEADING, Color.White)
            Row(horizontalArrangement = Arrangement.spacedBy(7.dp), verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier.semantics(mergeDescendants = true) {}) {
                PhoneText(stringResource(R.string.question_getting_details), PhoneInk.NOTE, Tint.ASKS.inkDim)
                Spinner(11.dp, Tint.ASKS.inkDim)
            }
            return@Column
        }
        // kb PHN-855: FERB.app's card, line for line and in its order (ferb-mobile `question::lines`); the phone adds only
        // its own lines (the fingerprint line, "until I'm back", the private line, only on the Mac)
        val head = lines.takeWhile { it.role in HEAD_ROLES }
        Head(head, count)
        var typed by remember(q.approvalId) { mutableStateOf("") }
        val secret = remember(q.approvalId) { TextFieldState() }
        val digits = remember(q.approvalId) { CharArray(MAX_CODE) }
        val code = remember(q.approvalId) { mutableIntStateOf(0) }
        DisposableEffect(q.approvalId) { onDispose { secret.clearText(); digits.fill('\u0000'); code.intValue = 0 } }
        if (q.hidden && !q.onlyOnMac && !home) {
            DisposableEffect(q.approvalId) {
                vm.hiddenShown(q.approvalId, true)
                onDispose { vm.hiddenShown(q.approvalId, false) }
            }
        }
        val view = LocalView.current
        val rest = parts(lines.drop(head.size))
        // what a Yes covers sits just above the buttons, with the fingerprint line (the lab's terminal card)
        val note = rest.firstNotNullOfOrNull { (it as? Part.Line)?.line?.takeIf { l -> l.role == "note" }?.text }
        val hasOptions = rest.any { it is Part.Options }
        for (part in rest) {
            when (part) {
                is Part.Line -> when (part.line.role) {
                    "review" -> ReviewIn(vm, ink)
                    "exact" -> ExactBox(part.line.text)
                    "evidence" -> Evidence(part.line.text.split("\n"))
                    "note" -> if (!q.onlyOnMac && !hasOptions) QLine(part.line.text)
                    "field" -> when {
                        q.onlyOnMac -> OnlyOnMac()
                        // on Home a private answer is typed in the chat too
                        home -> Unit
                        q.hidden && q.isCode -> {
                            PhoneText(part.line.text, PhoneInk.NOTE, Tint.ASKS.inkDim)
                            CodeBoxes(code.intValue, maxOf(6, minOf(MAX_CODE, code.intValue + 1)))
                            Keypad { k ->
                                if (k == "⌫") { if (code.intValue > 0) { code.intValue--; digits[code.intValue] = '\u0000' } }
                                else if (code.intValue < MAX_CODE) { digits[code.intValue] = k[0]; code.intValue++ }
                            }
                        }
                        q.hidden -> SecretField(secret, part.line.text)
                        // docked, the composer's field under the card takes the words; on Home, the chat's does
                        docked || home -> Unit
                        else -> TypedField(typed, { typed = it }, part.line.text)
                    }
                    else -> PhoneText(part.line.text, PhoneInk.NOTE, Tint.ASKS.inkDim)
                }
                is Part.Options -> if (q.onlyOnMac) {
                    if (lines.none { it.role == "field" }) OnlyOnMac()
                } else {
                    Answers(vm, q, busy)
                    // what a Yes covers sits under the buttons (the lab's AskBody)
                    note?.let { QLine(it) }
                }
                is Part.Buttons -> if (!q.onlyOnMac && !(home && q.hidden)) {
                    if (q.hidden) {
                        PrivateLine()
                        val empty = if (q.isCode) code.intValue == 0 else secret.text.isEmpty()
                        Pair(part.decline ?: stringResource(R.string.private_decline), part.send).let { (decline, send) ->
                            // the send first, as every question's first answer is (the lab's AskBody); the decline after it
                            Row(Modifier.fillMaxWidth().padding(top = 2.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                Pill(send, Modifier.weight(1f), PillKind.WHITE, height = 44.dp,
                                    phase = if (busy) ActionPhase.Working(stringResource(R.string.question_sending)) else ActionPhase.Idle,
                                    onClick = if (empty) null else ({
                                        view.performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY)
                                        if (q.isCode) {
                                            // the digits go into the library's SecretInput one by one and this array is zeroed at once (kb PHN-536)
                                            val n = code.intValue
                                            code.intValue = 0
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
                                Pill(decline, Modifier.alpha(if (busy) DIMMED else 1f), PillKind.ON_COLOUR, fill = false, height = 44.dp,
                                    onClick = if (busy) null else ({ secret.clearText(); vm.answer(q.approvalId, AnswerInput.Words("")) }))
                            }
                        }
                    } else if (!docked && !home) {
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            // his words: the answer, or words for the task beside a safety check's buttons (`chat.correct`, GATE-510)
                            Pill(part.send, Modifier.weight(1f), PillKind.WHITE, height = 44.dp, onClick = if (busy || typed.isBlank()) null else ({
                                val words = typed.trim()
                                vm.answer(q.approvalId, if (q.shown?.answerBox == "correction") AnswerInput.Correct(words) else AnswerInput.Words(words))
                                typed = ""
                                Unit
                            }))
                            part.decline?.let { d ->
                                Pill(d, Modifier.alpha(if (busy) DIMMED else 1f), PillKind.ON_COLOUR, fill = false, height = 44.dp,
                                    onClick = if (busy) null else ({ vm.answer(q.approvalId, AnswerInput.Words("")); Unit }))
                            }
                        }
                    } else {
                        // docked: a typed question with nothing to choose keeps its Skip; the field below sends the words
                        part.decline?.let { d ->
                            Pill(d, kind = PillKind.ON_COLOUR, fill = false, height = 44.dp,
                                onClick = if (busy) null else ({ vm.answer(q.approvalId, AnswerInput.Words("")); Unit }))
                        }
                    }
                }
            }
        }
    }
    }
}

/** The composer's field under a docked question: its hint, and what sending the typed words does (kb GATE-510). */
data class DockField(val hint: String?, val sends: Sends) {
    enum class Sends { CORRECTION, ANSWER, MESSAGE }
}

/** The field a docked [q] gives the composer: its own field line's hint and kind, else a plain message to FERB. */
fun dockField(q: Question): DockField {
    if (q.hidden || q.onlyOnMac) return DockField(null, DockField.Sends.MESSAGE)
    val hint = q.lines.firstOrNull { it.role == "field" }?.text ?: return DockField(null, DockField.Sends.MESSAGE)
    return DockField(hint, if (q.shown?.answerBox == "correction") DockField.Sends.CORRECTION else DockField.Sends.ANSWER)
}

private typealias QuestionLine = com.ferb.mobile.QuestionLine

/**
 * The lines at the card's top, as FERB.app's card has them (ApprovalView.swift): the header (with the task's title and
 * the count), the tag, the question, the task's reason right under it (T-1346), the payment page's line, then why FERB
 * asks.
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

/**
 * Only on the Mac (the lab's onMacQuestion): the laptop and "This one can be answered only in FERB on your Mac." in
 * white on the card's quiet chip. The link's own words for why (`needs.problem`, code's) are not shown (ORCH-789).
 */
@Composable
private fun OnlyOnMac() {
    Row(Modifier.fillMaxWidth().background(Color.White.copy(alpha = 0.08f), RoundedCornerShape(PhoneRadius.chip))
        .padding(horizontal = 12.dp, vertical = 11.dp).semantics(mergeDescendants = true) {},
        horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.Top) {
        FerbIcon(FerbIcons.laptop, 15f, Color.White, Modifier.padding(top = 1.dp))
        PhoneText(stringResource(R.string.question_on_mac), PhoneInk.LABEL, Color.White)
    }
}

/** The review's list in its question's box: read from the Mac when the box first shows, answered in place (MEM-486). */
@Composable
private fun ReviewIn(vm: FerbViewModel, ink: CardInk) {
    val review by vm.review.collectAsState()
    val unticked by vm.unticked.collectAsState()
    review?.let { r ->
        MemoryReviewList(r, unticked, LocalBusy.current, ink, inQuestion = true, onToggle = vm::toggleReview, onAll = { vm.answerReviewAll(it) })
    }
}

/**
 * The head (the lab's phone QuestionBox): the header in amber with the task's title beside it, the tag, the question
 * as the card's headline with its info icon, code's line on whose value it is under it when the icon is tapped, and
 * the task's reason and why in white.
 */
@Composable
private fun Head(lines: List<QuestionLine>, count: String?) {
    val basis = lines.firstOrNull { it.role == "basis" }?.text
    var basisShown by remember(basis) { mutableStateOf(false) }
    val header = lines.firstOrNull { it.role == "header" }?.text
    val context = lines.firstOrNull { it.role == "context" }?.text
    // D33, GATE-225: a task's question, tagged by structure; the lab draws the tag beside the header
    val tag = lines.firstOrNull { it.role == "from_task" }?.text
    if (header != null || context != null || tag != null || count != null) AskHeader(header.orEmpty(), context, count, tag = tag)
    for (l in lines) {
        when (l.role) {
            "header", "context", "from_task" -> Unit
            "question" -> Row(verticalAlignment = Alignment.Top) {
                PhoneText(l.text, PhoneInk.HEADING, Color.White, Modifier.weight(1f).semantics { contentDescription = l.text })
                if (basis != null) {
                    val more = stringResource(R.string.question_more)
                    Box(Modifier.size(44.dp, 30.dp).pressable({ basisShown = !basisShown }, label = more), contentAlignment = Alignment.Center) {
                        FerbIcon(FerbIcons.info, 19f, Color.White, description = more)
                    }
                }
            }
            "basis" -> if (basisShown) {
                PhoneText(l.text, PhoneInk.NOTE, Color.White,
                    modifier = Modifier.fillMaxWidth().background(Color.White.copy(alpha = 0.08f), RoundedCornerShape(PhoneRadius.chip))
                        .padding(horizontal = 12.dp, vertical = 10.dp))
            }
            "why" -> PhoneText(l.text, PhoneInk.NOTE, Tint.ASKS.inkDim)
            // the payment page (GATE-579): the phone shows why it couldn't be captured
            "picture" -> if (l.text.isNotEmpty()) PhoneText(l.text, PhoneInk.NOTE, Tint.ASKS.inkDim)
            else -> PhoneText(l.text, PhoneInk.NOTE, Color.White)
        }
    }
}

/**
 * "App-use evidence": what FERB tried before it asks, folded until opened (the lab's evidenceQuestion): the chevron turns
 * a quarter as it opens, the label in white, the lines arrive in the card's dim ink with the card making room.
 */
@Composable
private fun Evidence(lines: List<String>) {
    var open by remember(lines) { mutableStateOf(false) }
    val turn by animateFloatAsState(if (open) 90f else 0f, KitMotion.move.spec(), label = "evidence")
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(Modifier.pressable({ open = !open }).heightIn(min = 32.dp), horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
            FerbIcon(FerbIcons.chevronRight, 11f, Color.White, Modifier.rotate(turn))
            PhoneText("App-use evidence", PhoneInk.LABEL, Color.White)
        }
        AnimatedVisibility(open, enter = fadeIn(KitMotion.move.spec()) + expandVertically(KitMotion.move.spec()),
            exit = fadeOut(KitMotion.move.spec()) + shrinkVertically(KitMotion.move.spec())) {
            Column(Modifier.padding(start = 17.dp), verticalArrangement = Arrangement.spacedBy(5.dp)) {
                for (line in lines) QLine(line)
            }
        }
    }
}

/** The Mac's status says this Yes needs the phone's fingerprint-only key (the `needs` fact). */
private fun fingerprintYes(q: Question): Boolean = q.yesNo && q.needsProof && q.needs?.fingerprint == true

/** A small line on the card (the lab's QLine): what a Yes covers, that it asks for the fingerprint. */
@Composable
private fun QLine(words: String, icon: androidx.compose.ui.graphics.vector.ImageVector? = null) {
    Row(Modifier.semantics(mergeDescendants = true) {}, horizontalArrangement = Arrangement.spacedBy(7.dp), verticalAlignment = Alignment.Top) {
        if (icon != null) FerbIcon(icon, 14f, Tint.ASKS.inkDim, Modifier.padding(top = 1.dp))
        PhoneText(words, PhoneInk.NOTE, Tint.ASKS.inkDim)
    }
}

/**
 * The answers, as the lab's re.phone AskBody lays them out (the same on both phones): the first answer first, the
 * card's white pill filling the row, with the fingerprint glyph when it asks for it; No after it on the card's quiet
 * wash, hugging its words; under them the phone's line that Yes asks for the fingerprint. Further options and "until I'm
 * back" are the card's quiet pills, full width, "until I'm back" with its note. A task's own choices are all the same
 * quiet pill side by side, so none looks chosen before he chooses (the lab's phonechat.question.choose). While the answer
 * is on its way the pressed one says so in its own words (the Mac's progress words, "Holding it", else "Sending your
 * answer…") with the spinner after them, and the rest dim (0.45).
 */
@Composable
private fun Answers(vm: FerbViewModel, q: Question, busy: Boolean) {
    val choices = q.choices
    val told = LocalAnswered.current
    val view = LocalView.current
    // which one he pressed: it carries the answer on its way (a press from a notification: the Yes, else the first)
    var pressed by remember(q.approvalId) { mutableStateOf<AnswerInput?>(null) }
    val act = { input: AnswerInput, label: String ->
        if (busy) null else ({
            view.performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY)
            pressed = input
            told?.invoke(q.approvalId, label, q.shown?.question ?: q.title)
            vm.answer(q.approvalId, input)
            Unit
        })
    }
    val sending = stringResource(R.string.question_sending)
    val carrier: AnswerInput? = if (!busy) null else pressed ?: (choices.firstOrNull { it.yes } ?: choices.firstOrNull())?.input
    fun phaseOf(c: Question.Choice) = if (c.input == carrier) ActionPhase.Working(c.progress ?: sending) else ActionPhase.Idle
    fun quiet(input: AnswerInput) = Modifier.alpha(if (busy && input != carrier) DIMMED else 1f)
    if (q.yesNo) {
        val (no, yes) = choices[0] to choices[1]
        // the phone's own line just above the answers with its mark, in the card's dim ink (phonechat.question.yesno
        // "Yes asks for Face ID", Android's words), said only where the Mac's status says the Yes needs the
        // fingerprint-only key; the Yes keeps its mark (the lab's AskBody). The iPhone draws it the same.
        val proof = fingerprintYes(q)
        if (proof) QLine(stringResource(R.string.question_yes_fingerprint), FerbIcons.fingerprint)
        Row(Modifier.fillMaxWidth().padding(top = 2.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Pill(yes.label, Modifier.weight(1f).then(quiet(yes.input)), PillKind.WHITE, icon = if (proof) FerbIcons.fingerprint else null, height = 44.dp,
                phase = phaseOf(yes), onClick = act(yes.input, yes.label))
            Pill(no.label, quiet(no.input), PillKind.ON_COLOUR, fill = false, height = 44.dp, phase = phaseOf(no), onClick = act(no.input, no.label))
        }
        for (c in choices.drop(2)) Pill(c.label, quiet(c.input), PillKind.ON_COLOUR, height = 44.dp, phase = phaseOf(c), onClick = act(c.input, c.label))
        if (q.untilBack) {
            val back = stringResource(R.string.until_back_yes)
            Pill(back, quiet(AnswerInput.UntilBack), PillKind.ON_COLOUR, height = 44.dp,
                phase = if (carrier == AnswerInput.UntilBack) ActionPhase.Working(sending) else ActionPhase.Idle,
                onClick = act(AnswerInput.UntilBack, back))
            QLine(stringResource(R.string.until_back_note))
        }
    } else if (choices.size <= ROW_CHOICES) {
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            for (c in choices) Pill(c.label, Modifier.weight(1f).then(quiet(c.input)), PillKind.ON_COLOUR, height = 44.dp, phase = phaseOf(c),
                onClick = act(c.input, c.label))
        }
    } else {
        // more than fit side by side: the same quiet pills, one under another
        for (c in choices) Pill(c.label, quiet(c.input), PillKind.ON_COLOUR, height = 44.dp, phase = phaseOf(c), onClick = act(c.input, c.label))
    }
}

/** A task's choices side by side up to this many (the lab's row of three). */
private const val ROW_CHOICES = 3

/** The others while an answer is on its way (the lab's AskBody: 0.45). */
private const val DIMMED = 0.45f

/** The card's own typed field (standing alone; docked, the composer's field takes the words): a quiet wash, white words. */
@Composable
private fun TypedField(value: String, onChange: (String) -> Unit, hint: String) {
    Box(Modifier.fillMaxWidth().heightIn(min = 48.dp).background(Color.White.copy(alpha = 0.1f), RoundedCornerShape(PhoneRadius.chip + 2.dp))
        .padding(horizontal = 14.dp, vertical = 12.dp)) {
        BasicTextField(value, onChange, Modifier.fillMaxWidth().semantics { contentDescription = hint },
            textStyle = FerbType.role(PhoneInk.BODY, Color.White), cursorBrush = SolidColor(Color.White), maxLines = 4)
        if (value.isEmpty()) PhoneText(hint, PhoneInk.BODY, Tint.ASKS.inkDim)
    }
}

/**
 * A hidden input on the card (PHN-109, PHN-110, PHN-502; the lab's QField): white, so it reads as the place to type. The
 * value goes straight to the Mac on the sealed path and is kept nowhere (plain remember, never saved state; cleared
 * when sent and when the card goes); the screen stays out of screenshots while the field shows
 * ([FerbViewModel.hiddenShown]). A password or other secret takes the system keyboard in its password mode; a code the
 * card's own keypad, so the system keyboard never sees it.
 */
@Composable
private fun SecretField(field: TextFieldState, hint: String) {
    Box(Modifier.fillMaxWidth().heightIn(min = 48.dp).background(Color.White, RoundedCornerShape(PhoneRadius.chip + 2.dp)).padding(horizontal = 14.dp),
        contentAlignment = Alignment.CenterStart) {
        BasicSecureTextField(
            field, Modifier.fillMaxWidth().semantics { contentDescription = "Private answer" },
            textStyle = FerbType.role(PhoneInk.BODY, Color.Black), textObfuscationMode = TextObfuscationMode.Hidden,
            keyboardOptions = KeyboardOptions(KeyboardCapitalization.None, autoCorrectEnabled = false, keyboardType = KeyboardType.Password, imeAction = ImeAction.Done),
            cursorBrush = SolidColor(Color.Black),
        )
        if (field.text.isEmpty()) PhoneText(hint, PhoneInk.BODY, PhoneTone.onPaperFaint)
    }
}

/** The boxes of a private code (the lab's CodeBoxes): dots for typed digits, the current box lit, digits never drawn. */
@Composable
private fun CodeBoxes(filled: Int, count: Int) {
    Row(Modifier.fillMaxWidth().semantics { contentDescription = "Private verification code, $filled of $count digits" },
        horizontalArrangement = Arrangement.spacedBy(7.dp)) {
        for (i in 0 until count) {
            Box(Modifier.weight(1f).height(50.dp).background(if (i == filled) Color.White else Color.White.copy(alpha = 0.1f), RoundedCornerShape(PhoneRadius.chip)),
                contentAlignment = Alignment.Center) {
                if (i < filled) Box(Modifier.size(11.dp).background(Color.White, CircleShape))
                if (i == filled) Box(Modifier.size(2.dp, 20.dp).background(Color.Black, CircleShape))
            }
        }
    }
}

/** The private keypad (the lab's QKeypad): the card's white digits on quiet washes, so it belongs to the question card. */
@Composable
private fun Keypad(onKey: (String) -> Unit) {
    val keys = listOf("1", "2", "3", "4", "5", "6", "7", "8", "9", "", "0", "⌫")
    Column(verticalArrangement = Arrangement.spacedBy(7.dp)) {
        for (row in keys.chunked(3)) Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(7.dp)) {
            for (k in row) {
                Box(Modifier.weight(1f).heightIn(min = 46.dp)
                    .then(if (k.isEmpty()) Modifier else Modifier.pressable({ onKey(k) }, label = if (k == "⌫") "Delete" else k)
                        .background(Color.White.copy(alpha = 0.08f), RoundedCornerShape(PhoneRadius.chip))),
                    contentAlignment = Alignment.Center) {
                    when {
                        k == "⌫" -> FerbIcon(FerbIcons.backspace, 19f, Color.White)
                        k.isNotEmpty() -> PhoneText(k, 24f, FerbType.Regular, Color.White)
                    }
                }
            }
        }
    }
}

@Composable
private fun PrivateLine() {
    QLine("Private: it goes straight to your Mac and is not kept on this phone.", FerbIcons.lockFill)
}

private const val MAX_CODE = 10

/** The open questions as the view model merged them (their needs from the Mac's status), for the boxes. */
val LocalQuestions = androidx.compose.runtime.compositionLocalOf<List<Question>> { emptyList() }

/** Told which answer was pressed (its question's id, the answer's words, the question): the composer keeps "You answered" after it. */
val LocalAnswered = androidx.compose.runtime.compositionLocalOf<((String, String, String?) -> Unit)?> { null }

/** An answer he gave on the docked question: [label] the button's words, [question] what it answered. */
data class AnsweredAsk(val id: String, val label: String, val question: String?)

/** What is on its way (`answer:<id>` while a box's answer is sent). */
val LocalBusy = androidx.compose.runtime.compositionLocalOf<Set<String>> { emptySet() }

/**
 * What a question feels like (the lab's phonechat.feel, Android's constants): one arriving while he is here LONG_PRESS
 * (Android has no warning); the press is felt at once where the buttons are (VIRTUAL_KEY); CONFIRM when the Mac has it
 * (the question leaves the list after its answer went); REJECT when the answer failed (its note came as it ended).
 * Pure: [step] says what to feel for each new look at the list.
 */
class QuestionFeel {
    private var seen: Set<String>? = null
    /** Answers on their way or sent, with the note that showed when each went. */
    private val going = mutableMapOf<String, Any?>()

    /** [ids]: the questions now; [sending]: those whose answer is on its way; [note]: the note showing. */
    fun step(ids: List<String>, sending: Set<String>, note: Any?): List<Int> {
        val out = mutableListOf<Int>()
        val before = seen
        if (before != null && ids.any { it !in before }) out += HapticFeedbackConstants.LONG_PRESS
        seen = ids.toSet()
        for (id in sending) if (id !in going) going[id] = note
        for ((id, noteThen) in going.entries.toList()) {
            if (id in sending) continue
            when {
                note != null && note !== noteThen -> { out += HapticFeedbackConstants.REJECT; going.remove(id) }
                id !in ids -> { out += HapticFeedbackConstants.CONFIRM; going.remove(id) }
            }
        }
        return out
    }
}

/** Feels [questions] as [QuestionFeel] says, where they are shown (the docked question, Home's Needs you). */
@Composable
internal fun FeelQuestions(questions: List<Question>, busy: Set<String>, note: Any?) {
    val view = LocalView.current
    val feel = remember { QuestionFeel() }
    val ids = questions.map { it.approvalId }
    val sending = busy.mapNotNullTo(mutableSetOf()) { it.removePrefix("answer:").takeIf { _ -> it.startsWith("answer:") } }
    LaunchedEffect(ids, sending, note) {
        for (k in feel.step(ids, sending, note)) view.performHapticFeedback(k)
    }
}
