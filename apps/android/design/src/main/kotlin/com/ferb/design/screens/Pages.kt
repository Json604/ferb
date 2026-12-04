package com.ferb.design.screens

import com.ferb.design.liveShimmer
import com.ferb.design.verticalScrollWithBar

import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.animation.core.animateFloat
import androidx.compose.runtime.getValue
import androidx.compose.ui.layout.layout
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.ui.graphics.Color
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.border
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.dp
import com.ferb.design.FerbIcon
import com.ferb.design.FerbIcons
import com.ferb.design.FerbType
import com.ferb.design.Ink
import com.ferb.design.Phone
import com.ferb.design.launchTarget
import com.ferb.design.components.Card
import com.ferb.design.components.CardRow
import com.ferb.design.components.Divide
import com.ferb.design.components.FerbBubble
import com.ferb.design.components.FerbMark
import com.ferb.design.components.FileIcon
import com.ferb.design.components.LinkKind
import com.ferb.design.components.LinkPicture
import com.ferb.design.components.LocalSkyInk
import com.ferb.design.components.Mark
import com.ferb.design.components.MarkKind
import com.ferb.design.components.Opens
import com.ferb.design.components.OwnerBubble
import com.ferb.design.components.PairAction
import com.ferb.design.components.PairStep
import com.ferb.design.components.PairingCode
import com.ferb.design.components.PhoneComposer
import com.ferb.design.components.PhoneTab
import com.ferb.design.components.PhoneText
import com.ferb.design.components.Pill
import com.ferb.design.components.PillKind
import com.ferb.design.components.PlanPart
import com.ferb.design.components.RowIcon
import com.ferb.design.components.SkyLabel
import com.ferb.design.components.TaskCard
import com.ferb.design.components.TopBar
import com.ferb.design.components.TypingDots
import com.ferb.design.components.pressable
import com.ferb.design.components.PaperStepTrack
import com.ferb.design.components.BreathingDot

// The pages (MobileScreens.swift "Pages"). Stateless: the app passes what to show; the lab's own wording stays as
// the defaults where it is the design's and not data.

/** A row of work: its mark, title and detail. */
data class WorkRow(val kind: MarkKind, val title: String, val detail: String, val value: String? = null,
                   /** Steps done and how many (the redesign's track under a running row); null: no count. */
                   val progress: Pair<Int, Int>? = null,
                   /** Paused (phonemore.tasks Long work): a still, hollow mark, a grey title, [pausedWord] leading the line. */
                   val paused: Boolean = false,
                   val pausedWord: String = "Paused")

/** The home screen's words (Words.swift HomeTexts); the app chooses them. */
data class HomeTexts(
    val greeting: String,
    val subline: String,
    val away: String = "While you were away",
    val placeholder: String = "Ask FERB",
    val chat: String? = null,
)

/**
 * MobileScreens.swift HomePage: the sky, a greeting, and what happened while the owner was away: questions first,
 * then failures, then what finished, at most three. Nothing happened: no list and no box, only the sky and the
 * message box (the empty state).
 */
