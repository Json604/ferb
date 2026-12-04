package com.ferb.app.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.ferb.app.FerbViewModel
import com.ferb.app.R
import com.ferb.app.UiState
import com.ferb.app.model.ChatModel
import com.ferb.app.model.WorkItem
import com.ferb.design.Lamp
import com.ferb.design.PhoneInk
import com.ferb.design.PhoneRadius
import com.ferb.design.components.AwayNote
import com.ferb.design.components.CameBackRow
import com.ferb.design.components.EarlierDays
import com.ferb.design.components.FerbBubble
import com.ferb.design.components.LoadingShelf
import com.ferb.design.components.LocalSkyInk
import com.ferb.design.components.MarkKind
import com.ferb.design.components.PhoneTab
import com.ferb.design.components.PhoneText
import com.ferb.design.components.RunRow
import com.ferb.design.components.ShelfCard
import com.ferb.design.components.ShelfLabel
import com.ferb.design.components.ShelfMore
import com.ferb.design.components.Spinner
import com.ferb.design.components.TopBar
import com.ferb.design.screens.PhoneInsets
import com.ferb.design.screens.paddingOverBottom
import com.ferb.design.sky.SkyMoment
import com.ferb.mobile.LinkPhase

/**
 * Home is the day (the owner's redesign, kb APP-1161; re.phone.home): under the greeting (FERB's words corpus, as today),
 * what needs him first, answered in place on its amber card (APP-1161 approved answering on Home), then what is running
 * with its count and live line, then what came back since he was last here, each on a shelf; the composer always at the
 * foot. While the day comes from the Mac the shelves' shapes breathe and the subline says it is reaching the Mac; never a
 * blank sky. Memory being brought in sits in Running as its own card; the fingerprint card stays where it was. The way
 * into earlier days is at the top. Home has no work row: the Running shelf says what it said (the lab's departure, for
 * his word). What came back is today's row (its state, title and line) in the new look: the thing itself with its verb
 * is a later step.
 */
