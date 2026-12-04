package com.ferb.app.ui

import androidx.activity.compose.BackHandler
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.CheckBox
import androidx.compose.material.icons.rounded.CheckBoxOutlineBlank
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.unit.dp
import com.ferb.app.FerbViewModel
import com.ferb.app.R
import com.ferb.app.UiState
import com.ferb.app.model.CameraView
import com.ferb.design.FerbIcon
import com.ferb.design.FerbIcons
import com.ferb.design.FerbType
import com.ferb.design.Ink
import com.ferb.design.components.ActionPhase
import com.ferb.design.components.Card
import com.ferb.design.components.CloseButton
import com.ferb.design.components.Divide
import com.ferb.design.components.PhoneSwitch
import com.ferb.design.components.PhoneText
import com.ferb.design.components.Pill
import com.ferb.design.components.PillKind
import com.ferb.design.components.Sheet as SheetFrame
import com.ferb.design.components.SheetTitle
import com.ferb.design.components.pressable
import com.ferb.design.presenceFade
import com.ferb.design.screens.PhoneInsets
import com.ferb.design.screens.paddingOverBottom
import com.ferb.mobile.Insomnia

/** The insomnia ways the Mac takes (the contract's `variant`). */
const val SHIELD = "shield"
const val LOCKED = "locked"

/**
 * The Mac tab's "Keep my Mac working" (APP-980): the switch (on opens the warning, off ends it), the Mac's own line
 * and End while it is on, someone at the Mac with Show me, Lock my Mac and It's fine (APP-983), and the warnings
 * (APP-981). Shown only when the Mac says it can (an older Mac has no `insomnia`).
 */
@Composable
fun InsomniaCard(vm: FerbViewModel, ui: UiState, i: Insomnia) {
    val ending = "insomnia-end" in ui.busy
    val starting = "insomnia" in ui.busy
    val locking = "lock-mac" in ui.busy
    val notice = i.notice?.takeIf { i.on }
    val pad = Modifier.padding(start = 16.dp, end = 16.dp, bottom = 12.dp)
    if (notice != null) {
        // someone at the Mac, or an app that came to the front: FERB's card under the deep amber tint, its title in amber,
        // the Mac's words in dim white, Show me the one white button, Lock my Mac and It's fine on colour side by side
        val shape = RoundedCornerShape(com.ferb.design.PhoneRadius.card)
        androidx.compose.runtime.CompositionLocalProvider(com.ferb.design.components.LocalOnFerb provides true) {
            Column(pad.fillMaxWidth().background(com.ferb.design.LocalFerb.current, shape).background(com.ferb.design.Tint.ASKS.wash, shape).padding(18.dp)
                .semantics(mergeDescendants = false) { liveRegion = LiveRegionMode.Assertive }, verticalArrangement = Arrangement.spacedBy(10.dp)) {
                PhoneText(stringResource(noticeTitle(notice.kind)), com.ferb.design.PhoneInk.HEADING, com.ferb.design.Tint.ASKS.accent)
                PhoneText(notice.text, com.ferb.design.PhoneInk.NOTE, com.ferb.design.Tint.ASKS.inkDim)
                Pill(stringResource(R.string.insomnia_show_me), kind = PillKind.WHITE, icon = FerbIcons.camera, height = 46.dp, onClick = { vm.showCamera() })
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Pill(stringResource(R.string.insomnia_lock_mac), Modifier.weight(1f), PillKind.ON_COLOUR, height = 44.dp,
                        phase = if (locking) ActionPhase.Working(stringResource(R.string.insomnia_locking)) else ActionPhase.Idle,
                        onClick = if (locking) null else ({ vm.lockMac() }))
                    androidx.compose.animation.AnimatedVisibility(!locking, Modifier.weight(1f), enter = androidx.compose.animation.fadeIn(),
                        exit = androidx.compose.animation.fadeOut()) {
                        Pill(stringResource(R.string.insomnia_fine), kind = PillKind.ON_COLOUR, height = 44.dp,
                            onClick = if ("insomnia-fine" in ui.busy) null else ({ vm.insomniaFine(notice.id) }))
                    }
                }
            }
        }
        return
    }
    Card(pad, padding = 18.dp) {
        Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            // the switch's head: its name and the Mac's own line (while off, what off means; while it starts, Starting…)
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                    PhoneText(stringResource(R.string.insomnia_row), com.ferb.design.PhoneInk.STRONG, Ink.black)
                    val line = when {
                        starting && !i.on -> stringResource(R.string.sheet_starting)
                        i.on -> i.line
                        else -> stringResource(R.string.insomnia_off_line)
                    }
                    if (line.isNotEmpty()) Row(horizontalArrangement = Arrangement.spacedBy(7.dp), verticalAlignment = Alignment.CenterVertically) {
                        PhoneText(line, com.ferb.design.PhoneInk.NOTE, com.ferb.design.PhoneTone.onPaperDim,
                            Modifier.weight(1f, fill = false).semantics { liveRegion = LiveRegionMode.Polite })
                        if (starting && !i.on) com.ferb.design.components.Spinner(12.dp, com.ferb.design.PhoneTone.onPaperDim)
                    }
                }
                Box(Modifier.alpha(if (starting && !i.on) 0.5f else 1f)) {
                    PhoneSwitch(i.on || starting, onChange = if (ending || starting) null else ({ on -> if (on) vm.askInsomnia() else vm.ask(com.ferb.app.Ask.EndInsomnia) }),
                        label = stringResource(R.string.insomnia_row))
                }
            }
            if (i.on) {
                // the Mac's warnings: an amber dot and amber words
                for (w in i.warnings) Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    com.ferb.design.components.LampDot(com.ferb.design.PhoneTone.amber, 7.dp, Modifier.padding(top = 6.dp))
                    PhoneText(w.text, com.ferb.design.PhoneInk.NOTE, com.ferb.design.PhoneTone.amberOnPaper, Modifier.weight(1f))
                }
            }
            // why the mode isn't on yet, or why its helper is off: red, in the Mac's own words (shown on and off)
            com.ferb.app.model.MacAsleep.helperProblem(i)?.let {
                PhoneText(it, com.ferb.design.PhoneInk.NOTE, com.ferb.design.PhoneTone.red, Modifier.fillMaxWidth())
            }
            if (i.on) {
                Pill(stringResource(R.string.insomnia_end), kind = PillKind.GREY, height = 44.dp,
                    phase = if (ending) ActionPhase.Working(stringResource(R.string.insomnia_ending)) else ActionPhase.Idle,
                    onClick = if (ending) null else ({ vm.ask(com.ferb.app.Ask.EndInsomnia) }))
            }
        }
    }
}