@Composable
fun HomePage(
    texts: HomeTexts,
    away: List<WorkRow>,
    insets: PhoneInsets = PhoneInsets.Lab,
    typed: String? = null,
    onTab: ((PhoneTab) -> Unit)? = null,
    onProfile: (() -> Unit)? = null,
    onRow: ((Int) -> Unit)? = null,
    onMore: (() -> Unit)? = null,
    composer: (@Composable (Modifier) -> Unit)? = null,
    /** Not from the lab: the way back to earlier days' messages on a new day (kb PHN-626); none by default. */
    earlier: String? = null,
    onEarlier: (() -> Unit)? = null,
    /**
     * Not from the lab: a card FERB keeps live above the box (the memory import's progress while one runs, kb MEM-457),
     * drawn with the modifier given; none by default.
     */
    live: (@Composable (Modifier) -> Unit)? = null,
    /** Not from the lab: the temporary chat's dashed bubble in the top bar (none by default). */
    temporary: com.ferb.design.components.TemporaryToggle? = null,
) {
    val ink = LocalSkyInk.current
    Column(Modifier.fillMaxSize()) {
        TopBar(PhoneTab.CHAT, waiting = if (away.any { it.kind == MarkKind.ASKING }) PhoneTab.TASKS else null, onTab = onTab, onProfile = onProfile,
            temporary = temporary)
        if (earlier != null) com.ferb.design.components.EarlierLink(earlier, Modifier.padding(top = 10.dp), onEarlier)
        Column(Modifier.padding(start = 22.dp, end = 22.dp, top = 70.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            PhoneText(texts.greeting, FerbType.Role.greeting, FerbType.Medium, ink.top, Modifier.semantics { heading() })
            PhoneText(texts.subline, FerbType.Role.subline, FerbType.Medium, ink.top)
        }
        if (texts.chat != null) {
            FerbBubble(texts.chat, Modifier.padding(start = 16.dp, end = 16.dp, top = 22.dp), maxWidth = 300.dp)
        }
        Spacer(Modifier.weight(1f))
        Column(Modifier.paddingOverBottom(insets, 8.dp, start = 16.dp, end = 16.dp)) {
            live?.invoke(Modifier.padding(bottom = 12.dp))
            if (away.isNotEmpty()) {
                SkyLabel(texts.away)
                Card {
                    away.take(3).forEachIndexed { i, row ->
                        if (i > 0) Divide()
                        CardRow(row.title, row.detail, onClick = onRow?.let { { it(i) } }, leading = { Mark(row.kind) }, trailing = { if (row.kind != MarkKind.DONE) Opens() })
                    }
                    if (away.size > 3) {
                        Divide()
                        PhoneText("${away.size - 3} more in Tasks", 14.5f, FerbType.Medium, Ink.detail,
                            Modifier.fillMaxWidth().pressable(onMore).padding(horizontal = 14.dp, vertical = 12.dp))
                    }
                }
            }
            if (composer != null) composer(Modifier.padding(top = 12.dp))
            else PhoneComposer(Modifier.padding(top = 12.dp), placeholder = texts.placeholder, typed = typed)
        }
    }
}

/** One thing in the chat. */
sealed interface ChatItem {
    data class Owner(val text: String) : ChatItem
    data class Ferb(val text: String) : ChatItem
    data class Task(val headline: String, val progress: String, val parts: List<PlanPart>) : ChatItem
    data object Typing : ChatItem
}

/** MobileScreens.swift ChatPage: tabs at the top, the conversation, and the composer to add to it. */
@Composable
fun ChatPage(items: List<ChatItem>, insets: PhoneInsets = PhoneInsets.Lab, waiting: PhoneTab? = PhoneTab.TASKS, typingTimeMillis: Long? = null) {
    Column(Modifier.fillMaxSize()) {
        TopBar(PhoneTab.CHAT, waiting = waiting)
        Column(
            Modifier.weight(1f).fillMaxWidth().verticalScrollWithBar().padding(start = 16.dp, end = 16.dp, top = 16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            for (item in items) when (item) {
                is ChatItem.Owner -> OwnerBubble(item.text)
                is ChatItem.Ferb -> FerbBubble(item.text)
                is ChatItem.Task -> TaskCard(item.headline, item.progress, item.parts)
                ChatItem.Typing -> TypingDots(timeMillis = typingTimeMillis)
            }
        }
        PhoneComposer(Modifier.paddingOverBottom(insets, 8.dp, start = 16.dp, end = 16.dp), placeholder = "Add to this")
    }
}

/** A labelled group of rows on the sky. */
data class WorkGroup(val label: String, val rows: List<WorkRow>)

/**
 * The Tasks tab (the redesign's phonemore.tasks): what waits for him on FERB's dark card under the deep amber tint, its
 * line in amber; what runs and what finished on white cards, each row with its mark (a shape as well as a colour), its
 * title, its line (a running one in code's words with the spinner after it, a failure's reason in red and never cut)
 * and, from two steps on, its count with a track that fills only when a step really ends. While the list is on its way,
 * rows in the shape of tasks; [note] says when it is what the phone last heard.
 */
@Composable
fun TasksPage(
    groups: List<WorkGroup>,
    waiting: PhoneTab? = PhoneTab.TASKS,
    onTab: ((PhoneTab) -> Unit)? = null,
    onProfile: (() -> Unit)? = null,
    onRow: ((group: Int, row: Int) -> Unit)? = null,
    empty: (@Composable () -> Unit)? = null,
    loading: Boolean = false,
    note: String? = null,
) {
    Column(Modifier.fillMaxSize()) {
        TopBar(PhoneTab.TASKS, waiting = waiting, onTab = onTab, onProfile = onProfile)
        Column(Modifier.weight(1f).verticalScrollWithBar().padding(horizontal = 16.dp).padding(bottom = 16.dp)) {
            if (note != null) com.ferb.design.components.PhoneStatus(note, Modifier.padding(top = 4.dp), mark = com.ferb.design.components.StatusMark.ATTENTION)
            if (loading) {
                for (rows in listOf(3, 2)) {
                    Box(Modifier.padding(start = 8.dp, top = 22.dp, bottom = 10.dp)) { com.ferb.design.components.PhoneSkeleton(width = if (rows == 3) 110.dp else 80.dp, height = 13.dp) }
                    Card(padding = 14.dp) {
                        for (i in 0 until rows) {
                            if (i > 0) Box(Modifier.fillMaxWidth().padding(start = 38.dp).height(1.dp).background(Ink.line))
                            Row(Modifier.fillMaxWidth().padding(vertical = 15.dp), horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                                Box(Modifier.size(24.dp).background(Ink.fill, CircleShape))
                                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                    com.ferb.design.components.PhoneSkeleton(width = listOf(170, 140, 190)[i].dp, height = 13.dp, onPaper = true)
                                    com.ferb.design.components.PhoneSkeleton(width = listOf(230, 200, 160)[i].dp, height = 11.dp, onPaper = true)
                                }
                            }
                        }
                    }
                }
            } else if (groups.isEmpty()) empty?.invoke()
            groups.forEachIndexed { g, group ->
                SkyLabel(group.label)
                val asks = group.rows.all { it.kind == MarkKind.ASKING }
                if (asks) {
                    // what waits for him: FERB's card under the deep amber tint, white words, its line in amber
                    val shape = RoundedCornerShape(com.ferb.design.PhoneRadius.card)
                    Column(Modifier.fillMaxWidth().background(com.ferb.design.LocalFerb.current, shape).background(com.ferb.design.Tint.ASKS.wash, shape)
                        .padding(horizontal = 16.dp, vertical = 3.dp)) {
                        group.rows.forEachIndexed { i, row ->
                            if (i > 0) Box(Modifier.fillMaxWidth().height(1.dp).background(Color.White.copy(alpha = 0.1f)))
                            TaskRow(row, onAmber = true, onClick = onRow?.let { { it(g, i) } })
                        }
                    }
                } else Card(padding = 14.dp) {
                    group.rows.forEachIndexed { i, row ->
                        if (i > 0) Box(Modifier.fillMaxWidth().padding(start = 38.dp).height(1.dp).background(Ink.line))
                        TaskRow(row, onClick = onRow?.let { { it(g, i) } })
                    }
                }
            }
        }
    }
}

/** One task in the list (the lab's TaskRow): its mark, title, line, count and track, and the chevron. */
@Composable
fun TaskRow(row: WorkRow, onAmber: Boolean = false, onClick: (() -> Unit)? = null) {
    val ink = if (onAmber) Color.White else if (row.paused) com.ferb.design.PhoneTone.onPaperDim else Ink.black
    val dim = if (onAmber) com.ferb.design.Tint.ASKS.inkDim else com.ferb.design.PhoneTone.onPaperDim
    Row(Modifier.fillMaxWidth().pressable(onClick, label = row.title).semantics(mergeDescendants = true) {}.padding(vertical = 13.dp),
        horizontalArrangement = Arrangement.spacedBy(14.dp)) {
        if (!onAmber) TaskMark(row.kind, Modifier.padding(top = 1.dp), paused = row.paused)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(5.dp)) {
            PhoneText(row.title, com.ferb.design.PhoneInk.STRONG, ink)
            when {
                // paused on white: dim and still, the word "Paused" doing the work
                row.paused && !onAmber -> androidx.compose.foundation.text.BasicText(androidx.compose.ui.text.buildAnnotatedString {
                    pushStyle(androidx.compose.ui.text.SpanStyle(fontWeight = androidx.compose.ui.text.font.FontWeight.SemiBold, color = com.ferb.design.PhoneTone.onPaperDim))
                    append(row.pausedWord)
                    pop()
                    if (row.detail.isNotEmpty()) append(". " + row.detail)
                }, style = FerbType.role(com.ferb.design.PhoneInk.NOTE, com.ferb.design.PhoneTone.onPaperFaint))
                row.detail.isEmpty() -> {}
                // the live line sweeps, with no spinner after its words (the owner, APP-1186: "in Tasks" too)
                row.kind == MarkKind.RUNNING -> PhoneText(row.detail, com.ferb.design.PhoneInk.NOTE, dim,
                    Modifier.liveShimmer(true, dim, com.ferb.design.PhoneInk.NOTE.size), maxLines = 2)
                onAmber -> PhoneText(row.detail, com.ferb.design.PhoneInk.NOTE, com.ferb.design.Tint.ASKS.accent)
                row.kind == MarkKind.FAILED -> PhoneText(row.detail, com.ferb.design.PhoneInk.NOTE, com.ferb.design.PhoneTone.red)
                else -> PhoneText(row.detail, com.ferb.design.PhoneInk.NOTE, dim)
            }
            val p = row.progress
            if (p != null && p.second >= 2) Row(Modifier.padding(top = 2.dp), horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                PaperStepTrack(p.first, p.second, working = row.kind == MarkKind.RUNNING && !row.paused,
                    modifier = Modifier.width((p.second * 18).coerceAtMost(150).dp))
                // the step under way, not the steps done: "2 of 3" with one step done (the lab's TaskRow)
                PhoneText(row.value ?: "${minOf(p.first + 1, p.second)} of ${p.second}", com.ferb.design.PhoneInk.CAPTION, com.ferb.design.PhoneTone.onPaperDim, maxLines = 1)
            } else if (row.value != null) PhoneText(row.value, com.ferb.design.PhoneInk.CAPTION, dim, maxLines = 1)
        }
        FerbIcon(FerbIcons.chevronRight, 13f, if (onAmber) Color.White.copy(alpha = 0.45f) else com.ferb.design.PhoneTone.chevron, Modifier.padding(top = 4.dp))
    }
}

