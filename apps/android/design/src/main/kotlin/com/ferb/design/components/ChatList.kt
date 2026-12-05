package com.ferb.design.components

import androidx.compose.foundation.layout.offset
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.border
import androidx.compose.ui.draw.shadow
import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.ui.draw.clip
import androidx.compose.foundation.interaction.collectIsDraggedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import kotlinx.coroutines.flow.first
import androidx.compose.foundation.gestures.animateScrollBy
import androidx.compose.foundation.gestures.scrollBy
import com.ferb.design.Motion
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.ferb.design.FerbIcon
import com.ferb.design.FerbIcons
import com.ferb.design.FerbType
import com.ferb.design.Ink
import com.ferb.design.motionAppear

// The chat as a list (kb PHN-627, PHN-628): one continuous chat, a day's start between days, its end followed while
// the owner is at it, a "new message" pill when he scrolled up, and a waiting look while the first page comes.

/** A day's start in the chat: "Today", "Yesterday" or the date, small and centred in the sky's ink. */
@Composable
fun DayDivider(text: String, modifier: Modifier = Modifier) {
    // the redesign's DayCapsule: one small capsule of FERB's surface, the same as a divider and when it sticks to the top
    Box(modifier.fillMaxWidth().padding(top = 6.dp, bottom = 2.dp).semantics { heading() }, contentAlignment = Alignment.Center) {
        DayCapsule(text)
    }
}

/** A day on a small capsule of FERB's surface (the redesign's DayCapsule): 26 high, caption in white. */
@Composable
private fun DayCapsule(text: String) {
    Box(Modifier.heightIn(min = 26.dp).background(com.ferb.design.LocalFerb.current.copy(alpha = 0.85f), CircleShape).padding(horizontal = 12.dp),
        contentAlignment = Alignment.Center) {
        PhoneText(text, com.ferb.design.PhoneInk.CAPTION, Ink.white, maxLines = 1)
    }
}

/** Over the chat's end when the owner scrolled up and something new arrived: a tap goes down to it. */
@Composable
fun NewMessagePill(text: String, modifier: Modifier = Modifier, onClick: () -> Unit) =
    JumpPill(text, text, modifier.motionAppear(), onClick)

/**
 * The way back to the chat's latest messages whenever the owner is not at its end (kb PHN-662), on the dark fill so it
 * stands apart from FERB's black messages under it: a down arrow, with
 * [text] beside it when there is something to say ("New message", or the latest messages' day, "Today", when he is in
 * an earlier day), the arrow alone when he is in the same day scrolled up. [label] is what a screen reader says.
 */