/** The heading of someone at the Mac: a person's input, or an app FERB didn't open (the notice's `kind`). */
private fun noticeTitle(kind: String): Int = if (kind == "activation") R.string.n_insomnia_activation else R.string.n_insomnia_touched

/**
 * The warning before the phone turns it on (APP-980; phonemore.sheet.insomnia): the same words as the Mac's dialog (its
 * own lid line), the two ways in a grey well (Cover the screen by default) with a mark that fills as one is chosen,
 * the one Yes under the first (on by default, APP-984), when it ends, Keep it working (the fingerprint signs it; then
 * "Starting", Not now gone) and Not now. Already on: said in place of when it ends, with Close.
 */
@Composable
fun InsomniaSheet(vm: FerbViewModel, ui: UiState, insets: PhoneInsets) {
    val close = { vm.show(null) }
    var variant by rememberSaveable { mutableStateOf(SHIELD) }
    var screenYes by rememberSaveable { mutableStateOf(true) }
    val minutes = ui.status?.insomnia?.graceMinutes?.toInt() ?: 10
    val starting = "insomnia" in ui.busy
    val already = ui.said?.takeIf { it.at == com.ferb.app.SheetSaid.INSOMNIA_ON }?.note
    val haptics = com.ferb.design.components.rememberHaptics()
    val on = ui.status?.insomnia?.on == true
    val wasOn = remember { booleanArrayOf(on) }
    // a success tap when the Mac confirms it is kept working (the lab's haptic)
    androidx.compose.runtime.LaunchedEffect(on) { if (on && !wasOn[0]) haptics.success(); wasOn[0] = on }
    com.ferb.design.components.PaperSheet(stringResource(R.string.insomnia_title), insets.bottom, if (starting) null else close) {
        // the closed-lid sentence is the Mac's own, true to its helper's state (an older Mac: the app's words)
        com.ferb.design.components.SheetWords(com.ferb.app.model.MacAsleep.body(stringResource(R.string.insomnia_body_open),
            stringResource(R.string.insomnia_body_closed), ui.status?.insomnia))
        com.ferb.design.components.PaperWell {
            Choice(stringResource(R.string.insomnia_shield), stringResource(R.string.insomnia_shield_text), variant == SHIELD) { variant = SHIELD }
            if (variant == SHIELD) Check(stringResource(R.string.insomnia_screen_yes), screenYes) { screenYes = it }
            com.ferb.design.components.PaperRule()
            Choice(stringResource(R.string.insomnia_locked), stringResource(R.string.insomnia_locked_text), variant == LOCKED) { variant = LOCKED }
        }
        if (already != null) {
            PhoneText(noteText(already), com.ferb.design.PhoneInk.NOTE, com.ferb.design.PhoneTone.onPaper,
                Modifier.semantics { liveRegion = LiveRegionMode.Polite })
        } else {
            PhoneText(stringResource(R.string.insomnia_ends, minutes), com.ferb.design.PhoneInk.NOTE, com.ferb.design.PhoneTone.onPaperDim)
        }
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            if (already == null) Pill(stringResource(R.string.insomnia_go), icon = FerbIcons.fingerprint,
                phase = if (starting) ActionPhase.Working(stringResource(R.string.sheet_starting)) else ActionPhase.Idle,
                onClick = if (starting) null else ({ vm.startInsomnia(variant, variant == SHIELD && screenYes) }))
            if (!starting) Pill(stringResource(if (already != null) R.string.sheet_close else R.string.insomnia_not_now), kind = PillKind.GREY,
                height = 48.dp, onClick = close)
        }
    }
}

