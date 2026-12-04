package com.ferb.design

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.ContentDrawScope
import androidx.compose.ui.unit.dp

/**
 * The scroll bar every scrolling list shows (owner, 2026-12-04, APP-1175: "no scroller here, add it and anywhere
 * missing"): a thin rounded thumb at the right edge, there while the list moves and fading out a moment after, as the
 * system's own does. Put it before the list's own scroll in the modifier chain, so it is drawn over the viewport.
 */
fun Modifier.scrollbar(state: ScrollState, color: Color = Color.White.copy(alpha = 0.45f)): Modifier = composed {
    val shown by animateFloatAsState(if (state.isScrollInProgress) 1f else 0f,
        tween(if (state.isScrollInProgress) 120 else 600, delayMillis = if (state.isScrollInProgress) 0 else 500), label = "scrollbar")
    drawWithContent {
        drawContent()
        val max = state.maxValue
        if (shown == 0f || max <= 0 || max == Int.MAX_VALUE) return@drawWithContent
        val view = size.height
        thumb(view / (view + max), state.value.toFloat() / max, shown, color)
    }
}

fun Modifier.scrollbar(state: LazyListState, color: Color = Color.White.copy(alpha = 0.45f)): Modifier = composed {
    val shown by animateFloatAsState(if (state.isScrollInProgress) 1f else 0f,
        tween(if (state.isScrollInProgress) 120 else 600, delayMillis = if (state.isScrollInProgress) 0 else 500), label = "scrollbar")
    drawWithContent {
        drawContent()
        val info = state.layoutInfo
        val total = info.totalItemsCount
        val visible = info.visibleItemsInfo
        if (shown == 0f || total == 0 || visible.isEmpty() || visible.size >= total) return@drawWithContent
        val first = visible.first()
        val seen = (first.index + (-first.offset).toFloat() / first.size.coerceAtLeast(1)).coerceAtLeast(0f)
        val range = (total - visible.size).coerceAtLeast(1)
        thumb(visible.size.toFloat() / total, (seen / range).coerceIn(0f, 1f), shown, color)
    }
}

private fun ContentDrawScope.thumb(part: Float, at: Float, shown: Float, color: Color) {
    val width = 3.dp.toPx()
    val inset = 2.dp.toPx()
    val track = size.height - 2 * inset
    val height = (track * part.coerceIn(0f, 1f)).coerceAtLeast(28.dp.toPx()).coerceAtMost(track)
    val top = inset + (track - height) * at.coerceIn(0f, 1f)
    drawRoundRect(color.copy(alpha = color.alpha * shown), Offset(size.width - width - inset, top), Size(width, height),
        CornerRadius(width / 2, width / 2))
}

/** A column's own vertical scroll with the scroll bar over it. */
fun Modifier.verticalScrollWithBar(): Modifier = composed {
    val state = androidx.compose.foundation.rememberScrollState()
    scrollbar(state).then(Modifier.verticalScroll(state))
}
