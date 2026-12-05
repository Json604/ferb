package com.ferb.app.ui

import androidx.compose.animation.animateContentSize
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.ferb.app.FerbViewModel
import com.ferb.app.R
import com.ferb.app.UiState
import com.ferb.app.model.TaskLine
import com.ferb.app.model.TaskList
import com.ferb.app.model.TaskTone
import com.ferb.app.model.TaskWords
import com.ferb.design.LocalFerb
import com.ferb.design.PhoneInk
import com.ferb.design.PhoneRadius
import com.ferb.design.PhoneTone
import com.ferb.design.components.ActionPhase
import com.ferb.design.components.LocalSkyInk
import com.ferb.design.components.PhaseLabel
import com.ferb.design.components.PhoneTab
import com.ferb.design.components.PhoneText
import com.ferb.design.components.TopBar
import com.ferb.design.components.pressable
import com.ferb.design.liveShimmer
import com.ferb.design.verticalScrollWithBar
import com.ferb.mobile.LinkPhase

/**
 * The Tasks tab as FERB.app's Tasks list (TaskList.swift TaskListView; the owner, 2026-12-05, kb PHN-900: "why not
 * like mac???"): the count line, then each task one compact card on FERB's dark surface, tinted amber while it asks,
 * red when it couldn't finish, blue while paused: its name, then its state in its colour with Inspect and, while it
 * is still going, Stop task on the same line; Answer request under them while a question waits on it. Inspect opens
 * its details in place (Hide details folds them); a tap never opens the chat or another day.
 */
// decision: PHN-900
@Composable
internal fun TasksTab(vm: FerbViewModel, ui: UiState, onTab: (PhoneTab) -> Unit, onProfile: () -> Unit) {
    val words = taskWords()
    val lines = remember(ui.work, words) { TaskList.lines(ui.work, words) }
    // one task inspected at a time, as FERB.app's inspectedTaskID
    val inspected = rememberSaveable { mutableStateOf<String?>(null) }
    val loading = ui.work.isEmpty && ui.status == null && ui.link?.phase != LinkPhase.ONLINE && !ui.linkLost
    val sky = LocalSkyInk.current
    Column(Modifier.fillMaxSize()) {
        TopBar(PhoneTab.TASKS, waiting = null, onTab = onTab, onProfile = onProfile)
        Column(
            Modifier.weight(1f).verticalScrollWithBar().padding(horizontal = 16.dp).padding(bottom = 16.dp).testTag("task-list"),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            if (ui.linkLost && lines.isNotEmpty()) {
                com.ferb.design.components.PhoneStatus(stringResource(R.string.tasks_last_heard), Modifier.padding(top = 4.dp),
                    mark = com.ferb.design.components.StatusMark.ATTENTION)
            }
            if (!loading && lines.isNotEmpty()) {
                val c = TaskList.counts(lines)
                val count = buildList {
                    add(stringResource(R.string.tl_active, c.active))
                    if (c.paused > 0) add(stringResource(R.string.tl_paused, c.paused))
                    if (c.kept > 0) add(stringResource(R.string.tl_kept, c.kept))
                }.joinToString(" · ")
                PhoneText(count, PhoneInk.STATUS, sky.dim, Modifier.fillMaxWidth().padding(start = 8.dp, top = 10.dp, bottom = 2.dp).testTag("task-count"))
            }
            when {
                loading -> repeat(3) { i ->
                    Column(Modifier.fillMaxWidth().background(LocalFerb.current, RoundedCornerShape(PhoneRadius.inner)).padding(16.dp),
                        verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        com.ferb.design.components.PhoneSkeleton(width = listOf(190, 150, 210)[i].dp, height = 13.dp)
                        com.ferb.design.components.PhoneSkeleton(width = listOf(120, 160, 100)[i].dp, height = 11.dp)
                    }
                }
                lines.isEmpty() -> com.ferb.design.components.EmptySky(stringResource(R.string.tasks_empty))
                else -> for (line in lines) {
                    androidx.compose.runtime.key(line.key) {
                        TaskCard(vm, ui, line, open = inspected.value == line.key) {
                            inspected.value = if (inspected.value == line.key) null else line.key
                        }
                    }
                }
            }
        }
    }
}

/** The state words in the app's strings (strings.xml tl_*). */
@Composable
private fun taskWords(): TaskWords {
    val res = androidx.compose.ui.platform.LocalContext.current.resources
    return remember(res) {
        TaskWords(
            sending = res.getString(R.string.tl_sending), needsAnswer = res.getString(R.string.tl_needs_answer),
            working = res.getString(R.string.tl_working), done = res.getString(R.string.tl_done), gaps = res.getString(R.string.tl_gaps),
            failed = res.getString(R.string.tl_failed), failedWhy = { res.getString(R.string.tl_failed_why, it) },
            stoppedByYou = res.getString(R.string.tl_stopped_by_you), stopped = res.getString(R.string.tl_stopped),
            notFinished = res.getString(R.string.tl_not_finished), paused = res.getString(R.string.tr_paused),
            pausedWhy = { res.getString(R.string.tl_paused_why, it) }, keptGoing = res.getString(R.string.tl_kept_going),
            unknown = res.getString(R.string.tl_unknown),
        )
    }
}

