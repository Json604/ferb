package com.ferb.design.components

import android.os.Build
import android.view.HapticFeedbackConstants
import android.view.accessibility.AccessibilityManager
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animate
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameMillis
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.Velocity
import androidx.compose.ui.unit.dp
import com.ferb.design.FerbIcon
import com.ferb.design.FerbIcons
import com.ferb.design.FerbType
import com.ferb.design.rememberReducedMotion
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min

// Pull past the top and hold (the owner, 2026-12-04: "i dont want the earlier message button to be always there, it
// should be like a scroll down and hold for 1-2 seconds to go back. the animation like in chatgpt app to open new chat
// and in whatsapp too"). At the top of a list he keeps pulling down: the list comes down with his finger and a round
// mark comes out of the space it leaves, with what it does under it. Pulled far enough, a ring fills around it while he
// holds; full, the mark turns solid with a light tick, and letting go then does it. Let go earlier, or eased back up,
// and the list springs back and nothing happens. iPhone's HoldPull.swift is the same.
//
// Found on any scroll (the owner, 2026-12-04: "make the earlier message scroll and hold even more sensitive so its easily
// discoverable on any scroll", PHN-867): a short pull already brings the mark out and starts the hold (the list follows
// most of the finger's way and the hold starts at [HoldPull.reach]), and a fling that reaches today's top carries the
// list past it by [HoldPull.reach], the mark out, and springs back: the iPhone's own bounce at a scroll view's top, made
// here where Android only stretches. A peek never fills the ring and never opens anything: only a held pull does.

object HoldPull {
    /** How long he holds once pulled far enough (the owner, 2026-12-04: "change the earlier message timer to 0.8 seconds", PHN-866). */
    const val HOLD_MS = 800L

    /** How far the list comes down before the hold starts (PHN-867: a short pull; 72 before). */
    val reach: Dp = 36.dp

    /** The furthest the list comes down. */
    val most: Dp = 72.dp

    /** The share of the finger's way past the top the list comes down (PHN-867: most of it; half before). */
    const val FOLLOW = 0.65f

    /** A fling that reaches the top: how long the list takes to come out to [reach] before it springs back. */
    const val PEEK_OUT_MS = 160

    /** Eased back to under this share of [reach], the hold starts over. */
    const val LET_GO = 0.85f

    /** The mark's circle. */
    internal val mark: Dp = 34.dp

    /** How far the list comes down for a finger [moved] past the top: [FOLLOW] of the finger's way, never past [most] (pure). */
    fun shown(moved: Float, most: Float): Float = (moved * FOLLOW).coerceIn(0f, most)

    /**
     * Where the mark's foot is, in pixels from the list's top, with the list [shown] down and its first row resting
     * [firstRow] from the list's top: [gap] above that row where it is now, so the mark rides out of the space the list
     * leaves and never covers a row (pure).
     */
    fun markFoot(firstRow: Float, shown: Float, gap: Float): Float = firstRow + shown - gap

    /** The mark's words where the pull stands: [letGo] once full, [holding] while the ring fills, else [pulling]. */
    fun words(full: Boolean, filling: Boolean, pulling: String, holding: String, letGo: String): String =
        if (full) letGo else if (filling) holding else pulling

    /** The ring drawn for a hold [progress]: under Reduce Motion it fills in quarters, never sweeping. */
    fun drawn(progress: Float, reduced: Boolean): Float = if (reduced) floor(progress * 4f) / 4f else progress
}

/** Where a pull and its hold stand: read by the list (how far it comes down) and by its mark. */
@Stable
class HoldPullState internal constructor(private val scope: CoroutineScope) {
    /** How far the list is down, in pixels. */
    var shown by mutableFloatStateOf(0f)
        private set

    /** How full the ring is, 0 to 1. */
    var progress by mutableFloatStateOf(0f)
        private set

    /** The ring is full: letting go now does it. */
    var full by mutableStateOf(false)
        private set

    internal var enabled = false
    internal var reach = 0f
    internal var most = 0f
    internal var reduced = false
    internal var onFull: () -> Unit = {}
    internal var onOpen: () -> Unit = {}

    /** The finger's way past the top in this drag, in pixels. */
    private var moved = 0f

    /** A drag that pulled: its fling is the pull's, never the list's. */
    private var pulled = false
    private var filling: Job? = null

    /** The list moving by itself: springing back after a pull, or a fling's peek out and back. */
    private var back: Job? = null

