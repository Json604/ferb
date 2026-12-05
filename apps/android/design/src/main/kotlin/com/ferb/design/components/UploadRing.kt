package com.ferb.design.components

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp

/**
 * A file of a message he sent, still going to the Mac (the owner, 2026-12-05: "Progress on the file only"): a thin ring
 * on the file's own tile says how far it is, with a small stop square in its middle; a tap stops the message ([onStop],
 * [stopLabel] for TalkBack, which reads [label] and the progress). Nothing is drawn under the message.
 * On a picture ([onPicture]; laid over the whole tile) the picture is shaded under a white ring; on a document's grey
 * tile (laid at its end) the ring is black on a disc of the tile's grey. iPhone: UploadRing.swift, the same.
 */
@Composable
fun UploadRing(fraction: Float, label: String, stopLabel: String, onStop: (() -> Unit)?, modifier: Modifier = Modifier, onPicture: Boolean = true) {
    val v by animateFloatAsState(fraction.coerceIn(0f, 1f),
        spring(dampingRatio = com.ferb.design.KitMotion.progress.dampingRatio, stiffness = com.ferb.design.KitMotion.progress.stiffness), label = "upload")
    val ink = if (onPicture) Color.White else Color.Black
    Box(
        modifier
            .then(if (onPicture) Modifier.clip(RoundedCornerShape(com.ferb.design.PhoneRadius.chip)).background(Color.Black.copy(alpha = 0.32f))
                  else Modifier.size(40.dp).background(com.ferb.design.PhoneTone.paperFill, CircleShape))
            .pressable(onStop, label = stopLabel)
            .semantics(mergeDescendants = true) {
                contentDescription = label
                progressBarRangeInfo = ProgressBarRangeInfo(v, 0f..1f)
            },
        contentAlignment = Alignment.Center,
    ) {
        Canvas(Modifier.size(if (onPicture) 30.dp else 26.dp)) {
            val w = 2.dp.toPx()
            val box = Size(size.width - w, size.height - w)
            val at = Offset(w / 2, w / 2)
            drawArc(ink.copy(alpha = if (onPicture) 0.35f else 0.14f), 0f, 360f, false, at, box, style = Stroke(w))
            drawArc(ink, -90f, 360f * v, false, at, box, style = Stroke(w, cap = StrokeCap.Round))
            val s = 8.dp.toPx()
            drawRoundRect(ink, Offset((size.width - s) / 2, (size.height - s) / 2), Size(s, s), CornerRadius(1.5.dp.toPx()))
        }
    }
}