/** A task's state as a small shape on white (the lab's TaskMark): the shape carries the state as well as the colour. */
@Composable
fun TaskMark(kind: MarkKind, modifier: Modifier = Modifier, size: androidx.compose.ui.unit.Dp = 24.dp, paused: Boolean = false) {
    Box(modifier.size(size).semantics { contentDescription = if (paused) "Paused" else kind.spoken }, contentAlignment = Alignment.Center) {
        if (paused) {
            // a hollow grey ring with the pause glyph, still
            Box(Modifier.size(size).border(2.dp, com.ferb.design.PhoneTone.chevron, CircleShape))
            Row(horizontalArrangement = Arrangement.spacedBy(size * 0.07f)) {
                repeat(2) { Box(Modifier.width(size * 0.09f).height(size * 0.3f).background(com.ferb.design.PhoneTone.onPaperFaint, RoundedCornerShape(1.dp))) }
            }
            return@Box
        }
        when (kind) {
            MarkKind.ASKING -> {
                Box(Modifier.size(size).background(com.ferb.design.PhoneTone.amber.copy(alpha = 0.22f), CircleShape))
                PhoneText("?", size.value * 0.6f, androidx.compose.ui.text.font.FontWeight.ExtraBold, com.ferb.design.PhoneTone.amberOnPaper)
            }
            MarkKind.RUNNING -> {
                Box(Modifier.size(size).border(2.2.dp, com.ferb.design.PhoneTone.amber, CircleShape))
                BreathingDot(com.ferb.design.PhoneTone.amber, size * 0.34f)
            }
            MarkKind.DONE -> {
                Box(Modifier.size(size).background(com.ferb.design.PhoneTone.onPaper, CircleShape))
                com.ferb.design.components.Tick(size * 0.55f, Color.White, drawn = false)
            }
            MarkKind.FAILED -> {
                Box(Modifier.size(size).background(com.ferb.design.PhoneTone.red.copy(alpha = 0.12f), CircleShape))
                PhoneText("!", size.value * 0.62f, androidx.compose.ui.text.font.FontWeight.ExtraBold, com.ferb.design.PhoneTone.red)
            }
            MarkKind.WAITING -> androidx.compose.foundation.Canvas(Modifier.size(size)) {
                val w = 2.dp.toPx()
                drawCircle(com.ferb.design.PhoneTone.chevron, radius = this.size.minDimension / 2 - w / 2,
                    style = androidx.compose.ui.graphics.drawscope.Stroke(w, pathEffect = androidx.compose.ui.graphics.PathEffect.dashPathEffect(floatArrayOf(3.dp.toPx(), 3.dp.toPx()))))
            }
        }
    }
}

