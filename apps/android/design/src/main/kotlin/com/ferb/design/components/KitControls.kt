package com.ferb.design.components

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.scaleOut
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.runtime.getValue
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.ferb.design.FerbIcon
import com.ferb.design.FerbType
import com.ferb.design.KitMotion
import com.ferb.design.Lamp
import com.ferb.design.LocalFerb
import com.ferb.design.PhoneInk
import com.ferb.design.PhoneMetric
import com.ferb.design.PhoneRadius
import com.ferb.design.PhoneTone
import com.ferb.design.rememberReducedMotion
import kotlin.math.max

// The redesign's controls on the phone (FerbKit Controls.swift ActionPhase, Phone.swift PhonePill and PhoneStatus,
// Progress.swift Spinner and Tick, the phone exhibits' VerbPill and StatusCapsule). One rule runs through all of it:
// the control answers the hand first (it sinks under the finger), then says what happened in its own place (its label
// becomes the work, then the result). It never just goes dead.

/** Controls.swift `ActionPhase`: what a button that starts something is doing, said by the button itself. */
@Immutable
sealed interface ActionPhase {
    data object Idle : ActionPhase
    /** The words say what is happening ("Holding it"), with the spinner after them (APP-718). */
    data class Working(val words: String) : ActionPhase
    /** Said for a moment, then the button rests again. */
    data class Done(val words: String) : ActionPhase
    /** Stays until pressed again. */
    data class Failed(val words: String) : ActionPhase
}

/**
 * Progress.swift `Spinner`: FERB's one spinner, 70 % of a circle with round ends, one turn in 0.9 s (PHN-851); its
 * line max(1.4, size x 0.14), inset max(0.7, size x 0.07). With motion reduced it is a still dot (APP-718).
 */
@Composable
fun Spinner(size: Dp, color: Color, modifier: Modifier = Modifier) {
    if (rememberReducedMotion()) {
        Box(modifier.size(size), contentAlignment = Alignment.Center) { Box(Modifier.size(size * 0.45f).background(color.copy(alpha = 0.8f), CircleShape)) }
        return
    }
    val line = max(1.4f, size.value * 0.14f).dp
    RunningArc(size, color, modifier, stroke = line, inset = max(0.7f, size.value * 0.07f).dp)
}

/**
 * Progress.swift `Tick`: drawn, not shown, its stroke running from start to end as the thing completes (0.22 s on the
 * owner's ease-out after 0.04 s). [drawn] false keeps it still and whole (screenshots, reduced motion).
 */
@Composable
fun Tick(size: Dp, color: Color, modifier: Modifier = Modifier, drawn: Boolean = true) {
    val reduced = rememberReducedMotion()
    val progress = remember { Animatable(if (drawn && !reduced) 0f else 1f) }
    if (drawn && !reduced) LaunchedEffect(Unit) { progress.animateTo(1f, tween(220, delayMillis = 40, easing = KitMotion.EaseOut)) }
    Canvas(modifier.size(size).semantics { contentDescription = "Done" }) {
        val w = this.size.width
        val h = this.size.height
        val a = Offset(w * 0.14f, h * 0.54f)
        val b = Offset(w * 0.40f, h * 0.80f)
        val c = Offset(w * 0.88f, h * 0.22f)
        val first = (b - a).getDistance()
        val second = (c - b).getDistance()
        val run = (first + second) * progress.value
        val path = Path().apply {
            moveTo(a.x, a.y)
            if (run <= first) {
                val t = run / first
                lineTo(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t)
            } else {
                lineTo(b.x, b.y)
                val t = (run - first) / second
                lineTo(b.x + (c.x - b.x) * t, b.y + (c.y - b.y) * t)
            }
        }
        drawPath(path, color, style = Stroke(max(1.5f, size.value * 0.15f).dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round))
    }
}

/**
 * The words of an [ActionPhase] as a control shows them: the title at rest; the work with the spinner after it; the
 * tick and the result; the failure in words. A change swaps in place (Motion.swift `.swap`: a cross-fade through a
 * little scale).
 */