    internal val connection = object : NestedScrollConnection {
        // pulled down and now moving back up: the pull gives way before the list scrolls
        override fun onPreScroll(available: Offset, source: NestedScrollSource): Offset {
            if (source != NestedScrollSource.UserInput || moved <= 0f || available.y >= 0f) return Offset.Zero
            val take = max(available.y, -moved)
            pull(moved + take)
            return Offset(0f, take)
        }

        // what the list couldn't take going down (it is at its top): the pull's, never the edge's stretch. A finger
        // that comes down on a list still out (a peek, a spring back) takes it from where it is.
        override fun onPostScroll(consumed: Offset, available: Offset, source: NestedScrollSource): Offset {
            if (!enabled || source != NestedScrollSource.UserInput || available.y <= 0f) return Offset.Zero
            val from = if (moved <= 0f && shown > 0f) shown / HoldPull.FOLLOW else moved
            pull(from + available.y)
            return Offset(0f, available.y)
        }

        // the finger lifted (or the drag was cancelled: a fling of nothing)
        override suspend fun onPreFling(available: Velocity): Velocity {
            if (!pulled) return Velocity.Zero
            pulled = false
            release()
            return available
        }

        // a fling the list couldn't finish going up (it reached its top): the peek, never the edge's stretch
        override suspend fun onPostFling(consumed: Velocity, available: Velocity): Velocity {
            if (!enabled || available.y <= 0f) return Velocity.Zero
            peek()
            return available
        }
    }

    private fun pull(to: Float) {
        back?.cancel()
        pulled = true
        moved = to
        shown = HoldPull.shown(to, most)
        when {
            shown >= reach -> if (filling == null && !full) fill()
            shown < reach * HoldPull.LET_GO -> stop()
        }
    }

    /** The ring fills over [HoldPull.HOLD_MS] of the clock's own time (never the animator's scale: 0 under Reduce Motion). */
    private fun fill() {
        filling = scope.launch {
            val from = progress
            val start = withFrameMillis { it }
            while (progress < 1f) {
                withFrameMillis { now -> progress = min(1f, from + (now - start) / HoldPull.HOLD_MS.toFloat()) }
            }
            full = true
            onFull()
        }
    }

    private fun stop() {
        filling?.cancel()
        filling = null
        full = false
        progress = 0f
    }

    /**
     * A fling reached the top: the list comes out to [HoldPull.reach] with the mark and springs back. Nothing fills and
     * nothing opens; under Reduce Motion the list stays where it is.
     */
    private fun peek() {
        if (reduced || moved > 0f || back?.isActive == true) return
        val from = shown
        back = scope.launch {
            animate(from, reach, animationSpec = tween(HoldPull.PEEK_OUT_MS, easing = FastOutSlowInEasing)) { v, _ -> shown = v }
            animate(reach, 0f, animationSpec = spring(dampingRatio = 0.8f, stiffness = Spring.StiffnessMediumLow)) { v, _ -> shown = v }
        }
    }

    private fun release() {
        val open = full
        stop()
        moved = 0f
        if (open) {
            shown = 0f
            onOpen()
            return
        }
        val from = shown
        if (from <= 0f) return
        back = scope.launch {
            if (reduced) shown = 0f
            else animate(from, 0f, animationSpec = spring(dampingRatio = 0.8f, stiffness = Spring.StiffnessMediumLow)) { v, _ -> shown = v }
        }
    }
}

/**
 * A pull past the top of a list that, held, does [onOpen] (see [HoldPull]); with [enabled] false nothing happens and
 * the list's edge is its own. Give the list [Modifier.holdPull] and put [HoldPullMark] over it.
 */
@Composable
fun rememberHoldPull(enabled: Boolean, onOpen: () -> Unit): HoldPullState {
    val scope = rememberCoroutineScope()
    val state = remember { HoldPullState(scope) }
    val open by rememberUpdatedState(onOpen)
    val view = LocalView.current
    val density = LocalDensity.current
    state.enabled = enabled
    state.reduced = rememberReducedMotion()
    state.reach = with(density) { HoldPull.reach.toPx() }
    state.most = with(density) { HoldPull.most.toPx() }
    state.onOpen = { open() }
    state.onFull = {
        view.performHapticFeedback(if (Build.VERSION.SDK_INT >= 34) HapticFeedbackConstants.GESTURE_THRESHOLD_ACTIVATE else HapticFeedbackConstants.CLOCK_TICK)
    }
    return state
}

