package com.ferb.design.components

import androidx.compose.ui.platform.testTag
import androidx.compose.ui.draw.clip
import androidx.compose.ui.zIndex
import androidx.compose.runtime.remember
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.graphics.Color
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.unit.dp
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Alarm
import androidx.compose.material.icons.outlined.CalendarMonth
import androidx.compose.material.icons.outlined.CreditCard
import androidx.compose.material.icons.outlined.Language
import androidx.compose.material.icons.outlined.Psychology
import androidx.compose.material.icons.outlined.Schedule
import androidx.compose.material.icons.outlined.Timer
import androidx.compose.material.icons.rounded.Call
import androidx.compose.material.icons.rounded.Email
import androidx.compose.material.icons.rounded.Repeat
import androidx.compose.material.icons.rounded.Send
import androidx.compose.material.icons.automirrored.rounded.Reply
import androidx.compose.material.icons.rounded.Edit
import androidx.compose.material.icons.rounded.Verified
import com.ferb.design.FerbIcon
import com.ferb.design.FerbType
import com.ferb.design.Ink

// What a task did, drawn as FERB.app draws it (kb PHN-724; FERB.app ResultCards.swift, ArtifactPreview.swift): one
// card per kind, in the phone's white cards. The app gives the words ready (its dates in the phone's own format); a card
// of a kind this build doesn't know is never drawn (its line stays in FERB's words, as on the Mac).

/** The icons the cards use (FERB.app's SF Symbols, by their Material counterparts). */
object CardIcons {
    val globe: ImageVector = Icons.Outlined.Language
    val reminder: ImageVector = Icons.Outlined.Alarm
    val timer: ImageVector = Icons.Outlined.Timer
    val calendar: ImageVector = Icons.Outlined.CalendarMonth
    val clock: ImageVector = Icons.Outlined.Schedule
    val repeat: ImageVector = Icons.Rounded.Repeat
    val note: ImageVector = Icons.Outlined.Psychology
    val card: ImageVector = Icons.Outlined.CreditCard
    val approved: ImageVector = Icons.Rounded.Verified
    val send: ImageVector = Icons.Rounded.Send
    val call: ImageVector = Icons.Rounded.Call
    val mail: ImageVector = Icons.Rounded.Email
    val post: ImageVector = Icons.Rounded.Edit
    val reply: ImageVector = Icons.AutoMirrored.Rounded.Reply
}

/**
 * A site's own icon where FERB has it ([LocalSiteIcon]: the Mac's `sites.icon` for a host a result names, APP-1183),
 * else FerbKit's `Favicon`: a rounded tile in one of nine inks chosen by the host, with its first letter in white.
 */
@Composable
fun Favicon(site: String, size: androidx.compose.ui.unit.Dp, modifier: Modifier = Modifier) {
    val host = remember(site) { faviconName(site) }
    val icon = LocalSiteIcon.current(host)
    val shape = RoundedCornerShape(size * 0.26f)
    if (icon != null) {
        androidx.compose.foundation.Image(icon, null, modifier.size(size).clip(shape), contentScale = androidx.compose.ui.layout.ContentScale.Crop)
        return
    }
    val sum = remember(host) { host.codePoints().toArray().fold(0) { acc, c -> (acc * 31 + c) % 9973 } }
    Box(modifier.size(size).background(com.ferb.design.hexColor(FAVICON_INKS[sum % FAVICON_INKS.size].toLong()), shape), contentAlignment = Alignment.Center) {
        PhoneText(host.take(1).uppercase(), (size.value * 0.62f), FontWeight.Bold, Ink.white, maxLines = 1)
    }
}

private val FAVICON_INKS = intArrayOf(0xE5484D, 0xF76B15, 0xE2A336, 0x46A758, 0x12A594, 0x3B82F6, 0x6E56CF, 0xD6409F, 0x0E9FB8)

/** The host as FerbKit's Favicon reads it: lower case, without the scheme or "www.". */
fun faviconName(site: String): String {
    var h = site.lowercase()
    for (p in listOf("https://", "http://", "www.")) if (h.startsWith(p)) h = h.removePrefix(p)
    return h
}

/** The site icons FERB holds, by host (none yet: the letter tile stands in). */
val LocalSiteIcon = androidx.compose.runtime.staticCompositionLocalOf<(String) -> androidx.compose.ui.graphics.ImageBitmap?> { { null } }

/**
 * The sites under an answer (Kit+PhoneChat.swift `PhoneSitesChip`, APP-753): the first site's icon and its name
 * underlined, "+N" in its own small box, on a capsule of FERB's surface; one target: a tap opens the one site, or the
 * list of all of them.
 */
