package com.ferb.design.components

import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.ferb.design.LocalFerb
import com.ferb.design.PhoneInk
import com.ferb.design.PhoneRadius
import com.ferb.design.PhoneTone
import com.ferb.design.rememberReducedMotion

// The redesign's phone pieces for the Tasks tab, Files, the Mac tab and the full-screen pages
// (~/Desktop/ferb-ui-redesign Sources/ExhibitsPhoneMore/Kit+PhoneMore.swift, Files.swift), with the lab's numbers.

/**
 * The count as a shape on white (the lab's PaperStepTrack): one piece per step; done black, the working one amber and
 * breathing between 0.45 and 1 (still under reduced motion), the rest grey; [skipped] from that index on are grey too.
 */
@Composable
fun PaperStepTrack(done: Int, total: Int, working: Boolean, modifier: Modifier = Modifier, failed: Int? = null) {
    val reduced = rememberReducedMotion()
    val low: androidx.compose.runtime.State<Float>? = if (!working || reduced) null else
        rememberInfiniteTransition(label = "track").animateFloat(1f, 0.45f,
            infiniteRepeatable(tween(800, easing = FastOutSlowInEasing),
                RepeatMode.Reverse), label = "piece")
    Row(modifier, horizontalArrangement = Arrangement.spacedBy(3.dp)) {
        for (i in 0 until total) {
            val run = working && i == done
            Box(Modifier.weight(1f).height(4.dp)
                .then(if (run && low != null) Modifier.graphicsLayer { alpha = low.value } else Modifier)
                .background(when {
                    i < done -> PhoneTone.onPaper
                    i == failed -> PhoneTone.red
                    run -> PhoneTone.amber
                    else -> PhoneTone.switchOff
                }, CircleShape))
        }
    }
}

/** The lab's LampDot(breathing: true) with no glow: down to 0.86 and 0.72 and back every 0.9 s; still under reduced motion. */
@Composable
fun BreathingDot(color: Color, size: Dp) {
    val reduced = rememberReducedMotion()
    val t: androidx.compose.runtime.State<Float>? = if (reduced) null else
        rememberInfiniteTransition(label = "lamp").animateFloat(0f, 1f,
            infiniteRepeatable(tween(900, easing = FastOutSlowInEasing),
                RepeatMode.Reverse), label = "breath")
    Box(Modifier.size(size).graphicsLayer {
        val v = t?.value ?: 0f
        scaleX = 1f - 0.14f * v; scaleY = scaleX; alpha = 1f - 0.28f * v
    }.background(color, CircleShape))
}

/** Calm words with the spinner after them, on white (the lab's PaperLoader). */
@Composable
fun PaperLoader(words: String, modifier: Modifier = Modifier) {
    Row(modifier, horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        PhoneText(words, PhoneInk.NOTE, PhoneTone.onPaperDim)
        Spinner(13.dp, PhoneTone.onPaperDim)
    }
}

/** Calm words with the spinner after them, straight on the sky (the lab's SkyLoader). */
@Composable
fun SkyLoader(words: String, modifier: Modifier = Modifier) {
    val ink = LocalSkyInk.current
    Row(modifier, horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        PhoneText(words, PhoneInk.LABEL, ink.dim)
        Spinner(13.dp, ink.dim)
    }
}

/**
 * Something went wrong, said where it happened on white (the lab's PaperProblem): red words on a faint red wash, the
 * way on (a grey pill 40 high) under them.
 */
