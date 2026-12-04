package com.ferb.design.voice

import android.os.Build
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.BlurEffect
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.TileMode
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.Paint
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.ferb.design.rememberReducedMotion
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.min
import kotlin.math.pow

/**
 * Silk, the owner's listening shape (final, 2026-12-03; the lab's VoiceSilk, research/VOICE.md): three sheer sheets of
 * light on one line, all centred. Every sound is born in the middle and travels outward, thinning as it goes, so the
 * middle is always the tallest and the halves mirror. On the phone it lies on the composer's bottom edge behind the
 * words ([bottom]), its box [height] tall, Pearl, the heart gentler and the whole at 85 % so the words stay the
 * brightest thing. A pure function of [signal]: no clock, no idle motion; silence is a still sliver. With motion
 * reduced (the system's animator scale 0) every sheet's sound is constant and the whole dims with loudness.
 *
 * Drawn in four additive layers (glow, veil, sheets, heart), each blurred with a RenderEffect on API 31 and later;
 * below that the same passes unblurred, the glow and veil left out so it stays soft rather than hard-edged.
 */
@Composable
fun Silk(signal: VoiceSignal, modifier: Modifier = Modifier, height: Dp = 24.dp, bottom: Boolean = true) {
    val calm = rememberReducedMotion()
    val sheets = remember(signal, calm) { SilkMath.sheets(signal, calm) }
    val dim = if (calm) 0.25 + 0.75 * SilkMath.mean(signal) { it.level } else 1.0
    val blur = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S
    BoxWithConstraints(modifier.clearAndSetSemantics { }, contentAlignment = Alignment.Center) {
        // as much room as the glow can reach (its 1.3 rise and its blur), and it fades to nothing before the drawing's
        // edges, so no edge of Silk's own box ever shows as a line (owner 2026-12-04: "silk's own bounding box")
        val room = height * 1.6f
        val w = maxWidth
        val layer = { radius: Float, alpha: Float ->
            Modifier.requiredSize(w + room * 2, height + room * 2)
                // each layer adds its light to the ones under it (plus-lighter)
                .drawWithContent {
                    drawIntoCanvas { c ->
                        c.saveLayer(Rect(Offset.Zero, size), Paint().apply { blendMode = BlendMode.Plus })
                        drawContent()
                        c.restore()
                    }
                }
                .graphicsLayer {
                    compositingStrategy = CompositingStrategy.Offscreen
                    this.alpha = alpha
                    if (blur && radius > 0f) renderEffect = BlurEffect(radius.dp.toPx(), radius.dp.toPx(), TileMode.Decal)
                }
        }
        val unit = height.value / 20f
        val all = (if (bottom) 0.85 else 1.0) * dim
        Box(Modifier.requiredSize(w + room * 2, height + room * 2).graphicsLayer { alpha = all.toFloat(); compositingStrategy = CompositingStrategy.Offscreen }
            .drawWithContent { drawContent(); softEdges(room.toPx()) }) {
            if (blur) {
                Canvas(layer(12 * unit, 1f)) { SilkMath.glow(this, inner(room), sheets, bottom) }
                Canvas(layer(3.2f * unit, 1f)) { SilkMath.veil(this, inner(room), sheets, bottom) }
            }
            Canvas(layer(0.55f * unit, 1f)) { SilkMath.silk(this, inner(room), sheets, bottom) }
            Canvas(layer(1.8f * unit, 1f)) { SilkMath.heart(this, inner(room), sheets, bottom) }
        }
    }
}

/** Clear at the drawing's outer edge, opaque [room] in from it: light in the room around the sheets thins away. */
private fun DrawScope.softEdges(room: Float) {
    fun stops(share: Float): Array<Pair<Float, Color>> {
        val ease = listOf(0f to 0f, 0.25f to 0.08f, 0.5f to 0.35f, 0.75f to 0.75f, 1f to 1f)
        val s = share.coerceIn(0f, 0.5f)
        return (ease.map { (it.first * s) to Color.Black.copy(alpha = it.second) } +
            ease.reversed().map { (1f - it.first * s) to Color.Black.copy(alpha = it.second) }).toTypedArray()
    }
    if (size.width <= 0f || size.height <= 0f) return
    drawRect(Brush.verticalGradient(*stops(room / size.height)), blendMode = BlendMode.DstIn)
    drawRect(Brush.horizontalGradient(*stops(room / size.width)), blendMode = BlendMode.DstIn)
}

private fun DrawScope.inner(room: Dp): Rect {
    val r = room.toPx()
    return Rect(r, r, size.width - r, size.height - r)
}

