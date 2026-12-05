package com.ferb.design.components

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.animateContentSize
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicText
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.ferb.design.FerbIcon
import com.ferb.design.FerbIcons
import com.ferb.design.FerbType
import com.ferb.design.Ink
import com.ferb.design.KitMotion
import com.ferb.design.Lamp
import com.ferb.design.LocalFerb
import com.ferb.design.PhoneInk
import com.ferb.design.PhoneMetric
import com.ferb.design.PhoneRadius
import com.ferb.design.PhoneTone
import com.ferb.design.Tint
import com.ferb.design.liveShimmer
import com.ferb.design.rememberReducedMotion

// A request is one object (the owner's redesign, kb APP-1161; ~/Desktop/ferb-ui-redesign re.phone.request,
// re.phone.parts; Kit+RPhone.swift PhoneSlip, Kit+RPhoneGaps.swift PhonePartsList): one slip on FERB's dark surface per
// request, its head the request's name with the count of steps done and the step track while it works (or one word for
// where it stands), its body the live line while it works, its parts each with its glyph and line, and what it came to
// when it ends; FERB's sites at its foot. No live picture on it: every running task's is in the work row under the chat
// (APP-1180). A waiting slip stays dark: the amber is on the composer, where the question is answered.

/** Where a request stands (FerbKit Rethought.swift `SlipState`). */
@Immutable
sealed interface SlipState {
    /** At work: [done] steps of [total] done now (PHN-856's count), [line] in code's words. */
    data class Working(val done: Int, val total: Int, val line: String?) : SlipState
    /** Waiting for the owner; the words name what it waits for. The answer is given on the composer. */
    data class Asks(val words: String?) : SlipState
    /** Set down where it is, its work kept, until the owner says how to go on (ORCH-308). */
    data class Paused(val why: String?) : SlipState
    data object Done : SlipState
    /** Done, and its result changed afterwards (APP-300's "Updated" row; the line stays in sight, APP-719). */
    data class Updated(val why: String?) : SlipState
    data class Failed(val why: String?) : SlipState
    /** Stopped by the owner (ORCH-613): his decision, never a failure, so neutral and never red. */
    data class Stopped(val left: String?) : SlipState
    /** Ended without finishing and without anyone stopping it (FERB quit, the Mac restarted). */
    data class Unfinished(val left: String?) : SlipState
}

/** True inside a slip: FERB's words and things there sit straight on the slip, with no bubble of their own. */
val LocalInSlip = staticCompositionLocalOf { false }

/**
 * A step track at the phone's size (Kit+RPhone.swift `PhoneTrack`): one 4-high piece per step, 3 apart; the done ones in
 * the ink at 80 %, the running one amber, the rest faint. It fills only when a step really ends.
 */
@Composable
fun PhoneTrack(done: Int, total: Int, modifier: Modifier = Modifier, running: Boolean = true, ink: Color = Color.White) {
    Row(modifier.semantics { contentDescription = "$done of $total steps done" }, horizontalArrangement = Arrangement.spacedBy(3.dp)) {
        for (i in 0 until total) {
            val c = when {
                i < done -> ink.copy(alpha = 0.8f)
                i == done && running -> PhoneTone.amber
                else -> ink.copy(alpha = 0.2f)
            }
            Box(Modifier.weight(1f).height(4.dp).background(c, CircleShape))
        }
    }
}

/**
 * What FERB is doing right now, in code's words, swept, with no spinner after them (APP-1186): new
 * words rise in and the old lift away, so the line reads as an indicator and never as frozen text (APP-1145).
 */
