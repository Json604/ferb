package com.ferb.app.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.ferb.app.FerbViewModel
import com.ferb.app.R
import com.ferb.app.Sheet
import com.ferb.app.model.ChatRow
import com.ferb.app.model.Thumbnails
import com.ferb.design.PhoneInk
import com.ferb.design.PhoneTone
import com.ferb.design.components.PartPicture
import com.ferb.design.components.PhonePartsList
import com.ferb.design.components.PhoneSlip
import com.ferb.design.components.PhoneText
import com.ferb.design.components.PreviewCircle
import com.ferb.design.components.SitesChip
import com.ferb.design.components.SlipState
import com.ferb.design.components.SlipWords
import com.ferb.design.components.TypingDots
import com.ferb.design.components.replySwipe

/**
 * A request as one slip (the owner's redesign, kb APP-1161; re.phone.request, re.phone.parts): its name and where it
 * stands at its head, its parts or its live line with the task's own live picture while it works (asked for while the
 * slip is on screen, so the work row above the composer leaves it out, APP-891), what it came to (FERB's words, the
 * cards and files, each drawn as the chat draws them, straight on the slip), the small lines under it, and the sites at
 * its foot (one site and "+N", APP-700). A tap on a running part opens its task's short view, where Watch live and Stop
 * are; no buttons in the slip (PHN-737).
 */
@Composable
internal fun SlipView(vm: FerbViewModel, today: Long, olderLoading: Boolean, row: ChatRow.Slip, host: Host) {
    val s = row.slip
    val req = s.request
    val card = s.task
    val live = s.state is SlipState.Working || s.state is SlipState.Asks || s.state is SlipState.Paused
    // the pictures this slip shows: each running part's own step (FERB.app's RowPreview.watch) or, for one part, the task's
    val keys = remember(req.taskId, card?.watch, live) {
        val task = req.taskId
        when {
            task == null || !live -> emptyList()
            card != null -> card.watch.map { step -> step?.let { Thumbnails.key(task, it) } }
            else -> listOf(Thumbnails.key(task))
        }
    }
    val subKeys = remember(req.taskId, card?.subWatch) {
        val task = req.taskId
        card?.subWatch.orEmpty().map { steps -> steps.map { step -> if (step != null && task != null) Thumbnails.key(task, step) else null } }
    }
    // while the slip is on screen its task is in sight: the work row leaves it out (APP-891), and its pictures are asked for
    val wanted = remember(keys, subKeys, req.taskId, live) {
        val k = (keys + subKeys.flatten()).filterNotNull().distinct()
        if (k.isEmpty() && live && req.taskId != null) listOf(Thumbnails.key(req.taskId!!)) else k
    }
    DisposableEffect(row.key, wanted) {
        vm.rowPictures(row.key, wanted)
        onDispose { vm.rowPictures(row.key, emptyList()) }
    }
    val all = vm.thumbnails.pictures.collectAsState()
    val pictures by remember(keys) { derivedStateOf { keys.map { k -> k?.let { all.value[it] } } } }
    val subPictures by remember(subKeys) { derivedStateOf { subKeys.map { ks -> ks.map { k -> k?.let { all.value[it] } } } } }
    val words = SlipWords(
        waiting = stringResource(R.string.tasks_waiting), paused = stringResource(R.string.slip_paused),
        updated = stringResource(R.string.slip_updated), failed = stringResource(R.string.slip_failed),
        stopped = stringResource(R.string.slip_stopped), unfinished = stringResource(R.string.slip_unfinished),
        count = progressWords(), partsDone = partsDoneWords(),
    )
    val doneFold = doneFoldWords()
    val sites = remember(s.outcome) { s.outcome.firstNotNullOfOrNull { (it as? ChatRow.Answer)?.ui?.sites?.takeIf { l -> l.isNotEmpty() } }.orEmpty() }
    val uri = androidx.compose.ui.platform.LocalUriHandler.current
    val notDone = card?.parts?.let { p -> p.count { it.kind == com.ferb.design.components.MarkKind.DONE } to p.size }
        ?.takeIf { (d, n) -> s.state is SlipState.Done && d < n }
    // a reply to the slip quotes what FERB said in it (kb APP-1146)
    val quote = remember(s.outcome) { s.outcome.firstNotNullOfOrNull { com.ferb.app.model.ChatModel.quoteOf(it) } }
    PhoneSlip(
        req.title, s.state, Modifier.replyOnSlip(vm, quote).testTag("slip:${req.entry}"), words,
        picture = if (card == null && req.taskId != null && s.state is SlipState.Working) ({
            PreviewCircle(pictures.firstOrNull(), onClick = { vm.showTask(req.taskId) })
        }) else null,
        parts = card?.let { c -> {
            PhonePartsList(
                c.parts, cooled = s.state is SlipState.Paused,
                pictures = c.parts.indices.map { i -> PartPicture(keys.getOrNull(i) != null, pictures.getOrNull(i)) },
                onPicture = { i -> vm.showTask(c.taskId, c.watch.getOrNull(i)) },
                onPart = { vm.showTask(c.taskId) },
                subPictures = subKeys.mapIndexed { i, ks -> ks.mapIndexed { j, k -> PartPicture(k != null, subPictures.getOrNull(i)?.getOrNull(j)) } },
                onSubPicture = { i, j -> vm.showTask(c.taskId, c.subWatch.getOrNull(i)?.getOrNull(j)) },
                more = stringResource(R.string.show_more), less = stringResource(R.string.show_less), doneFold = doneFold,
            )
        } },
        partsNotDone = notDone,
        foot = if (sites.isEmpty()) null else ({
            SitesChip(sites, onOpen = { h -> com.ferb.app.model.Present.siteLink(h)?.let { runCatching { uri.openUri(it) } } },
                onAll = { vm.show(Sheet.Sites(s.outcome.first { (it as? ChatRow.Answer)?.ui?.sites?.isNotEmpty() == true }.key)) })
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