/** Silk's sums, exactly the lab's (VoiceSilk.swift), so a picture can be held against the lab's. */
object SilkMath {
    enum class Lit { ABOVE, BELOW, THROUGH }

    class Sheet(
        val history: List<Double>,
        val rest: Double,
        val reach: Double,
        val span: Double,
        val waves: Double,
        val depth: Double,
        val phase: Double,
        val rise: Double,
        val fall: Double,
        val strength: Double,
        val lit: Lit,
        val lean: Triple<Double, Double, Double> = Triple(1.0, 1.0, 1.0),
    ) {
        fun heard(seconds: Double): Double {
            val place = maxOf(0.0, seconds / VoiceSignal.STEP)
            val index = place.toInt()
            if (index >= history.size - 1) return history.lastOrNull() ?: 0.0
            val part = place - index
            return history[index] * (1 - part) + history[index + 1] * part
        }

        fun amp(distance: Double, scale: Double = 1.0): Double {
            val x = distance / span
            if (x >= 1) return 0.0
            val envelope = (4 / (4 + (2 * x).pow(2))).pow(2) * (1 - x * x).pow(1.1)
            val ripple = 1 - depth * (0.5 - 0.5 * cos(2 * PI * waves * x - phase))
            return min(1.0, (rest + heard(x * reach)) * scale) * envelope * ripple
        }

        fun copy(span: Double, depth: Double) = Sheet(history, rest, reach, span, waves, depth, phase, rise, fall, strength, lit, lean)
    }

    fun mean(signal: VoiceSignal, pick: (VoiceFrame) -> Double): Double {
        val recent = signal.frames.take(5)
        return if (recent.isEmpty()) 0.0 else recent.sumOf(pick) / recent.size
    }

    fun smooth(values: List<Double>): List<Double> {
        val weights = doubleArrayOf(1.0, 2.0, 3.0, 2.0, 1.0)
        return values.indices.map { index ->
            var sum = 0.0
            var total = 0.0
            for ((offset, weight) in weights.withIndex()) {
                val at = index + offset - 2
                if (at !in values.indices) continue
                sum += values[at] * weight
                total += weight
            }
            sum / total
        }
    }

    fun steady(signal: VoiceSignal, release: Double, pick: (VoiceFrame) -> Double): List<Double> {
        val values = signal.frames.map { min(1.0, pick(it)) }.toMutableList()
        val keep = exp(-VoiceSignal.STEP / release)
        var held = 0.0
        for (index in values.indices.reversed()) {
            held = maxOf(values[index], held * keep)
            values[index] = held
        }
        return smooth(smooth(values))
    }

    const val REST = 0.05

    fun sheets(signal: VoiceSignal, calm: Boolean): List<Sheet> {
        val flow = if (calm) 0.6 else signal.travel * 7
        val count = VoiceSignal.LENGTH
        val body = if (calm) List(count) { 0.5 } else steady(signal, 0.26) { 0.75 * it.low + 0.3 * it.level }
        val tone = if (calm) List(count) { 0.34 } else steady(signal, 0.2) { 1.1 * it.mid }
        val edge = if (calm) List(count) { 0.16 } else steady(signal, 0.12) { 1.15 * it.high }
        return listOf(
            Sheet(body, REST, 0.5, 1.0, 1.0, 0.16, flow, 0.78, 0.92, 0.62, Lit.BELOW),
            Sheet(tone, REST * 0.5, 0.36, 0.8, 1.5, 0.3, 1.3 * flow + 1, 0.95, 0.55, 0.5, Lit.ABOVE, Triple(0.75, 0.92, 1.15)),
            Sheet(edge, 0.0, 0.22, 0.56, 2.5, 0.42, 1.9 * flow + 2, 0.62, 0.62, 0.6, Lit.THROUGH, Triple(1.15, 0.92, 0.7)),
        )
    }

    private fun line(rect: Rect, bottom: Boolean): Pair<Float, Double> =
        if (bottom) rect.bottom to rect.height.toDouble() else rect.center.y to rect.height / 2.0

    fun path(sheet: Sheet, rect: Rect, bottom: Boolean, scale: Double = 1.0, dy: Float = 0f): Path {
        val count = 72
        val (base, half) = line(rect, bottom)
        val path = Path()
        val tops = ArrayList<Offset>(count + 1)
        val bottoms = ArrayList<Offset>(count + 1)
        for (step in 0..count) {
            val u = step.toDouble() / count
            val amp = sheet.amp(abs(2 * u - 1), scale)
            val x = rect.left + u.toFloat() * rect.width
            tops += Offset(x, base - (half * amp * sheet.rise).toFloat() + dy)
            bottoms += Offset(x, base + (half * amp * sheet.fall).toFloat() + dy)
        }
        path.moveTo(tops[0].x, tops[0].y)
        for (p in tops.drop(1)) path.lineTo(p.x, p.y)
        for (p in bottoms.asReversed()) path.lineTo(p.x, p.y)
        path.close()
        return path
    }