@Composable
fun PhoneLiveLine(words: String, modifier: Modifier = Modifier, working: Boolean = true, color: Color = PhoneTone.onFerbDim, maxLines: Int = 1) {
    val reduced = rememberReducedMotion()
    Row(modifier.semantics(mergeDescendants = true) { liveRegion = LiveRegionMode.Polite }, horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalAlignment = Alignment.CenterVertically) {
        AnimatedContent(
            words, Modifier.weight(1f, fill = false),
            transitionSpec = {
                if (reduced) fadeIn(KitMotion.quick()) togetherWith fadeOut(KitMotion.quick())
                else (fadeIn(androidx.compose.animation.core.tween(220, easing = KitMotion.EaseOut)) +
                    slideInVertically(androidx.compose.animation.core.tween(220, easing = KitMotion.EaseOut)) { it / 3 }) togetherWith
                    (fadeOut(androidx.compose.animation.core.tween(120)) + slideOutVertically(androidx.compose.animation.core.tween(120)) { -it / 3 })
            },
            label = "live line",
        ) { w ->
            // the band sweeps across the words while the work runs (Shimmer.kt)
            PhoneText(w, PhoneInk.NOTE, color, Modifier.liveShimmer(working, color, PhoneInk.NOTE.size), maxLines = maxLines)
        }
        // no spinner after the words: the sweep shows they're live (the owner, 2026-12-04, APP-1186)
    }
}

/**
 * The round live picture of a running task on the phone (Progress.swift `PreviewCircle` at the phone's 30, APP-900): an
 * amber outline and a small amber dot; before the first frame a black disc with a small spinner. No revolving line.
 */
@Composable
fun PreviewCircle(picture: ImageBitmap?, modifier: Modifier = Modifier, size: Dp = PhoneMetric.previewCircle, label: String = "Live picture of the task",
                  onClick: (() -> Unit)? = null) {
    Box(modifier.size(size).pressable(onClick, label = label).semantics { contentDescription = label }) {
        Box(Modifier.fillMaxSize().clip(CircleShape).background(Color.Black).border(1.5.dp, Lamp.amber, CircleShape), contentAlignment = Alignment.Center) {
            if (picture != null) Image(picture, null, Modifier.fillMaxSize().clip(CircleShape), contentScale = ContentScale.Crop)
            else Spinner(size * 0.4f, PhoneTone.onFerbDim)
            Box(Modifier.fillMaxSize().border(1.5.dp, Lamp.amber, CircleShape))
        }
        Box(Modifier.align(Alignment.BottomEnd).size(7.5.dp).background(Color.Black, CircleShape).padding(0.75.dp).background(Lamp.amber, CircleShape))
    }
}

/** A part's state as its glyph and line show it (Kit+RPhoneGaps.swift `PhonePart.State`). */
enum class PartState { WAITING, RUNNING, ASKS, DONE, FAILED, STOPPED, WONT_RUN, PAUSED }

/** A part's state from what its row shows now ([PlanPart.display], FERB.app's RowDisplay) and its mark. */
fun partState(p: PlanPart): PartState = when (p.display) {
    "failed" -> PartState.FAILED
    "wontRun" -> PartState.WONT_RUN
    "stopped", "notFinished" -> PartState.STOPPED
    "paused" -> PartState.PAUSED
    "needsYou" -> PartState.ASKS
    else -> when (p.kind) {
        MarkKind.DONE -> PartState.DONE
        MarkKind.ASKING -> PartState.ASKS
        MarkKind.FAILED -> PartState.FAILED
        MarkKind.RUNNING -> PartState.RUNNING
        MarkKind.WAITING -> PartState.WAITING
    }
}

