package com.ferb.design.components

import androidx.compose.animation.core.Animatable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.unit.dp

/** How a page shows where Back goes while the gesture is held (phonemore.android.back). */
enum class BackPreview {
    /** Watch live and Terminal: shrink toward the edge (0.88, 24 aside), the tab under them showing. */
    SHRINK,
    /** A folder: slides right, a little smaller (0.9, 40 aside), over what is under it. */
    SLIDE,
}

/**
 * Android's predictive Back for a full page (phonemore.android.back, PS-G45): while the gesture is held the page
 * follows it as [kind] says, with rounded corners (30) and a shadow; let go and [onBack] runs, slide back and it
 * returns. Off while [enabled] is false (another Back handler of the page's own takes it then).
 */
@Composable
fun Modifier.backPreview(kind: BackPreview, enabled: Boolean = true, onBack: () -> Unit): Modifier {
    val back = remember { Animatable(0f) }
    androidx.activity.compose.PredictiveBackHandler(enabled) { events ->
        try {
            events.collect { back.snapTo(it.progress) }
            onBack()
            back.snapTo(0f)
        } catch (e: kotlin.coroutines.cancellation.CancellationException) {
            back.animateTo(0f, com.ferb.design.Motion.sheet.spec())
            throw e
        }
    }
    return graphicsLayer {
        val p = back.value
        if (p <= 0f) return@graphicsLayer
        val (scale, aside) = when (kind) { BackPreview.SHRINK -> 0.12f to 24.dp; BackPreview.SLIDE -> 0.10f to 40.dp }
        scaleX = 1f - scale * p; scaleY = scaleX
        translationX = aside.toPx() * p
        shape = RoundedCornerShape(30.dp)
        clip = true
        shadowElevation = 20.dp.toPx() * p
    }
}
