package com.ferb.design.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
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

/** One thing the first run asks the phone for: its icon, its name and why FERB wants it, in a line. */
data class AskRow(
    val icon: ImageVector,
    val title: String,
    val why: String,
    /** Android's answer once it came back (phonemore.android.firstrun): a tick for yes, [notAllowed] for no; null while still to ask. */
    val answer: Boolean? = null,
    val notAllowed: String = "Not allowed",
)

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
                for (row in rows) AskLine(row)
                Pill(continueTitle, Modifier.padding(top = 4.dp),
                    phase = if (asking != null) com.ferb.design.components.ActionPhase.Working(asking) else com.ferb.design.components.ActionPhase.Idle,
                    onClick = if (asking != null) null else onContinue)
                if (asking == null) Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
                    PhoneText(notNowTitle, com.ferb.design.PhoneInk.STRONG, com.ferb.design.PhoneTone.onPaperDim,
                        Modifier.pressable(onNotNow, label = notNowTitle).padding(horizontal = 16.dp, vertical = 6.dp))
                }
            }
        }
    }
}

@Composable
private fun AskLine(row: AskRow) {
    // an answered row stays, dimmed, with its answer at the end of its name (phonemore.android.firstrun · Halfway)
    Row(Modifier.semantics(mergeDescendants = true) {}.alpha(if (row.answer != null) 0.6f else 1f), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Box(Modifier.size(34.dp).background(Ink.fill, CircleShape), contentAlignment = Alignment.Center) {
            FerbIcon(row.icon, 15f, Ink.black)
        }
        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                PhoneText(row.title, 15.5f, FerbType.Semibold, modifier = Modifier.weight(1f))
                when (row.answer) {
                    true -> com.ferb.design.components.Tick(14.dp, Ink.black)
                    false -> PhoneText(row.notAllowed, com.ferb.design.PhoneInk.NOTE, com.ferb.design.PhoneTone.onPaperDim)
                    null -> Unit
                }
            }
            PhoneText(row.why, 14f, color = Ink.detail, lineSpacing = 2f)
        }
    }
}