/** A part's glyph, 14 across (PhonePartsList.glyph). */
@Composable
fun PartGlyph(state: PartState, modifier: Modifier = Modifier) {
    Box(modifier.size(14.dp).semantics { contentDescription = state.name.lowercase().replace('_', ' ') }, contentAlignment = Alignment.Center) {
        when (state) {
            PartState.WAITING -> StepGlyph(StepState.WAITING, 13.dp)
            PartState.RUNNING -> Spinner(13.dp, PhoneTone.amber)
            PartState.ASKS -> StepGlyph(StepState.ASKS, 13.dp)
            PartState.DONE -> Tick(12.dp, PhoneTone.onFerbDim, drawn = false)
            PartState.FAILED -> StepGlyph(StepState.FAILED, 13.dp)
            PartState.STOPPED, PartState.WONT_RUN -> StepGlyph(StepState.SKIPPED, 13.dp)
            PartState.PAUSED -> Canvas(Modifier.size(8.dp, 9.dp)) {
                val w = size.width * 0.36f
                drawRoundRect(PhoneTone.blueOnFerb, size = androidx.compose.ui.geometry.Size(w, size.height),
                    cornerRadius = androidx.compose.ui.geometry.CornerRadius(1.dp.toPx()))
                drawRoundRect(PhoneTone.blueOnFerb, topLeft = androidx.compose.ui.geometry.Offset(size.width - w, 0f),
                    size = androidx.compose.ui.geometry.Size(w, size.height), cornerRadius = androidx.compose.ui.geometry.CornerRadius(1.dp.toPx()))
            }
        }
    }
}

/** A part's picture and its tap, from the app (a running part's own live picture, kb PHN-726, PHN-731). */
@Immutable
data class PartPicture(val watching: Boolean, val image: ImageBitmap?)

/**
 * The parts inside a slip, as the phone's card of a request in parts drew them before the redesign (PartsCard.kt at
 * d9a2103d, kb PHN-737; the owner, 2026-12-05: "these ticks and lines are not good. trace back the original we had
 * before redesign, it was really clean"): no box or fill behind any part and no buttons. A part that runs or waits is
 * one line: a thin grey spinner or a small hollow circle, its name, its state words in the quieter ink (each cut with
 * "…"), its own round picture at the far right; the steps a waiting part waits on that no part answers are compact
 * lines under its name (APP-895). A part that ended, asks or failed is its name as a small grey heading with what it
 * says under it (PHN-733), a long answer folded to three lines with Show more (APP-725, APP-1147). A thin line between
 * every two parts (APP-1225). [cooled]: the slip is paused, and the parts not held or done dim. With many parts the
 * ones done fold into one line at the top, so the parts still moving stay in sight.
 */
@Composable
fun PhonePartsList(
    parts: List<PlanPart>,
    modifier: Modifier = Modifier,
    cooled: Boolean = false,
    pictures: List<PartPicture> = emptyList(),
    onPicture: ((Int) -> Unit)? = null,
    onPart: ((Int) -> Unit)? = null,
    subPictures: List<List<PartPicture>> = emptyList(),
    onSubPicture: ((Int, Int) -> Unit)? = null,
    more: String = "Show more",
    less: String = "Show less",
    doneFold: ((Int, String) -> String)? = null,
) {
    val ink = CardInk(true, LocalFerb.current)
    val states = parts.map(::partState)
    val doneCount = states.count { it == PartState.DONE }
    val foldDone = doneFold != null && parts.size > 5 && doneCount >= 2 && doneCount < parts.size
    Column(modifier.fillMaxWidth()) {
        var first = true
        if (foldDone) {
            val titles = parts.filterIndexed { i, _ -> states[i] == PartState.DONE }.joinToString(", ") { it.title }
            PhoneText(doneFold!!(doneCount, titles), 13f, FerbType.Semibold, ink.secondary, Modifier.padding(vertical = 8.dp), maxLines = 1)
            first = false
        }
        parts.forEachIndexed { i, part ->
            if (foldDone && states[i] == PartState.DONE) return@forEachIndexed
            if (!first) Box(Modifier.fillMaxWidth().height(1.dp).background(ink.line))
            first = false
            val quiet = cooled && states[i] != PartState.PAUSED && states[i] != PartState.DONE
            Column(Modifier.fillMaxWidth().alpha(if (quiet) 0.6f else 1f)) {
                if (part.kind == MarkKind.RUNNING || part.kind == MarkKind.WAITING) {
                    val picture = pictures.getOrNull(i)?.takeIf { it.watching && part.kind == MarkKind.RUNNING }
                    LiveLine(part, ink, picture, onPicture?.let { { it(i) } }, if (picture == null) onPart?.let { { it(i) } } else null)
                    if (part.sub.isNotEmpty()) Column(Modifier.fillMaxWidth().padding(start = NESTED_INDENT, bottom = 4.dp)) {
                        part.sub.forEachIndexed { j, s ->
                            val sp = subPictures.getOrNull(i)?.getOrNull(j)?.takeIf { it.watching && s.kind == MarkKind.RUNNING }
                            NestedLine(s, ink, sp, onSubPicture?.let { f -> { f(i, j) } })
                        }
                    }
                } else {
                    EndedPart(part, ink, more, less, onPart?.let { { it(i) } })
                }
            }
        }
    }
}

