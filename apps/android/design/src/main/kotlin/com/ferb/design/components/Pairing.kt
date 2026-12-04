package com.ferb.design.components

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.sizeIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicText
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.animation.core.animateFloat
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.ferb.design.FerbIcon
import com.ferb.design.FerbIcons
import com.ferb.design.FerbType
import com.ferb.design.Ink
import com.ferb.design.Phone

/**
 * MobileScreens.swift LinkPicture.Kind, with the redesign's two (phonemore.mac): [CONNECTING] travels a light along the
 * way; [OFFLINE] keeps the Mac he paired, dimmed, with an amber mark (never [SEARCH]'s dashed "not paired yet").
 */
enum class LinkKind { DIRECT, RELAY, OWN_RELAY, SEARCH, CONNECTING, OFFLINE }

/**
 * MobileScreens.swift LinkPicture: the phone and the Mac side by side, joined by a still line of dots (through the
 * relay's cloud when there is one), with the Mac's name and how it is reached underneath. Nothing moves.
 */
@Composable
fun LinkPicture(kind: LinkKind, macName: String = "MacBook Pro", modifier: Modifier = Modifier, status: String? = null, name: String? = null,
                working: Boolean = false, compact: Boolean = false) {
    val sky = LocalSkyInk.current
    // compact (the lab's, while a card sits on the Mac tab): smaller discs, four dots, the name as a strong line
    val dots = if (compact) 4 else 6
    val macSize = if (compact) 52.dp else 76.dp
    val ink = sky.low
    // [status] and [name] let the app say what the lab's three pictures don't (your own relay, a Mac that can't be reached)
    val status = status ?: when (kind) {
        LinkKind.SEARCH -> "Not paired yet"
        LinkKind.RELAY -> "Through the shared relay"
        LinkKind.OWN_RELAY -> "Through your own relay"
        LinkKind.DIRECT -> "Connected directly"
        LinkKind.CONNECTING -> "Connecting to your Mac…"
        LinkKind.OFFLINE -> "Can’t reach your Mac"
    }
    val name = name ?: if (kind == LinkKind.SEARCH) "Your Mac" else macName
    Column(
        modifier.fillMaxWidth().semantics(mergeDescendants = true) { contentDescription = "$name, $status" },
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(if (compact) 8.dp else 18.dp),
    ) {
        Row(horizontalArrangement = Arrangement.spacedBy(if (compact) 10.dp else 14.dp), verticalAlignment = Alignment.CenterVertically) {
            Disc(FerbIcons.phone, if (compact) 40.dp else 58.dp, white = false)
            // while it connects one dot travels along the way (a loader, never an error, PHN-750; the iPhone's the same)
            when {
                kind == LinkKind.CONNECTING || (working && kind != LinkKind.RELAY && kind != LinkKind.OWN_RELAY) -> TravellingDots(dots, ink)
                kind == LinkKind.OFFLINE -> Dots(dots, ink.copy(alpha = 0.25f))
                else -> Dots(if (kind == LinkKind.RELAY || kind == LinkKind.OWN_RELAY) dots / 2 else dots, ink)
            }
            // the relay in the way: the shared relay's cloud, or the server of his own (the redesign's phonemore.mac)
            if (kind == LinkKind.RELAY || kind == LinkKind.OWN_RELAY) {
                Box(Modifier.size(if (compact) 30.dp else 38.dp).background(Ink.black, CircleShape), contentAlignment = Alignment.Center) {
                    FerbIcon(if (kind == LinkKind.OWN_RELAY) FerbIcons.server else FerbIcons.cloud, if (compact) 13f else 15f, Ink.white)
                }
                Dots(dots / 2, ink)
            }
            if (kind == LinkKind.SEARCH) {
                Box(Modifier.size(76.dp), contentAlignment = Alignment.Center) {
                    Canvas(Modifier.fillMaxSize()) {
                        val w = 1.5.dp.toPx()
                        drawCircle(ink, radius = size.minDimension / 2 - w / 2,
                            style = Stroke(w, pathEffect = PathEffect.dashPathEffect(floatArrayOf(4.dp.toPx(), 5.dp.toPx()))))
                    }
                    FerbIcon(FerbIcons.laptop, 26f, ink)
                }
            } else if (kind == LinkKind.OFFLINE) {
                Box(Modifier.size(macSize)) {
                    Box(Modifier.size(macSize).background(Ink.white.copy(alpha = 0.55f), CircleShape), contentAlignment = Alignment.Center) {
                        FerbIcon(FerbIcons.laptop, if (compact) 21f else 30f, Ink.black.copy(alpha = 0.45f))
                    }
                    Box(Modifier.align(Alignment.TopEnd).size(27.dp).background(com.ferb.design.LocalFerb.current, CircleShape).padding(2.5.dp)
                        .background(com.ferb.design.PhoneTone.amber, CircleShape), contentAlignment = Alignment.Center) {
                        BasicText("!", style = FerbType.style(13f, androidx.compose.ui.text.font.FontWeight.Black, Ink.black))
                    }
                }
            } else {
                Disc(FerbIcons.laptop, macSize, white = true)
            }
        }
        // the Mac's name as a card's headline, how it is reached in the sky's quieter ink, the spinner while it connects
        Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(4.dp)) {
            PhoneText(name, if (compact) com.ferb.design.PhoneInk.STRONG else com.ferb.design.PhoneInk.HEADING, ink)
            Row(horizontalArrangement = Arrangement.spacedBy(7.dp), verticalAlignment = Alignment.CenterVertically) {
                PhoneText(status, com.ferb.design.PhoneInk.NOTE, sky.dim, align = TextAlign.Center)
                if (working) Spinner(12.dp, sky.dim)
            }
        }
    }
}