/** The Mac's warning about a closed lid on battery (its `kind`): while FERB's helper isn't on, the Mac sleeps. */
private const val LID_WARNING = "lid_closed_battery"

/** One fix on the insomnia card or sheet (APP-1165): opened on the Mac, after the phone's prompt, on a white card. */
@Composable
private fun InsomniaFix(vm: FerbViewModel, fix: com.ferb.app.model.FixUi) {
    FixButtons(vm, "insomnia", fix, again = null, Modifier.fillMaxWidth().padding(top = 10.dp),
        look = com.ferb.design.components.VerbLook.BLACK, second = com.ferb.design.components.VerbLook.GREY, onPaper = true)
}

/** One of the two ways (Sheets.swift choice): its name, what it means, the 24 mark at its end. One TalkBack stop, a radio button. */
@Composable
private fun Choice(title: String, text: String, chosen: Boolean, onChoose: () -> Unit) {
    Row(Modifier.fillMaxWidth().pressable(onChoose, Role.RadioButton).semantics(mergeDescendants = true) { selected = chosen }
        .padding(vertical = 12.dp), verticalAlignment = Alignment.Top) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            PhoneText(title, com.ferb.design.PhoneInk.STRONG, com.ferb.design.PhoneTone.onPaper)
            PhoneText(text, com.ferb.design.PhoneInk.NOTE, com.ferb.design.PhoneTone.onPaperDim)
        }
        Spacer(Modifier.width(10.dp))
        com.ferb.design.components.ChoiceMark(chosen)
    }
}

/** The one Yes under Cover the screen (APP-984; Sheets.swift's checkmark.square.fill): a checkbox and its words. */
@Composable
private fun Check(text: String, on: Boolean, onChange: (Boolean) -> Unit) {
    val state = if (on) "On" else "Off"
    Row(Modifier.fillMaxWidth().pressable({ onChange(!on) }, Role.Checkbox).semantics(mergeDescendants = true) { stateDescription = state }
        .padding(bottom = 12.dp), horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.Top) {
        FerbIcon(if (on) Icons.Rounded.CheckBox else Icons.Rounded.CheckBoxOutlineBlank,
            20f, com.ferb.design.PhoneTone.onPaper)
        PhoneText(text, com.ferb.design.PhoneInk.NOTE, com.ferb.design.PhoneTone.onPaper, Modifier.weight(1f))
    }
}

/** Show me (APP-983): the Mac's camera while this shows (screenshots as the owner's switch says, kb PHN-810). */
@Composable
fun CameraScreen(vm: FerbViewModel, ui: UiState, insets: PhoneInsets) {
    val view by vm.camera.view.collectAsState()
    val v = view ?: return
    BackHandler { vm.closeCamera() }
    val notice = ui.status?.insomnia?.notice
    val locking = "lock-mac" in ui.busy
    CameraPage(v, insets, onClose = vm::closeCamera,
        onLock = if (locking) null else ({ vm.lockMac() }),
        onFine = notice?.let { n -> { vm.insomniaFine(n.id); vm.closeCamera() } },
        onAgain = { vm.cameraAgain() },
        notice = notice?.let { stringResource(noticeTitle(it.kind)) to it.text }, locking = locking)
}

/** How the camera's page stands (the redesign's phonemore.camera): what its well and buttons show. */
private enum class CameraStage { STARTING, LIVE, ENDED, NOT_ALLOWED, UNLOCK }

/**
 * The page itself (drawn from a [CameraView]), the redesign's phonemore.camera: the title and ×; opened from someone at
 * the Mac, the reason on FERB's amber-tinted card; the picture in its 4:3 well (or "Starting…" with the spinner, or why
 * there is none under a calm symbol); then the buttons for that state, the way on white.
 */
