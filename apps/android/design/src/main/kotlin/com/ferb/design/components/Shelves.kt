package com.ferb.design.components

import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.ferb.design.FerbIcon
import com.ferb.design.FerbIcons
import com.ferb.design.Lamp
import com.ferb.design.LocalFerb
import com.ferb.design.PhoneInk
import com.ferb.design.PhoneRadius
import com.ferb.design.PhoneTone
import com.ferb.design.rememberReducedMotion

// Home is the day (the owner's redesign, kb APP-1161; re.phone.home): under the greeting what needs him first (answered
// in place), then what is running, then what came back, each on a shelf: its name on the sky and FERB's dark card of
// rows with hairlines between them. The composer always at the foot.

/** A shelf's name straight on the sky, with a count when it helps (Kit+RPhone.swift `ShelfLabel`). */
@Composable
fun ShelfLabel(text: String, modifier: Modifier = Modifier, trailing: String? = null) {
    val ink = LocalSkyInk.current
    Row(modifier.fillMaxWidth().padding(start = 8.dp, end = 8.dp, bottom = 2.dp).semantics(mergeDescendants = true) { heading() }) {
        PhoneText(text, PhoneInk.LABEL, ink.dim, Modifier.weight(1f), maxLines = 1)
        if (trailing != null) PhoneText(trailing, PhoneInk.LABEL, ink.dim, maxLines = 1)
    }
}

/** FERB's dark card holding rows, a hairline between each two (Kit+RPhone.swift `ShelfCard`): give each row to [rows]. */
@Composable
fun ShelfCard(rows: List<@Composable () -> Unit>, modifier: Modifier = Modifier) {
    Column(modifier.fillMaxWidth().background(LocalFerb.current, RoundedCornerShape(PhoneRadius.card)).padding(horizontal = 16.dp, vertical = 8.dp)) {
        androidx.compose.runtime.CompositionLocalProvider(LocalOnFerb provides true) {
            rows.forEachIndexed { i, r ->
                if (i > 0) Box(Modifier.fillMaxWidth().padding(vertical = 4.dp).height(1.dp).background(Color.White.copy(alpha = 0.1f)))
                r()
            }
        }
    }
}

/**
 * Something running at row size (Kit+RPhone.swift `RunRow`): its name, the count of steps done with its track, and its
 * live line with the spinner after it (or what it waits for, still).
 */
@Composable
fun RunRow(title: String, line: String, modifier: Modifier = Modifier, done: Int = 0, total: Int = 0, waits: Boolean = false,
           count: ((Int, Int) -> String)? = null, onClick: (() -> Unit)? = null) {
    Column(modifier.fillMaxWidth().pressable(onClick, label = title).semantics(mergeDescendants = true) {}.padding(vertical = 6.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
            PhoneText(title, PhoneInk.STRONG, Color.White, Modifier.weight(1f), maxLines = 1)
            if (!waits && total >= 2) {
                PhoneTrack(done, total, Modifier.width((total * 13).dp))
                PhoneText(count?.invoke(done, total) ?: "$done of $total", PhoneInk.CAPTION, PhoneTone.onFerbDim, maxLines = 1)
            }
        }
        if (line.isNotEmpty()) PhoneLiveLine(line, working = !waits, color = if (waits) PhoneTone.amber else PhoneTone.onFerbDim)
    }
}

/**
 * A row of what happened while he was away, as Home shows it today in the redesign's look (re.phone.home.ways B,
 * OldRow): its state disc (amber "?" that asks, white tick done, red "!" couldn't), its title and one line, the
 * chevron where a tap goes on to it. The thing itself with its verb is a later step (not in Bundle 1).
 */