/** One task (FERB.app's TaskListView.row): its name, its state, Inspect, Stop task, Answer request, its details. */
@Composable
private fun TaskCard(vm: FerbViewModel, ui: UiState, line: TaskLine, open: Boolean, onInspect: () -> Unit) {
    val item = line.item
    val shape = RoundedCornerShape(PhoneRadius.inner)
    Column(
        Modifier.fillMaxWidth().background(LocalFerb.current, shape).background(line.tint.wash, shape)
            .padding(horizontal = 16.dp, vertical = 12.dp).animateContentSize().testTag("task:${line.key}"),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        PhoneText(item.title.ifEmpty { stringResource(R.string.question_default_title) }, PhoneInk.STRONG, PhoneTone.onFerb,
            maxLines = if (open) Int.MAX_VALUE else 2)
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Box(Modifier.weight(1f)) { StateWords(line) }
            RowPill(stringResource(if (open) R.string.tl_hide else R.string.tl_inspect), onClick = onInspect)
            val id = item.taskId
            if (line.ongoing && id != null) {
                val stopping = "stop:$id" in ui.busy
                RowPill(stringResource(R.string.task_stop_yes),
                    phase = if (stopping) ActionPhase.Working(stringResource(R.string.task_stopping)) else ActionPhase.Idle) { vm.stop(id) }
            }
        }
        val question = line.question
        if (question != null) {
            // the question waits on today's composer: Answer request goes to it there (kb PHN-770, APP-1161)
            RowPill(stringResource(R.string.tl_answer), primary = true) { vm.goToQuestion(question) }
        }
        if (open) Details(vm, line)
    }
}

/** The state in its colour (FERB.app's TaskListView.status): amber asks, red couldn't, blue paused, the live line sweeping. */
@Composable
private fun StateWords(line: TaskLine) {
    val faint = PhoneTone.onFerbDim.copy(alpha = 0.7f)
    when (line.tone) {
        TaskTone.ASKS -> PhoneText(line.words, PhoneInk.STATUS, PhoneTone.amber, maxLines = 2)
        TaskTone.GAPS -> PhoneText(line.words, PhoneInk.STATUS.size, FontWeight.SemiBold, PhoneTone.amber, maxLines = 2)
        TaskTone.FAILED -> PhoneText(line.words, PhoneInk.STATUS, PhoneTone.redOnFerb, maxLines = 2)
        TaskTone.PAUSED -> PhoneText(line.words, PhoneInk.STATUS, PhoneTone.blueOnFerb, maxLines = 2)
        TaskTone.RUNNING -> PhoneText(line.words, PhoneInk.STATUS, PhoneTone.onFerbDim,
            Modifier.liveShimmer(true, PhoneTone.onFerbDim, PhoneInk.STATUS.size), maxLines = 2)
        // a finished task's words alone, no green tick (APP-1185)
        TaskTone.DONE -> PhoneText(line.words, PhoneInk.STATUS, PhoneTone.onFerbDim, maxLines = 2)
        TaskTone.OTHER -> PhoneText(line.words, PhoneInk.STATUS, faint, maxLines = 2)
    }
}

/**
 * What Inspect shows in place (FERB.app's TaskListView.details): what FERB answered, the task's id, what it did so far,
 * and How it went (the request's trail, read when it opens) where FERB.app opens the full task record.
 */
@Composable
private fun Details(vm: FerbViewModel, line: TaskLine) {
    val item = line.item
    val faint = PhoneTone.onFerbDim.copy(alpha = 0.7f)
    Column(Modifier.fillMaxWidth().testTag("task-details"), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Box(Modifier.fillMaxWidth().height(1.dp).background(Color.White.copy(alpha = 0.1f)))
        val answer = item.answer.ifBlank { if (line.ongoing) "" else item.detail }
        if (answer.isNotBlank()) PhoneText(answer, PhoneInk.NOTE, PhoneTone.onFerb.copy(alpha = 0.88f))
        val id = item.taskId
        if (id != null) {
            androidx.compose.foundation.text.BasicText(stringResource(R.string.tl_task, id),
                style = TextStyle(fontFamily = FontFamily.Monospace, fontSize = 11.sp, color = faint))
        }
        if (item.activity.isNotEmpty()) Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
            for (a in item.activity) PhoneText(a, PhoneInk.CAPTION, PhoneTone.onFerbDim)
        }
        if (id != null) RowPill(stringResource(R.string.trail_title)) { vm.showTrail(id) }
        else PhoneText(stringResource(R.string.tl_no_task_yet), PhoneInk.CAPTION, faint)
    }
}

/** A small capsule on the task's card (FERB.app's compact quiet button; [primary] white with black words). */
@Composable
private fun RowPill(title: String, primary: Boolean = false, phase: ActionPhase = ActionPhase.Idle, onClick: () -> Unit) {
    val ink = if (primary) Color.Black else Color.White
    Box(
        Modifier.pressable(if (phase is ActionPhase.Working) null else onClick, label = title)
            .heightIn(min = 32.dp)
            .background(if (primary) Color.White else PhoneTone.ferbFill, CircleShape)
            .padding(horizontal = 14.dp)
            .semantics(mergeDescendants = true) {},
        contentAlignment = Alignment.Center,
    ) {
        PhaseLabel(title, phase, PhoneInk.LABEL, ink, spinner = 11.dp)
    }
}