/** A place on the Mac: its icon, name and how many things are in it. */
data class PlaceRow(val icon: ImageVector, val title: String, val count: String)

/** A file: its name and what is known about it. */
data class FileRow(val name: String, val detail: String)

/** A transfer under way. */
data class Transfer(val title: String, val fraction: Float)

/** MobileScreens.swift PhoneFilesPage: search, a transfer, places, recent, and sending files to the Mac. */
@Composable
fun FilesPage(places: List<PlaceRow>, recent: List<FileRow>, transfer: Transfer? = null, insets: PhoneInsets = PhoneInsets.Lab) {
    Column(Modifier.fillMaxSize()) {
        TopBar(PhoneTab.FILES)
        Column(Modifier.weight(1f).padding(horizontal = 16.dp)) {
            Row(
                Modifier.padding(top = 14.dp).fillMaxWidth().heightIn(min = 50.dp).background(Ink.black, CircleShape).padding(horizontal = 16.dp)
                    .semantics(mergeDescendants = true) { contentDescription = "Search your Mac" },
                horizontalArrangement = Arrangement.spacedBy(10.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                FerbIcon(FerbIcons.search, 17f, Ink.onDark)
                PhoneText("Search your Mac", 16.5f, color = Ink.onDark)
            }
            if (transfer != null) {
                Card(Modifier.padding(top = 12.dp), padding = 18.dp) {
                    Row(Modifier.fillMaxWidth().semantics(mergeDescendants = true) { liveRegion = LiveRegionMode.Polite }) {
                        PhoneText(transfer.title, 16f, FerbType.Semibold, Ink.black, Modifier.weight(1f))
                        PhoneText("${(transfer.fraction * 100).toInt()}%", 15f, FerbType.Medium, Ink.faint)
                    }
                    Box(Modifier.padding(top = 10.dp).fillMaxWidth().height(6.dp).background(Ink.line, CircleShape)) {
                        Box(Modifier.fillMaxHeight().fillMaxWidth(transfer.fraction).background(Ink.black, CircleShape))
                    }
                }
            }
            SkyLabel("Places")
            Card {
                places.forEachIndexed { i, p ->
                    if (i > 0) Divide()
                    CardRow(p.title, leading = { RowIcon(p.icon) }, trailing = { Opens(p.count) })
                }
            }
            SkyLabel("Recent")
            Card {
                recent.forEachIndexed { i, f ->
                    if (i > 0) Divide()
                    CardRow(f.name, f.detail, leading = { FileIcon(f.name, 26.dp) }, trailing = { Opens() })
                }
            }
            Spacer(Modifier.weight(1f))
            Pill("Send files to your Mac", Modifier.paddingOverBottom(insets, 8.dp), PillKind.BLACK, FerbIcons.sendFile)
        }
    }
}

/**
 * The Mac tab (the redesign's phonemore.mac): the phone and the Mac joined by the way between them, the Mac's name and
 * how it is reached; a note (FERB stopped, the relay down, a version too old or new) on FERB's dark surface under the
 * picture so it reads on any sky; the rows in today's order and words. "Stop everything on the Mac" dims and says it
 * needs the Mac while the Mac can't be reached, and once FERB is stopped the row says so instead of offering to stop
 * again: a control acts or says why not (PHN-655).
 */
@Composable
fun MacPage(
    link: LinkKind,
    macName: String = "MacBook Pro",
    ownRelay: String? = "relay.example.net",
    status: String? = null,
    note: String? = null,
    name: String? = null,
    waiting: PhoneTab? = PhoneTab.TASKS,
    onTab: ((PhoneTab) -> Unit)? = null,
    onProfile: (() -> Unit)? = null,
    onLink: (() -> Unit)? = null,
    onOwnRelay: (() -> Unit)? = null,
    onSettings: (() -> Unit)? = null,
    onStopAll: (() -> Unit)? = null,
    /** Not from the lab: a card above the rows (FERB may use the Mac's screen until the owner is back, PHN-611). */
    notice: (@Composable () -> Unit)? = null,
    /** Not from the lab: rows of the app's own above "Stop everything" (Terminal, kb PHN-857), each with its divider. */
    more: (@Composable () -> Unit)? = null,
    /** The relay row on the shared relay: its title and line ("What works here, and why"); null: no row. */
    relayRow: Pair<String, String>? = null,
    /** The note's mark: true when it is something to act on (the amber lamp). */
    noteAttention: Boolean = true,
    /** The words of "Stop everything" when it can't act: already stopped (title, and a line or none); null: it acts. */
    stopped: Pair<String, String?>? = null,
    unreachable: String? = null,
    working: Boolean = false,
    settingsDetail: String = "Each change asks for your fingerprint",
) {
    Column(Modifier.fillMaxSize()) {
        TopBar(PhoneTab.MAC, waiting = waiting, onTab = onTab, onProfile = onProfile)
        // the phone and the Mac at the top under the bar (the redesign's phonemore.mac: 90 under the bar, 6 while a card
        // sits above the rows), the rows at the foot
        Spacer(Modifier.height(if (notice != null) 6.dp else 90.dp))
        LinkPicture(link, macName, Modifier.pressable(onLink), status = status, name = name, working = working, compact = notice != null)
        // a note under the picture on FERB's surface (the lab's SkyNote), the amber dot leading it when it is to act on
        if (note != null) com.ferb.design.components.FerbNote(note, Modifier.padding(start = 16.dp, end = 16.dp, top = 10.dp), attention = noteAttention)
        Spacer(Modifier.weight(1f))
        notice?.invoke()
        // the lab's PaperList of WrapRows: 16 in, 56-high rows, the line 40 in
        com.ferb.design.components.PaperList(Modifier.padding(start = 16.dp, end = 16.dp, bottom = 16.dp)) {
            val line: @Composable () -> Unit = { com.ferb.design.components.PaperLine() }
            if (relayRow != null) {
                com.ferb.design.components.WrapRow(relayRow.first, detail = relayRow.second, icon = FerbIcons.cloud, onClick = onLink)
                line()
            }
            if (more != null) {
                more()
                line()
            }
            com.ferb.design.components.WrapRow("Your own relay", detail = ownRelay ?: "Not set", icon = FerbIcons.server, onClick = onOwnRelay)
            line()
            com.ferb.design.components.WrapRow("FERB’s settings", detail = settingsDetail, icon = FerbIcons.sliders, onClick = onSettings)
            line()
            when {
                stopped != null -> com.ferb.design.components.WrapRow(stopped.first, Modifier.alpha(0.55f), detail = stopped.second,
                    icon = FerbIcons.stopCircle, trailing = null)
                unreachable != null -> com.ferb.design.components.WrapRow("Stop everything on the Mac", Modifier.alpha(0.4f), detail = unreachable,
                    icon = FerbIcons.stopCircle, danger = true, trailing = null)
                else -> com.ferb.design.components.WrapRow("Stop everything on the Mac", icon = FerbIcons.stopCircle, danger = true,
                    onClick = onStopAll, trailing = null)
            }
        }
    }
}

// ---- The pages before the app (the redesign's phone.unlock, phone.gates, phone.pair, phone.codes; Kit+Phone.swift
// SkyHero, GatePage, PaperLine). Every gate page keeps its mark and title in one place, whatever its card says.

/** The hero mark's top inside the page (Kit+Phone.swift `Screen.heroTop`): the launch, the lock, sign-in and every message page. */
val HeroTop = 96.dp

/**
 * Kit+Phone.swift `SkyHero`: the mark and the page's words straight on the sky, at the same place on every gate page.
 * Its place never depends on the card under it, so a line arriving in the card can't make the title jump. [dot]: the
 * mark's dot (red when FERB couldn't start). [markModifier]: the mark's own (the lock page's is the launch's target).
 */
@Composable
fun SkyHero(
    title: String,
    line: String? = null,
    mark: Boolean = true,
    dot: Color = com.ferb.design.Lamp.amber,
    markModifier: Modifier = Modifier,
) {
    val ink = LocalSkyInk.current
    Column(Modifier.fillMaxWidth().padding(start = 32.dp, end = 32.dp, top = if (mark) HeroTop else HeroTop - 24.dp),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(16.dp)) {
        if (mark) FerbMark(84.dp, markModifier, dot = dot)
        Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
            PhoneText(title, com.ferb.design.PhoneInk.TITLE, ink.top, Modifier.semantics { heading() }, align = androidx.compose.ui.text.style.TextAlign.Center)
            if (line != null) PhoneText(line, com.ferb.design.PhoneInk.BODY, ink.topDim, align = androidx.compose.ui.text.style.TextAlign.Center)
        }
    }
}

