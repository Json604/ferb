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
    Card(Modifier.padding(start = 16.dp, end = 16.dp, bottom = 12.dp), padding = 16.dp) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                PhoneText(stringResource(R.string.insomnia_row), 16.5f, FerbType.Semibold, Ink.black)
                if (i.on && i.line.isNotEmpty()) {
                    PhoneText(i.line, 14f, color = Ink.detail, modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite })
                }
            }
            Spacer(Modifier.width(8.dp))
            PhoneSwitch(i.on, onChange = if (ending || "insomnia" in ui.busy) null else ({ on -> if (on) vm.askInsomnia() else vm.ask(com.ferb.app.Ask.EndInsomnia) }),
                label = stringResource(R.string.insomnia_row))
        }
        val notice = i.notice?.takeIf { i.on }
        if (notice != null) {
            PhoneText(notice.text, 15.5f, FerbType.Medium, Ink.black,
                Modifier.fillMaxWidth().padding(top = 12.dp).semantics { liveRegion = LiveRegionMode.Assertive })
            Row(Modifier.fillMaxWidth().padding(top = 10.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Pill(stringResource(R.string.insomnia_show_me), Modifier.weight(1f), PillKind.BLACK, FerbIcons.camera, height = 44.dp,
                    onClick = { vm.showCamera() })
                Pill(stringResource(R.string.insomnia_lock_mac), Modifier.weight(1f), PillKind.GREY, FerbIcons.lock, height = 44.dp,
                    onClick = if ("lock-mac" in ui.busy) null else ({ vm.lockMac() }))
            }
            Pill(stringResource(R.string.insomnia_fine), Modifier.padding(top = 4.dp), PillKind.PLAIN, height = 40.dp,
                onClick = if ("insomnia-fine" in ui.busy) null else ({ vm.insomniaFine(notice.id) }))
        }
        // why the mode isn't on yet, or why its helper is off (the Mac's own words, APP-1162): shown on and off
        val helperProblem = com.ferb.app.model.MacAsleep.helperProblem(i)
        val helperFix = remember(i.helper?.fix) { com.ferb.app.model.Fixes.of(i.helper?.fix, resend = false) }
        helperProblem?.let {
            PhoneText(it, 14.5f, color = Ink.detail, modifier = Modifier.fillMaxWidth().padding(top = 10.dp))
            // what fixes it, opened on the Mac (APP-1165): FERB in Login Items
            helperFix?.let { f -> InsomniaFix(vm, f) }
        }
        if (i.on) {
            // the lid closed on battery without FERB's helper: the same place, unless the helper's line above offers it
            val lidFix = remember(i.lidFix) { com.ferb.app.model.Fixes.of(i.lidFix, resend = false) }
                .takeIf { helperProblem == null || helperFix == null }
            for (w in i.warnings) {
                PhoneText(w.text, 14.5f, color = Ink.detail, modifier = Modifier.fillMaxWidth().padding(top = 10.dp))
                // the cover is down and its words say he can lock his Mac from here: Lock my Mac (APP-1165); a notice
                // above offers it already
                if (w.kind == com.ferb.app.Notifier.SHIELD_DOWN && notice == null) {
                    val lock = stringResource(R.string.insomnia_lock_mac)
                    Pill(lock, Modifier.padding(top = 10.dp).testTag("insomnia-lock"), PillKind.GREY, FerbIcons.lock, height = 44.dp,
                        phase = if ("lock-mac" in ui.busy) ActionPhase.Working(lock) else ActionPhase.Idle,
                        onClick = if ("lock-mac" in ui.busy) null else ({ vm.lockMac() }))
                }
                if (w.kind == LID_WARNING && lidFix != null) InsomniaFix(vm, lidFix)
            }
            Pill(stringResource(R.string.insomnia_end), Modifier.padding(top = 12.dp), PillKind.GREY, height = 44.dp,
                onClick = if (ending) null else ({ vm.ask(com.ferb.app.Ask.EndInsomnia) }))
        }
    }
}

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
            com.ferb.design.components.PaperLine()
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
                phase = if (starting) ActionPhase.Working(stringResource(R.string.insomnia_starting)) else ActionPhase.Idle,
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
    CameraPage(v, insets, onClose = vm::closeCamera,
        onLock = if ("lock-mac" in ui.busy) null else ({ vm.lockMac() }),
        onFine = notice?.let { n -> { vm.insomniaFine(n.id); vm.closeCamera() } },
        onAgain = if (v.ended != null) ({ vm.cameraAgain() }) else null)
}

/** The page itself (drawn from a [CameraView]). */
@Composable
fun CameraPage(v: CameraView, insets: PhoneInsets, onClose: () -> Unit, onLock: (() -> Unit)?, onFine: (() -> Unit)?, onAgain: (() -> Unit)?) {
    Column(Modifier.presenceFade().fillMaxSize().background(Color.Black).paddingOverBottom(insets, 8.dp, top = insets.top + 8.dp)) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) {
            PhoneText(stringResource(R.string.camera_title), 22f, FerbType.Semibold, Ink.white, Modifier.weight(1f).semantics { heading() })
            CloseButton(onClose)
        }
        Box(Modifier.weight(1f).fillMaxWidth().padding(16.dp), contentAlignment = Alignment.Center) {
            val frame = v.frame
            if (frame != null) {
                val image = remember(frame) { frame.asImageBitmap() }
                Image(image, stringResource(R.string.camera_title), Modifier.fillMaxSize(), contentScale = ContentScale.Fit)
            } else {
                val text = v.ended?.let { noteText(it) } ?: v.text ?: stringResource(R.string.camera_starting)
                PhoneText(text, 16f, color = Ink.onDark, modifier = Modifier.padding(horizontal = 16.dp).semantics { liveRegion = LiveRegionMode.Polite })
            }
        }
        Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Pill(stringResource(R.string.insomnia_lock_mac), Modifier.weight(1f), PillKind.GREY, FerbIcons.lock, height = 46.dp, onClick = onLock)
                if (onFine != null) Pill(stringResource(R.string.insomnia_fine), Modifier.weight(1f), PillKind.GREY, height = 46.dp, onClick = onFine)
            }
            if (onAgain != null) Pill(stringResource(R.string.live_again), kind = PillKind.GREY, icon = FerbIcons.eye, height = 46.dp, onClick = onAgain)
            else Pill(stringResource(R.string.live_close), kind = PillKind.GREY, height = 46.dp, onClick = onClose)
        }
    }
}