@Composable
fun SitesChip(sites: List<String>, onOpen: (String) -> Unit, onAll: () -> Unit, modifier: Modifier = Modifier) {
    if (sites.isEmpty()) return
    val inSlip = LocalInSlip.current
    Row(
        modifier.background(if (inSlip) com.ferb.design.PhoneTone.ferbFill else com.ferb.design.LocalFerb.current, CircleShape)
            .pressable({ if (sites.size > 1) onAll() else onOpen(sites[0]) }, label = if (sites.size > 1) "Show all ${sites.size} visited sites" else "Open ${sites[0]}")
            .heightIn(min = 36.dp).padding(horizontal = 12.dp),
        horizontalArrangement = Arrangement.spacedBy(7.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Favicon(sites[0], 18.dp)
        androidx.compose.foundation.text.BasicText(sites[0], maxLines = 1,
            style = FerbType.style(14f, FontWeight.Medium, Ink.white).copy(textDecoration = androidx.compose.ui.text.style.TextDecoration.Underline))
        if (sites.size > 1) {
            Box(Modifier.heightIn(min = 22.dp).background(com.ferb.design.PhoneTone.ferbFill, RoundedCornerShape(6.dp)).padding(horizontal = 6.dp),
                contentAlignment = Alignment.Center) {
                PhoneText("+${sites.size - 1}", 13f, FerbType.Semibold, Ink.white)
            }
        }
    }
}

/**
 * The sites at a request's foot (Kit+RPhone.swift `SiteIcons` in `PhoneSlip`'s foot): up to four icons 18 across, each
 * on a 2 ring of [ring], overlapping by 28 %, "+N" past four; then the one site's name or "N sites". A tap opens them.
 */
@Composable
fun SiteIconsFoot(sites: List<String>, sitesWords: (Int) -> String, ring: Color, onOpen: () -> Unit, modifier: Modifier = Modifier) {
    if (sites.isEmpty()) return
    val dim = com.ferb.design.PhoneTone.onFerbDim
    val size = 18.dp
    Row(modifier.pressable(onOpen, label = sitesWords(sites.size)).heightIn(min = 32.dp).semantics(mergeDescendants = true) {},
        horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
            Row(horizontalArrangement = Arrangement.spacedBy(-size * 0.28f)) {
                sites.take(4).forEachIndexed { i, site ->
                    Box(Modifier.zIndex((4 - i).toFloat()).background(ring, RoundedCornerShape(size * 0.36f)).padding(2.dp)) { Favicon(site, size) }
                }
            }
            if (sites.size > 4) PhoneText("+${sites.size - 4}", com.ferb.design.PhoneInk.CAPTION, dim)
        }
        PhoneText(if (sites.size == 1) sites[0] else sitesWords(sites.size), com.ferb.design.PhoneInk.CAPTION, dim, maxLines = 1)
    }
}

/** Where a file FERB made stands, as its row says it (Kit+PhoneChat.swift `TaskFileState`). */
sealed interface FileState {
    data class OnMac(val detail: String) : FileState
    data class Getting(val value: Float, val words: String) : FileState
    data class Paused(val value: Float, val paused: String, val rest: String) : FileState
    data class Here(val words: String) : FileState
    data class Problem(val words: String) : FileState
}

/**
 * A file FERB made or found, as its row in the files card (Kit+PhoneChat.swift `TaskFileRow`): its glyph, its name, and
 * where it stands: on the Mac; coming, a white bar and how much ("1.1 of 2.5 MB"); paused, the bar dim and "Paused" in
 * soft blue; here; or what stopped it in soft red.
 */