@Composable
fun CameBackRow(kind: MarkKind, title: String, detail: String?, modifier: Modifier = Modifier, opens: Boolean = false, onClick: (() -> Unit)? = null) {
    Row(modifier.fillMaxWidth().heightIn(min = 56.dp).pressable(onClick, label = title).semantics(mergeDescendants = true) {},
        horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(26.dp), contentAlignment = Alignment.Center) {
            when (kind) {
                MarkKind.ASKING -> {
                    Box(Modifier.size(26.dp).background(PhoneTone.amber, CircleShape))
                    PhoneText("?", 15f, androidx.compose.ui.text.font.FontWeight.ExtraBold, Color.Black)
                }
                MarkKind.FAILED -> {
                    Box(Modifier.size(26.dp).background(Lamp.red, CircleShape))
                    PhoneText("!", 15f, androidx.compose.ui.text.font.FontWeight.ExtraBold, Color.Black)
                }
                MarkKind.RUNNING -> Spinner(20.dp, PhoneTone.amber)
                MarkKind.WAITING -> StepGlyph(StepState.WAITING, 20.dp)
                MarkKind.DONE -> {
                    Box(Modifier.size(26.dp).background(Color.White, CircleShape))
                    Tick(13.dp, Color.Black, drawn = false)
                }
            }
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            PhoneText(title, PhoneInk.STRONG, Color.White, maxLines = 1)
            if (!detail.isNullOrEmpty()) PhoneText(detail, PhoneInk.NOTE, if (kind == MarkKind.ASKING) PhoneTone.amber else PhoneTone.onFerbDim, maxLines = 1)
        }
        if (opens) FerbIcon(FerbIcons.chevronRight, 13f, PhoneTone.onFerbDim)
    }
}

/** "N more …" at a shelf's foot: its words and the chevron, 44 to hit. */
@Composable
fun ShelfMore(text: String, onClick: (() -> Unit)?) {
    Row(Modifier.fillMaxWidth().heightIn(min = 44.dp).pressable(onClick, label = text), verticalAlignment = Alignment.CenterVertically) {
        PhoneText(text, PhoneInk.LABEL, Color.White, Modifier.weight(1f), maxLines = 1)
        FerbIcon(FerbIcons.chevronRight, 13f, PhoneTone.onFerbDim)
    }
}

/**
 * A placeholder in the shape of what is coming (Phone.swift `PhoneSkeleton`): on the sky white at 20 %, on paper the
 * paper's grey; breathing to half and back every 0.9 s; still under reduced motion. Never "Nothing yet", never an error.
 */
@Composable
fun PhoneSkeleton(modifier: Modifier = Modifier, width: Dp? = null, height: Dp = 14.dp, onPaper: Boolean = false) {
    val reduced = rememberReducedMotion()
    val breath = if (reduced) null else rememberInfiniteTransition(label = "skeleton")
        .animateFloat(1f, 0.5f, infiniteRepeatable(tween(900), RepeatMode.Reverse), label = "breath")
    val r = minOf(height / 2, PhoneRadius.inner)
    Box(
        modifier.then(if (width != null) Modifier.width(width) else Modifier.fillMaxWidth()).height(height)
            .graphicsLayer { alpha = breath?.value ?: 1f }
            .background(if (onPaper) PhoneTone.paperFill else Color.White.copy(alpha = 0.2f), RoundedCornerShape(r)),
    )
}

/** The shelves' shapes while the day comes from the Mac (re.phone.home · Loading): three rows of skeletons. */
@Composable
fun LoadingShelf(label: String) {
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        ShelfLabel(label)
        val widths = listOf(180 to 120, 150 to 170, 200 to 110)
        ShelfCard(widths.map { (a, b) ->
            @Composable {
                Row(Modifier.fillMaxWidth().heightIn(min = 48.dp), horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.size(44.dp).background(Color.White.copy(alpha = 0.14f), RoundedCornerShape(PhoneRadius.chip)))
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        PhoneSkeleton(width = a.dp, height = 13.dp)
                        PhoneSkeleton(width = b.dp, height = 10.dp)
                    }
                    Spacer(Modifier.weight(1f))
                }
            }
        })
    }
}

/** The calm note when the Mac can't be reached (re.phone.home's awayNote): what happened, and what still works. */
@Composable
fun AwayNote(words: String, modifier: Modifier = Modifier) {
    PhoneText(words, PhoneInk.NOTE, Color.White,
        modifier.fillMaxWidth().background(LocalFerb.current, RoundedCornerShape(PhoneRadius.inner)).padding(horizontal = 18.dp, vertical = 14.dp))
}

