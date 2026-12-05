package com.ferb.design.components

import com.ferb.design.liveShimmer
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.animation.togetherWith
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.ferb.design.FerbIcon
import com.ferb.design.FerbIcons
import com.ferb.design.FerbType
import com.ferb.design.Ink

// The work row above the message box (kb PHN-725; FERB.app ChatBody.swift WorkRowView, TaskActivityBubble.swift):
// "1 active task · 1 paused" (no time, APP-1156), the round live pictures of the first two tasks with their amber ring and dot,
// and "View tasks"; no "+N" (APP-1229). A picture opens, over the chat, the task's short view (the larger picture, its
// title, what it is doing now, and the way to watch it full screen or stop it) when one task runs, else the list of
// every running task, each opening its short view. Only View tasks goes to the Tasks tab.

/** One running task as the work row shows it. [picture]: its live picture while one is shown (in memory only). */
@Immutable
data class WorkTask(
    val key: String,
    val title: String,
    val line: String,
    val waiting: Boolean = false,
    val paused: Boolean = false,
    val picture: ImageBitmap? = null,
)

/** The row's words (FERB.app's WorkRowWords): "1 active task" … "1 active task · 1 paused · 1 kept going"; no time. */
data class WorkWords(val text: String) {
    companion object {
        fun of(active: Int, paused: Int, kept: Int): WorkWords {
            fun tasks(n: Int) = if (n == 1) "task" else "tasks"
            return WorkWords(buildList {
                if (active > 0) add("$active active ${tasks(active)}")
                if (paused > 0) add(if (active > 0) "$paused paused" else "$paused paused ${tasks(paused)}")
                if (kept > 0) add("$kept kept going")
            }.joinToString(" · "))
        }
    }
}

/**
 * The work row (FERB.app's WorkRowView; the redesign's phonechat.workrow): on FERB's dark capsule so its words read on
 * every sky, the first two tasks' round live pictures overlapping, a paused glyph when nothing runs, the count in words
 * (what is paused in soft blue) with the spinner after it, and View tasks, 44 to hit. No time (APP-1156). No "+N" (the
 * owner, 2026-12-05, APP-1229: "also no +N, why its there??? i just meant click on 'View tasks' goes to the Tasks tab
 * and the preview bubble opens its view/list"): the count in words says how many run.
 */