/**
 * The way while it connects (the redesign's phonemore.mac, the iPhone's LinkPicture): the dots at a third, one lit, the
 * light moving one dot every 0.22 s with two still beats at the end of each pass. Still (all at a third) with motion
 * reduced.
 */
@Composable
private fun TravellingDots(count: Int, color: Color) {
    val lit = if (com.ferb.design.rememberReducedMotion()) null else {
        val t = androidx.compose.animation.core.rememberInfiniteTransition(label = "way")
        t.animateFloat(0f, (count + 2).toFloat(), androidx.compose.animation.core.infiniteRepeatable(
            androidx.compose.animation.core.tween((count + 2) * 220, easing = androidx.compose.animation.core.LinearEasing)), label = "lit")
    }
    Row(horizontalArrangement = Arrangement.spacedBy(7.dp)) {
        for (i in 0 until count) {
            Box(Modifier.size(5.dp).graphicsLayer { alpha = run { if (lit != null && lit.value.toInt() - 1 == i) 1f else 0.35f } }.background(color, CircleShape))
        }
    }
}

@Composable
private fun Dots(count: Int, color: Color) {
    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        repeat(count) { Box(Modifier.size(4.dp).background(color, CircleShape)) }
    }
}

@Composable
private fun Disc(icon: ImageVector, size: Dp, white: Boolean) {
    Box(Modifier.size(size).background(if (white) Ink.white else com.ferb.design.LocalFerb.current, CircleShape), contentAlignment = Alignment.Center) {
        FerbIcon(icon, size.value * 0.4f, if (white) Ink.black else Ink.white)
    }
}

/**
 * MobileScreens.swift CodesPage: the code both screens show, as three pairs of digits in grey squares (the six
 * digits of PHN-142's pairing). Fixed-width digits so the pairs line up.
 */