@Composable
fun TaskFileLine(name: String, state: FileState, modifier: Modifier = Modifier, onClick: (() -> Unit)? = null) {
    val dim = com.ferb.design.PhoneTone.onFerbDim
    Row(modifier.fillMaxWidth().pressable(onClick, label = name).padding(vertical = 10.dp), horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalAlignment = Alignment.CenterVertically) {
        FileIcon(name, 30.dp)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            PhoneText(name, com.ferb.design.PhoneInk.STRONG, Ink.white, maxLines = 1, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
            when (state) {
                is FileState.OnMac -> PhoneText(state.detail, com.ferb.design.PhoneInk.NOTE, dim)
                is FileState.Here -> PhoneText(state.words, com.ferb.design.PhoneInk.NOTE, dim)
                is FileState.Problem -> PhoneText(state.words, com.ferb.design.PhoneInk.NOTE, com.ferb.design.PhoneTone.redOnFerb)
                is FileState.Getting -> Row(Modifier.padding(top = 3.dp), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                    MeasuredBar(state.value, Modifier.weight(1f))
                    PhoneText(state.words, com.ferb.design.PhoneInk.CAPTION, dim, maxLines = 1)
                }
                is FileState.Paused -> Row(Modifier.padding(top = 3.dp), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                    MeasuredBar(state.value, Modifier.weight(1f), tint = Ink.white.copy(alpha = 0.35f))
                    androidx.compose.foundation.text.BasicText(androidx.compose.ui.text.buildAnnotatedString {
                        pushStyle(androidx.compose.ui.text.SpanStyle(color = com.ferb.design.Tint.PAUSED.accent)); append(state.paused); pop()
                        pushStyle(androidx.compose.ui.text.SpanStyle(color = dim)); append(state.rest); pop()
                    }, style = FerbType.role(com.ferb.design.PhoneInk.CAPTION, dim), maxLines = 1)
                }
            }
        }
    }
}

/** The list the sites row opens ("Sites visited"): each site as a link. */
@Composable
fun SitesList(title: String, sites: List<String>, onOpen: (String) -> Unit) {
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        PhoneText(title, 20f, FerbType.Semibold, modifier = Modifier.padding(horizontal = 8.dp, vertical = 6.dp))
        Card {
            sites.forEachIndexed { i, host ->
                if (i > 0) Divide()
                CardRow(host, onClick = { onOpen(host) }, leading = { FerbIcon(CardIcons.globe, 20f, Ink.black) }, trailing = { Opens() })
            }
        }
    }
}

/** One of a card's filled fields: a soft capsule with its icon (FERB.app's CardChip). */
@Composable
fun CardChip(icon: ImageVector?, text: String) {
    val ink = CardInk.current()
    Row(Modifier.background(ink.fill, CircleShape).padding(horizontal = 10.dp, vertical = 5.dp),
        horizontalArrangement = Arrangement.spacedBy(5.dp), verticalAlignment = Alignment.CenterVertically) {
        if (icon != null) FerbIcon(icon, 13f, ink.secondary)
        PhoneText(text, com.ferb.design.PhoneInk.STATUS, ink.primary, maxLines = 1)
    }
}

/** "Repeats", its rule in words under it where the card has room (FERB.app's RepeatsBadge). */
@Composable
fun RepeatsBadge() {
    val ink = CardInk.current()
    Row(Modifier.background(ink.primary, CircleShape).padding(horizontal = 9.dp, vertical = 4.dp),
        horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.CenterVertically) {
        FerbIcon(CardIcons.repeat, 12f, ink.card)
        PhoneText("Repeats", com.ferb.design.PhoneInk.CAPTION, ink.card)
    }
}

/** What kind of card this is, above its title (FERB.app's CardMeta). */
@Composable
fun CardMeta(icon: ImageVector, text: String) {
    val ink = CardInk.current()
    Row(horizontalArrangement = Arrangement.spacedBy(5.dp), verticalAlignment = Alignment.CenterVertically) {
        FerbIcon(icon, 13f, ink.secondary)
        PhoneText(text, com.ferb.design.PhoneInk.CAPTION, ink.secondary)
    }
}

/**
 * A card's surface: a card on the sky (radius 28, 16 inside); inside a request's slip a box of FERB's quiet fill
 * (radius 12) so the thing reads as part of the slip (the lab's LetterThing).
 */