// decision: APP-1229
@Composable
fun ActiveWorkRow(
    words: WorkWords,
    running: Boolean,
    tasks: List<WorkTask>,
    onPicture: (WorkTask) -> Unit,
    onViewTasks: () -> Unit,
    modifier: Modifier = Modifier,
    viewTasks: String = "View tasks",
    /** The word that marks what is paused in [words] ("paused"): drawn in soft blue. */
    paused: String = "paused",
) {
    val shown = tasks.take(2)
    Row(
        modifier.fillMaxWidth().heightIn(min = 44.dp).background(com.ferb.design.LocalFerb.current, CircleShape)
            .padding(start = if (shown.isNotEmpty()) 7.dp else 14.dp, end = 14.dp),
        horizontalArrangement = Arrangement.spacedBy(10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (shown.isNotEmpty()) Row(horizontalArrangement = Arrangement.spacedBy((-8).dp)) {
            for (t in shown) PreviewCircle(t.picture, label = "Live preview of ${t.title}", onClick = { onPicture(t) })
        }
        if (!running) PausedGlyph(15.dp)
        Row(Modifier.weight(1f), horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
            val text = androidx.compose.ui.text.buildAnnotatedString {
                words.text.split(" · ").forEachIndexed { i, piece ->
                    pushStyle(androidx.compose.ui.text.SpanStyle(color = if (paused in piece) com.ferb.design.PhoneTone.blueOnFerb else com.ferb.design.PhoneTone.onFerbDim))
                    append((if (i > 0) " · " else "") + piece)
                    pop()
                }
            }
            androidx.compose.foundation.text.BasicText(text, Modifier.weight(1f, fill = false), style = FerbType.role(com.ferb.design.PhoneInk.NOTE, com.ferb.design.PhoneTone.onFerbDim),
                maxLines = 1, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
            if (running) Spinner(11.dp, com.ferb.design.PhoneTone.onFerbDim)
        }
        Box(Modifier.heightIn(min = 44.dp).pressable(onViewTasks, label = viewTasks), contentAlignment = Alignment.Center) {
            PhoneText(viewTasks, com.ferb.design.PhoneInk.LABEL, Ink.white, maxLines = 1)
        }
    }
}

/**
 * Every running task, as the work row's picture opens them over the chat when more than one runs (APP-1229; FERB.app's
 * list of the other tasks, TaskActivityBubble.otherTasks): rows straight on the sheet, a hairline between each two, each
 * its round live picture, its name, what it does now (amber while it waits for him; nothing yet for a task started
 * elsewhere) and the chevron; a tap opens its short view.
 */
// decision: APP-1229
@Composable
fun RunningTasksList(tasks: List<WorkTask>, onTask: (WorkTask) -> Unit, modifier: Modifier = Modifier) {
    RowStack(tasks.map { t ->
        @Composable {
            Row(
                Modifier.fillMaxWidth().pressable({ onTask(t) }, label = t.title).semantics(mergeDescendants = true) {}
                    .heightIn(min = 56.dp).padding(vertical = 8.dp).testTag("running-task"),
                horizontalArrangement = Arrangement.spacedBy(14.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                PreviewCircle(t.picture, size = 30.dp, label = "Live preview of ${t.title}")
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    PhoneText(t.title, com.ferb.design.PhoneInk.STRONG, com.ferb.design.PhoneTone.onPaper, maxLines = 2)
                    if (t.line.isNotEmpty()) PhoneText(t.line, com.ferb.design.PhoneInk.NOTE,
                        if (t.waiting) com.ferb.design.PhoneTone.amberOnPaper else com.ferb.design.PhoneTone.onPaperDim, maxLines = 2)
                }
                PaperOpens()
            }
        }
    }, modifier, inset = 44.dp)
}

/** A paused task's mark where a running one has its spinner (the lab's pause.circle, in FERB's dim ink). */
@Composable
fun PausedGlyph(size: androidx.compose.ui.unit.Dp) {
    val ink = com.ferb.design.PhoneTone.onFerbDim
    Box(Modifier.size(size).border(1.5.dp, ink, CircleShape).semantics { contentDescription = "Paused" }, contentAlignment = Alignment.Center) {
        Row(horizontalArrangement = Arrangement.spacedBy(2.dp)) {
            Box(Modifier.size(2.dp, size * 0.4f).background(ink))
            Box(Modifier.size(2.dp, size * 0.4f).background(ink))
        }
    }
}

/** A task's round live picture (the redesign's PreviewCircle): its amber ring and dot; a small spinner until a frame comes. */
@Composable
fun RoundPicture(task: WorkTask, size: androidx.compose.ui.unit.Dp, modifier: Modifier = Modifier) {
    PreviewCircle(task.picture, modifier, size, label = "Live preview of ${task.title}")
}

/** Where a task's Stop stands in its short view or Watch live (the redesign's phonemore.sheet.task, phonemore.live). */
enum class StopStage { IDLE, ASKING, STOPPING, STOPPED }

/** The words of Stop's question and phases, the same on both phones (strings.xml task_stop_*). */
@Immutable
data class StopWords(
    val stop: String = "Stop",
    val ask: String = "Stop this task? What FERB found so far stays in the chat.",
    val keepGoing: String = "Keep going",
    val stopTask: String = "Stop task",
    val stopping: String = "Stopping",
    val stopped: String = "Stopped",
)

/** The short view's own lines (the redesign's phonemore.sheet.task), the same on both phones (strings.xml task_short_*). */
@Immutable
data class ShortWords(
    val waitingPicture: String = "Waiting for the first picture…",
    val stopping: String = "Stopping on your Mac",
    val stopped: String = "Stopped.",
    val stoppedKept: String = "What FERB found so far stays in the chat.",
    val waitingAnswer: String = "Waiting for your answer in the chat",
)

/**
 * A task's short view (FERB.app's TaskShortView; the redesign's phonemore.sheet.task): its larger picture in the paper's
 * grey well (or why there is none), what it is doing now with the spinner after it (amber while it waits for him), its
 * steps' track and count, Watch live and Stop. Stop is red words on a pale red wash and asks first, in the sheet itself
 * ([StopStage.ASKING]: "Stop this task?" with Keep going and Stop task); then "Stopping" with the spinner, then
 * "Stopped" with the tick. Shown in a sheet; the screen is kept out of screenshots while it shows.
 */
@Composable
fun TaskShortView(
    task: WorkTask,
    empty: String?,
    onWatch: (() -> Unit)?,
    onStop: (() -> Unit)?,
    watchLive: String = "Watch live",
    words: StopWords = StopWords(),
    stage: StopStage = StopStage.IDLE,
    onAsk: ((Boolean) -> Unit)? = null,
    progress: Pair<Int, Int>? = null,
    /** The step under way and how many ("2 of 3"); stopped, how many were done ("1 of 3 done"). */
    count: (Int, Int) -> String = { a, b -> "$a of $b" },
    countDone: (Int, Int) -> String = { a, b -> "$a of $b done" },
    /** The open question this task waits on (its summary in strong black); the sheet's title then says FERB has one. */
    question: String? = null,
    short: ShortWords = ShortWords(),
) {
    val stopped = stage == StopStage.STOPPED
    val stopping = stage == StopStage.STOPPING
    val asks = question != null && !stopped && !stopping
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(16.dp)) {
        Box(Modifier.fillMaxWidth().aspectRatio(16f / 10f).clip(RoundedCornerShape(com.ferb.design.PhoneRadius.inner))
            .background(com.ferb.design.PhoneTone.paperFill), contentAlignment = Alignment.Center) {
            task.picture?.let {
                Image(it, "Live preview of ${task.title}", Modifier.fillMaxSize().padding(6.dp).clip(RoundedCornerShape(com.ferb.design.PhoneRadius.inner - 6.dp))
                    .alpha(if (stopped) 0.5f else 1f), contentScale = ContentScale.Fit)
            } ?: empty?.let {
                PhoneText(it, com.ferb.design.PhoneInk.NOTE, com.ferb.design.PhoneTone.onPaperDim, Modifier.padding(horizontal = 24.dp),
                    align = androidx.compose.ui.text.style.TextAlign.Center)
            } ?: run {
                // no picture came: waiting for it while the task runs; once stopped, the well stays empty
                if (!stopped) PaperLoader(short.waitingPicture)
            }
        }
        Column(Modifier.fillMaxWidth().semantics(mergeDescendants = true) { liveRegion = LiveRegionMode.Polite },
            verticalArrangement = Arrangement.spacedBy(8.dp)) {
            when {
                asks -> {
                    PhoneText(question!!, com.ferb.design.PhoneInk.STRONG, Ink.black)
                    PhoneText(short.waitingAnswer, com.ferb.design.PhoneInk.NOTE, com.ferb.design.PhoneTone.amberOnPaper)
                }
                stopped -> {
                    PhoneText(short.stopped, com.ferb.design.PhoneInk.BODY, Ink.black)
                    PhoneText(short.stoppedKept, com.ferb.design.PhoneInk.NOTE, com.ferb.design.PhoneTone.onPaperDim)
                }
                else -> Row(horizontalArrangement = Arrangement.spacedBy(7.dp), verticalAlignment = Alignment.CenterVertically) {
                    val line = if (stopping) short.stopping else task.line
                    // the live line sweeps with no spinner after it (APP-1186); "Stopping on your Mac" keeps its spinner
                    val live = !stopping && !task.waiting && !task.paused && line.isNotEmpty()
                    PhoneText(line, if (task.waiting && !stopping) com.ferb.design.PhoneInk.NOTE else com.ferb.design.PhoneInk.BODY,
                        if (task.waiting && !stopping) com.ferb.design.PhoneTone.amberOnPaper else Ink.black,
                        Modifier.weight(1f, fill = false).liveShimmer(live, Ink.black, com.ferb.design.PhoneInk.BODY.size), maxLines = 2)
                    if (stopping) Spinner(12.dp, Ink.black)
                }
            }
            progress?.takeIf { it.second > 1 }?.let { (done, total) ->
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                    PaperStepTrack(done, total, working = !task.paused && !stopped, modifier = Modifier.width(60.dp))
                    PhoneText(if (stopped) countDone(done, total) else count(minOf(done + 1, total), total), com.ferb.design.PhoneInk.CAPTION,
                        com.ferb.design.PhoneTone.onPaperDim)
                }
            }
        }
        StopControls(words, stage, onAsk, onStop, onDark = false) {
            Pill(watchLive, Modifier.weight(1f), PillKind.GREY, FerbIcons.eye, 46.dp, onClick = onWatch)
        }
    }
}