/**
 * The way into earlier days at the top of the page (the lab's EarlierDays): an up arrow and its words in the sky's ink on
 * a faint capsule of FERB's surface, 40 high, centred.
 */
@Composable
fun EarlierDays(text: String, modifier: Modifier = Modifier, onClick: (() -> Unit)?) {
    val ink = LocalSkyInk.current
    Box(modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
        Row(
            Modifier.heightIn(min = 40.dp).background(LocalFerb.current.copy(alpha = 0.35f), CircleShape).pressable(onClick, label = text)
                .padding(horizontal = 16.dp),
            horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically,
        ) {
            FerbIcon(FerbIcons.arrowUp, 13f, ink.top)
            PhoneText(text, PhoneInk.LABEL, ink.top, maxLines = 1)
        }
    }
}

/** Words straight on the sky in its quieter ink, centred (the lab's SkyNote): the chat's empty and offline pages. */
@Composable
fun SkyNote(words: String, modifier: Modifier = Modifier) {
    PhoneText(words, PhoneInk.BODY, LocalSkyInk.current.dim, modifier.fillMaxWidth().padding(horizontal = 24.dp),
        align = androidx.compose.ui.text.style.TextAlign.Center)
}

/** An empty page (the lab's EmptySky): what will show here, in the sky's own ink, centred 250 down the page, at most 290 wide. */
@Composable
fun EmptySky(words: String, modifier: Modifier = Modifier) {
    Box(modifier.fillMaxWidth().padding(top = 250.dp), contentAlignment = Alignment.TopCenter) {
        PhoneText(words, PhoneInk.BODY, LocalSkyInk.current.top, Modifier.widthIn(max = 290.dp), align = androidx.compose.ui.text.style.TextAlign.Center)
    }
}

/** A bubble's shape while the chat comes from the Mac (the lab's ChatShape): his white, FERB's dark. */
@Composable
fun ChatShape(owner: Boolean, width: Dp, height: Dp, modifier: Modifier = Modifier) {
    Box(modifier.fillMaxWidth(), contentAlignment = if (owner) Alignment.CenterEnd else Alignment.CenterStart) {
        Box(Modifier.size(width, height).alpha(1f).background(if (owner) Color.White.copy(alpha = 0.55f) else LocalFerb.current.copy(alpha = 0.75f),
            RoundedCornerShape(PhoneRadius.inner)))
    }
}

/**
 * What needs him on the Mac's side or this phone's (the redesign's NeedCard, PHN-645: a clear card with one button,
 * never a thin line): FERB's card under the deep amber tint, a headline and its words in white, anything between
 * ([extra]), and one white button that becomes its own progress ([phase]).
 */
@Composable
fun NeedCard(
    title: String,
    words: String?,
    button: String?,
    modifier: Modifier = Modifier,
    icon: androidx.compose.ui.graphics.vector.ImageVector? = null,
    phase: ActionPhase = ActionPhase.Idle,
    onClick: (() -> Unit)? = null,
    extra: (@Composable () -> Unit)? = null,
) {
    val shape = RoundedCornerShape(PhoneRadius.card)
    androidx.compose.runtime.CompositionLocalProvider(LocalOnFerb provides true) {
        Column(modifier.fillMaxWidth().background(LocalFerb.current, shape).background(com.ferb.design.Tint.ASKS.wash, shape).padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp)) {
            PhoneText(title, PhoneInk.HEADING, Color.White)
            if (words != null) PhoneText(words, PhoneInk.NOTE, com.ferb.design.Tint.ASKS.inkDim)
            extra?.invoke()
            if (button != null) Pill(button, Modifier.padding(top = 2.dp), PillKind.WHITE, if (phase == ActionPhase.Idle) icon else null, 48.dp,
                phase = phase, onClick = onClick)
        }
    }
}