@Composable
fun ResultSurface(modifier: Modifier = Modifier, content: @Composable () -> Unit) {
    val ink = CardInk.current()
    val inSlip = LocalInSlip.current
    Column(
        modifier.fillMaxWidth()
            .background(if (inSlip) com.ferb.design.PhoneTone.ferbFill.copy(alpha = 0.6f) else ink.card,
                RoundedCornerShape(if (inSlip) com.ferb.design.PhoneRadius.chip else com.ferb.design.PhoneRadius.card))
            .padding(horizontal = if (inSlip) 14.dp else 16.dp, vertical = 14.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) { content() }
}

/** One result card's words, as the app read them from the card (FERB.app's views by `type`). */
@Immutable
sealed interface ResultShown {
    /** A reminder, timer or schedule run that came due: "Reminder"/"Timer", its title, the reminder's own words, when it was due, Repeats, the countdown. */
    data class Reminder(val timer: Boolean, val title: String, val words: String?, val due: String?, val repeats: Boolean, val countdown: CountdownShown?) : ResultShown
    /** A reminder, timer or schedule just set: its meta ("Reminder set", "Timer set", "Scheduled", "Schedule changed"), what, the day and time, the rule, the change. */
    data class Event(val meta: String, val icon: ImageVector, val what: String, val day: String?, val time: String?, val repeats: Boolean, val rule: String?, val changes: List<Pair<String, String>>, val countdown: CountdownShown?) : ResultShown
    /** A remembered fact: its state's words and the fact (struck through once forgotten). */
    data class Note(val meta: String, val text: String, val forgotten: Boolean) : ResultShown
    /** A payment that ran: merchant, "You approved", the site, the saved card's name, the amount or "Amount not read". */
    data class Payment(val title: String, val site: String?, val savedCard: String?, val amount: String?) : ResultShown
    /** A send that ran: initials, recipient, "Sent/Emailed/Called/Posted/Replied · place", "From account". */
    data class Send(val initials: String, val title: String, val verb: String, val icon: ImageVector, val account: String?) : ResultShown
    /** The owner's schedules: "N schedules" and each one's name, timing, state and next run. */
    data class Schedules(val meta: String, val rows: List<ScheduleShown>) : ResultShown
    /**
     * A booking (contract e3 §11a, the redesign's BookingThing): its day as a calendar page ([day] "THU", [date] "10"),
     * the place as its headline, then its time and what it is, then whose name and where.
     */
    data class Booking(val place: String, val day: String?, val date: String?, val lines: List<String>, val address: String? = null) : ResultShown
    /** A call the worker made (e3 §11a, PHN-887; FERB.app's SentThing for a call): the initial, what came of it, the line. */
    data class Call(val initials: String, val title: String, val line: String?) : ResultShown
    /** A refund the worker asked for (FERB.app's ReceiptThing): the amount or none, the merchant, where it goes, why, its page. */
    data class Refund(val title: String, val amount: String?, val line: String?, val reason: String?, val email: String?) : ResultShown
    /**
     * A comparison (FERB.app's ComparisonThing): the answer's table, what was compared across the top, FERB's pick lit (a
     * column, else a row), the reason under it. [pickName]: the Mac's pick, before the table is known.
     */
    data class Comparison(val header: List<String>, val rows: List<List<String>>, val pickColumn: Int?, val pickRow: Int?,
                          val reason: String?, val pickName: String? = null) : ResultShown
    /** A list FERB wrote (FERB.app's ListThing): numbered rows with hairlines. */
    data class Items(val items: List<String>) : ResultShown
    /** A saved secret the owner asked to see (kb GATE-634): its name, where it is kept, and for a login its place. */
    data class Secret(val name: String, val place: String, val shownPlace: String?) : ResultShown
}

@Immutable
data class ScheduleShown(val name: String, val rule: String, val state: String?, val day: String?, val time: String?)

/**
 * A result undone (re.phone.results "A reminder", after Undo): the thing's place says what the Mac said ([words]) with
 * Put it back ([verb]) under it; straight on a request's slip, as the lab draws it, or in its card on the sky.
 */
@Composable
fun UndoneThing(words: String, modifier: Modifier = Modifier, verb: @Composable () -> Unit) {
    val body: @Composable () -> Unit = {
        PhoneText(words, com.ferb.design.PhoneInk.BODY, CardInk.current().primary, lineSpacing = 2f)
        verb()
    }
    if (LocalInSlip.current) Column(modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(14.dp)) { body() }
    else ResultSurface(modifier) { Column(verticalArrangement = Arrangement.spacedBy(14.dp)) { body() } }
}

/** One card by its kind (FERB.app's ResultCardView). */
@Composable
fun ResultCard(card: ResultShown, modifier: Modifier = Modifier) {
    // the live card (its Show) is the app's; drawn alone here, kept back
    if (card is ResultShown.Secret) return SecretCard(card.name, card.shownPlace, SecretPhase.Kept, 0L, modifier = modifier)
    // a booking sits straight on its request's slip, as the redesign's BookingThing does, and the worker's other things
    // the same way (PHN-887); on the sky each is its card
    val bare = card is ResultShown.Booking || card is ResultShown.Call || card is ResultShown.Refund || card is ResultShown.Comparison ||
        card is ResultShown.Items
    if (bare && LocalInSlip.current) return Column(modifier.semantics(mergeDescendants = true) {}, verticalArrangement = Arrangement.spacedBy(14.dp)) {
        WorkerThing(card)
    }
    val ink = CardInk.current()
    ResultSurface(modifier.semantics(mergeDescendants = true) {}) {
        when (card) {
            is ResultShown.Booking, is ResultShown.Call, is ResultShown.Refund, is ResultShown.Comparison, is ResultShown.Items ->
                Column(verticalArrangement = Arrangement.spacedBy(14.dp)) { WorkerThing(card) }
            is ResultShown.Reminder -> {
                // a reminder or timer going off, as its one box (the redesign's ArrivalBox, APP-769): the bell or the timer
                // in its tile (the timer's orange), what kind, the title as a headline, when
                Row(horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.size(44.dp).background(ink.fill, RoundedCornerShape(com.ferb.design.PhoneRadius.chip)), contentAlignment = Alignment.Center) {
                        FerbIcon(if (card.timer) CardIcons.timer else CardIcons.reminder, 18f, if (card.timer) com.ferb.design.Lamps.orange else ink.primary)
                    }
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        PhoneText(if (card.timer) "Timer" else "Reminder", com.ferb.design.PhoneInk.CAPTION, if (card.timer) com.ferb.design.Lamps.orange else ink.secondary)
                        PhoneText(card.title, com.ferb.design.PhoneInk.HEADING, ink.primary)
                        card.due?.let { PhoneText(it, com.ferb.design.PhoneInk.NOTE, ink.secondary) }
                    }
                }
                card.words?.let { PhoneText(it, com.ferb.design.PhoneInk.BODY, ink.primary, lineSpacing = 2f) }
                if (card.repeats) ChipRow { RepeatsBadge() }
                card.countdown?.let { Countdown(it) }
            }
            is ResultShown.Event -> {
                CardMeta(card.icon, card.meta)
                PhoneText(card.what, com.ferb.design.PhoneInk.STRONG, ink.primary)
                for ((label, text) in card.changes) PhoneText("$label: $text", com.ferb.design.PhoneInk.NOTE, ink.secondary, maxLines = 3)
                ChipRow {
                    card.day?.let { CardChip(CardIcons.calendar, it) }
                    card.time?.let { CardChip(CardIcons.clock, it) }
                    if (card.repeats) RepeatsBadge()
                }
                card.rule?.let { PhoneText(it, com.ferb.design.PhoneInk.NOTE, ink.secondary) }
                card.countdown?.let { Countdown(it) }
            }
            is ResultShown.Note -> {
                CardMeta(CardIcons.note, card.meta)
                Box {
                    androidx.compose.foundation.text.BasicText(card.text, style = FerbType.role(com.ferb.design.PhoneInk.BODY, if (card.forgotten) ink.secondary else ink.primary, lineSpacing = 2f)
                        .copy(textDecoration = if (card.forgotten) TextDecoration.LineThrough else null))
                }
            }
            is ResultShown.Payment -> Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.size(44.dp).background(ink.fill, RoundedCornerShape(com.ferb.design.PhoneRadius.chip)), contentAlignment = Alignment.Center) { FerbIcon(CardIcons.card, 19f, ink.primary) }
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    PhoneText(card.title, com.ferb.design.PhoneInk.STRONG, ink.primary, maxLines = 2)
                    ChipRow {
                        CardChip(CardIcons.approved, "You approved")
                        card.site?.let { CardChip(CardIcons.globe, it) }
                        card.savedCard?.let { CardChip(CardIcons.card, it) }
                    }
                }
                if (card.amount == null) PhoneText("Amount not read", com.ferb.design.PhoneInk.NOTE, ink.secondary, maxLines = 1)
                else PhoneText(card.amount, com.ferb.design.PhoneInk.HEADING, ink.primary, maxLines = 1)
            }
            is ResultShown.Send -> Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.Top) {
                Box(Modifier.size(44.dp).background(ink.fill, CircleShape), contentAlignment = Alignment.Center) { PhoneText(card.initials, com.ferb.design.PhoneInk.STRONG, ink.primary) }
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    PhoneText(card.title, com.ferb.design.PhoneInk.STRONG, ink.primary, maxLines = 2)
                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                        FerbIcon(card.icon, 13f, ink.secondary)
                        PhoneText(card.verb, com.ferb.design.PhoneInk.NOTE, ink.secondary, maxLines = 1)
                    }
                    card.account?.let { PhoneText("From $it", com.ferb.design.PhoneInk.NOTE, ink.faint) }
                }
            }
            is ResultShown.Secret -> Unit
            is ResultShown.Schedules -> {
                CardMeta(CardIcons.calendar, card.meta)
                card.rows.forEach { r ->
                    Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
                        PhoneText(r.name, com.ferb.design.PhoneInk.STRONG, ink.primary)
                        PhoneText(r.rule, com.ferb.design.PhoneInk.NOTE, ink.secondary)
                        ChipRow {
                            r.state?.let { CardChip(null, it) }
                            r.day?.let { CardChip(CardIcons.calendar, it) }
                            r.time?.let { CardChip(CardIcons.clock, it) }
                        }
                    }
                }
            }
        }
    }
}