@Composable
fun JumpPill(text: String?, label: String, modifier: Modifier = Modifier, onClick: () -> Unit) {
    // the redesign's jump pill: FERB's lifted black with a faint ring and a soft shadow, 40 high (44 to hit)
    Row(
        modifier.pressable(onClick, label = label)
            .shadow(12.dp, CircleShape, clip = false, ambientColor = Color.Black.copy(alpha = 0.35f), spotColor = Color.Black.copy(alpha = 0.35f))
            .background(com.ferb.design.PhoneTone.ferbLifted, CircleShape)
            .border(1.dp, Color.White.copy(alpha = 0.16f), CircleShape)
            .heightIn(min = 40.dp).widthIn(min = 44.dp)
            .padding(horizontal = if (text == null) 12.dp else 16.dp, vertical = 9.dp)
            .semantics(mergeDescendants = true) {
                liveRegion = LiveRegionMode.Polite
                if (text == null) contentDescription = label
            },
        horizontalArrangement = Arrangement.spacedBy(6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        FerbIcon(FerbIcons.arrowDown, if (text == null) 16f else 13f, Ink.white)
        if (text != null) PhoneText(text, com.ferb.design.PhoneInk.LABEL, Ink.white, maxLines = 1)
    }
}

/** What the chat's jump control shows (kb PHN-662, PHN-698): see [chatJump]. */
enum class ChatJump {
    NONE, NEW_MESSAGE, DAY, LATEST,

    /** In the earlier days' chat: "Today" takes him back to today, from anywhere in it, its end too. */
    TODAY,
}

/**
 * In the earlier days' chat ([earlier]) always the way back to today, wherever he is in it, its end too (kb PHN-698).
 * In today's: nothing at the end ([atEnd]); "New message" when something arrived while he was away ([unseen]); the
 * latest messages' day when the day he is looking at ([shownDay], epoch days) is before it ([endDay]); else the arrow
 * alone.
 */
fun chatJump(atEnd: Boolean, unseen: Boolean, shownDay: Long?, endDay: Long?, earlier: Boolean = false): ChatJump = when {
    earlier -> ChatJump.TODAY
    atEnd -> ChatJump.NONE
    unseen -> ChatJump.NEW_MESSAGE
    shownDay != null && endDay != null && shownDay < endDay -> ChatJump.DAY
    else -> ChatJump.LATEST
}

/**
 * The day he is looking at, held at the top of the chat while he scrolls through it (kb PHN-663): the day divider's
 * words, on a small capsule of the dark fill so it reads over the messages under it and apart from them.
 */
@Composable
fun StickyDay(text: String, modifier: Modifier = Modifier) {
    Box(modifier.fillMaxWidth().semantics(mergeDescendants = true) { heading() }, contentAlignment = Alignment.Center) {
        DayCapsule(text)
    }
}

/**
 * How a status line reads (kb PHN-660, PHN-661): [WORKING] something on its way that clears by itself (a dashed ring,
 * the spinner after the words); [INFO] a standing fact (no mark); [ATTENTION] something that needs
 * him to act on the Mac's side (an amber lamp and amber words). None is something to tap: what has an action is a card.
 */
enum class StatusTone { WORKING, INFO, ATTENTION }

/**
 * The app's one status line under the tabs (kb PHN-660): small grey words on a compact black capsule (the lab's
 * surface for what sits on the sky: the tabs, the message box), led by the tone's mark, so it reads as the app talking
 * about itself, never as a message, an error or a button, at every time of day.
 */
@Composable
fun StatusLine(text: String, tone: StatusTone, modifier: Modifier = Modifier) {
    val words = if (tone == StatusTone.ATTENTION) Ink.amber else Ink.onDark
    Box(modifier.fillMaxWidth().padding(horizontal = 16.dp), contentAlignment = Alignment.Center) {
        Row(
            // the redesign's StatusChip: the words first on FERB's surface, the mark after them (the spinner while it
            // works, the amber lamp when it needs him)
            Modifier.background(com.ferb.design.LocalFerb.current, RoundedCornerShape(16.dp)).padding(horizontal = 12.dp, vertical = 7.dp)
                .semantics(mergeDescendants = true) { liveRegion = LiveRegionMode.Polite },
            horizontalArrangement = Arrangement.spacedBy(7.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            PhoneText(text, com.ferb.design.PhoneInk.STATUS, words, Modifier.weight(1f, fill = false), lineSpacing = 1f)
            StatusMark(tone)
        }
    }
}

@Composable
private fun StatusMark(tone: StatusTone) {
    when (tone) {
        StatusTone.ATTENTION -> LampDot(Ink.amber, 6.dp)
        // a standing fact has no mark (FerbKit PhoneStatus .info)
        StatusTone.INFO -> Unit
        StatusTone.WORKING -> Spinner(11.dp, Ink.onDark)
    }
}

/**
 * While the first page of the chat comes from the Mac and nothing is stored yet: the shapes of a few messages and one
 * plain line ([text]), never a blank screen. Still shapes (no shimmer: the lab's only unasked motion is the spinner).
 */
@Composable
fun ChatWaiting(text: String, modifier: Modifier = Modifier) {
    // the redesign's re.phone.opening: the shapes of a few messages (his white, FERB's dark) anchored at the chat's end,
    // and the Mac being reached on the status capsule with the spinner after the words; never a blank sky
    Column(modifier.fillMaxSize().padding(start = 16.dp, end = 16.dp, bottom = 12.dp), verticalArrangement = Arrangement.spacedBy(12.dp, Alignment.Bottom)) {
        ChatShape(true, 180.dp, 40.dp)
        ChatShape(false, 240.dp, 86.dp)
        ChatShape(true, 134.dp, 40.dp)
        ChatShape(false, 206.dp, 64.dp)
        Box(Modifier.fillMaxWidth().padding(top = 2.dp), contentAlignment = Alignment.Center) {
            PhoneStatus(text, mark = StatusMark.WORKING)
        }
    }
}

/** Whether the chat follows its end, and whether something arrived he hasn't seen (scrolled up). */
@Stable
class ChatFollow internal constructor(private val list: LazyListState) {
    var following by mutableStateOf(true)
        internal set
    var unseen by mutableStateOf(false)
        internal set
    internal var moved = false
    /** True while [toEnd] scrolls: that scroll is not his. */
    internal var auto = false

    /**
     * The very end of the last row (a long reply's last line, not its first), by scrolling, never by a jump: a jump
     * (scrollToItem) restarts every row's animation, and done on every frame of a keyboard's slide it left the chat
     * blank until the keyboard stopped (kb PHN-670). Only from far away (more than [NEAR] rows) is there one jump to
     * the last row first. [animate]: a glide on the motion system's sheet spring, else at once.
     */
    suspend fun toEnd(animate: Boolean) {
        // the rows just given, not laid out yet (the chat's first draw): after their first layout
        if (list.layoutInfo.totalItemsCount == 0) {
            kotlinx.coroutines.withTimeoutOrNull(1_000) { snapshotFlow { list.layoutInfo.totalItemsCount }.first { it > 0 } }
        }
        val n = list.layoutInfo.totalItemsCount
        if (n == 0) return
        following = true
        unseen = false
        auto = true
        try {
            val shown = list.layoutInfo.visibleItemsInfo.lastOrNull()?.index ?: -1
            if (shown < n - 1 - NEAR) list.scrollToItem(n - 1)
            if (animate) distanceToEnd().takeIf { it > 0f }?.let { list.animateScrollBy(it, Motion.sheet.spec()) }
            // the rest exactly: a list stops at its end by itself. Never by more than the rows left and a screen: a
            // scroll through rows not laid out yet composes every one of them (a chat of 5 000 composed them all, kb
            // PHN-714); after the jump at most NEAR rows are left.
            list.scrollBy(beyondEnd())
        } finally {
            auto = false
        }
    }

    /** How far the end is from the bottom of the view: measured rows exactly, rows not yet measured by their average. */
    private fun distanceToEnd(): Float {
        val info = list.layoutInfo
        val seen = info.visibleItemsInfo
        val last = seen.lastOrNull() ?: return 0f
        val end = info.viewportEndOffset - info.afterContentPadding
        val missing = info.totalItemsCount - 1 - last.index
        val average = seen.sumOf { it.size }.toFloat() / seen.size + info.mainAxisItemSpacing
        return (last.offset + last.size - end).coerceAtLeast(0) + missing * average
    }

    /** A scroll that surely reaches the end from here: the distance to it and a screen more (the list stops at its end). */
    private fun beyondEnd(): Float = distanceToEnd() + list.layoutInfo.viewportSize.height

    /**
     * The end against the bottom of the view at once, in this frame's scroll (the keyboard, the message box). Only near
     * the end (at most [NEAR] rows away, as on every frame of a keyboard's slide): further away is [toEnd]'s jump, and a
     * scroll from there would compose every row on the way (kb PHN-714).
     */
    internal fun keepEnd() {
        if (!list.canScrollForward) return
        val info = list.layoutInfo
        val last = info.visibleItemsInfo.lastOrNull() ?: return
        if (info.totalItemsCount - 1 - last.index > NEAR) return
        list.dispatchRawDelta(beyondEnd())
    }

    internal companion object {
        /** Further than this many rows from the end, one jump first. */
        const val NEAR = 8
    }
}

/**
 * Keeps the chat's end in view while the owner is at it (kb PHN-628): a new last row, a reply that grows as it streams,
 * the keyboard or the message box changing the list's height. His own message always goes to the end. When he scrolled
 * up, a new last row only marks [ChatFollow.unseen] (the pill). [last] is the last row as drawn (its contents too);
 * [mine] says it is his own just-sent message.
 */
@Composable
fun rememberChatFollow(list: LazyListState, lastKey: Any?, last: Any?, mine: Boolean): ChatFollow {
    val follow = remember(list) { ChatFollow(list) }
    // a drag of his, seen without reading it in composition: every drag would recompose the whole chat (kb PHN-716)
    LaunchedEffect(list) {
        list.interactionSource.interactions.collect { if (it is androidx.compose.foundation.interaction.DragInteraction.Start) follow.moved = true }
    }
    // his own scrolling decides: let go at the end, it follows; anywhere above, it stays where he put it
    LaunchedEffect(list) {
        snapshotFlow { list.isScrollInProgress }.collect { moving ->
            // any scroll that is not the follow's own: a drag, a fling, a screen reader's scroll (kb PHN-662)
            if (moving && !follow.auto) follow.moved = true
            if (!moving && follow.moved) {
                follow.moved = false
                follow.following = !list.canScrollForward
                if (follow.following) follow.unseen = false
            }
        }
    }
    var lastSeenKey by remember { mutableStateOf<Any?>(null) }
    LaunchedEffect(lastKey, last, mine) {
        val first = lastSeenKey == null
        val newRow = lastKey != lastSeenKey
        lastSeenKey = lastKey
        when {
            lastKey == null -> Unit
            // the chat's first draw opens at its end, at once (no glide down from the top)
            first -> follow.toEnd(animate = false)
            mine && newRow -> follow.toEnd(animate = true)
            follow.following -> follow.toEnd(animate = newRow)
            newRow -> follow.unseen = true
        }
    }
    // the keyboard sliding in or out, the message box growing, a status line: the list's height changes on every frame
    // of it; an alert's toast coming: the room at its end does (kb APP-1152). At the end, the end stays against the
    // message box by a scroll of the difference (never a jump: PHN-670); scrolled up, nothing moves (the rows he reads
    // stay where they are).
    LaunchedEffect(list) {
        snapshotFlow { list.layoutInfo.viewportSize.height to list.layoutInfo.afterContentPadding }
            .collect { if (follow.following && lastSeenKey != null && !follow.auto) follow.keepEnd() }
    }
    return follow
}

/**
 * A file waiting in the message box, or riding with a message he sent (kb PHN-690): a small picture of a photo where
 * one is cheap to make ([thumbnail]), else the file's kind; its name and [detail] (its size, or where it is). With
 * [onRemove] a cross takes it out of the box ([removeLabel] for screen readers); nothing was sent.
 */
@Composable
fun AttachmentChip(
    name: String,
    detail: String,
    modifier: Modifier = Modifier,
    thumbnail: androidx.compose.ui.graphics.ImageBitmap? = null,
    removeLabel: String? = null,
    onRemove: (() -> Unit)? = null,
    /** Inside his white message: the paper's grey tile, the full width. */
    onPaper: Boolean = false,
    /** A video: [thumbnail] is its poster (104 wide) with the play disc and [length] ("0:42"). */
    video: Boolean = false,
    length: String? = null,
    /** Still being copied in (re.phone.given · Still arriving): how far, the tile at 0.72 with a 3 black bar at its foot. */
    arriving: Float? = null,
    /**
     * A pasted address (re.phone.given · A link): its site. [name] is the page's title (the site when it couldn't be
     * read), [detail] the site (or why it wasn't read); [reading] while the Mac reads the page.
     */
    link: String? = null,
    reading: Boolean = false,
    /** A long paste (re.phone.given · A long paste): its line count; [name] is its words, the first two lines shown. */
    pasted: Int? = null,
) {
    // the redesign's PhoneGivenTile: what he gives FERB stays a thing, a white tile (it is his) 64 high: a picture its
    // picture, a document its page with its name and size; its × to take it away at the corner
    Box(modifier.padding(top = if (onRemove != null) 6.dp else 0.dp, end = if (onRemove != null) 6.dp else 0.dp)) {
      Box(if (arriving != null) Modifier.graphicsLayer { alpha = 0.72f } else Modifier) {
        if (video && thumbnail != null) {
            // the lab's video tile: its poster 104 × 64 under a 20 % shade, the play disc, its length in a capsule
            Box(Modifier.size(104.dp, 64.dp).clip(RoundedCornerShape(com.ferb.design.PhoneRadius.chip))
                .semantics(mergeDescendants = true) { contentDescription = listOfNotNull(name, length, detail).joinToString(", ") }) {
                androidx.compose.foundation.Image(thumbnail, null, Modifier.matchParentSize(), contentScale = androidx.compose.ui.layout.ContentScale.Crop)
                Box(Modifier.matchParentSize().background(Ink.black.copy(alpha = 0.2f)))
                Box(Modifier.align(Alignment.Center).size(28.dp).background(Ink.black.copy(alpha = 0.45f), CircleShape), contentAlignment = Alignment.Center) {
                    FerbIcon(FerbIcons.play, 12f, Ink.white)
                }
                if (length != null) {
                    Box(Modifier.align(Alignment.BottomEnd).padding(5.dp).background(Ink.black.copy(alpha = 0.55f), CircleShape)
                        .padding(horizontal = 6.dp, vertical = 2.dp)) {
                        PhoneText(length, com.ferb.design.PhoneInk.CAPTION, Ink.white, maxLines = 1)
                    }
                }
            }
        } else if (thumbnail != null) {
            androidx.compose.foundation.Image(thumbnail, null, Modifier.size(64.dp).clip(RoundedCornerShape(com.ferb.design.PhoneRadius.chip))
                .semantics { contentDescription = "$name, $detail" }, contentScale = androidx.compose.ui.layout.ContentScale.Crop)
        } else if (link != null) {
            GivenLinkFace(name, detail, link, reading, onPaper)
        } else if (pasted != null) {
            GivenPasteFace(name, detail, onPaper)
        } else {
            Row(
                Modifier.height(64.dp).then(if (onPaper) Modifier.fillMaxWidth() else Modifier.widthIn(max = 240.dp))
                    .background(if (onPaper) com.ferb.design.PhoneTone.paperFill else Ink.white, RoundedCornerShape(com.ferb.design.PhoneRadius.chip))
                    .padding(horizontal = 12.dp).semantics(mergeDescendants = true) { contentDescription = "$name, $detail" },
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                // the lab's PageGlyph: a sheet with its kind on it
                PageGlyph(name.substringAfterLast('.', "").takeIf { name.contains('.') }.orEmpty(), if (onPaper) Ink.white else com.ferb.design.PhoneTone.paperFill)
                Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    PhoneText(name, com.ferb.design.PhoneInk.LABEL, Ink.black, maxLines = 1, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
                    PhoneText(detail, com.ferb.design.PhoneInk.CAPTION, com.ferb.design.PhoneTone.onPaperDim, maxLines = 1)
                }
            }
        }
        if (arriving != null) MeasuredBar(arriving, Modifier.align(Alignment.BottomCenter).fillMaxWidth()
            .padding(start = 10.dp, end = 10.dp, bottom = 6.dp), tint = Ink.black, height = 3.dp)
      }
        if (onRemove != null) {
            Box(Modifier.align(Alignment.TopEnd).offset(6.dp, (-6).dp).size(32.dp).pressable(onRemove, label = removeLabel)
                .semantics { removeLabel?.let { contentDescription = it } }, contentAlignment = Alignment.Center) {
                Box(Modifier.size(20.dp).background(com.ferb.design.hexColor(0x3A3A3C), CircleShape).border(2.dp, Ink.black, CircleShape),
                    contentAlignment = Alignment.Center) { FerbIcon(FerbIcons.close, 9f, Ink.white) }
            }
        }
    }
}

/** A sheet of paper with its kind on it, a document's face (Kit+RPhone.swift `PageGlyph`): three grey lines, the kind below. */
@Composable
fun PageGlyph(kind: String, paper: androidx.compose.ui.graphics.Color = com.ferb.design.PhoneTone.paperFill, width: androidx.compose.ui.unit.Dp = 32.dp) {
    Box(Modifier.size(width, width * 1.3f).background(paper, RoundedCornerShape(5.dp))) {
        Column(Modifier.align(Alignment.TopCenter).fillMaxWidth().padding(start = width * 0.2f, end = width * 0.2f, top = width * 0.24f),
            verticalArrangement = Arrangement.spacedBy(3.dp)) {
            repeat(3) { Box(Modifier.fillMaxWidth().height(2.dp).background(Ink.black.copy(alpha = 0.18f), CircleShape)) }
        }
        if (kind.isNotEmpty()) {
            PhoneText(kind.uppercase().take(4), width.value * 0.24f, androidx.compose.ui.text.font.FontWeight.Black, Ink.black.copy(alpha = 0.7f),
                maxLines = 1, modifier = Modifier.align(Alignment.BottomCenter).padding(bottom = width * 0.14f))
        }
    }
}

/** One thing riding with a message he sent (APP-1189): its name and second line, and what it is. */
data class SentThing(
    val name: String,
    val detail: String,
    val picture: Boolean = false,
    val video: Boolean = false,
    /** A picture's own small picture (from the Mac); null: its soft shape stands in. */
    val image: androidx.compose.ui.graphics.ImageBitmap? = null,
    /**
     * A pasted address (contract e3 §10d-e): its site. [name] is the page's title (the site when it couldn't be read)
     * and [detail] the site (or why it wasn't read); [reading] while the Mac reads the page.
     */
    val link: String? = null,
    val reading: Boolean = false,
    /** A long paste: its line count; [name] is its words, the first two lines shown. */
    val pasted: Int? = null,
)

/**
 * His message with what he gave (the redesign's PhoneThingBubble, APP-1189): one white bubble, 256 wide, his
 * pictures and videos a block (one alone 240 × 160, else squares two across), every other thing a grey tile the
 * bubble's width, then his words.
 */
@Composable
fun SentThingsBubble(text: String, things: List<SentThing>, modifier: Modifier = Modifier, bubble: Modifier = Modifier,
                     onThing: ((Int) -> Unit)? = null, thing: (Int) -> Modifier = { Modifier }) {
    // a tap on a thing opens it in the chat's viewer: [onThing] with its place in [things] (owner, 2026-12-05); [thing]
    // marks each tile by its place (the viewer grows out of the one tapped)
    val tap: (SentThing) -> (() -> Unit)? = { t -> onThing?.let { f -> { f(things.indexOf(t)) } } }
    val pictures = things.filter { it.picture || it.video }
    val others = things.filter { !it.picture && !it.video }
    Box(modifier.fillMaxWidth(), contentAlignment = Alignment.CenterEnd) {
        Column(
            bubble.width(256.dp).background(Ink.white, OwnerBubbleShape).padding(8.dp)
                .semantics(mergeDescendants = true) { contentDescription = "You: $text" },
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            if (pictures.isNotEmpty()) {
                val alone = pictures.size == 1
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    for (row in pictures.chunked(if (alone) 1 else 2)) {
                        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            for (p in row) SentPicture(p, if (alone) 240.dp else 117.dp, if (alone) 160.dp else 117.dp, tap(p), thing(things.indexOf(p)))
                        }
                    }
                }
            }
            for (o in others) AttachmentChip(o.name, o.detail, thing(things.indexOf(o)).pressable(tap(o), label = o.name), onPaper = true, link = o.link,
                reading = o.reading, pasted = o.pasted)
            if (text.isNotEmpty()) {
                PhoneText(text, com.ferb.design.PhoneInk.BODY, Ink.black, lineSpacing = 2f,
                    modifier = Modifier.padding(start = 6.dp, end = 6.dp, bottom = 3.dp))
            }
        }
    }
}

