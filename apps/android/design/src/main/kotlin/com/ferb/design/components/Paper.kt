package com.ferb.design.components

import android.os.Build
import android.view.HapticFeedbackConstants
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.ferb.design.FerbIcon
import com.ferb.design.FerbIcons
import com.ferb.design.FerbType
import com.ferb.design.KitMotion
import com.ferb.design.PhoneInk
import com.ferb.design.PhoneRadius
import com.ferb.design.PhoneTone
import com.ferb.design.scrollbar

// The redesign's sheet pieces on white (~/Desktop/ferb-ui-redesign Sources/ExhibitsPhoneMore/Kit+PhoneMore.swift):
// PaperSheet, WrapRow, SwitchRow, RowStack, PaperLine, PaperProblem, PaperSaved, PaperLoader, PaperWell, SheetWords,
// PaperField, ConfirmSheet and LongSheet, with the lab's numbers (points are dp).

/**
 * Kit+PhoneMore.swift `PaperSheet`: the sheet ([Sheet]) with its title in the title role and everything in it 16 apart.
 * [topRoom] keeps the top bar in sight when the sheet is tall ([LongSheet]).
 */
@Composable
fun PaperSheet(
    title: String?,
    bottomInset: Dp,
    onDismiss: (() -> Unit)?,
    modifier: Modifier = Modifier,
    lift: Dp = 0.dp,
    topRoom: Dp = 0.dp,
    content: @Composable ColumnScope.() -> Unit,
) {
    Sheet(modifier, title = title.orEmpty(), bottomInset = bottomInset, lift = lift, onDismiss = onDismiss, topRoom = topRoom) {
        Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
            if (title != null) PhoneText(title, PhoneInk.TITLE, PhoneTone.onPaper, Modifier.fillMaxWidth().semantics { heading() })
            content()
        }
    }
}

/** Kit+PhoneMore.swift `SheetWords`: a sheet's words under its title. */
@Composable
fun SheetWords(text: String, modifier: Modifier = Modifier) {
    PhoneText(text, PhoneInk.BODY, PhoneTone.onPaperDim, modifier, lineSpacing = 2f)
}

/** Kit+PhoneMore.swift `PaperLine`: a line between rows on white. */
@Composable
fun PaperLine(modifier: Modifier = Modifier) {
    Box(modifier.fillMaxWidth().height(1.dp).background(PhoneTone.paperLine))
}

/** The chevron at a row's end (Kit+PhoneMore.swift `Opens`): 13 semibold, #BDBDBD, an optional value before it. */
@Composable
fun PaperOpens(value: String? = null) {
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        if (value != null) PhoneText(value, PhoneInk.NOTE, PhoneTone.onPaperFaint)
        FerbIcon(FerbIcons.chevronRight, 13f, PhoneTone.chevron)
    }
}

/** The arrow that says a row leaves FERB (`arrow.up.right`, 13 semibold, #BDBDBD). */
@Composable
fun PaperLeaves() {
    FerbIcon(FerbIcons.arrowUpRight, 13f, PhoneTone.chevron)
}

/**
 * Kit+PhoneMore.swift `WrapRow`: a 17-point symbol in a 26 slot, the title (wrapping, never cut) over its detail, and
 * what ends it ([trailing]; the chevron unless given, nothing for null). 14 between, 8 above and below, 56 at least.
 */