/** The words of the cards' verbs, from the app's catalog (strings.xml); these defaults are the same words. */
@Immutable
data class CardWords(val directions: String = "Directions", val theirEmail: String = "Their email", val copy: String = "Copy")

val LocalCardWords = androidx.compose.runtime.staticCompositionLocalOf { CardWords() }

/** The worker's things, each as the Mac lab draws it in the phone's pieces (the iPhone's Parity.swift the same). */
@Composable
private fun WorkerThing(card: ResultShown) {
    val ink = CardInk.current()
    val words = LocalCardWords.current
    val clipboard = androidx.compose.ui.platform.LocalClipboardManager.current
    when (card) {
        is ResultShown.Booking -> BookingThing(card)
        is ResultShown.Call -> Row(horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.size(52.dp).background(ink.fill, CircleShape), contentAlignment = Alignment.Center) {
                PhoneText(card.initials, 20f, androidx.compose.ui.text.font.FontWeight.SemiBold, ink.primary)
            }
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                PhoneText(card.title, com.ferb.design.PhoneInk.HEADING, ink.primary)
                card.line?.let { PhoneText(it, com.ferb.design.PhoneInk.NOTE, ink.secondary) }
            }
        }
        is ResultShown.Refund -> {
            val uri = androidx.compose.ui.platform.LocalUriHandler.current
            Row(horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.size(84.dp, 52.dp).background(ink.fill, RoundedCornerShape(com.ferb.design.PhoneRadius.chip)).padding(horizontal = 6.dp),
                    contentAlignment = Alignment.Center) {
                    if (card.amount == null) PhoneText("Amount not read", com.ferb.design.PhoneInk.CAPTION, ink.secondary, maxLines = 2,
                        align = androidx.compose.ui.text.style.TextAlign.Center)
                    else PhoneText(card.amount, 20f, androidx.compose.ui.text.font.FontWeight.SemiBold, ink.primary, maxLines = 1)
                }
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    PhoneText(card.title, com.ferb.design.PhoneInk.HEADING, ink.primary)
                    for (line in listOfNotNull(card.line, card.reason)) PhoneText(line, com.ferb.design.PhoneInk.NOTE, ink.secondary)
                }
            }
            card.email?.let { page -> VerbPill(words.theirEmail, look = VerbLook.MAIN, onClick = { runCatching { uri.openUri(page) } }) }
        }
        is ResultShown.Comparison -> {
            if (card.header.isNotEmpty()) ComparisonTable(card)
            card.reason?.let { PhoneText(it, com.ferb.design.PhoneInk.NOTE, ink.secondary) }
            if (card.header.isNotEmpty() && LocalCardsLive.current) Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                VerbPill(words.copy, onClick = {
                    clipboard.setText(androidx.compose.ui.text.AnnotatedString((listOf(card.header) + card.rows).joinToString("\n") { it.joinToString("\t") }))
                })
            }
        }
        is ResultShown.Items -> {
            Column {
                card.items.forEachIndexed { i, item ->
                    if (i > 0) Box(Modifier.fillMaxWidth().height(1.dp).background(ink.primary.copy(alpha = 0.1f)))
                    Row(Modifier.padding(vertical = 8.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        PhoneText("${i + 1}", com.ferb.design.PhoneInk.CAPTION, ink.faint, modifier = Modifier.width(14.dp).padding(top = 2.dp),
                            align = androidx.compose.ui.text.style.TextAlign.End)
                        PhoneText(item, com.ferb.design.PhoneInk.BODY, ink.primary, modifier = Modifier.weight(1f))
                    }
                }
            }
            if (LocalCardsLive.current) Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                VerbPill(words.copy, onClick = {
                    clipboard.setText(androidx.compose.ui.text.AnnotatedString(card.items.mapIndexed { i, t -> "${i + 1}. $t" }.joinToString("\n")))
                })
            }
        }
        else -> Unit
    }
}