/**
 * Kit+Phone.swift `GatePage`: something on the sky at the top, one white card at the foot holding what to do, its
 * pieces 14 apart and aligned to the start.
 */
@Composable
fun GatePage(insets: PhoneInsets, hero: @Composable () -> Unit, card: @Composable androidx.compose.foundation.layout.ColumnScope.() -> Unit) {
    Column(Modifier.fillMaxSize()) {
        hero()
        Spacer(Modifier.weight(1f).heightIn(min = 16.dp))
        Column(
            Modifier.paddingOverBottom(insets, 8.dp, start = 16.dp, end = 16.dp).fillMaxWidth()
                .background(com.ferb.design.PhoneTone.paper, RoundedCornerShape(com.ferb.design.PhoneRadius.card)).padding(20.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
            content = card,
        )
    }
}

/** Kit+Phone.swift `.unavailable()`: a control that can't be used right now, faded to 35 % (Motion.quick). */
@Composable
fun Modifier.unavailable(on: Boolean): Modifier {
    val a by androidx.compose.animation.core.animateFloatAsState(if (on) 0.35f else 1f, com.ferb.design.KitMotion.quick(), label = "unavailable")
    return this.graphicsLayer { alpha = a }
}

/** SwiftUI's negative padding: what is drawn keeps its place, its room shrinks by [top] and [bottom]. */
internal fun Modifier.pulled(top: androidx.compose.ui.unit.Dp, bottom: androidx.compose.ui.unit.Dp): Modifier = layout { m, c ->
    val p = m.measure(c)
    val t = top.roundToPx()
    layout(p.width, (p.height - t - bottom.roundToPx()).coerceAtLeast(0)) { p.place(0, -t) }
}

/**
 * The lock page (Launch.swift lockPage; PHN-835, while the owner's lock switch is on): FERB is locked, and it opens
 * with the fingerprint. The prompt appears by itself; the button is for after a cancel. [cancelled]: the prompt was
 * closed, one plain line says so; [phase]: the button's own progress, "Unlocking" while the prompt is up and "Unlocked"
 * for the moment before the app comes in.
 */
@Composable
fun UnlockPage(
    insets: PhoneInsets = PhoneInsets.Lab,
    onUnlock: (() -> Unit)? = {},
    cancelled: Boolean = false,
    phase: com.ferb.design.components.ActionPhase = com.ferb.design.components.ActionPhase.Idle,
) {
    GatePage(insets, hero = { SkyHero("FERB is locked", "It opens with your fingerprint.", markModifier = Modifier.launchTarget()) }) {
        if (cancelled) PaperLine("The fingerprint check was closed, so FERB is still locked.")
        Pill("Unlock with fingerprint", icon = FerbIcons.fingerprint, phase = phase, onClick = onUnlock)
        PhoneText("Nothing in FERB can be read until it is unlocked.", com.ferb.design.PhoneInk.NOTE, com.ferb.design.PhoneTone.onPaperDim,
            Modifier.fillMaxWidth(), align = androidx.compose.ui.text.style.TextAlign.Center)
    }
}

/**
 * The pair page (Pairing.swift pairPage): the phone and a Mac not paired yet, then the card. Why the phone must pair
 * again ([reason]) is a plain grey line in place of the three steps, under "Pair this phone again"; a problem is a red
 * line right above the button that tries again; on the Mac's refusal of this phone's account ([account]) the steps step
 * aside and [under] ("Use another account") sits under the red line. While it reaches the Mac ([reaching]) a light
 * travels along the way, the scan button says so with its spinner and the small actions fade.
 */
@Composable
fun PairPage(
    insets: PhoneInsets = PhoneInsets.Lab,
    onScan: (() -> Unit)? = {},
    onTypeCode: (() -> Unit)? = {},
    onGetMacApp: (() -> Unit)? = {},
    onHelp: (() -> Unit)? = {},
    reason: String? = null,
    problem: String? = null,
    account: Boolean = false,
    reaching: Boolean = false,
    under: (@Composable () -> Unit)? = null,
) {
    GatePage(insets, hero = { LinkPicture(LinkKind.SEARCH, modifier = Modifier.padding(top = 56.dp), status = "Not paired yet", travelling = reaching) }) {
        PhoneText(if (reason == null) "Use FERB from your phone" else "Pair this phone again", com.ferb.design.PhoneInk.HEADING, Ink.black,
            Modifier.semantics { heading() })
        if (reason != null) PaperLine(reason)
        else if (!account) Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            PairStep(1, "On your Mac, open FERB and choose Pair a phone.")
            PairStep(2, "Scan the code it shows.")
            PairStep(3, "Check both codes match, then say yes on the Mac.")
        }
        // the problem in red where the action is (the redesign's phone.pair), never a bubble over the sky
        if (problem != null) PaperLine(problem, PaperLineKind.PROBLEM)
        under?.invoke()
        Pill("Scan the code", icon = FerbIcons.qrScan, onClick = onScan,
            phase = if (reaching) com.ferb.design.components.ActionPhase.Working("Reaching your Mac") else com.ferb.design.components.ActionPhase.Idle)
        Row(Modifier.fillMaxWidth().pulled(4.dp, 8.dp).unavailable(reaching)) {
            PairAction(FerbIcons.keyboard, "Type code", Modifier.weight(1f), onTypeCode.takeUnless { reaching })
            PairAction(FerbIcons.laptop, "Get the Mac app", Modifier.weight(1f), onGetMacApp.takeUnless { reaching })
            PairAction(FerbIcons.help, "Help", Modifier.weight(1f), onHelp.takeUnless { reaching })
        }
    }
}