@Composable
fun WrapRow(
    title: String,
    modifier: Modifier = Modifier,
    detail: String? = null,
    icon: ImageVector? = null,
    danger: Boolean = false,
    onClick: (() -> Unit)? = null,
    leading: (@Composable () -> Unit)? = null,
    trailing: (@Composable () -> Unit)? = { PaperOpens() },
) {
    Row(
        modifier.fillMaxWidth().pressable(onClick).semantics(mergeDescendants = true) {}.heightIn(min = 56.dp).padding(vertical = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(14.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (leading != null) Box(Modifier.width(26.dp), contentAlignment = Alignment.Center) { leading() }
        else if (icon != null) Box(Modifier.width(26.dp), contentAlignment = Alignment.Center) {
            FerbIcon(icon, 17f, if (danger) PhoneTone.red else PhoneTone.onPaper)
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            PhoneText(title, PhoneInk.STRONG, if (danger) PhoneTone.red else PhoneTone.onPaper)
            if (detail != null) PhoneText(detail, PhoneInk.NOTE, PhoneTone.onPaperDim)
        }
        if (trailing != null) {
            Spacer(Modifier.width(0.dp))
            trailing()
        }
    }
}

/**
 * Sheets.swift `SwitchRow`: a [WrapRow] ending in the switch; while it saves ([busy]) the spinner beside it and the
 * switch at half. The switch's own selection tick as it flips (the lab's haptic).
 */
@Composable
fun SwitchRow(
    title: String,
    detail: String?,
    icon: ImageVector,
    on: Boolean,
    onChange: ((Boolean) -> Unit)?,
    modifier: Modifier = Modifier,
    busy: Boolean = false,
) {
    val haptics = rememberHaptics()
    WrapRow(title, modifier.padding(vertical = 4.dp), detail, icon, trailing = {
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
            if (busy) Spinner(14.dp, PhoneTone.onPaperDim)
            Box(Modifier.alpha(if (busy) 0.5f else 1f)) {
                PhoneSwitch(on, if (busy || onChange == null) null else ({ v -> haptics.tick(v); onChange(v) }), title)
            }
        }
    })
}

/**
 * Kit+PhoneMore.swift `RowStack`: rows straight on the sheet, a hairline between each two, inset to where the words
 * start ([inset], 40: the 26 slot and its 14).
 */
@Composable
fun RowStack(rows: List<@Composable () -> Unit>, modifier: Modifier = Modifier, inset: Dp = 40.dp) {
    Column(modifier.fillMaxWidth()) {
        rows.forEachIndexed { i, row ->
            if (i > 0) PaperLine(Modifier.padding(start = inset))
            row()
        }
    }
}

/**
 * Kit+PhoneMore.swift `PaperProblem`: something went wrong, said where it happened: red words on a faint red wash, and
 * the way on beside it when there is one ([action], a grey 40 pill).
 */
@Composable
fun PaperProblem(words: String, modifier: Modifier = Modifier, action: String? = null, phase: ActionPhase = ActionPhase.Idle, onAction: (() -> Unit)? = null) {
    Column(
        modifier.fillMaxWidth().background(PhoneTone.red.copy(alpha = 0.07f), RoundedCornerShape(PhoneRadius.chip))
            .padding(horizontal = 14.dp, vertical = 12.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        PhoneText(words, PhoneInk.NOTE, PhoneTone.red, Modifier.semantics { liveRegion = LiveRegionMode.Polite })
        if (action != null) Pill(action, kind = PillKind.GREY, height = 40.dp, fill = false, phase = phase, onClick = onAction)
    }
}

/** Kit+PhoneMore.swift `PaperSaved`: "Saved", said beside the thing that was saved: a 12 tick and the caption. */
@Composable
fun PaperSaved(words: String = "Saved", modifier: Modifier = Modifier) {
    Row(modifier.semantics(mergeDescendants = true) { liveRegion = LiveRegionMode.Polite }, horizontalArrangement = Arrangement.spacedBy(5.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Tick(12.dp, PhoneTone.onPaper)
        PhoneText(words, PhoneInk.CAPTION, PhoneTone.onPaperDim)
    }
}

/** A calm line in a grey chip on white (This phone's "Done. FERB now opens…", the account's "couldn't check"). */
@Composable
fun PaperChip(words: String, modifier: Modifier = Modifier) {
    PhoneText(words, PhoneInk.NOTE, PhoneTone.onPaperDim,
        modifier.fillMaxWidth().background(PhoneTone.paperFill, RoundedCornerShape(PhoneRadius.chip)).padding(12.dp)
            .semantics { liveRegion = LiveRegionMode.Polite })
}

/** Kit+PhoneMore.swift `PaperLoader`: calm words with the spinner after them, on white. */
@Composable
fun PaperLoader(words: String, modifier: Modifier = Modifier) {
    Row(modifier, horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        PhoneText(words, PhoneInk.NOTE, PhoneTone.onPaperDim)
        Spinner(13.dp, PhoneTone.onPaperDim)
    }
}

/** Rows in their shape while they are read (Sheets.swift's Loading / Reading): a grey round and a breathing bar each. */
@Composable
fun PaperSkeletonRows(widths: List<Int>, circle: Dp, gap: Dp, rowGap: Dp, modifier: Modifier = Modifier) {
    Column(modifier, verticalArrangement = Arrangement.spacedBy(rowGap)) {
        for (w in widths) {
            Row(horizontalArrangement = Arrangement.spacedBy(gap), verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.size(circle).background(PhoneTone.paperFill, CircleShape))
                PhoneSkeleton(width = w.dp, height = 13.dp, onPaper = true)
            }
        }
    }
}

/** Kit+PhoneMore.swift `PaperWell`: a grey rounded block for a sheet's inner group (a choice box, a table). */
@Composable
fun PaperWell(modifier: Modifier = Modifier, content: @Composable ColumnScope.() -> Unit) {
    Column(modifier.fillMaxWidth().background(PhoneTone.paperFill, RoundedCornerShape(PhoneRadius.inner)).padding(horizontal = 14.dp), content = content)
}

/**
 * Kit+PhoneMore.swift `PaperField`: a text field on white, a soft grey fill (14 corners, 54 high, 16 across), 17 type
 * (fixed-width when [mono]), and its problem in red under it with a red border.
 */
@Composable
fun PaperField(
    value: String,
    onChange: (String) -> Unit,
    hint: String,
    modifier: Modifier = Modifier,
    mono: Boolean = false,
    problem: String? = null,
    keyboard: KeyboardOptions = KeyboardOptions.Default,
    enabled: Boolean = true,
) {
    val shape = RoundedCornerShape(PhoneRadius.chip + 2.dp)
    Column(modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Box(
            Modifier.fillMaxWidth().heightIn(min = 54.dp).background(PhoneTone.paperFill, shape)
                .border(1.5.dp, if (problem != null) PhoneTone.red else Color.Transparent, shape).padding(horizontal = 16.dp, vertical = 12.dp),
            contentAlignment = Alignment.CenterStart,
        ) {
            val style = FerbType.style(17f, color = PhoneTone.onPaper).let { if (mono) it.copy(fontFamily = FontFamily.Monospace, letterSpacing = 0.sp) else it }
            BasicTextField(value, onChange, Modifier.fillMaxWidth().semantics { contentDescription = hint }, enabled = enabled,
                textStyle = style, cursorBrush = SolidColor(PhoneTone.onPaper), keyboardOptions = keyboard, maxLines = 4)
            if (value.isEmpty()) PhoneText(hint, 17f, color = PhoneTone.onPaperFaint)
        }
        AnimatedVisibility(problem != null, enter = fadeIn(KitMotion.quick()), exit = fadeOut(KitMotion.quick())) {
            PhoneText(problem.orEmpty(), PhoneInk.NOTE, PhoneTone.red, Modifier.semantics { liveRegion = LiveRegionMode.Polite })
        }
    }
}

/**
 * Kit+PhoneMore.swift `ConfirmSheet`: a sheet that confirms something that can't be taken back: the words, what went
 * wrong (red, in the sheet), the red act that becomes its own progress, and Cancel, which steps aside while it works.
 */
@Composable
fun ConfirmSheet(
    title: String,
    text: String,
    act: String,
    bottomInset: Dp,
    onCancel: (() -> Unit)?,
    modifier: Modifier = Modifier,
    icon: ImageVector? = null,
    phase: ActionPhase = ActionPhase.Idle,
    problem: String? = null,
    cancel: String = "Cancel",
    actTag: String = "confirm-act",
    cancelTag: String = "confirm-keep",
    onAct: () -> Unit,
) {
    val working = phase is ActionPhase.Working || phase is ActionPhase.Done
    val haptics = rememberHaptics()
    // a warning tap as the red sheet opens (the lab's haptic)
    androidx.compose.runtime.LaunchedEffect(Unit) { haptics.warning() }
    PaperSheet(title, bottomInset, if (working) null else onCancel, modifier) {
        SheetWords(text)
        if (problem != null) PaperProblem(problem)
        Column(Modifier.padding(top = 4.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Pill(act, Modifier.testTag(actTag), PillKind.RED, icon, phase = phase, onClick = if (working) null else onAct)
            AnimatedVisibility(!working, enter = fadeIn(KitMotion.quick()), exit = fadeOut(KitMotion.quick())) {
                Pill(cancel, Modifier.testTag(cancelTag), PillKind.GREY, height = 48.dp, onClick = onCancel)
            }
        }
    }
}

/**
 * Kit+PhoneMore.swift `LongSheet`: a sheet taller than the room it has keeps its title; its rows scroll under a soft fade
 * at the edges (a fade at the top once scrolled, at the bottom while there is more), with the scroll bar.
 */
@Composable
fun LongSheet(
    title: String,
    bottomInset: Dp,
    topRoom: Dp,
    onDismiss: (() -> Unit)?,
    modifier: Modifier = Modifier,
    content: @Composable ColumnScope.() -> Unit,
) {
    PaperSheet(title, bottomInset, onDismiss, modifier, topRoom = topRoom) {
        val state = rememberScrollState()
        Column(
            Modifier.weight(1f, fill = false)
                .graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }
                .drawWithContent {
                    drawContent()
                    val top = if (state.value > 0) Color.Transparent else Color.Black
                    val bottom = if (state.value < state.maxValue) Color.Transparent else Color.Black
                    drawRect(Brush.verticalGradient(0f to top, 0.05f to Color.Black, 0.9f to Color.Black, 1f to bottom), blendMode = BlendMode.DstIn)
                }
                .scrollbar(state, Color.Black.copy(alpha = 0.3f))
                .verticalScroll(state),
            verticalArrangement = Arrangement.spacedBy(12.dp),
            content = content,
        )
    }
}

/**
 * The lab's haptics (`.why` notes of the sheets): the switch's selection tick, a success tap, a warning tap as a red sheet
 * opens, an error tap on a failure, a heavy tap when the Mac confirms it stopped. Android's own constants; the phone's
 * touch-feedback setting decides whether they are felt.
 */
class Haptics internal constructor(private val view: android.view.View) {
    private fun play(c: Int) { view.performHapticFeedback(c) }
    fun tick(on: Boolean) = play(if (Build.VERSION.SDK_INT >= 34) { if (on) HapticFeedbackConstants.TOGGLE_ON else HapticFeedbackConstants.TOGGLE_OFF } else HapticFeedbackConstants.CLOCK_TICK)
    fun success() = play(HapticFeedbackConstants.CONFIRM)
    fun warning() = play(HapticFeedbackConstants.CONTEXT_CLICK)
    fun error() = play(HapticFeedbackConstants.REJECT)
    fun heavy() = play(HapticFeedbackConstants.LONG_PRESS)
}

@Composable
fun rememberHaptics(): Haptics {
    val view = LocalView.current
    return remember(view) { Haptics(view) }
}

/** Sheets.swift's choice mark: a 24 circle, black with a white 11 tick when chosen, a grey 1.5 ring when not; animated. */
@Composable
fun ChoiceMark(chosen: Boolean, modifier: Modifier = Modifier, size: Dp = 24.dp, tick: Dp = 11.dp) {
    val fill = animateFloatAsState(if (chosen) 1f else 0f, KitMotion.quick(), label = "choice")
    Box(modifier.size(size), contentAlignment = Alignment.Center) {
        Box(Modifier.size(size).border(1.5.dp, PhoneTone.chevron.copy(alpha = 1f - fill.value), CircleShape))
        Box(Modifier.size(size).graphicsLayer { alpha = fill.value; scaleX = 0.86f + 0.14f * fill.value; scaleY = scaleX }
            .background(PhoneTone.onPaper, CircleShape))
        if (chosen) Tick(tick, Color.White)
    }
}