// A nested step starts where its part's name starts: the part's 14 mark and the 8 between.
private val NESTED_INDENT = 22.dp

// FERB.app's RowSpinner draws its 9 point circle with a 1.4 line; the card here is drawn about 1.2 times FERB.app's size.
private val ROW_SPINNER_STROKE = 1.7.dp

/** A running or waiting part: one line, its mark, name, state words and picture (FERB.app's RowStateLine). */
@Composable
private fun LiveLine(part: PlanPart, ink: CardInk, picture: PartPicture?, onPicture: (() -> Unit)?, onTap: (() -> Unit)?) {
    Row(
        Modifier.fillMaxWidth().heightIn(min = 34.dp).pressable(onTap, label = part.title).semantics(mergeDescendants = true) {}
            .padding(vertical = 3.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(Modifier.size(14.dp), contentAlignment = Alignment.Center) {
            if (part.kind == MarkKind.RUNNING) RunningArc(14.dp, ink.secondary, stroke = ROW_SPINNER_STROKE)
            else Canvas(Modifier.size(10.dp).semantics { contentDescription = MarkKind.WAITING.spoken }) {
                drawCircle(ink.faint, radius = size.minDimension / 2 - 0.6.dp.toPx(), style = Stroke(1.2.dp.toPx()))
            }
        }
        val waiting = part.kind == MarkKind.WAITING
        Row(Modifier.weight(1f), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
            PhoneText(part.title, 15f, if (waiting) FerbType.Regular else FerbType.Semibold, if (waiting) ink.secondary else ink.primary,
                Modifier.weight(1f, fill = false), maxLines = 1)
            val words = part.detail
            // a running part's words sweep (APP-1169), with no spinner after them (APP-1186)
            if (!words.isNullOrEmpty()) PhoneText(words, 14f, color = part.tone.color(ink),
                modifier = Modifier.weight(1f, fill = false).liveShimmer(!waiting, part.tone.color(ink), 14f), maxLines = 1)
        }
        if (picture != null) RowPicture(picture.image, part.title, onPicture)
    }
}

/** A part's own live picture (FERB.app's RowPreview: a small circle with the amber ring), the same size on a nested step. */
@Composable
private fun RowPicture(image: ImageBitmap?, label: String, onPicture: (() -> Unit)?) {
    Box(Modifier.size(24.dp).clip(CircleShape).background(Ink.darkFill).border(1.dp, Ink.amber.copy(alpha = 0.65f), CircleShape)
        .pressable(onPicture, label = "Live preview of $label")) {
        image?.let { Image(it, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop) }
    }
}

/**
 * A step a waiting part waits on (FERB.app's ChecklistLineView under a waiting row, APP-895): a compact line under the
 * part's name, its small mark, its name (bold while it works, greyed once done) taking the room it needs first, what it
 * is doing after it in the quieter ink, and its own picture while it works.
 */
@Composable
private fun NestedLine(step: PlanPart, ink: CardInk, picture: PartPicture?, onPicture: (() -> Unit)?) {
    val running = step.kind == MarkKind.RUNNING
    Row(
        Modifier.fillMaxWidth().heightIn(min = 26.dp).semantics(mergeDescendants = true) {}.padding(vertical = 1.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(Modifier.size(14.dp), contentAlignment = Alignment.Center) { NestedMark(step.kind, ink) }
        Row(Modifier.weight(1f), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
            // FERB.app's layoutPriority(1): the name first, the words in what is left
            PhoneText(step.title, 14f, if (running) FerbType.Semibold else FerbType.Regular,
                when (step.kind) { MarkKind.DONE -> ink.faint; MarkKind.RUNNING, MarkKind.ASKING -> ink.primary; else -> ink.secondary },
                maxLines = 1)
            val words = step.detail
            if (!words.isNullOrEmpty()) {
                val c = when (step.kind) { MarkKind.ASKING -> ink.amberText; MarkKind.FAILED -> ink.red; else -> ink.secondary }
                PhoneText(words, 13.5f, color = c, modifier = Modifier.weight(1f, fill = false).liveShimmer(running, c, 13.5f), maxLines = 1)
            }
        }
        if (picture != null) RowPicture(picture.image, step.title, onPicture)
    }
}

/** FERB.app's checklist marks, by the phone's five kinds: a tick, the spinner, a circle, an amber question, a cross. */
@Composable
private fun NestedMark(kind: MarkKind, ink: CardInk) {
    val said = Modifier.semantics { contentDescription = kind.spoken }
    when (kind) {
        MarkKind.RUNNING -> RunningArc(14.dp, ink.secondary, said, stroke = ROW_SPINNER_STROKE)
        MarkKind.DONE -> FerbIcon(FerbIcons.check, 9f, ink.secondary, said)
        MarkKind.FAILED -> FerbIcon(FerbIcons.close, 9f, ink.red, said)
        MarkKind.ASKING -> FerbIcon(FerbIcons.help, 10f, Ink.amber, said)
        MarkKind.WAITING -> Canvas(Modifier.size(10.dp).then(said)) {
            drawCircle(ink.faint, radius = size.minDimension / 2 - 0.6.dp.toPx(), style = Stroke(1.2.dp.toPx()))
        }
    }
}

/** A part that ended, asks or failed: its name as a small grey heading and what it says under it (FERB.app's CardRowView). */
@Composable
private fun EndedPart(part: PlanPart, ink: CardInk, more: String, less: String, onTap: (() -> Unit)?) {
    Column(Modifier.fillMaxWidth().pressable(onTap, label = part.title).padding(vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(3.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
            PhoneText(part.title, 13f, FerbType.Semibold, ink.secondary, maxLines = 2)
            if (part.updated) PhoneText("UPDATED", 10f, FerbType.Bold, Ink.white, Modifier.background(ink.link, RoundedCornerShape(4.dp)).padding(horizontal = 5.dp))
        }
        part.detail?.let { PhoneText(it, 15f, color = if (part.tone == PartTone.DIM) ink.primary else part.tone.color(ink), lineSpacing = 2f) }
        part.rich?.let { rich ->
            val look = remember(ink.onFerb) { RichLook(15f, ink.primary, ink.secondary, ink.link, ink.fill) }
            RichBlocks(rich, look, part.key, Fold.ROW, more = more, less = less)
        }
        for (n in part.notes) NoteLine(n)
    }
}

/** "Not done:", "Couldn't confirm:", "Updated:" and "You chose": the label in its colour, semibold, the words dim. */
@Composable
private fun NoteLine(n: PartNote) {
    val label = when (n.tone) { PartTone.AMBER -> PhoneTone.amber; PartTone.RED -> PhoneTone.redOnFerb; PartTone.BLUE -> PhoneTone.blueOnFerb; PartTone.DIM -> PhoneTone.onFerbDim }
    val text = buildAnnotatedString {
        n.label?.let { pushStyle(SpanStyle(color = label, fontWeight = FontWeight.SemiBold)); append(it); pop() }
        // an "Updated: …" note carries its label in its words
        if (n.label == null && n.tone == PartTone.BLUE && n.text.startsWith("Updated")) {
            val cut = n.text.indexOf(':').takeIf { it > 0 }?.plus(1) ?: 0
            pushStyle(SpanStyle(color = label, fontWeight = FontWeight.SemiBold)); append(n.text.take(cut)); pop()
            pushStyle(SpanStyle(color = PhoneTone.onFerbDim)); append(n.text.drop(cut)); pop()
        } else {
            pushStyle(SpanStyle(color = if (n.label == null && n.tone != PartTone.DIM) label else PhoneTone.onFerbDim)); append(n.text); pop()
        }
    }
    BasicText(text, style = FerbType.role(PhoneInk.NOTE, PhoneTone.onFerbDim))
}

/**
 * One request on the phone (Kit+RPhone.swift `PhoneSlip`): FERB's dark card, radius 28, 16 inside, with no row at its
 * top (APP-1187, APP-1188): amber while it waits for him, red when it failed as a whole, cooled blue while paused or once
 * updated; how far it got is a line at its bottom. No Stop on it, and one ask's live picture is in the work row under the
 * chat (APP-1180); a running part's own is on its row (PhonePartsList). [lead]: FERB's acknowledgement, at its top for
 * the request's whole life. [partsTint]: its parts' colour (FERB.app's surfaceTint). [parts]: the request in parts, as the slip's body. [outcome]: what it came to. [foot]: the
 * sites (and the like) at its foot.
 */
@Composable
fun PhoneSlip(
    title: String,
    state: SlipState,
    modifier: Modifier = Modifier,
    words: SlipWords = SlipWords(),
    parts: (@Composable () -> Unit)? = null,
    partsNotDone: Pair<Int, Int>? = null,
    lead: (@Composable () -> Unit)? = null,
    partsTint: Tint = Tint.NONE,
    foot: (@Composable RowScope.() -> Unit)? = null,
    outcome: @Composable ColumnScope.() -> Unit = {},
) {
    val failed = state is SlipState.Failed
    val cool = state is SlipState.Paused || state is SlipState.Updated
    // its colour says where it stands, as before the redesign (APP-1188): amber while it waits for him
    // a request in parts takes its parts' colour when it has none of its own, as its card did before the redesign: red
    // once a part couldn't be done, amber while one asks, blue while one is paused or once one was updated (the owner,
    // 2026-12-05: "those red or other color indicators as in our original??? i liked that")
    val tint = when { state is SlipState.Asks -> Tint.ASKS; failed -> Tint.FAILED; cool -> Tint.PAUSED; else -> partsTint }
    val dim = tint.inkDim
    val ferb = LocalFerb.current
    val shape = RoundedCornerShape(PhoneRadius.card)
    Column(
        modifier.fillMaxWidth().background(ferb, shape).background(tint.wash, shape).padding(16.dp)
            .animateContentSize(androidx.compose.animation.core.spring(stiffness = KitMotion.move.stiffness, dampingRatio = KitMotion.move.dampingRatio))
            .testTag("slip").semantics { contentDescription = title },   // still named for TalkBack, never drawn
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        // no row at its top (the owner, 2026-12-04, APP-1187, APP-1188): no task name, no state words; its colour, the
        // question on the composer and the progress line at its bottom say where it stands, as before the redesign
        CompositionLocalProviderInSlip {
            // FERB's acknowledgement first, for the request's whole life (the owner, 2026-12-05)
            lead?.invoke()
            when {
                parts != null -> {
                    parts()
                    outcome()
                    if (state is SlipState.Updated) state.why?.let { UpdatedLine(it, words, dim) }
                }
                state is SlipState.Working -> Row(Modifier.fillMaxWidth().heightIn(min = 30.dp), horizontalArrangement = Arrangement.spacedBy(10.dp),
                    verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.weight(1f)) { state.line?.takeIf { it.isNotBlank() }?.let { PhoneLiveLine(it, color = dim) } }
                }
                state is SlipState.Paused -> {
                    BasicText(buildAnnotatedString {
                        pushStyle(SpanStyle(color = Tint.PAUSED.accent)); append(words.paused + " · "); pop()
                        pushStyle(SpanStyle(color = dim)); append(state.why.orEmpty()); pop()
                    }, style = FerbType.role(PhoneInk.NOTE, dim))
                    outcome()
                }
                state is SlipState.Updated -> {
                    outcome()
                    state.why?.let { UpdatedLine(it, words, dim) }
                }
                state is SlipState.Stopped || state is SlipState.Unfinished -> {
                    val left = (state as? SlipState.Stopped)?.left ?: (state as? SlipState.Unfinished)?.left
                    left?.let { PhoneText(it, PhoneInk.NOTE, PhoneTone.onFerbDim) }
                    outcome()
                }
                state is SlipState.Asks -> {
                    state.words?.let { PhoneText(it, PhoneInk.NOTE, PhoneTone.onFerbDim) }
                    outcome()
                }
                state is SlipState.Failed -> {
                    state.why?.let { PhoneText(it, PhoneInk.BODY, Color.White) }
                    outcome()
                }
                else -> outcome()
            }
        }
        slipProgress(state, words, partsNotDone)?.let {
            PhoneText(it, PhoneInk.CAPTION, PhoneTone.onFerbDim, maxLines = 1, modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite })
        }
        if (foot != null) Row(Modifier.fillMaxWidth().padding(top = 2.dp), horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalAlignment = Alignment.CenterVertically) { foot() }
    }
}

@Composable
private fun CompositionLocalProviderInSlip(content: @Composable () -> Unit) =
    androidx.compose.runtime.CompositionLocalProvider(LocalInSlip provides true, LocalOnFerb provides true, content = content)

/** "Updated: …" in pale blue, never folded away (APP-719). */
@Composable
private fun UpdatedLine(why: String, words: SlipWords, dim: Color) {
    val text = if (why.startsWith(words.updated)) why.removePrefix(words.updated).removePrefix(":").trim() else why
    BasicText(buildAnnotatedString {
        pushStyle(SpanStyle(color = Tint.PAUSED.accent, fontWeight = FontWeight.SemiBold)); append(words.updated + ": "); pop()
        pushStyle(SpanStyle(color = dim)); append(text); pop()
    }, style = FerbType.role(PhoneInk.NOTE, dim))
}

/** The slip's words, from the app's strings. */
@Immutable
data class SlipWords(
    val waiting: String = "Waiting for you",
    val paused: String = "Paused",
    val updated: String = "Updated",
    val failed: String = "Couldn’t finish",
    val stopped: String = "Stopped",
    val unfinished: String = "Not finished",
    /** "%1$d of %2$d" (the count of steps done). */
    val count: (Int, Int) -> String = { a, b -> "$a of $b" },
    /** "%1$d of %2$d done" (a request in parts where some didn't run to the end). */
    val partsDone: (Int, Int) -> String = { a, b -> "$a of $b done" },
)

/**
 * How far it got, the line at the card's bottom as before the redesign (APP-1188): "1 of 4" while it works from two
 * steps on, "1 of 2 done" for a request in parts where some didn't run to the end; null otherwise.
 */
fun slipProgress(state: SlipState, words: SlipWords, partsNotDone: Pair<Int, Int>?): String? = when {
    state is SlipState.Working && state.total >= 2 -> words.count(state.done, state.total)
    state == SlipState.Done && partsNotDone != null -> words.partsDone(partsNotDone.first, partsNotDone.second)
    else -> null
}

/**
 * The exact thing a question approves, in its box (GATE-513; the phone question exhibits' QExact): a command, an address,
 * an amount, in white fixed-width words on a near-black box, radius 12. Selectable, so it can be copied (QExact's
 * `.textSelection(.enabled)`).
 */
@Composable
fun ExactBox(text: String, modifier: Modifier = Modifier) {
    androidx.compose.foundation.text.selection.SelectionContainer(
        modifier.fillMaxWidth().background(Color.Black.copy(alpha = 0.86f), RoundedCornerShape(PhoneRadius.chip))
            .padding(horizontal = 12.dp, vertical = 10.dp).semantics { contentDescription = "Exactly: $text" },
    ) {
        BasicText(text, Modifier.fillMaxWidth(), style = FerbType.style(15f, color = Color.White).copy(fontFamily = FontFamily.Monospace))
    }
}

/**
 * The composer while FERB needs an answer (Kit+RPhone.swift `PhoneAskComposer`): the question docks on top of the field
 * as FERB's surface under a deep amber tint (top corners 28), its answers are the field's own buttons, and typing tells
 * FERB what to do instead. The one amber thing on the screen. Answered ([answered], the lab's phonechat QuestionBox
 * answered phase): the box lets go of the amber and keeps the question in the quiet ink and one line with a tick, "You
 * answered: Pay $24.00" ([answered] is that whole line), so the choice stays in sight. [field] is the composer's row
 * (the app's, with its hint).
 */
@Composable
fun AskDock(
    modifier: Modifier = Modifier,
    answered: String? = null,
    /** The question he answered, over [answered]. */
    question: String? = null,
    field: @Composable () -> Unit,
    card: @Composable ColumnScope.() -> Unit,
) {
    val ferb = LocalFerb.current
    val top = RoundedCornerShape(topStart = PhoneRadius.card, topEnd = PhoneRadius.card)
    Column(modifier.fillMaxWidth().animateContentSize(androidx.compose.animation.core.spring(stiffness = KitMotion.move.stiffness, dampingRatio = 1f))) {
        if (answered != null) {
            Column(
                Modifier.fillMaxWidth().background(ferb, top).padding(16.dp)
                    .semantics(mergeDescendants = true) { liveRegion = LiveRegionMode.Polite },
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                question?.let { PhoneText(it, PhoneInk.STRONG, PhoneTone.onFerbDim) }
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                    Tick(12.dp, Lamp.green)
                    PhoneText(answered, PhoneInk.NOTE, Color.White)
                }
            }
            Box(Modifier.fillMaxWidth().background(ferb).padding(horizontal = 16.dp).height(1.dp).background(Color.White.copy(alpha = 0.1f)))
        } else {
            // the card draws its own surface, tint and insets (the app's QuestionBox, docked: its foot square)
            androidx.compose.runtime.CompositionLocalProvider(LocalOnFerb provides true) {
                Column(Modifier.fillMaxWidth(), content = card)
            }
        }
        Box(Modifier.fillMaxWidth().background(ferb, RoundedCornerShape(bottomStart = PhoneRadius.card, bottomEnd = PhoneRadius.card))) { field() }
    }
}

