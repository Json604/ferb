package com.ferb.design

import androidx.compose.animation.core.Animatable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.systemGestures
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.positionChange
import androidx.compose.ui.input.pointer.util.VelocityTracker
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.testTag
import com.ferb.design.components.LocalTabSwipe
import com.ferb.design.components.PhoneTab
import kotlin.math.abs
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch

/**
 * Swipe left and right between the tabs (the owner, 2026-12-03: "swipe left right should aslo switch the pages"). The
 * page follows the finger with the next tab's page beside it, and on letting go settles on the tabs' own spring
 * ([Motion.tab]) to whichever is nearer (or the way it was flung); the bar's pill follows ([LocalTabSwipe]). No wrap: at
 * the first and last tab the page gives a little and comes back.
 *
 * Only a clearly sideways drag is a page swipe: past the touch slop with more sideways than up and down, so the chat
 * and the lists keep their own scrolling. What is inside wins: the pointer's changes reach the page's own controls
 * first (a row of file tiles, the Terminal, a text selection, any sideways list), and a drag one of them took is never
 * a page swipe. A drag that starts inside the system's gesture insets at the left and right edges stays the system's
 * back gesture. While a drag runs only the two pages' offsets change, in their graphics layers: neither recomposes per
 * frame.
 *
 * [onSwiped] is told the tab the swipe landed on the moment the finger lets go (the owner's video, 2026-12-04: told only
 * once the page had settled, the bar showed the old tab for most of a second); the caller switches to it at once (no
 * second slide) and the page carries on settling from where it was: every page is placed from [anchor], the tab the
 * drag began on, so the tab changing under a moving page moves nothing.
 */
@Composable
fun TabSwipe(
    tab: PhoneTab,
    enabled: Boolean,
    onSwiped: (PhoneTab) -> Unit,
    neighbour: @Composable (PhoneTab) -> Unit,
    modifier: Modifier = Modifier,
    content: @Composable () -> Unit,
) {
    val swipe = LocalTabSwipe.current
    val scope = rememberCoroutineScope()
    val offset = remember { mutableFloatStateOf(0f) }
    var width by remember { mutableIntStateOf(0) }
    var next by remember { mutableStateOf<PhoneTab?>(null) }
    // the tab [offset] is measured from: the one the drag began on, until the page has settled on the new one
    var anchor by remember { mutableStateOf(tab) }
    // a drag or its settling is under way; otherwise every page is placed from the tab itself (a tap changes it too)
    var moving by remember { mutableStateOf(false) }
    val settle = remember { Animatable(0f, visibilityThreshold = 0.5f) }
    var settling by remember { mutableStateOf<kotlinx.coroutines.Job?>(null) }
    val current by rememberUpdatedState(tab)
    val landed by rememberUpdatedState(onSwiped)
    val reduced = rememberReducedMotion()
    val density = LocalDensity.current
    val dir = LocalLayoutDirection.current
    val gestures = WindowInsets.systemGestures
    val tabs = PhoneTab.entries

    fun place(px: Float) {
        offset.floatValue = px
        if (width > 0) swipe?.floatValue = (-px / width).coerceIn(-1f, 1f).let { if (next == null) 0f else it }
    }

    Box(
        modifier.fillMaxSize().onSizeChanged { width = it.width }.testTag("tab-swipe")
            .pointerInput(enabled) {
                if (!enabled) return@pointerInput
                awaitEachGesture {
                    val down = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Main)
                    // the system's back gesture from the edges stays the system's
                    val left = gestures.getLeft(density, dir)
                    val right = gestures.getRight(density, dir)
                    if (down.position.x < left || down.position.x > size.width - right) return@awaitEachGesture
                    val slop = viewConfiguration.touchSlop
                    var moved = Offset.Zero
                    // decide: the page's own controls see each change first (Main pass, inner to outer); a change one
                    // of them took means the drag is theirs
                    while (true) {
                        val event = awaitPointerEvent(PointerEventPass.Main)
                        val change = event.changes.firstOrNull { it.id == down.id } ?: return@awaitEachGesture
                        if (!change.pressed || change.isConsumed) return@awaitEachGesture
                        moved += change.positionChange()
                        if (moved.getDistance() > slop) {
                            if (abs(moved.x) <= abs(moved.y)) return@awaitEachGesture
                            change.consume()
                            break
                        }
                    }
                    // caught while the last swipe settles: carry on from where its page is, measured from today's tab
                    settling?.cancel()
                    val start = offset.floatValue + (anchor.ordinal - current.ordinal) * width.toFloat()
                    anchor = current
                    next = null
                    moving = true
                    val velocity = VelocityTracker()
                    var raw = start
                    while (true) {
                        val event = awaitPointerEvent(PointerEventPass.Main)
                        val change = event.changes.firstOrNull { it.id == down.id } ?: break
                        velocity.addPosition(change.uptimeMillis, change.position)
                        if (!change.pressed) break
                        raw += change.positionChange().x
                        change.consume()
                        val i = current.ordinal + if (raw < 0) 1 else -1
                        val n = tabs.getOrNull(i)
                        if (n != next) next = n
                        // no wrap: at an end the page gives a third of the way and comes back
                        place(if (n == null) raw / 3f else raw.coerceIn(-width.toFloat(), width.toFloat()))
                    }
                    val fling = velocity.calculateVelocity().x
                    val n = next
                    val from = offset.floatValue
                    val go = n != null && (abs(from) > width * 0.35f || (abs(fling) > 1200f && (fling < 0) == (from < 0)))
                    val to = if (go) (if (from < 0) -width.toFloat() else width.toFloat()) else 0f
                    // the tab changes now; its page, already beside, settles into place from where the finger left it
                    if (go && n != null) landed(n)
                    settling = scope.launch {
                        settle.snapTo(from)
                        if (!reduced) settle.animateTo(to, Motion.tab.spec(), initialVelocity = fling) { place(value) } else place(to)
                        // the page stays where it landed until the tab has changed under it, so nothing jumps back
                        if (go && n != null) kotlinx.coroutines.withTimeoutOrNull(500) { androidx.compose.runtime.snapshotFlow { current }.first { it == n } }
                        anchor = current
                        place(0f)
                        next = null
                        moving = false
                        swipe?.floatValue = 0f
                    }
                }
            },
    ) {
        val base = if (moving) anchor else tab
        Box(Modifier.fillMaxSize().graphicsLayer { translationX = offset.floatValue + (tab.ordinal - base.ordinal) * width }) { content() }
        // the page beside it: the one the drag goes to, or once the tab has changed under the moving page, the one it left
        (if (tab != base) base else next)?.let { n ->
            // drawn as it is, taking no part in the bar (its own TopBar stays quiet) and no touch
            val quiet = remember { MotionPresence(1f, 0).also { it.leaving = true } }
            Box(Modifier.fillMaxSize().graphicsLayer { translationX = offset.floatValue + (n.ordinal - base.ordinal) * width }.inert().testTag("tab-swipe-next")) {
                CompositionLocalProvider(LocalMotionPresence provides quiet) { neighbour(n) }
            }
        }
    }
}