@Composable
fun CameraPage(v: CameraView, insets: PhoneInsets, onClose: () -> Unit, onLock: (() -> Unit)?, onFine: (() -> Unit)?, onAgain: (() -> Unit)?,
               notice: Pair<String, String>? = null, locking: Boolean = false) {
    val stage = when {
        v.ended != null && v.needsUnlock -> CameraStage.UNLOCK
        v.ended != null -> CameraStage.ENDED
        v.frame != null -> CameraStage.LIVE
        v.state == "denied" -> CameraStage.NOT_ALLOWED
        v.state == "failed" || v.state == "off" -> CameraStage.ENDED
        else -> CameraStage.STARTING
    }
    Column(Modifier.presenceFade().fillMaxSize().background(Color.Black).paddingOverBottom(insets, 12.dp, top = insets.top)) {
        com.ferb.design.components.DarkHead(stringResource(R.string.camera_title), onClose, closeLabel = stringResource(R.string.live_close))
        if (notice != null) {
            val shape = RoundedCornerShape(com.ferb.design.PhoneRadius.card)
            Column(Modifier.padding(horizontal = 12.dp).padding(top = 14.dp).fillMaxWidth().background(com.ferb.design.LocalFerb.current, shape)
                .background(com.ferb.design.Tint.ASKS.wash, shape).padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                PhoneText(notice.first, com.ferb.design.PhoneInk.STRONG, com.ferb.design.Tint.ASKS.accent)
                PhoneText(notice.second, com.ferb.design.PhoneInk.NOTE, com.ferb.design.Tint.ASKS.inkDim)
            }
        }
        Spacer(Modifier.weight(1f))
        Box(Modifier.fillMaxWidth().padding(horizontal = 12.dp).aspectRatio(4f / 3f).clip(RoundedCornerShape(com.ferb.design.PhoneRadius.inner))
            .background(com.ferb.design.components.DarkWell), contentAlignment = Alignment.Center) {
            val frame = v.frame
            val ended = v.ended
            when {
                ended != null -> com.ferb.design.components.WellWords(noteText(ended), symbol = when {
                    v.needsUnlock -> FerbIcons.fingerprint
                    ended.res == R.string.not_on_shared_relay || ended.res == R.string.err_needs_better_path || ended.res == R.string.camera_needs_better_path -> FerbIcons.cloud
                    else -> FerbIcons.videoOff
                })
                frame != null -> {
                    val image = remember(frame) { frame.asImageBitmap() }
                    Image(image, stringResource(R.string.camera_title), Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
                }
                stage == CameraStage.STARTING -> com.ferb.design.components.WellWords(v.text ?: stringResource(R.string.camera_starting), spinner = true)
                else -> com.ferb.design.components.WellWords(v.text ?: stringResource(R.string.camera_ended), symbol = FerbIcons.videoOff)
            }
        }
        Spacer(Modifier.weight(1f))
        Column(Modifier.fillMaxWidth().padding(horizontal = 20.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            androidx.compose.runtime.CompositionLocalProvider(com.ferb.design.components.LocalOnFerb provides true) {
                val lock = stringResource(R.string.insomnia_lock_mac)
                val lockPhase = if (locking) ActionPhase.Working(stringResource(R.string.insomnia_locking)) else ActionPhase.Idle
                val close = stringResource(R.string.live_close)
                when {
                    // someone at the Mac: Lock my Mac the white way on (then "Locking your Mac"), It's fine beside it
                    notice != null && onFine != null && stage != CameraStage.UNLOCK -> {
                        Pill(lock, kind = PillKind.WHITE, icon = if (locking) null else FerbIcons.lock, height = 48.dp, phase = lockPhase, onClick = onLock)
                        if (!locking) com.ferb.design.components.DarkPill(stringResource(R.string.insomnia_fine), onClick = onFine)
                    }
                    stage == CameraStage.UNLOCK -> {
                        Pill(stringResource(R.string.mac_needs_unlock), kind = PillKind.WHITE, icon = FerbIcons.fingerprint, height = 48.dp, onClick = onAgain)
                        com.ferb.design.components.DarkPill(close, onClick = onClose)
                    }
                    stage == CameraStage.ENDED -> {
                        Pill(stringResource(R.string.live_again), kind = PillKind.WHITE, icon = FerbIcons.eye, height = 48.dp, onClick = onAgain)
                        com.ferb.design.components.DarkPill(close, onClick = onClose)
                    }
                    else -> {
                        com.ferb.design.components.DarkPill(lock, icon = if (locking) null else FerbIcons.lock, phase = lockPhase, onClick = onLock)
                        com.ferb.design.components.DarkPill(close, onClick = onClose)
                    }
                }
            }
        }
    }
}