/**
 * The question's head (the lab's re.phone AskBody, Kit+RPhone.swift:479-484): one row, the header in amber and the
 * task's title after it ("  ·  ", the card's quieter ink), each on one line, the task's tag ("from the task", GATE-225)
 * after them, and "1 of 2" at the row's end when several wait. The same on both phones.
 */
@Composable
fun AskHeader(header: String, context: String?, count: String? = null, modifier: Modifier = Modifier, tag: String? = null) {
    if (header.isEmpty() && context == null && tag == null && count == null) return
    Row(modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Row(Modifier.weight(1f), verticalAlignment = Alignment.CenterVertically) {
            if (header.isNotEmpty()) PhoneText(header, 12f, FerbType.Semibold, Tint.ASKS.accent, maxLines = 1)
            if (context != null) {
                if (header.isNotEmpty()) PhoneText("  ·  ", PhoneInk.CAPTION, Tint.ASKS.inkDim, maxLines = 1)
                PhoneText(context, PhoneInk.CAPTION, Tint.ASKS.inkDim, Modifier.weight(1f, fill = false), maxLines = 1)
            }
            if (tag != null) PhoneText(tag, 12f, FerbType.Semibold, Color.White.copy(alpha = 0.8f),
                Modifier.padding(start = 8.dp).background(Color.White.copy(alpha = 0.12f), CircleShape).heightIn(min = 20.dp)
                    .padding(horizontal = 8.dp, vertical = 2.dp),
                maxLines = 1)
        }
        if (count != null) PhoneText(count, PhoneInk.CAPTION, Tint.ASKS.inkDim, Modifier.padding(start = 8.dp), maxLines = 1)
    }
}
