package com.ferb.design

import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.runtime.Composable
import androidx.compose.runtime.State
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.sp

/**
 * The live line's sweep (owner 2026-12-03: "the grey/black color moving the words like it happens in most of the chat
 * steps"): a lighter band on FERB's dark surface, a darker one on paper, crossing a running line's words left to right
 * once every [PERIOD_MS], with FERB.app's numbers (FerbKit/Shimmer.swift) and the iPhone's (Kit/Shimmer.swift).
 *
 * Drawn after the words in a layer of their own: the sweep's phase is read only while drawing, so a sweeping line
 * redraws itself alone, never recomposes and never lays anything out (as [com.ferb.design.components.RunningArc]
 * turns, kb PHN-711). Plain words when animations are off, and once the work ends.
 */
object Shimmer {
    /** One sweep: the band crosses the whole line in this time, however long the line. */
    const val PERIOD_MS = 1800
    /** The band's width, in the line's font sizes. */
    const val BAND_EMS = 6f

    /** The band's colour over words in [base]: white over light words on FERB's dark surface, black over dark ones. */
    fun highlight(base: Color): Color =
        if (0.2126f * base.red + 0.7152f * base.green + 0.0722f * base.blue > 0.4f) Color.White else Color.Black

    /** Where the band's centre is, from the line's leading edge, at [phase] (0 to 1) of a sweep across [width]. */
    fun centre(phase: Float, width: Float, band: Float): Float = -band / 2 + phase * (width + band)
}

/**
 * Sweeps the band across this text while [live]: [base] is the words' own colour, [fontSize] their size in sp. [phase]
 * holds the band still at a point of its sweep (pictures of it); without it the band moves.
 */
@Composable
fun Modifier.liveShimmer(live: Boolean, base: Color, fontSize: Float, phase: Float? = null): Modifier {
    if (!live || (phase == null && rememberReducedMotion())) return this
    val sweep: State<Float>? = if (phase != null) null else {
        val transition = rememberInfiniteTransition(label = "shimmer")
        transition.animateFloat(0f, 1f, infiniteRepeatable(tween(Shimmer.PERIOD_MS, easing = LinearEasing), RepeatMode.Restart),
            label = "sweep")
    }
    val band = with(LocalDensity.current) { (fontSize * Shimmer.BAND_EMS).sp.toPx() }
    return shimmerDraw(Shimmer.highlight(base), band) { phase ?: sweep?.value ?: 0f }
}

/** The band drawn over the words at the phase [at] gives, read only while drawing. */
internal fun Modifier.shimmerDraw(light: Color, band: Float, at: () -> Float): Modifier = this
    .graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }
    .drawWithContent {
        drawContent()
        val centre = Shimmer.centre(at(), size.width, band)
        drawRect(
            Brush.horizontalGradient(listOf(Color.Transparent, light, Color.Transparent), startX = centre - band / 2, endX = centre + band / 2),
            topLeft = Offset.Zero, size = size, blendMode = BlendMode.SrcAtop,
        )
    }