/**
 * What a finished request gave, as its face at row size (Kit+RPhone.swift `ThingFace`): a booking's day tile, a
 * reminder's hour, a payment's amount, a letter, a page of its kind, or the brief's three lines.
 */
sealed class ThingFace {
    data class Booking(val day: String, val date: String) : ThingFace()
    data class Reminder(val hour: String) : ThingFace()
    data class Receipt(val amount: String) : ThingFace()
    data object Letter : ThingFace()
    data class Page(val kind: String) : ThingFace()
    data object Brief : ThingFace()
}

/** A day as a calendar page shows it (Kit+RPhone.swift `DayTile`): the weekday red, the date white, on the quiet fill. */
@Composable
fun DayTile(day: String, date: String, size: Dp = 52.dp) {
    Column(Modifier.size(size).background(PhoneTone.ferbFill, RoundedCornerShape(PhoneRadius.chip)),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
        PhoneText(day, size.value * 0.21f, androidx.compose.ui.text.font.FontWeight.SemiBold, Lamp.red, maxLines = 1)
        PhoneText(date, size.value * 0.45f, androidx.compose.ui.text.font.FontWeight.SemiBold, Color.White, maxLines = 1)
    }
}

/** Kit+RPhone.swift `ThingFaceView`: the 44 face that says what kind of thing came back. */
@Composable
fun ThingFaceView(face: ThingFace) {
    val tile = Modifier.size(44.dp).background(PhoneTone.ferbFill, RoundedCornerShape(PhoneRadius.chip))
    when (face) {
        is ThingFace.Booking -> DayTile(face.day, face.date, 44.dp)
        is ThingFace.Reminder -> Box(tile, contentAlignment = Alignment.Center) {
            PhoneText(face.hour, 15f, androidx.compose.ui.text.font.FontWeight.SemiBold, Color.White, maxLines = 1)
        }
        is ThingFace.Receipt -> Box(tile, contentAlignment = Alignment.Center) {
            PhoneText(face.amount, 15f, androidx.compose.ui.text.font.FontWeight.SemiBold, Color.White, maxLines = 1)
        }
        ThingFace.Letter -> Column(Modifier.size(44.dp).background(Color.White, RoundedCornerShape(PhoneRadius.chip)).padding(7.dp),
            verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Box(Modifier.size(16.dp, 3.dp).background(Color.Black.copy(alpha = 0.7f), CircleShape))
            Box(Modifier.size(24.dp, 2.dp).background(Color.Black.copy(alpha = 0.2f), CircleShape))
            Box(Modifier.size(20.dp, 2.dp).background(Color.Black.copy(alpha = 0.2f), CircleShape))
        }
        is ThingFace.Page -> Box(Modifier.size(44.dp), contentAlignment = Alignment.Center) { PageGlyph(face.kind, Color.White, 34.dp) }
        ThingFace.Brief -> Box(tile, contentAlignment = Alignment.Center) {
            Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
                for (i in 0 until 3) Box(Modifier.size(if (i == 0) 26.dp else 22.dp, 3.dp).background(Color.White.copy(alpha = if (i == 0) 0.9f else 0.45f), CircleShape))
            }
        }
    }
}

/**
 * Something that came back, at row size (Kit+RPhone.swift `ThingRow`): its face, what it is, one line, and its one
 * verb ([verb], a quiet pill; none until the Mac says which verbs a thing has).
 */
@Composable
fun ThingRow(face: ThingFace, title: String, detail: String?, modifier: Modifier = Modifier, verb: String? = null,
             onVerb: (() -> Unit)? = null, onClick: (() -> Unit)? = null) {
    Row(modifier.fillMaxWidth().heightIn(min = 56.dp).pressable(onClick, label = title).semantics(mergeDescendants = true) {},
        horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.CenterVertically) {
        ThingFaceView(face)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            PhoneText(title, PhoneInk.STRONG, Color.White, maxLines = 1)
            if (!detail.isNullOrEmpty()) PhoneText(detail, PhoneInk.NOTE, PhoneTone.onFerbDim, maxLines = 1)
        }
        if (verb != null) VerbPill(verb, onClick = onVerb)
    }
}