@Composable
internal fun HomeDay(vm: FerbViewModel, ui: UiState, draft: String, insets: PhoneInsets, moment: SkyMoment, onTab: (PhoneTab) -> Unit, onProfile: () -> Unit,
                     host: Host) {
    val band = com.ferb.design.screens.LocalSeasonBand.current
    val words = remember(moment.epochSeconds.toLong() / 60, ui.work, ui.link?.path) { vm.homeWords(moment) }
    val greeting = words?.greeting ?: "Hello"
    val subline = words?.subline.orEmpty()
    val placeholder = words?.placeholder ?: stringResource(R.string.chat_placeholder)
    val ink = LocalSkyInk.current
    val questions = ui.questions
    val running = ui.work.running
    val back = ui.away.filter { it.kind == MarkKind.FAILED } + ui.away.filter { it.kind != MarkKind.FAILED && it.kind != MarkKind.ASKING }
    val online = ui.link?.phase == LinkPhase.ONLINE
    // the day not in from the Mac yet: nothing stored and the Mac being reached (never a blank sky, PHN-628)
    val loading = ui.conversation == null && ui.rows.isEmpty() && !online && !ui.linkLost
    val memoryImport = ui.status?.memoryImport
    val importCard = remember(memoryImport) { ChatModel.importRow(memoryImport) }
    val asleep = com.ferb.app.model.MacAsleep.line(ui.status, ui.link)
        ?: if (com.ferb.app.model.MacAsleep.shown(ui.status, ui.link, ui.linkLost)) stringResource(R.string.mac_asleep) else null
    Column(Modifier.fillMaxSize()) {
        TopBar(PhoneTab.CHAT, waiting = if (questions.isNotEmpty()) PhoneTab.TASKS else null, onTab = onTab, onProfile = onProfile,
            temporary = temporaryToggle(vm, ui))
        // a new day with nothing said yet: earlier days are one tap away (kb PHN-626)
        if (ui.rows.any { it !is com.ferb.app.model.ChatRow.Older }) EarlierDays(stringResource(R.string.older_available), Modifier.padding(top = 4.dp).testTag("earlier-link")) { vm.openChat() }
        Column(Modifier.fillMaxWidth().padding(start = 24.dp, end = 24.dp, top = 28.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            PhoneText(greeting, PhoneInk.GREETING, ink.top, Modifier.semantics { heading() }, maxLines = 1)
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                PhoneText(if (loading) stringResource(R.string.pair_reaching).trimEnd('…') else subline, PhoneInk.BODY, ink.topDim)
                if (loading) Spinner(13.dp, ink.topDim)
            }
        }
        if (asleep != null && !loading) AwayNote(asleep, Modifier.padding(start = 16.dp, end = 16.dp, top = 14.dp).testTag("home-away"))
        words?.chat?.let { FerbBubble(it, Modifier.padding(start = 16.dp, end = 16.dp, top = 16.dp)) }
        // the empty sky between the greeting and the shelves: the season keeps to it (the lab's season band)
        Spacer(Modifier.weight(1f).fillMaxWidth().onGloballyPositioned { c ->
            val b = c.boundsInRoot()
            if (band != null && band.value != (b.top to b.bottom)) band.value = b.top to b.bottom
        })
        Column(Modifier.paddingOverBottom(insets, 8.dp, start = 16.dp, end = 16.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
            FeelQuestions(questions, ui.busy, ui.note)
            if (questions.isNotEmpty()) {
                val q = questions.first()
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    ShelfLabel(stringResource(R.string.home_needs_you))
                    // one amber card at a time: a second question waits behind the first as a stacked edge (the lab's
                    // re.phone.home needsShelf: 10 high, amber at 16 %, the inner radius at its foot, 18 in from each side)
                    Column {
                        CompositionLocalProvider(LocalQuestions provides questions, LocalBusy provides ui.busy) {
                            QuestionBox(vm, q.approvalId, q.title, null, Modifier.testTag("home-question"),
                                count = if (questions.size > 1) stringResource(R.string.question_count, 1, questions.size) else null,
                                onOpen = { vm.openQuestionInChat(q.approvalId) })
                        }
                        if (questions.size > 1) Box(Modifier.padding(horizontal = 18.dp).fillMaxWidth().height(10.dp).testTag("home-question-behind")
                            .background(Lamp.amber.copy(alpha = 0.16f), RoundedCornerShape(bottomStart = PhoneRadius.inner, bottomEnd = PhoneRadius.inner)))
                    }
                }
            }
            if (importCard != null || fingerprintCardShows(ui)) Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                ShelfLabel(stringResource(R.string.tasks_running))
                if (importCard != null) CompositionLocalProvider(com.ferb.design.components.LocalOnFerb provides true) {
                    com.ferb.design.components.ImportCard(importCard.title, importCard.rows, Modifier.testTag("memory-import"))
                } else FingerprintCard(vm, ui)
            }
            if (running.isNotEmpty()) Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                ShelfLabel(stringResource(R.string.tasks_running),
                    trailing = if (running.size > 1) stringResource(R.string.home_on_mac, running.size) else null)
                val count = progressWords()
                ShelfCard(running.take(3).map { w ->
                    @Composable {
                        RunRow(w.title, w.detail.orEmpty(), done = w.progress?.first ?: 0, total = w.progress?.second ?: 0, count = count,
                            onClick = { openWork(vm, w) })
                    }
                }, Modifier.testTag("home-running"))
            }
            if (loading) LoadingShelf(stringResource(R.string.home_your_day))
            if (back.isNotEmpty()) Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                ShelfLabel(stringResource(R.string.home_came_back))
                val rows = back.take(3).map { w ->
                    @Composable {
                        val title = w.title.ifEmpty { stringResource(R.string.question_default_title) }
                        // a finished request is the thing it gave, with its face (PH-G1); its verb waits on the Mac's verbs
                        if (w.thing != null) com.ferb.design.components.ThingRow(com.ferb.app.model.ThingFaces.of(w.thing), title, w.detail,
                            onClick = { openWork(vm, w) })
                        else CameBackRow(w.kind, title, w.detail, onClick = { openWork(vm, w) })
                    }
                }
                val more = back.size - 3
                ShelfCard(if (more > 0) rows + listOf(@Composable { ShelfMore(stringResource(R.string.home_more, more)) { vm.choose(PhoneTab.TASKS) } }) else rows,
                    Modifier.testTag("home-came-back"))
            }
            HomeComposer(vm, draft, placeholder, host, ui)
        }
    }
}

/** Home's composer: the chat's, with no work row (the Running shelf says it) and no question docked (Needs you has it). */
@Composable
private fun HomeComposer(vm: FerbViewModel, draft: String, placeholder: String, host: Host, ui: UiState) {
    Composer(vm, draft, placeholder, Modifier, host, running = null, alerts = ui)
}

private fun openWork(vm: FerbViewModel, item: WorkItem) {
    if (item.approvalId != null) vm.goToQuestion(item.approvalId) else vm.openChat()
}

/** "%1$d of %2$d" as a function for a running row's count. */
@Composable
private fun progressWords(): (Int, Int) -> String {
    val res = androidx.compose.ui.platform.LocalContext.current.resources
    return remember(res) { { a, b -> res.getString(R.string.progress, a, b) } }
}