/**
 * The list side of a hold pull: it takes the drag past the top, and draws the list that far down (a drawing move only,
 * so the drag's own measure of the finger is never moved with it), cut at the list's own edges.
 */
fun Modifier.holdPull(state: HoldPullState): Modifier = this
    .nestedScroll(state.connection)
    .clipToBounds()

/** The rows drawn [HoldPullState.shown] down: put after anything that must stay where it is (a fade at the top). */
fun Modifier.holdPullContent(state: HoldPullState): Modifier = this.drawWithContent {
    val s = state.shown
    if (s > 0f) translate(top = s) { this@drawWithContent.drawContent() } else drawContent()
}

/**
 * The mark of a hold pull (the ChatGPT and WhatsApp references): a circle with [HoldPull]'s arrow in the sky's ink,
 * coming out of the space the list leaves as it comes down, growing to full size from its foot; [text] under it. Its
 * foot rides [gap] above the list's first row where that row is now ([firstRow]: where it rests, pixels from the list's
 * top, read only while the list is down; [HoldPull.markFoot]), so the mark never covers a row and a short chat at the
 * foot of the screen has it just above its rows. Pulled far enough the ring fills while he holds; full, the circle is
 * solid. Hidden from screen readers: they have the way as a row of its own.
 */
@Composable
fun BoxScope.HoldPullMark(state: HoldPullState, text: String, firstRow: () -> Float, gap: Dp = 10.dp, modifier: Modifier = Modifier,
                          holding: String = text, letGo: String = text) {
    val ink = LocalSkyInk.current
    val reduced = rememberReducedMotion()
    val full = state.full
    Column(
        modifier.align(Alignment.TopCenter).testTag("hold-pull").clearAndSetSemantics {}
            .graphicsLayer {
                val s = state.shown
                // at rest nothing is read: the list's scrolling never touches the mark
                if (s <= 0f) {
                    alpha = 0f
                    return@graphicsLayer
                }
                val f = if (state.reach > 0f) (s / state.reach).coerceIn(0f, 1f) else 0f
                alpha = f
                val scale = if (reduced) 1f else 0.6f + 0.4f * f
                scaleX = scale
                scaleY = scale
                transformOrigin = TransformOrigin(0.5f, 1f)
                // its foot just above the first row where it is now, in the space the list leaves
                translationY = HoldPull.markFoot(firstRow(), s, gap.toPx()) - size.height
            },
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Box(
            Modifier.size(HoldPull.mark).drawBehind {
                val stroke = 2.5.dp.toPx()
                val r = (size.minDimension - stroke) / 2f
                if (state.full) {
                    drawCircle(ink.low, size.minDimension / 2f)
                } else {
                    drawCircle(ink.low.copy(alpha = 0.32f), r, style = Stroke(stroke))
                    val p = HoldPull.drawn(state.progress, reduced)
                    if (p > 0f) drawArc(ink.low, -90f, 360f * p, false, topLeft = Offset(stroke / 2f, stroke / 2f),
                        size = androidx.compose.ui.geometry.Size(r * 2f, r * 2f), style = Stroke(stroke, cap = StrokeCap.Round))
                }
            },
            contentAlignment = Alignment.Center,
        ) {
            FerbIcon(FerbIcons.arrowUp, 15f, if (full) (if (ink.low == Color.White) Color.Black else Color.White) else ink.low)
        }
        // its words follow where the pull stands (the owner, 2026-12-05: "earlier -> hold -> leave"): what is there,
        // then to keep holding while the ring fills, then to let go once it is full
        PhoneText(HoldPull.words(state.full, state.progress > 0f, text, holding, letGo), 14f, FerbType.Medium, ink.low, maxLines = 1)
    }
}

/**
 * A screen reader that explores by touch is on (TalkBack): a hold pull can't be felt for, so its way is offered as a
 * row of its own. Follows the setting while the screen shows.
 */
@Composable
fun rememberScreenReader(): Boolean {
    val context = LocalContext.current
    val manager = remember(context) { context.getSystemService(AccessibilityManager::class.java) }
    var on by remember(manager) { mutableStateOf(manager?.isTouchExplorationEnabled == true) }
    DisposableEffect(manager) {
        val listener = AccessibilityManager.TouchExplorationStateChangeListener { on = it }
        manager?.addTouchExplorationStateChangeListener(listener)
        onDispose { manager?.removeTouchExplorationStateChangeListener(listener) }
    }
    return on
}