@Composable
fun PhaseLabel(
    title: String,
    phase: ActionPhase,
    role: PhoneInk,
    ink: Color,
    modifier: Modifier = Modifier,
    icon: ImageVector? = null,
    iconPoints: Float = 15f,
    spinner: Dp = 14.dp,
) {
    AnimatedContent(
        phase, modifier,
        transitionSpec = {
            (fadeIn(KitMotion.quick()) + scaleIn(KitMotion.quick(), initialScale = 0.86f)) togetherWith
                (fadeOut(KitMotion.quick()) + scaleOut(KitMotion.quick(), targetScale = 0.86f))
        },
        contentAlignment = Alignment.Center, label = "phase",
    ) { p ->
        Row(horizontalArrangement = Arrangement.spacedBy(if (p is ActionPhase.Done) 7.dp else 8.dp), verticalAlignment = Alignment.CenterVertically) {
            when (p) {
                ActionPhase.Idle -> {
                    if (icon != null) FerbIcon(icon, iconPoints, ink)
                    PhoneText(title, role, ink, maxLines = 1)
                }
                is ActionPhase.Working -> {
                    PhoneText(p.words, role, ink, maxLines = 1, modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite })
                    Spinner(spinner, ink)
                }
                is ActionPhase.Done -> {
                    Tick(spinner, ink)
                    PhoneText(p.words, role, ink, maxLines = 1)
                }
                is ActionPhase.Failed -> PhoneText(p.words, role, ink, maxLines = 1)
            }
        }
    }
}

/** The looks of the phone's verb (the phone exhibits' `VerbLook`). */
enum class VerbLook {
    /** White on FERB's dark: the thing's main verb. */
    MAIN,
    /** FERB's quiet grey on its dark: a second verb. */
    QUIET,
    /** Black on white paper: the main verb on a sheet. */
    BLACK,
    /** A light wash with white ink: the second answer on a tinted card. */
    WASH,
    /** Light grey on white: a second verb on a sheet. */
    GREY;

    val ink: Color get() = when (this) { BLACK, QUIET, WASH -> Color.White; MAIN, GREY -> Color.Black }
    val fill: Color get() = when (this) {
        MAIN -> Color.White
        QUIET -> PhoneTone.ferbFill
        BLACK -> Color.Black
        WASH -> Color.White.copy(alpha = 0.14f)
        GREY -> PhoneTone.paperFill
    }
}

/**
 * The phone's verb (Kit+RPhone.swift `VerbPill`): a capsule 44 tall that sinks under the finger and, while its work is
 * under way, says so in its own words with the spinner after them. [grows]: it takes the width it is given (the first
 * answer of a question). Its touch area is Android's 48 without changing what is drawn.
 */
@Composable
fun VerbPill(
    title: String,
    modifier: Modifier = Modifier,
    look: VerbLook = VerbLook.QUIET,
    icon: ImageVector? = null,
    phase: ActionPhase = ActionPhase.Idle,
    grows: Boolean = false,
    label: String? = null,
    onClick: (() -> Unit)? = null,
) {
    Box(
        modifier.then(if (grows) Modifier.fillMaxWidth() else Modifier)
            .pressable(if (phase is ActionPhase.Working) null else onClick, label = label)
            .heightIn(min = PhoneMetric.verb)
            .background(look.fill, CircleShape)
            .padding(horizontal = 18.dp)
            .semantics(mergeDescendants = true) {},
        contentAlignment = Alignment.Center,
    ) {
        PhaseLabel(title, phase, PhoneInk.LABEL, look.ink, icon = icon, iconPoints = 14f, spinner = 13.dp)
    }
}

/**
 * A small action beside status words (Kit+PhoneChat.swift `MiniPill`): Cancel, Remove, Try again. 32 to see, Android's
 * 48 to hit; [primary] white with black words, else FERB's dark with white; its phase in its own words.
 */
@Composable
fun MiniPill(title: String, modifier: Modifier = Modifier, primary: Boolean = false, phase: ActionPhase = ActionPhase.Idle, onClick: (() -> Unit)? = null) {
    val ink = if (primary) Color.Black else Color.White
    Box(
        modifier.pressable(if (phase is ActionPhase.Working) null else onClick, label = title)
            .heightIn(min = 32.dp)
            .background(if (primary) Color.White else LocalFerb.current, CircleShape)
            .padding(horizontal = 14.dp)
            .semantics(mergeDescendants = true) {},
        contentAlignment = Alignment.Center,
    ) {
        PhaseLabel(title, phase, PhoneInk.LABEL, ink, spinner = 11.dp)
    }
}