/** Where the codes page is (Pairing.swift CodeStage): waiting for the Mac's yes, paired, refused, or cancelling. */
enum class CodesStage { WAITING, MATCHED, REFUSED, CANCELLING }

/**
 * The codes page (Pairing.swift codesPage): the link picture stays at the top, its light travelling while it waits;
 * the six digits both screens show, to compare before saying yes on the Mac. When the Mac says yes the Mac's disc turns
 * white with a green tick and the card says Paired; when it says no, the card says so in red with Pair again; Cancel
 * becomes "Cancelling" with the spinner while the Mac is told.
 */
@Composable
fun CodesPage(
    code: String,
    insets: PhoneInsets = PhoneInsets.Lab,
    onCancel: (() -> Unit)? = {},
    stage: CodesStage = CodesStage.WAITING,
    onPairAgain: (() -> Unit)? = {},
    refused: String = "Your Mac said no, so this phone wasn’t paired.",
) {
    val waiting = stage == CodesStage.WAITING || stage == CodesStage.CANCELLING
    GatePage(insets, hero = {
        LinkPicture(if (stage == CodesStage.MATCHED) LinkKind.DIRECT else LinkKind.SEARCH, modifier = Modifier.padding(top = 56.dp),
            name = "Your Mac", travelling = waiting, paired = stage == CodesStage.MATCHED,
            status = when (stage) { CodesStage.MATCHED -> "Paired"; CodesStage.REFUSED -> "Not paired yet"; else -> "Waiting for your yes" })
    }) {
        when (stage) {
            CodesStage.MATCHED -> {
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                    com.ferb.design.components.Tick(20.dp, com.ferb.design.Lamp.green)
                    PhoneText("Paired", com.ferb.design.PhoneInk.HEADING, Ink.black, Modifier.semantics { heading() })
                }
                PhoneText("Your phone and your Mac are linked.", com.ferb.design.PhoneInk.BODY, com.ferb.design.PhoneTone.onPaperDim)
                PairingCode(code, Modifier.alpha(0.45f))
            }
            CodesStage.REFUSED -> {
                PhoneText("Not paired", com.ferb.design.PhoneInk.HEADING, Ink.black, Modifier.semantics { heading() })
                PaperLine(refused, PaperLineKind.PROBLEM)
                Pill("Pair again", onClick = onPairAgain)
            }
            else -> {
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                    com.ferb.design.components.LampDot(com.ferb.design.PhoneTone.amber, 10.dp)
                    PhoneText("Now say yes on your Mac", com.ferb.design.PhoneInk.HEADING, Ink.black, Modifier.semantics { heading() })
                }
                PhoneText("Your Mac shows this phone’s name and a code. Say yes there only if it is this one:", com.ferb.design.PhoneInk.BODY,
                    com.ferb.design.PhoneTone.onPaperDim)
                PairingCode(code)
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally), verticalAlignment = Alignment.CenterVertically) {
                    PhoneText("Waiting for your Mac", com.ferb.design.PhoneInk.NOTE, com.ferb.design.PhoneTone.onPaperDim)
                    com.ferb.design.components.Spinner(12.dp, com.ferb.design.PhoneTone.onPaperDim)
                }
                Pill("Cancel", kind = PillKind.GREY, height = 44.dp, onClick = onCancel,
                    phase = if (stage == CodesStage.CANCELLING) com.ferb.design.components.ActionPhase.Working("Cancelling") else com.ferb.design.components.ActionPhase.Idle)
            }
        }
    }
}