/**
 * A pasted address (the redesign's PhoneGivenTile `.link`): the site's icon, the page's title and the site, 64 high;
 * while the Mac reads the page a grey square and bar stand in for the icon and the title, the tile already its final
 * size (re.given.phone "Pasting a link"). White on the box (at most 250 wide, 236 while read), the paper's grey in his
 * message (its width).
 */
@Composable
private fun GivenLinkFace(name: String, detail: String, site: String, reading: Boolean, onPaper: Boolean) {
    Row(
        Modifier.height(64.dp).then(if (onPaper) Modifier.fillMaxWidth() else if (reading) Modifier.width(236.dp) else Modifier.widthIn(max = 250.dp))
            .background(if (onPaper) com.ferb.design.PhoneTone.paperFill else Ink.white, RoundedCornerShape(com.ferb.design.PhoneRadius.chip))
            .padding(horizontal = 12.dp).semantics(mergeDescendants = true) { contentDescription = listOf(name, detail).filter { it.isNotEmpty() }.joinToString(", ") },
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        if (reading) Box(Modifier.size(34.dp).background(com.ferb.design.hexColor(0xE6E6E6), RoundedCornerShape(9.dp)))
        else Favicon(site, 34.dp)
        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
            if (reading) Box(Modifier.padding(vertical = 3.dp).size(130.dp, 11.dp).background(com.ferb.design.hexColor(0xE6E6E6), CircleShape))
            else PhoneText(name, com.ferb.design.PhoneInk.LABEL, Ink.black, maxLines = 1, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
            if (detail.isNotEmpty()) PhoneText(detail, com.ferb.design.PhoneInk.CAPTION, com.ferb.design.PhoneTone.onPaperDim, maxLines = 1,
                overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
        }
    }
}

/**
 * A long paste (the redesign's PhoneGivenTile `.text`): its first two lines and "Pasted text · N lines", 64 high; 220
 * wide on the box, the message's width in his message.
 */
@Composable
private fun GivenPasteFace(name: String, detail: String, onPaper: Boolean) {
    Column(
        Modifier.height(64.dp).then(if (onPaper) Modifier.fillMaxWidth() else Modifier.width(220.dp))
            .background(if (onPaper) com.ferb.design.PhoneTone.paperFill else Ink.white, RoundedCornerShape(com.ferb.design.PhoneRadius.chip))
            .padding(horizontal = 12.dp).semantics(mergeDescendants = true) { contentDescription = detail },
        verticalArrangement = Arrangement.spacedBy(4.dp, Alignment.CenterVertically),
    ) {
        // the words drawn are only their start: a long paste is never laid out whole for two lines
        PhoneText(name.take(400), com.ferb.design.PhoneInk.CAPTION, Ink.black, maxLines = 2, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
        PhoneText(detail, com.ferb.design.PhoneInk.CAPTION, com.ferb.design.PhoneTone.onPaperDim, maxLines = 1)
    }
}

/** A picture or a video in his message: its own small picture, else a soft shape; a video has its play mark. */
@Composable
private fun SentPicture(thing: SentThing, width: androidx.compose.ui.unit.Dp, height: androidx.compose.ui.unit.Dp, onClick: (() -> Unit)? = null,
                        modifier: Modifier = Modifier) {
    val shape = RoundedCornerShape(com.ferb.design.PhoneRadius.chip)
    Box(modifier.size(width, height).pressable(onClick, label = thing.name).clip(shape).background(com.ferb.design.PhoneTone.paperFill, shape)
        .semantics { contentDescription = thing.name }, contentAlignment = Alignment.Center) {
        thing.image?.let {
            androidx.compose.foundation.Image(it, null, Modifier.size(width, height), contentScale = androidx.compose.ui.layout.ContentScale.Crop)
        }
        if (thing.video) {
            Box(Modifier.size(34.dp).background(Color.Black.copy(alpha = 0.45f), CircleShape), contentAlignment = Alignment.Center) {
                FerbIcon(FerbIcons.play, 14f, Ink.white)
            }
        }
    }
}

/**
 * The things in the message box (the redesign's PhoneGivenTray): one row above his words that runs past the edge and
 * fades there, never widening the page.
 */
@Composable
fun AttachmentRow(modifier: Modifier = Modifier, content: @Composable () -> Unit) {
    Row(
        modifier.fillMaxWidth().horizontalScroll(rememberScrollState())
            .graphicsLayer { compositingStrategy = androidx.compose.ui.graphics.CompositingStrategy.Offscreen }
            .drawWithContent {
                drawContent()
                drawRect(androidx.compose.ui.graphics.Brush.horizontalGradient(0.88f to Color.Black, 1f to Color.Transparent),
                    blendMode = androidx.compose.ui.graphics.BlendMode.DstIn)
            },
        horizontalArrangement = Arrangement.spacedBy(10.dp),
        verticalAlignment = Alignment.Bottom,
    ) { content() }
}

/**
 * The way to earlier days (kb PHN-626, PHN-698): an up arrow and [text] ("Earlier messages"), small in the sky's ink,
 * centred. On the home page under the tabs, and at the top of today's chat for a screen reader (the others pull and
 * hold there: [HoldPullMark]).
 */
@Composable
fun EarlierLink(text: String, modifier: Modifier = Modifier, onClick: (() -> Unit)?) {
    val ink = LocalSkyInk.current
    Row(modifier.fillMaxWidth(), horizontalArrangement = Arrangement.Center) {
        Row(Modifier.pressable(onClick, label = text).padding(horizontal = 14.dp, vertical = 8.dp),
            horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
            FerbIcon(FerbIcons.arrowUp, 13f, ink.low)
            PhoneText(text, 14f, FerbType.Medium, ink.low)
        }
    }
}