@Composable
fun PairingCode(code: String, modifier: Modifier = Modifier, onFerb: Boolean = false) {
    val pairs = code.filter(Char::isDigit).chunked(2)
    Row(
        modifier.fillMaxWidth().semantics(mergeDescendants = true) { contentDescription = "Code ${code.toList().joinToString(" ")}" },
        horizontalArrangement = Arrangement.spacedBy(10.dp, Alignment.CenterHorizontally),
    ) {
        for (pair in pairs) {
            Box(
                Modifier.sizeIn(minWidth = Phone.codeBox, minHeight = Phone.codeBox)
                    .background(if (onFerb) com.ferb.design.PhoneTone.ferbFill else Ink.fill, RoundedCornerShape(Phone.codeCorner)),
                contentAlignment = Alignment.Center,
            ) {
                BasicText(
                    pair,
                    style = FerbType.style(42f, FerbType.Semibold, if (onFerb) Ink.white else Ink.black).copy(fontFeatureSettings = "tnum", textAlign = TextAlign.Center),
                )
            }
        }
    }
}

/** MobileScreens.swift PairPage.step: a numbered step. */
@Composable
fun PairStep(number: Int, text: String) {
    Row(Modifier.semantics(mergeDescendants = true) {}, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Box(Modifier.size(26.dp).background(Ink.fill, CircleShape), contentAlignment = Alignment.Center) {
            PhoneText("$number", 13f, FerbType.Bold)
        }
        PhoneText(text, 15.5f, lineSpacing = 2f, modifier = Modifier.padding(top = 2.dp))
    }
}

/** MobileScreens.swift PairPage.action: a small labelled way out under the main button. */
@Composable
fun PairAction(icon: ImageVector, title: String, modifier: Modifier = Modifier, onClick: (() -> Unit)? = {}) {
    Column(modifier.pressable(onClick).padding(vertical = 4.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
        FerbIcon(icon, 20f, Ink.black)
        PhoneText(title, 13.5f, FerbType.Medium, Ink.detail, maxLines = 1)
    }
}

/**
 * The QR scanner's frame. NOT drawn by the glass lab (its Pair page only has "Scan the code"); built from the lab's
 * own pieces (a white card of 28 corners, an Ink.fill well of 24 corners, black corner marks in the Mark's 2.5 line)
 * until the lab draws one. [preview] is where the camera's picture goes: the well clips it to its own rounded square,
 * so a picture of any size or aspect stays inside (kb PHN-618). With [live] (a camera picture under them) the corner
 * marks are white on a soft dark edge, readable on a dark room and on the Mac's white screen alike.
 */
@Composable
fun QrFrame(
    modifier: Modifier = Modifier,
    hint: String = "Point your phone at the code on your Mac.",
    live: Boolean = false,
    preview: @Composable () -> Unit = {},
) {
    Card(modifier, padding = 16.dp) {
        val well = RoundedCornerShape(Phone.codeCorner)
        Box(
            Modifier.fillMaxWidth().aspectRatio(1f).clip(well).background(Ink.fill, well)
                .semantics { contentDescription = "Camera view for the pairing code" },
            contentAlignment = Alignment.Center,
        ) {
            preview()
            Canvas(Modifier.fillMaxSize().padding(28.dp)) {
                val len = size.minDimension * 0.18f
                val w = 4.dp.toPx()
                val r = 10.dp.toPx()
                val stroke = Stroke(w, cap = StrokeCap.Round, join = StrokeJoin.Round)
                fun corner(x: Float, y: Float, dx: Float, dy: Float) {
                    val p = Path().apply {
                        moveTo(x, y + dy * len)
                        lineTo(x, y + dy * r)
                        quadraticTo(x, y, x + dx * r, y)
                        lineTo(x + dx * len, y)
                    }
                    if (live) {
                        drawPath(p, Color.Black.copy(alpha = 0.35f), style = Stroke(w + 3.dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round))
                        drawPath(p, Ink.white, style = stroke)
                    } else {
                        drawPath(p, Ink.black, style = stroke)
                    }
                }
                corner(0f, 0f, 1f, 1f)
                corner(size.width, 0f, -1f, 1f)
                corner(0f, size.height, 1f, -1f)
                corner(size.width, size.height, -1f, -1f)
            }
        }
        PhoneText(hint, 14f, color = Ink.detail, modifier = Modifier.padding(start = 4.dp, end = 4.dp, top = 12.dp))
    }
}