/** What a [PaperLine] says: a plain remark, work under way (the spinner after it), a problem, or a result (its tick). */
enum class PaperLineKind { INFO, WORKING, PROBLEM, DONE }

/**
 * One line in a white card that says what is happening (Kit+Phone.swift PaperLine): a plain remark in the paper's dim
 * ink, work with the spinner after its words, a problem in red on a faint red wash where the action was, or a result
 * with its tick.
 */
@Composable
fun PaperLine(words: String, kind: PaperLineKind = PaperLineKind.INFO, modifier: Modifier = Modifier) {
    val problem = kind == PaperLineKind.PROBLEM
    Row(
        modifier.fillMaxWidth()
            .then(if (problem) Modifier.background(com.ferb.design.PhoneTone.red.copy(alpha = 0.08f), RoundedCornerShape(com.ferb.design.PhoneRadius.chip))
                .padding(horizontal = 14.dp, vertical = 12.dp) else Modifier)
            .semantics(mergeDescendants = true) { liveRegion = androidx.compose.ui.semantics.LiveRegionMode.Polite },
        horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically,
    ) {
        if (kind == PaperLineKind.DONE) com.ferb.design.components.Tick(14.dp, Ink.black)
        PhoneText(words, 14f, if (kind == PaperLineKind.INFO) FerbType.Regular else FerbType.Medium,
            when (kind) { PaperLineKind.PROBLEM -> com.ferb.design.PhoneTone.red; PaperLineKind.INFO -> com.ferb.design.PhoneTone.onPaperDim; else -> Ink.black },
            Modifier.weight(1f, fill = false))
        if (kind == PaperLineKind.WORKING) com.ferb.design.components.Spinner(13.dp, com.ferb.design.PhoneTone.onPaperDim)
    }
}
