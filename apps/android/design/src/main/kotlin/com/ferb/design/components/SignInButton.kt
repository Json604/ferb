package com.ferb.design.components

import androidx.compose.animation.AnimatedContent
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
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.BasicText
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.ferb.design.FerbType
import com.ferb.design.KitMotion
import com.ferb.design.PhoneInk
import com.ferb.design.PhoneMetric

/** Who a sign-in button signs in with (kb APP-1140). */
enum class SignInProvider { GOOGLE, APPLE }

/**
 * "Continue with Google" / "Continue with Apple" (the redesign's phone.signin, Kit+Phone.swift `MarkPill`): FERB's
 * black pill, 52 high, with a plain mark drawn in the button's own ink 10 before its words ([GoogleMark], [AppleMark]:
 * neutral stand-ins, not the brands' artwork; the lab's departs note, built under APP-1192). It sinks under the finger
 * and, while its work is under way, says so in its own words with the spinner after them ([phase]); done, the tick and
 * its words. The marks are decorative: the button says only its words.
 */
@Composable
fun SignInButton(
    provider: SignInProvider,
    title: String,
    modifier: Modifier = Modifier,
    height: Dp = PhoneMetric.pill,
    phase: ActionPhase = ActionPhase.Idle,
    onClick: (() -> Unit)? = {},
) {
    val ink = Color.White
    Box(
        modifier.fillMaxWidth().pressable(if (phase is ActionPhase.Idle) onClick else null).heightIn(min = height)
            .background(Color.Black, CircleShape).padding(horizontal = 20.dp).semantics(mergeDescendants = true) {},
        contentAlignment = Alignment.Center,
    ) {
        AnimatedContent(
            phase,
            transitionSpec = {
                (fadeIn(KitMotion.quick()) + scaleIn(KitMotion.quick(), initialScale = 0.86f)) togetherWith
                    (fadeOut(KitMotion.quick()) + scaleOut(KitMotion.quick(), targetScale = 0.86f))
            },
            contentAlignment = Alignment.Center, label = "sign-in phase",
        ) { p ->
            when (p) {
                ActionPhase.Idle -> Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.size(22.dp), contentAlignment = Alignment.Center) {
                        when (provider) {
                            SignInProvider.GOOGLE -> GoogleMark(ink)
                            SignInProvider.APPLE -> AppleMark(ink, Modifier.size(22.dp))
                        }
                    }
                    PhoneText(title, PhoneInk.STRONG, ink, maxLines = 1)
                }
                is ActionPhase.Working -> Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                    PhoneText(p.words, PhoneInk.STRONG, ink, maxLines = 1, modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite })
                    Spinner(14.dp, ink)
                }
                is ActionPhase.Done -> Row(horizontalArrangement = Arrangement.spacedBy(7.dp), verticalAlignment = Alignment.CenterVertically) {
                    Tick(14.dp, ink)
                    PhoneText(p.words, PhoneInk.STRONG, ink, maxLines = 1)
                }
                is ActionPhase.Failed -> PhoneText(p.words, PhoneInk.STRONG, ink, maxLines = 1)
            }
        }
    }
}

/** Kit+Phone.swift `GoogleMark`: a plain G, 19 bold, in the button's own ink. Not Google's artwork. */
@Composable
fun GoogleMark(ink: Color) {
    BasicText("G", style = FerbType.style(19f, FerbType.Bold, ink))
}

/** Kit+Phone.swift `AppleMark`: a plain apple, a whole fruit with a leaf, in the button's ink. Not Apple's artwork. */
@Composable
fun AppleMark(ink: Color, modifier: Modifier = Modifier) {
    Canvas(modifier.padding(1.dp)) {
        val w = size.width
        val h = size.height
        fun p(x: Float, y: Float) = Offset(x * w, y * h)
        val path = Path().apply {
            p(0.5f, 0.34f).let { moveTo(it.x, it.y) }
            cubic(p(0.30f, 0.22f), p(0.06f, 0.32f), p(0.08f, 0.58f))
            cubic(p(0.10f, 0.82f), p(0.22f, 0.98f), p(0.32f, 0.98f))
            cubic(p(0.40f, 0.98f), p(0.44f, 0.94f), p(0.5f, 0.94f))
            cubic(p(0.56f, 0.94f), p(0.60f, 0.98f), p(0.68f, 0.98f))
            cubic(p(0.78f, 0.98f), p(0.90f, 0.82f), p(0.92f, 0.58f))
            cubic(p(0.94f, 0.32f), p(0.70f, 0.22f), p(0.5f, 0.34f))
            close()
            p(0.52f, 0.28f).let { moveTo(it.x, it.y) }
            quad(p(0.56f, 0.06f), p(0.78f, 0.02f))
            quad(p(0.76f, 0.24f), p(0.52f, 0.28f))
            close()
        }
        drawPath(path, ink)
    }
}

private fun Path.cubic(a: Offset, b: Offset, to: Offset) = cubicTo(a.x, a.y, b.x, b.y, to.x, to.y)
private fun Path.quad(c: Offset, to: Offset) = quadraticTo(c.x, c.y, to.x, to.y)