/** How [StatusChip]'s words read (Kit+PhoneChat.swift `ChipTone`). */
enum class ChipTone { PLAIN, WORKING, AMBER, RED, DONE }

/**
 * Status words on a small dark block (Kit+PhoneChat.swift `StatusChip`, PHN-660): the live line, a status under a
 * bubble, the line under the tabs; 13 medium grey (amber, soft red) on FERB's dark, radius 16, the spinner, the amber
 * lamp or the green tick after the words. A long line wraps and the capsule becomes a rounded block. New words rise in.
 */
@Composable
fun StatusChip(words: String, modifier: Modifier = Modifier, tone: ChipTone = ChipTone.PLAIN) {
    val ink = when (tone) {
        ChipTone.AMBER -> PhoneTone.amber
        ChipTone.RED -> PhoneTone.redOnFerb
        else -> PhoneTone.onFerbDim
    }
    val rise = with(androidx.compose.ui.platform.LocalDensity.current) { 5.dp.roundToPx() }
    Row(
        modifier.background(LocalFerb.current, RoundedCornerShape(16.dp)).padding(horizontal = 12.dp, vertical = 7.dp)
            .semantics(mergeDescendants = true) { liveRegion = LiveRegionMode.Polite },
        horizontalArrangement = Arrangement.spacedBy(7.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        AnimatedContent(words, Modifier.weight(1f, fill = false), transitionSpec = {
            (fadeIn(tween(220, easing = KitMotion.EaseOut)) + androidx.compose.animation.slideInVertically(tween(220, easing = KitMotion.EaseOut)) { rise }) togetherWith fadeOut(KitMotion.quick())
        }, label = "chip words") { w -> PhoneText(w, PhoneInk.STATUS, ink, lineSpacing = 1f) }
        when (tone) {
            ChipTone.WORKING -> Spinner(11.dp, PhoneTone.onFerbDim)
            ChipTone.AMBER -> LampDot(PhoneTone.amber, 6.dp)
            ChipTone.DONE -> Tick(11.dp, Lamp.green)
            else -> Unit
        }
    }
}

/** What a status capsule's mark says (Phone.swift `StatusMark`). */
enum class StatusMark { NONE, WORKING, ATTENTION, DONE }

/**
 * Phone.swift `PhoneStatus`: a status in the phone's chat, small words on a compact capsule of FERB's dark surface,
 * never white and never the size of what is said (PHN-660); the spinner, an amber lamp or a green tick after them.
 */
@Composable
fun PhoneStatus(words: String, modifier: Modifier = Modifier, mark: StatusMark = StatusMark.NONE, tone: Color? = null) {
    Row(
        modifier.background(LocalFerb.current, CircleShape).padding(horizontal = 12.dp, vertical = 6.dp)
            .semantics(mergeDescendants = true) { liveRegion = LiveRegionMode.Polite },
        horizontalArrangement = Arrangement.spacedBy(7.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        PhoneText(words, PhoneInk.STATUS, tone ?: if (mark == StatusMark.ATTENTION) PhoneTone.amber else PhoneTone.onFerbDim)
        when (mark) {
            StatusMark.WORKING -> Spinner(11.dp, PhoneTone.onFerbDim)
            StatusMark.ATTENTION -> LampDot(PhoneTone.amber, 6.dp)
            StatusMark.DONE -> Tick(11.dp, Lamp.green)
            StatusMark.NONE -> Unit
        }
    }
}

/**
 * Small words on FERB's dark capsule with at most one thing to do about them (Kit+RPhone.swift `StatusCapsule`,
 * PHN-660's size and place): [lead] in grey before [words] in white, or [words] in [tone]; the action's word in white
 * after them, with [actionIcon] before it when it asks for the phone's fingerprint first. [maxLines] cuts the words
 * with an ellipsis (all of them by default).
 */
@Composable
fun StatusCapsule(
    words: String,
    modifier: Modifier = Modifier,
    lead: String? = null,
    action: String? = null,
    actionIcon: ImageVector? = null,
    tone: Color = PhoneTone.onFerbDim,
    maxLines: Int = Int.MAX_VALUE,
    onAction: (() -> Unit)? = null,
) {
    Row(
        modifier.background(LocalFerb.current, RoundedCornerShape(17.dp)).padding(horizontal = 14.dp, vertical = 9.dp),
        horizontalArrangement = Arrangement.spacedBy(10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        val text = if (lead != null) androidx.compose.ui.text.buildAnnotatedString {
            pushStyle(androidx.compose.ui.text.SpanStyle(color = PhoneTone.onFerbDim)); append(lead); pop()
            pushStyle(androidx.compose.ui.text.SpanStyle(color = Color.White)); append(words); pop()
        } else androidx.compose.ui.text.AnnotatedString(words)
        androidx.compose.foundation.text.BasicText(text, Modifier.weight(1f, fill = false),
            style = FerbType.role(PhoneInk.STATUS, if (lead != null) Color.White else tone), maxLines = maxLines,
            overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
        if (action != null) {
            Row(Modifier.pressable(onAction, label = action), horizontalArrangement = Arrangement.spacedBy(4.dp),
                verticalAlignment = Alignment.CenterVertically) {
                if (actionIcon != null) FerbIcon(actionIcon, 13f, Color.White)
                PhoneText(action, PhoneInk.LABEL, Color.White, maxLines = 1)
            }
        }
    }
}

/** Progress.swift `StepState`: what a step or a part is doing. */
enum class StepState { WAITING, RUNNING, DONE, FAILED, ASKS, SKIPPED }

/**
 * Progress.swift `StepGlyph` at the phone's size and inks: one small shape that turns from waiting, to working, to done,
 * in place. [ink] is the surface's words (white on FERB's dark), [dim] its quiet ones.
 */
@Composable
fun StepGlyph(state: StepState, size: Dp = 16.dp, ink: Color = Color.White, dim: Color = PhoneTone.onFerbDim, modifier: Modifier = Modifier) {
    Box(modifier.size(size), contentAlignment = Alignment.Center) {
        when (state) {
            StepState.WAITING -> Canvas(Modifier.size(size)) {
                val w = 1.3.dp.toPx()
                drawCircle(dim.copy(alpha = 0.7f), radius = this.size.minDimension * 0.36f - w / 2, style = Stroke(w))
            }
            StepState.RUNNING -> Spinner(size, PhoneTone.amber)
            StepState.DONE -> Tick(size, dim, drawn = false)
            StepState.FAILED -> Canvas(Modifier.size(size * 0.62f)) {
                val w = 1.8.dp.toPx()
                drawLine(PhoneTone.redOnFerb, Offset(0f, 0f), Offset(this.size.width, this.size.height), w, StrokeCap.Round)
                drawLine(PhoneTone.redOnFerb, Offset(this.size.width, 0f), Offset(0f, this.size.height), w, StrokeCap.Round)
            }
            StepState.ASKS -> Box(Modifier.size(size * 0.56f).background(PhoneTone.amber, CircleShape))
            StepState.SKIPPED -> Box(Modifier.size(size * 0.6f, 1.5.dp).background(dim.copy(alpha = 0.7f), CircleShape))
        }
    }
}

/** The surface FERB's things sit on here (black, or lifted over a dark sky). */
@Composable
fun ferbColor(): Color = LocalFerb.current

/** The shape of every card on the sky. */
val CardShape = RoundedCornerShape(PhoneRadius.card)

/** FontWeight helper for callers that still pass sizes. */
val Semibold: FontWeight = FontWeight.SemiBold

/**
 * A measured amount (Progress.swift `ProgressBar`): bytes moved, memories read. White on a faint track, 4 high, gliding
 * to each new value on the progress spring and never jumping.
 */
@Composable
fun MeasuredBar(value: Float, modifier: Modifier = Modifier, tint: Color = Color.White, height: Dp = 4.dp) {
    val v by androidx.compose.animation.core.animateFloatAsState(value.coerceIn(0f, 1f),
        androidx.compose.animation.core.spring(dampingRatio = KitMotion.progress.dampingRatio, stiffness = KitMotion.progress.stiffness), label = "bar")
    Box(modifier.height(height).background(tint.copy(alpha = 0.2f), CircleShape)) {
        Box(Modifier.fillMaxWidth(v.coerceAtLeast(0.02f)).height(height).background(tint, CircleShape))
    }
}
