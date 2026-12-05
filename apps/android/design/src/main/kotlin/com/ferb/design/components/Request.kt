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
 * The parts inside a slip (Kit+RPhoneGaps.swift `PhonePartsList`): a glyph, a title and a line each, hairlines between
 * them, no box or fill behind any part and no buttons (PHN-737). A part that ended shows its answer under its title
 * (PHN-733), a long one folded to three lines with Show more (APP-725, APP-1147); a waiting part the steps it waits on
 * that no part answers (APP-895). [cooled]: the slip is paused, and the parts not held or done dim. With many parts the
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
    val states = parts.map(::partState)
    val doneCount = states.count { it == PartState.DONE }
    val foldDone = doneFold != null && parts.size > 5 && doneCount >= 2 && doneCount < parts.size
    Column(modifier.fillMaxWidth()) {
        var first = true
        if (foldDone) {
            val titles = parts.filterIndexed { i, _ -> states[i] == PartState.DONE }.joinToString(", ") { it.title }
            Row(Modifier.fillMaxWidth().padding(vertical = 10.dp), horizontalArrangement = Arrangement.spacedBy(12.dp),
                verticalAlignment = Alignment.CenterVertically) {
                PartGlyph(PartState.DONE)
                PhoneText(doneFold!!(doneCount, titles), PhoneInk.NOTE, PhoneTone.onFerbDim, maxLines = 1)
            }
            first = false
        }
        parts.forEachIndexed { i, part ->
            if (foldDone && states[i] == PartState.DONE) return@forEachIndexed
            if (!first) Box(Modifier.fillMaxWidth().padding(start = 26.dp).height(1.dp).background(Color.White.copy(alpha = 0.1f)))
            first = false
            PartRow(part, states[i], cooled, pictures.getOrNull(i), onPicture?.let { { it(i) } }, onPart?.let { { it(i) } },
                subPictures.getOrNull(i).orEmpty(), onSubPicture?.let { f -> { j: Int -> f(i, j) } }, more, less)
        }
    }
}

@Composable
private fun PartRow(
    part: PlanPart,
    state: PartState,
    cooled: Boolean,
    picture: PartPicture?,
    onPicture: (() -> Unit)?,
    onTap: (() -> Unit)?,
    subPictures: List<PartPicture>,
    onSub: ((Int) -> Unit)?,
    more: String,
    less: String,
) {
    val quiet = cooled && state != PartState.PAUSED && state != PartState.DONE
    val ended = state == PartState.DONE
    val titleColor = when {
        ended -> PhoneTone.onFerbDim
        state == PartState.WAITING || state == PartState.WONT_RUN || state == PartState.STOPPED || quiet -> PhoneTone.onFerbDim
        else -> Color.White
    }
    val lineColor = when (state) {
        PartState.FAILED -> PhoneTone.redOnFerb
        PartState.ASKS -> PhoneTone.amber
        PartState.PAUSED -> PhoneTone.blueOnFerb
        else -> PhoneTone.onFerbDim
    }
    Row(
        Modifier.fillMaxWidth().padding(vertical = 10.dp).alpha(if (quiet) 0.6f else 1f)
            .pressable(if (picture?.watching == true) null else onTap, label = part.title),
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        PartGlyph(state, Modifier.padding(top = 3.dp))
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Row(Modifier.weight(1f), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                    PhoneText(part.title, if (ended) PhoneInk.NOTE else PhoneInk.STRONG, titleColor, Modifier.weight(1f, fill = false), maxLines = 1)
                    if (part.updated) PhoneText("Updated", PhoneInk.CAPTION, PhoneTone.blueOnFerb)
                }
                if (picture?.watching == true && state == PartState.RUNNING) {
                    PreviewCircle(picture.image, Modifier.padding(start = 8.dp), size = 26.dp, label = "Live picture of ${part.title}", onClick = onPicture)
                }
            }
            part.rich?.let { rich ->
                // the part's own answer (PHN-733): rich text, white, past 8 lines folded to 3 with Show more (APP-725)
                val look = remember { RichLook(16f, Color.White, PhoneTone.onFerbDim, PhoneTone.blueOnFerb, PhoneTone.ferbFill) }
                RichBlocks(rich, look, part.key, Fold.ROW, more = more, less = less)
            }
            for (n in part.notes) NoteLine(n)
            part.detail?.takeIf { it.isNotEmpty() }?.let { d ->
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                    // a running part's words sweep, as on the Mac and the iPhone, with no spinner after them (APP-1186)
                    val ink = if (state == PartState.DONE && part.tone == PartTone.DIM) Color.White else lineColor
                    PhoneText(d, PhoneInk.NOTE, ink,
                        Modifier.weight(1f, fill = false).liveShimmer(state == PartState.RUNNING, ink, PhoneInk.NOTE.size))
                }
            }
            if (part.sub.isNotEmpty() && (state == PartState.WAITING || state == PartState.RUNNING)) {
                Column(Modifier.padding(top = 2.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    part.sub.forEachIndexed { j, s -> NestedStep(s, subPictures.getOrNull(j), onSub?.let { { it(j) } }) }
                }
            }
        }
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

/** A step a waiting part waits on (FERB.app's feeder lines, APP-895): a smaller mark, its name, what it is doing, its picture. */
@Composable
private fun NestedStep(step: PlanPart, picture: PartPicture?, onPicture: (() -> Unit)?) {
    val running = step.kind == MarkKind.RUNNING
    Row(Modifier.fillMaxWidth().heightIn(min = 26.dp).semantics(mergeDescendants = true) {}, horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(12.dp), contentAlignment = Alignment.Center) {
            when (step.kind) {
                MarkKind.RUNNING -> Spinner(10.dp, PhoneTone.amber)
                MarkKind.DONE -> Tick(9.dp, PhoneTone.onFerbDim, drawn = false)
                MarkKind.ASKING -> StepGlyph(StepState.ASKS, 10.dp)
                MarkKind.FAILED -> StepGlyph(StepState.FAILED, 10.dp)
                MarkKind.WAITING -> StepGlyph(StepState.WAITING, 10.dp)
            }
        }
        Row(Modifier.weight(1f), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
            PhoneText(step.title, if (running) PhoneInk.LABEL else PhoneInk.NOTE,
                when (step.kind) { MarkKind.DONE -> PhoneTone.onFerbDim.copy(alpha = 0.7f); MarkKind.RUNNING -> Color.White; else -> PhoneTone.onFerbDim }, maxLines = 1)
            step.detail?.takeIf { it.isNotEmpty() }?.let {
                PhoneText(it, PhoneInk.CAPTION, if (step.kind == MarkKind.ASKING) PhoneTone.amber else PhoneTone.onFerbDim, Modifier.weight(1f, fill = false), maxLines = 1)
            }
        }
        if (picture?.watching == true && running) PreviewCircle(picture.image, size = 22.dp, label = "Live picture of ${step.title}", onClick = onPicture)
    }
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
