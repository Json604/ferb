package com.ferb.design.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.ferb.design.FerbIcon
import com.ferb.design.FerbType
import com.ferb.design.Ink
import com.ferb.design.components.Card
import com.ferb.design.components.PhoneText
import com.ferb.design.components.Pill
import com.ferb.design.components.pressable

/** Where one ask is (Account.swift AskState): not asked yet, being asked, allowed, or refused. */
enum class AskState { PENDING, ASKING, ALLOWED, REFUSED }

/** One thing the first run asks the phone for: its icon, its name and why FERB wants it, in a line; and where it is. */
data class AskRow(val icon: ImageVector, val title: String, val why: String, val state: AskState = AskState.PENDING)

/**
 * The first run's asks (kb PHN-636; the redesign's phone.firstrun: the title and intro on the sky, the white card at the bottom
 * over the sky, PairStep's grey circles, the black pill): what FERB will ask the phone for and why, a line each, one
 * Continue that brings the system's questions one after another, and Not now. Stateless: the app passes its words.
 */
@Composable
fun PermissionsPage(
    title: String,
    intro: String,
    rows: List<AskRow>,
    continueTitle: String,
    notNowTitle: String,
    insets: PhoneInsets = PhoneInsets.Lab,
    /** Continue's own progress (Account.swift firstRunPage): which ask is open, then "All set"; Not now fades meanwhile. */
    phase: com.ferb.design.components.ActionPhase = com.ferb.design.components.ActionPhase.Idle,
    onContinue: (() -> Unit)? = {},
    onNotNow: (() -> Unit)? = {},
    /** While Android's questions come one after another: Continue's words with the spinner, Not now gone. */
    asking: String? = null,
) {
    val sky = com.ferb.design.components.LocalSkyInk.current
    // the redesign's phone.firstrun: the title and the intro on the sky above, the card holding only the asks
    Column(Modifier.fillMaxSize()) {
        Column(Modifier.fillMaxWidth().padding(start = 32.dp, end = 32.dp, top = insets.top + 72.dp),
            horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
            PhoneText(title, com.ferb.design.PhoneInk.TITLE, sky.top, Modifier.semantics { heading() },
                align = androidx.compose.ui.text.style.TextAlign.Center)
            PhoneText(intro, com.ferb.design.PhoneInk.BODY, sky.topDim, align = androidx.compose.ui.text.style.TextAlign.Center)
        }
        Spacer(Modifier.weight(1f).padding(top = 16.dp))
        Card(Modifier.paddingOverBottom(insets, 8.dp, start = 16.dp, end = 16.dp), padding = 20.dp) {
            Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(14.dp)) {
                val busy = phase != com.ferb.design.components.ActionPhase.Idle
                for (row in rows) AskLine(row)
                Pill(continueTitle, Modifier.padding(top = 4.dp), phase = phase, onClick = if (busy) null else onContinue)
                Box(Modifier.fillMaxWidth().pulled(6.dp, 0.dp).unavailable(busy), contentAlignment = Alignment.Center) {
                    PhoneText(notNowTitle, com.ferb.design.PhoneInk.STRONG, com.ferb.design.PhoneTone.onPaperDim,
                        Modifier.fillMaxWidth().pressable(if (busy) null else onNotNow, label = notNowTitle).heightIn(min = 44.dp)
                            .wrapContentHeight(), align = androidx.compose.ui.text.style.TextAlign.Center)
                }
            }
        }
    }
}

/** Account.swift askRow: the filled symbol in a grey circle, the name and why; at the end the spinner, a tick or "Off". */
@Composable
private fun AskLine(row: AskRow) {
    Row(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
        Box(Modifier.size(36.dp).background(com.ferb.design.PhoneTone.paperFill, CircleShape), contentAlignment = Alignment.Center) {
            FerbIcon(row.icon, 15f, Ink.black)
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            PhoneText(row.title, com.ferb.design.PhoneInk.STRONG, Ink.black)
            PhoneText(row.why, com.ferb.design.PhoneInk.NOTE, com.ferb.design.PhoneTone.onPaperDim)
        }
        Box(Modifier.size(28.dp, 36.dp), contentAlignment = Alignment.Center) {
            androidx.compose.animation.AnimatedContent(row.state, label = "ask", transitionSpec = {
                (androidx.compose.animation.fadeIn(com.ferb.design.KitMotion.quick()) + androidx.compose.animation.scaleIn(com.ferb.design.KitMotion.quick(), initialScale = 0.86f)) togetherWith
                    (androidx.compose.animation.fadeOut(com.ferb.design.KitMotion.quick()) + androidx.compose.animation.scaleOut(com.ferb.design.KitMotion.quick(), targetScale = 0.86f))
            }) { st ->
                when (st) {
                    AskState.PENDING -> Unit
                    AskState.ASKING -> com.ferb.design.components.Spinner(15.dp, Ink.black)
                    AskState.ALLOWED -> com.ferb.design.components.Tick(16.dp, Ink.black)
                    AskState.REFUSED -> PhoneText("Off", com.ferb.design.PhoneInk.CAPTION, com.ferb.design.PhoneTone.onPaperFaint)
                }
            }
        }
    }
}