    private val IVORY = Triple(0.957, 0.937, 0.906)
    private val SPLIT = listOf(Triple(1.0, 0.32, 0.22), Triple(0.25, 1.0, 0.5), Triple(0.3, 0.45, 1.0))
    private val SHIFT = floatArrayOf(-1f, 0f, 1f)

    /** Pearl: each colour of the split mixed half and half with ivory. */
    private fun pass(index: Int): Triple<Double, Double, Double> {
        val p = SPLIT[index]
        return Triple(p.first * 0.5 + IVORY.first * 0.5, p.second * 0.5 + IVORY.second * 0.5, p.third * 0.5 + IVORY.third * 0.5)
    }

    private fun color(c: Triple<Double, Double, Double>, alpha: Double) =
        Color(c.first.toFloat().coerceIn(0f, 1f), c.second.toFloat().coerceIn(0f, 1f), c.third.toFloat().coerceIn(0f, 1f), alpha.toFloat().coerceIn(0f, 1f))

    private val white = Triple(0.957, 0.937, 0.906)

    private fun shading(sheet: Sheet, rect: Rect, bottom: Boolean, c: Triple<Double, Double, Double>, strength: Double): Brush {
        val (base, half) = line(rect, bottom)
        val reach = (half * sheet.amp(0.0)).toFloat() + 1f
        val stops = when (sheet.lit) {
            Lit.ABOVE -> arrayOf(0f to color(c, strength), 0.35f to color(c, strength * 0.5), 1f to color(c, strength * 0.1))
            Lit.BELOW -> arrayOf(0f to color(c, strength * 0.14), 0.6f to color(c, strength * 0.55), 1f to color(c, strength))
            Lit.THROUGH -> arrayOf(0f to color(c, strength * 0.3), 0.5f to color(c, strength), 1f to color(c, strength * 0.3))
        }
        return Brush.verticalGradient(*stops, startY = base - reach, endY = base + reach)
    }

    /** On an edge only the side that rises from it is drawn. */
    private inline fun DrawScope.edge(rect: Rect, bottom: Boolean, block: DrawScope.() -> Unit) {
        if (bottom) clipRect(0f, 0f, size.width, rect.bottom) { block() } else block()
    }

    fun glow(scope: DrawScope, rect: Rect, sheets: List<Sheet>, bottom: Boolean) = scope.edge(rect, bottom) {
        sheets.forEachIndexed { index, sheet ->
            drawPath(path(sheet, rect, bottom, 1.3), color(pass(intArrayOf(1, 2, 0)[index]), 0.26 * sheet.strength), blendMode = BlendMode.Plus)
        }
    }

    fun veil(scope: DrawScope, rect: Rect, sheets: List<Sheet>, bottom: Boolean) = scope.edge(rect, bottom) {
        for (sheet in sheets) drawPath(path(sheet, rect, bottom, 1.2), color(white, 0.2 * sheet.strength), blendMode = BlendMode.Plus)
    }

    fun silk(scope: DrawScope, rect: Rect, sheets: List<Sheet>, bottom: Boolean) = scope.edge(rect, bottom) {
        val unit = (line(rect, bottom).second / 20).toFloat()
        for (sheet in sheets) {
            val spread = ((0.7 + 2.2 * sheet.amp(0.0)) * unit).toFloat()
            val lean = doubleArrayOf(sheet.lean.first, sheet.lean.second, sheet.lean.third)
            for (index in 0 until 3) {
                drawPath(path(sheet, rect, bottom, dy = SHIFT[index] * spread),
                    shading(sheet, rect, bottom, pass(index), min(1.0, sheet.strength * 0.6 * lean[index])), blendMode = BlendMode.Plus)
            }
        }
    }

    fun heart(scope: DrawScope, rect: Rect, sheets: List<Sheet>, bottom: Boolean) = scope.edge(rect, bottom) {
        val body = sheets.firstOrNull() ?: return@edge
        val heart = body.copy(span = 0.5, depth = 0.0)
        drawPath(path(heart, rect, bottom, if (bottom) 0.26 else 0.36), Color.White.copy(alpha = if (bottom) 0.5f else 0.88f))
    }
}
