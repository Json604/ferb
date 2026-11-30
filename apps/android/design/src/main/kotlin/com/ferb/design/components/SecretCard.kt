package com.ferb.design.components

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import com.ferb.design.FerbIcons
import com.ferb.design.FerbType

/** A saved secret's card as the phone draws it (FERB.app's SecretCardView): kept back, shown, or why it couldn't. */
@Immutable
sealed interface SecretPhase {
    data object Kept : SecretPhase
    /** Shown until `untilMs` (the phone's clock): the value lives only in this card's memory while it shows. */
    data class Shown(val value: String, val untilMs: Long) : SecretPhase
    data class Failed(val why: String) : SecretPhase
}

/** How long a shown value stays before it is kept back again (FERB.app's `SecretCardView.showFor`). */
const val SECRET_SHOW_MS = 30_000L

/**
 * A saved secret the owner asked to see (owner 2026-11-29: shown after the phone's own lock, with "a circling line
 * depicting the timer to show it expires"): the name, where it is kept and Show; shown, the value with Copy and Hide
 * beside a ring that drains over 30 s with the seconds left. [now]: the phone's clock (a test's own for screenshots).
 */
@Composable
fun SecretCard(
    name: String,
    place: String?,
    phase: SecretPhase,
    now: Long,
    copied: Boolean = false,
    onShow: () -> Unit = {},
    onCopy: () -> Unit = {},
    onHide: () -> Unit = {},
    modifier: Modifier = Modifier,
) {
    val ink = CardInk.current()
    ResultSurface(modifier) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                CardMeta(FerbIcons.key, "Saved secret")
                PhoneText(name, 17f, FerbType.Semibold, ink.primary)
                when (phase) {
                    is SecretPhase.Shown -> {
                        androidx.compose.foundation.text.BasicText(phase.value,
                            style = FerbType.style(17f, FerbType.Semibold, ink.primary).copy(fontFamily = FontFamily.Monospace))
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            Pill(if (copied) "Copied" else "Copy", kind = PillKind.GREY, icon = if (copied) FerbIcons.check else FerbIcons.copy,
                                height = 36.dp, fill = false, onClick = onCopy)
                            Pill("Hide", kind = PillKind.GREY, height = 36.dp, fill = false, onClick = onHide)
                        }
                    }
                    else -> {
                        PhoneText(place?.let { "For $it · in your Mac's Keychain" } ?: "In your Mac's Keychain", 13.5f, color = ink.secondary)
                        if (phase is SecretPhase.Failed) PhoneText("Couldn't show it: ${phase.why}", 13.5f, color = ink.amberText)
                        Pill("Show", kind = PillKind.GREY, icon = FerbIcons.fingerprint, height = 36.dp, fill = false, onClick = onShow)
                    }
                }
            }
            if (phase is SecretPhase.Shown) {
                val left = (phase.untilMs - now).coerceAtLeast(0)
                val seconds = ((left + 999) / 1000).toInt()
                Box(Modifier.size(48.dp).semantics { contentDescription = "Hides in $seconds seconds" }, contentAlignment = Alignment.Center) {
                    val fraction = (left.toFloat() / SECRET_SHOW_MS).coerceIn(0f, 1f)
                    Canvas(Modifier.fillMaxSize()) {
                        val w = 3.5.dp.toPx()
                        val box = Size(size.width - w, size.height - w)
                        drawArc(ink.line, 0f, 360f, false, Offset(w / 2, w / 2), box, style = Stroke(w))
                        drawArc(ink.primary, -90f, 360f * fraction, false, Offset(w / 2, w / 2), box, style = Stroke(w, cap = StrokeCap.Round))
                    }
                    PhoneText("$seconds", 15f, FerbType.Semibold, ink.primary)
                }
            }
        }
    }
}
