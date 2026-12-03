package com.ferb.app.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.ferb.app.FerbViewModel
import com.ferb.app.R
import com.ferb.app.model.FixUi
import com.ferb.design.Ink
import com.ferb.design.components.ActionPhase
import com.ferb.design.components.PhoneStatus
import com.ferb.design.components.PhoneText
import com.ferb.design.components.VerbLook
import com.ferb.design.components.VerbPill

/**
 * A fix's buttons (APP-1165; the fix contract), under what it fixes: each in FERB's own words, Try again in the phone's.
 * The pressed one says it is working (its words and the spinner) and the others wait for it (PHN-655, PHN-656); one
 * that opened something on the Mac shows its tick a moment. Under them, where they act: "Opens on your Mac", or that
 * restarting FERB is done on the Mac (no button: the phone can't). [row]: whose fix it is (one at a time per row);
 * [again]: the request Try again sends; [look]: the first button's look (white on FERB's dark in the chat, black
 * on a white card: [onPaper]).
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun FixButtons(vm: FerbViewModel, row: String, fix: FixUi, again: com.ferb.app.model.Resend?, modifier: Modifier = Modifier,
                        look: VerbLook = VerbLook.MAIN, second: VerbLook = VerbLook.QUIET, onPaper: Boolean = false) {
    val ui by vm.ui.collectAsState()
    val tryAgain = stringResource(R.string.try_again)
    Column(modifier.testTag("fix:$row"), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        if (fix.buttons.isNotEmpty()) FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            fix.buttons.forEachIndexed { i, b ->
                val words = b.label ?: tryAgain
                val phase = when {
                    "fix:$row:$i" in ui.busy -> ActionPhase.Working(words)
                    "fixed:$row:$i" in ui.busy -> ActionPhase.Done(words)
                    else -> ActionPhase.Idle
                }
                VerbPill(words, Modifier.testTag("fix:$row:$i"), look = if (i == 0) look else second, phase = phase,
                    onClick = { vm.fix(row, i, b.act, again) })
            }
        }
        val line = when {
            fix.restartOnMac -> R.string.fix_restart_on_mac
            fix.onMac -> R.string.fix_on_mac
            else -> null
        }
        // on a white card the line is the card's grey words; in the chat, FERB's small status on its dark
        if (line != null) {
            if (onPaper) PhoneText(stringResource(line), 14f, color = Ink.detail) else PhoneStatus(stringResource(line))
        }
    }
}