@Composable
fun PaperProblem(words: String, modifier: Modifier = Modifier, action: String? = null, phase: ActionPhase = ActionPhase.Idle, onAction: (() -> Unit)? = null) {
    Column(modifier.fillMaxWidth().background(PhoneTone.red.copy(alpha = 0.07f), RoundedCornerShape(PhoneRadius.chip))
        .padding(horizontal = 14.dp, vertical = 12.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        // said as it happens to a screen reader (and-sheets' rule)
        PhoneText(words, PhoneInk.NOTE, PhoneTone.red, Modifier.semantics { liveRegion = androidx.compose.ui.semantics.LiveRegionMode.Polite })
        if (action != null) Pill(action, kind = PillKind.GREY, height = 40.dp, phase = phase, onClick = onAction, fill = false)
    }
}

/** A small line straight on the sky under a list (the lab's SkyFootnote: "Showing the first 40 of 212."). */
@Composable
fun SkyFootnote(words: String, modifier: Modifier = Modifier) {
    PhoneText(words, PhoneInk.NOTE, LocalSkyInk.current.dim, modifier.padding(horizontal = 8.dp).padding(top = 2.dp))
}

/**
 * A note under a page's head on FERB's surface (the lab's SkyNote in Files.swift): full width, the amber dot with its
 * glow leading the words when it wants attention (its words then amber), else the words in FERB's dim white.
 */
@Composable
fun FerbNote(words: String, modifier: Modifier = Modifier, attention: Boolean = false) {
    Row(modifier.fillMaxWidth().background(LocalFerb.current, RoundedCornerShape(PhoneRadius.chip + 4.dp)).padding(horizontal = 14.dp, vertical = 10.dp),
        horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        if (attention) LampDot(PhoneTone.amber, 7.dp, Modifier.padding(top = 6.dp))
        PhoneText(words, PhoneInk.NOTE, if (attention) PhoneTone.amber else PhoneTone.onFerbDim, Modifier.weight(1f))
    }
}

/** The dark pages' well colour (Watch live, the camera): 0x1C1C1E. */
val DarkWell = Color(0xFF1C1C1E)

/**
 * The title of a dark page and its close button (the lab's DarkHead): the title in 28 semibold white, an optional
 * line under it in white at 55 %, the × in a 40 circle of white at 16 %.
 */
@Composable
fun DarkHead(title: String, onClose: (() -> Unit)?, modifier: Modifier = Modifier, detail: String? = null, closeLabel: String = "Close") {
    Row(modifier.fillMaxWidth().padding(horizontal = 20.dp).padding(top = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f).androidxSemanticsHeading(), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            PhoneText(title, PhoneInk.TITLE, Color.White)
            if (detail != null) PhoneText(detail, PhoneInk.NOTE, Color.White.copy(alpha = 0.55f))
        }
        if (onClose != null) Box(Modifier.pressable(onClose, label = closeLabel).size(40.dp).background(Color.White.copy(alpha = 0.16f), CircleShape),
            contentAlignment = Alignment.Center) {
            com.ferb.design.FerbIcon(com.ferb.design.FerbIcons.close, 15f, Color.White)
        }
    }
}

private fun Modifier.androidxSemanticsHeading(): Modifier = this.then(Modifier.semantics { heading() })

/** A quiet button on a dark page (the lab's DarkPill): white words on white at 16 %, 48 high, the whole width. */
@Composable
fun DarkPill(title: String, modifier: Modifier = Modifier, icon: androidx.compose.ui.graphics.vector.ImageVector? = null,
             phase: ActionPhase = ActionPhase.Idle, onClick: (() -> Unit)? = null) {
    Box(modifier.fillMaxWidth().pressable(if (phase is ActionPhase.Working) null else onClick, label = title).heightIn(min = 48.dp)
        .background(Color.White.copy(alpha = 0.16f), CircleShape).padding(horizontal = 20.dp, vertical = 6.dp)
        .semantics(mergeDescendants = true) {}, contentAlignment = Alignment.Center) {
        PhaseLabel(title, phase, PhoneInk.STRONG, Color.White, icon = icon, iconPoints = 15f, spinner = 14.dp)
    }
}

/** Words in the middle of a dark picture well (the lab's WellWords): a calm symbol over them, or the spinner after them. */
@Composable
fun WellWords(words: String, modifier: Modifier = Modifier, spinner: Boolean = false, symbol: androidx.compose.ui.graphics.vector.ImageVector? = null) {
    Column(modifier.padding(24.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp)) {
        if (symbol != null) com.ferb.design.FerbIcon(symbol, 26f, Color.White.copy(alpha = 0.6f))
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
            PhoneText(words, PhoneInk.BODY, Color.White.copy(alpha = 0.7f), Modifier.weight(1f, fill = false).semantics { liveRegion = LiveRegionMode.Polite },
                align = androidx.compose.ui.text.style.TextAlign.Center)
            if (spinner) Spinner(13.dp, Color.White.copy(alpha = 0.7f))
        }
    }
}