/**
 * The lab's `Comparison` at the phone's width: the row names down the side (56 wide), what was compared across the top,
 * FERB's pick lit on a soft fill, hairlines between the rows; each column 6 in from its sides so the lab's own cells
 * ("64–129 cm") read whole at a phone's width; only a longer cell ends in "…".
 */
@Composable
private fun ComparisonTable(card: ResultShown.Comparison) {
    val ink = CardInk.current()
    val height = 30.dp
    val columns = (card.header.size - 1).coerceAtLeast(0)
    Box(Modifier.fillMaxWidth()) {
        Column(Modifier.matchParentSize()) {
            Spacer(Modifier.height(height))
            card.rows.indices.forEach { r ->
                Box(Modifier.fillMaxWidth().height(1.dp).background(ink.primary.copy(alpha = 0.1f)))
                Box(Modifier.fillMaxWidth().height(height - 1.dp).then(if (r == card.pickRow) Modifier.background(ink.fill, RoundedCornerShape(6.dp)) else Modifier))
            }
        }
        Row(Modifier.fillMaxWidth()) {
            Column(Modifier.width(56.dp)) {
                Box(Modifier.height(height), contentAlignment = Alignment.CenterStart) {
                    PhoneText(card.header.firstOrNull().orEmpty(), com.ferb.design.PhoneInk.CAPTION, ink.faint, maxLines = 1,
                        overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
                }
                card.rows.forEachIndexed { r, row ->
                    Box(Modifier.height(height), contentAlignment = Alignment.CenterStart) {
                        PhoneText(row.firstOrNull().orEmpty(), com.ferb.design.PhoneInk.CAPTION, if (r == card.pickRow) ink.primary else ink.faint, maxLines = 1,
                            overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
                    }
                }
            }
            for (c in 0 until columns) {
                val picked = c + 1 == card.pickColumn
                Column(Modifier.weight(1f).then(if (picked) Modifier.background(ink.fill, RoundedCornerShape(10.dp)) else Modifier).padding(horizontal = 6.dp)) {
                    Box(Modifier.height(height), contentAlignment = Alignment.CenterStart) {
                        PhoneText(card.header[c + 1], com.ferb.design.PhoneInk.LABEL, if (picked) ink.primary else ink.secondary, maxLines = 1,
                            overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
                    }
                    card.rows.forEachIndexed { r, row ->
                        Box(Modifier.height(height), contentAlignment = Alignment.CenterStart) {
                            PhoneText(row.getOrNull(c + 1).orEmpty(), com.ferb.design.PhoneInk.NOTE,
                                if (picked || r == card.pickRow) ink.primary else ink.secondary, maxLines = 1,
                                overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
                        }
                    }
                }
            }
        }
    }
}

/**
 * Kit+RPhone.swift `BookingThing`: the day tile, the place as a heading, its lines under it; Directions (the lab's one
 * verb) when the Mac gave the address and something on the phone opens a place (a maps app, through a `geo:` address).
 */
@Composable
private fun BookingThing(card: ResultShown.Booking, modifier: Modifier = Modifier) {
    val ink = CardInk.current()
    val context = androidx.compose.ui.platform.LocalContext.current
    val directions = androidx.compose.runtime.remember(card.address) {
        card.address?.takeIf { it.isNotBlank() }?.let { a ->
            android.content.Intent(android.content.Intent.ACTION_VIEW, android.net.Uri.parse("geo:0,0?q=" + android.net.Uri.encode(a)))
                .takeIf { it.resolveActivity(context.packageManager) != null }
        }
    }
    Column(modifier, verticalArrangement = Arrangement.spacedBy(14.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.CenterVertically) {
            if (card.day != null && card.date != null) DayTile(card.day, card.date)
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                PhoneText(card.place, com.ferb.design.PhoneInk.HEADING, ink.primary, maxLines = 2)
                for (line in card.lines) PhoneText(line, com.ferb.design.PhoneInk.NOTE, ink.secondary)
            }
        }
        if (directions != null) {
            VerbPill(LocalCardWords.current.directions, Modifier.testTag("booking:directions"), look = VerbLook.MAIN,
                onClick = { runCatching { context.startActivity(directions.addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK)) } })
        }
    }
}

@OptIn(androidx.compose.foundation.layout.ExperimentalLayoutApi::class)
@Composable
private fun ChipRow(content: @Composable () -> Unit) {
    androidx.compose.foundation.layout.FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) { content() }
}

/** What a card counts down to (FERB.app's CountdownTarget): its time, and what it says before and once it is due. */
@Immutable
data class CountdownShown(val at: Long, val caption: String, val dueCaption: String)

/** FERB.app's Countdown.text without "in ": "2h 59m", "3d 4h", "12m", "40s"; "Now" once due. */
fun countdownText(at: Long, now: Long): String {
    val s = (at - now) / 1000
    if (s <= 0) return "Now"
    if (s < 60) return "${s}s"
    val m = s / 60
    if (m < 60) return "${m}m"
    val h = m / 60
    if (h < 24) return "${h}h ${m % 60}m"
    return "${h / 24}d ${h % 24}h"
}

/** The time left large and what it counts to under it, again every 30 s (FERB.app's CountdownLine); [now] fixes it. */
@Composable
private fun Countdown(c: CountdownShown) {
    // another day's chat is a record: no countdown (FERB.app's `cardsLive`, APP-769)
    if (!LocalCardsLive.current) return
    val fixed = LocalCardClock.current
    var now by androidx.compose.runtime.remember { androidx.compose.runtime.mutableLongStateOf(fixed ?: System.currentTimeMillis()) }
    if (fixed == null) androidx.compose.runtime.LaunchedEffect(c.at) {
        while (true) { now = System.currentTimeMillis(); kotlinx.coroutines.delay(30_000) }
    }
    val due = c.at <= now
    val ink = CardInk.current()
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.Bottom) {
        // the timer's orange (Theme.swift Lamp.orange: timers only, APP-763)
        PhoneText(countdownText(c.at, now), com.ferb.design.PhoneInk.TITLE, if (ink.onFerb) com.ferb.design.Lamps.orange else ink.primary)
        PhoneText(if (due) c.dueCaption else c.caption, com.ferb.design.PhoneInk.CAPTION, ink.secondary, Modifier.padding(bottom = 4.dp))
    }
}

