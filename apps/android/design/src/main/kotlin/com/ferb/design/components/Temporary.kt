package com.ferb.design.components

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.ferb.design.FerbType
import com.ferb.design.Ink
import com.ferb.design.Phone
import kotlin.math.min

// NOT FROM THE LAB. The temporary chat (the owner, 2026-11-23: "the same small icon that turned it on turns it off", as
// ChatGPT's and Claude's apps): one chat the Mac holds in memory only, with no prior context. The same dashed bubble on
// FERB.app and both phones, in the chat tab's top bar beside the profile button. Words are the app's.

/** The temporary chat's switch for the top bar: [label] is "Temporary chat" while off, "End temporary chat" while on. */
data class TemporaryToggle(
    val on: Boolean,
    val label: String,
    val busy: Boolean = false,
    /** The folded bar's menu button's words (PHN-820): the app's "More". */
    val more: String = "More",
    /** The folded menu's second line under [label]: what a temporary chat does, or that it is on. */
    val detail: String? = null,
    val onClick: () -> Unit,
)

/**
 * The chat bubble as a path in a 22 by 22 box scaled to [box] (the iPhone's DashedBubbleShape, the same numbers): a body
 * 18 by 14 at (2, 2) with round corners of 6 (4 at the tail's side), and a tail from (11, 16) down to (5, 20.5) and back
 * to (6, 16).
 */
fun dashedBubblePath(box: Rect): Path {
    val s = min(box.width, box.height) / 22f
    val ox = box.left + (box.width - 22f * s) / 2f
    val oy = box.top + (box.height - 22f * s) / 2f
    fun x(v: Float) = ox + v * s
    fun y(v: Float) = oy + v * s
    val r = 6f * s
    val rt = 4f * s
    return Path().apply {
        moveTo(x(8f), y(2f))
        lineTo(x(14f), y(2f))
        // top right, bottom right
        arcTo(Rect(x(20f) - 2 * r, y(2f), x(20f), y(2f) + 2 * r), -90f, 90f, false)
        lineTo(x(20f), y(16f) - r)
        arcTo(Rect(x(20f) - 2 * r, y(16f) - 2 * r, x(20f), y(16f)), 0f, 90f, false)
        // the bottom edge to the tail, the tail, then on to the bottom left corner
        lineTo(x(11f), y(16f))
        lineTo(x(5f), y(20.5f))
        lineTo(x(6f), y(16f))
        arcTo(Rect(x(2f), y(16f) - 2 * rt, x(2f) + 2 * rt, y(16f)), 90f, 90f, false)
        lineTo(x(2f), y(2f) + r)
        arcTo(Rect(x(2f), y(2f), x(2f) + 2 * r, y(2f) + 2 * r), 180f, 90f, false)
        close()
    }
}

/** The bubble's dashes, in units of the 22 box (the iPhone's 2.6 and 2.2 at a 22 frame). */
private val DASH = floatArrayOf(2.6f, 2.2f)

private fun DrawScope.dashedBubble(ink: Color, fill: Color?, width: Float, dash: FloatArray = DASH) {
    val path = dashedBubblePath(Rect(Offset.Zero, size))
    val unit = min(size.width, size.height) / 22f
    if (fill != null) drawPath(path, fill)
    drawPath(path, ink, style = Stroke(width * unit, cap = StrokeCap.Round, join = StrokeJoin.Round,
        pathEffect = PathEffect.dashPathEffect(floatArrayOf(dash[0] * unit, dash[1] * unit))))
}

/**
 * The temporary chat's dashed bubble (the lab's DashedBubble, PHN-819): a 20 by 16 bubble with round corners of 7 (2 at
 * its lower left, where a bubble's tail would be), drawn in dashes of 3 and 3.2 with a 1.6 line; white while off, black
 * (on the white button) while on. [size] is the box it is centred in.
 */
@Composable
fun DashedBubble(on: Boolean, size: Dp = 22.dp, modifier: Modifier = Modifier, ink: Color? = null) {
    Canvas(modifier.size(size)) {
        val k = this.size.minDimension / 22f
        val w = 20f * k
        val h = 16f * k
        val line = 1.6f * k
        val left = (this.size.width - w) / 2 + line / 2
        val top = (this.size.height - h) / 2 + line / 2
        val r = 7f * k - line / 2
        val tail = 2f * k - line / 2
        val rect = androidx.compose.ui.geometry.RoundRect(
            left, top, left + w - line, top + h - line,
            topLeftCornerRadius = androidx.compose.ui.geometry.CornerRadius(r), topRightCornerRadius = androidx.compose.ui.geometry.CornerRadius(r),
            bottomRightCornerRadius = androidx.compose.ui.geometry.CornerRadius(r), bottomLeftCornerRadius = androidx.compose.ui.geometry.CornerRadius(tail),
        )
        val path = Path().apply { addRoundRect(rect) }
        drawPath(path, ink ?: if (on) Ink.black else Ink.white, style = Stroke(line, cap = StrokeCap.Round,
            pathEffect = PathEffect.dashPathEffect(floatArrayOf(3f * k, 3.2f * k))))
    }
}

/**
 * The switch itself (the top bar exhibit's temporary button): a 48 round on FERB's surface with the dashed bubble in
 * white; on, the round turns white and the bubble black, as the chosen tab's pill; while a temporary chat starts or ends
 * the spinner takes the bubble's place.
 */
@Composable
fun TemporaryButton(t: TemporaryToggle, modifier: Modifier = Modifier) {
    Box(
        modifier
            .pressable(if (t.busy) null else t.onClick, role = Role.Button, label = t.label)
            .semantics { contentDescription = t.label; selected = t.on }
            .size(Phone.profileButton)
            .background(if (t.on) Ink.white else com.ferb.design.LocalFerb.current, CircleShape),
        contentAlignment = Alignment.Center,
    ) {
        if (t.busy) Spinner(16.dp, if (t.on) Ink.black else Ink.white) else DashedBubble(t.on)
    }
}

/** The line at the top of a temporary chat: what it is, on the black capsule of the app's status line. */
@Composable
fun TemporaryBanner(text: String, modifier: Modifier = Modifier) {
    Box(modifier.fillMaxWidth().padding(horizontal = 16.dp), contentAlignment = Alignment.Center) {
        Row(
            Modifier.background(com.ferb.design.LocalFerb.current, RoundedCornerShape(17.dp)).padding(start = 12.dp, end = 14.dp, top = 9.dp, bottom = 9.dp)
                .semantics(mergeDescendants = true) { },
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            DashedBubble(false, 16.dp)
            PhoneText(text, com.ferb.design.PhoneInk.STATUS, Ink.white, lineSpacing = 1f)
        }
    }
}

/** An empty temporary chat: one quiet line where the conversation will be. */
@Composable
fun TemporaryEmpty(text: String, modifier: Modifier = Modifier) {
    val ink = LocalSkyInk.current
    Box(modifier.fillMaxWidth().padding(horizontal = 40.dp), contentAlignment = Alignment.Center) {
        PhoneText(text, com.ferb.design.PhoneInk.BODY, ink.dim, align = TextAlign.Center)
    }
}
