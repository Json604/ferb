package com.ferb.app.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.runtime.Composable
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.runtime.collectAsState
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.ferb.app.FerbViewModel
import com.ferb.app.R
import com.ferb.app.Sheet
import com.ferb.app.model.ChatRow
import com.ferb.design.PhoneInk
import com.ferb.design.PhoneTone
import com.ferb.design.components.PhonePartsList
import com.ferb.design.components.PhoneSlip
import com.ferb.design.components.PhoneText
import com.ferb.design.components.SlipState
import com.ferb.design.components.SlipWords
import com.ferb.design.components.TypingDots
import com.ferb.design.components.replySwipe

/**
 * A request as one slip (the owner's redesign, kb APP-1161; re.phone.request, re.phone.parts): its name and where it
 * stands at its head, its parts or its live line while it works, what it came to (FERB's words, the cards and files,
 * each drawn as the chat draws them, straight on the slip), the small lines under it, and the sites at its foot (one site
 * and "+N", APP-700). No live picture on it: every running task's is in the work row under the chat (APP-1180). A tap on
 * a running part opens its task's short view, where Watch live and Stop are; no buttons in the slip (PHN-737).
 */
@Composable
internal fun SlipView(vm: FerbViewModel, today: Long, olderLoading: Boolean, row: ChatRow.Slip, host: Host) {
    val s = row.slip
    val req = s.request
    val card = s.task
    val words = SlipWords(
        waiting = stringResource(R.string.tasks_waiting), paused = stringResource(R.string.slip_paused),
        updated = stringResource(R.string.slip_updated), failed = stringResource(R.string.slip_failed),
        stopped = stringResource(R.string.slip_stopped), unfinished = stringResource(R.string.slip_unfinished),
        count = progressWords(), partsDone = partsDoneWords(),
    )
    val doneFold = doneFoldWords()
    // the answer's sites once it came, else the ones reached so far while it works (e3 §9e)
    val answered = remember(s.outcome) { s.outcome.firstNotNullOfOrNull { (it as? ChatRow.Answer)?.ui?.sites?.takeIf { l -> l.isNotEmpty() } }.orEmpty() }
    val sites = answered.ifEmpty { req.sites }
    // "How it went ›" (re.phone.request): an ended request that reached sites opens its trail (e3 §9b)
    val trailId = req.taskId?.takeIf { sites.isNotEmpty() && s.state !is SlipState.Working && s.state !is SlipState.Asks && s.state !is SlipState.Paused }
    val uri = androidx.compose.ui.platform.LocalUriHandler.current
    val notDone = card?.parts?.let { p -> p.count { it.kind == com.ferb.design.components.MarkKind.DONE } to p.size }
        ?.takeIf { (d, n) -> s.state is SlipState.Done && d < n }
    // a reply to the slip quotes what FERB said in it (kb APP-1146)
    val quote = remember(s.outcome) { s.outcome.firstNotNullOfOrNull { com.ferb.app.model.ChatModel.quoteOf(it) } }
    PhoneSlip(
        req.title, s.state, Modifier.replyOnSlip(vm, quote).testTag("slip:${req.entry}"), words,
        parts = card?.let { c -> {
            PhonePartsList(
                c.parts, cooled = s.state is SlipState.Paused,
                onPart = { vm.showTask(c.taskId) },
                more = stringResource(R.string.show_more), less = stringResource(R.string.show_less), doneFold = doneFold,
            )
        } },
        partsNotDone = notDone,
        // the sites at its foot (re.phone.request): up to four icons, then the one site or "N sites"; a tap opens them
        foot = if (sites.isEmpty()) null else ({
            val res = androidx.compose.ui.platform.LocalContext.current.resources
            com.ferb.design.components.SiteIconsFoot(sites, { n -> res.getQuantityString(R.plurals.slip_sites, n, n) }, com.ferb.design.LocalFerb.current,
                onOpen = {
                    val row = s.outcome.firstOrNull { (it as? ChatRow.Answer)?.ui?.sites?.isNotEmpty() == true }?.key
                    if (sites.size == 1 || row == null) com.ferb.app.model.Present.siteLink(sites[0])?.let { runCatching { uri.openUri(it) } }
                    else vm.show(Sheet.Sites(row))
                }, modifier = Modifier.weight(1f, fill = false))
            if (trailId != null) {
                androidx.compose.foundation.layout.Spacer(Modifier.weight(1f))
                val busy = com.ferb.app.SheetSaid.TRAIL in vm.ui.collectAsState().value.busy
                com.ferb.design.components.SlipHowItWent(stringResource(R.string.trail_title), busy) { vm.showTrail(trailId) }
            }
        }),
    ) {
        if (s.typing) TypingDots()
        if (s.outcome.isNotEmpty()) Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            for (o in s.outcome) ChatRowContent(vm, today, olderLoading, o, host)
        }
        for (l in s.foot) PhoneText(l.text, PhoneInk.NOTE, if (l.amber) PhoneTone.amber else PhoneTone.onFerbDim)
    }
}

/** "%1$d of %2$d" as a function for the slip's head. */
@Composable
private fun progressWords(): (Int, Int) -> String {
    val res = androidx.compose.ui.platform.LocalContext.current.resources
    return remember(res) { { a, b -> res.getString(R.string.progress, a, b) } }
}

@Composable
private fun partsDoneWords(): (Int, Int) -> String {
    val res = androidx.compose.ui.platform.LocalContext.current.resources
    return remember(res) { { a, b -> res.getString(R.string.slip_parts_done, a, b) } }
}

@Composable
private fun doneFoldWords(): (Int, String) -> String {
    val res = androidx.compose.ui.platform.LocalContext.current.resources
    return remember(res) { { n, titles -> res.getString(R.string.slip_done_fold, n, titles) } }
}

/** The slip can be replied to as FERB's bubble can (kb APP-1146): swiped right, what FERB said in it is quoted. */
@Composable
private fun Modifier.replyOnSlip(vm: FerbViewModel, quote: com.ferb.mobile.ReplyQuote?): Modifier {
    val litNow = LocalQuoteLit.current
    val id = quote?.entryId
    val lit by remember(litNow, id) { derivedStateOf { id != null && litNow.value == id } }
    return this.replySwipe(quote?.let { q -> { vm.reply(q) } }, stringResource(R.string.reply_action),
        androidx.compose.foundation.shape.RoundedCornerShape(com.ferb.design.PhoneRadius.card), lit,
        litTint = androidx.compose.ui.graphics.Color.White.copy(alpha = 0.16f))
}