/** Whether the cards draw live state (today's chat); the earlier days' are a record (APP-769). */
val LocalCardsLive = androidx.compose.runtime.staticCompositionLocalOf { true }

/** A fixed clock for the cards' countdowns (screenshots); null: the phone's. */
val LocalCardClock = androidx.compose.runtime.staticCompositionLocalOf<Long?> { null }

/** A button that opens a page (FERB.app's page cards: a notice's "Open the Memory page"). */
@Composable
fun PageButton(text: String, onClick: (() -> Unit)?) {
    Pill(text, Modifier.widthIn(max = 320.dp), PillKind.GREY, null, 40.dp, onClick = onClick)
}

/** The slip foot's way into the trail (re.phone.request): "How it went ›" on FERB's surface; a spinner while it opens. */
@Composable
fun SlipHowItWent(words: String, busy: Boolean = false, modifier: Modifier = Modifier, onClick: () -> Unit) {
    val dim = com.ferb.design.PhoneTone.onFerbDim
    Row(modifier.heightIn(min = 32.dp).pressable(if (busy) null else onClick, label = words).semantics(mergeDescendants = true) {},
        horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.CenterVertically) {
        PhoneText(words, com.ferb.design.PhoneInk.CAPTION, dim)
        if (busy) Spinner(10.dp, dim) else FerbIcon(com.ferb.design.FerbIcons.chevronRight, 10f, dim)
    }
}