/** A folder on white (the lab's PhoneFolderIcon): the filled folder in black, 20 in a 26 square. */
@Composable
fun PhoneFolderIcon(modifier: Modifier = Modifier, size: Dp = 26.dp) {
    Box(modifier.size(size), contentAlignment = Alignment.Center) {
        com.ferb.design.FerbIcon(com.ferb.design.FerbIcons.folderFill, size.value * 0.78f, PhoneTone.onPaper)
    }
}

/** A file's row shape while its list is on the way (the lab's skeletonFile): a page's outline and two lines, 60 high. */
@Composable
fun SkeletonFileRow(title: Dp, line: Dp, modifier: Modifier = Modifier) {
    Row(modifier.fillMaxWidth().heightIn(min = 60.dp), horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(26.dp), contentAlignment = Alignment.Center) {
            Box(Modifier.width(21.dp).height(26.dp).background(PhoneTone.paperFill, RoundedCornerShape(4.dp)))
        }
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            PhoneSkeleton(width = title, height = 13.dp, onPaper = true)
            PhoneSkeleton(width = line, height = 11.dp, onPaper = true)
        }
    }
}

/** How a transfer's bar looks (the lab's BarLook). */
enum class BarLook { RUNNING, PAUSED, FAILED, DONE }

/** A measured amount on white (the lab's PaperBar): it glides to each new value, greys when paused, turns red when it failed. */
@Composable
fun PaperBar(value: Float, look: BarLook, modifier: Modifier = Modifier, height: Dp = 6.dp) {
    val v by androidx.compose.animation.core.animateFloatAsState(value.coerceIn(0f, 1f), label = "bar")
    val fill by androidx.compose.animation.animateColorAsState(when (look) {
        BarLook.RUNNING, BarLook.DONE -> PhoneTone.onPaper
        BarLook.PAUSED -> PhoneTone.chevron
        BarLook.FAILED -> PhoneTone.red
    }, label = "bar-look")
    androidx.compose.foundation.layout.BoxWithConstraints(modifier.fillMaxWidth().height(height).background(PhoneTone.paperLine, CircleShape)) {
        Box(Modifier.width(maxOf(height, maxWidth * v)).height(height).background(fill, CircleShape))
    }
}

/** A white list card (the lab's PaperList): 16 in at the sides, 2 at the top and foot, the card's radius. */
@Composable
fun PaperList(modifier: Modifier = Modifier, content: @Composable androidx.compose.foundation.layout.ColumnScope.() -> Unit) {
    Column(modifier.fillMaxWidth().background(PhoneTone.paper, RoundedCornerShape(PhoneRadius.card)).padding(horizontal = 16.dp, vertical = 2.dp), content = content)
}

/** The line between a PaperList's rows (the lab's PaperLine), [inset] in from the leading edge. */
@Composable
fun PaperLine(inset: Dp = 40.dp) {
    Box(Modifier.padding(start = inset).fillMaxWidth().height(1.dp).background(PhoneTone.paperLine))
}

/**
 * A row whose words wrap (the lab's WrapRow): a 17 symbol in 26, 14 to the words (strong title, note detail), the
 * trailing thing (a chevron unless given), 8 above and below, at least 56 high.
 */
@Composable
fun WrapRow(
    title: String,
    modifier: Modifier = Modifier,
    detail: String? = null,
    icon: androidx.compose.ui.graphics.vector.ImageVector? = null,
    danger: Boolean = false,
    onClick: (() -> Unit)? = null,
    trailing: (@Composable () -> Unit)? = { com.ferb.design.FerbIcon(com.ferb.design.FerbIcons.chevronRight, 13f, PhoneTone.chevron) },
) {
    Row(modifier.fillMaxWidth().pressable(onClick, label = title).semantics(mergeDescendants = true) {}.heightIn(min = 56.dp).padding(vertical = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.CenterVertically) {
        if (icon != null) Box(Modifier.width(26.dp), contentAlignment = Alignment.Center) {
            com.ferb.design.FerbIcon(icon, 17f, if (danger) PhoneTone.red else PhoneTone.onPaper)
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            PhoneText(title, PhoneInk.STRONG, if (danger) PhoneTone.red else PhoneTone.onPaper)
            if (detail != null) PhoneText(detail, PhoneInk.NOTE, PhoneTone.onPaperDim)
        }
        if (trailing != null) Box(Modifier.padding(start = 0.dp)) { trailing() }
    }
}