/**
 * Stop's controls, as the short view and Watch live draw them: at rest, [other] (Watch live, or Close) and Stop in red;
 * asking, the question in words with Keep going (grey) and Stop task (red); then Stop task at work ("Stopping" with the
 * spinner), then done ("Stopped" with the tick). On FERB's dark page the red is the soft red on a deep red wash.
 */
@Composable
fun StopControls(
    words: StopWords,
    stage: StopStage,
    onAsk: ((Boolean) -> Unit)?,
    onStop: (() -> Unit)?,
    onDark: Boolean,
    other: @Composable androidx.compose.foundation.layout.RowScope.() -> Unit,
) {
    val height = if (onDark) 48.dp else 46.dp
    androidx.compose.animation.AnimatedContent(stage, Modifier.fillMaxWidth(), transitionSpec = {
        androidx.compose.animation.fadeIn(com.ferb.design.KitMotion.quick()) togetherWith androidx.compose.animation.fadeOut(com.ferb.design.KitMotion.quick())
    }, label = "stop") { s ->
        androidx.compose.runtime.CompositionLocalProvider(LocalOnFerb provides onDark) {
            when (s) {
                StopStage.ASKING -> Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    PhoneText(words.ask, if (onDark) com.ferb.design.PhoneInk.BODY else com.ferb.design.PhoneInk.NOTE,
                        if (onDark) Ink.white else com.ferb.design.PhoneTone.onPaperDim)
                    Row(horizontalArrangement = Arrangement.spacedBy(if (onDark) 8.dp else 10.dp)) {
                        Pill(words.keepGoing, Modifier.weight(1f), PillKind.GREY, height = height, onClick = { onAsk?.invoke(false) })
                        Pill(words.stopTask, Modifier.weight(1f).testTag("stop-task"), PillKind.RED, FerbIcons.stop, height, onClick = onStop)
                    }
                }
                StopStage.STOPPING -> Pill(words.stopTask, kind = PillKind.RED, height = height, phase = ActionPhase.Working(words.stopping), onClick = null)
                StopStage.STOPPED -> Pill(words.stop, kind = PillKind.GREY, height = height, phase = ActionPhase.Done(words.stopped), onClick = null)
                StopStage.IDLE -> Row(horizontalArrangement = Arrangement.spacedBy(if (onDark) 8.dp else 10.dp)) {
                    other()
                    Pill(words.stop, Modifier.weight(1f).testTag("stop"), PillKind.RED, FerbIcons.stop, height,
                        onClick = if (onAsk != null) ({ onAsk(true) }) else onStop)
                }
            }
        }
    }
}