/**
 * One line of the trail on a white sheet (Kit+RPhone.swift `PhoneTrailRow`): the site's icon, its name, and what FERB
 * took from it, the one it chose led by [chosenWord] ("Chosen."); the arrow says a tap leaves FERB for the site.
 */
@Composable
fun TrailRow(site: String, took: String, chosen: Boolean, chosenWord: String, modifier: Modifier = Modifier, onOpen: (() -> Unit)? = null) {
    Row(modifier.fillMaxWidth().pressable(onOpen, label = site).semantics(mergeDescendants = true) {}.padding(vertical = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.Top) {
        Box(Modifier.padding(top = 2.dp)) { Favicon(site, 28.dp) }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            PhoneText(site, com.ferb.design.PhoneInk.STRONG, com.ferb.design.PhoneTone.onPaper, maxLines = 1)
            val note = FerbType.role(com.ferb.design.PhoneInk.NOTE, com.ferb.design.PhoneTone.onPaperDim, 0f)
            androidx.compose.foundation.text.BasicText(
                androidx.compose.ui.text.buildAnnotatedString {
                    if (chosen) {
                        pushStyle(androidx.compose.ui.text.SpanStyle(color = com.ferb.design.PhoneTone.onPaper, fontWeight = FontWeight.SemiBold))
                        append("$chosenWord ")
                        pop()
                    }
                    append(took)
                },
                style = note,
            )
        }
        Box(Modifier.size(30.dp), contentAlignment = Alignment.Center) { FerbIcon(com.ferb.design.FerbIcons.arrowUpRight, 13f, com.ferb.design.PhoneTone.onPaperFaint) }
    }
}
